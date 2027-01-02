import 'dart:convert';
import 'dart:isolate';
import 'package:http/http.dart' as http;

class CustomJsonEndpointService {
  /// Joins [baseUrl] and [pathTemplate] cleanly without duplicating overlapping
  /// path prefixes (e.g. `https://api.example.com/api/v1` + `/api/v1/users/1`
  /// -> `https://api.example.com/api/v1/users/1`).
  static String joinUrl(String baseUrl, String path) {
    final cleanBase = baseUrl.trim().replaceFirst(RegExp(r'/$'), '');
    final cleanPath = path.trim();
    if (cleanPath.startsWith('http://') || cleanPath.startsWith('https://')) {
      return cleanPath;
    }
    final normalizedPath = cleanPath.startsWith('/') ? cleanPath : '/$cleanPath';
    final baseUri = Uri.tryParse(cleanBase);
    if (baseUri != null && baseUri.path.isNotEmpty && baseUri.path != '/') {
      final basePathClean = baseUri.path.replaceFirst(RegExp(r'/$'), '');
      if (normalizedPath == basePathClean ||
          normalizedPath.startsWith('$basePathClean/')) {
        final origin =
            '${baseUri.scheme}://${baseUri.host}${baseUri.hasPort ? ':${baseUri.port}' : ''}';
        return '$origin$normalizedPath';
      }
    }
    return '$cleanBase$normalizedPath';
  }

