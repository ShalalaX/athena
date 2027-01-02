import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';

/// Athena Subreddits / Communities page:
/// - Clean large header + instant inline search/go-to filter pill
/// - Grouped inset sections with vibrant rounded-square icons:
///   1. Core Feeds (Home, Popular, All, Random)
///   2. Favorites (star toggle)
///   3. Collapsible Multireddits / Custom Feeds (+ create button)
///   4. Collapsible Trending Today (Morphe)
///   5. Alphabetized A–Z Subscriptions with draggable right-edge Alphabet Scrubber Rail!
class SubscriptionsScreen extends StatefulWidget {
  final AppState appState;
  final bool embeddedInPostsTab;
  final void Function(String subreddit)? onSelectSubreddit;

  static const double kListTopPadding = 6.0;
  static const double kLetterHeaderHeight = 36.0;
  static const double kSubRowHeight = 56.0;
  static const double kHairlineHeight = 0.6;
  static const double kCardBorderOverhead = 1.2;

  /// Deterministic scroll offset for a given A–Z letter section so dragging the
  /// right-edge alphabet scrubber jumps accurately even for off-screen lazy rows.
  static double computeLetterScrollOffset({
    required double topPadding,
    required double topSectionsHeight,
    required List<String> sortedLetters,
    required Map<String, int> letterItemCounts,
    required String targetLetter,
  }) {
    var offset = topPadding + topSectionsHeight;
    for (final letter in sortedLetters) {
      if (letter == targetLetter) return offset;
      final count = letterItemCounts[letter] ?? 0;
      offset += kLetterHeaderHeight;
      if (count > 0) {
        offset += count * kSubRowHeight +
            (count - 1) * kHairlineHeight +
            kCardBorderOverhead;
      }
    }
    return offset;
  }

  const SubscriptionsScreen({
    super.key,
    required this.appState,
    this.embeddedInPostsTab = false,
    this.onSelectSubreddit,
  });

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _filterCtrl = TextEditingController();

  List<RedditSubreddit> _subscriptions = [];
  List<RedditMultireddit> _redditMultis = [];
  List<RedditSubreddit> _trending = [];
  bool _loading = true;
  bool _pickingRandom = false;
  bool _trendingExpanded = false;
  final Set<String> _expandedMultis = {};
  String _filterQuery = '';

  // Deterministic A-Z scrubber measurement keys
  final GlobalKey _topSectionsKey = GlobalKey();
  final GlobalKey _railKey = GlobalKey();
  double _cachedTopSectionsHeight = 0;
  final ValueNotifier<String?> _activeScrubLetter = ValueNotifier<String?>(null);

  bool _hasLoadedOnce = false;

