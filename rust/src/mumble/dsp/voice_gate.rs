//! Decides what counts as speech while voice activation is on, using the
//! speech detector of the audio processing library the app already ships.

use crate::mumble::dsp::{INTERNAL_FRAME_SIZE, INTERNAL_SAMPLE_RATE};
use sonora_agc2::vad_wrapper::VoiceActivityDetectorWrapper;
use sonora_simd::detect_backend;
use std::collections::VecDeque;

/// Speech probability from which the gate opens.
const OPEN_AT: f32 = 0.8;
/// Once open, this much is enough to keep it open.
const STAY_AT: f32 = 0.5;
/// How long the gate stays open after the last speech, in 10 ms frames.
const HOLD_FRAMES: u32 = 30;
/// Audio goes out this many 10 ms frames after it was heard, so that the start
/// of a word, spoken before the detector is sure, is not cut off.
const LEAD_IN_FRAMES: usize = 6;

/// Opens on speech and closes after a pause.
#[derive(Default)]
struct SpeechHold {
    frames_left: u32,
}

impl SpeechHold {
    /// Takes the detector's answer for one frame: is the gate open?
    fn step(&mut self, probability: f32) -> bool {
        let needed = if self.frames_left > 0 {
            STAY_AT
        } else {
            OPEN_AT
        };
        self.frames_left = if probability >= needed {
            HOLD_FRAMES
        } else {
            self.frames_left.saturating_sub(1)
        };
        self.frames_left > 0
    }
}

pub struct VoiceGate {
    detector: VoiceActivityDetectorWrapper,
    hold: SpeechHold,
    delayed: VecDeque<[f32; INTERNAL_FRAME_SIZE]>,
}

impl VoiceGate {
    pub fn new() -> Self {
        Self {
            detector: VoiceActivityDetectorWrapper::new(
                detect_backend(),
                INTERNAL_SAMPLE_RATE as i32,
            ),
            hold: SpeechHold::default(),
            delayed: std::iter::repeat([0.0; INTERNAL_FRAME_SIZE])
                .take(LEAD_IN_FRAMES)
                .collect(),
        }
    }

    /// Takes the frame just heard and replaces it with the one to send now.
    /// Returns whether that one belongs to speech.
    pub fn pass(&mut self, frame: &mut [f32; INTERNAL_FRAME_SIZE]) -> bool {
        // The detector expects the value range of 16 bit samples
        let scaled = frame.map(|sample| sample * 32768.0);
        let open = self.hold.step(self.detector.analyze(&scaled));
        self.delayed.push_back(*frame);
        if let Some(earlier) = self.delayed.pop_front() {
            *frame = earlier;
        }
        open
    }

    /// Drops what was heard, so that nothing said while muted is sent later.
    pub fn forget(&mut self) {
        self.hold = SpeechHold::default();
        for frame in &mut self.delayed {
            *frame = [0.0; INTERNAL_FRAME_SIZE];
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn opens_only_on_clear_speech_and_closes_after_a_pause() {
        let mut hold = SpeechHold::default();
        assert!(!hold.step(STAY_AT));
        assert!(hold.step(OPEN_AT));

        // Quieter speech keeps it open
        assert!(hold.step(STAY_AT));
        for _ in 0..HOLD_FRAMES - 1 {
            assert!(hold.step(0.0));
        }
        assert!(!hold.step(0.0));
    }

    #[test]
    fn sends_late_and_nothing_from_before_it_forgot() {
        let mut gate = VoiceGate::new();
        for i in 0..LEAD_IN_FRAMES {
            let mut frame = [0.5; INTERNAL_FRAME_SIZE];
            gate.pass(&mut frame);
            assert_eq!(frame[0], 0.0, "frame {i} went out too early");
        }
        let mut frame = [0.25; INTERNAL_FRAME_SIZE];
        gate.pass(&mut frame);
        assert_eq!(frame[0], 0.5);

        gate.forget();
        for _ in 0..LEAD_IN_FRAMES {
            let mut frame = [0.1; INTERNAL_FRAME_SIZE];
            gate.pass(&mut frame);
            assert_eq!(frame[0], 0.0);
        }
    }
}
