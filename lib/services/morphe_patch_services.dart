import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../models/morphe_settings.dart';
import '../models/reddit_models.dart';
import 'morphe_platform_channel.dart';

/// Port of `BoostFlairContrast.java` from breal-morphe-patches.
/// Ensures flair labels maintain at least a 3:1 WCAG contrast ratio against
/// opaque subreddit flair backgrounds.
class FlairContrastHelper {
  static const double minContrast = 3.0;

  static Color readableTextColor(Color textColor, Color backgroundColor) {
    if ((backgroundColor.a * 255).round() < 0xF0) {
      return textColor;
    }
    if (contrastRatio(textColor, backgroundColor) >= minContrast) {
      return textColor;
    }
    return contrastRatio(Colors.black, backgroundColor) >=
            contrastRatio(Colors.white, backgroundColor)
        ? Colors.black
        : Colors.white;
  }

  static double contrastRatio(Color first, Color second) {
    final a = _luminance(first);
    final b = _luminance(second);
    return (max(a, b) + 0.05) / (min(a, b) + 0.05);
  }

  static double _luminance(Color color) {
    return 0.2126 * _channel((color.r * 255).round()) +
        0.7152 * _channel((color.g * 255).round()) +
        0.0722 * _channel((color.b * 255).round());
  }

  static double _channel(int value) {
    final c = value / 255.0;
    return c <= 0.03928
        ? c / 12.92
        : pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  static Color? parseHex(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return null;
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return null;
    return Color(0xFF000000 | parsed);
  }
}

/// Port of `ImageDismissTuning.java` from breal-morphe-patches.
/// Value 12 = original Boost (15% drag, no quick flick).
/// Value 50 = quick flicks enabled + 15% drag threshold.
/// Values 51..100 = quick flicks enabled + drag threshold interpolated down to 10%.
class ImageDismissTuningHelper {
  static const int nativeValue = 12;
  static const int flingOnlyValue = 50;
  static const int maxValue = 100;
  static const double nativeBackFactor = 0.15;
  static const double maxBackFactor = 0.10;

  static bool isFlingEnabled(int sensitivity) =>
      sensitivity.clamp(nativeValue, maxValue) > nativeValue;

  static double backFactor(int sensitivity) {
    final clamped = sensitivity.clamp(nativeValue, maxValue);
    if (clamped <= flingOnlyValue) return nativeBackFactor;
    final fraction = (clamped - flingOnlyValue) / (maxValue - flingOnlyValue);
    return nativeBackFactor - fraction * (nativeBackFactor - maxBackFactor);
  }

  /// Minimum vertical fling velocity (px/s) required to quick-dismiss.
  static double flingVelocityThreshold(int sensitivity) {
    final clamped = sensitivity.clamp(nativeValue, maxValue);
    if (clamped <= nativeValue) return double.infinity;
    final fraction = (clamped - nativeValue) / (maxValue - nativeValue);
    return 1100.0 - (fraction * 550.0); // 1100 px/s down to 550 px/s at 100
  }

  static String describeMode(int sensitivity) {
    final clamped = sensitivity.clamp(nativeValue, maxValue);
    if (clamped <= nativeValue) return 'Original (15% drag, no flick)';
    final pct = (backFactor(clamped) * 100).round();
    if (clamped <= flingOnlyValue) return 'Quick flicks + $pct% drag';
    return 'Fast flicks + $pct% drag';
  }
}

/// Port of `CodeBlockHtmlNormalizer.java` from breal-morphe-patches.
/// Repairs malformed fenced code blocks and Reddit links containing parentheses.
class CodeBlockNormalizer {
  static final RegExp _malformedParenMarkdownLink = RegExp(
    r'\[([^\]]+)\]\((https?://[^\s)]+\([^\s)]+\)[^\s)]*)\)',
  );
  static final RegExp _malformedTripleFenceClose = RegExp(r'\n``\s*$', multiLine: true);
  static final RegExp _inlineFenceOpen = RegExp(r'([^\n])```([a-zA-Z0-9_+.\-]*)\n');

  /// Normalizes Reddit markdown before parsing so fenced code blocks and
  /// parenthesized URLs (e.g., Wikipedia links) render intact.
  static String normalizeMarkdown(String markdown) {
    if (markdown.isEmpty) return markdown;
    var out = markdown.replaceAll('\r\n', '\n');

    // Repair closing fences mangled into `` by old Reddit clients
    if (out.contains('```') && _malformedTripleFenceClose.hasMatch(out)) {
      out = out.replaceAllMapped(_malformedTripleFenceClose, (_) => '\n```');
    }

    // Ensure fenced code blocks start and end on clean line boundaries
    if (out.contains('```')) {
      out = out.replaceAllMapped(
        _inlineFenceOpen,
        (m) => '${m.group(1)}\n```${m.group(2)}\n',
      );
    }

    // Fix markdown links whose target URL contains balanced parentheses
    if (out.contains('](')) {
      out = out.replaceAllMapped(_malformedParenMarkdownLink, (m) {
        final label = m.group(1)!;
        final url = m.group(2)!;
        final encoded = url.replaceAll('(', '%28').replaceAll(')', '%29');
        return '[$label]($encoded)';
      });
    }

    return out;
  }
}

/// Port of `ArcticShift.java` from breal-morphe-patches.
/// Restores deleted/removed Reddit posts and comments with 60s failure cooldown
/// and bounded timeouts so slow archive lookups never stall feeds.
class ArcticShiftService {
  static const String baseUrl = 'https://arctic-shift.photon-reddit.com/api/';
  static const int maxIdsPerRequest = 500;
  static const Duration callTimeout = Duration(seconds: 10);
  static const Duration failureCooldown = Duration(seconds: 60);

  final http.Client _http;
  DateTime? _lastFailure;
  String? lastStatusNote;

  ArcticShiftService({http.Client? client}) : _http = client ?? http.Client();

  bool get isInCooldown =>
      _lastFailure != null &&
      DateTime.now().difference(_lastFailure!) < failureCooldown;

