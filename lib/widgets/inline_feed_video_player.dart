import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import 'athena_resilient_image.dart';

/// Global single-decoder coordinator ensuring at most ONE inline feed video
/// holds an Android MediaCodec hardware decoder at any time, using
/// viewport-center selection + hysteresis so adjacent video cards never
/// ping-pong or jitter while scrolling, and guaranteeing ZERO decoders remain
/// alive while backgrounded, off-tab, or scrolled off-screen.
class InlineVideoCoordinator {
  static _InlineFeedVideoPlayerState? _active;
  static final Set<_InlineFeedVideoPlayerState> _registered = {};
  static bool _isAppBackgrounded = false;
  static bool _isFeedTabActive = true;
  static Timer? _resumeSettleTimer;
  static Timer? _arbitrateTimer;

  static bool get canStartPlayback => !_isAppBackgrounded && _isFeedTabActive;

  static void _register(_InlineFeedVideoPlayerState state) {
    _registered.add(state);
  }

  static void _unregister(_InlineFeedVideoPlayerState state) {
    _registered.remove(state);
    if (_active == state) {
      _active = null;
    }
  }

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

  /// Schedules a single debounced arbitration pass across all mounted video
  /// cards so multiple cards never race to claim the single hardware decoder.
  static void requestArbitration({int delayMs = 200}) {
    _arbitrateTimer?.cancel();
    if (!canStartPlayback) return;
    _arbitrateTimer = Timer(Duration(milliseconds: delayMs), _selectBestVisible);
  }

  static void _selectBestVisible() {
    if (!canStartPlayback) return;

    // 1. Release active player if unmounted, off-route, or scrolled mostly away.
    final active = _active;
    if (active != null) {
      final activeMetrics = active._visibilityMetrics();
      if (!active.mounted || activeMetrics.ratio < 0.25) {
        active._releaseDecoder();
      }
    }

    // 2. Score all mounted visible candidates by distance to viewport center.
    _InlineFeedVideoPlayerState? best;
    var bestRatio = 0.0;
    var bestCenterDist = double.infinity;

    for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
      if (!state.mounted) continue;
      if (state.widget.appState.inlineVideoAutoplay ==
          InlineVideoAutoplay.off) {
        continue;
      }
      final m = state._visibilityMetrics();
      if (m.ratio < 0.45) continue;
      if (m.centerDist < bestCenterDist) {
        best = state;
        bestRatio = m.ratio;
        bestCenterDist = m.centerDist;
      }
    }

    if (best == null) return;

    // 3. Hysteresis: if the current active video is still solidly visible
    // (>= 45%), keep playing it smoothly unless the new candidate is clearly
    // much closer to the vertical center (>= 160px closer and >= 65% visible).
    final current = _active;
    if (current != null && current != best && current.mounted) {
      final curMetrics = current._visibilityMetrics();
      if (curMetrics.ratio >= 0.45) {
        final clearlyBetter =
            bestRatio >= 0.65 && (curMetrics.centerDist - bestCenterDist) > 160;
        if (!clearlyBetter) return;
      }
    }

    if (best != current || (!best._initialized && !best._starting)) {
      best._maybeStartInlineVideo();
    }
  }

  /// Called on AppLifecycleState.inactive / hidden / paused.
  static void pauseForBackground() {
    _isAppBackgrounded = true;
    _resumeSettleTimer?.cancel();
    _resumeSettleTimer = null;
    _arbitrateTimer?.cancel();
    _arbitrateTimer = null;
    releaseAll();
  }

  /// Called on AppLifecycleState.resumed. Waits briefly for the Android
  /// surface/swapchain to settle before allowing inline video playback again.
  static void resumeFromBackground() {
    _isAppBackgrounded = false;
    _resumeSettleTimer?.cancel();
    _resumeSettleTimer = Timer(const Duration(milliseconds: 280), () {
      if (!canStartPlayback) return;
      requestArbitration(delayMs: 120);
    });
  }

  /// Called when switching tabs in HomeShell so hidden feed videos never keep
  /// decoding off-stage.
  static void setFeedTabActive(bool active) {
    if (_isFeedTabActive == active) return;
    _isFeedTabActive = active;
    if (!active) {
      _arbitrateTimer?.cancel();
      _arbitrateTimer = null;
      releaseAll();
    } else if (!_isAppBackgrounded) {
      requestArbitration(delayMs: 180);
    }
  }

  /// Releases any playing inline video immediately (e.g. when opening the
  /// fullscreen MediaViewerScreen, PostDetailScreen, or InAppBrowserScreen).
  static void releaseAll() {
    _arbitrateTimer?.cancel();
    _arbitrateTimer = null;
    _active?._releaseDecoder();
    _active = null;
  }

  /// Called when a nested Navigator pops back to the feed route.
  static void notifyRouteReturned() {
    if (!canStartPlayback) return;
    requestArbitration(delayMs: 220);
  }

  /// Called by scroll settle notifications to evaluate the best centered video.
  static void notifyScrollIdle() {
    if (!canStartPlayback) return;
    _selectBestVisible();
  }
}

