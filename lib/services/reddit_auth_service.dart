import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/spoof_client_config.dart';

/// Reddit OAuth2 authentication service driven exclusively by the user's
/// Spoof Client configuration (Client ID, Redirect URI, User-Agent).
class RedditAuthService {
  static const String authorizeBaseUrl =
      'https://www.reddit.com/api/v1/authorize.compact';
  static const String accessTokenUrl =
      'https://www.reddit.com/api/v1/access_token';
  static const String revokeTokenUrl =
      'https://www.reddit.com/api/v1/revoke_token';

  static const List<String> defaultScopes = [
    'identity',
    'read',
    'vote',
    'save',
    'submit',
    'edit',
    'history',
    'mysubreddits',
    'privatemessages',
    'subscribe',
    'wikiread',
    'report',
  ];

  final http.Client _http;

  RedditAuthService({http.Client? client}) : _http = client ?? http.Client();

  String generateState() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Uri buildAuthorizeUri({
    required SpoofClientConfig config,
    required String state,
  }) {
    return Uri.parse(authorizeBaseUrl).replace(
      queryParameters: {
        'client_id': config.clientId.trim(),
        'response_type': 'code',
        'state': state,
        'redirect_uri': config.redirectUri.trim(),
        'duration': 'permanent',
        'scope': defaultScopes.join(' '),
      },
    );
  }

  /// Checks whether [navUrl] matches the configured Redirect URI and extracts
  /// the OAuth authorization code or error.
  OAuthCallbackResult? parseCallback({
    required String navUrl,
    required SpoofClientConfig config,
    required String expectedState,
  }) {
    final target = Uri.tryParse(config.redirectUri.trim());
    final incoming = Uri.tryParse(navUrl);
    if (target == null || incoming == null) return null;

    final matchesScheme = incoming.scheme.toLowerCase() == target.scheme.toLowerCase();
    final matchesHost = incoming.host.toLowerCase() == target.host.toLowerCase();
    if (!matchesScheme || !matchesHost) return null;

    final error = incoming.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      return OAuthCallbackResult(error: 'Reddit denied authorization: $error');
    }

    final returnedState = incoming.queryParameters['state'];
    if (returnedState != expectedState) {
      return const OAuthCallbackResult(
        error: 'OAuth state mismatch. Please try signing in again.',
      );
    }

    final code = incoming.queryParameters['code'];
    if (code == null || code.isEmpty) {
      return const OAuthCallbackResult(
        error: 'No authorization code returned by Reddit.',
      );
    }

    return OAuthCallbackResult(code: code);
  }

  Future<RedditSession> exchangeAuthorizationCode({
    required SpoofClientConfig config,
    required String code,
  }) async {
    final basicAuth = base64Encode(utf8.encode('${config.clientId.trim()}:'));
    final response = await _http.post(
      Uri.parse(accessTokenUrl),
      headers: {
        'Authorization': 'Basic $basicAuth',
        'User-Agent': config.userAgent.trim(),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': config.redirectUri.trim(),
      },
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      String errCode = '';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] != null) {
          errCode = ': ${decoded['error']}';
        }
      } catch (_) {}
      throw Exception(
        'Token exchange failed (HTTP ${response.statusCode}$errCode)',
      );
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (body['error'] != null) {
      throw Exception('Reddit OAuth error: ${body['error']}');
    }

    final accessToken = body['access_token'] as String;
    final refreshToken = (body['refresh_token'] as String?) ?? '';
    final expiresIn = (body['expires_in'] as num?)?.toInt() ?? 3600;
    final expiresAt = DateTime.now().add(Duration(seconds: expiresIn));

    // Fetch identity with spoofed User-Agent
    final identity = await fetchIdentity(
      accessToken: accessToken,
      userAgent: config.userAgent.trim(),
    );

    return RedditSession(
      username: identity.username,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt,
      iconUrl: identity.iconUrl,
      totalKarma: identity.totalKarma,
    );
  }

  Future<RedditSession> refreshSession({
    required SpoofClientConfig config,
    required RedditSession session,
  }) async {
    if (session.refreshToken.isEmpty) {
      throw Exception('Missing refresh token. Please sign in again.');
    }

    final basicAuth = base64Encode(utf8.encode('${config.clientId.trim()}:'));
    final response = await _http.post(
      Uri.parse(accessTokenUrl),
      headers: {
        'Authorization': 'Basic $basicAuth',
        'User-Agent': config.userAgent.trim(),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': session.refreshToken,
      },
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Token refresh failed (HTTP ${response.statusCode})');
    }

    final body = jsonDecode(response.body) as Map<String, dynamic>;
    if (body['error'] != null) {
      throw Exception('Reddit OAuth error: ${body['error']}');
    }
    final accessToken = body['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('Reddit returned empty access token on refresh');
    }
    final newRefresh = (body['refresh_token'] as String?) ?? session.refreshToken;
    final expiresIn = (body['expires_in'] as num?)?.toInt() ?? 3600;

    return session.copyWith(
      accessToken: accessToken,
      refreshToken: newRefresh,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );
  }

  Future<({String username, String? iconUrl, int totalKarma})> fetchIdentity({
    required String accessToken,
    required String userAgent,
  }) async {
    final res = await _http.get(
      Uri.parse('https://oauth.reddit.com/api/v1/me'),
      headers: {
        'Authorization': 'Bearer $accessToken',
        'User-Agent': userAgent,
      },
    ).timeout(const Duration(seconds: 15));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (username: 'redditor', iconUrl: null, totalKarma: 0);
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final rawIcon = (data['icon_img'] as String?)?.replaceAll('&amp;', '&');
    return (
      username: (data['name'] as String?) ?? 'redditor',
      iconUrl: (rawIcon != null && rawIcon.isNotEmpty) ? rawIcon : null,
      totalKarma: (data['total_karma'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> revokeToken({
    required SpoofClientConfig config,
    required String token,
  }) async {
    if (token.isEmpty || !config.hasClientId) return;
    final basicAuth = base64Encode(utf8.encode('${config.clientId.trim()}:'));
    try {
      await _http.post(
        Uri.parse(revokeTokenUrl),
        headers: {
          'Authorization': 'Basic $basicAuth',
          'User-Agent': config.userAgent.trim(),
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: {
          'token': token,
          'token_type_hint': 'refresh_token',
        },
      ).timeout(const Duration(seconds: 12));
    } catch (_) {}
  }
}

class OAuthCallbackResult {
  final String? code;
  final String? error;

  const OAuthCallbackResult({this.code, this.error});
}
