import 'dart:async';
import 'dart:io';

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:dartchess/dartchess.dart' show Side, Square;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'board_overlay.dart';
import 'detection_view.dart';
import 'lens_camera.dart';
import 'move_images.dart';
import 'platform.dart';
import 'read_game_screen.dart';

const _modelAsset = 'assets/models/chesscam.tflite';

/// Points the back camera at a board and records the game.
class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> with WidgetsBindingObserver {
  LensCamera? _camera;
  // Whether the lens is open and showing
  bool _cameraOn = false;
  ChessModel? _model;
  ChessRecorder? _recorder;
  String _status = 'Loading the model…';
  String? _error;
  // Debug: what the model reads, and the game log
  bool _showDetection = false;
  Detection? _detection;
  bool _detectionUsed = false;
  bool _logging = true;
  GameLog? _log;
  Future<GameLog?>? _opening;
  // Debug: also save every image the model reads. Off here, as this app keeps one image for each recorded move
  bool _savingImages = const bool.fromEnvironment('TEST_GAMES', defaultValue: false);
  ImageLog? _images;
  // One image for each recorded move, read by ChessQ when the game is finished
  MoveImages? _moveImages;
  CameraFrame? _lastFrame;
  // The back lens in use, an index into _camera.lenses (widest first, so the ultra-wide when there is one)
  int _lensIndex = 0;
  bool _startingCamera = false;
  double _lastClock = 0;
  Game? _game;
  Roi? _roi;
  List<List<double>>? _corners;
  Size? _frameSize;
  double? _fps;
  // Recent worker and tracker times, for the debug strip
  final List<double> _workerMs = [];
  final List<double> _trackerMs = [];
  final List<double> _convertMs = [];
  int _histories = 0;
  final Stopwatch _clock = Stopwatch()..start();
  // The squares not yet set up for a new game, and a move made out of turn, while there are any
  List<int>? _setUpWrong;
  ExtraTurn? _extraTurn;

