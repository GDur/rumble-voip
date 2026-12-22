import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:rumble/services/background_service.dart';
import 'package:rumble/services/connection_test.dart';
import 'package:rumble/services/echo_readout.dart';
import 'package:rumble/models/certificate.dart';
import 'package:rumble/models/chat_message.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/server_trust.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/services/voice_debug_log.dart';
import 'package:rumble/services/voice_tunnel.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:rumble/src/rust/mumble/dsp/chime.dart';
import 'package:rumble/src/rust/mumble/hardware/audio.dart';
import 'package:rumble/utils/html_utils.dart';
import 'package:dumble/dumble.dart' as dumble;

abstract class DeviceLister {
  Future<List<AudioDevice>> listInputDevices();
  Future<List<AudioDevice>> listOutputDevices();
}

class DefaultDeviceLister implements DeviceLister {
  @override
  Future<List<AudioDevice>> listInputDevices() => listAudioInputDevices();
  @override
  Future<List<AudioDevice>> listOutputDevices() => listAudioOutputDevices();
}

// Replaced in tests, which have no server to log in to
typedef MumbleLogin =
    Future<dumble.MumbleClient> Function(
      dumble.ConnectionOptions options,
      bool Function(X509Certificate) onBadCertificate,
    );

Future<dumble.MumbleClient> _loginToServer(
  dumble.ConnectionOptions options,
  bool Function(X509Certificate) onBadCertificate,
) => dumble.MumbleClient.connect(
  options: options,
  onBadCertificate: onBadCertificate,
  // Voice is up to the audio engine
  useUdp: false,
);

/// What is wrong with a microphone that gives nothing but silence
enum MicWarning {
  /// Your voice goes out, but there is none in it
  sendingSilence,

  /// Nothing goes out, and nothing is picked up that could set it off
  noSound,
}

/// Something about the connection that you have to be told once
class ConnectionNotice {
  final String title;
  final String message;
  const ConnectionNotice(this.title, this.message);
}

/// A channel you wanted to enter, but may not, or not without its password
class LockedChannel {
  final MumbleChannel channel;
  final bool wrongPassword;
  const LockedChannel(this.channel, {required this.wrongPassword});
}

/// A connection that broke, and what it takes to get back to where you were
class _LostConnection {
  final MumbleServer server;
  final MumbleCertificate? certificate;
  final int? channelId;
  final bool muted;
  final bool deafened;
  const _LostConnection({
    required this.server,
    required this.certificate,
    required this.channelId,
    required this.muted,
    required this.deafened,
  });
}

class MumbleService extends ChangeNotifier with dumble.MumbleClientListener {
  final RustAudioEngine _rustEngine;
  final DeviceLister _deviceLister;
  final MumbleLogin _login;

  MumbleService({
    RustAudioEngine? rustEngine,
    DeviceLister? deviceLister,
    MumbleLogin? login,
  }) : _rustEngine = rustEngine ?? RustAudioEngine(),
       _deviceLister = deviceLister ?? DefaultDeviceLister(),
       _login = login ?? _loginToServer;
  dumble.MumbleClient? _dumbleClient;
  VoiceTunnel? _voiceTunnel;
  bool _isConnected = false;
  String? _error;
  List<MumbleChannel> _channels = [];
  final Map<int, MumbleUser> _users = {};
  final Set<int> _talkingUsers = {};
  final List<ChatMessage> _messages = [];
  int? _selfSession;
  int _unreadMessagesCount = 0;
  bool _isLocalPttActive = false;
  TransmissionMode _transmissionMode = TransmissionMode.pushToTalk;
  double _voiceMinLevelDb = kVoiceMinLevelOff;
  // What the engine reports: your voice is going out
  bool _isTransmitting = false;
  // The engine opened the microphone, so its level means something
  bool _micWatched = false;
  double _inputGain = 1;
  DateTime? _micQuietSince;
  bool _micDead = false;
  // You asked to be muted or deafened and the server has not answered yet
  bool _muteAsked = false;
  // The microphone is silent while a button or key is held. Only this device
  // knows: to the others you are not muted.
  bool _pushMuted = false;
  // The press on the big button that is still down: when, and whether it
  // unmuted you (so that letting go does nothing more)
  DateTime? _muteButtonDownAt;
  bool _muteButtonUnmuted = false;
  late SettingsService _settings;
  MumbleServer? _currentServer;
  int? _targetChannelId;
  void Function(MumbleServer)? onServerUpdated;

  /// Someone else wrote something
  void Function(ChatMessage)? onMessageReceived;
  bool _audioInitialized = false;
  bool _echoCancellationEnabled = true;

  // Set from the moment a connection breaks until we are back or give up
  _LostConnection? _lost;
  // This login is one of ours to get back, not one you asked for
  bool _gettingBack = false;
  bool _loggingIn = false;
  bool _leaving = false;
  Timer? _retryTimer;
  int _retries = 0;
  DateTime? _connectedAt;
  MumbleCertificate? _certificate;
  ConnectionNotice? _notice;

  // "My voice is not getting through" (reported by the audio engine).
  final VoiceDebugLog _voiceLog = VoiceDebugLog();
  String? _voiceProblem;
  bool _voiceRestartPending = false;

  // Trackers to avoid adding duplicate listeners
  final Set<int> _trackedUserListeners = {};
  final Set<int> _trackedChannelListeners = {};

  final ValueNotifier<double> volumeNotifier = ValueNotifier(0.0);
  // Notifies on its own, so its readings do not rebuild the whole app
  final echoReadout = EchoReadout();
  String? _pttErrorMessage;

  StreamSubscription? _audioEventSubscription;
  Timer? _pttStartTimer;
  Timer? _pttHoldTimer;

  bool get isConnected => _isConnected;
  MumbleServer? get currentServer => _currentServer;

  /// The server we are trying to get back to after the connection broke
  MumbleServer? get reconnectingTo => _isConnected ? null : _lost?.server;

  /// What there is to say about the connection, once
  ConnectionNotice? takeNotice() {
    final notice = _notice;
    _notice = null;
    return notice;
  }

  // Servers ban an address that logs in too often (by default 10 times in two
  // minutes), so name changes are spaced out
  static const _renameCooldown = Duration(seconds: 60);
  DateTime? _lastRename;

  Duration get renameWaitLeft {
    if (_lastRename == null) return Duration.zero;
    final left = _renameCooldown - DateTime.now().difference(_lastRename!);
    return left.isNegative ? Duration.zero : left;
  }

