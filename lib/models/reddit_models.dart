/// Parsed entry from Reddit's `media_metadata` map (used in comments and
/// selftext posts for native `![img](id)`, `![gif](id)`, `![gif](giphy|id)`,
/// and custom `![img](emote|...)` embeds).
class RedditMediaMetadataItem {
  final String id;
  final String type; // Image, AnimatedImage, RedditVideo, Emoji
  final String? mimeType;
  final String? imageUrl;
  final String? gifUrl;
  final String? mp4Url;
  final String? posterUrl;
  final String? canonicalUrl;
  final String? extUrl;
  final List<String> previewUrls;
  final int width;
  final int height;
  final bool isAnimated;
  final bool isEmoji;

  const RedditMediaMetadataItem({
    required this.id,
    required this.type,
    this.mimeType,
    this.imageUrl,
    this.gifUrl,
    this.mp4Url,
    this.posterUrl,
    this.canonicalUrl,
    this.extUrl,
    this.previewUrls = const [],
    this.width = 0,
    this.height = 0,
    this.isAnimated = false,
    this.isEmoji = false,
  });

  /// Ordered deduplicated image/GIF URL candidates for rendering inline.
  List<String> candidateImageUrls() {
    final out = <String>[];
    void add(String? u) {
      if (u == null) return;
      final clean = RedditPost.unescapeHtml(u.trim());
      if (clean.startsWith('http') && !out.contains(clean)) {
        out.add(clean);
      }
    }

    if (isAnimated) {
      add(gifUrl);
      add(imageUrl);
      add(canonicalUrl);
      add(posterUrl);
      for (final p in previewUrls.reversed) {
        add(p);
      }
      add(extUrl);
    } else {
      add(imageUrl);
      add(canonicalUrl);
      add(gifUrl);
      for (final p in previewUrls.reversed) {
        add(p);
      }
      add(posterUrl);
      add(extUrl);
    }
    return out;
  }

  static Map<String, RedditMediaMetadataItem> parseMap(dynamic raw) {
    if (raw is! Map) return const {};
    final result = <String, RedditMediaMetadataItem>{};

    for (final entry in raw.entries) {
      final key = entry.key?.toString().trim() ?? '';
      final val = entry.value;
      if (key.isEmpty || val is! Map) continue;

      final status = (val['status'] as String?)?.toLowerCase();
      if (status != null && status != 'valid' && status != 'unprocessed') {
        continue;
      }

      final eType = (val['e'] as String?)?.trim() ?? 'Image';
      final tTag = (val['t'] as String?)?.trim().toLowerCase() ?? '';
      final mime = (val['m'] as String?)?.trim();
      final isEmoji = tTag == 'emoji' ||
          tTag == 'sticker' ||
          key.toLowerCase().startsWith('emote|');
      final isAnimated = eType == 'AnimatedImage' ||
          eType == 'RedditVideo' ||
          (mime?.toLowerCase().contains('gif') ?? false);

      final s = val['s'] is Map ? val['s'] as Map : null;
      String? cleanUrl(dynamic v) {
        if (v is! String || v.trim().isEmpty) return null;
        final u = RedditPost.unescapeHtml(v.trim());
        return u.startsWith('http') ? u : null;
      }

      final imageUrl = cleanUrl(s?['u']);
      final gifUrl = cleanUrl(s?['gif']);
      final mp4Url = cleanUrl(s?['mp4']) ??
          cleanUrl(val['hlsUrl']) ??
          cleanUrl(val['dashUrl']);
      final extUrl = cleanUrl(val['ext']);

      var width =
          (s?['x'] as num?)?.toInt() ?? (val['x'] as num?)?.toInt() ?? 0;
      var height =
          (s?['y'] as num?)?.toInt() ?? (val['y'] as num?)?.toInt() ?? 0;

      final previewUrls = <String>[];
      String? posterUrl;
      final pList = val['p'];
      if (pList is List) {
        for (final pItem in pList) {
          if (pItem is! Map) continue;
          final pu = cleanUrl(pItem['u']);
          if (pu != null) {
            previewUrls.add(pu);
            posterUrl = pu;
          }
          if (width == 0 || height == 0) {
            final px = (pItem['x'] as num?)?.toInt() ?? 0;
            final py = (pItem['y'] as num?)?.toInt() ?? 0;
            if (px > width && py > height) {
              width = px;
              height = py;
            }
          }
        }
      }

      String? canonicalUrl;
      if (!key.contains('|') && !isEmoji) {
        final ext = _extFromMime(mime) ?? (isAnimated ? 'gif' : 'jpg');
        canonicalUrl = 'https://i.redd.it/$key.$ext';
      }

      if (imageUrl == null &&
          gifUrl == null &&
          mp4Url == null &&
          previewUrls.isEmpty &&
          extUrl == null &&
          canonicalUrl == null) {
        continue;
      }

      result[key] = RedditMediaMetadataItem(
        id: key,
        type: eType,
        mimeType: mime,
        imageUrl: imageUrl,
        gifUrl: gifUrl,
        mp4Url: mp4Url,
        posterUrl: posterUrl,
        canonicalUrl: canonicalUrl,
        extUrl: extUrl,
        previewUrls: previewUrls,
        width: width,
        height: height,
        isAnimated: isAnimated,
        isEmoji: isEmoji,
      );
    }

    return result;
  }

