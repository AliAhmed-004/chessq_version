import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/material.dart';

/// Draws where the recorder is looking (its crop) and the board it fitted, over the camera preview. Coordinates come
/// in upright frame pixels and are scaled to the preview's size.
class BoardOverlay extends CustomPainter {
  final Size frameSize;
  final Roi? roi;
  final List<List<double>>? corners;

  BoardOverlay({required this.frameSize, this.roi, this.corners});

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / frameSize.width, sy = size.height / frameSize.height;
    final r = roi;
    if (r != null) {
      canvas.drawRect(
        Rect.fromLTWH(r.x * sx, r.y * sy, r.width * sx, r.height * sy),
        Paint()
          ..color = Colors.amber
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final c = corners;
    if (c != null) {
      final path = Path()..moveTo(c[0][0] * sx, c[0][1] * sy);
      for (var i = 1; i < 4; i++) {
        path.lineTo(c[i][0] * sx, c[i][1] * sy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.greenAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      // Mark a8, so it's clear which way round the board was read
      canvas.drawCircle(Offset(c[0][0] * sx, c[0][1] * sy), 6, Paint()..color = Colors.greenAccent);
    }
  }

  @override
  bool shouldRepaint(BoardOverlay old) => old.roi != roi || old.corners != corners || old.frameSize != frameSize;
}