  Future<Map<String, dynamic>?> _getJson(
    String url, {
    Duration timeout = callTimeout,
  }) async {
    if (isInCooldown) return null;
    try {
      final response = await _http
          .get(
            Uri.parse(url),
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'AthenaAndroid/1.3 (+https://athena.local)',
            },
          )
          .timeout(timeout);

      if (response.statusCode == 422 && response.body.contains('"error"')) {
        // Query timeout on Arctic Shift side: don't trigger global cooldown
        lastStatusNote = 'Arctic Shift timed out (HTTP 422)';
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _lastFailure = DateTime.now();
        lastStatusNote = response.statusCode >= 500
            ? 'Arctic Shift server offline (HTTP ${response.statusCode})'
            : 'Arctic Shift unavailable (HTTP ${response.statusCode})';
        return null;
      }
      _lastFailure = null;
      lastStatusNote = null;
      final decoded = jsonDecode(response.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      _lastFailure = DateTime.now();
      lastStatusNote = 'Arctic Shift unreachable';
      return null;
    }
  }

  Future<Map<String, Map<String, dynamic>>> fetchPostsByIds(
    List<String> ids,
  ) async {
    if (ids.isEmpty || isInCooldown) return const {};
    final batch = ids.take(maxIdsPerRequest).join(',');
    final json = await _getJson('${baseUrl}posts/ids?ids=$batch');
    final data = json?['data'];
    if (data is! List) return const {};
    final result = <String, Map<String, dynamic>>{};
    for (final item in data) {
      if (item is Map<String, dynamic> && item['id'] is String) {
        result[item['id'] as String] = item;
      }
    }
    return result;
  }

  Future<Map<String, Map<String, dynamic>>> fetchCommentsByIds(
    List<String> ids,
  ) async {
    if (ids.isEmpty || isInCooldown) return const {};
    final batch = ids.take(maxIdsPerRequest).join(',');
    final json = await _getJson('${baseUrl}comments/ids?ids=$batch');
    final data = json?['data'];
    if (data is! List) return const {};
    final result = <String, Map<String, dynamic>>{};
    for (final item in data) {
      if (item is Map<String, dynamic> && item['id'] is String) {
        result[item['id'] as String] = item;
      }
    }
    return result;
  }

  /// Queries BOTH Arctic Shift (with automatic smaller-limit retry on HTTP 422
  /// server timeouts) and PullPush in parallel, merging unique posts by ID so
  /// neither archive's gaps or load spikes drop results.
  Future<({List<RedditPost> posts, String source})> fetchAuthorPosts(
    String username, {
    int limit = 100,
  }) async {
    final encoded = Uri.encodeQueryComponent(username.trim());

    Future<List<RedditPost>> queryArctic() async {
      // Try 50 first (far less likely to hit Arctic Shift's 422 timeout than 100),
      // and retry with 25 if Arctic Shift returns a 422 query timeout error.
      for (final batchLimit in [limit.clamp(1, 50), 25]) {
        final json = await _getJson(
          '${baseUrl}posts/search?author=$encoded&limit=$batchLimit&sort=desc&md2html=false',
          timeout: const Duration(seconds: 14),
        );
        final data = json?['data'];
        if (data is List && data.isNotEmpty) {
          return _parseArchivedPosts(data);
        }
        // Only retry with smaller batch if Arctic Shift explicitly returned an error (422)
        if (json == null || !json.containsKey('error')) break;
      }
      return const [];
    }

    Future<List<RedditPost>> queryPullPush() async {
      try {
        final res = await _http
            .get(
              Uri.parse(
                'https://api.pullpush.io/reddit/search/submission/?author=$encoded&size=$limit&sort=desc',
              ),
              headers: const {
                'Accept': 'application/json',
                'User-Agent': 'AthenaAndroid/1.3',
              },
            )
            .timeout(const Duration(seconds: 14));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(res.body);
          final data =
              decoded is Map<String, dynamic> ? decoded['data'] : null;
          if (data is List && data.isNotEmpty) {
            return _parseArchivedPosts(data);
          }
        }
      } catch (_) {}
      return const [];
    }

    final results = await Future.wait([queryArctic(), queryPullPush()]);
    final arcticPosts = results[0];
    final pullPushPosts = results[1];

    // Merge unique posts by ID — prefer Arctic Shift when both have the item
    // because Arctic Shift generally preserves richer media_metadata.
    final mergedById = <String, RedditPost>{};
    for (final p in arcticPosts) {
      if (p.id.isNotEmpty) mergedById[p.id] = p;
    }
    for (final p in pullPushPosts) {
      if (p.id.isNotEmpty) mergedById.putIfAbsent(p.id, () => p);
    }

    final merged = mergedById.values.toList()
      ..sort((a, b) => b.createdUtc.compareTo(a.createdUtc));

    final String source;
    if (arcticPosts.isNotEmpty && pullPushPosts.isNotEmpty) {
      source = 'Arctic Shift + PullPush';
    } else if (arcticPosts.isNotEmpty) {
      source = 'Arctic Shift';
    } else if (pullPushPosts.isNotEmpty) {
      source = 'PullPush';
    } else {
      source = 'Arctic Shift';
    }

    return (posts: merged, source: source);
  }

  /// Queries BOTH Arctic Shift (with smaller-limit 422 retry) and PullPush for
  /// archived comments by [username], merging unique comments by ID.
  Future<({List<RedditComment> comments, String source})> fetchAuthorComments(
    String username, {
    int limit = 100,
  }) async {
    final encoded = Uri.encodeQueryComponent(username.trim());

    Future<List<RedditComment>> queryArctic() async {
      for (final batchLimit in [limit.clamp(1, 50), 25]) {
        final json = await _getJson(
          '${baseUrl}comments/search?author=$encoded&limit=$batchLimit&sort=desc&md2html=false',
          timeout: const Duration(seconds: 14),
        );
        final data = json?['data'];
        if (data is List && data.isNotEmpty) {
          return _parseArchivedComments(data);
        }
        if (json == null || !json.containsKey('error')) break;
      }
      return const [];
    }

    Future<List<RedditComment>> queryPullPush() async {
      try {
        final res = await _http
            .get(
              Uri.parse(
                'https://api.pullpush.io/reddit/search/comment/?author=$encoded&size=$limit&sort=desc',
              ),
              headers: const {
                'Accept': 'application/json',
                'User-Agent': 'AthenaAndroid/1.3',
              },
            )
            .timeout(const Duration(seconds: 14));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(res.body);
          final data =
              decoded is Map<String, dynamic> ? decoded['data'] : null;
          if (data is List && data.isNotEmpty) {
            return _parseArchivedComments(data);
          }
        }
      } catch (_) {}
      return const [];
    }

