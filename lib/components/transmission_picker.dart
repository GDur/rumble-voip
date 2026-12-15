import 'dart:math';

import 'package:flutter/material.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

String transmissionModeName(TransmissionMode mode) => switch (mode) {
  TransmissionMode.pushToTalk => 'Push to talk',
  TransmissionMode.voiceActivity => 'Voice activated',
  TransmissionMode.continuous => 'Always send',
};

String _shortName(TransmissionMode mode) => switch (mode) {
  TransmissionMode.pushToTalk => 'PTT',
  TransmissionMode.voiceActivity => 'Voice',
  TransmissionMode.continuous => 'Always',
};

String _explanation(TransmissionMode mode) => switch (mode) {
  TransmissionMode.pushToTalk => 'Sends while you hold the button',
  TransmissionMode.voiceActivity => 'Sends while you speak',
  TransmissionMode.continuous => 'Sends all the time',
};

/// Where a microphone level (0 to 1) sits on the meter (0 to 1). The meter is
/// in decibels, as speech and room noise are far down on a linear one.
double voiceLevelPosition(double level) {
  if (level <= 0) return 0;
  final db = 20 * log(level) / ln10;
  return ((db - kVoiceMinLevelOff) / -kVoiceMinLevelOff).clamp(0.0, 1.0);
}

/// Shows on the main screen how the microphone is sent, and changes it.
class TransmissionModeButton extends StatelessWidget {
  final MumbleService service;

  const TransmissionModeButton({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => Semantics(
        label:
            'Transmission: ${transmissionModeName(service.transmissionMode)}',
        child: ShadButton.outline(
          key: const ValueKey('transmission-button'),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          onPressed: () => showTransmissionSheet(context, service),
          trailing: const Icon(LucideIcons.chevronUp, size: 14),
          child: Text(_shortName(service.transmissionMode)),
        ),
      ),
    );
  }
}

void showTransmissionSheet(BuildContext context, MumbleService service) {
  showShadSheet(
    context: context,
    side: ShadSheetSide.bottom,
    // No wider than a phone, also in a large window
    builder: (context) => Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: ShadSheet(
          title: const Text('Transmission'),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TransmissionPicker(service: service),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The ways to send, and what belongs to the chosen one.
class TransmissionPicker extends StatelessWidget {
  final MumbleService service;

  const TransmissionPicker({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final current = service.transmissionMode;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final mode in TransmissionMode.values)
              _ModeRow(
                key: ValueKey('mode-${mode.name}'),
                mode: mode,
                selected: mode == current,
                onTap: () => service.setTransmissionMode(mode),
              ),
            if (current == TransmissionMode.voiceActivity) ...[
              const SizedBox(height: 12),
              VoiceLevelControl(service: service),
            ],
            if (service.echoCancellationForced) ...[
              const SizedBox(height: 8),
              Text(
                'Hold the big button to mute while you hold it. Tap it to '
                'stay muted.',
                key: const ValueKey('mute-hint'),
                style: theme.textTheme.muted,
              ),
              const SizedBox(height: 8),
              Text(
                'Echo cancellation stays on in this mode.',
                style: theme.textTheme.muted,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ModeRow extends StatelessWidget {
  final TransmissionMode mode;
  final bool selected;
  final VoidCallback onTap;

  const _ModeRow({
    super.key,
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final radius = BorderRadius.circular(8);

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? theme.colorScheme.accent
            : theme.colorScheme.accent.withValues(alpha: 0),
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transmissionModeName(mode),
                        style: theme.textTheme.small,
                      ),
                      const SizedBox(height: 4),
                      Text(_explanation(mode), style: theme.textTheme.muted),
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    LucideIcons.check,
                    size: 18,
                    color: theme.colorScheme.foreground,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The microphone's level and, on the same scale, how loud it has to be for
/// voice activation to send.
class VoiceLevelControl extends StatefulWidget {
  final MumbleService service;

  const VoiceLevelControl({super.key, required this.service});

  @override
  State<VoiceLevelControl> createState() => _VoiceLevelControlState();
}

class _VoiceLevelControlState extends State<VoiceLevelControl> {
  late double _minDb = widget.service.voiceMinLevelDb;
  late final _slider = ShadSliderController(initialValue: _minDb);

  @override
  void dispose() {
    _slider.dispose();
    super.dispose();
  }

  void _setMinimum(double db) {
    setState(() => _minDb = db);
    widget.service.setVoiceMinLevelDb(db);
  }

  /// The slider's own track is thin: meter and track together take the finger.
  void _setAt(double x, double width) {
    final db = kVoiceMinLevelOff * (1 - (x / width).clamp(0.0, 1.0));
    _slider.value = db;
    _setMinimum(db);
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final service = widget.service;
    final off = _minDb <= kVoiceMinLevelOff;
    final mark = (_minDb - kVoiceMinLevelOff) / -kVoiceMinLevelOff;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Minimum level', style: theme.textTheme.small),
            ),
            Text(
              off ? 'Off' : '${_minDb.round()} dB',
              style: theme.textTheme.muted,
            ),
          ],
        ),
        const SizedBox(height: 8),
        // As wide as the slider's track, so that the mark sits above its knob
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              key: const ValueKey('voice-min-level'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  _setAt(details.localPosition.dx, constraints.maxWidth),
              onHorizontalDragUpdate: (details) =>
                  _setAt(details.localPosition.dx, constraints.maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      service,
                      service.volumeNotifier,
                    ]),
                    builder: (context, _) => Container(
                      height: 16,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.muted,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Stack(
                        children: [
                          FractionallySizedBox(
                            key: const ValueKey('voice-level'),
                            widthFactor: service.micLevelAvailable
                                ? voiceLevelPosition(
                                    service.volumeNotifier.value,
                                  )
                                : 0,
                            heightFactor: 1,
                            child: ColoredBox(
                              // Grey where nothing of it reaches the server
                              color: service.micSilenced
                                  ? theme.colorScheme.mutedForeground
                                  : service.isTalking
                                  ? Colors.blueAccent
                                  : Colors.green,
                            ),
                          ),
                          if (!off)
                            Align(
                              alignment: Alignment(mark * 2 - 1, 0),
                              child: Container(
                                width: 2,
                                color: theme.colorScheme.foreground,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // Room for the knob, which is taller than its track
                  const SizedBox(height: 14),
                  ShadSlider(
                    controller: _slider,
                    min: kVoiceMinLevelOff,
                    max: 0,
                    thumbRadius: 10,
                    onChanged: _setMinimum,
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: service,
          builder: (context, _) => Text(
            !service.micLevelAvailable
                ? 'Connect to a server to see your level.'
                : service.micSilenced
                ? 'Muted: nothing is sent.'
                : service.isTalking
                ? 'Sending'
                : 'Not sending',
            key: const ValueKey('voice-level-status'),
            style: theme.textTheme.small,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Set the mark above what the bar shows while you are silent. All the '
          'way left, loudness does not matter.',
          style: theme.textTheme.muted,
        ),
      ],
    );
  }
}
