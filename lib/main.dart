import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Balanced decoded image cache: smooth 120Hz scrolling without triggering
  // Android GPU texture eviction / OOM pressure on background -> resume.
  PaintingBinding.instance.imageCache.maximumSize = 160;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 72 << 20; // 72 MB

  // Edge-to-edge system chrome (Android 15+ Morphe nav inset compatibility)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  final appState = AppState();

  // Morphe `Hook exception handler`: records unhandled crashes safely (deferred)
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (appState.morphe.hookExceptionHandler) {
      appState.recordCrash('${details.exceptionAsString()}\n${details.stack}');
    }
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    if (appState.morphe.hookExceptionHandler) {
      appState.recordCrash('$error\n$stack');
    }
    return false;
  };

  // Mount AthenaApp immediately so its built-in splash renders on Frame 1
  // instead of holding the Android LaunchTheme window while prefs/uBlock init.
  runApp(AthenaApp(appState: appState));
  unawaited(appState.init());
}
