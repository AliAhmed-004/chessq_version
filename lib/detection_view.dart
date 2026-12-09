import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:dartchess/dartchess.dart' as dc;
import 'package:flutter/material.dart';

// Tracker label order: black pieces, white pieces, then empty
const _labels = ['b', 'k', 'n', 'p', 'q', 'r', 'B', 'K', 'N', 'P', 'Q', 'R', '.'];
const _glyphs = {
  'K': '♔', 'Q': '♕', 'R': '♖', 'B': '♗', 'N': '♘', 'P': '♙', //
  'k': '♚', 'q': '♛', 'r': '♜', 'b': '♝', 'n': '♞', 'p': '♟', '.': '',
};

/// What the model sees and reads on each frame: the 320x320 image it is given, and its best label for each square,
/// outlined in red where it disagrees with the recorded game.
class DetectionView extends StatefulWidget {
  final Detection? detection;
  final bool used;
  final Game? game;

  const DetectionView({super.key, required this.detection, required this.used, required this.game});

  @override
  State<DetectionView> createState() => _DetectionViewState();
}

class _DetectionViewState extends State<DetectionView> {
  ui.Image? _image;
  Uint8List? _decoded;

  @override
  void didUpdateWidget(DetectionView old) {
    super.didUpdateWidget(old);
    final input = widget.detection?.input;
    if (input != null && !identical(input, _decoded)) {
      _decoded = input;
      ui.decodeImageFromPixels(input, modelSize, modelSize, ui.PixelFormat.rgba8888, (image) {
        if (!mounted) return;
        setState(() {
          _image?.dispose();
          _image = image;
        });
      });
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  // The game's label on each square (tracker label index), from its FEN
  List<int> _gameLabels() {
    final fen = widget.game?.fen ?? startFen;
    final board = dc.Board.parseFen(fen.split(' ').first);
    return List.generate(64, (sq) {
      final p = board.pieceAt(dc.Square(sq));
      if (p == null) return 12;
      final letter = p.role.letter;
      return _labels.indexOf(p.color == dc.Side.white ? letter.toUpperCase() : letter);
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detection;
    final small = Theme.of(context).textTheme.bodySmall;
    if (d == null) {
      return const SizedBox(height: 168, child: Center(child: Text('Press Start to see what the model reads')));
    }
    final expected = _gameLabels();
    var mismatches = 0;
    final cells = <Widget>[];
    // a8 at the top left, as White sees the board
    for (var row = 0; row < 8; row++) {
      for (var file = 0; file < 8; file++) {
        final sq = (7 - row) * 8 + file;
        final probs = d.update[sq];
        var best = 0;
        for (var j = 1; j < 13; j++) {
          if (probs[j] > probs[best]) best = j;
        }
        final confidence = probs[best];
        final wrong = best != expected[sq];
        if (wrong) mismatches++;
        final light = (row + file) % 2 == 0;
        cells.add(Container(
          decoration: BoxDecoration(
            color: (light ? const Color(0xFFEED8B5) : const Color(0xFFB58863))
                // Unsure squares fade towards grey
                .withValues(alpha: 0.35 + 0.65 * confidence),
            border: wrong ? Border.all(color: Colors.redAccent, width: 2) : null,
          ),
          alignment: Alignment.center,
          child: Text(_glyphs[_labels[best]]!,
              style: TextStyle(fontSize: 15, height: 1, color: Colors.black.withValues(alpha: 0.4 + 0.6 * confidence))),
        ));
      }
    }
    return SizedBox(
      height: 168,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(children: [
          AspectRatio(
            aspectRatio: 1,
            child: _image == null ? const ColoredBox(color: Colors.black) : RawImage(image: _image, fit: BoxFit.fill),
          ),
          const SizedBox(width: 6),
          AspectRatio(aspectRatio: 1, child: GridView.count(crossAxisCount: 8, physics: const NeverScrollableScrollPhysics(), children: cells)),
          const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.used ? 'Read used for moves' : 'Read NOT used (no good board fit)',
                  style: small?.copyWith(color: widget.used ? Colors.greenAccent : Colors.orangeAccent)),
              const SizedBox(height: 4),
              Text('$mismatches squares differ from the game', style: small?.copyWith(color: mismatches > 0 ? Colors.redAccent : null)),
              if (d.board != null) ...[
                const SizedBox(height: 4),
                Text('Fit: ${d.board!.inliers}/64 squares, σ ${d.board!.sigma.toStringAsFixed(2)}', style: small),
              ],
              const SizedBox(height: 4),
              Text('Left: the image the model reads.\nRight: its best guess per square (faded = unsure).', style: small),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Completes once [image] is decoded; kept for tests.
Future<ui.Image> decodeRgba(Uint8List rgba, int size) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, size, size, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}
