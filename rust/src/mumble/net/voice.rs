use crate::mumble::dsp::{AudioPacket, IncomingAudio, MAX_OPUS_PACKET_SIZE};
use crate::mumble::protocol::crypt::CryptState;
use crate::mumble::protocol::voice::{VoicePacket, VoicePacketPayload};
use crossbeam_channel::Sender as CrossSender;
use std::io::Cursor;
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use std::time::{Duration, Instant};
use tokio::net::UdpSocket;
use tokio::sync::{mpsc, oneshot};

pub enum VoiceCommand {
    UpdateCryptState([u8; 16], [u8; 16], [u8; 16]),
    /// The server says how far it is with what it sends us.
    SetDecryptNonce([u8; 16]),
    /// The server asks how far we are with what we send.
    GetEncryptNonce(oneshot::Sender<[u8; 16]>),
    Disconnect,
}

/// What only the control connection can do for the voice channel.
#[derive(Debug, PartialEq, Eq)]
pub enum ControlRequest {
    /// Carry this voice packet, as UDP does not get through.
    Tunnel(Vec<u8>),
    /// Ask the server where it is, as we can no longer read what it sends.
    Resync,
    /// Voice goes over UDP from now on, or no longer does.
    Route { udp: bool },
}

/// The server answers a ping every second. Without an answer for this long,
/// voice takes the control connection until UDP works again.
const UDP_SILENT_AFTER: Duration = Duration::from_secs(5);
/// How long nothing could be read before we ask, and between two questions.
const RESYNC_AFTER: Duration = Duration::from_secs(5);

/// Receives from the socket, or never if there is none.
async fn receive(socket: Option<&UdpSocket>, buf: &mut [u8]) -> std::io::Result<usize> {
    match socket {
        Some(socket) => socket.recv(buf).await,
        None => std::future::pending().await,
    }
}

/// Room for the largest Opus packet plus the voice and encryption headers.
const SEND_BUFFER_SIZE: usize = MAX_OPUS_PACKET_SIZE + 64;

/// Opens a UDP socket to the first of the server's addresses that works.
///
/// IPv4 is tried first, as Dart does for the control connection: the server
/// only accepts voice from the address that connection comes from.
async fn open_socket(addrs: impl Iterator<Item = SocketAddr>) -> anyhow::Result<UdpSocket> {
    let mut addrs: Vec<SocketAddr> = addrs.collect();
    addrs.sort_by_key(SocketAddr::is_ipv6);

    let mut failure = anyhow::anyhow!("Could not resolve server address");
    for addr in addrs {
        // Binding and connecting need the same address family.
        let local = match addr {
            SocketAddr::V4(_) => SocketAddr::from((Ipv4Addr::UNSPECIFIED, 0)),
            SocketAddr::V6(_) => SocketAddr::from((Ipv6Addr::UNSPECIFIED, 0)),
        };
        let opened = async {
            let socket = UdpSocket::bind(local).await?;
            socket.connect(addr).await?;
            std::io::Result::Ok(socket)
        };
        match opened.await {
            Ok(socket) => return Ok(socket),
            Err(e) => failure = anyhow::anyhow!("UDP to {addr} failed: {e}"),
        }
    }
    Err(failure)
}

/// Handles the voice channel for the Mumble network protocol: over UDP, or over
/// the control connection where a network does not let UDP through.
pub struct VoiceChannel;