    final results = await Future.wait([queryArctic(), queryPullPush()]);
    final arcticComments = results[0];
    final pullPushComments = results[1];

    final mergedById = <String, RedditComment>{};
    for (final c in arcticComments) {
      if (c.id.isNotEmpty) mergedById[c.id] = c;
    }
    for (final c in pullPushComments) {
      if (c.id.isNotEmpty) mergedById.putIfAbsent(c.id, () => c);
    }

    final merged = mergedById.values.toList()
      ..sort((a, b) => b.createdUtc.compareTo(a.createdUtc));

    final String source;
    if (arcticComments.isNotEmpty && pullPushComments.isNotEmpty) {
      source = 'Arctic Shift + PullPush';
    } else if (arcticComments.isNotEmpty) {
      source = 'Arctic Shift';
    } else if (pullPushComments.isNotEmpty) {
      source = 'PullPush';
    } else {
      source = 'Arctic Shift';
    }

    return (comments: merged, source: source);
  }

  List<RedditPost> _parseArchivedPosts(List<dynamic> rawList) {
    final out = <RedditPost>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final post = RedditPost.fromJson(item);
      final removedCat = (item['removed_by_category'] as String?) ?? '';
      String status = 'ARCHIVED';
      if (removedCat == 'moderator') {
        status = 'REMOVED BY MOD';
      } else if (removedCat == 'reddit' || removedCat == 'anti_evil_ops') {
        status = 'REMOVED BY REDDIT';
      } else if (removedCat == 'deleted' ||
          item['author'] == '[deleted]' ||
          item['selftext'] == '[deleted]') {
        status = 'DELETED';
      }
      out.add(
        post.copyWith(
          isRestoredFromArchive: true,
          archiveStatusLabel: status,
        ),
      );
    }
    return out;
  }

  List<RedditComment> _parseArchivedComments(List<dynamic> rawList) {
    final out = <RedditComment>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] as String?) ?? '';
      final createdSeconds = (item['created_utc'] as num?)?.toDouble() ?? 0;
      final sub = (item['subreddit'] as String?)?.trim() ?? '';
      final body = RedditPost.unescapeHtml((item['body'] as String?) ?? '');
      final linkId = item['link_id'] as String?;
      final permalink = item['permalink'] as String?;
      final rawTitle = item['link_title'] as String?;
      out.add(
        RedditComment(
          id: id,
          fullname: (item['name'] as String?) ?? 't1_$id',
          author: (item['author'] as String?) ?? '[deleted]',
          body: body,
          score: (item['score'] as num?)?.toInt() ?? 0,
          createdUtc: DateTime.fromMillisecondsSinceEpoch(
            (createdSeconds * 1000).round(),
            isUtc: true,
          ),
          depth: 0,
          isRestoredFromArchive: true,
          mediaMetadata:
              RedditMediaMetadataItem.parseMap(item['media_metadata']),
          subreddit: sub.isNotEmpty ? sub : null,
          linkId: linkId,
          permalink: permalink,
          linkTitle: (rawTitle != null && rawTitle.trim().isNotEmpty)
              ? RedditPost.unescapeHtml(rawTitle)
              : null,
        ),
      );
    }
    return out;
  }

  static String revedditUserUrl(String username) =>
      'https://www.reveddit.com/y/$username/';

  static String waybackUserUrl(String username) =>
      'https://web.archive.org/web/*/https://www.reddit.com/user/$username/*';

  /// Recursively restores any `[deleted]` / `[removed]` comments in a tree.
  Future<List<RedditComment>> restoreDeletedComments(
    List<RedditComment> tree,
  ) async {
    final deletedIds = <String>[];
    void collect(List<RedditComment> list) {
      for (final c in list) {
        if (c.isDeletedOrRemoved && c.id.isNotEmpty) {
          deletedIds.add(c.id);
        }
        collect(c.replies);
      }
    }

    collect(tree);
    if (deletedIds.isEmpty) return tree;

    final restoredMap = await fetchCommentsByIds(deletedIds);
    if (restoredMap.isEmpty) return tree;

    List<RedditComment> apply(List<RedditComment> list) {
      return list.map((c) {
        final nextReplies = apply(c.replies);
        final archived = restoredMap[c.id];
        if (archived != null && c.isDeletedOrRemoved) {
          final body = (archived['body'] as String?) ?? c.body;
          final author = (archived['author'] as String?) ?? c.author;
          if (body.isNotEmpty && body != '[deleted]' && body != '[removed]') {
            return c.copyWith(
              author: author,
              body: body,
              replies: nextReplies,
              isRestoredFromArchive: true,
            );
          }
        }
        return c.copyWith(replies: nextReplies);
      }).toList();
    }

    return apply(tree);
  }
}

class WaybackProfileSnapshot {
  final String timestamp;
  final String originalUrl;
  final String mimeType;
  final String statusCode;

  const WaybackProfileSnapshot({
    required this.timestamp,
    required this.originalUrl,
    required this.mimeType,
    required this.statusCode,
  });

  String get formattedDate {
    if (timestamp.length < 8) return timestamp;
    final y = timestamp.substring(0, 4);
    final m = timestamp.substring(4, 6);
    final d = timestamp.substring(6, 8);
    if (timestamp.length >= 12) {
      final hh = timestamp.substring(8, 10);
      final mm = timestamp.substring(10, 12);
      return '$y-$m-$d $hh:$mm';
    }
    return '$y-$m-$d';
  }

  String get archiveUrl => 'https://web.archive.org/web/$timestamp/$originalUrl';
  String get rawArchiveUrl =>
      'https://web.archive.org/web/${timestamp}id_/$originalUrl';
}

class WaybackExtractedEntry {
  final String title;
  final String subreddit;
  final String permalink;
  final String snippet;
  final String snapshotDate;
  final String archiveUrl;

  const WaybackExtractedEntry({
    required this.title,
    required this.subreddit,
    required this.permalink,
    required this.snippet,
    required this.snapshotDate,
    required this.archiveUrl,
  });
}

