use crate::mumble::codec::opus::OpusEncoder;
use crate::mumble::config::MumbleConfig;
use crate::mumble::dsp::voice_gate::VoiceGate;
use crate::mumble::dsp::watchdog::Levels;
use crate::mumble::dsp::{
    AudioPacket, INTERNAL_FRAME_MS, INTERNAL_FRAME_SIZE, INTERNAL_SAMPLE_RATE,
    MAX_OPUS_PACKET_SIZE, MAX_PACKET_SAMPLES,
};
use opus_head_sys::*;
use sonora::config::{
    AdaptiveDigital, EchoCanceller, FixedDigital, GainController2, HighPassFilter, NoiseSuppression,
};
use sonora::{AudioProcessing, Config, StreamConfig};
use sonora_common_audio::push_sinc_resampler::PushSincResampler;

pub struct CapturePipeline {
    resampler: Option<PushSincResampler>,
    apm: AudioProcessing,
    encoder: OpusEncoder,
    bitrate: u32,
    /// Some while speech decides what is sent.
    voice_gate: Option<VoiceGate>,
    /// How loud the microphone has to be for the gate to open, 0 for any.
    voice_min_level: f32,
    /// Whether the last packet was one to send.
    sending: bool,
    // Captured PCM with in `input_bitrate`.
    // Buffer size of 8192 accommodates maximum 120ms frames at 48kHz (5760 samples) safely.
    incoming_pcm_buffer: Vec<f32>,
    // Reusable buffer to compute a single outgoing packet.
    opus_buf: Box<heapless::Vec<u8, MAX_OPUS_PACKET_SIZE>>,
    // Number of samples per outgoing opus packet.
    outgoing_packet_sample_count: usize,
    // Number of input samples corresponding to 10ms.
    input_samples_per_10ms: usize,
    input_energy: f32,
    output_energy: f32,
    level_frames: u32,
    reference_energy: f32,
    reference_frames: u32,
}

impl CapturePipeline {
    pub fn new(input_sample_rate: u32, config: &MumbleConfig) -> Self {
        // Mumble chooses between VOIP, AUDIO, and RESTRICTED_LOW_DELAY based on bit rate and another flag for low delay mode
        // VoIP mode is only relevant for ultra low sample rates, and RESTRICTED_LOW_DELAY only gains us a few ms of algorithmic delay,
        // but requires higher bit rates. Just always pick AUDIO. Mumble also uses CBR, but who cares, VBR is better.
        // No forward error correction (FEC), and no DTX (discontinuous transmission, for silence) just as in Mumble.

        let encoder = OpusEncoder::new(INTERNAL_SAMPLE_RATE, 1, OPUS_APPLICATION_AUDIO).unwrap();

        encoder.ctl(
            OPUS_SET_BITRATE_REQUEST,
            config.outgoing_audio_bitrate as i32,
        );

        let input_samples_per_frame =
            (input_sample_rate as f32 * (INTERNAL_FRAME_MS as f32 / 1000.0)).ceil() as usize;

        let resampler = if input_sample_rate != INTERNAL_SAMPLE_RATE {
            Some(PushSincResampler::new(
                input_samples_per_frame,
                INTERNAL_FRAME_SIZE,
            ))
        } else {
            None
        };

        let apm_config = Self::build_apm_config(config.echo_cancellation_active());

        let apm = AudioProcessing::builder()
            .config(apm_config)
            .capture_config(StreamConfig::new(INTERNAL_SAMPLE_RATE, 1))
            .render_config(StreamConfig::new(INTERNAL_SAMPLE_RATE, 1))
            .build();

        let mut opus_buf = Box::new(heapless::Vec::new());
        opus_buf
            .resize(MAX_OPUS_PACKET_SIZE, 0)
            .expect("Opus buf resize failed");

        let outgoing_packet_sample_count =
            (INTERNAL_SAMPLE_RATE * config.outgoing_audio_ms_per_packet / 1000) as usize;

        // Pre-allocate 16384 samples (~340ms at 48kHz) to handle initial jitter without reallocation
        let mut incoming_pcm_buffer = Vec::with_capacity(16384);

        Self {
            resampler,
            apm,
            encoder,
            bitrate: config.outgoing_audio_bitrate,
            voice_gate: None,
            voice_min_level: config.voice_min_level(),
            sending: false,
            incoming_pcm_buffer,
            opus_buf,
            outgoing_packet_sample_count,
            input_samples_per_10ms: input_samples_per_frame,
            input_energy: 0.0,
            output_energy: 0.0,
            level_frames: 0,
            reference_energy: 0.0,
            reference_frames: 0,
        }
    }

