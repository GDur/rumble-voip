import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:rumble/overlay/overlay_ipc.dart';

const Color _kBrandGreen = Color(0xFF00FF7F);
// Idle: muted grey-green, so it reads as "not transmitting".
const Color _kIdleGreen = Color(0xFF5E7A68);
// The same whether they talk or not: a growing circle pushes the others around
// and out of the window, whose width counts on this size.
const double _kAvatarSize = 34;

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

class _OverlayUser {
  const _OverlayUser({
    required this.session,
    required this.name,
    required this.talking,
    this.avKey,
  });

  final int session;
  final String name;
  final bool talking;
  final int? avKey;
}

class _OverlayPttButtonState extends State<_OverlayPttButton> {
  ReceivePort? _port;
  bool _isTalking = false;
  bool _isMuted = false;
  bool _isSuppressed = false;
  bool _voiceProblem = false;

  // Who is around: other users in my channel, and the channel I talk into.
  bool _connected = false;
  String? _channel;
  int _otherCount = 0;
  List<_OverlayUser> _users = const [];
  final Map<int, ({int key, Uint8List bytes})> _avatars = {};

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

  int _windowWidthDp = kOverlayWindowDp;
  bool _windowDrag = false;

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
      if (data['resetWindow'] == true) _forgetWindow();

