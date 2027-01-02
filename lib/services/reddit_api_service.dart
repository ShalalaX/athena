import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../models/morphe_settings.dart';
import '../models/reddit_models.dart';
import '../models/spoof_client_config.dart';
import 'morphe_patch_services.dart';
import 'reddit_auth_service.dart';

class RedditApiException implements Exception {
  final String message;
  final int? statusCode;

  const RedditApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Full Reddit API client using Spoof Client OAuth tokens (or `.json` fallback
/// for `/r/all` and explicit read-only mode) with Boost Morphe patch behavior.
class RedditApiService {
  final http.Client _http;
  final RandomSubredditService randomSubreddit;

  RedditApiService({
    http.Client? client,
    RedditAuthService? authService,
    ArcticShiftService? arcticShift,
    SLinkResolverService? sLinkResolver,
    RandomSubredditService? randomSubreddit,
  }) : _http = client ?? http.Client(),
       randomSubreddit = randomSubreddit ?? RandomSubredditService() {
    this.authService = authService ?? RedditAuthService(client: _http);
    this.arcticShift = arcticShift ?? ArcticShiftService(client: _http);
    this.sLinkResolver = sLinkResolver ?? SLinkResolverService(client: _http);
  }

  late final RedditAuthService authService;
  late final ArcticShiftService arcticShift;
  late final SLinkResolverService sLinkResolver;

  /// Performs an idempotent GET with strict timeout and one automatic retry on
  /// transient stale keep-alive socket errors (common after Android Doze).
  Future<http.Response> _getWithRetry(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      return await _http.get(uri, headers: headers).timeout(timeout);
    } on SocketException {
      return await _http.get(uri, headers: headers).timeout(timeout);
    } on http.ClientException {
      return await _http.get(uri, headers: headers).timeout(timeout);
    }
  }

  Future<http.Response> _postWithTimeout(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
    Duration timeout = const Duration(seconds: 15),
  }) {
    return _http.post(uri, headers: headers, body: body).timeout(timeout);
  }

  static Future<dynamic> _decodeJsonOffMainIfLarge(String body) {
    if (body.length < 32768) {
      return Future<dynamic>.value(jsonDecode(body));
    }
    return Isolate.run(() => jsonDecode(body));
  }

  Future<Map<String, String>> _buildHeaders({
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final headers = <String, String>{
      'User-Agent': config.userAgent.trim().isNotEmpty
          ? config.userAgent.trim()
          : SpoofClientConfig.defaultUserAgent,
      'Accept': 'application/json',
    };

    RedditSession? active = session;
    if (active != null && active.isExpired && active.refreshToken.isNotEmpty) {
      active = await onRefreshSession();
    }
    if (active != null && active.accessToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${active.accessToken}';
    }
    return headers;
  }

  /// Fetches posts for Home, Popular, All, or any subreddit.
  /// Implements Morphe's `Fix /r/all` while preserving OAuth Bearer auth on
  /// `oauth.reddit.com` (preventing 403 WAF blocks on `www.reddit.com`).
  Future<FeedListing> fetchFeed({
    required String subreddit,
    required String sort,
    String? timeFilter,
    String? after,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
    required MorpheTweaksSettings morphe,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final subLower = subreddit.trim().toLowerCase();
    final isHome = subLower.isEmpty || subLower == 'home';

    final query = <String, String>{
      'limit': '25',
      'raw_json': '1',
    };
    if (after != null && after.isNotEmpty) query['after'] = after;
    if ((sort == 'top' || sort == 'controversial') && timeFilter != null) {
      query['t'] = timeFilter;
    }

    // Build ordered candidate URIs so r/all never fails with 403:
    // 1. When authenticated, always keep oauth.reddit.com + Bearer token.
    //    If Morphe Fix /r/all is on, try /r/all/<sort>/.json first (exact
    //    RAllPatch.java behavior), then fall back to /r/all/<sort>.
    // 2. When unauthenticated (read-only mode), try www.reddit.com and
    //    old.reddit.com with clean browser-compatible headers if needed.
    final candidates = <Uri>[];
    if (isAuthenticated) {
      final basePath = isHome ? '/$sort' : '/r/$subreddit/$sort';
      if (subLower == 'all' && morphe.fixRAllJsonEndpoint) {
        candidates.add(
          Uri.parse('https://oauth.reddit.com$basePath/.json')
              .replace(queryParameters: query),
        );
      }
      candidates.add(
        Uri.parse('https://oauth.reddit.com$basePath')
            .replace(queryParameters: query),
      );
      if (subLower == 'all') {
        candidates.add(
          Uri.parse('https://oauth.reddit.com/r/all.json')
              .replace(queryParameters: query),
        );
      }
    } else {
      final basePath = isHome ? '/r/popular/$sort' : '/r/$subreddit/$sort';
      candidates.add(
        Uri.parse('https://www.reddit.com$basePath.json')
            .replace(queryParameters: query),
      );
      candidates.add(
        Uri.parse('https://old.reddit.com$basePath.json')
            .replace(queryParameters: query),
      );
    }

    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );

    http.Response? lastResponse;
    for (final uri in candidates) {
      final res = await _getWithRetry(uri, headers: headers);
      lastResponse = res;
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return _parseFeedResponse(res.body);
      }
      // If unauthenticated www.reddit.com returns 403, try next candidate
      if (res.statusCode != 403 && res.statusCode != 404) {
        break;
      }
    }

    final code = lastResponse?.statusCode ?? 0;
    final hint = !isAuthenticated && code == 403
        ? ' (Reddit blocks unauthenticated public .json requests — sign in with Spoof Client in Settings)'
        : '';
    throw RedditApiException(
      'Reddit returned HTTP $code for ${candidates.first.path}$hint',
      statusCode: code,
    );
  }

