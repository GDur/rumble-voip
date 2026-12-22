import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_trust.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  late FakeMumbleServer server;
  late SettingsService settings;
  late MumbleService service;

  setUpAll(setupTestDependencies);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    server = await FakeMumbleServer.start();
    service = await startedService(MockRustAudioEngine(), settings: settings);
  });

  tearDown(() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
  });

  MumbleServer entry() => MumbleServer(
    id: 'a',
    name: 'My Server',
    host: '127.0.0.1',
    port: server.port,
    username: 'Me',
    password: 'secret',
  );

  /// Someone else at the same address
  Future<void> replaceServer() async {
    final port = server.port;
    await server.stop();
    server = await FakeMumbleServer.start(port: port);
  }

  Future<ServerCertificateChanged> refusal() async {
    try {
      await service.connect(entry());
    } on ServerCertificateChanged catch (change) {
      return change;
    }
    fail('connected to a server with another certificate');
  }

  test('remembers a server, and lets it in again', () async {
    expect(settings.knownCertificates(entry()), isNull);
    await service.connect(entry());
    expect(settings.knownCertificates(entry()), hasLength(1));
    await service.disconnect();
    await service.connect(entry());
    expect(service.isConnected, isTrue);
  });

  test('sends no password to another server at the address', () async {
    await service.connect(entry());
    await service.disconnect();
    final known = settings.knownCertificates(entry());
    await replaceServer();

    final change = await refusal();
    expect(server.logins, isEmpty);
    expect(service.isConnected, isFalse);
    expect(change.fingerprint, hasLength(64));
    expect(known, isNot(contains(change.fingerprint)));
    // Asked again next time, not taken over in silence
    expect(settings.knownCertificates(entry()), known);
    await refusal();

    await service.trustCertificate(change);
    await service.connect(entry());
    expect(server.logins, hasLength(1));
    // The old one does not get in any more
    expect(settings.knownCertificates(entry()), {change.fingerprint});
  });

  test('an authority vouched for it before, and now nobody does', () async {
    await settings.rememberCertificates(entry(), {});
    await refusal();
    expect(server.logins, isEmpty);
  });

  test('does not come back by itself to another server', () async {
    await service.connect(entry());
    await replaceServer();
    ConnectionNotice? notice;
    await until(() => (notice ??= service.takeNotice()) != null);
    expect(notice!.message, contains('another certificate'));
    expect(service.reconnectingTo, isNull);
    expect(server.logins, isEmpty);
  });
}
