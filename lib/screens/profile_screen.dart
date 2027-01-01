import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/comment_tile.dart';
import '../widgets/post_card.dart';
import 'feed_screen.dart';
import 'media_viewer_screen.dart';
import 'morphe_tweaks_screen.dart';
import 'post_detail_screen.dart';
import 'settings_screen.dart';
import 'spoof_client_setup_screen.dart';
import 'user_profile_screen.dart';

/// Logged-in User Profile screen featuring Boost for Reddit's full profile
/// sections (Posts, Comments, Saved, Upvoted, Downvoted, Hidden, Recently Read)
/// plus direct access to Arctic Shift / PullPush Hidden & Removed recovery,
/// while honoring Morphe's `Remove obsolete profile tabs` (Gilded / Friends).
class ProfileScreen extends StatefulWidget {
  final AppState appState;

  const ProfileScreen({super.key, required this.appState});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  List<RedditPost> _submitted = [];
  List<RedditPost> _saved = [];
  List<RedditPost> _upvoted = [];
  List<RedditPost> _downvoted = [];
  List<RedditPost> _hidden = [];
  List<RedditComment> _comments = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final session = widget.appState.activeSession;
    if (session == null) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.appState.api.fetchUserPosts(
          username: session.username,
          section: 'submitted',
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchUserPosts(
          username: session.username,
          section: 'saved',
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchUserPosts(
          username: session.username,
          section: 'upvoted',
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchUserPosts(
          username: session.username,
          section: 'downvoted',
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchUserPosts(
          username: session.username,
          section: 'hidden',
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
        widget.appState.api.fetchUserComments(
          username: session.username,
          config: widget.appState.spoofConfig,
          session: session,
          onRefreshSession: widget.appState.refreshActiveSession,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _submitted = results[0] as List<RedditPost>;
        _saved = results[1] as List<RedditPost>;
        _upvoted = results[2] as List<RedditPost>;
        _downvoted = results[3] as List<RedditPost>;
        _hidden = results[4] as List<RedditPost>;
        _comments = results[5] as List<RedditComment>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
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

        final tabs = <Tab>[
          const Tab(text: 'Posts'),
          const Tab(text: 'Comments'),
          const Tab(text: 'Saved'),
          const Tab(text: 'Upvoted'),
          const Tab(text: 'Downvoted'),
          const Tab(text: 'Hidden'),
          const Tab(text: 'Recent'),
          if (!hideObsolete) ...[
            const Tab(text: 'Gilded'),
            const Tab(text: 'Friends'),
          ],
        ];

        final hasIconUrl =
            session?.iconUrl != null && session!.iconUrl!.startsWith('http');

        return DefaultTabController(
          key: ValueKey('profile_tabs_${tabs.length}'),
          length: tabs.length,
          child: Scaffold(
            body: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverAppBar(
                  pinned: true,
                  title: Text(
                    session != null ? 'u/${session.username}' : 'Profile',
                  ),
                  actions: [
                    if (session != null)
                      IconButton(
                        tooltip: 'Check Removed / Hidden (Arctic Shift)',
                        icon: const Icon(Icons.restore_page_outlined),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => UserProfileScreen(
                              appState: state,
                              username: session.username,
                            ),
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: 'Morphe Tweaks',
                      icon: const Icon(Icons.extension_rounded),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MorpheTweaksScreen(appState: state),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Settings',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SettingsScreen(appState: state),
                        ),
                      ),
                    ),
                  ],
                ),
                // Collapsible profile summary header
                SliverToBoxAdapter(
                  child: Container(
                    color: palette.card,
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: hasIconUrl
                              ? () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => MediaViewerScreen(
                                        appState: state,
                                        mediaUrl: session.iconUrl!,
                                        title: 'u/${session.username}',
                                      ),
                                    ),
                                  )
                              : null,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(26),
                            child: hasIconUrl
                                ? CachedNetworkImage(
                                    imageUrl: session.iconUrl!,
                                    width: 52,
                                    height: 52,
                                    memCacheWidth: 140,
                                    fit: BoxFit.cover,
                                  )
                                : Image.asset(
                                    'assets/icon/athena_icon.png',
                                    width: 52,
                                    height: 52,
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
                                    ? 'u/${session.username}'
                                    : 'Not signed in',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                session != null
                                    ? '${session.totalKarma} karma • Spoof Client active'
                                    : 'Configure Spoof Client to connect your account',
                                style: TextStyle(
                                  color: palette.mutedText,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SpoofClientSetupScreen(
                                appState: state,
                                isStandaloneSettings: true,
                              ),
                            ),
                          ),
                          child: Text(session != null ? 'Client' : 'Sign in'),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _PinnedMyProfileTabBarDelegate(
                    color: palette.bar,
                    dividerColor: palette.separator,
                    tabBar: TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: tabs,
                      indicatorColor: palette.accent,
                      labelColor: palette.accent,
                      unselectedLabelColor: palette.mutedText,
                    ),
                  ),
                ),
              ],
              body: TabBarView(
                children: [
                  _buildPostsList(
                    _submitted,
                    'No submitted posts yet',
                    (next) => _submitted = next,
                  ),
                  _buildCommentsList(),
                  _buildPostsList(
                    _saved,
                    'No saved posts yet',
                    (next) => _saved = next,
                  ),
                  _buildPostsList(
                    _upvoted,
                    'No upvoted posts yet',
                    (next) => _upvoted = next,
                  ),
                  _buildPostsList(
                    _downvoted,
                    'No downvoted posts yet',
                    (next) => _downvoted = next,
                  ),
                  _buildPostsList(
                    _hidden,
                    'No hidden posts yet',
                    (next) => _hidden = next,
                  ),
                  _buildRecentlyReadList(palette),
                  if (!hideObsolete) ...[
                    Center(
                      child: Text(
                        'Legacy Gilded tab (hide in Morphe Tweaks)',
                        style: TextStyle(color: palette.mutedText),
                      ),
                    ),
                    Center(
                      child: Text(
                        'Legacy Friends tab (hide in Morphe Tweaks)',
                        style: TextStyle(color: palette.mutedText),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _votePostInList(
    List<RedditPost> posts,
    int index,
    int dir,
    void Function(List<RedditPost>) updateList,
  ) async {
    final p = posts[index];
    final current = p.likes == true ? 1 : (p.likes == false ? -1 : 0);
    final next = current == dir ? 0 : dir;
    final updated = List<RedditPost>.from(posts)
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

  Future<void> _toggleSaveInList(
    List<RedditPost> posts,
    int index,
    void Function(List<RedditPost>) updateList,
  ) async {
    final p = posts[index];
    final nextSaved = !p.saved;
    final updated = List<RedditPost>.from(posts)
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

  Widget _buildPostsList(
    List<RedditPost> posts,
    String emptyMessage,
    void Function(List<RedditPost>) updateList,
  ) {
    if (_loading && posts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (posts.isEmpty) {
      return Center(
        child: Text(
          emptyMessage,
          style: TextStyle(color: widget.appState.palette.mutedText),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadProfile,
      child: ListView.builder(
        cacheExtent: 1200,
        padding: EdgeInsets.only(
          top: 4,
          bottom: widget.appState.liquidGlassNav ? 96 : 24,
        ),
        itemCount: posts.length,
        itemBuilder: (_, i) {
          final p = posts[i];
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
            onUpvote: () => _votePostInList(posts, i, 1, updateList),
            onDownvote: () => _votePostInList(posts, i, -1, updateList),
            onSave: () => _toggleSaveInList(posts, i, updateList),
            onHide: () async {
              setState(() => updateList(
                  posts.where((item) => item.id != p.id).toList()));
              await widget.appState.markPostHidden(p);
            },
          );
        },
      ),
    );
  }

  Widget _buildCommentsList() {
    if (_loading && _comments.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_comments.isEmpty) {
      return Center(
        child: Text(
          'No comments yet',
          style: TextStyle(color: widget.appState.palette.mutedText),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.only(
        bottom: widget.appState.liquidGlassNav ? 96 : 24,
      ),
      itemCount: _comments.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final comment = _comments[i];
        final permalink = comment.parentPostPermalink;
        return CommentTile(
          comment: comment,
          appState: widget.appState,
          collapsed: false,
          hiddenChildCount: 0,
          showContextHeader: true,
          onOpenParentPost: permalink != null
              ? () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PostDetailScreen(
                        appState: widget.appState,
                        permalink: permalink,
                      ),
                    ),
                  )
              : null,
          onToggleCollapse: () {},
          onUpvote: () {},
          onDownvote: () {},
          onReply: () {},
        );
      },
    );
  }

  Widget _buildRecentlyReadList(dynamic palette) {
    final recents = widget.appState.recentlyReadPosts;
    if (recents.isEmpty) {
      return Center(
        child: Text(
          'Posts you read will appear here',
          style: TextStyle(color: palette.mutedText),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.only(
        bottom: widget.appState.liquidGlassNav ? 96 : 24,
      ),
      itemCount: recents.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final item = recents[i];
        return ListTile(
          title: Text(
            (item['title'] as String?) ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            'r/${item['subreddit'] ?? ''} • u/${item['author'] ?? ''}',
            style: TextStyle(color: palette.mutedText, fontSize: 12.5),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PostDetailScreen(
                appState: widget.appState,
                permalink: (item['permalink'] as String?) ?? '',
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PinnedMyProfileTabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color color;
  final Color dividerColor;

  _PinnedMyProfileTabBarDelegate({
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
  bool shouldRebuild(covariant _PinnedMyProfileTabBarDelegate oldDelegate) =>
      oldDelegate.tabBar != tabBar ||
      oldDelegate.color != color ||
      oldDelegate.dividerColor != dividerColor;
}
