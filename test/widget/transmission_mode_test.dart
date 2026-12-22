import 'dart:async';
import 'dart:typed_data';

import 'package:dumble/dumble.dart' as dumble;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/mic_warning_strip.dart';
import 'package:rumble/components/ptt_button.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/src/rust/mumble/config.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

class _Client extends Mock implements dumble.MumbleClient {
  @override
  String toString({bool tabIndent = true}) => 'Client';
}

class _Crypt extends Mock implements dumble.CryptState {
  @override
  String toString({bool tabIndent = true}) => 'Crypt';
}

class _Self extends Mock implements dumble.Self {
  @override
  String toString({bool tabIndent = true}) => 'Self';
}

class _Channel extends Mock implements dumble.Channel {
  @override
  String toString({bool tabIndent = true}) => 'Channel';
}

class _Changes extends Mock implements dumble.UserChanges {
  @override
  String toString({bool tabIndent = true}) => 'Changes';
}

class _Listener extends Mock implements dumble.UserListener {}

void main() {
  setUpAll(() {
    setupTestDependencies();
    registerFallbackValue(_Listener());
  });

  late MockRustAudioEngine engine;
  late StreamController<AudioEvent> events;
  late SettingsService settings;
  late MumbleService mumble;
  late _Client client;
  late _Self me;
  late dumble.UserListener listener;
  // What the engine was last told about muting the microphone
  var muted = false;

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

    client = _Client();
    mumble = MumbleService(
      rustEngine: engine,
      deviceLister: devices,
      login: (_, _) async => client,
    );
    await mumble.initialize(settings, 1, 1, null, null);
  }

  TransmissionMode sentToEngine() =>
      (verify(
                () => engine.setConfig(config: captureAny(named: 'config')),
              ).captured.last
              as MumbleConfig)
          .transmissionMode;

  Future<void> connect() async {
    final channel = _Channel();
    when(() => channel.channelId).thenReturn(0);
    me = _Self();
    when(() => me.session).thenReturn(1);
    when(() => me.name).thenReturn('Me');
    when(() => me.channel).thenReturn(channel);
    final crypt = _Crypt();
    when(() => crypt.key).thenReturn(Uint8List(16));
    when(() => crypt.clientNonce).thenReturn(Uint8List(16));
    when(() => crypt.serverNonce).thenReturn(Uint8List(16));
    when(() => client.self).thenReturn(me);
    when(() => client.cryptState).thenReturn(crypt);
    when(() => client.getUsers()).thenReturn({1: me});
    when(() => client.getChannels()).thenReturn({});
    when(
      () => engine.initializeAudio(
        host: any(named: 'host'),
        port: any(named: 'port'),
        key: any(named: 'key'),
        encryptNonce: any(named: 'encryptNonce'),
        decryptNonce: any(named: 'decryptNonce'),
      ),
    ).thenAnswer((_) async {});
    muted = false;
    when(
      () => engine.setMicMuted(muted: any(named: 'muted')),
    ).thenAnswer((call) => muted = call.namedArguments[#muted] as bool);

    await mumble.connect(
      MumbleServer(
        id: '1',
        name: 'Test',
        host: 'localhost',
        port: 64738,
        username: 'Me',
      ),
    );
    listener =
        verify(() => me.add(captureAny())).captured.first
            as dumble.UserListener;
  }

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

  test('muting keeps the microphone closed until the server answers', () async {
    await start();

    await connect();
    void serverAnswers() {
      final changes = _Changes();
      when(() => changes.selfMute).thenReturn(true);
      when(() => changes.selfDeaf).thenReturn(false);
      when(() => changes.comment).thenReturn(false);
      when(() => changes.commentHash).thenReturn(false);
      when(() => changes.texture).thenReturn(false);
      when(() => changes.textureHash).thenReturn(false);
      when(() => changes.hash).thenReturn(false);
      listener.onUserChanged(me, null, changes);
    }

    expect(muted, isFalse);
    mumble.toggleMute();
    expect(muted, isTrue);

    // The engine reports that it stopped, long before the server answers
    events.add(const AudioEvent.transmitting(false));
    await pumpEventQueue();
    expect(muted, isTrue);

    when(() => me.selfMute).thenReturn(true);
    serverAnswers();
    expect(muted, isTrue);

    // Unmuting waits for the server
    mumble.toggleMute();
    expect(muted, isTrue);
    when(() => me.selfMute).thenReturn(false);
    serverAnswers();
    expect(muted, isFalse);

    mumble.toggleDeafen();
    expect(muted, isTrue);
  });

  group('push to mute', () {
    var now = DateTime(2026);

    Future<void> press(Duration held) async {
      mumble.pressMuteButton();
      now = now.add(held);
      mumble.releaseMuteButton();
    }

    setUp(() => now = DateTime(2026));

    Future<void> connectedIn(TransmissionMode mode) async {
      await start();
      mumble.clockNow = () => now;
      await connect();
      await mumble.setTransmissionMode(mode);
    }

    test(
      'holding the button silences you for as long as you hold it',
      () async {
        await connectedIn(TransmissionMode.continuous);

        mumble.pressMuteButton();
        expect(muted, isTrue);
        expect(mumble.isPushMuted, isTrue);

        now = now.add(const Duration(seconds: 2));
        mumble.releaseMuteButton();
        expect(muted, isFalse);
        expect(mumble.isPushMuted, isFalse);
        // The others never saw you muted
        verifyNever(() => me.setSelfMute(mute: any(named: 'mute')));
      },
    );

    test('a short tap mutes you until the next tap', () async {
      await connectedIn(TransmissionMode.voiceActivity);

      await press(const Duration(milliseconds: 120));
      verify(() => me.setSelfMute(mute: true)).called(1);
      expect(mumble.isPushMuted, isFalse);
      // The microphone stays shut while the server has not answered
      expect(muted, isTrue);
    });

    test('a press while muted unmutes, and letting go does no more', () async {
      await connectedIn(TransmissionMode.continuous);
      when(() => me.selfMute).thenReturn(true);

      await press(const Duration(seconds: 1));
      verify(() => me.setSelfMute(mute: false)).called(1);
      verifyNever(() => me.setSelfMute(mute: true));
      expect(mumble.isPushMuted, isFalse);
    });

    test('the talk key and the floating button do the same', () async {
      await connectedIn(TransmissionMode.continuous);

      await mumble.startPushToTalk();
      expect(muted, isTrue);
      await mumble.stopPushToTalk();
      expect(muted, isFalse);
      verifyNever(() => engine.setPtt(active: any(named: 'active')));

      // Where you hold to talk, it still opens the microphone
      await mumble.setTransmissionMode(TransmissionMode.pushToTalk);
      await mumble.startPushToTalk();
      expect(mumble.isPushMuted, isFalse);
      verify(() => engine.setPtt(active: true)).called(1);
    });

    test('changing the mode lets go of a held mute', () async {
      await connectedIn(TransmissionMode.continuous);

      mumble.pressMuteButton();
      expect(muted, isTrue);
      await mumble.setTransmissionMode(TransmissionMode.pushToTalk);
      expect(mumble.isPushMuted, isFalse);
      expect(muted, isFalse);
    });

    test('nothing happens without a connection', () async {
      await start();
      await mumble.setTransmissionMode(TransmissionMode.continuous);

      mumble.pressMuteButton();
      expect(mumble.isPushMuted, isFalse);
      mumble.releaseMuteButton();
    });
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
    expect(find.text('LISTENING'), findsOneWidget);

    await tester.tap(find.byType(PushToTalkButton));
    await tester.pumpAndSettle();
    verifyNever(() => engine.setPtt(active: any(named: 'active')));
  });

  group('on air', () {
    Future<void> showButton(WidgetTester tester) => tester.pumpWidget(
      ShadApp(
        home: ChangeNotifierProvider.value(
          value: settings,
          child: Scaffold(
            body: Center(child: PushToTalkButton(service: mumble)),
          ),
        ),
      ),
    );

    Future<void> engineSays(WidgetTester tester, AudioEvent event) async {
      events.add(event);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a held button says on air only once the engine sends', (
      tester,
    ) async {
      await start();
      await showButton(tester);
      expect(find.text('HOLD TO TALK'), findsOneWidget);

      await mumble.startPushToTalk();
      await tester.pump();
      // Held, but nothing has been said to be going out
      expect(mumble.isTalking, isTrue);
      expect(mumble.isOnAir, isFalse);
      expect(find.text('ON AIR'), findsNothing);

      await engineSays(tester, const AudioEvent.transmitting(true));
      expect(find.text('ON AIR'), findsOneWidget);

      await engineSays(tester, const AudioEvent.transmitting(false));
      expect(find.text('ON AIR'), findsNothing);
      expect(find.text('HOLD TO TALK'), findsOneWidget);
    });

    testWidgets('where speech decides, a thin line shows that you are heard', (
      tester,
    ) async {
      await start();
      await mumble.setTransmissionMode(TransmissionMode.voiceActivity);
      await tester.runAsync(connect);
      await showButton(tester);

      const line = ValueKey('voice-level-line');
      expect(find.text('LISTENING'), findsOneWidget);
      expect(find.byKey(line), findsOneWidget);

      mumble.volumeNotifier.value = 0.01;
      await tester.pump();
      expect(
        tester
            .widget<FractionallySizedBox>(find.byType(FractionallySizedBox))
            .widthFactor,
        closeTo(0.35, 0.001),
      );

      await engineSays(tester, const AudioEvent.transmitting(true));
      expect(find.text('ON AIR'), findsOneWidget);
      expect(find.byKey(line), findsNothing);
    });

    testWidgets('a held mute button shows that you are muted', (tester) async {
      await start();
      await mumble.setTransmissionMode(TransmissionMode.voiceActivity);
      await tester.runAsync(connect);
      await showButton(tester);

      mumble.pressMuteButton();
      await tester.pump();
      expect(find.text('MUTED'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-level-line')), findsNothing);

      mumble.releaseMuteButton();
      await tester.pump();
      expect(find.text('LISTENING'), findsOneWidget);
    });
  });

  group('a microphone that gives only silence', () {
    var now = DateTime(2026, 12, 15, 12);

    Future<void> level(double value, {int afterMs = 0}) async {
      now = now.add(Duration(milliseconds: afterMs));
      events.add(AudioEvent.audioVolume(value));
      await pumpEventQueue();
    }

    // The microphone level arrives every 100 ms
    Future<void> silentFor(int ms) async {
      await level(0);
      await level(0, afterMs: ms);
    }

    Future<void> connected() async {
      now = DateTime(2026, 12, 15, 12);
      await start();
      mumble.clockNow = () => now;
      await connect();
    }

    Future<void> goOnAir() async {
      await mumble.startPushToTalk();
      events.add(const AudioEvent.transmitting(true));
      await pumpEventQueue();
    }

    test('is reported after a moment of nothing but silence', () async {
      await connected();
      await level(0);
      await level(0, afterMs: 1000);
      expect(mumble.micDead, isFalse);

      await level(0, afterMs: 600);
      expect(mumble.micDead, isTrue);

      await level(0.02, afterMs: 100);
      expect(mumble.micDead, isFalse);
    });

    test('is not mistaken for a quiet room', () async {
      await connected();
      for (var i = 0; i < 40; i++) {
        await level(0.0005, afterMs: 100);
      }
      expect(mumble.micDead, isFalse);
    });

    test('is not judged where the input gain is turned right down', () async {
      await connected();
      await mumble.updateAudioSettings(inputGain: 0.01);
      await silentFor(3000);
      expect(mumble.micDead, isFalse);
    });

    test('is not judged before the engine opened the microphone', () async {
      await start();
      mumble.clockNow = () => now;
      await silentFor(3000);
      expect(mumble.micDead, isFalse);
    });

    test('while on air is sending silence', () async {
      await connected();
      await goOnAir();
      expect(mumble.micWarning, isNull);

      await silentFor(2000);
      expect(mumble.micWarning, MicWarning.sendingSilence);

      await level(0.02, afterMs: 100);
      expect(mumble.micWarning, isNull);
    });

    test('while waiting to talk is nothing to warn about', () async {
      await connected();
      await silentFor(2000);
      expect(mumble.micDead, isTrue);
      expect(mumble.micWarning, isNull);
    });

    test('where speech decides says that no sound is picked up', () async {
      await connected();
      await mumble.setTransmissionMode(TransmissionMode.voiceActivity);
      await silentFor(2000);
      expect(mumble.micWarning, MicWarning.noSound);

      // Muted, nobody expects to hear you
      mumble.pressMuteButton();
      expect(mumble.micWarning, isNull);
      mumble.releaseMuteButton();
    });

    test('is forgotten after leaving the server', () async {
      await connected();
      when(() => engine.disconnect()).thenAnswer((_) async {});
      await silentFor(2000);
      expect(mumble.micDead, isTrue);

      await mumble.disconnect();
      expect(mumble.micDead, isFalse);
    });

    test('is watched again after leaving and joining the server', () async {
      await connected();
      when(() => engine.disconnect()).thenAnswer((_) async {});
      await mumble.disconnect();

      await connect();
      await silentFor(2000);
      expect(mumble.micDead, isTrue);
    });

    testWidgets('the warning line wraps at the largest text on a small phone', (
      tester,
    ) async {
      await start();
      mumble.clockNow = () => now;
      await tester.runAsync(connect);
      await mumble.setTransmissionMode(TransmissionMode.voiceActivity);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ShadApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: ChangeNotifierProvider.value(
            value: settings,
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: MicWarningStrip(service: mumble),
              ),
            ),
          ),
        ),
      );

      events.add(const AudioEvent.audioVolume(0));
      await tester.pump();
      now = now.add(const Duration(seconds: 2));
      events.add(const AudioEvent.audioVolume(0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('mic-warning')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('turns the on-air button amber and says why', (tester) async {
      await start();
      mumble.clockNow = () => now;
      await tester.runAsync(connect);
      await tester.pumpWidget(
        ShadApp(
          home: ChangeNotifierProvider.value(
            value: settings,
            child: Scaffold(
              body: Column(
                children: [
                  MicWarningStrip(service: mumble),
                  PushToTalkButton(service: mumble),
                ],
              ),
            ),
          ),
        ),
      );
      const strip = ValueKey('mic-warning');
      expect(find.byKey(strip), findsNothing);

      await mumble.startPushToTalk();
      events.add(const AudioEvent.transmitting(true));
      await tester.pump();
      await tester.pump();
      // The level arrives every 100 ms; time stands still in a widget test
      events.add(const AudioEvent.audioVolume(0));
      await tester.pump();
      now = now.add(const Duration(seconds: 2));
      events.add(const AudioEvent.audioVolume(0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Mic turned off? Sending silence.'), findsOneWidget);
      expect(find.text('ON AIR'), findsOneWidget);
      final button = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byType(PushToTalkButton),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect((button.decoration! as BoxDecoration).color, kMicWarning);

      now = now.add(const Duration(milliseconds: 100));
      events.add(const AudioEvent.audioVolume(0.02));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(strip), findsNothing);
    });
  });
}