  void startRenameCooldown() => _lastRename = DateTime.now();
  String? get error => _error;
  List<MumbleChannel> get channels => _channels;
  List<MumbleUser> get users => _users.values.toList();
  List<ChatMessage> get messages => _messages;
  int get unreadMessagesCount => _unreadMessagesCount;
  int? get selfSession => _selfSession;
  Map<int, bool> get talkingUsers {
    final res = {for (var uid in _talkingUsers) uid: true};
    if (_selfTalking && _selfSession != null) {
      res[_selfSession!] = true;
    }
    return res;
  }

  MumbleUser? get self => _selfSession != null ? _users[_selfSession] : null;
  int? get maxUsers =>
      _dumbleClient?.serverInfo.config?.maxUsers ?? _currentServer?.maxUsers;

  // UI-specific getters
  String get currentChannelName => self?.channelId != null
      ? _channels.firstWhere((c) => c.id == self!.channelId).name
      : 'Not Connected';
  bool get isTalking =>
      _selfTalking || _talkingUsers.contains(_selfSession);

  TransmissionMode get transmissionMode => _transmissionMode;

  /// In push-to-talk the button says so before the engine does.
  bool get _selfTalking => _transmissionMode == TransmissionMode.pushToTalk
      ? _isLocalPttActive
      : _isTransmitting;
  double get currentVolume => volumeNotifier.value;

  /// Your voice is going out right now, as the engine reports it. Unlike
  /// [isTalking] it stays off while a held button gets nowhere: no sound
  /// arrives, you are muted or the voice connection is down.
  bool get isOnAir => _isTransmitting;

  /// What the microphone gives is nothing but digital silence: it is off,
  /// blocked or not plugged in. Even a quiet room has a noise floor above it.
  bool get micDead => _micDead;

  /// What to tell about a dead microphone, while it matters.
  MicWarning? get micWarning {
    if (!_micDead || micSilenced) return null;
    if (isOnAir) return MicWarning.sendingSilence;
    // Where speech decides nothing goes out, so nothing says it is on air
    return _transmissionMode == TransmissionMode.voiceActivity
        ? MicWarning.noSound
        : null;
  }

  /// The level is that of what the engine got from the microphone times the
  /// input gain, and is measured every 100 ms
  static const double deadMicLevel = 0.0001;
  static const Duration deadMicAfter = Duration(milliseconds: 1500);

  void _watchMicLevel(double level) {
    // With (almost) no gain a silent level says nothing about the microphone
    final quiet =
        _micWatched && _inputGain > 0.05 && level / _inputGain < deadMicLevel;
    if (quiet) {
      _micQuietSince ??= clockNow();
    } else {
      _micQuietSince = null;
    }
    final dead =
        quiet && clockNow().difference(_micQuietSince!) >= deadMicAfter;
    if (dead == _micDead) return;
    _micDead = dead;
    final line =
        'mic ${dead ? 'silent' : 'heard again'} level=$level gain=$_inputGain';
    _voiceLog.add(line);
    // The limit is a first guess: let a false alarm be read from the log
    debugPrint('MumbleService: $line');
    notifyListeners();
  }

  void _forgetMic() {
    _micWatched = false;
    _micQuietSince = null;
    _micDead = false;
  }
  bool get isSuppressed => self?.isSuppressed ?? false;

  bool get hasMicPermission => true; // For now
  String? get pttErrorMessage => _pttErrorMessage;

  /// The saved choice, which only push to talk follows.
  bool get echoCancellationEnabled => _echoCancellationEnabled;

  /// Where the microphone opens by itself, the echo canceller stays on.
  bool get echoCancellationForced =>
      _transmissionMode != TransmissionMode.pushToTalk;
  bool get echoCancellationActive =>
      echoCancellationForced || _echoCancellationEnabled;
  double get voiceMinLevelDb => _voiceMinLevelDb;

  Stream<double> get volumeStream => const Stream.empty();

  /// `suppressed`, `no_mic_audio`, `not_sent`, `crashed`, `recovered` or null.
  String? get voiceProblem => _voiceProblem;
  bool get voiceRestartPending => _voiceRestartPending;
  String get voiceDebugText => _voiceLog.text;

  void _onVoiceProblem(String kind, String details) {
    _voiceLog.add('$kind $details ptt=$_isLocalPttActive');
    if (kind == 'microphone_opened') {
      // What was wrong with the microphone before is over with a new stream
      const ofTheMic = {'no_microphone', 'no_mic_audio', 'suppressed'};
      if (ofTheMic.contains(_voiceProblem)) _voiceProblem = null;
    } else if (_voiceProblem != 'voice_channel') {
      // A dead voice channel also causes the later warnings: keep the cause.
      _voiceProblem = kind;
    }
    _voiceRestartPending = false;
    notifyListeners();
  }

  late final connectionTest = ConnectionTest(
    startEngine: () => _rustEngine.startConnectionTest(),
    stopEngine: () => _rustEngine.stopConnectionTest(),
    micIsSilent: () => _micDead,
  );

  /// Answers "can others hear me?" with your voice, sent to the server and back.
  void startConnectionTest() {
    if (!_isConnected) return;
    connectionTest.start(_whyNoTest());
  }

  ConnectionTestState? _whyNoTest() {
    final me = self;
    final muted =
        _pushMuted ||
        isMuted ||
        isDeafened ||
        (me?.isMuted ?? false) ||
        (me?.isDeafened ?? false);
    if (muted) return ConnectionTestState.muted;
    if (isSuppressed) return ConnectionTestState.suppressed;
    if (_voiceProblem == 'no_microphone') {
      return ConnectionTestState.noMicrophone;
    }
    return null;
  }

  Future<void> restartVoiceProcessing() async {
    _voiceLog.add('restart requested after ${_voiceProblem ?? 'nothing'}');
    _voiceRestartPending = true;
    notifyListeners();
    await _rustEngine.restartVoiceProcessing();
  }

  void dismissVoiceProblem() {
    _voiceProblem = null;
    _voiceRestartPending = false;
    notifyListeners();
  }

