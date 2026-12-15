import 'package:flutter/material.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/hardware/audio.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/components/rumble_tooltip.dart';
import 'package:rumble/components/settings/audio_help.dart';
import 'package:rumble/components/settings/setting_help.dart';
import 'package:rumble/components/settings/settings_section.dart';

// Component: audio-output-tab
class AudioOutputTab extends StatelessWidget {
  final SettingsService settings;
  final MumbleService mumbleService;
  final StateSetter onUpdate;
  // Off where the page header already shows the name
  final bool showTitle;

  const AudioOutputTab({
    super.key,
    required this.settings,
    required this.mumbleService,
    required this.onUpdate,
    this.showTitle = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle) ...[
            Text(
              'Audio Output',
              style: theme.textTheme.h3.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
          ],
          SettingsSection(
            first: true,
            title: 'Speaker',
            children: [
              const SettingLabel(
                title: 'Output Device',
                help: outputDeviceHelp,
              ),
              const SizedBox(height: 4),
              ListenableBuilder(
                listenable: mumbleService,
                builder: (context, _) {
                  final devices = mumbleService.outputDevices;
                  final playbackDeviceId = settings.playbackDeviceId;
                  final hasCurrent =
                      playbackDeviceId == null ||
                      devices.any((d) => d.id == playbackDeviceId);

                  return ShadSelect<String?>(
                    placeholder: const Text('Default Output'),
                    initialValue: playbackDeviceId,
                    onChanged: (value) async {
                      settings.setPlaybackDeviceId(value);
                      await mumbleService.updateAudioSettings(
                        playbackDeviceId: value,
                      );
                      onUpdate(() {});
                    },
                    options: [
                      const ShadOption<String?>(
                        value: null,
                        child: Text('Default Output'),
                      ),
                      if (!hasCurrent)
                        ShadOption<String?>(
                          value: playbackDeviceId,
                          child: const Text('Current Device'),
                        ),
                      ...devices.map(
                        (d) => ShadOption<String?>(
                          value: d.id,
                          child: Text(d.name),
                        ),
                      ),
                    ],
                    selectedOptionBuilder: (context, value) {
                      if (value == null) return const Text('Default Output');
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
              const SettingLabel(
                title: 'Output Volume',
                help: outputVolumeHelp,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message: 'Adjust the volume of other users',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.outputVolume,
                            min: 0.0,
                            max: 1.5,
                            thumbRadius: 10,
                            onChanged: (v) {
                              settings.setOutputVolume(v);
                              mumbleService.updateAudioSettings(
                                outputVolume: v,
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
                      '${(settings.outputVolume * 100).round()}%',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
          SettingsSection(
            title: 'On screen',
            children: [
              SettingLabel(
                title: 'Show volume indicator',
                help: volumeIndicatorHelp,
                trailing: RumbleTooltip(
                  message: 'Show your volume level in the ring around the mic icon',
                  child: ShadSwitch(
                    value: settings.showVolumeIndicator,
                    onChanged: (v) {
                      settings.setShowVolumeIndicator(v);
                      onUpdate(() {});
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          AdvancedSection(
            children: [
              const SettingLabel(
                title: 'Jitter Buffer',
                help: jitterBufferHelp,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message:
                          'Smooth out network jitter (higher = more latency, but smoother audio)',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.incomingJitterBufferMs
                                .toDouble(),
                            min: 10.0,
                            max: 500.0,
                            divisions: 49,
                            thumbRadius: 10,
                            onChanged: (v) {
                              final ms = v.round();
                              settings.setIncomingJitterBufferMs(ms);
                              mumbleService.updateAudioSettings(
                                incomingJitterBufferMs: ms,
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
                      '${settings.incomingJitterBufferMs} ms',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const SettingLabel(
                title: 'Output Delay (Hardware Buffer)',
                help: outputDelayHelp,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message:
                          'Adjust hardware buffer size (increase if audio crackles)',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            initialValue: settings.playbackHwBufferMs
                                .toDouble(),
                            min: 0.0,
                            max: 100.0,
                            divisions: 20,
                            thumbRadius: 10,
                            onChanged: (v) {
                              final ms = v.round();
                              settings.setPlaybackHwBufferMs(ms);
                              mumbleService.updateAudioSettings(
                                playbackHwBufferMs: ms,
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
                      settings.playbackHwBufferMs == 0
                          ? 'Default'
                          : '${settings.playbackHwBufferMs} ms',
                      style: theme.textTheme.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Increase if audio is choppy/crackly. 0 = OS Default.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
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