/// Port of `WaybackMachine.java` + native Wayback CDX profile search & HTML/JSON
/// extractor + Archive.is helpers.
class WaybackMachineService {
  static const String cdxUrlTemplate =
      'https://web.archive.org/web/timemap/json/';
  static const String cdxSearchEndpoint =
      'https://web.archive.org/cdx/search/cdx';
  static const Duration cdxTimeout = Duration(seconds: 10);
  static const Duration profileSearchTimeout = Duration(seconds: 15);
  static const Duration failureCooldown = Duration(seconds: 60);
  static const int _maxCacheEntries = 500;

  final http.Client _http;
  final Map<String, String> _cache = {};
  DateTime? _lastFailure;

  void _cachePut(String key, String value) {
    _cache.remove(key);
    _cache[key] = value;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  WaybackMachineService({http.Client? client})
      : _http = client ?? http.Client();

  static String waybackPageUrl(String targetUrl) =>
      'https://web.archive.org/web/*/$targetUrl';

  static String archiveIsUrl(String targetUrl) =>
      'https://archive.is/newest/$targetUrl';

  /// Searches the Internet Archive CDX API specifically for captured snapshots
  /// of `u/<username>`'s Reddit profile (both `www.reddit.com` and `old.reddit.com`).
  Future<List<WaybackProfileSnapshot>> searchUserProfileSnapshots(
    String username, {
    int limit = 50,
  }) async {
    final clean = username.trim();
    if (clean.isEmpty) return const [];

    final queries = [
      'reddit.com/user/$clean',
      'old.reddit.com/user/$clean',
      'www.reddit.com/user/$clean',
    ];

    final seen = <String>{};
    final snapshots = <WaybackProfileSnapshot>[];

    // Run CDX lookups in parallel instead of sequentially (cuts worst-case wait 3x)
    final batches = await Future.wait(
      queries.map((target) async {
        try {
          final uri = Uri.parse(cdxSearchEndpoint).replace(
            queryParameters: {
              'url': '$target*',
              'output': 'json',
              'fl': 'timestamp,original,statuscode,mimetype',
              'filter': 'statuscode:200',
              'collapse': 'digest',
              'limit': '$limit',
            },
          );
          final res = await _http
              .get(uri, headers: {'Accept': 'application/json'})
              .timeout(profileSearchTimeout);
          if (res.statusCode < 200 || res.statusCode >= 300) {
            return const <WaybackProfileSnapshot>[];
          }
          final decoded = jsonDecode(res.body);
          if (decoded is! List || decoded.length < 2) {
            return const <WaybackProfileSnapshot>[];
          }
          final out = <WaybackProfileSnapshot>[];
          for (var i = 1; i < decoded.length; i++) {
            final row = decoded[i];
            if (row is! List || row.length < 4) continue;
            out.add(
              WaybackProfileSnapshot(
                timestamp: row[0].toString(),
                originalUrl: row[1].toString(),
                statusCode: row[2].toString(),
                mimeType: row[3].toString(),
              ),
            );
          }
          return out;
        } catch (_) {
          return const <WaybackProfileSnapshot>[];
        }
      }),
    );

    for (final batch in batches) {
      for (final snap in batch) {
        final dedupKey = '${snap.timestamp}|${snap.originalUrl}';
        if (seen.add(dedupKey)) {
          snapshots.add(snap);
        }
      }
    }

    snapshots.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return snapshots.take(limit).toList();
  }

  /// Downloads a Wayback Machine profile snapshot directly inside Athena and
  /// parses any archived Reddit posts/links out of HTML or JSON so they display
  /// natively inside the client.
  Future<List<WaybackExtractedEntry>> extractEntriesFromSnapshot(
    WaybackProfileSnapshot snapshot,
  ) async {
    try {
      final res = await _http
          .get(Uri.parse(snapshot.rawArchiveUrl))
          .timeout(profileSearchTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      return parseSnapshotBody(
        body: res.body,
        snapshotDate: snapshot.formattedDate,
        archiveUrl: snapshot.archiveUrl,
      );
    } catch (_) {
      return const [];
    }
  }

  static List<WaybackExtractedEntry> parseSnapshotBody({
    required String body,
    required String snapshotDate,
    required String archiveUrl,
  }) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return const [];

    // 1. JSON snapshot (e.g. /user/<name>.json captured by Wayback)
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        final children = decoded is Map<String, dynamic>
            ? (decoded['data']?['children'] as List?)
            : null;
        if (children != null) {
          final out = <WaybackExtractedEntry>[];
          for (final c in children) {
            if (c is! Map<String, dynamic>) continue;
            final d = c['data'];
            if (d is! Map<String, dynamic>) continue;
            final title = (d['title'] as String?) ?? (d['link_title'] as String?) ?? '';
            final bodyText = (d['body'] as String?) ?? (d['selftext'] as String?) ?? '';
            final sub = (d['subreddit'] as String?) ?? '';
            final permalink = (d['permalink'] as String?) ?? '';
            if (title.isEmpty && bodyText.isEmpty) continue;
            out.add(
              WaybackExtractedEntry(
                title: title.isNotEmpty ? title : 'Comment in r/$sub',
                subreddit: sub,
                permalink: permalink,
                snippet: bodyText.length > 260
                    ? '${bodyText.substring(0, 260)}…'
                    : bodyText,
                snapshotDate: snapshotDate,
                archiveUrl: archiveUrl,
              ),
            );
          }
          if (out.isNotEmpty) return out;
        }
      } catch (_) {}
    }

    // 2. HTML snapshot (old.reddit.com or www.reddit.com shreddit markup)
    final seenPermalinks = <String>{};
    final entries = <WaybackExtractedEntry>[];

    // Match modern shreddit-post tags first
    final shredditRegex = RegExp(
      r'post-title="([^"]+)"[^>]*permalink="(/r/([^/"]+)/comments/[^"]+)"',
      caseSensitive: false,
    );
    for (final m in shredditRegex.allMatches(body)) {
      final permalink = m.group(2)!;
      if (!seenPermalinks.add(permalink)) continue;
      entries.add(
        WaybackExtractedEntry(
          title: _cleanHtml(m.group(1)!),
          subreddit: m.group(3)!,
          permalink: permalink,
          snippet: '',
          snapshotDate: snapshotDate,
          archiveUrl: archiveUrl,
        ),
      );
    }

