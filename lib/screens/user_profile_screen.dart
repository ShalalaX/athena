import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../services/custom_json_endpoint_service.dart';
import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../services/media_dedupe_service.dart';
import '../services/morphe_patch_services.dart';
import '../services/profile_links_extractor.dart';
import '../utils/link_router.dart';
import '../widgets/archive_link_sheet.dart';
import '../widgets/athena_resilient_image.dart';
import '../widgets/athena_shimmer.dart';
import '../widgets/comment_tile.dart';
import '../widgets/post_card.dart';
import '../widgets/sort_sheet.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';
import 'post_detail_screen.dart';

/// View ANY Redditor's profile (`u/<username>`), with:
/// - Live **Posts** & **Comments**
/// - Built-in **Removed & Hidden** native scanner (Reveddit-style `/api/info` +
///   `is_robot_indexable` + `removed_by_category` + Arctic Shift & PullPush —
///   works natively with ZERO browser plugin!)
/// - Built-in **Wayback** profile snapshot searcher & native post extractor
class UserProfileScreen extends StatefulWidget {
  static const int kTabPosts = 0;
  static const int kTabMedia = 1;
  static const int kTabComments = 2;
  static const int kTabLinks = 3;
  static const int kTabRemoved = 4;
  static const int kTabWayback = 5;

  final AppState appState;
  final String username;
  final int initialTabIndex;

  const UserProfileScreen({
    super.key,
    required this.appState,
    required this.username,
    this.initialTabIndex = 0,
  });

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  Map<String, dynamic>? _about;
  List<RedditPost> _posts = [];
  List<RedditComment> _comments = [];
  bool _loading = true;
  String _profileSort = 'new';
  String _profileTimeFilter = 'all';
  int _mediaGridFilter = 0; // 0 = All, 1 = Photos, 2 = Videos
  bool _hideDuplicateMedia = false;

  // Pagination cursors for Posts / Media / Comments
  String? _postsAfter;
  bool _postsLoadingMore = false;
  bool _postsReachedEnd = false;
  String? _commentsAfter;
  bool _commentsLoadingMore = false;
  bool _commentsReachedEnd = false;

  // Perceptual dHash visual duplicate cache (populated lazily when Hide Dupes is active)
  final Map<String, int> _mediaVisualHashes = {};
  final Set<String> _hashingPostIds = {};
  bool _visualHashScanning = false;
  int _visualHashEpoch = 0;

  // Native Reveddit-style Removal & Hidden Scanner state
  List<RedditPost> _flaggedPosts = [];
  List<RedditComment> _archivedComments = [];
  int _modRemovedCount = 0;
  int _redditRemovedCount = 0;
  int _hiddenOrDeletedCount = 0;
  String _archiveSource = 'Arctic Shift';
  bool _loadingRemovals = false;
  bool _loadedRemovalsOnce = false;
  int _removalSubMode = 0; // 0 = Posts, 1 = Comments
  double _archiveScanProgress = 0.0;
  String _archiveScanStage = '';
  bool _archiveLinksScanCompleted = false;
  String? _archiveScanError;
  int _archiveNewLinksFound = 0;
  int _archiveNewHandlesFound = 0;

  // Native Wayback Machine Profile Search state
  List<WaybackProfileSnapshot> _waybackSnapshots = [];
  bool _loadingWayback = false;
  bool _loadedWaybackOnce = false;
  String? _extractingSnapshotKey;
  WaybackProfileSnapshot? _activeExtractedSnapshot;
  List<WaybackExtractedEntry> _waybackExtractedEntries = [];

  bool _loadingCustomJson = false;
  bool _loadedCustomJsonOnce = false;
  String? _customJsonError;
  String? _customJsonDisplayName;
  List<String> _customJsonMediaUrls = [];
  late final TextEditingController _customLookupCtrl;

  @override
  void initState() {
    super.initState();
    _customLookupCtrl = TextEditingController(text: widget.username);
    _tabController = TabController(
      length: 6,
      initialIndex: widget.initialTabIndex.clamp(0, 5),
      vsync: this,
    );
    _tabController.addListener(() {
      if (_tabController.index == UserProfileScreen.kTabMedia &&
          !_loading &&
          !_postsReachedEnd &&
          _posts.where((p) => p.hasMedia).length < 15) {
        _loadMorePosts(forMediaGrid: true);
      } else if (_tabController.index == UserProfileScreen.kTabRemoved &&
          !_loadedRemovalsOnce &&
          !_loadingRemovals) {
        _runNativeRemovalScan();
      } else if (_tabController.index == UserProfileScreen.kTabWayback &&
          !_loadedWaybackOnce &&
          !_loadingWayback) {
        _searchWaybackProfile();
      } else if (_tabController.index == UserProfileScreen.kTabLinks &&
          widget.appState.customApiConfigured &&
          !_loadedCustomJsonOnce &&
          !_loadingCustomJson) {
        _loadCustomJson();
      }
    });
    _load().then((_) {
      if (!mounted) return;
      if (_tabController.index == UserProfileScreen.kTabRemoved &&
          !_loadedRemovalsOnce) {
        _runNativeRemovalScan();
      } else if (_tabController.index == UserProfileScreen.kTabWayback &&
          !_loadedWaybackOnce) {
        _searchWaybackProfile();
      } else if (_tabController.index == UserProfileScreen.kTabLinks &&
          widget.appState.customApiConfigured &&
          !_loadedCustomJsonOnce) {
        _loadCustomJson();
      }
    });
  }

