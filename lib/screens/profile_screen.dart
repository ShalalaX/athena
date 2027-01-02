import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/athena_shimmer.dart';
import '../widgets/comment_tile.dart';
import '../widgets/ios_grouped_section.dart';
import '../widgets/post_card.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';
import 'post_detail_screen.dart';
import 'spoof_client_setup_screen.dart';
import 'user_profile_screen.dart';

/// iOS-style Account Overview screen (Tab 3):
/// - Top-left `Accounts` switcher button + centered username header
/// - Clean profile card with clickable avatar & karma summary
/// - Inset grouped navigation rows (Posts, Comments, Saved, Upvoted, Downvoted,
///   Hidden, Recently Read) that load each section **lazily on demand** instead
///   of firing 6 concurrent API requests on tab open!
/// - Quick links to Native Removed/Hidden Scanner & Wayback Machine archives.
class ProfileScreen extends StatefulWidget {
  final AppState appState;

  const ProfileScreen({super.key, required this.appState});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _formatNumber(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }

  void _openSection(String title, _AccountSectionKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _AccountSectionDetailScreen(
          appState: widget.appState,
          title: title,
          kind: kind,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final state = widget.appState;
        final palette = state.palette;
        final session = state.activeSession;
        final hideObsolete = state.morphe.removeObsoleteProfileTabs;
        final hasIconUrl =
            session?.iconUrl != null && session!.iconUrl!.startsWith('http');

        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            leadingWidth: 96,
            leading: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SpoofClientSetupScreen(
                    appState: state,
                    isStandaloneSettings: true,
                  ),
                ),
              ),
              child: Text(
                'Accounts',
                style: TextStyle(
                  color: palette.accent,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            title: Text(
              session != null && !state.hideUsername
                  ? session.username
                  : 'Account',
            ),
          ),
          body: ListView(
            padding: EdgeInsets.only(
              top: 12,
              bottom: state.liquidGlassNav ? 104 : 32,
            ),
            children: [
              // Account Overview Card
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: palette.card,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: palette.separator.withValues(alpha: 0.5),
                      width: 0.5,
                    ),
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: hasIconUrl
                            ? () => Navigator.of(context, rootNavigator: true)
                                    .push(
                                  MaterialPageRoute(
                                    builder: (_) => MediaViewerScreen(
                                      appState: state,
                                      mediaUrl: session.iconUrl!,
                                      title: state.hideUsername
                                          ? 'Account Avatar'
                                          : 'u/${session.username}',
                                    ),
                                  ),
                                )
                            : null,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(28),
                          child: hasIconUrl
                              ? CachedNetworkImage(
                                  imageUrl: session.iconUrl!,
                                  width: 56,
                                  height: 56,
                                  memCacheWidth: 140,
                                  memCacheHeight: 140,
                                  fadeOutDuration: Duration.zero,
                                  fit: BoxFit.cover,
                                )
                              : Image.asset(
                                  'assets/icon/athena_icon.png',
                                  width: 56,
                                  height: 56,
                                  filterQuality: FilterQuality.none,
                                  fit: BoxFit.cover,
                                ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              session != null
                                  ? (state.hideUsername
                                      ? 'Account'
                                      : 'u/${session.username}')
                                  : 'Browsing Anonymously',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              session != null
                                  ? '${_formatNumber(session.totalKarma)} Karma • ${state.hideUsername ? 'Username hidden' : 'Spoof Client OAuth'}'
                                  : 'Sign in with Spoof Client to sync posts, saved & inbox',
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              if (session == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SpoofClientSetupScreen(
                          appState: state,
                          isStandaloneSettings: true,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.vpn_key_rounded),
                    label: const Text('Sign In with Spoof Client'),
                  ),
                ),

              // Main Profile Navigation Rows (lazy-loaded on tap!)
              IosGroupedSection(
                palette: palette,
                header: 'Profile',
                children: [
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.article_rounded,
                    iconColor: const Color(0xFF0A84FF),
                    title: 'Posts',
                    onTap: session != null
                        ? () => _openSection('Posts', _AccountSectionKind.submitted)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.chat_bubble_rounded,
                    iconColor: const Color(0xFF30D158),
                    title: 'Comments',
                    onTap: session != null
                        ? () => _openSection('Comments', _AccountSectionKind.comments)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.bookmark_rounded,
                    iconColor: const Color(0xFF34C759),
                    title: 'Saved',
                    onTap: session != null
                        ? () => _openSection('Saved', _AccountSectionKind.saved)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.arrow_upward_rounded,
                    iconColor: const Color(0xFFFF6B35),
                    title: 'Upvoted',
                    onTap: session != null
                        ? () => _openSection('Upvoted', _AccountSectionKind.upvoted)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.arrow_downward_rounded,
                    iconColor: const Color(0xFF5E5CE6),
                    title: 'Downvoted',
                    onTap: session != null
                        ? () => _openSection('Downvoted', _AccountSectionKind.downvoted)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.visibility_off_rounded,
                    iconColor: const Color(0xFF8E8E93),
                    title: 'Hidden',
                    onTap: session != null
                        ? () => _openSection('Hidden', _AccountSectionKind.hidden)
                        : null,
                    trailingText: session == null ? 'Sign in' : null,
                  ),
                  IosSettingsRow(
                    palette: palette,
                    icon: Icons.history_rounded,
                    iconColor: const Color(0xFFFF9F0A),
                    title: 'Recently Read',
                    trailingText: state.recentlyReadPosts.isNotEmpty
                        ? '${state.recentlyReadPosts.length}'
                        : null,
                    onTap: () =>
                        _openSection('Recently Read', _AccountSectionKind.recent),
                  ),
                  if (!hideObsolete) ...[
                    IosSettingsRow(
                      palette: palette,
                      icon: Icons.workspace_premium_rounded,
                      iconColor: const Color(0xFFFFD60A),
                      title: 'Gilded',
                      trailingText: 'Legacy',
                      showChevron: false,
                    ),
                    IosSettingsRow(
                      palette: palette,
                      icon: Icons.people_rounded,
                      iconColor: const Color(0xFF5AC8FA),
                      title: 'Friends',
                      trailingText: 'Legacy',
                      showChevron: false,
                    ),
                  ],
                ],
              ),

              if (session != null)
                IosGroupedSection(
                  palette: palette,
                  header: 'Archives & Profile Tools',
                  children: [
                    IosSettingsRow(
                      palette: palette,
                      icon: Icons.person_search_rounded,
                      iconColor: const Color(0xFF64D2FF),
                      title: 'View Full Public Profile',
                      subtitle: 'Media grid, links, removed scanner & Wayback',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => UserProfileScreen(
                            appState: state,
                            username: session.username,
                          ),
                        ),
                      ),
                    ),
                    IosSettingsRow(
                      palette: palette,
                      icon: Icons.restore_page_rounded,
                      iconColor: const Color(0xFFBF5AF2),
                      title: 'Removed & Hidden Check',
                      subtitle: 'Arctic Shift + Reddit OAuth /api/info hydration',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => UserProfileScreen(
                            appState: state,
                            username: session.username,
                            initialTabIndex: UserProfileScreen.kTabRemoved,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

enum _AccountSectionKind {
  submitted,
  comments,
  saved,
  upvoted,
  downvoted,
  hidden,
  recent,
}

class _AccountSectionDetailScreen extends StatefulWidget {
  final AppState appState;
  final String title;
  final _AccountSectionKind kind;

  const _AccountSectionDetailScreen({
    required this.appState,
    required this.title,
    required this.kind,
  });

  @override
  State<_AccountSectionDetailScreen> createState() =>
      _AccountSectionDetailScreenState();
}

class _AccountSectionDetailScreenState
    extends State<_AccountSectionDetailScreen> {
  List<RedditPost> _posts = [];
  List<RedditComment> _comments = [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _reachedEnd = false;
  String? _after;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.kind != _AccountSectionKind.recent) {
      _load();
    }
  }

  Future<void> _load() async {
    final session = widget.appState.activeSession;
    if (session == null) return;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _reachedEnd = false;
      _after = null;
      _error = null;
    });
    try {
      if (widget.kind == _AccountSectionKind.comments) {
        final page = await widget.appState.api.fetchUserCommentsPage(
          username: session.username,
          limit: 50,
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        if (!mounted) return;
        setState(() {
          _comments = page.comments;
          _after = page.after;
          _reachedEnd = page.after == null;
          _loading = false;
        });
      } else {
        final page = await widget.appState.api.fetchUserPostsPage(
          username: session.username,
          section: widget.kind.name,
          limit: 50,
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        if (!mounted) return;
        setState(() {
          _posts = page.posts;
          _after = page.after;
          _reachedEnd = page.after == null;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _loadMore() async {
    final session = widget.appState.activeSession;
    if (session == null || _loadingMore || _reachedEnd || _after == null) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      if (widget.kind == _AccountSectionKind.comments) {
        final page = await widget.appState.api.fetchUserCommentsPage(
          username: session.username,
          limit: 50,
          after: _after,
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        if (!mounted) return;
        final existing = _comments.map((c) => c.id).toSet();
        final next = page.comments.where((c) => existing.add(c.id)).toList();
        setState(() {
          if (next.isNotEmpty) _comments = [..._comments, ...next];
          _after = page.after;
          _reachedEnd = page.after == null || page.comments.isEmpty;
          _loadingMore = false;
        });
      } else {
        final page = await widget.appState.api.fetchUserPostsPage(
          username: session.username,
          section: widget.kind.name,
          limit: 50,
          after: _after,
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        );
        if (!mounted) return;
        final existing = _posts.map((p) => p.id).toSet();
        final next = page.posts.where((p) => existing.add(p.id)).toList();
        setState(() {
          if (next.isNotEmpty) _posts = [..._posts, ...next];
          _after = page.after;
          _reachedEnd = page.after == null || page.posts.isEmpty;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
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
      setState(() {
        _posts = List<RedditPost>.from(_posts)..[index] = p;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _toggleSavePost(int index) async {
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
      setState(() {
        _posts = List<RedditPost>.from(_posts)..[index] = p;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _hidePost(RedditPost post) async {
    setState(() {
      _posts = _posts.where((x) => x.id != post.id).toList();
    });
    await widget.appState.markPostHidden(post);
  }

  Future<void> _voteComment(int index, int dir) async {
    final c = _comments[index];
    final current = c.likes == true ? 1 : (c.likes == false ? -1 : 0);
    final next = current == dir ? 0 : dir;
    setState(() {
      _comments = List<RedditComment>.from(_comments)
        ..[index] = c.copyWith(
          likes: next == 1 ? true : (next == -1 ? false : null),
          clearLikes: next == 0,
          score: c.score + (next - current),
        );
    });
    try {
      await widget.appState.api.vote(
        fullname: c.fullname,
        dir: next,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _comments = List<RedditComment>.from(_comments)..[index] = c;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final palette = widget.appState.palette;
        return Scaffold(
          appBar: AppBar(title: Text(widget.title)),
          body: _buildBody(palette),
        );
      },
    );
  }

  Widget _buildBody(dynamic palette) {
    if (widget.kind == _AccountSectionKind.recent) {
      final recent = widget.appState.recentlyReadPosts;
      if (recent.isEmpty) {
        return Center(
          child: Text(
            'No recently read posts yet.',
            style: TextStyle(color: palette.mutedText),
          ),
        );
      }
      return ListView.separated(
        addAutomaticKeepAlives: false,
        itemCount: recent.length,
        separatorBuilder: (_, _) => Divider(
          height: 0.5,
          thickness: 0.5,
          color: palette.separator.withValues(alpha: 0.55),
        ),
        itemBuilder: (_, i) {
          final item = recent[i];
          return ListTile(
            title: Text(
              (item['title'] as String?) ?? 'Post',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
            ),
            subtitle: Text(
              'r/${item['subreddit'] ?? ''} • u/${item['author'] ?? ''}',
              style: TextStyle(color: palette.mutedText, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: () {
              final permalink = (item['permalink'] as String?) ?? '';
              if (permalink.isEmpty) return;
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PostDetailScreen(
                    appState: widget.appState,
                    permalink: permalink,
                  ),
                ),
              );
            },
          );
        },
      );
    }

    if (_loading && _posts.isEmpty && _comments.isEmpty) {
      return AthenaFeedSkeleton(palette: palette, count: 4);
    }

    if (_error != null && _posts.isEmpty && _comments.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    if (widget.kind == _AccountSectionKind.comments) {
      if (_comments.isEmpty) {
        return Center(
          child: Text(
            'No comments found.',
            style: TextStyle(color: palette.mutedText),
          ),
        );
      }
      return RefreshIndicator(
        onRefresh: _load,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (!_loadingMore &&
                !_reachedEnd &&
                n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
              _loadMore();
            }
            return false;
          },
          child: ListView.separated(
            addAutomaticKeepAlives: false,
            cacheExtent: 550,
            itemCount: _comments.length + (!_reachedEnd ? 1 : 0),
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              if (i >= _comments.length) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: _loadingMore
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : TextButton(
                            onPressed: _loadMore,
                            child: const Text('Load more'),
                          ),
                  ),
                );
              }
              final c = _comments[i];
              final parentLink = c.parentPostPermalink;
              return CommentTile(
                key: ValueKey(c.id),
                comment: c,
                appState: widget.appState,
                collapsed: false,
                hiddenChildCount: 0,
                showContextHeader: true,
                onToggleCollapse: () {},
                onOpenParentPost: parentLink != null
                    ? () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PostDetailScreen(
                              appState: widget.appState,
                              permalink: parentLink,
                            ),
                          ),
                        )
                    : null,
                onUpvote: () => _voteComment(i, 1),
                onDownvote: () => _voteComment(i, -1),
                onReply: () {
                  if (parentLink != null) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PostDetailScreen(
                          appState: widget.appState,
                          permalink: parentLink,
                        ),
                      ),
                    );
                  }
                },
              );
            },
          ),
        ),
      );
    }

    if (_posts.isEmpty) {
      return Center(
        child: Text(
          'Nothing here yet.',
          style: TextStyle(color: palette.mutedText),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (!_loadingMore &&
              !_reachedEnd &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 500) {
            _loadMore();
          }
          return false;
        },
        child: ListView.separated(
          addAutomaticKeepAlives: false,
          cacheExtent: 550,
          itemCount: _posts.length + (!_reachedEnd ? 1 : 0),
          separatorBuilder: (_, _) => Divider(
            height: 0.5,
            thickness: 0.5,
            color: palette.separator.withValues(alpha: 0.55),
          ),
          itemBuilder: (_, i) {
            if (i >= _posts.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: _loadingMore
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : TextButton(
                          onPressed: _loadMore,
                          child: const Text('Load more'),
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
              onUpvote: () => _votePost(i, 1),
              onDownvote: () => _votePost(i, -1),
              onSave: () => _toggleSavePost(i),
              onHide: () => _hidePost(p),
            );
          },
        ),
      ),
    );
  }
}