  /// Returns any unresolved `{placeholder}` tokens remaining after interpolation.
  static List<String> unresolvedTokens(String path) {
    return RegExp(r'\{([^}]+)\}')
        .allMatches(path)
        .map((m) => m.group(1)!.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Interpolates `{id}`, `{username}`, `{offset}` tokens in [template].
  static String interpolate(
    String template, {
    required String id,
    String? username,
    int offset = 0,
  }) {
    return template
        .replaceAll('{id}', Uri.encodeComponent(id))
        .replaceAll('{username}', Uri.encodeComponent(username ?? id))
        .replaceAll('{offset}', offset.toString());
  }

  /// Evaluates a minimal JSONPath expression against [root].
  /// Supports: `$`, dot notation `$.a.b`, bare `a.b`, array indices `$.a[0].b`,
  /// and wildcard mapping `$.a[*].b` (recursively maps remaining tokens across
  /// every element of a list).
  static dynamic evaluateJsonPath(dynamic root, String? expression) {
    final expr = expression?.trim();
    if (expr == null || expr.isEmpty || expr == r'$') return root;

    var normalized = expr.startsWith(r'$') ? expr.substring(1) : expr;
    if (normalized.isEmpty) return root;
    // Allow bare paths like `name` or `items[0].url` without a leading dot
    if (!normalized.startsWith('.') && !normalized.startsWith('[')) {
      normalized = '.$normalized';
    }

    final tokens = <Object>[];
    final regex = RegExp(r'\.([A-Za-z0-9_\-]+)|\[(\d+|\*)\]');
    for (final m in regex.allMatches(normalized)) {
      if (m.group(1) != null) {
        tokens.add(m.group(1)!);
      } else if (m.group(2) == '*') {
        tokens.add('*');
      } else {
        tokens.add(int.parse(m.group(2)!));
      }
    }
    if (tokens.isEmpty) return null;

    return _evalTokens(root, tokens, 0);
  }

  static dynamic _evalTokens(dynamic current, List<Object> tokens, int idx) {
    if (current == null || idx >= tokens.length) return current;
    final token = tokens[idx];

    if (token is String && token == '*') {
      if (current is! List) return null;
      if (idx + 1 >= tokens.length) return current;
      final out = <dynamic>[];
      for (final item in current) {
        final mapped = _evalTokens(item, tokens, idx + 1);
        if (mapped is List) {
          out.addAll(mapped);
        } else if (mapped != null) {
          out.add(mapped);
        }
      }
      return out;
    }

    if (token is int) {
      if (current is List && token >= 0 && token < current.length) {
        return _evalTokens(current[token], tokens, idx + 1);
      }
      return null;
    }

    if (token is String) {
      if (current is Map && current.containsKey(token)) {
        return _evalTokens(current[token], tokens, idx + 1);
      }
      // Also support mapping a field directly across a list (e.g. `$.items.url`)
      if (current is List) {
        final out = <dynamic>[];
        for (final item in current) {
          final mapped = _evalTokens(item, tokens, idx);
          if (mapped is List) {
            out.addAll(mapped);
          } else if (mapped != null) {
            out.add(mapped);
          }
        }
        return out;
      }
      return null;
    }

    return null;
  }

  /// Fetches JSON from [url] with merged headers (case-insensitive override of
  /// default `Accept: application/json` when user supplies their own `Accept`).
  /// Enforces http/https schemes and a 10MB body guard.
  static Future<dynamic> fetchJson({
    required String url,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https') ||
        uri.host.isEmpty) {
      throw FormatException('Invalid HTTP(S) URL: $url');
    }
    final hasCustomAccept =
        headers.keys.any((k) => k.trim().toLowerCase() == 'accept');
    final hasCustomUa =
        headers.keys.any((k) => k.trim().toLowerCase() == 'user-agent');
    final merged = <String, String>{
      if (!hasCustomAccept) 'Accept': 'application/json',
      if (!hasCustomUa) 'User-Agent': 'AthenaAndroid/1.3',
      ...headers,
    };
    final response = await http.get(uri, headers: merged).timeout(timeout);
    if (response.bodyBytes.length > 10 * 1024 * 1024) {
      throw const HttpException('Response exceeded 10MB safety limit.');
    }
    final trimmed = response.body.trimLeft();
    final isHtml = trimmed.startsWith('<!') ||
        trimmed.toLowerCase().startsWith('<html');

    if (response.statusCode == 403 || response.statusCode == 503) {
      final lower = trimmed.toLowerCase();
      if (isHtml &&
          (lower.contains('cloudflare') ||
              lower.contains('just a moment') ||
              lower.contains('attention required') ||
              lower.contains('ddos') ||
              lower.contains('challenge'))) {
        throw HttpException(
          'Blocked by site firewall / bot challenge (HTTP ${response.statusCode}) on ${uri.host}. '
          'This API blocks direct non-browser requests.',
        );
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'HTTP ${response.statusCode} for ${uri.path.isEmpty ? '/' : uri.path}',
      );
    }
    if (isHtml) {
      throw HttpException(
        'Endpoint returned HTML instead of JSON for ${uri.path.isEmpty ? '/' : uri.path} '
        '(check Base URL, path template, or Extra Headers in Settings).',
      );
    }
    final bodyStr = response.body;
    if (bodyStr.length >= 49152) {
      return Isolate.run(() => jsonDecode(bodyStr));
    }
    return jsonDecode(bodyStr);
  }

  /// Safely parses user-provided headers in EITHER JSON object format
  /// (`{"Accept": "application/json"}`) OR plain `Key: Value` lines.
  static Map<String, String> parseHeadersJson(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const {};
    if (trimmed.startsWith('{')) {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) {
        throw const FormatException('Headers JSON must be a JSON object');
      }
      return decoded.map((k, v) => MapEntry(k.toString().trim(), v.toString().trim()));
    }
    final out = <String, String>{};
    for (final line in trimmed.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      final colon = l.indexOf(':');
      if (colon <= 0) {
        throw FormatException(
          'Invalid header line "$l" — use JSON {"Key":"Value"} or "Key: Value" lines.',
        );
      }
      final key = l.substring(0, colon).trim();
      final val = l.substring(colon + 1).trim();
      if (key.isNotEmpty) out[key] = val;
    }
    return out;
  }

  /// Extracts URLs from a dynamic JSON value (string, list, or map list).
  /// When [baseUrl] is provided, relative `/path` URLs are resolved against it.
  static List<String> extractUrls(dynamic value, {String? baseUrl}) {
    final baseUri =
        (baseUrl != null && baseUrl.trim().isNotEmpty) ? Uri.tryParse(baseUrl.trim()) : null;
    final seen = <String>{};
    final out = <String>[];

    void maybeAdd(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        if (seen.add(trimmed)) out.add(trimmed);
      } else if (trimmed.startsWith('//')) {
        final resolved = 'https:$trimmed';
        if (seen.add(resolved)) out.add(resolved);
      } else if (trimmed.startsWith('/') && baseUri != null && baseUri.hasScheme) {
        final resolved = baseUri.resolve(trimmed).toString();
        if (seen.add(resolved)) out.add(resolved);
      }
    }

    void walk(dynamic v) {
      if (v == null) return;
      if (v is String) {
        maybeAdd(v);
      } else if (v is List) {
        for (final item in v) {
          walk(item);
        }
      } else if (v is Map) {
        for (final entry in v.values) {
          walk(entry);
        }
      }
    }

    walk(value);
    return out;
  }
}

class HttpException implements Exception {
  final String message;
  const HttpException(this.message);
  @override
  String toString() => message;
}
