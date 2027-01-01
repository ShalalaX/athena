import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/morphe_settings.dart';
import '../screens/media_viewer_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../utils/link_router.dart';
import 'archive_link_sheet.dart';

/// Custom Reddit Markdown renderer incorporating:
/// - Morphe `Fix Boost code block rendering` (fenced code + parenthesized URLs)
/// - Morphe `Show inline Giphy previews in comments` (plus direct static images,
///   with size, alignment, source-text toggle, and configurable tap actions)
/// - Morphe `Add archive links to context menu` on link long-press
class RedditMarkdownView extends StatelessWidget {
  final String text;
  final AppState appState;
  final bool allowInlineMediaPreviews;
  final void Function(String url)? onOpenUrl;

  const RedditMarkdownView({
    super.key,
    required this.text,
    required this.appState,
    this.allowInlineMediaPreviews = true,
    this.onOpenUrl,
  });

  static final RegExp _urlRegex = RegExp(
    r'https?://[^\s\])<>"]+',
    caseSensitive: false,
  );

  static final RegExp _mdLinkRegex = RegExp(
    r'\[([^\]]+)\]\((https?://[^)\s]+)\)',
    caseSensitive: false,
  );

  bool _isInlineImageUrl(String url) {
    final lower = url.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.contains('i.redd.it/') ||
        lower.contains('preview.redd.it/') ||
        lower.contains('i.imgur.com/');
  }

  bool _isGiphyUrl(String url) => url.toLowerCase().contains('giphy.com');

  List<_InlineMediaEntry> _extractInlineMedia(String source) {
    if (!allowInlineMediaPreviews || !appState.morphe.inlineMediaPreviewsEnabled) {
      return const [];
    }
    final seen = <String>{};
    final out = <_InlineMediaEntry>[];

    // Also catch Reddit's `![gif](giphy|<id>)` format
    final redditGiphy = RegExp(r'!\[gif\]\(giphy\|([a-zA-Z0-9]+)(?:\|[^)]*)?\)');
    for (final m in redditGiphy.allMatches(source)) {
      final id = m.group(1)!;
      final gifUrl = 'https://i.giphy.com/media/$id/giphy.gif';
      if (seen.add(gifUrl)) {
        out.add(_InlineMediaEntry(
          sourceUrl: 'https://giphy.com/gifs/$id',
          previewUrl: gifUrl,
          kind: _InlineKind.giphy,
        ));
      }
    }

    for (final m in _urlRegex.allMatches(source)) {
      var raw = m.group(0)!;
      raw = raw.replaceAll(RegExp(r'[.,;:!?]+$'), '');
      if (!seen.add(raw)) continue;
      if (_isGiphyUrl(raw)) {
        final gif = GiphyResolverService.directGifUrl(raw) ?? raw;
        out.add(_InlineMediaEntry(
          sourceUrl: raw,
          previewUrl: gif,
          kind: _InlineKind.giphy,
        ));
      } else if (_isInlineImageUrl(raw)) {
        final isDirectRedditGif =
            raw.toLowerCase().contains('i.redd.it') && raw.toLowerCase().endsWith('.gif');
        out.add(_InlineMediaEntry(
          sourceUrl: raw,
          previewUrl: raw,
          kind: isDirectRedditGif ? _InlineKind.redditGif : _InlineKind.staticImage,
        ));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final morphe = appState.morphe;
    final palette = appState.palette;
    var processed = text.trim();
    if (processed.isEmpty) return const SizedBox.shrink();

    if (morphe.fixCodeBlockRendering) {
      processed = CodeBlockNormalizer.normalizeMarkdown(processed);
    }

    final mediaEntries = _extractInlineMedia(processed);

    // Optionally strip standalone source URLs when `Show source text with preview` is OFF
    if (mediaEntries.isNotEmpty && !morphe.inlinePreviewShowSourceText) {
      for (final entry in mediaEntries) {
        processed = processed.replaceAll(
          RegExp(r'!\[gif\]\(giphy\|[^)]+\)'),
          '',
        );
        if (processed.trim() == entry.sourceUrl) {
          processed = '';
        }
      }
    }

    final blocks = _parseBlocks(processed);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final block in blocks) ...[
          _buildBlock(context, block),
          const SizedBox(height: 6),
        ],
        if (mediaEntries.isNotEmpty)
          ...mediaEntries.map((entry) => _buildInlineMedia(context, entry, palette)),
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

      // Fenced code block ```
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

      // 4-space indented code block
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

      // Blockquote >
      if (line.trimLeft().startsWith('>')) {
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
          quoteLines.add(
            lines[i].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''),
          );
          i++;
        }
        blocks.add(_MdBlock(_BlockType.quote, quoteLines.join('\n')));
        continue;
      }

