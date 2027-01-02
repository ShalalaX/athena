import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/reddit_models.dart';
import '../screens/share_as_image_screen.dart';
import '../screens/user_profile_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import 'apollo_swipe_tile.dart';
import 'reddit_markdown_view.dart';

class CommentTile extends StatelessWidget {
  final RedditComment comment;
  final RedditPost? parentPost;
  final AppState appState;
  final bool collapsed;
  final int hiddenChildCount;
  final bool highlighted;
  final bool showContextHeader;
  final VoidCallback onToggleCollapse;
  final VoidCallback? onCollapseToRoot;
  final VoidCallback? onOpenParentPost;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onReply;
  final VoidCallback? onTapRevealDeleted;
  final void Function(String url)? onOpenUrl;

  const CommentTile({
    super.key,
    required this.comment,
    this.parentPost,
    required this.appState,
    required this.collapsed,
    required this.hiddenChildCount,
    this.highlighted = false,
    this.showContextHeader = false,
    required this.onToggleCollapse,
    this.onCollapseToRoot,
    this.onOpenParentPost,
    required this.onUpvote,
    required this.onDownvote,
    required this.onReply,
    this.onTapRevealDeleted,
    this.onOpenUrl,
  });

  String _formatScore(int score) {
    final abs = score.abs();
    if (abs >= 100000) return '${(score / 1000).round()}k';
    if (abs >= 1000) return '${(score / 1000).toStringAsFixed(1)}k';
    return '$score';
  }

