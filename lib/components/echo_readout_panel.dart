import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/services/echo_readout.dart';

// Component: echo-readout
// A test aid: shows in numbers how much echo the canceller removes
class EchoReadoutPanel extends StatelessWidget {
  final EchoReadout readout;

  const EchoReadoutPanel({super.key, required this.readout});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: readout,
      builder: (context, _) =>
          readout.isOpen ? _panel(context) : const SizedBox.shrink(),
    );
  }

  Widget _panel(BuildContext context) {
    final theme = ShadTheme.of(context);
    final small = theme.textTheme.small.copyWith(fontSize: 12);
    final muted = theme.textTheme.muted.copyWith(fontSize: 11);
    final now = readout.latest;
    final removed = readout.removedDb;

    String db(double value) => '${value.round()} dB';
    String average(EchoAverage a, double Function(EchoAverage) value) =>
        a.seconds == 0 ? '–' : db(value(a));

    TableRow row(String label, String off, String on, String current) =>
        TableRow(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Text(label, style: muted),
            ),
            for (final cell in [off, on, current])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Text(cell, style: small, textAlign: TextAlign.right),
              ),
          ],
        );

    final String result;
    if (now == null) {
      result = 'Waiting for audio…';
    } else if (removed != null) {
      final quieter = removed.round();
      result = quieter < 0
          ? 'With AEC on, outgoing is ${-quieter} dB louder.'
          : 'With AEC on, outgoing is $quieter dB quieter.';
    } else {
      result =
          'Let the other side talk, once with AEC off and once with it on.';
    }

    return Container(
      key: const ValueKey('echo-readout'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.background,
        border: Border(top: BorderSide(color: theme.colorScheme.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Echo readout', style: theme.textTheme.small)),
              ShadButton.ghost(
                size: ShadButtonSize.sm,
                onPressed: readout.reset,
                child: const Text('Reset'),
              ),
              ShadIconButton.ghost(
                key: const ValueKey('echo-readout-close'),
                icon: const Icon(LucideIcons.x, size: 16),
                onPressed: readout.close,
              ),
            ],
          ),
          Table(
            columnWidths: const {0: FlexColumnWidth(1.4)},
            defaultColumnWidth: const FlexColumnWidth(),
            // Labels and numbers differ in size
            defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              row('', 'AEC off', 'AEC on', 'Now'),
              row(
                'Speaker',
                average(readout.off, (a) => a.speakerDb),
                average(readout.on, (a) => a.speakerDb),
                now == null ? '–' : db(now.speakerDb),
              ),
              row(
                'Microphone',
                average(readout.off, (a) => a.micDb),
                average(readout.on, (a) => a.micDb),
                now == null ? '–' : db(now.micDb),
              ),
              row(
                'Outgoing',
                average(readout.off, (a) => a.outgoingDb),
                average(readout.on, (a) => a.outgoingDb),
                now == null ? '–' : db(now.outgoingDb),
              ),
              row(
                'Measured',
                '${readout.off.seconds.floor()} s',
                '${readout.on.seconds.floor()} s',
                '',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(result, style: theme.textTheme.small),
          if (readout.echoLevelsDiffer)
            Text(
              'The microphone heard more in one run, so compare with care.',
              style: muted,
            ),
          if (now != null) ...[
            const SizedBox(height: 4),
            Text(
              'Queue to the canceller: ${now.queueMs} ms. '
              'Speaker audio that arrives after its echo is not cancelled.',
              style: muted,
            ),
            if (now.delayMs != null)
              Text(
                'Canceller estimate: echo delay ${now.delayMs} ms'
                '${now.filterDb == null ? '' : ', filter ${db(now.filterDb!)}'}',
                style: muted,
              ),
          ],
          Text(
            'Averages cover the last 10 s of speaker sound. 0 dB is the loudest.',
            style: muted,
          ),
        ],
      ),
    );
  }
}
