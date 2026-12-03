use crate::mumble::config::{MumbleConfig, RbConsumer, RbProducer};
use crate::mumble::dsp::INTERNAL_SAMPLE_RATE;
use crate::mumble::hardware::devices::{android_label, faces};
use anyhow::{anyhow, Context};
use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use crossbeam_channel::Sender;
use ringbuf::traits::{Consumer, Observer, Producer};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;

#[derive(Debug, Clone)]
pub enum AudioBufferSize {
    /// Use the operating system's default hardware buffer size.
    Default,
    /// Request a specific hardware buffer size (in frames).
    Fixed(u32),
}

#[derive(Debug, Clone)]
pub struct AudioDevice {
    pub name: String,
    pub id: String,
}

pub struct SendStream(pub cpal::Stream);
// Safety: cpal::Stream is not Send on all platforms, but for our usage we only store it
// and let it run, we don't access it concurrently.
unsafe impl Send for SendStream {}

pub struct AudioBackend {
    /// `None` without a working microphone: the user can then only listen.
    #[allow(dead_code)]
    input_stream: Option<SendStream>,
    #[allow(dead_code)]
    output_stream: SendStream,
    input_rate: u32,
    output_rate: u32,
    /// Why there is no input stream.
    input_error: Option<String>,
    /// Keeps the encode thread, and with it the voice connection's send queue,
    /// alive when there is no input stream to wake it.
    #[allow(dead_code)]
    input_notify: Sender<()>,
}

impl AudioBackend {
    pub fn input_rate(&self) -> u32 {
        self.input_rate
    }

    pub fn output_rate(&self) -> u32 {
        self.output_rate
    }

    pub fn input_error(&self) -> Option<&str> {
        self.input_error.as_deref()
    }
}

pub fn setup_audio(
    prod_in: RbProducer,
    mut cons_out: RbConsumer,
    input_notify: Sender<()>,
    output_notify: Sender<()>,
    current_rms: Arc<AtomicU32>,
    input_gain: Arc<AtomicU32>,
    config: &MumbleConfig,
) -> anyhow::Result<AudioBackend> {
    let host = cpal::default_host();

    // Without a microphone the user can still listen.
    let keep_awake = input_notify.clone();
    let input = open_input(
        &host,
        prod_in,
        input_notify,
        current_rms,
        input_gain,
        config,
    );
    let (input_stream, input_rate, input_error) = match input {
        Ok((stream, rate)) => (Some(SendStream(stream)), rate, None),
        Err(e) => (None, INTERNAL_SAMPLE_RATE, Some(format!("{e:#}"))),
    };

    let output_device = open_device(&host, config.playback_device_id.as_deref(), false)?;
    let mut output_config = output_device
        .default_output_config()
        .context("Failed to get output config after selection")?
        .config();
    output_config.buffer_size = match config.playback_hw_buffer_size {
        AudioBufferSize::Default => cpal::BufferSize::Default,
        AudioBufferSize::Fixed(frames) => cpal::BufferSize::Fixed(frames),
    };
    let output_rate = output_config.sample_rate;
    let output_channels = output_config.channels as usize;

    // Buffer size of 8192 is used as it safely covers roughly ~170ms of audio at 48kHz,
    // which is more than enough to handle our typical 10-20ms chunks.
    let mut mono_buf_out = Box::new(heapless::Vec::<f32, 8192>::new());
    mono_buf_out
        .resize(8192, 0.0)
        .expect("mono_buf_out resize failed");

    let output_stream = output_device.build_output_stream(
        &output_config,
        move |data: &mut [f32], _| {
            let frames = data.len() / output_channels;

            if frames > mono_buf_out.len() {
                eprintln!(
                    "Output audio frame count {} exceeds buffer capacity",
                    frames
                );
                return;
            }

            let popped = cons_out.pop_slice(&mut mono_buf_out[..frames]);

            if popped < frames {
                mono_buf_out[popped..frames].fill(0.0);
            }

            for i in 0..frames {
                let sample = mono_buf_out[i];
                for c in 0..output_channels {
                    data[i * output_channels + c] = sample;
                }
            }

            // Always notify the decode thread to top up the buffer.
            let _ = output_notify.try_send(());
        },
        |e| eprintln!("Output error: {}", e),
        None,
    )?;

    output_stream.play()?;

    Ok(AudioBackend {
        input_stream,
        output_stream: SendStream(output_stream),
        input_rate,
        output_rate,
        input_error,
        input_notify: keep_awake,
    })
}

