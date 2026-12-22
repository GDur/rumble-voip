import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/components/channel_password_dialog.dart';
import 'package:rumble/models/server.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../fake_mumble_server.dart';
import '../test_utils.dart';

void main() {
  const lounge = 1;

  setUpAll(setupTestDependencies);

  group('a locked channel', () {
    late FakeMumbleServer server;
    late MumbleService service;
    final updates = <MumbleServer>[];

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      updates.clear();
      server = await FakeMumbleServer.start();
      server.channelPasswords[lounge] = 'open sesame';
      service = await startedService(MockRustAudioEngine());
      service.onServerUpdated = updates.add;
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

    Future<LockedChannel> locked() async {
      LockedChannel? channel;
      await until(() => (channel ??= service.takeLockedChannel()) != null);
      return channel!;
    }

    test('asks for a password, until it is the right one', () async {
      service.joinChannel(lounge);
      var answer = await locked();
      expect(answer.channel.name, 'Lounge');
      expect(answer.wrongPassword, isFalse);

      service.enterChannel(lounge, 'please');
      answer = await locked();
      expect(answer.wrongPassword, isTrue);
      expect(service.currentServer!.channelPasswords, isEmpty);

      service.enterChannel(lounge, 'open sesame');
      await until(() => service.self?.channelId == lounge);
      expect(service.takeLockedChannel(), isNull);
      expect(updates.last.channelPasswords, {'1': 'open sesame'});
    });

    test('opens by itself the next time', () async {
      service.enterChannel(lounge, 'open sesame');
      await until(() => service.self?.channelId == lounge);
      // As it comes back from disk
      final saved = MumbleServer.fromJson(
        jsonDecode(jsonEncode(service.currentServer!.toJson())),
      );
      await service.disconnect();
      await service.connect(saved);
      service.joinChannel(lounge);
      await until(() => service.self?.channelId == lounge);
      expect(service.takeLockedChannel(), isNull);
    });

    test('does not ask when you did not want to go there', () async {
      server.send(
        PermissionDenied()
          ..type = PermissionDenied_DenyType.Permission
          ..permission = 4
          ..channelId = lounge,
      );
      await until(
        () => service.messages.any((m) => m.content.contains('not allowed')),
      );
      expect(service.takeLockedChannel(), isNull);
    });
  });

  testWidgets('the dialog hands over what you typed', (tester) async {
    String? typed;
    await tester.pumpWidget(
      ShadApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => typed = await showShadDialog<String>(
              context: context,
              builder: (_) => const ChannelPasswordDialog(
                locked: LockedChannel(
                  MumbleChannel(
                    id: lounge,
                    name: 'Lounge',
                    position: 0,
                    isEnterRestricted: true,
                  ),
                  wrongPassword: false,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Lounge is locked'), findsOneWidget);
    await tester.tap(find.text('Enter'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Lounge is locked'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), ' sesame ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter'));
    await tester.pumpAndSettle();
    expect(typed, 'sesame');
  });
}
