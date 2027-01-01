import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../utils/link_router.dart';
import '../widgets/archive_link_sheet.dart';
import '../widgets/athena_resilient_image.dart';
import '../widgets/comment_tile.dart';
import '../widgets/reddit_markdown_view.dart';
import '../widgets/sort_sheet.dart';
import 'media_viewer_screen.dart';
import 'share_as_image_screen.dart';
import 'user_profile_screen.dart';

class PostDetailScreen extends StatefulWidget {
  final AppState appState;
  final RedditPost? initialPost;
  final String permalink;
  final bool embeddedInSplitView;

  const PostDetailScreen({
    super.key,
    required this.appState,
    this.initialPost,
    required this.permalink,
    this.embeddedInSplitView = false,
  });

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _findCtrl = TextEditingController();

  RedditPost? _post;
  List<RedditComment> _comments = [];
  bool _loading = true;
  String? _error;
  String _commentSort = 'best';
  final Set<String> _collapsedIds = {};
  bool _fabVisible = true;
  int _lastTopLevelJumpIndex = -1;
  bool _showFindBar = false;
  String _findQuery = '';

  // Draggable Comment Jump FAB state
  late bool _jumpFabOnLeft;
  late double _jumpFabBottomOffset;
  Offset? _activeFabDragOffset; // (leftPx, bottomPx) while dragging

  Future<void> _openCommentSortPicker() async {
    final picked = await showAthenaSortSheet(
      context: context,
      palette: widget.appState.palette,
      title: 'Sort Comments',
      options: kCommentSortOptions,
      currentSort: _commentSort,
      currentTimeFilter: 'all',
    );
    if (picked == null || !mounted) return;
    setState(() => _commentSort = picked.sort);
    _loadComments();
  }

  @override
  void initState() {
    super.initState();
    _post = widget.initialPost;
    _jumpFabOnLeft = widget.appState.jumpFabOnLeft;
    _jumpFabBottomOffset = widget.appState.jumpFabBottomOffset;
    if (_post != null) {
      widget.appState.markPostRead(_post!);
    }
    _scrollController.addListener(_handleScroll);
    _loadComments();
  }

  @override
  void didUpdateWidget(covariant PostDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.permalink != widget.permalink) {
      _post = widget.initialPost;
      _comments = [];
      _collapsedIds.clear();
      _lastTopLevelJumpIndex = -1;
      _loadComments();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _findCtrl.dispose();
    super.dispose();
  }

  void _handleScroll() {
    if (!widget.appState.morphe.fabNestedScrollClearance) return;
    final dir = _scrollController.position.userScrollDirection;
    if (dir == ScrollDirection.reverse && _fabVisible) {
      setState(() => _fabVisible = false);
    } else if (dir == ScrollDirection.forward && !_fabVisible) {
      setState(() => _fabVisible = true);
    }
  }

  Future<void> _loadComments() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.appState.api.fetchPostComments(
        permalink: widget.permalink,
        sort: _commentSort,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
        morphe: widget.appState.morphe,
      );
      if (!mounted) return;
      final loadedPost = result.post ?? _post;
      if (loadedPost != null) {
        widget.appState.markPostRead(loadedPost);
      }

      if (widget.appState.collapsePinnedComments) {
        for (final c in result.comments) {
          if (c.stickied) _collapsedIds.add(c.id);
        }
      }

