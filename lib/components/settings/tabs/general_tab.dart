import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/services/overlay_ptt_service.dart';
import 'package:rumble/components/rumble_tooltip.dart';
import 'package:rumble/components/settings/setting_help.dart';
import 'package:rumble/components/settings/settings_section.dart';

// Component: general-tab
class GeneralTab extends StatelessWidget {
  final SettingsService settings;
  final StateSetter onUpdate;

  const GeneralTab({super.key, required this.settings, required this.onUpdate});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsSection(
            first: true,
            title: 'Appearance',
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: RumbleTooltip(
                  message: 'Choose between light, dark, or system theme',
                  child: ShadSelect<ThemeMode>(
                    placeholder: const Text('Select Theme'),
                    initialValue: settings.themeMode,
                    onChanged: (value) {
                      if (value != null) {
                        settings.setThemeMode(value);
                        onUpdate(() {});
                      }
                    },
                    options: [
                      ShadOption(
                        value: ThemeMode.system,
                        child: const Text('System'),
                      ),
                      ShadOption(
                        value: ThemeMode.light,
                        child: const Text('Light'),
                      ),
                      ShadOption(
                        value: ThemeMode.dark,
                        child: const Text('Dark'),
                      ),
                    ],
                    selectedOptionBuilder: (context, value) =>
                        Text(value.name.toUpperCase()),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Text size',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: RumbleTooltip(
                      message: 'Make all text bigger or smaller',
                      child: Padding(
                        // The knob sticks out by its radius at both ends
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: SizedBox(
                          height: 48,
                          child: ShadSlider(
                            key: const ValueKey('text-size'),
                            initialValue: settings.textScale,
                            min: kMinTextScale,
                            max: kMaxTextScale,
                            divisions: ((kMaxTextScale - kMinTextScale) / 0.05)
                                .round(),
                            thumbRadius: 10,
                            onChanged: (v) {
                              settings.setTextScale(v);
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
                      '${(settings.textScale * 100).round()}%',
                      key: const ValueKey('text-size-value'),
                    ),
                  ),
                ],
              ),
              const Text(
                'Makes all text bigger or smaller. 90% is the default.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          SettingsSection(
            title: 'Connection',
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text('Reconnect to last server on startup'),
                  ),
                  const SizedBox(width: 8),
                  RumbleTooltip(
                    message:
                        'Automatically connect to your last used server when the app starts',
                    child: ShadSwitch(
                      value: settings.reconnectToLastServer,
                      onChanged: (val) {
                        settings.setReconnectToLastServer(val);
                        onUpdate(() {});
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(child: Text('Remember last channel')),
                  const SizedBox(width: 8),
                  RumbleTooltip(
                    message:
                        'Join the last channel you were in when connecting to a server',
                    child: ShadSwitch(
                      value: settings.rememberLastChannel,
                      onChanged: (val) {
                        settings.setRememberLastChannel(val);
                        onUpdate(() {});
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(child: Text('Hide empty channels')),
                  const SizedBox(width: 8),
                  RumbleTooltip(
                    message:
                        'Filter out channels that have no users in the tree view',
                    child: ShadSwitch(
                      value: settings.hideEmptyChannels,
                      onChanged: (val) {
                        settings.setHideEmptyChannels(val);
                        onUpdate(() {});
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          SettingsSection(
            title: 'Sounds and notifications',
            children: [
              SettingLabel(
                title: 'Sounds',
                help: const SettingHelp(
                  'A short sound when someone comes into your channel or '
                  'leaves it, when a message arrives, and when you mute '
                  'yourself. Only you hear them.',
                ),
                trailing: ShadSwitch(
                  key: const ValueKey('sounds'),
                  value: settings.sounds,
                  onChanged: (val) {
                    settings.setSounds(val);
                    onUpdate(() {});
                  },
                ),
              ),
              if (!Platform.isIOS) ...[
                const SizedBox(height: 12),
                SettingLabel(
                  title: 'Tell me about chat messages',
                  help: const SettingHelp(
                    'While you look at another app. On Windows the button in '
                    'the taskbar blinks, elsewhere a notification says who '
                    'wrote.',
                  ),
                  trailing: ShadSwitch(
                    key: const ValueKey('chat-notifications'),
                    value: settings.chatNotifications,
                    onChanged: (val) {
                      settings.setChatNotifications(val);
                      onUpdate(() {});
                    },
                  ),
                ),
              ],
            ],
          ),
          if (OverlayPttService.isSupported)
            SettingsSection(
              title: 'Floating button',
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text('Floating PTT button over other apps'),
                    ),
                    const SizedBox(width: 8),
                    RumbleTooltip(
                      message:
                          'Shows a draggable push-to-talk button on top of other '
                          'apps, like Messenger\'s chat heads. Requires the '
                          '"draw over other apps" permission.',
                      child: Builder(
                        builder: (context) {
                          final overlay = Provider.of<OverlayPttService>(
                            context,
                            listen: false,
                          );
                          return ShadSwitch(
                            value: settings.floatingPttEnabled,
                            onChanged: (val) async {
                              if (val) {
                                final granted = await overlay.enable();
                                settings.setFloatingPttEnabled(granted);
                              } else {
                                await overlay.disable();
                                settings.setFloatingPttEnabled(false);
                              }
                              onUpdate(() {});
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }
}
