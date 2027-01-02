import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import '../models/reddit_models.dart';

/// Two-layer duplicate media detector for User Profile Media Grids:
///
/// 1. **Instant Layer 1 (zero network)**:
///    - Canonicalizes media URLs (collapsing `preview.redd.it` / `i.redd.it` IDs,
///      `v.redd.it` IDs, `redgifs` slugs, `imgur` IDs, and Reddit gallery lead IDs).
///    - Detects crosspost re-uploads with identical normalized title + exact
///      preview pixel dimensions (`previewWidth x previewHeight`).
/// 2. **Perceptual Layer 2 (64-bit 9x8 dHash)**:
///    - Decodes already-cached (or fetched) thumbnail bytes to 9x8 RGBA using
///      Flutter's native `ui.instantiateImageCodec`, computes a 64-bit horizontal
///      difference hash (`dHash`), and collapses visually near-identical re-uploads
///      (Hamming distance <= 6) even when re-uploaded under a brand-new `i.redd.it`
///      ID and different title.
class MediaDedupeService {
  MediaDedupeService._();

  static const int defaultMaxHammingDistance = 6;
  static const int _maxCacheEntries = 600;
  static final Map<String, int> _dHashCache = <String, int>{};

  static String? cachedHashUrlKey(RedditPost post) {
    final candidates = post.previewImageCandidates();
    if (candidates.isEmpty) return null;
    // Prefer smaller/faster preview URLs when hashing thumbnails
    for (final c in candidates) {
      if (c.contains('preview.redd.it') || c.contains('external-preview.redd.it')) {
        return c;
      }
    }
    return candidates.first;
  }

  static int? getCachedHash(String url) => _dHashCache[url];

  static void _putCachedHash(String url, int hash) {
    _dHashCache.remove(url);
    _dHashCache[url] = hash;
    while (_dHashCache.length > _maxCacheEntries) {
      _dHashCache.remove(_dHashCache.keys.first);
    }
  }

  /// Extracts a canonical media identity key for Layer 1 deduplication.
  static String? canonicalMediaKey(RedditPost post) {
    if (post.isGallery && post.galleryItems.isNotEmpty) {
      final first = post.galleryItems.first;
      final lead = _extractCanonicalUrlKey(
        first.canonicalUrl ?? first.url,
      );
      if (lead != null) {
        return 'gallery:$lead:${post.galleryItems.length}';
      }
    }
    final primary = _extractCanonicalUrlKey(post.url);
    if (primary != null) return primary;
    if (post.previewImageUrl != null) {
      return _extractCanonicalUrlKey(post.previewImageUrl!);
    }
    return null;
  }

  static String? _extractCanonicalUrlKey(String rawUrl) {
    final trimmed = RedditPost.unescapeHtml(rawUrl.trim());
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;

    final host = uri.host.toLowerCase();
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    // i.redd.it/<id>.<ext> and preview.redd.it/<id>.<ext>?...
    if (host == 'i.redd.it' || host == 'preview.redd.it') {
      if (segs.isNotEmpty) {
        final last = segs.last.toLowerCase();
        // Skip Reddit-generated dash prefixes like "award_images"
        final dot = last.lastIndexOf('.');
        final stem = dot > 0 ? last.substring(0, dot) : last;
        if (stem.length >= 6) return 'ireddit:$stem';
      }
    }

    // v.redd.it/<id>
    if (host == 'v.redd.it' && segs.isNotEmpty) {
      return 'vreddit:${segs.first.toLowerCase()}';
    }

    // RedGIFs watch / ifr / i.redgifs.com/i/<id>.ext
    if (host.endsWith('redgifs.com') && segs.isNotEmpty) {
      final last = segs.last.toLowerCase();
      final dot = last.lastIndexOf('.');
      final stem = dot > 0 ? last.substring(0, dot) : last;
      if (stem.isNotEmpty && stem != 'watch' && stem != 'ifr') {
        return 'redgifs:$stem';
      }
    }

    // Imgur direct image or single post
    if (host == 'i.imgur.com' || host == 'imgur.com' || host == 'm.imgur.com') {
      if (segs.isNotEmpty && segs.first != 'a' && segs.first != 'gallery') {
        final last = segs.last;
        final dot = last.lastIndexOf('.');
        final stem = dot > 0 ? last.substring(0, dot) : last;
        if (stem.length >= 5) return 'imgur:$stem';
      }
    }

    // Fallback: host + path without volatile query params
    if (segs.isNotEmpty) {
      return 'url:$host/${segs.join('/')}';
    }
    return null;
  }

  /// Crosspost re-upload signature: normalized title + exact pixel dimensions.
  static String? crosspostSignature(RedditPost post) {
    if (post.previewWidth <= 0 || post.previewHeight <= 0) return null;
    final normTitle = post.title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (normTitle.length < 8) return null;
    final kind = post.isVideo || post.isRedgifs ? 'v' : 'i';
    return 'xp:$kind:$normTitle|${post.previewWidth}x${post.previewHeight}';
  }

