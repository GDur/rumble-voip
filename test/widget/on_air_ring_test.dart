import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/components/on_air_ring.dart';

void main() {
  Future<void> show(
    WidgetTester tester, {
    required bool active,
    bool still = false,
  }) => tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: OnAirRing(active: active, color: Colors.green),
        ),
      ),
    ),
  );

  testWidgets('the waves run only while your voice goes out', (tester) async {
    await show(tester, active: false);
    expect(tester.binding.transientCallbackCount, 0);

    await show(tester, active: true);
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    // A wave after wave: it never runs out
    await tester.pump(const Duration(seconds: 5));
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    await show(tester, active: false);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('no waves for someone who switched animations off', (
    tester,
  ) async {
    await show(tester, active: true, still: true);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