  @override
  void initState() {
    super.initState();
    if (!widget.embeddedInPostsTab) {
      _hasLoadedOnce = true;
      _load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasLoadedOnce && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _hasLoadedOnce = true;
      _load();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _filterCtrl.dispose();
    _activeScrubLetter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.appState.api.fetchSubscriptions(
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchMultireddits(
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        if (widget.appState.morphe.restoreSidebarTrending)
          widget.appState.api.fetchPopularSubreddits(
            limit: widget.appState.morphe.sidebarTrendingLimit,
            config: widget.appState.spoofConfig,
            session: widget.appState.activeSession,
            onRefreshSession: widget.appState.refreshActiveSession,
          )
        else
          Future.value(<RedditSubreddit>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _subscriptions = results[0] as List<RedditSubreddit>;
        _redditMultis = results[1] as List<RedditMultireddit>;
        _trending = results[2] as List<RedditSubreddit>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openSubreddit(String name) {
    if (widget.onSelectSubreddit != null) {
      widget.onSelectSubreddit!(name);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FeedScreen(
          appState: widget.appState,
          initialSubreddit: name,
          showBackButton: true,
          backButtonLabel: 'Subreddits',
        ),
      ),
    );
  }

  Future<void> _openRandom() async {
    if (_pickingRandom) return;
    setState(() => _pickingRandom = true);
    final picked = await widget.appState.api.randomSubreddit.pick(
      searchFn: (query) => widget.appState.api.searchSubreddits(
        query: query,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      ),
    );
    if (!mounted) return;
    setState(() => _pickingRandom = false);
    if (picked != null) {
      _openSubreddit(picked);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not resolve a random subreddit.')),
      );
    }
  }

  Future<void> _openCreateMultiredditDialog() async {
    final nameCtrl = TextEditingController();
    final subsCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Custom Feed / Multireddit'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. Tech News',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: subsCtrl,
              decoration: const InputDecoration(
                labelText: 'Subreddits (comma separated)',
                hintText: 'Android, FlutterDev, technology',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final subs = subsCtrl.text
                  .split(RegExp(r'[,\s+]+'))
                  .where((s) => s.trim().isNotEmpty)
                  .toList();
              await widget.appState.addCustomMultireddit(
                name: nameCtrl.text,
                subreddits: subs,
              );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  Map<String, List<RedditSubreddit>> _groupAlphabetically(
    List<RedditSubreddit> list,
  ) {
    final grouped = <String, List<RedditSubreddit>>{};
    for (final sub in list) {
      final first = sub.name.isNotEmpty ? sub.name[0].toUpperCase() : '#';
      final code = first.codeUnitAt(0);
      final key = (code >= 65 && code <= 90) ? first : '#';
      grouped.putIfAbsent(key, () => []).add(sub);
    }
    return grouped;
  }

  void _measureTopSectionsHeight() {
    final box = _topSectionsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height > 0) {
      _cachedTopSectionsHeight = box.size.height;
    }
  }

  void _jumpToLetter(
    String letter,
    List<String> sortedLetters,
    Map<String, List<RedditSubreddit>> groupedSubs,
  ) {
    if (_activeScrubLetter.value != letter) {
      HapticFeedback.selectionClick();
      _activeScrubLetter.value = letter;
    }
    if (!_scrollController.hasClients) return;
    _measureTopSectionsHeight();

    final counts = <String, int>{
      for (final entry in groupedSubs.entries) entry.key: entry.value.length,
    };
    final rawOffset = SubscriptionsScreen.computeLetterScrollOffset(
      topPadding: SubscriptionsScreen.kListTopPadding,
      topSectionsHeight: _cachedTopSectionsHeight,
      sortedLetters: sortedLetters,
      letterItemCounts: counts,
      targetLetter: letter,
    );
    final maxScroll = _scrollController.position.maxScrollExtent;
    final clamped = rawOffset.clamp(0.0, maxScroll);
    _scrollController.jumpTo(clamped);
  }

  void _handleRailPointer(
    Offset globalPosition,
    List<String> sortedLetters,
    Map<String, List<RedditSubreddit>> groupedSubs,
  ) {
    if (sortedLetters.isEmpty) return;
    final box = _railKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPosition);
    const verticalPad = 6.0;
    final usableHeight = (box.size.height - verticalPad * 2).clamp(1.0, 10000.0);
    final fraction = ((local.dy - verticalPad) / usableHeight).clamp(0.0, 0.9999);
    final idx = (fraction * sortedLetters.length)
        .floor()
        .clamp(0, sortedLetters.length - 1);
    _jumpToLetter(sortedLetters[idx], sortedLetters, groupedSubs);
  }

  void _openIconViewer(String url, String title) {
    Navigator.of(context, rootNavigator: true).push(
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
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final palette = widget.appState.palette;
        final q = _filterQuery.trim().toLowerCase().replaceFirst(RegExp(r'^r/'), '');

        final favorites = widget.appState.favoriteSubreddits
            .where((s) => q.isEmpty || s.toLowerCase().contains(q))
            .toList();

        final allMultis = [
          ..._redditMultis,
          ...widget.appState.customMultireddits,
        ].where((m) {
          if (q.isEmpty) return true;
          return m.displayName.toLowerCase().contains(q) ||
              m.subreddits.any((s) => s.toLowerCase().contains(q));
        }).toList();

        final filteredSubs = _subscriptions
            .where((s) => q.isEmpty || s.name.toLowerCase().contains(q))
            .toList();

        final groupedSubs = _groupAlphabetically(filteredSubs);
        final sortedLetters = groupedSubs.keys.toList()
          ..sort((a, b) {
            if (a == '#') return 1;
            if (b == '#') return -1;
            return a.compareTo(b);
          });

        if (ModalRoute.of(context)?.isCurrent ?? true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _measureTopSectionsHeight();
          });
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'Subreddits',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            actions: [
              IconButton(
                tooltip: 'New Multireddit',
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: _openCreateMultiredditDialog,
              ),
              IconButton(
                tooltip: 'Refresh subscriptions',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _load,
              ),
            ],
          ),
          body: Stack(
            children: [
              RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  controller: _scrollController,
                  padding: EdgeInsets.fromLTRB(
                    14,
                    SubscriptionsScreen.kListTopPadding,
                    sortedLetters.length > 3 ? 30 : 14,
                    widget.appState.liquidGlassNav ? 104 : 32,
                  ),
                  children: [
                    // Top sections wrapped so their exact height can be measured
                    // for deterministic A-Z scrubber jumps even when scrolled offscreen.
                    Column(
                      key: _topSectionsKey,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Inline Search & Go-To Pill
                        TextField(
                          controller: _filterCtrl,
                          textInputAction: TextInputAction.go,
                          decoration: InputDecoration(
                            hintText: 'Filter subreddits or go to r/...',
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 20),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: palette.separator.withValues(alpha: 0.6),
                              ),
                            ),
                            suffixIcon: _filterQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded,
                                        size: 18),
                                    onPressed: () {
                                      _filterCtrl.clear();
                                      setState(() => _filterQuery = '');
                                    },
                                  )
                                : null,
                          ),
                          onChanged: (v) => setState(() => _filterQuery = v),
                          onSubmitted: (v) {
                            final clean =
                                v.trim().replaceFirst(RegExp(r'^r/'), '');
                            if (clean.isNotEmpty) _openSubreddit(clean);
                          },
                        ),

                        // Instant Go To r/<query> row when typing
                        if (q.isNotEmpty && !q.contains(' ')) ...[
                          const SizedBox(height: 10),
                          _groupedContainer(
                            palette,
                            children: [
                              ListTile(
                                dense: true,
                                leading: _badgeIcon(
                                  Icons.arrow_forward_rounded,
                                  palette.accent,
                                ),
                                title: Text(
                                  'Go to r/$q',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700),
                                ),
                                trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18),
                                onTap: () => _openSubreddit(q),
                              ),
                            ],
                          ),
                        ],

