import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:rumble/overlay/overlay_ipc.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';

/// Bridges the main app isolate and the separate Flutter engine/isolate
/// used by the system-wide "draw over other apps" overlay (Android only).
///
/// The overlay runs its own Flutter engine (see lib/overlay/overlay_main.dart)
/// and cannot see [MumbleService] directly, so state and actions are relayed
/// as small JSON messages over `IsolateNameServer` ports (see overlay_ipc.dart).
class OverlayPttService extends ChangeNotifier {
  final MumbleService _mumbleService;
  final SettingsService _settingsService;

  ReceivePort? _fromOverlay;

  /// session -> content key of the avatar the overlay already has, so avatar
  /// bytes are only sent once (and again after the overlay says hello).
  final Map<int, int> _sentAvatars = {};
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

    _openPort();

    if (!_isActive) {
      final views = PlatformDispatcher.instance.views;
      final dpr = views.isEmpty ? 3.0 : views.first.devicePixelRatio;
      final windowPx = (kOverlayWindowDp * dpr).round();
      final windowHeightPx = (kOverlayHeightDp * dpr).round();
      await FlutterOverlayWindow.showOverlay(
        // Window size (px). Large enough for the pressed (enlarged) button.
        height: windowHeightPx,
        width: windowPx,
        alignment: OverlayAlignment.centerRight,
        flag: OverlayFlag.defaultFlag,
        visibility: NotificationVisibility.visibilityPublic,
        positionGravity: PositionGravity.auto,
        // Drag is only switched on briefly by the overlay after a quick tap
        // (tap, then press-and-drag moves it); a plain press is push-to-talk.
        enableDrag: false,
        overlayTitle: 'Rumble PTT',
        overlayContent: 'Floating push-to-talk button is active',
      );
    }

    _isActive = true;
    notifyListeners();
    _pushStateToOverlay();
    return true;
  }

  Future<void> disable() async {
    if (!isSupported) return;
    _closePort();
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
        case 'hello':
          // The overlay just (re)started: give it the full current state.
          _sentAvatars.clear();
          _pushStateToOverlay();
          break;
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

  static int _avatarKey(Uint8List a) =>
      Object.hash(a.length, a.first, a[a.length ~/ 2], a.last);

  void _pushStateToOverlay() {
    if (!_isActive) return;
    final port = IsolateNameServer.lookupPortByName(kMainToOverlayPort);
    if (port == null) return;

    final self = _mumbleService.self;
    String? channel;
    final users = <Map<String, Object?>>[];
    final avatars = <int, Uint8List>{};
    var otherCount = 0;

    if (_mumbleService.isConnected && self != null) {
      try {
        channel = _mumbleService.currentChannelName;
      } catch (_) {
        channel = null;
      }
      final talking = _mumbleService.talkingUsers;
      final others =
          _mumbleService.users
              .where(
                (u) => u.channelId == self.channelId && u.session != self.session,
              )
              .toList()
            ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      otherCount = others.length;
      for (final u in others.take(kOverlayMaxUsers)) {
        final av = u.avatar;
        int? key;
        if (av != null && av.isNotEmpty) {
          key = _avatarKey(av);
          if (_sentAvatars[u.session] != key) {
            avatars[u.session] = av;
            _sentAvatars[u.session] = key;
          }
        }
        users.add({
          'session': u.session,
          'name': u.name,
          'talking': talking[u.session] == true,
          'avKey': key,
        });
      }
    } else {
      _sentAvatars.clear();
    }

    port.send({
      'isTalking': _mumbleService.isTalking,
      'isMuted': _mumbleService.isMuted,
      'isSuppressed': _mumbleService.isSuppressed,
      'connected': _mumbleService.isConnected,
      'channel': channel,
      'otherCount': otherCount,
      'users': users,
      'avatars': avatars,
    });
  }

  void _openPort() {
    _closePort();
    final port = ReceivePort();
    IsolateNameServer.registerPortWithName(port.sendPort, kOverlayToMainPort);
    port.listen(_onOverlayMessage);
    _fromOverlay = port;
  }

  void _closePort() {
    _fromOverlay?.close();
    _fromOverlay = null;
    IsolateNameServer.removePortNameMapping(kOverlayToMainPort);
  }

  @override
  void dispose() {
    _mumbleService.removeListener(_pushStateToOverlay);
    _closePort();
    super.dispose();
  }
}
