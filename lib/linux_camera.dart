import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/widgets.dart';

import 'lens_camera.dart';

const _maxWidth = 1280;
const _fps = 15;

/// A webcam, or anything else ffmpeg can open.
class _Source {
  final Lens lens;
  final List<String> input;
  final int width, height;
  const _Source(this.lens, this.input, this.width, this.height);
}

/// The cameras of a Linux computer, read by ffmpeg, as Flutter has no camera plugin for Linux. A phone can stand in for
/// a webcam through v4l2loopback (`scrcpy --video-source=camera --v4l2-sink=/dev/videoN`).
///
/// The environment variable CHESS_CAMERA gives another source instead: a device, a stream's address or a video file.
class LinuxCamera implements LensCamera {
  final List<_Source> _sources;
  final ValueNotifier<ui.Image?> _picture = ValueNotifier(null);
  _Source? _source;
  Process? _process;
  void Function(CameraFrame)? _onFrame;
  double Function()? _clock;
  void Function(String)? _onError;
  bool _drawing = false;
  bool _closed = false;

  LinuxCamera._(this._sources);

  static Future<LinuxCamera> start() async {
    final given = Platform.environment['CHESS_CAMERA'];
    try {
      final sources = given != null && given.isNotEmpty ? [await _givenSource(given)] : await _webcams();
      if (sources.isEmpty) {
        throw StateError('No webcam found. Plug one in, or set CHESS_CAMERA to a device, stream address or video file');
      }
      return LinuxCamera._(sources);
    } on ProcessException {
      throw StateError('ffmpeg is needed to read the camera. Install it and start the app again');
    }
  }

  static Future<_Source> _givenSource(String given) async {
    if (given.startsWith('/dev/video')) {
      final source = await _webcam(given, given);
      if (source == null) throw StateError('$given gives no colour picture');
      return source;
    }
    final probe = await Process.run('ffprobe', [
      '-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=width,height', '-of', 'csv=p=0:s=x', given, //
    ]);
    final size = RegExp(r'(\d+)x(\d+)').firstMatch('${probe.stdout}');
    if (size == null) throw StateError('Could not open $given: ${'${probe.stderr}'.trim()}');
    var width = int.parse(size[1]!), height = int.parse(size[2]!);
    if (width > _maxWidth) {
      height = height * _maxWidth ~/ width;
      width = _maxWidth;
    }
    final isFile = File(given).existsSync();
    // A file is played at its own speed, as a camera would show it
    return _Source(_lens(given, given.split('/').last), [if (isFile) '-re', '-i', given], width & ~1, height & ~1);
  }

  static Lens _lens(String id, String name) => Lens(id, 1, 0, isMain: true, canFocus: false, name: name);

  static Future<List<_Source>> _webcams() async {
    final root = Directory('/sys/class/video4linux');
    if (!root.existsSync()) return [];
    final found = <_Source>[];
    final entries = root.listSync()..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in entries) {
      String read(String file) => File('${entry.path}/$file').readAsStringSync().trim();
      // The other nodes of a webcam carry no pictures
      if (read('index') != '0') continue;
      final source = await _webcam('/dev/${entry.path.split('/').last}', read('name'));
      if (source != null) found.add(source);
    }
    // A built-in webcam faces the player, so any other comes first
    bool builtIn(_Source s) => s.lens.label.contains('Integrated');
    return [...found.where((s) => !builtIn(s)), ...found.where(builtIn)];
  }

  /// The webcam at [device] at its largest size up to 1280 wide; null when it has no colour picture (infrared).
  static Future<_Source?> _webcam(String device, String name) async {
    final listed = await Process.run('ffmpeg', ['-hide_banner', '-f', 'v4l2', '-list_formats', 'all', '-i', device]);
    final best = bestWebcamFormat('${listed.stderr}');
    if (best == null) return null;
    final (format, width, height) = best;
    return _Source(
        _lens(device, name),
        ['-f', 'v4l2', '-input_format', format, '-video_size', '${width}x$height', '-i', device],
        width & ~1,
        height & ~1);
  }

  @override
  List<Lens> get lenses => [for (final s in _sources) s.lens];

  @override
  Lens? get lens => _source?.lens;

  @override
  ui.Size? get size => _source == null ? null : ui.Size(_source!.width.toDouble(), _source!.height.toDouble());

  @override
  int get rotation => 0;

  @override
  Widget preview() => ValueListenableBuilder(
      valueListenable: _picture, builder: (_, image, _) => RawImage(image: image, fit: BoxFit.fill));

  @override
  Future<void> open(Lens lens, void Function(CameraFrame) onFrame, double Function() clock,
      void Function(String) onError) async {
    await pause();
    _source = _sources.firstWhere((s) => s.lens.id == lens.id);
    _onFrame = onFrame;
    _clock = clock;
    _onError = onError;
    await resume();
  }

  @override
  Future<void> resume() async {
    final source = _source;
    if (source == null || _process != null || _closed) return;
    final process = await Process.start('ffmpeg', [
      '-hide_banner', '-loglevel', 'error', '-nostdin', ...source.input, '-an', //
      // Full range BT.601, as the phone's camera gives
      '-vf', 'fps=$_fps,scale=${source.width}:${source.height}:out_range=full:out_color_matrix=bt601,format=yuv420p',
      '-f', 'rawvideo', 'pipe:1', //
    ]);
    _process = process;
    var problem = '';
    final errors = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((text) {
      if (text.trim().isNotEmpty) problem = text.trim().split('\n').last;
    }).asFuture<void>();
    final frames = FrameSplitter(source.width * source.height * 3 ~/ 2, (bytes) {
      if (identical(_process, process)) _frame(source, bytes);
    });
    process.stdout.listen(frames.add);
    unawaited(process.exitCode.then((code) async {
      await errors;
      // Ended by itself, not by pause
      if (!identical(_process, process)) return;
      _process = null;
      _onError?.call(code == 0 ? 'The video has ended' : 'The camera stopped: $problem');
    }));
  }

  void _frame(_Source source, Uint8List bytes) {
    final w = source.width, h = source.height, luma = w * h, chroma = luma ~/ 4;
    final frame = CameraFrame(
      width: w,
      height: h,
      y: Uint8List.sublistView(bytes, 0, luma),
      u: Uint8List.sublistView(bytes, luma, luma + chroma),
      v: Uint8List.sublistView(bytes, luma + chroma),
      yRowStride: w,
      uvRowStride: w ~/ 2,
      uvPixelStride: 1,
      rotation: 0,
      timestamp: _clock!(),
    );
    _onFrame!(frame);
    _draw(frame);
  }

  void _draw(CameraFrame frame) {
    if (_drawing || _closed) return;
    _drawing = true;
    final step = (frame.width / 640).ceil();
    final width = frame.width ~/ step, height = frame.height ~/ step;
    ui.decodeImageFromPixels(previewPixels(frame, step), width, height, ui.PixelFormat.rgba8888, (image) {
      _drawing = false;
      if (_closed) return image.dispose();
      final old = _picture.value;
      _picture.value = image;
      // The old picture may still be on screen until the next frame is drawn
      if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    });
  }

  /// Webcams focus by themselves or not at all.
  @override
  Future<bool> focus(double x, double y) async => false;

  @override
  Future<void> pause() async {
    final process = _process;
    _process = null;
    if (process == null) return;
    process.kill();
    // The device is busy until ffmpeg has let go of it
    await process.exitCode;
  }

  @override
  Future<void> close() async {
    _closed = true;
    await pause();
  }
}

