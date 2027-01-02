import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/reddit_models.dart';
import '../screens/media_viewer_screen.dart';
import '../screens/share_as_image_screen.dart';
import '../screens/user_profile_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../utils/link_router.dart';
import 'apollo_swipe_tile.dart';
import 'archive_link_sheet.dart';
import 'athena_resilient_image.dart';
import 'inline_feed_video_player.dart';

/// Athena post row engineered for 120Hz scrolling:
/// - `RepaintBoundary` isolation + `CachedNetworkImage` with `memCacheWidth`
/// - Exact pre-computed `AspectRatio` before image loads (zero scroll jumps!)
/// - Zero offscreen `ImageFiltered` GPU layers when not blurring NSFW/Spoiler
/// - Clean edge-to-edge hairline aesthetic + double-tap to upvote
/// - Customizable 2-stage short & long swipe gestures + `u/<author>` profile in 3-dot menu
class PostCard extends StatefulWidget {
  final RedditPost post;
  final AppState appState;
  final bool showSubreddit;
  final VoidCallback onTap;
  final VoidCallback onUpvote;
  final VoidCallback onDownvote;
  final VoidCallback onSave;
  final VoidCallback onHide;
  final VoidCallback? onTapSubreddit;

  const PostCard({
    super.key,
    required this.post,
    required this.appState,
    this.showSubreddit = true,
    required this.onTap,
    required this.onUpvote,
    required this.onDownvote,
    required this.onSave,
    required this.onHide,
    this.onTapSubreddit,
  });

  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  bool _revealedBlur = false;
  int _galleryPage = 0;
  PageController? _galleryController;

  @override
  void dispose() {
    _galleryController?.dispose();
    super.dispose();
  }

  PageController get _ensureGalleryController =>
      _galleryController ??= PageController();

