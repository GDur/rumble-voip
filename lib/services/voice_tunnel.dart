// dumble does not offer apps these parts of the protocol
// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:typed_data';

import 'package:dumble/dumble.dart' as dumble;
import 'package:dumble/src/audio/audio_packet.dart' show AudioPacket;
import 'package:dumble/src/client_base.dart' show MumbleClientBase;
import 'package:dumble/src/generated/Mumble.pb.dart' as proto;
import 'package:rumble/src/rust/api/client.dart';

/// What the audio engine cannot do alone because it has no control connection:
/// voice over TCP where a network blocks UDP, and finding the way back when one
/// side can no longer decrypt the other.
class VoiceTunnel with dumble.AudioListener {
  /// None for the clients of tests, which have no connection
  static VoiceTunnel? over(
    dumble.MumbleClient client,
    RustAudioEngine engine,
  ) => client is MumbleClientBase ? VoiceTunnel._(client, engine) : null;

  VoiceTunnel._(this._client, this._engine)
    : _key = _client.cryptState.key,
      _serverNonce = _client.cryptState.serverNonce {
    _client.audio.add(this);
  }

  final MumbleClientBase _client;
  final RustAudioEngine _engine;
  Uint8List _key;
  Uint8List _serverNonce;

  void send(Uint8List packet) => _client.tunnelAudioPacket(_Encoded(packet));

  @override
  void onAudioReceived(
    Stream<dumble.AudioFrame> voiceData,
    dumble.AudioCodec codec,
    dumble.User? speaker,
    dumble.TalkMode talkMode,
  ) {
    if (codec != dumble.AudioCodec.opus) return;
    // Only you are missing among the users: your own voice in a test
    final session = speaker?.session ?? _client.self.session;
    void feed(Uint8List payload, {bool isLast = false}) =>
        _engine.feedTunnelledVoice(
          sessionId: session,
          payload: payload,
          isLast: isLast,
        );
    voiceData.listen(
      (frame) => feed(frame.frame),
      onError: (_) {},
      onDone: () => feed(Uint8List(0), isLast: true),
    );
  }

  /// An empty message asks the server how far it is.
  void askForResync() => _client.writeMessage(proto.CryptSetup());

  /// The server sent a [proto.CryptSetup]: new keys, the answer to
  /// [askForResync], or without content the same question to us.
  Future<void> cryptChanged() async {
    final now = _client.cryptState;
    if (!_same(now.key, _key)) {
      _key = now.key;
      _serverNonce = now.serverNonce;
      await _engine.setCryptKeys(
        key: now.key,
        encryptNonce: now.clientNonce,
        decryptNonce: now.serverNonce,
      );
    } else if (!_same(now.serverNonce, _serverNonce)) {
      _serverNonce = now.serverNonce;
      await _engine.setDecryptNonce(nonce: now.serverNonce);
    } else {
      final nonce = await _engine.encryptNonce();
      if (nonce == null) return;
      _client.writeMessage(proto.CryptSetup()..clientNonce = nonce);
    }
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A voice packet that the engine has already put together
class _Encoded extends AudioPacket {
  _Encoded(this._data) : super(lengthInBytes: _data.length);

  final Uint8List _data;

  @override
  void writeTo(StreamSink<List<int>> sink) => sink.add(_data);

  @override
  Map<String, Object> jsonMap() => {'length': _data.length};
}
