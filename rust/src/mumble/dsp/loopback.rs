use crate::mumble::dsp::AudioPacket;
use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// How much of your voice a connection test records.
pub const RECORD_TIME: Duration = Duration::from_secs(3);

/// The connection test: records a few seconds of your voice, then hands it out
/// at the pace it was spoken, for the server to send back to you alone.
#[derive(Default)]
pub struct Loopback {
    state: State,
    packets: VecDeque<AudioPacket>,
}

#[derive(Default, Clone, Copy)]
enum State {
    #[default]
    Idle,
    Recording {
        since: Instant,
    },
    Playing {
        next: Instant,
    },
}

impl Loopback {
    /// The microphone belongs to the test, so nothing of it may reach others.
    pub fn active(&self) -> bool {
        !matches!(self.state, State::Idle)
    }

    pub fn recording(&self) -> bool {
        matches!(self.state, State::Recording { .. })
    }

    pub fn start(&mut self, now: Instant) {
        self.packets.clear();
        self.state = State::Recording { since: now };
    }

    /// Returns what ends the playback, if it had begun.
    pub fn cancel(&mut self) -> Option<AudioPacket> {
        let playing = matches!(self.state, State::Playing { .. });
        self.state = State::Idle;
        self.packets.clear();
        playing.then(end_of_voice)
    }

    pub fn record(&mut self, packet: AudioPacket) {
        self.packets.push_back(packet.for_loopback());
    }

    /// The packets to send by now. `packet_time` is how much voice each holds.
    pub fn due(&mut self, now: Instant, packet_time: Duration) -> Vec<AudioPacket> {
        if let State::Recording { since } = self.state {
            if now.duration_since(since) < RECORD_TIME {
                return Vec::new();
            }
            self.state = State::Playing { next: now };
        }
        let State::Playing { mut next } = self.state else {
            return Vec::new();
        };
        let mut due = Vec::new();
        while next <= now {
            let Some(packet) = self.packets.pop_front() else {
                due.push(end_of_voice());
                self.state = State::Idle;
                return due;
            };
            due.push(packet);
            next += packet_time;
        }
        self.state = State::Playing { next };
        due
    }
}

fn end_of_voice() -> AudioPacket {
    AudioPacket::new(heapless::Vec::new(), true).for_loopback()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mumble::dsp::SERVER_LOOPBACK;

    const PACKET: Duration = Duration::from_millis(20);

    fn packet(byte: u8) -> AudioPacket {
        AudioPacket::new(heapless::Vec::from_slice(&[byte]).unwrap(), false)
    }

    fn recorded(start: Instant) -> Loopback {
        let mut test = Loopback::default();
        test.start(start);
        for byte in 1..=3 {
            test.record(packet(byte));
        }
        test
    }

    #[test]
    fn plays_back_what_it_recorded_at_the_pace_it_was_spoken() {
        let start = Instant::now();
        let mut test = recorded(start);
        assert!(test.due(start + RECORD_TIME / 2, PACKET).is_empty());
        assert!(test.recording());

        let play = start + RECORD_TIME;
        let first = test.due(play, PACKET);
        assert_eq!(first.len(), 1);
        assert_eq!(first[0].payload(), [1]);
        assert_eq!(first[0].target(), SERVER_LOOPBACK);
        assert!(!test.recording() && test.active());
        assert!(test.due(play + PACKET / 2, PACKET).is_empty());

        let rest = test.due(play + PACKET * 3, PACKET);
        let payloads: Vec<_> = rest.iter().map(|p| p.payload().to_vec()).collect();
        assert_eq!(payloads, [vec![2], vec![3], vec![]]);
        let end = rest.last().unwrap();
        assert!(end.is_last() && end.target() == SERVER_LOOPBACK);
        assert!(!test.active());
    }

    #[test]
    fn a_cancelled_test_sends_nothing_more_of_your_voice() {
        let start = Instant::now();
        let mut test = recorded(start);
        assert!(test.cancel().is_none(), "nothing had been sent yet");
        assert!(test.due(start + RECORD_TIME, PACKET).is_empty());

        let mut test = recorded(start);
        test.due(start + RECORD_TIME, PACKET);
        let end = test.cancel().expect("the playback has to be ended");
        assert!(end.is_last() && end.payload().is_empty());
        assert!(!test.active());
        assert!(test.due(start + RECORD_TIME * 2, PACKET).is_empty());
    }
}