  Future<FeedListing> _parseFeedResponse(String body) async {
    final decoded = await _decodeJsonOffMainIfLarge(body);
    if (decoded is! Map<String, dynamic>) {
      return const FeedListing(posts: []);
    }
    final data = decoded['data'] as Map<String, dynamic>?;
    final children = (data?['children'] as List?) ?? const [];
    final posts = <RedditPost>[];
    for (final child in children) {
      if (child is Map<String, dynamic> && child['kind'] == 't3') {
        final d = child['data'] as Map<String, dynamic>?;
        // Disable ads built-in: never show promoted listings
        if (d?['promoted'] == true) continue;
        posts.add(RedditPost.fromJson(child));
      }
    }
    return FeedListing(
      posts: posts,
      after: data?['after'] as String?,
    );
  }

  /// Helper exposed for tests: builds the primary feed URI for a subreddit.
  static Uri buildPrimaryFeedUri({
    required String subreddit,
    required String sort,
    required bool isAuthenticated,
    required bool fixRAllJsonEndpoint,
  }) {
    final subLower = subreddit.trim().toLowerCase();
    final isHome = subLower.isEmpty || subLower == 'home';
    if (isAuthenticated) {
      final basePath = isHome ? '/$sort' : '/r/$subreddit/$sort';
      final suffix = (subLower == 'all' && fixRAllJsonEndpoint) ? '/.json' : '';
      return Uri.parse('https://oauth.reddit.com$basePath$suffix');
    }
    final basePath = isHome ? '/r/popular/$sort' : '/r/$subreddit/$sort';
    return Uri.parse('https://www.reddit.com$basePath.json');
  }

  /// Fetches full post details + comment tree, optionally restoring deleted
  /// content from Arctic Shift if enabled in Morphe Tweaks.
  Future<({RedditPost? post, List<RedditComment> comments})> fetchPostComments({
    required String permalink,
    required String sort,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
    required MorpheTweaksSettings morphe,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final baseHost =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    // Strip any query parameters (such as `?context=3` from Inbox links) before
    // building the comments endpoint path so `.json` is never appended to a query!
    final parsedLink = Uri.tryParse(permalink);
    final rawPath = (parsedLink != null && parsedLink.path.isNotEmpty)
        ? parsedLink.path
        : permalink;
    var cleanPath = rawPath.startsWith('/') ? rawPath : '/$rawPath';
    if (cleanPath.endsWith('/')) {
      cleanPath = cleanPath.substring(0, cleanPath.length - 1);
    }
    if (!isAuthenticated) cleanPath = '$cleanPath.json';

    final queryParams = <String, String>{
      'sort': sort,
      'raw_json': '1',
      'limit': '200',
      if (parsedLink != null && parsedLink.queryParameters.containsKey('context'))
        'context': parsedLink.queryParameters['context']!,
    };
    final uri = Uri.parse('$baseHost$cleanPath').replace(
      queryParameters: queryParams,
    );
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );

    final res = await _getWithRetry(uri, headers: headers);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException(
        'Could not load comments (HTTP ${res.statusCode})',
        statusCode: res.statusCode,
      );
    }

    final decoded = await _decodeJsonOffMainIfLarge(res.body);
    if (decoded is! List || decoded.length < 2) {
      return (post: null, comments: const <RedditComment>[]);
    }

    RedditPost? post;
    final postListing = decoded[0];
    if (postListing is Map<String, dynamic>) {
      final children = (postListing['data']?['children'] as List?) ?? const [];
      if (children.isNotEmpty && children.first is Map<String, dynamic>) {
        post = RedditPost.fromJson(children.first as Map<String, dynamic>);
      }
    }

