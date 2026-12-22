//! Keeps the audio streams of a connection on the devices they belong to.

use crate::api::client::AudioEvent;
use crate::mumble::config::MumbleConfig;
use crate::mumble::dsp::{CaptureInput, PlaybackOutput};
use crate::mumble::hardware::audio::{setup_audio, AudioBackend, CAPTURE_RING, PLAYBACK_RING};
use crossbeam_channel::{Receiver, RecvTimeoutError, Sender};
use ringbuf::traits::Split;
use ringbuf::HeapRb;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// How often to look for a changed device or setting.
const CHECK_EVERY: Duration = Duration::from_secs(1);
/// A microphone that was just plugged in may need a moment before it opens.
const MIC_ATTEMPTS: u32 = 5;

/// What a new pair of streams has to be connected to.
pub struct AudioLinks {
    pub config: Arc<Mutex<MumbleConfig>>,
    pub input_notify: Sender<()>,
    pub output_notify: Sender<()>,
    pub current_rms: Arc<AtomicU32>,
    pub input_gain: Arc<AtomicU32>,
    pub capture: Sender<CaptureInput>,
    pub playback: Sender<PlaybackOutput>,
    pub events: crate::frb_generated::StreamSink<AudioEvent>,
}

/// Closes the streams when dropped.
pub struct AudioSupervisor {
    _stop: Sender<()>,
}

impl AudioSupervisor {
    pub fn spawn(backend: AudioBackend, links: AudioLinks) -> Self {
        let (stop, stopped) = crossbeam_channel::bounded(0);
        std::thread::spawn(move || run(backend, links, stopped));
        Self { _stop: stop }
    }
}

fn run(mut backend: AudioBackend, links: AudioLinks, stopped: Receiver<()>) {
    let mut mic_failures = 0;
    // Until the sender is dropped: the connection is over then.
    while stopped.recv_timeout(CHECK_EVERY) == Err(RecvTimeoutError::Timeout) {
        let config = links.config.lock().unwrap().clone();
        if !backend.is_outdated(&config) {
            continue;
        }

        let (prod_in, cons_in) = HeapRb::<f32>::new(CAPTURE_RING).split();
        let (prod_out, cons_out) = HeapRb::<f32>::new(PLAYBACK_RING).split();
        let new = match setup_audio(
            prod_in,
            cons_out,
            links.input_notify.clone(),
            links.output_notify.clone(),
            links.current_rms.clone(),
            links.input_gain.clone(),
            &config,
        ) {
            Ok(new) => new,
            // The old streams stay; try again on the next round.
            Err(e) => {
                eprintln!("Reopening audio failed: {e:#}");
                continue;
            }
        };

        let had_mic = backend.input_error().is_none();
        let has_mic = new.input_error().is_none();
        if had_mic && !has_mic && mic_failures < MIC_ATTEMPTS {
            mic_failures += 1;
            continue;
        }
        mic_failures = 0;

        let _ = links.capture.send(CaptureInput {
            samples: cons_in,
            rate: new.input_rate(),
            has_input: has_mic,
        });
        let _ = links.playback.send(PlaybackOutput {
            samples: prod_out,
            rate: new.output_rate(),
        });
        let (kind, details) = match new.input_error() {
            Some(reason) => {
                links.current_rms.store(0.0f32.to_bits(), Ordering::Relaxed);
                ("no_microphone", reason.to_string())
            }
            None => ("microphone_opened", String::new()),
        };
        let _ = links
            .events
            .add(AudioEvent::VoiceProblem(kind.to_string(), details));
        backend = new;
    }
}
