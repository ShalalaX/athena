import 'dart:convert';

/// Spoof Client OAuth configuration.
///
/// This is Athena's ONLY default Reddit connection method: supply an OAuth
/// client ID alongside a matching Redirect URI and User-Agent (defaulting to
/// RedReader's credentials format: `redreader://rr_oauth_redir` and
/// `org.quantumbadger.redreader/1.25.1`).
class SpoofClientConfig {
  static const String defaultRedirectUri = 'redreader://rr_oauth_redir';
  static const String defaultUserAgent = 'org.quantumbadger.redreader/1.25.1';

  /// Matches Reddit's installed-app OAuth client ID shape (same rule as
  /// breal-morphe-patches `SpoofClientPatch.kt`).
  static final RegExp clientIdPattern = RegExp(r'^[\w-]{14,32}$');
  static final RegExp strictClientIdPattern = RegExp(r'^[\w-]{22}$');

  final String clientId;
  final String redirectUri;
  final String userAgent;

  const SpoofClientConfig({
    this.clientId = '',
    this.redirectUri = defaultRedirectUri,
    this.userAgent = defaultUserAgent,
  });

  bool get hasClientId => clientId.trim().isNotEmpty;

  bool get isValid =>
      hasClientId &&
      redirectUri.trim().isNotEmpty &&
      userAgent.trim().isNotEmpty &&
      Uri.tryParse(redirectUri.trim())?.hasScheme == true;

  bool get matchesStrict22CharId =>
      strictClientIdPattern.hasMatch(clientId.trim());

  String? validate() {
    final trimmedId = clientId.trim();
    if (trimmedId.isEmpty) {
      return 'OAuth Client ID is required (no default key is bundled).';
    }
    if (!clientIdPattern.hasMatch(trimmedId)) {
      return 'Client ID should contain letters, digits, _ or - (typically 22 chars).';
    }
    final trimmedUri = redirectUri.trim();
    if (trimmedUri.isEmpty || Uri.tryParse(trimmedUri)?.hasScheme != true) {
      return 'Enter a valid Redirect URI (e.g. $defaultRedirectUri).';
    }
    if (userAgent.trim().isEmpty) {
      return 'Enter a matching User-Agent (e.g. $defaultUserAgent).';
    }
    return null;
  }

  SpoofClientConfig copyWith({
    String? clientId,
    String? redirectUri,
    String? userAgent,
  }) {
    return SpoofClientConfig(
      clientId: clientId ?? this.clientId,
      redirectUri: redirectUri ?? this.redirectUri,
      userAgent: userAgent ?? this.userAgent,
    );
  }

  Map<String, dynamic> toJson() => {
        'clientId': clientId.trim(),
        'redirectUri': redirectUri.trim(),
        'userAgent': userAgent.trim(),
      };

  factory SpoofClientConfig.fromJson(Map<String, dynamic> json) {
    final redirect = (json['redirectUri'] as String?)?.trim();
    final ua = (json['userAgent'] as String?)?.trim();
    return SpoofClientConfig(
      clientId: (json['clientId'] as String?)?.trim() ?? '',
      redirectUri:
          (redirect != null && redirect.isNotEmpty) ? redirect : defaultRedirectUri,
      userAgent: (ua != null && ua.isNotEmpty) ? ua : defaultUserAgent,
    );
  }

  String encode() => jsonEncode(toJson());

  factory SpoofClientConfig.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const SpoofClientConfig();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SpoofClientConfig.fromJson(decoded);
      }
    } catch (_) {}
    return const SpoofClientConfig();
  }
}

class RedditSession {
  final String username;
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String? iconUrl;
  final int totalKarma;

  const RedditSession({
    required this.username,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    this.iconUrl,
    this.totalKarma = 0,
  });

  bool get isExpired =>
      DateTime.now().isAfter(expiresAt.subtract(const Duration(minutes: 2)));

  RedditSession copyWith({
    String? username,
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    String? iconUrl,
    int? totalKarma,
  }) {
    return RedditSession(
      username: username ?? this.username,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAt: expiresAt ?? this.expiresAt,
      iconUrl: iconUrl ?? this.iconUrl,
      totalKarma: totalKarma ?? this.totalKarma,
    );
  }

  Map<String, dynamic> toJson() => {
        'username': username,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt.toIso8601String(),
        'iconUrl': iconUrl,
        'totalKarma': totalKarma,
      };

  factory RedditSession.fromJson(Map<String, dynamic> json) {
    return RedditSession(
      username: (json['username'] as String?) ?? 'redditor',
      accessToken: (json['accessToken'] as String?) ?? '',
      refreshToken: (json['refreshToken'] as String?) ?? '',
      expiresAt: DateTime.tryParse((json['expiresAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      iconUrl: json['iconUrl'] as String?,
      totalKarma: (json['totalKarma'] as num?)?.toInt() ?? 0,
    );
  }
}
