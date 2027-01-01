import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../screens/feed_screen.dart';
import '../screens/in_app_browser_screen.dart';
import '../screens/media_viewer_screen.dart';
import '../screens/post_detail_screen.dart';
import '../screens/user_profile_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../services/ublock_engine.dart';

/// Unified Athena link router respecting:
/// - In-App Browser (with uBlock Shield) as default vs. external system browser
/// - Morphe `/s/` link resolver, `i.redd.it` in-app viewer, YouTube fallback
/// - In-app Reddit subreddit, post, and `u/<user>` profile deep-routing
Future<void> openAthenaLink({
  required BuildContext context,
  required AppState appState,
  required String url,
  String? title,
  bool forceExternal = false,
}) async {
  final morphe = appState.morphe;
  final rawUri = Uri.tryParse(url.trim());
  final rawScheme = (rawUri?.scheme ?? '').toLowerCase();
  // Security: only route or launch explicit http/https links (block file://, javascript:, etc.)
  if (rawUri == null || (rawScheme != 'http' && rawScheme != 'https')) {
    return;
  }
  final cleanUrl = appState.ublockStripTrackingParams
      ? UBlockEngine.stripTrackingParams(url.trim())
      : url.trim();

  // 1. Resolve Reddit /s/ share links
  if (morphe.resolveSLinks && SLinkResolverService.isSLink(cleanUrl)) {
    final permalink = await appState.api.resolveRedditUrlToPermalink(
      cleanUrl,
      config: appState.spoofConfig,
      morphe: morphe,
    );
    if (permalink != null && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PostDetailScreen(
            appState: appState,
            permalink: permalink,
          ),
        ),
      );
      return;
    }
  }

  final uri = Uri.tryParse(cleanUrl);
  final host = (uri?.host ?? '').toLowerCase();
  final lower = cleanUrl.toLowerCase();

  // 2. Reddit in-app links (posts, users, subreddits)
  if (host.endsWith('reddit.com')) {
    final segments = uri?.pathSegments ?? const [];
    if (segments.contains('comments') && uri != null && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PostDetailScreen(
            appState: appState,
            permalink: uri.path,
          ),
        ),
      );
      return;
    }
    if (segments.length >= 2 &&
        (segments[0] == 'u' || segments[0] == 'user') &&
        context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => UserProfileScreen(
            appState: appState,
            username: segments[1],
          ),
        ),
      );
      return;
    }
    if (segments.length >= 2 && segments[0] == 'r' && context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FeedScreen(
            appState: appState,
            initialSubreddit: segments[1],
            showBackButton: true,
          ),
        ),
      );
      return;
    }
  }

  // 3. Direct images -> in-app MediaViewer
  if (morphe.openRedditImageLinksInApp &&
      (host == 'i.redd.it' ||
          host == 'i.imgur.com' ||
          lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.png') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.gif')) &&
      context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          appState: appState,
          mediaUrl: cleanUrl,
          title: title ?? 'Image',
        ),
      ),
    );
    return;
  }

  // 4. YouTube external playback fallback
  if (morphe.youtubePlaybackExternalFallback &&
      (host.contains('youtube.com') || host.contains('youtu.be'))) {
    await launchUrl(Uri.parse(cleanUrl), mode: LaunchMode.externalApplication);
    return;
  }

  // 5. Default: Athena In-App Browser with uBlock Shield (configurable!)
  if (!forceExternal && appState.useInAppBrowser && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => InAppBrowserScreen(
          appState: appState,
          initialUrl: cleanUrl,
          initialTitle: title,
        ),
      ),
    );
    return;
  }

  // 6. System default external browser
  await launchUrl(Uri.parse(cleanUrl), mode: LaunchMode.externalApplication);
}
