import 'dart:async';

import 'package:flutter/foundation.dart';

/// Where the "can others hear me?" test stands, or why it cannot run.
enum ConnectionTestState {
  muted,
  suppressed,
  noMicrophone,

  /// Say something: it is recorded and sent to nobody.
  recording,

  /// The server sends the recording back to you alone.
  listening,
  passed,

  /// It came back, but there was nothing to hear in it.
  silentMic,

  /// Nothing came back from the server.
  noAnswer,
}

/// Follows a connection test, which the engine runs, and judges it.
class ConnectionTest extends ChangeNotifier {
  ConnectionTest({
    required this.startEngine,
    required this.stopEngine,
    required this.micIsSilent,
  });

  /// As long as the engine records, `RECORD_TIME` in loopback.rs.
  static const recordTime = Duration(seconds: 3);

  /// The playback, and time for the last of it to come back.
  static const listenTime = Duration(milliseconds: 4500);
  static const passedShownFor = Duration(seconds: 10);

  final void Function() startEngine;
  final void Function() stopEngine;
  final bool Function() micIsSilent;

  ConnectionTestState? _state;
  Timer? _timer;
  bool _heard = false;

  ConnectionTestState? get state => _state;

  bool get running =>
      _state == ConnectionTestState.recording ||
      _state == ConnectionTestState.listening;

  /// Runs the test, or says why not with [blockedBy].
  void start([ConnectionTestState? blockedBy]) {
    if (running) return;
    _timer?.cancel();
    if (blockedBy != null) {
      _show(blockedBy);
      return;
    }
    _heard = false;
    startEngine();
    _show(ConnectionTestState.recording);
    _timer = Timer(recordTime, () {
      final silent = micIsSilent();
      _show(ConnectionTestState.listening);
      _timer = Timer(listenTime, () => _judge(silent: silent));
    });
  }

  /// The engine hears your own voice: the server sent it back.
  void ownVoiceHeard() {
    // Nothing of this test can arrive while it still records
    if (_state == ConnectionTestState.listening) _heard = true;
  }

  void _judge({required bool silent}) {
    if (!_heard) {
      _show(ConnectionTestState.noAnswer);
    } else if (silent) {
      _show(ConnectionTestState.silentMic);
    } else {
      _show(ConnectionTestState.passed);
      _timer = Timer(passedShownFor, close);
    }
  }

  /// Calls off a running test, or takes its result off the screen.
  void close() {
    if (running) stopEngine();
    _timer?.cancel();
    _timer = null;
    if (_state != null) _show(null);
  }

  void _show(ConnectionTestState? state) {
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
