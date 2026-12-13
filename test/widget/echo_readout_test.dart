import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/main.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:rumble/services/echo_readout.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../test_utils.dart';

EchoReading _reading({
  required bool aec,
  double outgoing = -20,
  double mic = -30,
  bool active = true,
}) => EchoReading(
  aec: aec,
  speakerDb: -22,
  micDb: mic,
  outgoingDb: outgoing,
  speakerActive: active,
  delayMs: aec ? 96 : null,
  filterDb: aec ? 12 : null,
  queueMs: 40,
);

// Connected, so the screen with the AEC button shows
class _ConnectedMumble extends MumbleService {
  _ConnectedMumble({super.rustEngine, super.deviceLister});

  @override
  bool get isConnected => true;
}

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

  group('averages', () {
    late EchoReadout readout;
    void feed(int count, EchoReading reading) {
      for (var i = 0; i < count; i++) {
        readout.add(reading);
      }
    }

    setUp(() => readout = EchoReadout()..toggle());

    test('leave out pauses and the first moments after a switch', () {
      feed(EchoReadout.warmUpReadings, _reading(aec: false, outgoing: 0));
      feed(20, _reading(aec: false, outgoing: -80, active: false));
      expect(readout.off.seconds, 0);

      feed(6, _reading(aec: false, outgoing: -20));
      expect(readout.off.seconds, 3);
      expect(readout.off.outgoingDb, closeTo(-20, 0.01));
      expect(readout.removedDb, isNull);

      feed(EchoReadout.warmUpReadings, _reading(aec: true, outgoing: -20));
      feed(6, _reading(aec: true, outgoing: -48));
      expect(readout.removedDb, closeTo(28, 0.01));
      expect(readout.echoLevelsDiffer, isFalse);
    });

    test('cover only the last 10 s, so a loud start drops out', () {
      feed(EchoReadout.warmUpReadings + 4, _reading(aec: true, outgoing: -20));
      feed(20, _reading(aec: true, outgoing: -60));
      expect(readout.on.seconds, 10);
      expect(readout.on.outgoingDb, closeTo(-60, 0.01));
    });

    test('warn when the microphone heard more in one run', () {
      feed(10, _reading(aec: false, mic: -24));
      feed(10, _reading(aec: true, mic: -34, outgoing: -50));
      expect(readout.echoLevelsDiffer, isTrue);
    });

    test('collect nothing while closed and start over when reopened', () {
      feed(10, _reading(aec: false));
      readout.toggle();
      feed(10, _reading(aec: false));
      expect(readout.off.seconds, 3);

      readout.toggle();
      expect(readout.off.seconds, 0);
      expect(readout.latest, isNull);
    });
  });

  // The narrowest phone, to catch overflows
  testWidgets('holding the AEC button shows the engine readings', (
    WidgetTester tester,
  ) async {
    final engine = MockRustAudioEngine();
    final devices = MockDeviceLister();
    final events = StreamController<AudioEvent>.broadcast();
    when(() => engine.getEventStream()).thenAnswer((_) => events.stream);
    when(
      () => engine.setConfig(config: any(named: 'config')),
    ).thenAnswer((_) async {});
    when(
      () => engine.setInputGain(gain: any(named: 'gain')),
    ).thenAnswer((_) async {});
    when(
      () => engine.setOutputVolume(volume: any(named: 'volume')),
    ).thenAnswer((_) async {});
    when(
      () => engine.setEchoCancellation(enabled: any(named: 'enabled')),
    ).thenAnswer((_) async {});
    when(() => devices.listInputDevices()).thenAnswer((_) async => []);
    when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final servers = ServerProvider();
    final mumble = _ConnectedMumble(rustEngine: engine, deviceLister: devices);
    await mumble.initialize(settings, 1, 1, null, null);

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

    final chip = find.byKey(const ValueKey('aec-toggle'));
    final panel = find.byKey(const ValueKey('echo-readout'));
    Future<void> emit(int count, EchoReading reading) async {
      for (var i = 0; i < count; i++) {
        events.add(AudioEvent.echoLevels(reading));
      }
      await tester.pumpAndSettle();
    }

    // The (i) explains and leaves the switch alone
    await tester.tap(find.byKey(const ValueKey('aec-help')));
    await tester.pumpAndSettle();
    expect(find.text('Echo cancellation (AEC)'), findsOneWidget);
    expect(find.textContaining('tries to catch it'), findsOneWidget);
    expect(mumble.echoCancellationEnabled, isTrue);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('help-dialog-close')));
    await tester.pumpAndSettle();
    expect(find.textContaining('tries to catch it'), findsNothing);

    // The settings switch and the AEC button are one and the same
    final setting = find.byKey(const ValueKey('echo-cancellation-switch'));
    await tester.tap(find.byIcon(LucideIcons.settings).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-row-audioInput')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(setting);
    await tester.pumpAndSettle();
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(mumble.echoCancellationEnabled, isFalse);
    verify(() => engine.setEchoCancellation(enabled: false)).called(1);
    expect(settings.echoCancellation, isFalse);
    await tester.tap(find.byKey(const ValueKey('help-Echo cancellation')));
    await tester.pumpAndSettle();
    expect(find.textContaining('tries to catch it'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(mumble.echoCancellationEnabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('settings-page-back')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await tester.pumpAndSettle();

    // A tap still only switches the canceller
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(mumble.echoCancellationEnabled, isFalse);
    expect(panel, findsNothing);

    await tester.longPress(chip);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    expect(mumble.echoCancellationEnabled, isFalse);
    expect(find.text('Waiting for audio…'), findsOneWidget);

    await emit(10, _reading(aec: false, outgoing: -20));
    expect(find.textContaining('once with AEC off'), findsOneWidget);
    await emit(10, _reading(aec: true, outgoing: -48));
    expect(find.text('With AEC on, outgoing is 28 dB quieter.'), findsOneWidget);
    expect(find.textContaining('Queue to the canceller: 40 ms'), findsOneWidget);
    expect(find.textContaining('echo delay 96 ms'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('echo-readout-close')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    await tester.pumpWidget(const SizedBox());
    // Cancels its periodic timer
    servers.dispose();
  });
}
