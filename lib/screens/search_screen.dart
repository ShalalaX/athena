import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../services/subreddit_search_ranker.dart';
import '../widgets/ios_grouped_section.dart';
import '../widgets/post_card.dart';
import '../widgets/sort_sheet.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';
import 'post_detail_screen.dart';
import 'user_profile_screen.dart';

/// Search screen implementing:
/// - Infinite pagination for both **Posts** and **Subreddits** (no 25-item cap!)
/// - Google-style live debounced subreddit autocomplete with fuzzy closest-match
///   ("Best Match" / "Did you mean r/...?") suggestions
/// - Morphe's `Boost search default discovery` & `Open keyboard when entering Search`
class SearchScreen extends StatefulWidget {
  final AppState appState;

  const SearchScreen({super.key, required this.appState});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _queryCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  List<RedditSubreddit> _activeSubreddits = [];
  List<RedditSubreddit> _subResults = [];
  List<RedditPost> _postResults = [];
  bool _loadingDiscovery = false;
  bool _searching = false;
  bool _hasSearched = false;
  int _resultMode = 0; // 0 = Posts, 1 = Subreddits
  String _searchSort = 'relevance';
  String _searchTimeFilter = 'all';
  String _activeQuery = '';

  // Infinite pagination state for Posts and Subreddits
  String? _postsAfter;
  bool _postsLoadingMore = false;
  bool _postsReachedEnd = false;
  String? _subsAfter;
  bool _subsLoadingMore = false;
  bool _subsReachedEnd = false;
  RedditSubreddit? _bestSubResult;
  bool _bestSubIsTypoCorrection = false;

  // Live Google-style type-ahead autocomplete state
  Timer? _suggestDebounce;
  int _suggestEpoch = 0;
  bool _loadingSuggestions = false;
  List<RedditSubreddit> _liveSuggestions = [];
  RedditSubreddit? _liveBestMatch;
  bool _liveIsTypoCorrection = false;

