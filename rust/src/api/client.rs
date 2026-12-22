use crate::frb_generated::StreamSink;
pub use crate::mumble::dsp::chime::Chime;
use crate::mumble::hardware::audio::{self, AudioDevice};
use crate::mumble::protocol::crypt::CryptState;
use crossbeam_channel::unbounded;
use flutter_rust_bridge::frb;
use ringbuf::traits::Split;
use ringbuf::HeapRb;
use std::sync::Arc;
use tokio::sync::Mutex;

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[derive(Debug, Clone)]
pub enum AudioEvent {
    AudioVolume(f32),
    UserTalking(u32, bool),
    Disconnected(String),
    /// (kind, details): the voice does not get through, or recovered.
    VoiceProblem(String, String),
    /// About twice a second, for the echo readout.
    EchoLevels(EchoReading),
    /// Your own voice started or stopped going out.
    Transmitting(bool),
    /// Voice packet for the control connection, as UDP does not get through.
    TunnelVoice(Vec<u8>),
    /// Ask the server for its nonce: what it sends can no longer be read.
    CryptResync,
    /// Voice goes over UDP from now on (true) or the control connection.
    VoiceRoute(bool),
}

/// Levels of the last half second, in dB below full scale (-90 is silence).
#[derive(Debug, Clone)]
pub struct EchoReading {
    pub aec: bool,
    /// What the speaker played, which is all the echo canceller can remove.
    pub speaker_db: f32,
    pub mic_db: f32,
    /// The microphone after all processing: what others would hear.
    pub outgoing_db: f32,
    /// The speaker was loud enough to cause an echo.
    pub speaker_active: bool,
    /// The canceller's own estimates, not measurements.
    pub delay_ms: Option<i32>,
    pub filter_db: Option<f32>,
    /// Speaker audio still waiting to reach the canceller.
    pub queue_ms: u32,
}

#[derive(Debug, Clone, Default)]
pub struct MumbleChannel {
    pub id: u32,
    pub name: String,
    pub parent_id: Option<u32>,
    pub position: i32,
    pub description: Option<String>,
    pub is_enter_restricted: bool,
}

#[derive(Debug, Clone, Default)]
pub struct MumbleUser {
    pub session: u32,
    pub name: String,
    pub channel_id: u32,
    pub is_talking: bool,
    pub is_muted: bool,
    pub is_deafened: bool,
    pub is_suppressed: bool,
    pub is_registered: bool,
    pub user_id: Option<u32>,
    pub comment: Option<String>,
    pub avatar: Option<Vec<u8>>,
}

#[derive(Debug, Clone)]
pub struct MumbleTextMessage {
    pub sender_name: String,
    pub message: String,
}

pub struct RustAudioEngine {
    runtime: tokio::runtime::Runtime,
    config: Arc<std::sync::Mutex<crate::mumble::config::MumbleConfig>>,
    event_sink: Arc<std::sync::Mutex<Option<StreamSink<AudioEvent>>>>,
    voice_cmd_tx:
        Arc<Mutex<Option<tokio::sync::mpsc::Sender<crate::mumble::net::voice::VoiceCommand>>>>,
    /// Where voice from the control connection goes, while connected.
    voice_in:
        Arc<std::sync::Mutex<Option<crossbeam_channel::Sender<crate::mumble::dsp::IncomingAudio>>>>,
    /// Plays sounds of the app, while connected.
    chimes: Arc<std::sync::Mutex<Option<crossbeam_channel::Sender<Chime>>>>,
    ptt_active: Arc<std::sync::atomic::AtomicBool>,
    mic_muted: Arc<std::sync::atomic::AtomicBool>,
    current_rms: Arc<std::sync::atomic::AtomicU32>,
    global_volume: Arc<std::sync::atomic::AtomicU32>,
    input_gain: Arc<std::sync::atomic::AtomicU32>,
    vol_cmd_tx: crossbeam_channel::Sender<(u32, f32)>,
    vol_cmd_rx: crossbeam_channel::Receiver<(u32, f32)>,
    /// The audio streams of the current connection.
    audio: Arc<std::sync::Mutex<Option<crate::mumble::hardware::supervisor::AudioSupervisor>>>,
    debug_inject_tx: Arc<Mutex<Option<tokio::sync::mpsc::Sender<Vec<f32>>>>>,
    debug_record_tx: Arc<Mutex<Option<tokio::sync::mpsc::Sender<Vec<f32>>>>>,
    voice_restart: Arc<std::sync::atomic::AtomicU32>,
    /// A connection test is wanted or running.
    connection_test: Arc<std::sync::atomic::AtomicBool>,
}

