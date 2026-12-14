use crate::mumble::hardware::audio::AudioBufferSize;
use ringbuf::{storage::Heap, SharedRb};
use std::sync::Arc;

pub type RbProducer = ringbuf::wrap::caching::Caching<Arc<SharedRb<Heap<f32>>>, true, false>;
pub type RbConsumer = ringbuf::wrap::caching::Caching<Arc<SharedRb<Heap<f32>>>, false, true>;

/// When the microphone is sent.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum TransmissionMode {
    /// While the talk button or key is held.
    #[default]
    PushToTalk,
    /// While someone is speaking.
    VoiceActivity,
    /// All the time.
    Continuous,
}

#[derive(Debug, Clone)]
pub struct MumbleConfig {
    pub transmission_mode: TransmissionMode,
    /// Target bitrate for the Opus encoder in bits per second (e.g. 72000).
    pub outgoing_audio_bitrate: u32,
    /// The size of audio chunks sent over the network in milliseconds (e.g. 10ms or 20ms).
    pub outgoing_audio_ms_per_packet: u32,

    /// The size of the software jitter buffer in milliseconds.
    /// This intentionally delays playback to handle uneven network packet arrival.
    pub incoming_jitter_buffer_ms: u32,

    /// The ID of the audio output device to use. If None, the default device is used.
    pub playback_device_id: Option<String>,
    /// The requested size of the operating system's hardware playback output buffer.
    pub playback_hw_buffer_size: AudioBufferSize,

    /// The requested size of the operating system's hardware capture input buffer.
    pub capture_hw_buffer_size: AudioBufferSize,
    /// The ID of the audio input device to use. If None, the default device is used.
    pub capture_device_id: Option<String>,

    /// Enable Acoustic Echo Cancellation (AEC)
    pub echo_cancellation: bool,

    /// With voice activation, how loud the microphone has to be for speech to
    /// be sent, in dB below full scale. At the floor, loudness does not matter.
    pub voice_min_level_db: f32,
}

/// From this level down the minimum for voice activation is off.
const VOICE_LEVEL_FLOOR_DB: f32 = -60.0;

impl MumbleConfig {
    /// Where the microphone opens by itself, the echo canceller always runs:
    /// nobody is there to keep the speakers out of it.
    pub(crate) fn echo_cancellation_active(&self) -> bool {
        self.echo_cancellation || self.transmission_mode != TransmissionMode::PushToTalk
    }

    /// The minimum level as a sample value, 0 while it is off.
    pub(crate) fn voice_min_level(&self) -> f32 {
        if self.voice_min_level_db <= VOICE_LEVEL_FLOOR_DB {
            0.0
        } else {
            10f32.powf(self.voice_min_level_db / 20.0)
        }
    }
}

impl Default for MumbleConfig {
    fn default() -> Self {
        Self {
            transmission_mode: TransmissionMode::PushToTalk,
            outgoing_audio_bitrate: 72000,
            outgoing_audio_ms_per_packet: 10,
            incoming_jitter_buffer_ms: 40,
            playback_hw_buffer_size: super::hardware::audio::AudioBufferSize::Default,
            capture_hw_buffer_size: super::hardware::audio::AudioBufferSize::Default,
            capture_device_id: None,
            playback_device_id: None,
            echo_cancellation: false,
            voice_min_level_db: VOICE_LEVEL_FLOOR_DB,
        }
    }
}
