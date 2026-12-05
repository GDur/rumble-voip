import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/overlay/overlay_ipc.dart';
import 'package:rumble/overlay/overlay_main.dart';

Future<void> _send(WidgetTester tester, Map<String, Object?> state) async {
  IsolateNameServer.lookupPortByName(kMainToOverlayPort)!.send(state);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump(const Duration(milliseconds: 200));
}

Map<String, Object?> _channel({required int users, bool talking = false}) => {
  'connected': true,
  'channel': 'Lobby',
  'otherCount': users + 2,
  'users': [
    for (var i = 1; i <= users; i++)
      {'session': i, 'name': 'User $i', 'talking': talking},
  ],
};

void _window(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 130);
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('button stays visible, channel name sits above it', (
    tester,
  ) async {
    // The window as the system creates it, before it was widened for avatars.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(100, 130);
    addTearDown(tester.view.reset);

    runOverlayApp();
    await tester.pump();

    IsolateNameServer.lookupPortByName(kMainToOverlayPort)!.send({
      'resetWindow': true,
      'connected': true,
      'channel': 'Lobby',
      'otherCount': 3,
      'users': [
        for (var i = 1; i <= 3; i++)
          {'session': i, 'name': 'User $i', 'talking': false},
      ],
    });
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final button = tester.getRect(find.byIcon(Icons.mic_off));
    expect(button.left, greaterThanOrEqualTo(0));
    expect(button.right, lessThanOrEqualTo(100));
    expect(tester.getRect(find.text('Lobby')).bottom, lessThan(button.top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('talking changes no circle and moves nothing', (tester) async {
    // Five others and the "+2" chip: the widest the window gets.
    _window(tester, 340);
    runOverlayApp();
    await tester.pump();

    List<Rect> layout() => [
      for (var i = 1; i <= 5; i++)
        tester.getRect(find.byKey(ValueKey('overlay-avatar-$i'))),
      tester.getRect(find.text('+2')),
      tester.getRect(find.byIcon(Icons.mic_off)),
    ];

    await _send(tester, _channel(users: 5));
    final quiet = layout();
    await _send(tester, _channel(users: 5, talking: true));

    expect(layout(), quiet);
    for (final avatar in quiet.take(5)) {
      expect(avatar.size, const Size(34, 34));
      expect(avatar.left, greaterThanOrEqualTo(0));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the channel name asks to open Rumble', (tester) async {
    final toMain = ReceivePort();
    final actions = <Object?>[];
    IsolateNameServer.removePortNameMapping(kOverlayToMainPort);
    IsolateNameServer.registerPortWithName(toMain.sendPort, kOverlayToMainPort);
    toMain.listen(
      (message) =>
          actions.add((jsonDecode(message as String) as Map)['action']),
    );
    addTearDown(() {
      IsolateNameServer.removePortNameMapping(kOverlayToMainPort);
      toMain.close();
    });

    _window(tester, 220);
    runOverlayApp();
    await tester.pump();
    await _send(tester, _channel(users: 3));
    actions.clear();

    await tester.tap(find.byKey(const ValueKey('overlay-channel')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(actions.where((a) => a == 'open'), hasLength(1));
    // Opening is all it does: no talking
    expect(actions, isNot(contains('start')));
  });
}
