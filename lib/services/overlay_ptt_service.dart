import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart'
    show FlutterForegroundTask;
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
  Future<void>? _showing;
  int? _joinedChannelId;

  bool get isActive => _isActive;

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  OverlayPttService(this._mumbleService, this._settingsService) {
    if (!isSupported) return;
    _mumbleService.addListener(_onMumbleChanged);
    if (_settingsService.floatingPttEnabled) {
      unawaited(_ensureVisible());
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

    await _ensureVisible();
    return true;
  }

  /// Joining a channel is the moment the button is needed: bring it back if
  /// the system removed it or it ended up outside the screen.
  void _onMumbleChanged() {
    final channelId = _mumbleService.isConnected
        ? _mumbleService.self?.channelId
        : null;
    final joined = channelId != null && channelId != _joinedChannelId;
    _joinedChannelId = channelId;
    if (joined && _settingsService.floatingPttEnabled) {
      unawaited(_ensureVisible());
    } else {
      _pushStateToOverlay();
    }
  }

  Future<void> _ensureVisible() =>
      _showing ??= _show().whenComplete(() => _showing = null);

  Future<void> _show() async {
    try {
      // Never open the system settings from here; only enable() asks.
      if (!await FlutterOverlayWindow.isPermissionGranted()) return;
      if (_fromOverlay == null) _openPort();

      // Ask the system, not our own flag: the window can disappear (or survive
      // an app restart) without us knowing. Calling showOverlay while it is
      // already running would remove it.
      if (!await FlutterOverlayWindow.isActive()) {
        final views = PlatformDispatcher.instance.views;
        final dpr = views.isEmpty ? 3.0 : views.first.devicePixelRatio;
        await FlutterOverlayWindow.showOverlay(
          // Window size (px). Large enough for the pressed (enlarged) button.
          height: (kOverlayHeightDp * dpr).round(),
          width: (kOverlayWindowDp * dpr).round(),
          alignment: OverlayAlignment.centerRight,
          flag: OverlayFlag.defaultFlag,
          visibility: NotificationVisibility.visibilityPublic,
          positionGravity: PositionGravity.auto,
          // Drag is only switched on briefly by the overlay after a quick tap
          // (tap, then press-and-drag moves it); a plain press is
          // push-to-talk.
          enableDrag: false,
          overlayTitle: 'Rumble PTT',
          overlayContent: 'Floating push-to-talk button is active',
        );
        await _waitForOverlay(active: true);
      }

      _isActive = true;
      notifyListeners();
      _sentAvatars.clear();
      _pushStateToOverlay(resetWindow: true);
    } catch (e, st) {
      developer.log(
        'Could not show the floating button',
        error: e,
        stackTrace: st,
        name: 'OverlayPttService',
      );
    }
  }

  /// Starting and stopping the overlay service takes a moment.
  Future<void> _waitForOverlay({required bool active}) async {
    for (var i = 0; i < 40; i++) {
      if (await FlutterOverlayWindow.isActive() == active) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Pulls the window back if (part of) it is outside the screen. The position
  /// is relative to the right edge and the vertical centre, in dp.
  Future<void> _keepOnScreen(int widthDp) async {
    // Let the native snap-to-edge animation finish first.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final views = PlatformDispatcher.instance.views;
    if (!_isActive || views.isEmpty) return;
    final display = views.first.display;
    final screen = display.size / display.devicePixelRatio;

    final position = await FlutterOverlayWindow.getOverlayPosition();
    final maxX = math.max(0.0, screen.width - widthDp);
    // 64 dp spare for status and navigation bar.
    final maxY = math.max(0.0, (screen.height - kOverlayHeightDp) / 2 - 64);
    final x = position.x.clamp(0.0, maxX);
    final y = position.y.clamp(-maxY, maxY);
    if ((x - position.x).abs() >= 2 || (y - position.y).abs() >= 2) {
      await FlutterOverlayWindow.moveOverlay(OverlayPosition(x, y));
    }
  }

  Future<void> disable() async {
    if (!isSupported) return;
    await _showing;
    _isActive = false;
    _closePort();
    // closeOverlay never completes if there is nothing to close.
    if (await FlutterOverlayWindow.isActive()) {
      await FlutterOverlayWindow.closeOverlay();
      // So that switching it on again right away does not find the dying one.
      await _waitForOverlay(active: false);
    }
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
        case 'window':
          final width = data['width'];
          if (width is int && width > 0) unawaited(_keepOnScreen(width));
          break;
        case 'start':
          _mumbleService.startPushToTalk();
          break;
        case 'stop':
          _mumbleService.stopPushToTalk();
          break;
        case 'open':
          // The channel name was tapped. Android lets an app that may draw over
          // others come to the front from the background.
          FlutterForegroundTask.launchApp();
          break;
      }
    } catch (_) {
      // Ignore malformed messages from the overlay isolate.
    }
  }

  static int _avatarKey(Uint8List a) =>
      Object.hash(a.length, a.first, a[a.length ~/ 2], a.last);

  void _pushStateToOverlay({bool resetWindow = false}) {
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
      'resetWindow': resetWindow,
      'isTalking': _mumbleService.isTalking,
      'isMuted': _mumbleService.isMuted,
      'isSuppressed': _mumbleService.isSuppressed,
      'connected': _mumbleService.isConnected,
      'voiceProblem':
          _mumbleService.voiceProblem != null &&
          _mumbleService.voiceProblem != 'recovered' &&
          !_mumbleService.voiceRestartPending,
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
    _mumbleService.removeListener(_onMumbleChanged);
    _closePort();
    super.dispose();
  }
}
