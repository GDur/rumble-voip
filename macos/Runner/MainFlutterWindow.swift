import AVFoundation
import Cocoa
import FlutterMacOS
import UserNotifications
import window_manager

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    
    // Hide the window initially to prevent the "jump" and facilitate a smooth fade-in.
    self.setIsVisible(false)
    
    var watchedKeys = Set<UInt16>()
    let channel = FlutterMethodChannel(name: "com.rumble.app/permissions", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { (call, result) in
      if call.method == "checkAccessibility" {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        let isTrusted = AXIsProcessTrustedWithOptions(options)
        print("native: checkAccessibility returning \(isTrusted)")
        result(isTrusted)
      } else if call.method == "openAccessibility" {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
        result(nil)
      } else if call.method == "getAppPath" {
        result(Bundle.main.bundlePath)
      } else if call.method == "watchKeys" {
        watchedKeys = Set((call.arguments as? [Int] ?? []).map { UInt16(truncatingIfNeeded: $0) })
        result(nil)
      } else if call.method == "requestMicrophone" {
        // Asks only the first time; later it answers with what was chosen
        AVCaptureDevice.requestAccess(for: .audio) { granted in
          DispatchQueue.main.async { result(granted) }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // The newest chat message, while another app is in front
    let notifications = FlutterMethodChannel(name: "com.rumble.app/notifications", binaryMessenger: flutterViewController.engine.binaryMessenger)
    notifications.setMethodCallHandler { (call, result) in
      let center = UNUserNotificationCenter.current()
      if call.method == "show", let message = call.arguments as? [String: String] {
        // The Dock icon jumps once, also for those who allow no notifications
        NSApp.requestUserAttention(.informationalRequest)
        // Asks only the first time
        center.requestAuthorization(options: [.alert]) { granted, _ in
          guard granted else { return }
          let content = UNMutableNotificationContent()
          content.title = message["title"] ?? ""
          content.body = message["body"] ?? ""
          center.add(UNNotificationRequest(identifier: "chat", content: content, trigger: nil))
        }
        result(nil)
      } else if call.method == "clear" {
        center.removeDeliveredNotifications(withIdentifiers: ["chat"])
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // Monitor modifier keys (Shift, Ctrl, Alt, Cmd) globally for PTT.
    // Carbon HotKeys don't support standalone modifiers, so we use NSEvent monitors.
    NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
        channel.invokeMethod("onModifierFlagsChanged", arguments: event.modifierFlags.rawValue)
    }
    
    // Also monitor locally for when the app is focused.
    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
        channel.invokeMethod("onModifierFlagsChanged", arguments: event.modifierFlags.rawValue)
        return event
    }

    // Hotkeys that other apps get as well. Carbon HotKeys keep a key for
    // themselves, so here we only look on. No other key goes any further.
    let reportKey = { (event: NSEvent) in
        guard watchedKeys.contains(event.keyCode), !event.isARepeat else { return }
        channel.invokeMethod("onNativeKey", arguments: [
            "event": event.type == .keyDown ? "down" : "up",
            "keyCode": Int(event.keyCode),
            "modifiers": Int(event.modifierFlags.rawValue),
        ])
    }
    NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp], handler: reportKey)
    NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
        reportKey(event)
        return event
    }

    super.awakeFromNib()
  }
}
