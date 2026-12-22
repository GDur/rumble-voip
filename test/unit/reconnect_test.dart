import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

MumbleServer _at(FakeMumbleServer server) => MumbleServer(
  id: 'a',
  name: 'My Server',
  host: '127.0.0.1',
  port: server.port,
  username: 'Me',
);

void main() {
  late FakeMumbleServer server;
  late MockRustAudioEngine engine;
  late MumbleService service;

  setUpAll(setupTestDependencies);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    server = await FakeMumbleServer.start();
    engine = MockRustAudioEngine();
    service = await startedService(engine);
    await service.connect(_at(server));
  });

  tearDown(() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
  });

  test('comes back to the same channel, still muted', () async {
    service.joinChannel(1);
    service.toggleMute();
    await until(() => service.self?.channelId == 1 && service.isMuted);
    server.received.clear();
    clearInteractions(engine);

    server.drop();
    await until(() => service.reconnectingTo != null);
    expect(service.isConnected, isFalse);
    expect(service.reconnectingTo!.name, 'My Server');

    await until(() => service.isConnected && service.self?.channelId == 1);
    await until(() => service.isMuted);
    expect(server.logins, hasLength(2));
    expect(service.reconnectingTo, isNull);
    // The microphone was shut before the voice connection opened
    verifyInOrder([
      () => engine.setMicMuted(muted: true),
      () => engine.initializeAudio(
        host: any(named: 'host'),
        port: any(named: 'port'),
        key: any(named: 'key'),
        encryptNonce: any(named: 'encryptNonce'),
        decryptNonce: any(named: 'decryptNonce'),
      ),
    ]);
    verifyNever(() => engine.setMicMuted(muted: false));
  });

  test('keeps the chat', () async {
    server.send(
      TextMessage()
        ..actor = FakeMumbleServer.friendSession
        ..channelId.add(0)
        ..message = 'hello',
    );
    await until(() => service.messages.any((m) => m.content == 'hello'));

    server.drop();
    await until(() => service.reconnectingTo != null);
    service.retryNow();
    await until(() => service.isConnected);

    expect(service.messages.map((m) => m.content), contains('hello'));
  });

  test('keeps trying while the name is still taken', () async {
    server.refuseWith = Reject()
      ..type = Reject_RejectType.UsernameInUse
      ..reason = 'Username already in use';
    server.drop();
    await until(() => service.reconnectingTo != null);
    service.retryNow();
    await until(() => server.logins.length == 2);
    await until(() => !service.isConnecting);
    expect(service.reconnectingTo, isNotNull);

    server.refuseWith = null;
    service.retryNow();
    await until(() => service.isConnected);
  });

  test('gives up when the server refuses you', () async {
    server.refuseWith = Reject()
      ..type = Reject_RejectType.WrongServerPW
      ..reason = 'Wrong password';
    server.drop();
    await until(() => service.reconnectingTo != null);
    service.retryNow();
    await until(() => server.logins.length == 2);
    await until(() => !service.isConnecting);

    expect(service.reconnectingTo, isNull);
    expect(service.takeNotice()?.message, 'Wrong password');
    expect(service.takeNotice(), isNull);
  });

  test('does not come back after a kick, and says why', () async {
    server.send(
      UserRemove()
        ..session = FakeMumbleServer.mySession
        ..actor = FakeMumbleServer.friendSession
        ..reason = 'too loud',
    );
    await until(() => !service.isConnected);

    final notice = service.takeNotice();
    expect(notice?.title, contains('Friend'));
    expect(notice?.message, 'too loud');
    expect(service.reconnectingTo, isNull);
  });

  test('stops when cancelled, also during a login', () async {
    server.drop();
    await until(() => service.reconnectingTo != null);
    service.retryNow();
    service.cancelReconnect();
    expect(service.reconnectingTo, isNull);

    await until(() => !service.isConnecting);
    expect(service.isConnected, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(service.isConnected, isFalse);
    expect(server.logins.length, lessThanOrEqualTo(2));
  });

  test('leaving on purpose is not a lost connection', () async {
    await service.disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(service.reconnectingTo, isNull);
    expect(server.logins, hasLength(1));
  });
}