      final avatars = data['avatars'];
      if (avatars is Map) {
        // Bytes arrive only when new/changed; the key comes with the user.
        for (final e in avatars.entries) {
          _pendingAvatars[e.key as int] = e.value as Uint8List;
        }
      }
      final users = <_OverlayUser>[];
      for (final u in (data['users'] as List? ?? const [])) {
        u as Map;
        final session = u['session'] as int;
        final avKey = u['avKey'] as int?;
        final fresh = _pendingAvatars.remove(session);
        if (fresh != null && avKey != null) {
          _avatars[session] = (key: avKey, bytes: fresh);
        }
        users.add(
          _OverlayUser(
            session: session,
            name: (u['name'] as String?) ?? '',
            talking: u['talking'] == true,
            avKey: avKey,
          ),
        );
      }
      _pendingAvatars.clear();
      setState(() {
        _isTalking = data['isTalking'] == true;
        _isMuted = data['isMuted'] == true;
        _isSuppressed = data['isSuppressed'] == true;
        _connected = data['connected'] == true;
        _voiceProblem = data['voiceProblem'] == true;
        _channel = data['channel'] as String?;
        _otherCount = (data['otherCount'] as int?) ?? users.length;
        _users = users;
      });
      _syncWindow();
    } catch (_) {
      // Ignore malformed messages from the main isolate.
    }
  }

  final Map<int, Uint8List> _pendingAvatars = {};

  void _send(String action, [Map<String, Object?> extra = const {}]) {
    IsolateNameServer.lookupPortByName(
      kOverlayToMainPort,
    )?.send(jsonEncode({'action': action, ...extra}));
  }

  /// The native window may have been recreated at its initial size while this
  /// engine (and its state) lived on, so nothing about it can be assumed.
  void _forgetWindow() {
    _disarmTimer?.cancel();
    if (_pressed) _send('stop');
    _pressed = false;
    _moving = false;
    _dragArmed = false;
    _windowDrag = false;
    _windowWidthDp = 0;
  }

  /// Window width follows the number of avatars next to the button.
  int get _desiredWidthDp {
    if (!_connected) return kOverlayWindowDp;
    final avatars = _users.length + (_otherCount > _users.length ? 1 : 0);
    return (100 + avatars * 40).clamp(150, 340);
  }

  void _syncWindow({bool? drag}) {
    final width = _desiredWidthDp;
    final enabled = drag ?? _windowDrag;
    if (width == _windowWidthDp && enabled == _windowDrag) return;
    _windowWidthDp = width;
    _windowDrag = enabled;
    unawaited(_resize(width, enabled));
  }

  Future<void> _resize(int width, bool drag) async {
    try {
      final done = await FlutterOverlayWindow.resizeOverlay(
        width,
        kOverlayHeightDp,
        drag,
      );
      if (done == false) _windowWidthDp = 0; // try again on the next update
    } catch (_) {
      _windowWidthDp = 0;
    }
    // Not while a drag is armed: the main app would move us under the finger.
    if (!drag) _send('window', {'width': width});
  }

  void _setDrag(bool enabled) => _syncWindow(drag: enabled);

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
      // Make sure it was not dragged out of the screen.
      _send('window', {'width': _windowWidthDp});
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

  Widget _avatar(_OverlayUser u) {
    final trimmed = u.name.trim();
    final initial = trimmed.isEmpty
        ? '?'
        : String.fromCharCode(trimmed.runes.first).toUpperCase();
    final cached = _avatars[u.session];
    final bytes = (cached != null && cached.key == u.avKey)
        ? cached.bytes
        : null;
    final letter = Center(
      child: Text(
        initial,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.none,
        ),
      ),
    );
    // Only the ring and a glow show who talks
    return AnimatedContainer(
      key: ValueKey('overlay-avatar-${u.session}'),
      duration: const Duration(milliseconds: 120),
      width: _kAvatarSize,
      height: _kAvatarSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF22303F),
        boxShadow: u.talking
            ? [
                BoxShadow(
                  color: _kBrandGreen.withValues(alpha: 0.9),
                  blurRadius: 8,
                ),
              ]
            : const [],
      ),
      // Painted over the picture, which would shrink inside a normal border
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: u.talking ? _kBrandGreen : Colors.white30,
          width: 2.5,
        ),
      ),
      child: ClipOval(
        child: bytes != null
            ? Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => letter,
              )
            : letter,
      ),
    );
  }

  Widget _moreChip(int extra) => Container(
    width: _kAvatarSize,
    height: _kAvatarSize,
    alignment: Alignment.center,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      color: Color(0xFF22303F),
    ),
    child: Text(
      '+$extra',
      style: const TextStyle(
        color: Colors.white70,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        decoration: TextDecoration.none,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bool blocked = _isMuted || _isSuppressed;
    final bool active = !_moving && !blocked && (_pressed || _isTalking);

    final Color color = _moving
        ? Colors.lightBlueAccent
        : blocked
        ? Colors.redAccent
        : _voiceProblem
        ? Colors.amber
        : active
        ? _kBrandGreen
        : _kIdleGreen;

    // Small and quiet when idle, grows and lights up while transmitting.
    final double size = _moving
        ? 64
        : active
        ? 84
        : 52;

    final button = Listener(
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
    );

    final int extra = _otherCount - _users.length;

    // Channel label: always visible while connected, so you know where you
    // are; highlighted while you transmit into it.
    final channel = _channel;
    final Widget? label = (_connected && channel != null)
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: _voiceProblem
                  ? Colors.amber
                  : active
                  ? _kBrandGreen
                  : const Color(0xCC111A24),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _voiceProblem
                      ? Icons.warning_amber
                      : active
                      ? Icons.campaign
                      : Icons.tag,
                  size: 14,
                  color: active || _voiceProblem ? Colors.black : Colors.white70,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _voiceProblem ? 'Not sending: open app' : channel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active || _voiceProblem
                          ? Colors.black
                          : Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
          )
        : null;

    // Tapping it brings Rumble to the front
    final Widget? channelLabel = label == null
        ? null
        : GestureDetector(
            key: const ValueKey('overlay-channel'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _send('open'),
            child: Padding(
              // A bit more to hit than the pill itself
              padding: const EdgeInsets.fromLTRB(12, 2, 0, 2),
              child: label,
            ),
          );

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Channel name above the button. The slot is always there so the
          // button does not jump when the label appears.
          SizedBox(
            height: 24,
            child: Align(alignment: Alignment.centerRight, child: channelLabel),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 88,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Avatars give way first: the button must never be clipped,
                // not even while the window is still too narrow for them.
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    physics: const NeverScrollableScrollPhysics(),
                    // Room for the glow, which the scroll view would cut off.
                    // The window has these 4 dp to spare on the left.
                    padding: const EdgeInsets.fromLTRB(4, 8, 0, 8),
                    child: Row(
                      children: [
                        for (final u in _users)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _avatar(u),
                          ),
                        if (extra > 0)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _moreChip(extra),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: 88,
                  height: 88,
                  child: Center(child: button),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
