import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:image/image.dart' as img;

import 'platform.dart';

/// The side of a saved image, the size ChessQ Lite reads.
const moveImageSize = 644;

/// The images of one game: one is saved each time the recorder changes the moves, cropped to the board and turned so
/// the pieces stand up.
class MoveImages {
  final DateTime started;
  final List<File> files = [];
  String? error;
  int _count = 0;
  Future<void> _last = Future.value();

  MoveImages(this.started);

  late final Future<Directory> folder = () async {
    final base = await gamesFolder();
    final stamp = started.toIso8601String().replaceAll(':', '-').split('.').first;
    return Directory('${base.path}/logs/game-$stamp-moves').create(recursive: true);
  }();

  /// Saves [roi] of [frame]. The images are written one after another, so they stay in order.
  void take(CameraFrame frame, Roi roi, int turns, String moves) {
    final n = ++_count;
    _last = _last.then((_) async {
      try {
        final dir = await folder;
        final file = File('${dir.path}/${n.toString().padLeft(3, '0')}.jpg');
        await file.writeAsBytes(await _encode(frame, roi, turns));
        await File('${dir.path}/recorded.txt').writeAsString('$n\t$moves\n', mode: FileMode.append);
        files.add(file);
      } catch (e) {
        error = '$e';
      }
    });
  }

  /// Completes when every image taken so far is written.
  Future<void> get written => _last;
}

// Static, so the isolate is sent nothing but the frame
Future<Uint8List> _encode(CameraFrame frame, Roi roi, int turns) => Isolate.run(() {
      final rgba = turnImage(frameToModelInput(frame, roi, size: moveImageSize), turns, size: moveImageSize);
      final image = img.Image.fromBytes(
          width: moveImageSize, height: moveImageSize, bytes: rgba.buffer, numChannels: 4);
      return img.encodeJpg(image, quality: 95);
    });
