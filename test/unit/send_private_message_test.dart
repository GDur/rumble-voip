import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/chat_view.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  const friend = FakeMumbleServer.friendSession;
  late FakeMumbleServer server;
  late SettingsService settings;
  late MumbleService service;

  setUpAll(setupTestDependencies);

  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    server = await FakeMumbleServer.start();
    service = await startedService(MockRustAudioEngine(), settings: settings);
    await service.connect(
      MumbleServer(
        id: 'a',
        name: 'My Server',
        host: '127.0.0.1',
        port: server.port,
        username: 'Me',
      ),
    );
  }

  Future<void> stop() async {
    await service.disconnect();
    service.dispose();
    await server.stop();
  }

  MumbleUser theFriend() =>
      service.users.firstWhere((user) => user.session == friend);

  Future<void> friendLeaves() async {
    server.send(UserRemove()..session = friend);
    await until(() => service.users.every((user) => user.session != friend));
  }

  group('sending', () {
    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await start();
    });
    tearDown(stop);

    test('goes to one person, and to the channel again after that', () async {
      service.writeTo(theFriend());
      expect(service.sendMessage('just you'), isTrue);
      service.writeTo(null);
      expect(service.sendMessage('all of you'), isTrue);

      await until(() => server.all<TextMessage>().length == 2);
      final [private, public] = server.all<TextMessage>().toList();
      expect(private.message, contains('just you'));
      expect(private.session, [friend]);
      expect(private.channelId, isEmpty);
      expect(public.session, isEmpty);
      expect(public.channelId, [0]);
      final mine = service.messages.where((m) => m.isSelf).toList();
      expect(mine.map((m) => m.recipientName), ['Friend', null]);
      expect(mine.map((m) => m.isPrivate), [true, false]);
    });

    test('never falls back to the channel when the person leaves', () async {
      service.writeTo(theFriend());
      await friendLeaves();
      expect(service.privateChat?.name, 'Friend');
      expect(service.sendMessage('secret'), isFalse);

      // The next one gets the same number
      server.send(
        UserState()
          ..session = friend
          ..channelId = 0
          ..name = 'Stranger',
      );
      await until(() => service.users.any((user) => user.name == 'Stranger'));
      expect(service.sendMessage('secret'), isFalse);

      service.writeTo(null);
      service.sendMessage('hello');
      await until(() => server.all<TextMessage>().isNotEmpty);
      expect(server.all<TextMessage>().single.message, contains('hello'));
    });

    test('finds a registered person again under a new number', () async {
      server.send(
        UserState()
          ..session = friend
          ..userId = 5,
      );
      await until(() => theFriend().userId == 5);
      service.writeTo(theFriend());
      await friendLeaves();
      server.send(
        UserState()
          ..session = 20
          ..userId = 5
          ..channelId = 0
          ..name = 'Friend',
      );
      await until(() => service.privateChatPartner?.session == 20);
      service.sendMessage('welcome back');
      await until(() => server.all<TextMessage>().isNotEmpty);
      expect(server.all<TextMessage>().single.session, [20]);
    });
  });

  testWidgets('answers a private message from the chat', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(start);
    await tester.pumpWidget(
      ShadApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: service),
          ],
          child: const Scaffold(body: ChatView()),
        ),
      ),
    );
    await tester.runAsync(() async {
      server.send(
        TextMessage()
          ..actor = friend
          ..session.add(FakeMumbleServer.mySession)
          ..message = 'psst',
      );
      await until(() => service.messages.any((m) => m.isPrivate));
    });
    await tester.pumpAndSettle();
    expect(find.text('Back to channel'), findsNothing);

    await tester.tap(find.text('Reply'));
    await tester.pumpAndSettle();
    expect(find.text('Only Friend can read this'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).first, 'yes?');
    await tester.tap(find.byIcon(LucideIcons.send));
    await tester.pumpAndSettle();
    expect(find.text('Private message to Friend'), findsOneWidget);

    await tester.runAsync(friendLeaves);
    await tester.enterText(find.byType(EditableText).first, 'still there?');
    await tester.tap(find.byIcon(LucideIcons.send));
    await tester.pumpAndSettle();
    expect(find.text('Friend is not here any more'), findsOneWidget);
    // Not lost, and not sent
    expect(find.text('still there?'), findsOneWidget);
    expect(service.messages.where((m) => m.isSelf), hasLength(1));

    await tester.tap(find.text('Back to channel'));
    await tester.pumpAndSettle();
    expect(service.privateChat, isNull);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(stop);
  });
}
