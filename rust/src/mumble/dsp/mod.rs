pub mod capture;
pub mod chime;
pub mod echo_meter;
pub mod loopback;
pub mod playback;
pub mod user_stream;
pub mod voice_gate;
pub mod watchdog;

use crate::api::client::AudioEvent;
use crate::mumble::config::{MumbleConfig, RbConsumer, RbProducer, TransmissionMode};
use crate::mumble::dsp::capture::CapturePipeline;
use crate::mumble::dsp::echo_meter::EchoMeter;
use crate::mumble::dsp::loopback::Loopback;
use crate::mumble::dsp::playback::PlaybackMixer;
use crate::mumble::dsp::watchdog::{VoiceStatus, VoiceWatchdog};
use crossbeam_channel::{select, Receiver, RecvTimeoutError};
use ringbuf::traits::{Consumer, Observer, Producer};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// Internally and on the wire the sample rate is always 48khz
pub const INTERNAL_SAMPLE_RATE: u32 = 48000;

/// For internal processing the frame size is always 10ms. Can be different on the wire.
pub const INTERNAL_FRAME_MS: u32 = 10;
pub const INTERNAL_FRAME_SIZE: usize = (INTERNAL_SAMPLE_RATE * INTERNAL_FRAME_MS / 1000) as usize;

pub const MAX_PACKET_MS: u32 = 40; // Mumble uses 60
pub const MAX_OPUS_TARGET_BITRATE: u32 = 192000;

/// According to the OPUS spec 1275 is the maximum supported, the encoder must respect this and will adapt.
pub const MAX_OPUS_PACKET_SIZE: usize = 1275;

/// Maximum number of samples in an opus packet (48kHz * 40ms / 1000 = 1920 samples).
pub const MAX_PACKET_SAMPLES: usize = INTERNAL_SAMPLE_RATE as usize * MAX_PACKET_MS as usize / 1000;

/// The voice target that makes the server send your voice back to you alone.
pub const SERVER_LOOPBACK: u8 = 31;

#[derive(Debug, Clone)]
pub struct AudioPacket {
    payload: heapless::Vec<u8, MAX_OPUS_PACKET_SIZE>,
    is_last: bool,
    /// Who the server passes it on to, 0 for your channel.
    target: u8,
}

impl AudioPacket {
    pub fn new(payload: heapless::Vec<u8, MAX_OPUS_PACKET_SIZE>, is_last: bool) -> Self {
        Self {
            payload,
            is_last,
            target: 0,
        }
    }

    pub fn for_loopback(mut self) -> Self {
        self.target = SERVER_LOOPBACK;
        self
    }

    pub fn target(&self) -> u8 {
        self.target
    }

    pub fn payload(&self) -> &[u8] {
        &self.payload
    }

    pub fn is_last(&self) -> bool {
        self.is_last
    }
}

#[derive(Debug)]
pub struct IncomingAudio {
    session_id: u32,
    packet: AudioPacket,
}

impl IncomingAudio {
    pub fn new(session_id: u32, packet: AudioPacket) -> Self {
        Self { session_id, packet }
    }

    /// Voice as it came from the network. None if it is longer than Opus allows.
    pub fn received(session_id: u32, opus: &[u8], is_last: bool) -> Option<Self> {
        let payload = heapless::Vec::from_slice(opus).ok()?;
        Some(Self::new(session_id, AudioPacket::new(payload, is_last)))
    }

    pub fn session_id(&self) -> u32 {
        self.session_id
    }

    pub fn packet(&self) -> &AudioPacket {
        &self.packet
    }

    pub fn into_packet(self) -> AudioPacket {
        self.packet
    }
}

/// A microphone stream that replaces the one before.
pub struct CaptureInput {
    pub samples: RbConsumer,
    pub rate: u32,
    pub has_input: bool,
}

/// A speaker stream that replaces the one before.
pub struct PlaybackOutput {
    pub samples: RbProducer,
    pub rate: u32,
}

