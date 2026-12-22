import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/models/chat_message.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/chat_alert.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/dsp/chime.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  const friend = FakeMumbleServer.friendSession;
  late FakeMumbleServer server;
  late MockRustAudioEngine engine;
  late SettingsService settings;
  late MumbleService service;
  late List<Chime> heard;

  setUpAll(() async {
    await setupTestDependencies();
    registerFallbackValue(Chime.message);
  });

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    server = await FakeMumbleServer.start();
    engine = MockRustAudioEngine();
    service = await startedService(engine, settings: settings);
    heard = [];
    when(() => engine.playChime(chime: any(named: 'chime'))).thenAnswer(
      (call) => heard.add(call.namedArguments[#chime] as Chime),
    );
    await service.connect(
      MumbleServer(
        id: 'a',
        name: 'My Server',
        host: '127.0.0.1',
        port: server.port,
        username: 'Me',
      ),
    );
  });

  tearDown(() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
  });

  Future<void> move(int session, int channel) async {
    server.send(
      UserState()
        ..session = session
        ..channelId = channel,
    );
    await until(
      () => service.users.any(
        (user) => user.session == session && user.channelId == channel,
      ),
    );
  }

  test('people who come and go can be heard, but not who was there', () async {
    expect(heard, isEmpty);
    await move(friend, 1);
    expect(heard, [Chime.left]);
    await move(friend, 0);
    expect(heard, [Chime.left, Chime.joined]);

    heard.clear();
    server.send(UserRemove()..session = friend);
    await until(() => heard.isNotEmpty);
    expect(heard, [Chime.left]);
  });

  test('moving yourself makes no sound', () async {
    await move(FakeMumbleServer.mySession, 1);
    expect(heard, isEmpty);
    // Neither do people in other channels
    server.send(
      UserState()
        ..session = 30
        ..channelId = 0
        ..name = 'Other',
    );
    await until(() => service.users.any((user) => user.name == 'Other'));
    expect(heard, isEmpty);
  });

  test('messages of others and muting', () async {
    final told = <ChatMessage>[];
    service.onMessageReceived = told.add;
    service.sendMessage('mine');
    expect(heard, isEmpty);
    server.send(
      TextMessage()
        ..actor = friend
        ..channelId.add(0)
        ..message = 'hi',
    );
    await until(() => told.isNotEmpty);
    expect(told.single.senderName, 'Friend');
    expect(heard, [Chime.message]);

    heard.clear();
    service.toggleMute();
    await until(() => service.isMuted);
    service.toggleMute();
    expect(heard, [Chime.switchedOff, Chime.switchedOn]);
  });

  test('no sound when they are off', () async {
    await settings.setSounds(false);
    service.toggleMute();
    await move(friend, 1);
    expect(heard, isEmpty);
  });

  test('a notification has the text without its formatting', () {
    expect(ChatAlert.plainText('<p>Hello <b>you</b>\n  there</p>'), 'Hello you there');
    expect(ChatAlert.plainText('<img src="data:x"/>'), 'Sent a picture');
    expect(ChatAlert.plainText('1 &lt; 2 &amp; 3'), '1 < 2 & 3');
    expect(ChatAlert.plainText('a' * 300), hasLength(203));
  });
}