/// The best (format, width, height) in ffmpeg's list of a webcam's formats: the largest up to 1280 wide, compressed
/// when there is a choice, as few webcams send large raw pictures at full speed. Null when it has only grey pictures.
(String, int, int)? bestWebcamFormat(String list) {
  (String, int, int)? best;
  for (final line in list.split('\n')) {
    final m = RegExp(r'(Raw|Compressed)\s*:\s*(\S+)\s*:.*?:((?:\s+\d+x\d+)+)\s*$').firstMatch(line);
    if (m == null || m[2]!.startsWith('gray') || m[2] == 'Unsupported') continue;
    for (final size in RegExp(r'(\d+)x(\d+)').allMatches(m[3]!)) {
      final w = int.parse(size[1]!), h = int.parse(size[2]!);
      if (w > _maxWidth) continue;
      final area = w * h, most = best == null ? 0 : best.$2 * best.$3;
      if (area > most || (area == most && m[1] == 'Compressed')) best = (m[2]!, w, h);
    }
  }
  return best;
}

/// Cuts a stream of bytes into frames of [size] bytes.
class FrameSplitter {
  final int size;
  final void Function(Uint8List) onFrame;
  Uint8List _buffer;
  int _filled = 0;
  FrameSplitter(this.size, this.onFrame) : _buffer = Uint8List(size);

  void add(List<int> bytes) {
    var at = 0;
    while (at < bytes.length) {
      final n = bytes.length - at < size - _filled ? bytes.length - at : size - _filled;
      _buffer.setRange(_filled, _filled + n, bytes, at);
      _filled += n;
      at += n;
      if (_filled == size) {
        final full = _buffer;
        // A new buffer, as the reader may still hold the last frame
        _buffer = Uint8List(size);
        _filled = 0;
        onFrame(full);
      }
    }
  }
}

/// One pixel in [step] each way of an unturned frame, as RGBA.
Uint8List previewPixels(CameraFrame f, int step) {
  final width = f.width ~/ step, height = f.height ~/ step;
  final out = Uint8List(width * height * 4);
  int clamp(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);
  var o = 0;
  for (var row = 0; row < height; row++) {
    final y = row * step;
    for (var column = 0; column < width; column++) {
      final x = column * step;
      final l = f.y[y * f.yRowStride + x];
      final at = (y >> 1) * f.uvRowStride + (x >> 1) * f.uvPixelStride;
      final u = f.u[at] - 128, v = f.v[at] - 128;
      out[o++] = clamp(l + ((359 * v) >> 8));
      out[o++] = clamp(l - ((88 * u + 183 * v) >> 8));
      out[o++] = clamp(l + ((454 * u) >> 8));
      out[o++] = 255;
    }
  }
  return out;
}
