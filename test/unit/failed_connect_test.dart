import 'dart:typed_data';

import 'package:dumble/dumble.dart' as dumble;
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

class _MockClient extends Mock implements dumble.MumbleClient {}

// dumble gives toString a named argument, which a plain Mock does not have
class _MockSelf extends Mock implements dumble.Self {
  @override
  String toString({bool tabIndent = true}) => 'self';
}

class _MockCryptState extends Mock implements dumble.CryptState {
  @override
  String toString({bool tabIndent = true}) => 'crypt';
}

final _server = MumbleServer(
  id: 'a',
  name: 'My Server',
  host: 'mumble.invalid',
  port: 64738,
  username: 'Me',
);

Future<MumbleService> _service(
  MockRustAudioEngine engine,
  MumbleLogin login,
) async {
  final devices = MockDeviceLister();
  when(() => engine.getEventStream()).thenAnswer((_) => const Stream.empty());
  when(
    () => engine.setConfig(config: any(named: 'config')),
  ).thenAnswer((_) async {});
  when(
    () => engine.setInputGain(gain: any(named: 'gain')),
  ).thenAnswer((_) async {});
  when(
    () => engine.setOutputVolume(volume: any(named: 'volume')),
  ).thenAnswer((_) async {});
  when(() => engine.disconnect()).thenAnswer((_) async {});
  when(() => devices.listInputDevices()).thenAnswer((_) async => []);
  when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

  SharedPreferences.setMockInitialValues({});
  final service = MumbleService(
    rustEngine: engine,
    deviceLister: devices,
    login: login,
  );
  await service.initialize(
    SettingsService(await SharedPreferences.getInstance()),
    1.0,
    1.0,
    null,
    null,
  );
  return service;
}

void main() {
  setUpAll(setupTestDependencies);

  testWidgets('a failed voice setup logs out of the server again', (
    tester,
  ) async {
    final client = _MockClient();
    final self = _MockSelf();
    final crypt = _MockCryptState();
    when(() => client.self).thenReturn(self);
    when(() => self.session).thenReturn(7);
    when(() => client.cryptState).thenReturn(crypt);
    when(() => crypt.key).thenReturn(Uint8List(16));
    when(() => crypt.clientNonce).thenReturn(Uint8List(16));
    when(() => crypt.serverNonce).thenReturn(Uint8List(16));
    when(() => client.close()).thenAnswer((_) async {});

    final engine = MockRustAudioEngine();
    when(
      () => engine.initializeAudio(
        host: any(named: 'host'),
        port: any(named: 'port'),
        key: any(named: 'key'),
        encryptNonce: any(named: 'encryptNonce'),
        decryptNonce: any(named: 'decryptNonce'),
      ),
    ).thenAnswer((_) async => throw Exception('no voice'));
    final service = await _service(engine, (_, _) async => client);

    await expectLater(service.connect(_server), throwsException);

    verify(() => client.close()).called(1);
    verify(() => engine.disconnect()).called(1);
    expect(service.isConnected, isFalse);
    expect(service.currentServer, isNull);
    expect(service.error, contains('no voice'));
  });

  testWidgets('a refused login has nothing to log out of', (tester) async {
    final engine = MockRustAudioEngine();
    final service = await _service(
      engine,
      (_, _) async => throw Exception('refused'),
    );

    await expectLater(service.connect(_server), throwsException);

    verifyNever(() => engine.disconnect());
    expect(service.isConnected, isFalse);
    expect(service.error, contains('refused'));
  });
}
