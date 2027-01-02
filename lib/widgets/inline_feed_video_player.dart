import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import 'athena_resilient_image.dart';

/// Global single-decoder coordinator ensuring at most ONE inline feed video
/// holds an Android MediaCodec hardware decoder at any time, and guaranteeing
/// ZERO decoders remain alive while the app is backgrounded, off-tab, or
/// scrolled off-screen.
class InlineVideoCoordinator {
  static _InlineFeedVideoPlayerState? _active;
  static final Set<_InlineFeedVideoPlayerState> _registered = {};
  static bool _isAppBackgrounded = false;
  static bool _isFeedTabActive = true;
  static Timer? _resumeSettleTimer;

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

  /// Called on AppLifecycleState.inactive / hidden / paused.
  /// Immediately releases any active MediaCodec hardware decoder and cancels
  /// all pending visibility checks so Android never stalls on resume.
  static void pauseForBackground() {
    _isAppBackgrounded = true;
    _resumeSettleTimer?.cancel();
    _resumeSettleTimer = null;
    for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
      state._cancelTimers();
    }
    releaseAll();
  }

  /// Called on AppLifecycleState.resumed. Waits briefly for the Android
  /// surface/swapchain to settle before allowing inline video playback again.
  static void resumeFromBackground() {
    _isAppBackgrounded = false;
    _resumeSettleTimer?.cancel();
    _resumeSettleTimer = Timer(const Duration(milliseconds: 280), () {
      if (!canStartPlayback) return;
      for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
        state._scheduleVisibilityCheck(delayMs: 120);
      }
    });
  }

  /// Called when switching tabs in HomeShell so hidden feed videos never keep
  /// decoding off-stage.
  static void setFeedTabActive(bool active) {
    if (_isFeedTabActive == active) return;
    _isFeedTabActive = active;
    if (!active) {
      for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
        state._cancelTimers();
      }
      releaseAll();
    } else if (!_isAppBackgrounded) {
      for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
        state._scheduleVisibilityCheck(delayMs: 180);
      }
    }
  }

  /// Releases any playing inline video immediately (e.g. when opening the
  /// fullscreen MediaViewerScreen, PostDetailScreen, or InAppBrowserScreen).
  static void releaseAll() {
    for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
      state._cancelTimers();
    }
    _active?._releaseDecoder();
    _active = null;
  }

  /// Called when a nested Navigator pops back to the feed route.
  static void notifyRouteReturned() {
    if (!canStartPlayback) return;
    for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
      state._scheduleVisibilityCheck(delayMs: 220);
    }
  }

  /// Called by scroll settle notifications to re-evaluate visible videos
  /// without per-card background polling timers.
  static void notifyScrollIdle() {
    if (!canStartPlayback) return;
    final active = _active;
    if (active != null && (!active.mounted || !active._isOnScreen())) {
      active._releaseDecoder();
    }
    for (final state in List<_InlineFeedVideoPlayerState>.of(_registered)) {
      if (state.mounted && state._isOnScreen()) {
        state._maybeStartInlineVideo();
        break;
      }
    }
  }
}