  Future<void> initialize(
    SettingsService settings,
    double inputGain,
    double outputVolume,
    String? captureDeviceId,
    String? playbackDeviceId,
  ) async {
    _settings = settings;
    _echoCancellationEnabled = settings.echoCancellation;
    _transmissionMode = settings.transmissionMode;
    _voiceMinLevelDb = settings.voiceMinLevelDb;

    // Wire up Rust audio engine events
    _audioEventSubscription = _rustEngine.getEventStream().listen((event) {
      event.when(
        audioVolume: (vol) {
          volumeNotifier.value = vol;
          _watchMicLevel(vol);
        },
        userTalking: (sessionId, isTalking) {
          // The server sends you your own voice only in a connection test
          if (sessionId == _selfSession) {
            if (isTalking) connectionTest.ownVoiceHeard();
            return;
          }
          if (isTalking) {
            _talkingUsers.add(sessionId);
          } else {
            _talkingUsers.remove(sessionId);
          }
          _syncUsers();
        },
        disconnected: (reason) {
          developer.log(
            'Audio Engine Disconnected',
            error: reason,
            name: 'MumbleService',
            level: 1000,
          );
          _error = reason;
          _connectionLost();
        },
        voiceProblem: _onVoiceProblem,
        transmitting: (sending) {
          _isTransmitting = sending;
          _syncUsers();
          notifyListeners();
        },
        echoLevels: echoReadout.add,
        tunnelVoice: (packet) => _voiceTunnel?.send(packet),
        cryptResync: () {
          _voiceLog.add('crypt_resync asked');
          _voiceTunnel?.askForResync();
        },
        voiceRoute: (udp) => _voiceLog.add('voice_route ${udp ? 'udp' : 'tcp'}'),
      );
    });

    await updateAudioSettings(
      bitrate: settings.outgoingAudioBitrate,
      msPerPacket: settings.outgoingAudioMsPerPacket,
      jitterBuffer: settings.incomingJitterBufferMs,
      playbackHwBufferMs: settings.playbackHwBufferMs,
      captureDevice: captureDeviceId,
      playbackDevice: playbackDeviceId,
      inputGain: inputGain,
      outputVolume: outputVolume,
    );

    await _refreshDevices();
  }

  List<AudioDevice> _inputDevices = [];
  List<AudioDevice> _outputDevices = [];

  List<AudioDevice> get inputDevices => _inputDevices;
  List<AudioDevice> get outputDevices => _outputDevices;

  static const deviceRefreshInterval = Duration(seconds: 2);
  Timer? _deviceTimer;
  int _deviceWatchers = 0;
  bool _refreshingDevices = false;

  Future<void> _refreshDevices() async {
    // A slow list must not pile up behind the timer
    if (_refreshingDevices) return;
    _refreshingDevices = true;
    try {
      final inputs = await _deviceLister.listInputDevices();
      final outputs = await _deviceLister.listOutputDevices();
      if (listEquals(inputs, _inputDevices) &&
          listEquals(outputs, _outputDevices)) {
        return;
      }
      _inputDevices = inputs;
      _outputDevices = outputs;
      notifyListeners();
    } catch (e) {
      developer.log('Listing audio devices failed: $e', name: 'MumbleService');
    } finally {
      _refreshingDevices = false;
    }
  }

  /// Keeps the device lists current while somebody looks at them. Nothing
  /// tells us about a device that was plugged in, so ask now and again.
  void watchAudioDevices() {
    _deviceWatchers++;
    _refreshDevices();
    _deviceTimer ??= Timer.periodic(
      deviceRefreshInterval,
      (_) => _refreshDevices(),
    );
  }

  void unwatchAudioDevices() {
    if (--_deviceWatchers > 0) return;
    _deviceTimer?.cancel();
    _deviceTimer = null;
  }

  bool _isConnecting = false;

  // All logins share the one connection, so only one may run at a time. False
  // while another one is running, else the caller has to call endConnecting.
  bool startConnecting() {
    if (_isConnecting) return false;
    return _isConnecting = true;
  }

  void endConnecting() => _isConnecting = false;
  bool get isConnecting => _isConnecting;

  Future<void> connect(
    MumbleServer server, {
    MumbleCertificate? certificate,
    // Overrides the remembered channel, to return after a reconnect
    int? joinChannelId,
  }) async {
    if (!_gettingBack) _stopReconnecting();
    final back = _lost;
    _error = null;
    _channels = [];
    _users.clear();
    _talkingUsers.clear();
    _isTransmitting = false;
    _forgetMic();
    _muteAsked = false;
    _pushMuted = false;
    _muteButtonDownAt = null;
    _muteButtonUnmuted = false;
    // You are still in the same conversation after a broken connection
    if (back == null) {
      _messages.clear();
      _privateChat = null;
    }
    _selfSession = null;
    _targetChannelId = null;
    _wantedChannelId = null;
    _triedPassword = null;
    _lockedChannel = null;
    _trackedUserListeners.clear();
    _trackedChannelListeners.clear();
    notifyListeners();

    var loggedIn = false;
    _loggingIn = true;
    try {
      _currentServer = server;
      _certificate = certificate;
      SecurityContext? context;
      if (certificate != null) {
        context = SecurityContext();
        context.useCertificateChainBytes(
          utf8.encode(certificate.certificatePem),
        );
        context.usePrivateKeyBytes(utf8.encode(certificate.privateKeyPem));
      }

      final options = dumble.ConnectionOptions(
        host: server.host,
        port: server.port,
        name: server.username,
        password: server.password.isEmpty ? null : server.password,
        context: context,
        tokens: server.channelPasswords.values.toList(),
        // Pings every 5 seconds, like the original client
        pingTimeout: const Duration(seconds: 20),
      );

      // DebugGING for iOS resolution and connection
      debugPrint(
        '[MumbleService] Attempting to connect to ${server.host}:${server.port}',
      );
      if (Platform.isIOS) {
        try {
          final addresses = await InternetAddress.lookup(server.host);
          debugPrint(
            '[MumbleService] Resolved addresses: ${addresses.map((a) => a.address).join(', ')}',
          );
        } catch (dnsError) {
          debugPrint(
            '[MumbleService] DNS Resolution failed (but trying dumble connect anyway): $dnsError',
          );
        }
        // Small delay as an experimental fix for some iOS networking race conditions
        await Future.delayed(const Duration(milliseconds: 100));
      }

      final trust = CertificateCheck(_settings.knownCertificates(server));
      final login = _login(options, trust.accept);
      try {
        // Added a timeout to avoid hangs on iOS
        _dumbleClient = await login.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        // The login can still succeed later. Close it then, or it stays on
        // the server as a second, deaf copy of the user.
        login.then((tooLate) {
          debugPrint('[MumbleService] Closing a login that finished too late');
          return tooLate.close();
        }).ignore();
        rethrow;
      } on HandshakeException {
        final change = trust.changeOf(server);
        if (change != null) throw change;
        rethrow;
      }

      loggedIn = true;
      _isConnected = true;
      _dumbleClient!.add(this);
      _voiceTunnel = VoiceTunnel.over(_dumbleClient!, _rustEngine);
      _settings.rememberCertificates(server, trust.seen);

      _selfSession = _dumbleClient!.self.session;
      debugPrint('Mumble: Handshake finished. Self session: $_selfSession');

      // Start background service to prevent sleep
      await BackgroundService.start(serverName: server.name);

      // Target channel to join once sync is stable
      final wantedChannelId =
          joinChannelId ??
          (_settings.rememberLastChannel ? server.lastChannelId : null);
      if (wantedChannelId != null) {
        _targetChannelId = wantedChannelId;
        debugPrint('Mumble: Target channel set: $_targetChannelId');
      }

      // Before the microphone opens: whoever was muted has to stay muted
      if (back != null && (back.muted || back.deafened)) {
        _muteAsked = true;
        if (back.muted) setMute(true);
        if (back.deafened) setDeafen(true);
        _syncUsers();
      }

      // Hand over crypt keys to rust
      final crypt = _dumbleClient!.cryptState;
      if (!_audioInitialized) {
        // Set first, so onCryptStateChanged cannot start a second voice
        // channel (which would close this one) while we wait.
        _audioInitialized = true;
        try {
          await _rustEngine.initializeAudio(
            host: server.host,
            port: server.port,
            key: crypt.key,
            encryptNonce: crypt.clientNonce,
            decryptNonce: crypt.serverNonce,
          );
          _micWatched = true;
        } catch (_) {
          _audioInitialized = false;
          rethrow;
        }
      }
      if (_dumbleClient == null) {
        throw const SocketException('The server closed the connection');
      }

      _syncChannels();
      _syncUsers();

      // Initial attempt (in case channels are already fully synced)
      _tryJoinTargetChannel();

      _connectedAt = clockNow();
      _addSystemMessage('Connected.');
      notifyListeners();
    } catch (e) {
      // After the login, the server and the notification still count us as
      // being there, so leave properly
      if (loggedIn) await _leave();
      _error = e.toString();
      _isConnected = false;
      _currentServer = null;
      notifyListeners();
      rethrow;
    } finally {
      _loggingIn = false;
    }
  }

