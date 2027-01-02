import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import '../services/update_checker_service.dart';
import '../utils/link_router.dart';
import '../widgets/inline_feed_video_player.dart';
import '../widgets/update_dialog.dart';
import 'feed_screen.dart';
import 'inbox_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'subscriptions_screen.dart';

/// Athena 2.0 5-tab iOS-style navigation shell:
///   1. **Posts** (nested Navigator: Subreddits root → Home/Subreddit Feed,
///      with `< Subreddits` edge-swipe back & tap-tab-to-pop-to-Subreddits!)
///   2. **Inbox**
///   3. **Account** (displays signed-in username)
///   4. **Search**
///   5. **Settings**
///
/// Preserves full Android lifecycle protections (`WidgetsBindingObserver`),
/// lazy tab initialization, `TickerMode` gating, and zero-rebuild scroll hide.
class HomeShell extends StatefulWidget {
  final AppState appState;

  const HomeShell({super.key, required this.appState});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final ValueNotifier<bool> _navVisible = ValueNotifier<bool>(true);
  final GlobalKey<NavigatorState> _postsNavKey = GlobalKey<NavigatorState>();
  double _scrollDeltaAccum = 0;
  bool _isAppResumed = true;
  DateTime? _backgroundedAt;
  Timer? _updateCheckTimer;

  // Lazy tab slots — only tab 0 (Posts) mounts on cold start.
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

