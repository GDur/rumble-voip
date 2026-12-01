import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

const Color _kBrandGreen = Color(0xFF00FF7F);

/// Entry point for the separate Flutter engine the "draw over other apps"
/// overlay runs in. Must stay named `overlayMain` (that's the default entry
/// point name `flutter_overlay_window` looks for) and keep the
/// `vm:entry-point` pragma so it survives tree-shaking in release builds.
///
/// This isolate has no access to Provider/MumbleService/SettingsService from
/// the main app — all state and actions cross the isolate boundary as JSON
/// via `FlutterOverlayWindow.shareData` / `overlayListener`. See
/// lib/services/overlay_ptt_service.dart for the main-isolate side.
@pragma('vm:entry-point')
void overlayMain() {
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
  StreamSubscription<dynamic>? _sub;
  bool _isTalking = false;
  bool _isMuted = false;
  bool _isSuppressed = false;

  @override
  void initState() {
    super.initState();
    _sub = FlutterOverlayWindow.overlayListener.listen(_onMessage);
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
    FlutterOverlayWindow.shareData(jsonEncode({'action': action}));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool blocked = _isMuted || _isSuppressed;

    final Color color = blocked
        ? Colors.redAccent
        : _isTalking
        ? Colors.blueAccent
        : _kBrandGreen;

    return Center(
      child: Listener(
        onPointerDown: (_) => _send('start'),
        onPointerUp: (_) => _send('stop'),
        onPointerCancel: (_) => _send('stop'),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: 0.9),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.5),
                blurRadius: _isTalking ? 18 : 8,
              ),
            ],
          ),
          child: Icon(
            blocked ? Icons.mic_off : Icons.mic,
            color: blocked ? Colors.white : Colors.black,
            size: 32,
          ),
        ),
      ),
    );
  }
}
