import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/settings/tabs/audio_input_tab.dart';
import 'package:rumble/main.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/services/connectivity_service.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/server_provider.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

// Connected, so the screen with the bottom bar shows
class _ConnectedMumble extends MumbleService {
  _ConnectedMumble({super.rustEngine, super.deviceLister});

  @override
  bool get isConnected => true;

  bool _silenced = false;

  @override
  bool get isPushMuted => _silenced;

  void silence(bool value) {
    _silenced = value;
    notifyListeners();
  }
}

class _NoCertificates extends CertificateService {
  @override
  bool get isInitialized => true;
}

void main() {
  setUpAll(() => setupTestDependencies());

  late MockRustAudioEngine engine;
  late SettingsService settings;
  late _ConnectedMumble mumble;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());

    engine = MockRustAudioEngine();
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
    final devices = MockDeviceLister();
    when(() => devices.listInputDevices()).thenAnswer((_) async => []);
    when(() => devices.listOutputDevices()).thenAnswer((_) async => []);
    mumble = _ConnectedMumble(rustEngine: engine, deviceLister: devices);
  });

  MumbleConfig sentToEngine() =>
      verify(
            () => engine.setConfig(config: captureAny(named: 'config')),
          ).captured.last
          as MumbleConfig;

  Future<void> pumpHome(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await mumble.initialize(settings, 1, 1, null, null);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ConnectivityService()),
          ChangeNotifierProvider<MumbleService>.value(value: mumble),
          ChangeNotifierProvider(create: (_) => ServerProvider()),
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
  }

  final button = find.byKey(const ValueKey('transmission-button'));
  final slider = find.byKey(const ValueKey('voice-min-level'));
  double meter(WidgetTester tester) => tester
      .widget<FractionallySizedBox>(find.byKey(const ValueKey('voice-level')))
      .widthFactor!;

  for (final (name, size) in [
    ('the smallest phone', const Size(320, 568)),
    ('a phone', const Size(360, 780)),
    ('a wide window', const Size(1200, 800)),
  ]) {
    testWidgets(
      'the mode and its level are set from the main screen, on $name',
      (tester) async {
        await pumpHome(tester, size);
        expect(tester.takeException(), isNull);

        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(slider, findsNothing);

        await tester.tap(find.byKey(const ValueKey('mode-voiceActivity')));
        await tester.pumpAndSettle();
        expect(mumble.transmissionMode, TransmissionMode.voiceActivity);
        expect(sentToEngine().transmissionMode, TransmissionMode.voiceActivity);
        expect(tester.takeException(), isNull);
        // Where nothing is held to talk, the sheet says what holding does
        expect(find.byKey(const ValueKey('mute-hint')), findsOneWidget);
        // Phone sized, also in a large window
        expect(tester.getSize(slider).width, lessThanOrEqualTo(440));

        // A tenth of full scale is 20 dB below it: two thirds of the way up
        mumble.volumeNotifier.value = 0.1;
        await tester.pump();
        expect(meter(tester), closeTo(2 / 3, 0.001));

        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        await tester.tap(slider);
        await tester.pumpAndSettle();
        final minimum = sentToEngine().voiceMinLevelDb;
        expect(minimum, closeTo(-30, 2));
        expect(settings.voiceMinLevelDb, minimum);
        expect(find.text('${minimum.round()} dB'), findsOneWidget);

        final ptt = find.byKey(const ValueKey('mode-pushToTalk'));
        await tester.ensureVisible(ptt);
        await tester.pumpAndSettle();
        await tester.tap(ptt);
        await tester.pumpAndSettle();
        expect(slider, findsNothing);
        expect(find.byKey(const ValueKey('mute-hint')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final scale in [kMinTextScale, kMaxTextScale]) {
    testWidgets('the main screen and the sheet fit at text size $scale', (
      tester,
    ) async {
      await settings.setTextScale(scale);
      await pumpHome(tester, const Size(320, 568));
      expect(tester.takeException(), isNull);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mode-voiceActivity')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the level is grey where nothing of it is sent', (tester) async {
    await pumpHome(tester, const Size(360, 780));
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mode-voiceActivity')));
    await tester.pumpAndSettle();

    Color fill() =>
        (tester
                    .widget<FractionallySizedBox>(
                      find.byKey(const ValueKey('voice-level')),
                    )
                    .child!
                as ColoredBox)
            .color;
    String status() => tester
        .widget<Text>(find.byKey(const ValueKey('voice-level-status')))
        .data!;

    mumble.volumeNotifier.value = 0.1;
    await tester.pump();
    expect(fill(), Colors.green);
    expect(status(), 'Not sending');

    // Still measured, but it goes nowhere
    final level = meter(tester);
    mumble.silence(true);
    await tester.pump();
    expect(fill(), isNot(anyOf(Colors.green, Colors.blueAccent)));
    expect(meter(tester), level);
    expect(status(), 'Muted: nothing is sent.');

    mumble.silence(false);
    await tester.pump();
    expect(fill(), Colors.green);
  });

  testWidgets('echo cancellation is locked on where the mic opens by itself', (
    tester,
  ) async {
    await mumble.initialize(settings, 1, 1, null, null);
    mumble.setEchoCancellation(false);
    await tester.pumpWidget(
      ShadApp(
        home: Scaffold(
          body: AudioInputTab(
            settings: settings,
            mumbleService: mumble,
            onUpdate: (change) => change(),
          ),
        ),
      ),
    );
    ShadSwitch echo() => tester.widget<ShadSwitch>(
      find.byKey(const ValueKey('echo-cancellation-switch')),
    );
    expect(echo().value, isFalse);
    expect(echo().enabled, isTrue);

    await mumble.setTransmissionMode(TransmissionMode.continuous);
    await tester.pumpAndSettle();
    expect(echo().value, isTrue);
    expect(echo().enabled, isFalse);

    // The saved choice is back with push to talk
    await mumble.setTransmissionMode(TransmissionMode.pushToTalk);
    await tester.pumpAndSettle();
    expect(echo().value, isFalse);
  });

  test('changing the mode keeps the chosen microphone and speaker', () async {
    await settings.setCaptureDeviceId('my-mic');
    await settings.setPlaybackDeviceId('my-speaker');
    await mumble.initialize(settings, 1, 1, null, null);

    await mumble.setTransmissionMode(TransmissionMode.voiceActivity);

    final config = sentToEngine();
    expect(config.captureDeviceId, 'my-mic');
    expect(config.playbackDeviceId, 'my-speaker');
  });
}