  static String? _extFromMime(String? mime) {
    final m = mime?.toLowerCase() ?? '';
    if (m.contains('gif')) return 'gif';
    if (m.contains('png')) return 'png';
    if (m.contains('webp')) return 'webp';
    if (m.contains('jpeg') || m.contains('jpg')) return 'jpg';
    return null;
  }
}

class RedditGalleryItem {
  final String id;
  final String url;
  /// Unsigned canonical `https://i.redd.it/<media_id>.<ext>` URL derived from
  /// `media_metadata` — stays live even after `preview.redd.it` HMAC signatures
  /// in PullPush / Arctic Shift archives expire.
  final String? canonicalUrl;
  final bool isAnimated;
  final String? caption;
  final int width;
  final int height;

  const RedditGalleryItem({
    required this.id,
    required this.url,
    this.canonicalUrl,
    this.isAnimated = false,
    this.caption,
    this.width = 0,
    this.height = 0,
  });

  /// Ordered URL candidates for loading this gallery item.
  /// Archived posts prefer the unsigned `i.redd.it` URL first since archived
  /// `preview.redd.it` signatures are expired.
  List<String> candidateUrls({bool preferCanonical = false}) {
    return RedditPost.buildMediaFallbackChain(
      primaryUrl: preferCanonical ? (canonicalUrl ?? url) : url,
      secondaryUrls: [
        if (preferCanonical) url else ?canonicalUrl,
      ],
    );
  }
}

class RedditPost {
  final String id;
  final String fullname;
  final String subreddit;
  final String title;
  final String author;
  final String selftext;
  final String url;
  final String permalink;
  final String domain;
  final int score;
  final double upvoteRatio;
  final int numComments;
  final DateTime createdUtc;
  final bool isSelf;
  final bool isVideo;
  final bool isGallery;
  final bool over18;
  final bool spoiler;
  final bool stickied;
  final bool locked;
  final bool saved;
  final bool? likes; // true = upvoted, false = downvoted, null = neutral
  final String? thumbnail;
  final String? previewImageUrl;
  final int previewWidth;
  final int previewHeight;
  final String? videoUrl;
  final String? hlsUrl;
  final String? dashUrl;
  final String? mp4PreviewUrl;
  final String? flairText;
  final String? flairBackgroundColor;
  final String? flairTextColor;
  final List<RedditGalleryItem> galleryItems;
  final Map<String, RedditMediaMetadataItem> mediaMetadata;
  final bool isRestoredFromArchive;
  final String? archiveStatusLabel; // e.g. 'HIDDEN', 'MOD REMOVED', 'DELETED'
  final String? removedByCategory;
  final bool isRobotIndexable;

  const RedditPost({
    required this.id,
    required this.fullname,
    required this.subreddit,
    required this.title,
    required this.author,
    required this.selftext,
    required this.url,
    required this.permalink,
    required this.domain,
    required this.score,
    required this.upvoteRatio,
    required this.numComments,
    required this.createdUtc,
    required this.isSelf,
    required this.isVideo,
    required this.isGallery,
    required this.over18,
    required this.spoiler,
    required this.stickied,
    required this.locked,
    required this.saved,
    required this.likes,
    this.thumbnail,
    this.previewImageUrl,
    this.previewWidth = 0,
    this.previewHeight = 0,
    this.videoUrl,
    this.hlsUrl,
    this.dashUrl,
    this.mp4PreviewUrl,
    this.flairText,
    this.flairBackgroundColor,
    this.flairTextColor,
    this.galleryItems = const [],
    this.mediaMetadata = const {},
    this.isRestoredFromArchive = false,
    this.archiveStatusLabel,
    this.removedByCategory,
    this.isRobotIndexable = true,
  });

  /// Safe clamped aspect ratio for zero-layout-shift image placeholders.
  double get mediaAspectRatio {
    if (previewWidth > 0 && previewHeight > 0) {
      return (previewWidth / previewHeight).clamp(0.75, 2.2);
    }
    if (galleryItems.isNotEmpty &&
        galleryItems.first.width > 0 &&
        galleryItems.first.height > 0) {
      return (galleryItems.first.width / galleryItems.first.height)
          .clamp(0.75, 2.2);
    }
    return 1.5;
  }

  bool get isDeletedOrRemoved =>
      author == '[deleted]' ||
      author == '[removed]' ||
      selftext == '[deleted]' ||
      selftext == '[removed]';

  bool get isDirectImage {
    final lower = url.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        domain == 'i.redd.it' ||
        domain == 'i.imgur.com';
  }