  String _relativeTime(DateTime utc) {
    final diff = DateTime.now().toUtc().difference(utc);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 30) return '${diff.inDays}d';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo';
    return '${(diff.inDays / 365).floor()}y';
  }

  String _formatScore(int score) {
    if (score >= 100000) return '${(score / 1000).round()}k';
    if (score >= 1000) return '${(score / 1000).toStringAsFixed(1)}k';
    return '$score';
  }

  void _openAuthorProfile() {
    final author = widget.post.author;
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

  void _openMediaOrLink({int? galleryStartIndex}) {
    final p = widget.post;
    final morphe = widget.appState.morphe;

    if (p.isGallery && p.galleryItems.isNotEmpty) {
      final idx = (galleryStartIndex ?? _galleryPage)
          .clamp(0, p.galleryItems.length - 1);
      final activeItem = p.galleryItems[idx];
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => MediaViewerScreen(
            appState: widget.appState,
            mediaUrl: p.isRestoredFromArchive
                ? (activeItem.canonicalUrl ?? activeItem.url)
                : activeItem.url,
            galleryItems: p.galleryItems,
            initialIndex: idx,
            title: p.title,
            preferArchivedRecovery: p.isRestoredFromArchive,
          ),
        ),
      );
      return;
    }

    if (p.isVideo ||
        p.isRedgifs ||
        (p.isGiphy && morphe.fastGiphyMp4Loading) ||
        (p.isDirectRedditGif && p.mp4PreviewUrl != null)) {
      InlineVideoCoordinator.releaseAll();
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => MediaViewerScreen(
            appState: widget.appState,
            // Prefer adaptive HLS (includes muxed audio!) or MP4 variant over heavy GIFs
            mediaUrl: p.hlsUrl ?? p.videoUrl ?? p.mp4PreviewUrl ?? p.url,
            fallbackMediaUrl: p.videoUrl ?? p.mp4PreviewUrl,
            isVideo: true,
            title: p.title,
          ),
        ),
      );
      return;
    }

    if (p.isDirectImage && morphe.openRedditImageLinksInApp) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => MediaViewerScreen(
            appState: widget.appState,
            mediaUrl: p.url,
            title: p.title,
            preferArchivedRecovery: p.isRestoredFromArchive,
          ),
        ),
      );
      return;
    }

    if (p.url.startsWith('http') && !p.isSelf) {
      openAthenaLink(
        context: context,
        appState: widget.appState,
        url: p.url,
        title: p.title,
      );
      return;
    }

    widget.onTap();
  }

  void _handleSwipeAction(SwipeAction action) {
    switch (action) {
      case SwipeAction.upvote:
        widget.onUpvote();
      case SwipeAction.downvote:
        widget.onDownvote();
      case SwipeAction.save:
        widget.onSave();
      case SwipeAction.hide:
        widget.onHide();
      case SwipeAction.profile:
        _openAuthorProfile();
      case SwipeAction.share:
        Share.share('https://www.reddit.com${widget.post.permalink}');
      case SwipeAction.reply:
        widget.onTap();
      case SwipeAction.collapse:
      case SwipeAction.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.appState;
    final palette = state.palette;
    final p = widget.post;
    final isRead = state.readPostIds.contains(p.id);
    final shouldBlur = !_revealedBlur &&
        ((p.over18 && state.blurNsfw) || (p.spoiler && state.blurSpoilers));

    final upvoteColor =
        state.voteArrowsUseAccent ? palette.accent : palette.upvote;
    final downvoteColor =
        state.voteArrowsUseAccent ? palette.secondaryAccent : palette.downvote;

    return RepaintBoundary(
      child: ApolloSwipeTile(
        rightShort: state.swipeRightShort,
        rightLong: state.swipeRightLong,
        leftShort: state.swipeLeftShort,
        leftLong: state.swipeLeftLong,
        onAction: _handleSwipeAction,
        child: Material(
          color: palette.card,
          child: InkWell(
            onTap: widget.onTap,
            onDoubleTap: widget.onUpvote,
            onLongPress: () => _openPostMoreMenu(context),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                15,
                state.compactPosts ? 10 : 13,
                15,
                state.compactPosts ? 9 : 11,
              ),
              child: state.compactPosts
                  ? _buildCompactBody(
                      palette: palette,
                      isRead: isRead,
                      shouldBlur: shouldBlur,
                      upvoteColor: upvoteColor,
                      downvoteColor: downvoteColor,
                    )
                  : _buildLargeBody(
                      palette: palette,
                      isRead: isRead,
                      shouldBlur: shouldBlur,
                      upvoteColor: upvoteColor,
                      downvoteColor: downvoteColor,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLargeBody({
    required dynamic palette,
    required bool isRead,
    required bool shouldBlur,
    required Color upvoteColor,
    required Color downvoteColor,
  }) {
    final p = widget.post;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTitleText(palette, isRead),
        if (p.flairText != null ||
            p.over18 ||
            p.spoiler ||
            p.stickied ||
            p.archiveStatusLabel != null) ...[
          const SizedBox(height: 6),
          _buildBadgesRow(palette),
        ],
        if (p.hasMedia) ...[
          const SizedBox(height: 10),
          _buildMediaPreview(palette, shouldBlur),
        ] else if (p.isSelf && p.selftext.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            p.selftext,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.mutedText,
              fontSize: 13.5,
              height: 1.38,
            ),
          ),
        ] else if (!p.isSelf && p.url.startsWith('http')) ...[
          const SizedBox(height: 9),
          _buildLinkPill(palette),
        ],
        const SizedBox(height: 9),
        // Clean metadata line below media
        _buildSubtleMetaLine(palette),
        const SizedBox(height: 6),
        _buildStatsRow(palette, upvoteColor, downvoteColor),
      ],
    );
  }

  Widget _buildCompactBody({
    required dynamic palette,
    required bool isRead,
    required bool shouldBlur,
    required Color upvoteColor,
    required Color downvoteColor,
  }) {
    final p = widget.post;
    final thumbCandidates = p.previewImageCandidates();
    final thumbOnLeft = widget.appState.compactThumbnailOnLeft;

    Widget? thumbWidget;
    if (thumbCandidates.isNotEmpty) {
      thumbWidget = GestureDetector(
        onTap: shouldBlur
            ? () => setState(() => _revealedBlur = true)
            : _openMediaOrLink,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 72,
            height: 72,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _maybeBlur(
                  shouldBlur: shouldBlur,
                  sigma: shouldBlur ? 6 : 0,
                  child: AthenaResilientImage(
                    appState: widget.appState,
                    candidateUrls: thumbCandidates,
                    enableWaybackFallback: p.isRestoredFromArchive ||
                        p.archiveStatusLabel != null ||
                        p.isDirectImage,
                    memCacheWidth: shouldBlur ? 64 : 220,
                    memCacheHeight: shouldBlur ? 64 : 220,
                    fit: BoxFit.cover,
                    errorWidget: Container(
                      color: palette.elevated,
                      child: Icon(Icons.link_rounded,
                          size: 20, color: palette.mutedText),
                    ),
                  ),
                ),
                if (p.isVideo || p.isRedgifs)
                  const Center(
                    child: Icon(
                      Icons.play_circle_fill_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                if (p.isGallery)
                  const Positioned(
                    right: 4,
                    bottom: 4,
                    child: Icon(
                      Icons.collections_rounded,
                      color: Colors.white,
                      size: 15,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final textColumn = Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTitleText(palette, isRead),
          if (p.flairText != null ||
              p.over18 ||
              p.spoiler ||
              p.stickied ||
              p.archiveStatusLabel != null) ...[
            const SizedBox(height: 4),
            _buildBadgesRow(palette),
          ],
          const SizedBox(height: 5),
          _buildSubtleMetaLine(palette),
          const SizedBox(height: 5),
          _buildStatsRow(palette, upvoteColor, downvoteColor),
        ],
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (thumbWidget != null && thumbOnLeft) ...[
          thumbWidget,
          const SizedBox(width: 12),
        ],
        textColumn,
        if (thumbWidget != null && !thumbOnLeft) ...[
          const SizedBox(width: 12),
          thumbWidget,
        ],
      ],
    );
  }

  /// Avoids allocating an offscreen GPU saveLayer when blur is not active!
  Widget _maybeBlur({
    required bool shouldBlur,
    required double sigma,
    required Widget child,
  }) {
    if (!shouldBlur) return child;
    return ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    );
  }

  Widget _buildTitleText(dynamic palette, bool isRead) {
    return Text(
      widget.post.title,
      style: TextStyle(
        fontSize: widget.appState.compactPosts ? 15.2 : 16.4,
        height: 1.28,
        letterSpacing: -0.2,
        fontWeight:
            widget.appState.boldPostTitles ? FontWeight.w700 : FontWeight.w500,
        color: isRead ? palette.mutedText : palette.text,
      ),
    );
  }

  Widget _buildSubtleMetaLine(dynamic palette) {
    final p = widget.post;
    return Row(
      children: [
        if (widget.showSubreddit) ...[
          GestureDetector(
            onTap: widget.onTapSubreddit,
            child: Text(
              'r/${p.subreddit}',
              style: TextStyle(
                color: palette.text.withValues(alpha: 0.85),
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ),
          Text('  •  ', style: TextStyle(color: palette.mutedText, fontSize: 11)),
        ],
        Flexible(
          child: GestureDetector(
            onTap: _openAuthorProfile,
            child: Text(
              'by ${p.author}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.mutedText, fontSize: 12.5),
            ),
          ),
        ),
        if (p.domain.isNotEmpty && !p.isSelf) ...[
          Text('  •  ', style: TextStyle(color: palette.mutedText, fontSize: 11)),
          Flexible(
            child: Text(
              p.domain,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.mutedText, fontSize: 12),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBadgesRow(dynamic palette) {
    final p = widget.post;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (p.archiveStatusLabel != null)
          _tagChip(
            p.archiveStatusLabel!,
            const Color(0xFF6B7CFF),
            Colors.white,
          ),
        if (p.stickied)
          _tagChip('PINNED', const Color(0xFF2EA043), Colors.white),
        if (p.over18) _tagChip('NSFW', const Color(0xFFE53935), Colors.white),
        if (p.spoiler)
          _tagChip('SPOILER', const Color(0xFFFB8C00), Colors.black),
        if (p.flairText != null) _buildReadableFlair(palette),
      ],
    );
  }

  Widget _buildReadableFlair(dynamic palette) {
    final p = widget.post;
    final bg = FlairContrastHelper.parseHex(p.flairBackgroundColor) ??
        palette.elevated as Color;
    Color fg = (p.flairTextColor == 'light')
        ? Colors.white
        : (p.flairTextColor == 'dark'
            ? Colors.black
            : palette.mutedText as Color);
    if (widget.appState.morphe.readableFlairContrast) {
      fg = FlairContrastHelper.readableTextColor(fg, bg);
    }
    return _tagChip(p.flairText!, bg, fg);
  }

  Widget _tagChip(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  /// Zero-layout-shift media preview supporting:
  /// - Inline swipeable gallery carousels with slide dots & live `1/N` badge
  /// - Auto-muted inline Reddit/Giphy video previews (with 1-tap audio toggle)
  /// - Automatic unsigned `i.redd.it` + Wayback Machine fallback for archived media
  Widget _buildMediaPreview(dynamic palette, bool shouldBlur) {
    final p = widget.post;
    final candidates = p.previewImageCandidates();
    if (candidates.isEmpty && !p.isVideo && !p.isGallery) {
      return _buildLinkPill(palette);
    }

    final isMultiGallery = p.isGallery && p.galleryItems.length > 1;
    final inlineVideoUrl = _resolveInlineVideoUrl(p);
    final enableWayback = p.isRestoredFromArchive ||
        p.archiveStatusLabel != null ||
        p.isDirectImage;

    Widget mediaContent;
    if (isMultiGallery && !shouldBlur) {
      mediaContent = PageView.builder(
        controller: _ensureGalleryController,
        itemCount: p.galleryItems.length,
        onPageChanged: (i) => setState(() => _galleryPage = i),
        itemBuilder: (_, i) {
          final item = p.galleryItems[i];
          return GestureDetector(
            onTap: () => _openMediaOrLink(galleryStartIndex: i),
            child: AthenaResilientImage(
              appState: widget.appState,
              candidateUrls: item.candidateUrls(
                preferCanonical: p.isRestoredFromArchive,
              ),
              enableWaybackFallback: enableWayback,
              memCacheWidth: 960,
              fit: BoxFit.cover,
            ),
          );
        },
      );
    } else if (inlineVideoUrl != null && !shouldBlur) {
      final audioStream = (p.isVideo &&
              p.hlsUrl != null &&
              p.hlsUrl!.startsWith('http') &&
              p.hlsUrl != inlineVideoUrl)
          ? p.hlsUrl
          : null;
      mediaContent = GestureDetector(
        onTap: _openMediaOrLink,
        child: InlineFeedVideoPlayer(
          appState: widget.appState,
          videoUrl: inlineVideoUrl,
          audioVideoUrl: audioStream,
          posterCandidates: candidates,
          enableWaybackFallback: enableWayback,
          onTapOpenFullscreen: _openMediaOrLink,
        ),
      );
    } else {
      // Decode blurred NSFW/spoiler previews at tiny 64px resolution (~225x less GPU blur cost!)
      mediaContent = _maybeBlur(
        shouldBlur: shouldBlur,
        sigma: shouldBlur ? 6 : 0,
        child: AthenaResilientImage(
          appState: widget.appState,
          candidateUrls: candidates,
          enableWaybackFallback: enableWayback,
          memCacheWidth: shouldBlur ? 64 : 960,
          memCacheHeight: shouldBlur ? 64 : 1440,
          fit: BoxFit.cover,
        ),
      );
    }

    final totalSlides = p.galleryItems.length;
    final activeDot = _galleryPage.clamp(0, totalSlides > 0 ? totalSlides - 1 : 0);

    return GestureDetector(
      onTap: shouldBlur
          ? () => setState(() => _revealedBlur = true)
          : (isMultiGallery || inlineVideoUrl != null ? null : _openMediaOrLink),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        clipBehavior: inlineVideoUrl != null ? Clip.hardEdge : Clip.antiAlias,
        child: AspectRatio(
          aspectRatio: p.mediaAspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              mediaContent,
              if (shouldBlur)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      p.over18
                          ? 'NSFW • Tap to reveal'
                          : 'SPOILER • Tap to reveal',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                )
              else if (inlineVideoUrl == null &&
                  (p.isVideo || p.isRedgifs || p.isGiphy))
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                  ),
                ),
              if (isMultiGallery)
                Positioned(
                  right: 10,
                  top: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.appState.morphe.animateGalleryPreviews
                              ? Icons.auto_awesome_motion_rounded
                              : Icons.collections_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${activeDot + 1}/$totalSlides',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (isMultiGallery && !shouldBlur)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 10,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List.generate(
                            totalSlides.clamp(0, 7),
                            (idx) {
                              final isCurrent = totalSlides <= 7
                                  ? idx == activeDot
                                  : (idx ==
                                      ((activeDot / (totalSlides - 1)) * 6)
                                          .round());
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 2.5),
                                width: isCurrent ? 14 : 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String? _resolveInlineVideoUrl(RedditPost p) {
    if (widget.appState.inlineVideoAutoplay == InlineVideoAutoplay.off) {
      return null;
    }
    // Prefer constant-resolution progressive MP4 for muted inline feed previews
    // (avoids ExoPlayer HLS adaptive bitrate switching jitter in short loops!).
    // Unmuting inline automatically switches to muxed HLS (`audioVideoUrl`).
    if (p.isVideo) {
      if (p.videoUrl != null && p.videoUrl!.startsWith('http')) {
        return p.videoUrl;
      }
      if (p.hlsUrl != null && p.hlsUrl!.startsWith('http')) return p.hlsUrl;
    }
    if (p.mp4PreviewUrl != null && p.mp4PreviewUrl!.startsWith('http')) {
      return p.mp4PreviewUrl;
    }
    if (p.isGiphy && widget.appState.morphe.fastGiphyMp4Loading) {
      return GiphyResolverService.directMp4Url(p.url);
    }
    return null;
  }

  Widget _buildLinkPill(dynamic palette) {
    final p = widget.post;
    final hasShield =
        widget.appState.useInAppBrowser && widget.appState.ublockEnabled;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: _openMediaOrLink,
      onLongPress: () => showArchiveLinkContextMenu(
        context: context,
        appState: widget.appState,
        url: p.url,
        title: p.title,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: palette.elevated.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              p.isYouTube
                  ? Icons.smart_display_rounded
                  : (hasShield ? Icons.shield_rounded : Icons.link_rounded),
              color: p.isYouTube
                  ? const Color(0xFFFF4D4F)
                  : (hasShield ? const Color(0xFF34C759) : palette.accent),
              size: 16,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                p.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.text, fontSize: 12.5),
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: palette.mutedText, size: 17),
          ],
        ),
      ),
    );
  }

  /// Clean stats & subtle action row.
  Widget _buildStatsRow(
    dynamic palette,
    Color upvoteColor,
    Color downvoteColor,
  ) {
    final p = widget.post;
    final scoreColor = p.likes == true
        ? upvoteColor
        : (p.likes == false ? downvoteColor : palette.mutedText);

    return Row(
      children: [
        GestureDetector(
          onTap: widget.onUpvote,
          child: Row(
            children: [
              Icon(
                Icons.arrow_upward_rounded,
                size: 16,
                color: p.likes == true ? upvoteColor : palette.mutedText,
              ),
              const SizedBox(width: 3),
              Text(
                _formatScore(p.score),
                style: TextStyle(
                  color: scoreColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        GestureDetector(
          onTap: widget.onTap,
          child: Row(
            children: [
              Icon(
                Icons.chat_bubble_outline_rounded,
                size: 14.5,
                color: palette.mutedText,
              ),
              const SizedBox(width: 4),
              Text(
                '${p.numComments}',
                style: TextStyle(
                  color: palette.mutedText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        GestureDetector(
          onTap: () {
            final local = p.createdUtc.toLocal();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Posted ${local.toString().substring(0, 19)} '
                  '(${(p.upvoteRatio * 100).round()}% upvoted)',
                ),
              ),
            );
          },
          child: Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 14,
                color: palette.mutedText,
              ),
              const SizedBox(width: 3),
              Text(
                _relativeTime(p.createdUtc),
                style: TextStyle(
                  color: palette.mutedText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onUpvote,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(
              Icons.arrow_upward_rounded,
              size: 18,
              color: p.likes == true ? upvoteColor : palette.mutedText,
            ),
          ),
        ),
        const SizedBox(width: 2),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onDownvote,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(
              Icons.arrow_downward_rounded,
              size: 18,
              color: p.likes == false ? downvoteColor : palette.mutedText,
            ),
          ),
        ),
        const SizedBox(width: 2),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onSave,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(
              p.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              size: 18,
              color: p.saved ? palette.save : palette.mutedText,
            ),
          ),
        ),
        const SizedBox(width: 2),
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openPostMoreMenu(context),
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Icon(
              Icons.more_horiz_rounded,
              size: 18,
              color: palette.mutedText,
            ),
          ),
        ),
      ],
    );
  }

  void _openPostMoreMenu(BuildContext context) {
    final p = widget.post;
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
                subtitle: const Text(
                  'Posts, comments & Hidden/Removed archive recovery',
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openAuthorProfile();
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
              title: const Text(
                'Browser & Archive links (uBlock / Wayback / Archive.is)',
              ),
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
            const Divider(),
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('Hide post'),
              onTap: () {
                Navigator.of(ctx).pop();
                widget.onHide();
              },
            ),
            ListTile(
              leading: const Icon(Icons.block_rounded),
              title: Text('Filter r/${p.subreddit}'),
              onTap: () {
                Navigator.of(ctx).pop();
                widget.appState.addFilteredSubreddit(p.subreddit);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Filtered r/${p.subreddit}')),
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
}
