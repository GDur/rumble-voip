import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/src/rust/api/client.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  late FakeMumbleServer server;
  late MockRustAudioEngine engine;
  late MumbleService service;
  late StreamController<AudioEvent> events;

  setUpAll(() async {
    await setupTestDependencies();
    registerFallbackValue(Uint8List(0));
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    server = await FakeMumbleServer.start();
    engine = MockRustAudioEngine();
    events = StreamController<AudioEvent>.broadcast();
    service = await startedService(engine, events: events.stream);
    when(
      () => engine.setDecryptNonce(nonce: any(named: 'nonce')),
    ).thenAnswer((_) async {});
    await service.connect(
      MumbleServer(
        id: 'a',
        name: 'My Server',
        host: '127.0.0.1',
        port: server.port,
        username: 'Me',
      ),
    );
  });

  tearDown(() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
    await events.close();
  });

  test('sends voice of the engine as it is', () async {
    final packet = Uint8List.fromList([0x80, 5, 3, 1, 2, 3]);
    events.add(AudioEvent.tunnelVoice(packet));
    await until(() => server.voice.isNotEmpty);
    expect(server.voice.single, packet);
  });

  test('hands voice from the server to the engine, with its end', () async {
    // Opus from session 8, number 1: three bytes, then the last two
    server.sendVoice(Uint8List.fromList([0x80, 8, 1, 3, 1, 2, 3]));
    server.sendVoice(Uint8List.fromList([0x80, 8, 2, 0xA0, 2, 4, 5]));
    final heard = <(int, List<int>, bool)>[];
    when(
      () => engine.feedTunnelledVoice(
        sessionId: any(named: 'sessionId'),
        payload: any(named: 'payload'),
        isLast: any(named: 'isLast'),
      ),
    ).thenAnswer((call) {
      final args = call.namedArguments;
      heard.add((args[#sessionId], args[#payload], args[#isLast]));
    });
    await until(() => heard.length == 3);
    expect(heard[0].$1, FakeMumbleServer.friendSession);
    expect(heard[0].$2, [1, 2, 3]);
    expect(heard[1].$2, [4, 5]);
    expect(heard[2].$2, isEmpty);
    expect(heard.map((h) => h.$3), [false, false, true]);
  });

  test('your own voice comes back in a test', () async {
    server.sendVoice(
      Uint8List.fromList([0x80, FakeMumbleServer.mySession, 1, 1, 9]),
    );
    await untilCalled(
      () => engine.feedTunnelledVoice(
        sessionId: FakeMumbleServer.mySession,
        payload: any(named: 'payload'),
        isLast: false,
      ),
    ).timeout(const Duration(seconds: 5));
  });

  test('answers a server that lost track of what you send', () async {
    final nonce = Uint8List.fromList(List.generate(16, (i) => i));
    when(() => engine.encryptNonce()).thenAnswer((_) async => nonce);
    server.send(CryptSetup());
    // dumble hands on an empty message only when the next one arrives
    server.send(TextMessage()..message = 'next');
    await until(() => server.all<CryptSetup>().isNotEmpty);
    expect(server.all<CryptSetup>().single.clientNonce, nonce);
    verifyNever(() => engine.setDecryptNonce(nonce: any(named: 'nonce')));
  });

  test('asks the server when nothing can be read any more', () async {
    events.add(const AudioEvent.cryptResync());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // The fake server reads like dumble, see above
    service.toggleMute();
    await until(() => server.all<CryptSetup>().isNotEmpty);
    // A nonce of ours in it would be taken over by the server
    expect(server.all<CryptSetup>().single.hasClientNonce(), isFalse);

    final nonce = Uint8List.fromList(List.filled(16, 9));
    server.send(CryptSetup()..serverNonce = nonce);
    await untilCalled(
      () => engine.setDecryptNonce(nonce: nonce),
    ).timeout(const Duration(seconds: 5));
    verifyNever(() => engine.encryptNonce());
  });
}
