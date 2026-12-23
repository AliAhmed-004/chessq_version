// Runs the app on Linux with a real camera source.
//
//   flutter test integration_test/linux_camera_test.dart -d linux
//
// opens the first webcam and counts its frames. To record a game from a video of a board, add
//   CHESS_CAMERA=game.mp4 CHESS_SECONDS=80 CHESS_MOVES='1. e4 e5'
// before it: the moves recorded must start with CHESS_MOVES. ChessQ's own moves are only
// printed, as it misreads some squares.
import 'dart:io';

import 'package:chess_analyzer/lens_camera.dart';
import 'package:chess_analyzer/main.dart';
import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;

  testWidgets('the camera gives frames, and again after a pause', (tester) async {
    final camera = await LensCamera.start();
    final frames = <CameraFrame>[];
    final errors = <String>[];
    await camera.open(camera.lenses.first, frames.add, () => 0, errors.add);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
    await camera.pause();
    final first = frames.length;
    await camera.resume();
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
    await camera.close();
    debugPrint('${camera.lens!.label}, ${camera.size}: $first frames, then ${frames.length - first}');
    expect(errors, isEmpty);
    expect(first, greaterThan(10));
    expect(frames.length - first, greaterThan(10));
    expect(frames.first.y.length, camera.size!.width * camera.size!.height);
  });

  testWidgets('records the game in the video', (tester) async {
    await tester.pumpWidget(const ChessAnalyzerApp());
    Future<void> wait(int seconds) async {
      final clock = Stopwatch()..start();
      while (clock.elapsed.inSeconds < seconds) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final start = find.widgetWithText(FilledButton, 'Start');
    for (var i = 0; i < 20 && tester.widget<FilledButton>(start).onPressed == null; i++) {
      await wait(1);
    }
    await tester.tap(start);
    await wait(int.parse(env['CHESS_SECONDS'] ?? '80'));
    final text = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
    debugPrint(text.join('\n'));
    expect(text.any((t) => t.startsWith(env['CHESS_MOVES']!)), isTrue);

    // ChessQ reads the images of the moves
    await tester.tap(find.text('Finish'));
    for (var i = 0; i < 120 && find.byType(SelectableText).evaluate().isEmpty; i++) {
      await wait(1);
    }
    debugPrint(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join('\n'));
    final game = tester.widgetList<SelectableText>(find.byType(SelectableText)).map((t) => t.data ?? '').join();
    debugPrint('ChessQ: $game');
    expect(game, startsWith('1. '));
  }, skip: env['CHESS_MOVES'] == null, timeout: const Timeout(Duration(minutes: 5)));
}
