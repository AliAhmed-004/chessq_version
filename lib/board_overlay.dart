import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

// Tracker label order: black pieces, white pieces, then empty
const trackerLabels = ['b', 'k', 'n', 'p', 'q', 'r', 'B', 'K', 'N', 'P', 'Q', 'R', '.'];
const _glyphs = {
  'K': '♔', 'Q': '♕', 'R': '♖', 'B': '♗', 'N': '♘', 'P': '♙', //
  'k': '♚', 'q': '♛', 'r': '♜', 'b': '♝', 'n': '♞', 'p': '♟',
};

/// The game's label on each square (tracker label index, square order a1..h8), from a FEN.
List<int> labelsFromFen(String fen) {
  final board = dc.Board.parseFen(fen.split(' ').first);
  return List.generate(64, (sq) {
    final p = board.pieceAt(dc.Square(sq));
    if (p == null) return 12;
    final letter = p.role.letter;
    return trackerLabels.indexOf(p.color == dc.Side.white ? letter.toUpperCase() : letter);
  });
}

/// The model's best label and its probability for each square.
List<(int, double)> bestLabels(Detection d) => [
      for (final probs in d.update)
        () {
          var best = 0;
          for (var j = 1; j < 13; j++) {
            if (probs[j] > probs[best]) best = j;
          }
          return (best, probs[best]);
        }()
    ];

/// The homography taking board units ((0,0) at a8's outer corner, 8 per side) to the four corners a8, h8, h1, a1.
List<double> _squareToQuad(List<List<double>> c) {
  // Heckbert's square-to-quad mapping, on the unit square, then scaled by 1/8
  final x0 = c[0][0], y0 = c[0][1], x1 = c[1][0], y1 = c[1][1];
  final x2 = c[2][0], y2 = c[2][1], x3 = c[3][0], y3 = c[3][1];
  final dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3;
  final dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3;
  final det = dx1 * dy2 - dx2 * dy1;
  final g = (dx3 * dy2 - dx2 * dy3) / det;
  final h = (dx1 * dy3 - dx3 * dy1) / det;
  final a = x1 - x0 + g * x1, b = x3 - x0 + h * x3, cc = x0;
  final d = y1 - y0 + g * y1, e = y3 - y0 + h * y3, f = y0;
  return [a / 8, b / 8, cc, d / 8, e / 8, f, g / 8, h / 8, 1];
}

Offset _project(List<double> m, double u, double v) {
  final w = m[6] * u + m[7] * v + m[8];
  return Offset((m[0] * u + m[1] * v + m[2]) / w, (m[3] * u + m[4] * v + m[5]) / w);
}

/// Draws over the camera preview: where the recorder is looking (its crop), the board it fitted, and, when a reading
/// is given, the model's best piece on each square, at that square. Coordinates come in upright frame pixels and are
/// scaled to the preview's size.
class BoardOverlay extends CustomPainter {
  final Size frameSize;
  final Roi? roi;
  final List<List<double>>? corners;
  final Detection? reading;
  final List<int>? expected;

  BoardOverlay({required this.frameSize, this.roi, this.corners, this.reading, this.expected});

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
    // The reading's own fit, so pieces line up with the frame they were read from; else the last good fit. A fit
    // with a large sigma is of no board at all (over 2 squares means an image without one), so isn't drawn.
    final fit = reading?.board;
    final drawable = fit != null && fit.sigma <= 1.5;
    final c = drawable ? fit.corners : corners;
    if (c == null) return;
    final scaled = [for (final p in c) [p[0] * sx, p[1] * sy]];
    final path = Path()..moveTo(scaled[0][0], scaled[0][1]);
    for (var i = 1; i < 4; i++) {
      path.lineTo(scaled[i][0], scaled[i][1]);
    }
    path.close();
    final good = reading == null || goodFit(reading!.board);
    canvas.drawPath(
      path,
      Paint()
        ..color = good ? Colors.greenAccent : Colors.orangeAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(Offset(scaled[0][0], scaled[0][1]), 6, Paint()..color = good ? Colors.greenAccent : Colors.orangeAccent);

    final d = reading;
    // Pieces only on a good fit: on a poor one they would land on the wrong squares
    if (d == null || !good || !drawable) return;
    final m = _squareToQuad(scaled);
    final best = bestLabels(d);
    final exp = expected;
    for (var sq = 0; sq < 64; sq++) {
      final file = sq % 8, rank = sq ~/ 8;
      // Board units run along the files from a, and down the ranks from 8
      final centre = _project(m, file + 0.5, 7 - rank + 0.5);
      final corner = _project(m, file + 1.0, 7 - rank + 1.0);
      final cell = (corner - _project(m, file.toDouble(), 7 - rank.toDouble())).distance / 1.414;
      final (label, p) = best[sq];
      final wrong = exp != null && label != exp[sq];
      if (wrong) {
        canvas.drawCircle(
          centre,
          cell * 0.45,
          Paint()
            ..color = Colors.redAccent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
      final glyph = _glyphs[trackerLabels[label]];
      if (glyph == null) {
        // Read as empty: a small dot, red if a piece should be there
        if (wrong) canvas.drawCircle(centre, 3, Paint()..color = Colors.redAccent);
        continue;
      }
      final white = label >= 6;
      final tp = TextPainter(
        text: TextSpan(
          text: glyph,
          style: TextStyle(
            fontSize: (cell * 0.7).clamp(8, 40),
            color: (wrong ? Colors.redAccent : (white ? Colors.white : Colors.black)).withValues(alpha: 0.35 + 0.65 * p),
            shadows: [Shadow(color: white ? Colors.black : Colors.white, blurRadius: 3)],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, centre - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(BoardOverlay old) =>
      old.roi != roi || old.corners != corners || old.frameSize != frameSize || !identical(old.reading, reading);
}
