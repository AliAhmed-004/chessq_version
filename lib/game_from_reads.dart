import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';

/// ChessQ's classes, in its output order. Squares come in FEN order, a8 to h1.
const chessqClasses = '.PNBRQKpnbrqk';
const _start = Chess.initial;

/// The board one image shows: for each square (a1 to h8) the log probability of each class.
class BoardRead {
  final List<List<double>> logs;

  /// The likeliest piece on every square, as the board part of a FEN. It need not be a legal position.
  final String placement;

  const BoardRead._(this.logs, this.placement);

  /// From the model's 64 x 13 raw outputs.
  factory BoardRead.fromLogits(List<double> logits, [Weights weights = const Weights()]) {
    final mistake = weights.mistake, trust = weights.trust;
    if (logits.length != 64 * 13 || logits.any((v) => !v.isFinite)) {
      throw const FormatException('Expected 64 x 13 finite model outputs');
    }
    final logs = List.generate(64, (_) => const <double>[]);
    final rows = <String>[];
    for (var row = 0; row < 8; row++) {
      final text = StringBuffer();
      var empty = 0;
      for (var file = 0; file < 8; file++) {
        final at = (row * 8 + file) * 13;
        final values = logits.sublist(at, at + 13);
        final top = values.reduce(math.max);
        final sum = values.fold(0.0, (s, v) => s + math.exp(v - top));
        logs[(7 - row) * 8 + file] = [
          for (final v in values) trust * math.log((1 - mistake) * math.exp(v - top) / sum + mistake / 13)
        ];
        final best = values.indexOf(top);
        if (best == 0) {
          empty++;
        } else {
          if (empty > 0) text.write(empty);
          empty = 0;
          text.write(chessqClasses[best]);
        }
      }
      if (empty > 0) text.write(empty);
      rows.add(text.toString());
    }
    return BoardRead._(logs, rows.join('/'));
  }

  double score(Board board) {
    var s = 0.0;
    for (var square = 0; square < 64; square++) {
      s += logs[square][_classOf(board.pieceAt(Square(square)))];
    }
    return s;
  }
}

int _classOf(Piece? piece) => piece == null ? 0 : chessqClasses.indexOf(piece.fenChar);

/// The squares where two board FENs differ.
int differentSquares(String a, String b) {
  final x = Board.parseFen(a), y = Board.parseFen(b);
  return [for (var s = 0; s < 64; s++) if (x.pieceAt(Square(s)) != y.pieceAt(Square(s))) s].length;
}

/// The game that best explains the images.
class GameFromReads {
  final List<String> sans;

  /// For each image, the position (FEN) the game is in, and how many half-moves had been played.
  final List<String> fens;
  final List<int> plies;
  const GameFromReads(this.sans, this.fens, this.plies);

  /// Numbered moves, without headers.
  String get moves {
    final b = StringBuffer();
    for (var i = 0; i < sans.length; i++) {
      if (i.isEven) b.write('${i ~/ 2 + 1}. ');
      b.write('${sans[i]} ');
    }
    return b.toString().trim();
  }
}

class _Line {
  final Position position;
  final _Line? before;
  final String san;
  final int ply;
  const _Line(this.position, this.before, this.san, this.ply);
}

class _Guess {
  final _Line line;
  final double score;
  final _Guess? last; // The guess at the image before
  const _Guess(this.line, this.score, this.last);
}

/// How the images are weighed against how likely a move is. The defaults did best on five recorded games with known
/// moves (Opera Game, an office game and three of a miniature).
class Weights {
  /// The part of the model's certainty not believed, as it is at times sure and wrong.
  final double mistake;

  /// How much a square counts. Below 1, as the model tends to make the same mistake in one image after another.
  final double trust;

  /// The cost of a half-move: about the log of how many legal moves there are to choose from.
  final double move;

  /// The extra cost of an image that shows no new move, and of each half-move beyond the first between two images. An
  /// image is taken for each recorded move, so one is usual; none when the recorder changed its mind, more when it
  /// missed a move.
  final double stay, extra;

  /// The cost of moves taken back.
  final double undo;
  const Weights(
      {this.mistake = 0.2, this.trust = 0.5, this.move = 3.5, this.stay = 1.5, this.extra = 3, this.undo = 7});