  @override
  void initState() {
    super.initState();
    if (widget.appState.morphe.searchDefaultDiscovery) {
      _loadActiveSubreddits();
    }
    if (widget.appState.morphe.searchOpenKeyboardOnEntry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _queryCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String _formatMembers(int n) {
    if (n <= 0) return '';
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M members';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k members';
    return '$n members';
  }

  List<RedditSubreddit> _localSubCandidates() {
    final out = <RedditSubreddit>[..._activeSubreddits];
    final seen = out.map((s) => s.name.toLowerCase()).toSet();
    for (final name in [
      ...widget.appState.favoriteSubreddits,
      ...widget.appState.recentSubreddits,
    ]) {
      final clean = name.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        out.add(
          RedditSubreddit(
            name: clean,
            title: clean,
            description: '',
            subscribers: 0,
            over18: false,
          ),
        );
      }
    }
    return out;
  }

  void _onQueryChanged(String value) {
    _suggestDebounce?.cancel();
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      _suggestEpoch++;
      setState(() {
        _hasSearched = false;
        _liveSuggestions = [];
        _liveBestMatch = null;
        _liveIsTypoCorrection = false;
        _loadingSuggestions = false;
      });
      return;
    }

    // Switching back to typing mode shows live Google-style suggestions
    final cleanForSub = SubredditSearchRanker.normalizeQuery(trimmed);
    final localRanked = SubredditSearchRanker.rank(
      query: cleanForSub,
      candidates: _localSubCandidates(),
      favorites: widget.appState.favoriteSubreddits,
      recents: widget.appState.recentSubreddits,
    );

    setState(() {
      _hasSearched = false;
      _liveSuggestions = localRanked.ranked.take(8).toList();
      _liveBestMatch = localRanked.bestMatch;
      _liveIsTypoCorrection = localRanked.isTypoCorrection;
      _loadingSuggestions = cleanForSub.length >= 2;
    });

    if (cleanForSub.length < 2 || trimmed.toLowerCase().startsWith('u/')) {
      return;
    }

    final epoch = ++_suggestEpoch;
    _suggestDebounce = Timer(const Duration(milliseconds: 240), () async {
      try {
        var remote = await widget.appState.api.autocompleteSubreddits(
          query: cleanForSub,
          limit: 10,
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        // Fallback to subreddit search for typo/fuzzy queries where prefix
        // autocomplete returns few/zero matches (e.g. "androdapps" -> "androidapps")
        if (remote.length < 3) {
          final fallbackPage = await widget.appState.api.searchSubredditsPage(
            query: cleanForSub,
            limit: 10,
            config: widget.appState.spoofConfig,
            session: widget.appState.activeSession,
            onRefreshSession: widget.appState.refreshActiveSession,
          );
          remote = [...remote, ...fallbackPage.subreddits];
        }
        if (!mounted || epoch != _suggestEpoch) return;

        final merged = SubredditSearchRanker.rank(
          query: cleanForSub,
          candidates: [...remote, ..._localSubCandidates()],
          favorites: widget.appState.favoriteSubreddits,
          recents: widget.appState.recentSubreddits,
        );
        setState(() {
          _liveSuggestions = merged.ranked.take(12).toList();
          _liveBestMatch = merged.bestMatch;
          _liveIsTypoCorrection = merged.isTypoCorrection;
          _loadingSuggestions = false;
        });
      } catch (_) {
        if (mounted && epoch == _suggestEpoch) {
          setState(() => _loadingSuggestions = false);
        }
      }
    });
  }

  Future<void> _loadActiveSubreddits() async {
    setState(() => _loadingDiscovery = true);
    try {
      final subs = await widget.appState.api.fetchPopularSubreddits(
        limit: 20,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      if (!mounted) return;
      setState(() {
        _activeSubreddits = subs;
        _loadingDiscovery = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingDiscovery = false);
    }
  }

  Future<void> _runSearch(String raw) async {
    _suggestDebounce?.cancel();
    _suggestEpoch++;
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _hasSearched = false;
        _activeQuery = '';
        _postResults = [];
        _subResults = [];
        _postsAfter = null;
        _postsReachedEnd = false;
        _subsAfter = null;
        _subsReachedEnd = false;
        _bestSubResult = null;
        _bestSubIsTypoCorrection = false;
        _liveSuggestions = [];
        _liveBestMatch = null;
      });
      return;
    }

    // Direct Go To r/subreddit or u/username shortcuts
    if (q.toLowerCase().startsWith('u/') && !q.contains(' ')) {
      final user = q.substring(2).trim();
      if (user.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => UserProfileScreen(
              appState: widget.appState,
              username: user,
            ),
          ),
        );
        return;
      }
    }
    if (q.toLowerCase().startsWith('r/') && !q.contains(' ')) {
      final sub = q.substring(2).trim();
      if (sub.isNotEmpty) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FeedScreen(
              appState: widget.appState,
              initialSubreddit: sub,
              showBackButton: true,
            ),
          ),
        );
        return;
      }
    }

    _focusNode.unfocus();
    setState(() {
      _searching = true;
      _hasSearched = true;
      _activeQuery = q;
      _postsAfter = null;
      _postsLoadingMore = false;
      _postsReachedEnd = false;
      _subsAfter = null;
      _subsLoadingMore = false;
      _subsReachedEnd = false;
      _bestSubResult = null;
      _bestSubIsTypoCorrection = false;
    });

    try {
      final postsFuture = widget.appState.api.searchPostsPage(
        query: q,
        sort: _searchSort,
        timeFilter: _searchTimeFilter,
        limit: 30,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      final subsFuture = widget.appState.api.searchSubredditsPage(
        query: q,
        limit: 30,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      final autoFuture = widget.appState.api.autocompleteSubreddits(
        query: q,
        limit: 8,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );

      final postsPage = await postsFuture;
      final subsPage = await subsFuture;
      final autoSubs = await autoFuture;
      if (!mounted || _activeQuery != q) return;

      final rankedSubs = SubredditSearchRanker.rank(
        query: q,
        candidates: [...autoSubs, ...subsPage.subreddits],
        favorites: widget.appState.favoriteSubreddits,
        recents: widget.appState.recentSubreddits,
      );

      setState(() {
        _postResults = postsPage.posts;
        _postsAfter = postsPage.after;
        _postsReachedEnd = postsPage.after == null;
        _subResults = rankedSubs.ranked;
        _bestSubResult = rankedSubs.bestMatch;
        _bestSubIsTypoCorrection = rankedSubs.isTypoCorrection;
        _subsAfter = subsPage.after;
        _subsReachedEnd = subsPage.after == null;
        _searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _loadMorePosts() async {
    if (_postsLoadingMore ||
        _postsReachedEnd ||
        _postsAfter == null ||
        _activeQuery.isEmpty) {
      return;
    }
    final q = _activeQuery;
    setState(() => _postsLoadingMore = true);
    try {
      final page = await widget.appState.api.searchPostsPage(
        query: q,
        sort: _searchSort,
        timeFilter: _searchTimeFilter,
        limit: 30,
        after: _postsAfter,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      if (!mounted || _activeQuery != q) return;
      final existing = _postResults.map((p) => p.id).toSet();
      final next = page.posts.where((p) => existing.add(p.id)).toList();
      setState(() {
        if (next.isNotEmpty) _postResults = [..._postResults, ...next];
        _postsAfter = page.after;
        _postsReachedEnd = page.after == null || page.posts.isEmpty;
        _postsLoadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _postsLoadingMore = false);
    }
  }

  Future<void> _loadMoreSubreddits() async {
    if (_subsLoadingMore ||
        _subsReachedEnd ||
        _subsAfter == null ||
        _activeQuery.isEmpty) {
      return;
    }
    final q = _activeQuery;
    setState(() => _subsLoadingMore = true);
    try {
      final page = await widget.appState.api.searchSubredditsPage(
        query: q,
        limit: 30,
        after: _subsAfter,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      if (!mounted || _activeQuery != q) return;
      final existing = _subResults.map((s) => s.name.toLowerCase()).toSet();
      final next = page.subreddits
          .where((s) => existing.add(s.name.toLowerCase()))
          .toList();
      setState(() {
        if (next.isNotEmpty) _subResults = [..._subResults, ...next];
        _subsAfter = page.after;
        _subsReachedEnd = page.after == null || page.subreddits.isEmpty;
        _subsLoadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _subsLoadingMore = false);
    }
  }

  Future<void> _openSearchSortPicker() async {
    final picked = await showAthenaSortSheet(
      context: context,
      palette: widget.appState.palette,
      title: 'Sort Search Results',
      options: kSearchSortOptions,
      currentSort: _searchSort,
      currentTimeFilter: _searchTimeFilter,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _searchSort = picked.sort;
      _searchTimeFilter = picked.timeFilter;
    });
    if (_queryCtrl.text.trim().isNotEmpty) {
      _runSearch(_queryCtrl.text);
    }
  }

  Future<void> _voteSearchPost(int index, int dir) async {
    final p = _postResults[index];
    final current = p.likes == true ? 1 : (p.likes == false ? -1 : 0);
    final next = current == dir ? 0 : dir;
    setState(() {
      _postResults = List<RedditPost>.from(_postResults)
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
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _toggleSaveSearchPost(int index) async {
    final p = _postResults[index];
    final nextSaved = !p.saved;
    setState(() {
      _postResults = List<RedditPost>.from(_postResults)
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
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _hideSearchPost(RedditPost post) async {
    setState(() {
      _postResults = _postResults.where((item) => item.id != post.id).toList();
    });
    await widget.appState.markPostHidden(post);
  }

  void _openSubreddit(String name) {
    _focusNode.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FeedScreen(
          appState: widget.appState,
          initialSubreddit: name,
          showBackButton: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final rawQuery = _queryCtrl.text.trim();
    final showLiveSuggestions = !_hasSearched && rawQuery.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: const Text('Search'),
        actions: [
          if (_hasSearched && _resultMode == 0)
            TextButton.icon(
              onPressed: _openSearchSortPicker,
              icon: Icon(iconForRedditSort(_searchSort), size: 18),
              label: Text(
                formatSortSubtitle(
                  sort: _searchSort,
                  timeFilter: _searchTimeFilter,
                  options: kSearchSortOptions,
                ),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: TextField(
              controller: _queryCtrl,
              focusNode: _focusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              decoration: InputDecoration(
                hintText: 'Search posts, r/subreddit, or u/username...',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                suffixIcon: _queryCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _queryCtrl.clear();
                          _runSearch('');
                        },
                      )
                    : null,
              ),
              onChanged: _onQueryChanged,
            ),
          ),
          if (_hasSearched)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: IosSegmentedControl<int>(
                palette: palette,
                selected: _resultMode,
                segments: [
                  (
                    value: 0,
                    label:
                        'Posts (${_postResults.length}${!_postsReachedEnd && _postResults.isNotEmpty ? '+' : ''})',
                  ),
                  (
                    value: 1,
                    label:
                        'Subreddits (${_subResults.length}${!_subsReachedEnd && _subResults.isNotEmpty ? '+' : ''})',
                  ),
                ],
                onChanged: (next) => setState(() => _resultMode = next),
              ),
            ),
          Expanded(
            child: _searching
                ? const Center(child: CircularProgressIndicator())
                : _hasSearched
                    ? _buildSearchResults(palette)
                    : showLiveSuggestions
                        ? _buildLiveSuggestions(palette, rawQuery)
                        : _buildDefaultDiscovery(palette),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveSuggestions(dynamic palette, String rawQuery) {
    final cleanSub = SubredditSearchRanker.normalizeQuery(rawQuery);
    final isSingleToken = !rawQuery.contains(' ');
    final otherSuggestions = _liveSuggestions
        .where(
          (s) =>
              _liveBestMatch == null ||
              s.name.toLowerCase() != _liveBestMatch!.name.toLowerCase(),
        )
        .toList();

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        2,
        16,
        widget.appState.liquidGlassNav ? 104 : 24,
      ),
      children: [
        if (_liveBestMatch != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Icon(
                  _liveIsTypoCorrection
                      ? Icons.auto_fix_high_rounded
                      : Icons.stars_rounded,
                  size: 14,
                  color: palette.accent,
                ),
                const SizedBox(width: 6),
                Text(
                  _liveIsTypoCorrection
                      ? 'DID YOU MEAN'
                      : 'CLOSEST MATCH',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                    color: palette.accent,
                  ),
                ),
                if (_loadingSuggestions) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                ],
              ],
            ),
          ),
          _buildSubTile(
            _liveBestMatch!,
            palette,
            badgeText: _liveIsTypoCorrection ? 'Closest match' : 'Best match',
            highlight: true,
          ),
          const SizedBox(height: 6),
        ] else if (_loadingSuggestions) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(
                  'Finding closest communities for "$rawQuery"…',
                  style: TextStyle(color: palette.mutedText, fontSize: 13),
                ),
              ],
            ),
          ),
        ],

        // Quick Search & Jump actions
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: [
              ListTile(
                dense: true,
                leading: Icon(Icons.search_rounded, color: palette.accent),
                title: Text(
                  'Search posts & subreddits for "$rawQuery"',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                trailing: const Icon(Icons.arrow_forward_rounded, size: 18),
                onTap: () => _runSearch(rawQuery),
              ),
              if (isSingleToken && cleanSub.isNotEmpty) ...[
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: palette.separator.withValues(alpha: 0.5),
                ),
                ListTile(
                  dense: true,
                  leading: Icon(Icons.person_search_rounded,
                      color: palette.mutedText),
                  title: Text('Go to u/$cleanSub'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                  onTap: () {
                    _focusNode.unfocus();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => UserProfileScreen(
                          appState: widget.appState,
                          username: cleanSub,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),

        if (otherSuggestions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 8),
            child: Text(
              'SUGGESTED COMMUNITIES',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
                color: palette.mutedText,
              ),
            ),
          ),
          ...otherSuggestions.map((sub) => _buildSubTile(sub, palette)),
        ],
      ],
    );
  }

  Widget _buildDefaultDiscovery(dynamic palette) {
    if (!widget.appState.morphe.searchDefaultDiscovery) {
      return Center(
        child: Text(
          'Search Reddit posts or type r/subreddit to jump directly.',
          style: TextStyle(color: palette.mutedText),
        ),
      );
    }

    if (_loadingDiscovery && _activeSubreddits.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _loadActiveSubreddits,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          widget.appState.liquidGlassNav ? 104 : 24,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'ACTIVE COMMUNITIES',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
                color: palette.accent,
              ),
            ),
          ),
          ..._activeSubreddits.map((sub) => _buildSubTile(sub, palette)),
        ],
      ),
    );
  }

  Widget _buildSearchResults(dynamic palette) {
    if (_resultMode == 1) {
      if (_subResults.isEmpty) {
        return Center(
          child: Text('No matching subreddits',
              style: TextStyle(color: palette.mutedText)),
        );
      }
      return NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (!_subsLoadingMore &&
              !_subsReachedEnd &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
            _loadMoreSubreddits();
          }
          return false;
        },
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(
            16,
            4,
            16,
            widget.appState.liquidGlassNav ? 104 : 24,
          ),
          itemCount: _subResults.length + (!_subsReachedEnd ? 1 : 0),
          itemBuilder: (_, i) {
            if (i >= _subResults.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: _subsLoadingMore
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : TextButton(
                          onPressed: _loadMoreSubreddits,
                          child: const Text('Load more subreddits'),
                        ),
                ),
              );
            }
            final sub = _subResults[i];
            final isBest = i == 0 &&
                _bestSubResult != null &&
                sub.name.toLowerCase() == _bestSubResult!.name.toLowerCase();
            return _buildSubTile(
              sub,
              palette,
              badgeText: isBest
                  ? (_bestSubIsTypoCorrection ? 'Closest match' : 'Best match')
                  : null,
              highlight: isBest,
            );
          },
        ),
      );
    }

    if (_postResults.isEmpty) {
      return Center(
        child: Text('No matching posts',
            style: TextStyle(color: palette.mutedText)),
      );
    }
    return NotificationListener<ScrollNotification>(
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
        padding: EdgeInsets.only(
          bottom: widget.appState.liquidGlassNav ? 104 : 24,
        ),
        itemCount: _postResults.length + (!_postsReachedEnd ? 1 : 0),
        separatorBuilder: (_, _) => Divider(
          height: 0.7,
          thickness: 0.7,
          color: palette.separator.withValues(alpha: 0.55),
        ),
        itemBuilder: (_, i) {
          if (i >= _postResults.length) {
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
                        onPressed: _loadMorePosts,
                        child: const Text('Load more posts'),
                      ),
              ),
            );
          }
          final p = _postResults[i];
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
            onTapSubreddit: () => _openSubreddit(p.subreddit),
            onUpvote: () => _voteSearchPost(i, 1),
            onDownvote: () => _voteSearchPost(i, -1),
            onSave: () => _toggleSaveSearchPost(i),
            onHide: () => _hideSearchPost(p),
          );
        },
      ),
    );
  }

  Widget _buildSubTile(
    RedditSubreddit sub,
    dynamic palette, {
    String? badgeText,
    bool highlight = false,
  }) {
    final hasIcon = sub.iconUrl != null && sub.iconUrl!.startsWith('http');
    final membersText = _formatMembers(sub.subscribers);
    final subtitleText = sub.description.isNotEmpty
        ? (membersText.isNotEmpty
            ? '$membersText • ${sub.description}'
            : sub.description)
        : (membersText.isNotEmpty ? membersText : 'Community');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: highlight
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: palette.accent.withValues(alpha: 0.65),
                width: 1.2,
              ),
            )
          : null,
      child: ListTile(
        leading: GestureDetector(
          onTap: hasIcon
              ? () => Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute(
                      builder: (_) => MediaViewerScreen(
                        appState: widget.appState,
                        mediaUrl: sub.iconUrl!,
                        title: 'r/${sub.name}',
                      ),
                    ),
                  )
              : null,
          child: CircleAvatar(
            backgroundColor: palette.accent.withValues(alpha: 0.16),
            backgroundImage: hasIcon
                ? ResizeImage(
                    CachedNetworkImageProvider(sub.iconUrl!),
                    width: 96,
                    height: 96,
                  )
                : null,
            child: !hasIcon
                ? Text(
                    sub.name.isNotEmpty ? sub.name[0].toUpperCase() : 'R',
                    style: TextStyle(
                      color: palette.accent,
                      fontWeight: FontWeight.w800,
                    ),
                  )
                : null,
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                'r/${sub.name}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (badgeText != null) ...[
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: palette.accent,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(
          subtitleText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: palette.mutedText, fontSize: 12.5),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _openSubreddit(sub.name),
      ),
    );
  }
}