    /// Takes over changed quality settings without starting anew.
    pub fn set_encoding(&mut self, bitrate: u32, ms_per_packet: u32) {
        if bitrate != self.bitrate {
            self.bitrate = bitrate;
            self.encoder.ctl(OPUS_SET_BITRATE_REQUEST, bitrate as i32);
        }
        self.outgoing_packet_sample_count = (INTERNAL_SAMPLE_RATE * ms_per_packet / 1000) as usize;
    }

    /// Input/output levels of the frames processed since the last call.
    pub fn take_levels(&mut self) -> Levels {
        let samples = (self.level_frames as usize * INTERNAL_FRAME_SIZE).max(1) as f32;
        let levels = Levels {
            input_rms: (self.input_energy / samples).sqrt(),
            output_rms: (self.output_energy / samples).sqrt(),
            reference_rms: (self.reference_energy
                / (self.reference_frames as usize * INTERNAL_FRAME_SIZE).max(1) as f32)
                .sqrt(),
            frames: self.level_frames,
        };
        self.reference_energy = 0.0;
        self.reference_frames = 0;
        self.input_energy = 0.0;
        self.output_energy = 0.0;
        self.level_frames = 0;
        levels
    }

    pub fn push_pcm(&mut self, data: &[f32]) {
        self.incoming_pcm_buffer.extend_from_slice(data);
    }

    pub fn process(
        &mut self,
        send_voice: bool,
        aec_rx: &crossbeam_channel::Receiver<[f32; INTERNAL_FRAME_SIZE]>,
    ) -> heapless::Vec<AudioPacket, 16> {
        let mut packets = heapless::Vec::new();

        // outgoing_packet_sample_count is always a multiple of INTERNAL_FRAME_SIZE
        let frames_per_packet = self.outgoing_packet_sample_count / INTERNAL_FRAME_SIZE;
        let input_samples_per_packet = frames_per_packet * self.input_samples_per_10ms;

        // Process available data into network packets
        // Whatever doesn't fit into `packets` stays buffered for the next call
        // (e.g. a backlog after a stall) instead of overflowing it.
        while self.incoming_pcm_buffer.len() >= input_samples_per_packet && !packets.is_full() {
            // Buffer for a single outgoing packet
            let mut packet_data = heapless::Vec::<f32, MAX_PACKET_SAMPLES>::new();
            let mut send_packet = false;

            for _ in 0..frames_per_packet {
                // 1. Interleave reference frame processing for AEC.
                // We try to consume at least one reference frame for each capture frame to keep them in sync.
                if let Ok(aec_frame) = aec_rx.try_recv() {
                    self.process_reverse(&aec_frame);
                    self.reference_energy += aec_frame.iter().map(|s| s * s).sum::<f32>();
                    self.reference_frames += 1;
                }

                let input_frame = &self.incoming_pcm_buffer[..self.input_samples_per_10ms];
                let mut frame_48k = [0.0f32; INTERNAL_FRAME_SIZE];

                // Resample to 48kHz
                if let Some(res) = &mut self.resampler {
                    res.resample(input_frame, &mut frame_48k);
                } else {
                    frame_48k.copy_from_slice(input_frame);
                }

                // Process 10ms frame through APM (AEC, NS, AGC, etc.)
                // This must ALWAYS run to keep the processing state synchronized and adapted.
                let mut processed_frame = [0.0f32; INTERNAL_FRAME_SIZE];
                self.apm
                    .process_capture_f32(&[&frame_48k], &mut [&mut processed_frame])
                    .expect("APM capture processing failed");

                self.input_energy += frame_48k.iter().map(|s| s * s).sum::<f32>();
                self.output_energy += processed_frame.iter().map(|s| s * s).sum::<f32>();
                self.level_frames += 1;

                // Add to packet data if we are sending voice
                if send_voice {
                    let mut outgoing = processed_frame;
                    send_packet |= match &mut self.voice_gate {
                        Some(gate) => {
                            let energy: f32 = frame_48k.iter().map(|s| s * s).sum();
                            let level = (energy / INTERNAL_FRAME_SIZE as f32).sqrt();
                            gate.pass(&mut outgoing, level, self.voice_min_level)
                        }
                        None => true,
                    };
                    packet_data
                        .extend_from_slice(&outgoing)
                        .expect("Packet data overflow");
                } else if let Some(gate) = &mut self.voice_gate {
                    gate.forget();
                }

                // Remove frame from buffer
                self.incoming_pcm_buffer
                    .rotate_left(self.input_samples_per_10ms);
                self.incoming_pcm_buffer
                    .truncate(self.incoming_pcm_buffer.len() - self.input_samples_per_10ms);
            }

            // Encode packet only if it is one to send
            self.sending = send_packet;
            if send_packet {
                if let Ok(len) = self.encoder.encode(
                    &packet_data,
                    self.outgoing_packet_sample_count,
                    &mut self.opus_buf,
                ) {
                    let mut payload = heapless::Vec::new();
                    payload
                        .extend_from_slice(&self.opus_buf[..len.min(MAX_OPUS_PACKET_SIZE)])
                        .expect("Opus payload buffer overflow");
                    packets
                        .push(AudioPacket::new(payload, false))
                        .expect("Too many packets generated");
                }
            }
        }

        packets
    }

