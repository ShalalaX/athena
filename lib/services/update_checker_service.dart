import 'dart:convert';

import 'package:http/http.dart' as http;

class AthenaReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String releaseNotes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final int? apkSizeBytes;
  final DateTime? publishedAt;

  const AthenaReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.releaseNotes,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkSizeBytes,
    this.publishedAt,
  });

  String get formattedSize {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

/// Checks https://github.com/ShalalaX/athena Releases API for newer Athena
/// versions and extracts the direct APK download URL safely.
class UpdateCheckerService {
  UpdateCheckerService._();

  /// Must stay in sync with `pubspec.yaml` version.
  static const String currentVersion = '2.3.0';
  static const String repoOwner = 'ShalalaX';
  static const String repoName = 'athena';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/$repoOwner/$repoName/releases/latest';
  static const String fallbackApkUrl = 'https://athena.shalala.io/apk';

  /// Normalizes a version string like `v2.2.0+8` -> `2.2.0`.
  static String normalizeVersion(String raw) {
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) {
      v = v.substring(1);
    }
    final plus = v.indexOf('+');
    if (plus != -1) v = v.substring(0, plus);
    return v.trim();
  }

  /// Semantic version comparison: returns true strictly when [latest] > [current].
  static bool isNewerVersion(String latest, String current) {
    final a = _parseSemver(latest);
    final b = _parseSemver(current);
    for (var i = 0; i < 3; i++) {
      if (a.parts[i] != b.parts[i]) {
        return a.parts[i] > b.parts[i];
      }
    }
    // Stable release beats pre-release of the same major.minor.patch
    if (a.isPrerelease != b.isPrerelease) {
      return !a.isPrerelease && b.isPrerelease;
    }
    return false;
  }

  static ({List<int> parts, bool isPrerelease}) _parseSemver(String raw) {
    final clean = normalizeVersion(raw);
    final dash = clean.indexOf('-');
    final isPre = dash != -1;
    final core = isPre ? clean.substring(0, dash) : clean;
    final segs = core.split('.');
    final parts = List<int>.filled(3, 0);
    for (var i = 0; i < 3 && i < segs.length; i++) {
      parts[i] = int.tryParse(segs[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    }
    return (parts: parts, isPrerelease: isPre);
  }

  /// Validates that an update URL belongs to our expected HTTPS hosts.
  static bool isTrustedReleaseUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host == 'objects.githubusercontent.com' ||
        host == 'release-assets.githubusercontent.com' ||
        host == 'athena.shalala.io';
  }

  /// Parses GitHub `/releases/latest` JSON payload into [AthenaReleaseInfo].
  static AthenaReleaseInfo? parseReleaseJson(Map<String, dynamic> json) {
    if (json['draft'] == true) return null;
    final tag = (json['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty) return null;
    final version = normalizeVersion(tag);
    if (version.isEmpty) return null;

    final rawName = (json['name'] as String?)?.trim();
    final title = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : 'Athena $tag';
    final notes = ((json['body'] as String?) ?? '').trim();

    final rawHtmlUrl = (json['html_url'] as String?)?.trim();
    final htmlUrl = isTrustedReleaseUrl(rawHtmlUrl)
        ? rawHtmlUrl!
        : releasesPageUrl;

    String? apkUrl;
    int? apkSize;
    final assets = json['assets'];
    if (assets is List) {
      for (final asset in assets.whereType<Map<String, dynamic>>()) {
        final name = ((asset['name'] as String?) ?? '').toLowerCase();
        final dl = (asset['browser_download_url'] as String?)?.trim();
        if (name.endsWith('.apk') && isTrustedReleaseUrl(dl)) {
          apkUrl = dl;
          apkSize = (asset['size'] as num?)?.toInt();
          break;
        }
      }
    }

    final pubRaw = json['published_at'] as String?;
    final publishedAt = pubRaw != null ? DateTime.tryParse(pubRaw) : null;

    return AthenaReleaseInfo(
      tagName: tag,
      version: version,
      title: title,
      releaseNotes: notes,
      htmlUrl: htmlUrl,
      apkDownloadUrl: apkUrl ?? fallbackApkUrl,
      apkSizeBytes: apkSize,
      publishedAt: publishedAt,
    );
  }

  /// Fetches the latest GitHub release and returns it ONLY if it is newer than
  /// [installedVersion] (defaults to [currentVersion]).
  ///
  /// When [throwOnError] is false (default for background auto-checks), network
  /// or rate-limit errors return `null` silently.
  static Future<AthenaReleaseInfo?> checkForUpdate({
    required http.Client client,
    String installedVersion = currentVersion,
    bool throwOnError = false,
  }) async {
    try {
      final res = await client
          .get(
            Uri.parse(latestReleaseApiUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Athena-Android/$currentVersion',
              'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        if (throwOnError) {
          throw Exception('GitHub returned HTTP ${res.statusCode}');
        }
        return null;
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final info = parseReleaseJson(decoded);
      if (info == null) return null;
      if (!isNewerVersion(info.version, installedVersion)) {
        return null;
      }
      return info;
    } catch (e) {
      if (throwOnError) rethrow;
      return null;
    }
  }
}
