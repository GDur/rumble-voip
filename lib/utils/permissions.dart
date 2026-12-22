import 'dart:io';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

class PermissionUtils {
  // Answered in MainFlutterWindow.swift
  static const _macChannel = MethodChannel('com.rumble.app/permissions');

  // Request microphone permission and return true if granted
  static Future<bool> requestMicrophonePermission() async {
    if (Platform.isMacOS) {
      return await _macChannel.invokeMethod<bool>('requestMicrophone') ?? false;
    }
    return (await ph.Permission.microphone.request()).isGranted;
  }
}
