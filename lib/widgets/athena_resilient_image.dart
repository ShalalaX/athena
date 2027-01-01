import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/app_state.dart';

/// Resilient cached image widget that automatically cascades through a list of
/// candidate URLs (e.g. `preview.redd.it` -> unsigned `i.redd.it/<id>.<ext>` ->
/// `.jpeg` variant) and finally falls back to the **Wayback Machine** CDX API
/// for archived or deleted Reddit / Imgur media.
class AthenaResilientImage extends StatefulWidget {
  final AppState appState;
  final List<String> candidateUrls;
  final bool enableWaybackFallback;
  final int? memCacheWidth;
  final BoxFit fit;
  final Widget? placeholder;
  final Widget? errorWidget;

  const AthenaResilientImage({
    super.key,
    required this.appState,
    required this.candidateUrls,
    this.enableWaybackFallback = false,
    this.memCacheWidth,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.errorWidget,
  });

  @override
  State<AthenaResilientImage> createState() => _AthenaResilientImageState();
}

class _AthenaResilientImageState extends State<AthenaResilientImage> {
  int _candidateIndex = 0;
  String? _waybackUrl;
  bool _checkingWayback = false;
  bool _waybackExhausted = false;
  bool _waybackFailed = false;

  @override
  void didUpdateWidget(covariant AthenaResilientImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.candidateUrls.join('|') != widget.candidateUrls.join('|')) {
      _candidateIndex = 0;
      _waybackUrl = null;
      _checkingWayback = false;
      _waybackExhausted = false;
      _waybackFailed = false;
    }
  }

  void _advanceFallback() {
    if (!mounted) return;
    if (_candidateIndex + 1 < widget.candidateUrls.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _candidateIndex++);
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
    // Prefer an unsigned i.redd.it or imgur.com URL for Wayback CDX matching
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

    if (_waybackUrl != null && !_waybackFailed) {
      return CachedNetworkImage(
        imageUrl: _waybackUrl!,
        memCacheWidth: widget.memCacheWidth,
        fit: widget.fit,
        fadeInDuration: const Duration(milliseconds: 110),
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

    final activeUrl = widget.candidateUrls[_candidateIndex];
    return CachedNetworkImage(
      key: ValueKey('resilient_${_candidateIndex}_$activeUrl'),
      imageUrl: activeUrl,
      memCacheWidth: widget.memCacheWidth,
      fit: widget.fit,
      fadeInDuration: const Duration(milliseconds: 100),
      placeholder: (_, _) => defaultPlaceholder,
      errorWidget: (_, _, _) {
        _advanceFallback();
        if (_candidateIndex + 1 < widget.candidateUrls.length ||
            _checkingWayback) {
          return defaultPlaceholder;
        }
        return buildUnavailableFallback();
      },
    );
  }
}
