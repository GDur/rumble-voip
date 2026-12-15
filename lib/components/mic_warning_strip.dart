import 'package:flutter/material.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Says so when the microphone gives nothing but silence: your voice may be
/// going out, but there is none in it.
class MicWarningStrip extends StatelessWidget {
  const MicWarningStrip({super.key, required this.service});

  final MumbleService service;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final warning = service.micWarning;
        return AnimatedSize(
          duration: const Duration(milliseconds: 150),
          child: warning == null
              ? const SizedBox(width: double.infinity)
              : Container(
                  key: const ValueKey('mic-warning'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.micOff,
                        size: 18,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(switch (warning) {
                          MicWarning.sendingSilence =>
                            'Mic turned off? Sending silence.',
                          MicWarning.noSound =>
                            'Mic turned off? No sound is picked up.',
                        }, style: theme.textTheme.small),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
