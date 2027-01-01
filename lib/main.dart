import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'services/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Generous in-memory decoded image cache for jank-free 120Hz scrolling
  PaintingBinding.instance.imageCache.maximumSize = 250;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 120 << 20; // 120 MB

  // Edge-to-edge system chrome (Android 15+ Morphe nav inset compatibility)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );

  final appState = AppState();

  // Morphe `Hook exception handler`: records unhandled crashes locally when enabled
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

  await appState.init();
  runApp(AthenaApp(appState: appState));
}
