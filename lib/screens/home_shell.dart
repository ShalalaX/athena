import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/morphe_platform_channel.dart';
import '../utils/link_router.dart';
import 'feed_screen.dart';
import 'inbox_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'subscriptions_screen.dart';

/// Athena 5-tab navigation shell with optional Liquid Glass floating
/// frosted pill bottom bar (default ON) + edge-to-edge Android 15 safe areas.
class HomeShell extends StatefulWidget {
  final AppState appState;

  const HomeShell({super.key, required this.appState});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  bool _navVisible = true;
  double _scrollDeltaAccum = 0;

  @override
  void initState() {
    super.initState();
    MorphePlatformChannel.setDeepLinkHandler(_handleIncomingDeepLink);
    MorphePlatformChannel.getInitialDeepLink().then((uri) {
      if (uri != null && uri.isNotEmpty) {
        _handleIncomingDeepLink(uri);
      }
    });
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
      if (!_navVisible) setState(() => _navVisible = true);
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      // Reset accumulator on direction reversal so tiny jitters never flicker the bar
      if ((delta > 0 && _scrollDeltaAccum < 0) ||
          (delta < 0 && _scrollDeltaAccum > 0)) {
        _scrollDeltaAccum = 0;
      }
      _scrollDeltaAccum += delta;
      if (_scrollDeltaAccum > 48 && _navVisible) {
        _scrollDeltaAccum = 0;
        setState(() => _navVisible = false);
      } else if (_scrollDeltaAccum < -28 && !_navVisible) {
        _scrollDeltaAccum = 0;
        setState(() => _navVisible = true);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final liquidGlass = widget.appState.liquidGlassNav;
    final effectiveVisible = !widget.appState.autoHideBottomBar || _navVisible;
    final pages = [
      FeedScreen(appState: widget.appState, initialSubreddit: 'home'),
      SearchScreen(appState: widget.appState),
      SubscriptionsScreen(appState: widget.appState),
      InboxScreen(appState: widget.appState),
      ProfileScreen(appState: widget.appState),
    ];

    final bodyWithScrollListener = widget.appState.autoHideBottomBar
        ? NotificationListener<ScrollNotification>(
            onNotification: _onScrollNotification,
            child: IndexedStack(index: _selectedIndex, children: pages),
          )
        : IndexedStack(index: _selectedIndex, children: pages);

    if (!liquidGlass) {
      return Scaffold(
        extendBody: widget.appState.autoHideBottomBar,
        body: bodyWithScrollListener,
        bottomNavigationBar: IgnorePointer(
          ignoring: !effectiveVisible,
          child: AnimatedSlide(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            offset: effectiveVisible ? Offset.zero : const Offset(0, 1.1),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: effectiveVisible ? 1.0 : 0.0,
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
                    onDestinationSelected: (idx) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedIndex = idx;
                        _navVisible = true;
                      });
                    },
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
          ),
        ),
      );
    }

    // Liquid Glass floating translucent bottom pill (RepaintBoundary-isolated
    // with smooth auto-hide on scroll!)
    return Scaffold(
      extendBody: true,
      body: bodyWithScrollListener,
      bottomNavigationBar: IgnorePointer(
        ignoring: !effectiveVisible,
        child: AnimatedSlide(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          offset: effectiveVisible ? Offset.zero : const Offset(0, 1.35),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: effectiveVisible ? 1.0 : 0.0,
            child: RepaintBoundary(
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: Container(
                        height: 60,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: palette.bar.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                            color: palette.text.withValues(alpha: 0.12),
                            width: 0.8,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.26),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            for (var i = 0; i < _tabs.length; i++)
                              _buildGlassTabItem(i, palette),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGlassTabItem(int index, dynamic palette) {
    final selected = _selectedIndex == index;
    final tab = _tabs[index];

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            _selectedIndex = index;
            _navVisible = true;
          });
        },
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
