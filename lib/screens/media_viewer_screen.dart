import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../widgets/archive_link_sheet.dart';
import '../widgets/athena_resilient_image.dart';
import '../widgets/inline_feed_video_player.dart';

/// Fullscreen Athena Media Viewer supporting:
/// - Smooth pinch-to-zoom (up to 6x) + double-tap focal-point zoom (1x <-> 2.5x)
///   with automatic gesture arbitration (locks swipe-to-dismiss & gallery paging
///   while zoomed so panning never conflicts!)
/// - Single images, Reddit galleries, `v.redd.it` videos, Redgifs, and Giphy MP4
/// - Pro video player: scrubbable seek bar with timestamps & buffer progress,
///   double-tap left/right ±10s skip, playback speed (0.5x–2x), loop toggle,
///   fit/fill zoom toggle, mute/unmute, and auto-hiding controls
/// - Lifecycle-safe ExoPlayer teardown on background & seamless resume-seek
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
    with WidgetsBindingObserver, TickerProviderStateMixin {
  static const List<double> _playbackSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  late PageController _pageController;
  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0);
  late final AnimationController _snapBackCtrl;
  Animation<double>? _snapBackAnim;

  int _currentIndex = 0;
  bool _showOverlay = true;
  bool _downloading = false;
  bool _isZoomed = false;

  // Video state
  VideoPlayerController? _videoController;
  bool _videoLoading = false;
  String? _videoError;
  bool _muted = false;
  bool _looping = true;
  bool _fillVideo = false;
  int _speedIndex = 2; // 1.0x
  bool _shouldUseVideo = false;
  bool _fellBackToImage = false;
  bool _isBackgrounded = false;
  bool _isScrubbing = false;
  double _scrubMs = 0;
  String? _skipIndicator;
  Timer? _skipIndicatorTimer;
  Timer? _autoHideTimer;
  Timer? _resumeTimer;
  Duration _savedPosition = Duration.zero;
  int _videoInitEpoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _snapBackCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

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
    _autoHideTimer?.cancel();
    _skipIndicatorTimer?.cancel();
    _snapBackCtrl.dispose();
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

  void _scheduleOverlayAutoHide() {
    _autoHideTimer?.cancel();
    if (!_shouldUseVideo || _fellBackToImage) return;
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isPlaying || _isScrubbing) return;
    _autoHideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted &&
          _showOverlay &&
          !_isScrubbing &&
          (_videoController?.value.isPlaying ?? false)) {
        setState(() => _showOverlay = false);
      }
    });
  }

  void _toggleOverlay() {
    setState(() => _showOverlay = !_showOverlay);
    if (_showOverlay) {
      _scheduleOverlayAutoHide();
    } else {
      _autoHideTimer?.cancel();
    }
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

      await readyController.setLooping(_looping);
      await readyController.setVolume(_muted ? 0.0 : 1.0);
      await readyController.setPlaybackSpeed(_playbackSpeeds[_speedIndex]);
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
      _scheduleOverlayAutoHide();
    } catch (e) {
      if (readyController != null) {
        unawaited(readyController.dispose().catchError((_) {}));
      }
      if (!mounted || epoch != _videoInitEpoch) return;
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

  void _seekRelative(int seconds) {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final dur = ctrl.value.duration;
    var target = ctrl.value.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    ctrl.seekTo(target);
    HapticFeedback.selectionClick();
    _skipIndicatorTimer?.cancel();
    setState(() {
      _skipIndicator = seconds < 0 ? '« ${seconds.abs()}s' : '${seconds}s »';
    });
    _skipIndicatorTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _skipIndicator = null);
    });
    _scheduleOverlayAutoHide();
  }

  void _cyclePlaybackSpeed() {
    final ctrl = _videoController;
    final nextIdx = (_speedIndex + 1) % _playbackSpeeds.length;
    final speed = _playbackSpeeds[nextIdx];
    HapticFeedback.selectionClick();
    setState(() => _speedIndex = nextIdx);
    ctrl?.setPlaybackSpeed(speed);
    _scheduleOverlayAutoHide();
  }

  void _toggleLooping() {
    final next = !_looping;
    HapticFeedback.selectionClick();
    setState(() => _looping = next);
    _videoController?.setLooping(next);
    _scheduleOverlayAutoHide();
  }

  void _togglePlayPause() {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isPlaying) {
      ctrl.pause();
      _autoHideTimer?.cancel();
      if (!_showOverlay) setState(() => _showOverlay = true);
    } else {
      if (ctrl.value.duration > Duration.zero &&
          ctrl.value.position >= ctrl.value.duration) {
        ctrl.seekTo(Duration.zero);
      }
      ctrl.play();
      _scheduleOverlayAutoHide();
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

  void _animateSnapBack() {
    final start = _dragOffsetY.value;
    if (start == 0) return;
    _snapBackCtrl.stop();
    _snapBackAnim = Tween<double>(begin: start, end: 0).animate(
      CurvedAnimation(parent: _snapBackCtrl, curve: Curves.easeOutCubic),
    )..addListener(() {
        _dragOffsetY.value = _snapBackAnim!.value;
      });
    _snapBackCtrl.forward(from: 0);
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
      _animateSnapBack();
    }
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:$ss';
    }
    return '$m:$ss';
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
            behavior: HitTestBehavior.translucent,
            // Only intercept vertical swipe-to-dismiss when NOT zoomed in and
            // NOT actively scrubbing the video timeline!
            onVerticalDragUpdate: (_isZoomed || _isScrubbing)
                ? null
                : (d) => _dragOffsetY.value += d.delta.dy,
            onVerticalDragEnd:
                (_isZoomed || _isScrubbing) ? null : _onVerticalDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Transform.translate(
                  offset: Offset(0, dragY),
                  child: child,
                ),

                // Top HUD bar with smooth fade
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    ignoring: !_showOverlay,
                    child: AnimatedOpacity(
                      opacity: _showOverlay ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: Container(
                        padding: EdgeInsets.only(
                          top: topPad + 4,
                          left: 8,
                          right: 8,
                          bottom: 12,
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
                  ),
                ),

                // Double-tap ±10s skip feedback pill
                if (_skipIndicator != null)
                  Center(
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Text(
                          _skipIndicator!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Bottom pro video controls with smooth fade
                if (isVideoMode && _videoController != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: bottomPad + 12,
                    child: IgnorePointer(
                      ignoring: !_showOverlay,
                      child: AnimatedOpacity(
                        opacity: _showOverlay ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: _buildVideoControls(),
                      ),
                    ),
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
    final maxDim = (size.width * dpr * 2.0).round().clamp(1440, 2400);

    return _ZoomableMediaImage(
      key: ValueKey('zoom_$index'),
      onSingleTap: _toggleOverlay,
      onZoomChanged: (zoomed) {
        if (_isZoomed != zoomed && mounted) {
          setState(() => _isZoomed = zoomed);
        }
      },
      child: AthenaResilientImage(
        appState: widget.appState,
        candidateUrls: candidates,
        enableWaybackFallback: allowWayback,
        memCacheWidth: maxDim,
        memCacheHeight: 2400,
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
    );
  }

  Widget _buildGalleryBody() {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return PageView.builder(
      controller: _pageController,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: widget.galleryItems.length,
      onPageChanged: (i) {
        setState(() {
          _currentIndex = i;
          _isZoomed = false;
        });
      },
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: Colors.white54, size: 42),
              const SizedBox(height: 12),
              Text(
                _videoError!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _initVideo(seekTo: _savedPosition),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry video'),
              ),
            ],
          ),
        ),
      );
    }
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    final videoW = ctrl.value.size.width > 0 ? ctrl.value.size.width : 1280.0;
    final videoH = ctrl.value.size.height > 0 ? ctrl.value.size.height : 720.0;
    final aspect = ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 16 / 9;

    final videoSurface = _fillVideo
        ? SizedBox.expand(
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: videoW,
                height: videoH,
                child: VideoPlayer(ctrl),
              ),
            ),
          )
        : Center(
            child: AspectRatio(
              aspectRatio: aspect,
              child: VideoPlayer(ctrl),
            ),
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleOverlay,
      onDoubleTapDown: (details) {
        final screenW = MediaQuery.sizeOf(context).width;
        final dx = details.localPosition.dx;
        if (dx < screenW * 0.35) {
          _seekRelative(-10);
        } else if (dx > screenW * 0.65) {
          _seekRelative(10);
        } else {
          _togglePlayPause();
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: videoSurface),

          // Center buffering / play-pause overlay
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: ctrl,
            builder: (_, value, _) {
              if (value.isBuffering && value.isPlaying) {
                return const Center(
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Colors.white,
                    ),
                  ),
                );
              }
              if (!_showOverlay && value.isPlaying) {
                return const SizedBox.shrink();
              }
              return Center(
                child: GestureDetector(
                  onTap: _togglePlayPause,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 40,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildVideoControls() {
    final ctrl = _videoController!;
    final accent = widget.appState.palette.accent;
    final speed = _playbackSpeeds[_speedIndex];
    final speedLabel =
        speed == 1.0 ? '1×' : '${speed.toStringAsFixed(speed % 0.5 == 0 ? 1 : 2)}×';

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: ctrl,
      builder: (_, value, _) {
        final durationMs = value.duration.inMilliseconds.clamp(1, 1 << 30);
        final activeMs = _isScrubbing
            ? _scrubMs.clamp(0.0, durationMs.toDouble())
            : value.position.inMilliseconds
                .clamp(0, durationMs)
                .toDouble();
        final bufferedMs = value.buffered.isNotEmpty
            ? value.buffered.last.end.inMilliseconds
                .clamp(0, durationMs)
                .toDouble()
            : 0.0;

        return Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.10),
              width: 0.6,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Scrubbable timeline with buffer bar & timestamps
              Row(
                children: [
                  Text(
                    _formatDuration(Duration(milliseconds: activeMs.round())),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6.5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                        activeTrackColor: accent,
                        secondaryActiveTrackColor: Colors.white38,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        min: 0,
                        max: durationMs.toDouble(),
                        value: activeMs,
                        secondaryTrackValue: bufferedMs,
                        onChangeStart: (v) {
                          _autoHideTimer?.cancel();
                          setState(() {
                            _isScrubbing = true;
                            _scrubMs = v;
                          });
                        },
                        onChanged: (v) => setState(() => _scrubMs = v),
                        onChangeEnd: (v) {
                          setState(() => _isScrubbing = false);
                          ctrl.seekTo(Duration(milliseconds: v.round()));
                          _scheduleOverlayAutoHide();
                        },
                      ),
                    ),
                  ),
                  Text(
                    _formatDuration(value.duration),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              // Pro controls row: Speed, -10s, Play/Pause, +10s, Loop, Fit/Fill, Mute
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _cyclePlaybackSpeed,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: speed != 1.0
                            ? accent.withValues(alpha: 0.25)
                            : Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        speedLabel,
                        style: TextStyle(
                          color: speed != 1.0 ? accent : Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Rewind 10s',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.replay_10_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () => _seekRelative(-10),
                  ),
                  IconButton(
                    tooltip: value.isPlaying ? 'Pause' : 'Play',
                    icon: Icon(
                      value.isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                    onPressed: _togglePlayPause,
                  ),
                  IconButton(
                    tooltip: 'Forward 10s',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.forward_10_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () => _seekRelative(10),
                  ),
                  IconButton(
                    tooltip: _looping ? 'Loop: On' : 'Loop: Off',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _looping
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      color: _looping ? accent : Colors.white60,
                      size: 21,
                    ),
                    onPressed: _toggleLooping,
                  ),
                  IconButton(
                    tooltip: _fillVideo ? 'Fit to screen' : 'Zoom to fill',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _fillVideo
                          ? Icons.fit_screen_rounded
                          : Icons.crop_free_rounded,
                      color: _fillVideo ? accent : Colors.white,
                      size: 21,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() => _fillVideo = !_fillVideo);
                      _scheduleOverlayAutoHide();
                    },
                  ),
                  IconButton(
                    tooltip: _muted ? 'Unmute' : 'Mute',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: Colors.white,
                      size: 21,
                    ),
                    onPressed: () {
                      setState(() => _muted = !_muted);
                      ctrl.setVolume(_muted ? 0 : 1);
                      _scheduleOverlayAutoHide();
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

/// Smooth pinch-to-zoom + focal-point double-tap image container that cleanly
/// hands single-finger drags to gallery PageView / vertical swipe-to-dismiss
/// while unzoomed, and claims full 2D panning once zoomed in.
class _ZoomableMediaImage extends StatefulWidget {
  final Widget child;
  final VoidCallback onSingleTap;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomableMediaImage({
    super.key,
    required this.child,
    required this.onSingleTap,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomableMediaImage> createState() => _ZoomableMediaImageState();
}

class _ZoomableMediaImageState extends State<_ZoomableMediaImage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformCtrl = TransformationController();
  late final AnimationController _zoomAnimCtrl;
  Animation<Matrix4>? _zoomAnim;
  TapDownDetails? _doubleTapDetails;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _zoomAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        if (_zoomAnim != null) {
          _transformCtrl.value = _zoomAnim!.value;
        }
      });
    _transformCtrl.addListener(_handleTransformChanged);
  }

  @override
  void dispose() {
    _transformCtrl.removeListener(_handleTransformChanged);
    _transformCtrl.dispose();
    _zoomAnimCtrl.dispose();
    super.dispose();
  }

  void _handleTransformChanged() {
    final scale = _transformCtrl.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.03;
    if (zoomed != _isZoomed) {
      _isZoomed = zoomed;
      if (mounted) setState(() {});
      widget.onZoomChanged(zoomed);
    }
  }

  void _handleDoubleTap() {
    _zoomAnimCtrl.stop();
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    Matrix4 target;

    if (currentScale > 1.15) {
      target = Matrix4.identity();
    } else {
      const targetScale = 2.5;
      final tapPos = _doubleTapDetails?.localPosition ??
          (context.size != null
              ? Offset(context.size!.width / 2, context.size!.height / 2)
              : Offset.zero);
      final dx = -tapPos.dx * (targetScale - 1.0);
      final dy = -tapPos.dy * (targetScale - 1.0);
      target = Matrix4.identity()
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(targetScale, targetScale, 1, 1);
    }

    _zoomAnim = Matrix4Tween(
      begin: _transformCtrl.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _zoomAnimCtrl, curve: Curves.easeOutCubic),
    );
    _zoomAnimCtrl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onSingleTap,
      onDoubleTapDown: (d) => _doubleTapDetails = d,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformCtrl,
        panEnabled: _isZoomed,
        scaleEnabled: true,
        minScale: 1.0,
        maxScale: 6.0,
        clipBehavior: Clip.none,
        child: SizedBox.expand(
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}
