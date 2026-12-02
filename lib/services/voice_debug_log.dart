import 'dart:developer' as developer;
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Collects data about "my voice is not getting through" incidents, in memory
/// and in `voice_debug.log`. Holds no server addresses or user names.
class VoiceDebugLog {
  static const _maxLines = 200;
  static const _maxFileBytes = 256 * 1024;

  final List<String> _lines = [];
  Future<void> _pending = Future.value();

  String get text => _lines.join('\n');

  void add(String message) {
    final line =
        '${DateTime.now().toIso8601String()} ${Platform.operatingSystem} $message';
    _lines.add(line);
    if (_lines.length > _maxLines) _lines.removeAt(0);
    developer.log(line, name: 'VoiceDebug');
    // Chained so concurrent writes cannot interleave.
    _pending = _pending.then((_) => _append(line));
  }

  Future<void> _append(String line) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/voice_debug.log');
      final tooBig = await file.exists() && await file.length() > _maxFileBytes;
      await file.writeAsString(
        '$line\n',
        mode: tooBig ? FileMode.write : FileMode.append,
        flush: true,
      );
    } catch (e) {
      developer.log('Could not write voice log', error: e, name: 'VoiceDebug');
    }
  }
}
