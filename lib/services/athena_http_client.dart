import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Shared, lifecycle-aware HTTP client pool for all Athena network services.
///
/// Enforces explicit socket `connectionTimeout` and short `idleTimeout` so
/// Android Doze / Wi-Fi↔Cellular transitions never leave half-open sockets
/// hanging for ~127s, and supports instant pool recycling via [reset] when the
/// app resumes from background.
class AthenaHttpClient extends http.BaseClient {
  IOClient _inner;
  bool _closed = false;

  AthenaHttpClient() : _inner = _createIoClient();

  static IOClient _createIoClient() {
    final io = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 6
      ..autoUncompress = true;
    return IOClient(io);
  }

  /// Closes the underlying socket pool and swaps in a fresh [IOClient].
  /// Called on Android `AppLifecycleState.resumed` after >10s backgrounded
  /// so dead NAT/Doze keep-alive sockets are never reused.
  void reset() {
    if (_closed) return;
    final old = _inner;
    _inner = _createIoClient();
    try {
      old.close();
    } catch (_) {}
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed) {
      throw http.ClientException('AthenaHttpClient has been closed');
    }
    return _inner.send(request);
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    try {
      _inner.close();
    } catch (_) {}
    super.close();
  }
}