  bool get isDirectRedditGif =>
      domain == 'i.redd.it' && url.toLowerCase().endsWith('.gif');

  bool get isRedgifs =>
      domain.contains('redgifs.com') || url.toLowerCase().contains('redgifs.com');

  bool get isGiphy =>
      domain.contains('giphy.com') || url.toLowerCase().contains('giphy.com');

  bool get isYouTube =>
      domain.contains('youtube.com') ||
      domain.contains('youtu.be') ||
      url.toLowerCase().contains('youtube.com') ||
      url.toLowerCase().contains('youtu.be');

  bool get hasMedia =>
      isDirectImage ||
      isVideo ||
      isGallery ||
      isRedgifs ||
      isGiphy ||
      (previewImageUrl != null && previewImageUrl!.isNotEmpty);

  /// Converts signed `preview.redd.it/<file>?...` URLs to unsigned canonical
  /// `https://i.redd.it/<file>` URLs (Reddit's CDN serves these without HMAC).
  static String? toUnsignedRedditImageUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return null;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (host == 'preview.redd.it' || host == 'external-preview.redd.it') {
      if (host == 'preview.redd.it' && uri.pathSegments.isNotEmpty) {
        final file = uri.pathSegments.last;
        if (file.isNotEmpty && file.contains('.')) {
          return 'https://i.redd.it/$file';
        }
      }
      return null;
    }
    if (host == 'i.redd.it') {
      return 'https://i.redd.it${uri.path}';
    }
    return null;
  }

  /// Maps Reddit `media_metadata.<id>.m` MIME types to file extensions.
  static String extensionForMime(String? mime) {
    final lower = (mime ?? '').toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('gif')) return 'gif';
    if (lower.contains('webp')) return 'webp';
    if (lower.contains('jpeg') || lower.contains('jpg')) return 'jpg';
    return 'jpg';
  }

  /// Builds an ordered, deduplicated chain of image URLs to try sequentially
  /// on load errors (including `.jpeg` / `.jpg` / `.png` swaps for archived
  /// `i.redd.it` media mirroring Boost Morphe's `RedditMediaUndeleteInterceptor`).
  static List<String> buildMediaFallbackChain({
    required String? primaryUrl,
    List<String?> secondaryUrls = const [],
    bool preferUnsignedFirst = false,
  }) {
    final rawOrdered = <String>[];
    void addIfValid(String? u) {
      if (u == null) return;
      final clean = unescapeHtml(u).trim();
      if (clean.startsWith('http') && !rawOrdered.contains(clean)) {
        rawOrdered.add(clean);
      }
    }

    if (preferUnsignedFirst) {
      addIfValid(toUnsignedRedditImageUrl(primaryUrl));
      for (final s in secondaryUrls) {
        addIfValid(toUnsignedRedditImageUrl(s));
      }
    }
    addIfValid(primaryUrl);
    for (final s in secondaryUrls) {
      addIfValid(s);
    }
    if (!preferUnsignedFirst) {
      addIfValid(toUnsignedRedditImageUrl(primaryUrl));
      for (final s in secondaryUrls) {
        addIfValid(toUnsignedRedditImageUrl(s));
      }
    }

    // Add extension variants for i.redd.it links (some archived posts store
    // `.jpg` when CDN holds `.jpeg`, or omit extension altogether).
    final expanded = <String>[];
    for (final candidate in rawOrdered) {
      if (!expanded.contains(candidate)) expanded.add(candidate);
      final uri = Uri.tryParse(candidate);
      if (uri != null && uri.host.toLowerCase() == 'i.redd.it') {
        final path = uri.path;
        final lower = path.toLowerCase();
        if (!lower.contains('.')) {
          for (final ext in const ['.jpeg', '.jpg', '.png']) {
            final v = 'https://i.redd.it$path$ext';
            if (!expanded.contains(v)) expanded.add(v);
          }
        } else if (lower.endsWith('.jpg')) {
          final v = 'https://i.redd.it${path.substring(0, path.length - 4)}.jpeg';
          if (!expanded.contains(v)) expanded.add(v);
        } else if (lower.endsWith('.jpeg')) {
          final v = 'https://i.redd.it${path.substring(0, path.length - 5)}.jpg';
          if (!expanded.contains(v)) expanded.add(v);
        }
      }
    }
    return expanded;
  }

  /// Ordered image candidates for this post's primary feed preview.
  List<String> previewImageCandidates() {
    final preferUnsigned = isRestoredFromArchive || archiveStatusLabel != null;
    if (isGallery && galleryItems.isNotEmpty) {
      return galleryItems.first
          .candidateUrls(preferCanonical: preferUnsigned);
    }
    return buildMediaFallbackChain(
      primaryUrl: preferUnsigned
          ? (isDirectImage ? url : (previewImageUrl ?? thumbnail))
          : (previewImageUrl ?? (isDirectImage ? url : thumbnail)),
      secondaryUrls: [
        if (isDirectImage) url,
        previewImageUrl,
        thumbnail,
      ],
      preferUnsignedFirst: preferUnsigned,
    );
  }

  RedditPost copyWith({
    String? title,
    String? author,
    String? selftext,
    String? url,
    String? domain,
    int? score,
    double? upvoteRatio,
    int? numComments,
    bool? isVideo,
    bool? isGallery,
    bool? saved,
    bool? likes,
    bool clearLikes = false,
    String? thumbnail,
    String? previewImageUrl,
    int? previewWidth,
    int? previewHeight,
    String? videoUrl,
    String? hlsUrl,
    String? dashUrl,
    String? mp4PreviewUrl,
    List<RedditGalleryItem>? galleryItems,
    bool? isRestoredFromArchive,
    String? archiveStatusLabel,
    String? removedByCategory,
    bool? isRobotIndexable,
  }) {
    return RedditPost(
      id: id,
      fullname: fullname,
      subreddit: subreddit,
      title: title ?? this.title,
      author: author ?? this.author,
      selftext: selftext ?? this.selftext,
      url: url ?? this.url,
      permalink: permalink,
      domain: domain ?? this.domain,
      score: score ?? this.score,
      upvoteRatio: upvoteRatio ?? this.upvoteRatio,
      numComments: numComments ?? this.numComments,
      createdUtc: createdUtc,
      isSelf: isSelf,
      isVideo: isVideo ?? this.isVideo,
      isGallery: isGallery ?? this.isGallery,
      over18: over18,
      spoiler: spoiler,
      stickied: stickied,
      locked: locked,
      saved: saved ?? this.saved,
      likes: clearLikes ? null : (likes ?? this.likes),
      thumbnail: thumbnail ?? this.thumbnail,
      previewImageUrl: previewImageUrl ?? this.previewImageUrl,
      previewWidth: previewWidth ?? this.previewWidth,
      previewHeight: previewHeight ?? this.previewHeight,
      videoUrl: videoUrl ?? this.videoUrl,
      hlsUrl: hlsUrl ?? this.hlsUrl,
      dashUrl: dashUrl ?? this.dashUrl,
      mp4PreviewUrl: mp4PreviewUrl ?? this.mp4PreviewUrl,
      flairText: flairText,
      flairBackgroundColor: flairBackgroundColor,
      flairTextColor: flairTextColor,
      galleryItems: galleryItems ?? this.galleryItems,
      mediaMetadata: mediaMetadata,
      isRestoredFromArchive:
          isRestoredFromArchive ?? this.isRestoredFromArchive,
      archiveStatusLabel: archiveStatusLabel ?? this.archiveStatusLabel,
      removedByCategory: removedByCategory ?? this.removedByCategory,
      isRobotIndexable: isRobotIndexable ?? this.isRobotIndexable,
    );
  }

  /// Repeatedly unescapes HTML entities (handles PullPush double-escaped `&amp;amp;`).
  static String unescapeHtml(String value) {
    var out = value;
    for (var i = 0; i < 4 && out.contains('&amp;'); i++) {
      out = out.replaceAll('&amp;', '&');
    }
    return out
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  static String _unescape(String value) => unescapeHtml(value);

  factory RedditPost.fromJson(Map<String, dynamic> raw) {
    final data = (raw['data'] is Map<String, dynamic>)
        ? raw['data'] as Map<String, dynamic>
        : raw;

    String? previewUrl;
    String? mp4PreviewUrl;
    var previewWidth = 0;
    var previewHeight = 0;
    final preview = data['preview'];
    if (preview is Map<String, dynamic>) {
      final images = preview['images'];
      if (images is List && images.isNotEmpty) {
        final first = images.first;
        if (first is Map<String, dynamic>) {
          // Extract Reddit's hardware-friendly MP4 variant for animated GIFs
          // (avoids laggy CPU decoding of 20MB animated GIFs in the feed!)
          final variants = first['variants'];
          if (variants is Map<String, dynamic>) {
            final mp4 = variants['mp4'];
            if (mp4 is Map<String, dynamic>) {
              final mp4Res = mp4['resolutions'];
              if (mp4Res is List && mp4Res.isNotEmpty) {
                Map<String, dynamic>? chosenMp4;
                for (final r in mp4Res) {
                  if (r is! Map<String, dynamic>) continue;
                  final w = (r['width'] as num?)?.toInt() ?? 0;
                  if (r['url'] is String && w >= 480 && w <= 960) {
                    chosenMp4 = r;
                  }
                }
                chosenMp4 ??= mp4Res.last is Map<String, dynamic>
                    ? mp4Res.last as Map<String, dynamic>
                    : null;
                if (chosenMp4 != null && chosenMp4['url'] is String) {
                  mp4PreviewUrl = _unescape(chosenMp4['url'] as String);
                }
              }
              final mp4Src = mp4['source'];
              if (mp4PreviewUrl == null &&
                  mp4Src is Map<String, dynamic> &&
                  mp4Src['url'] is String) {
                mp4PreviewUrl = _unescape(mp4Src['url'] as String);
              }
            }
          }

          // Pick an ideal feed-sized resolution (~640-1080px wide) instead of
          // decoding massive 4000px raw images while scrolling!
          final resolutions = first['resolutions'];
          if (resolutions is List && resolutions.isNotEmpty) {
            Map<String, dynamic>? chosen;
            for (final r in resolutions) {
              if (r is! Map<String, dynamic>) continue;
              final w = (r['width'] as num?)?.toInt() ?? 0;
              if (r['url'] is String && w >= 640 && w <= 1080) {
                chosen = r;
              }
            }
            chosen ??= resolutions.last is Map<String, dynamic>
                ? resolutions.last as Map<String, dynamic>
                : null;
            if (chosen != null && chosen['url'] is String) {
              previewUrl = _unescape(chosen['url'] as String);
              previewWidth = (chosen['width'] as num?)?.toInt() ?? 0;
              previewHeight = (chosen['height'] as num?)?.toInt() ?? 0;
            }
          }
          final source = first['source'];
          if (source is Map<String, dynamic>) {
            if (previewUrl == null && source['url'] is String) {
              previewUrl = _unescape(source['url'] as String);
            }
            if (previewWidth == 0) {
              previewWidth = (source['width'] as num?)?.toInt() ?? 0;
              previewHeight = (source['height'] as num?)?.toInt() ?? 0;
            }
          }
        }
      }
    }

    String? videoUrl;
    String? hlsUrl;
    String? dashUrl;
    final secureMedia = data['secure_media'] ?? data['media'];
    if (secureMedia is Map<String, dynamic>) {
      final rv = secureMedia['reddit_video'];
      if (rv is Map<String, dynamic>) {
        if (rv['fallback_url'] is String) {
          videoUrl = _unescape(rv['fallback_url'] as String);
        }
        if (rv['hls_url'] is String) {
          hlsUrl = _unescape(rv['hls_url'] as String);
        }
        if (rv['dash_url'] is String) {
          dashUrl = _unescape(rv['dash_url'] as String);
        }
      }
    }
    // Also check reddit_video_preview (e.g. Gfycat/Redgifs/Imgur GIFVs)
    if (videoUrl == null && preview is Map<String, dynamic>) {
      final rvp = preview['reddit_video_preview'];
      if (rvp is Map<String, dynamic>) {
        if (rvp['fallback_url'] is String) {
          videoUrl = _unescape(rvp['fallback_url'] as String);
        }
        if (rvp['hls_url'] is String) {
          hlsUrl = _unescape(rvp['hls_url'] as String);
        }
      }
    }

    // Parse Reddit gallery metadata (with unsigned `i.redd.it/<id>.<ext>` fallback
    // so archived PullPush/Arctic Shift galleries still render after signed URLs expire)
    final galleryItems = <RedditGalleryItem>[];
    final galleryData = data['gallery_data'];
    final mediaMetadata = data['media_metadata'];
    if (galleryData is Map<String, dynamic> &&
        mediaMetadata is Map<String, dynamic>) {
      final items = galleryData['items'];
      if (items is List) {
        for (final entry in items) {
          if (entry is! Map<String, dynamic>) continue;
          final mediaId = entry['media_id'] as String?;
          if (mediaId == null || mediaId.isEmpty) continue;
          final meta = mediaMetadata[mediaId];
          if (meta is! Map<String, dynamic>) continue;
          final s = meta['s'];
          final mime = meta['m'] as String?;
          final ext = extensionForMime(mime);
          final canonicalUrl = 'https://i.redd.it/$mediaId.$ext';
          final rawUrl = (s is Map<String, dynamic>)
              ? (s['u'] ?? s['gif'] ?? s['mp4']) as String?
              : null;
          final effectiveUrl =
              (rawUrl != null && rawUrl.isNotEmpty) ? _unescape(rawUrl) : canonicalUrl;
          final isAnim = meta['e'] == 'AnimatedImage' ||
              (s is Map<String, dynamic> && (s['gif'] != null || s['mp4'] != null));
          galleryItems.add(
            RedditGalleryItem(
              id: mediaId,
              url: effectiveUrl,
              canonicalUrl: canonicalUrl,
              isAnimated: isAnim,
              caption: entry['caption'] as String?,
              width: s is Map<String, dynamic> ? (s['x'] as num?)?.toInt() ?? 0 : 0,
              height: s is Map<String, dynamic> ? (s['y'] as num?)?.toInt() ?? 0 : 0,
            ),
          );
        }
      }
    }

    final thumbRaw = data['thumbnail'] as String?;
    final validThumb = (thumbRaw != null && thumbRaw.startsWith('http'))
        ? _unescape(thumbRaw)
        : null;

    final createdSeconds = (data['created_utc'] as num?)?.toDouble() ?? 0;
    final id = (data['id'] as String?) ?? '';

    return RedditPost(
      id: id,
      fullname: (data['name'] as String?) ?? 't3_$id',
      subreddit: (data['subreddit'] as String?) ?? 'all',
      title: _unescape((data['title'] as String?) ?? ''),
      author: (data['author'] as String?) ?? '[deleted]',
      selftext: _unescape((data['selftext'] as String?) ?? ''),
      url: _unescape((data['url'] as String?) ?? ''),
      permalink: (data['permalink'] as String?) ?? '/comments/$id/',
      domain: (data['domain'] as String?) ?? '',
      score: (data['score'] as num?)?.toInt() ?? 0,
      upvoteRatio: (data['upvote_ratio'] as num?)?.toDouble() ?? 1.0,
      numComments: (data['num_comments'] as num?)?.toInt() ?? 0,
      createdUtc: DateTime.fromMillisecondsSinceEpoch(
        (createdSeconds * 1000).round(),
        isUtc: true,
      ),
      isSelf: (data['is_self'] as bool?) ?? false,
      isVideo: (data['is_video'] as bool?) ?? (videoUrl != null),
      isGallery: (data['is_gallery'] as bool?) ?? galleryItems.isNotEmpty,
      over18: (data['over_18'] as bool?) ?? false,
      spoiler: (data['spoiler'] as bool?) ?? false,
      stickied: (data['stickied'] as bool?) ?? false,
      locked: (data['locked'] as bool?) ?? false,
      saved: (data['saved'] as bool?) ?? false,
      likes: data['likes'] as bool?,
      thumbnail: validThumb,
      previewImageUrl: previewUrl ??
          (galleryItems.isNotEmpty ? galleryItems.first.url : null),
      previewWidth: previewWidth > 0
          ? previewWidth
          : (galleryItems.isNotEmpty ? galleryItems.first.width : 0),
      previewHeight: previewHeight > 0
          ? previewHeight
          : (galleryItems.isNotEmpty ? galleryItems.first.height : 0),
      videoUrl: videoUrl,
      hlsUrl: hlsUrl,
      dashUrl: dashUrl,
      mp4PreviewUrl: mp4PreviewUrl,
      flairText: data['link_flair_text'] is String &&
              (data['link_flair_text'] as String).trim().isNotEmpty
          ? _unescape(data['link_flair_text'] as String)
          : null,
      flairBackgroundColor: data['link_flair_background_color'] as String?,
      flairTextColor: data['link_flair_text_color'] as String?,
      galleryItems: galleryItems,
      mediaMetadata: RedditMediaMetadataItem.parseMap(data['media_metadata']),
      removedByCategory: data['removed_by_category'] as String?,
      isRobotIndexable: (data['is_robot_indexable'] as bool?) ?? true,
    );
  }
}

