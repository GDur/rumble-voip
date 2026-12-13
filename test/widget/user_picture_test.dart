import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/channel_tree.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/utils/initials.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

final _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

MumbleUser _user(int session, String name, {bool withPicture = false}) =>
    MumbleUser(
      session: session,
      name: name,
      channelId: 0,
      isTalking: false,
      isMuted: false,
      isDeafened: false,
      isSuppressed: false,
      isRegistered: false,
      avatar: withPicture ? _picture : null,
    );

void main() {
  setUpAll(setupTestDependencies);

  test('initials come from two words, else two letters', () {
    expect(initialsOf('Jane Doe'), 'JD');
    expect(initialsOf('jane_doe'), 'JD');
    expect(initialsOf('[BOT] Music'), 'BM');
    expect(initialsOf('jane'), 'JA');
    expect(initialsOf('J'), 'J');
    expect(initialsOf('émile'), 'ÉM');
    expect(initialsOf('🎧'), '🎧');
    expect(initialsOf('  '), '?');
  });

  testWidgets('a user without a picture gets initials of the same size', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final mumble = MumbleService(
      rustEngine: MockRustAudioEngine(),
      deviceLister: MockDeviceLister(),
    );
    final me = _user(1, 'Jane Doe');

    await tester.pumpWidget(
      ShadApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: mumble),
          ],
          child: Scaffold(
            body: ChannelTree(
              channels: const [
                MumbleChannel(
                  id: 0,
                  name: 'Root',
                  parentId: null,
                  position: 0,
                  isEnterRestricted: false,
                ),
              ],
              users: [me, _user(2, 'Sam', withPicture: true)],
              talkingUsers: const {},
              self: me,
              hasMicPermission: true,
              onChannelTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final initials = find.byKey(const ValueKey('initials-1'));
    expect(find.descendant(of: initials, matching: find.text('JD')), findsOne);
    expect(find.byKey(const ValueKey('initials-2')), findsNothing);
    expect(
      tester.getSize(initials),
      tester.getSize(find.byType(ZoomableAvatar)),
    );
  });
}
