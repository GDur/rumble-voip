# Changelog

## [0.27.0] - 2026-12-22
- Reconnects by itself and says why the connection broke; voice also works where a network blocks UDP; you hear the others again after lost packets; asks when a server shows another certificate; volume and mute per person, only for you and remembered; private messages; passwords for locked channels; sounds, and notifications for chat messages (not on iOS yet); choose per hotkey whether other apps get the key too (macOS and Windows); push-to-talk no longer gets stuck or cut off with some hotkeys; switch audio devices without reconnecting; test whether others can hear you; new license: FSL-1.1-MIT, every version becomes MIT after two years

## [0.26.0] - 2026-12-15
- Switch the transmission mode on the main screen (push to talk, voice activation, always send); push to mute; a clear ON AIR look with a warning when the microphone sends only silence; text size setting; keep a channel visible while empty ones hide; settings under clearer headings; echo cancellation starts on

## [0.25.1] - 2026-12-05
- Android floating button: the circles keep one size; swiping Rumble away also removes the button; tap the channel name to open Rumble

## [0.25.0] - 2026-12-05
- Echo cancellation: an (i) that explains it, a switch in the microphone settings and a readout (hold the AEC button); easier settings on phones; join button on phones and narrow windows; change your username; only one login runs at a time

## [0.24.2] - 2026-12-03
- Join a server without a microphone; clearer audio device list on Android; Android releases are now signed with a fixed key (Android: export your certificates, then reinstall once)

## [0.24.1] - 2026-12-03
- fix: voice neither sent nor heard on some connections (IPv4/IPv6, large packets); warn with the reason when the voice connection fails; detect silent voice and offer a restart; keep the floating push-to-talk button visible with the channel name above it

## [0.24.0] - 2026-12-02
- feat(android): floating push-to-talk button over other apps, with channel members and talk indicator; fix Android release build

## [0.23.10] - 2026-08-20
- fix: use flutter compileSdkVersion to resolve AAR metadata mismatch

## [0.23.9] - 2026-08-20
- fix: target 64-bit platforms for android release build

## [0.23.8] - 2026-08-19
- fix: android NDK 27.1.12297006 and workflow setup

## [0.23.7] - 2026-08-19
- ci: test android apk build exclusively

## [0.23.5] - 2026-08-19
- fix: upgrade lucide_icons_flutter for Flutter 3.47 IconData compatibility

## [0.23.4] - 2026-08-19
- fix: windows cmake compatibility for pdfx

## [0.23.3] - 2026-08-19
- ci: add macos and ios build workflows

## [0.23.2] - 2026-08-19
- android apk release test

## [0.23.1] - 2026-04-06
- docs: Explain multi-server identity benefit in certificate tab.

## [0.23.0] - 2026-04-06
- feature: Implement shared automatic versioning system via githooks.

## [0.22.0] - 2026-04-05
- windows auto update test via sparkle, fix openssl

## [0.21.0] - 2026-04-05
- windows auto update test via sparkle

## [0.20.3] - 2026-04-05
- windows hotkey fix test with more graceful error detection etc

## [0.20.2] - 2026-04-05
- release: 0.20.2

## [0.20.1] - 2026-04-05
- release: 0.20.1

## [0.19.1] - 2026-04-04
- refactor: consolidate isSlim layout logic into shared constant

## [0.19.0] - 2026-04-04
- feat: implement animated avatar zoom on hover in channel tree

- Add ZoomableAvatar widget with Overlay zoom transition
- Show avatar 3x bigger when hovered with easing effect
- Sync status color border with zoomed version

## [0.18.0] - 2026-04-04
- feat: per-server certificate management and user registration flow

- Added certificateId to MumbleServer model
- Added certificate selection to server dialog
- Updated connection logic to prioritize server-specific certificates
- Implemented golden shield indicator for registered users in ChannelTree
- Added 'Register to Server' action with confirmation in context menu
- Extended Rust API with registration status fields and regenerated bridge

## [0.17.0] - 2026-04-04
- feat: per-server certificate management and user registration flow

- Added certificateId to MumbleServer model
- Added certificate selection to server dialog
- Updated connection logic to prioritize server-specific certificates
- Implemented golden shield indicator for registered users in ChannelTree
- Added 'Register to Server' action with confirmation in context menu
- Extended Rust API with registration status fields and regenerated bridge

## [0.16.0] - 2026-04-04
- feat: add 'set/change avatar' to user context menu

## [0.15.1] - 2026-04-03
- fix: test

## [0.15.0] - 2026-04-03
- feat: integrate acoustic echo cancellation into audio pipeline

- Implement WebRTC's AEC3 via sonora library in the Rust audio engine.
- Synchronize playback reference frames with the capture pipeline.
- Expose AEC toggle control in mumble_service and main UI.
- Update Flutter-Rust Bridge generated bindings.

## [0.14.1] - 2026-04-01
- fix: resolve case-sensitive Justfile vs justfile collision in index

## [0.14.0] - 2026-04-01
- feature: easier build commands

## [0.13.3] - 2026-04-01
- fix: resolve markNeedsBuild build-phase error and ensure certs are loaded before autoconnect

## [0.13.2] - 2026-03-31
- docs: add screenshots to README and emphasize open source and free model

## [0.13.1] - 2026-03-31
- fix: certificate p12 import fallback using openssl by disabling debug sandbox and adding error toasts

## [0.13.0] - 2026-03-31
- feat: add markdown chat support, update build docs, and app icons

## [0.12.0] - 2026-03-31
- feat: add 3-second countdown dialog before auto-connecting to last server

## [0.11.0] - 2026-03-28
- feat: implement automated audio integrity testing with Rust debug hooks and frequency analysis

## [0.10.2] - 2026-03-28
- refactor: decouple MumbleService from native audio for testing and expand test suite

- Introduced DeviceLister abstraction to enable audio device mocking.
- Refactored MumbleService for dependency injection of RustAudioEngine and DeviceLister.
- Added SettingsService unit tests for persistence and defaults.
- Added ChannelTree widget tests for hierarchical rendering and filtering.
- Fixed settings_navigation_test.dart and server_management_test.dart stability issues.
- Removed obsolete test/widget_test.dart boilerplate.

## [0.10.1] - 2026-03-28
- fix: configure iOS AVAudioSession for microphone access and improve connection error reporting

## [0.10.0] - 2026-03-28
- feat: standardize tooltips and restructure settings dialog with persistent footer

## [0.9.0] - 2026-03-28
- feat: expand hotkey support with multi-key combinations and native Windows/macOS enhancements

## [0.8.0] - 2026-03-28
- feat: implement chat unread notifications badge

## [0.7.0] - 2026-03-28
- feat: split audio settings into dedicated Input and Output tabs in the settings dialog.

## [0.6.0] - 2026-03-28
- feat: implement immediate channel/user selection using PointerDown and unify hover effects. Refined channel tree layout.

## [0.5.0] - 2026-03-28
- feat: remove bold user labels during voice activity and fix PTT only working once by guarding audio initialization. Request mic permissions at app startup.

## [0.4.1] - 2026-03-28
- fix: reverted permissions because of ptt regression

## [0.4.0] - 2026-03-28
- feat: request microphone permissions immediately at app startup

## [0.3.0] - 2026-03-28
- feat: implement automated versioning system

