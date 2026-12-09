import 'dart:async';

import 'package:camera/camera.dart';
import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'board_overlay.dart';

const _modelAsset = 'assets/models/chesscam.tflite';

/// Points the back camera at a board and records the game.
class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  ChessModel? _model;
  ChessRecorder? _recorder;
  String _status = 'Loading the model…';
  String? _error;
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
  int _rotation = 90;
  final Stopwatch _clock = Stopwatch()..start();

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
      _recorder = ChessRecorder(
        detector: model,
        onUpdate: (g) => setState(() => _game = g),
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
    final cameras = await availableCameras();
    final back = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cameras.first);
    final camera = CameraController(back, ResolutionPreset.high,
        enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
    await camera.initialize();
    _rotation = uprightRotation(back, DeviceOrientation.portraitUp);
    await camera.startImageStream(_onImage);
    setState(() {
      _camera = camera;
      _status = 'Point the camera at the board, with all four corners in view, then press Start.';
    });
  }

  void _onImage(CameraImage image) {
    final recorder = _recorder;
    if (recorder == null) return;
    final frame = cameraFrameFromImage(image, _rotation, _clock.elapsedMicroseconds / 1000);
    if (_frameSize == null) {
      setState(() => _frameSize = Size(frame.uprightWidth.toDouble(), frame.uprightHeight.toDouble()));
    }
    recorder.addFrame(frame);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final camera = _camera;
    if (camera == null) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _recorder?.pause();
      WakelockPlus.disable();
      _camera = null;
      camera.dispose();
      setState(() {});
    } else if (state == AppLifecycleState.resumed && _model != null) {
      _startCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _camera?.dispose();
    _recorder?.dispose();
    _model?.close();
    super.dispose();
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
        IconButton(onPressed: _copyPgn, icon: const Icon(Icons.copy), tooltip: 'Copy PGN'),
      ]),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: _preview()),
          _debugStrip(),
          _movesPanel(),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _camera == null ? null : _toggle,
                  icon: Icon(recording ? Icons.pause : Icons.fiber_manual_record),
                  label: Text(recording ? 'Pause' : 'Start'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _undo, child: const Text('Undo')),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _newGame, child: const Text('New game')),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _preview() {
    final camera = _camera;
    final frame = _frameSize;
    if (camera == null || !camera.value.isInitialized || frame == null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_status, textAlign: TextAlign.center)));
    }
    return Center(
      child: AspectRatio(
        aspectRatio: frame.width / frame.height,
        child: Stack(fit: StackFit.expand, children: [
          CameraPreview(camera),
          CustomPaint(painter: BoardOverlay(frameSize: frame, roi: _roi, corners: _corners)),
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
          _fps == null ? 'paused' : '${_fps!.toStringAsFixed(1)} fps',
          'read ${_avg(_workerMs).toStringAsFixed(0)} ms (convert ${_avg(_convertMs).toStringAsFixed(0)})',
          'tracker ${_avg(_trackerMs).toStringAsFixed(1)} ms',
          'histories $_histories',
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