    if (widget.appState.shouldRunAutoUpdateCheck) {
      _updateCheckTimer =
          Timer(const Duration(seconds: 3), _checkForAppUpdate);
    }
  }

  Future<void> _checkForAppUpdate() async {
    if (!mounted) return;
    final release = await UpdateCheckerService.checkForUpdate(
      client: widget.appState.httpClient,
    );
    await widget.appState.markUpdateCheckedNow();
    if (!mounted) return;
    widget.appState.setAvailableUpdate(release);
    if (release != null &&
        release.version != widget.appState.skippedUpdateVersion) {
      await showAthenaUpdateDialog(
        context: context,
        appState: widget.appState,
        release: release,
      );
    }
  }

  @override
  void dispose() {
    _updateCheckTimer?.cancel();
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
      if (_isAppResumed && mounted) {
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

  Widget _buildPostsNavigator() {
    return Navigator(
      key: _postsNavKey,
      observers: [_PostsVideoLifecycleObserver()],
      onGenerateInitialRoutes: (navigator, initialRoute) => [
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionsScreen(
            appState: widget.appState,
            embeddedInPostsTab: true,
            onSelectSubreddit: (sub) {
              _postsNavKey.currentState?.push(
                MaterialPageRoute<void>(
                  builder: (_) => FeedScreen(
                    appState: widget.appState,
                    initialSubreddit: sub,
                    showBackButton: true,
                    backButtonLabel: 'Subreddits',
                  ),
                ),
              );
            },
          ),
        ),
        MaterialPageRoute<void>(
          builder: (_) => FeedScreen(
            appState: widget.appState,
            initialSubreddit: 'home',
            showBackButton: true,
            backButtonLabel: 'Subreddits',
          ),
        ),
      ],
    );
  }

  Widget _createTabPage(int index) {
    switch (index) {
      case 0:
        return _buildPostsNavigator();
      case 1:
        return InboxScreen(appState: widget.appState);
      case 2:
        return ProfileScreen(appState: widget.appState);
      case 3:
        return SearchScreen(appState: widget.appState);
      case 4:
      default:
        return SettingsScreen(
          appState: widget.appState,
          embeddedInTab: true,
        );
    }
  }

  void _selectTab(int idx) {
    HapticFeedback.selectionClick();
    if (idx == 0 && _selectedIndex == 0) {
      // Classic iOS shortcut: re-tapping Posts pops smoothly to Subreddits list
      final nav = _postsNavKey.currentState;
      if (nav != null && nav.canPop()) {
        InlineVideoCoordinator.releaseAll();
        nav.popUntil((route) => route.isFirst);
      }
      _navVisible.value = true;
      return;
    }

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

  List<(IconData, IconData, String)> _buildTabs() {
    final user = widget.appState.activeSession?.username;
    final showUser =
        !widget.appState.hideUsername && user != null && user.isNotEmpty;
    final accountLabel = showUser
        ? (user.length > 10 ? '${user.substring(0, 9)}…' : user)
        : 'Account';
    return [
      (Icons.article_outlined, Icons.article_rounded, 'Posts'),
      (Icons.mail_outline_rounded, Icons.mail_rounded, 'Inbox'),
      (Icons.person_outline_rounded, Icons.person_rounded, accountLabel),
      (Icons.search_rounded, Icons.search_rounded, 'Search'),
      (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final liquidGlass = widget.appState.liquidGlassNav;
    final autoHide = widget.appState.autoHideBottomBar;
    final tabs = _buildTabs();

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

    // Keep NotificationListener mounted unconditionally so toggling
    // autoHideBottomBar never changes tree depth or unmounts active tabs!
    final bodyWithScrollListener = NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: stack,
    );

    // Handle Android system back button inside nested Posts navigator first
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectedIndex == 0) {
          final nav = _postsNavKey.currentState;
          if (nav != null && nav.canPop()) {
            nav.pop();
            return;
          }
        } else {
          _selectTab(0);
          return;
        }
        SystemNavigator.pop();
      },
      child: !liquidGlass
          ? _buildClassicIosShell(
              palette: palette,
              autoHide: autoHide,
              tabs: tabs,
              body: bodyWithScrollListener,
            )
          : _buildLiquidGlassShell(
              palette: palette,
              autoHide: autoHide,
              tabs: tabs,
              body: bodyWithScrollListener,
            ),
    );
  }

  /// Classic crisp docked iOS Tab Bar (default in Athena 2.0) — ultra-clean
  /// 0.5px top hairline, minimal icon+label layout, zero heavy Material pills.
  Widget _buildClassicIosShell({
    required dynamic palette,
    required bool autoHide,
    required List<(IconData, IconData, String)> tabs,
    required Widget body,
  }) {
    return Scaffold(
      extendBody: autoHide,
      body: body,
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
              top: BorderSide(
                color: palette.separator.withValues(alpha: 0.7),
                width: 0.5,
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 54,
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    Expanded(
                      child: InkWell(
                        onTap: () => _selectTab(i),
                        splashColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _selectedIndex == i ? tabs[i].$2 : tabs[i].$1,
                              size: 24,
                              color: _selectedIndex == i
                                  ? palette.accent
                                  : palette.mutedText,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tabs[i].$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: _selectedIndex == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _selectedIndex == i
                                    ? palette.accent
                                    : palette.mutedText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Optional Floating Liquid Glass bottom bar (configurable in Settings → Appearance).
  Widget _buildLiquidGlassShell({
    required dynamic palette,
    required bool autoHide,
    required List<(IconData, IconData, String)> tabs,
    required Widget body,
  }) {
    final pillContent = Container(
      height: 58,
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
          for (var i = 0; i < tabs.length; i++)
            _buildGlassTabItem(i, tabs[i], palette),
        ],
      ),
    );

    return Scaffold(
      extendBody: true,
      body: body,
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

  Widget _buildGlassTabItem(
    int index,
    (IconData, IconData, String) tab,
    dynamic palette,
  ) {
    final selected = _selectedIndex == index;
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
                size: 21,
                color: selected ? palette.accent : palette.mutedText,
              ),
              const SizedBox(height: 2),
              Text(
                tab.$3,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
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

/// Releases inline feed video decoders whenever another route (PostDetailScreen,
/// UserProfileScreen, another subreddit) is pushed over the feed, and restores
/// visibility checks when returning.
class _PostsVideoLifecycleObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) {
      InlineVideoCoordinator.releaseAll();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    InlineVideoCoordinator.releaseAll();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    InlineVideoCoordinator.releaseAll();
    InlineVideoCoordinator.notifyRouteReturned();
  }
}