    // Match classic old.reddit.com & standard anchor tags pointing to /r/<sub>/comments/<id>/...
    final linkRegex = RegExp(
      r'<a[^>]+href="(?:https?://(?:[\w-]+\.)?reddit\.com)?(/r/([A-Za-z0-9_]+)/comments/([a-z0-9]+)/[^"#?]*)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    for (final m in linkRegex.allMatches(body)) {
      final permalink = m.group(1)!;
      final sub = m.group(2)!;
      final text = _cleanHtml(m.group(4)!);
      if (text.length < 4) continue;
      final lowerText = text.toLowerCase();
      if (lowerText.contains('comment') && RegExp(r'^\d+\s+comments?$').hasMatch(lowerText)) {
        continue;
      }
      if (lowerText == 'permalink' || lowerText == 'context' || lowerText == 'full comments') {
        continue;
      }
      if (!seenPermalinks.add(permalink)) continue;
      entries.add(
        WaybackExtractedEntry(
          title: text,
          subreddit: sub,
          permalink: permalink,
          snippet: '',
          snapshotDate: snapshotDate,
          archiveUrl: archiveUrl,
        ),
      );
    }

    return entries.take(60).toList();
  }

  static String _cleanHtml(String input) {
    return input
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Looks up the oldest HTTP 200 Wayback capture for a deleted Imgur or
  /// Reddit media URL (matching `WaybackMachine.pickTimestamp`).
  Future<String?> resolveArchivedMediaUrl(String contentUrl) async {
    if (_cache.containsKey(contentUrl)) {
      final cached = _cache[contentUrl]!;
      return cached.isEmpty ? null : cached;
    }

    if (_lastFailure != null &&
        DateTime.now().difference(_lastFailure!) < failureCooldown) {
      return null;
    }

    try {
      final res = await _http
          .get(Uri.parse('$cdxUrlTemplate$contentUrl'))
          .timeout(cdxTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        _lastFailure = DateTime.now();
        return null;
      }
      _lastFailure = null;
      final decoded = jsonDecode(res.body);
      final timestamp = pickTimestamp(decoded);
      if (timestamp == null) {
        _cachePut(contentUrl, '');
        return null;
      }
      final archivedUrl = 'https://web.archive.org/web/${timestamp}if_/$contentUrl';
      _cachePut(contentUrl, archivedUrl);
      return archivedUrl;
    } catch (_) {
      _lastFailure = DateTime.now();
      return null;
    }
  }

  static String? pickTimestamp(dynamic snapshots) {
    if (snapshots is! List || snapshots.length < 2) return null;
    final header = snapshots.first;
    var timestampCol = 1;
    var statusCol = -1;
    if (header is List) {
      for (var i = 0; i < header.length; i++) {
        if (header[i] == 'timestamp') timestampCol = i;
        if (header[i] == 'statuscode') statusCol = i;
      }
    }
    String? fallback;
    final digits = RegExp(r'^\d{4,14}$');
    for (var i = 1; i < snapshots.length; i++) {
      final row = snapshots[i];
      if (row is! List || row.length <= timestampCol) continue;
      final ts = row[timestampCol]?.toString() ?? '';
      if (!digits.hasMatch(ts)) continue;
      if (statusCol < 0 ||
          (row.length > statusCol && row[statusCol]?.toString() == '200')) {
        return ts;
      }
      fallback ??= ts;
    }
    return fallback;
  }
}

/// Port of `RedgifsTokenManager.java` + `BaseFixRedgifsApiPatch.java`.
/// Fetches a fresh temporary Redgifs v2 token with matching User-Agent and
/// caches it for 23 hours.
class RedgifsService {
  static const String _tempAuthUrl =
      'https://api.redgifs.com/v2/auth/temporary';
  static const String _gifInfoBase = 'https://api.redgifs.com/v2/gifs/';
  static const Duration _expiry = Duration(hours: 23);

  final http.Client _http;
  String? _cachedToken;
  DateTime? _cachedAt;
  String _cachedUa = '';
  Future<String?>? _tokenInFlight;
  final Map<String, String> _resolvedUrlCache = {};
  static const int _maxUrlCache = 200;

  RedgifsService({http.Client? client}) : _http = client ?? http.Client();

  Future<String?> _getToken(String userAgent) {
    if (_cachedToken != null &&
        _cachedAt != null &&
        _cachedUa == userAgent &&
        DateTime.now().difference(_cachedAt!) < _expiry) {
      return Future.value(_cachedToken);
    }
    if (_tokenInFlight != null) return _tokenInFlight!;
    final future = _fetchTempToken(userAgent);
    _tokenInFlight = future;
    future.whenComplete(() {
      if (identical(_tokenInFlight, future)) _tokenInFlight = null;
    });
    return future;
  }

