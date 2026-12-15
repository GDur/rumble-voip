import 'package:flutter/widgets.dart';

/// The text size of the device, times the one chosen in Rumble's settings.
class UserTextScaler extends TextScaler {
  final TextScaler system;
  final double factor;

  const UserTextScaler(this.system, this.factor);

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is UserTextScaler &&
      other.system == system &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(system, factor);
}
