import 'package:flutter/material.dart';
import 'package:rumble/services/server_trust.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// Component: changed-certificate-dialog
// Closes with true if you want to connect all the same
class ChangedCertificateDialog extends StatelessWidget {
  final ServerCertificateChanged change;

  const ChangedCertificateDialog({super.key, required this.change});

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final pairs = RegExp('..')
        .allMatches(change.fingerprint)
        .map((pair) => pair[0])
        .join(':');
    return ShadDialog.alert(
      title: Text('Is this still ${change.server.name}?'),
      description: Text(
        'The server shows another certificate than last time. That is normal '
        'after it was renewed or the server was set up again. If you do not '
        'know why, ask whoever runs it: someone else could be answering in '
        'its place. Your password has not been sent.',
      ),
      actions: [
        ShadButton.outline(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ShadButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Trust and connect'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'New certificate, valid from '
              '${DateFormat.yMMMd().format(change.validFrom.toLocal())}',
              style: theme.textTheme.small,
            ),
            const SizedBox(height: 4),
            SelectableText('SHA-256 $pairs', style: theme.textTheme.muted),
          ],
        ),
      ),
    );
  }
}