/// Smooth, single-decoder in-feed auto-muted video/GIF preview player:
/// - Zero background polling timers (driven by initial mount + scroll settle).
/// - Releases decoders immediately on scroll-off, tab switch, route push, and
///   app backgrounding to prevent Android MediaCodec surface deadlocks.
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
  ScrollPosition? _scrollPosition;
  Timer? _debounceTimer;
  bool _initialized = false;
  bool _starting = false;
  bool _muted = true;
  bool _autoplayAllowed = false;
  int _initEpoch = 0;

  @override
  void initState() {
    super.initState();
    InlineVideoCoordinator._register(this);
    _scheduleVisibilityCheck();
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
      _scheduleVisibilityCheck();
    }
  }

  @override
  void dispose() {
    _scrollPosition?.isScrollingNotifier.removeListener(_onScrollingChanged);
    _scrollPosition = null;
    _cancelTimers();
    InlineVideoCoordinator._unregister(this);
    _releaseDecoder(notifyUi: false);
    super.dispose();
  }

  void _cancelTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  void _onScrollingChanged() {
    if (!mounted) return;
    final scrolling = _scrollPosition?.isScrollingNotifier.value ?? false;
    if (scrolling) {
      // Cancel pending start while user is actively flinging
      _cancelTimers();
      // If currently playing and scrolled off-screen, release immediately
      if ((_initialized || _starting) && !_isOnScreen()) {
        _releaseDecoder();
      }
      return;
    }
    // Scroll just settled: release if off-screen, or start if visible
    if ((_initialized || _starting) && !_isOnScreen()) {
      _releaseDecoder();
    } else if (!_initialized && !_starting) {
      _scheduleVisibilityCheck(delayMs: 160);
    }
  }

  bool _isRouteCurrent() => ModalRoute.of(context)?.isCurrent ?? true;

  void _scheduleVisibilityCheck({int delayMs = 260}) {
    _cancelTimers();
    if (!mounted || !InlineVideoCoordinator.canStartPlayback) return;
    if (!_isRouteCurrent()) return;
    if (widget.appState.inlineVideoAutoplay == InlineVideoAutoplay.off) return;
    _debounceTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted ||
          !InlineVideoCoordinator.canStartPlayback ||
          !_isRouteCurrent()) {
        return;
      }
      if (_isOnScreen()) {
        _maybeStartInlineVideo();
      }
    });
  }

  bool _isOnScreen() {
    if (!mounted || !_isRouteCurrent()) return false;
    final renderObj = context.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      return false;
    }
    final topLeft = renderObj.localToGlobal(Offset.zero);
    final bottomRight = renderObj.localToGlobal(
      Offset(renderObj.size.width, renderObj.size.height),
    );
    final screenH = MediaQuery.sizeOf(context).height;
    final visibleTop = topLeft.dy.clamp(0.0, screenH);
    final visibleBottom = bottomRight.dy.clamp(0.0, screenH);
    final visibleHeight = visibleBottom - visibleTop;
    return visibleHeight >= renderObj.size.height * 0.45;
  }

  void _releaseDecoder({bool notifyUi = true}) {
    _initEpoch++;
    InlineVideoCoordinator._release(this);
    final c = _controller;
    _controller = null;
    _initialized = false;
    _starting = false;
    if (c != null) {
      // Best-effort pause before dispose to quiet ExoPlayer surface callbacks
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

  Future<void> _maybeStartInlineVideo() async {
    if (_initialized || _starting || !mounted) return;
    if (!InlineVideoCoordinator.canStartPlayback || !_isRouteCurrent()) return;
    final mode = widget.appState.inlineVideoAutoplay;
    if (mode == InlineVideoAutoplay.off) return;

    // Claim `_starting` BEFORE awaiting Wi-Fi check so overlapping triggers
    // can never spin up two concurrent VideoPlayerControllers.
    final epoch = ++_initEpoch;
    _starting = true;

    final allowed =
        mode == InlineVideoAutoplay.always || await _checkWifiCached();
    if (!allowed ||
        !mounted ||
        epoch != _initEpoch ||
        !InlineVideoCoordinator.canStartPlayback ||
        !_isOnScreen()) {
      _starting = false;
      return;
    }

    setState(() => _autoplayAllowed = true);
    InlineVideoCoordinator._claim(this);

    VideoPlayerController? ctrl;
    try {
      ctrl = VideoPlayerController.networkUrl(
        Uri.parse(widget.videoUrl),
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
          !_isOnScreen()) {
        if (_controller == ctrl) {
          _releaseDecoder(notifyUi: mounted);
        } else {
          unawaited(ctrl.dispose().catchError((_) {}));
        }
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(0.0);
      await ctrl.play();
      if (!mounted || epoch != _initEpoch || _controller != ctrl) {
        if (_controller == ctrl) {
          _releaseDecoder(notifyUi: mounted);
        } else {
          unawaited(ctrl.dispose().catchError((_) {}));
        }
        return;
      }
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
              memCacheHeight: 1440,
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
