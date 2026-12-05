import 'dart:collection';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:rumble/src/rust/api/client.dart';

/// Collects the audio engine's readings while the echo readout is open, apart
/// for echo cancellation off and on.
class EchoReadout extends ChangeNotifier {
  // Left out after a switch: the canceller needs a moment to adapt
  static const warmUpReadings = 4;
  static const _minSeconds = 3;

  final off = EchoAverage();
  final on = EchoAverage();

  bool _isOpen = false;
  EchoReading? _latest;
  bool? _aec;
  int _warmUp = warmUpReadings;

  bool get isOpen => _isOpen;
  EchoReading? get latest => _latest;

  /// How much quieter the outgoing audio is with the canceller on, or null
  /// until both have been measured long enough.
  double? get removedDb {
    if (off.seconds < _minSeconds || on.seconds < _minSeconds) return null;
    return off.outgoingDb - on.outgoingDb;
  }

  /// A louder echo in one run would make [removedDb] misleading. Judged by the
  /// raw microphone, as the speaker level ignores the system volume.
  bool get echoLevelsDiffer =>
      removedDb != null && (off.micDb - on.micDb).abs() > 3;

  void toggle() => _isOpen ? close() : _open();

  void _open() {
    _isOpen = true;
    reset();
  }

  void close() {
    if (!_isOpen) return;
    _isOpen = false;
    notifyListeners();
  }

  void reset() {
    off.clear();
    on.clear();
    _latest = null;
    _aec = null;
    notifyListeners();
  }

  void add(EchoReading reading) {
    if (!_isOpen) return;
    if (reading.aec != _aec) {
      _aec = reading.aec;
      _warmUp = warmUpReadings;
    }
    _latest = reading;
    // Pauses say nothing about the echo
    if (reading.speakerActive) {
      if (_warmUp > 0) {
        _warmUp--;
      } else {
        (reading.aec ? on : off).add(reading);
      }
    }
    notifyListeners();
  }
}

/// Mean levels of the last readings during which the speaker was playing.
class EchoAverage {
  // A reading covers half a second, so this is 10 s. Older ones drop out, or
  // the canceller's slow start would dominate the mean.
  static const _capacity = 20;

  final _readings = ListQueue<EchoReading>();

  double get seconds => _readings.length / 2;
  double get speakerDb => _mean((r) => r.speakerDb);
  double get micDb => _mean((r) => r.micDb);
  double get outgoingDb => _mean((r) => r.outgoingDb);

  void add(EchoReading reading) {
    _readings.add(reading);
    if (_readings.length > _capacity) _readings.removeFirst();
  }

  void clear() => _readings.clear();

  // Averaged as power, the way sound adds up
  double _mean(double Function(EchoReading) db) {
    var sum = 0.0;
    for (final reading in _readings) {
      sum += pow(10, db(reading) / 10);
    }
    return 10 * log(sum / _readings.length) / ln10;
  }
}
