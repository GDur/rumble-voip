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
/// Once open, the level may drop to this share of the minimum (6 dB below it),
/// so that the quiet end of a sentence gets through, but a voice from the
/// background does not hold the gate open.
const STAY_LEVEL: f32 = 0.5;
/// How much of its loudness is left 10 ms later. The detector is a little slow,
/// so it is asked about speech that was loud a moment ago.
const LOUDNESS_DECAY: f32 = 0.9;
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
    /// Takes the detector's answer and the loudness for one frame: is the gate
    /// open? A minimum level of 0 leaves it to the detector.
    fn step(&mut self, probability: f32, loudness: f32, min_level: f32) -> bool {
        let (needed, level) = if self.frames_left > 0 {
            (STAY_AT, min_level * STAY_LEVEL)
        } else {
            (OPEN_AT, min_level)
        };
        self.frames_left = if probability >= needed && loudness >= level {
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
    loudness: f32,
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
            loudness: 0.0,
            delayed: std::iter::repeat([0.0; INTERNAL_FRAME_SIZE])
                .take(LEAD_IN_FRAMES)
                .collect(),
        }
    }

    /// Takes the frame just heard and replaces it with the one to send now.
    /// Returns whether that one belongs to speech. `level` is how loud the
    /// microphone itself was, before processing evened it out.
    pub fn pass(
        &mut self,
        frame: &mut [f32; INTERNAL_FRAME_SIZE],
        level: f32,
        min_level: f32,
    ) -> bool {
        // The detector expects the value range of 16 bit samples
        let scaled = frame.map(|sample| sample * 32768.0);
        self.loudness = level.max(self.loudness * LOUDNESS_DECAY);
        let probability = self.detector.analyze(&scaled);
        let open = self.hold.step(probability, self.loudness, min_level);
        self.delayed.push_back(*frame);
        if let Some(earlier) = self.delayed.pop_front() {
            *frame = earlier;
        }
        open
    }

    /// Drops what was heard, so that nothing said while muted is sent later.
    pub fn forget(&mut self) {
        self.hold = SpeechHold::default();
        self.loudness = 0.0;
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
        assert!(!hold.step(STAY_AT, 0.0, 0.0));
        assert!(hold.step(OPEN_AT, 0.0, 0.0));

        // Quieter speech keeps it open
        assert!(hold.step(STAY_AT, 0.0, 0.0));
        for _ in 0..HOLD_FRAMES - 1 {
            assert!(hold.step(0.0, 0.0, 0.0));
        }
        assert!(!hold.step(0.0, 0.0, 0.0));
    }

    #[test]
    fn speech_under_the_minimum_level_neither_opens_nor_holds_it() {
        let min = 0.1;
        let mut hold = SpeechHold::default();
        assert!(!hold.step(1.0, 0.09, min));
        assert!(hold.step(1.0, 0.1, min));

        // A sentence trailing off stays in
        for _ in 0..HOLD_FRAMES * 2 {
            assert!(hold.step(1.0, 0.05, min));
        }
        // Someone talking far behind it does not keep the gate open
        for _ in 0..HOLD_FRAMES - 1 {
            assert!(hold.step(1.0, 0.02, min));
        }
        assert!(!hold.step(1.0, 0.02, min));
    }

    #[test]
    fn sends_late_and_nothing_from_before_it_forgot() {
        let mut gate = VoiceGate::new();
        for i in 0..LEAD_IN_FRAMES {
            let mut frame = [0.5; INTERNAL_FRAME_SIZE];
            gate.pass(&mut frame, 0.0, 0.0);
            assert_eq!(frame[0], 0.0, "frame {i} went out too early");
        }
        let mut frame = [0.25; INTERNAL_FRAME_SIZE];
        gate.pass(&mut frame, 0.0, 0.0);
        assert_eq!(frame[0], 0.5);

        gate.forget();
        for _ in 0..LEAD_IN_FRAMES {
            let mut frame = [0.1; INTERNAL_FRAME_SIZE];
            gate.pass(&mut frame, 0.0, 0.0);
            assert_eq!(frame[0], 0.0);
        }
    }
}
