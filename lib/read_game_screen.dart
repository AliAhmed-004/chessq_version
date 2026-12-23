import 'dart:io';
import 'dart:isolate';

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'chessq_model.dart';
import 'game_from_reads.dart';
import 'move_images.dart';

/// Reads the images of a finished game with ChessQ, and shows the PGN that explains them best.
class ReadGameScreen extends StatefulWidget {
  final MoveImages images;

  /// The moves the recorder wrote down during the game, to compare with.
  final String recorded;
  const ReadGameScreen({super.key, required this.images, required this.recorded});

  @override
  State<ReadGameScreen> createState() => _ReadGameScreenState();
}

class _ReadGameScreenState extends State<ReadGameScreen> {
  int _done = 0, _total = 0;
  String _status = 'Saving the last images…';
  bool _failed = false;
  List<File> _files = const [];
  List<BoardRead> _reads = const [];
  GameFromReads? _game;
  String _pgn = '';

  @override
  void initState() {
    super.initState();
    _run();
  }

  void _show(VoidCallback change) {
    if (mounted) setState(change);
  }

  Future<void> _run() async {
    ChessqModel? model;
    try {
      await WakelockPlus.enable();
      await widget.images.written;
      final files = List.of(widget.images.files);
      if (files.isEmpty) throw StateError('No images were saved${_imageError()}');
      _show(() {
        _total = files.length;
        _status = 'Loading ChessQ…';
      });
      model = await ChessqModel.load();
      final reads = <BoardRead>[];
      final clock = Stopwatch()..start();
      for (final file in files) {
        if (!mounted) return;
        reads.add(await model.read(file));
        _show(() {
          _done = reads.length;
          final left = clock.elapsedMilliseconds / _done * (_total - _done) / 1000;
          _status = 'Read $_done of $_total images, about ${left.ceil()} s left';
        });
      }
      _show(() => _status = 'Working out the moves…');
      final game = await _solve(reads);
      final date = widget.images.started.toIso8601String().split('T').first.replaceAll('-', '.');
      final pgn = '[Event "Read by ChessQ"]\n[Date "$date"]\n[Result "*"]\n\n${game.moves} *\n';
      final dir = await widget.images.folder;
      await File('${dir.path}/chessq.pgn').writeAsString(pgn);
      await File('${dir.path}/fens.txt').writeAsString([
        'image\tread by ChessQ\tposition in the game\n',
        for (var i = 0; i < reads.length; i++)
          '${files[i].uri.pathSegments.last}\t${reads[i].placement}\t${game.fens[i]}\n',
      ].join());
      _show(() {
        _files = files;
        _reads = reads;
        _game = game;
        _pgn = pgn;
        _status = 'Saved in ${dir.path}${_imageError()}';
      });
    } catch (e) {
      _show(() {
        _failed = true;
        _status = 'Failed: $e';
      });
    } finally {
      await model?.close();
      await WakelockPlus.disable();
    }
  }

  String _imageError() => widget.images.error == null ? '' : ' (an image was not saved: ${widget.images.error})';

  @override
  Widget build(BuildContext context) {
    final game = _game;
    return Scaffold(
      appBar: AppBar(title: const Text('ChessQ PGN'), actions: [
        if (game != null)
          IconButton(
            icon: const Icon(Icons.copy),
            tooltip: 'Copy PGN',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _pgn));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PGN copied')));
              }
            },
          ),
      ]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (game == null && !_failed) LinearProgressIndicator(value: _done == 0 ? null : _done / _total),
          const SizedBox(height: 8),
          Text(_status),
          if (game != null) ...[
            const SizedBox(height: 16),
            SelectableText(game.moves, style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 16),
            Text(_sameAsRecorded(game) ? 'The same as the moves recorded live.' : 'Recorded live: ${widget.recorded}'),
            const SizedBox(height: 16),
            for (var i = 0; i < _reads.length; i++) _imageTile(i, game),
          ],
        ]),
      ),
    );
  }

  bool _sameAsRecorded(GameFromReads game) => parseMoveText(widget.recorded).join(' ') == game.sans.join(' ');

  Widget _imageTile(int i, GameFromReads game) {
    final off = differentSquares(_reads[i].placement, game.fens[i].split(' ').first);
    final ply = game.plies[i];
    final move = ply == 0 ? 'Start' : '${(ply + 1) ~/ 2}${ply.isOdd ? '.' : '...'} ${game.sans[ply - 1]}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Image.file(_files[i], width: 56, height: 56, cacheWidth: 168),
      title: Text(move),
      subtitle: Text('${_reads[i].placement}\n${off == 0 ? 'Fits exactly' : '$off squares read differently'}'),
    );
  }
}

// Outside the state, so the isolate is sent nothing but the reads
Future<GameFromReads> _solve(List<BoardRead> reads) => Isolate.run(() => gameFromReads(reads));
