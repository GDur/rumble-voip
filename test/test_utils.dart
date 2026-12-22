import 'package:mocktail/mocktail.dart';
export 'package:mocktail/mocktail.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'package:rumble/src/rust/mumble/config.dart';
import 'package:rumble/src/rust/mumble/hardware/audio.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockRustAudioEngine extends Mock implements RustAudioEngine {}
class MockDeviceLister extends Mock implements DeviceLister {}

Future<void> setupTestDependencies() async {
  // Initialize DotEnv with mock values
  dotenv.loadFromString(envString: 'BRANCH_NAME=TestBranch\nDEBUG_SERVERS=');

  // Register fallback values for mocktail
  registerFallbackValue(const MumbleConfig(
    outgoingAudioBitrate: 0,
    outgoingAudioMsPerPacket: 0,
    incomingJitterBufferMs: 0,
    playbackHwBufferSize: AudioBufferSize.default_(),
    captureHwBufferSize: AudioBufferSize.default_(),
    echoCancellation: false,
    transmissionMode: TransmissionMode.pushToTalk,
      voiceMinLevelDb: -60,
  ));
}

/// A service with real logins and an audio engine that does nothing
Future<MumbleService> startedService(
  MockRustAudioEngine engine, {
  SettingsService? settings,
  Stream<AudioEvent> events = const Stream.empty(),
}) async {
  final devices = MockDeviceLister();
  when(() => engine.getEventStream()).thenAnswer((_) => events);
  when(
    () => engine.setConfig(config: any(named: 'config')),
  ).thenAnswer((_) async {});
  when(
    () => engine.setInputGain(gain: any(named: 'gain')),
  ).thenAnswer((_) async {});
  when(
    () => engine.setOutputVolume(volume: any(named: 'volume')),
  ).thenAnswer((_) async {});
  when(
    () => engine.setMicMuted(muted: any(named: 'muted')),
  ).thenAnswer((_) async {});
  when(
    () => engine.initializeAudio(
      host: any(named: 'host'),
      port: any(named: 'port'),
      key: any(named: 'key'),
      encryptNonce: any(named: 'encryptNonce'),
      decryptNonce: any(named: 'decryptNonce'),
    ),
  ).thenAnswer((_) async {});
  when(() => engine.disconnect()).thenAnswer((_) async {});
  when(
    () => engine.setUserVolume(
      sessionId: any(named: 'sessionId'),
      volume: any(named: 'volume'),
    ),
  ).thenAnswer((_) async {});
  when(() => devices.listInputDevices()).thenAnswer((_) async => []);
  when(() => devices.listOutputDevices()).thenAnswer((_) async => []);

  final service = MumbleService(rustEngine: engine, deviceLister: devices);
  if (settings == null) {
    SharedPreferences.setMockInitialValues({});
    settings = SettingsService(await SharedPreferences.getInstance());
  }
  await service.initialize(settings, 1.0, 1.0, null, null);
  return service;
}
