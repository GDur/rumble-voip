import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';

/// Bridges the main app isolate and the separate Flutter engine/isolate
/// used by the system-wide "draw over other apps" overlay (Android only).
///
/// The overlay runs its own Flutter engine (see lib/overlay/overlay_main.dart)
/// and cannot see [MumbleService] directly, so state and actions are relayed
/// as small JSON messages via `FlutterOverlayWindow.shareData` /
/// `FlutterOverlayWindow.overlayListener`.
class OverlayPttService extends ChangeNotifier {
  final MumbleService _mumbleService;
  final SettingsService _settingsService;

  StreamSubscription<dynamic>? _overlaySub;
  bool _isActive = false;

  bool get isActive => _isActive;

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  OverlayPttService(this._mumbleService, this._settingsService) {
    if (!isSupported) return;
    _mumbleService.addListener(_pushStateToOverlay);
    if (_settingsService.floatingPttEnabled) {
      // Fire and forget; enable() re-checks permission on its own.
      unawaited(enable());
    }
  }

  /// Requests the SYSTEM_ALERT_WINDOW permission (if needed) and shows the
  /// floating PTT overlay. Returns false if the permission was refused.
  Future<bool> enable() async {
    if (!isSupported) return false;

    final granted = await FlutterOverlayWindow.isPermissionGranted();
    if (!granted) {
      final requested = await FlutterOverlayWindow.requestPermission();
      if (requested != true) {
        await _settingsService.setFloatingPttEnabled(false);
        return false;
      }
    }

    if (!_isActive) {
      await FlutterOverlayWindow.showOverlay(
        height: 140,
        width: 140,
        alignment: OverlayAlignment.centerRight,
        flag: OverlayFlag.defaultFlag,
        visibility: NotificationVisibility.visibilityPublic,
        positionGravity: PositionGravity.auto,
        enableDrag: true,
        overlayTitle: 'Rumble PTT',
        overlayContent: 'Floating push-to-talk button is active',
      );
    }

    _overlaySub ??= FlutterOverlayWindow.overlayListener.listen(_onOverlayMessage);
    _isActive = true;
    notifyListeners();
    _pushStateToOverlay();
    return true;
  }

  Future<void> disable() async {
    if (!isSupported) return;
    await _overlaySub?.cancel();
    _overlaySub = null;
    if (_isActive) {
      await FlutterOverlayWindow.closeOverlay();
    }
    _isActive = false;
    notifyListeners();
  }

  void _onOverlayMessage(dynamic message) {
    try {
      final data = message is String ? jsonDecode(message) : message;
      if (data is! Map) return;
      switch (data['action']) {
        case 'start':
          _mumbleService.startPushToTalk();
          break;
        case 'stop':
          _mumbleService.stopPushToTalk();
          break;
      }
    } catch (_) {
      // Ignore malformed messages from the overlay isolate.
    }
  }

  void _pushStateToOverlay() {
    if (!_isActive) return;
    FlutterOverlayWindow.shareData(
      jsonEncode({
        'isTalking': _mumbleService.isTalking,
        'isMuted': _mumbleService.isMuted,
        'isSuppressed': _mumbleService.isSuppressed,
      }),
    );
  }

  @override
  void dispose() {
    _mumbleService.removeListener(_pushStateToOverlay);
    _overlaySub?.cancel();
    super.dispose();
  }
}
