import 'package:rumble/src/rust/mumble/config.dart';
import 'dart:math';
import 'dart:convert';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:rumble/models/server.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PttKey { none, control, shift, alt, command, capsLock }

/// The voice activation minimum at which loudness does not matter, in dB.
const double kVoiceMinLevelOff = -60;

// How big text is, against the size the app had before this could be chosen
const double kDefaultTextScale = 0.9;
const double kMinTextScale = 0.7;
const double kMaxTextScale = 1.3;

class SettingsService extends ChangeNotifier {
  static const String _kPttKey = 'ptt_key';
  static const String _kPttSuppress = 'ptt_suppress';
  static const String _kThemeMode = 'theme_mode';
  static const String _kTextScale = 'text_scale';
  static const String _kCustomHotkey = 'custom_hotkey';
  static const String _kHotkeyBindings = 'hotkey_bindings';
  static const String _kWindowWidth = 'window_width';
  static const String _kWindowHeight = 'window_height';
  static const String _kWindowX = 'window_x';
  static const String _kWindowY = 'window_y';
  static const String _kReconnectToLastServer = 'reconnect_last_server';
  static const String _kLastServerJson = 'last_server_json';
  static const String _kCaptureDeviceId = 'capture_device_id';
  static const String _kPlaybackDeviceId = 'playback_device_id';
  static const String _kInputGain = 'input_gain';
  static const String _kOutputVolume = 'output_volume';
  static const String _kIgnoreAccessibility = 'ignore_accessibility';
  static const String _kUserVolumes = 'user_volumes';
  static const String _kMutedUsers = 'muted_users';
  static const String _kSounds = 'sounds';
  static const String _kChatNotifications = 'chat_notifications';
  static const String _kServerCertificates = 'server_certificates';
  static const String _kShowVolumeIndicator = 'show_volume_indicator';
  static const String _kOutgoingAudioBitrate = 'outgoing_audio_bitrate';
  static const String _kOutgoingAudioMsPerPacket = 'outgoing_audio_ms_per_packet';
  static const String _kIncomingJitterBufferMs = 'incoming_jitter_buffer_ms';
  static const String _kPlaybackHwBufferMs = 'playback_hw_buffer_ms';
  static const String _kRememberLastChannel = 'remember_last_channel';
  static const String _kHideEmptyChannels = 'hide_empty_channels';
  static const String _kAlwaysShownChannels = 'always_shown_channels';
  static const String _kPttHoldMs = 'ptt_hold_ms';
  static const String _kPtStartDelayMs = 'ptt_start_delay_ms';
  static const String _kFloatingPttEnabled = 'floating_ptt_enabled';
  // Not 'echo_cancellation': test builds kept an "off" from trying it out under
  // that name, and echo cancellation is meant to start on
  static const String _kEchoCancellation = 'echo_cancellation_choice';
  static const String _kTransmissionMode = 'transmission_mode';
  static const String _kVoiceMinLevel = 'voice_min_level_db';

  final SharedPreferences _prefs;

  PttKey _pttKey;
  bool _pttSuppress;
  ThemeMode _themeMode;
  double _textScale;
  Map<String, dynamic>? _customHotkey;
  List<Map<String, dynamic>> _hotkeyBindings;
  bool _reconnectToLastServer;
  String? _lastServerJson;
  String? _captureDeviceId;
  String? _playbackDeviceId;
  double _inputGain;
  double _outputVolume;
  bool _ignoreAccessibility;
  bool _showVolumeIndicator;
  final Map<String, double> _userVolumes;
  final Set<String> _mutedUsers;
  int _outgoingAudioBitrate;
  int _outgoingAudioMsPerPacket;
  int _incomingJitterBufferMs;
  int _playbackHwBufferMs;
  bool _rememberLastChannel;
  bool _hideEmptyChannels;
  // 'serverId/channelId' of channels that stay in view while empty ones hide
  final Set<String> _alwaysShownChannels;
  int _pttHoldMs;
  int _pttStartDelayMs;
  bool _floatingPttEnabled;
  bool _echoCancellation;
  TransmissionMode _transmissionMode;
  double _voiceMinLevelDb;

