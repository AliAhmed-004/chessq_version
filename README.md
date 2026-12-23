# chess_analyzer

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## On Linux

Needs `ffmpeg` (with `ffplay` for the alert sound), which reads the camera.

```
tool/fetch_model.sh && tool/fetch_chessq.sh   # once
flutter run -d linux --release
```

It starts with an external webcam if there is one, else the built-in one; the lens button goes on to the next. To use
something else, set `CHESS_CAMERA` to a device (`/dev/video4`), a stream address or a video file:

```
CHESS_CAMERA=game.mp4 flutter run -d linux --release
```

An Android phone can be the webcam: load the `v4l2loopback` kernel module, then run
`scrcpy --video-source=camera --camera-facing=back --v4l2-sink=/dev/videoN --no-window`.

Games are saved in `~/.local/share/com.spudbyte.chess_analyzer.chessq/logs/`.
