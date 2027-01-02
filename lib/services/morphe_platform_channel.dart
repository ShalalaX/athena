import 'package:flutter/services.dart';

/// Bridge to Android native capabilities wired in `MainActivity.kt`
/// for Morphe Tweaks (high refresh rate, download completion notifications,
/// and OAuth / Reddit deep-link capture).
class MorphePlatformChannel {
  static const MethodChannel _channel = MethodChannel('dev.athena.athena/morphe');

  static void setDeepLinkHandler(void Function(String uri)? onDeepLink) {
    if (onDeepLink == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink' && call.arguments is String) {
        onDeepLink(call.arguments as String);
      }
    });
  }

  static Future<String?> getInitialDeepLink() async {
    try {
      return await _channel.invokeMethod<String>('getInitialDeepLink');
    } catch (_) {
      return null;
    }
  }

  /// Requests Android's highest supported display refresh rate (Morphe:
  /// `Prefer high refresh rate`).
  static Future<double> setHighRefreshRate(bool enabled) async {
    try {
      final hz = await _channel.invokeMethod<double>(
        'setHighRefreshRate',
        {'enabled': enabled},
      );
      return hz ?? 60.0;
    } catch (_) {
      return 60.0;
    }
  }

  /// Checks whether the device is currently on Wi-Fi or Ethernet (for
  /// Wi-Fi-only inline video preview playback without extra plugins).
  static Future<bool> isOnWifi() async {
    try {
      final result = await _channel.invokeMethod<bool>('isOnWifi');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Posts a visible Android completion notification when media finishes
  /// saving (Morphe: `Fix download completed notification visibility`).
  static Future<void> showDownloadCompleteNotification({
    required String title,
    required String body,
    required bool visible,
  }) async {
    try {
      await _channel.invokeMethod<bool>(
        'showDownloadCompleteNotification',
        {
          'title': title,
          'body': body,
          'visible': visible,
        },
      );
    } catch (_) {}
  }
}
