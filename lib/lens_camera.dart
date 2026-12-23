import 'dart:async';
import 'dart:io';

import 'package:chesscam_recorder/chesscam_recorder.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'linux_camera.dart';

const _methods = MethodChannel('chess_analyzer/lens');
const _events = EventChannel('chess_analyzer/frames');

/// A back lens. [zoom] is its field of view against the main lens: 1 for the main lens, about 0.6 for the ultra-wide.
class Lens {
  final String id;
  final double zoom;
  final int sensorOrientation;
  final bool isMain;

  /// False for a fixed-focus lens, which is sharp only from some distance (most ultra-wides).
  final bool canFocus;

  /// The webcam's name, on a computer.
  final String? name;
  const Lens(this.id, this.zoom, this.sensorOrientation, {required this.isMain, required this.canFocus, this.name});

  /// As phone makers label them: 0.65 shows as 0.6×. A second lens with the main lens's view is the macro lens on most
  /// phones.
  String get label {
    if (name != null) return name!;
    if (isMain) return '1×';
    if ((zoom - 1).abs() < 0.15) return 'Macro';
    return '${(zoom * 10).floor() / 10}×';
  }
}

/// The cameras to record with: the phone's back lenses, or a computer's webcams.
abstract class LensCamera {
  /// Finds the cameras, asking for permission where that is needed.
  static Future<LensCamera> start() => Platform.isLinux ? LinuxCamera.start() : PhoneCamera.start();

  /// The first is the one to start with.
  List<Lens> get lenses;

  /// The open lens.
  Lens? get lens;

  /// The frame size of the open lens, in sensor orientation.
  Size? get size;

  /// Clockwise rotation that makes the open lens's frames upright.
  int get rotation;

  /// Shows what the open lens sees, filling the space it is given.
  Widget preview();

  /// Opens [lens] and calls [onFrame] with its frames, timed by [clock] (ms). Errors go to [onError].
  Future<void> open(
      Lens lens, void Function(CameraFrame) onFrame, double Function() clock, void Function(String) onError);

  /// Focuses on ([x], [y]) of the upright picture (0 to 1) and holds focus there. False when the lens has fixed focus.
  Future<bool> focus(double x, double y);

  Future<void> pause();
  Future<void> resume();
  Future<void> close();
}

/// The phone's back lenses through Camera2 (LensCamera.kt), including the ones Xiaomi hides from the camera list, such
/// as the 0.6× ultra-wide. Shows the open lens on a texture and streams its frames.
class PhoneCamera implements LensCamera {
  final int _textureId;

  /// Widest first.
  @override
  final List<Lens> lenses;

  Lens? _lens;
  Size? _size;
  StreamSubscription<dynamic>? _frames;

  PhoneCamera._(this._textureId, this.lenses);

  /// Asks for the camera permission and finds the back lenses.
  static Future<PhoneCamera> start() async {
    final info = await _methods.invokeMapMethod<String, dynamic>('start');
    final raw = (info!['lenses'] as List).cast<Map>();
    final lenses = [
      for (var i = 0; i < raw.length; i++)
        Lens(raw[i]['id'] as String, (raw[i]['zoom'] as num).toDouble(), raw[i]['sensorOrientation'] as int,
            isMain: i == 0, canFocus: raw[i]['canFocus'] as bool? ?? false),
    ]..sort((a, b) => a.zoom.compareTo(b.zoom));
    if (lenses.isEmpty) throw StateError('No back camera found');
    return PhoneCamera._(info['textureId'] as int, lenses);
  }

  @override
  Widget preview() => Texture(textureId: _textureId);

  @override
  Lens? get lens => _lens;

  @override
  Size? get size => _size;

  /// With the phone held in portrait.
  @override
  int get rotation => _lens?.sensorOrientation ?? 90;

  @override
  Future<void> open(Lens lens, void Function(CameraFrame) onFrame, double Function() clock,
      void Function(String) onError) async {
    _lens = lens;
    final size = await _methods.invokeMapMethod<String, dynamic>('open', {'lensId': lens.id});
    _size = Size((size!['width'] as int).toDouble(), (size['height'] as int).toDouble());
    _frames ??= _events.receiveBroadcastStream().listen((event) {
      final m = event as Map;
      onFrame(CameraFrame(
        width: m['width'] as int,
        height: m['height'] as int,
        y: m['y'] as Uint8List,
        u: m['u'] as Uint8List,
        v: m['v'] as Uint8List,
        yRowStride: m['yRowStride'] as int,
        uvRowStride: m['uvRowStride'] as int,
        uvPixelStride: m['uvPixelStride'] as int,
        rotation: rotation,
        timestamp: clock(),
      ));
    }, onError: (Object e) => onError(e is PlatformException ? (e.message ?? e.code) : '$e'));
  }

  @override
  Future<bool> focus(double x, double y) async =>
      await _methods.invokeMethod<bool>('focus', {'x': x, 'y': y}) ?? false;

  @override
  Future<void> pause() => _methods.invokeMethod('pause');

  @override
  Future<void> resume() => _methods.invokeMethod('resume');

  @override
  Future<void> close() async {
    await _frames?.cancel();
    _frames = null;
    await pause();
  }
}