  SettingsService(this._prefs)
    : _pttKey = PttKey.values[_prefs.getInt(_kPttKey) ?? 0],
      _pttSuppress = _prefs.getBool(_kPttSuppress) ?? true,
      _echoCancellation = _prefs.getBool(_kEchoCancellation) ?? true,
      _transmissionMode = TransmissionMode.values.firstWhere(
        (mode) => mode.name == _prefs.getString(_kTransmissionMode),
        orElse: () => TransmissionMode.pushToTalk,
      ),
      _voiceMinLevelDb =
          _prefs.getDouble(_kVoiceMinLevel) ?? kVoiceMinLevelOff,
      _themeMode = ThemeMode.values[_prefs.getInt(_kThemeMode) ?? 2],
      _textScale = (_prefs.getDouble(_kTextScale) ?? kDefaultTextScale).clamp(
        kMinTextScale,
        kMaxTextScale,
      ),
      _reconnectToLastServer = _prefs.getBool(_kReconnectToLastServer) ?? false,
      _lastServerJson = _prefs.getString(_kLastServerJson),
      _captureDeviceId = _prefs.getString(_kCaptureDeviceId),
      _playbackDeviceId = _prefs.getString(_kPlaybackDeviceId),
      _inputGain = _prefs.getDouble(_kInputGain) ?? 1.0,
      _outputVolume = _prefs.getDouble(_kOutputVolume) ?? 1.0,
      _ignoreAccessibility = _prefs.getBool(_kIgnoreAccessibility) ?? false,
      _showVolumeIndicator = _prefs.getBool(_kShowVolumeIndicator) ?? true,
      _outgoingAudioBitrate = _prefs.getInt(_kOutgoingAudioBitrate) ?? 72000,
      _outgoingAudioMsPerPacket = _prefs.getInt(_kOutgoingAudioMsPerPacket) ?? 10,
      _incomingJitterBufferMs = _prefs.getInt(_kIncomingJitterBufferMs) ?? 40,
      _playbackHwBufferMs = _prefs.getInt(_kPlaybackHwBufferMs) ?? 0,
      _rememberLastChannel = _prefs.getBool(_kRememberLastChannel) ?? true,
      _hideEmptyChannels = _prefs.getBool(_kHideEmptyChannels) ?? false,
      _alwaysShownChannels = (_prefs.getStringList(_kAlwaysShownChannels) ?? [])
          .toSet(),
      _pttHoldMs = _prefs.getInt(_kPttHoldMs) ?? 200,
      _pttStartDelayMs = _prefs.getInt(_kPtStartDelayMs) ?? 0,
      _floatingPttEnabled = _prefs.getBool(_kFloatingPttEnabled) ?? false,
      _hotkeyBindings = [],
      _userVolumes = {},
      _mutedUsers = {...?_prefs.getStringList(_kMutedUsers)} {
    // Load user volumes
    final List<String>? userVols = _prefs.getStringList(_kUserVolumes);
    if (userVols != null) {
      for (final s in userVols) {
        // The name may have a colon in it too
        final split = s.lastIndexOf(':');
        if (split < 0) continue;
        final vol = double.tryParse(s.substring(split + 1));
        if (vol != null) _userVolumes[s.substring(0, split)] = vol;
      }
    }

    final String? customJson = _prefs.getString(_kCustomHotkey);
    if (customJson != null) {
      try {
        _customHotkey = Map<String, dynamic>.from(
          Uri.parse('http://foo?$customJson').queryParameters,
        );
        // Migrating old custom hotkey to new list if not already there
        if (_customHotkey != null) {
           _hotkeyBindings.add({
             'action': 'pushToTalk',
             ..._customHotkey!,
           });
        }
      } catch (_) {}
    }

    final List<String>? bindingsJson = _prefs.getStringList(_kHotkeyBindings);
    if (bindingsJson != null) {
      _hotkeyBindings = bindingsJson
          .map((s) => jsonDecode(s))
          .cast<Map<String, dynamic>>()
          .toList();
    }
  }