impl RustAudioEngine {
    #[frb(sync)]
    pub fn new() -> Self {
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .unwrap();

        let (vol_cmd_tx, vol_cmd_rx) = unbounded();

        Self {
            runtime,
            config: Arc::new(std::sync::Mutex::new(
                crate::mumble::config::MumbleConfig::default(),
            )),
            event_sink: Arc::new(std::sync::Mutex::new(None)),
            voice_cmd_tx: Arc::new(Mutex::new(None)),
            voice_in: Arc::new(std::sync::Mutex::new(None)),
            chimes: Arc::new(std::sync::Mutex::new(None)),
            voice_restart: Arc::new(std::sync::atomic::AtomicU32::new(0)),
            connection_test: Arc::new(std::sync::atomic::AtomicBool::new(false)),
            ptt_active: Arc::new(std::sync::atomic::AtomicBool::new(false)),
            mic_muted: Arc::new(std::sync::atomic::AtomicBool::new(false)),
            current_rms: Arc::new(std::sync::atomic::AtomicU32::new(0.0f32.to_bits())),
            global_volume: Arc::new(std::sync::atomic::AtomicU32::new(1.0f32.to_bits())),
            input_gain: Arc::new(std::sync::atomic::AtomicU32::new(1.0f32.to_bits())),
            vol_cmd_tx,
            vol_cmd_rx,
            audio: Arc::new(std::sync::Mutex::new(None)),
            debug_inject_tx: Arc::new(Mutex::new(None)),
            debug_record_tx: Arc::new(Mutex::new(None)),
        }
    }

    pub async fn debug_inject_pcm(&self, samples: Vec<f32>) {
        if let Some(tx) = self.debug_inject_tx.lock().await.as_ref() {
            let _ = tx.send(samples).await;
        }
    }

    pub async fn debug_start_recording(&self, sink: StreamSink<Vec<f32>>) {
        let (tx, mut rx) = tokio::sync::mpsc::channel(100);
        {
            let mut guard = self.debug_record_tx.lock().await;
            *guard = Some(tx);
        }

        self.runtime.spawn(async move {
            while let Some(samples) = rx.recv().await {
                if sink.add(samples).is_err() {
                    break;
                }
            }
        });
    }

    pub fn get_event_stream(&self, sink: StreamSink<AudioEvent>) {
        let mut event_sink = self.event_sink.lock().unwrap();
        *event_sink = Some(sink);

        let sink_clone = self.event_sink.clone();
        let rms = self.current_rms.clone();
        self.runtime.spawn(async move {
            let mut interval = tokio::time::interval(std::time::Duration::from_millis(100));
            loop {
                interval.tick().await;
                let s = sink_clone.lock().unwrap();
                if let Some(sink) = s.as_ref() {
                    let val = f32::from_bits(rms.load(std::sync::atomic::Ordering::Relaxed));
                    let _ = sink.add(AudioEvent::AudioVolume(val));
                } else {
                    break;
                }
            }
        });
    }

