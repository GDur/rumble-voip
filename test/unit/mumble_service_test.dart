import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rumble/src/rust/api/client.dart';
import '../test_utils.dart';

void main() {
  setUpAll(() async {
    await setupTestDependencies();
  });

  testWidgets('MumbleService initialization', (WidgetTester tester) async {
    final mockRustEngine = MockRustAudioEngine();
    final mockDeviceLister = MockDeviceLister();
    
    // Mock audio engine methods
    when(() => mockRustEngine.getEventStream()).thenAnswer((_) => const Stream.empty());
    when(() => mockRustEngine.setConfig(config: any(named: 'config'))).thenAnswer((_) async {});
    when(() => mockRustEngine.setInputGain(gain: any(named: 'gain'))).thenAnswer((_) async {});
    when(() => mockRustEngine.setOutputVolume(volume: any(named: 'volume'))).thenAnswer((_) async {});

    // Mock device lister methods
    when(() => mockDeviceLister.listInputDevices()).thenAnswer((_) async => []);
    when(() => mockDeviceLister.listOutputDevices()).thenAnswer((_) async => []);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settingsService = SettingsService(prefs);

    final mumbleService = MumbleService(
      rustEngine: mockRustEngine,
      deviceLister: mockDeviceLister,
    );
    await mumbleService.initialize(
      settingsService,
      1.0,
      1.0,
      null,
      null,
    );
    
    expect(mumbleService.isConnected, isFalse);
    expect(mumbleService.isTalking, isFalse);
  });

  test('MumbleService toggle methods (disconnected)', () async {
    final mockRustEngine = MockRustAudioEngine();
    final mockDeviceLister = MockDeviceLister();
    
    final mumbleService = MumbleService(
      rustEngine: mockRustEngine,
      deviceLister: mockDeviceLister,
    );
    
    // Should not crash and should remain false if not connected
    expect(mumbleService.isMuted, isFalse);
    mumbleService.toggleMute();
    expect(mumbleService.isMuted, isFalse); 

    expect(mumbleService.isDeafened, isFalse);
    mumbleService.toggleDeafen();
    expect(mumbleService.isDeafened, isFalse);
  });

  test('voice problem is reported and processing can be restarted', () async {
    final engine = MockRustAudioEngine();
    final lister = MockDeviceLister();
    final events = StreamController<AudioEvent>();
    when(() => engine.getEventStream()).thenAnswer((_) => events.stream);
    when(() => engine.setConfig(config: any(named: 'config'))).thenAnswer((_) async {});
    when(() => engine.setInputGain(gain: any(named: 'gain'))).thenAnswer((_) async {});
    when(() => engine.setOutputVolume(volume: any(named: 'volume'))).thenAnswer((_) async {});
    when(() => engine.restartVoiceProcessing()).thenAnswer((_) async {});
    when(() => lister.listInputDevices()).thenAnswer((_) async => []);
    when(() => lister.listOutputDevices()).thenAnswer((_) async => []);
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(await SharedPreferences.getInstance());
    final service = MumbleService(rustEngine: engine, deviceLister: lister);
    await service.initialize(settings, 1.0, 1.0, null, null);

    events.add(const AudioEvent.voiceProblem('suppressed', 'aec=true'));
    await Future<void>.delayed(Duration.zero);
    expect(service.voiceProblem, 'suppressed');
    expect(service.voiceDebugText, contains('suppressed aec=true'));

    await service.restartVoiceProcessing();
    expect(service.voiceRestartPending, isTrue);
    verify(() => engine.restartVoiceProcessing()).called(1);

    events.add(const AudioEvent.voiceProblem('recovered', ''));
    await Future<void>.delayed(Duration.zero);
    expect(service.voiceProblem, 'recovered');
    expect(service.voiceRestartPending, isFalse);

    // A microphone opened anew takes back what was wrong with the old one.
    events.add(const AudioEvent.voiceProblem('no_microphone', 'gone'));
    events.add(const AudioEvent.voiceProblem('microphone_opened', ''));
    await Future<void>.delayed(Duration.zero);
    expect(service.voiceProblem, isNull);

    // The cause stays on screen when its follow-up warning arrives.
    events.add(const AudioEvent.voiceProblem('voice_channel', 'UDP failed'));
    events.add(const AudioEvent.voiceProblem('not_sent', 'sent=0'));
    await Future<void>.delayed(Duration.zero);
    expect(service.voiceProblem, 'voice_channel');
    expect(service.voiceDebugText, contains('not_sent sent=0'));
    await events.close();
  });
}