  /// Lets [change] pass the next time you connect
  Future<void> trustCertificate(ServerCertificateChanged change) =>
      _settings.rememberCertificates(change.server, {
        ...?_settings.knownCertificates(change.server),
        change.fingerprint,
      });

  Future<void> disconnect() {
    _stopReconnecting();
    return _leave();
  }

  // --- Getting back after the connection broke ---

  // Slow enough that a server does not take it for an attack: Mumble's default
  // is to ban whoever connects 10 times within 2 minutes.
  static const _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  /// A connection that held this long was a good one
  static const _stableAfter = Duration(minutes: 1);

  Future<void> _connectionLost() async {
    if (!_isConnected || _leaving) return;
    // The login that is still running fails by itself, and says so
    if (_loggingIn) return _leave();

    final me = self;
    final since = _connectedAt;
    if (since == null || clockNow().difference(since) >= _stableAfter) {
      _retries = 0;
    }
    _lost = _LostConnection(
      server: _currentServer!,
      certificate: _certificate,
      channelId: me?.channelId,
      muted: isMuted,
      deafened: isDeafened,
    );
    _addSystemMessage('Connection lost.');
    await _leave();
    _planRetry();
  }

  // Kicked or banned, so coming back by ourselves would be rude
  void _removedFromServer(dumble.User? actor, String? reason, bool ban) {
    final by = actor?.name == null ? '' : ' by ${actor!.name}';
    _notice = ConnectionNotice(
      ban ? 'You were banned$by' : 'You were removed from the server$by',
      reason == null || reason.isEmpty ? 'No reason was given.' : reason,
    );
    disconnect();
  }

