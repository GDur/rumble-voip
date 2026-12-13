import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/ptt_button.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

void main() {
  setUpAll(setupTestDependencies);

  late MockRustAudioEngine engine;
  late StreamController<AudioEvent> events;
  late SettingsService settings;
  late MumbleService mumble;

  Future<void> start() async {
    engine = MockRustAudioEngine();
    events = StreamController<AudioEvent>.broadcast();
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
      () => engine.setPtt(active: any(named: 'active')),
    ).thenAnswer((_) async {});
    final devices = MockDeviceLister();
    when(() => devices.listInputDevices()).thenAnswer((_) async => []);
    when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

    mumble = MumbleService(rustEngine: engine, deviceLister: devices);
    await mumble.initialize(settings, 1, 1, null, null);
  }

  TransmissionMode sentToEngine() =>
      (verify(
                () => engine.setConfig(config: captureAny(named: 'config')),
              ).captured.last
              as MumbleConfig)
          .transmissionMode;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
  });

  test('push to talk is the default, another mode is remembered', () async {
    await start();
    expect(sentToEngine(), TransmissionMode.pushToTalk);

    await mumble.setTransmissionMode(TransmissionMode.voiceActivity);
    expect(sentToEngine(), TransmissionMode.voiceActivity);

    await start();
    expect(mumble.transmissionMode, TransmissionMode.voiceActivity);
    expect(sentToEngine(), TransmissionMode.voiceActivity);
  });

  test('without push to talk the engine says when you are talking', () async {
    await start();
    await mumble.setTransmissionMode(TransmissionMode.voiceActivity);

    await mumble.startPushToTalk();
    expect(mumble.isTalking, isFalse);

    events.add(const AudioEvent.transmitting(true));
    await pumpEventQueue();
    expect(mumble.isTalking, isTrue);

    events.add(const AudioEvent.transmitting(false));
    await pumpEventQueue();
    expect(mumble.isTalking, isFalse);
  });

  testWidgets('the talk button has nothing to hold in voice mode', (
    tester,
  ) async {
    await start();
    await mumble.setTransmissionMode(TransmissionMode.voiceActivity);

    await tester.pumpWidget(
      ShadApp(
        home: ChangeNotifierProvider.value(
          value: settings,
          child: Scaffold(
            body: Center(child: PushToTalkButton(service: mumble)),
          ),
        ),
      ),
    );
    expect(find.text('VOICE ACTIVATED'), findsOneWidget);

    await tester.tap(find.byType(PushToTalkButton));
    await tester.pumpAndSettle();
    verifyNever(() => engine.setPtt(active: any(named: 'active')));
  });
}