  Future<String?> _fetchTempToken(String userAgent) async {
    try {
      final res = await _http.get(
        Uri.parse(_tempAuthUrl),
        headers: {
          'User-Agent': userAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final token = json['token'] as String?;
      if (token != null && token.isNotEmpty) {
        _cachedToken = token;
        _cachedAt = DateTime.now();
        _cachedUa = userAgent;
      }
      return token;
    } catch (_) {
      return null;
    }
  }

  /// Extracts a Redgifs ID from URLs like `https://redgifs.com/watch/<id>`.
  static String? extractId(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.host.contains('redgifs.com')) return null;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    return segments.last.split('.').first.toLowerCase();
  }

  Future<String?> resolveDirectVideoUrl(
    String redgifsUrl, {
    String userAgent = 'Athena',
  }) async {
    final id = extractId(redgifsUrl);
    if (id == null) return null;
    final cached = _resolvedUrlCache[id];
    if (cached != null) return cached;
    final token = await _getToken(userAgent);
    if (token == null) return null;
    try {
      final res = await _http.get(
        Uri.parse('$_gifInfoBase$id'),
        headers: {
          'Authorization': 'Bearer $token',
          'User-Agent': userAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final gif = json['gif'] as Map<String, dynamic>?;
      final urls = gif?['urls'] as Map<String, dynamic>?;
      final direct = (urls?['hd'] as String?) ?? (urls?['sd'] as String?);
      if (direct != null && direct.isNotEmpty) {
        _resolvedUrlCache[id] = direct;
        while (_resolvedUrlCache.length > _maxUrlCache) {
          _resolvedUrlCache.remove(_resolvedUrlCache.keys.first);
        }
      }
      return direct;
    } catch (_) {
      return null;
    }
  }
}

/// Port of `Fix slow Giphy loading` + inline Giphy preview URL extractor.
class GiphyResolverService {
  // Matches:
  // - media.giphy.com/media/v1.<trackingToken>/<id>/giphy.gif
  // - i.giphy.com/media/<id>/giphy.gif
  // - i.giphy.com/<id>.gif
  // - giphy.com/gifs/<slug>-<id> or giphy.com/embed/<id>
  static final RegExp _giphyV1MediaRegex = RegExp(
    r'giphy\.com/media/v1\.[^/]+/([a-zA-Z0-9_-]+)',
    caseSensitive: false,
  );
  static final RegExp _giphyMediaRegex = RegExp(
    r'giphy\.com/(?:gifs/(?:[a-zA-Z0-9_-]+-)?|media/|embed/)([a-zA-Z0-9_-]+)',
    caseSensitive: false,
  );
  static final RegExp _giphyRootFileRegex = RegExp(
    r'i\.giphy\.com/([a-zA-Z0-9_-]+)\.(?:gif|mp4|webp)',
    caseSensitive: false,
  );

  static String? extractId(String url) {
    final v1 = _giphyV1MediaRegex.firstMatch(url);
    if (v1 != null) return v1.group(1);
    final root = _giphyRootFileRegex.firstMatch(url);
    if (root != null) return root.group(1);
    final match = _giphyMediaRegex.firstMatch(url);
    final candidate = match?.group(1);
    if (candidate == null || candidate.toLowerCase().startsWith('v1')) {
      return null;
    }
    return candidate;
  }

  /// Directly builds Giphy's MP4 URL without waiting for Giphy API roundtrips.
  static String? directMp4Url(String url) {
    final id = extractId(url);
    if (id == null) return null;
    return 'https://i.giphy.com/media/$id/giphy.mp4';
  }

  static String? directGifUrl(String url) {
    final id = extractId(url);
    if (id == null) return null;
    return 'https://i.giphy.com/media/$id/giphy.gif';
  }

  /// Returns an ordered fallback chain of Giphy GIF URLs for a Giphy ID or URL.
  static List<String> candidateGifUrls(String idOrUrl) {
    final out = <String>[];
    void add(String? u) {
      if (u != null && u.startsWith('http') && !out.contains(u)) out.add(u);
    }

    final isUrl = idOrUrl.startsWith('http');
    final id = isUrl ? extractId(idOrUrl) : idOrUrl.trim();
    if (isUrl) {
      final path = (Uri.tryParse(idOrUrl)?.path ?? '').toLowerCase();
      if (path.endsWith('.gif') || path.endsWith('.webp')) {
        add(idOrUrl);
      }
    }
    if (id != null && id.isNotEmpty) {
      add('https://i.giphy.com/media/$id/giphy.gif');
      add('https://media.giphy.com/media/$id/giphy.gif');
      add('https://media0.giphy.com/media/$id/giphy.gif');
      add('https://i.giphy.com/$id.gif');
    }
    return out;
  }
}

/// Port of `Fix /s/ links` (`BaseFixSLinksPatch.java`).
class SLinkResolverService {
  static final RegExp sLinkPattern = RegExp(
    r'https?://(?:[\w-]+\.)?reddit\.com/r/[^/\s]+/s/[^/\s?#]+',
    caseSensitive: false,
  );

  final http.Client _http;

  SLinkResolverService({http.Client? client}) : _http = client ?? http.Client();

  static bool isSLink(String url) => sLinkPattern.hasMatch(url);

  Future<String> resolve(String url, {required String userAgent}) async {
    if (!isSLink(url)) return url;
    http.StreamedResponse? streamed;
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..followRedirects = false
        ..headers['User-Agent'] = userAgent;
      streamed = await _http.send(request).timeout(const Duration(seconds: 8));
      final location = streamed.headers['location'];
      if (location != null && location.isNotEmpty) {
        return Uri.parse(url).resolve(location).toString();
      }
    } catch (_) {
    } finally {
      // Drain/close response stream immediately so IOClient never leaks a socket
      if (streamed != null) {
        unawaited(streamed.stream.drain<void>().catchError((_) {}));
      }
    }
    return url;
  }
}

/// Port of `RandomSubredditResolver.java` from breal-morphe-patches.
/// Picks an active, non-NSFW subreddit (50–100k subscribers, preferring <=50k)
/// via seeded search queries with a 24-subreddit recent deduplication window.
class RandomSubredditService {
  static const int minSubscribers = 50;
  static const int softMaxSubscribers = 50000;
  static const int hardMaxSubscribers = 100000;
  static const int maxSearchAttempts = 4;
  static const int recentLimit = 24;

  static const List<String> _querySeeds = [
    'ab', 'ac', 'ad', 'al', 'am', 'an', 'ar', 'as', 'at',
    'ba', 'be', 'bi', 'bo', 'br', 'bu', 'ca', 'ce', 'ch', 'co', 'cr', 'cu',
    'de', 'di', 'do', 'dr', 'el', 'em', 'en', 'er', 'fa', 'fi', 'fo', 'fr',
    'ga', 'ge', 'gl', 'go', 'gr', 'ha', 'he', 'hi', 'ho', 'hu',
    'in', 'la', 'le', 'li', 'lo', 'ma', 'me', 'mi', 'mo', 'na', 'ne', 'ni',
    'no', 'pa', 'pe', 'ph', 'pi', 'pl', 'po', 'pr', 'qu', 'ra', 're', 'ri',
    'ro', 'sa', 'sc', 'se', 'sh', 'si', 'sk', 'sl', 'so', 'sp', 'st', 'su',
    'ta', 'te', 'th', 'ti', 'to', 'tr', 'va', 've', 'vi', 'wa', 'we', 'wi',
    'analog', 'archive', 'botany', 'craft', 'diagram', 'field', 'folk',
    'garden', 'gear', 'handmade', 'library', 'manual', 'micro', 'museum',
    'repair', 'tool', 'urban', 'vintage',
  ];

  static const Set<String> _rejected = {
    'all', 'popular', 'random', 'randnsfw', 'announcements', 'askreddit',
    'funny', 'pics', 'gaming', 'todayilearned', 'worldnews', 'news',
    'aww', 'videos', 'movies', 'music',
  };

  final Random _random = Random();
  final List<String> _recent = [];

  Future<String?> pick({
    required Future<List<RedditSubreddit>> Function(String query) searchFn,
  }) async {
    for (var attempt = 0; attempt < maxSearchAttempts; attempt++) {
      final query = _nextQuery();
      try {
        final candidates = await searchFn(query);
        final accepted = <RedditSubreddit>[];
        final preferred = <RedditSubreddit>[];
        for (final sub in candidates) {
          final lower = sub.name.toLowerCase();
          if (sub.over18 || _rejected.contains(lower)) continue;
          if (sub.subscribers < minSubscribers ||
              sub.subscribers > hardMaxSubscribers) {
            continue;
          }
          accepted.add(sub);
          if (sub.subscribers <= softMaxSubscribers) {
            preferred.add(sub);
          }
        }
        final pool = preferred.isNotEmpty ? preferred : accepted;
        if (pool.isNotEmpty) {
          final fresh = pool
              .where((s) => !_recent.contains(s.name.toLowerCase()))
              .toList();
          final pickFrom = fresh.isNotEmpty ? fresh : pool;
          final chosen = pickFrom[_random.nextInt(pickFrom.length)];
          _remember(chosen.name);
          return chosen.name;
        }
      } catch (_) {}
    }
    return null;
  }

  String _nextQuery() {
    if (_random.nextInt(4) == 0) {
      final len = 2 + _random.nextInt(2);
      return String.fromCharCodes(
        List.generate(len, (_) => 97 + _random.nextInt(26)),
      );
    }
    return _querySeeds[_random.nextInt(_querySeeds.length)];
  }

  void _remember(String name) {
    final lower = name.toLowerCase();
    _recent.remove(lower);
    _recent.add(lower);
    while (_recent.length > recentLimit) {
      _recent.removeAt(0);
    }
  }
}

/// Port of `RedditFixAudioInDownloadsInterceptor.java` + download notifications.
/// Parses `v.redd.it/<id>/DASHPlaylist.mpd` XML to resolve best audio track
/// and video stream, saves files locally, and triggers Android notifications.
class MediaDownloadService {
  final http.Client _http;

  MediaDownloadService({http.Client? client}) : _http = client ?? http.Client();

  static final RegExp _vRedditBaseRegex =
      RegExp(r'^(https?://v\.redd\.it/[a-zA-Z0-9]+)');

  /// Parses DASHPlaylist.mpd to find the highest-bandwidth audio track and
  /// closest-resolution video track (exact logic from Boost Morphe patch).
  Future<({String? videoUrl, String? audioUrl})> resolveVRedditDashTracks(
    String mediaUrl, {
    int preferredHeight = 720,
    required String userAgent,
  }) async {
    final match = _vRedditBaseRegex.firstMatch(mediaUrl);
    if (match == null) return (videoUrl: mediaUrl, audioUrl: null);
    final baseUrl = match.group(1)!;
    try {
      final res = await _http.get(
        Uri.parse('$baseUrl/DASHPlaylist.mpd'),
        headers: {'User-Agent': userAgent},
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (videoUrl: mediaUrl, audioUrl: null);
      }
      final doc = XmlDocument.parse(res.body);
      final reps = doc.findAllElements('Representation');

      String? bestAudioFile;
      var maxAudioBw = -1;
      String? bestVideoFile;
      var bestVideoDist = 1 << 30;
      var bestVideoBw = -1;

      for (final rep in reps) {
        final baseEl = rep.findElements('BaseURL').firstOrNull;
        final fileName = baseEl?.innerText.trim();
        if (fileName == null || fileName.isEmpty) continue;

        final parent = rep.parentElement;
        final mime =
            '${rep.getAttribute('mimeType') ?? ''} ${parent?.getAttribute('mimeType') ?? ''}'
                .toLowerCase();
        final contentType =
            '${rep.getAttribute('contentType') ?? ''} ${parent?.getAttribute('contentType') ?? ''}'
                .toLowerCase();
        final codecs =
            '${rep.getAttribute('codecs') ?? ''} ${parent?.getAttribute('codecs') ?? ''}'
                .toLowerCase();
        final bw = int.tryParse(rep.getAttribute('bandwidth') ?? '') ?? 0;

        final isAudio = mime.contains('audio') ||
            contentType.contains('audio') ||
            codecs.contains('mp4a');
        final isVideo = mime.contains('video') ||
            contentType.contains('video') ||
            codecs.contains('avc') ||
            codecs.contains('hvc') ||
            codecs.contains('vp9') ||
            codecs.contains('vp09');

        if (isAudio && bw > maxAudioBw) {
          maxAudioBw = bw;
          bestAudioFile = fileName;
        } else if (isVideo) {
          final height = int.tryParse(rep.getAttribute('height') ?? '') ?? -1;
          final dist =
              height >= 0 ? (height - preferredHeight).abs() : (1 << 29);
          if (bestVideoFile == null ||
              dist < bestVideoDist ||
              (dist == bestVideoDist && bw > bestVideoBw)) {
            bestVideoDist = dist;
            bestVideoBw = bw;
            bestVideoFile = fileName;
          }
        }
      }

      return (
        videoUrl: bestVideoFile != null ? '$baseUrl/$bestVideoFile' : mediaUrl,
        audioUrl: bestAudioFile != null ? '$baseUrl/$bestAudioFile' : null,
      );
    } catch (_) {
      return (videoUrl: mediaUrl, audioUrl: null);
    }
  }

  Future<File> downloadMedia({
    required String url,
    required String filenamePrefix,
    required String userAgent,
    required MorpheTweaksSettings morphe,
  }) async {
    String downloadUrl = url;
    String? audioTrackUrl;
    if (morphe.fixVideoDownloadAudio && url.contains('v.redd.it')) {
      final resolved =
          await resolveVRedditDashTracks(url, userAgent: userAgent);
      downloadUrl = resolved.videoUrl ?? url;
      audioTrackUrl = resolved.audioUrl;
    }

    final dir = await getApplicationDocumentsDirectory();
    final downloadsDir = Directory('${dir.path}/athena_downloads');
    if (!downloadsDir.existsSync()) {
      downloadsDir.createSync(recursive: true);
    }

    // Stream download directly to disk instead of buffering full video in RAM
    final req = http.Request('GET', Uri.parse(downloadUrl))
      ..headers['User-Agent'] = userAgent;
    final streamed = await _http.send(req).timeout(const Duration(seconds: 30));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      unawaited(streamed.stream.drain<void>().catchError((_) {}));
      throw Exception('Download failed (HTTP ${streamed.statusCode})');
    }

    final ext = _guessExtension(downloadUrl, streamed.headers['content-type']);
    final safePrefix =
        filenamePrefix.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final outFile = File('${downloadsDir.path}/${safePrefix}_$stamp.$ext');
    final sink = outFile.openWrite();
    try {
      await streamed.stream
          .timeout(const Duration(seconds: 60))
          .pipe(sink);
    } finally {
      await sink.close();
    }

    // If a separate DASH audio track exists, stream it alongside so audio is preserved.
    if (audioTrackUrl != null) {
      try {
        final audioReq = http.Request('GET', Uri.parse(audioTrackUrl))
          ..headers['User-Agent'] = userAgent;
        final audioStreamed =
            await _http.send(audioReq).timeout(const Duration(seconds: 20));
        if (audioStreamed.statusCode >= 200 && audioStreamed.statusCode < 300) {
          final audioFile =
              File('${downloadsDir.path}/${safePrefix}_${stamp}_audio.mp4');
          final audioSink = audioFile.openWrite();
          try {
            await audioStreamed.stream
                .timeout(const Duration(seconds: 40))
                .pipe(audioSink);
          } finally {
            await audioSink.close();
          }
        } else {
          unawaited(audioStreamed.stream.drain<void>().catchError((_) {}));
        }
      } catch (_) {}
    }

    await MorphePlatformChannel.showDownloadCompleteNotification(
      title: 'Athena download complete',
      body: audioTrackUrl != null
          ? 'Saved ${outFile.uri.pathSegments.last} (+ DASH audio track)'
          : 'Saved ${outFile.uri.pathSegments.last}',
      visible: morphe.visibleDownloadCompleteNotification,
    );

    return outFile;
  }

  String _guessExtension(String url, String? contentType) {
    final ct = (contentType ?? '').toLowerCase();
    if (ct.contains('mp4')) return 'mp4';
    if (ct.contains('gif')) return 'gif';
    if (ct.contains('png')) return 'png';
    if (ct.contains('webp')) return 'webp';
    if (ct.contains('jpeg') || ct.contains('jpg')) return 'jpg';
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    for (final ext in ['mp4', 'gif', 'png', 'webp', 'jpg', 'jpeg']) {
      if (path.endsWith('.$ext')) return ext;
    }
    return 'bin';
  }
}

/// Port of `ImgBbUploader.java` + Imgur uploader from breal-morphe-patches.
class ImageUploadService {
  static const int maxImgBbBytes = 32 * 1024 * 1024;