/// Jitter-free, single-decoder in-feed auto-muted video/GIF preview player:
/// - Plays constant-resolution progressive MP4 while muted to avoid HLS ABR
///   resolution-switch stutter, and seamlessly switches to [audioVideoUrl]
///   (muxed HLS) when the user taps Unmute.
/// - Keeps the cached poster underneath and smoothly fades the video in once
///   the first frame is rendered (zero black flash or pop).
/// - Zero per-frame Dart rebuilds during playback.
class InlineFeedVideoPlayer extends StatefulWidget {
  final AppState appState;
  final String videoUrl;
  final String? audioVideoUrl;
  final List<String> posterCandidates;
  final bool enableWaybackFallback;
  final VoidCallback onTapOpenFullscreen;

  const InlineFeedVideoPlayer({
    super.key,
    required this.appState,
    required this.videoUrl,
    this.audioVideoUrl,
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
  ScrollPosition? _scrollPosition;
  Timer? _firstFrameFallbackTimer;
  VoidCallback? _firstFrameListener;
  bool _initialized = false;
  bool _firstFrameReady = false;
  bool _starting = false;
  bool _muted = true;
  bool _usingAudioStream = false;
  bool _autoplayAllowed = false;
  int _initEpoch = 0;

  @override
  void initState() {
    super.initState();
    InlineVideoCoordinator._register(this);
    InlineVideoCoordinator.requestArbitration(delayMs: 240);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextPos = Scrollable.maybeOf(context)?.position;
    if (nextPos != _scrollPosition) {
      _scrollPosition?.isScrollingNotifier.removeListener(_onScrollingChanged);
      _scrollPosition = nextPos;
      _scrollPosition?.isScrollingNotifier.addListener(_onScrollingChanged);
    }
  }

  @override
  void didUpdateWidget(covariant InlineFeedVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoUrl != widget.videoUrl) {
      _releaseDecoder();
      InlineVideoCoordinator.requestArbitration(delayMs: 220);
    }
  }

  @override
  void dispose() {
    _scrollPosition?.isScrollingNotifier.removeListener(_onScrollingChanged);
    _scrollPosition = null;
    InlineVideoCoordinator._unregister(this);
    _releaseDecoder(notifyUi: false);
    super.dispose();
  }

  void _onScrollingChanged() {
    if (!mounted) return;
    final scrolling = _scrollPosition?.isScrollingNotifier.value ?? false;
    if (scrolling) {
      // Only release while flinging once scrolled well out of view (< 20%)
      if ((_initialized || _starting) && _visibilityMetrics().ratio < 0.20) {
        _releaseDecoder();
      }
      return;
    }
    InlineVideoCoordinator.requestArbitration(delayMs: 140);
  }

  bool _isRouteCurrent() => ModalRoute.of(context)?.isCurrent ?? true;

  ({double ratio, double centerDist}) _visibilityMetrics() {
    if (!mounted || !_isRouteCurrent()) {
      return (ratio: 0.0, centerDist: double.infinity);
    }
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox ||
        !renderObj.hasSize ||
        !renderObj.attached ||
        renderObj.size.height <= 0) {
      return (ratio: 0.0, centerDist: double.infinity);
    }
    final topLeft = renderObj.localToGlobal(Offset.zero);
    final bottomY = topLeft.dy + renderObj.size.height;
    final screenH = MediaQuery.sizeOf(context).height;
    final visibleTop = topLeft.dy.clamp(0.0, screenH);
    final visibleBottom = bottomY.clamp(0.0, screenH);
    final visibleHeight = (visibleBottom - visibleTop).clamp(0.0, screenH);
    final ratio = visibleHeight / renderObj.size.height;
    final cardCenterY = topLeft.dy + renderObj.size.height * 0.5;
    final viewportCenterY = screenH * 0.48;
    return (
      ratio: ratio,
      centerDist: (cardCenterY - viewportCenterY).abs(),
    );
  }

  void _detachFirstFrameWatcher(VideoPlayerController? c) {
    _firstFrameFallbackTimer?.cancel();
    _firstFrameFallbackTimer = null;
    if (c != null && _firstFrameListener != null) {
      c.removeListener(_firstFrameListener!);
    }
    _firstFrameListener = null;
  }

