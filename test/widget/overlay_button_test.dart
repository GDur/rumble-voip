import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/overlay/overlay_ipc.dart';
import 'package:rumble/overlay/overlay_main.dart';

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
}
