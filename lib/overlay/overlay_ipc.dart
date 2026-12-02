/// Names of the `IsolateNameServer` ports used to talk between the main app
/// isolate and the floating-PTT overlay engine (Android).
///
/// We deliberately don't use `FlutterOverlayWindow.shareData`: its relay goes
/// through static Java references that the overlay's own engine overwrites, so
/// messages from the overlay never reached the main app.
const String kOverlayToMainPort = 'rumble.overlay.to_main';
const String kMainToOverlayPort = 'rumble.overlay.to_overlay';

/// Overlay window size in dp. The height is fixed (button row + channel label);
/// the width grows with the number of user avatars shown next to the button.
const int kOverlayWindowDp = 100;
const int kOverlayHeightDp = 130;

/// How many other users are shown as avatars (the rest becomes a "+N" chip).
const int kOverlayMaxUsers = 5;
