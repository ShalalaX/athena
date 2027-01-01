import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../widgets/archive_link_sheet.dart';
import '../widgets/athena_resilient_image.dart';
import '../widgets/inline_feed_video_player.dart';

/// Fullscreen Athena Media Viewer supporting:
/// - Single images, Reddit galleries, `v.redd.it` videos, Redgifs, and Giphy MP4
/// - Morphe `Tune Boost image dismissal` (sensitivity 12..100: flick + 10-15% drag)
/// - Morphe `Automatically undelete Imgur images` (Wayback Machine CDX fallback)
/// - Morphe `Fix Redgifs API` (fresh temporary token resolution)
/// - Morphe `Fix Boost video rewind back buffer` (instant -10s / -30s rewind)
/// - Morphe `Fix missing audio in video downloads` + visible completion notification
class MediaViewerScreen extends StatefulWidget {
  final AppState appState;
  final String mediaUrl;
  final String? fallbackMediaUrl;
  final String? title;
  final bool isVideo;
  final List<RedditGalleryItem> galleryItems;
  final int initialIndex;
  final bool preferArchivedRecovery;

  const MediaViewerScreen({
    super.key,
    required this.appState,
    required this.mediaUrl,
    this.fallbackMediaUrl,
    this.title,
    this.isVideo = false,
    this.galleryItems = const [],
    this.initialIndex = 0,
    this.preferArchivedRecovery = false,
  });

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  late PageController _pageController;
  int _currentIndex = 0;
  double _dragOffsetY = 0;
  bool _showOverlay = true;
  bool _downloading = false;

  // Video state
  VideoPlayerController? _videoController;
  bool _videoLoading = false;
  String? _videoError;
  bool _muted = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    if (widget.isVideo ||
        widget.mediaUrl.contains('redgifs.com') ||
        (widget.appState.morphe.fastGiphyMp4Loading &&
            widget.mediaUrl.contains('giphy.com'))) {
      _initVideo();
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _videoController?.dispose();
    super.dispose();
  }

  String get _activeUrl {
    if (widget.galleryItems.isNotEmpty) {
      final item = widget.galleryItems[_currentIndex];
      return widget.preferArchivedRecovery
          ? (item.canonicalUrl ?? item.url)
          : item.url;
    }
    return widget.mediaUrl;
  }

  Future<void> _initVideo() async {
    InlineVideoCoordinator.releaseAll();
    setState(() {
      _videoLoading = true;
      _videoError = null;
    });

    try {
      var resolvedUrl = widget.mediaUrl;
      if (resolvedUrl.contains('redgifs.com') &&
          widget.appState.morphe.fixRedgifsApi) {
        final direct = await widget.appState.redgifs.resolveDirectVideoUrl(
          resolvedUrl,
          userAgent: widget.appState.spoofConfig.userAgent,
        );
        if (direct != null) resolvedUrl = direct;
      } else if (resolvedUrl.contains('giphy.com') &&
          widget.appState.morphe.fastGiphyMp4Loading) {
        resolvedUrl =
            GiphyResolverService.directMp4Url(resolvedUrl) ?? resolvedUrl;
      }

      final candidates = <String>[
        resolvedUrl,
        if (widget.fallbackMediaUrl != null &&
            widget.fallbackMediaUrl!.startsWith('http') &&
            widget.fallbackMediaUrl != resolvedUrl)
          widget.fallbackMediaUrl!,
      ];

      VideoPlayerController? readyController;
      Object? lastErr;
      for (final candidate in candidates) {
        final controller = VideoPlayerController.networkUrl(
          Uri.parse(candidate),
          httpHeaders: {
            'User-Agent': widget.appState.spoofConfig.userAgent,
          },
        );
        try {
          await controller.initialize();
          readyController = controller;
          break;
        } catch (e) {
          lastErr = e;
          controller.dispose();
        }
      }

      if (readyController == null) {
        throw lastErr ?? Exception('Unable to initialize video stream');
      }
      await readyController.setLooping(true);
      await readyController.play();
      if (!mounted) {
        readyController.dispose();
        return;
      }
      setState(() {
        _videoController = readyController;
        _videoLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _videoLoading = false;
        _videoError = 'Video could not be played inline: $e';
      });
    }
  }

