import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/main.dart';
import 'package:rumble/models/certificate.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../test_utils.dart';

// Logins stay open until the test ends them
class _FakeMumble extends MumbleService {
  _FakeMumble({super.rustEngine, super.deviceLister});

  final logins = <Completer<void>>[];

  @override
  bool get isConnected => false;

  @override
  Future<void> connect(
    MumbleServer server, {
    MumbleCertificate? certificate,
    int? joinChannelId,
  }) {
    logins.add(Completer<void>());
    return logins.last.future;
  }
}

// Reading certificates from disk needs a platform the test does not have
class _NoCertificates extends CertificateService {
  @override
  bool get isInitialized => true;
}

void main() {
  setUpAll(setupTestDependencies);

  testWidgets('Only one login runs at a time', (WidgetTester tester) async {
    final engine = MockRustAudioEngine();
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
    when(() => devices.listInputDevices()).thenAnswer((_) async => []);
    when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    await settings.setReconnectToLastServer(true);
    await settings.setLastServerJson(
      jsonEncode(
        MumbleServer(
          id: 'a',
          name: 'My Server',
          host: 'mumble.invalid',
          port: 64738,
          username: 'Me',
        ).toJson(),
      ),
    );
    final servers = ServerProvider();
    final mumble = _FakeMumble(rustEngine: engine, deviceLister: devices);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ConnectivityService()),
          ChangeNotifierProvider<MumbleService>.value(value: mumble),
          ChangeNotifierProvider.value(value: servers),
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<CertificateService>(
            create: (_) => _NoCertificates(),
          ),
          ChangeNotifierProxyProvider2<MumbleService, SettingsService,
              HotkeyService>(
            create: (context) => HotkeyService(
              Provider.of<MumbleService>(context, listen: false),
              Provider.of<SettingsService>(context, listen: false),
            ),
            update: (context, mumble, settings, previous) =>
                previous ?? HotkeyService(mumble, settings),
          ),
        ],
        child: const MyApp(),
      ),
    );

    // Not pumpAndSettle: the spinner of a running login never settles
    Future<void> wait() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // A second start screen reconnects too, like a second tap on Connect
    Future<void> connectAgain() async {
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute(builder: (_) => const HomeScreen()));
      await wait();
    }

    await wait();
    expect(mumble.logins, hasLength(1), reason: 'reconnect at start');

    await connectAgain();
    expect(mumble.logins, hasLength(1), reason: 'while one is running');

    mumble.logins.last.complete();
    await wait();
    await connectAgain();
    expect(mumble.logins, hasLength(2), reason: 'after a successful one');

    mumble.logins.last.completeError(Exception('refused'));
    await wait();
    await connectAgain();
    expect(mumble.logins, hasLength(3), reason: 'after a failed one');

    mumble.logins.last.complete();
    await wait();
    await tester.pumpWidget(const SizedBox());
    // Cancels its periodic timer
    servers.dispose();
  });
}