      setState(() {
        _post = loadedPost;
        _comments = result.comments;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  List<_FlattenedComment> _flattenComments() {
    final out = <_FlattenedComment>[];
    final q = _findQuery.trim().toLowerCase();

    int countDescendants(RedditComment c) {
      var total = 0;
      for (final r in c.replies) {
        total += 1 + countDescendants(r);
      }
      return total;
    }

    void walk(List<RedditComment> list, {String? rootId}) {
      for (final c in list) {
        final effectiveRoot = rootId ?? c.id;
        final isCollapsed = _collapsedIds.contains(c.id) && q.isEmpty;
        final matches = q.isNotEmpty &&
            (c.body.toLowerCase().contains(q) ||
                c.author.toLowerCase().contains(q));
        if (q.isEmpty || matches) {
          out.add(_FlattenedComment(
            comment: c,
            rootId: effectiveRoot,
            collapsed: isCollapsed,
            hiddenChildren: isCollapsed ? countDescendants(c) : 0,
            highlighted: matches,
          ));
        }
        if (!isCollapsed) {
          walk(c.replies, rootId: effectiveRoot);
        }
      }
    }

    walk(_comments);
    return out;
  }

  void _jumpToNextParentComment(List<_FlattenedComment> flat) {
    final topIndices = <int>[];
    for (var i = 0; i < flat.length; i++) {
      if (flat[i].comment.depth == 0) topIndices.add(i);
    }
    if (topIndices.isEmpty) return;

    final nextIdx = topIndices.firstWhere(
      (idx) => idx > _lastTopLevelJumpIndex,
      orElse: () => topIndices.first,
    );
    _lastTopLevelJumpIndex = nextIdx;
    final approxOffset = (260.0 + nextIdx * 92.0).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      approxOffset,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _openAuthorProfile(String author) {
    if (author == '[deleted]' || author == '[removed]') return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          appState: widget.appState,
          username: author,
        ),
      ),
    );
  }

  Future<void> _restoreSingleDeletedComment(RedditComment target) async {
    final restored = await widget.appState.api.arcticShift
        .fetchCommentsByIds([target.id]);
    final entry = restored[target.id];
    if (!mounted) return;
    if (entry == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No Arctic Shift archive found.')),
      );
      return;
    }
    final newBody = (entry['body'] as String?) ?? target.body;
    final newAuthor = (entry['author'] as String?) ?? target.author;

    List<RedditComment> patch(List<RedditComment> list) {
      return list.map((c) {
        if (c.id == target.id) {
          return c.copyWith(
            author: newAuthor,
            body: newBody,
            isRestoredFromArchive: true,
          );
        }
        return c.copyWith(replies: patch(c.replies));
      }).toList();
    }