  Future<void> _downloadActiveMedia() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final file = await widget.appState.downloads.downloadMedia(
        url: _activeUrl,
        filenamePrefix: 'athena',
        userAgent: widget.appState.spoofConfig.userAgent,
        morphe: widget.appState.morphe,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved: ${file.uri.pathSegments.last}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final screenH = MediaQuery.of(context).size.height;
    final sensitivity = widget.appState.morphe.imageDismissSensitivity;
    final backFactor = ImageDismissTuningHelper.backFactor(sensitivity);
    final flingEnabled = ImageDismissTuningHelper.isFlingEnabled(sensitivity);
    final flingVelocity =
        ImageDismissTuningHelper.flingVelocityThreshold(sensitivity);

    final velocity = details.velocity.pixelsPerSecond.dy.abs();
    final distanceRatio = _dragOffsetY.abs() / screenH;

    final shouldDismiss = distanceRatio >= backFactor ||
        (flingEnabled && velocity >= flingVelocity && _dragOffsetY.abs() > 24);

    if (shouldDismiss) {
      Navigator.of(context).pop();
    } else {
      setState(() => _dragOffsetY = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final opacity =
        (1.0 - (_dragOffsetY.abs() / 420.0)).clamp(0.25, 1.0);
    final isVideoMode = _videoController != null || _videoLoading || _videoError != null;

    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: opacity),
      body: GestureDetector(
        onTap: () => setState(() => _showOverlay = !_showOverlay),
        onVerticalDragUpdate: (d) =>
            setState(() => _dragOffsetY += d.delta.dy),
        onVerticalDragEnd: _onVerticalDragEnd,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: isVideoMode
                  ? _buildVideoBody()
                  : widget.galleryItems.isNotEmpty
                      ? _buildGalleryBody()
                      : _buildSingleImage(0, widget.mediaUrl),
            ),

            // Top Chrome
            if (_showOverlay)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 4,
                    left: 8,
                    right: 8,
                    bottom: 8,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          widget.galleryItems.isNotEmpty
                              ? '${_currentIndex + 1} / ${widget.galleryItems.length}  ${widget.title ?? ''}'
                              : (widget.title ?? 'Media'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Download',
                        icon: _downloading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.download_rounded,
                                color: Colors.white),
                        onPressed: _downloadActiveMedia,
                      ),
                      IconButton(
                        tooltip: 'Share',
                        icon: const Icon(Icons.share_rounded, color: Colors.white),
                        onPressed: () => Share.share(_activeUrl),
                      ),
                      IconButton(
                        tooltip: 'Archive & link options',
                        icon: const Icon(Icons.more_vert_rounded,
                            color: Colors.white),
                        onPressed: () => showArchiveLinkContextMenu(
                          context: context,
                          appState: widget.appState,
                          url: _activeUrl,
                          title: widget.title,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Video controls overlay with Morphe 30s instant rewind
            if (_showOverlay && _videoController != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 16,
                child: _buildVideoControls(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSingleImage(int index, String url, {RedditGalleryItem? item}) {
    final candidates = item != null
        ? item.candidateUrls(preferCanonical: widget.preferArchivedRecovery)
        : RedditPost.buildMediaFallbackChain(
            primaryUrl: url,
            preferUnsignedFirst: widget.preferArchivedRecovery,
          );
    final allowWayback = widget.preferArchivedRecovery ||
        url.toLowerCase().contains('i.redd.it') ||
        url.toLowerCase().contains('preview.redd.it') ||
        (widget.appState.morphe.autoUndeleteImgurImages &&
            url.toLowerCase().contains('imgur.com'));

    return InteractiveViewer(
      minScale: 0.8,
      maxScale: 5.0,
      child: Center(
        child: AthenaResilientImage(
          appState: widget.appState,
          candidateUrls: candidates,
          enableWaybackFallback: allowWayback,
          fit: BoxFit.contain,
          placeholder: const Center(child: CircularProgressIndicator()),
          errorWidget: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined,
                  color: Colors.white54, size: 48),
              const SizedBox(height: 10),
              Text(
                allowWayback
                    ? 'Image not found on Reddit or Wayback Machine'
                    : 'Unable to load image',
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGalleryBody() {
    return PageView.builder(
      controller: _pageController,
      itemCount: widget.galleryItems.length,
      onPageChanged: (i) => setState(() => _currentIndex = i),
      itemBuilder: (context, i) {
        final item = widget.galleryItems[i];
        return Stack(
          fit: StackFit.expand,
          children: [
            _buildSingleImage(i, item.url, item: item),
            if (item.caption != null && item.caption!.isNotEmpty && _showOverlay)
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 18,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    item.caption!,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildVideoBody() {
    if (_videoLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_videoError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _videoError!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    final ctrl = _videoController!;
    return Center(
      child: AspectRatio(
        aspectRatio: ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 16 / 9,
        child: VideoPlayer(ctrl),
      ),
    );
  }

  Widget _buildVideoControls() {
    final ctrl = _videoController!;
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: ctrl,
      builder: (_, value, _) {
        final durationMs = value.duration.inMilliseconds.clamp(1, 1 << 30);
        final posMs = value.position.inMilliseconds.clamp(0, durationMs);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                min: 0,
                max: durationMs.toDouble(),
                value: posMs.toDouble(),
                onChanged: (v) =>
                    ctrl.seekTo(Duration(milliseconds: v.round())),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Rewind 30s (Morphe back-buffer)',
                    icon: const Icon(Icons.replay_30_rounded,
                        color: Colors.white),
                    onPressed: () {
                      final target = value.position - const Duration(seconds: 30);
                      ctrl.seekTo(target < Duration.zero ? Duration.zero : target);
                    },
                  ),
                  IconButton(
                    icon: Icon(
                      value.isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                    onPressed: () {
                      if (value.isPlaying) {
                        ctrl.pause();
                      } else {
                        ctrl.play();
                      }
                    },
                  ),
                  IconButton(
                    tooltip: _muted ? 'Unmute' : 'Mute',
                    icon: Icon(
                      _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () {
                      setState(() => _muted = !_muted);
                      ctrl.setVolume(_muted ? 0 : 1);
                    },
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