  final http.Client _http;

  ImageUploadService({http.Client? client}) : _http = client ?? http.Client();

  Future<String> uploadImage({
    required File file,
    required MorpheTweaksSettings morphe,
  }) async {
    if (morphe.commentImageHost == ExternalImageHost.imgbb) {
      return _uploadToImgBb(file, morphe.imgBbApiKey.trim());
    }
    return _uploadToImgur(file, morphe.imgurClientId.trim());
  }

  Future<String> _uploadToImgBb(File file, String apiKey) async {
    if (apiKey.isEmpty) {
      throw Exception('Add an ImgBB API key in Settings → Morphe Tweaks.');
    }
    final size = await file.length();
    if (size > maxImgBbBytes) {
      throw Exception('ImgBB supports images up to 32 MB.');
    }
    final uri = Uri.parse('https://api.imgbb.com/1/upload')
        .replace(queryParameters: {'key': apiKey});
    final request = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json'
      ..files.add(await http.MultipartFile.fromPath('image', file.path));

    final streamed = await _http.send(request).timeout(const Duration(seconds: 60));
    final body = await streamed.stream
        .bytesToString()
        .timeout(const Duration(seconds: 30));
    final json = jsonDecode(body) as Map<String, dynamic>;
    final data = json['data'] as Map<String, dynamic>?;
    final url = (data?['url'] as String?) ?? '';
    if (streamed.statusCode >= 200 &&
        streamed.statusCode < 300 &&
        json['success'] == true &&
        url.startsWith('https://')) {
      return url;
    }
    final err = (json['error'] is Map<String, dynamic>)
        ? (json['error']['message'] as String?)
        : null;
    throw Exception(err ?? 'ImgBB upload rejected (HTTP ${streamed.statusCode}).');
  }

