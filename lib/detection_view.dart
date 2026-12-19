import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/material.dart';

import 'board_overlay.dart';

/// A status line for the reading drawn over the preview: whether it was used, how many squares disagree with the game,
/// the fit, and a thumbnail of the exact image the model was given.
class DetectionStatus extends StatefulWidget {
  final Detection? detection;
  final bool used;

  /// Whether the game hasn't begun, as the pieces aren't set up.
  final bool waiting;
  final Game? game;

  const DetectionStatus({super.key, required this.detection, required this.used, required this.game, this.waiting = false});

  @override
  State<DetectionStatus> createState() => _DetectionStatusState();
}

class _DetectionStatusState extends State<DetectionStatus> {
  ui.Image? _image;
  Uint8List? _decoded;

  @override
  void didUpdateWidget(DetectionStatus old) {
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

  @override
  Widget build(BuildContext context) {
    final d = widget.detection;
    final small = Theme.of(context).textTheme.bodySmall;
    if (d == null) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Text('Press Start: the model\'s reading is drawn on the board', style: small),
      );
    }
    final expected = labelsFromFen(widget.game?.fen ?? startFen);
    final best = bestLabels(d);
    var mismatches = 0;
    for (var sq = 0; sq < 64; sq++) {
      if (best[sq].$1 != expected[sq]) mismatches++;
    }
    return SizedBox(
      height: 72,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(children: [
          AspectRatio(
            aspectRatio: 1,
            child: _image == null ? const ColoredBox(color: Colors.black) : RawImage(image: _image, fit: BoxFit.fill),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(
                  widget.used
                      ? 'Read used for moves'
                      : widget.waiting
                          ? 'Waiting for the start position'
                          : 'Read NOT used (board fit not good enough)',
                  style: small?.copyWith(color: widget.used ? Colors.greenAccent : Colors.orangeAccent)),
              Text('$mismatches squares differ from the game (red)',
                  style: small?.copyWith(color: mismatches > 0 ? Colors.redAccent : null)),
              if (d.board != null)
                Text('Fit: ${d.board!.inliers}/64 squares, σ ${d.board!.sigma.toStringAsFixed(2)} · faded = unsure',
                    style: small),
            ]),
          ),
        ]),
      ),
    );
  }
}