pub fn spawn_encode_thread(
    mut cons_in: RbConsumer,
    input_notify: Receiver<()>,
    network_tx: tokio::sync::mpsc::Sender<AudioPacket>,
    ptt_active: Arc<AtomicBool>,
    mic_muted: Arc<AtomicBool>,
    mut input_rate: u32,
    config_arc: Arc<std::sync::Mutex<MumbleConfig>>,
    mut debug_inject_rx: tokio::sync::mpsc::Receiver<Vec<f32>>,
    aec_rx: Receiver<[f32; INTERNAL_FRAME_SIZE]>,
    event_sink: crate::frb_generated::StreamSink<AudioEvent>,
    restart_generation: Arc<AtomicU32>,
    mut has_input: bool,
    reopened: Receiver<CaptureInput>,
    test_asked: Arc<AtomicBool>,
) {
    std::thread::spawn(move || {
        let initial_config = config_arc.lock().unwrap().clone();
        let mut pipeline = CapturePipeline::new(input_rate, &initial_config);
        let mut was_sending = false;
        let mut last_aec = initial_config.echo_cancellation_active();

        let mut watchdog = VoiceWatchdog::default();
        let mut meter = EchoMeter::default();
        let mut loopback = Loopback::default();
        let mut seen_generation = restart_generation.load(Ordering::Relaxed);

        loop {
            // Time out so a dead input stream is still noticed by the watchdog.
            match input_notify.recv_timeout(Duration::from_millis(500)) {
                Ok(()) | Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break,
            }

            // The user asked to restart the voice processing (AEC & co).
            let generation = restart_generation.load(Ordering::Relaxed);
            if generation != seen_generation {
                seen_generation = generation;
                let config = config_arc.lock().unwrap().clone();
                last_aec = config.echo_cancellation_active();
                pipeline = CapturePipeline::new(input_rate, &config);
                while aec_rx.try_recv().is_ok() {}
                watchdog.restarted();
            }

            // The microphone was opened again, maybe as another device.
            if let Some(new) = reopened.try_iter().last() {
                cons_in = new.samples;
                input_rate = new.rate;
                has_input = new.has_input;
                let config = config_arc.lock().unwrap().clone();
                last_aec = config.echo_cancellation_active();
                pipeline = CapturePipeline::new(input_rate, &config);
                while aec_rx.try_recv().is_ok() {}
                // What was heard of the old device says nothing about this one
                watchdog = VoiceWatchdog::default();
                meter = EchoMeter::default();
            }

            let mut tmp = [0.0; 2048];
            while cons_in.occupied_len() > 0 {
                let popped = cons_in.pop_slice(&mut tmp);
                pipeline.push_pcm(&tmp[..popped]);
            }

            // Sync AEC configuration
            let current_aec = config_arc.lock().unwrap().echo_cancellation_active();
            if current_aec != last_aec {
                pipeline.set_echo_cancellation(current_aec);
                last_aec = current_aec;
                // One reading should not mix both settings
                meter = EchoMeter::default();
            }

            // Also process injected debug samples
            while let Ok(samples) = debug_inject_rx.try_recv() {
                pipeline.push_pcm(&samples);
            }

            let (mode, min_level, packet_ms) = {
                let config = config_arc.lock().unwrap();
                pipeline.set_encoding(
                    config.outgoing_audio_bitrate,
                    config.outgoing_audio_ms_per_packet,
                );
                (
                    config.transmission_mode,
                    config.voice_min_level(),
                    config.outgoing_audio_ms_per_packet,
                )
            };

            // The connection test was asked for, or called off (muting does)
            let muted = mic_muted.load(Ordering::Relaxed);
            if muted {
                test_asked.store(false, Ordering::Relaxed);
            }
            let asked = test_asked.load(Ordering::Relaxed);
            if asked && !loopback.active() {
                loopback.start(Instant::now());
                pipeline.reset_encoder();
            } else if !asked && loopback.active() {
                if let Some(end) = loopback.cancel() {
                    let _ = network_tx.try_send(end);
                }
            }

            pipeline.set_voice_min_level(min_level);
            // A test records all there is, speech or not
            pipeline.set_voice_activation(
                mode == TransmissionMode::VoiceActivity && !loopback.active(),
            );
            let wanted = match mode {
                TransmissionMode::PushToTalk => ptt_active.load(Ordering::Relaxed),
                TransmissionMode::VoiceActivity | TransmissionMode::Continuous => true,
            };
            // Nothing of your voice reaches the channel during a test
            let send_voice = wanted && !muted && !loopback.active();
            let encode = send_voice || loopback.recording();

            // Even if not sending, we still process the capture data to keep AEC
            // synced and consume any pending reference frames. A panic in there
            // must not silently end this thread: rebuild and report instead.
            let processed = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                pipeline.process(encode, &aec_rx)
            }));
            let packets = match processed {
                Ok(packets) => packets,
                Err(panic) => {
                    let reason = panic
                        .downcast_ref::<String>()
                        .cloned()
                        .or_else(|| panic.downcast_ref::<&str>().map(|s| s.to_string()))
                        .unwrap_or_default();
                    let config = config_arc.lock().unwrap().clone();
                    pipeline = CapturePipeline::new(input_rate, &config);
                    let _ = event_sink.add(AudioEvent::VoiceProblem(
                        "crashed".to_string(),
                        format!("aec={} panic={reason}", config.echo_cancellation_active()),
                    ));
                    continue;
                }
            };

            let count = packets.len();
            let mut sent = 0;
            for packet in packets {
                if loopback.recording() {
                    loopback.record(packet);
                } else if network_tx.try_send(packet).is_ok() {
                    sent += 1;
                }
            }

            let sending = send_voice && pipeline.is_sending();
            if sending != was_sending {
                was_sending = sending;
                if !sending {
                    // Send an empty packet to signal end of transmission.
                    let _ = network_tx.try_send(AudioPacket::new(heapless::Vec::new(), true));
                    // Reset encoder state for a fresh start next time
                    pipeline.reset_encoder();
                }
                let _ = event_sink.add(AudioEvent::Transmitting(sending));
            }

            // After the end of what went to the channel, if any
            if loopback.active() {
                let packet_time = Duration::from_millis(u64::from(packet_ms));
                for packet in loopback.due(Instant::now(), packet_time) {
                    let _ = network_tx.try_send(packet);
                }
                if !loopback.active() {
                    test_asked.store(false, Ordering::Relaxed);
                }
            }

            let levels = pipeline.take_levels();
            if let Some(window) = meter.add(levels) {
                let queue_ms = aec_rx.len() as u32 * 10;
                let _ = event_sink.add(AudioEvent::EchoLevels(echo_meter::reading(
                    window, last_aec, &pipeline, queue_ms,
                )));
            }
            // Without a microphone, silence is expected and already reported.
            // While speech decides, silence is no fault: only check what it let through.
            let expected = match mode {
                TransmissionMode::VoiceActivity => sending,
                TransmissionMode::PushToTalk | TransmissionMode::Continuous => send_voice,
            };
            let status = has_input
                .then(|| watchdog.update(Instant::now(), expected, count, sent, levels))
                .flatten();
            if let Some(status) = status {
                let kind = match status {
                    VoiceStatus::NoMicAudio => "no_mic_audio",
                    VoiceStatus::NotSent => "not_sent",
                    VoiceStatus::Suppressed => "suppressed",
                    VoiceStatus::Recovered => "recovered",
                };
                let details = format!(
                    "aec={last_aec} input_rms={:.4} output_rms={:.4} reference_rms={:.4} \
                     packets={count} sent={sent} input_rate={input_rate} aec_queue={} \
                     voice_channel_closed={}",
                    levels.input_rms,
                    levels.output_rms,
                    levels.reference_rms,
                    aec_rx.len(),
                    network_tx.is_closed()
                );
                let _ = event_sink.add(AudioEvent::VoiceProblem(kind.to_string(), details));
            }
        }
    });
}

