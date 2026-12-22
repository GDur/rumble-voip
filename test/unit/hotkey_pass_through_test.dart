import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rumble/components/settings/tabs/hotkey_tab.dart';
import 'package:rumble/models/hotkey_action.dart';
import 'package:rumble/services/hotkey_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

class _FakeMumble extends MumbleService {
  _FakeMumble({super.rustEngine, super.deviceLister});

  final calls = <String>[];

  @override
  Future<void> startPushToTalk() async => calls.add('talk');
  @override
  Future<void> stopPushToTalk() async => calls.add('stop');
  @override
  void toggleMute() => calls.add('mute');
}

const _permissions = MethodChannel('com.rumble.app/permissions');
const _package = MethodChannel('dev.leanflutter.plugins/hotkey_manager');

// macOS numbers
const _v = 9;
const _f5 = 96;
const _shift = 1 << 17;
const _control = 1 << 18;

void main() {
  late SettingsService settings;
  late _FakeMumble mumble;
  late List<MethodCall> native;
  late int kept;
  late int renewed;

  setUpAll(setupTestDependencies);

  Map<String, dynamic> hotkey(
    HotkeyAction action,
    PhysicalKeyboardKey key, {
    List<String> modifiers = const [],
    bool suppress = false,
  }) => {
    'action': action.name,
    'label': key.debugName,
    'physical_id': key.usbHidUsage,
    'modifiers': modifiers,
    'suppress': suppress,
  };

  Future<HotkeyService> start(
    WidgetTester tester,
    List<Map<String, dynamic>> hotkeys,
  ) async {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
    await settings.setPttKey(PttKey.none);
    for (final hotkey in hotkeys) {
      await settings.addHotkeyBinding(hotkey);
    }
    mumble = _FakeMumble(
      rustEngine: MockRustAudioEngine(),
      deviceLister: MockDeviceLister(),
    );
    native = [];
    kept = 0;
    renewed = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_permissions, (call) async {
      native.add(call);
      return call.method == 'checkAccessibility' ? true : null;
    });
    messenger.setMockMethodCallHandler(_package, (call) async {
      if (call.method == 'unregisterAll') {
        kept = 0;
        renewed++;
      }
      if (call.method == 'register') kept++;
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_permissions, null);
      messenger.setMockMethodCallHandler(_package, null);
    });
    final service = HotkeyService(mumble, settings);
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    return service;
  }

  List<Object?> watched() =>
      native.lastWhere((call) => call.method == 'watchKeys').arguments as List;

  Future<void> send(WidgetTester tester, String method, Object arguments) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _permissions.name,
        _permissions.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );

  Future<void> press(
    WidgetTester tester,
    int key,
    String event, [
    int flags = 0,
  ]) => send(tester, 'onNativeKey', {
    'event': event,
    'keyCode': key,
    'modifiers': flags,
  });

  // Flutter checks that a test puts this back before it ends
  void testOnMac(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          await body(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  testOnMac('a key is kept from other apps, or only watched', (tester) async {
    final service = await start(tester, [
      hotkey(
        HotkeyAction.toggleMute,
        PhysicalKeyboardKey.f5,
        suppress: true,
      ),
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.keyV),
    ]);
    expect(kept, 1);
    expect(watched(), [_v]);

    await press(tester, _v, 'down');
    await press(tester, _v, 'up');
    expect(mumble.calls, ['talk', 'stop']);
    service.dispose();
    await tester.pumpAndSettle();
  });

  testOnMac('running while you talk does not cut you off', (tester) async {
    final service = await start(tester, [
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.keyV),
    ]);
    await press(tester, _v, 'down');
    await send(tester, 'onModifierFlagsChanged', _shift);
    await send(tester, 'onModifierFlagsChanged', 0);
    expect(mumble.calls, ['talk']);
    // Saving something else at that moment does not either
    await settings.setHideEmptyChannels(true);
    await tester.pumpAndSettle();
    await press(tester, _v, 'up', _shift);
    expect(mumble.calls, ['talk', 'stop']);
    service.dispose();
    await tester.pumpAndSettle();
  });

  testOnMac('only a changed hotkey is registered anew', (tester) async {
    final service = await start(tester, [
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.keyV),
    ]);
    expect(renewed, 1);
    // As when you move to another channel while you talk
    await press(tester, _v, 'down');
    await settings.setLastServerJson('{}');
    await tester.pumpAndSettle();
    expect(renewed, 1);
    expect(mumble.calls, ['talk']);

    // Whoever changes the key itself is not left talking
    await settings.updateHotkeyBinding(
      0,
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.f5, suppress: true),
    );
    await tester.pumpAndSettle();
    expect(renewed, 2);
    expect(kept, 1);
    expect(mumble.calls, ['talk', 'stop']);
    service.dispose();
    await tester.pumpAndSettle();
  });

  testOnMac('a combination ends with its modifier', (tester) async {
    final service = await start(tester, [
      hotkey(
        HotkeyAction.pushToTalk,
        PhysicalKeyboardKey.keyV,
        modifiers: ['control'],
      ),
    ]);
    await press(tester, _v, 'down');
    expect(mumble.calls, isEmpty);
    await press(tester, _v, 'down', _control);
    await send(tester, 'onModifierFlagsChanged', 0);
    expect(mumble.calls, ['talk', 'stop']);
    service.dispose();
    await tester.pumpAndSettle();
  });

  testOnMac('the closest combination wins', (tester) async {
    final service = await start(tester, [
      hotkey(HotkeyAction.toggleMute, PhysicalKeyboardKey.f5),
      hotkey(
        HotkeyAction.pushToTalk,
        PhysicalKeyboardKey.f5,
        modifiers: ['control'],
      ),
    ]);
    expect(watched(), [_f5]);
    await press(tester, _f5, 'down', _control | _shift);
    expect(mumble.calls, ['talk']);
    await press(tester, _f5, 'up');
    await press(tester, _f5, 'down', _shift);
    expect(mumble.calls, ['talk', 'stop', 'mute']);
    service.dispose();
    await tester.pumpAndSettle();
  });

  testWidgets('on Windows a talk key ends when you let go of it', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final service = await start(tester, [
        hotkey(
          HotkeyAction.pushToTalk,
          PhysicalKeyboardKey.f5,
          suppress: true,
        ),
        hotkey(HotkeyAction.toggleMute, PhysicalKeyboardKey.keyM),
      ]);
      var pressed = <String>{};
      service.windowsModifiers = () => pressed;
      const f5 = 0x74, m = 0x4D;
      // The package keeps F5 from others, the hook only listens to both
      expect(kept, 1);
      final keys = native.lastWhere((c) => c.method == 'setPttKeys').arguments;
      expect(keys['keys'], [
        {'vkCode': f5, 'suppress': false},
        {'vkCode': m, 'suppress': false},
      ]);

      Future<void> key(int code, String event) =>
          send(tester, 'onNativeKey', {'event': event, 'vkCode': code});
      await key(f5, 'down');
      await key(f5, 'down');
      pressed = {'shift'};
      await key(f5, 'up');
      expect(mumble.calls, ['talk', 'stop']);

      // Held, so Windows repeats it
      await key(m, 'down');
      await key(m, 'down');
      await key(m, 'up');
      expect(mumble.calls, ['talk', 'stop', 'mute']);
      service.dispose();
      await tester.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testOnMac('the switch hands a key over to other apps', (tester) async {
    final service = await start(tester, [
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.keyV, suppress: true),
      // Never kept from anyone on macOS, so there is nothing to choose
      hotkey(HotkeyAction.pushToTalk, PhysicalKeyboardKey.shiftRight),
    ]);
    expect(kept, 1);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: service,
        child: ShadApp(
          home: StatefulBuilder(
            builder: (context, setState) => HotkeyTab(
              settings: settings,
              onUpdate: setState,
              onShowHotkeyRecorder: (_, _, {action}) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pass-through-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pass-through-0')));
    await tester.pumpAndSettle();
    expect(settings.hotkeyBindings.first['suppress'], isFalse);
    expect(kept, 0);
    expect(watched(), [_v]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
