//! Numbers for the echo readout: what the speaker played, what the microphone
//! heard and what is left of it after processing.

use crate::api::client::EchoReading;
use crate::mumble::dsp::capture::CapturePipeline;
use crate::mumble::dsp::watchdog::{Levels, REFERENCE_RMS};

/// A reading covers this many 10 ms frames.
const WINDOW_FRAMES: u32 = 50;

/// Adds up the levels of the capture passes until a reading is due.
#[derive(Default)]
pub struct EchoMeter {
    speaker: f32,
    mic: f32,
    outgoing: f32,
    frames: u32,
}

impl EchoMeter {
    /// Returns the levels of the whole window once it is full.
    pub fn add(&mut self, levels: Levels) -> Option<Levels> {
        let frames = levels.frames as f32;
        self.speaker += levels.reference_rms * levels.reference_rms * frames;
        self.mic += levels.input_rms * levels.input_rms * frames;
        self.outgoing += levels.output_rms * levels.output_rms * frames;
        self.frames += levels.frames;
        if self.frames < WINDOW_FRAMES {
            return None;
        }
        let rms = |sum: f32| (sum / self.frames as f32).sqrt();
        let window = Levels {
            input_rms: rms(self.mic),
            output_rms: rms(self.outgoing),
            reference_rms: rms(self.speaker),
            frames: self.frames,
        };
        *self = Self::default();
        Some(window)
    }
}

fn dbfs(rms: f32) -> f32 {
    (20.0 * rms.log10()).max(-90.0)
}

pub fn reading(
    window: Levels,
    aec: bool,
    pipeline: &CapturePipeline,
    queue_ms: u32,
) -> EchoReading {
    let speaker_active = window.reference_rms >= REFERENCE_RMS;
    // Without something to cancel the estimates say nothing
    let (delay_ms, filter_db) = if aec && speaker_active {
        pipeline.echo_estimates()
    } else {
        (None, None)
    };
    EchoReading {
        aec,
        speaker_db: dbfs(window.reference_rms),
        mic_db: dbfs(window.input_rms),
        outgoing_db: dbfs(window.output_rms),
        speaker_active,
        delay_ms,
        filter_db,
        queue_ms,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mumble::config::MumbleConfig;
    use crate::mumble::dsp::INTERNAL_FRAME_SIZE;

    type Frame = [f32; INTERNAL_FRAME_SIZE];

    /// Something like speech: bursts of noise of changing loudness with pauses.
    fn far_end(count: usize) -> Vec<Frame> {
        let mut seed = 0x2545_f491_u32;
        (0..count)
            .map(|i| {
                let loudness = [0.25, 0.1, 0.18, 0.3, 0.07][(i / 40) % 5];
                let mut frame = [0.0; INTERNAL_FRAME_SIZE];
                if i % 40 < 30 {
                    for sample in frame.iter_mut() {
                        seed ^= seed << 13;
                        seed ^= seed >> 17;
                        seed ^= seed << 5;
                        *sample = (seed as f32 / u32::MAX as f32 - 0.5) * 2.0 * loudness;
                    }
                }
                frame
            })
            .collect()
    }

    /// Plays 10 s where the microphone hears only the speaker, 100 ms later and
    /// half as loud. Returns the readings of the last 4 s.
    fn echo_only(aec: bool) -> Vec<EchoReading> {
        let config = MumbleConfig {
            echo_cancellation: aec,
            ..MumbleConfig::default()
        };
        let mut pipeline = CapturePipeline::new(48000, &config);
        let mut meter = EchoMeter::default();
        let (tx, rx) = crossbeam_channel::bounded::<Frame>(64);
        let far = far_end(1000);
        let mut readings = Vec::new();
        for (i, frame) in far.iter().enumerate() {
            tx.send(*frame).unwrap();
            let echo = if i >= 10 {
                far[i - 10].map(|s| s * 0.5)
            } else {
                [0.0; INTERNAL_FRAME_SIZE]
            };
            pipeline.push_pcm(&echo);
            pipeline.process(false, &rx);
            if let Some(window) = meter.add(pipeline.take_levels()) {
                readings.push(reading(window, aec, &pipeline, 0));
            }
        }
        readings.split_off(readings.len() - 8)
    }

    fn mean(readings: &[EchoReading], value: impl Fn(&EchoReading) -> f32) -> f32 {
        readings.iter().map(value).sum::<f32>() / readings.len() as f32
    }

    #[test]
    fn shows_less_going_out_with_the_canceller_on() {
        let off = echo_only(false);
        let on = echo_only(true);
        let outgoing_off = mean(&off, |r| r.outgoing_db);
        let outgoing_on = mean(&on, |r| r.outgoing_db);
        println!(
            "speaker {:.1} mic {:.1} | outgoing: off {outgoing_off:.1}, on {outgoing_on:.1} | estimates {:?} {:?}",
            mean(&on, |r| r.speaker_db),
            mean(&on, |r| r.mic_db),
            on.last().unwrap().delay_ms,
            on.last().unwrap().filter_db,
        );

        assert!(off.iter().all(|r| r.speaker_active && r.delay_ms.is_none()));
        assert!(on.iter().all(|r| r.speaker_active && r.delay_ms.is_some()));
        assert!(outgoing_off - outgoing_on > 15.0);
    }

    #[test]
    fn silence_reads_as_the_floor() {
        let mut meter = EchoMeter::default();
        let quiet = Levels {
            frames: WINDOW_FRAMES,
            ..Levels::default()
        };
        let window = meter.add(quiet).unwrap();
        let pipeline = CapturePipeline::new(48000, &MumbleConfig::default());
        let silent = reading(window, true, &pipeline, 30);
        assert_eq!(silent.speaker_db, -90.0);
        assert_eq!(silent.outgoing_db, -90.0);
        assert!(!silent.speaker_active && silent.delay_ms.is_none());
        assert_eq!(silent.queue_ms, 30);
    }
}
