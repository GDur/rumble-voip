import 'package:flutter/material.dart';
import 'package:rumble/services/connection_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Guides through the "can others hear me?" test and tells how it went.
class ConnectionTestStrip extends StatelessWidget {
  const ConnectionTestStrip({
    super.key,
    required this.test,
    required this.onReconnect,
  });

  final ConnectionTest test;
  final VoidCallback onReconnect;

  static String message(ConnectionTestState state) => switch (state) {
    ConnectionTestState.recording => 'Say something. Nobody else hears it.',
    ConnectionTestState.listening => 'Listen: the server sends it back to you.',
    ConnectionTestState.passed =>
      'Your voice came back from the server. Heard nothing? Check the speaker.',
    ConnectionTestState.silentMic =>
      'The server answers, but your microphone was silent.',
    ConnectionTestState.noAnswer =>
      'Nothing came back. You may hear nobody, and nobody you.',
    ConnectionTestState.muted => 'Unmute first, then test.',
    ConnectionTestState.suppressed => 'You may not speak in this channel.',
    ConnectionTestState.noMicrophone => 'There is no microphone to test.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return ListenableBuilder(
      listenable: test,
      builder: (context, _) {
        final state = test.state;
        return AnimatedSize(
          duration: const Duration(milliseconds: 150),
          child: state == null
              ? const SizedBox(width: double.infinity)
              : Container(
                  key: const ValueKey('connection-test'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.muted,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: _content(theme, state),
                ),
        );
      },
    );
  }

  Widget _content(ShadThemeData theme, ConnectionTestState state) {
    final (icon, color) = switch (state) {
      ConnectionTestState.recording => (
        LucideIcons.mic,
        theme.colorScheme.primary,
      ),
      ConnectionTestState.listening => (
        LucideIcons.volume2,
        theme.colorScheme.primary,
      ),
      ConnectionTestState.passed => (
        LucideIcons.circleCheck,
        theme.colorScheme.primary,
      ),
      ConnectionTestState.noAnswer => (
        LucideIcons.circleX,
        theme.colorScheme.destructive,
      ),
      _ => (LucideIcons.triangleAlert, Colors.amber),
    };
    final duration = switch (state) {
      ConnectionTestState.recording => ConnectionTest.recordTime,
      ConnectionTestState.listening => ConnectionTest.listenTime,
      _ => null,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(message(state), style: theme.textTheme.small)),
            if (state == ConnectionTestState.noAnswer)
              ShadButton.outline(
                size: ShadButtonSize.sm,
                onPressed: () {
                  test.close();
                  onReconnect();
                },
                child: const Text('Reconnect'),
              ),
            Semantics(
              label: 'Close the test',
              child: ShadIconButton.ghost(
                key: const ValueKey('connection-test-close'),
                icon: const Icon(LucideIcons.x, size: 18),
                onPressed: test.close,
              ),
            ),
          ],
        ),
        // How long to talk, and then how long to listen
        if (duration != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 8, 4),
            child: TweenAnimationBuilder<double>(
              key: ValueKey(state),
              tween: Tween(begin: 0, end: 1),
              duration: duration,
              builder: (context, done, _) => LinearProgressIndicator(
                value: done,
                minHeight: 3,
                color: color,
                backgroundColor: theme.colorScheme.border,
              ),
            ),
          ),
      ],
    );
  }
}