  @override
  void dispose() {
    _visualHashEpoch++;
    _tabController.dispose();
    _customLookupCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _visualHashEpoch++;
    setState(() {
      _loading = true;
      _postsAfter = null;
      _postsLoadingMore = false;
      _postsReachedEnd = false;
      _commentsAfter = null;
      _commentsLoadingMore = false;
      _commentsReachedEnd = false;
      _mediaVisualHashes.clear();
      _hashingPostIds.clear();
      _visualHashScanning = false;
    });
    try {
      final aboutFuture = widget.appState.api.fetchUserAbout(
        username: widget.username,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      final postsFuture = widget.appState.api.fetchUserPostsPage(
        username: widget.username,
        section: 'submitted',
        sort: _profileSort,
        timeFilter: _profileTimeFilter,
        limit: 50,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      final commentsFuture = widget.appState.api.fetchUserCommentsPage(
        username: widget.username,
        sort: _profileSort,
        timeFilter: _profileTimeFilter,
        limit: 50,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      final about = await aboutFuture;
      final postsPage = await postsFuture;
      final commentsPage = await commentsFuture;
      if (!mounted) return;
      setState(() {
        _about = about;
        _posts = postsPage.posts;
        _postsAfter = postsPage.after;
        _postsReachedEnd = postsPage.after == null;
        _comments = commentsPage.comments;
        _commentsAfter = commentsPage.after;
        _commentsReachedEnd = commentsPage.after == null;
        _loading = false;
      });
      if (_hideDuplicateMedia) {
        unawaited(_scheduleVisualDuplicateScan());
      }
      if (_tabController.index == UserProfileScreen.kTabMedia &&
          !_postsReachedEnd &&
          _posts.where((p) => p.hasMedia).length < 15) {
        unawaited(_loadMorePosts(forMediaGrid: true));
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMorePosts({bool forMediaGrid = false}) async {
    if (_postsLoadingMore || _postsReachedEnd || _postsAfter == null) return;
    setState(() => _postsLoadingMore = true);
    try {
      final maxPages = forMediaGrid ? 3 : 1;
      var pagesFetched = 0;
      var addedMedia = 0;
      var cursor = _postsAfter;
      final existingIds = _posts.map((p) => p.id).toSet();
      final appended = <RedditPost>[];

      while (pagesFetched < maxPages && cursor != null && cursor.isNotEmpty) {
        final page = await widget.appState.api.fetchUserPostsPage(
          username: widget.username,
          section: 'submitted',
          sort: _profileSort,
          timeFilter: _profileTimeFilter,
          limit: 50,
          after: cursor,
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        pagesFetched++;
        for (final p in page.posts) {
          if (existingIds.add(p.id)) {
            appended.add(p);
            if (p.hasMedia) addedMedia++;
          }
        }
        cursor = page.after;
        if (page.posts.isEmpty || cursor == null || cursor.isEmpty) {
          cursor = null;
          break;
        }
        if (!forMediaGrid || addedMedia >= 6) {
          break;
        }
      }

      if (!mounted) return;
      setState(() {
        if (appended.isNotEmpty) {
          _posts = [..._posts, ...appended];
        }
        _postsAfter = cursor;
        _postsReachedEnd = cursor == null;
        _postsLoadingMore = false;
      });
      if (_hideDuplicateMedia && addedMedia > 0) {
        unawaited(_scheduleVisualDuplicateScan());
      }
    } catch (_) {
      if (mounted) setState(() => _postsLoadingMore = false);
    }
  }

  Future<void> _loadMoreComments() async {
    if (_commentsLoadingMore || _commentsReachedEnd || _commentsAfter == null) {
      return;
    }
    setState(() => _commentsLoadingMore = true);
    try {
      final page = await widget.appState.api.fetchUserCommentsPage(
        username: widget.username,
        sort: _profileSort,
        timeFilter: _profileTimeFilter,
        limit: 50,
        after: _commentsAfter,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      if (!mounted) return;
      final existingIds = _comments.map((c) => c.id).toSet();
      final appended =
          page.comments.where((c) => existingIds.add(c.id)).toList();
      setState(() {
        if (appended.isNotEmpty) {
          _comments = [..._comments, ...appended];
        }
        _commentsAfter = page.after;
        _commentsReachedEnd = page.after == null || page.comments.isEmpty;
        _commentsLoadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _commentsLoadingMore = false);
    }
  }

  /// Lazily computes 64-bit perceptual dHashes on grid thumbnails (checking
  /// local disk cache first) so visually identical re-uploads under different
  /// `i.redd.it` URLs and titles are collapsed when "Hide Dupes" is enabled.
  Future<void> _scheduleVisualDuplicateScan() async {
    if (!_hideDuplicateMedia || !mounted) return;
    final epoch = _visualHashEpoch;

    final queue = <RedditPost>[];
    final seenIds = <String>{};
    for (final p in [..._posts, ..._flaggedPosts]) {
      if (!p.hasMedia || !seenIds.add(p.id)) continue;
      if (_mediaVisualHashes.containsKey(p.id) ||
          _hashingPostIds.contains(p.id)) {
        continue;
      }
      final url = MediaDedupeService.cachedHashUrlKey(p);
      if (url == null) continue;
      // Fast-path: instant memory cache hit from previous scroll/session
      final memHash = MediaDedupeService.getCachedHash(url);
      if (memHash != null) {
        _mediaVisualHashes[p.id] = memHash;
        continue;
      }
      queue.add(p);
      _hashingPostIds.add(p.id);
    }

    if (queue.isEmpty) {
      if (mounted && _visualHashScanning) {
        setState(() => _visualHashScanning = false);
      }
      return;
    }

    if (mounted) setState(() => _visualHashScanning = true);

    var cursor = 0;
    var newlyHashed = 0;

    Future<void> worker() async {
      while (mounted && _hideDuplicateMedia && epoch == _visualHashEpoch) {
        final idx = cursor++;
        if (idx >= queue.length) break;
        final post = queue[idx];
        final url = MediaDedupeService.cachedHashUrlKey(post);
        if (url != null) {
          final hash = await MediaDedupeService.computeDHashForUrl(
            url,
            client: widget.appState.httpClient,
          );
          if (!mounted || epoch != _visualHashEpoch) return;
          if (hash != null) {
            _mediaVisualHashes[post.id] = hash;
            newlyHashed++;
            if (newlyHashed % 6 == 0 && mounted && _hideDuplicateMedia) {
              setState(() {});
            }
          }
        }
        _hashingPostIds.remove(post.id);
      }
    }

    await Future.wait(List.generate(4, (_) => worker()));
    if (!mounted || epoch != _visualHashEpoch) return;
    setState(() => _visualHashScanning = false);
  }

  /// Runs Athena's native Reveddit-style removal check + Arctic Shift / PullPush
  /// diffing without needing any external browser plugin, reporting live
  /// progress and newly discovered links/handles for the Links tab.
  Future<void> _runNativeRemovalScan() async {
    if (_loadingRemovals) return;
    final baselineLinks = ProfileLinksExtractor.extract(
      username: widget.username,
      about: _about,
      posts: _posts,
      comments: _comments,
    );
    final baselineUrls = baselineLinks.links.map((l) => l.url).toSet();
    final baselineHandles =
        baselineLinks.detectedHandles.map((h) => h.toLowerCase()).toSet();

    setState(() {
      _loadingRemovals = true;
      _loadedRemovalsOnce = true;
      _archiveLinksScanCompleted = false;
      _archiveScanError = null;
      _archiveScanProgress = 0.10;
      _archiveScanStage = 'Starting archive scan for u/${widget.username}...';
    });
    try {
      final res = await widget.appState.api.scanUserRemovalsNative(
        username: widget.username,
        livePosts: _posts,
        liveComments: _comments,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
        onProgress: (progress, stage) {
          if (!mounted) return;
          setState(() {
            _archiveScanProgress = progress;
            _archiveScanStage = stage;
          });
        },
      );
      if (!mounted) return;
      final afterLinks = ProfileLinksExtractor.extract(
        username: widget.username,
        about: _about,
        posts: [..._posts, ...res.posts],
        comments: [..._comments, ...res.comments],
      );
      final newLinksCount = afterLinks.links
          .where((l) => !baselineUrls.contains(l.url))
          .length;
      final newHandlesCount = afterLinks.detectedHandles
          .where((h) => !baselineHandles.contains(h.toLowerCase()))
          .length;

      setState(() {
        _flaggedPosts = res.posts;
        _archivedComments = res.comments;
        _modRemovedCount = res.modRemovedCount;
        _redditRemovedCount = res.redditRemovedCount;
        _hiddenOrDeletedCount = res.hiddenOrDeletedCount;
        _archiveSource = res.source;
        _archiveScanProgress = 1.0;
        _archiveScanStage = 'Scan complete';
        _archiveLinksScanCompleted = true;
        _archiveNewLinksFound = newLinksCount;
        _archiveNewHandlesFound = newHandlesCount;
        _loadingRemovals = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingRemovals = false;
          _archiveScanProgress = 0.0;
          _archiveScanStage = 'Scan failed';
          _archiveScanError = '$e';
        });
      }
    }
  }

  /// Queries Wayback Machine CDX specifically for `u/<username>`'s profile.
  Future<void> _searchWaybackProfile() async {
    setState(() {
      _loadingWayback = true;
      _loadedWaybackOnce = true;
    });
    try {
      final snapshots = await widget.appState.wayback
          .searchUserProfileSnapshots(widget.username, limit: 50);
      if (!mounted) return;
      setState(() {
        _waybackSnapshots = snapshots;
        _loadingWayback = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingWayback = false);
    }
  }

Future<void> _loadCustomJson({String? overrideId}) async {
  final state = widget.appState;
  if (!state.customApiConfigured) return;
  final lookupId = (overrideId ?? _customLookupCtrl.text).trim();
  if (lookupId.isEmpty) return;

  setState(() {
    _loadingCustomJson = true;
    _loadedCustomJsonOnce = true;
    _customJsonError = null;
  });
  try {
    final headers = CustomJsonEndpointService.parseHeadersJson(
      state.customApiHeadersJson,
    );
    final base = state.customApiBaseUrl.replaceFirst(RegExp(r'/$'), '');
    final profileTpl = state.customApiProfileTemplate.trim();
    final postsTpl = state.customApiPostsTemplate.trim();

    if (profileTpl.isEmpty && postsTpl.isEmpty) {
      throw const FormatException(
        'Set at least a Profile Path Template or Posts Path Template in Settings.',
      );
    }

    String? resolvedName;
    if (profileTpl.isNotEmpty) {
      final profilePath = CustomJsonEndpointService.interpolate(
        profileTpl,
        id: lookupId,
        username: lookupId,
      );
      final leftover = CustomJsonEndpointService.unresolvedTokens(profilePath);
      if (leftover.isNotEmpty) {
        throw FormatException(
          'Profile template still has unresolved placeholder(s): '
          '${leftover.map((t) => '{$t}').join(', ')}. '
          'Replace them with concrete values in Settings.',
        );
      }
      final profileUrl = CustomJsonEndpointService.joinUrl(base, profilePath);
      final profileJson = await CustomJsonEndpointService.fetchJson(
        url: profileUrl,
        headers: headers,
      );
      final name = CustomJsonEndpointService.evaluateJsonPath(
        profileJson,
        state.customApiNamePath,
      );
      if (name != null && name.toString().trim().isNotEmpty) {
        resolvedName = name.toString().trim();
      }
    }

    final mediaUrls = <String>[];
    if (postsTpl.isNotEmpty) {
      final postsPath = CustomJsonEndpointService.interpolate(
        postsTpl,
        id: lookupId,
        username: lookupId,
        offset: 0,
      );
      final leftover = CustomJsonEndpointService.unresolvedTokens(postsPath);
      if (leftover.isNotEmpty) {
        throw FormatException(
          'Posts template still has unresolved placeholder(s): '
          '${leftover.map((t) => '{$t}').join(', ')}. '
          'Replace them with concrete values in Settings.',
        );
      }
      final postsUrl = CustomJsonEndpointService.joinUrl(base, postsPath);
      final postsJson = await CustomJsonEndpointService.fetchJson(
        url: postsUrl,
        headers: headers,
      );
      var posts = CustomJsonEndpointService.evaluateJsonPath(
        postsJson,
        state.customApiPostsArrayPath,
      );
      // Automatically handle root-level JSON array responses even when default
      // `$.posts` JSONPath is left unchanged
      if ((posts == null || (posts is List && posts.isEmpty)) &&
          postsJson is List) {
        posts = postsJson;
      }
      if (posts is List) {
        for (final post in posts) {
          var media = CustomJsonEndpointService.evaluateJsonPath(
            post,
            state.customApiMediaArrayPath,
          );
          media ??= post;
          for (final u in CustomJsonEndpointService.extractUrls(
            media,
            baseUrl: base,
          )) {
            if (!mediaUrls.contains(u)) mediaUrls.add(u);
          }
        }
      } else if (posts != null) {
        mediaUrls.addAll(
          CustomJsonEndpointService.extractUrls(posts, baseUrl: base),
        );
      }
    }

    if (!mounted) return;
    setState(() {
      _customJsonDisplayName = resolvedName ?? lookupId;
      _customJsonMediaUrls = mediaUrls;
      _loadingCustomJson = false;
    });
  } catch (e) {
    if (!mounted) return;
    setState(() {
      _customJsonError = e.toString();
      _loadingCustomJson = false;
    });
  }
}

Widget _buildCustomJsonSection(dynamic palette) {
  return Card(
    margin: const EdgeInsets.only(bottom: 14),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.api_rounded, size: 18, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _customJsonDisplayName != null &&
                          !_loadingCustomJson &&
                          _customJsonError == null
                      ? 'Custom JSON • $_customJsonDisplayName (${_customJsonMediaUrls.length})'
                      : 'Custom JSON Endpoint',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customLookupCtrl,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (v) => _loadCustomJson(overrideId: v),
                  decoration: const InputDecoration(
                    labelText: 'Lookup ID / Username',
                    isDense: true,
                    prefixIcon: Icon(Icons.search_rounded, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: _loadingCustomJson ? null : () => _loadCustomJson(),
                icon: _loadingCustomJson
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 17),
                label: Text(_loadingCustomJson ? '...' : 'Fetch'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_loadingCustomJson) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                minHeight: 5,
                backgroundColor: palette.elevated,
                color: palette.accent,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Fetching custom JSON endpoint...',
              style: TextStyle(color: palette.mutedText, fontSize: 12),
            ),
          ] else if (_customJsonError != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFF5A5F).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFFFF5A5F).withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                _customJsonError!,
                style: TextStyle(color: palette.text, fontSize: 12),
              ),
            ),
          ] else if (_loadedCustomJsonOnce && _customJsonMediaUrls.isEmpty) ...[
            Text(
              'Completed — no media items returned for "${_customLookupCtrl.text.trim()}".',
              style: TextStyle(color: palette.mutedText, fontSize: 12),
            ),
          ] else if (_customJsonMediaUrls.isNotEmpty) ...[
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _customJsonMediaUrls.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
              ),
              itemBuilder: (_, i) {
                final url = _customJsonMediaUrls[i];
                return GestureDetector(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => MediaViewerScreen(
                          appState: widget.appState,
                          mediaUrl: url,
                          title: _customJsonDisplayName,
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: AthenaResilientImage(
                      appState: widget.appState,
                      candidateUrls: [url],
                      enableWaybackFallback: false,
                      memCacheWidth: 360,
                      fit: BoxFit.cover,
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    ),
  );
}

  Future<void> _extractWaybackSnapshot(WaybackProfileSnapshot snap) async {
    final key = '${snap.timestamp}|${snap.originalUrl}';
    setState(() {
      _extractingSnapshotKey = key;
      _activeExtractedSnapshot = snap;
    });
    final entries =
        await widget.appState.wayback.extractEntriesFromSnapshot(snap);
    if (!mounted) return;
    setState(() {
      _extractingSnapshotKey = null;
      _waybackExtractedEntries = entries;
    });
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not parse posts from that snapshot — tap Open to view it directly in Athena Browser.',
          ),
        ),
      );
    }
  }

  String _formatCakeDay(num? createdUtc) {
    if (createdUtc == null) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(
      (createdUtc * 1000).round(),
      isUtc: true,
    );
    final diff = DateTime.now().toUtc().difference(dt);
    final years = diff.inDays ~/ 365;
    if (years >= 1) return '${years}y';
    final months = diff.inDays ~/ 30;
    if (months >= 1) return '${months}mo';
    return '${diff.inDays}d';
  }

  String _formatKarma(int k) {
    if (k >= 1000000) return '${(k / 1000000).toStringAsFixed(1)}M';
    if (k >= 1000) return '${(k / 1000).toStringAsFixed(1)}k';
    return '$k';
  }

  Future<void> _openProfileSortPicker() async {
    final picked = await showAthenaSortSheet(
      context: context,
      palette: widget.appState.palette,
      title: 'Sort Profile Posts & Comments',
      options: kProfileSortOptions,
      currentSort: _profileSort,
      currentTimeFilter: _profileTimeFilter,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _profileSort = picked.sort;
      _profileTimeFilter = picked.timeFilter;
    });
    _load();
  }

  Future<void> _voteProfilePost(
    List<RedditPost> targetList,
    int index,
    int dir,
    void Function(List<RedditPost>) updateList,
  ) async {
    final p = targetList[index];
    final current = p.likes == true ? 1 : (p.likes == false ? -1 : 0);
    final next = current == dir ? 0 : dir;
    final updated = List<RedditPost>.from(targetList)
      ..[index] = p.copyWith(
        likes: next == 1 ? true : (next == -1 ? false : null),
        clearLikes: next == 0,
        score: p.score + (next - current),
      );
    setState(() => updateList(updated));
    try {
      await widget.appState.api.vote(
        fullname: p.fullname,
        dir: next,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _toggleSaveProfilePost(
    List<RedditPost> targetList,
    int index,
    void Function(List<RedditPost>) updateList,
  ) async {
    final p = targetList[index];
    final nextSaved = !p.saved;
    final updated = List<RedditPost>.from(targetList)
      ..[index] = p.copyWith(saved: nextSaved);
    setState(() => updateList(updated));
    try {
      await widget.appState.api.setSaved(
        fullname: p.fullname,
        save: nextSaved,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _hideProfilePost(
    RedditPost post,
    void Function() removeLocal,
  ) async {
    setState(removeLocal);
    await widget.appState.markPostHidden(post);
  }

  void _openImageViewer(String url, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          appState: widget.appState,
          mediaUrl: url,
          title: title,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final about = _about;
    final rawIconCandidate = (about?['icon_img'] as String?)?.trim().isNotEmpty == true
        ? about!['icon_img'] as String
        : (about?['snoovatar_img'] as String?);
    final rawIcon = rawIconCandidate != null
        ? RedditPost.unescapeHtml(rawIconCandidate)
        : null;
    final hasAvatarImage = rawIcon != null && rawIcon.startsWith('http');
    final linkKarma = (about?['link_karma'] as num?)?.toInt() ?? 0;
    final commentKarma = (about?['comment_karma'] as num?)?.toInt() ?? 0;
    final bio = (about?['subreddit'] is Map
        ? about!['subreddit']['public_description']
        : null) as String?;
    final ageLabel = _formatCakeDay(about?['created_utc'] as num?);
    final profileUrl = 'https://www.reddit.com/user/${widget.username}';

    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (context, innerBoxIsScrolled) => [
          SliverAppBar(
            pinned: true,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('u/${widget.username}'),
                Text(
                  formatSortSubtitle(
                    sort: _profileSort,
                    timeFilter: _profileTimeFilter,
                    options: kProfileSortOptions,
                  ),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.mutedText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Sort posts & comments',
                icon: const Icon(Icons.sort_rounded),
                onPressed: _openProfileSortPicker,
              ),
              IconButton(
                tooltip: 'Native Removal Check',
                icon: const Icon(Icons.restore_page_outlined),
                onPressed: () {
                  _tabController.animateTo(UserProfileScreen.kTabRemoved);
                  if (!_loadedRemovalsOnce) _runNativeRemovalScan();
                },
              ),
              IconButton(
                tooltip: 'Wayback Profile Search',
                icon: const Icon(Icons.history_edu_rounded),
                onPressed: () {
                  _tabController.animateTo(UserProfileScreen.kTabWayback);
                  if (!_loadedWaybackOnce) _searchWaybackProfile();
                },
              ),
              IconButton(
                tooltip: 'More options',
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => _openProfileMenu(
                  context,
                  profileUrl,
                  avatarUrl: hasAvatarImage ? rawIcon : null,
                ),
              ),
            ],
          ),
          // Collapsible profile bio & karma header — scrolls away for full-screen browsing
          SliverToBoxAdapter(
            child: Container(
              color: palette.card,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: hasAvatarImage
                            ? () => _openImageViewer(
                                  rawIcon,
                                  'u/${widget.username}',
                                )
                            : null,
                        child: Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(28),
                              child: hasAvatarImage
                                  ? CachedNetworkImage(
                                      imageUrl: rawIcon,
                                      width: 56,
                                      height: 56,
                                      memCacheWidth: 160,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 56,
                                      height: 56,
                                      color:
                                          palette.accent.withValues(alpha: 0.16),
                                      child: Center(
                                        child: Text(
                                          widget.username.isNotEmpty
                                              ? widget.username[0].toUpperCase()
                                              : 'U',
                                          style: TextStyle(
                                            color: palette.accent,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 22,
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                            if (hasAvatarImage)
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(2.5),
                                  decoration: BoxDecoration(
                                    color: palette.bar.withValues(alpha: 0.88),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: palette.separator,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.open_in_full_rounded,
                                    size: 10,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(
                              child: _statCell(
                                _formatKarma(linkKarma),
                                'Post',
                                palette,
                              ),
                            ),
                            Expanded(
                              child: _statCell(
                                _formatKarma(commentKarma),
                                'Comment',
                                palette,
                              ),
                            ),
                            Expanded(
                              child: _statCell(ageLabel, 'Age', palette),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (bio != null && bio.trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      bio.trim(),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.mutedText,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          // Pinned TabBar stays accessible while bio & scanner scroll away
          SliverPersistentHeader(
            pinned: true,
            delegate: _PinnedProfileTabBarDelegate(
              color: palette.bar,
              dividerColor: palette.separator,
              tabBar: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                indicatorColor: palette.accent,
                labelColor: palette.accent,
                unselectedLabelColor: palette.mutedText,
                tabs: [
                  Tab(
                    text:
                        'Posts (${_posts.length}${!_postsReachedEnd && _posts.isNotEmpty ? '+' : ''})',
                  ),
                  Tab(
                    text:
                        'Media (${_posts.where((p) => p.hasMedia).length}${!_postsReachedEnd && _posts.isNotEmpty ? '+' : ''})',
                  ),
                  Tab(
                    text:
                        'Comments (${_comments.length}${!_commentsReachedEnd && _comments.isNotEmpty ? '+' : ''})',
                  ),
                  const Tab(text: 'Links'),
                  const Tab(text: 'Removed & Hidden'),
                  const Tab(text: 'Wayback'),
                ],
              ),
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabController,
          children: [
            _buildPostsTab(palette),
            _buildMediaGridTab(palette),
            _buildCommentsTab(palette),
            _buildLinksTab(palette),
            _buildRemovalsTab(palette),
            _buildWaybackTab(palette),
          ],
        ),
      ),
    );
  }

  Widget _statCell(String value, String label, dynamic palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 16,
            color: palette.text,
          ),
        ),
        Text(
          label,
          style: TextStyle(color: palette.mutedText, fontSize: 11.5),
        ),
      ],
    );
  }

  Widget _buildPostsTab(dynamic palette) {
    if (_loading) return AthenaFeedSkeleton(palette: palette);
    if (_posts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'No visible posts on u/${widget.username}\'s live profile.',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () {
                  _tabController.animateTo(UserProfileScreen.kTabRemoved);
                  _runNativeRemovalScan();
                },
                icon: const Icon(Icons.restore_page_outlined, size: 18),
                label: const Text('Scan Removed & Hidden Natively'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  _tabController.animateTo(UserProfileScreen.kTabWayback);
                  _searchWaybackProfile();
                },
                icon: const Icon(Icons.history_edu_rounded, size: 18),
                label: const Text('Search Wayback Machine'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (!_postsLoadingMore &&
              !_postsReachedEnd &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
            _loadMorePosts();
          }
          return false;
        },
        child: ListView.separated(
          cacheExtent: 550,
          addAutomaticKeepAlives: false,
          itemCount: _posts.length + (!_postsReachedEnd ? 1 : 0),
          separatorBuilder: (_, _) => Divider(
            height: 0.7,
            thickness: 0.7,
            color: palette.separator.withValues(alpha: 0.55),
          ),
          itemBuilder: (_, i) {
            if (i >= _posts.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: _postsLoadingMore
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : TextButton(
                          onPressed: () => _loadMorePosts(),
                          child: const Text('Load more posts'),
                        ),
                ),
              );
            }
            final p = _posts[i];
            return PostCard(
              key: ValueKey(p.id),
              post: p,
              appState: widget.appState,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PostDetailScreen(
                    appState: widget.appState,
                    initialPost: p,
                    permalink: p.permalink,
                  ),
                ),
              ),
              onTapSubreddit: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => FeedScreen(
                    appState: widget.appState,
                    initialSubreddit: p.subreddit,
                    showBackButton: true,
                  ),
                ),
              ),
              onUpvote: () => _voteProfilePost(
                _posts,
                i,
                1,
                (next) => _posts = next,
              ),
              onDownvote: () => _voteProfilePost(
                _posts,
                i,
                -1,
                (next) => _posts = next,
              ),
              onSave: () => _toggleSaveProfilePost(
                _posts,
                i,
                (next) => _posts = next,
              ),
              onHide: () => _hideProfilePost(
                p,
                () => _posts = _posts.where((x) => x.id != p.id).toList(),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Visual 3-column Reddit Media Grid (Photos, Galleries & Videos) for this profile,
  /// with infinite scroll pagination and a Media Filter option to hide duplicate images.
  Widget _buildMediaGridTab(dynamic palette) {
    if (_loading) return AthenaFeedSkeleton(palette: palette, count: 4);

    // Combine live media posts (and any recovered archived media posts once scanned)
    final seenIds = <String>{};
    final allMedia = <RedditPost>[];
    for (final p in [..._posts, ..._flaggedPosts]) {
      if (p.hasMedia && seenIds.add(p.id)) {
        allMedia.add(p);
      }
    }

    final typeFiltered = allMedia.where((p) {
      if (_mediaGridFilter == 1) {
        return !p.isVideo && !p.isRedgifs;
      }
      if (_mediaGridFilter == 2) {
        return p.isVideo || p.isRedgifs || p.isGiphy;
      }
      return true;
    }).toList();

    var duplicateCount = 0;
    final List<RedditPost> filtered;
    if (_hideDuplicateMedia) {
      final deduped = MediaDedupeService.filterUniqueMedia(
        typeFiltered,
        visualHashes: _mediaVisualHashes,
      );
      filtered = deduped.unique;
      duplicateCount = deduped.duplicateCount;
    } else {
      filtered = typeFiltered;
    }

    if (allMedia.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined,
                  size: 42, color: palette.mutedText),
              const SizedBox(height: 10),
              Text(
                _postsReachedEnd
                    ? 'No Reddit photos or videos found on u/${widget.username}\'s profile.'
                    : 'No media in the first ${_posts.length} posts yet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText),
              ),
              if (!_postsReachedEnd) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _postsLoadingMore
                      ? null
                      : () => _loadMorePosts(forMediaGrid: true),
                  icon: _postsLoadingMore
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.expand_more_rounded, size: 18),
                  label: Text(
                    _postsLoadingMore
                        ? 'Loading older posts...'
                        : 'Load older posts',
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (!_postsLoadingMore &&
              !_postsReachedEnd &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
            _loadMorePosts(forMediaGrid: true);
          }
          return false;
        },
        child: CustomScrollView(
          cacheExtent: 500,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final item in const [
                            (0, 'All'),
                            (1, 'Photos'),
                            (2, 'Videos'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(item.$2),
                                selected: _mediaGridFilter == item.$1,
                                onSelected: (_) =>
                                    setState(() => _mediaGridFilter = item.$1),
                              ),
                            ),
                          FilterChip(
                            avatar: _visualHashScanning && _hideDuplicateMedia
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: palette.accent,
                                    ),
                                  )
                                : Icon(
                                    _hideDuplicateMedia
                                        ? Icons.filter_alt_rounded
                                        : Icons.filter_alt_outlined,
                                    size: 16,
                                    color: _hideDuplicateMedia
                                        ? palette.accent
                                        : palette.mutedText,
                                  ),
                            label: Text(
                              _hideDuplicateMedia && duplicateCount > 0
                                  ? 'Hide Dupes (-$duplicateCount)'
                                  : 'Hide Dupes',
                            ),
                            selected: _hideDuplicateMedia,
                            showCheckmark: false,
                            onSelected: (next) {
                              setState(() => _hideDuplicateMedia = next);
                              if (next) {
                                unawaited(_scheduleVisualDuplicateScan());
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '${filtered.length}${_postsReachedEnd ? '' : '+'} items',
                          style: TextStyle(
                            color: palette.mutedText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_hideDuplicateMedia && duplicateCount > 0) ...[
                          Text(
                            ' • $duplicateCount duplicate${duplicateCount == 1 ? '' : 's'} hidden',
                            style: TextStyle(
                              color: palette.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ] else if (_hideDuplicateMedia &&
                            _visualHashScanning) ...[
                          Text(
                            ' • Comparing images…',
                            style: TextStyle(
                              color: palette.mutedText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (!_postsReachedEnd)
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _postsLoadingMore
                                ? null
                                : () => _loadMorePosts(forMediaGrid: true),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Text(
                                _postsLoadingMore ? 'Loading…' : 'Load more',
                                style: TextStyle(
                                  color: palette.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    'No matching media for this filter.',
                    style: TextStyle(color: palette.mutedText),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                sliver: SliverGrid.builder(
                  itemCount: filtered.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 3,
                    crossAxisSpacing: 3,
                  ),
                  itemBuilder: (_, i) {
                    final p = filtered[i];
                    final candidates = p.previewImageCandidates();
                    return GestureDetector(
                      onTap: () {
                        final isVid = p.isVideo ||
                            p.isRedgifs ||
                            (p.isGiphy &&
                                widget.appState.morphe.fastGiphyMp4Loading);
                        Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute(
                            builder: (_) => MediaViewerScreen(
                              appState: widget.appState,
                              mediaUrl: isVid
                                  ? (p.videoUrl ?? p.url)
                                  : (p.isGallery && p.galleryItems.isNotEmpty
                                      ? (p.isRestoredFromArchive
                                          ? (p.galleryItems.first.canonicalUrl ??
                                              p.galleryItems.first.url)
                                          : p.galleryItems.first.url)
                                      : (p.isDirectImage
                                          ? p.url
                                          : (p.previewImageUrl ?? p.url))),
                              isVideo: isVid,
                              galleryItems: p.galleryItems,
                              title: p.title,
                              preferArchivedRecovery: p.isRestoredFromArchive ||
                                  p.archiveStatusLabel != null,
                            ),
                          ),
                        );
                      },
                      onLongPress: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PostDetailScreen(
                            appState: widget.appState,
                            initialPost: p,
                            permalink: p.permalink,
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AthenaResilientImage(
                              appState: widget.appState,
                              candidateUrls: candidates,
                              enableWaybackFallback: p.isRestoredFromArchive ||
                                  p.archiveStatusLabel != null ||
                                  p.isDirectImage,
                              memCacheWidth: 360,
                              fit: BoxFit.cover,
                            ),
                            if (p.isVideo || p.isRedgifs || p.isGiphy)
                              const Positioned(
                                right: 6,
                                top: 6,
                                child: Icon(
                                  Icons.play_circle_fill_rounded,
                                  color: Colors.white,
                                  size: 20,
                                  shadows: [
                                    Shadow(color: Colors.black87, blurRadius: 4),
                                  ],
                                ),
                              )
                            else if (p.isGallery && p.galleryItems.length > 1)
                              Positioned(
                                right: 5,
                                top: 5,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.7),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${p.galleryItems.length}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (!_postsReachedEnd)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
                  child: Center(
                    child: _postsLoadingMore
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : OutlinedButton.icon(
                            onPressed: () => _loadMorePosts(forMediaGrid: true),
                            icon: const Icon(Icons.expand_more_rounded, size: 18),
                            label: const Text('Load more media'),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  ProfileLinksResult? _cachedLinksResult;
  String _cachedLinksSig = '';

  /// Extracts & displays public social links and handles shared in the user's
  /// profile bio, social links, pinned/regular posts, and comments.
  Widget _buildLinksTab(dynamic palette) {
    if (_loading) return AthenaFeedSkeleton(palette: palette, count: 4);

    final sig =
        '${widget.username}|${_about?.length}|${_posts.length}|${_flaggedPosts.length}|${_comments.length}|${_archivedComments.length}';
    final extracted = (_cachedLinksResult != null && _cachedLinksSig == sig)
        ? _cachedLinksResult!
        : (_cachedLinksSig = sig,
            _cachedLinksResult = ProfileLinksExtractor.extract(
              username: widget.username,
              about: _about,
              posts: [..._posts, ..._flaggedPosts],
              comments: [..._comments, ..._archivedComments],
            )).$2;

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 36),
      children: [
        if (extracted.detectedHandles.isNotEmpty) ...[
          Text(
            'DETECTED HANDLES & ALIASES',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
              color: palette.accent,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: extracted.detectedHandles
                .map(
                  (h) => ActionChip(
                    avatar: Icon(
                      Icons.alternate_email_rounded,
                      size: 15,
                      color: palette.accent,
                    ),
                    label: Text(
                      h,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: h));
                      if (widget.appState.customApiConfigured) {
                        _customLookupCtrl.text = h;
                        _loadCustomJson(overrideId: h);
                      }
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            widget.appState.customApiConfigured
                                ? 'Copied "$h" & queried Custom JSON endpoint'
                                : 'Copied "$h"',
                          ),
                        ),
                      );
                    },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 16),
        ],
        // Optional user-configured Custom JSON Endpoint card (combined into Links)
        if (widget.appState.customApiConfigured)
          _buildCustomJsonSection(palette),
        // Archive Link Scanner Status & Controls Card (always visible with progress + retry)
        Card(
          margin: const EdgeInsets.only(bottom: 14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _loadingRemovals
                          ? Icons.manage_search_rounded
                          : (_archiveScanError != null
                              ? Icons.error_outline_rounded
                              : (_archiveLinksScanCompleted
                                  ? (_archiveNewLinksFound > 0 ||
                                          _archiveNewHandlesFound > 0
                                      ? Icons.check_circle_rounded
                                      : Icons.info_outline_rounded)
                                  : Icons.manage_search_rounded)),
                      size: 18,
                      color: _archiveScanError != null
                          ? const Color(0xFFFF5A5F)
                          : (_archiveLinksScanCompleted &&
                                  (_archiveNewLinksFound > 0 ||
                                      _archiveNewHandlesFound > 0)
                              ? const Color(0xFF34C759)
                              : palette.accent),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _loadingRemovals
                            ? 'Scanning Archives (${(_archiveScanProgress * 100).round()}%)'
                            : (_archiveScanError != null
                                ? 'Archive Scan Failed'
                                : (_archiveLinksScanCompleted
                                    ? _buildArchiveLinkSummaryTitle(
                                        totalLinks: extracted.links.length,
                                      )
                                    : 'Archive Link Scanner')),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed:
                          _loadingRemovals ? null : _runNativeRemovalScan,
                      icon: _loadingRemovals
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              _archiveLinksScanCompleted ||
                                      _archiveScanError != null
                                  ? Icons.refresh_rounded
                                  : Icons.search_rounded,
                              size: 16,
                            ),
                      label: Text(
                        _loadingRemovals
                            ? 'Scanning...'
                            : (_archiveLinksScanCompleted ||
                                    _archiveScanError != null
                                ? 'Try Again'
                                : 'Scan Archives'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_loadingRemovals) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: _archiveScanProgress.clamp(0.05, 1.0),
                      minHeight: 6,
                      backgroundColor: palette.elevated,
                      color: palette.accent,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _archiveScanStage.isNotEmpty
                        ? _archiveScanStage
                        : 'Scanning archived posts & comments...',
                    style: TextStyle(color: palette.mutedText, fontSize: 12),
                  ),
                ] else if (_archiveScanError != null) ...[
                  Text(
                    'Could not complete archive scan: $_archiveScanError',
                    style: TextStyle(color: palette.mutedText, fontSize: 12),
                  ),
                ] else if (_archiveLinksScanCompleted) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: 1.0,
                      minHeight: 5,
                      backgroundColor: palette.elevated,
                      color: (_archiveNewLinksFound > 0 ||
                              _archiveNewHandlesFound > 0)
                          ? const Color(0xFF34C759)
                          : palette.mutedText.withValues(alpha: 0.45),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _buildArchiveLinkSummarySubtitle(
                      totalLinks: extracted.links.length,
                    ),
                    style: TextStyle(color: palette.mutedText, fontSize: 12),
                  ),
                ] else ...[
                  Text(
                    'Scan archived posts & comments ($_archiveSource / PullPush) to uncover links no longer on the live profile.',
                    style: TextStyle(color: palette.mutedText, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
        Row(
          children: [
            Text(
              'PUBLIC PROFILE LINKS (${extracted.links.length})',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: palette.mutedText,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => openAthenaLink(
                context: context,
                appState: widget.appState,
                url: 'https://www.reddit.com/user/${widget.username}/',
                title: 'u/${widget.username} • Reddit Profile',
              ),
              icon: const Icon(Icons.open_in_browser_rounded, size: 16),
              label: const Text('Reddit Socials'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (extracted.links.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(Icons.link_off_rounded,
                      size: 36, color: palette.mutedText),
                  const SizedBox(height: 8),
                  Text(
                    _archiveLinksScanCompleted
                        ? 'Nothing found — no external links appeared in u/${widget.username}\'s live profile or archived posts & comments.'
                        : 'No external links found in u/${widget.username}\'s live bio, posts, or comments yet.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.mutedText),
                  ),
                ],
              ),
            ),
          )
        else
          ...extracted.links.map(
            (item) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: item.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(item.icon, color: item.color, size: 20),
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.handle != null
                            ? '${item.platform} • ${item.handle}'
                            : item.platform,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  '${item.source} • ${item.url}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.mutedText, fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Copy link',
                      icon: Icon(Icons.copy_rounded,
                          size: 18, color: palette.mutedText),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: item.url));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Copied ${item.url}')),
                        );
                      },
                    ),
                    Icon(Icons.open_in_new_rounded,
                        size: 18, color: palette.accent),
                  ],
                ),
                onTap: () => openAthenaLink(
                  context: context,
                  appState: widget.appState,
                  url: item.url,
                  title: '${item.platform} • u/${widget.username}',
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _buildArchiveLinkSummaryTitle({required int totalLinks}) {
    if (_archiveNewLinksFound > 0) {
      return 'Completed • $_archiveNewLinksFound new link${_archiveNewLinksFound == 1 ? '' : 's'} found';
    }
    if (_archiveNewHandlesFound > 0) {
      return 'Completed • $_archiveNewHandlesFound new handle${_archiveNewHandlesFound == 1 ? '' : 's'} found';
    }
    if (totalLinks == 0) {
      return 'Completed • Found nothing';
    }
    return 'Completed • No additional links found';
  }

  String _buildArchiveLinkSummarySubtitle({required int totalLinks}) {
    final scannedItems = _flaggedPosts.length + _archivedComments.length;
    if (_archiveNewLinksFound > 0 || _archiveNewHandlesFound > 0) {
      return 'Checked $scannedItems archived items ($_archiveSource) — showing $totalLinks total link${totalLinks == 1 ? '' : 's'} below.';
    }
    if (totalLinks == 0) {
      return 'Checked $scannedItems archived items ($_archiveSource) and found no external links.';
    }
    return 'Checked $scannedItems archived items ($_archiveSource) — all $totalLinks link${totalLinks == 1 ? '' : 's'} below were already on the live profile.';
  }

  void _openCommentParentPost(RedditComment comment) {
    final permalink = comment.parentPostPermalink;
    if (permalink == null || permalink.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No parent post link available for this comment.'),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PostDetailScreen(
          appState: widget.appState,
          permalink: permalink,
        ),
      ),
    );
  }

  Widget _buildCommentsTab(dynamic palette) {
    if (_loading) return AthenaFeedSkeleton(palette: palette, count: 5);
    if (_comments.isEmpty) {
      return Center(
        child: Text(
          'No visible comments on u/${widget.username}\'s live profile.',
          style: TextStyle(color: palette.mutedText),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (!_commentsLoadingMore &&
              !_commentsReachedEnd &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
            _loadMoreComments();
          }
          return false;
        },
        child: ListView.separated(
          cacheExtent: 550,
          addAutomaticKeepAlives: false,
          itemCount: _comments.length + (!_commentsReachedEnd ? 1 : 0),
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            if (i >= _comments.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: _commentsLoadingMore
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : TextButton(
                          onPressed: _loadMoreComments,
                          child: const Text('Load more comments'),
                        ),
                ),
              );
            }
            final comment = _comments[i];
            return CommentTile(
              comment: comment,
              appState: widget.appState,
              collapsed: false,
              hiddenChildCount: 0,
              showContextHeader: true,
              onOpenParentPost: comment.parentPostPermalink != null
                  ? () => _openCommentParentPost(comment)
                  : null,
              onToggleCollapse: () {},
              onUpvote: () {},
              onDownvote: () {},
              onReply: () {},
            );
          },
        ),
      ),
    );
  }

  /// Native Reveddit-style Removal & Hidden Content view (zero plugin required!).
  Widget _buildRemovalsTab(dynamic palette) {
    if (_loadingRemovals) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 14),
              Text(
                'Running native removal check for u/${widget.username}...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Inspecting Reddit /api/info removal flags, shadow-removals, and $_archiveSource / PullPush archives (no browser plugin needed).',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText, fontSize: 12.5),
              ),
            ],
          ),
        ),
      );
    }

    final headerSliver = SliverToBoxAdapter(
      child: Column(
        children: [
          // Native Reveddit-style summary strip (scrolls away cleanly!)
          Container(
            width: double.infinity,
            color: palette.elevated.withValues(alpha: 0.65),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.shield_outlined,
                        size: 16, color: palette.accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Native Removal Scanner • $_archiveSource + Reddit API',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: _runNativeRemovalScan,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.refresh_rounded,
                            size: 18, color: palette.accent),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _countPill(
                      '$_modRemovedCount Mod-Removed',
                      const Color(0xFFFF5A5F),
                    ),
                    _countPill(
                      '$_redditRemovedCount Reddit-Removed',
                      const Color(0xFFFB8C00),
                    ),
                    _countPill(
                      '$_hiddenOrDeletedCount Hidden / Deleted',
                      const Color(0xFF6B7CFF),
                    ),
                  ],
                ),
                if (widget.appState.api.arcticShift.lastStatusNote != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Note: ${widget.appState.api.arcticShift.lastStatusNote!} • PullPush archive active',
                    style: TextStyle(
                      color: palette.mutedText,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: SegmentedButton<int>(
              segments: [
                ButtonSegment(
                  value: 0,
                  label: Text('Flagged Posts (${_flaggedPosts.length})'),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('Archived Comments (${_archivedComments.length})'),
                ),
              ],
              selected: {_removalSubMode},
              onSelectionChanged: (s) =>
                  setState(() => _removalSubMode = s.first),
            ),
          ),
        ],
      ),
    );

    return RefreshIndicator(
      onRefresh: _runNativeRemovalScan,
      child: CustomScrollView(
        cacheExtent: 1200,
        slivers: [
          headerSliver,
          if (_removalSubMode == 0)
            if (_flaggedPosts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.verified_outlined,
                            size: 40, color: palette.accent),
                        const SizedBox(height: 10),
                        Text(
                          'No mod-removed, hidden, or deleted posts found.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: palette.mutedText),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () {
                            _tabController
                                .animateTo(UserProfileScreen.kTabWayback);
                            _searchWaybackProfile();
                          },
                          icon: const Icon(Icons.history_edu_rounded, size: 18),
                          label: const Text('Check Wayback Machine'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverList.separated(
                itemCount: _flaggedPosts.length,
                separatorBuilder: (_, _) => Divider(
                  height: 0.7,
                  thickness: 0.7,
                  color: palette.separator.withValues(alpha: 0.55),
                ),
                itemBuilder: (_, i) {
                  final p = _flaggedPosts[i];
                  return PostCard(
                    post: p,
                    appState: widget.appState,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PostDetailScreen(
                          appState: widget.appState,
                          initialPost: p,
                          permalink: p.permalink,
                        ),
                      ),
                    ),
                    onTapSubreddit: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FeedScreen(
                          appState: widget.appState,
                          initialSubreddit: p.subreddit,
                          showBackButton: true,
                        ),
                      ),
                    ),
                    onUpvote: () => _voteProfilePost(
                      _flaggedPosts,
                      i,
                      1,
                      (next) => _flaggedPosts = next,
                    ),
                    onDownvote: () => _voteProfilePost(
                      _flaggedPosts,
                      i,
                      -1,
                      (next) => _flaggedPosts = next,
                    ),
                    onSave: () => _toggleSaveProfilePost(
                      _flaggedPosts,
                      i,
                      (next) => _flaggedPosts = next,
                    ),
                    onHide: () => _hideProfilePost(
                      p,
                      () => _flaggedPosts =
                          _flaggedPosts.where((x) => x.id != p.id).toList(),
                    ),
                  );
                },
              )
          else if (_archivedComments.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No archived comments returned by $_archiveSource.',
                  style: TextStyle(color: palette.mutedText),
                ),
              ),
            )
          else
            SliverList.separated(
              itemCount: _archivedComments.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final comment = _archivedComments[i];
                return CommentTile(
                  comment: comment,
                  appState: widget.appState,
                  collapsed: false,
                  hiddenChildCount: 0,
                  showContextHeader: true,
                  onOpenParentPost: comment.parentPostPermalink != null
                      ? () => _openCommentParentPost(comment)
                      : null,
                  onToggleCollapse: () {},
                  onUpvote: () {},
                  onDownvote: () {},
                  onReply: () {},
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 48)),
        ],
      ),
    );
  }

  /// Built-in Wayback Machine CDX profile searcher & native post extractor.
  Widget _buildWaybackTab(dynamic palette) {
    if (_loadingWayback) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 14),
              Text(
                'Searching Wayback Machine for u/${widget.username}...',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Internet Archive CDX lookups can take 10–25 seconds.',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText, fontSize: 12.5),
              ),
            ],
          ),
        ),
      );
    }

    if (_waybackSnapshots.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_edu_rounded,
                  size: 42, color: palette.mutedText),
              const SizedBox(height: 10),
              Text(
                'No Wayback Machine snapshots indexed for u/${widget.username}.',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _searchWaybackProfile,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Retry CDX'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(
                    onPressed: () => openAthenaLink(
                      context: context,
                      appState: widget.appState,
                      url: ArcticShiftService.waybackUserUrl(widget.username),
                      title: 'Wayback • u/${widget.username}',
                    ),
                    child: const Text('Open Web Index'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
      children: [
        if (_activeExtractedSnapshot != null &&
            _waybackExtractedEntries.isNotEmpty) ...[
          Row(
            children: [
              Icon(Icons.article_outlined, size: 17, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Extracted from ${_activeExtractedSnapshot!.formattedDate} '
                  '(${_waybackExtractedEntries.length} items)',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: palette.accent,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _activeExtractedSnapshot = null;
                  _waybackExtractedEntries = [];
                }),
                child: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ..._waybackExtractedEntries.map(
            (entry) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(
                  entry.title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 3),
                    Text(
                      'r/${entry.subreddit} • Wayback ${entry.snapshotDate}',
                      style: TextStyle(color: palette.accent, fontSize: 12),
                    ),
                    if (entry.snippet.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        entry.snippet,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: palette.mutedText, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  if (entry.permalink.contains('/comments/')) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PostDetailScreen(
                          appState: widget.appState,
                          permalink: entry.permalink,
                        ),
                      ),
                    );
                  } else {
                    openAthenaLink(
                      context: context,
                      appState: widget.appState,
                      url: entry.archiveUrl,
                      title: entry.title,
                    );
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Row(
          children: [
            Text(
              'WAYBACK SNAPSHOTS (${_waybackSnapshots.length})',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: palette.mutedText,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _searchWaybackProfile,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
        ..._waybackSnapshots.map((snap) {
          final key = '${snap.timestamp}|${snap.originalUrl}';
          final isExtracting = _extractingSnapshotKey == key;
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(Icons.history_edu_rounded, color: palette.accent),
              title: Text(
                snap.formattedDate,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5,
                ),
              ),
              subtitle: Text(
                snap.originalUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.mutedText, fontSize: 12),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isExtracting)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    TextButton(
                      onPressed: () => _extractWaybackSnapshot(snap),
                      child: const Text('Extract'),
                    ),
                  IconButton(
                    tooltip: 'Open snapshot in Athena Browser',
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    onPressed: () => openAthenaLink(
                      context: context,
                      appState: widget.appState,
                      url: snap.archiveUrl,
                      title: 'Wayback ${snap.formattedDate}',
                    ),
                  ),
                ],
              ),
              onTap: () => _extractWaybackSnapshot(snap),
            ),
          );
        }),
      ],
    );
  }

  Widget _countPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  void _openProfileMenu(
    BuildContext context,
    String profileUrl, {
    String? avatarUrl,
  }) {
    final palette = widget.appState.palette;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: palette.separator,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            if (avatarUrl != null)
              ListTile(
                leading: Icon(Icons.account_circle_outlined,
                    color: palette.accent),
                title: const Text('View profile icon'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openImageViewer(avatarUrl, 'u/${widget.username}');
                },
              ),
            ListTile(
              leading: Icon(Icons.restore_page_outlined, color: palette.accent),
              title: const Text('Scan Removed & Hidden (Native — No Plugin)'),
              subtitle: const Text('Reddit API + Arctic Shift + PullPush'),
              onTap: () {
                Navigator.of(ctx).pop();
                _tabController.animateTo(UserProfileScreen.kTabRemoved);
                _runNativeRemovalScan();
              },
            ),
            ListTile(
              leading: Icon(Icons.history_edu_rounded, color: palette.accent),
              title: const Text('Search Wayback Machine (In-App)'),
              subtitle: const Text('Find & extract archived profile snapshots'),
              onTap: () {
                Navigator.of(ctx).pop();
                _tabController.animateTo(UserProfileScreen.kTabWayback);
                _searchWaybackProfile();
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text('Copy u/${widget.username}'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: 'u/${widget.username}'));
                Navigator.of(ctx).pop();
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share profile'),
              onTap: () {
                Navigator.of(ctx).pop();
                Share.share(profileUrl);
              },
            ),
            ListTile(
              leading: const Icon(Icons.person_off_outlined),
              title: Text('Filter u/${widget.username}'),
              onTap: () {
                Navigator.of(ctx).pop();
                widget.appState.addFilteredUser(widget.username);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Filtered u/${widget.username}')),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.public_rounded),
              title: const Text('More link & archive options'),
              onTap: () {
                Navigator.of(ctx).pop();
                showArchiveLinkContextMenu(
                  context: context,
                  appState: widget.appState,
                  url: profileUrl,
                  title: 'u/${widget.username}',
                );
              },
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}

class _PinnedProfileTabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color color;
  final Color dividerColor;

  _PinnedProfileTabBarDelegate({
    required this.tabBar,
    required this.color,
    required this.dividerColor,
  });

  @override
  double get minExtent => tabBar.preferredSize.height + 1;

  @override
  double get maxExtent => tabBar.preferredSize.height + 1;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      color: color,
      child: Column(
        children: [
          tabBar,
          Divider(height: 1, thickness: 0.7, color: dividerColor),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PinnedProfileTabBarDelegate oldDelegate) =>
      oldDelegate.tabBar != tabBar ||
      oldDelegate.color != color ||
      oldDelegate.dividerColor != dividerColor;
}
