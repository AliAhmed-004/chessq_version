import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _alertChannel = MethodChannel('chess_analyzer/alert');

/// Where games are saved: the app's folder on the phone's shared storage, or ~/.local/share/`app id` on Linux.
Future<Directory> gamesFolder() async {
  if (!Platform.isAndroid) return getApplicationSupportDirectory();
  return await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
}

/// Beeps, for a player who isn't looking at the screen.
Future<void> playAlert() async {
  try {
    if (Platform.isLinux) {
      await Process.run('ffplay', ['-v', 'quiet', '-nodisp', '-autoexit', '-f', 'lavfi', 'sine=frequency=880:duration=1.2']);
    } else {
      await _alertChannel.invokeMethod<void>('play');
    }
  } catch (e) {
    debugPrint('Alert sound: $e');
  }
}
