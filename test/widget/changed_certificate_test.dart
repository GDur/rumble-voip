import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/main.dart';
import 'package:rumble/models/certificate.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/server_trust.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

final _server = MumbleServer(
  id: 'a',
  name: 'My Server',
  host: 'mumble.invalid',
  port: 64738,
  username: 'Me',
);

class _FakeMumble extends MumbleService {
  _FakeMumble({super.rustEngine, super.deviceLister});

  final trusted = <String>[];
  int logins = 0;

  @override
  Future<void> connect(
    MumbleServer server, {
    MumbleCertificate? certificate,
    int? joinChannelId,
  }) async {
    logins++;
    if (trusted.isEmpty) {
      throw ServerCertificateChanged(server, 'AB12' * 16, DateTime(2026, 3, 4));
    }
  }

  @override
  Future<void> trustCertificate(ServerCertificateChanged change) async =>
      trusted.add(change.fingerprint);
}

class _NoCertificates extends CertificateService {
  @override
  bool get isInitialized => true;
}

void main() {
  setUpAll(setupTestDependencies);

  for (final trust in [true, false]) {
    testWidgets(
      'asks about another certificate, and ${trust ? 'connects' : 'stays away'}',
      (tester) async {
        tester.view.physicalSize = const Size(360, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final settings = SettingsService(await SharedPreferences.getInstance());
        await settings.setReconnectToLastServer(true);
        await settings.setLastServerJson(jsonEncode(_server.toJson()));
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
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        await wait();
        expect(find.text('Is this still My Server?'), findsOneWidget);
        expect(find.textContaining('AB:12:AB:12'), findsOneWidget);
        expect(find.text('Connection Error'), findsNothing);
        expect(tester.takeException(), isNull);
        expect(mumble.logins, 1);

        await tester.tap(find.text(trust ? 'Trust and connect' : 'Cancel'));
        await wait();
        expect(find.text('Is this still My Server?'), findsNothing);
        expect(mumble.logins, trust ? 2 : 1);
        expect(mumble.trusted, trust ? ['AB12' * 16] : isEmpty);
        expect(mumble.isConnecting, isFalse);

        await tester.pumpWidget(const SizedBox());
        servers.dispose();
      },
    );
  }
}
