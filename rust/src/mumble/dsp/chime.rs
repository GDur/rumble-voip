use crate::mumble::dsp::{INTERNAL_FRAME_SIZE, INTERNAL_SAMPLE_RATE};
use std::f32::consts::TAU;

/// Short sounds of the app itself. They are mixed into what you hear, so they
/// come from the speaker you chose and the echo canceller knows them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Chime {
    /// Someone came into your channel
    Joined,
    /// Someone left your channel
    Left,
    Message,
    /// Your microphone or what you hear was switched off
    SwitchedOff,
    SwitchedOn,
}

/// Loud enough next to speech, quiet enough for the night
const LEVEL: f32 = 0.12;
const FADE_IN_S: f32 = 0.004;

impl Chime {
    /// Notes as (Hz, start in s)
    fn notes(self) -> [(f32, f32); 2] {
        match self {
            Chime::Joined => [(523.25, 0.0), (783.99, 0.09)],
            Chime::Left => [(783.99, 0.0), (523.25, 0.09)],
            Chime::Message => [(1046.5, 0.0), (1318.5, 0.06)],
            Chime::SwitchedOff => [(440.0, 0.0), (329.63, 0.07)],
            Chime::SwitchedOn => [(329.63, 0.0), (440.0, 0.07)],
        }
    }

    const LENGTH_S: f32 = 0.35;

    fn render(self) -> Vec<f32> {
        let rate = INTERNAL_SAMPLE_RATE as f32;
        (0..(Self::LENGTH_S * rate) as usize)
            .map(|i| {
                let now = i as f32 / rate;
                let sound: f32 = self
                    .notes()
                    .iter()
                    .filter(|(_, start)| now >= *start)
                    .map(|(hz, start)| {
                        let t = now - start;
                        (TAU * hz * t).sin() * (t / FADE_IN_S).min(1.0) * (-t * 18.0).exp()
                    })
                    .sum();
                // Down to nothing at the end, or it clicks
                let left = (Self::LENGTH_S - now) / Self::LENGTH_S;
                sound * left * LEVEL
            })
            .collect()
    }
}

#[derive(Default)]
pub struct ChimePlayer {
    playing: Vec<(Chime, Vec<f32>)>,
}

impl ChimePlayer {
    /// Does nothing while the same one still sounds: ten people who are moved
    /// into your channel are not ten times as loud.
    pub fn start(&mut self, chime: Chime) {
        if self.playing.iter().all(|(other, _)| *other != chime) {
            self.playing.push((chime, chime.render()));
        }
    }

    /// Adds the next frame. False if there was nothing to add.
    pub fn mix_into(&mut self, frame: &mut [f32; INTERNAL_FRAME_SIZE]) -> bool {
        let any = !self.playing.is_empty();
        for (_, samples) in &mut self.playing {
            let len = samples.len().min(frame.len());
            for (out, sample) in frame.iter_mut().zip(samples.drain(..len)) {
                *out += sample;
            }
        }
        self.playing.retain(|(_, samples)| !samples.is_empty());
        any
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn play(player: &mut ChimePlayer) -> Vec<f32> {
        let mut heard = Vec::new();
        loop {
            let mut frame = [0.0; INTERNAL_FRAME_SIZE];
            if !player.mix_into(&mut frame) {
                return heard;
            }
            heard.extend(frame);
        }
    }

    fn peak(samples: &[f32]) -> f32 {
        samples.iter().fold(0.0, |max, s| max.max(s.abs()))
    }

    #[test]
    fn sounds_once_softly_and_without_a_click() {
        for chime in [
            Chime::Joined,
            Chime::Left,
            Chime::Message,
            Chime::SwitchedOff,
            Chime::SwitchedOn,
        ] {
            let mut player = ChimePlayer::default();
            player.start(chime);
            let heard = play(&mut player);
            let peak = peak(&heard);
            assert!((0.05..0.25).contains(&peak), "{chime:?} peaks at {peak}");
            assert!(heard[0].abs() < 0.001 && heard.last().unwrap().abs() < 0.001);
            assert!(heard.len() < INTERNAL_SAMPLE_RATE as usize / 2);
            assert!(play(&mut player).is_empty());
        }
    }

    #[test]
    fn many_at_once_are_as_loud_as_one() {
        let (mut one, mut many) = (ChimePlayer::default(), ChimePlayer::default());
        one.start(Chime::Joined);
        (0..10).for_each(|_| many.start(Chime::Joined));
        assert_eq!(play(&mut one), play(&mut many));
    }

    #[test]
    fn leaves_voices_in() {
        let mut player = ChimePlayer::default();
        player.start(Chime::Message);
        let mut with_voice = [0.5; INTERNAL_FRAME_SIZE];
        player.mix_into(&mut with_voice);
        assert_eq!(with_voice[0], 0.5);
        assert!(with_voice.iter().any(|s| *s != 0.5));
    }
}
