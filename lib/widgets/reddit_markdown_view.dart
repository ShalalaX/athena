import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/morphe_settings.dart';
import '../models/reddit_models.dart';
import '../screens/media_viewer_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../utils/link_router.dart';
import 'archive_link_sheet.dart';
import 'athena_resilient_image.dart';

/// Custom Reddit Markdown renderer incorporating:
/// - Full Reddit comment/selftext media support: `media_metadata` (`Image`,
///   `AnimatedImage` `s.gif`/`s.mp4`, `RedditVideo`, `emote|...`), `![img](id)`,
///   `![gif](id)`, `![gif](giphy|id)`, `![alt](https://...)`, Tenor, Giphy,
///   Imgur (incl. `.gifv`), `i.redd.it`, `preview.redd.it`, `i.ibb.co`, and
///   orphan media-only comments (never collapses to blank!).
/// - Zero `TapGestureRecognizer` leaks (StatefulWidget tracks & disposes all).
/// - All `RegExp` patterns hoisted to `static final`.
/// - Explicit non-zero dimensions & cached `AthenaResilientImage` rendering.
class RedditMarkdownView extends StatefulWidget {
  final String text;
  final AppState appState;
  final Map<String, RedditMediaMetadataItem> mediaMetadata;
  final bool allowInlineMediaPreviews;
  final void Function(String url)? onOpenUrl;

  const RedditMarkdownView({
    super.key,
    required this.text,
    required this.appState,
    this.mediaMetadata = const {},
    this.allowInlineMediaPreviews = true,
    this.onOpenUrl,
  });

  @override
  State<RedditMarkdownView> createState() => _RedditMarkdownViewState();
}