class RedditComment {
  final String id;
  final String fullname;
  final String author;
  final String body;
  final int score;
  final bool scoreHidden;
  final DateTime createdUtc;
  final int depth;
  final bool isSubmitter;
  final bool stickied;
  final String? distinguished;
  final String? authorFlairText;
  final String? authorFlairBackgroundColor;
  final String? authorFlairTextColor;
  final bool? likes;
  final bool saved;
  final List<RedditComment> replies;
  final bool isRestoredFromArchive;
  final Map<String, RedditMediaMetadataItem> mediaMetadata;
  final String? subreddit;
  final String? linkId;
  final String? permalink;
  final String? linkTitle;

  const RedditComment({
    required this.id,
    required this.fullname,
    required this.author,
    required this.body,
    required this.score,
    this.scoreHidden = false,
    required this.createdUtc,
    required this.depth,
    this.isSubmitter = false,
    this.stickied = false,
    this.distinguished,
    this.authorFlairText,
    this.authorFlairBackgroundColor,
    this.authorFlairTextColor,
    this.likes,
    this.saved = false,
    this.replies = const [],
    this.isRestoredFromArchive = false,
    this.mediaMetadata = const {},
    this.subreddit,
    this.linkId,
    this.permalink,
    this.linkTitle,
  });

  /// Resolves the parent post's Reddit permalink so tapping a comment on a
  /// user's profile or archived-comments tab opens the full parent post.
  String? get parentPostPermalink {
    final p = permalink?.trim();
    if (p != null && p.isNotEmpty) {
      final m = RegExp(
        r'^(?:/r/[^/]+)?/comments/([a-z0-9]+)(?:/[^/?#]+)?',
        caseSensitive: false,
      ).firstMatch(p);
      if (m != null) {
        return '${m.group(0)}/';
      }
    }
    final lid = linkId?.trim();
    if (lid != null && lid.isNotEmpty) {
      final postId = lid.startsWith('t3_') ? lid.substring(3) : lid;
      if (postId.isNotEmpty) {
        if (subreddit != null && subreddit!.isNotEmpty) {
          return '/r/$subreddit/comments/$postId/';
        }
        return '/comments/$postId/';
      }
    }
    return null;
  }