  // Vibrates and beeps, for a player who isn't looking at the phone
  static void _alert() {
    HapticFeedback.vibrate();
    unawaited(playAlert());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    try {
      final model = await ChessModel.fromAsset(_modelAsset, threads: const int.fromEnvironment('CHESSCAM_THREADS', defaultValue: 4));
      _model = model;
      model.keepInput = _savingImages;
      _recorder = ChessRecorder(
        detector: model,
        // The phone may stand at any side of the board
        upright: true,
        corrections: true,
        waitForStart: true,
        watchTurns: true,
        watchTakeBacks: true,
        tolerant: true,
        onWaiting: (wrong) => setState(() => _setUpWrong = wrong),
        onExtraTurn: (extra) {
          if (extra != null) _alert();
          setState(() => _extraTurn = extra);
        },
        onTakeBack: (g) {
          final last = g.moves.split(' ').where((w) => w.isNotEmpty).toList();
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
              content: Text(last.isEmpty ? 'Moves taken back: back to the start' : 'Moves taken back: back to after ${last.reversed.take(2).toList().reversed.join(' ')}')));
        },
        onUpdate: (g) {
          _log?.game(g.moves, _lastClock);
          _takeMoveImage(g);
          setState(() => _game = g);
        },
        onDetect: (d, used, clock) {
          _lastClock = clock;
          _logFrame(d, used, clock);
          if (_showDetection) {
            setState(() {
              _detection = d;
              _detectionUsed = used;
            });
          }
        },
        onFps: (fps) => setState(() => _fps = fps),
        onRoi: (roi) => setState(() => _roi = roi),
        onBoard: (corners) => setState(() => _corners = corners),
        onError: (e) => setState(() => _error = '${e.code}: ${e.message}'),
        onStats: (s) {
          _push(_workerMs, s.workerMs.fold(0.0, (a, b) => a + b));
          if (s.used) _push(_trackerMs, s.trackerMs);
          _push(_convertMs, _model?.lastConvertMs ?? 0);
          _histories = s.histories;
        },
      );
      setState(() => _status = 'Model loaded (${model.inputType} input). Starting the camera…');
      await _startCamera();
    } catch (e) {
      setState(() => _status = 'Failed to start: $e');
    }
  }

  void _push(List<double> list, double v) {
    list.add(v);
    if (list.length > 20) list.removeAt(0);
  }

  Future<void> _startCamera() async {
    if (_startingCamera) return;
    _startingCamera = true;
    try {
      final camera = _camera ??= await LensCamera.start();
      final lens = camera.lenses[_lensIndex % camera.lenses.length];
      await camera.open(lens, _onFrame, () => _clock.elapsedMicroseconds / 1000,
          (message) => mounted ? setState(() => _error = message) : null);
      if (!mounted) return;
      final size = camera.size!;
      final turned = camera.rotation == 90 || camera.rotation == 270;
      setState(() {
        _cameraOn = true;
        _frameSize = turned ? Size(size.height, size.width) : size;
        _status = 'Point the camera at the board, with all four corners in view, then press Start.';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'The camera failed to start: $e');
    } finally {
      _startingCamera = false;
    }
  }

  // Goes on to the next lens, widest first. Only while paused, as the board has to be found again.
  Future<void> _nextLens() async {
    final camera = _camera;
    if (camera == null || !_cameraOn || _startingCamera) return;
    // The board moves in the frame, so it is looked for afresh
    _recorder?.setRoi(null);
    setState(() {
      _lensIndex = (_lensIndex + 1) % camera.lenses.length;
      _cameraOn = false;
      _corners = null;
      _detection = null;
      _frameSize = null;
      _status = 'Switching the lens…';
    });
    await _startCamera();
  }

  String get _lensName {
    final camera = _camera;
    if (camera == null) return '';
    return 'lens ${camera.lens?.label ?? '?'}${camera.lens?.canFocus == false ? ' fixed focus' : ''} (${_lensIndex % camera.lenses.length + 1}/${camera.lenses.length})';
  }

  // Tap to focus: the board stays put, so focus is then held there
  Future<void> _focus(double x, double y) async {
    final camera = _camera;
    if (camera == null || !_cameraOn) return;
    final focused = await camera.focus(x, y);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(focused
              ? 'Focusing there, then holding focus'
              : 'This lens has fixed focus. If the board is blurry, move the phone a little farther away.')));
  }

  void _onFrame(CameraFrame frame) {
    final recorder = _recorder;
    if (recorder == null || !_cameraOn) return;
    _lastFrame = frame;
    recorder.addFrame(frame);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On a computer another window in front is no reason to stop recording
    if (Platform.isLinux) return;
    final camera = _camera;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (camera == null || !_cameraOn) return;
      _recorder?.pause();
      WakelockPlus.disable();
      setState(() => _cameraOn = false);
      camera.pause();
    } else if (state == AppLifecycleState.resumed && camera != null && !_cameraOn && !_startingCamera) {
      camera.resume().then((_) {
        if (mounted) setState(() => _cameraOn = true);
      });
    }
  }

  @override
  void dispose() {
    _closeLog();
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _camera?.close();
    // Stopping reports the rate once more, which this screen can no longer show
    _recorder?.onFps = null;
    _recorder?.dispose();
    _model?.close();
    super.dispose();
  }

  void _takeMoveImage(Game game) {
    final frame = _lastFrame, recorder = _recorder;
    final roi = recorder?.currentRoi;
    if (frame == null || recorder == null || roi == null) return;
    (_moveImages ??= MoveImages(DateTime.now())).take(frame, roi, recorder.turns, game.moves);
  }

  // Ends the game: ChessQ reads the images of its moves and works out the PGN
  Future<void> _finish() async {
    final images = _moveImages;
    final recorder = _recorder;
    if (images == null || recorder == null) return;
    if (recorder.recording) _toggle();
    // The camera is not needed meanwhile, and the phone is slow enough
    final camera = _camera;
    final wasOn = _cameraOn;
    setState(() => _cameraOn = false);
    await camera?.pause();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ReadGameScreen(images: images, recorded: recorder.game.moves)));
    if (!mounted || !wasOn) return;
    await camera?.resume();
    if (mounted) setState(() => _cameraOn = true);
  }

  // Writes the read to this game's log, opening it on the first read
  void _logFrame(Detection d, bool used, double clock) {
    if (!_logging) return;
    final log = _log;
    if (log != null) {
      log.frame(d, used, clock);
      final input = d.input;
      if (_savingImages && input != null) _images?.add(input, clock);
      return;
    }
    _opening ??= () async {
      final dir = await gamesFolder();
      final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final path = '${dir.path}/logs/game-$stamp';
      final opened = await GameLog.create('$path.bin');
      if (_savingImages) {
        try {
          _images = await ImageLog.create('$path.images');
        } catch (e) {
          if (mounted) setState(() => _error = 'Images are not being saved: $e');
        }
      }
      _log = opened;
      return opened;
    }();
  }

  Future<String?> _closeLog() async {
    final opening = _opening;
    _opening = null;
    final log = _log ?? await opening;
    _log = null;
    if (log == null) return null;
    final images = _images;
    _images = null;
    await log.close();
    await images?.close();
    final saved = images == null
        ? ''
        : ', ${images.written} images'
            '${images.dropped > 0 ? ', ${images.dropped} dropped' : ''}'
            '${images.error != null ? ', stopped by ${images.error}' : ''}';
    return '${log.path} (${log.frames} reads$saved)';
  }

  void _toggleDetection() {
    setState(() {
      _showDetection = !_showDetection;
      _model?.keepInput = _showDetection || _savingImages;
      if (!_showDetection) _detection = null;
    });
  }

  // Images go with a game's log from its first read, so the choice is made before the game starts
  void _toggleImages() {
    setState(() {
      _savingImages = !_savingImages;
      if (_savingImages) _logging = true;
      _model?.keepInput = _showDetection || _savingImages;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_savingImages
            ? 'Test game: the images the model reads are saved on this phone'
            : 'Images are no longer saved')));
  }

  Future<void> _toggleLogging() async {
    final wasLogging = _logging;
    setState(() {
      _logging = !_logging;
      if (!_logging) _savingImages = false;
      _model?.keepInput = _showDetection || _savingImages;
    });
    if (wasLogging) {
      final saved = await _closeLog();
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Log saved: $saved')));
      }
    }
  }

  void _toggle() {
    final r = _recorder;
    if (r == null) return;
    setState(() {
      if (r.recording) {
        r.pause();
        WakelockPlus.disable();
      } else {
        r.start();
        WakelockPlus.enable();
        _error = null;
      }
    });
  }

  void _newGame() {
    _closeLog().then((saved) {
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Log saved: $saved')));
      }
    });
    _moveImages = null;
    _recorder?.reset();
    setState(() => _game = _recorder?.game);
  }

  void _undo() {
    final r = _recorder;
    if (r == null) return;
    final board = makeBoard(moves: r.game.moves, start: r.game.start);
    if (board.history.isEmpty) return;
    board.undo();
    r.setGame(moves: board.moves);
    _log?.game(board.moves, _lastClock);
    setState(() => _game = r.game);
  }

  Future<void> _copyPgn() async {
    final r = _recorder;
    if (r == null) return;
    final now = DateTime.now();
    final date = '${now.year}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')}';
    await Clipboard.setData(ClipboardData(text: r.pgn({'Date': date})));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PGN copied')));
  }

  double _avg(List<double> l) => l.isEmpty ? 0 : l.reduce((a, b) => a + b) / l.length;

  @override
  Widget build(BuildContext context) {
    final recording = _recorder?.recording ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Chess Analyzer'), actions: [
        IconButton(
          onPressed: _toggleDetection,
          icon: Icon(_showDetection ? Icons.visibility : Icons.visibility_outlined),
          tooltip: 'Show what the model reads',
        ),
        IconButton(
          onPressed: recording || !_cameraOn || (_camera?.lenses.length ?? 0) < 2 ? null : _nextLens,
          icon: const Icon(Icons.cameraswitch_outlined),
          tooltip: 'Next lens',
        ),
        IconButton(
          onPressed: _opening != null ? null : _toggleImages,
          icon: Icon(_savingImages ? Icons.photo_library : Icons.photo_library_outlined,
              color: _savingImages ? Colors.redAccent : null),
          tooltip: 'Save the images of a test game',
        ),
        IconButton(
          onPressed: _toggleLogging,
          icon: Icon(_logging ? Icons.save : Icons.save_outlined, color: _logging ? Colors.redAccent : null),
          tooltip: 'Log reads to a file',
        ),
        IconButton(onPressed: _copyPgn, icon: const Icon(Icons.copy), tooltip: 'Copy PGN'),
      ]),
      body: SafeArea(
        child: Column(children: [
          if (recording) ?_notice(),
          Expanded(child: _preview()),
          _debugStrip(),
          if (_showDetection) DetectionStatus(detection: _detection, used: _detectionUsed, game: _game, waiting: _setUpWrong != null),
          _movesPanel(),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _cameraOn ? _toggle : null,
                  icon: Icon(recording ? Icons.pause : Icons.fiber_manual_record),
                  label: Text(recording ? 'Pause' : 'Start'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _undo, child: const Text('Undo')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _newGame, child: const Text('New game')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _moveImages == null ? null : _finish, child: const Text('Finish')),
            ]),
          ),
        ]),
      ),
    );
  }

  // What the player must do before the game goes on
  Widget? _notice() {
    final extra = _extraTurn, wrong = _setUpWrong;
    final String text;
    if (extra != null) {
      final mover = extra.side == Side.white ? 'White' : 'Black';
      final other = extra.side == Side.white ? 'Black' : 'White';
      text = "$mover moved (${extra.san}), but it's $other's turn.\nPut the piece back, or make $other's move.";
    } else if (wrong != null) {
      final names = wrong.map((s) => Square(s).name).toList();
      text = 'Set up the start position.\n'
          '${names.length > 8 ? '${names.length} squares are not ready' : 'Check ${names.isEmpty ? 'that the board is still' : names.join(', ')}'}';
    } else {
      return null;
    }
    return Container(
      width: double.infinity,
      color: extra != null ? Colors.red.shade900 : Colors.blueGrey.shade800,
      padding: const EdgeInsets.all(12),
      child: Text(text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
    );
  }

  Widget _preview() {
    final camera = _camera;
    final frame = _frameSize;
    if (camera == null || !_cameraOn || frame == null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_status, textAlign: TextAlign.center)));
    }
    return Center(
      child: AspectRatio(
        aspectRatio: frame.width / frame.height,
        child: Stack(fit: StackFit.expand, children: [
          LayoutBuilder(
            builder: (context, box) => GestureDetector(
              onTapUp: (d) => _focus(d.localPosition.dx / box.maxWidth, d.localPosition.dy / box.maxHeight),
              child: camera.preview(),
            ),
          ),
          CustomPaint(
            painter: BoardOverlay(
              frameSize: frame,
              roi: _roi,
              corners: _corners,
              reading: _showDetection ? _detection : null,
              expected: _showDetection ? labelsFromFen(_game?.fen ?? startFen) : null,
            ),
          ),
        ]),
      ),
    );
  }

  Widget _debugStrip() {
    final style = Theme.of(context).textTheme.bodySmall;
    final looking = (_recorder?.recording ?? false) && _roi == null;
    return Container(
      width: double.infinity,
      color: Colors.black54,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        [
          if (_frameSize != null) '${_frameSize!.width.toInt()}×${_frameSize!.height.toInt()}',
          if (_camera != null) _lensName,
          _fps == null ? 'paused' : '${_fps!.toStringAsFixed(1)} fps',
          'read ${_avg(_workerMs).toStringAsFixed(0)} ms (convert ${_avg(_convertMs).toStringAsFixed(0)})',
          'tracker ${_avg(_trackerMs).toStringAsFixed(1)} ms',
          'histories $_histories',
          'turned ${90 * (_recorder?.turns ?? 0)}°',
          if (looking) 'looking for the board…',
          if (_error != null) _error!,
        ].join(' · '),
        style: style,
      ),
    );
  }

  Widget _movesPanel() {
    final moves = _game?.moves ?? '';
    return Container(
      width: double.infinity,
      height: 96,
      padding: const EdgeInsets.all(8),
      child: SingleChildScrollView(
        reverse: true,
        child: Text(moves.isEmpty ? 'No moves yet' : moves,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
      ),
    );
  }
}
