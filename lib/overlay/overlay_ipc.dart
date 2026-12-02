/// Names of the `IsolateNameServer` ports used to talk between the main app
/// isolate and the floating-PTT overlay engine (Android).
///
/// We deliberately don't use `FlutterOverlayWindow.shareData`: its relay goes
/// through static Java references that the overlay's own engine overwrites, so
/// messages from the overlay never reached the main app.
const String kOverlayToMainPort = 'rumble.overlay.to_main';
const String kMainToOverlayPort = 'rumble.overlay.to_overlay';

/// Overlay window size in dp. Big enough for the enlarged (pressed) button.
const int kOverlayWindowDp = 100;
