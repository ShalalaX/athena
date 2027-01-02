import 'package:flutter/material.dart';

import '../models/reddit_models.dart';

class ExtractedProfileLink {
  final String platform;
  final String url;
  final String? handle;
  final String source; // 'Profile Bio', 'Pinned Post', 'Post', 'Comment'
  final IconData icon;
  final Color color;

  const ExtractedProfileLink({
    required this.platform,
    required this.url,
    this.handle,
    required this.source,
    required this.icon,
    required this.color,
  });
}

class ProfileLinksResult {
  final List<ExtractedProfileLink> links;
  final List<String> detectedHandles;

  const ProfileLinksResult({
    required this.links,
    required this.detectedHandles,
  });
}

/// Scans a Redditor's public profile metadata, bio, pinned/regular posts, and
/// comments to surface their publicly shared external social links and handles.
class ProfileLinksExtractor {
  static const Set<String> _ignoredHostSuffixes = {
    'reddit.com',
    'redd.it',
    'redditmedia.com',
    'redditstatic.com',
    'imgur.com',
    'redgifs.com',
    'giphy.com',
    'gfycat.com',
    'tenor.com',
    'streamable.com',
    'web.archive.org',
    'archive.is',
    'archive.today',
  };

  static bool _isIgnoredHost(String host) {
    final lower = host.toLowerCase();
    for (final suffix in _ignoredHostSuffixes) {
      if (lower == suffix || lower.endsWith('.$suffix')) return true;
    }
    return false;
  }

  static final RegExp _httpUrlRegex = RegExp(
    r'https?://[^\s<>()\[\]"`]+',
    caseSensitive: false,
  );

  static final RegExp _bareDomainRegex = RegExp(
    r'(?<![@/\w])((?:www\.)?(?:linktr\.ee|beacons\.ai|allmylinks\.com|hoo\.be|carrd\.co|solo\.to|snipfeed\.co|onlyfans\.com|fansly\.com|patreon\.com|ko-fi\.com|instagram\.com|twitter\.com|x\.com|tiktok\.com|youtube\.com|youtu\.be|twitch\.tv|github\.com|discord\.gg|t\.me)/[A-Za-z0-9_.\-@]+)',
    caseSensitive: false,
  );

  static final RegExp _handleHintRegex = RegExp(
    r'\b(instagram|insta|ig|twitter|tiktok|tt|youtube|yt|twitch|onlyfans|of|fansly|patreon|github|telegram|tg)\s*[:=\-]\s*(?!https?://|www\.)@?([A-Za-z0-9_.\-]{2,35})',
    caseSensitive: false,
  );

  static const Set<String> _ignoredHandleWords = {
    'http',
    'https',
    'www',
    'com',
    'the',
    'this',
    'that',
    'here',
    'link',
    'bio',
    'profile',
    'course',
  };

  static final RegExp _trailingPunctRegex = RegExp(r'[.,;:!?)]+$');
  static final RegExp _leadingWwwRegex = RegExp(r'^www\.');
  static final RegExp _trailingSlashRegex = RegExp(r'/$');

  static ProfileLinksResult extract({
    required String username,
    Map<String, dynamic>? about,
    List<RedditPost> posts = const [],
    List<RedditComment> comments = const [],
  }) {
    final byNormalizedUrl = <String, ExtractedProfileLink>{};
    final handles = <String>{};
    if (username.trim().isNotEmpty) {
      handles.add(username.trim());
    }

    void registerUrl(String rawUrl, String source, {String? explicitHandle}) {
      var clean = rawUrl.trim().replaceAll(_trailingPunctRegex, '');
      if (!clean.toLowerCase().startsWith('http://') &&
          !clean.toLowerCase().startsWith('https://')) {
        clean = 'https://$clean';
      }
      final uri = Uri.tryParse(clean);
      if (uri == null || uri.host.isEmpty) return;
      final host = uri.host.toLowerCase();
      if (_isIgnoredHost(host)) return;

      final normalizedKey =
          '${host.replaceFirst(_leadingWwwRegex, '')}${uri.path.replaceFirst(_trailingSlashRegex, '').toLowerCase()}';
      if (byNormalizedUrl.containsKey(normalizedKey)) return;

      final meta = _classifyPlatform(uri);
      final handle = explicitHandle ?? _extractHandleFromUri(uri);
      if (handle != null && handle.length >= 2) {
        handles.add(handle.replaceFirst('@', ''));
      }

      byNormalizedUrl[normalizedKey] = ExtractedProfileLink(
        platform: meta.platform,
        url: clean,
        handle: handle,
        source: source,
        icon: meta.icon,
        color: meta.color,
      );
    }

    void scanText(String? text, String source) {
      if (text == null || text.trim().isEmpty) return;
      for (final m in _httpUrlRegex.allMatches(text)) {
        registerUrl(m.group(0)!, source);
      }
      for (final m in _bareDomainRegex.allMatches(text)) {
        registerUrl('https://${m.group(1)!}', source);
      }
      for (final m in _handleHintRegex.allMatches(text)) {
        final key = m.group(1)!.toLowerCase();
        final rawHandle = m.group(2)!.replaceFirst('@', '');
        if (rawHandle.isEmpty ||
            _ignoredHandleWords.contains(rawHandle.toLowerCase())) {
          continue;
        }
        final builtUrl = _urlForPlatformHint(key, rawHandle);
        if (builtUrl != null) {
          registerUrl(builtUrl, source, explicitHandle: rawHandle);
        }
      }
    }

    // 1. Official Reddit profile bio / title / social links
    final sub = about?['subreddit'];
    if (sub is Map<String, dynamic>) {
      scanText(sub['public_description'] as String?, 'Profile Bio');
      scanText(sub['title'] as String?, 'Profile Bio');
    }
    final socialLinks = about?['social_links'];
    if (socialLinks is List) {
      for (final item in socialLinks) {
        if (item is Map<String, dynamic> && item['outbound_url'] is String) {
          registerUrl(
            item['outbound_url'] as String,
            'Profile Socials',
            explicitHandle: item['title'] as String?,
          );
        }
      }
    }

    // 2. Pinned posts first, then regular posts
    final pinnedPosts = posts.where((p) => p.stickied);
    final regularPosts = posts.where((p) => !p.stickied);
    for (final p in pinnedPosts) {
      if (!p.isSelf && p.url.startsWith('http')) {
        registerUrl(p.url, 'Pinned Post');
      }
      scanText(p.title, 'Pinned Post');
      scanText(p.selftext, 'Pinned Post');
    }
    for (final p in regularPosts) {
      if (!p.isSelf && p.url.startsWith('http')) {
        registerUrl(p.url, 'Post');
      }
      scanText(p.selftext, 'Post');
    }

    // 3. Comments
    for (final c in comments) {
      scanText(c.body, 'Comment');
    }

    return ProfileLinksResult(
      links: byNormalizedUrl.values.toList(),
      detectedHandles: handles.toList(),
    );
  }