/// Opens and starts the microphone stream. Returns it with its sample rate.
fn open_input(
    host: &cpal::Host,
    prod_in: RbProducer,
    input_notify: Sender<()>,
    current_rms: Arc<AtomicU32>,
    input_gain: Arc<AtomicU32>,
    config: &MumbleConfig,
) -> anyhow::Result<(cpal::Stream, u32)> {
    let input_device = open_device(host, config.capture_device_id.as_deref(), true)?;
    let mut input_config = input_device
        .default_input_config()
        .context("Failed to get input config after selection")?
        .config();
    input_config.buffer_size = match config.capture_hw_buffer_size {
        AudioBufferSize::Default => cpal::BufferSize::Default,
        AudioBufferSize::Fixed(frames) => cpal::BufferSize::Fixed(frames),
    };
    let input_rate = input_config.sample_rate;
    let input_channels = input_config.channels as usize;

    let mut mono_buf_in = Box::new(heapless::Vec::<f32, 8192>::new());
    mono_buf_in
        .resize(8192, 0.0)
        .expect("mono_buf_in resize failed");

    let mut prod_in_cache = prod_in;

    let input_stream = input_device.build_input_stream(
        &input_config,
        move |data: &[f32], _| {
            let frames = data.len() / input_channels;
            let mut sum_sq = 0.0;
            let gain = f32::from_bits(input_gain.load(Ordering::Relaxed));

            if frames > mono_buf_in.len() {
                eprintln!("Input audio frame count {} exceeds buffer capacity", frames);
                return;
            }

            for i in 0..frames {
                let sample = data[i * input_channels] * gain;
                mono_buf_in[i] = sample;
                sum_sq += sample * sample;
            }

            let rms = if frames > 0 {
                (sum_sq / frames as f32).sqrt()
            } else {
                0.0
            };
            current_rms.store(rms.to_bits(), Ordering::Relaxed);

            let _ = prod_in_cache.push_slice(&mono_buf_in[..frames]);

            // Notify encode thread every 10ms worth of frames
            if prod_in_cache.occupied_len() >= (input_rate / 100) as usize {
                let _ = input_notify.try_send(());
            }
        },
        |e| eprintln!("Input error: {}", e),
        None,
    )?;

    input_stream.play()?;

    Ok((input_stream, input_rate))
}

pub fn list_input_devices() -> Vec<AudioDevice> {
    list_devices(true)
}

pub fn list_output_devices() -> Vec<AudioDevice> {
    list_devices(false)
}

/// Whether the device can be used in this direction.
fn is_usable(device: &cpal::Device, is_input: bool) -> bool {
    let has_config = if is_input {
        device.default_input_config().is_ok()
    } else {
        device.default_output_config().is_ok()
    };
    // Only Android needs more checks, so leave the other platforms alone.
    // Devices hidden from the list are never opened either, even if saved.
    has_config
        && (!cfg!(target_os = "android")
            || device.description().map_or(true, |d| {
                faces(d.direction(), is_input)
                    && android_label(d.name(), d.device_type(), d.interface_type(), d.address())
                        .is_some()
            }))
}

fn usable_devices(
    host: &cpal::Host,
    is_input: bool,
) -> anyhow::Result<impl Iterator<Item = cpal::Device>> {
    Ok(host.devices()?.filter(move |d| is_usable(d, is_input)))
}

fn list_devices(is_input: bool) -> Vec<AudioDevice> {
    let host = cpal::default_host();
    let Ok(devices) = usable_devices(&host, is_input) else {
        return Vec::new();
    };

    let mut list: Vec<AudioDevice> = Vec::new();
    for device in devices {
        let (Ok(id), Ok(description)) = (device.id(), device.description()) else {
            continue;
        };
        let mut name = description.name().to_string();
        if cfg!(target_os = "android") {
            let Some(label) = android_label(
                &name,
                description.device_type(),
                description.interface_type(),
                description.address(),
            ) else {
                continue;
            };
            // Entries the user cannot tell apart are offered once.
            if list.iter().any(|d| d.name == label) {
                continue;
            }
            name = label;
        }
        list.push(AudioDevice {
            id: id.to_string(),
            name,
        });
    }
    list
}

/// The saved device, or the default one if there is none or it is gone
/// (unplugged, or Android gave it a new ID).
fn open_device(
    host: &cpal::Host,
    saved_id: Option<&str>,
    is_input: bool,
) -> anyhow::Result<cpal::Device> {
    if let Some(id) = saved_id {
        match select_device(host, id, is_input) {
            Ok(device) => return Ok(device),
            Err(e) => eprintln!("{e}, using the default device"),
        }
    }
    select_first_working_device(host, is_input)
}

/// Selects a specific audio device by its ID.
fn select_device(
    host: &cpal::Host,
    id: &str,
    is_input: bool,
) -> Result<cpal::Device, anyhow::Error> {
    usable_devices(host, is_input)?
        .find(|d| d.id().map(|v| v.to_string() == *id).unwrap_or(false))
        .ok_or_else(|| anyhow!("Device with ID '{}' not found", id))
}

/// Selects the first functional audio device, preferring the official default.
fn select_first_working_device(
    host: &cpal::Host,
    is_input: bool,
) -> Result<cpal::Device, anyhow::Error> {
    // 1. Try the official default as a priority.
    let official_default = if is_input {
        host.default_input_device()
    } else {
        host.default_output_device()
    };

    if let Some(ref d) = official_default {
        // Probe if the default actually supports a config
        let has_config = if is_input {
            d.default_input_config().is_ok()
        } else {
            d.default_output_config().is_ok()
        };

        if has_config {
            return Ok(official_default.unwrap());
        }
    }

    // 2. Fallback: Brute-force discovery
    // Take the first device that doesn't error on config.
    usable_devices(host, is_input)?.next().ok_or_else(|| {
        anyhow!(
            "No functional {} audio devices found on the system",
            if is_input { "input" } else { "output" }
        )
    })
}
