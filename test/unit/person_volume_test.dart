import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  const friend = FakeMumbleServer.friendSession;
  late FakeMumbleServer server;
  late MockRustAudioEngine engine;
  late SettingsService settings;
  late MumbleService service;

  setUpAll(setupTestDependencies);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    server = await FakeMumbleServer.start();
    engine = MockRustAudioEngine();
    service = await startedService(engine, settings: settings);
  });

  tearDown(() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
  });

  Future<void> connect() => service.connect(
    MumbleServer(
      id: 'a',
      name: 'My Server',
      host: '127.0.0.1',
      port: server.port,
      username: 'Me',
    ),
  );

  MumbleUser theFriend() =>
      service.users.firstWhere((user) => user.session == friend);

  /// What the engine was told, in order
  List<(int, double)> told() => verify(
    () => engine.setUserVolume(
      sessionId: captureAny(named: 'sessionId'),
      volume: captureAny(named: 'volume'),
    ),
  ).captured.pairs();

  void nothingMoreTold() => verifyNever(
    () => engine.setUserVolume(
      sessionId: any(named: 'sessionId'),
      volume: any(named: 'volume'),
    ),
  );

  test('the volume of a person counts again after the next start', () async {
    await settings.setUserVolume('Friend', 0.3);
    await connect();
    expect(told(), [(friend, 0.3)]);

    service.setUserVolume(theFriend(), 1.4);
    expect(told(), [(friend, 1.4)]);
    expect(settings.getUserVolume('Friend'), 1.4);

    await service.disconnect();
    await connect();
    expect(told(), [(friend, 1.4)]);
  });

  test('nobody is touched without a setting', () async {
    await connect();
    nothingMoreTold();
  });

  test('mutes a person and brings back their volume', () async {
    await settings.setUserVolume('Friend', 0.6);
    await connect();
    told();
    service.setMutedForMe(theFriend(), true);
    expect(told(), [(friend, 0.0)]);
    expect(service.isMutedForMe(theFriend()), isTrue);
    service.setMutedForMe(theFriend(), false);
    expect(told(), [(friend, 0.6)]);

    service.setMutedForMe(theFriend(), true);
    told();
    service.setUserVolume(theFriend(), 0.7);
    expect(told(), [(friend, 0.7)]);
    expect(service.isMutedForMe(theFriend()), isFalse);
  });

  test('someone new does not get the mute of who had the number', () async {
    await settings.setUserMuted('Friend', true);
    await connect();
    expect(told(), [(friend, 0.0)]);

    server.send(UserRemove()..session = friend);
    await until(() => service.users.every((user) => user.session != friend));
    expect(told(), [(friend, 1.0)]);

    server.send(
      UserState()
        ..session = friend
        ..channelId = 0
        ..name = 'Stranger',
    );
    await until(() => service.users.any((user) => user.name == 'Stranger'));
    nothingMoreTold();
  });
}

extension on List<dynamic> {
  List<(int, double)> pairs() => [
    for (var i = 0; i < length; i += 2)
      (this[i] as int, this[i + 1] as double),
  ];
}
