import 'package:flutter/material.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/hardware/audio.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/components/rumble_tooltip.dart';
import 'package:rumble/components/settings/audio_help.dart';
import 'package:rumble/components/settings/setting_help.dart';
import 'package:rumble/components/settings/settings_section.dart';
import 'package:rumble/components/transmission_picker.dart';

// Component: audio-input-tab
class AudioInputTab extends StatelessWidget {
  final SettingsService settings;
  final MumbleService mumbleService;
  final StateSetter onUpdate;
  // Off where the page header already shows the name
  final bool showTitle;

  const AudioInputTab({
    super.key,
    required this.settings,
    required this.mumbleService,
    required this.onUpdate,
    this.showTitle = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    const double volumeMultiplier = 10.0;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle) ...[
            Text(
              'Audio Input',
              style: theme.textTheme.h3.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
          ],
          SettingsSection(
            first: true,
            title: 'Microphone',
            children: [
              const SettingLabel(title: 'Input Device', help: inputDeviceHelp),
              const SizedBox(height: 4),
              ListenableBuilder(
                listenable: mumbleService,
                builder: (context, _) {
                  final devices = mumbleService.inputDevices;
                  final captureDeviceId = settings.captureDeviceId;
                  final hasCurrent =
                      captureDeviceId == null ||
                      devices.any((d) => d.id == captureDeviceId);

                  return ShadSelect<String?>(
                    placeholder: const Text('Default Device'),
                    initialValue: captureDeviceId,
                    onChanged: (value) async {
                      settings.setCaptureDeviceId(value);
                      await mumbleService.updateAudioSettings(
                        captureDeviceId: value,
                      );
                    },
                    options: [
                      const ShadOption<String?>(
                        value: null,
                        child: Text('Default Input'),
                      ),
                      if (!hasCurrent)
                        ShadOption<String?>(
                          value: captureDeviceId,
                          child: const Text('Unknown Device'),
                        ),
                      ...devices.map(
                        (d) => ShadOption<String?>(
                          value: d.id,
                          child: Text(d.name),
                        ),
                      ),
                    ],
                    selectedOptionBuilder: (context, value) {
                      if (value == null) return const Text('Default Input');
                      final device = devices.cast<AudioDevice?>().firstWhere(
                        (d) => d?.id == value,
                        orElse: () => null,
                      );
                      return Text(device?.name ?? 'Unknown Device');
                    },
                  );
                },
              ),
              const SizedBox(height: 16),
              const SettingLabel(title: 'Input Gain', help: inputGainHelp),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message: 'Adjust the gain of your microphone',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.inputGain,
                            min: 0.0,
                            max: 8.0,
                            thumbRadius: 10,
                            onChanged: (v) {
                              settings.setInputGain(v);
                              mumbleService.updateAudioSettings(inputGain: v);
                              onUpdate(() {});
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 60,
                    child: Text(
                      '${(settings.inputGain * 100).round()}%',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingLabel(title: 'Microphone Test', help: micTestHelp),
              const SizedBox(height: 4),
              ListenableBuilder(
                listenable: mumbleService,
                builder: (context, _) {
                  final available = mumbleService.micLevelAvailable;
                  final silenced = mumbleService.micSilenced;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RumbleTooltip(
                        message: 'Visual microphone level feedback',
                        child: ValueListenableBuilder<double>(
                          valueListenable: mumbleService.volumeNotifier,
                          builder: (context, volume, child) {
                            final displayVolume = available
                                ? (volume * volumeMultiplier).clamp(0.0, 1.0)
                                : 0.0;
                            // Grey where nothing of it reaches the server
                            final colors = silenced
                                ? [
                                    theme.colorScheme.mutedForeground,
                                    theme.colorScheme.mutedForeground,
                                  ]
                                : const [Colors.greenAccent, Colors.green];
                            return Opacity(
                              key: const ValueKey('mic-test-level'),
                              opacity: available ? 1 : 0.4,
                              child: Container(
                                height: 24,
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: available
                                      ? Colors.black.withValues(alpha: 0.1)
                                      : theme.colorScheme.mutedForeground
                                            .withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Stack(
                                  children: [
                                    FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: displayVolume,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: colors,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        !available
                            ? 'Connect to a server to test your microphone.'
                            : silenced
                            ? 'Muted: the level is shown, nothing is sent.'
                            : 'Speak into your mic to see the level.',
                        key: const ValueKey('mic-test-caption'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          SettingsSection(
            title: 'Sending',
            children: [
              const SettingLabel(
                title: 'Transmission',
                help: transmissionModeHelp,
              ),
              const SizedBox(height: 4),
              ShadSelect<TransmissionMode>(
                key: const ValueKey('transmission-mode'),
                initialValue: mumbleService.transmissionMode,
                onChanged: (mode) async {
                  if (mode == null) return;
                  await mumbleService.setTransmissionMode(mode);
                  onUpdate(() {});
                },
                selectedOptionBuilder: (context, mode) =>
                    Text(transmissionModeName(mode)),
                options: [
                  for (final mode in TransmissionMode.values)
                    ShadOption(
                      value: mode,
                      child: Text(transmissionModeName(mode)),
                    ),
                ],
              ),
              ListenableBuilder(
                listenable: mumbleService,
                builder: (context, _) =>
                    mumbleService.transmissionMode ==
                        TransmissionMode.voiceActivity
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: VoiceLevelControl(service: mumbleService),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 16),
              // The same switch as the AEC button on the main screen
              ListenableBuilder(
                listenable: mumbleService,
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SettingLabel(
                      title: 'Echo cancellation',
                      help: echoCancellationHelp,
                      trailing: ShadSwitch(
                        key: const ValueKey('echo-cancellation-switch'),
                        value: mumbleService.echoCancellationActive,
                        enabled: !mumbleService.echoCancellationForced,
                        onChanged: mumbleService.setEchoCancellation,
                      ),
                    ),
                    if (mumbleService.echoCancellationForced)
                      Text(
                        'Always on while the microphone opens by itself.',
                        style: theme.textTheme.muted,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          AdvancedSection(
            children: [
              const SettingLabel(
                title: 'PTT Start Delay',
                help: pttStartDelayHelp,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message: 'Avoid transmitting your keyboard click sound',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.pttStartDelayMs.toDouble(),
                            min: 0.0,
                            max: 250.0,
                            divisions: 25,
                            thumbRadius: 10,
                            onChanged: (v) {
                              settings.setPtStartDelayMs(v.round());
                              onUpdate(() {});
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 70,
                    child: Text(
                      '${settings.pttStartDelayMs} ms',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingLabel(title: 'PTT Hold Time', help: pttHoldHelp),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message:
                          'Hold the microphone open for a short time after release',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.pttHoldMs.toDouble(),
                            min: 0.0,
                            max: 2000.0,
                            divisions: 40,
                            thumbRadius: 10,
                            onChanged: (v) {
                              settings.setPttHoldMs(v.round());
                              onUpdate(() {});
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 70,
                    child: Text(
                      '${settings.pttHoldMs} ms',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingLabel(title: 'Quality', help: qualityHelp),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message: 'Adjust the outgoing audio quality',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.outgoingAudioBitrate / 1000,
                            min: 32.0,
                            max: 192.0,
                            divisions: ((192.0 - 32.0) / 16.0).toInt(),
                            thumbRadius: 10,
                            onChanged: (v) {
                              final bitrate = (v * 1000).round();
                              settings.setOutgoingAudioBitrate(bitrate);
                              mumbleService.updateAudioSettings(
                                outgoingAudioBitrate: bitrate,
                              );
                              onUpdate(() {});
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 60,
                    child: Text(
                      '${(settings.outgoingAudioBitrate / 1000).round()} kb/s',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingLabel(title: 'Audio per packet', help: packetHelp),
              const SizedBox(height: 4),
              RumbleTooltip(
                message:
                    'Choose the package size (lower is less lag, higher is more stable)',
                child: ShadTabs<int>(
                  value: settings.outgoingAudioMsPerPacket,
                  onChanged: (v) {
                    settings.setOutgoingAudioMsPerPacket(v);
                    mumbleService.updateAudioSettings(
                      outgoingAudioMsPerPacket: v,
                    );
                    onUpdate(() {});
                  },
                  tabs: [
                    ShadTab(value: 10, child: const Text('10ms')),
                    ShadTab(value: 20, child: const Text('20ms')),
                    ShadTab(value: 40, child: const Text('40ms')),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
