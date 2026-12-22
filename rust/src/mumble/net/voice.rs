use crate::mumble::dsp::{AudioPacket, IncomingAudio, MAX_OPUS_PACKET_SIZE};
use crate::mumble::protocol::crypt::CryptState;
use crate::mumble::protocol::voice::{VoicePacket, VoicePacketPayload};
use crossbeam_channel::Sender as CrossSender;
use std::io::Cursor;
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::Arc;
use tokio::net::UdpSocket;
use tokio::sync::mpsc;

pub enum VoiceCommand {
    UpdateCryptState([u8; 16], [u8; 16], [u8; 16]),
    Disconnect,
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

/// Handles the UDP voice channel for the Mumble network protocol.
pub struct VoiceChannel;

impl VoiceChannel {
    pub async fn run(
        server_addr_str: String,
        mut crypt_state: CryptState,
        mut cmd_rx: mpsc::Receiver<VoiceCommand>,
        mut network_rx: mpsc::Receiver<AudioPacket>,
        udp_tx: CrossSender<IncomingAudio>,
    ) -> anyhow::Result<()> {
        let addrs = tokio::net::lookup_host(&server_addr_str).await?;
        let socket = Arc::new(open_socket(addrs).await?);

        let mut encryption_buf = [0u8; SEND_BUFFER_SIZE];
        let mut udp_recv_buf = [0u8; 2048];

        let mut sequence: u64 = 0;
        let mut last_ping = std::time::Instant::now();
        let mut maintenance_ticker = tokio::time::interval(std::time::Duration::from_millis(100));

        let socket_recv = socket.clone();

        // The microphone's side closes when you leave, maybe before we are told
        let mut mic_closed = false;
        loop {
            tokio::select! {
                cmd = cmd_rx.recv() => {
                    match cmd {
                        Some(VoiceCommand::UpdateCryptState(key, enc, dec)) => {
                            crypt_state = CryptState::new(key, enc, dec);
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
                        let header = crypt_state.encrypt(&mut encryption_buf[4..], len);
                        encryption_buf[..4].copy_from_slice(&header);

                        let _ = socket.send(&encryption_buf[..4 + len]).await;
                    }
                }

                // Ping mechanism
                _ = maintenance_ticker.tick() => {
                    if last_ping.elapsed().as_secs() >= 1 {
                        let packet = VoicePacket::Ping { timestamp: 0 };
                        let mut cursor = Cursor::new(&mut encryption_buf[4..]);
                        packet.encode(&mut cursor, false)?;
                        let len = cursor.position() as usize;
                        let header = crypt_state.encrypt(&mut encryption_buf[4..], len);
                        encryption_buf[..4].copy_from_slice(&header);

                        let _ = socket.send(&encryption_buf[..4 + len]).await;
                        last_ping = std::time::Instant::now();
                    }
                }

                // Receive incoming UDP packets
                res = socket_recv.recv(&mut udp_recv_buf) => {
                    if let Ok(len) = res {
                        if len < 4 { continue; }
                        let mut header = [0u8; 4];
                        header.copy_from_slice(&udp_recv_buf[..4]);
                        let mut data = udp_recv_buf[4..len].to_vec();

                        if crypt_state.decrypt(header, &mut data).is_ok() {
                            let mut cursor = Cursor::new(data);
                            if let Ok(VoicePacket::Audio { session_id, payload: VoicePacketPayload::Opus(opus_data, last), .. }) = VoicePacket::decode(&mut cursor, true) {
                                let mut p = heapless::Vec::<u8, MAX_OPUS_PACKET_SIZE>::new();
                                p.extend_from_slice(&opus_data[..opus_data.len().min(MAX_OPUS_PACKET_SIZE)]).expect("UDP receive Opus payload overflow");
                                let _ = udp_tx.try_send(IncomingAudio::new(
                                    session_id.unwrap_or(0),
                                    AudioPacket::new(p, last),
                                ));
                            }
                        }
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
    use std::time::Duration;

    /// Runs a voice channel against a local fake server, sends one packet and
    /// waits for a datagram of at least `min_len` bytes to arrive there.
    async fn send_through_channel(server_bind: &str, host: &str, opus_len: usize, min_len: usize) {
        let server = UdpSocket::bind(server_bind).await.unwrap();
        let (_cmd_tx, cmd_rx) = mpsc::channel(4);
        let (network_tx, network_rx) = mpsc::channel(4);
        let (udp_tx, _udp_rx) = crossbeam_channel::bounded(4);
        let channel = tokio::spawn(VoiceChannel::run(
            format!("{host}:{}", server.local_addr().unwrap().port()),
            CryptState::new([1; 16], [2; 16], [3; 16]),
            cmd_rx,
            network_rx,
            udp_tx,
        ));

        let mut payload = heapless::Vec::new();
        payload.resize(opus_len, 7).unwrap();
        network_tx
            .send(AudioPacket::new(payload, false))
            .await
            .expect("voice channel is gone");

        let mut buf = [0u8; 4096];
        tokio::time::timeout(Duration::from_secs(3), async {
            while server.recv(&mut buf).await.unwrap() < min_len {}
        })
        .await
        .expect("the server received nothing");

        assert!(!channel.is_finished(), "voice channel stopped");
        channel.abort();
    }

    /// The server must be told to send a connection test back to you, and
    /// what you say next must reach your channel again.
    #[tokio::test]
    async fn sends_each_packet_to_its_target() {
        let server = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let (_cmd_tx, cmd_rx) = mpsc::channel(4);
        let (network_tx, network_rx) = mpsc::channel(4);
        let (udp_tx, _udp_rx) = crossbeam_channel::bounded(4);
        let channel = tokio::spawn(VoiceChannel::run(
            server.local_addr().unwrap().to_string(),
            CryptState::new([1; 16], [2; 16], [3; 16]),
            cmd_rx,
            network_rx,
            udp_tx,
        ));
        let payload: heapless::Vec<u8, MAX_OPUS_PACKET_SIZE> =
            heapless::Vec::from_slice(&[7; 40]).unwrap();
        let test = AudioPacket::new(payload.clone(), false).for_loopback();
        network_tx.send(test).await.unwrap();
        network_tx
            .send(AudioPacket::new(payload, false))
            .await
            .unwrap();

        // What the server holds to read what you send
        let mut crypt = CryptState::new([1; 16], [3; 16], [2; 16]);
        let mut targets = Vec::new();
        let mut buf = [0u8; 4096];
        tokio::time::timeout(Duration::from_secs(3), async {
            while targets.len() < 2 {
                let len = server.recv(&mut buf).await.unwrap();
                let header = buf[..4].try_into().unwrap();
                let data = &mut buf[4..len];
                crypt.decrypt(header, data).unwrap();
                // Pings have another kind than Opus voice
                if data[0] >> 5 == 4 {
                    targets.push(data[0] & 0x1F);
                }
            }
        })
        .await
        .expect("the server received nothing");

        assert_eq!(targets, [31, 0]);
        channel.abort();
    }

    #[tokio::test]
    async fn reaches_an_ipv6_server() {
        send_through_channel("[::1]:0", "[::1]", 100, 100).await;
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
        let size = MAX_OPUS_PACKET_SIZE;
        send_through_channel("127.0.0.1:0", "127.0.0.1", size, size).await;
    }
}