impl VoiceChannel {
    pub async fn run(
        server_addr_str: String,
        mut crypt_state: CryptState,
        mut cmd_rx: mpsc::Receiver<VoiceCommand>,
        mut network_rx: mpsc::Receiver<AudioPacket>,
        udp_tx: CrossSender<IncomingAudio>,
        control: impl Fn(ControlRequest) + Send + 'static,
    ) -> anyhow::Result<()> {
        let opened = async {
            let addrs = tokio::net::lookup_host(&server_addr_str).await?;
            open_socket(addrs).await
        };
        // Voice still has the control connection without it
        let socket = match opened.await {
            Ok(socket) => Some(socket),
            Err(e) => {
                eprintln!("Voice without UDP: {e:#}");
                None
            }
        };

        let mut encryption_buf = [0u8; SEND_BUFFER_SIZE];
        let mut udp_recv_buf = [0u8; 2048];

        let mut sequence: u64 = 0;
        let mut maintenance_ticker = tokio::time::interval(Duration::from_millis(100));

        let mut last_ping: Option<Instant> = None;
        let mut last_answer: Option<Instant> = None;
        let mut udp_works = false;
        // Since when nothing could be read, and when we last asked about it
        let mut unreadable_since: Option<Instant> = None;
        let mut asked_at: Option<Instant> = None;

        // The microphone's side closes when you leave, maybe before we are told
        let mut mic_closed = false;
        loop {
            tokio::select! {
                cmd = cmd_rx.recv() => {
                    match cmd {
                        Some(VoiceCommand::UpdateCryptState(key, enc, dec)) => {
                            crypt_state = CryptState::new(key, enc, dec);
                        }
                        Some(VoiceCommand::SetDecryptNonce(nonce)) => {
                            crypt_state.set_decrypt_nonce(nonce);
                        }
                        Some(VoiceCommand::GetEncryptNonce(answer)) => {
                            let _ = answer.send(crypt_state.get_encrypt_nonce());
                        }
                        Some(VoiceCommand::Disconnect) | None => break,
                    }
                }

                // Process outgoing network packets from encode thread
                packet = network_rx.recv(), if !mic_closed => {
                    mic_closed = packet.is_none();
                    if let Some(audio_packet) = packet {
                        let is_last = audio_packet.is_last();
                        let payload = VoicePacketPayload::Opus(audio_packet.payload().to_vec(), is_last);
                        let voice_packet = VoicePacket::Audio {
                            target: audio_packet.target(),
                            session_id: None,
                            seq_num: sequence,
                            payload,
                            position_info: None,
                        };

                        sequence += 1;
                        if is_last {
                            sequence = 0;
                        }

                        let mut cursor = Cursor::new(&mut encryption_buf[4..]);
                        voice_packet.encode(&mut cursor, false)?;
                        let len = cursor.position() as usize;
                        match &socket {
                            Some(socket) if udp_works => {
                                let header = crypt_state.encrypt(&mut encryption_buf[4..], len);
                                encryption_buf[..4].copy_from_slice(&header);
                                let _ = socket.send(&encryption_buf[..4 + len]).await;
                            }
                            // Encrypted by the connection itself
                            _ => control(ControlRequest::Tunnel(
                                encryption_buf[4..4 + len].to_vec(),
                            )),
                        }
                    }
                }

                // Ping mechanism
                _ = maintenance_ticker.tick() => {
                    let works = last_answer.is_some_and(|at| at.elapsed() < UDP_SILENT_AFTER);
                    if works != udp_works {
                        udp_works = works;
                        control(ControlRequest::Route { udp: works });
                    }
                    let due = last_ping.is_none_or(|at| at.elapsed() >= Duration::from_secs(1));
                    if let (Some(socket), true) = (&socket, due) {
                        let packet = VoicePacket::Ping { timestamp: 0 };
                        let mut cursor = Cursor::new(&mut encryption_buf[4..]);
                        packet.encode(&mut cursor, false)?;
                        let len = cursor.position() as usize;
                        let header = crypt_state.encrypt(&mut encryption_buf[4..], len);
                        encryption_buf[..4].copy_from_slice(&header);

                        let _ = socket.send(&encryption_buf[..4 + len]).await;
                        last_ping = Some(Instant::now());
                    }
                }

                // Receive incoming UDP packets
                res = receive(socket.as_ref(), &mut udp_recv_buf) => {
                    let Ok(len) = res else { continue };
                    if len < 4 { continue; }
                    let mut header = [0u8; 4];
                    header.copy_from_slice(&udp_recv_buf[..4]);
                    let mut data = udp_recv_buf[4..len].to_vec();

                    if crypt_state.decrypt(header, &mut data).is_err() {
                        let since = *unreadable_since.get_or_insert_with(Instant::now);
                        if since.elapsed() >= RESYNC_AFTER
                            && asked_at.is_none_or(|at| at.elapsed() >= RESYNC_AFTER)
                        {
                            asked_at = Some(Instant::now());
                            control(ControlRequest::Resync);
                        }
                        continue;
                    }
                    unreadable_since = None;

                    match VoicePacket::decode(&mut Cursor::new(data), true) {
                        Ok(VoicePacket::Ping { .. }) => last_answer = Some(Instant::now()),
                        Ok(VoicePacket::Audio {
                            session_id,
                            payload: VoicePacketPayload::Opus(opus, last),
                            ..
                        }) => {
                            if let Some(voice) = IncomingAudio::received(session_id.unwrap_or(0), &opus, last) {
                                let _ = udp_tx.try_send(voice);
                            }
                        }
                        _ => {}
                    }
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A server's side of the voice channel: answers pings unless told not to.
    struct Server {
        socket: UdpSocket,
        crypt: CryptState,
        answers: bool,
    }

    /// Everything the app's side of a running channel holds on to.
    struct Channel {
        voice: mpsc::Sender<AudioPacket>,
        commands: mpsc::Sender<VoiceCommand>,
        control: mpsc::UnboundedReceiver<ControlRequest>,
        heard: crossbeam_channel::Receiver<IncomingAudio>,
        task: tokio::task::JoinHandle<anyhow::Result<()>>,
    }

    impl Drop for Channel {
        fn drop(&mut self) {
            self.task.abort();
        }
    }

    impl Channel {
        fn start(address: String) -> Self {
            let (commands, cmd_rx) = mpsc::channel(4);
            let (voice, network_rx) = mpsc::channel(4);
            let (udp_tx, heard) = crossbeam_channel::bounded(4);
            let (control_tx, control) = mpsc::unbounded_channel();
            let task = tokio::spawn(VoiceChannel::run(
                address,
                CryptState::new([1; 16], [2; 16], [3; 16]),
                cmd_rx,
                network_rx,
                udp_tx,
                move |request| {
                    let _ = control_tx.send(request);
                },
            ));
            Self {
                voice,
                commands,
                control,
                heard,
                task,
            }
        }

        async fn say(&self, len: usize) {
            self.say_packet(AudioPacket::new(voice(len), false)).await;
        }

        async fn say_packet(&self, packet: AudioPacket) {
            self.voice
                .send(packet)
                .await
                .expect("voice channel is gone");
        }

        async fn next_request(&mut self) -> ControlRequest {
            tokio::time::timeout(Duration::from_secs(12), self.control.recv())
                .await
                .expect("nothing was asked for")
                .unwrap()
        }
    }

    fn voice(len: usize) -> heapless::Vec<u8, MAX_OPUS_PACKET_SIZE> {
        let mut payload = heapless::Vec::new();
        payload.resize(len, 7).unwrap();
        payload
    }

    impl Server {
        async fn bind(address: &str) -> Self {
            Self {
                socket: UdpSocket::bind(address).await.unwrap(),
                // The other way round than the app
                crypt: CryptState::new([1; 16], [3; 16], [2; 16]),
                answers: true,
            }
        }

        fn port(&self) -> u16 {
            self.socket.local_addr().unwrap().port()
        }

        async fn send(&mut self, packet: VoicePacket, to: SocketAddr) {
            let mut data = Vec::new();
            packet.encode(&mut data, true).unwrap();
            let len = data.len();
            let mut datagram = self.crypt.encrypt(&mut data, len).to_vec();
            datagram.extend(data);
            self.socket.send_to(&datagram, to).await.unwrap();
        }

        /// The next voice packet that arrives, and who sent it.
        async fn next_voice(&mut self) -> (Vec<u8>, SocketAddr) {
            tokio::time::timeout(Duration::from_secs(3), async {
                loop {
                    let (data, from) = self.next_packet().await;
                    // Pings have another kind than Opus voice
                    if data[0] >> 5 == 4 {
                        return (data, from);
                    }
                }
            })
            .await
            .expect("the server received no voice")
        }

        async fn next_packet(&mut self) -> (Vec<u8>, SocketAddr) {
            let mut buf = [0u8; 4096];
            let (len, from) = self.socket.recv_from(&mut buf).await.unwrap();
            let mut data = buf[4..len].to_vec();
            self.crypt
                .decrypt(buf[..4].try_into().unwrap(), &mut data)
                .unwrap();
            if data[0] >> 5 == 1 && self.answers {
                self.send(VoicePacket::Ping { timestamp: 0 }, from).await;
            }
            (data, from)
        }

        /// Answers until the app has noticed that UDP works.
        async fn open_udp(&mut self, channel: &mut Channel) -> SocketAddr {
            let (_, from) = self.next_packet().await;
            assert_eq!(
                channel.next_request().await,
                ControlRequest::Route { udp: true }
            );
            from
        }
    }

    async fn sends_over_udp(server_bind: &str, host: &str, opus_len: usize) {
        let mut server = Server::bind(server_bind).await;
        let mut channel = Channel::start(format!("{host}:{}", server.port()));
        server.open_udp(&mut channel).await;
        channel.say(opus_len).await;
        assert!(server.next_voice().await.0.len() >= opus_len);
        assert!(!channel.task.is_finished(), "voice channel stopped");
    }

    /// The server must be told to send a connection test back to you, and
    /// what you say next must reach your channel again.
    #[tokio::test]
    async fn sends_each_packet_to_its_target() {
        let mut server = Server::bind("127.0.0.1:0").await;
        let mut channel = Channel::start(format!("127.0.0.1:{}", server.port()));
        server.open_udp(&mut channel).await;
        channel
            .say_packet(AudioPacket::new(voice(40), false).for_loopback())
            .await;
        channel.say(40).await;

        let targets =
            [server.next_voice().await.0, server.next_voice().await.0].map(|data| data[0] & 0x1F);
        assert_eq!(targets, [31, 0]);
    }

    #[tokio::test]
    async fn reaches_an_ipv6_server() {
        sends_over_udp("[::1]:0", "[::1]", 100).await;
    }

    /// Many public servers have both kinds of address. The control connection
    /// uses IPv4 then, so voice has to as well, whatever order DNS answers in.
    #[tokio::test]
    async fn prefers_ipv4_when_ipv6_is_listed_first() {
        let addrs = ["[::1]:64738", "127.0.0.1:64738"].map(|a| a.parse().unwrap());
        let socket = open_socket(addrs.into_iter()).await.unwrap();
        assert!(socket.peer_addr().unwrap().is_ipv4());
    }

    #[tokio::test]
    async fn survives_the_largest_opus_packet() {
        sends_over_udp("127.0.0.1:0", "127.0.0.1", MAX_OPUS_PACKET_SIZE).await;
    }

    fn assert_tunnelled(request: ControlRequest, len: usize) {
        let ControlRequest::Tunnel(data) = request else {
            panic!("expected voice, got {request:?}");
        };
        let packet = VoicePacket::decode(&mut Cursor::new(data), false).unwrap();
        let VoicePacket::Audio { payload, .. } = packet else {
            panic!("expected voice, got {packet:?}");
        };
        assert_eq!(payload, VoicePacketPayload::Opus(vec![7; len], false));
    }

    /// Before the first answer nobody knows whether UDP gets through.
    #[tokio::test]
    async fn takes_the_control_connection_until_udp_answers() {
        let mut server = Server::bind("127.0.0.1:0").await;
        let mut channel = Channel::start(format!("127.0.0.1:{}", server.port()));
        channel.say(MAX_OPUS_PACKET_SIZE).await;
        assert_tunnelled(channel.next_request().await, MAX_OPUS_PACKET_SIZE);

        server.open_udp(&mut channel).await;
        channel.say(40).await;
        server.next_voice().await;
    }

    #[tokio::test]
    async fn goes_back_to_the_control_connection_when_udp_dies() {
        let mut server = Server::bind("127.0.0.1:0").await;
        let mut channel = Channel::start(format!("127.0.0.1:{}", server.port()));
        server.open_udp(&mut channel).await;
        assert_eq!(
            channel.next_request().await,
            ControlRequest::Route { udp: false }
        );
        channel.say(40).await;
        assert_tunnelled(channel.next_request().await, 40);
    }

    #[tokio::test]
    async fn talks_without_any_udp() {
        let mut channel = Channel::start("no.such.host.invalid:1".to_string());
        channel.say(40).await;
        assert_tunnelled(channel.next_request().await, 40);
        assert!(!channel.task.is_finished());
    }

    /// After a long gap neither side finds its place again by itself.
    #[tokio::test]
    async fn asks_for_a_resync_and_hears_again() {
        let mut server = Server::bind("127.0.0.1:0").await;
        let mut channel = Channel::start(format!("127.0.0.1:{}", server.port()));
        let app = server.open_udp(&mut channel).await;
        let hello = || VoicePacket::Audio {
            target: 0,
            session_id: Some(9),
            seq_num: 0,
            payload: VoicePacketPayload::Opus(vec![7; 40], false),
            position_info: None,
        };
        server.answers = false;
        server.crypt.skip(1_000_000);

        let mut asked = false;
        for _ in 0..80 {
            server.send(hello(), app).await;
            tokio::time::sleep(Duration::from_millis(100)).await;
            while let Ok(request) = channel.control.try_recv() {
                asked |= request == ControlRequest::Resync;
            }
            if asked {
                break;
            }
        }
        assert!(asked, "never asked for a resync");
        assert!(channel.heard.is_empty());

        let nonce = server.crypt.get_encrypt_nonce();
        channel
            .commands
            .send(VoiceCommand::SetDecryptNonce(nonce))
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(100)).await;
        server.send(hello(), app).await;
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(channel.heard.try_recv().unwrap().session_id(), 9);
    }

    /// The server asks for it when it can no longer read what we send.
    #[tokio::test]
    async fn tells_how_far_it_is() {
        let mut server = Server::bind("127.0.0.1:0").await;
        let channel = Channel::start(format!("127.0.0.1:{}", server.port()));
        server.next_packet().await;
        let (answer, nonce) = oneshot::channel();
        channel
            .commands
            .send(VoiceCommand::GetEncryptNonce(answer))
            .await
            .unwrap();
        assert_eq!(nonce.await.unwrap(), server.crypt.get_decrypt_nonce());
    }
}