class _RedditMarkdownViewState extends State<RedditMarkdownView> {
  static final RegExp _urlRegex = RegExp(
    r'https?://[^\s\])<>"]+',
    caseSensitive: false,
  );
  static final RegExp _trailingPunctRegex = RegExp(r'[.,;:!?]+$');
  static final RegExp _mdImageRegex = RegExp(
    r'!\[([^\]]*)\]\((https?://[^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _mdLinkRegex = RegExp(
    r'\[([^\]]+)\]\((https?://[^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _redditMediaTagRegex = RegExp(
    r'!\[(gif|img|emote)\]\(([^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _quotePrefixRegex = RegExp(r'^>\s?');
  static final RegExp _headingPrefixRegex = RegExp(r'^#{1,6}\s*');
  static final RegExp _tokenRegex = RegExp(
    r'(!?\[[^\]]*\]\(https?://[^)\s]+\))|(https?://[^\s\])<>"]+)|(`[^`]+`)|(\*\*[^*]+\*\*)|(\*[^*\n]+\*)',
  );

  final Map<String, TapGestureRecognizer> _recognizers = {};
  List<_MdBlock> _blocks = const [];
  List<_InlineMediaEntry> _mediaEntries = const [];

  @override
  void initState() {
    super.initState();
    _reparse();
  }

  @override
  void didUpdateWidget(covariant RedditMarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.allowInlineMediaPreviews != widget.allowInlineMediaPreviews ||
        !mapEquals(oldWidget.mediaMetadata, widget.mediaMetadata)) {
      _reparse();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers.values) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _recognizerForUrl(String url) {
    return _recognizers.putIfAbsent(
      url,
      () => TapGestureRecognizer()
        ..onTap = () {
          if (mounted) _handleUrlTap(context, url);
        },
    );
  }

  static bool _isInlineImageUrl(String url) {
    final uri = Uri.tryParse(url);
    final host = (uri?.host ?? '').toLowerCase();
    final path = (uri?.path ?? url).toLowerCase();
    return path.endsWith('.jpg') ||
        path.endsWith('.jpeg') ||
        path.endsWith('.png') ||
        path.endsWith('.webp') ||
        path.endsWith('.gif') ||
        path.endsWith('.gifv') ||
        host == 'i.redd.it' ||
        host == 'preview.redd.it' ||
        host == 'external-preview.redd.it' ||
        host == 'i.imgur.com' ||
        host == 'i.ibb.co' ||
        host == 'tenor.com' ||
        host.endsWith('.tenor.com');
  }

  static bool _isGiphyUrl(String url) {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    return host == 'giphy.com' || host.endsWith('.giphy.com');
  }

  static bool _isAnimatedPath(String url) {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.gif') ||
        path.endsWith('.gifv') ||
        path.endsWith('.webp');
  }

  void _reparse() {
    _disposeRecognizers();
    final morphe = widget.appState.morphe;
    // Strip zero-width spaces Reddit sometimes uses for media-only comments
    var processed = widget.text.replaceAll('\u200b', '').trim();

    if (processed.isNotEmpty && morphe.fixCodeBlockRendering) {
      processed = CodeBlockNormalizer.normalizeMarkdown(processed);
    }

    final extraction = _extractInlineMedia(processed);
    _mediaEntries = extraction.entries;

    // Strip embedded media tags / standalone URLs when Show Source Text is OFF,
    // ONLY for tags that actually produced a rendered media entry.
    if (_mediaEntries.isNotEmpty && !morphe.inlinePreviewShowSourceText) {
      for (final token in extraction.consumedTokens) {
        processed = processed.replaceAll(token, '');
      }
      for (final entry in _mediaEntries) {
        if (processed.trim() == entry.sourceUrl) {
          processed = '';
        }
      }
    }

    _blocks = _parseBlocks(processed);
  }

  ({List<_InlineMediaEntry> entries, List<String> consumedTokens})
      _extractInlineMedia(String source) {
    if (!widget.allowInlineMediaPreviews ||
        !widget.appState.morphe.inlineMediaPreviewsEnabled) {
      return (entries: const [], consumedTokens: const []);
    }
    final seen = <String>{};
    final out = <_InlineMediaEntry>[];
    final consumedTokens = <String>[];
    final usedMetadataIds = <String>{};

    void addEntry(_InlineMediaEntry entry, {String? consumedToken}) {
      final key = entry.candidateUrls.isNotEmpty
          ? entry.candidateUrls.first
          : (entry.mp4Url ?? entry.sourceUrl);
      if (key.isEmpty || !seen.add(key)) return;
      out.add(entry);
      if (consumedToken != null) consumedTokens.add(consumedToken);
    }

    _InlineMediaEntry? entryFromMetadata(
      RedditMediaMetadataItem meta, {
      String? fallbackGiphyId,
    }) {
      final candidates = <String>[...meta.candidateImageUrls()];
      String? mp4 = meta.mp4Url;
      var kind = meta.isAnimated
          ? _InlineKind.redditGif
          : _InlineKind.staticImage;

      if (fallbackGiphyId != null && fallbackGiphyId.isNotEmpty) {
        kind = _InlineKind.giphy;
        for (final u in GiphyResolverService.candidateGifUrls(fallbackGiphyId)) {
          if (!candidates.contains(u)) candidates.add(u);
        }
        mp4 ??= 'https://i.giphy.com/media/$fallbackGiphyId/giphy.mp4';
      }

      if (candidates.isEmpty && mp4 == null) return null;
      return _InlineMediaEntry(
        sourceUrl: meta.extUrl ??
            (fallbackGiphyId != null
                ? 'https://giphy.com/gifs/$fallbackGiphyId'
                : (candidates.isNotEmpty ? candidates.first : mp4!)),
        candidateUrls: candidates,
        mp4Url: mp4,
        kind: kind,
        width: meta.width,
        height: meta.height,
        isAnimated: meta.isAnimated || kind == _InlineKind.giphy,
        isEmoji: meta.isEmoji,
      );
    }

    // 1. Native Reddit comment tags: ![gif](giphy|<id>), ![img](<id>), ![gif](<id>), ![emote](<id>)
    for (final m in _redditMediaTagRegex.allMatches(source)) {
      final fullTag = m.group(0)!;
      final tagType = m.group(1)!.toLowerCase();
      final payload = m.group(2)!.trim();
      final parts = payload.split('|');

      // Lookup in media_metadata by full payload first, then prefix key
      RedditMediaMetadataItem? meta = widget.mediaMetadata[payload];
      if (meta == null && parts.length >= 2) {
        meta = widget.mediaMetadata['${parts[0]}|${parts[1]}'];
      }
      if (meta != null) {
        usedMetadataIds.add(meta.id);
        final giphyId = parts.length >= 2 && parts[0].toLowerCase() == 'giphy'
            ? parts[1]
            : null;
        final built = entryFromMetadata(meta, fallbackGiphyId: giphyId);
        if (built != null) {
          addEntry(built, consumedToken: fullTag);
          continue;
        }
      }

      // Direct Giphy tag without media_metadata: ![gif](giphy|<id>[|downsized])
      if (parts.length >= 2 && parts[0].toLowerCase() == 'giphy') {
        final giphyId = parts[1].trim();
        if (giphyId.isNotEmpty) {
          final candidates = GiphyResolverService.candidateGifUrls(giphyId);
          addEntry(
            _InlineMediaEntry(
              sourceUrl: 'https://giphy.com/gifs/$giphyId',
              candidateUrls: candidates,
              mp4Url: 'https://i.giphy.com/media/$giphyId/giphy.mp4',
              kind: _InlineKind.giphy,
              isAnimated: true,
            ),
            consumedToken: fullTag,
          );
        }
        continue;
      }

      // Native Reddit media ID without media_metadata (e.g. restored archive comment)
      if (!payload.contains('|') && payload.length >= 6) {
        final isGif = tagType == 'gif';
        final candidates = isGif
            ? <String>[
                'https://i.redd.it/$payload.gif',
                'https://i.redd.it/$payload.webp',
                'https://i.redd.it/$payload.png',
              ]
            : <String>[
                'https://i.redd.it/$payload.jpeg',
                'https://i.redd.it/$payload.jpg',
                'https://i.redd.it/$payload.png',
                'https://i.redd.it/$payload.webp',
                'https://i.redd.it/$payload.gif',
              ];
        addEntry(
          _InlineMediaEntry(
            sourceUrl: candidates.first,
            candidateUrls: candidates,
            kind: isGif ? _InlineKind.redditGif : _InlineKind.staticImage,
            isAnimated: isGif,
          ),
          consumedToken: fullTag,
        );
      }
    }

    // 2. Markdown images `![alt](https://...)`
    for (final m in _mdImageRegex.allMatches(source)) {
      final fullTag = m.group(0)!;
      final url = m.group(2)!.replaceAll(_trailingPunctRegex, '');
      if (_isGiphyUrl(url)) {
        final candidates = GiphyResolverService.candidateGifUrls(url);
        if (candidates.isNotEmpty) {
          addEntry(
            _InlineMediaEntry(
              sourceUrl: url,
              candidateUrls: candidates,
              mp4Url: GiphyResolverService.directMp4Url(url),
              kind: _InlineKind.giphy,
              isAnimated: true,
            ),
            consumedToken: fullTag,
          );
        }
      } else if (_isInlineImageUrl(url)) {
        final normalized = _normalizeDirectImageUrl(url);
        final isAnim = _isAnimatedPath(url);
        addEntry(
          _InlineMediaEntry(
            sourceUrl: url,
            candidateUrls: RedditPost.buildMediaFallbackChain(
              primaryUrl: normalized.imageUrl,
            ),
            mp4Url: normalized.mp4Url,
            kind: isAnim ? _InlineKind.redditGif : _InlineKind.staticImage,
            isAnimated: isAnim,
          ),
          consumedToken: fullTag,
        );
      }
    }

    // 3. Direct URLs inside comment text (including query-param image URLs)
    for (final m in _urlRegex.allMatches(source)) {
      final raw = m.group(0)!.replaceAll(_trailingPunctRegex, '');
      if (_isGiphyUrl(raw)) {
        final candidates = GiphyResolverService.candidateGifUrls(raw);
        if (candidates.isNotEmpty) {
          addEntry(
            _InlineMediaEntry(
              sourceUrl: raw,
              candidateUrls: candidates,
              mp4Url: GiphyResolverService.directMp4Url(raw),
              kind: _InlineKind.giphy,
              isAnimated: true,
            ),
          );
        }
      } else if (_isInlineImageUrl(raw)) {
        final normalized = _normalizeDirectImageUrl(raw);
        final isAnim = _isAnimatedPath(raw);
        final isDirectRedditGif =
            raw.toLowerCase().contains('i.redd.it') && isAnim;
        addEntry(
          _InlineMediaEntry(
            sourceUrl: raw,
            candidateUrls: RedditPost.buildMediaFallbackChain(
              primaryUrl: normalized.imageUrl,
            ),
            mp4Url: normalized.mp4Url,
            kind: isDirectRedditGif
                ? _InlineKind.redditGif
                : (isAnim ? _InlineKind.redditGif : _InlineKind.staticImage),
            isAnimated: isAnim,
          ),
        );
      }
    }

    // 4. Orphan `media_metadata` entries (e.g. blank-body media-only comments!)
    for (final entry in widget.mediaMetadata.entries) {
      if (usedMetadataIds.contains(entry.key)) continue;
      final parts = entry.key.split('|');
      final giphyId = parts.length >= 2 && parts[0].toLowerCase() == 'giphy'
          ? parts[1]
          : null;
      final built = entryFromMetadata(entry.value, fallbackGiphyId: giphyId);
      if (built != null) {
        addEntry(built);
      }
    }

    return (entries: out, consumedTokens: consumedTokens);
  }

  /// Converts Imgur `.gifv` HTML pages into direct `.gif` + `.mp4` streams.
  static ({String imageUrl, String? mp4Url}) _normalizeDirectImageUrl(
    String raw,
  ) {
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.path.toLowerCase().endsWith('.gifv')) {
      final base = raw.substring(0, raw.length - 5);
      return (imageUrl: '$base.gif', mp4Url: '$base.mp4');
    }
    return (imageUrl: raw, mp4Url: null);
  }

