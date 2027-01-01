import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import 'athena_resilient_image.dart';

/// Global single-decoder coordinator ensuring at most ONE inline feed video
/// holds an Android MediaCodec hardware decoder at any time. Eliminates video
/// & GIF lag caused by ListView's cacheExtent pre-building multiple videos.
class InlineVideoCoordinator {
  static _InlineFeedVideoPlayerState? _active;

  static void _claim(_InlineFeedVideoPlayerState next) {
    if (_active != null && _active != next) {
      _active!._releaseDecoder();
    }
    _active = next;
  }

  static void _release(_InlineFeedVideoPlayerState owner) {
    if (_active == owner) {
      _active = null;
    }
  }

  /// Releases any playing inline video immediately (e.g. when opening the
  /// fullscreen MediaViewerScreen so Android doesn't run two decoders at once).
  static void releaseAll() {
    _active?._releaseDecoder();
    _active = null;
  }
}

/// Smooth, single-decoder in-feed auto-muted video/GIF preview player:
/// - Debounces initialization (280ms) and checks viewport visibility so fast
///   scrolling allocates ZERO video decoders.
/// - Releases previous inline decoders via [InlineVideoCoordinator].
/// - Renders the static cached thumbnail immediately with zero layout shift.
class InlineFeedVideoPlayer extends StatefulWidget {
  final AppState appState;
  final String videoUrl;
  final List<String> posterCandidates;
  final bool enableWaybackFallback;
  final VoidCallback onTapOpenFullscreen;

  const InlineFeedVideoPlayer({
    super.key,
    required this.appState,
    required this.videoUrl,
    required this.posterCandidates,
    this.enableWaybackFallback = false,
    required this.onTapOpenFullscreen,
  });

  @override
  State<InlineFeedVideoPlayer> createState() => _InlineFeedVideoPlayerState();
}

class _InlineFeedVideoPlayerState extends State<InlineFeedVideoPlayer> {
  static bool? _cachedWifi;
  static DateTime? _cachedWifiAt;

  VideoPlayerController? _controller;
  Timer? _visibilityTimer;
  bool _initialized = false;
  bool _starting = false;
  bool _muted = true;
  bool _autoplayAllowed = false;

  @override
  void initState() {
    super.initState();
    _scheduleVisibilityCheck();
  }

  @override
  void didUpdateWidget(covariant InlineFeedVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoUrl != widget.videoUrl) {
      _releaseDecoder();
      _scheduleVisibilityCheck();
    }
  }

  @override
  void dispose() {
    _visibilityTimer?.cancel();
    _releaseDecoder(notifyUi: false);
    super.dispose();
  }

  void _scheduleVisibilityCheck() {
    _visibilityTimer?.cancel();
    if (widget.appState.inlineVideoAutoplay == InlineVideoAutoplay.off) return;
    // Wait briefly so rapid scrolling never spawns decoders for off-screen cards
    _visibilityTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      if (_isOnScreen()) {
        _maybeStartInlineVideo();
      } else {
        // Re-check gently once scrolled into view
        _visibilityTimer = Timer.periodic(
          const Duration(milliseconds: 450),
          (t) {
            if (!mounted) {
              t.cancel();
              return;
            }
            if (_isOnScreen()) {
              t.cancel();
              _maybeStartInlineVideo();
            }
          },
        );
      }
    });
  }

  bool _isOnScreen() {
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return false;
    }
    final topLeft = renderObj.localToGlobal(Offset.zero);
    final bottomRight = renderObj.localToGlobal(
      Offset(renderObj.size.width, renderObj.size.height),
    );
    final screenH = MediaQuery.of(context).size.height;
    final visibleTop = topLeft.dy.clamp(0.0, screenH);
    final visibleBottom = bottomRight.dy.clamp(0.0, screenH);
    final visibleHeight = visibleBottom - visibleTop;
    // Require at least 45% of the video card to be inside the visible viewport
    return visibleHeight >= renderObj.size.height * 0.45;
  }

  void _releaseDecoder({bool notifyUi = true}) {
    InlineVideoCoordinator._release(this);
    final c = _controller;
    _controller = null;
    _initialized = false;
    _starting = false;
    c?.dispose();
    if (notifyUi && mounted) {
      setState(() {});
    }
  }

  Future<bool> _checkWifiCached() async {
    final now = DateTime.now();
    if (_cachedWifi != null &&
        _cachedWifiAt != null &&
        now.difference(_cachedWifiAt!) < const Duration(seconds: 20)) {
      return _cachedWifi!;
    }
    final wifi = await MorphePlatformChannel.isOnWifi();
    _cachedWifi = wifi;
    _cachedWifiAt = now;
    return wifi;
  }

  Future<void> _maybeStartInlineVideo() async {
    if (_initialized || _starting || !mounted) return;
    final mode = widget.appState.inlineVideoAutoplay;
    if (mode == InlineVideoAutoplay.off) return;

    final allowed =
        mode == InlineVideoAutoplay.always || await _checkWifiCached();
    if (!allowed || !mounted || !_isOnScreen()) return;

    _starting = true;
    setState(() => _autoplayAllowed = true);
    InlineVideoCoordinator._claim(this);

    try {
      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(widget.videoUrl),
        httpHeaders: {
          'User-Agent': widget.appState.spoofConfig.userAgent,
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _controller = ctrl;
      await ctrl.initialize();
      if (!mounted || _controller != ctrl) {
        ctrl.dispose();
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(0.0);
      await ctrl.play();
      if (mounted) {
        setState(() {
          _initialized = true;
          _starting = false;
        });
      }
    } catch (_) {
      _releaseDecoder();
    }
  }

  void _toggleMute() {
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    setState(() => _muted = !_muted);
    ctrl.setVolume(_muted ? 0.0 : 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final showVideo = _initialized && ctrl != null && ctrl.value.isInitialized;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showVideo)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: ctrl.value.size.width > 0 ? ctrl.value.size.width : 640,
                height:
                    ctrl.value.size.height > 0 ? ctrl.value.size.height : 360,
                child: VideoPlayer(ctrl),
              ),
            )
          else
            AthenaResilientImage(
              appState: widget.appState,
              candidateUrls: widget.posterCandidates,
              enableWaybackFallback: widget.enableWaybackFallback,
              memCacheWidth: 960,
              fit: BoxFit.cover,
            ),

          if (!showVideo)
            Center(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: (_autoplayAllowed && _starting)
                    ? const SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
              ),
            ),

          if (showVideo)
            Positioned(
              right: 10,
              bottom: 10,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleMute,
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