  Future<String> _uploadToImgur(File file, String clientId) async {
    if (clientId.isEmpty) {
      throw Exception(
        'Add an Imgur Client ID or switch to ImgBB in Settings → Morphe Tweaks → Image hosting.',
      );
    }
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('https://api.imgur.com/3/image'),
    )
      ..headers['Authorization'] = 'Client-ID $clientId'
      ..files.add(await http.MultipartFile.fromPath('image', file.path));

    final streamed = await _http.send(request).timeout(const Duration(seconds: 60));
    final body = await streamed.stream
        .bytesToString()
        .timeout(const Duration(seconds: 30));
    final json = jsonDecode(body) as Map<String, dynamic>;
    final data = json['data'] as Map<String, dynamic>?;
    final link = (data?['link'] as String?) ?? '';
    if (streamed.statusCode >= 200 &&
        streamed.statusCode < 300 &&
        link.startsWith('https://')) {
      return link;
    }
    throw Exception('Imgur upload failed (HTTP ${streamed.statusCode}).');
  }
}

/// Port of `Custom Synccit URL` patch from breal-morphe-patches.
class SynccitService {
  final http.Client _http;

  SynccitService({http.Client? client}) : _http = client ?? http.Client();

  Future<void> markRead({
    required MorpheTweaksSettings morphe,
    required String postId,
  }) async {
    final endpoint = morphe.customSynccitUrl.trim();
    if (endpoint.isEmpty ||
        morphe.synccitUsername.trim().isEmpty ||
        morphe.synccitAuthCode.trim().isEmpty) {
      return;
    }
    try {
      final payload = jsonEncode({
        'username': morphe.synccitUsername.trim(),
        'auth': morphe.synccitAuthCode.trim(),
        'dev': 'Athena',
        'mode': 'update',
        'links': [
          {'id': postId},
        ],
      });
      await _http.post(
        Uri.parse(endpoint),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'data': payload},
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }
}
