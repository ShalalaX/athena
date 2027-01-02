import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/app_state.dart';

/// Resilient cached image widget that automatically cascades through a list of
/// candidate URLs (e.g. `preview.redd.it` -> unsigned `i.redd.it/<id>.<ext>` ->
/// `.jpeg` variant) and finally falls back to the **Wayback Machine** CDX API
/// for archived or deleted Reddit / Imgur media.
///
/// Memory-safe by default:
/// - For static images, enforces BOTH `memCacheWidth` and `memCacheHeight`
///   (defaulting height cap to `<= 2048`) so 40MP photos or 12,000px tall
///   comics never blow up GPU texture RAM.
/// - For animated GIFs/WebPs (`isAnimated: true`), leaves `memCacheWidth` and
///   `memCacheHeight` null so Flutter's `ResizeImage` never freezes frame 0.
class AthenaResilientImage extends StatefulWidget {
  final AppState appState;
  final List<String> candidateUrls;
  final bool enableWaybackFallback;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final bool isAnimated;
  final Map<String, String>? httpHeaders;
  final BoxFit fit;
  final Widget? placeholder;
  final Widget? errorWidget;

  const AthenaResilientImage({
    super.key,
    required this.appState,
    required this.candidateUrls,
    this.enableWaybackFallback = false,
    this.memCacheWidth,
    this.memCacheHeight,
    this.isAnimated = false,
    this.httpHeaders,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.errorWidget,
  });

  @override
  State<AthenaResilientImage> createState() => _AthenaResilientImageState();
}

class _AthenaResilientImageState extends State<AthenaResilientImage> {
  int _candidateIndex = 0;
  int _scheduledFallbackFromIndex = -1;
  String? _waybackUrl;
  bool _checkingWayback = false;
  bool _waybackExhausted = false;
  bool _waybackFailed = false;

  @override
  void didUpdateWidget(covariant AthenaResilientImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.candidateUrls, widget.candidateUrls)) {
      _candidateIndex = 0;
      _scheduledFallbackFromIndex = -1;
      _waybackUrl = null;
      _checkingWayback = false;
      _waybackExhausted = false;
      _waybackFailed = false;
    }
  }

  static bool _looksAnimatedUrl(String url) {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.gif') ||
        path.endsWith('.webp') ||
        url.toLowerCase().contains('giphy.com/media/') ||
        url.toLowerCase().contains('tenor.com/');
  }

  void _advanceFallback() {
    if (!mounted) return;
    if (_candidateIndex + 1 < widget.candidateUrls.length) {
      if (_scheduledFallbackFromIndex == _candidateIndex) return;
      final fromIndex = _candidateIndex;
      _scheduledFallbackFromIndex = fromIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_candidateIndex == fromIndex &&
            _candidateIndex + 1 < widget.candidateUrls.length) {
          setState(() => _candidateIndex++);
        }
      });
      return;
    }
    final canUseWayback = widget.enableWaybackFallback ||
        (widget.appState.morphe.autoUndeleteImgurImages &&
            widget.candidateUrls
                .any((u) => u.toLowerCase().contains('imgur.com')));
    if (canUseWayback && !_checkingWayback && !_waybackExhausted) {
      _lookupWayback();
    }
  }

  Future<void> _lookupWayback() async {
    _checkingWayback = true;
    final target = widget.candidateUrls.firstWhere(
      (u) =>
          u.toLowerCase().contains('i.redd.it') ||
          u.toLowerCase().contains('imgur.com'),
      orElse: () => widget.candidateUrls.first,
    );
    final archived =
        await widget.appState.wayback.resolveArchivedMediaUrl(target);
    if (!mounted) return;
    setState(() {
      _checkingWayback = false;
      _waybackExhausted = true;
      _waybackUrl = archived;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final defaultPlaceholder =
        widget.placeholder ?? Container(color: palette.elevated);

    Widget buildUnavailableFallback() {
      if (widget.errorWidget != null) return widget.errorWidget!;
      return Container(
        color: palette.elevated,
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.image_not_supported_outlined,
                color: palette.mutedText,
                size: 28,
              ),
              if (widget.enableWaybackFallback) ...[
                const SizedBox(height: 6),
                Text(
                  'Image deleted from Reddit CDN',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.mutedText,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (widget.candidateUrls.isEmpty) {
      return buildUnavailableFallback();
    }

    int? effectiveMemW(String url) {
      if (widget.isAnimated || _looksAnimatedUrl(url)) return null;
      return widget.memCacheWidth;
    }

    int? effectiveMemH(String url) {
      if (widget.isAnimated || _looksAnimatedUrl(url)) return null;
      if (widget.memCacheHeight != null) return widget.memCacheHeight;
      if (widget.memCacheWidth != null) {
        return (widget.memCacheWidth! * 2).clamp(256, 2048);
      }
      return null;
    }

    if (_waybackUrl != null && !_waybackFailed) {
      final url = _waybackUrl!;
      return CachedNetworkImage(
        imageUrl: url,
        httpHeaders: widget.httpHeaders,
        memCacheWidth: effectiveMemW(url),
        memCacheHeight: effectiveMemH(url),
        fit: widget.fit,
        fadeInDuration: const Duration(milliseconds: 80),
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => defaultPlaceholder,
        errorWidget: (_, _, _) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_waybackFailed) {
              setState(() => _waybackFailed = true);
            }
          });
          return buildUnavailableFallback();
        },
      );
    }

    if (_waybackFailed || (_waybackExhausted && _waybackUrl == null)) {
      return buildUnavailableFallback();
    }

    final safeIndex = _candidateIndex.clamp(0, widget.candidateUrls.length - 1);
    final activeUrl = widget.candidateUrls[safeIndex];
    return CachedNetworkImage(
      key: ValueKey('resilient_${safeIndex}_$activeUrl'),
      imageUrl: activeUrl,
      httpHeaders: widget.httpHeaders,
      memCacheWidth: effectiveMemW(activeUrl),
      memCacheHeight: effectiveMemH(activeUrl),
      fit: widget.fit,
      fadeInDuration: const Duration(milliseconds: 80),
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => defaultPlaceholder,
      errorWidget: (_, _, _) {
        _advanceFallback();
        if (safeIndex + 1 < widget.candidateUrls.length || _checkingWayback) {
          return defaultPlaceholder;
        }
        return buildUnavailableFallback();
      },
    );
  }
}