  @override
  Widget build(BuildContext context) {
    if (_blocks.isEmpty && _mediaEntries.isEmpty) {
      return const SizedBox.shrink();
    }

    final palette = widget.appState.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _blocks.length; i++) ...[
          _buildBlock(context, _blocks[i]),
          if (i + 1 < _blocks.length) const SizedBox(height: 6),
        ],
        if (_mediaEntries.isNotEmpty)
          ..._mediaEntries
              .map((entry) => _buildInlineMedia(context, entry, palette)),
      ],
    );
  }

  List<_MdBlock> _parseBlocks(String input) {
    if (input.trim().isEmpty) return const [];
    final lines = input.split('\n');
    final blocks = <_MdBlock>[];
    var i = 0;

    while (i < lines.length) {
      final line = lines[i];

      if (line.trimLeft().startsWith('```')) {
        final codeLines = <String>[];
        i++;
        while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(_MdBlock(_BlockType.code, codeLines.join('\n')));
        continue;
      }

      if (line.startsWith('    ') && line.trim().isNotEmpty) {
        final codeLines = <String>[];
        while (i < lines.length &&
            (lines[i].startsWith('    ') || lines[i].trim().isEmpty)) {
          codeLines.add(
            lines[i].startsWith('    ') ? lines[i].substring(4) : '',
          );
          i++;
        }
        blocks.add(_MdBlock(_BlockType.code, codeLines.join('\n').trimRight()));
        continue;
      }

      if (line.trimLeft().startsWith('>')) {
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
          quoteLines.add(
            lines[i].trimLeft().replaceFirst(_quotePrefixRegex, ''),
          );
          i++;
        }
        blocks.add(_MdBlock(_BlockType.quote, quoteLines.join('\n')));
        continue;
      }

      if (line.trimLeft().startsWith('#')) {
        final cleaned =
            line.trimLeft().replaceFirst(_headingPrefixRegex, '');
        blocks.add(_MdBlock(_BlockType.heading, cleaned));
        i++;
        continue;
      }

      if (line.trim().isEmpty) {
        i++;
        continue;
      }

      final para = <String>[];
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          !lines[i].trimLeft().startsWith('```') &&
          !lines[i].trimLeft().startsWith('>') &&
          !lines[i].trimLeft().startsWith('#')) {
        para.add(lines[i]);
        i++;
      }
      blocks.add(_MdBlock(_BlockType.paragraph, para.join('\n')));
    }
    return blocks;
  }

  Widget _buildBlock(BuildContext context, _MdBlock block) {
    final palette = widget.appState.palette;
    switch (block.type) {
      case _BlockType.code:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.elevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.separator),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(
              block.content,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                color: palette.text,
                height: 1.4,
              ),
            ),
          ),
        );
      case _BlockType.quote:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: palette.accent, width: 3),
            ),
            color: palette.elevated.withValues(alpha: 0.45),
          ),
          child: _buildRichParagraph(context, block.content, isMuted: true),
        );
      case _BlockType.heading:
        return Text(
          block.content,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: palette.text,
          ),
        );
      case _BlockType.paragraph:
        return _buildRichParagraph(context, block.content);
    }
  }

  Widget _buildRichParagraph(
    BuildContext context,
    String paragraph, {
    bool isMuted = false,
  }) {
    final palette = widget.appState.palette;
    final baseStyle = TextStyle(
      fontSize: 14.5,
      height: 1.42,
      color: isMuted ? palette.mutedText : palette.text,
    );

    final spans = <InlineSpan>[];
    var last = 0;

    for (final m in _tokenRegex.allMatches(paragraph)) {
      if (m.start > last) {
        spans.add(TextSpan(text: paragraph.substring(last, m.start)));
      }
      final raw = m.group(0)!;
      if (m.group(1) != null) {
        // Handle both `![alt](url)` and `[label](url)` cleanly without stray `!`
        final stripped = raw.startsWith('!') ? raw.substring(1) : raw;
        final linkMatch = _mdLinkRegex.firstMatch(stripped);
        if (linkMatch != null) {
          final label = linkMatch.group(1)!.trim();
          final url = linkMatch
              .group(2)!
              .replaceAll('%28', '(')
              .replaceAll('%29', ')');
          spans.add(_linkSpan(context, label.isEmpty ? url : label, url));
        } else if (raw.startsWith('![](') && raw.endsWith(')')) {
          final url = raw.substring(4, raw.length - 1);
          spans.add(_linkSpan(context, url, url));
        } else {
          spans.add(TextSpan(text: raw));
        }
      } else if (m.group(2) != null) {
        final url = raw.replaceAll(_trailingPunctRegex, '');
        spans.add(_linkSpan(context, url, url));
      } else if (m.group(3) != null) {
        spans.add(
          TextSpan(
            text: raw.substring(1, raw.length - 1),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              backgroundColor: palette.elevated,
              color: palette.accent,
            ),
          ),
        );
      } else if (m.group(4) != null) {
        spans.add(
          TextSpan(
            text: raw.substring(2, raw.length - 2),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (m.group(5) != null) {
        spans.add(
          TextSpan(
            text: raw.substring(1, raw.length - 1),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      }
      last = m.end;
    }
    if (last < paragraph.length) {
      spans.add(TextSpan(text: paragraph.substring(last)));
    }

    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }

  TextSpan _linkSpan(BuildContext context, String label, String url) {
    final palette = widget.appState.palette;
    return TextSpan(
      text: label,
      style: TextStyle(
        color: palette.accent,
        decoration: TextDecoration.underline,
        decorationColor: palette.accent.withValues(alpha: 0.5),
      ),
      recognizer: _recognizerForUrl(url),
    );
  }

  void _handleUrlTap(BuildContext context, String url) {
    if (widget.onOpenUrl != null) {
      widget.onOpenUrl!(url);
      return;
    }
    openAthenaLink(
      context: context,
      appState: widget.appState,
      url: url,
    );
  }

  Size _resolveDisplaySize(_InlineMediaEntry entry, double maxH) {
    if (entry.isEmoji) {
      return const Size(52, 52);
    }
    const maxW = 300.0;
    if (entry.width > 0 && entry.height > 0) {
      final ratio = entry.width / entry.height;
      var w = maxW;
      var h = w / ratio;
      if (h > maxH) {
        h = maxH;
        w = h * ratio;
      }
      return Size(w.clamp(80.0, maxW), h.clamp(64.0, maxH));
    }
    // Non-zero fallback dimensions so comment media NEVER collapses to 0x0!
    return Size(220, (maxH * 0.72).clamp(110.0, 180.0));
  }

  Widget _buildInlineMedia(
    BuildContext context,
    _InlineMediaEntry entry,
    dynamic palette,
  ) {
    final morphe = widget.appState.morphe;
    final align = switch (morphe.inlinePreviewAlignment) {
      InlinePreviewAlignment.left => Alignment.centerLeft,
      InlinePreviewAlignment.center => Alignment.center,
      InlinePreviewAlignment.right => Alignment.centerRight,
    };
    final displaySize = _resolveDisplaySize(
      entry,
      morphe.inlinePreviewSize.maxHeight,
    );

    final hasImageCandidates = entry.candidateUrls.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Align(
        alignment: align,
        child: GestureDetector(
          onTap: () => _handleInlinePreviewTap(context, entry),
          onLongPress: () => showArchiveLinkContextMenu(
            context: context,
            appState: widget.appState,
            url: entry.sourceUrl,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(entry.isEmoji ? 8 : 12),
            child: SizedBox(
              width: displaySize.width,
              height: displaySize.height,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasImageCandidates)
                    AthenaResilientImage(
                      appState: widget.appState,
                      candidateUrls: entry.candidateUrls,
                      isAnimated: entry.isAnimated,
                      memCacheWidth: entry.isAnimated ? null : 720,
                      memCacheHeight: entry.isAnimated ? null : 720,
                      httpHeaders: {
                        'User-Agent': widget.appState.spoofConfig.userAgent,
                      },
                      fit: BoxFit.cover,
                      placeholder: Container(
                        color: palette.elevated,
                        child: Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: palette.mutedText,
                            ),
                          ),
                        ),
                      ),
                      errorWidget: _buildMediaFallbackChip(entry, palette),
                    )
                  else
                    _buildMediaFallbackChip(entry, palette),
                  if (entry.isAnimated && !entry.isEmoji)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text(
                          'GIF',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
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

  Widget _buildMediaFallbackChip(_InlineMediaEntry entry, dynamic palette) {
    return Container(
      padding: const EdgeInsets.all(10),
      color: palette.elevated,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              entry.isAnimated
                  ? Icons.gif_box_outlined
                  : Icons.image_outlined,
              size: 20,
              color: palette.accent,
            ),
            const SizedBox(width: 6),
            Text(
              entry.isAnimated ? 'Tap to play GIF' : 'Tap to open media',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _handleInlinePreviewTap(BuildContext context, _InlineMediaEntry entry) {
    final morphe = widget.appState.morphe;
    final action = switch (entry.kind) {
      _InlineKind.redditGif => morphe.directRedditGifTapAction,
      _InlineKind.giphy => morphe.giphyPreviewTapAction,
      _InlineKind.staticImage => morphe.staticPreviewTapAction,
    };

    if (action == MediaTapAction.externalBrowser) {
      openAthenaLink(
        context: context,
        appState: widget.appState,
        url: entry.sourceUrl,
      );
      return;
    }

    final primaryImage = entry.candidateUrls.isNotEmpty
        ? entry.candidateUrls.first
        : entry.sourceUrl;
    final wantsVideo = (action == MediaTapAction.videoViewer &&
            entry.mp4Url != null) ||
        (entry.candidateUrls.isEmpty && entry.mp4Url != null);
    final targetUrl = wantsVideo ? entry.mp4Url! : primaryImage;

    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          appState: widget.appState,
          mediaUrl: targetUrl,
          fallbackMediaUrl: wantsVideo ? primaryImage : entry.mp4Url,
          isVideo: wantsVideo,
          title: entry.kind == _InlineKind.giphy ? 'Giphy' : 'Media',
        ),
      ),
    );
  }
}

enum _BlockType { paragraph, quote, code, heading }

class _MdBlock {
  final _BlockType type;
  final String content;
  const _MdBlock(this.type, this.content);
}

enum _InlineKind { redditGif, giphy, staticImage }

class _InlineMediaEntry {
  final String sourceUrl;
  final List<String> candidateUrls;
  final String? mp4Url;
  final _InlineKind kind;
  final int width;
  final int height;
  final bool isAnimated;
  final bool isEmoji;

  const _InlineMediaEntry({
    required this.sourceUrl,
    required this.candidateUrls,
    this.mp4Url,
    required this.kind,
    this.width = 0,
    this.height = 0,
    this.isAnimated = false,
    this.isEmoji = false,
  });
}