    setState(() => _comments = patch(_comments));
  }

  Future<void> _handleOpenUrl(String url) async {
    await openAthenaLink(
      context: context,
      appState: widget.appState,
      url: url,
      title: _post?.title,
    );
  }

  Future<void> _toggleSavePost() async {
    final p = _post;
    if (p == null) return;
    final nextSaved = !p.saved;
    setState(() => _post = p.copyWith(saved: nextSaved));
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
      setState(() => _post = p);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _voteComment(RedditComment target, int dir) async {
    final currentDir =
        target.likes == true ? 1 : (target.likes == false ? -1 : 0);
    final nextDir = currentDir == dir ? 0 : dir;

    List<RedditComment> patch(List<RedditComment> list, int appliedDir) {
      return list.map((c) {
        if (c.id == target.id) {
          final delta = appliedDir - currentDir;
          return c.copyWith(
            likes: appliedDir == 1 ? true : (appliedDir == -1 ? false : null),
            clearLikes: appliedDir == 0,
            score: target.score + delta,
          );
        }
        return c.copyWith(replies: patch(c.replies, appliedDir));
      }).toList();
    }

    setState(() => _comments = patch(_comments, nextDir));
    try {
      await widget.appState.api.vote(
        fullname: target.fullname,
        dir: nextDir,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _comments = patch(_comments, currentDir));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _votePost(int dir) async {
    final p = _post;
    if (p == null) return;
    final currentDir = p.likes == true ? 1 : (p.likes == false ? -1 : 0);
    final nextDir = currentDir == dir ? 0 : dir;
    setState(() {
      _post = p.copyWith(
        likes: nextDir == 1 ? true : (nextDir == -1 ? false : null),
        clearLikes: nextDir == 0,
        score: p.score + (nextDir - currentDir),
      );
    });
    try {
      await widget.appState.api.vote(
        fullname: p.fullname,
        dir: nextDir,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  void _openPostOverflowMenu(RedditPost p) {
    final palette = widget.appState.palette;
    final hasValidAuthor = p.author != '[deleted]' && p.author != '[removed]';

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
            if (hasValidAuthor)
              ListTile(
                leading: Icon(Icons.person_rounded, color: palette.accent),
                title: Text(
                  'View u/${p.author}\'s profile',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('Posts, comments, karma & account age'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openAuthorProfile(p.author);
                },
              ),
            ListTile(
              leading: Icon(Icons.search_rounded, color: palette.accent),
              title: const Text('Find in comments'),
              onTap: () {
                Navigator.of(ctx).pop();
                setState(() => _showFindBar = true);
              },
            ),
            ListTile(
              leading: Icon(Icons.image_outlined, color: palette.accent),
              title: const Text('Share as Image'),
              subtitle: const Text('Create a clean shareable screenshot card'),
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ShareAsImageScreen(
                      appState: widget.appState,
                      post: p,
                    ),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.archive_outlined),
              title: const Text('Browser & Archive links (uBlock / Wayback / Archive.is)'),
              onTap: () {
                Navigator.of(ctx).pop();
                showArchiveLinkContextMenu(
                  context: context,
                  appState: widget.appState,
                  url: p.isSelf ? 'https://www.reddit.com${p.permalink}' : p.url,
                  title: p.title,
                );
              },
            ),
            if (hasValidAuthor)
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text('Filter u/${p.author}'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  widget.appState.addFilteredUser(p.author);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Filtered u/${p.author}')),
                  );
                },
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  /// Rich Markdown Composer with formatting toolbar, live preview toggle,
  /// Imgur/ImgBB upload, GIF URL insertion, and keyboard GIF support.
  Future<void> _openReplyComposer({
    required String parentFullname,
    required String replyingToLabel,
  }) async {
    final ctrl = TextEditingController();
    bool uploading = false;
    bool previewMode = false;
    final morphe = widget.appState.morphe;

    void wrapSelection(String prefix, [String? suffix]) {
      final endSuffix = suffix ?? prefix;
      final sel = ctrl.selection;
      final text = ctrl.text;
      if (!sel.isValid || sel.isCollapsed) {
        final insert = '$prefix$endSuffix';
        final pos = sel.isValid ? sel.start : text.length;
        ctrl.text = text.replaceRange(pos, pos, insert);
        ctrl.selection = TextSelection.collapsed(offset: pos + prefix.length);
      } else {
        final selected = text.substring(sel.start, sel.end);
        final replaced = '$prefix$selected$endSuffix';
        ctrl.text = text.replaceRange(sel.start, sel.end, replaced);
        ctrl.selection = TextSelection.collapsed(
          offset: sel.start + replaced.length,
        );
      }
    }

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
            14,
            16,
            MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Reply to $replyingToLabel',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        setSheetState(() => previewMode = !previewMode),
                    child: Text(previewMode ? 'Write' : 'Preview'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: () async {
                      final body = ctrl.text.trim();
                      if (body.isEmpty) return;
                      try {
                        await widget.appState.api.submitComment(
                          parentFullname: parentFullname,
                          text: body,
                          config: widget.appState.spoofConfig,
                          session: widget.appState.activeSession,
                          onRefreshSession:
                              widget.appState.refreshActiveSession,
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        _loadComments();
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('$e')));
                      }
                    },
                    child: const Text('Post'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (previewMode)
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 110, maxHeight: 220),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: widget.appState.palette.elevated,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    child: ctrl.text.trim().isEmpty
                        ? Text(
                            'Nothing to preview yet.',
                            style: TextStyle(
                              color: widget.appState.palette.mutedText,
                            ),
                          )
                        : RedditMarkdownView(
                            text: ctrl.text,
                            appState: widget.appState,
                          ),
                  ),
                )
              else
                TextField(
                  controller: ctrl,
                  maxLines: 5,
                  minLines: 3,
                  autofocus: true,
                  contentInsertionConfiguration:
                      morphe.supportKeyboardGifInsertion
                          ? ContentInsertionConfiguration(
                              allowedMimeTypes: const [
                                'image/gif',
                                'image/png',
                                'image/jpeg',
                                'image/webp',
                              ],
                              onContentInserted:
                                  (KeyboardInsertedContent content) {
                                if (content.uri.startsWith('http')) {
                                  ctrl.text =
                                      '${ctrl.text} ${content.uri}'.trim();
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Keyboard media captured — use Upload or GIF URL.',
                                      ),
                                    ),
                                  );
                                }
                              },
                            )
                          : null,
                  decoration: const InputDecoration(
                    hintText: 'Write your reply (Markdown supported)...',
                  ),
                ),
              const SizedBox(height: 8),
              // Markdown Formatting Toolbar
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _mdToolButton(
                      icon: Icons.format_bold_rounded,
                      tooltip: 'Bold',
                      onTap: () => wrapSelection('**'),
                    ),
                    _mdToolButton(
                      icon: Icons.format_italic_rounded,
                      tooltip: 'Italic',
                      onTap: () => wrapSelection('*'),
                    ),
                    _mdToolButton(
                      icon: Icons.strikethrough_s_rounded,
                      tooltip: 'Strikethrough',
                      onTap: () => wrapSelection('~~'),
                    ),
                    _mdToolButton(
                      icon: Icons.format_quote_rounded,
                      tooltip: 'Quote',
                      onTap: () => wrapSelection('\n> ', ''),
                    ),
                    _mdToolButton(
                      icon: Icons.code_rounded,
                      tooltip: 'Code',
                      onTap: () => wrapSelection('`'),
                    ),
                    _mdToolButton(
                      icon: Icons.visibility_off_outlined,
                      tooltip: 'Spoiler',
                      onTap: () => wrapSelection('>!', '!<'),
                    ),
                    _mdToolButton(
                      icon: Icons.link_rounded,
                      tooltip: 'Link',
                      onTap: () => wrapSelection('[', '](https://)'),
                    ),
                    const SizedBox(width: 6),
                    TextButton.icon(
                      onPressed: uploading
                          ? null
                          : () async {
                              final picker = ImagePicker();
                              final picked = await picker.pickImage(
                                source: ImageSource.gallery,
                              );
                              if (picked == null) return;
                              setSheetState(() => uploading = true);
                              try {
                                final url =
                                    await widget.appState.uploads.uploadImage(
                                  file: File(picked.path),
                                  morphe: morphe,
                                );
                                ctrl.text = '${ctrl.text}\n$url'.trim();
                              } catch (e) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('$e')),
                                  );
                                }
                              } finally {
                                if (ctx.mounted) {
                                  setSheetState(() => uploading = false);
                                }
                              }
                            },
                      icon: uploading
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.image_outlined, size: 17),
                      label: Text(morphe.commentImageHost.name.toUpperCase()),
                    ),
                    if (morphe.restoreGifUrlInsertion)
                      TextButton.icon(
                        onPressed: () async {
                          final gifCtrl = TextEditingController();
                          final url = await showDialog<String>(
                            context: ctx,
                            builder: (dCtx) => AlertDialog(
                              title: const Text('Insert GIF from URL'),
                              content: TextField(
                                controller: gifCtrl,
                                autofocus: true,
                                decoration: const InputDecoration(
                                  hintText: 'https://giphy.com/gifs/... or .gif',
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(dCtx).pop(),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.of(dCtx)
                                      .pop(gifCtrl.text.trim()),
                                  child: const Text('Insert'),
                                ),
                              ],
                            ),
                          );
                          if (url != null && url.isNotEmpty) {
                            ctrl.text = '${ctrl.text}\n$url'.trim();
                          }
                        },
                        icon: const Icon(Icons.gif_box_outlined, size: 17),
                        label: const Text('GIF'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mdToolButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: tooltip,
      icon: Icon(icon, size: 19),
      onPressed: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final cleanToolbar = widget.appState.morphe.cleanCommentsToolbar;
    final flat = _flattenComments();
    final p = _post;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embeddedInSplitView,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              p != null ? 'r/${p.subreddit}' : 'Thread',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            Text(
              'Sorted by ${_commentSort.toUpperCase()}',
              style: TextStyle(fontSize: 11.5, color: palette.mutedText),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Find in comments',
            icon: Icon(
              _showFindBar ? Icons.search_off_rounded : Icons.search_rounded,
            ),
            onPressed: () => setState(() {
              _showFindBar = !_showFindBar;
              if (!_showFindBar) {
                _findCtrl.clear();
                _findQuery = '';
              }
            }),
          ),
          IconButton(
            tooltip: 'Sort comments',
            icon: const Icon(Icons.sort_rounded),
            onPressed: _openCommentSortPicker,
          ),
          if (p != null)
            IconButton(
              tooltip: 'Post options & Author profile',
              icon: const Icon(Icons.more_vert_rounded),
              onPressed: () => _openPostOverflowMenu(p),
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final maxHeight = constraints.maxHeight;
          const fabWidth = 56.0;
          const edgeMargin = 16.0;
          final bottomInset = MediaQuery.of(context).padding.bottom;
          final maxBottom = (maxHeight - 160.0).clamp(80.0, 420.0);

          final leftPx = _activeFabDragOffset != null
              ? _activeFabDragOffset!.dx
              : (_jumpFabOnLeft
                  ? edgeMargin
                  : (maxWidth - fabWidth - edgeMargin).clamp(edgeMargin, maxWidth));
          final bottomPx = (_activeFabDragOffset != null
                  ? _activeFabDragOffset!.dy
                  : _jumpFabBottomOffset + bottomInset)
              .clamp(16.0 + bottomInset, maxBottom);

          return Stack(
            children: [
              Column(
                children: [
                  if (_showFindBar)
                    Container(
                      color: palette.bar,
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                      child: TextField(
                        controller: _findCtrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Find in comments...',
                          prefixIcon: const Icon(Icons.search_rounded, size: 19),
                          suffixText: _findQuery.isNotEmpty
                              ? '${flat.length} found'
                              : null,
                          suffixIcon: _findQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded,
                                      size: 18),
                                  onPressed: () {
                                    _findCtrl.clear();
                                    setState(() => _findQuery = '');
                                  },
                                )
                              : null,
                        ),
                        onChanged: (v) => setState(() => _findQuery = v),
                      ),
                    ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _loadComments,
                      child: CustomScrollView(
                        controller: _scrollController,
                        slivers: [
                          if (p != null)
                            SliverToBoxAdapter(
                              child: _buildPostHeader(p, palette, cleanToolbar),
                            ),
                          if (_loading && _comments.isEmpty)
                            const SliverFillRemaining(
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (_error != null && _comments.isEmpty)
                            SliverFillRemaining(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(_error!,
                                          textAlign: TextAlign.center),
                                      const SizedBox(height: 12),
                                      FilledButton(
                                        onPressed: _loadComments,
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverList.separated(
                              itemCount: flat.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, index) {
                                final item = flat[index];
                                return CommentTile(
                                  comment: item.comment,
                                  parentPost: p,
                                  appState: widget.appState,
                                  collapsed: item.collapsed,
                                  hiddenChildCount: item.hiddenChildren,
                                  highlighted: item.highlighted,
                                  onToggleCollapse: () {
                                    setState(() {
                                      if (_collapsedIds
                                          .contains(item.comment.id)) {
                                        _collapsedIds.remove(item.comment.id);
                                      } else {
                                        _collapsedIds.add(item.comment.id);
                                      }
                                    });
                                  },
                                  onCollapseToRoot: item.comment.depth > 0
                                      ? () {
                                          setState(() {
                                            _collapsedIds.add(item.rootId);
                                          });
                                        }
                                      : null,
                                  onUpvote: () => _voteComment(item.comment, 1),
                                  onDownvote: () =>
                                      _voteComment(item.comment, -1),
                                  onReply: () => _openReplyComposer(
                                    parentFullname: item.comment.fullname,
                                    replyingToLabel: 'u/${item.comment.author}',
                                  ),
                                  onTapRevealDeleted: () =>
                                      _restoreSingleDeletedComment(
                                          item.comment),
                                  onOpenUrl: _handleOpenUrl,
                                );
                              },
                            ),
                          const SliverToBoxAdapter(child: SizedBox(height: 112)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              // Draggable Floating Comment Jump Button (snaps cleanly left/right
              // and persists preferred thumb height across threads)
              if (_fabVisible && flat.isNotEmpty)
                AnimatedPositioned(
                  duration: _activeFabDragOffset != null
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  left: leftPx,
                  bottom: bottomPx,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p != null)
                        FloatingActionButton.small(
                          heroTag: 'reply_post_fab_${widget.permalink}',
                          tooltip: 'Reply to post',
                          onPressed: () => _openReplyComposer(
                            parentFullname: p.fullname,
                            replyingToLabel: 'u/${p.author}',
                          ),
                          child: const Icon(Icons.reply_rounded),
                        ),
                      const SizedBox(height: 10),
                      GestureDetector(
                        onPanStart: (_) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _activeFabDragOffset = Offset(leftPx, bottomPx);
                          });
                        },
                        onPanUpdate: (details) {
                          final curr =
                              _activeFabDragOffset ?? Offset(leftPx, bottomPx);
                          final nextX = (curr.dx + details.delta.dx)
                              .clamp(8.0, (maxWidth - fabWidth - 8.0).clamp(8.0, maxWidth));
                          final nextBottom = (curr.dy - details.delta.dy)
                              .clamp(16.0 + bottomInset, maxBottom);
                          setState(() {
                            _activeFabDragOffset = Offset(nextX, nextBottom);
                          });
                        },
                        onPanEnd: (_) {
                          final curr =
                              _activeFabDragOffset ?? Offset(leftPx, bottomPx);
                          final snapLeft =
                              (curr.dx + fabWidth / 2) < (maxWidth / 2);
                          final savedBottom =
                              (curr.dy - bottomInset).clamp(16.0, 420.0);
                          HapticFeedback.lightImpact();
                          setState(() {
                            _jumpFabOnLeft = snapLeft;
                            _jumpFabBottomOffset = savedBottom;
                            _activeFabDragOffset = null;
                          });
                          widget.appState.setJumpFabPosition(
                            onLeft: snapLeft,
                            bottomOffset: savedBottom,
                          );
                        },
                        onPanCancel: () =>
                            setState(() => _activeFabDragOffset = null),
                        child: FloatingActionButton(
                          heroTag: 'athena_jump_fab_${widget.permalink}',
                          tooltip:
                              'Jump to next parent comment (drag to move left/right)',
                          onPressed: () => _jumpToNextParentComment(flat),
                          child: const Icon(
                            Icons.keyboard_double_arrow_down_rounded,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPostHeader(
    RedditPost p,
    dynamic palette,
    bool cleanToolbar,
  ) {
    final upvoteColor =
        widget.appState.voteArrowsUseAccent ? palette.accent : palette.upvote;
    final downvoteColor = widget.appState.voteArrowsUseAccent
        ? palette.secondaryAccent
        : palette.downvote;

    return Container(
      color: palette.card,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!cleanToolbar)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'r/${p.subreddit}',
                style: TextStyle(
                  color: palette.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          Text(
            p.title,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              height: 1.26,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openAuthorProfile(p.author),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.person_outline_rounded,
                          size: 15, color: palette.accent),
                      const SizedBox(width: 4),
                      Text(
                        'u/${p.author}',
                        style: TextStyle(
                          color: palette.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (p.isRestoredFromArchive) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6B7CFF),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'ARCTIC SHIFT',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              Text(
                '${(p.upvoteRatio * 100).round()}% upvoted',
                style: TextStyle(color: palette.mutedText, fontSize: 12),
              ),
            ],
          ),
          if (p.hasMedia) ...[
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => MediaViewerScreen(
                    appState: widget.appState,
                    mediaUrl: p.isVideo
                        ? (p.videoUrl ?? p.url)
                        : (p.isGallery && p.galleryItems.isNotEmpty
                            ? (p.isRestoredFromArchive
                                ? (p.galleryItems.first.canonicalUrl ??
                                    p.galleryItems.first.url)
                                : p.galleryItems.first.url)
                            : (p.isDirectImage
                                ? p.url
                                : (p.previewImageUrl ?? p.url))),
                    isVideo: p.isVideo || p.isRedgifs,
                    galleryItems: p.galleryItems,
                    title: p.title,
                    preferArchivedRecovery: p.isRestoredFromArchive,
                  ),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: AspectRatio(
                    aspectRatio: p.mediaAspectRatio,
                    child: AthenaResilientImage(
                      appState: widget.appState,
                      candidateUrls: p.previewImageCandidates(),
                      enableWaybackFallback: p.isRestoredFromArchive ||
                          p.archiveStatusLabel != null ||
                          p.isDirectImage,
                      memCacheWidth: 1080,
                      fit: BoxFit.cover,
                      errorWidget: Container(
                        height: 120,
                        color: palette.elevated,
                        child: const Center(
                          child:
                              Icon(Icons.play_circle_outline_rounded, size: 42),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ] else if (!p.isSelf && p.url.startsWith('http')) ...[
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _handleOpenUrl(p.url),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: palette.elevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.separator),
                ),
                child: Row(
                  children: [
                    Icon(
                      widget.appState.useInAppBrowser &&
                              widget.appState.ublockEnabled
                          ? Icons.shield_rounded
                          : Icons.link_rounded,
                      color: widget.appState.useInAppBrowser &&
                              widget.appState.ublockEnabled
                          ? const Color(0xFF34C759)
                          : palette.accent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.text, fontSize: 13),
                      ),
                    ),
                    Icon(Icons.open_in_new_rounded,
                        color: palette.mutedText, size: 16),
                  ],
                ),
              ),
            ),
          ],
          if (p.selftext.isNotEmpty) ...[
            const SizedBox(height: 12),
            RedditMarkdownView(
              text: p.selftext,
              appState: widget.appState,
              onOpenUrl: _handleOpenUrl,
            ),
          ],
          const SizedBox(height: 12),
          const Divider(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              TextButton.icon(
                onPressed: () => _votePost(1),
                icon: Icon(
                  Icons.arrow_upward_rounded,
                  color: p.likes == true ? upvoteColor : palette.mutedText,
                ),
                label: Text(
                  '${p.score}',
                  style: TextStyle(
                    color: p.likes == true ? upvoteColor : palette.mutedText,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => _votePost(-1),
                icon: Icon(
                  Icons.arrow_downward_rounded,
                  color: p.likes == false ? downvoteColor : palette.mutedText,
                ),
              ),
              IconButton(
                tooltip: p.saved ? 'Unsave' : 'Save',
                onPressed: _toggleSavePost,
                icon: Icon(
                  p.saved
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: p.saved ? palette.save : palette.mutedText,
                ),
              ),
              IconButton(
                tooltip: 'Reply',
                onPressed: () => _openReplyComposer(
                  parentFullname: p.fullname,
                  replyingToLabel: 'u/${p.author}',
                ),
                icon: Icon(Icons.reply_rounded, color: palette.mutedText),
              ),
              IconButton(
                tooltip: 'Share as Image',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ShareAsImageScreen(
                      appState: widget.appState,
                      post: p,
                    ),
                  ),
                ),
                icon: Icon(Icons.image_outlined, color: palette.mutedText),
              ),
              IconButton(
                tooltip: 'Share link',
                onPressed: () =>
                    Share.share('https://www.reddit.com${p.permalink}'),
                icon: Icon(Icons.share_outlined, color: palette.mutedText),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FlattenedComment {
  final RedditComment comment;
  final String rootId;
  final bool collapsed;
  final int hiddenChildren;
  final bool highlighted;
  const _FlattenedComment({
    required this.comment,
    required this.rootId,
    required this.collapsed,
    required this.hiddenChildren,
    this.highlighted = false,
  });
}
