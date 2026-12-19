# Test games

Short known games to play on a real board while the app records, so every true move is known.

## Recording

1. Put the phone on its stand with the whole board in view. Try each lens with the **Next lens** button; the strip under
   the preview shows which one is in use.
2. Set up the start position and press the **photos** button (it turns red). Do this before Start.
3. Press **Start** and play the moves below at a normal pace, letting your hand pass over the board as it would in a
   real game. Play the captures in game 2, moves 4 to 7, quickly.
4. Don't use Undo or correct anything, even when the Move List is wrong.
5. At the end press **New game**. This closes the files. Write down the file name it shows, which game it was, the set,
   the light and the lens.

| Game | Half-moves | Covers |
|---|---|---|
| [1-opera.pgn](1-opera.pgn) | 33 | Captures, long castling, checks, mate |
| [2-promotion.pgn](2-promotion.pgn) | 19 | Four captures in a row, promotion, short castling on both sides |
| [3-en-passant.pgn](3-en-passant.pgn) | 17 | En passant, castling on both sides |

For the light test, play game 1 twice with the same set, lens and phone position: once in bright light, once in dim.

## Checking

Logs are on the phone in `Android/data/com.spudbyte.chess_analyzer/files/logs/`. Uninstalling the app deletes them.
Copy them out of the repo, as the images may show people and must not go into git:

```
adb pull /sdcard/Android/data/com.spudbyte.chess_analyzer/files/logs ~/chess-logs
cd ../chesscam_recorder
dart run tool/replay_log.dart ~/chess-logs/game-X.bin --truth ../chess_analyzer/docs/test-games/1-opera.pgn
dart run tool/extract_images.dart ~/chess-logs/game-X.images ~/chess-logs/game-X --every 10
```
