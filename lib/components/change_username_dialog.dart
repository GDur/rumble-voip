import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// Component: change-username-dialog
// A Mumble server never renames a logged in user, so this asks for a new login
class ChangeUsernameDialog extends StatefulWidget {
  final String currentName;
  // Registered users keep their registered name, whatever they log in with
  final bool isRegistered;
  // How long until reconnecting is allowed again
  final Duration Function() waitLeft;
  final ValueChanged<String> onChange;

  const ChangeUsernameDialog({
    super.key,
    required this.currentName,
    required this.isRegistered,
    required this.waitLeft,
    required this.onChange,
  });

  @override
  State<ChangeUsernameDialog> createState() => _ChangeUsernameDialogState();
}

class _ChangeUsernameDialogState extends State<ChangeUsernameDialog> {
  late final TextEditingController _name;
  Timer? _countdown;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.currentName)
      ..selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.currentName.length,
      );
    if (widget.waitLeft() > Duration.zero) {
      _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() {});
        if (widget.waitLeft() == Duration.zero) timer.cancel();
      });
    }
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _name.dispose();
    super.dispose();
  }

  bool get _canChange {
    final name = _name.text.trim();
    return name.isNotEmpty &&
        name != widget.currentName &&
        widget.waitLeft() == Duration.zero;
  }

  void _submit() {
    if (!_canChange) return;
    Navigator.of(context).pop();
    widget.onChange(_name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    if (widget.isRegistered) {
      return ShadDialog(
        title: const Text('Change Username'),
        description: Text(
          'You are registered on this server as "${widget.currentName}". The '
          'server always uses your registered name, so Rumble cannot change '
          'it. Ask a server admin to rename or unregister you.',
        ),
        actions: [
          ShadButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      );
    }

    final seconds = (widget.waitLeft().inMilliseconds / 1000).ceil();
    return ShadDialog(
      title: const Text('Change Username'),
      description: const Text(
        'Rumble has to reconnect to change your name. You drop out for a few '
        'seconds and the chat starts empty. The new name is saved for this '
        'server.',
      ),
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ShadButton(
          key: const ValueKey('change-username-confirm'),
          enabled: _canChange,
          onPressed: _submit,
          child: Text(seconds > 0 ? 'Wait $seconds s' : 'Reconnect'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShadInput(
              key: const ValueKey('new-username'),
              controller: _name,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            if (seconds > 0) ...[
              const SizedBox(height: 8),
              Text(
                'Reconnecting too often can get you banned from a server.',
                style: theme.textTheme.muted,
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'When disconnected, you can also change it in the server list '
              'under Edit.',
              style: theme.textTheme.muted,
            ),
          ],
        ),
      ),
    );
  }
}