                        // 1. PINNED CORE FEEDS (grouped inset block)
                        if (q.isEmpty) ...[
                          _sectionTitle('FEEDS', palette),
                          _groupedContainer(
                            palette,
                            children: [
                              _feedRow(
                                icon: Icons.home_rounded,
                                color: const Color(0xFF3B9EFF),
                                title: 'Home',
                                subtitle: 'Posts from your subscriptions',
                                onTap: () => _openSubreddit('home'),
                              ),
                              _hairline(palette),
                              _feedRow(
                                icon: Icons.local_fire_department_rounded,
                                color: const Color(0xFFFF6B35),
                                title: 'Popular',
                                subtitle: 'Most active posts on Reddit',
                                onTap: () => _openSubreddit('popular'),
                              ),
                              _hairline(palette),
                              _feedRow(
                                icon: Icons.public_rounded,
                                color: const Color(0xFF34C759),
                                title: 'All',
                                subtitle: 'Every public subreddit',
                                onTap: () => _openSubreddit('all'),
                              ),
                              if (widget
                                  .appState.morphe.fixRandomSubreddit) ...[
                                _hairline(palette),
                                ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 2,
                                  ),
                                  leading: _pickingRandom
                                      ? const SizedBox(
                                          width: 32,
                                          height: 32,
                                          child: Padding(
                                            padding: EdgeInsets.all(6),
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2),
                                          ),
                                        )
                                      : _badgeIcon(
                                          Icons.shuffle_rounded,
                                          const Color(0xFF9B6BFF),
                                        ),
                                  title: const Text(
                                    'Random',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                    ),
                                  ),
                                  subtitle: Text(
                                    'Active non-NSFW discovery',
                                    style: TextStyle(
                                      color: palette.mutedText,
                                      fontSize: 12,
                                    ),
                                  ),
                                  trailing: Icon(
                                    Icons.chevron_right_rounded,
                                    size: 19,
                                    color: palette.mutedText,
                                  ),
                                  onTap: _openRandom,
                                ),
                              ],
                            ],
                          ),
                        ],

                        // 2. FAVORITES
                        if (favorites.isNotEmpty) ...[
                          _sectionTitle('FAVORITES', palette),
                          _groupedContainer(
                            palette,
                            children: [
                              for (var i = 0; i < favorites.length; i++) ...[
                                if (i > 0) _hairline(palette),
                                ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 1,
                                  ),
                                  leading: _badgeIcon(
                                    Icons.star_rounded,
                                    const Color(0xFFF5B841),
                                  ),
                                  title: Text(
                                    favorites[i],
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                                  trailing: IconButton(
                                    visualDensity: VisualDensity.compact,
                                    tooltip: 'Unfavorite',
                                    icon: const Icon(
                                      Icons.star_rounded,
                                      size: 20,
                                      color: Color(0xFFF5B841),
                                    ),
                                    onPressed: () => widget.appState
                                        .toggleFavoriteSubreddit(favorites[i]),
                                  ),
                                  onTap: () => _openSubreddit(favorites[i]),
                                ),
                              ],
                            ],
                          ),
                        ],

                        // 3. MULTIREDDITS / CUSTOM FEEDS (Collapsible)
                        _sectionTitle(
                          'MULTIREDDITS',
                          palette,
                          actionLabel: '+ New',
                          onAction: _openCreateMultiredditDialog,
                        ),
                        if (allMultis.isEmpty)
                          _groupedContainer(
                            palette,
                            children: [
                              ListTile(
                                dense: true,
                                leading: _badgeIcon(
                                  Icons.folder_special_rounded,
                                  const Color(0xFF5AC8FA),
                                ),
                                title: Text(
                                  'Group subreddits into custom feeds',
                                  style: TextStyle(
                                    color: palette.mutedText,
                                    fontSize: 13.5,
                                  ),
                                ),
                                trailing: TextButton(
                                  onPressed: _openCreateMultiredditDialog,
                                  child: const Text('Create'),
                                ),
                              ),
                            ],
                          )
                        else
                          _groupedContainer(
                            palette,
                            children: [
                              for (var i = 0; i < allMultis.length; i++) ...[
                                if (i > 0) _hairline(palette),
                                _buildMultiredditTile(allMultis[i], palette),
                              ],
                            ],
                          ),

                        // 4. TRENDING TODAY (Collapsible Morphe section)
                        if (widget.appState.morphe.restoreSidebarTrending &&
                            _trending.isNotEmpty &&
                            q.isEmpty) ...[
                          _sectionTitle(
                            'TRENDING TODAY',
                            palette,
                            actionLabel: _trendingExpanded ? 'Hide' : 'Show',
                            onAction: () => setState(
                                () => _trendingExpanded = !_trendingExpanded),
                          ),
                          if (_trendingExpanded)
                            _groupedContainer(
                              palette,
                              children: [
                                for (var i = 0; i < _trending.length; i++) ...[
                                  if (i > 0) _hairline(palette),
                                  _buildSubredditRow(_trending[i], palette),
                                ],
                              ],
                            ),
                        ],
                      ],
                    ),

                    // 5. ALPHABETIZED A–Z SUBSCRIPTIONS
                    if (_loading && _subscriptions.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(28),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (sortedLetters.isEmpty) ...[
                      _sectionTitle('SUBSCRIPTIONS', palette),
                      _groupedContainer(
                        palette,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              widget.appState.activeSession == null
                                  ? 'Sign in with Spoof Client to sync all your Reddit subscriptions & multireddits.'
                                  : 'No matching subreddits found.',
                              style: TextStyle(color: palette.mutedText),
                            ),
                          ),
                        ],
                      ),
                    ] else
                      for (final letter in sortedLetters) ...[
                        SizedBox(
                          height: SubscriptionsScreen.kLetterHeaderHeight,
                          child: Align(
                            alignment: Alignment.bottomLeft,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                              child: Text(
                                letter,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: palette.accent,
                                ),
                              ),
                            ),
                          ),
                        ),
                        _groupedContainer(
                          palette,
                          children: [
                            for (var i = 0;
                                i < groupedSubs[letter]!.length;
                                i++) ...[
                              if (i > 0) _hairline(palette),
                              _buildSubredditRow(
                                groupedSubs[letter]![i],
                                palette,
                                fixedHeight: SubscriptionsScreen.kSubRowHeight,
                              ),
                            ],
                          ],
                        ),
                      ],
                  ],
                ),
              ),

              // Right-Edge Draggable A–Z Alphabet Scrubber Rail
              if (sortedLetters.length > 3)
                Positioned(
                  right: 3,
                  top: 76,
                  bottom: widget.appState.liquidGlassNav ? 96 : 24,
                  child: Center(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) => _handleRailPointer(
                        details.globalPosition,
                        sortedLetters,
                        groupedSubs,
                      ),
                      onTapUp: (_) => Future.delayed(
                        const Duration(milliseconds: 280),
                        () {
                          if (mounted) {
                            _activeScrubLetter.value = null;
                          }
                        },
                      ),
                      onVerticalDragDown: (details) => _handleRailPointer(
                        details.globalPosition,
                        sortedLetters,
                        groupedSubs,
                      ),
                      onVerticalDragStart: (details) => _handleRailPointer(
                        details.globalPosition,
                        sortedLetters,
                        groupedSubs,
                      ),
                      onVerticalDragUpdate: (details) => _handleRailPointer(
                        details.globalPosition,
                        sortedLetters,
                        groupedSubs,
                      ),
                      onVerticalDragEnd: (_) =>
                          _activeScrubLetter.value = null,
                      onVerticalDragCancel: () =>
                          _activeScrubLetter.value = null,
                      child: ValueListenableBuilder<String?>(
                        valueListenable: _activeScrubLetter,
                        builder: (_, activeLetter, _) => Container(
                          key: _railKey,
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.bar.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: sortedLetters
                                .map(
                                  (letter) => SizedBox(
                                    height: 16,
                                    width: 16,
                                    child: Center(
                                      child: Text(
                                        letter,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: activeLetter == letter
                                              ? palette.accent
                                              : palette.mutedText,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // Floating Glass Letter HUD while scrubbing A-Z rail (zero list rebuilds!)
              ValueListenableBuilder<String?>(
                valueListenable: _activeScrubLetter,
                builder: (_, activeLetter, _) {
                  if (activeLetter == null) return const SizedBox.shrink();
                  return Center(
                    child: Container(
                      width: 66,
                      height: 66,
                      decoration: BoxDecoration(
                        color: palette.elevated.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: palette.accent.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          activeLetter,
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMultiredditTile(RedditMultireddit multi, dynamic palette) {
    final isExpanded = _expandedMultis.contains(multi.name);
    return Column(
      children: [
        ListTile(
          dense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          leading: _badgeIcon(
            Icons.layers_rounded,
            const Color(0xFF5AC8FA),
          ),
          title: Text(
            multi.displayName,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          subtitle: Text(
            '${multi.subreddits.length} communities',
            style: TextStyle(color: palette.mutedText, fontSize: 12),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (multi.isLocal)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Delete custom feed',
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 18, color: palette.mutedText),
                  onPressed: () =>
                      widget.appState.removeCustomMultireddit(multi.name),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: isExpanded ? 'Collapse' : 'Expand communities',
                icon: Icon(
                  isExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: palette.mutedText,
                ),
                onPressed: () {
                  setState(() {
                    if (isExpanded) {
                      _expandedMultis.remove(multi.name);
                    } else {
                      _expandedMultis.add(multi.name);
                    }
                  });
                },
              ),
            ],
          ),
          onTap: () {
            if (multi.combinedSubreddit.isNotEmpty) {
              _openSubreddit(multi.combinedSubreddit);
            }
          },
        ),
        if (isExpanded)
          for (final sub in multi.subreddits)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 56, right: 16),
              title: Text(
                'r/$sub',
                style: TextStyle(
                  color: palette.mutedText,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              trailing: Icon(Icons.chevron_right_rounded,
                  size: 16, color: palette.mutedText),
              onTap: () => _openSubreddit(sub),
            ),
      ],
    );
  }

  Widget _buildSubredditRow(
    RedditSubreddit sub,
    dynamic palette, {
    double? fixedHeight,
  }) {
    final isFav = widget.appState.isFavoriteSubreddit(sub.name);
    final hasIcon = sub.iconUrl != null && sub.iconUrl!.startsWith('http');
    final tile = ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
      leading: GestureDetector(
        onTap: hasIcon
            ? () => _openIconViewer(sub.iconUrl!, 'r/${sub.name}')
            : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: hasIcon
              ? CachedNetworkImage(
                  imageUrl: sub.iconUrl!,
                  width: 32,
                  height: 32,
                  memCacheWidth: 72,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => _subFallbackAvatar(sub.name, palette),
                )
              : _subFallbackAvatar(sub.name, palette),
        ),
      ),
      title: Text(
        sub.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
      subtitle: sub.subscribers > 0
          ? Text(
              '${_formatCount(sub.subscribers)} members',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.mutedText, fontSize: 11.5),
            )
          : null,
      trailing: IconButton(
        visualDensity: VisualDensity.compact,
        icon: Icon(
          isFav ? Icons.star_rounded : Icons.star_border_rounded,
          size: 20,
          color: isFav ? const Color(0xFFF5B841) : palette.mutedText,
        ),
        onPressed: () => widget.appState.toggleFavoriteSubreddit(sub.name),
      ),
      onTap: () => _openSubreddit(sub.name),
    );
    if (fixedHeight != null) {
      return SizedBox(
        height: fixedHeight,
        child: Center(child: tile),
      );
    }
    return tile;
  }

  Widget _subFallbackAvatar(String name, dynamic palette) {
    return Container(
      width: 32,
      height: 32,
      color: palette.accent.withValues(alpha: 0.16),
      child: Center(
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : 'R',
          style: TextStyle(
            color: palette.accent,
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  Widget _feedRow({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final palette = widget.appState.palette;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      leading: _badgeIcon(icon, color),
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: palette.mutedText, fontSize: 12),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 19,
        color: palette.mutedText,
      ),
      onTap: onTap,
    );
  }

  Widget _badgeIcon(IconData icon, Color color) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, color: color, size: 19),
    );
  }

  Widget _groupedContainer(
    dynamic palette, {
    required List<Widget> children,
  }) {
    return Material(
      color: palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: palette.separator.withValues(alpha: 0.5),
          width: 0.6,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _hairline(dynamic palette) => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: 58,
        color: palette.separator.withValues(alpha: 0.55),
      );

  Widget _sectionTitle(
    String title,
    dynamic palette, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 18, 4, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: palette.mutedText,
            ),
          ),
          const Spacer(),
          if (actionLabel != null && onAction != null)
            GestureDetector(
              onTap: onAction,
              child: Text(
                actionLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: palette.accent,
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }
}
