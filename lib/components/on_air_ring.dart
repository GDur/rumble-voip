import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The ring around the microphone while your voice goes out. It stays, and
/// a new one keeps leaving it, growing and fading away.
class OnAirRing extends StatefulWidget {
  const OnAirRing({
    super.key,
    required this.active,
    required this.color,
    this.size = 48,
  });

  final bool active;
  final Color color;
  final double size;

  @override
  State<OnAirRing> createState() => _OnAirRingState();
}

class _OnAirRingState extends State<OnAirRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  );
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(OnAirRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  // The clock only runs while the ring is on, or a test could never settle
  void _sync() {
    if (widget.active && !_still) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _OnAirRingPainter(
          clock: _controller,
          active: widget.active,
          waves: !_still,
          color: widget.color,
        ),
      ),
    );
  }
}

/// Radius of the ring that stays, and how far a wave travels from it
const double kOnAirRingRadius = 16;
const double _waveReach = 10;

class _OnAirRingPainter extends CustomPainter {
  _OnAirRingPainter({
    required this.clock,
    required this.active,
    required this.waves,
    required this.color,
  }) : super(repaint: clock);

  final Animation<double> clock;
  final bool active;
  final bool waves;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!active) return;
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      kOnAirRingRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.9),
    );
    if (!waves) return;
    // Two waves, half a round apart: one leaves each second
    for (final shift in const [0.0, 0.5]) {
      final t = (clock.value + shift) % 1.0;
      canvas.drawCircle(
        center,
        kOnAirRingRadius + _waveReach * Curves.easeOut.transform(t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 - t
          ..color = color.withValues(alpha: 0.55 * math.pow(1 - t, 1.5)),
      );
    }
  }

  @override
  bool shouldRepaint(_OnAirRingPainter old) =>
      old.active != active || old.waves != waves || old.color != color;
}