    /// Lets speech alone decide what of the allowed audio is sent.
    pub fn set_voice_activation(&mut self, enabled: bool) {
        if enabled != self.voice_gate.is_some() {
            self.voice_gate = enabled.then(VoiceGate::new);
            self.sending = false;
        }
    }

    pub fn set_voice_min_level(&mut self, level: f32) {
        self.voice_min_level = level;
    }

    /// Whether the last packet was one to send.
    pub fn is_sending(&self) -> bool {
        self.sending
    }

    pub fn reset_encoder(&mut self) {
        self.encoder.reset_state();
    }

    pub fn clear(&mut self) {
        self.incoming_pcm_buffer.clear();
        // Clear resampler state by pushing zeros
        if let Some(res) = &mut self.resampler {
            let zero_in = [0.0f32; INTERNAL_FRAME_SIZE];
            let mut zero_out = [0.0f32; INTERNAL_FRAME_SIZE];
            res.resample(&zero_in[..self.input_samples_per_10ms], &mut zero_out);
        }
        self.reset_encoder();
    }

    /// The canceller's own estimates of the echo delay (ms) and of what its
    /// filter removes (dB). Left over from before while it is switched off.
    pub fn echo_estimates(&self) -> (Option<i32>, Option<f32>) {
        let stats = self.apm.statistics();
        let filter_db = stats.echo_return_loss_enhancement.map(|db| db as f32);
        (stats.delay_ms, filter_db)
    }

    pub fn set_echo_cancellation(&mut self, enabled: bool) {
        self.apm.apply_config(Self::build_apm_config(enabled));
    }

    pub fn process_reverse(&mut self, frame: &[f32; INTERNAL_FRAME_SIZE]) {
        let mut dummy_out = [0.0f32; INTERNAL_FRAME_SIZE];
        self.apm
            .process_render_f32(&[frame], &mut [&mut dummy_out])
            .expect("AEC reverse processing failed");
    }

