import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/components/settings/tabs/audio_output_tab.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/src/rust/mumble/hardware/audio.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_utils.dart';

const _speakers = AudioDevice(id: 'speakers', name: 'Laptop Speakers');
const _box = AudioDevice(id: 'box', name: 'Bluetooth Box');

void main() {
  setUpAll(setupTestDependencies);

  testWidgets('A device plugged in while the list is open shows up', (
    tester,
  ) async {
    var outputs = [_speakers];
    var asked = 0;
    final devices = MockDeviceLister();
    when(() => devices.listInputDevices()).thenAnswer((_) async => []);
    when(() => devices.listOutputDevices()).thenAnswer((_) async {
      asked++;
      return List.of(outputs);
    });
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final service = MumbleService(
      rustEngine: MockRustAudioEngine(),
      deviceLister: devices,
    );

    service.watchAudioDevices();
    await tester.pumpWidget(
      ShadApp(
        home: Scaffold(
          body: AudioOutputTab(
            settings: settings,
            mumbleService: service,
            onUpdate: (fn) => fn(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default Output'));
    await tester.pumpAndSettle();
    expect(find.text('Laptop Speakers'), findsOneWidget);
    expect(find.text('Bluetooth Box'), findsNothing);

    var changes = 0;
    service.addListener(() => changes++);
    await tester.pump(MumbleService.deviceRefreshInterval);
    await tester.pump();
    expect(changes, 0, reason: 'an unchanged list must not rebuild the app');

    outputs = [_speakers, _box];
    await tester.pump(MumbleService.deviceRefreshInterval);
    await tester.pumpAndSettle();
    expect(find.text('Bluetooth Box'), findsOneWidget);

    service.unwatchAudioDevices();
    final before = asked;
    await tester.pump(MumbleService.deviceRefreshInterval * 3);
    expect(asked, before, reason: 'nobody looks, so nobody asks');
  });
}
