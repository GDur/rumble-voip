// The messages of the protocol are not part of what dumble offers to apps
// ignore_for_file: implementation_imports, depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:dumble/src/generated/Mumble.pb.dart' as proto;
import 'package:dumble/src/messages.dart' as messages;
import 'package:dumble/src/streams/protobuf_header_prepender.dart';
import 'package:dumble/src/streams/protobuf_packet.dart';
import 'package:dumble/src/streams/protobuf_stream_transformer.dart';
import 'package:protobuf/protobuf.dart' show GeneratedMessage;

export 'package:dumble/src/generated/Mumble.pb.dart'
    show TextMessage, UserState, UserRemove, Reject, Reject_RejectType,
        ChannelState, CryptSetup, PermissionDenied, Authenticate,
        PermissionDenied_DenyType;

/// The certificate a server shows, to be a new one or stay the same
class ServerIdentity {
  final String certificate;
  final String privateKey;
  const ServerIdentity._(this.certificate, this.privateKey);

  factory ServerIdentity.create() {
    final keys = CryptoUtils.generateEcKeyPair();
    final private = keys.privateKey as ECPrivateKey;
    final csr = X509Utils.generateEccCsrPem(
      {'CN': 'Fake Mumble'},
      private,
      keys.publicKey as ECPublicKey,
    );
    return ServerIdentity._(
      X509Utils.generateSelfSignedCertificate(private, csr, 365),
      CryptoUtils.encodeEcPrivateKeyToPem(private),
    );
  }
}

/// Speaks enough of the Mumble protocol over TLS on this computer to log in
/// for real, break connections and look at what the app sent.
class FakeMumbleServer {
  FakeMumbleServer._(this._socket, this.identity);

  static Future<FakeMumbleServer> start({
    ServerIdentity? identity,
    int port = 0,
  }) async {
    final id = identity ?? ServerIdentity.create();
    final socket = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      port,
      SecurityContext()
        ..useCertificateChainBytes(utf8.encode(id.certificate))
        ..usePrivateKeyBytes(utf8.encode(id.privateKey)),
    );
    final server = FakeMumbleServer._(socket, id);
    socket.listen(server._accept, onError: (_) {});
    return server;
  }

  static const mySession = 7;
  static const friendSession = 8;

  final SecureServerSocket _socket;
  final ServerIdentity identity;
  final _clients = <Socket>[];
  final _out = <ProtobufHeaderPrepender>[];

  int get port => _socket.port;

  /// Every login that was tried, and everything sent after it
  final logins = <proto.Authenticate>[];
  final received = <GeneratedMessage>[];

  /// Voice that came over this connection instead of UDP
  final voice = <Uint8List>[];

  /// Passwords of locked channels, and what you have shown so far
  final channelPasswords = <int, String>{};
  var _tokens = <String>[];

  /// Answers logins with this instead of letting them in
  proto.Reject? refuseWith;

  Iterable<T> all<T extends GeneratedMessage>() => received.whereType<T>();

  void _accept(Socket socket) {
    final out = ProtobufHeaderPrepender(socket);
    _clients.add(socket);
    _out.add(out);
    socket.done.ignore();
    socket.transform(ProtobufStreamTransformer()).listen((packet) {
      // Already on its way out
      if (!_out.contains(out)) return;
      if (packet.type == messages.udpTunnel) {
        voice.add(packet.data);
        return;
      }
      final message = messages.decode(packet);
      if (message is proto.Authenticate && message.hasUsername()) {
        logins.add(message);
        _tokens = message.tokens;
        _answerLogin(out, message);
        if (refuseWith != null) _close(socket, out);
      } else if (message is proto.Ping) {
        out.add(messages.encode(proto.Ping()..timestamp = message.timestamp));
      } else if (message is proto.Authenticate) {
        _tokens = message.tokens;
      } else {
        received.add(message);
        final password = message is proto.UserState && message.hasChannelId()
            ? channelPasswords[message.channelId]
            : null;
        if (password != null && !_tokens.contains(password)) {
          out.add(messages.encode(proto.PermissionDenied()
            ..type = proto.PermissionDenied_DenyType.Permission
            ..permission = 0x4
            ..channelId = (message as proto.UserState).channelId
            ..session = mySession));
          return;
        }
        // The server tells everybody, you included, what has changed
        if (message is proto.UserState) {
          out.add(messages.encode(message..session = mySession));
        }
      }
    }, onError: (_) {}, onDone: () {
      _clients.remove(socket);
      _out.remove(out);
    });
  }

  void _answerLogin(ProtobufHeaderPrepender out, proto.Authenticate login) {
    final refusal = refuseWith;
    if (refusal != null) {
      out.add(messages.encode(refusal));
      return;
    }
    final zeros = Uint8List(16);
    void send(ProtobufPacket packet) => out.add(packet);
    send(messages.encode(proto.CryptSetup()
      ..key = zeros
      ..clientNonce = zeros
      ..serverNonce = zeros));
    send(messages.encode(proto.ChannelState()
      ..channelId = 0
      ..name = 'Root'));
    send(messages.encode(proto.ChannelState()
      ..channelId = 1
      ..parent = 0
      ..name = 'Lounge'));
    send(messages.encode(proto.UserState()
      ..session = mySession
      ..channelId = 0
      ..name = login.username));
    send(messages.encode(proto.UserState()
      ..session = friendSession
      ..channelId = 0
      ..name = 'Friend'));
    send(messages.encode(proto.ServerSync()..session = mySession));
  }

  void send<T extends GeneratedMessage>(T message) {
    for (final out in _out) {
      out.add(messages.encode<T>(message));
    }
  }

  void sendVoice(Uint8List packet) {
    for (final out in _out) {
      out.add(ProtobufPacket(type: messages.udpTunnel, data: packet));
    }
  }

  /// Ends all connections without a word, like a restart
  void drop() {
    for (var i = _clients.length - 1; i >= 0; i--) {
      _close(_clients[i], _out[i]);
    }
  }

  void _close(Socket socket, ProtobufHeaderPrepender out) {
    _clients.remove(socket);
    _out.remove(out);
    socket.close().ignore();
  }

  Future<void> stop() async {
    drop();
    await _socket.close();
  }
}

/// Waits for something that happens on the network
Future<void> until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('Never happened');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