  /// Pure 64-bit horizontal difference hash (dHash) over a 9x8 grayscale grid
  /// (72 luminance values in row-major order, 0..255).
  static int computeDHashFromLuminance(List<int> luma9x8) {
    if (luma9x8.length < 72) {
      throw ArgumentError.value(
        luma9x8.length,
        'luma9x8',
        'Expected at least 72 (9x8) luminance samples',
      );
    }
    var hash = 0;
    var bit = 0;
    for (var y = 0; y < 8; y++) {
      final rowOffset = y * 9;
      for (var x = 0; x < 8; x++) {
        if (luma9x8[rowOffset + x] > luma9x8[rowOffset + x + 1]) {
          hash |= (1 << bit);
        }
        bit++;
      }
    }
    return hash;
  }

  /// Computes bit-level Hamming distance between two 64-bit hashes.
  static int hammingDistance(int a, int b) {
    var diff = a ^ b;
    var count = 0;
    while (diff != 0) {
      count += diff & 1;
      diff = diff >>> 1;
    }
    return count;
  }

  /// Decodes raw image bytes to 9x8 RGBA via Flutter's native codec and
  /// computes its 64-bit perceptual dHash.
  static Future<int?> computeDHashFromBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return null;
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 9,
        targetHeight: 8,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      if (image.width < 9 || image.height < 8) return null;
      final bd = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) return null;
      final rgba = bd.buffer.asUint8List();
      final luma = List<int>.filled(72, 0);
      final stride = image.width;
      for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 9; x++) {
          final idx = (y * stride + x) * 4;
          if (idx + 2 >= rgba.length) continue;
          final r = rgba[idx];
          final g = rgba[idx + 1];
          final b = rgba[idx + 2];
          luma[y * 9 + x] = (77 * r + 150 * g + 29 * b) >> 8;
        }
      }
      return computeDHashFromLuminance(luma);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// Computes (or retrieves cached) 64-bit dHash for a thumbnail URL.
  /// Checks `DefaultCacheManager` disk cache first so already-displayed grid
  /// thumbnails incur zero network traffic.
  static Future<int?> computeDHashForUrl(
    String url, {
    required http.Client client,
  }) async {
    final cached = _dHashCache[url];
    if (cached != null) return cached;

    Uint8List? bytes;
    try {
      final fileInfo = await DefaultCacheManager().getFileFromCache(url);
      if (fileInfo != null && await fileInfo.file.exists()) {
        final len = await fileInfo.file.length();
        if (len > 0 && len <= 4 * 1024 * 1024) {
          bytes = await fileInfo.file.readAsBytes();
        }
      }
    } catch (_) {
      // Ignore cache lookup failure (e.g. inside unit tests without path_provider)
    }

    if (bytes == null) {
      try {
        final uri = Uri.tryParse(url);
        if (uri == null) return null;
        final res = await client
            .get(uri)
            .timeout(const Duration(seconds: 6));
        if (res.statusCode >= 200 &&
            res.statusCode < 300 &&
            res.bodyBytes.isNotEmpty &&
            res.bodyBytes.length <= 3 * 1024 * 1024) {
          bytes = res.bodyBytes;
        }
      } catch (_) {
        return null;
      }
    }

    if (bytes == null) return null;
    final hash = await computeDHashFromBytes(bytes);
    if (hash != null) {
      _putCachedHash(url, hash);
    }
    return hash;
  }

  /// Filters [posts] keeping the first occurrence of each unique media item.
  ///
  /// Uses Layer 1 (canonical URL key + crosspost dimension signature) immediately,
  /// plus Layer 2 perceptual dHash matching for any post IDs present in
  /// [visualHashes].
  static ({List<RedditPost> unique, int duplicateCount}) filterUniqueMedia(
    List<RedditPost> posts, {
    Map<String, int> visualHashes = const {},
    int maxHammingDistance = defaultMaxHammingDistance,
  }) {
    final seenCanonical = <String>{};
    final seenCrosspost = <String>{};
    final keptHashes = <int>[];
    final unique = <RedditPost>[];
    var dupes = 0;

    for (final post in posts) {
      final canon = canonicalMediaKey(post);
      final xp = crosspostSignature(post);
      final vHash = visualHashes[post.id];

      var isDup = false;
      if (canon != null && seenCanonical.contains(canon)) {
        isDup = true;
      } else if (xp != null && seenCrosspost.contains(xp)) {
        isDup = true;
      } else if (vHash != null) {
        for (final existing in keptHashes) {
          if (hammingDistance(vHash, existing) <= maxHammingDistance) {
            isDup = true;
            break;
          }
        }
      }

      if (isDup) {
        dupes++;
        continue;
      }

      if (canon != null) seenCanonical.add(canon);
      if (xp != null) seenCrosspost.add(xp);
      if (vHash != null) keptHashes.add(vHash);
      unique.add(post);
    }

    return (unique: unique, duplicateCount: dupes);
  }
}
