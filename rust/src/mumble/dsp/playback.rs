use crate::api::client::AudioEvent;
use crate::mumble::config::MumbleConfig;
use crate::mumble::dsp::chime::ChimePlayer;
use crate::mumble::dsp::user_stream::UserVoiceStream;
use crate::mumble::dsp::{INTERNAL_FRAME_MS, INTERNAL_FRAME_SIZE, INTERNAL_SAMPLE_RATE};
use sonora::config::GainController2;
use sonora::{AudioProcessing, Config, StreamConfig};
use sonora_common_audio::push_sinc_resampler::PushSincResampler;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;

// Used for silence playback.
// 2048 is sufficient for >192kHz @ 10ms
const SILENCE: [f32; 2048] = [0.0; 2048];

pub struct PlaybackMixer {
    // Map of session IDs to user audio streams.
    users: HashMap<u32, UserVoiceStream>,
    // How loud each of them is set. Streams come and go with every sentence.
    volumes: HashMap<u32, f32>,
    pub chimes: ChimePlayer,
    // Optional resampler if the hardware output rate differs from 48kHz.
    resampler: Option<PushSincResampler>,
    // Audio processing module for the mixed render signal.
    apm: AudioProcessing,
    // Shared global volume state.
    global_volume: Arc<AtomicU32>,
    // Buffer for the mixed and processed PCM signal at 48kHz.
    processed_pcm_48k: [f32; INTERNAL_FRAME_SIZE],
    // Buffer for the resampled outgoing PCM signal at the output rate.
    output_pcm_buffer: Box<heapless::Vec<f32, 8192>>,
    // Expected number of samples per output frame.
    output_samples_per_frame: usize,
}

impl PlaybackMixer {
    pub fn new(
        output_sample_rate: u32,
        _config: &MumbleConfig,
        global_volume: Arc<AtomicU32>,
    ) -> Self {
        let (output_samples_per_frame, resampler) = Self::resampling(output_sample_rate);

        let apm_config = Config {
            gain_controller2: Some(GainController2::default()),
            ..Default::default()
        };

        let apm = AudioProcessing::builder()
            .config(apm_config)
            .capture_config(StreamConfig::new(INTERNAL_SAMPLE_RATE, 1))
            .render_config(StreamConfig::new(INTERNAL_SAMPLE_RATE, 1))
            .build();

        Self {
            users: HashMap::with_capacity(64),
            volumes: HashMap::new(),
            chimes: ChimePlayer::default(),
            resampler,
            apm,
            global_volume,
            processed_pcm_48k: [0.0; INTERNAL_FRAME_SIZE],
            output_pcm_buffer: Box::new(heapless::Vec::new()),
            output_samples_per_frame,
        }
    }

    /// For a speaker that runs at another rate than the one before.
    pub fn set_output_rate(&mut self, rate: u32) {
        (self.output_samples_per_frame, self.resampler) = Self::resampling(rate);
        self.output_pcm_buffer.clear();
    }

    /// Samples per frame at `rate`, and the resampler that makes them.
    fn resampling(rate: u32) -> (usize, Option<PushSincResampler>) {
        let samples = (rate as f32 * (INTERNAL_FRAME_MS as f32 / 1000.0)).ceil() as usize;
        let resampler = (rate != INTERNAL_SAMPLE_RATE)
            .then(|| PushSincResampler::new(INTERNAL_FRAME_SIZE, samples));
        (samples, resampler)
    }

    pub fn set_user_volume(&mut self, session_id: u32, volume: f32) {
        self.volumes.insert(session_id, volume);
        if let Some(user) = self.users.get_mut(&session_id) {
            user.set_volume(volume);
        }
    }

    pub fn get_or_insert_user(&mut self, session_id: u32) -> &mut UserVoiceStream {
        let volume = self.volumes.get(&session_id).copied().unwrap_or(1.0);
        self.users.entry(session_id).or_insert_with(|| {
            let mut user = UserVoiceStream::new(INTERNAL_SAMPLE_RATE, 1);
            user.set_volume(volume);
            user
        })
    }

    pub fn output_samples_per_frame(&self) -> usize {
        self.output_samples_per_frame
    }

