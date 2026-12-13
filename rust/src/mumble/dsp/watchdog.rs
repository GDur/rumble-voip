//! Notices when you should be heard but the voice does not get through.

use std::time::{Duration, Instant};

const STALLED_AFTER: Duration = Duration::from_millis(1500);
const SUPPRESSED_AFTER_MS: u32 = 2000;
/// A pause this long ends the stretch of suppressed speech.
const PAUSE_MS: u32 = 1000;
/// Levels are judged over windows of this many 10 ms frames.
const WINDOW_FRAMES: u32 = 20;
/// Microphone level (RMS) from which we assume there is something to send.
const AUDIBLE_RMS: f32 = 0.01;
/// Speaker level above which the echo canceller may rightly mute the mic.
pub(super) const REFERENCE_RMS: f32 = 0.005;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VoiceStatus {
    /// Voice should go out but the microphone path produces no packets at all.
    NoMicAudio,
    /// Packets are produced but the network queue does not take them.
    NotSent,
    /// The microphone hears something but the processed signal is near silent,
    /// although nothing is playing that would need cancelling.
    Suppressed,
    /// Voice is flowing again after a restart of the processing.
    Recovered,
}

/// Levels of the frames processed since the last check.
#[derive(Debug, Clone, Copy, Default)]
pub struct Levels {
    pub input_rms: f32,
    pub output_rms: f32,
    /// What the speaker played (the echo canceller's reference).
    pub reference_rms: f32,
    pub frames: u32,
}

#[derive(Default)]
pub struct VoiceWatchdog {
    last_produced: Option<Instant>,
    last_sent: Option<Instant>,
    window: Levels,
    suppressed_ms: u32,
    quiet_ms: u32,
    reported: bool,
    await_recovery: bool,
}

impl VoiceWatchdog {
    /// Call after the voice processing was restarted.
    pub fn restarted(&mut self) {
        *self = Self {
            await_recovery: true,
            ..Self::default()
        };
    }

    /// `produced`/`sent`: packets encoded and packets accepted by the network
    /// queue since the last call.
    pub fn update(
        &mut self,
        now: Instant,
        talking: bool,
        produced: usize,
        sent: usize,
        levels: Levels,
    ) -> Option<VoiceStatus> {
        if !talking {
            *self = Self {
                await_recovery: self.await_recovery,
                suppressed_ms: 0,
                ..Self::default()
            };
            return None;
        }

        let last_produced = *self.last_produced.get_or_insert(now);
        let last_sent = *self.last_sent.get_or_insert(now);
        if produced > 0 {
            self.last_produced = Some(now);
        }
        if sent > 0 {
            self.last_sent = Some(now);
        }

        if let Some(window) = self.add_to_window(levels) {
            let ms = window.frames * 10;
            if window.input_rms <= AUDIBLE_RMS {
                self.quiet_ms += ms;
                if self.quiet_ms >= PAUSE_MS {
                    self.suppressed_ms = 0;
                }
            } else {
                self.quiet_ms = 0;
                if window.output_rms >= window.input_rms * 0.2 {
                    self.suppressed_ms = 0;
                    if self.await_recovery && sent > 0 {
                        self.await_recovery = false;
                        return Some(VoiceStatus::Recovered);
                    }
                } else if window.output_rms < window.input_rms * 0.05
                    && window.reference_rms < REFERENCE_RMS
                {
                    self.suppressed_ms += ms;
                }
            }
        }

        if self.reported {
            return None;
        }
        let status = if produced == 0 && now.duration_since(last_produced) >= STALLED_AFTER {
            VoiceStatus::NoMicAudio
        } else if sent == 0 && now.duration_since(last_sent) >= STALLED_AFTER {
            VoiceStatus::NotSent
        } else if self.suppressed_ms >= SUPPRESSED_AFTER_MS {
            VoiceStatus::Suppressed
        } else {
            return None;
        };
        self.reported = true;
        Some(status)
    }

    /// Collects levels until a full window is available.
    fn add_to_window(&mut self, add: Levels) -> Option<Levels> {
        let total = self.window.frames + add.frames;
        if total == 0 {
            return None;
        }
        let mix = |a: f32, b: f32| {
            ((a * a * self.window.frames as f32 + b * b * add.frames as f32) / total as f32).sqrt()
        };
        let merged = Levels {
            input_rms: mix(self.window.input_rms, add.input_rms),
            output_rms: mix(self.window.output_rms, add.output_rms),
            reference_rms: mix(self.window.reference_rms, add.reference_rms),
            frames: total,
        };
        if total < WINDOW_FRAMES {
            self.window = merged;
            return None;
        }
        self.window = Levels::default();
        Some(merged)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn levels(input_rms: f32, output_rms: f32, reference_rms: f32) -> Levels {
        Levels {
            input_rms,
            output_rms,
            reference_rms,
            frames: 10,
        }
    }

    fn at(start: Instant, ms: u64) -> Instant {
        start + Duration::from_millis(ms)
    }

    /// Feeds `ticks` of 100 ms and returns the first report.
    fn run(dog: &mut VoiceWatchdog, ticks: u64, sent: usize, l: Levels) -> Option<VoiceStatus> {
        let t = Instant::now();
        (0..ticks).find_map(|i| dog.update(at(t, i * 100), true, 10, sent, l))
    }

    #[test]
    fn reports_dead_microphone_once() {
        let mut dog = VoiceWatchdog::default();
        let t = Instant::now();
        let none = Levels::default();
        assert_eq!(dog.update(t, true, 0, 0, none), None);
        assert_eq!(
            dog.update(at(t, 1600), true, 0, 0, none),
            Some(VoiceStatus::NoMicAudio)
        );
        assert_eq!(dog.update(at(t, 3000), true, 0, 0, none), None);
    }

    #[test]
    fn reports_a_blocked_network_queue() {
        let mut dog = VoiceWatchdog::default();
        let got = run(&mut dog, 30, 0, levels(0.1, 0.2, 0.0));
        assert_eq!(got, Some(VoiceStatus::NotSent));
    }

    #[test]
    fn reports_suppressed_voice_then_recovery() {
        let mut dog = VoiceWatchdog::default();
        let got = run(&mut dog, 30, 10, levels(0.1, 0.001, 0.0));
        assert_eq!(got, Some(VoiceStatus::Suppressed));

        dog.restarted();
        let got = run(&mut dog, 5, 10, levels(0.1, 0.2, 0.0));
        assert_eq!(got, Some(VoiceStatus::Recovered));
    }

    #[test]
    fn cancelling_the_speaker_is_not_a_problem() {
        let mut dog = VoiceWatchdog::default();
        assert_eq!(run(&mut dog, 100, 10, levels(0.1, 0.001, 0.1)), None);
    }

    #[test]
    fn silence_and_normal_talking_are_fine() {
        let mut dog = VoiceWatchdog::default();
        assert_eq!(run(&mut dog, 100, 10, levels(0.001, 0.0, 0.0)), None);
        assert_eq!(run(&mut dog, 100, 10, levels(0.1, 0.2, 0.0)), None);
    }
}