    fn build_apm_config(echo_cancellation: bool) -> Config {
        Config {
            echo_canceller: if echo_cancellation {
                Some(EchoCanceller::default())
            } else {
                None
            },
            noise_suppression: Some(NoiseSuppression::default()),
            gain_controller2: Some(GainController2 {
                fixed_digital: FixedDigital { gain_db: 12.0 },
                adaptive_digital: Some(AdaptiveDigital::default()),
                ..GainController2::default()
            }),
            high_pass_filter: Some(HighPassFilter::default()),
            ..Default::default()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Speech-like signal: harmonics with a syllable envelope.
    fn voice(n: usize, f0: f32, rate: f32, amp: f32) -> f32 {
        let t = n as f32 / 48000.0;
        let env = (std::f32::consts::PI * rate * t).sin().abs().powi(2);
        let mut s = 0.0;
        for h in 1..12 {
            let f = f0 * (1.0 + 0.03 * (7.0 * t).sin()) * h as f32;
            s += (2.0 * std::f32::consts::PI * f * t).sin() / h as f32;
        }
        amp * env * s
    }

    #[test]
    fn new_quality_settings_apply_without_a_restart() {
        let config = MumbleConfig {
            outgoing_audio_ms_per_packet: 20,
            ..MumbleConfig::default()
        };
        let mut pipeline = CapturePipeline::new(48000, &config);
        let (_reference, aec_rx) = crossbeam_channel::unbounded();
        pipeline.push_pcm(&[0.1; 1920]);
        assert_eq!(pipeline.process(true, &aec_rx).len(), 2);
        pipeline.set_encoding(96_000, 40);
        pipeline.push_pcm(&[0.1; 1920]);
        assert_eq!(pipeline.process(true, &aec_rx).len(), 1);
    }

    /// Regression: sonora 0.1.0 panicked inside the echo canceller when its
    /// filter shrank, which silently killed the microphone thread.
    #[test]
    fn echo_canceller_survives_and_keeps_the_voice() {
        let mut apm = AudioProcessing::builder()
            .config(CapturePipeline::build_apm_config(true))
            .capture_config(StreamConfig::new(48000, 1))
            .render_config(StreamConfig::new(48000, 1))
            .build();
        let (mut e_in, mut e_out) = (0.0f64, 0.0f64);
        for f in 0..3000 {
            let mut far = [0.0f32; INTERNAL_FRAME_SIZE];
            let mut mic = [0.0f32; INTERNAL_FRAME_SIZE];
            for i in 0..INTERNAL_FRAME_SIZE {
                let n = f * INTERNAL_FRAME_SIZE + i;
                far[i] = voice(n, 210.0, 3.1, 0.2);
                let near = voice(n, 130.0, 2.3, 0.1);
                let echo = if n >= 4800 {
                    0.6 * voice(n - 4800, 210.0, 3.1, 0.2)
                } else {
                    0.0
                };
                mic[i] = near + echo;
                e_in += (near as f64).powi(2);
            }
            let mut out = [0.0f32; INTERNAL_FRAME_SIZE];
            apm.process_render_f32(&[&far], &mut [&mut out]).unwrap();
            apm.process_capture_f32(&[&mic], &mut [&mut out]).unwrap();
            e_out += out.iter().map(|s| (*s as f64).powi(2)).sum::<f64>();
        }
        assert!(e_out > e_in * 0.5, "voice was suppressed");
    }

    #[test]
    fn backlog_after_a_stall_does_not_overflow() {
        let mut pipeline = CapturePipeline::new(48000, &MumbleConfig::default());
        let (_tx, rx) = crossbeam_channel::bounded(1);
        pipeline.push_pcm(&vec![0.0; INTERNAL_FRAME_SIZE * 20]);
        assert_eq!(pipeline.process(true, &rx).len(), 16);
        assert_eq!(pipeline.process(true, &rx).len(), 4);
    }

    #[test]
    fn voice_activation_leaves_silence_unsent() {
        let mut pipeline = CapturePipeline::new(48000, &MumbleConfig::default());
        let (_tx, rx) = crossbeam_channel::bounded(1);

        pipeline.set_voice_activation(true);
        pipeline.push_pcm(&[0.0; 48000]);
        assert!(pipeline.process(true, &rx).is_empty());
        assert!(!pipeline.is_sending());

        // Without it the same silence goes out, as with push-to-talk
        pipeline.set_voice_activation(false);
        pipeline.push_pcm(&[0.0; 4800]);
        assert_eq!(pipeline.process(true, &rx).len(), 10);
        assert!(pipeline.is_sending());
    }
}