  bool get isDeletedOrRemoved =>
      author == '[deleted]' ||
      author == '[removed]' ||
      body.trim() == '[deleted]' ||
      body.trim() == '[removed]';

  RedditComment copyWith({
    String? author,
    String? body,
    int? score,
    bool? scoreHidden,
    bool? likes,
    bool clearLikes = false,
    bool? saved,
    List<RedditComment>? replies,
    bool? isRestoredFromArchive,
    Map<String, RedditMediaMetadataItem>? mediaMetadata,
    String? subreddit,
    String? linkId,
    String? permalink,
    String? linkTitle,
  }) {
    return RedditComment(
      id: id,
      fullname: fullname,
      author: author ?? this.author,
      body: body ?? this.body,
      score: score ?? this.score,
      scoreHidden: scoreHidden ?? this.scoreHidden,
      createdUtc: createdUtc,
      depth: depth,
      isSubmitter: isSubmitter,
      stickied: stickied,
      distinguished: distinguished,
      authorFlairText: authorFlairText,
      authorFlairBackgroundColor: authorFlairBackgroundColor,
      authorFlairTextColor: authorFlairTextColor,
      likes: clearLikes ? null : (likes ?? this.likes),
      saved: saved ?? this.saved,
      replies: replies ?? this.replies,
      isRestoredFromArchive:
          isRestoredFromArchive ?? this.isRestoredFromArchive,
      mediaMetadata: mediaMetadata ?? this.mediaMetadata,
      subreddit: subreddit ?? this.subreddit,
      linkId: linkId ?? this.linkId,
      permalink: permalink ?? this.permalink,
      linkTitle: linkTitle ?? this.linkTitle,
    );
  }