      // Heading
      if (line.trimLeft().startsWith('#')) {
        final cleaned = line.trimLeft().replaceFirst(RegExp(r'^#{1,6}\s*'), '');
        blocks.add(_MdBlock(_BlockType.heading, cleaned));
        i++;
        continue;
      }

      if (line.trim().isEmpty) {
        i++;
        continue;
      }

      // Paragraph lines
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
    final palette = appState.palette;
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
    final palette = appState.palette;
    final baseStyle = TextStyle(
      fontSize: 14.5,
      height: 1.42,
      color: isMuted ? palette.mutedText : palette.text,
    );

    final spans = <InlineSpan>[];
    final tokenRegex = RegExp(
      r'(\[[^\]]+\]\(https?://[^)\s]+\))|(https?://[^\s<>"]+)|(`[^`]+`)|(\*\*[^*]+\*\*)|(\*[^*\n]+\*)',
    );
    var last = 0;

    for (final m in tokenRegex.allMatches(paragraph)) {
      if (m.start > last) {
        spans.add(TextSpan(text: paragraph.substring(last, m.start)));
      }
      final raw = m.group(0)!;
      if (m.group(1) != null) {
        final linkMatch = _mdLinkRegex.firstMatch(raw);
        if (linkMatch != null) {
          final label = linkMatch.group(1)!;
          final url = linkMatch.group(2)!.replaceAll('%28', '(').replaceAll('%29', ')');
          spans.add(_linkSpan(context, label, url));
        } else {
          spans.add(TextSpan(text: raw));
        }
      } else if (m.group(2) != null) {
        final url = raw.replaceAll(RegExp(r'[.,;:!?]+$'), '');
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
    final palette = appState.palette;
    return TextSpan(
      text: label,
      style: TextStyle(
        color: palette.accent,
        decoration: TextDecoration.underline,
        decorationColor: palette.accent.withValues(alpha: 0.5),
      ),
      recognizer: TapGestureRecognizer()
        ..onTap = () => _handleUrlTap(context, url),
    );
  }

  void _handleUrlTap(BuildContext context, String url) {
    if (onOpenUrl != null) {
      onOpenUrl!(url);
      return;
    }
    openAthenaLink(
      context: context,
      appState: appState,
      url: url,
    );
  }

  Widget _buildInlineMedia(
    BuildContext context,
    _InlineMediaEntry entry,
    dynamic palette,
  ) {
    final morphe = appState.morphe;
    final align = switch (morphe.inlinePreviewAlignment) {
      InlinePreviewAlignment.left => Alignment.centerLeft,
      InlinePreviewAlignment.center => Alignment.center,
      InlinePreviewAlignment.right => Alignment.centerRight,
    };

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Align(
        alignment: align,
        child: GestureDetector(
          onTap: () => _handleInlinePreviewTap(context, entry),
          onLongPress: () => showArchiveLinkContextMenu(
            context: context,
            appState: appState,
            url: entry.sourceUrl,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: morphe.inlinePreviewSize.maxHeight,
                maxWidth: 320,
              ),
              child: Image.network(
                entry.previewUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Container(
                  padding: const EdgeInsets.all(10),
                  color: appState.palette.elevated,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.broken_image_outlined,
                          size: 18, color: appState.palette.mutedText),
                      const SizedBox(width: 6),
                      Text(
                        'Tap to open media',
                        style: TextStyle(
                          fontSize: 12,
                          color: appState.palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleInlinePreviewTap(BuildContext context, _InlineMediaEntry entry) {
    final morphe = appState.morphe;
    final action = switch (entry.kind) {
      _InlineKind.redditGif => morphe.directRedditGifTapAction,
      _InlineKind.giphy => morphe.giphyPreviewTapAction,
      _InlineKind.staticImage => morphe.staticPreviewTapAction,
    };

    if (action == MediaTapAction.externalBrowser) {
      openAthenaLink(
        context: context,
        appState: appState,
        url: entry.sourceUrl,
      );
      return;
    }

    final isVideo = action == MediaTapAction.videoViewer &&
        entry.kind == _InlineKind.giphy &&
        morphe.fastGiphyMp4Loading;
    final targetUrl = isVideo
        ? (GiphyResolverService.directMp4Url(entry.sourceUrl) ?? entry.previewUrl)
        : entry.previewUrl;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerScreen(
          appState: appState,
          mediaUrl: targetUrl,
          isVideo: isVideo,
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
  final String previewUrl;
  final _InlineKind kind;
  const _InlineMediaEntry({
    required this.sourceUrl,
    required this.previewUrl,
    required this.kind,
  });
}