  void _planRetry() {
    if (_lost == null) return;
    final delay = _retryDelays[_retries.clamp(0, _retryDelays.length - 1)];
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, _getBack);
    notifyListeners();
  }

  Future<void> _getBack() async {
    final lost = _lost;
    if (lost == null) return;
    _retryTimer?.cancel();
    if (!startConnecting()) return _planRetry();
    _retries++;
    _gettingBack = true;
    try {
      Object? error;
      try {
        await connect(
          lost.server,
          certificate: lost.certificate,
          joinChannelId: lost.channelId,
        );
      } catch (e) {
        error = e;
        debugPrint('[MumbleService] Reconnect $_retries failed: $e');
      }

      if (_lost != lost) {
        // Cancelled in the meantime
        await _leave();
      } else if (error == null) {
        _lost = null;
      } else if (_isRefusal(error)) {
        _notice = ConnectionNotice(
          'Could not reconnect to ${lost.server.name}',
          switch (error) {
            dumble.RejectException(:final reason?) => reason,
            ServerCertificateChanged() =>
              'It shows another certificate than before. Connect again to '
                  'look at it.',
            _ => 'The server refused the login.',
          },
        );
        await disconnect();
      } else {
        _planRetry();
      }
    } finally {
      _gettingBack = false;
      endConnecting();
    }
  }

  // Trying again would not change the answer. The name can still be taken by
  // your own broken connection, which the server drops after a while.
  static bool _isRefusal(Object error) =>
      error is ServerCertificateChanged ||
      error is dumble.RejectException &&
          error.rejectType != dumble.RejectType.usernameInUse &&
          error.rejectType != dumble.RejectType.serverFull;

  /// Tries now instead of waiting, for when the network is back
  void retryNow() {
    if (_lost != null && !_gettingBack) _getBack();
  }

  void cancelReconnect() {
    if (_lost == null) return;
    // A login that is under way ends itself when it sees this
    final running = _gettingBack;
    _stopReconnecting();
    if (!running) _leave();
    notifyListeners();
  }

  void _stopReconnecting() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _lost = null;
  }

  Future<void> _leave() async {
    developer.log('MumbleService: Disconnecting...', name: 'MumbleService');
    _leaving = true;
    echoReadout.close();
    connectionTest.close();
    try {
      _voiceTunnel = null;
      _appliedVolumes.clear();
      await _dumbleClient?.close();
      _dumbleClient = null;
      await _rustEngine.disconnect();
    } catch (e, st) {
      developer.log(
        'Error during disconnect',
        error: e,
        stackTrace: st,
        name: 'MumbleService',
      );
    } finally {
      // Kept while we try to get back: Android does not let an app start it
      // again from the background
      if (_lost == null) await BackgroundService.stop();

      _leaving = false;
      _isConnected = false;
      _currentServer = null;
      _selfSession = null;
      _targetChannelId = null;
      _channels = [];
      _users.clear();
      _talkingUsers.clear();
      _isTransmitting = false;
      _forgetMic();
      _muteAsked = false;
      _pushMuted = false;
      _muteButtonDownAt = null;
      _muteButtonUnmuted = false;
      _trackedUserListeners.clear();
      _trackedChannelListeners.clear();
      _audioInitialized = false;
      _voiceProblem = null;
      _voiceRestartPending = false;
      notifyListeners();
      developer.log('MumbleService: Disconnected.', name: 'MumbleService');
    }
  }

  // --- dumble.MumbleClientListener implementation ---

  @override
  void onUserAdded(dumble.User user) {
    debugPrint('Mumble: User added: ${user.name} (session: ${user.session})');
    if (!_trackedUserListeners.contains(user.session)) {
      user.add(_GenericUserListener(this));
      _trackedUserListeners.add(user.session);
    }
    if (user.comment == null && user.commentHash != null) {
      debugPrint('Mumble: Requesting comment for ${user.name}');
      user.requestUserComment();
    }
    if (user.texture == null && user.textureHash != null) {
      debugPrint('Mumble: Requesting texture (avatar) for ${user.name}');
      user.requestUserTexture();
    }
    _syncUsers();
  }

  @override
  void onChannelAdded(dumble.Channel channel) {
    if (!_trackedChannelListeners.contains(channel.channelId)) {
      channel.add(_GenericChannelListener(this));
      _trackedChannelListeners.add(channel.channelId);
    }
    _syncChannels();
  }

  @override
  void onTextMessage(dumble.IncomingTextMessage message) {
    _messages.add(
      ChatMessage(
        senderName: message.actor?.name ?? 'System',
        content: HtmlUtils.sanitizeMumbleHtml(message.message),
        timestamp: DateTime.now(),
        isSelf: message.actor?.session == _selfSession,
        sender: _users[message.actor?.session],
        isPrivate:
            message.clients.isNotEmpty &&
            message.channels.isEmpty &&
            message.trees.isEmpty,
      ),
    );
    if (message.actor?.session != _selfSession) {
      _unreadMessagesCount++;
      _play(Chime.message);
      onMessageReceived?.call(_messages.last);
    }
    notifyListeners();
  }

  void clearUnreadCount() {
    if (_unreadMessagesCount != 0) {
      _unreadMessagesCount = 0;
      notifyListeners();
    }
  }

  @override
  void onDone() {
    _connectionLost();
  }

  @override
  void onError(Object error, [StackTrace? stackTrace]) {
    developer.log(
      'Mumble Runtime Error',
      error: error,
      stackTrace: stackTrace,
      name: 'MumbleService',
      level: 1000,
    );
    _error = error.toString();
    _connectionLost();
  }

  @override
  void onCryptStateChanged() {
    final crypt = _dumbleClient?.cryptState;
    if (crypt != null && _isConnected && !_audioInitialized) {
      _rustEngine.initializeAudio(
        host: _dumbleClient!.options.host,
        port: _dumbleClient!.options.port,
        key: crypt.key,
        encryptNonce: crypt.clientNonce,
        decryptNonce: crypt.serverNonce,
      );
      _audioInitialized = true;
      _micWatched = true;
    } else {
      _voiceTunnel?.cryptChanged();
    }
  }

  @override
  void onBanListReceived(List<dumble.BanEntry> bans) {}
  @override
  void onDropAllChannelPermissions() {}
  @override
  void onPermissionDenied(dumble.PermissionDeniedException e) {
    // The channel from last time is closed to you now, so stay here
    if (e.channel == _targetChannelId) _targetChannelId = null;
    final asked = _wantedChannelId;
    if (asked != null &&
        e.channel == asked &&
        e.deniedPermission?.enter == true) {
      final channel = _channels.where((c) => c.id == asked).firstOrNull;
      if (channel != null) {
        _lockedChannel = LockedChannel(
          channel,
          wrongPassword: _triedPassword != null,
        );
      }
      if (_triedPassword != null) _sendChannelPasswords();
      _wantedChannelId = null;
      _triedPassword = null;
    } else {
      final reason = e.reason ?? '';
      _addSystemMessage(
        reason.isEmpty
            ? 'You are not allowed to do that here.'
            : 'Permission denied: $reason',
      );
    }
    _syncUsers();
  }

  // The channel you asked for, and the password you typed for it, until the
  // server has let you in or turned you away
  int? _wantedChannelId;
  String? _triedPassword;
  LockedChannel? _lockedChannel;

  /// The channel that did not let you in, once
  LockedChannel? takeLockedChannel() {
    final locked = _lockedChannel;
    _lockedChannel = null;
    return locked;
  }

  /// Tries [password]. It is saved for next time if the channel lets you in.
  void enterChannel(int channelId, String password) {
    _sendChannelPasswords(password);
    joinChannel(channelId);
    _triedPassword = password;
  }

  void _sendChannelPasswords([String? another]) => _dumbleClient?.updateTokens(
    tokens: {...?_currentServer?.channelPasswords.values, ?another}.toList(),
  );

  @override
  void onQueryUsersResult(Map<int, String> idToName) {}
  @override
  void onUserListReceived(List<dumble.RegisteredUser> users) {}

  void registerSelf() {
    _dumbleClient?.self.registerUser();
  }

  // --- End Listener implementation ---

  void _syncChannels() {
    if (_dumbleClient == null) return;

    _channels = _dumbleClient!.getChannels().values.map((c) {
      if (!_trackedChannelListeners.contains(c.channelId)) {
        c.add(_GenericChannelListener(this));
        _trackedChannelListeners.add(c.channelId);
      }
      return MumbleChannel(
        id: c.channelId,
        name: c.name ?? 'Unknown',
        parentId: c.parent?.channelId,
        position: c.position ?? 0,
        description: c.description,
        isEnterRestricted: c.isEnterRestricted ?? false,
      );
    }).toList();

    notifyListeners();
    _tryJoinTargetChannel();
  }

  void _tryJoinTargetChannel() {
    if (_targetChannelId == null || _dumbleClient == null) return;

    final chan = _dumbleClient!.getChannels()[_targetChannelId!];
    if (chan != null) {
      debugPrint('Mumble: Rejoining target channel: ${_targetChannelId}');
      _dumbleClient!.self.moveToChannel(channel: chan);
      // We don't clear it here, we clear it in _syncUsers once we are actually there
    }
  }

  // Nothing of your voice leaves the device while muted, in any mode
  void _applyMicMuted(dumble.User me) {
    final muted = _muteAsked || _pushMuted || _cannotBeHeard(me);
    _rustEngine.setMicMuted(muted: muted);
    // A test of a shut microphone would only tell you that
    if (muted && connectionTest.running) connectionTest.close();
  }

  static bool _cannotBeHeard(dumble.User user) =>
      user.selfMute == true ||
      user.mute == true ||
      user.selfDeaf == true ||
      user.deaf == true ||
      user.suppress == true;

  void _syncUsers() {
    if (_dumbleClient == null) return;

    final before = _whoIsWhere();
    _users.clear();
    final allUsers = _dumbleClient!.getUsers();

    // Process all known users
    for (var u in allUsers.values) {
      if (!_trackedUserListeners.contains(u.session)) {
        debugPrint('Mumble: Attaching listener to ${u.name} (${u.session})');
        u.add(_GenericUserListener(this));
        _trackedUserListeners.add(u.session);
      }

      // Auto-request comment/texture if missing but hash exists
      if (u.comment == null && u.commentHash != null) {
        u.requestUserComment();
      }
      if (u.texture == null && u.textureHash != null) {
        u.requestUserTexture();
      }

      _users[u.session] = _mapUser(u);
    }

    // Process self - prioritize the one in the user map to ensure consistency
    final selfObj = _dumbleClient!.self;
    final selfFromMap = allUsers[selfObj.session] ?? selfObj;

    if (!_trackedUserListeners.contains(selfFromMap.session)) {
      selfFromMap.add(_GenericUserListener(this));
      _trackedUserListeners.add(selfFromMap.session);
      selfFromMap.requestUserTexture();
    }
    _users[selfFromMap.session] = _mapUser(selfFromMap);

    _applyMicMuted(selfFromMap);
    _applyUserVolumes();
    _announceArrivals(before);

    notifyListeners();

    final currentChannelId = selfFromMap.channel.channelId;

    if (currentChannelId == _wantedChannelId) {
      final password = _triedPassword;
      _wantedChannelId = null;
      _triedPassword = null;
      if (password != null) {
        _currentServer = _currentServer!.copyWith(
          channelPasswords: {
            ..._currentServer!.channelPasswords,
            '$currentChannelId': password,
          },
        );
        onServerUpdated?.call(_currentServer!);
      }
    }

    // If we've reached our target channel, clear the sticky target
    if (_targetChannelId != null && currentChannelId == _targetChannelId) {
      debugPrint('Mumble: Target channel reached. Clearing target sticky.');
      _targetChannelId = null;
    }

    // Update last channel if it changed (and only if we are not still trying to move to a target)
    if (_currentServer != null &&
        _settings.rememberLastChannel &&
        _targetChannelId == null) {
      if (currentChannelId != _currentServer!.lastChannelId) {
        debugPrint('Mumble: Updating last joined channel to $currentChannelId');
        _currentServer = _currentServer!.copyWith(
          lastChannelId: currentChannelId,
        );
        onServerUpdated?.call(_currentServer!);
      }
    }
  }

  // Channels by session
  Map<int, int> _whoIsWhere() => {
    for (final user in _users.values) user.session: user.channelId,
  };

  /// A sound when someone comes into your channel or leaves it. Not when you
  /// are the one who moves.
  void _announceArrivals(Map<int, int> before) {
    if (_loggingIn) return;
    final after = _whoIsWhere();
    final here = after[_selfSession];
    if (here == null || before[_selfSession] != here) return;
    bool anyoneOnlyIn(Map<int, int> one, Map<int, int> other) => one.entries
        .any((user) => user.value == here && other[user.key] != here);
    if (anyoneOnlyIn(after, before)) _play(Chime.joined);
    if (anyoneOnlyIn(before, after)) _play(Chime.left);
  }

  void _play(Chime chime) {
    if (_micWatched && _settings.sounds) _rustEngine.playChime(chime: chime);
  }

  void sendDebugLinks() {
    final links = [
      // audio
      'https://static.wikia.nocookie.net/dota2_gamepedia/images/a/ab/Vo_luna_luna_kill_10.mp3/revision/latest?cb=20201017011035',
      // 'https://samplelib.com/lib/preview/mp3/sample-15s.mp3',

      // video
      'https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/1080/Big_Buck_Bunny_1080_10s_10MB.mp4',
      'https://samplelib.com/lib/preview/webm/sample-10s.webm',
      // 'https://upload.wikimedia.org/wikipedia/commons/transcoded/e/e3/%21PostOffice_%21mailinballot_House_passes_USPS_Rescue_Bill_%2425_billion.webm/%21PostOffice_%21mailinballot_House_passes_USPS_Rescue_Bill_%2425_billion.webm.1080p.vp9.webm',

      // documents
      'https://samplelib.com/pdf/sample-form.pdf',

      // open graph / links
      'https://www.girlgotbooks.de/products/midnight-magic-lesezeichen',

      // images
      'https://img.freepik.com/free-photo/young-sportive-couple-doing-yoga-fitness-people-summer-park_1157-40150.jpg?testa&asda',
      'https://www.imgonline.com.ua/examples/GIF-animation.gif',
    ];
    for (final link in links) {
      sendTextMessage(link);
    }
  }

  MumbleUser _mapUser(dumble.User u) {
    return MumbleUser(
      session: u.session,
      name: u.name ?? 'Unknown',
      channelId: u.channel.channelId,
      isTalking:
          (_selfTalking && u.session == _selfSession) ||
          _talkingUsers.contains(u.session),
      isMuted: (u.mute == true) || (u.selfMute == true),
      isDeafened: (u.deaf == true) || (u.selfDeaf == true),
      isSuppressed: u.suppress == true,
      isRegistered: u.userId != null,
      userId: u.userId,
      comment: u.comment,
      avatar: u.texture,
    );
  }

  void _addSystemMessage(String content) {
    _messages.add(
      ChatMessage(
        senderName: 'System',
        content: content,
        timestamp: DateTime.now(),
        isSelf: false,
      ),
    );
    notifyListeners();
  }

  // --- Direct Commands ---

  void joinChannel(int channelId) {
    _targetChannelId = null; // Manual move cancels autojoin
    _wantedChannelId = channelId;
    _triedPassword = null;
    final chan = _dumbleClient?.getChannels()[channelId];
    if (chan != null) {
      _dumbleClient?.self.moveToChannel(channel: chan);
    }
  }

  MumbleUser? _privateChat;

  /// Who alone gets what you write. Null while you write to the channel. Stays
  /// when that person leaves, so nothing private ends up in the channel.
  MumbleUser? get privateChat => _privateChat;

  /// That person as they are here now, null once they are gone
  MumbleUser? get privateChatPartner {
    final chosen = _privateChat;
    if (chosen == null) return null;
    for (final user in _users.values) {
      // Numbers and free names are given to others, a registration is not
      final same = chosen.userId != null
          ? user.userId == chosen.userId
          : user.session == chosen.session && user.name == chosen.name;
      if (same) return user;
    }
    return null;
  }

  void writeTo(MumbleUser? person) {
    _privateChat = person;
    notifyListeners();
  }

  /// False if it could not be sent, as nobody is there to get it
  bool sendTextMessage(String message) {
    if (_dumbleClient == null) return false;
    final partner = privateChatPartner;
    if (_privateChat != null && partner == null) return false;
    final recipient = _dumbleClient!.getUsers()[partner?.session];
    if (partner != null && recipient == null) return false;

    // First convert markdown to HTML
    final html = HtmlUtils.markdownToHtml(message);

    // Then sanitize it for Mumble (e.g. handle base64 images, etc)
    final sanitizedMessage = HtmlUtils.sanitizeMumbleHtml(html);

    _dumbleClient!.sendMessage(
      message: dumble.OutgoingTextMessage(
        message: sanitizedMessage,
        clients: recipient == null ? null : [recipient],
        channels: recipient == null ? [_dumbleClient!.self.channel] : null,
      ),
    );

    _messages.add(
      ChatMessage(
        senderName: _dumbleClient!.self.name ?? 'Me',
        content: sanitizedMessage,
        timestamp: DateTime.now(),
        isSelf: true,
        isPrivate: partner != null,
        recipientName: partner?.name,
      ),
    );
    notifyListeners();
    return true;
  }

  void setPtt(bool active) {
    if (active) {
      startPushToTalk();
    } else {
      stopPushToTalk();
    }
  }

  void setMute(bool mute) {
    _dumbleClient?.self.setSelfMute(mute: mute);
  }

  void setDeafen(bool deaf) {
    _dumbleClient?.self.setSelfDeaf(deaf: deaf);
  }

  void setInputGain(double gain) {
    _rustEngine.setInputGain(gain: gain);
  }

  void setOutputVolume(double volume) {
    _rustEngine.setOutputVolume(volume: volume);
  }

  /// How loud you want to hear someone. Only for you, and remembered.
  void setUserVolume(MumbleUser user, double volume) {
    _settings.setUserVolume(user.name, volume);
    // Whoever touches the slider wants to hear a difference
    _settings.setUserMuted(user.name, false);
    _applyUserVolumes();
    notifyListeners();
  }

  bool isMutedForMe(MumbleUser user) => _settings.isUserMuted(user.name);

  /// Silences someone only for you. They do not notice.
  void setMutedForMe(MumbleUser user, bool muted) {
    _settings.setUserMuted(user.name, muted);
    _applyUserVolumes();
    notifyListeners();
  }

  // What the engine was told, for each session that is not at full volume
  final Map<int, double> _appliedVolumes = {};

  void _applyUserVolumes() {
    // The engine takes them only once it runs
    if (!_micWatched) return;
    // The server gives the number of someone who left to the next who joins
    _appliedVolumes.removeWhere((session, volume) {
      if (_users.containsKey(session)) return false;
      if (volume != 1.0) {
        _rustEngine.setUserVolume(sessionId: session, volume: 1.0);
      }
      return true;
    });
    for (final user in _users.values) {
      if (user.session == _selfSession) continue;
      final volume = isMutedForMe(user) ? 0.0 : getUserVolume(user);
      if (volume == (_appliedVolumes[user.session] ?? 1.0)) continue;
      _appliedVolumes[user.session] = volume;
      _rustEngine.setUserVolume(sessionId: user.session, volume: volume);
    }
  }

  Future<void> setTransmissionMode(TransmissionMode mode) async {
    _setPushMuted(false);
    _transmissionMode = mode;
    _settings.setTransmissionMode(mode);
    notifyListeners();
    await updateAudioSettings();
  }

  Future<void> setVoiceMinLevelDb(double db) async {
    _voiceMinLevelDb = db;
    _settings.setVoiceMinLevelDb(db);
    await updateAudioSettings();
  }

  void setEchoCancellation(bool enabled) {
    _echoCancellationEnabled = enabled;
    _settings.setEchoCancellation(enabled);
    _rustEngine.setEchoCancellation(enabled: enabled);
    notifyListeners();
  }

  void toggleMute() {
    if (_dumbleClient == null) return;
    final isCurrentlyMuted = _dumbleClient!.self.selfMute ?? false;
    _muteAsked = !isCurrentlyMuted;
    _dumbleClient!.self.setSelfMute(mute: !isCurrentlyMuted);
    _play(isCurrentlyMuted ? Chime.switchedOn : Chime.switchedOff);
    _syncUsers(); // Immediate local sync for snappy UI
  }

  /// Silences the microphone until [stopPushToMute], for a cough or a word to
  /// someone beside you. Others do not see it as muted.
  void startPushToMute() => _setPushMuted(true);

  void stopPushToMute() => _setPushMuted(false);

  void _setPushMuted(bool value) {
    if (_pushMuted == value) return;
    final client = _dumbleClient;
    if (value && client == null) return;
    _pushMuted = value;
    if (client != null) {
      final me = client.getUsers()[client.self.session] ?? client.self;
      _applyMicMuted(me);
    }
    notifyListeners();
  }

  /// How short a press counts as a tap
  static const muteTapMax = Duration(milliseconds: 300);

  @visibleForTesting
  DateTime Function() clockNow = DateTime.now;

  /// The big button where the microphone opens by itself. Held, it silences you
  /// for as long as you hold it. A short tap mutes you until the next tap.
  void pressMuteButton() {
    if (isMuted) {
      // Muted for good: any press unmutes
      _muteButtonUnmuted = true;
      toggleMute();
      return;
    }
    _muteButtonUnmuted = false;
    _muteButtonDownAt = clockNow();
    startPushToMute();
  }

  void releaseMuteButton({bool cancelled = false}) {
    final downAt = _muteButtonDownAt;
    _muteButtonDownAt = null;
    if (_muteButtonUnmuted) {
      _muteButtonUnmuted = false;
      return;
    }
    final wasTap =
        !cancelled &&
        downAt != null &&
        clockNow().difference(downAt) < muteTapMax;
    // Mute first, so the microphone stays shut when the hold ends
    if (wasTap) toggleMute();
    stopPushToMute();
  }

  void toggleDeafen() {
    if (_dumbleClient == null) return;
    final isCurrentlyDeaf = _dumbleClient!.self.selfDeaf ?? false;
    _muteAsked = !isCurrentlyDeaf;
    _dumbleClient!.self.setSelfDeaf(deaf: !isCurrentlyDeaf);
    _play(isCurrentlyDeaf ? Chime.switchedOn : Chime.switchedOff);
    _syncUsers(); // Immediate local sync for snappy UI
  }

  // Debug methods for audio testing

  /// Injects PCM samples directly into the Mumble transmission stream.
  /// Used for automated audio integrity tests.
  Future<void> debugInjectPcm(List<double> samples) async {
    await _rustEngine.debugInjectPcm(
      samples: samples.map((e) => e.toDouble()).toList(),
    );
  }

  /// Starts recording the final mixed audio output from the Mumble server.
  /// Used for automated audio integrity tests.
  Stream<List<double>> debugStartRecording() {
    return _rustEngine.debugStartRecording();
  }

  bool get isMuted => _dumbleClient?.self.selfMute ?? false;
  bool get isPushMuted => _pushMuted;

  /// Muted for good or held silent: the level is still measured, but nothing
  /// of it goes to the server.
  bool get micSilenced => isMuted || isPushMuted;

  /// The engine opens the microphone together with the voice connection, so
  /// there is no level to show before you have connected.
  bool get micLevelAvailable => isConnected;
  bool get isDeafened => _dumbleClient?.self.selfDeaf ?? false;

  void setComment(String comment) {
    if (_dumbleClient == null) return;
    _dumbleClient!.self.setComment(comment: comment);
    _syncUsers(); // Immediate local sync
  }

  void setAvatar(Uint8List? bytes) {
    if (_dumbleClient == null) return;
    _dumbleClient!.self.setTexture(texture: bytes);
    _syncUsers(); // Immediate local sync
  }

  double getUserVolume(MumbleUser user) {
    return _settings.getUserVolume(user.name);
  }

  Future<void> updateAudioSettings({
    int? bitrate,
    int? msPerPacket,
    int? jitterBuffer,
    String? captureDevice,
    String? playbackDevice,
    double? inputGain,
    double? outputVolume,
    int? outgoingAudioBitrate,
    int? outgoingAudioMsPerPacket,
    int? incomingJitterBufferMs,
    int? playbackHwBufferMs,
    String? captureDeviceId,
    String? playbackDeviceId,
  }) async {
    final bridgeConfig = MumbleConfig(
      outgoingAudioBitrate:
          outgoingAudioBitrate ?? bitrate ?? _settings.outgoingAudioBitrate,
      outgoingAudioMsPerPacket:
          outgoingAudioMsPerPacket ??
          msPerPacket ??
          _settings.outgoingAudioMsPerPacket,
      incomingJitterBufferMs:
          incomingJitterBufferMs ??
          jitterBuffer ??
          _settings.incomingJitterBufferMs,
      playbackHwBufferSize:
          (playbackHwBufferMs ?? _settings.playbackHwBufferMs) > 0
          ? AudioBufferSize.fixed(
              (playbackHwBufferMs ?? _settings.playbackHwBufferMs) * 48,
            ) // 48 samples per ms @ 48kHz
          : const AudioBufferSize.default_(),
      captureHwBufferSize: const AudioBufferSize.default_(),
      // Not every change names the devices; the engine must keep the chosen ones
      captureDeviceId:
          captureDeviceId ?? captureDevice ?? _settings.captureDeviceId,
      playbackDeviceId:
          playbackDeviceId ?? playbackDevice ?? _settings.playbackDeviceId,
      echoCancellation: _echoCancellationEnabled,
      transmissionMode: _transmissionMode,
      voiceMinLevelDb: _voiceMinLevelDb,
    );
    await _rustEngine.setConfig(config: bridgeConfig);

    if (inputGain != null) {
      _inputGain = inputGain;
      await _rustEngine.setInputGain(gain: inputGain);
    }
    if (outputVolume != null) {
      await _rustEngine.setOutputVolume(volume: outputVolume);
    }
  }

  Future<void> startPushToTalk() async {
    // The talk key and the floating button silence you where nothing needs
    // holding to talk
    if (_transmissionMode != TransmissionMode.pushToTalk) {
      startPushToMute();
      return;
    }
    // What you have to say now goes before any test
    if (connectionTest.running) connectionTest.close();
    _pttHoldTimer?.cancel();
    _pttHoldTimer = null;

    final delay = _settings.pttStartDelayMs;
    if (delay > 0) {
      _pttStartTimer?.cancel();
      _pttStartTimer = Timer(Duration(milliseconds: delay), () async {
        _isLocalPttActive = true;
        notifyListeners();
        await _rustEngine.setPtt(active: true);
        _pttStartTimer = null;
      });
    } else {
      _isLocalPttActive = true;
      notifyListeners();
      await _rustEngine.setPtt(active: true);
    }
  }

  Future<void> stopPushToTalk() async {
    if (_transmissionMode != TransmissionMode.pushToTalk) {
      stopPushToMute();
      return;
    }
    _pttStartTimer?.cancel();
    _pttStartTimer = null;

    final hold = _settings.pttHoldMs;
    if (hold > 0) {
      _pttHoldTimer?.cancel();
      _pttHoldTimer = Timer(Duration(milliseconds: hold), () async {
        _isLocalPttActive = false;
        notifyListeners();
        await _rustEngine.setPtt(active: false);
        _pttHoldTimer = null;
      });
    } else {
      _isLocalPttActive = false;
      notifyListeners();
      await _rustEngine.setPtt(active: false);
    }
  }

  void clearPttErrorMessage() => _pttErrorMessage = null;
  bool sendMessage(String message) => sendTextMessage(message);

  @override
  void dispose() {
    _audioEventSubscription?.cancel();
    _deviceTimer?.cancel();
    _retryTimer?.cancel();
    connectionTest.dispose();
    _pttStartTimer?.cancel();
    _pttHoldTimer?.cancel();
    _dumbleClient?.close();
    echoReadout.dispose();
    super.dispose();
  }
}

