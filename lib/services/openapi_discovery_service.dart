import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:yaml/yaml.dart';

class DiscoveredApiEndpoint {
  final String path;
  final String method;
  final String summary;
  final String description;
  final List<String> tags;
  final List<String> parameters;
  final String suggestedRole; // 'profile', 'posts', 'other'
  final bool enabled;

  const DiscoveredApiEndpoint({
    required this.path,
    this.method = 'GET',
    required this.summary,
    required this.description,
    this.tags = const [],
    this.parameters = const [],
    this.suggestedRole = 'other',
    this.enabled = false,
  });

  DiscoveredApiEndpoint copyWith({bool? enabled}) {
    return DiscoveredApiEndpoint(
      path: path,
      method: method,
      summary: summary,
      description: description,
      tags: tags,
      parameters: parameters,
      suggestedRole: suggestedRole,
      enabled: enabled ?? this.enabled,
    );
  }

  /// Normalizes common OpenAPI path/query parameter tokens into Athena's
  /// `{id}` / `{offset}` interpolation tokens while keeping other params visible.
  String toAthenaTemplate({required bool includeOffsetIfPresent}) {
    var tpl = path;
    tpl = tpl.replaceAllMapped(
      RegExp(r'\{([^}]+)\}'),
      (m) {
        final raw = m.group(1)!.trim();
        final lower = raw.toLowerCase();
        if (lower == 'id' ||
            lower == 'user_id' ||
            lower == 'userid' ||
            lower == 'creator_id' ||
            lower == 'username' ||
            lower == 'handle') {
          return '{id}';
        }
        return '{$raw}';
      },
    );
    if (includeOffsetIfPresent) {
      final offsetParam = parameters.firstWhere(
        (p) =>
            p.toLowerCase().startsWith('o (query)') ||
            p.toLowerCase().startsWith('offset (query)') ||
            p.toLowerCase().startsWith('page (query)'),
        orElse: () => '',
      );
      if (offsetParam.isNotEmpty) {
        final paramName = offsetParam.split(' ').first;
        final sep = tpl.contains('?') ? '&' : '?';
        tpl = '$tpl$sep$paramName={offset}';
      }
    }
    return tpl;
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'method': method,
        'summary': summary,
        'description': description,
        'tags': tags,
        'parameters': parameters,
        'suggestedRole': suggestedRole,
        'enabled': enabled,
      };

