import 'package:dumble/dumble.dart' as dumble;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/chat_view.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

class _Message extends Mock implements dumble.IncomingTextMessage {
  @override
  String toString({bool tabIndent = true}) => 'Message';
}

class _User extends Mock implements dumble.User {
  @override
  String toString({bool tabIndent = true}) => 'User';
}

class _Channel extends Mock implements dumble.Channel {
  @override
  String toString({bool tabIndent = true}) => 'Channel';
}

dumble.IncomingTextMessage _message(
  String text, {
  bool toMe = false,
  bool toChannel = false,
  bool toTree = false,
}) {
  final sender = _User();
  when(() => sender.session).thenReturn(2);
  when(() => sender.name).thenReturn('Sam');

  final message = _Message();
  when(() => message.actor).thenReturn(sender);
  when(() => message.message).thenReturn(text);
  when(() => message.clients).thenReturn([if (toMe) _User()]);
  when(() => message.channels).thenReturn([if (toChannel) _Channel()]);
  when(() => message.trees).thenReturn([if (toTree) _Channel()]);
  return message;
}

void main() {
  setUpAll(setupTestDependencies);

  MumbleService service() => MumbleService(
    rustEngine: MockRustAudioEngine(),
    deviceLister: MockDeviceLister(),
  );

  test('only a message addressed to people alone is private', () {
    final mumble = service()
      ..onTextMessage(_message('to me', toMe: true))
      ..onTextMessage(_message('to the channel', toChannel: true))
      ..onTextMessage(_message('to the tree', toTree: true))
      ..onTextMessage(_message('to both', toMe: true, toChannel: true))
      ..onTextMessage(_message('to nobody in particular'));

    expect(mumble.messages.map((m) => m.isPrivate), [
      true,
      false,
      false,
      false,
      false,
    ]);
  });

  testWidgets('the chat labels a private message', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final mumble = service()
      ..onTextMessage(_message('hello all', toChannel: true))
      ..onTextMessage(_message('just you', toMe: true));

    await tester.pumpWidget(
      ShadApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: mumble),
          ],
          child: const Scaffold(body: ChatView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Private message'), findsOneWidget);
  });
}
