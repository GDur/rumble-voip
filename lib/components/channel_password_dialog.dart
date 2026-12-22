import 'package:flutter/material.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// Component: channel-password-dialog
// Closes with the password to try. A server only says that you may not enter,
// not whether a password would help.
class ChannelPasswordDialog extends StatefulWidget {
  final LockedChannel locked;

  const ChannelPasswordDialog({super.key, required this.locked});

  @override
  State<ChannelPasswordDialog> createState() => _ChannelPasswordDialogState();
}

class _ChannelPasswordDialogState extends State<ChannelPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _password.text.trim();
    if (password.isNotEmpty) Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.locked.channel.name;
    return ShadDialog(
      title: Text(
        widget.locked.wrongPassword ? 'Wrong password' : '$name is locked',
      ),
      description: Text(
        widget.locked.wrongPassword
            ? 'That did not open $name. Try again?'
            : 'You may not enter this channel. If it has a password, type it '
                  'here. Rumble remembers it.',
      ),
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ShadButton(
          enabled: _password.text.trim().isNotEmpty,
          onPressed: _submit,
          child: const Text('Enter'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: ShadInput(
          controller: _password,
          autofocus: true,
          obscureText: true,
          placeholder: const Text('Channel password'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
    );
  }
}
