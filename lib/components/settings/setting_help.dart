import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

// A plain-words explanation of one setting: what it is, then when to change it
class SettingHelp {
  final String what;
  final List<String> tips;

  const SettingHelp(this.what, [this.tips = const []]);
}

// Component: setting-label
// A setting's name with an (i) button that shows its explanation underneath
class SettingLabel extends StatefulWidget {
  final String title;
  final SettingHelp help;
  // A control that belongs on the same line, such as a switch
  final Widget? trailing;

  const SettingLabel({
    super.key,
    required this.title,
    required this.help,
    this.trailing,
  });

  @override
  State<SettingLabel> createState() => _SettingLabelState();
}

class _SettingLabelState extends State<SettingLabel> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      widget.title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Semantics(
                    label: 'Explain ${widget.title}',
                    child: ShadIconButton.ghost(
                      key: ValueKey('help-${widget.title}'),
                      width: 44,
                      height: 44,
                      onPressed: () => setState(() => _open = !_open),
                      icon: Icon(
                        LucideIcons.info,
                        size: 18,
                        color: _open
                            ? theme.colorScheme.primary
                            : theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.trailing != null) widget.trailing!,
          ],
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: HelpCard(widget.help),
          ),
      ],
    );
  }
}

// Component: help-card
// The explanation itself, as the (i) buttons show it
class HelpCard extends StatelessWidget {
  final SettingHelp help;

  const HelpCard(this.help, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final text = TextStyle(
      fontSize: 14,
      height: 1.45,
      color: theme.colorScheme.foreground,
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.muted.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(help.what, style: text),
          for (final tip in help.tips)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: text),
                  Expanded(child: Text(tip, style: text)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// Component: help-dialog
// For an (i) that has no room to unfold underneath
Future<void> showHelpDialog(
  BuildContext context,
  String title,
  SettingHelp help,
) {
  return showShadDialog<void>(
    context: context,
    builder: (context) => ShadDialog(
      title: Text(title),
      actions: [
        ShadButton(
          key: const ValueKey('help-dialog-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Got it'),
        ),
      ],
      child: ConstrainedBox(
        // Long texts scroll on small screens
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: HelpCard(help),
        ),
      ),
    ),
  );
}

// Component: advanced-section
// Fine-tuning that stays folded away until asked for
class AdvancedSection extends StatefulWidget {
  final List<Widget> children;

  const AdvancedSection({super.key, required this.children});

  @override
  State<AdvancedSection> createState() => _AdvancedSectionState();
}

class _AdvancedSectionState extends State<AdvancedSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.colorScheme.border)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const ValueKey('advanced-toggle'),
              onTap: () => setState(() => _open = !_open),
              highlightColor: theme.colorScheme.accent,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Advanced',
                        style: theme.textTheme.small.copyWith(
                          fontSize: 16,
                          color: theme.colorScheme.foreground,
                        ),
                      ),
                    ),
                    Icon(
                      _open
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      size: 20,
                      color: theme.colorScheme.mutedForeground,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_open) ...[const SizedBox(height: 8), ...widget.children],
      ],
    );
  }
}