  PttKey get pttKey => _pttKey;
  bool get pttSuppress => _pttSuppress;
  bool get echoCancellation => _echoCancellation;
  TransmissionMode get transmissionMode => _transmissionMode;
  double get voiceMinLevelDb => _voiceMinLevelDb;
  ThemeMode get themeMode => _themeMode;
  double get textScale => _textScale;
  Map<String, dynamic>? get customHotkey => _customHotkey;
  bool get reconnectToLastServer => _reconnectToLastServer;
  String? get lastServerJson => _lastServerJson;
  String? get captureDeviceId => _captureDeviceId;
  String? get playbackDeviceId => _playbackDeviceId;
  double get inputGain => _inputGain;
  double get outputVolume => _outputVolume;
  bool get ignoreAccessibility => _ignoreAccessibility;
  bool get showVolumeIndicator => _showVolumeIndicator;
  int get outgoingAudioBitrate => _outgoingAudioBitrate;
  int get outgoingAudioMsPerPacket => _outgoingAudioMsPerPacket;
  // At 0 the player never fills its buffer, so nobody would be heard
  int get incomingJitterBufferMs => max(10, _incomingJitterBufferMs);
  int get playbackHwBufferMs => _playbackHwBufferMs;
  bool get rememberLastChannel => _rememberLastChannel;
  bool get hideEmptyChannels => _hideEmptyChannels;
  int get pttHoldMs => _pttHoldMs;
  int get pttStartDelayMs => _pttStartDelayMs;
  bool get floatingPttEnabled => _floatingPttEnabled;
  List<Map<String, dynamic>> get hotkeyBindings => List.unmodifiable(_hotkeyBindings);
  Map<String, double> get userVolumes => Map.unmodifiable(_userVolumes);

  double? get windowWidth => _prefs.getDouble(_kWindowWidth);
  double? get windowHeight => _prefs.getDouble(_kWindowHeight);
  double? get windowX => _prefs.getDouble(_kWindowX);
  double? get windowY => _prefs.getDouble(_kWindowY);

  Future<void> setTextScale(double scale) async {
    _textScale = scale.clamp(kMinTextScale, kMaxTextScale);
    await _prefs.setDouble(_kTextScale, _textScale);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await _prefs.setInt(_kThemeMode, mode.index);
    notifyListeners();
  }

  Future<void> setPttKey(PttKey key) async {
    _pttKey = key;
    await _prefs.setInt(_kPttKey, key.index);
    if (key != PttKey.none) {
      _customHotkey = null; // Clear custom when preset is chosen
      await _prefs.remove(_kCustomHotkey);
    }
    notifyListeners();
  }

  Future<void> setEchoCancellation(bool enabled) async {
    _echoCancellation = enabled;
    await _prefs.setBool(_kEchoCancellation, enabled);
    notifyListeners();
  }

  Future<void> setTransmissionMode(TransmissionMode mode) async {
    _transmissionMode = mode;
    await _prefs.setString(_kTransmissionMode, mode.name);
    notifyListeners();
  }

  Future<void> setVoiceMinLevelDb(double db) async {
    _voiceMinLevelDb = db;
    await _prefs.setDouble(_kVoiceMinLevel, db);
    notifyListeners();
  }

  Future<void> setPttSuppress(bool suppress) async {
    _pttSuppress = suppress;
    await _prefs.setBool(_kPttSuppress, suppress);
    notifyListeners();
  }

  Future<void> setCustomHotkey(Map<String, dynamic>? hotkey) async {
    _customHotkey = hotkey;
    if (hotkey != null) {
      _pttKey = PttKey.none; // Clear preset when custom is chosen
      await _prefs.setInt(_kPttKey, PttKey.none.index);
      await _prefs.setString(
        _kCustomHotkey,
        Uri(
          queryParameters: hotkey.map((k, v) => MapEntry(k, v.toString())),
        ).query,
      );
    } else {
      await _prefs.remove(_kCustomHotkey);
    }
    notifyListeners();
  }

  Future<void> addHotkeyBinding(Map<String, dynamic> hotkey) async {
    // Default to suppressing if not specified
    if (!hotkey.containsKey('suppress')) {
      hotkey['suppress'] = true;
    }
    _hotkeyBindings.add(hotkey);
    await _saveHotkeyBindings();
    notifyListeners();
  }

