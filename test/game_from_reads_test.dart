import 'dart:math';

import 'package:chess_analyzer/chessq_model.dart';
import 'package:chess_analyzer/game_from_reads.dart';
import 'package:chesscam_recorder/chesscam_recorder.dart' show parseMoveText;
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const opera = '1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7 8. Nc3 c6 9. Bg5 b5 '
    '10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7 14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8#';
const promotion = '1. e4 d5 2. exd5 c6 3. dxc6 e5 4. d4 exd4 5. Qxd4 Qxd4 6. cxb7 Qd6 7. bxa8=Q Nf6 8. Nf3 Be7 '
    '9. Be2 O-O 10. O-O';
const enPassant = '1. e4 Nf6 2. e5 d5 3. exd6 Qxd6 4. Nc3 Nc6 5. d4 Bg4 6. Be2 Bxe2 7. Ngxe2 O-O-O 8. Bf4 Qd7 9. O-O';

List<Position> positions(String moves) {
  Position p = Chess.initial;
  return [for (final san in parseMoveText(moves)) p = p.play(p.parseSan(san)!)];
}

// What the model would give for a board, with [wrong] squares read as something else
BoardRead read(Board board, {int wrong = 0, Random? random}) {
  final bad = {for (var i = 0; i < wrong; i++) random!.nextInt(64)};
  return BoardRead.fromLogits([
    for (var i = 0; i < 64; i++)
      ...() {
        final piece = board.pieceAt(Square((7 - i ~/ 8) * 8 + i % 8));
        var seen = piece == null ? 0 : chessqClasses.indexOf(piece.fenChar);
        if (bad.contains(i)) seen = (seen + 1 + random!.nextInt(12)) % 13;
        return [for (var c = 0; c < 13; c++) c == seen ? 6.0 : 0.0];
      }()
  ]);
}

void main() {
  test('a read gives the board part of the FEN', () {
    final board = positions(opera).last.board;
    expect(read(board).placement, board.fen);
  });

  for (final (name, moves) in [('opera', opera), ('promotion', promotion), ('en passant', enPassant)]) {
    test('finds the $name game from clean images', () {
      final all = positions(moves);
      final game = gameFromReads([for (final p in all) read(p.board)]);
      expect(game.moves, moves);
      expect(game.fens.last, all.last.fen);
      expect(game.plies, [for (var i = 1; i <= all.length; i++) i]);
    });
  }

  test('finds the game with three squares wrong in every image', () {
    final random = Random(1);
    final game = gameFromReads([for (final p in positions(opera)) read(p.board, wrong: 3, random: random)]);
    // No later image backs up the last move, so it can be lost when its own squares are the wrong ones
    expect(game.sans.take(32), parseMoveText(opera).take(32));
  });

  test('fills in a move that has no image', () {
    final all = positions(opera)..removeAt(12);
    expect(gameFromReads([for (final p in all) read(p.board)]).moves, opera);
  });

  test('drops a move that was taken back', () {
    final all = positions(opera);
    final slip = all[9].play(all[9].parseSan('Nc3')!);
    final game = gameFromReads([for (final p in [...all.take(10), slip, ...all.skip(10)]) read(p.board)]);
    expect(game.moves, opera);
  });

  test('the input is planar and normalised', () {
    final image = img.Image(width: 644, height: 644)..clear(img.ColorRgb8(255, 0, 0));
    image.setPixelRgb(1, 0, 0, 255, 0);
    final input = chessqInput(image);
    expect(input.length, 3 * 644 * 644);
    expect(input[0], closeTo((1 - 0.485) / 0.229, 1e-5));
    expect(input[1], closeTo(-0.485 / 0.229, 1e-5));
    expect(input[644 * 644 + 1], closeTo((1 - 0.456) / 0.224, 1e-5));
    expect(input[2 * 644 * 644], closeTo(-0.406 / 0.225, 1e-5));
  });
}