    pub async fn initialize_audio(
        &self,
        host: String,
        port: u16,
        key: Vec<u8>,
        encrypt_nonce: Vec<u8>,
        decrypt_nonce: Vec<u8>,
    ) -> Result<(), String> {
        let mut key_arr = [0u8; 16];
        let mut enc_nonce_arr = [0u8; 16];
        let mut dec_nonce_arr = [0u8; 16];

        key_arr[..key.len().min(16)].copy_from_slice(&key[..key.len().min(16)]);
        enc_nonce_arr[..encrypt_nonce.len().min(16)]
            .copy_from_slice(&encrypt_nonce[..encrypt_nonce.len().min(16)]);
        dec_nonce_arr[..decrypt_nonce.len().min(16)]
            .copy_from_slice(&decrypt_nonce[..decrypt_nonce.len().min(16)]);

        let crypt_state = CryptState::new(key_arr, enc_nonce_arr, dec_nonce_arr);
        // One left over from an earlier connection must not start by itself
        self.stop_connection_test();

        let (v_tx, v_rx) = tokio::sync::mpsc::channel(32);
        let (network_tx, network_rx) = tokio::sync::mpsc::channel(100);
        let (udp_tx, udp_rx) = crossbeam_channel::bounded(100);

        {
            let mut v_guard = self.voice_cmd_tx.lock().await;
            *v_guard = Some(v_tx);
        }
        *self.voice_in.lock().unwrap() = Some(udp_tx.clone());

        let event_sink = self
            .event_sink
            .lock()
            .unwrap()
            .clone()
            .ok_or("Event sink not set".to_string())?;

        let host_clone = host.clone();
        let port_clone = port;
        let voice_events = event_sink.clone();
        let requests = event_sink.clone();

        self.runtime.spawn(async move {
            let channel = tokio::spawn(crate::mumble::net::voice::VoiceChannel::run(
                format!("{}:{}", host_clone, port_clone),
                crypt_state,
                v_rx,
                network_rx,
                udp_tx,
                move |request| {
                    use crate::mumble::net::voice::ControlRequest;
                    let _ = requests.add(match request {
                        ControlRequest::Tunnel(packet) => AudioEvent::TunnelVoice(packet),
                        ControlRequest::Resync => AudioEvent::CryptResync,
                        ControlRequest::Route { udp } => AudioEvent::VoiceRoute(udp),
                    });
                },
            ));
            // Without this channel nothing is sent or heard, so say why it ended.
            let failure = match channel.await {
                Ok(Ok(())) => return,
                Ok(Err(e)) => format!("{e:#}"),
                Err(panic) => panic.to_string(),
            };
            let _ = voice_events.add(AudioEvent::VoiceProblem(
                "voice_channel".to_string(),
                failure,
            ));
        });

        let config = self.config.lock().unwrap().clone();
        let ptt_active = self.ptt_active.clone();
        let mic_muted = self.mic_muted.clone();
        let current_rms = self.current_rms.clone();
        let input_gain = self.input_gain.clone();
        let global_volume = self.global_volume.clone();
        let vol_cmd_rx = self.vol_cmd_rx.clone();

        let rb_in = HeapRb::<f32>::new(crate::mumble::hardware::audio::CAPTURE_RING);
        let rb_out = HeapRb::<f32>::new(crate::mumble::hardware::audio::PLAYBACK_RING);
        let (prod_in, cons_in) = rb_in.split();
        let (prod_out, cons_out) = rb_out.split();

        let (in_notify_tx, in_notify_rx) = crossbeam_channel::bounded(64);
        let (out_notify_tx, out_notify_rx) = crossbeam_channel::bounded(64);

        let audio_backend = crate::mumble::hardware::audio::setup_audio(
            prod_in,
            cons_out,
            in_notify_tx.clone(),
            out_notify_tx.clone(),
            current_rms.clone(),
            input_gain.clone(),
            &config,
        )
        .map_err(|e| e.to_string())?;

        let input_rate = audio_backend.input_rate();
        let output_rate = audio_backend.output_rate();

        let (inj_tx, inj_rx) = tokio::sync::mpsc::channel(100);
        {
            let mut guard = self.debug_inject_tx.lock().await;
            *guard = Some(inj_tx);
        }

        let debug_record_tx = self.debug_record_tx.clone();

        let has_input = audio_backend.input_error().is_none();
        if let Some(reason) = audio_backend.input_error() {
            let _ = event_sink.add(AudioEvent::VoiceProblem(
                "no_microphone".to_string(),
                reason.to_string(),
            ));
        }

        let (aec_tx, aec_rx) =
            crossbeam_channel::bounded::<[f32; crate::mumble::dsp::INTERNAL_FRAME_SIZE]>(64);

        let (capture_tx, capture_rx) = crossbeam_channel::unbounded();
        let (playback_tx, playback_rx) = crossbeam_channel::unbounded();
        let links = crate::mumble::hardware::supervisor::AudioLinks {
            config: self.config.clone(),
            input_notify: in_notify_tx,
            output_notify: out_notify_tx,
            current_rms,
            input_gain,
            capture: capture_tx,
            playback: playback_tx,
            events: event_sink.clone(),
        };

        crate::mumble::dsp::spawn_encode_thread(
            cons_in,
            in_notify_rx,
            network_tx,
            ptt_active,
            mic_muted,
            input_rate,
            self.config.clone(),
            inj_rx,
            aec_rx,
            event_sink.clone(),
            self.voice_restart.clone(),
            has_input,
            capture_rx,
            self.connection_test.clone(),
        );

        let (chime_tx, chime_rx) = crossbeam_channel::bounded(8);
        *self.chimes.lock().unwrap() = Some(chime_tx);

        crate::mumble::dsp::spawn_decode_thread(
            prod_out,
            out_notify_rx,
            udp_rx,
            event_sink,
            output_rate,
            self.config.clone(),
            global_volume,
            vol_cmd_rx,
            debug_record_tx,
            aec_tx,
            playback_rx,
            chime_rx,
        );

        *self.audio.lock().unwrap() = Some(
            crate::mumble::hardware::supervisor::AudioSupervisor::spawn(audio_backend, links),
        );

        Ok(())
    }

    pub fn disconnect(&self) {
        self.stop_connection_test();
        // Closes the microphone and the speaker
        self.audio.lock().unwrap().take();
        self.voice_in.lock().unwrap().take();
        self.chimes.lock().unwrap().take();
        let v_tx_arc = self.voice_cmd_tx.clone();
        self.runtime.spawn(async move {
            let mut v_guard = v_tx_arc.lock().await;
            if let Some(tx) = v_guard.take() {
                let _ = tx
                    .send(crate::mumble::net::voice::VoiceCommand::Disconnect)
                    .await;
            }
        });
    }

