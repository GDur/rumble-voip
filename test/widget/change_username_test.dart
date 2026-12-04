import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:rumble/src/rust/api/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../test_utils.dart';

// Stands in for a connection: remembers the logins and can refuse a name
class _FakeMumble extends MumbleService {
  _FakeMumble({super.rustEngine, super.deviceLister});

  MumbleServer? server;
  bool registered = false;
  String? refuse;
  final calls = <String>[];

  @override
  bool get isConnected => server != null;
  @override
  MumbleServer? get currentServer => server;
  @override
  int? get maxUsers => 10;
  @override
  String get currentChannelName => 'Games';
  @override
  List<MumbleChannel> get channels => const [
    MumbleChannel(
      id: 0,
      name: 'Lobby',
      parentId: null,
      position: 0,
      isEnterRestricted: false,
    ),
    MumbleChannel(
      id: 1,
      name: 'Games',
      parentId: 0,
      position: 1,
      isEnterRestricted: false,
    ),
  ];
  @override
  MumbleUser? get self => server == null
      ? null
      : MumbleUser(
          session: 100,
          name: server!.username,
          channelId: 1,
          isTalking: false,
          isMuted: false,
          isDeafened: false,
          isSuppressed: false,
          isRegistered: registered,
        );
  @override
  List<MumbleUser> get users => [if (self != null) self!];

  @override
  Future<void> connect(
    MumbleServer server, {
    MumbleCertificate? certificate,
    int? joinChannelId,
  }) async {
    calls.add('connect ${server.username} channel $joinChannelId');
    if (server.username == refuse) throw Exception('refused');
    this.server = server;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    server = null;
    notifyListeners();
  }
}

// Reading certificates from disk needs a platform the test does not have
class _NoCertificates extends CertificateService {
  @override
  bool get isInitialized => true;
}

Future<void> _loadFonts() async {
  final manifest =
      json.decode(await rootBundle.loadString('FontManifest.json'))
          as List<dynamic>;
  for (final font in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(font['family'] as String);
    for (final file in (font['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(file['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    await setupTestDependencies();
    await _loadFonts();
  });

  late _FakeMumble mumble;
  late ServerProvider servers;
  late SettingsService settings;

  final original = MumbleServer(
    id: 'a',
    name: 'My Server',
    host: 'mumble.invalid',
    port: 64738,
    username: 'OldName',
  );

  Future<void> pumpConnected(WidgetTester tester) async {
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

    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    servers = ServerProvider();
    mumble = _FakeMumble(rustEngine: engine, deviceLister: devices);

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
          ChangeNotifierProxyProvider2<
            MumbleService,
            SettingsService,
            HotkeyService
          >(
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
    await tester.pumpAndSettle();
    await servers.addServer(original);
    mumble.server = original;
    mumble.notifyListeners();
    await tester.pumpAndSettle();
  }

  Future<void> openDialog(WidgetTester tester, String name) async {
    await tester.longPress(find.text(name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change Username'));
    await tester.pumpAndSettle();
  }

  final input = find.byKey(const ValueKey('new-username'));
  final confirm = find.byKey(const ValueKey('change-username-confirm'));
  bool enabled(WidgetTester tester) =>
      tester.widget<ShadButton>(confirm).enabled;

  Future<void> rename(WidgetTester tester, String name) async {
    await tester.enterText(input, name);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    // Lets toasts run out, and stops the periodic server ping
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    servers.dispose();
  }

  testWidgets('reconnects under the new name and remembers it', (tester) async {
    await pumpConnected(tester);
    await openDialog(tester, 'OldName');

    // Fits above a keyboard, and does nothing until the name differs
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(enabled(tester), isFalse);
    await tester.enterText(input, '   ');
    await tester.pumpAndSettle();
    expect(enabled(tester), isFalse);

    await rename(tester, ' NewName ');
    expect(mumble.calls, ['disconnect', 'connect NewName channel 1']);
    expect(servers.servers.single.username, 'NewName');
    expect(settings.lastServerJson, contains('NewName'));
    expect(find.text('NewName'), findsOneWidget);

    // Not again straight away
    await openDialog(tester, 'NewName');
    await tester.enterText(input, 'Third');
    await tester.pumpAndSettle();
    expect(find.textContaining('Wait '), findsOneWidget);
    expect(enabled(tester), isFalse);
    await tester.tap(find.text('Cancel'));
    await finish(tester);
  });

  testWidgets('does not drop out while a login is running', (tester) async {
    await pumpConnected(tester);
    expect(mumble.startConnecting(), isTrue);
    await openDialog(tester, 'OldName');
    await rename(tester, 'NewName');

    expect(mumble.calls, isEmpty);
    mumble.endConnecting();
    await finish(tester);
  });

  testWidgets('a refused name goes back to the old one', (tester) async {
    await pumpConnected(tester);
    mumble.refuse = 'Taken';
    await openDialog(tester, 'OldName');
    await rename(tester, 'Taken');

    expect(mumble.calls, [
      'disconnect',
      'connect Taken channel 1',
      'disconnect',
      'connect OldName channel 1',
    ]);
    expect(servers.servers.single.username, 'OldName');
    expect(find.text('Name not changed'), findsOneWidget);
    expect(find.text('OldName'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a registered user is told why it cannot change', (tester) async {
    await pumpConnected(tester);
    mumble.registered = true;
    mumble.notifyListeners();
    await tester.pumpAndSettle();
    await openDialog(tester, 'OldName');

    expect(find.textContaining('You are registered'), findsOneWidget);
    expect(input, findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(mumble.calls, isEmpty);
    await finish(tester);
  });
}
