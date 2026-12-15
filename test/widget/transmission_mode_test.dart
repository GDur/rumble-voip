import 'dart:async';
import 'dart:typed_data';

import 'package:dumble/dumble.dart' as dumble;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
      login: (_) async => client,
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
}