    /// Voice that came over the control connection instead of UDP. An empty
    /// payload only ends what this person said.
    #[frb(sync)]
    pub fn feed_tunnelled_voice(&self, session_id: u32, payload: Vec<u8>, is_last: bool) {
        use crate::mumble::dsp::IncomingAudio;
        if let Some(voice) = IncomingAudio::received(session_id, &payload, is_last) {
            if let Some(tx) = self.voice_in.lock().unwrap().as_ref() {
                let _ = tx.try_send(voice);
            }
        }
    }

    /// How far we are with what we send, for a server that lost track.
    pub async fn encrypt_nonce(&self) -> Option<Vec<u8>> {
        let (answer, nonce) = tokio::sync::oneshot::channel();
        self.command(crate::mumble::net::voice::VoiceCommand::GetEncryptNonce(
            answer,
        ))
        .await;
        nonce.await.ok().map(|nonce| nonce.to_vec())
    }

    /// The server's answer to `CryptResync`.
    pub async fn set_decrypt_nonce(&self, nonce: Vec<u8>) {
        if let Ok(nonce) = nonce.try_into() {
            self.command(crate::mumble::net::voice::VoiceCommand::SetDecryptNonce(
                nonce,
            ))
            .await;
        }
    }

    /// The server handed out new keys while connected.
    pub async fn set_crypt_keys(
        &self,
        key: Vec<u8>,
        encrypt_nonce: Vec<u8>,
        decrypt_nonce: Vec<u8>,
    ) {
        if let (Ok(key), Ok(encrypt), Ok(decrypt)) = (
            key.try_into(),
            encrypt_nonce.try_into(),
            decrypt_nonce.try_into(),
        ) {
            self.command(crate::mumble::net::voice::VoiceCommand::UpdateCryptState(
                key, encrypt, decrypt,
            ))
            .await;
        }
    }

    async fn command(&self, command: crate::mumble::net::voice::VoiceCommand) {
        let sender = self.voice_cmd_tx.lock().await.clone();
        if let Some(sender) = sender {
            let _ = sender.send(command).await;
        }
    }

    pub fn set_config(&self, config: crate::mumble::config::MumbleConfig) {
        if let Ok(mut cfg) = self.config.lock() {
            *cfg = config.clone();
        }
    }

    pub fn set_ptt(&self, active: bool) {
        self.ptt_active
            .store(active, std::sync::atomic::Ordering::Relaxed);
    }

    /// Nothing of your voice goes out while muted, whatever the mode.
    #[frb(sync)]
    pub fn set_mic_muted(&self, muted: bool) {
        self.mic_muted
            .store(muted, std::sync::atomic::Ordering::Relaxed);
    }

    /// Records your voice for three seconds instead of sending it, then has the
    /// server send it back to you alone.
    #[frb(sync)]
    pub fn start_connection_test(&self) {
        self.connection_test
            .store(true, std::sync::atomic::Ordering::Relaxed);
    }

    #[frb(sync)]
    pub fn stop_connection_test(&self) {
        self.connection_test
            .store(false, std::sync::atomic::Ordering::Relaxed);
    }

    pub fn set_input_gain(&self, gain: f32) {
        self.input_gain
            .store(gain.to_bits(), std::sync::atomic::Ordering::Relaxed);
    }

    pub fn set_output_volume(&self, volume: f32) {
        self.global_volume
            .store(volume.to_bits(), std::sync::atomic::Ordering::Relaxed);
    }

    /// Silent while not connected.
    #[frb(sync)]
    pub fn play_chime(&self, chime: Chime) {
        if let Some(tx) = self.chimes.lock().unwrap().as_ref() {
            let _ = tx.try_send(chime);
        }
    }

    pub fn set_user_volume(&self, session_id: u32, volume: f32) {
        let _ = self.vol_cmd_tx.send((session_id, volume));
    }

    /// Rebuilds the capture processing (echo canceller, noise suppression,
    /// encoder) without reconnecting.
    pub fn restart_voice_processing(&self) {
        self.voice_restart
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    }

    pub fn set_echo_cancellation(&self, enabled: bool) {
        if let Ok(mut cfg) = self.config.lock() {
            cfg.echo_cancellation = enabled;
        }
    }
}

pub fn list_audio_input_devices() -> Vec<AudioDevice> {
    audio::list_input_devices()
}

pub fn list_audio_output_devices() -> Vec<AudioDevice> {
    audio::list_output_devices()
}
