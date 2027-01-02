import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/post_card.dart';
import '../widgets/sort_sheet.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';
import 'post_detail_screen.dart';
import 'user_profile_screen.dart';

/// Search screen implementing Morphe's:
/// - `Boost search default discovery` (opens right away on active subreddits)
/// - `Open keyboard when entering Search` (opt-in autofocus)
/// - `Add Boost Search bottom navigation` (lives inside unified 5-tab shell)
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
    _queryCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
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
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _hasSearched = false;
        _postResults = [];
        _subResults = [];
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

    setState(() {
      _searching = true;
      _hasSearched = true;
    });

    try {
      final results = await Future.wait([
        widget.appState.api.searchPosts(
          query: q,
          sort: _searchSort,
          timeFilter: _searchTimeFilter,
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.searchSubreddits(
          query: q,
          config: widget.appState.spoofConfig,
          session: widget.appState.activeSession,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _postResults = results[0] as List<RedditPost>;
        _subResults = results[1] as List<RedditSubreddit>;
        _searching = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searching = false);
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

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Search'),
        actions: [
          if (_hasSearched && _resultMode == 0)
            TextButton.icon(
              onPressed: _openSearchSortPicker,
              icon: const Icon(Icons.sort_rounded, size: 18),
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
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (_hasSearched)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text('Posts (${_postResults.length})'),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('Subreddits (${_subResults.length})'),
                  ),
                ],
                selected: {_resultMode},
                onSelectionChanged: (s) => setState(() => _resultMode = s.first),
              ),
            ),
          Expanded(
            child: _searching
                ? const Center(child: CircularProgressIndicator())
                : _hasSearched
                    ? _buildSearchResults(palette)
                    : _buildDefaultDiscovery(palette),
          ),
        ],
      ),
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
      return ListView.builder(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          widget.appState.liquidGlassNav ? 104 : 24,
        ),
        itemCount: _subResults.length,
        itemBuilder: (_, i) => _buildSubTile(_subResults[i], palette),
      );
    }

    if (_postResults.isEmpty) {
      return Center(
        child: Text('No matching posts',
            style: TextStyle(color: palette.mutedText)),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.only(
        bottom: widget.appState.liquidGlassNav ? 104 : 24,
      ),
      itemCount: _postResults.length,
      separatorBuilder: (_, _) => Divider(
        height: 0.7,
        thickness: 0.7,
        color: palette.separator.withValues(alpha: 0.55),
      ),
      itemBuilder: (_, i) {
        final p = _postResults[i];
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
          onUpvote: () => _voteSearchPost(i, 1),
          onDownvote: () => _voteSearchPost(i, -1),
          onSave: () => _toggleSaveSearchPost(i),
          onHide: () => _hideSearchPost(p),
        );
      },
    );
  }

  Widget _buildSubTile(RedditSubreddit sub, dynamic palette) {
    final hasIcon = sub.iconUrl != null && sub.iconUrl!.startsWith('http');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: GestureDetector(
          onTap: hasIcon
              ? () => Navigator.of(context).push(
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
        title: Text(
          'r/${sub.name}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          sub.description.isNotEmpty
              ? sub.description
              : '${sub.subscribers} members',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: palette.mutedText, fontSize: 12.5),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FeedScreen(
              appState: widget.appState,
              initialSubreddit: sub.name,
              showBackButton: true,
            ),
          ),
        ),
      ),
    );
  }
}
