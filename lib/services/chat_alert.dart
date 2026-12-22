import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:html/parser.dart' show parseFragment;
import 'package:rumble/models/chat_message.dart';
import 'package:rumble/services/background_service.dart';
import 'package:window_manager/window_manager.dart';

/// Tells you about a chat message while you look at something else.
class ChatAlert {
  static const _platform = MethodChannel('com.rumble.app/notifications');
  static bool _shown = false;

  static Future<void> show(ChatMessage message) async {
    _shown = true;
    final title = message.isPrivate
        ? '${message.senderName} (private)'
        : message.senderName;
    try {
      if (Platform.isAndroid) {
        // Android shows one notification for all of Rumble. It is also there
        // while the phone is locked, so it says who wrote, but not what.
        if (!await FlutterForegroundTask.isRunningService) return;
        await FlutterForegroundTask.updateService(
          notificationTitle: 'New message',
          notificationText: 'From $title',
        );
      } else if (Platform.isMacOS) {
        await _platform.invokeMethod('show', {
          'title': title,
          'body': plainText(message.content),
        });
      } else if (Platform.isLinux) {
        // Comes with practically every desktop
        await Process.run('notify-send', [
          '--app-name=Rumble',
          '--',
          title,
          const HtmlEscape(
            HtmlEscapeMode.element,
          ).convert(plainText(message.content)),
        ]).timeout(const Duration(seconds: 5));
      } else if (Platform.isWindows) {
        _flashTaskbar(await windowManager.getId());
      }
    } catch (e) {
      // The message is in the chat all the same
      developer.log('Could not show a notification', error: e);
    }
  }

  /// You are back. [serverName] is null while not connected.
  static Future<void> clear(String? serverName) async {
    if (!_shown) return;
    _shown = false;
    try {
      if (Platform.isAndroid && serverName != null) {
        await BackgroundService.start(serverName: serverName);
      } else if (Platform.isMacOS) {
        await _platform.invokeMethod('clear');
      }
    } catch (e) {
      developer.log('Could not take the notification back', error: e);
    }
  }

  /// What a message says, short and without its formatting
  static String plainText(String html) {
    final content = parseFragment(html);
    final text = (content.text ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) {
      return content.querySelector('img') == null ? '' : 'Sent a picture';
    }
    return text.length > 200 ? '${text.substring(0, 200)}...' : text;
  }

  // The button in the taskbar blinks until you open the window
  static void _flashTaskbar(int window) {
    final flash = DynamicLibrary.open('user32.dll')
        .lookupFunction<
          Int32 Function(Pointer<_FlashInfo>),
          int Function(Pointer<_FlashInfo>)
        >('FlashWindowEx');
    final info = calloc<_FlashInfo>();
    info.ref
      ..size = sizeOf<_FlashInfo>()
      ..window = window
      // FLASHW_TRAY | FLASHW_TIMERNOFG
      ..flags = 0x2 | 0xC;
    flash(info);
    calloc.free(info);
  }
}

// FLASHWINFO of the Windows API
final class _FlashInfo extends Struct {
  @Uint32()
  external int size;
  @IntPtr()
  external int window;
  @Uint32()
  external int flags;
  @Uint32()
  external int count;
  @Uint32()
  external int timeout;
}