  Future<void> updateHotkeyBinding(int index, Map<String, dynamic> binding) async {
    if (index >= 0 && index < _hotkeyBindings.length) {
      _hotkeyBindings[index] = binding;
      await _saveHotkeyBindings();
      notifyListeners();
    }
  }

  Future<void> removeHotkeyBinding(int index) async {
    if (index >= 0 && index < _hotkeyBindings.length) {
      _hotkeyBindings.removeAt(index);
      await _saveHotkeyBindings();
      notifyListeners();
    }
  }

  Future<void> _saveHotkeyBindings() async {
    final List<String> bindingsJson = _hotkeyBindings
        .map((b) => jsonEncode(b))
        .toList();
    await _prefs.setStringList(_kHotkeyBindings, bindingsJson);
  }

  Future<void> setWindowSize(Size size) async {
    await _prefs.setDouble(_kWindowWidth, size.width);
    await _prefs.setDouble(_kWindowHeight, size.height);
  }

  Future<void> setWindowPosition(Offset position) async {
    await _prefs.setDouble(_kWindowX, position.dx);
    await _prefs.setDouble(_kWindowY, position.dy);
  }

  Future<void> setReconnectToLastServer(bool value) async {
    _reconnectToLastServer = value;
    await _prefs.setBool(_kReconnectToLastServer, value);
    notifyListeners();
  }

  Future<void> setLastServerJson(String? json) async {
    _lastServerJson = json;
    if (json != null) {
      await _prefs.setString(_kLastServerJson, json);
    } else {
      await _prefs.remove(_kLastServerJson);
    }
    notifyListeners();
  }

  Future<void> setCaptureDeviceId(String? id) async {
    _captureDeviceId = id;
    if (id != null) {
      await _prefs.setString(_kCaptureDeviceId, id);
    } else {
      await _prefs.remove(_kCaptureDeviceId);
    }
    notifyListeners();
  }

  Future<void> setPlaybackDeviceId(String? id) async {
    _playbackDeviceId = id;
    if (id != null) {
      await _prefs.setString(_kPlaybackDeviceId, id);
    } else {
      await _prefs.remove(_kPlaybackDeviceId);
    }
    notifyListeners();
  }

  Future<void> setInputGain(double gain) async {
    _inputGain = gain;
    await _prefs.setDouble(_kInputGain, gain);
    notifyListeners();
  }

  Future<void> setOutputVolume(double volume) async {
    _outputVolume = volume;
    await _prefs.setDouble(_kOutputVolume, volume);
    notifyListeners();
  }

  Future<void> setIgnoreAccessibility(bool value) async {
    _ignoreAccessibility = value;
    await _prefs.setBool(_kIgnoreAccessibility, value);
    notifyListeners();
  }

  Future<void> setShowVolumeIndicator(bool value) async {
    _showVolumeIndicator = value;
    await _prefs.setBool(_kShowVolumeIndicator, value);
    notifyListeners();
  }

  Future<void> setUserVolume(String name, double volume) async {
    _userVolumes[name] = volume;
    final List<String> userVols =
        _userVolumes.entries.map((e) => '${e.key}:${e.value}').toList();
    await _prefs.setStringList(_kUserVolumes, userVols);
    notifyListeners();
  }

  double getUserVolume(String name) {
    return _userVolumes[name] ?? 1.0;
  }

  Map<String, dynamic> get _serverCertificates =>
      jsonDecode(_prefs.getString(_kServerCertificates) ?? '{}');

  static String _addressOf(MumbleServer server) =>
      '${server.host.trim().toLowerCase()}:${server.port}';

  /// Fingerprints the server had last time. Null if you have never been there,
  /// empty if an authority vouched for it. By address, as entries can share it.
  Set<String>? knownCertificates(MumbleServer server) =>
      (_serverCertificates[_addressOf(server)] as List?)?.cast<String>().toSet();

