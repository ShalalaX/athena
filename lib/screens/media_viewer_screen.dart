import 'dart:async';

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
/// - Lifecycle-safe ExoPlayer teardown on background & seamless resume-seek
/// - DPR-capped image decoding (prevents 40MP GPU texture OOMs)
/// - Automatic fallback from failed GIF MP4 video back to animated GIF image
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

class _MediaViewerScreenState extends State<MediaViewerScreen>
    with WidgetsBindingObserver {
  late PageController _pageController;
  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0);
  int _currentIndex = 0;
  bool _showOverlay = true;
  bool _downloading = false;

  // Video state
  VideoPlayerController? _videoController;
  bool _videoLoading = false;
  String? _videoError;
  bool _muted = false;
  bool _shouldUseVideo = false;
  bool _fellBackToImage = false;
  bool _isBackgrounded = false;
  Timer? _resumeTimer;
  Duration _savedPosition = Duration.zero;
  int _videoInitEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);

    final lowerUrl = widget.mediaUrl.toLowerCase();
    final isExplicitVideoUrl = lowerUrl.endsWith('.mp4') ||
        lowerUrl.endsWith('.m3u8') ||
        lowerUrl.contains('v.redd.it') ||
        lowerUrl.contains('redgifs.com');

    _shouldUseVideo = widget.isVideo || isExplicitVideoUrl;
    if (_shouldUseVideo) {
      _initVideo();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_shouldUseVideo || _fellBackToImage) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _isBackgrounded = true;
      _resumeTimer?.cancel();
      _resumeTimer = null;
      final ctrl = _videoController;
      if (ctrl != null && ctrl.value.isInitialized) {
        _savedPosition = ctrl.value.position;
      }
      _disposeVideoController();
      _videoLoading = false;
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      _isBackgrounded = false;
      _resumeTimer?.cancel();
      if (_videoController == null && !_videoLoading && _videoError == null) {
        _resumeTimer = Timer(const Duration(milliseconds: 220), () {
          if (mounted &&
              !_isBackgrounded &&
              _videoController == null &&
              !_videoLoading) {
            _initVideo(seekTo: _savedPosition);
          }
        });
      }
    }
  }

  void _disposeVideoController() {
    _videoInitEpoch++;
    final ctrl = _videoController;
    _videoController = null;
    if (ctrl != null) {
      unawaited(ctrl.pause().catchError((_) {}));
      unawaited(ctrl.dispose().catchError((_) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumeTimer?.cancel();
    _dragOffsetY.dispose();
    _pageController.dispose();
    _disposeVideoController();
    super.dispose();
  }

  String get _activeUrl {
    if (widget.galleryItems.isNotEmpty) {
      final item = widget.galleryItems[_currentIndex];
      return widget.preferArchivedRecovery
          ? (item.canonicalUrl ?? item.url)
          : item.url;
    }
    if (_fellBackToImage &&
        widget.fallbackMediaUrl != null &&
        widget.fallbackMediaUrl!.startsWith('http')) {
      return widget.fallbackMediaUrl!;
    }
    return widget.mediaUrl;
  }

  Future<void> _initVideo({Duration? seekTo}) async {
    InlineVideoCoordinator.releaseAll();
    final epoch = ++_videoInitEpoch;
    setState(() {
      _videoLoading = true;
      _videoError = null;
    });

    VideoPlayerController? readyController;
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

      if (!mounted || epoch != _videoInitEpoch) return;

      final candidates = <String>[
        resolvedUrl,
        if (widget.fallbackMediaUrl != null &&
            widget.fallbackMediaUrl!.startsWith('http') &&
            widget.fallbackMediaUrl != resolvedUrl &&
            !widget.fallbackMediaUrl!.toLowerCase().endsWith('.gif'))
          widget.fallbackMediaUrl!,
      ];

      Object? lastErr;
      for (final candidate in candidates) {
        if (!mounted || epoch != _videoInitEpoch) return;
        final controller = VideoPlayerController.networkUrl(
          Uri.parse(candidate),
          httpHeaders: {
            'User-Agent': widget.appState.spoofConfig.userAgent,
          },
        );
        try {
          await controller.initialize();
          if (!mounted || epoch != _videoInitEpoch) {
            unawaited(controller.dispose().catchError((_) {}));
            return;
          }
          readyController = controller;
          break;
        } catch (e) {
          lastErr = e;
          unawaited(controller.dispose().catchError((_) {}));
        }
      }

      if (readyController == null) {
        throw lastErr ?? Exception('Unable to initialize video stream');
      }

      await readyController.setLooping(true);
      await readyController.setVolume(_muted ? 0.0 : 1.0);
      if (seekTo != null && seekTo > Duration.zero) {
        await readyController.seekTo(seekTo);
      }
      await readyController.play();

      if (!mounted || epoch != _videoInitEpoch) {
        unawaited(readyController.dispose().catchError((_) {}));
        return;
      }
      setState(() {
        _videoController = readyController;
        _videoLoading = false;
      });
    } catch (e) {
      if (readyController != null) {
        unawaited(readyController.dispose().catchError((_) {}));
      }
      if (!mounted || epoch != _videoInitEpoch) return;
      // If a GIF/image fallback URL is available, gracefully fall back to image mode
      final fallback = widget.fallbackMediaUrl;
      if (fallback != null &&
          fallback.startsWith('http') &&
          (fallback.toLowerCase().contains('.gif') ||
              fallback.toLowerCase().contains('.webp') ||
              fallback.toLowerCase().contains('.png') ||
              fallback.toLowerCase().contains('.jpg'))) {
        setState(() {
          _videoLoading = false;
          _videoError = null;
          _fellBackToImage = true;
        });
        return;
      }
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
    final screenH = MediaQuery.sizeOf(context).height;
    final sensitivity = widget.appState.morphe.imageDismissSensitivity;
    final backFactor = ImageDismissTuningHelper.backFactor(sensitivity);
    final flingEnabled = ImageDismissTuningHelper.isFlingEnabled(sensitivity);
    final flingVelocity =
        ImageDismissTuningHelper.flingVelocityThreshold(sensitivity);

    final velocity = details.velocity.pixelsPerSecond.dy.abs();
    final dragY = _dragOffsetY.value;
    final distanceRatio = dragY.abs() / screenH;

    final shouldDismiss = distanceRatio >= backFactor ||
        (flingEnabled && velocity >= flingVelocity && dragY.abs() > 24);

    if (shouldDismiss) {
      Navigator.of(context).pop();
    } else {
      _dragOffsetY.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVideoMode = _shouldUseVideo && !_fellBackToImage;
    final mediaBody = isVideoMode
        ? _buildVideoBody()
        : widget.galleryItems.isNotEmpty
            ? _buildGalleryBody()
            : _buildSingleImage(0, _activeUrl);
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return ValueListenableBuilder<double>(
      valueListenable: _dragOffsetY,
      child: mediaBody,
      builder: (context, dragY, child) {
        final opacity = (1.0 - (dragY.abs() / 420.0)).clamp(0.25, 1.0);
        return Scaffold(
          backgroundColor: Colors.black.withValues(alpha: opacity),
          body: GestureDetector(
            onTap: () => setState(() => _showOverlay = !_showOverlay),
            onVerticalDragUpdate: (d) => _dragOffsetY.value += d.delta.dy,
            onVerticalDragEnd: _onVerticalDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Transform.translate(
                  offset: Offset(0, dragY),
                  child: child,
                ),

                if (_showOverlay)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: EdgeInsets.only(
                        top: topPad + 4,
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
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                            ),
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
                                : const Icon(
                                    Icons.download_rounded,
                                    color: Colors.white,
                                  ),
                            onPressed: _downloadActiveMedia,
                          ),
                          IconButton(
                            tooltip: 'Share',
                            icon: const Icon(
                              Icons.share_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () => Share.share(_activeUrl),
                          ),
                          IconButton(
                            tooltip: 'Archive & link options',
                            icon: const Icon(
                              Icons.more_vert_rounded,
                              color: Colors.white,
                            ),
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

                if (_showOverlay && _videoController != null)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: bottomPad + 16,
                    child: _buildVideoControls(),
                  ),
              ],
            ),
          ),
        );
      },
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

    // Cap decoded GPU texture size based on screen DPR (prevents 40MP OOM/GPU hang)
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final maxDim = (size.width * dpr * 1.5).round().clamp(1080, 2048);

    return InteractiveViewer(
      minScale: 0.8,
      maxScale: 5.0,
      child: Center(
        child: AthenaResilientImage(
          appState: widget.appState,
          candidateUrls: candidates,
          enableWaybackFallback: allowWayback,
          memCacheWidth: maxDim,
          memCacheHeight: 2048,
          httpHeaders: {'User-Agent': widget.appState.spoofConfig.userAgent},
          fit: BoxFit.contain,
          placeholder: const Center(child: CircularProgressIndicator()),
          errorWidget: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.broken_image_outlined,
                color: Colors.white54,
                size: 48,
              ),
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
    final bottomPad = MediaQuery.paddingOf(context).bottom;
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
                bottom: bottomPad + 18,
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
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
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
                    icon: const Icon(
                      Icons.replay_30_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () {
                      final target =
                          value.position - const Duration(seconds: 30);
                      ctrl.seekTo(
                        target < Duration.zero ? Duration.zero : target,
                      );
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
                      _muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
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
