import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:rumble/overlay/overlay_ipc.dart';

const Color _kBrandGreen = Color(0xFF00FF7F);
// Idle: muted grey-green, so it reads as "not transmitting".
const Color _kIdleGreen = Color(0xFF5E7A68);

/// Entry point for the separate Flutter engine the "draw over other apps"
/// overlay runs in. Called from `overlayMain()` in lib/main.dart: the plugin
/// looks that entry point up by name in the root library only.
///
/// This isolate has no access to Provider/MumbleService/SettingsService from
/// the main app — all state and actions cross the isolate boundary as JSON
/// via `FlutterOverlayWindow.shareData` / `overlayListener`. See
/// lib/services/overlay_ptt_service.dart for the main-isolate side.
void runOverlayApp() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _OverlayApp());
}

class _OverlayApp extends StatelessWidget {
  const _OverlayApp();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      home: Material(
        type: MaterialType.transparency,
        child: _OverlayPttButton(),
      ),
    );
  }
}

class _OverlayPttButton extends StatefulWidget {
  const _OverlayPttButton();

  @override
  State<_OverlayPttButton> createState() => _OverlayPttButtonState();
}

class _OverlayPttButtonState extends State<_OverlayPttButton> {
  ReceivePort? _port;
  bool _isTalking = false;
  bool _isMuted = false;
  bool _isSuppressed = false;

  /// Finger is on the button for push-to-talk. Tracked locally so the button
  /// reacts instantly, independent of the round trip through the main app.
  bool _pressed = false;

  /// A quick tap just happened: native dragging is armed for a short moment,
  /// so tap + immediately press-and-drag moves the button instead of talking.
  bool _dragArmed = false;

  /// Current press is a move gesture (not push-to-talk).
  bool _moving = false;

  Timer? _disarmTimer;
  final Stopwatch _holdWatch = Stopwatch();

  static const Duration _tapMax = Duration(milliseconds: 300);
  static const Duration _armWindow = Duration(milliseconds: 400);

  @override
  void initState() {
    super.initState();
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(kMainToOverlayPort);
    IsolateNameServer.registerPortWithName(port.sendPort, kMainToOverlayPort);
    port.listen(_onMessage);
    _port = port;
    _send('hello'); // ask the main app for the current state
  }

  void _onMessage(dynamic message) {
    try {
      final data = message is String ? jsonDecode(message) : message;
      if (data is! Map) return;
      setState(() {
        _isTalking = data['isTalking'] == true;
        _isMuted = data['isMuted'] == true;
        _isSuppressed = data['isSuppressed'] == true;
      });
    } catch (_) {
      // Ignore malformed messages from the main isolate.
    }
  }

  void _send(String action) {
    IsolateNameServer.lookupPortByName(
      kOverlayToMainPort,
    )?.send(jsonEncode({'action': action}));
  }

  void _setDrag(bool enabled) {
    FlutterOverlayWindow.resizeOverlay(
      kOverlayWindowDp,
      kOverlayWindowDp,
      enabled,
    );
  }

  void _disarm() {
    _disarmTimer?.cancel();
    if (_dragArmed) {
      _dragArmed = false;
      _setDrag(false);
    }
  }

  void _onDown() {
    if (_dragArmed) {
      // Second press right after a tap: this is a move gesture.
      _disarmTimer?.cancel();
      setState(() => _moving = true);
      return;
    }
    _holdWatch
      ..reset()
      ..start();
    setState(() => _pressed = true);
    _send('start');
  }

  void _onUp() {
    if (_moving) {
      _moving = false;
      _dragArmed = false;
      _setDrag(false);
      setState(() {});
      return;
    }
    if (!_pressed) return;
    setState(() => _pressed = false);
    _send('stop');
    if (_holdWatch.elapsed < _tapMax) {
      // Quick tap: allow tap + press-and-drag to move the button.
      _dragArmed = true;
      _setDrag(true);
      _disarmTimer?.cancel();
      _disarmTimer = Timer(_armWindow, _disarm);
    }
  }

  @override
  void dispose() {
    _disarmTimer?.cancel();
    _port?.close();
    IsolateNameServer.removePortNameMapping(kMainToOverlayPort);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool blocked = _isMuted || _isSuppressed;
    final bool active = !_moving && !blocked && (_pressed || _isTalking);

    final Color color = _moving
        ? Colors.lightBlueAccent
        : blocked
        ? Colors.redAccent
        : active
        ? _kBrandGreen
        : _kIdleGreen;

    // Small and quiet when idle, grows and lights up while transmitting.
    final double size = _moving
        ? 64
        : active
        ? 84
        : 52;

    return Center(
      child: Listener(
        onPointerDown: (_) => _onDown(),
        onPointerUp: (_) => _onUp(),
        onPointerCancel: (_) => _onUp(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: active || _moving ? 0.95 : 0.8),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: active || _moving ? 0.6 : 0.25),
                blurRadius: active || _moving ? 20 : 6,
              ),
            ],
          ),
          child: Icon(
            _moving
                ? Icons.open_with
                // Crossed-out mic until the button is actually transmitting.
                : active
                ? Icons.mic
                : Icons.mic_off,
            color: active || _moving ? Colors.black : Colors.white,
            size: active ? 40 : 26,
          ),
        ),
      ),
    );
  }
}
