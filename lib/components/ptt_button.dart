import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

const Color kBrandGreen = Color(0xFF00FF7F);

/// Text on the green of the on-air button
const Color kOnAirText = Color(0xFF04210F);

/// Your microphone gives nothing but silence
const Color kMicWarning = Color(0xFFFFB300);

class PushToTalkButton extends StatelessWidget {
  final MumbleService service;
  final double width;
  final double height;
  final bool compact;

  const PushToTalkButton({
    super.key,
    required this.service,
    this.width = 180,
    this.height = 48,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsService>(context);
    final theme = ShadTheme.of(context);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final bool isOnAir = service.isOnAir;
        // Held, but nothing goes out (yet)
        final bool isPressed = service.isTalking && !isOnAir;
        final bool isSuppressed = service.isSuppressed;
        final bool isMuted = service.isMuted || service.isPushMuted;
        final warning = service.micWarning;

        final isDesktop =
            !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux ||
                defaultTargetPlatform == TargetPlatform.macOS);

        // Without push-to-talk there is nothing to hold to talk: holding the
        // button silences you instead, and a tap mutes you until the next tap
        final mode = service.transmissionMode;
        final holdToTalk = mode == TransmissionMode.pushToTalk;

        // Only one state shines: your voice is going out
        final String label;
        final Color fill;
        final Color border;
        final Color textColor;
        if (isSuppressed || isMuted) {
          final red = theme.colorScheme.destructive;
          label = isSuppressed ? (compact ? 'SUPPR' : 'SUPPRESSED') : 'MUTED';
          fill = red.withValues(alpha: 0.08);
          border = red.withValues(alpha: 0.5);
          textColor = red;
        } else if (isOnAir) {
          // Amber: on air, but there is nothing in it
          final silent = warning == MicWarning.sendingSilence;
          label = 'ON AIR';
          fill = silent ? kMicWarning : kBrandGreen;
          border = fill;
          textColor = silent ? Colors.black87 : kOnAirText;
        } else {
          label = switch (mode) {
            TransmissionMode.voiceActivity => compact ? 'AUTO' : 'LISTENING',
            TransmissionMode.continuous =>
              compact ? 'ALWAYS' : 'ALWAYS SENDING',
            TransmissionMode.pushToTalk =>
              !compact && isDesktop && settings.pttKey != PttKey.none
                  ? 'HOLD [${settings.pttKey.name.toUpperCase()}]'
                  : (compact ? 'PTT' : 'HOLD TO TALK'),
          };
          fill = Colors.transparent;
          final held = theme.colorScheme.foreground;
          final quiet = theme.colorScheme.mutedForeground;
          // Listening for you, with no microphone to hear you
          final deaf = warning == MicWarning.noSound;
          border = deaf
              ? kMicWarning.withValues(alpha: 0.7)
              : isPressed
              ? held.withValues(alpha: 0.8)
              : quiet.withValues(alpha: 0.45);
          textColor = deaf
              ? kMicWarning
              : isPressed
              ? held
              : quiet;
        }

        // Where your voice decides, a thin line shows that it is heard
        final showsLevel =
            mode == TransmissionMode.voiceActivity &&
            !isOnAir &&
            !isMuted &&
            !isSuppressed &&
            service.micLevelAvailable;

        return Listener(
          onPointerDown: (_) => holdToTalk
              ? service.startPushToTalk()
              : service.pressMuteButton(),
          onPointerUp: (_) => holdToTalk
              ? service.stopPushToTalk()
              : service.releaseMuteButton(),
          onPointerCancel: (_) => holdToTalk
              ? service.stopPushToTalk()
              : service.releaseMuteButton(cancelled: true),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: width,
            height: height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fill,
              border: Border.all(color: border, width: 1.5),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: textColor,
                    fontSize: compact ? 12 : 14,
                    fontWeight: FontWeight.bold,
                    letterSpacing: compact ? 0.8 : 1.2,
                  ),
                ),
                if (showsLevel)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 6,
                    child: ValueListenableBuilder<double>(
                      valueListenable: service.volumeNotifier,
                      builder: (context, volume, _) => Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: (volume * 35).clamp(0.0, 1.0),
                          child: Container(
                            key: const ValueKey('voice-level-line'),
                            height: 2,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.mutedForeground,
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