class _GenericUserListener with dumble.UserListener {
  final MumbleService service;
  _GenericUserListener(this.service);

  @override
  void onUserChanged(
    dumble.User user,
    dumble.User? actor,
    dumble.UserChanges changes,
  ) {
    debugPrint(
      'Mumble: onUserChanged for ${user.name} (comment: ${changes.comment}, hash: ${changes.commentHash}, texture: ${changes.texture}, textureHash: ${changes.textureHash})',
    );
    if (changes.commentHash && user.comment == null) {
      user.requestUserComment();
    }
    if (changes.textureHash && user.texture == null) {
      user.requestUserTexture();
    }
    // The server has answered, what it says about you counts from here on
    if (user.session == service._selfSession &&
        (changes.selfMute || changes.selfDeaf)) {
      service._muteAsked = false;
    }
    service._syncUsers();
  }

  @override
  void onUserRemoved(
    dumble.User user,
    dumble.User? actor,
    String? reason,
    bool? ban,
  ) {
    if (user.session == service._selfSession) {
      service._removedFromServer(actor, reason, ban ?? false);
      return;
    }
    service._trackedUserListeners.remove(user.session);
    service._syncUsers();
  }

  @override
  void onUserStats(dumble.User user, dumble.UserStats stats) {
    service._syncUsers();
  }
}

class _GenericChannelListener with dumble.ChannelListener {
  final MumbleService service;
  _GenericChannelListener(this.service);

  @override
  void onChannelChanged(dumble.Channel channel, dumble.ChannelChanges changes) {
    service._syncChannels();
  }

  @override
  void onChannelRemoved(dumble.Channel channel) {
    service._trackedChannelListeners.remove(channel.channelId);
    service._syncChannels();
  }

  @override
  void onChannelPermissionsReceived(
    dumble.Channel channel,
    dumble.Permission permission,
  ) {}
}