  static String? _urlForPlatformHint(String hint, String handle) {
    switch (hint) {
      case 'instagram':
      case 'insta':
      case 'ig':
        return 'https://instagram.com/$handle';
      case 'twitter':
        return 'https://x.com/$handle';
      case 'tiktok':
      case 'tt':
        return 'https://tiktok.com/@$handle';
      case 'youtube':
      case 'yt':
        return 'https://youtube.com/@$handle';
      case 'twitch':
        return 'https://twitch.tv/$handle';
      case 'onlyfans':
      case 'of':
        return 'https://onlyfans.com/$handle';
      case 'fansly':
        return 'https://fansly.com/$handle';
      case 'patreon':
        return 'https://patreon.com/$handle';
      case 'github':
        return 'https://github.com/$handle';
      case 'telegram':
      case 'tg':
        return 'https://t.me/$handle';
      default:
        return null;
    }
  }

  static String? _extractHandleFromUri(Uri uri) {
    final segments = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
    if (segments.isEmpty) return null;
    final first = segments.first;
    const generic = {
      'user',
      'u',
      'channel',
      'c',
      'watch',
      'p',
      'reel',
      'status',
      'posts',
      'home',
      'explore',
      'invite',
    };
    if (generic.contains(first.toLowerCase())) {
      return segments.length > 1 ? segments[1] : null;
    }
    return first;
  }

  static ({String platform, IconData icon, Color color}) _classifyPlatform(
    Uri uri,
  ) {
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    if (host.contains('linktr.ee') ||
        host.contains('beacons.ai') ||
        host.contains('allmylinks') ||
        host.contains('hoo.be') ||
        host.contains('solo.to') ||
        host.contains('snipfeed') ||
        host.contains('carrd.co')) {
      return (
        platform: host.contains('linktr.ee')
            ? 'Linktree'
            : (host.contains('beacons.ai') ? 'Beacons' : 'Link Hub'),
        icon: Icons.hub_rounded,
        color: const Color(0xFF39E09B),
      );
    }
    if (host.contains('onlyfans.com')) {
      return (
        platform: 'OnlyFans (Official)',
        icon: Icons.verified_user_outlined,
        color: const Color(0xFF00AFF0),
      );
    }
    if (host.contains('fansly.com')) {
      return (
        platform: 'Fansly (Official)',
        icon: Icons.verified_user_outlined,
        color: const Color(0xFF1FA1F1),
      );
    }
    if (host.contains('instagram.com')) {
      return (
        platform: 'Instagram',
        icon: Icons.camera_alt_outlined,
        color: const Color(0xFFE1306C),
      );
    }
    if (host == 'x.com' || host.contains('twitter.com')) {
      return (
        platform: 'X / Twitter',
        icon: Icons.alternate_email_rounded,
        color: const Color(0xFF1DA1F2),
      );
    }
    if (host.contains('tiktok.com')) {
      return (
        platform: 'TikTok',
        icon: Icons.music_note_rounded,
        color: const Color(0xFFFF2C55),
      );
    }
    if (host.contains('youtube.com') || host.contains('youtu.be')) {
      return (
        platform: 'YouTube',
        icon: Icons.smart_display_rounded,
        color: const Color(0xFFFF0000),
      );
    }
    if (host.contains('twitch.tv')) {
      return (
        platform: 'Twitch',
        icon: Icons.live_tv_rounded,
        color: const Color(0xFF9146FF),
      );
    }
    if (host.contains('github.com')) {
      return (
        platform: 'GitHub',
        icon: Icons.code_rounded,
        color: const Color(0xFF8B949E),
      );
    }
    if (host.contains('patreon.com') || host.contains('ko-fi.com')) {
      return (
        platform: host.contains('patreon') ? 'Patreon' : 'Ko-fi',
        icon: Icons.favorite_outline_rounded,
        color: const Color(0xFFFF424D),
      );
    }
    if (host.contains('discord.gg') || host.contains('discord.com')) {
      return (
        platform: 'Discord',
        icon: Icons.forum_rounded,
        color: const Color(0xFF5865F2),
      );
    }
    return (
      platform: host,
      icon: Icons.public_rounded,
      color: const Color(0xFF6B7CFF),
    );
  }
}