  factory DiscoveredApiEndpoint.fromJson(Map<String, dynamic> json) {
    return DiscoveredApiEndpoint(
      path: (json['path'] as String?) ?? '',
      method: (json['method'] as String?) ?? 'GET',
      summary: (json['summary'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      tags: ((json['tags'] as List?) ?? const []).map((e) => '$e').toList(),
      parameters:
          ((json['parameters'] as List?) ?? const []).map((e) => '$e').toList(),
      suggestedRole: (json['suggestedRole'] as String?) ?? 'other',
      enabled: (json['enabled'] as bool?) ?? false,
    );
  }
}

class OpenApiDiscoveryResult {
  final String title;
  final String version;
  final String description;
  final String baseUrl;
  final String specUrl;
  final List<DiscoveredApiEndpoint> endpoints;

  const OpenApiDiscoveryResult({
    required this.title,
    required this.version,
    required this.description,
    required this.baseUrl,
    required this.specUrl,
    required this.endpoints,
  });
}

/// Comprehensive OpenAPI 3.x / Swagger 2.0 (JSON + YAML) + HTML Docs + Live JSON
/// auto-discovery engine. Supports:
/// - Direct OpenAPI/Swagger JSON or YAML URLs (`.json`, `.yaml`, `.yml`, `.txt`, extensionless)
/// - Swagger UI, Redoc, Scalar, RapiDoc, Swashbuckle, FastAPI, DRF, Flask/Flasgger,
///   Springdoc, and NestJS docs pages (including inline specs & initializer/SPA scripts)
/// - Concurrent probing relative to entered subpath, parent path, and origin root
/// - Fallback extraction from rendered HTML API docs (`GET /...`) and direct JSON endpoints
class OpenApiDiscoveryService {
  static const List<String> _relativeSpecSuffixes = [
    '/openapi.json',
    '/openapi.yaml',
    '/openapi.yml',
    '/swagger.json',
    '/swagger.yaml',
    '/spec.json',
    '/spec.yaml',
    '/schema.json',
    '/schema.yaml',
    '/schema.txt',
    '/schema',
    '/openapi',
    '/swagger',
    '/v1/openapi.json',
    '/v1/openapi.yaml',
    '/v1/swagger.json',
    '/v1/schema.json',
    '/v1/schema.yaml',
    '/v1/schema.txt',
    '/v1/schema',
    '/v2/openapi.json',
    '/v2/swagger.json',
    '/v3/openapi.json',
    '/v3/openapi.yaml',
    '/v3/api-docs',
    '/v2/api-docs',
    '/docs/openapi.json',
    '/docs/openapi.yaml',
  ];

  static const List<String> _originSpecPaths = [
    '/openapi.json',
    '/openapi.yaml',
    '/openapi.yml',
    '/swagger.json',
    '/swagger.yaml',
    '/spec.json',
    '/spec.yaml',
    '/apispec_1.json',
    '/swagger/v1/swagger.json',
    '/api-json',
    '/api-yaml',
    '/docs-json',
    '/api-docs',
    '/api-docs.json',
    '/api-docs.yaml',
    '/api-docs/swagger.json',
    '/api/openapi.json',
    '/api/openapi.yaml',
    '/api/swagger.json',
    '/api/swagger.yaml',
    '/api/schema.json',
    '/api/schema.yaml',
    '/api/schema.txt',
    '/api/schema/?format=openapi-json',
    '/api/v1/openapi.json',
    '/api/v1/openapi.yaml',
    '/api/v1/schema.json',
    '/api/v1/schema.yaml',
    '/api/v1/schema.txt',
    '/api/v2/openapi.json',
    '/api/v3/openapi.json',
    '/api/v3/openapi.yaml',
    '/v3/api-docs',
    '/v3/api-docs.yaml',
    '/v2/api-docs',
    '/docs/openapi.json',
    '/docs/openapi.yaml',
    '/static/openapi.json',
    '/static/openapi.yaml',
  ];

  /// Discovers and parses an OpenAPI / Swagger JSON or YAML specification from
  /// [rawUrl], falling back to rendered HTML API docs or direct JSON introspection.
  static Future<OpenApiDiscoveryResult> discover({
    required String rawUrl,
    Map<String, String> headers = const {},
    http.Client? client,
  }) async {
    var clean = rawUrl.trim();
    if (clean.isEmpty) {
      throw const FormatException('Enter an API or OpenAPI documentation URL.');
    }
    if (!clean.toLowerCase().startsWith('http://') &&
        !clean.toLowerCase().startsWith('https://')) {
      clean = 'https://$clean';
    }
    final inputUri = Uri.tryParse(clean);
    if (inputUri == null || !inputUri.hasScheme || inputUri.host.isEmpty) {
      throw FormatException('Invalid URL: $rawUrl');
    }

    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    final origin =
        '${inputUri.scheme}://${inputUri.host}${inputUri.hasPort ? ':${inputUri.port}' : ''}';
    final cleanSubpath = inputUri.path.replaceFirst(RegExp(r'/$'), '');
    final basePrefix = cleanSubpath.isNotEmpty ? '$origin$cleanSubpath' : origin;

    final hasCustomAccept =
        headers.keys.any((k) => k.trim().toLowerCase() == 'accept');
    final hasCustomUa =
        headers.keys.any((k) => k.trim().toLowerCase() == 'user-agent');
    final specHeaders = <String, String>{
      if (!hasCustomAccept)
        'Accept':
            'application/json, application/yaml, text/yaml, text/plain, */*',
      if (!hasCustomUa)
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Athena/1.3',
      ...headers,
    };

    int? initialStatus;
    String? initialHtmlBody;
    dynamic initialDirectJson;

    try {
      final candidates = <String>[];
      final tried = <String>{};

      void enqueue(String u) {
        if (!candidates.contains(u) && !tried.contains(u)) {
          candidates.add(u);
        }
      }

      // 1. Fetch exact entered URL first
      try {
        final initialRes = await httpClient
            .get(inputUri, headers: specHeaders)
            .timeout(const Duration(seconds: 12));
        initialStatus = initialRes.statusCode;
        tried.add(clean);

        if (initialRes.statusCode >= 200 && initialRes.statusCode < 300) {
          final body = _stripBom(initialRes.body);
          final direct = tryParseOpenApiDocument(
            body,
            fallbackBaseUrl: origin,
            specUrl: clean,
          );
          if (direct != null) return direct;

          final trimmed = body.trimLeft();
          if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
            try {
              initialDirectJson = jsonDecode(trimmed);
            } catch (_) {}
          } else if (trimmed.startsWith('<')) {
            initialHtmlBody = body;

            // Check inline OpenAPI JSON embedded directly inside HTML <script>
            final inlineSpec = extractInlineSpecFromHtml(
              body,
              fallbackBaseUrl: origin,
              specUrl: clean,
            );
            if (inlineSpec != null) return inlineSpec;

            // Check linked spec URLs directly in HTML
            for (final s in extractSpecUrlsFromHtml(body, pageUri: inputUri)) {
              enqueue(s);
            }

            // Inspect up to 4 same-origin scripts (swagger-initializer.js, SPA entry bundles)
            final scripts = extractScriptUrlsFromHtml(body, pageUri: inputUri);
            for (final scriptUrl in scripts.take(4)) {
              try {
                final scriptRes = await httpClient
                    .get(Uri.parse(scriptUrl), headers: specHeaders)
                    .timeout(const Duration(seconds: 8));
                if (scriptRes.statusCode >= 200 && scriptRes.statusCode < 300) {
                  for (final s in extractSpecUrlsFromHtml(
                    scriptRes.body,
                    pageUri: Uri.parse(scriptUrl),
                  )) {
                    enqueue(s);
                  }
                }
              } catch (_) {}
            }
          }
        }
      } catch (_) {}

      // 2. Probe standard suffixes relative to the entered subpath (e.g. /api -> /api/openapi.yaml)
      if (cleanSubpath.isNotEmpty) {
        for (final suffix in _relativeSpecSuffixes) {
          enqueue('$basePrefix$suffix');
        }
        // Also probe parent path if entered URL has 2+ segments (e.g. /docs/api -> /docs/openapi.json)
        final lastSlash = cleanSubpath.lastIndexOf('/');
        if (lastSlash > 0) {
          final parentPrefix = '$origin${cleanSubpath.substring(0, lastSlash)}';
          for (final suffix in const [
            '/openapi.json',
            '/openapi.yaml',
            '/swagger.json',
            '/schema.json',
            '/schema.yaml',
          ]) {
            enqueue('$parentPrefix$suffix');
          }
        }
      }

      // 3. Probe standard OpenAPI/Swagger paths at origin root
      for (final p in _originSpecPaths) {
        enqueue('$origin$p');
      }

      // 4. Probe candidates concurrently (6 at a time) so discovery stays fast
      for (var i = 0; i < candidates.length; i += 6) {
        final batch = candidates.sublist(
          i,
          (i + 6).clamp(0, candidates.length),
        );
        final batchResults = await Future.wait(
          batch.map((candidate) async {
            if (!tried.add(candidate)) return null;
            final uri = Uri.tryParse(candidate);
            if (uri == null) return null;
            try {
              final res = await httpClient
                  .get(uri, headers: specHeaders)
                  .timeout(const Duration(seconds: 7));
              if (res.statusCode < 200 || res.statusCode >= 300) return null;
              return tryParseOpenApiDocument(
                res.body,
                fallbackBaseUrl: origin,
                specUrl: candidate,
              );
            } catch (_) {
              return null;
            }
          }),
        );
        for (final hit in batchResults) {
          if (hit != null) return hit;
        }
      }

      // 5. Fallback A: Rendered HTML API docs page that documents `GET /...` paths
      if (initialHtmlBody != null) {
        final htmlDocs = extractDocumentedEndpointsFromHtml(
          initialHtmlBody,
          fallbackBaseUrl: origin,
          pageUrl: clean,
        );
        if (htmlDocs != null && htmlDocs.endpoints.isNotEmpty) {
          return htmlDocs;
        }
      }

      // 6. Fallback B: Direct live JSON endpoint introspection
      if (initialDirectJson != null) {
        return buildDirectJsonDiscovery(
          json: initialDirectJson,
          inputUri: inputUri,
          origin: origin,
        );
      }

      final statusHint =
          initialStatus != null ? ' (initial HTTP $initialStatus)' : '';
      throw FormatException(
        'Could not auto-detect an OpenAPI spec at $basePrefix$statusHint '
        '(checked ${tried.length} paths). '
        'If the docs page is behind a browser check or uses a custom spec path, '
        'paste the direct spec URL or use "Paste Spec".',
      );
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static String _stripBom(String raw) =>
      raw.startsWith('\uFEFF') ? raw.substring(1) : raw;

  /// Parses an OpenAPI 3.x / Swagger 2.0 string in either JSON or YAML format.
  /// Returns `null` if [rawBody] is HTML or not a valid OpenAPI/Swagger spec.
  static OpenApiDiscoveryResult? tryParseOpenApiDocument(
    String rawBody, {
    required String fallbackBaseUrl,
    required String specUrl,
  }) {
    final trimmed = _stripBom(rawBody).trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('<')) return null;

    Map<String, dynamic>? decodedMap;
    if (trimmed.startsWith('{')) {
      try {
        final jsonVal = jsonDecode(trimmed);
        if (jsonVal is Map<String, dynamic>) {
          decodedMap = jsonVal;
        }
      } catch (_) {}
    }

    if (decodedMap == null) {
      // Check first 8KB (handles YAML files with long comment/license headers)
      final head = trimmed.length > 8000 ? trimmed.substring(0, 8000) : trimmed;
      final looksLikeOasYaml = head.contains('openapi:') ||
          head.contains('swagger:') ||
          head.contains('\npaths:') ||
          head.startsWith('paths:');
      if (!looksLikeOasYaml) return null;
      try {
        final yamlVal = loadYaml(trimmed);
        final converted = _yamlToPlain(yamlVal);
        if (converted is Map<String, dynamic>) {
          decodedMap = converted;
        }
      } catch (_) {}
    }

    if (decodedMap == null) return null;
    if (decodedMap['paths'] is! Map) return null;
    final hasVersionKey = decodedMap.containsKey('openapi') ||
        decodedMap.containsKey('swagger') ||
        (decodedMap['paths'] as Map).isNotEmpty;
    if (!hasVersionKey) return null;

    return parseOpenApiJson(
      decodedMap,
      fallbackBaseUrl: fallbackBaseUrl,
      specUrl: specUrl,
    );
  }

  static dynamic _yamlToPlain(dynamic node) {
    if (node is YamlMap) {
      return <String, dynamic>{
        for (final entry in node.entries)
          entry.key.toString(): _yamlToPlain(entry.value),
      };
    }
    if (node is YamlList) {
      return node.map(_yamlToPlain).toList();
    }
    return node;
  }

  /// Extracts an inline OpenAPI JSON object embedded directly inside a docs
  /// HTML page (e.g. `<script type="application/json">` or `spec: {"openapi":...}`).
  static OpenApiDiscoveryResult? extractInlineSpecFromHtml(
    String html, {
    required String fallbackBaseUrl,
    required String specUrl,
  }) {
    final jsonScriptRe = RegExp(
      r'<script[^>]+type=["\x27]application/json["\x27][^>]*>([\s\S]*?)</script>',
      caseSensitive: false,
    );
    for (final m in jsonScriptRe.allMatches(html)) {
      final parsed = tryParseOpenApiDocument(
        m.group(1) ?? '',
        fallbackBaseUrl: fallbackBaseUrl,
        specUrl: specUrl,
      );
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// Finds same-origin `<script src="...">` URLs, prioritizing Swagger/OpenAPI
  /// initializer scripts first and SPA entry bundles second.
  static List<String> extractScriptUrlsFromHtml(
    String html, {
    required Uri pageUri,
  }) {
    final priority = <String>[];
    final secondary = <String>[];
    final re = RegExp(
      r'<script[^>]+src=["\x27]([^"\x27]+)["\x27]',
      caseSensitive: false,
    );
    for (final m in re.allMatches(html)) {
      final src = m.group(1)?.trim() ?? '';
      if (src.isEmpty) continue;
      final lower = src.toLowerCase();
      // Skip giant vendor libraries
      if (lower.contains('swagger-ui-bundle') ||
          lower.contains('swagger-ui-standalone-preset') ||
          lower.contains('redoc.standalone') ||
          lower.contains('analytics') ||
          lower.contains('gtag')) {
        continue;
      }
      final resolved = pageUri.resolve(src);
      if (resolved.host.toLowerCase() != pageUri.host.toLowerCase()) continue;
      final s = resolved.toString();
      if (lower.contains('swagger') ||
          lower.contains('openapi') ||
          lower.contains('init') ||
          lower.contains('docs') ||
          lower.contains('api')) {
        if (!priority.contains(s)) priority.add(s);
      } else {
        if (!secondary.contains(s)) secondary.add(s);
      }
    }
    return [...priority, ...secondary];
  }

  /// Extracts OpenAPI/Swagger JSON or YAML URLs referenced in Swagger UI,
  /// Redoc, Scalar, RapiDoc HTML pages or JS bundles.
  static List<String> extractSpecUrlsFromHtml(
    String content, {
    required Uri pageUri,
  }) {
    final found = <String>[];
    void addCandidate(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty ||
          clean.startsWith('#') ||
          clean.startsWith('javascript:') ||
          clean.startsWith('data:') ||
          clean.length > 260) {
        return;
      }
      final resolved = pageUri.resolve(clean).toString();
      if ((resolved.startsWith('http://') || resolved.startsWith('https://')) &&
          !found.contains(resolved)) {
        found.add(resolved);
      }
    }

    final patterns = [
      // Redoc / Scalar / RapiDoc / Stoplight attributes & JS keys
      RegExp(
        r'(?:spec-url|data-url|apiDescriptionUrl|specUrl)\s*[:=]\s*["\x27]([^"\x27]+)["\x27]',
        caseSensitive: false,
      ),
      // SwaggerUIBundle({ url: "..." }) or any url: pointing to spec keywords
      RegExp(
        r'["\x27]?url["\x27]?\s*:\s*["\x27]([^"\x27]*(?:openapi|swagger|api-docs|schema|spec)[^"\x27]*)["\x27]',
        caseSensitive: false,
      ),
      // Any quoted string ending in openapi/swagger/schema .json/.yaml/.yml/.txt
      RegExp(
        r'["\x27]((?:/|https?://)[^"\x27\s]{1,180}(?:openapi|swagger|api-docs|schema|spec)[^"\x27\s]*\.(?:json|ya?ml|txt)(?:\?[^"\x27\s]*)?)["\x27]',
        caseSensitive: false,
      ),
      // Generic url: "/something.json|yaml|yml|txt"
      RegExp(
        r'["\x27]?url["\x27]?\s*:\s*["\x27]([^"\x27]+\.(?:json|ya?ml|txt)(?:\?[^"\x27]*)?)["\x27]',
        caseSensitive: false,
      ),
      // Direct href/src pointing to an openapi/swagger/schema file
      RegExp(
        r'(?:href|src)\s*=\s*["\x27]([^"\x27]*(?:openapi|swagger|api-docs|schema|spec)[^"\x27]*\.(?:json|ya?ml|txt)(?:\?[^"\x27]*)?)["\x27]',
        caseSensitive: false,
      ),
    ];

    for (final re in patterns) {
      for (final m in re.allMatches(content)) {
        if (m.group(1) != null) addCandidate(m.group(1)!);
      }
    }
    // Prioritize same-origin specs ahead of any cross-origin Swagger UI fallback URLs
    final pageHost = pageUri.host.toLowerCase();
    found.sort((a, b) {
      final aSame = Uri.tryParse(a)?.host.toLowerCase() == pageHost ? 0 : 1;
      final bSame = Uri.tryParse(b)?.host.toLowerCase() == pageHost ? 0 : 1;
      return aSame.compareTo(bSame);
    });
    // Filter out Swagger UI's bundled default Petstore fallback when probing another host
    if (!pageHost.contains('swagger.io')) {
      found.removeWhere((u) => u.toLowerCase().contains('petstore.swagger.io'));
    }
    return found;
  }

  /// Fallback for rendered HTML API documentation pages that display REST
  /// endpoints directly (e.g. `GET /api/v1/users/{id}`) without hosting a
  /// separate downloadable OpenAPI file.
  static OpenApiDiscoveryResult? extractDocumentedEndpointsFromHtml(
    String html, {
    required String fallbackBaseUrl,
    required String pageUrl,
  }) {
    final stripped = html
        .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ');

    final endpointRe = RegExp(
      r'\bGET\s+(/[A-Za-z0-9_\-./{}:]+)',
    );
    final seenPaths = <String>{};
    final endpoints = <DiscoveredApiEndpoint>[];

    for (final m in endpointRe.allMatches(stripped)) {
      var pathStr = m.group(1)!.replaceAll(RegExp(r'[.,;:)]+$'), '');
      // Convert Express-style `:id` params to OpenAPI `{id}`
      pathStr = pathStr.replaceAllMapped(
        RegExp(r':([A-Za-z_][A-Za-z0-9_]*)'),
        (pm) => '{${pm.group(1)}}',
      );
      if (pathStr.length < 3 || !seenPaths.add(pathStr)) continue;

      // Capture up to 140 chars of surrounding documentation text after the path
      final afterStart = m.end;
      final afterEnd = (afterStart + 140).clamp(0, stripped.length);
      final snippet = stripped.substring(afterStart, afterEnd).trim();
      final cleanDesc = snippet.split(RegExp(r'\b(?:GET|POST|PUT|DELETE|PATCH)\s+/')).first.trim();

      final params = RegExp(r'\{([^}]+)\}')
          .allMatches(pathStr)
          .map((pm) => '${pm.group(1)} (path)')
          .toList();
      final role = _classifyRole(pathStr, cleanDesc, '', const []);

      endpoints.add(
        DiscoveredApiEndpoint(
          path: pathStr,
          method: 'GET',
          summary: cleanDesc.isNotEmpty
              ? (cleanDesc.length > 90
                  ? '${cleanDesc.substring(0, 90)}…'
                  : cleanDesc)
              : 'GET $pathStr',
          description: cleanDesc,
          parameters: params,
          suggestedRole: role,
          enabled: role == 'profile' || role == 'posts',
        ),
      );
    }

    if (endpoints.isEmpty) return null;

    final titleMatch = RegExp(
      r'<title[^>]*>([^<]+)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    final title = titleMatch?.group(1)?.trim().isNotEmpty == true
        ? titleMatch!.group(1)!.trim()
        : (Uri.tryParse(fallbackBaseUrl)?.host ?? 'HTML API Docs');

    return OpenApiDiscoveryResult(
      title: '$title (HTML Docs)',
      version: '',
      description: 'Extracted GET endpoints from HTML documentation.',
      baseUrl: fallbackBaseUrl,
      specUrl: pageUrl,
      endpoints: endpoints,
    );
  }

  /// Fallback when the user pastes a direct live JSON endpoint URL (e.g.
  /// `https://jsonplaceholder.typicode.com/users/1`) instead of an OpenAPI spec.
  static OpenApiDiscoveryResult buildDirectJsonDiscovery({
    required dynamic json,
    required Uri inputUri,
    required String origin,
  }) {
    final pathWithQuery = inputUri.hasQuery
        ? '${inputUri.path}?${inputUri.query}'
        : (inputUri.path.isEmpty ? '/' : inputUri.path);

    String fieldSummary;
    String role = 'other';
    if (json is Map) {
      final keys = json.keys.take(10).map((k) => r'$.' + k.toString()).join(', ');
      fieldSummary = 'JSON object fields: $keys';
      role = 'profile';
    } else if (json is List) {
      if (json.isNotEmpty && json.first is Map) {
        final keys = (json.first as Map)
            .keys
            .take(10)
            .map((k) => r'$.' + k.toString())
            .join(', ');
        fieldSummary =
            'JSON array (${json.length} items) — item fields: $keys';
      } else {
        fieldSummary = 'JSON array (${json.length} items)';
      }
      role = 'posts';
    } else {
      fieldSummary = 'Direct JSON value';
    }

    return OpenApiDiscoveryResult(
      title: '${inputUri.host} (Live JSON)',
      version: '',
      description: 'Direct JSON endpoint introspection.',
      baseUrl: origin,
      specUrl: inputUri.toString(),
      endpoints: [
        DiscoveredApiEndpoint(
          path: pathWithQuery,
          method: 'GET',
          summary: 'Direct JSON endpoint',
          description: fieldSummary,
          suggestedRole: role,
          enabled: true,
        ),
      ],
    );
  }

  /// Parses an OpenAPI 3.x or Swagger 2.0 map into documented GET endpoints.
  static OpenApiDiscoveryResult parseOpenApiJson(
    Map<String, dynamic> doc, {
    required String fallbackBaseUrl,
    required String specUrl,
  }) {
    final info = doc['info'] is Map<String, dynamic>
        ? doc['info'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final title = (info['title'] as String?)?.trim().isNotEmpty == true
        ? (info['title'] as String).trim()
        : Uri.tryParse(fallbackBaseUrl)?.host ?? 'Custom API';
    final version = (info['version'] as String?)?.trim() ?? '';
    final infoDesc = _cleanDocText((info['description'] as String?) ?? '');

    // Resolve base URL from OpenAPI 3 `servers` or Swagger 2 `host` + `basePath`
    var resolvedBase = fallbackBaseUrl.replaceFirst(RegExp(r'/$'), '');
    final servers = doc['servers'];
    if (servers is List && servers.isNotEmpty) {
      final first = servers.first;
      if (first is Map<String, dynamic> && first['url'] is String) {
        final sUrl = (first['url'] as String).trim();
        if (sUrl.startsWith('http://') || sUrl.startsWith('https://')) {
          resolvedBase = sUrl.replaceFirst(RegExp(r'/$'), '');
        } else if (sUrl.startsWith('/')) {
          resolvedBase =
              '${fallbackBaseUrl.replaceFirst(RegExp(r'/$'), '')}${sUrl.replaceFirst(RegExp(r'/$'), '')}';
        }
      }
    } else if (doc['host'] is String &&
        (doc['host'] as String).trim().isNotEmpty) {
      final schemes = doc['schemes'];
      final scheme = (schemes is List && schemes.isNotEmpty)
          ? schemes.first.toString()
          : 'https';
      final basePath = (doc['basePath'] as String?) ?? '';
      resolvedBase =
          '$scheme://${(doc['host'] as String).trim()}${basePath.replaceFirst(RegExp(r'/$'), '')}';
    }

    final endpoints = <DiscoveredApiEndpoint>[];
    final paths = doc['paths'];
    if (paths is Map<String, dynamic>) {
      for (final entry in paths.entries) {
        final pathStr = entry.key;
        final pathItem = entry.value;
        if (pathItem is! Map<String, dynamic>) continue;

        final getOp = pathItem['get'] ?? pathItem['GET'];
        if (getOp is! Map<String, dynamic>) continue;

        final summary = _cleanDocText((getOp['summary'] as String?) ?? '');
        final desc = _cleanDocText((getOp['description'] as String?) ?? '');
        final tags = ((getOp['tags'] as List?) ?? const [])
            .map((t) => t.toString().trim())
            .where((t) => t.isNotEmpty)
            .toList();

        final params = <String>[];
        void collectParams(dynamic rawList) {
          if (rawList is! List) return;
          for (final p in rawList) {
            if (p is! Map<String, dynamic>) continue;
            final name = (p['name'] as String?)?.trim() ?? '';
            final loc = (p['in'] as String?)?.trim() ?? '';
            if (name.isEmpty) continue;
            final label = loc.isNotEmpty ? '$name ($loc)' : name;
            if (!params.contains(label)) params.add(label);
          }
        }

        collectParams(pathItem['parameters']);
        collectParams(getOp['parameters']);

        final role = _classifyRole(pathStr, summary, desc, tags);
        endpoints.add(
          DiscoveredApiEndpoint(
            path: pathStr,
            method: 'GET',
            summary: summary.isNotEmpty
                ? summary
                : (desc.isNotEmpty ? desc : 'GET $pathStr'),
            description: desc,
            tags: tags,
            parameters: params,
            suggestedRole: role,
            enabled: role == 'profile' || role == 'posts',
          ),
        );
      }
    }

    int roleRank(String r) => r == 'profile' ? 0 : (r == 'posts' ? 1 : 2);
    endpoints.sort((a, b) {
      final cmp = roleRank(a.suggestedRole).compareTo(roleRank(b.suggestedRole));
      return cmp != 0 ? cmp : a.path.compareTo(b.path);
    });

    return OpenApiDiscoveryResult(
      title: title,
      version: version,
      description: infoDesc,
      baseUrl: resolvedBase,
      specUrl: specUrl,
      endpoints: endpoints,
    );
  }

  static String _classifyRole(
    String path,
    String summary,
    String desc,
    List<String> tags,
  ) {
    final combined = '$path $summary $desc ${tags.join(' ')}'.toLowerCase();
    if (path.toLowerCase().contains('profile') ||
        (combined.contains('user') && combined.contains('profile'))) {
      return 'profile';
    }
    if (path.toLowerCase().contains('posts') ||
        path.toLowerCase().contains('media') ||
        path.toLowerCase().contains('items') ||
        combined.contains('list posts') ||
        combined.contains('feed')) {
      return 'posts';
    }
    return 'other';
  }

  static String _cleanDocText(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