  /// Repeatedly unescapes HTML entities (handles PullPush double-escaped `&amp;amp;`).
  static String unescapeHtml(String value) {
    var out = value;
    for (var i = 0; i < 4 && out.contains('&amp;'); i++) {
      out = out.replaceAll('&amp;', '&');
    }
    return out
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  static String _unescape(String value) => unescapeHtml(value);

  static List<RedditComment> parseTree(dynamic listing, {int depth = 0}) {
    if (listing is! Map<String, dynamic>) return const [];
    final data = listing['data'];
    if (data is! Map<String, dynamic>) return const [];
    final children = data['children'];
    if (children is! List) return const [];

    final result = <RedditComment>[];
    for (final child in children) {
      if (child is! Map<String, dynamic>) continue;
      if (child['kind'] != 't1') continue;
      final d = child['data'];
      if (d is! Map<String, dynamic>) continue;
      final id = (d['id'] as String?) ?? '';
      final createdSeconds = (d['created_utc'] as num?)?.toDouble() ?? 0;
      final nestedReplies = parseTree(d['replies'], depth: depth + 1);
      result.add(
        RedditComment(
          id: id,
          fullname: (d['name'] as String?) ?? 't1_$id',
          author: (d['author'] as String?) ?? '[deleted]',
          body: _unescape((d['body'] as String?) ?? ''),
          score: (d['score'] as num?)?.toInt() ??
              (d['ups'] as num?)?.toInt() ??
              0,
          scoreHidden: (d['score_hidden'] as bool?) ?? false,
          createdUtc: DateTime.fromMillisecondsSinceEpoch(
            (createdSeconds * 1000).round(),
            isUtc: true,
          ),
          depth: depth,
          isSubmitter: (d['is_submitter'] as bool?) ?? false,
          stickied: (d['stickied'] as bool?) ?? false,
          distinguished: d['distinguished'] as String?,
          authorFlairText: d['author_flair_text'] is String &&
                  (d['author_flair_text'] as String).trim().isNotEmpty
              ? _unescape(d['author_flair_text'] as String)
              : null,
          authorFlairBackgroundColor:
              d['author_flair_background_color'] as String?,
          authorFlairTextColor: d['author_flair_text_color'] as String?,
          likes: d['likes'] as bool?,
          saved: (d['saved'] as bool?) ?? false,
          replies: nestedReplies,
          mediaMetadata: RedditMediaMetadataItem.parseMap(d['media_metadata']),
          subreddit: (d['subreddit'] as String?)?.trim(),
          linkId: d['link_id'] as String?,
          permalink: d['permalink'] as String?,
          linkTitle: d['link_title'] is String &&
                  (d['link_title'] as String).trim().isNotEmpty
              ? _unescape(d['link_title'] as String)
              : null,
        ),
      );
    }
    return result;
  }
}

class RedditSubreddit {
  final String name;
  final String title;
  final String description;
  final int subscribers;
  final int activeUsers;
  final bool over18;
  final String? iconUrl;
  final String? bannerUrl;
  final bool userIsSubscriber;

