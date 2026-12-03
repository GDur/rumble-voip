import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Shown when push-to-talk is held but the voice does not get through.
class VoiceProblemBanner extends StatelessWidget {
  const VoiceProblemBanner({super.key, required this.service});

  final MumbleService service;

  String get _message {
    if (service.voiceRestartPending) {
      return 'Voice processing restarted. Hold push-to-talk and speak to check.';
    }
    return switch (service.voiceProblem) {
      'recovered' => 'Your voice is getting through again.',
      'no_microphone' =>
        'No microphone available. You can listen and chat, '
            'but others cannot hear you.',
      'voice_channel' =>
        'The voice connection failed, so you cannot send or hear. '
            'Leave the server and join again.',
      'no_mic_audio' =>
        'No sound arrives from the microphone. If a restart does not help, reconnect.',
      'not_sent' =>
        'Your voice is recorded but not sent. If a restart does not help, reconnect.',
      'crashed' =>
        'Voice processing crashed and was restarted. Please copy the debug data.',
      _ =>
        'Your voice is being filtered out. Restart the voice processing (AEC)?',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final ok = service.voiceProblem == 'recovered';
    final accent = ok ? Colors.green : Colors.amber;
    // Restarting the voice processing cannot repair the connection, nor
    // conjure up a microphone.
    final canRestart =
        !ok &&
        !const {'voice_channel', 'no_microphone'}.contains(service.voiceProblem);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: accent.withValues(alpha: 0.18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ok ? LucideIcons.circleCheck : LucideIcons.micOff,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(_message, style: theme.textTheme.small)),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (canRestart)
                ShadButton(
                  size: ShadButtonSize.sm,
                  onPressed: service.restartVoiceProcessing,
                  child: const Text('Restart AEC'),
                ),
              ShadButton.outline(
                size: ShadButtonSize.sm,
                onPressed: () => Clipboard.setData(
                  ClipboardData(text: service.voiceDebugText),
                ),
                child: const Text('Copy debug data'),
              ),
              ShadButton.ghost(
                size: ShadButtonSize.sm,
                onPressed: service.dismissVoiceProblem,
                child: const Text('Dismiss'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
