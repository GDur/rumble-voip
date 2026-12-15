import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// Component: settings-section
// A group of settings under one heading. The heading is larger than a
// setting's name and there is more room above it than between two settings, so
// groups read apart without lines between them.
class SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  // The first group on a page starts right under the page title
  final bool first;

  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.first = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first) const SizedBox(height: 32),
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.foreground,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    );
  }
}