  const RedditSubreddit({
    required this.name,
    required this.title,
    required this.description,
    required this.subscribers,
    this.activeUsers = 0,
    this.over18 = false,
    this.iconUrl,
    this.bannerUrl,
    this.userIsSubscriber = false,
  });

  RedditSubreddit copyWith({bool? userIsSubscriber}) {
    return RedditSubreddit(
      name: name,
      title: title,
      description: description,
      subscribers: subscribers,
      activeUsers: activeUsers,
      over18: over18,
      iconUrl: iconUrl,
      bannerUrl: bannerUrl,
      userIsSubscriber: userIsSubscriber ?? this.userIsSubscriber,
    );
  }

  factory RedditSubreddit.fromJson(Map<String, dynamic> raw) {
    final d = (raw['data'] is Map<String, dynamic>)
        ? raw['data'] as Map<String, dynamic>
        : raw;

    String? cleanUrl(dynamic val) {
      if (val is! String || val.trim().isEmpty) return null;
      return val.replaceAll('&amp;', '&');
    }

    return RedditSubreddit(
      name: (d['display_name'] as String?) ?? '',
      title: (d['title'] as String?) ?? '',
      description: (d['public_description'] as String?) ?? '',
      subscribers: (d['subscribers'] as num?)?.toInt() ?? 0,
      activeUsers: (d['accounts_active'] as num?)?.toInt() ??
          (d['active_user_count'] as num?)?.toInt() ??
          0,
      over18: (d['over18'] as bool?) ?? false,
      iconUrl: cleanUrl(d['community_icon']) ?? cleanUrl(d['icon_img']),
      bannerUrl:
          cleanUrl(d['banner_background_image']) ?? cleanUrl(d['banner_img']),
      userIsSubscriber: (d['user_is_subscriber'] as bool?) ?? false,
    );
  }
}

class RedditMessage {
  final String id;
  final String fullname;
  final String author;
  final String subject;
  final String body;
  final String? subreddit;
  final String? context;
  final DateTime createdUtc;
  final bool isNew;
  final bool wasComment;

