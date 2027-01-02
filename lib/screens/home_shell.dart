import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import '../utils/link_router.dart';
import '../widgets/inline_feed_video_player.dart';
import 'feed_screen.dart';
import 'inbox_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'subscriptions_screen.dart';

/// Athena 5-tab navigation shell with:
/// - Full Android lifecycle management (`WidgetsBindingObserver`) that releases
///   ExoPlayer MediaCodec decoders, trims live images, flushes pending prefs,
///   suspends `BackdropFilter` blur while backgrounded, and recycles stale Doze
///   HTTP sockets on resume.
/// - Lazy tab initialization + `TickerMode` gating so cold start only mounts
///   and loads the active tab instead of firing 13 parallel API requests.
/// - Zero-rebuild scroll bar visibility driven via `ValueNotifier<bool>`.
class HomeShell extends StatefulWidget {
  final AppState appState;

  const HomeShell({super.key, required this.appState});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final ValueNotifier<bool> _navVisible = ValueNotifier<bool>(true);
  double _scrollDeltaAccum = 0;
  bool _isAppResumed = true;
  DateTime? _backgroundedAt;

  // Lazy tab slots — only tab 0 (Home) mounts on cold start.
  final List<Widget?> _tabPages = List<Widget?>.filled(5, null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabPages[0] = _createTabPage(0);
    InlineVideoCoordinator.setFeedTabActive(true);

    MorphePlatformChannel.setDeepLinkHandler(_handleIncomingDeepLink);
    MorphePlatformChannel.getInitialDeepLink().then((uri) {
      if (uri != null && uri.isNotEmpty) {
        _handleIncomingDeepLink(uri);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    MorphePlatformChannel.setDeepLinkHandler(null);
    InlineVideoCoordinator.releaseAll();
    _navVisible.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (_isAppResumed) {
        _backgroundedAt ??= DateTime.now();
        setState(() => _isAppResumed = false);
      }
      InlineVideoCoordinator.pauseForBackground();
      unawaited(widget.appState.flushPendingWrites());
      if (state == AppLifecycleState.paused) {
        PaintingBinding.instance.imageCache.clearLiveImages();
      }
    } else if (state == AppLifecycleState.resumed) {
      final bgDuration = _backgroundedAt != null
          ? DateTime.now().difference(_backgroundedAt!)
          : Duration.zero;
      _backgroundedAt = null;
      if (!_isAppResumed && mounted) {
        setState(() => _isAppResumed = true);
      }
      // Recycle stale keep-alive HTTP sockets after >10s in background/Doze
      if (bgDuration > const Duration(seconds: 10)) {
        widget.appState.resetHttpClients();
      }
      InlineVideoCoordinator.resumeFromBackground();
    }
  }

  @override
  void didHaveMemoryPressure() {
    InlineVideoCoordinator.releaseAll();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Widget _createTabPage(int index) {
    switch (index) {
      case 0:
        return FeedScreen(appState: widget.appState, initialSubreddit: 'home');
      case 1:
        return SearchScreen(appState: widget.appState);
      case 2:
        return SubscriptionsScreen(appState: widget.appState);
      case 3:
        return InboxScreen(appState: widget.appState);
      case 4:
      default:
        return ProfileScreen(appState: widget.appState);
    }
  }

  void _selectTab(int idx) {
    HapticFeedback.selectionClick();
    if (_tabPages[idx] == null) {
      _tabPages[idx] = _createTabPage(idx);
    }
    InlineVideoCoordinator.setFeedTabActive(idx == 0);
    _navVisible.value = true;
    if (_selectedIndex != idx) {
      setState(() => _selectedIndex = idx);
    }
  }

  Future<void> _handleIncomingDeepLink(String uri) async {
    if (!mounted) return;
    await openAthenaLink(
      context: context,
      appState: widget.appState,
      url: uri,
    );
  }

  static const _tabs = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.search_rounded, Icons.search_rounded, 'Search'),
    (Icons.subscriptions_outlined, Icons.subscriptions_rounded, 'Subs'),
    (Icons.inbox_outlined, Icons.inbox_rounded, 'Inbox'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Profile'),
  ];

  bool _onScrollNotification(ScrollNotification notification) {
    if (!widget.appState.autoHideBottomBar) {
      if (!_navVisible.value) _navVisible.value = true;
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      if ((delta > 0 && _scrollDeltaAccum < 0) ||
          (delta < 0 && _scrollDeltaAccum > 0)) {
        _scrollDeltaAccum = 0;
      }
      _scrollDeltaAccum += delta;
      if (_scrollDeltaAccum > 48 && _navVisible.value) {
        _scrollDeltaAccum = 0;
        _navVisible.value = false;
      } else if (_scrollDeltaAccum < -28 && !_navVisible.value) {
        _scrollDeltaAccum = 0;
        _navVisible.value = true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final liquidGlass = widget.appState.liquidGlassNav;
    final autoHide = widget.appState.autoHideBottomBar;

    final stack = IndexedStack(
      index: _selectedIndex,
      children: [
        for (var i = 0; i < _tabPages.length; i++)
          TickerMode(
            enabled: i == _selectedIndex && _isAppResumed,
            child: _tabPages[i] ?? const SizedBox.shrink(),
          ),
      ],
    );

    final bodyWithScrollListener = autoHide
        ? NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: stack,
          )
        : stack;

    if (!liquidGlass) {
      return Scaffold(
        extendBody: autoHide,
        body: bodyWithScrollListener,
        bottomNavigationBar: ValueListenableBuilder<bool>(
          valueListenable: _navVisible,
          builder: (_, navVisible, child) {
            final effectiveVisible = !autoHide || navVisible;
            return IgnorePointer(
              ignoring: !effectiveVisible,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                offset: effectiveVisible ? Offset.zero : const Offset(0, 1.1),
                child: child,
              ),
            );
          },
          child: Container(
            decoration: BoxDecoration(
              color: palette.bar,
              border: Border(
                top: BorderSide(color: palette.separator, width: 0.7),
              ),
            ),
            child: SafeArea(
              top: false,
              child: NavigationBar(
                height: 64,
                selectedIndex: _selectedIndex,
                onDestinationSelected: _selectTab,
                destinations: _tabs
                    .map(
                      (t) => NavigationDestination(
                        icon: Icon(t.$1),
                        selectedIcon: Icon(t.$2),
                        label: t.$3,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        ),
      );
    }

    // Liquid Glass floating translucent bottom pill:
    // - BoxShadow lives OUTSIDE ClipRRect so it isn't wasted/clipped.
    // - BackdropFilter blur is bypassed while backgrounded/resuming or hidden,
    //   preventing Impeller Vulkan readback stalls over hardware video textures.
    final pillContent = Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: palette.bar.withValues(alpha: _isAppResumed ? 0.86 : 0.96),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: palette.text.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < _tabs.length; i++)
            _buildGlassTabItem(i, palette),
        ],
      ),
    );

    return Scaffold(
      extendBody: true,
      body: bodyWithScrollListener,
      bottomNavigationBar: ValueListenableBuilder<bool>(
        valueListenable: _navVisible,
        builder: (_, navVisible, _) {
          final effectiveVisible = !autoHide || navVisible;
          final useBlur = _isAppResumed && effectiveVisible;
          return IgnorePointer(
            ignoring: !effectiveVisible,
            child: AnimatedSlide(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              offset: effectiveVisible ? Offset.zero : const Offset(0, 1.35),
              child: RepaintBoundary(
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.24),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: useBlur
                            ? BackdropFilter(
                                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                                child: pillContent,
                              )
                            : pillContent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGlassTabItem(int index, dynamic palette) {
    final selected = _selectedIndex == index;
    final tab = _tabs[index];

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _selectTab(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          decoration: BoxDecoration(
            color: selected
                ? palette.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected ? tab.$2 : tab.$1,
                size: 22,
                color: selected ? palette.accent : palette.mutedText,
              ),
              const SizedBox(height: 2),
              Text(
                tab.$3,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: selected ? palette.accent : palette.mutedText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