  Future<void> rememberCertificates(
    MumbleServer server,
    Set<String> fingerprints,
  ) async {
    final known = knownCertificates(server);
    if (known != null && setEquals(known, fingerprints)) return;
    await _prefs.setString(
      _kServerCertificates,
      jsonEncode({
        ..._serverCertificates,
        _addressOf(server): fingerprints.toList(),
      }),
    );
  }

  /// Short sounds when people come and go, for messages and for muting
  bool get sounds => _prefs.getBool(_kSounds) ?? true;

  Future<void> setSounds(bool value) async {
    await _prefs.setBool(_kSounds, value);
    notifyListeners();
  }

  /// Tell about messages while Rumble is not in front
  bool get chatNotifications => _prefs.getBool(_kChatNotifications) ?? true;

  Future<void> setChatNotifications(bool value) async {
    await _prefs.setBool(_kChatNotifications, value);
    notifyListeners();
  }

  /// People you do not want to hear, by name
  bool isUserMuted(String name) => _mutedUsers.contains(name);

  Future<void> setUserMuted(String name, bool muted) async {
    final changed = muted ? _mutedUsers.add(name) : _mutedUsers.remove(name);
    if (!changed) return;
    await _prefs.setStringList(_kMutedUsers, _mutedUsers.toList());
    notifyListeners();
  }

  Future<void> setOutgoingAudioBitrate(int bitrate) async {
    _outgoingAudioBitrate = bitrate;
    await _prefs.setInt(_kOutgoingAudioBitrate, bitrate);
    notifyListeners();
  }

  Future<void> setOutgoingAudioMsPerPacket(int frameMs) async {
    _outgoingAudioMsPerPacket = frameMs;
    await _prefs.setInt(_kOutgoingAudioMsPerPacket, frameMs);
    notifyListeners();
  }

  Future<void> setIncomingJitterBufferMs(int ms) async {
    _incomingJitterBufferMs = ms;
    await _prefs.setInt(_kIncomingJitterBufferMs, ms);
    notifyListeners();
  }

  Future<void> setPlaybackHwBufferMs(int ms) async {
    _playbackHwBufferMs = ms;
    await _prefs.setInt(_kPlaybackHwBufferMs, ms);
    notifyListeners();
  }
  
  Future<void> setRememberLastChannel(bool value) async {
    _rememberLastChannel = value;
    await _prefs.setBool(_kRememberLastChannel, value);
    notifyListeners();
  }

  static String _channelKey(String serverId, int channelId) =>
      '$serverId/$channelId';

  bool isChannelAlwaysShown(String serverId, int channelId) =>
      _alwaysShownChannels.contains(_channelKey(serverId, channelId));

  /// The channels of one server that stay in view while empty ones are hidden,
  /// such as an AFK channel.
  Set<int> alwaysShownChannels(String serverId) {
    final prefix = '$serverId/';
    return {
      for (final key in _alwaysShownChannels)
        if (key.startsWith(prefix)) ?int.tryParse(key.substring(prefix.length)),
    };
  }

  Future<void> setChannelAlwaysShown(
    String serverId,
    int channelId,
    bool value,
  ) async {
    final key = _channelKey(serverId, channelId);
    final changed = value
        ? _alwaysShownChannels.add(key)
        : _alwaysShownChannels.remove(key);
    if (!changed) return;
    await _prefs.setStringList(
      _kAlwaysShownChannels,
      _alwaysShownChannels.toList(),
    );
    notifyListeners();
  }

  Future<void> setHideEmptyChannels(bool value) async {
    _hideEmptyChannels = value;
    await _prefs.setBool(_kHideEmptyChannels, value);
    notifyListeners();
  }

  Future<void> setFloatingPttEnabled(bool value) async {
    _floatingPttEnabled = value;
    await _prefs.setBool(_kFloatingPttEnabled, value);
    notifyListeners();
  }

  Future<void> setPttHoldMs(int ms) async {
    _pttHoldMs = ms;
    await _prefs.setInt(_kPttHoldMs, ms);
    notifyListeners();
  }

  Future<void> setPtStartDelayMs(int ms) async {
    _pttStartDelayMs = ms;
    await _prefs.setInt(_kPtStartDelayMs, ms);
    notifyListeners();
  }
}
