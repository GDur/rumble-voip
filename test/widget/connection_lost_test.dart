import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/main.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

class _FakeMumble extends MumbleService {
  _FakeMumble({super.rustEngine, super.deviceLister});

  MumbleServer? lost;
  ConnectionNotice? notice;

  @override
  MumbleServer? get reconnectingTo => lost;

  @override
  ConnectionNotice? takeNotice() {
    final taken = notice;
    notice = null;
    return taken;
  }

  @override
  void cancelReconnect() {
    lost = null;
    notifyListeners();
  }

  void changed() => notifyListeners();
}

class _NoCertificates extends CertificateService {
  @override
  bool get isInitialized => true;
}

void main() {
  setUpAll(setupTestDependencies);

  testWidgets('says that the connection is lost, and lets you stop it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final servers = ServerProvider();
    final mumble = _FakeMumble(
      rustEngine: MockRustAudioEngine(),
      deviceLister: MockDeviceLister(),
    );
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
          ChangeNotifierProvider(
            create: (_) => HotkeyService(mumble, settings),
          ),
        ],
        child: const MyApp(),
      ),
    );
    Future<void> wait() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await wait();
    expect(find.text('Connection lost'), findsNothing);

    mumble.lost = MumbleServer(
      id: 'a',
      name: 'My Server',
      host: 'mumble.invalid',
      port: 64738,
      username: 'Me',
    );
    mumble.changed();
    await wait();
    expect(find.text('Connection lost'), findsOneWidget);
    expect(find.text('Reconnecting to My Server...'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await wait();
    expect(find.text('Connection lost'), findsNothing);

    mumble.notice = const ConnectionNotice('You were removed', 'too loud');
    mumble.changed();
    await wait();
    expect(find.text('too loud'), findsOneWidget);

    await tester.pump(const Duration(seconds: 11));
    await wait();
    await tester.pumpWidget(const SizedBox());
    servers.dispose();
  });
}
