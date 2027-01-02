import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Shared, lifecycle-aware HTTP client pool for all Athena network services.
///
/// Enforces explicit socket `connectionTimeout` and short `idleTimeout` so
/// Android Doze / Wi-Fi↔Cellular transitions never leave half-open sockets
/// hanging for ~127s, and supports graceful pool recycling via [reset] when
/// the app resumes from background without aborting in-flight downloads.
class AthenaHttpClient extends http.BaseClient {
  HttpClient _rawHttp;
  IOClient _inner;
  bool _closed = false;

  AthenaHttpClient._(this._rawHttp, this._inner);

  factory AthenaHttpClient() {
    final raw = _createRawHttp();
    return AthenaHttpClient._(raw, IOClient(raw));
  }

  static HttpClient _createRawHttp() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 10)
      ..maxConnectionsPerHost = 6
      ..autoUncompress = true;
  }

  /// Gracefully closes idle sockets (`force: false`, preserving in-flight
  /// downloads/uploads) and swaps in a fresh [HttpClient] + [IOClient].
  void reset() {
    if (_closed) return;
    final oldRaw = _rawHttp;
    final nextRaw = _createRawHttp();
    _rawHttp = nextRaw;
    _inner = IOClient(nextRaw);
    try {
      oldRaw.close(force: false);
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
      _rawHttp.close(force: true);
    } catch (_) {}
    super.close();
  }
}