  double plies(int n) => n == 0 ? stay : n * move + (n - 1) * extra;
}

const _beam = 150;
const _expand = 300;

/// Finds the legal game, from the start position, whose positions fit [reads] best together. Single FENs have wrong
/// squares, so they can't be turned into moves one by one; a wrong square in one image is outvoted by the others.
GameFromReads gameFromReads(List<BoardRead> reads, [Weights weights = const Weights()]) {
  var guesses = [const _Guess(_Line(_start, null, '', 0), 0, null)];
  for (final read in reads) {
    final next = <String, _Guess>{};
    void offer(_Line line, double score, _Guess from) {
      final key = line.position.fen.split(' ').take(4).join(' ');
      final old = next[key];
      if (old == null || score > old.score) next[key] = _Guess(line, score, from);
    }

    var level = <(_Line, double, _Guess)>[
      for (final g in guesses) (g.line, g.score, g),
      // One or two half-moves may have been taken back
      for (final g in guesses.take(20)) ...[
        if (g.line.before case final one?) (one, g.score - weights.undo, g),
        if (g.line.before?.before case final two?) (two, g.score - weights.undo, g),
      ],
    ];
    final base = [for (final (line, score, from) in level) (line, score, from, read.score(line.position.board))];
    for (final (line, score, from, seen) in base) {
      offer(line, score + seen - weights.plies(0), from);
    }
    var open = base;
    for (var plies = 1; plies <= 3; plies++) {
      final reached = <(_Line, double, _Guess, double)>[];
      for (final (line, score, from, seen) in open) {
        for (final move in _moves(line.position)) {
          final position = line.position.playUnchecked(move);
          final now = seen + _change(read, line.position.board, position.board);
          reached.add((_Line(position, line, '', line.ply + 1), score, from, now));
        }
      }
      reached.sort((a, b) => (b.$2 + b.$4).compareTo(a.$2 + a.$4));
      final kept = reached.length > _expand ? reached.sublist(0, _expand) : reached;
      for (final (line, score, from, seen) in kept) {
        offer(line, score + seen - weights.plies(plies), from);
      }
      open = kept.length > _expand ~/ plies ? kept.sublist(0, _expand ~/ plies) : kept;
    }
    guesses = (next.values.toList()..sort((a, b) => b.score.compareTo(a.score))).take(_beam).toList();
  }

  final best = guesses.first;
  final path = <_Guess>[];
  for (var g = best; g.last != null; g = g.last!) {
    path.add(g);
  }
  final lines = <_Line>[];
  for (var l = best.line; l.before != null; l = l.before!) {
    lines.add(l);
  }
  final sans = [for (final l in lines.reversed) _san(l)];
  final shown = path.reversed.toList();
  return GameFromReads(sans, [for (final g in shown) g.line.position.fen], [for (final g in shown) g.line.ply]);
}

String _san(_Line line) {
  for (final move in _moves(line.before!.position)) {
    final (after, san) = line.before!.position.makeSan(move);
    if (after.fen == line.position.fen) return san;
  }
  throw StateError('No move leads to ${line.position.fen}');
}

Iterable<NormalMove> _moves(Position position) sync* {
  for (final entry in position.legalMoves.entries) {
    final pawn = position.board.roleAt(entry.key) == Role.pawn;
    for (final to in entry.value.squares) {
      if (pawn && (to < 8 || to >= 56)) {
        for (final role in const [Role.queen, Role.knight, Role.rook, Role.bishop]) {
          yield NormalMove(from: entry.key, to: to, promotion: role);
        }
      } else {
        yield NormalMove(from: entry.key, to: to);
      }
    }
  }
}

double _change(BoardRead read, Board before, Board after) {
  var s = 0.0;
  final changed = SquareSet(before.occupied.value ^ after.occupied.value |
      before.white.value ^ after.white.value |
      before.pawns.value ^ after.pawns.value |
      before.knights.value ^ after.knights.value |
      before.bishops.value ^ after.bishops.value |
      before.rooks.value ^ after.rooks.value |
      before.queens.value ^ after.queens.value |
      before.kings.value ^ after.kings.value);
  for (final square in changed.squares) {
    s += read.logs[square][_classOf(after.pieceAt(square))] - read.logs[square][_classOf(before.pieceAt(square))];
  }
  return s;
}
