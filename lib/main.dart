import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'recorder_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Frames are turned upright for portrait; the recorder doesn't follow the device turning
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const ChessAnalyzerApp());
}

class ChessAnalyzerApp extends StatelessWidget {
  const ChessAnalyzerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chess Analyzer',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.brown, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: const RecorderScreen(),
    );
  }
}