pub fn spawn_decode_thread(
    mut prod_out: RbProducer,
    output_notify: Receiver<()>,
    udp_rx: Receiver<IncomingAudio>,
    event_sink: crate::frb_generated::StreamSink<AudioEvent>,
    mut output_rate: u32,
    config_arc: Arc<std::sync::Mutex<MumbleConfig>>,
    global_volume: Arc<AtomicU32>,
    vol_cmd_rx: Receiver<(u32, f32)>, // (session_id, volume)
    debug_record_tx: Arc<tokio::sync::Mutex<Option<tokio::sync::mpsc::Sender<Vec<f32>>>>>,
    aec_tx: crossbeam_channel::Sender<[f32; INTERNAL_FRAME_SIZE]>,
    reopened: Receiver<PlaybackOutput>,
    chime_rx: Receiver<chime::Chime>,
) {
    std::thread::spawn(move || {
        let initial_config = config_arc.lock().unwrap().clone();
        let mut mixer = PlaybackMixer::new(output_rate, &initial_config, global_volume);

        let _runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();

        loop {
            select! {
                recv(vol_cmd_rx) -> msg => {
                    if let Ok((sid, vol)) = msg {
                        mixer.set_user_volume(sid, vol);
                    }
                }
                recv(udp_rx) -> msg => {
                    if let Ok(incoming) = msg {
                        let sid = incoming.session_id();
                        let packet = incoming.into_packet();
                        let is_last = packet.is_last();
                        let is_empty = packet.payload().is_empty();

                        let user = mixer.get_or_insert_user(sid);
                        user.update_last_packet_time();

                        // Track user talking state.
                        if !user.is_talking() && !is_empty {
                            user.set_talking(true);
                            let _ = event_sink.add(AudioEvent::UserTalking(sid, true));
                        }

                        // Push audio packet to user stream if not empty.
                        if !is_empty {
                            user.push_packet(packet);
                        }

                        // Stop talking state if signalled by the network packet.
                        if is_last {
                            user.set_talking(false);
                            let _ = event_sink.add(AudioEvent::UserTalking(sid, false));
                        }
                    } else {
                        break;
                    }
                }
                recv(chime_rx) -> msg => {
                    let Ok(chime) = msg else { break };
                    mixer.chimes.start(chime);
                }
                recv(reopened) -> msg => {
                    let Ok(new) = msg else { break };
                    prod_out = new.samples;
                    output_rate = new.rate;
                    // Keeps the users and how loud each of them is set
                    mixer.set_output_rate(output_rate);
                }
                recv(output_notify) -> msg => {
                    if msg.is_err() { break; }

                    let jitter_ms = config_arc.lock().unwrap().incoming_jitter_buffer_ms;
                    let target_latency_samples =
                        (output_rate as f32 * (jitter_ms as f32 / 1000.0)) as usize;

                    // Fill the output ring buffer until target latency is reached.
                    while prod_out.occupied_len() < target_latency_samples {
                        let (frame, aec_frame) = mixer.mix_frame_with_aec(&event_sink);

                        // Send reference frame to AEC
                        let _ = aec_tx.try_send(aec_frame);

                        // Debug recording: send a copy of the frame to the sink
                        if let Ok(guard) = debug_record_tx.try_lock() {
                            if let Some(tx) = guard.as_ref() {
                                let _ = tx.try_send(frame.to_vec());
                            }
                        }

                        let _ = prod_out.push_slice(frame);

                        // Break if there's not enough space for another full frame.
                        if prod_out.vacant_len() < mixer.output_samples_per_frame() {
                            break;
                        }
                    }
                }
            }
        }
    });
}
