import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/channel_tree.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../test_utils.dart';

void main() {
  setUpAll(() async {
    await setupTestDependencies();
  });

  group('ChannelTree', () {
    late MockRustAudioEngine mockRustEngine;
    late MockDeviceLister mockDeviceLister;
    late SettingsService settingsService;
    late MumbleService mumbleService;

    setUp(() async {
      mockRustEngine = MockRustAudioEngine();
      mockDeviceLister = MockDeviceLister();
      
      when(() => mockRustEngine.getEventStream()).thenAnswer((_) => const Stream.empty());
      when(() => mockRustEngine.setConfig(config: any(named: 'config'))).thenAnswer((_) async {});
      
      when(() => mockDeviceLister.listInputDevices()).thenAnswer((_) async => []);
      when(() => mockDeviceLister.listOutputDevices()).thenAnswer((_) async => []);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settingsService = SettingsService(prefs);
      mumbleService = MumbleService(
        rustEngine: mockRustEngine,
        deviceLister: mockDeviceLister,
      );
    });

    testWidgets('renders channels and users correctly', (WidgetTester tester) async {
      const rootChannel = MumbleChannel(
        id: 0,
        name: 'Root Channel',
        parentId: null,
        position: 0,
        isEnterRestricted: false,
      );
      const subChannel = MumbleChannel(
        id: 1,
        name: 'Sub Channel',
        parentId: 0,
        position: 1,
        isEnterRestricted: false,
      );
      const user = MumbleUser(
        session: 100,
        name: 'Test User',
        channelId: 0,
        isTalking: false,
        isMuted: false,
        isDeafened: false,
        isSuppressed: false,
        isRegistered: false,
      );

      await tester.pumpWidget(
        ShadApp(
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: settingsService),
              ChangeNotifierProvider.value(value: mumbleService),
            ],
            child: Scaffold(
              body: ChannelTree(
                channels: const [rootChannel, subChannel],
                users: const [user],
                talkingUsers: const {},
                self: user,
                hasMicPermission: true,
                onChannelTap: (_) {},
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Root Channel'), findsOneWidget);
      expect(find.text('Sub Channel'), findsOneWidget);
      expect(find.text('Test User'), findsOneWidget);
      expect(find.text('(You)'), findsOneWidget);
    });

    testWidgets('hides empty channels when setting is enabled', (WidgetTester tester) async {
      const rootChannel = MumbleChannel(
        id: 0,
        name: 'Root Channel',
        parentId: null,
        position: 0,
        isEnterRestricted: false,
      );
      const emptyChannel = MumbleChannel(
        id: 1,
        name: 'Empty Channel',
        parentId: 0,
        position: 1,
        isEnterRestricted: false,
      );
      const user = MumbleUser(
        session: 100,
        name: 'Test User',
        channelId: 0,
        isTalking: false,
        isMuted: false,
        isDeafened: false,
        isSuppressed: false,
        isRegistered: false,
      );

      settingsService.setHideEmptyChannels(true);

      await tester.pumpWidget(
        ShadApp(
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: settingsService),
              ChangeNotifierProvider.value(value: mumbleService),
            ],
            child: Scaffold(
              body: ChannelTree(
                channels: const [rootChannel, emptyChannel],
                users: const [user],
                talkingUsers: const {},
                self: user,
                hasMicPermission: true,
                onChannelTap: (_) {},
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Root Channel'), findsOneWidget);
      expect(find.text('Empty Channel'), findsNothing);
    });

    const lobby = MumbleChannel(
      id: 0,
      name: 'Lobby',
      parentId: null,
      position: 0,
      isEnterRestricted: false,
    );
    const games = MumbleChannel(
      id: 1,
      name: 'Games',
      parentId: 0,
      position: 1,
      isEnterRestricted: false,
    );
    const me = MumbleUser(
      session: 100,
      name: 'Me',
      channelId: 0,
      isTalking: false,
      isMuted: false,
      isDeafened: false,
      isSuppressed: false,
      isRegistered: false,
    );

    Future<void> pumpTree(
      WidgetTester tester,
      List<int> joined, {
      required Size size,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ShadApp(
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: settingsService),
              ChangeNotifierProvider.value(value: mumbleService),
            ],
            child: Scaffold(
              body: ChannelTree(
                channels: const [lobby, games],
                users: const [me],
                talkingUsers: const {},
                self: me,
                hasMicPermission: true,
                onChannelTap: (c) => joined.add(c.id),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final joinGames = find.byKey(const ValueKey('join-1'));

    testWidgets('on a phone one tap selects and shows Join', (tester) async {
      final joined = <int>[];
      await pumpTree(tester, joined, size: const Size(360, 640));
      expect(joinGames, findsNothing);

      final before = tester.getTopLeft(find.text('Games'));
      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(joinGames, findsOneWidget);
      expect(joined, isEmpty);
      // Nothing moves under the finger
      expect(tester.getTopLeft(find.text('Games')), before);

      await tester.tap(joinGames);
      await tester.pumpAndSettle();
      expect(joined, [1]);

      // Just above the visible button still counts
      final button = tester.getRect(joinGames);
      await tester.tapAt(button.topCenter - const Offset(0, 4));
      await tester.pumpAndSettle();
      expect(joined, [1, 1]);

      // No Join for the channel I am already in
      await tester.tap(find.text('Lobby'));
      await tester.pumpAndSettle();
      expect(joinGames, findsNothing);
      expect(find.text('Join'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone scrolling selects nothing', (tester) async {
      await pumpTree(tester, [], size: const Size(360, 640));
      await tester.drag(find.text('Games'), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(joinGames, findsNothing);
    });

    testWidgets('a wide phone in landscape has Join too', (tester) async {
      await pumpTree(tester, [], size: const Size(800, 360));
      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(joinGames, findsOneWidget);
    });

    testWidgets('a wide desktop window still joins by double-click', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final joined = <int>[];
      await pumpTree(tester, joined, size: const Size(1200, 800));

      await tester.tap(find.text('Games'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Games'));
      await tester.pumpAndSettle();
      expect(joined, [1]);
      expect(joinGames, findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