  void _releaseDecoder({bool notifyUi = true}) {
    _initEpoch++;
    InlineVideoCoordinator._release(this);
    final c = _controller;
    _detachFirstFrameWatcher(c);
    _controller = null;
    _initialized = false;
    _firstFrameReady = false;
    _starting = false;
    _usingAudioStream = false;
    if (c != null) {
      unawaited(c.pause().catchError((_) {}));
      unawaited(c.dispose().catchError((_) {}));
    }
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

  Future<void> _maybeStartInlineVideo({
    bool preferAudioStream = false,
    Duration? seekTo,
  }) async {
    if (!preferAudioStream && (_initialized || _starting)) return;
    if (!mounted) return;
    if (!InlineVideoCoordinator.canStartPlayback || !_isRouteCurrent()) return;
    final mode = widget.appState.inlineVideoAutoplay;
    if (!preferAudioStream && mode == InlineVideoAutoplay.off) return;

    final epoch = ++_initEpoch;
    _starting = true;

    if (!preferAudioStream) {
      final allowed =
          mode == InlineVideoAutoplay.always || await _checkWifiCached();
      if (!allowed ||
          !mounted ||
          epoch != _initEpoch ||
          !InlineVideoCoordinator.canStartPlayback ||
          _visibilityMetrics().ratio < 0.35) {
        _starting = false;
        return;
      }
      setState(() => _autoplayAllowed = true);
    }

    InlineVideoCoordinator._claim(this);

    final streamUrl = (preferAudioStream &&
            widget.audioVideoUrl != null &&
            widget.audioVideoUrl!.startsWith('http'))
        ? widget.audioVideoUrl!
        : widget.videoUrl;

    // Tear down any previous controller before opening the new stream
    final oldCtrl = _controller;
    if (oldCtrl != null) {
      _detachFirstFrameWatcher(oldCtrl);
      _controller = null;
      _initialized = false;
      _firstFrameReady = false;
      unawaited(oldCtrl.pause().catchError((_) {}));
      unawaited(oldCtrl.dispose().catchError((_) {}));
    }

    VideoPlayerController? ctrl;
    try {
      ctrl = VideoPlayerController.networkUrl(
        Uri.parse(streamUrl),
        httpHeaders: {
          'User-Agent': widget.appState.spoofConfig.userAgent,
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _controller = ctrl;
      await ctrl.initialize();
      if (!mounted ||
          epoch != _initEpoch ||
          _controller != ctrl ||
          !InlineVideoCoordinator.canStartPlayback ||
          _visibilityMetrics().ratio < 0.25) {
        if (_controller == ctrl) {
          _releaseDecoder(notifyUi: mounted);
        } else {
          unawaited(ctrl.dispose().catchError((_) {}));
        }
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0.0 : 1.0);
      if (seekTo != null && seekTo > Duration.zero) {
        await ctrl.seekTo(seekTo);
      }
      await ctrl.play();
      if (!mounted || epoch != _initEpoch || _controller != ctrl) {
        if (_controller == ctrl) {
          _releaseDecoder(notifyUi: mounted);
        } else {
          unawaited(ctrl.dispose().catchError((_) {}));
        }
        return;
      }

      _usingAudioStream = streamUrl == widget.audioVideoUrl;

      // One-shot first-frame watcher so we reveal the VideoPlayer only after
      // the first frame has actually painted (zero black flash) and NEVER
      // trigger per-frame setState rebuilds afterward.
      void markReady() {
        if (!mounted || epoch != _initEpoch || _firstFrameReady) return;
        _detachFirstFrameWatcher(ctrl);
        setState(() => _firstFrameReady = true);
      }

      _firstFrameListener = () {
        if (ctrl != null &&
            ctrl.value.isInitialized &&
            ctrl.value.position > Duration.zero) {
          markReady();
        }
      };
      ctrl.addListener(_firstFrameListener!);
      _firstFrameFallbackTimer =
          Timer(const Duration(milliseconds: 140), markReady);

      setState(() {
        _initialized = true;
        _starting = false;
      });
    } catch (_) {
      if (_controller == ctrl) {
        _releaseDecoder();
      } else {
        _starting = false;
        if (ctrl != null) {
          unawaited(ctrl.dispose().catchError((_) {}));
        }
      }
    }
  }

  void _toggleMute() {
    final ctrl = _controller;
    if (ctrl == null || !_initialized) return;
    final nextMuted = !_muted;
    setState(() => _muted = nextMuted);
    // If unmuting a video that started on progressive video-only MP4, switch
    // seamlessly to the muxed HLS audio stream at the current timestamp.
    if (!nextMuted &&
        !_usingAudioStream &&
        widget.audioVideoUrl != null &&
        widget.audioVideoUrl != widget.videoUrl) {
      final pos = ctrl.value.position;
      unawaited(
        _maybeStartInlineVideo(preferAudioStream: true, seekTo: pos),
      );
      return;
    }
    ctrl.setVolume(nextMuted ? 0.0 : 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final hasVideo = _initialized && ctrl != null && ctrl.value.isInitialized;
    final showVideo = hasVideo && _firstFrameReady;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Poster stays mounted underneath so start/loop/release transitions
        // never flash black or cause frame pop.
        AthenaResilientImage(
          appState: widget.appState,
          candidateUrls: widget.posterCandidates,
          enableWaybackFallback: widget.enableWaybackFallback,
          memCacheWidth: 960,
          memCacheHeight: 1440,
          fit: BoxFit.cover,
        ),

        if (hasVideo)
          AnimatedOpacity(
            opacity: showVideo ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            child: RepaintBoundary(
              child: SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width:
                        ctrl.value.size.width > 0 ? ctrl.value.size.width : 640,
                    height: ctrl.value.size.height > 0
                        ? ctrl.value.size.height
                        : 360,
                    child: VideoPlayer(ctrl),
                  ),
                ),
              ),
            ),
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

        if (hasVideo)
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
                  _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
