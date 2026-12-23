// Finds the game in saved model outputs and compares it with the moves really played.
// Usage: dart run tool/game_from_dump.dart <truth.pgn> <key> <dump.json>...
import 'dart:convert';
import 'dart:io';

import 'package:chess_analyzer/game_from_reads.dart';

void main(List<String> all) {
  // --weights mistake,trust,move,stay,extra,undo
  final at = all.indexOf('--weights');
  final w = at < 0 ? null : all[at + 1].split(',').map(double.parse).toList();
  final weights = w == null ? const Weights() : Weights(mistake: w[0], trust: w[1], move: w[2], stay: w[3], extra: w[4], undo: w[5]);
  final args = at < 0 ? all : all.sublist(0, at);
  final truth = File(args[0]).readAsStringSync().replaceAll(RegExp(r'\[[^\]]*\]|\{[^}]*\}|\d+\.+|1-0|0-1|\*'), ' ')
      .trim().split(RegExp(r'\s+'));
  final rows = [for (final f in args.skip(2)) ...(jsonDecode(File(f).readAsStringSync()) as List).cast<Map>()]
    ..sort((a, b) => (a['j'] as int).compareTo(b['j'] as int));
  final reads = [
    for (final r in rows)
      BoardRead.fromLogits([for (final row in r[args[1]] as List) for (final v in row as List) (v as num).toDouble()], weights)
  ];
  final clock = Stopwatch()..start();
  final game = gameFromReads(reads, weights);
  var same = 0;
  while (same < truth.length && same < game.sans.length && truth[same] == game.sans[same]) {
    same++;
  }
  stdout.writeln('${args[2].split('/').last} ${args[1]}: ${reads.length} images, ${clock.elapsedMilliseconds} ms, '
      '${game.sans.length} half-moves, first $same of ${truth.length} right'
      '${same == truth.length && same == game.sans.length ? ' EXACT' : ''}\n  ${game.moves}');
}
