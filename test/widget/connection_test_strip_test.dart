import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/components/connection_test_strip.dart';
import 'package:rumble/services/connection_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

void main() {
  var started = 0;
  var stopped = 0;
  var reconnected = 0;
  var silent = false;
  late ConnectionTest connectionTest;

  setUp(() {
    started = stopped = reconnected = 0;
    silent = false;
    connectionTest = ConnectionTest(
      startEngine: () => started++,
      stopEngine: () => stopped++,
      micIsSilent: () => silent,
    );
  });

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    ShadApp(
      home: Scaffold(
        body: ConnectionTestStrip(
          test: connectionTest,
          onReconnect: () => reconnected++,
        ),
      ),
    ),
  );

  void expectShown(ConnectionTestState state) {
    expect(connectionTest.state, state);
    expect(find.text(ConnectionTestStrip.message(state)), findsOneWidget);
  }

  Future<void> wait(WidgetTester tester, Duration time) async {
    await tester.pump(time);
    await tester.pump();
  }

  testWidgets('your voice coming back passes, then the strip leaves', (
    tester,
  ) async {
    await show(tester);
    connectionTest.start();
    await tester.pump();
    expect(started, 1);
    expectShown(ConnectionTestState.recording);

    await wait(tester, ConnectionTest.recordTime);
    expectShown(ConnectionTestState.listening);
    connectionTest.ownVoiceHeard();

    await wait(tester, ConnectionTest.listenTime);
    expectShown(ConnectionTestState.passed);

    await wait(tester, ConnectionTest.passedShownFor);
    await tester.pumpAndSettle();
    expect(connectionTest.state, isNull);
    expect(find.byKey(const ValueKey('connection-test')), findsNothing);
    expect(stopped, 0);
  });

  testWidgets('nothing coming back offers to reconnect', (tester) async {
    await show(tester);
    connectionTest.start();
    // Left over from before: nothing of this test can be on its way yet
    connectionTest.ownVoiceHeard();
    await wait(tester, ConnectionTest.recordTime);
    await wait(tester, ConnectionTest.listenTime);
    await tester.pumpAndSettle();
    expectShown(ConnectionTestState.noAnswer);

    await tester.tap(find.text('Reconnect'));
    await tester.pumpAndSettle();
    expect(reconnected, 1);
    expect(connectionTest.state, isNull);
  });

  testWidgets('a silent microphone is told apart from a dead connection', (
    tester,
  ) async {
    await show(tester);
    silent = true;
    connectionTest.start();
    await wait(tester, ConnectionTest.recordTime);
    connectionTest.ownVoiceHeard();
    await wait(tester, ConnectionTest.listenTime);
    expectShown(ConnectionTestState.silentMic);
  });

  testWidgets('closing calls off a running test', (tester) async {
    await show(tester);
    connectionTest.start();
    // Not until it settles: the progress bar runs as long as the test does.
    // The first frame starts the strip growing, the second finds it grown.
    await tester.pump();
    await wait(tester, const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('connection-test-close')));
    await tester.pumpAndSettle();
    expect(stopped, 1);
    // No verdict arrives afterwards
    await wait(tester, ConnectionTest.recordTime + ConnectionTest.listenTime);
    expect(connectionTest.state, isNull);
  });

  testWidgets('says why it cannot run instead of running', (tester) async {
    await show(tester);
    connectionTest.start(ConnectionTestState.muted);
    await tester.pumpAndSettle();
    expectShown(ConnectionTestState.muted);
    expect(started, 0);
  });
}
