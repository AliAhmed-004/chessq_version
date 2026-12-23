import 'dart:typed_data';

import 'package:chess_analyzer/linux_camera.dart';
import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('picks the largest colour format up to 1280 wide, compressed first', () {
    const list = '[in#0 @ 0x5] Compressed:       mjpeg :          Motion-JPEG : 1920x1080 1280x720 640x480\n'
        '[in#0 @ 0x5] Raw       :     yuyv422 :           YUYV 4:2:2 : 640x480 1280x720\n'
        'Error opening input file /dev/video0.';
    expect(bestWebcamFormat(list), ('mjpeg', 1280, 720));
  });

  test('leaves out an infrared camera', () {
    expect(bestWebcamFormat('[in#0 @ 0x5] Raw       :        gray :      8-bit Greyscale : 640x360'), null);
  });

  test('cuts a stream into frames', () {
    final frames = <List<int>>[];
    final splitter = FrameSplitter(4, (f) => frames.add(f));
    splitter.add([1, 2, 3]);
    splitter.add([4, 5, 6, 7, 8, 9]);
    expect(frames, [[1, 2, 3, 4], [5, 6, 7, 8]]);
  });

  test('the preview shows the frame in colour', () {
    final frame = CameraFrame(
        width: 4, height: 2, y: Uint8List(8)..fillRange(0, 8, 76), u: Uint8List.fromList([85, 85]),
        v: Uint8List.fromList([255, 255]), yRowStride: 4, uvRowStride: 2, uvPixelStride: 1, rotation: 0, timestamp: 0);
    final pixels = previewPixels(frame, 2);
    expect(pixels.length, 2 * 4);
    expect(pixels[0], greaterThan(250));
    expect(pixels[1], lessThan(5));
    expect(pixels[2], lessThan(5));
  });
}
