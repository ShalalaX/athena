import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/athena_shimmer.dart';
import '../widgets/ios_grouped_section.dart';
import '../widgets/post_card.dart';
import '../widgets/sort_sheet.dart';
import 'media_viewer_screen.dart';
import 'post_detail_screen.dart';
import 'settings_screen.dart';

class FeedScreen extends StatefulWidget {
  final AppState appState;
  final String initialSubreddit;
  final bool showBackButton;
  final String? backButtonLabel;

  const FeedScreen({
    super.key,
    required this.appState,
    this.initialSubreddit = 'home',
    this.showBackButton = false,
    this.backButtonLabel,
  });

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final ScrollController _scrollController = ScrollController();
  late String _subreddit;
  String _sort = 'hot';
  String _timeFilter = 'day';

  List<RedditPost> _posts = [];
  RedditSubreddit? _subredditInfo;
  bool _togglingSub = false;
  RedditPost? _selectedSplitPost;
  double? _savedScrollOffset;
  String? _after;
  bool _loading = true;
  bool _loadingMore = false;
  bool _reachedEnd = false;
  String? _error;

  bool get _isHomeFeed => _subreddit.trim().toLowerCase() == 'home';

  Future<void> _openSortPicker() async {
    final options = buildFeedSortOptions(isHome: _isHomeFeed);
    final picked = await showAthenaSortSheet(
      context: context,
      palette: widget.appState.palette,
      title: 'Sort Posts',
      options: options,
      currentSort: _sort,
      currentTimeFilter: _timeFilter,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _sort = picked.sort;
      _timeFilter = picked.timeFilter;
    });
    _loadInitial();
  }

  @override
  void initState() {
    super.initState();
    _subreddit = widget.initialSubreddit;
    widget.appState.recordSubredditVisit(_subreddit);
    _scrollController.addListener(_onScroll);
    _loadInitial();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_loadingMore &&
        !_reachedEnd &&
        _after != null &&
        _scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 500) {
      _loadMore();
    }
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
      _posts = [];
      _subredditInfo = null;
      _after = null;
      _reachedEnd = false;
    });

    _loadSubredditInfo();
    await _fetchPagesUntilVisible(reset: true);
  }

  Future<void> _loadSubredditInfo() async {
    final info = await widget.appState.api.fetchSubredditAbout(
      subreddit: _subreddit,
      config: widget.appState.spoofConfig,
      session: widget.appState.activeSession,
      onRefreshSession: widget.appState.refreshActiveSession,
    );
    if (mounted) {
      setState(() => _subredditInfo = info);
    }
  }

  Future<void> _toggleJoinSubreddit() async {
    final info = _subredditInfo;
    if (info == null || _togglingSub) return;
    final nextSub = !info.userIsSubscriber;
    setState(() {
      _togglingSub = true;
      _subredditInfo = info.copyWith(userIsSubscriber: nextSub);
    });
    try {
      await widget.appState.api.setSubscribed(
        subreddit: info.name,
        subscribe: nextSub,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _subredditInfo = info);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _togglingSub = false);
    }
  }

  Future<void> _openSubredditRulesSheet() async {
    final info = _subredditInfo;
    final palette = widget.appState.palette;
    final rules = await widget.appState.api.fetchSubredditRules(
      subreddit: _subreddit,
      config: widget.appState.spoofConfig,
      session: widget.appState.activeSession,
      onRefreshSession: widget.appState.refreshActiveSession,
    );
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, ctrl) => ListView(
          controller: ctrl,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 28),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.separator,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'About r/$_subreddit',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            if (info != null && info.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                info.description,
                style: TextStyle(color: palette.mutedText, height: 1.4),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'COMMUNITY RULES (${rules.length})',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: palette.accent,
              ),
            ),
            const SizedBox(height: 8),
            if (rules.isEmpty)
              Text(
                'No community rules listed.',
                style: TextStyle(color: palette.mutedText),
              )
            else
              ...rules.asMap().entries.map(
                    (e) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        radius: 13,
                        backgroundColor: palette.accent.withValues(alpha: 0.16),
                        child: Text(
                          '${e.key + 1}',
                          style: TextStyle(
                            color: palette.accent,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      title: Text(
                        e.value.title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: e.value.description.isNotEmpty
                          ? Text(
                              e.value.description,
                              style: TextStyle(
                                color: palette.mutedText,
                                fontSize: 12.5,
                              ),
                            )
                          : null,
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  void _handleScrollToTopOrReturn() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.offset > 120) {
      _savedScrollOffset = _scrollController.offset;
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else if (_savedScrollOffset != null) {
      final target = _savedScrollOffset!
          .clamp(0.0, _scrollController.position.maxScrollExtent);
      _savedScrollOffset = null;
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _reachedEnd || _after == null) return;
    setState(() => _loadingMore = true);
    await _fetchPagesUntilVisible(reset: false);
  }

  Future<void> _fetchPagesUntilVisible({required bool reset}) async {
    try {
      var cursor = reset ? null : _after;
      var attempts = 0;
      final maxAttempts =
          widget.appState.morphe.autoLoadNextPageAfterFiltered ? 3 : 1;
      final collected = <RedditPost>[];

      while (attempts < maxAttempts) {
        attempts++;
        final listing = await widget.appState.api.fetchFeed(
          subreddit: _subreddit,
          sort: _sort,
          timeFilter: _timeFilter,
          after: cursor,
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
          morphe: widget.appState.morphe,
        );
        cursor = listing.after;
        final visible = listing.posts
            .where((p) => !widget.appState.isPostFiltered(p))
            .toList();
        collected.addAll(visible);

        if (visible.isNotEmpty || cursor == null || listing.posts.isEmpty) {
          break;
        }
      }

      if (!mounted) return;
      final existingIds = reset ? <String>{} : _posts.map((e) => e.id).toSet();
      final merged = reset
          ? collected
          : [
              ..._posts,
              ...collected.where((p) => existingIds.add(p.id)),
            ];
      if (reset) {
        _prefetchedUrls.clear();
      }
      setState(() {
        _posts = merged;
        _after = cursor;
        _reachedEnd = cursor == null;
        _loading = false;
        _loadingMore = false;
      });
      final prefetchStart =
          reset ? 0 : (merged.length - collected.length).clamp(0, merged.length);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prefetchRange(prefetchStart);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e.toString();
      });
    }
  }

  final Set<String> _prefetchedUrls = {};

  /// Lookahead image prefetching using the EXACT same ResizeImage +
  /// CachedNetworkImageProvider cache key as `AthenaResilientImage` (100% cache hit!).
  void _prefetchRange(int startIndex) {
    if (!mounted) return;
    final maxWidth = widget.appState.compactPosts ? 220 : 960;
    final maxHeight = widget.appState.compactPosts ? 220 : 1440;
    final end = (startIndex + 4).clamp(0, _posts.length);
    for (var i = startIndex; i < end; i++) {
      final post = _posts[i];
      if (post.over18 && widget.appState.blurNsfw) continue;
      final candidates = post.previewImageCandidates();
      if (candidates.isEmpty) continue;
      final url = candidates.first;
      final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
      if (path.endsWith('.gif')) continue; // Never pre-decode animated GIFs off-screen
      if (url.startsWith('http') && _prefetchedUrls.add(url)) {
        if (_prefetchedUrls.length > 120) {
          _prefetchedUrls.remove(_prefetchedUrls.first);
        }
        precacheImage(
          ResizeImage.resizeIfNeeded(
            maxWidth,
            maxHeight,
            CachedNetworkImageProvider(url),
          ),
          context,
        ).catchError((_) {});
      }
    }
  }

  void _switchSubreddit(String next) {
    final clean = next.trim().replaceFirst(RegExp(r'^r/'), '');
    if (clean.isEmpty) return;
    setState(() {
      _subreddit = clean;
      if (clean.toLowerCase() != 'home' && _sort == 'best') {
        _sort = 'hot';
      }
    });
    widget.appState.recordSubredditVisit(clean);
    _loadInitial();
  }

  Future<void> _openRandomSubreddit() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Finding an active subreddit...')),
    );
    final picked = await widget.appState.api.randomSubreddit.pick(
      searchFn: (query) => widget.appState.api.searchSubreddits(
        query: query,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      ),
    );
    if (!mounted) return;
    if (picked == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not pick a random subreddit.')),
      );
      return;
    }
    _switchSubreddit(picked);
  }

  Future<void> _hideReadPostsNow() async {
    final hidden = await widget.appState.hideAllReadPosts(_posts);
    if (!mounted) return;
    setState(() {
      _posts =
          _posts.where((p) => !widget.appState.isPostFiltered(p)).toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          hidden > 0
              ? 'Hid $hidden read post${hidden == 1 ? '' : 's'}'
              : 'No read posts to hide',
        ),
      ),
    );
  }

  Future<void> _votePost(int index, int dir) async {
    final p = _posts[index];
    final current = p.likes == true ? 1 : (p.likes == false ? -1 : 0);
    final next = current == dir ? 0 : dir;
    setState(() {
      _posts = List<RedditPost>.from(_posts)
        ..[index] = p.copyWith(
          likes: next == 1 ? true : (next == -1 ? false : null),
          clearLikes: next == 0,
          score: p.score + (next - current),
        );
    });
    try {
      await widget.appState.api.vote(
        fullname: p.fullname,
        dir: next,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _toggleSave(int index) async {
    final p = _posts[index];
    final nextSaved = !p.saved;
    setState(() {
      _posts = List<RedditPost>.from(_posts)
        ..[index] = p.copyWith(saved: nextSaved);
    });
    try {
      await widget.appState.api.setSaved(
        fullname: p.fullname,
        save: nextSaved,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _hidePost(RedditPost post) async {
    setState(() {
      _posts = _posts.where((item) => item.id != post.id).toList();
    });
    await widget.appState.markPostHidden(post);
  }

  /// Quick Jump Bar: live search-as-you-type autocomplete across favorites,
  /// recents, feeds, and instant r/... navigation.
  void _openJumpBar() {
    final goCtrl = TextEditingController();
    final palette = widget.appState.palette;
    String query = '';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final q = query.trim().toLowerCase().replaceFirst(RegExp(r'^r/'), '');
          final allKnown = <String>{
            ...widget.appState.favoriteSubreddits,
            ...widget.appState.recentSubreddits,
          }.toList();
          final matches = q.isEmpty
              ? allKnown
              : allKnown.where((s) => s.toLowerCase().contains(q)).toList();

          return Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              14,
              16,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.separator,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(Icons.bolt_rounded, color: palette.accent, size: 20),
                      const SizedBox(width: 6),
                      const Text(
                        'Jump Bar',
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: goCtrl,
                    autofocus: true,
                    textInputAction: TextInputAction.go,
                    decoration: InputDecoration(
                      prefixText: 'r/',
                      hintText: 'Jump to any subreddit...',
                      isDense: true,
                      suffixIcon: q.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.arrow_forward_rounded),
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _switchSubreddit(q);
                              },
                            )
                          : null,
                    ),
                    onChanged: (v) => setSheetState(() => query = v),
                    onSubmitted: (val) {
                      final clean =
                          val.trim().replaceFirst(RegExp(r'^r/'), '');
                      if (clean.isNotEmpty) {
                        Navigator.of(ctx).pop();
                        _switchSubreddit(clean);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  if (q.isNotEmpty)
                    ListTile(
                      dense: true,
                      leading: Icon(Icons.subdirectory_arrow_right_rounded,
                          color: palette.accent),
                      title: Text(
                        'Go directly to r/$q',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _switchSubreddit(q);
                      },
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.home_rounded, size: 16),
                        label: const Text('Home'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _switchSubreddit('home');
                        },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.local_fire_department_rounded,
                            size: 16),
                        label: const Text('Popular'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _switchSubreddit('popular');
                        },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.public_rounded, size: 16),
                        label: const Text('r/all'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _switchSubreddit('all');
                        },
                      ),
                      if (widget.appState.morphe.fixRandomSubreddit)
                        ActionChip(
                          avatar: const Icon(Icons.shuffle_rounded, size: 16),
                          label: const Text('Random'),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _openRandomSubreddit();
                          },
                        ),
                    ],
                  ),
                  if (matches.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      q.isEmpty ? 'FAVORITES & RECENTS' : 'MATCHES',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: palette.accent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...matches.take(8).map(
                          (sub) => ListTile(
                            dense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            leading: Icon(
                              widget.appState.isFavoriteSubreddit(sub)
                                  ? Icons.star_rounded
                                  : Icons.history_rounded,
                              size: 18,
                              color: widget.appState.isFavoriteSubreddit(sub)
                                  ? palette.accent
                                  : palette.mutedText,
                            ),
                            title: Text(
                              'r/$sub',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              _switchSubreddit(sub);
                            },
                          ),
                        ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCreatePostSheet() async {
    final subCtrl = TextEditingController(
      text: (_subreddit == 'home' ||
              _subreddit == 'popular' ||
              _subreddit == 'all')
          ? ''
          : _subreddit,
    );
    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    var kind = 'self';

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: widget.appState.palette.card,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSheetState) => Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.viewInsetsOf(ctx).bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'New Post',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () async {
                          final sr = subCtrl.text.trim();
                          final title = titleCtrl.text.trim();
                          if (sr.isEmpty || title.isEmpty) return;
                          try {
                            await widget.appState.api.submitPost(
                              subreddit: sr,
                              title: title,
                              kind: kind,
                              text: kind == 'self' ? bodyCtrl.text.trim() : null,
                              url: kind == 'link' ? bodyCtrl.text.trim() : null,
                              config: widget.appState.spoofConfig,
                              session: widget.appState.activeSession,
                              onRefreshSession:
                                  widget.appState.refreshActiveSession,
                            );
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop();
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Submitted to r/$sr')),
                            );
                            _loadInitial();
                          } catch (e) {
                            if (!mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(SnackBar(content: Text('$e')));
                          }
                        },
                        child: const Text('Submit'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  IosSegmentedControl<String>(
                    palette: widget.appState.palette,
                    selected: kind,
                    segments: const [
                      (value: 'self', label: 'Text'),
                      (value: 'link', label: 'Link'),
                    ],
                    onChanged: (next) => setSheetState(() => kind = next),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: subCtrl,
                    decoration: const InputDecoration(
                      prefixText: 'r/',
                      labelText: 'Subreddit',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Title'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: bodyCtrl,
                    maxLines: kind == 'self' ? 5 : 2,
                    decoration: InputDecoration(
                      labelText: kind == 'self' ? 'Body (Markdown)' : 'URL',
                    ),
                  ),
                  if (kind == 'self') ...[
                    const SizedBox(height: 8),
                    MarkdownFormatToolbar(
                      controller: bodyCtrl,
                      palette: widget.appState.palette,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      subCtrl.dispose();
      titleCtrl.dispose();
      bodyCtrl.dispose();
    }
  }

  void _openFeedActionsMenu() {
    final palette = widget.appState.palette;
    final isSpecificSub = _subreddit != 'home' &&
        _subreddit != 'popular' &&
        _subreddit != 'all';
    final isFav = isSpecificSub && widget.appState.isFavoriteSubreddit(_subreddit);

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
            ListTile(
              leading: Icon(Icons.edit_outlined, color: palette.accent),
              title: Text(
                isSpecificSub ? 'Submit Post to r/$_subreddit' : 'Submit New Post',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _openCreatePostSheet();
              },
            ),
            if (isSpecificSub) ...[
              ListTile(
                leading: Icon(
                  isFav ? Icons.star_rounded : Icons.star_border_rounded,
                  color: isFav ? palette.accent : null,
                ),
                title: Text(
                  isFav ? 'Unfavorite r/$_subreddit' : 'Favorite r/$_subreddit',
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.appState.toggleFavoriteSubreddit(_subreddit);
                  setState(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Community Info & Rules'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openSubredditRulesSheet();
                },
              ),
            ],
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('Hide Read Posts'),
              onTap: () {
                Navigator.of(ctx).pop();
                _hideReadPostsNow();
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Refresh Feed'),
              onTap: () {
                Navigator.of(ctx).pop();
                _loadInitial();
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Settings & Morphe Tweaks'),
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SettingsScreen(appState: widget.appState),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final palette = widget.appState.palette;
        final displayTitle = _subreddit == 'home'
            ? 'Home'
            : (_subreddit == 'popular' ? 'Popular' : 'r/$_subreddit');
        final isSplitView = MediaQuery.sizeOf(context).width >= 760;

        return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBackButton && widget.backButtonLabel == null,
        centerTitle: true,
        leadingWidth: widget.showBackButton && widget.backButtonLabel != null ? 114 : null,
        leading: widget.showBackButton
            ? (widget.backButtonLabel != null
                ? InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.of(context).maybePop(),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 18,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 2),
                          Flexible(
                            child: Text(
                              widget.backButtonLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.accent,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : null)
            : IconButton(
                tooltip: widget.appState.compactPosts
                    ? 'Switch to Large Cards'
                    : 'Switch to Compact View',
                icon: Icon(
                  widget.appState.compactPosts
                      ? Icons.view_agenda_outlined
                      : Icons.view_headline_rounded,
                  size: 21,
                ),
                onPressed: () {
                  widget.appState.setCompactPosts(!widget.appState.compactPosts);
                  setState(() {});
                },
              ),
        title: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _openJumpBar,
          onDoubleTap: _handleScrollToTopOrReturn,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        displayTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 19,
                      color: palette.accent,
                    ),
                  ],
                ),
                Text(
                  formatSortSubtitle(
                    sort: _sort,
                    timeFilter: _timeFilter,
                    options: buildFeedSortOptions(isHome: _isHomeFeed),
                  ),
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.mutedText,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Sort posts & time range',
            icon: Icon(iconForRedditSort(_sort), size: 22),
            onPressed: _openSortPicker,
          ),
          IconButton(
            tooltip: 'Feed actions & New Post',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: _openFeedActionsMenu,
          ),
        ],
      ),
      body: isSplitView
          ? Row(
              children: [
                SizedBox(
                  width: 390,
                  child: RefreshIndicator(
                    onRefresh: _loadInitial,
                    child: _buildFeedList(palette, isSplitView: true),
                  ),
                ),
                VerticalDivider(width: 1, color: palette.separator),
                Expanded(
                  child: _selectedSplitPost != null
                      ? PostDetailScreen(
                          appState: widget.appState,
                          initialPost: _selectedSplitPost,
                          permalink: _selectedSplitPost!.permalink,
                          embeddedInSplitView: true,
                        )
                      : Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Image.asset(
                                  'assets/icon/athena_icon.png',
                                  width: 64,
                                  height: 64,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Select a post to read',
                                style: TextStyle(color: palette.mutedText),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            )
          : RefreshIndicator(
              onRefresh: _loadInitial,
              child: _buildFeedList(palette, isSplitView: false),
            ),
        );
      },
    );
  }

  Widget _buildFeedList(dynamic palette, {required bool isSplitView}) {
    if (_loading && _posts.isEmpty) {
      return AthenaFeedSkeleton(palette: palette);
    }
    if (_error != null && _posts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 44, color: palette.mutedText),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.mutedText),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadInitial,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final hasSubHeader = _subredditInfo != null;
    final showEndFooter =
        _reachedEnd && widget.appState.morphe.showEndOfFeedFooter;
    final headerOffset = hasSubHeader ? 1 : 0;
    final extraCount = (_loadingMore || showEndFooter) ? 1 : 0;

    return ListView.separated(
      controller: _scrollController,
      cacheExtent: 650,
      addAutomaticKeepAlives: false,
      padding: EdgeInsets.only(
        bottom: widget.appState.liquidGlassNav ? 104 : 84,
      ),
      itemCount: headerOffset + _posts.length + extraCount,
      separatorBuilder: (_, _) => Divider(
        height: 0.7,
        thickness: 0.7,
        color: palette.separator.withValues(alpha: 0.55),
      ),
      itemBuilder: (context, rawIndex) {
        if (hasSubHeader && rawIndex == 0) {
          return _buildSubredditHeaderCard(_subredditInfo!, palette);
        }
        final index = rawIndex - headerOffset;
        if (index < _posts.length && index % 3 == 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _prefetchRange(index + 1);
          });
        }
        if (index >= _posts.length) {
          if (_loadingMore) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
            child: Column(
              children: [
                Icon(Icons.check_circle_outline_rounded,
                    color: palette.accent, size: 30),
                const SizedBox(height: 8),
                Text(
                  'End of feed',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'You\'ve reached the bottom of this listing.',
                  style: TextStyle(color: palette.mutedText, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _loadInitial,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Refresh'),
                ),
              ],
            ),
          );
        }

        final post = _posts[index];
        return PostCard(
          key: ValueKey(post.id),
          post: post,
          appState: widget.appState,
          showSubreddit: _subreddit == 'home' ||
              _subreddit == 'popular' ||
              _subreddit == 'all',
          onTap: () {
            if (isSplitView) {
              setState(() => _selectedSplitPost = post);
            } else {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PostDetailScreen(
                    appState: widget.appState,
                    initialPost: post,
                    permalink: post.permalink,
                  ),
                ),
              );
            }
          },
          onTapSubreddit: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => FeedScreen(
                appState: widget.appState,
                initialSubreddit: post.subreddit,
                showBackButton: true,
              ),
            ),
          ),
          onUpvote: () => _votePost(index, 1),
          onDownvote: () => _votePost(index, -1),
          onSave: () => _toggleSave(index),
          onHide: () => _hidePost(post),
        );
      },
    );
  }

  Widget _buildSubredditHeaderCard(RedditSubreddit info, dynamic palette) {
    String fmt(int n) {
      if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
      if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
      return '$n';
    }

    final hasIcon = info.iconUrl != null && info.iconUrl!.startsWith('http');
    final hasBanner =
        info.bannerUrl != null && info.bannerUrl!.startsWith('http');

    void openMedia(String url, String title) {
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

    return Container(
      color: palette.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasBanner)
            GestureDetector(
              onTap: () => openMedia(info.bannerUrl!, 'r/${info.name} Banner'),
              child: SizedBox(
                height: 76,
                width: double.infinity,
                child: CachedNetworkImage(
                  imageUrl: info.bannerUrl!,
                  memCacheWidth: 960,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: hasIcon
                          ? () => openMedia(info.iconUrl!, 'r/${info.name}')
                          : null,
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: hasIcon
                                ? CachedNetworkImage(
                                    imageUrl: info.iconUrl!,
                                    width: 46,
                                    height: 46,
                                    memCacheWidth: 128,
                                    fit: BoxFit.cover,
                                  )
                                : Container(
                                    width: 46,
                                    height: 46,
                                    color:
                                        palette.accent.withValues(alpha: 0.16),
                                    child: Center(
                                      child: Text(
                                        info.name.isNotEmpty
                                            ? info.name[0].toUpperCase()
                                            : 'R',
                                        style: TextStyle(
                                          color: palette.accent,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 20,
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                          if (hasIcon)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: palette.bar.withValues(alpha: 0.88),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.open_in_full_rounded,
                                  size: 9,
                                  color: palette.accent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'r/${info.name}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            info.activeUsers > 0
                                ? '${fmt(info.subscribers)} members • ${fmt(info.activeUsers)} online'
                                : '${fmt(info.subscribers)} members',
                            style: TextStyle(
                              color: palette.mutedText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.appState.activeSession != null)
                      FilledButton.tonal(
                        onPressed: _togglingSub ? null : _toggleJoinSubreddit,
                        child: Text(info.userIsSubscriber ? 'Joined' : 'Join'),
                      ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Community Info & Rules',
                      icon: Icon(
                        Icons.info_outline_rounded,
                        color: palette.mutedText,
                      ),
                      onPressed: _openSubredditRulesSheet,
                    ),
                  ],
                ),
                if (info.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    info.description.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.mutedText,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
