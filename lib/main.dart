import 'package:bitsdojo_window/bitsdojo_window.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'src/ui/workspace.dart';
export 'src/ui/workspace.dart' show StudioView, StudioShell, StudioLogoMark;
export 'src/ui/timeline_editor.dart' show TimelineEditor;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const StudioApp());
  doWhenWindowReady(() {
    appWindow.minSize = const Size(1100, 700);
    appWindow.size = const Size(1440, 900);
    appWindow.alignment = Alignment.center;
    appWindow.title = 'Bootcamp Video Studio';
    appWindow.show();
  });
}

class StudioApp extends StatelessWidget {
  const StudioApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Bootcamp Video Studio',
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xff10141b),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff7086ff),
        brightness: Brightness.dark,
        surface: const Color(0xff171d27),
      ),
      fontFamily: 'Segoe UI',
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: const Color(0xff202936),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      ),
    ),
    home: const StudioShell(),
  );
}