    var comments = RedditComment.parseTree(decoded[1]);

    // Morphe opt-in: Automatically undelete Reddit content via Arctic Shift
    if (morphe.autoUndeleteRedditContent) {
      if (post != null && post.isDeletedOrRemoved) {
        final archivedPosts = await arcticShift.fetchPostsByIds([post.id]);
        final archived = archivedPosts[post.id];
        if (archived != null) {
          final restoredText = (archived['selftext'] as String?) ?? post.selftext;
          final restoredAuthor = (archived['author'] as String?) ?? post.author;
          post = post.copyWith(
            author: restoredAuthor,
            selftext: restoredText,
            isRestoredFromArchive: true,
          );
        }
      }
      comments = await arcticShift.restoreDeletedComments(comments);
    }

    return (post: post, comments: comments);
  }

  /// Resolves a `/s/` link or Reddit URL into a post permalink.
  Future<String?> resolveRedditUrlToPermalink(
    String url, {
    required SpoofClientConfig config,
    required MorpheTweaksSettings morphe,
  }) async {
    var resolved = url;
    if (morphe.resolveSLinks && SLinkResolverService.isSLink(url)) {
      resolved = await sLinkResolver.resolve(
        url,
        userAgent: config.userAgent,
      );
    }
    final uri = Uri.tryParse(resolved);
    if (uri == null) return null;
    if (uri.path.contains('/comments/')) {
      return uri.path;
    }
    return null;
  }

  Future<void> vote({
    required String fullname,
    required int dir, // 1 upvote, 0 neutral, -1 downvote
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) {
      throw const RedditApiException('Sign in via Spoof Client to vote.');
    }
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/vote'),
      headers: headers,
      body: {'id': fullname, 'dir': '$dir'},
      timeout: const Duration(seconds: 12),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException('Vote failed (HTTP ${res.statusCode})');
    }
  }

  Future<void> setSaved({
    required String fullname,
    required bool save,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) {
      throw const RedditApiException('Sign in via Spoof Client to save.');
    }
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final endpoint = save ? 'save' : 'unsave';
    final res = await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/$endpoint'),
      headers: headers,
      body: {'id': fullname},
      timeout: const Duration(seconds: 12),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException('Save action failed (HTTP ${res.statusCode})');
    }
  }

  Future<void> hidePost({
    required String fullname,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) return;
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/hide'),
      headers: headers,
      body: {'id': fullname},
      timeout: const Duration(seconds: 12),
    );
  }

  Future<void> submitComment({
    required String parentFullname,
    required String text,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) {
      throw const RedditApiException('Sign in via Spoof Client to comment.');
    }
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/comment'),
      headers: headers,
      body: {
        'api_type': 'json',
        'thing_id': parentFullname,
        'text': text,
      },
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException('Reply failed (HTTP ${res.statusCode})');
    }
  }

  Future<void> submitPost({
    required String subreddit,
    required String title,
    required String kind, // 'self' or 'link'
    String? text,
    String? url,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) {
      throw const RedditApiException('Sign in via Spoof Client to post.');
    }
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final body = <String, String>{
      'api_type': 'json',
      'sr': subreddit,
      'title': title,
      'kind': kind,
      'resubmit': 'true',
    };
    if (kind == 'self' && text != null) body['text'] = text;
    if (kind == 'link' && url != null) body['url'] = url;

    final res = await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/submit'),
      headers: headers,
      body: body,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException('Post submit failed (HTTP ${res.statusCode})');
    }
  }

  Future<RedditSubreddit?> fetchSubredditAbout({
    required String subreddit,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final clean = subreddit.trim();
    if (clean.isEmpty ||
        clean.toLowerCase() == 'home' ||
        clean.toLowerCase() == 'popular' ||
        clean.toLowerCase() == 'all' ||
        clean.contains('+')) {
      return null;
    }
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path =
        isAuthenticated ? '/r/$clean/about' : '/r/$clean/about.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    try {
      final res = await _http
          .get(Uri.parse('$host$path?raw_json=1'), headers: headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        return RedditSubreddit.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  Future<List<({String title, String description})>> fetchSubredditRules({
    required String subreddit,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path = isAuthenticated
        ? '/r/$subreddit/about/rules'
        : '/r/$subreddit/about/rules.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    try {
      final res = await _http
          .get(Uri.parse('$host$path?raw_json=1'), headers: headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      final decoded = jsonDecode(res.body);
      final rules = decoded is Map<String, dynamic> ? decoded['rules'] : null;
      if (rules is! List) return const [];
      return rules
          .whereType<Map<String, dynamic>>()
          .map(
            (r) => (
              title: (r['short_name'] as String?) ?? '',
              description: (r['description'] as String?) ?? '',
            ),
          )
          .where((r) => r.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> setSubscribed({
    required String subreddit,
    required bool subscribe,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) {
      throw const RedditApiException('Sign in via Spoof Client to subscribe.');
    }
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/subscribe'),
      headers: headers,
      body: {
        'action': subscribe ? 'sub' : 'unsub',
        'sr_name': subreddit,
      },
      timeout: const Duration(seconds: 12),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw RedditApiException('Subscribe failed (HTTP ${res.statusCode})');
    }
  }

  /// Batch-fetches live post metadata (up to 100 IDs per request) using the
  /// user's single-user Spoof Client OAuth token (`oauth.reddit.com/api/info`).
  /// Gives fresh signed preview/gallery/video URLs and authoritative removal
  /// status for hidden-profile or archived post IDs!
  Future<Map<String, RedditPost>> fetchPostsByFullnames({
    required List<String> fullnames,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (fullnames.isEmpty) return const {};
    final unique = fullnames.toSet().toList();
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path = isAuthenticated ? '/api/info' : '/api/info.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );

    final out = <String, RedditPost>{};
    // Chunk into batches of 100 (Reddit's `/api/info` max batch size)
    for (var i = 0; i < unique.length; i += 100) {
      final chunk = unique.sublist(i, (i + 100).clamp(0, unique.length));
      try {
        final res = await _http
            .get(
              Uri.parse('$host$path?id=${chunk.join(',')}&raw_json=1'),
              headers: headers,
            )
            .timeout(const Duration(seconds: 12));
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final decoded = jsonDecode(res.body);
          final children = (decoded is Map<String, dynamic>)
              ? (decoded['data']?['children'] as List?)
              : null;
          if (children != null) {
            for (final c in children) {
              if (c is Map<String, dynamic> && c['kind'] == 't3') {
                final parsed = RedditPost.fromJson(c);
                if (parsed.id.isNotEmpty) {
                  out[parsed.id] = parsed;
                }
              }
            }
          }
        }
      } catch (_) {}
    }
    return out;
  }

  /// Merges an archived post (from Arctic Shift / PullPush) with its live
  /// OAuth `/api/info` record so hidden-profile posts get fresh signed Reddit
  /// images/galleries/videos while deleted/removed posts retain archived text.
  static RedditPost? mergeArchivedWithLiveInfo({
    required RedditPost archived,
    required RedditPost? live,
    required bool inLiveProfile,
  }) {
    if (live == null) {
      if (inLiveProfile) return null;
      return archived.copyWith(
        isRestoredFromArchive: true,
        archiveStatusLabel: archived.archiveStatusLabel ?? 'HIDDEN / REMOVED',
      );
    }

    final liveRemovalStatus = classifyPostRemovalStatus(live);
    if (liveRemovalStatus == null && inLiveProfile) {
      // Healthy, live, visible post already shown in the Posts tab.
      return null;
    }

    final statusLabel = liveRemovalStatus ?? 'HIDDEN FROM PROFILE';

    final liveHasFreshMedia =
        (live.previewImageUrl != null && live.previewImageUrl!.isNotEmpty) ||
            live.galleryItems.isNotEmpty ||
            (live.videoUrl != null && live.videoUrl!.isNotEmpty);

    final liveAuthorMissing =
        live.author == '[deleted]' || live.author == '[removed]';
    final liveSelftextMissing = live.selftext.trim().isEmpty ||
        live.selftext.trim() == '[deleted]' ||
        live.selftext.trim() == '[removed]';

    final mergedTitle =
        (live.title.isNotEmpty && live.title != '[deleted by user]')
            ? live.title
            : archived.title;
    final mergedAuthor = !liveAuthorMissing ? live.author : archived.author;
    final mergedSelftext =
        !liveSelftextMissing ? live.selftext : archived.selftext;

    // When Reddit OAuth `/api/info` returned fresh live media (such as a post
    // hidden via "Curate your profile" or mod-removed with live CDN media),
    // use those fresh signed URLs directly; otherwise keep archived media so
    // Athena's unsigned i.redd.it + Wayback fallback handles it.
    return archived.copyWith(
      title: mergedTitle,
      author: mergedAuthor,
      selftext: mergedSelftext,
      url: liveHasFreshMedia && live.url.startsWith('http') ? live.url : archived.url,
      domain: live.domain.isNotEmpty ? live.domain : archived.domain,
      score: live.score != 0 ? live.score : archived.score,
      upvoteRatio: live.upvoteRatio,
      numComments:
          live.numComments > 0 ? live.numComments : archived.numComments,
      isVideo: liveHasFreshMedia ? live.isVideo : archived.isVideo,
      isGallery: liveHasFreshMedia ? live.isGallery : archived.isGallery,
      thumbnail:
          (live.thumbnail != null && live.thumbnail!.startsWith('http'))
              ? live.thumbnail
              : archived.thumbnail,
      previewImageUrl:
          liveHasFreshMedia ? live.previewImageUrl : archived.previewImageUrl,
      previewWidth:
          liveHasFreshMedia ? live.previewWidth : archived.previewWidth,
      previewHeight:
          liveHasFreshMedia ? live.previewHeight : archived.previewHeight,
      videoUrl: liveHasFreshMedia ? live.videoUrl : archived.videoUrl,
      dashUrl: liveHasFreshMedia ? live.dashUrl : archived.dashUrl,
      galleryItems: liveHasFreshMedia && live.galleryItems.isNotEmpty
          ? live.galleryItems
          : archived.galleryItems,
      removedByCategory: live.removedByCategory ?? archived.removedByCategory,
      isRobotIndexable: live.isRobotIndexable,
      isRestoredFromArchive: !liveHasFreshMedia,
      archiveStatusLabel: statusLabel,
    );
  }

  /// Native Reveddit-style removal scanner — runs directly inside Athena using
  /// your authenticated single-user Spoof Client session (`oauth.reddit.com/api/info`)
  /// combined with Arctic Shift + PullPush discovery AND live OAuth hydration
  /// of every discovered archived ID (zero external browser plugin needed!).
  Future<({
    List<RedditPost> posts,
    List<RedditComment> comments,
    int modRemovedCount,
    int redditRemovedCount,
    int hiddenOrDeletedCount,
    String source,
  })> scanUserRemovalsNative({
    required String username,
    required List<RedditPost> livePosts,
    required List<RedditComment> liveComments,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
    void Function(double progress, String stage)? onProgress,
  }) async {
    final livePostMap = {for (final p in livePosts) p.id: p};
    final liveCommentIds = liveComments.map((c) => c.id).toSet();

    // 1. Discover archived posts/comments across BOTH Arctic Shift & PullPush
    onProgress?.call(0.20, 'Querying Arctic Shift & PullPush archives...');
    final archiveRes = await fetchUserHiddenAndRemoved(
      username: username,
      livePostIds: livePostMap.keys.toSet(),
      liveCommentIds: liveCommentIds,
    );

    // 2. Batch-hydrate ALL live profile IDs AND all archived IDs in one pass
    //    through your authenticated single-user Spoof Client `/api/info`!
    onProgress?.call(
      0.55,
      'Checking ${archiveRes.posts.length} archived posts & ${archiveRes.comments.length} comments...',
    );
    final allFullnames = <String>[
      ...livePosts.take(100).map((p) => p.fullname),
      ...archiveRes.posts.take(200).map((p) => p.fullname),
    ];
    final hydratedLiveById = await fetchPostsByFullnames(
      fullnames: allFullnames,
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );

    onProgress?.call(0.85, 'Extracting & merging results...');

    final flaggedById = <String, RedditPost>{};
    var modCount = 0;
    var redditCount = 0;
    var hiddenCount = 0;

    void tally(String label) {
      if (label.contains('MOD')) {
        modCount++;
      } else if (label.contains('REDDIT')) {
        redditCount++;
      } else {
        hiddenCount++;
      }
    }

    // 3. Check live profile posts for quiet AutoMod / Moderator / Reddit removals
    for (final p in livePosts) {
      final latest = hydratedLiveById[p.id] ?? p;
      final status = classifyPostRemovalStatus(latest);
      if (status != null) {
        flaggedById[latest.id] = latest.copyWith(
          isRestoredFromArchive: false,
          archiveStatusLabel: status,
        );
        tally(status);
      }
    }

    // 4. Hydrate every archived post with live OAuth `/api/info` media & status
    for (final archived in archiveRes.posts) {
      if (flaggedById.containsKey(archived.id)) continue;
      final inLive = livePostMap.containsKey(archived.id);
      final liveInfo = hydratedLiveById[archived.id];
      final merged = mergeArchivedWithLiveInfo(
        archived: archived,
        live: liveInfo,
        inLiveProfile: inLive,
      );
      if (merged != null) {
        flaggedById[merged.id] = merged;
        tally(merged.archiveStatusLabel ?? 'HIDDEN / REMOVED');
      }
    }

    final mergedPosts = flaggedById.values.toList()
      ..sort((a, b) => b.createdUtc.compareTo(a.createdUtc));

    final sourceLabel = hydratedLiveById.isNotEmpty && session != null
        ? '${archiveRes.source} + OAuth'
        : archiveRes.source;

    return (
      posts: mergedPosts,
      comments: archiveRes.comments,
      modRemovedCount: modCount,
      redditRemovedCount: redditCount,
      hiddenOrDeletedCount: hiddenCount,
      source: sourceLabel,
    );
  }

  /// Pure Reveddit-compatible post removal classifier (unit-tested!).
  static String? classifyPostRemovalStatus(RedditPost post) {
    final cat = (post.removedByCategory ?? '').toLowerCase();
    if (cat == 'moderator' || cat == 'automod_filtered') {
      return 'MOD REMOVED';
    }
    if (cat == 'reddit' || cat == 'anti_evil_ops' || cat == 'copyright_takedown') {
      return 'REDDIT REMOVED';
    }
    if (cat == 'deleted' || post.selftext.trim() == '[deleted]') {
      return 'DELETED';
    }
    if (post.selftext.trim() == '[removed]') {
      return 'MOD REMOVED';
    }
    if (!post.isRobotIndexable) {
      return 'QUIETLY REMOVED (MOD)';
    }
    return null;
  }

  Future<List<RedditMultireddit>> fetchMultireddits({
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) return const [];
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    try {
      final res = await _http
          .get(
            Uri.parse('https://oauth.reddit.com/api/multi/mine?raw_json=1'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(RedditMultireddit.fromRedditJson)
          .where((m) => m.name.isNotEmpty)
          .toList()
        ..sort((a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    } catch (_) {
      return const [];
    }
  }

  /// Diffs Arctic Shift / PullPush archive results against live Reddit posts
  /// so hidden-profile posts, mod-removed posts, and deleted posts are surfaced
  /// with accurate status badges (mirroring Boost / Apollo-Reborn).
  Future<({List<RedditPost> posts, List<RedditComment> comments, String source})>
      fetchUserHiddenAndRemoved({
    required String username,
    required Set<String> livePostIds,
    required Set<String> liveCommentIds,
  }) async {
    final results = await Future.wait([
      arcticShift.fetchAuthorPosts(username),
      arcticShift.fetchAuthorComments(username),
    ]);
    final postRes = results[0] as ({List<RedditPost> posts, String source});
    final commentRes =
        results[1] as ({List<RedditComment> comments, String source});

    final classifiedPosts = postRes.posts.map((p) {
      final inLive = livePostIds.contains(p.id);
      if (!inLive && (p.archiveStatusLabel == 'ARCHIVED' || p.archiveStatusLabel == null)) {
        return p.copyWith(archiveStatusLabel: 'HIDDEN / REMOVED');
      }
      return p;
    }).toList();

    // Put items missing from the live profile (hidden/removed/deleted) first!
    classifiedPosts.sort((a, b) {
      final aMissing = !livePostIds.contains(a.id) ? 0 : 1;
      final bMissing = !livePostIds.contains(b.id) ? 0 : 1;
      if (aMissing != bMissing) return aMissing.compareTo(bMissing);
      return b.createdUtc.compareTo(a.createdUtc);
    });

    final classifiedComments = List<RedditComment>.from(commentRes.comments)
      ..sort((a, b) {
        final aMissing = !liveCommentIds.contains(a.id) ? 0 : 1;
        final bMissing = !liveCommentIds.contains(b.id) ? 0 : 1;
        if (aMissing != bMissing) return aMissing.compareTo(bMissing);
        return b.createdUtc.compareTo(a.createdUtc);
      });

    return (
      posts: classifiedPosts,
      comments: classifiedComments,
      source: postRes.source,
    );
  }

  Future<List<RedditSubreddit>> fetchSubscriptions({
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) return const [];
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _getWithRetry(
      Uri.parse(
        'https://oauth.reddit.com/subreddits/mine/subscriber?limit=100&raw_json=1',
      ),
      headers: headers,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final data =
        await _decodeJsonOffMainIfLarge(res.body) as Map<String, dynamic>;
    final children = (data['data']?['children'] as List?) ?? const [];
    return children
        .whereType<Map<String, dynamic>>()
        .map(RedditSubreddit.fromJson)
        .where((s) => s.name.isNotEmpty)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Active/popular subreddits for Morphe's `Boost search default discovery` &
  /// `Restore Boost sidebar Trending today` (with hot posts fallback).
  Future<List<RedditSubreddit>> fetchPopularSubreddits({
    int limit = 20,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path =
        isAuthenticated ? '/subreddits/popular' : '/subreddits/popular.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _http
        .get(
          Uri.parse('$host$path?limit=$limit&raw_json=1'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final children = (data['data']?['children'] as List?) ?? const [];
    return children
        .whereType<Map<String, dynamic>>()
        .map(RedditSubreddit.fromJson)
        .where((s) => s.name.isNotEmpty && !s.over18)
        .toList();
  }

  Future<({List<RedditSubreddit> subreddits, String? after})>
      searchSubredditsPage({
    required String query,
    int limit = 30,
    String? after,
    bool includeOver18 = false,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path =
        isAuthenticated ? '/subreddits/search' : '/subreddits/search.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final params = <String, String>{
      'q': query,
      'limit': '${limit.clamp(1, 100)}',
      'include_over_18': includeOver18 ? 'true' : 'false',
      'raw_json': '1',
      if (after != null && after.isNotEmpty) 'after': after,
    };
    final uri = Uri.parse('$host$path').replace(queryParameters: params);
    final res = await _getWithRetry(uri, headers: headers);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (subreddits: const <RedditSubreddit>[], after: null);
    }
    final data =
        await _decodeJsonOffMainIfLarge(res.body) as Map<String, dynamic>;
    final listing = data['data'] as Map<String, dynamic>?;
    final children = (listing?['children'] as List?) ?? const [];
    final nextAfter = listing?['after'] as String?;
    final list = children
        .whereType<Map<String, dynamic>>()
        .map(RedditSubreddit.fromJson)
        .where((s) => s.name.isNotEmpty)
        .toList();
    return (
      subreddits: list,
      after: (nextAfter != null && nextAfter.isNotEmpty) ? nextAfter : null,
    );
  }

  Future<List<RedditSubreddit>> searchSubreddits({
    required String query,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final page = await searchSubredditsPage(
      query: query,
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    return page.subreddits;
  }

  /// Fast Google-style type-ahead subreddit autocomplete powered by Reddit's
  /// `/api/subreddit_autocomplete_v2` endpoint.
  Future<List<RedditSubreddit>> autocompleteSubreddits({
    required String query,
    int limit = 10,
    bool includeOver18 = false,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final clean = query.trim().replaceFirst(RegExp(r'^/?r/', caseSensitive: false), '');
    if (clean.isEmpty) return const [];
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final uri = Uri.parse('$host/api/subreddit_autocomplete_v2').replace(
      queryParameters: {
        'query': clean,
        'limit': '${limit.clamp(1, 15)}',
        'include_over_18': includeOver18 ? 'true' : 'false',
        'include_profiles': 'false',
        'typeahead_active': 'true',
        'raw_json': '1',
      },
    );
    final res = await _http
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return const [];
    final children = (decoded['data']?['children'] as List?) ?? const [];
    return children
        .whereType<Map<String, dynamic>>()
        .where((c) => c['kind'] == null || c['kind'] == 't5')
        .map(RedditSubreddit.fromJson)
        .where((s) => s.name.isNotEmpty)
        .toList();
  }

  Future<({List<RedditPost> posts, String? after})> searchPostsPage({
    required String query,
    String? subreddit,
    String sort = 'relevance',
    String timeFilter = 'all',
    int limit = 30,
    String? after,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final prefix = (subreddit != null && subreddit.isNotEmpty)
        ? '/r/$subreddit'
        : '';
    final path = isAuthenticated ? '$prefix/search' : '$prefix/search.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final params = <String, String>{
      'q': query,
      'sort': sort,
      'limit': '${limit.clamp(1, 100)}',
      'restrict_sr': (subreddit != null && subreddit.isNotEmpty) ? '1' : '0',
      'raw_json': '1',
      if (after != null && after.isNotEmpty) 'after': after,
    };
    if (sort == 'relevance' || sort == 'top' || sort == 'comments') {
      params['t'] = timeFilter;
    }
    final uri = Uri.parse('$host$path').replace(queryParameters: params);
    final res = await _getWithRetry(uri, headers: headers);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (posts: const <RedditPost>[], after: null);
    }
    final data =
        await _decodeJsonOffMainIfLarge(res.body) as Map<String, dynamic>;
    final listing = data['data'] as Map<String, dynamic>?;
    final children = (listing?['children'] as List?) ?? const [];
    final nextAfter = listing?['after'] as String?;
    final list = children
        .whereType<Map<String, dynamic>>()
        .where((c) => c['kind'] == 't3')
        .map(RedditPost.fromJson)
        .toList();
    return (
      posts: list,
      after: (nextAfter != null && nextAfter.isNotEmpty) ? nextAfter : null,
    );
  }

  Future<List<RedditPost>> searchPosts({
    required String query,
    String? subreddit,
    String sort = 'relevance',
    String timeFilter = 'all',
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final page = await searchPostsPage(
      query: query,
      subreddit: subreddit,
      sort: sort,
      timeFilter: timeFilter,
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    return page.posts;
  }

  Future<List<RedditMessage>> fetchInbox({
    required String filter, // inbox, unread, comments, mentions, messages
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) return const [];
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _getWithRetry(
      Uri.parse('https://oauth.reddit.com/message/$filter?limit=40&raw_json=1'),
      headers: headers,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    final data =
        await _decodeJsonOffMainIfLarge(res.body) as Map<String, dynamic>;
    final children = (data['data']?['children'] as List?) ?? const [];
    return children
        .whereType<Map<String, dynamic>>()
        .map(RedditMessage.fromJson)
        .toList();
  }

  Future<void> markAllInboxRead({
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    if (session == null) return;
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    await _postWithTimeout(
      Uri.parse('https://oauth.reddit.com/api/read_all_messages'),
      headers: headers,
      timeout: const Duration(seconds: 12),
    );
  }

  Future<Map<String, dynamic>?> fetchUserAbout({
    required String username,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path = isAuthenticated
        ? '/user/$username/about'
        : '/user/$username/about.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final res = await _http
        .get(Uri.parse('$host$path?raw_json=1'), headers: headers)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is Map<String, dynamic> && decoded['data'] is Map<String, dynamic>) {
      return decoded['data'] as Map<String, dynamic>;
    }
    return null;
  }

  Future<({List<RedditPost> posts, String? after})> fetchUserPostsPage({
    required String username,
    required String section, // submitted, saved, upvoted, downvoted, hidden
    String sort = 'new',
    String timeFilter = 'all',
    int limit = 50,
    String? after,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path = isAuthenticated
        ? '/user/$username/$section'
        : '/user/$username/$section.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final params = <String, String>{
      'limit': '${limit.clamp(1, 100)}',
      'raw_json': '1',
      'sort': sort,
      if (sort == 'top' || sort == 'controversial') 't': timeFilter,
      if (after != null && after.isNotEmpty) 'after': after,
    };
    final res = await _getWithRetry(
      Uri.parse('$host$path').replace(queryParameters: params),
      headers: headers,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (posts: const <RedditPost>[], after: null);
    }
    final data =
        await _decodeJsonOffMainIfLarge(res.body) as Map<String, dynamic>;
    final listing = data['data'] as Map<String, dynamic>?;
    final children = (listing?['children'] as List?) ?? const [];
    final nextAfter = listing?['after'] as String?;
    final posts = children
        .whereType<Map<String, dynamic>>()
        .where((c) => c['kind'] == 't3')
        .map(RedditPost.fromJson)
        .toList();
    return (
      posts: posts,
      after: (nextAfter != null && nextAfter.isNotEmpty) ? nextAfter : null,
    );
  }

  Future<List<RedditPost>> fetchUserPosts({
    required String username,
    required String section, // submitted, saved, upvoted
    String sort = 'new',
    String timeFilter = 'all',
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final page = await fetchUserPostsPage(
      username: username,
      section: section,
      sort: sort,
      timeFilter: timeFilter,
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    return page.posts;
  }

  Future<({List<RedditComment> comments, String? after})>
      fetchUserCommentsPage({
    required String username,
    String sort = 'new',
    String timeFilter = 'all',
    int limit = 50,
    String? after,
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final isAuthenticated = session != null && session.accessToken.isNotEmpty;
    final host =
        isAuthenticated ? 'https://oauth.reddit.com' : 'https://www.reddit.com';
    final path = isAuthenticated
        ? '/user/$username/comments'
        : '/user/$username/comments.json';
    final headers = await _buildHeaders(
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    final params = <String, String>{
      'limit': '${limit.clamp(1, 100)}',
      'raw_json': '1',
      'sort': sort,
      if (sort == 'top' || sort == 'controversial') 't': timeFilter,
      if (after != null && after.isNotEmpty) 'after': after,
    };
    final res = await _getWithRetry(
      Uri.parse('$host$path').replace(queryParameters: params),
      headers: headers,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (comments: const <RedditComment>[], after: null);
    }
    final decoded = await _decodeJsonOffMainIfLarge(res.body);
    String? nextAfter;
    if (decoded is Map<String, dynamic>) {
      final rawAfter = decoded['data']?['after'] as String?;
      if (rawAfter != null && rawAfter.isNotEmpty) {
        nextAfter = rawAfter;
      }
    }
    return (
      comments: RedditComment.parseTree(decoded),
      after: nextAfter,
    );
  }

  Future<List<RedditComment>> fetchUserComments({
    required String username,
    String sort = 'new',
    String timeFilter = 'all',
    required SpoofClientConfig config,
    required RedditSession? session,
    required Future<RedditSession?> Function() onRefreshSession,
  }) async {
    final page = await fetchUserCommentsPage(
      username: username,
      sort: sort,
      timeFilter: timeFilter,
      config: config,
      session: session,
      onRefreshSession: onRefreshSession,
    );
    return page.comments;
  }
}
