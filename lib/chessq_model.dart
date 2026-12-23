import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import 'game_from_reads.dart';
import 'move_images.dart';

/// ChessQ V6 Lite (https://github.com/JSeytre/chessqueries): reads the position off a picture of a board.
class ChessqModel {
  final OrtSession _session;
  ChessqModel._(this._session);

  static Future<ChessqModel> load() async => ChessqModel._(await OnnxRuntime().createSessionFromAsset(
      'assets/models/chessq-lite.onnx',
      options: OrtSessionOptions(intraOpNumThreads: 4)));

  Future<BoardRead> read(File file) async {
    final input = await _prepare(file.path);
    final image = await OrtValue.fromList(input, [1, 3, moveImageSize, moveImageSize]);
    var outputs = const <String, OrtValue>{};
    try {
      outputs = await _session.run({'image': image});
      final values = await outputs['logits']!.asFlattenedList();
      return BoardRead.fromLogits([for (final v in values) (v as num).toDouble()]);
    } finally {
      await image.dispose();
      for (final v in outputs.values) {
        await v.dispose();
      }
    }
  }

  Future<void> close() => _session.close();
}

Future<Float32List> _prepare(String path) => Isolate.run(() {
      final image = img.decodeJpg(File(path).readAsBytesSync());
      if (image == null) throw FormatException('Not a JPEG', path);
      return chessqInput(image);
    });

/// ChessQ's input: the red, green and blue planes in turn, normalised as it was trained.
Float32List chessqInput(img.Image image) {
  const mean = [0.485, 0.456, 0.406], deviation = [0.229, 0.224, 0.225];
  const size = moveImageSize;
  if (image.width != size || image.height != size) {
    throw FormatException('Expected a $size x $size image, not ${image.width} x ${image.height}');
  }
  final rgb = image.getBytes(order: img.ChannelOrder.rgb);
  final out = Float32List(3 * size * size);
  for (var c = 0; c < 3; c++) {
    for (var i = 0; i < size * size; i++) {
      out[c * size * size + i] = (rgb[3 * i + c] / 255 - mean[c]) / deviation[c];
    }
  }
  return out;
}