  String _relativeTime(DateTime utc) {
    final diff = DateTime.now().toUtc().difference(utc);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 30) return '${diff.inDays}d';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo';
    return '${(diff.inDays / 365).floor()}y';
  }

  void _openAuthorProfile(BuildContext context) {
    if (comment.author == '[deleted]' || comment.author == '[removed]') return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          appState: appState,
          username: comment.author,
        ),
      ),
    );
  }

  void _openCommentMenu(BuildContext context) {
    final palette = appState.palette;
    final hasValidAuthor =
        comment.author != '[deleted]' && comment.author != '[removed]';

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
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
            if (onOpenParentPost != null)
              ListTile(
                leading: Icon(Icons.article_outlined, color: palette.accent),
                title: const Text(
                  'View parent post',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: comment.subreddit != null
                    ? Text('r/${comment.subreddit}')
                    : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  onOpenParentPost!();
                },
              ),
            if (hasValidAuthor)
              ListTile(
                leading: Icon(Icons.person_rounded, color: palette.accent),
                title: Text(
                  'View u/${comment.author}\'s profile',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openAuthorProfile(context);
                },
              ),
            ListTile(
              leading: Icon(Icons.reply_rounded, color: palette.accent),
              title: const Text('Reply'),
              onTap: () {
                Navigator.of(ctx).pop();
                onReply();
              },
            ),
            if (comment.depth > 0 && onCollapseToRoot != null)
              ListTile(
                leading: Icon(Icons.unfold_less_double_rounded,
                    color: palette.accent),
                title: const Text('Collapse parent thread'),
                subtitle: const Text('Tip: long-press any nested reply'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onCollapseToRoot!();
                },
              ),
            if (parentPost != null)
              ListTile(
                leading: Icon(Icons.image_outlined, color: palette.accent),
                title: const Text('Share comment as Image'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ShareAsImageScreen(
                        appState: appState,
                        post: parentPost!,
                        highlightComment: comment,
                      ),
                    ),
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy comment text'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: comment.body));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Comment copied')),
                );
              },
            ),
            if (hasValidAuthor)
              ListTile(
                leading: const Icon(Icons.person_off_outlined),
                title: Text('Filter u/${comment.author}'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  appState.addFilteredUser(comment.author);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Filtered u/${comment.author}')),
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
    final palette = appState.palette;
    final threadColors = appState.threadDepthColors;
    final depthColor = threadColors[comment.depth % threadColors.length];
    final leftIndent = (comment.depth.clamp(0, 7) * 11.0);
    final upvoteColor =
        appState.voteArrowsUseAccent ? palette.accent : palette.upvote;

    return RepaintBoundary(
      child: ApolloSwipeTile(
        rightShort: SwipeAction.upvote,
        rightLong: SwipeAction.downvote,
        leftShort: SwipeAction.reply,
        leftLong: comment.depth > 0 && onCollapseToRoot != null
            ? SwipeAction.collapse
            : SwipeAction.none,
        onAction: (action) {
          switch (action) {
            case SwipeAction.upvote:
              onUpvote();
            case SwipeAction.downvote:
              onDownvote();
            case SwipeAction.reply:
              onReply();
            case SwipeAction.collapse:
              if (onCollapseToRoot != null) {
                onCollapseToRoot!();
              } else {
                onToggleCollapse();
              }
            default:
              break;
          }
        },
        child: InkWell(
          onTap: onOpenParentPost ?? onToggleCollapse,
          onLongPress: () {
            if (comment.depth > 0 && onCollapseToRoot != null) {
              HapticFeedback.mediumImpact();
              onCollapseToRoot!();
            } else {
              _openCommentMenu(context);
            }
          },
          child: Container(
            color: highlighted
                ? palette.accent.withValues(alpha: 0.12)
                : palette.card,
            padding: EdgeInsets.fromLTRB(12 + leftIndent, 9, 10, 9),
            child: DecoratedBox(
              decoration: comment.depth > 0
                  ? BoxDecoration(
                      border: Border(
                        left: BorderSide(color: depthColor, width: 2.2),
                      ),
                    )
                  : const BoxDecoration(),
              child: Padding(
                padding: EdgeInsets.only(left: comment.depth > 0 ? 10 : 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showContextHeader &&
                        (comment.subreddit != null ||
                            comment.linkTitle != null ||
                            onOpenParentPost != null)) ...[
                      _buildContextHeader(palette),
                      const SizedBox(height: 5),
                    ],
                    _buildMetaRow(context, palette, upvoteColor),
                    if (!collapsed) ...[
                      const SizedBox(height: 5),
                      RedditMarkdownView(
                        text: comment.body,
                        mediaMetadata: comment.mediaMetadata,
                        appState: appState,
                        onOpenUrl: onOpenUrl,
                      ),
                      if (comment.isDeletedOrRemoved &&
                          !comment.isRestoredFromArchive &&
                          onTapRevealDeleted != null) ...[
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: onTapRevealDeleted,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.restore_page_outlined,
                                  size: 15, color: palette.accent),
                              const SizedBox(width: 4),
                              Text(
                                'Check Arctic Shift archive',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ] else if (hiddenChildCount > 0) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '+$hiddenChildCount',
                          style: TextStyle(
                            color: palette.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContextHeader(dynamic palette) {
    final hasSub = comment.subreddit != null && comment.subreddit!.isNotEmpty;
    final hasTitle = comment.linkTitle != null && comment.linkTitle!.isNotEmpty;
    return Row(
      children: [
        if (hasSub)
          Text(
            'r/${comment.subreddit}',
            style: TextStyle(
              color: palette.accent,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
        if (hasSub && hasTitle)
          Text(
            ' • ',
            style: TextStyle(color: palette.mutedText, fontSize: 11.5),
          ),
        if (hasTitle)
          Expanded(
            child: Text(
              comment.linkTitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.mutedText,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          const Spacer(),
        if (onOpenParentPost != null) ...[
          const SizedBox(width: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'View post',
                style: TextStyle(
                  color: palette.accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 10.5,
                color: palette.accent,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMetaRow(
    BuildContext context,
    dynamic palette,
    Color upvoteColor,
  ) {
    final isMod = comment.distinguished == 'moderator';
    final isAdmin = comment.distinguished == 'admin';
    Color authorColor = palette.text;
    if (comment.isSubmitter) authorColor = const Color(0xFF3B9EFF);
    if (isMod) authorColor = const Color(0xFF34C759);
    if (isAdmin) authorColor = const Color(0xFFFF5A5F);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              GestureDetector(
                onTap: () => _openAuthorProfile(context),
                child: Text(
                  comment.author,
                  style: TextStyle(
                    color: authorColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
              if (comment.isSubmitter)
                _miniBadge('OP', const Color(0xFF3B9EFF), Colors.white),
              if (isMod)
                _miniBadge('MOD', const Color(0xFF34C759), Colors.white),
              if (comment.stickied)
                _miniBadge('PINNED', palette.elevated, palette.accent),
              if (comment.isRestoredFromArchive)
                _miniBadge('ARCHIVED', const Color(0xFF6B7CFF), Colors.white),
              if (comment.authorFlairText != null) _buildAuthorFlair(palette),
              Text(
                comment.scoreHidden
                    ? 'score hidden'
                    : '${_formatScore(comment.score)} pts',
                style: TextStyle(
                  color: comment.likes == true
                      ? upvoteColor
                      : (comment.likes == false
                          ? palette.downvote
                          : palette.mutedText),
                  fontSize: 12,
                  fontStyle: comment.scoreHidden
                      ? FontStyle.italic
                      : FontStyle.normal,
                  fontWeight:
                      (comment.likes != null) ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              GestureDetector(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Commented ${comment.createdUtc.toLocal().toString().substring(0, 19)}',
                      ),
                    ),
                  );
                },
                child: Text(
                  '• ${_relativeTime(comment.createdUtc)}',
                  style: TextStyle(color: palette.mutedText, fontSize: 12),
                ),
              ),
              if (collapsed)
                Icon(Icons.unfold_more_rounded, size: 15, color: palette.accent),
            ],
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openCommentMenu(context),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
              Icons.more_horiz_rounded,
              size: 16,
              color: palette.mutedText,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAuthorFlair(dynamic palette) {
    final bg = FlairContrastHelper.parseHex(comment.authorFlairBackgroundColor) ??
        palette.elevated as Color;
    Color fg = (comment.authorFlairTextColor == 'light')
        ? Colors.white
        : (comment.authorFlairTextColor == 'dark'
            ? Colors.black
            : palette.mutedText as Color);
    if (appState.morphe.readableFlairContrast) {
      fg = FlairContrastHelper.readableTextColor(fg, bg);
    }
    return _miniBadge(comment.authorFlairText!, bg, fg);
  }

  Widget _miniBadge(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