    /// Mixes one frame of audio from all active users.
    /// Returns a tuple of (PCM samples at output rate, PCM samples at 48kHz for AEC reference).
    pub fn mix_frame_with_aec(
        &mut self,
        event_sink: &crate::frb_generated::StreamSink<AudioEvent>,
    ) -> (&[f32], [f32; INTERNAL_FRAME_SIZE]) {
        // Remove users that have been inactive for too long.
        self.users.retain(|sid, user| {
            if user.is_talking() && user.time_since_last_packet().as_millis() > 500 {
                user.set_talking(false);
                let _ = event_sink.add(AudioEvent::UserTalking(*sid, false));
            }
            // Keep user state for 10 seconds of silence before dropping.
            user.time_since_last_packet().as_secs() < 10
        });

        // Mix audio from all users into a single 48kHz frame.
        let mut mixed_pcm_48k = [0.0f32; INTERNAL_FRAME_SIZE];
        let mut user_pcm_frame = [0.0f32; INTERNAL_FRAME_SIZE];
        let mut active_users = 0;

        for user in self.users.values_mut() {
            if user.has_audio() && user.decode_frame(&mut user_pcm_frame) {
                for i in 0..INTERNAL_FRAME_SIZE {
                    mixed_pcm_48k[i] += user_pcm_frame[i];
                }
                active_users += 1;
            }
        }

        let chime = self.chimes.mix_into(&mut mixed_pcm_48k);

        // Return silence if no users are contributing audio.
        if active_users == 0 && !chime {
            let aec_ref = [0.0f32; INTERNAL_FRAME_SIZE];
            // Since we're silence, the processed_pcm_48k should also just be considered empty
            return (&SILENCE[..self.output_samples_per_frame], aec_ref);
        }

        // Apply master gain to the mixed signal.
        let master_gain = f32::from_bits(self.global_volume.load(Ordering::Relaxed));
        if master_gain != 1.0 {
            for sample in mixed_pcm_48k.iter_mut() {
                *sample *= master_gain;
            }
        }

        // Run master processing (AGC/Limiter).
        self.apm
            .process_render_f32(&[&mixed_pcm_48k], &mut [&mut self.processed_pcm_48k])
            .expect("APM render processing failed");

        let mut aec_ref = [0.0f32; INTERNAL_FRAME_SIZE];
        aec_ref.copy_from_slice(&self.processed_pcm_48k);

        // Resample the processed signal if needed.
        if let Some(res) = &mut self.resampler {
            self.output_pcm_buffer.clear();
            // Ensure the output buffer has the correct size for the resampler.
            self.output_pcm_buffer
                .resize(self.output_samples_per_frame, 0.0)
                .expect("Output buffer resize failed");

            res.resample(&self.processed_pcm_48k, &mut self.output_pcm_buffer);
            (&self.output_pcm_buffer, aec_ref)
        } else {
            // If rates match, we can return the processed buffer directly.
            (&self.processed_pcm_48k, aec_ref)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_speaker_with_another_rate_gets_frames_of_its_size() {
        let volume = Arc::new(AtomicU32::new(1.0f32.to_bits()));
        let mut mixer = PlaybackMixer::new(48000, &MumbleConfig::default(), volume);
        mixer.get_or_insert_user(7);
        mixer.set_output_rate(16000);
        assert_eq!(mixer.output_samples_per_frame(), 160);
        assert!(mixer.resampler.is_some());
        assert!(mixer.users.contains_key(&7), "users survive the change");
        mixer.set_output_rate(48000);
        assert_eq!(mixer.output_samples_per_frame(), 480);
        assert!(mixer.resampler.is_none());
    }

    /// Set while someone is quiet, or before they have said anything, and kept
    /// when their stream is dropped after a pause.
    #[test]
    fn a_person_keeps_the_volume_you_set() {
        let volume = Arc::new(AtomicU32::new(1.0f32.to_bits()));
        let mut mixer = PlaybackMixer::new(48000, &MumbleConfig::default(), volume);
        mixer.set_user_volume(7, 0.5);
        assert_eq!(mixer.get_or_insert_user(7).volume(), 0.5);
        assert_eq!(mixer.get_or_insert_user(8).volume(), 1.0);
        mixer.set_user_volume(7, 0.0);
        assert_eq!(mixer.get_or_insert_user(7).volume(), 0.0);
        mixer.users.clear();
        assert_eq!(mixer.get_or_insert_user(7).volume(), 0.0);
    }
}