  const RedditMessage({
    required this.id,
    required this.fullname,
    required this.author,
    required this.subject,
    required this.body,
    this.subreddit,
    this.context,
    required this.createdUtc,
    required this.isNew,
    required this.wasComment,
  });

  factory RedditMessage.fromJson(Map<String, dynamic> raw) {
    final d = (raw['data'] is Map<String, dynamic>)
        ? raw['data'] as Map<String, dynamic>
        : raw;
    final createdSeconds = (d['created_utc'] as num?)?.toDouble() ?? 0;
    final id = (d['id'] as String?) ?? '';
    return RedditMessage(
      id: id,
      fullname: (d['name'] as String?) ?? 't4_$id',
      author: (d['author'] as String?) ?? 'reddit',
      subject: (d['subject'] as String?) ?? '',
      body: ((d['body'] as String?) ?? '').replaceAll('&amp;', '&'),
      subreddit: d['subreddit'] as String?,
      context: d['context'] as String?,
      createdUtc: DateTime.fromMillisecondsSinceEpoch(
        (createdSeconds * 1000).round(),
        isUtc: true,
      ),
      isNew: (d['new'] as bool?) ?? false,
      wasComment: (d['was_comment'] as bool?) ?? false,
    );
  }
}

class RedditMultireddit {
  final String name;
  final String displayName;
  final String path;
  final List<String> subreddits;
  final bool isLocal;

  const RedditMultireddit({
    required this.name,
    required this.displayName,
    required this.path,
    required this.subreddits,
    this.isLocal = false,
  });

  /// Combined multi-subreddit string (`sub1+sub2+sub3`) usable directly in FeedScreen.
  String get combinedSubreddit => subreddits.join('+');

  Map<String, dynamic> toJson() => {
        'name': name,
        'displayName': displayName,
        'path': path,
        'subreddits': subreddits,
        'isLocal': isLocal,
      };

  factory RedditMultireddit.fromLocalJson(Map<String, dynamic> json) {
    return RedditMultireddit(
      name: (json['name'] as String?) ?? '',
      displayName: (json['displayName'] as String?) ?? (json['name'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      subreddits: ((json['subreddits'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      isLocal: true,
    );
  }

  factory RedditMultireddit.fromRedditJson(Map<String, dynamic> raw) {
    final d = (raw['data'] is Map<String, dynamic>)
        ? raw['data'] as Map<String, dynamic>
        : raw;
    final subs = <String>[];
    final rawSubs = d['subreddits'];
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is Map<String, dynamic> && item['name'] is String) {
          subs.add(item['name'] as String);
        }
      }
    }
    return RedditMultireddit(
      name: (d['name'] as String?) ?? '',
      displayName: (d['display_name'] as String?) ?? (d['name'] as String?) ?? '',
      path: (d['path'] as String?) ?? '',
      subreddits: subs,
      isLocal: false,
    );
  }
}

class FeedListing {
  final List<RedditPost> posts;
  final String? after;

  const FeedListing({required this.posts, this.after});
}
