import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';

/// Athena "Share as Image" studio: exports a clean,
/// privacy-friendly screenshot card of any post or comment directly to Android
/// Share Sheet with toggles to hide usernames, stats, or switch card style.
class ShareAsImageScreen extends StatefulWidget {
  final AppState appState;
  final RedditPost post;
  final RedditComment? highlightComment;

  const ShareAsImageScreen({
    super.key,
    required this.appState,
    required this.post,
    this.highlightComment,
  });

  @override
  State<ShareAsImageScreen> createState() => _ShareAsImageScreenState();
}

class _ShareAsImageScreenState extends State<ShareAsImageScreen> {
  final GlobalKey _boundaryKey = GlobalKey();
  bool _hideUsernames = false;
  bool _showSubreddit = true;
  bool _showStats = true;
  bool _darkCard = true;
  bool _exporting = false;

  Future<void> _exportAndShare() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary = _boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;

      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/athena_share_${widget.post.id}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes.buffer.asUint8List());

      await Share.shareXFiles(
        [XFile(file.path)],
        text: widget.post.title,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    final c = widget.highlightComment;
    final bg = _darkCard ? const Color(0xFF101325) : const Color(0xFFFFFFFF);
    final fg = _darkCard ? const Color(0xFFF4F6FC) : const Color(0xFF12141C);
    final muted =
        _darkCard ? const Color(0xFF949BB8) : const Color(0xFF63687A);
    final accent = widget.appState.palette.accent;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Share as Image'),
        actions: [
          FilledButton.icon(
            onPressed: _exporting ? null : _exportAndShare,
            icon: _exporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_rounded, size: 18),
            label: const Text('Share'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            RepaintBoundary(
              key: _boundaryKey,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _darkCard
                        ? [const Color(0xFF171D38), const Color(0xFF0A0D19)]
                        : [const Color(0xFFE7ECF8), const Color(0xFFF5F7FC)],
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_showSubreddit || !_hideUsernames)
                        Row(
                          children: [
                            if (_showSubreddit)
                              Text(
                                'r/${p.subreddit}',
                                style: TextStyle(
                                  color: accent,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                            if (_showSubreddit && !_hideUsernames)
                              Text(' • ', style: TextStyle(color: muted)),
                            if (!_hideUsernames)
                              Text(
                                'u/${p.author}',
                                style: TextStyle(color: muted, fontSize: 13),
                              ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      Text(
                        p.title,
                        style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w800,
                          fontSize: 17.5,
                          height: 1.3,
                        ),
                      ),
                      if (c == null && p.selftext.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          p.selftext.length > 420
                              ? '${p.selftext.substring(0, 420)}…'
                              : p.selftext,
                          style: TextStyle(
                            color: fg.withValues(alpha: 0.88),
                            fontSize: 14,
                            height: 1.42,
                          ),
                        ),
                      ],
                      if (c != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(color: accent, width: 3),
                            ),
                            color: fg.withValues(alpha: 0.05),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _hideUsernames
                                    ? 'Comment'
                                    : 'u/${c.author} • ${c.score} pts',
                                style: TextStyle(
                                  color: accent,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                c.body,
                                style: TextStyle(
                                  color: fg,
                                  fontSize: 14,
                                  height: 1.42,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          if (_showStats) ...[
                            Icon(Icons.arrow_upward_rounded,
                                size: 15, color: muted),
                            const SizedBox(width: 4),
                            Text(
                              '${p.score}',
                              style: TextStyle(
                                color: muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(Icons.chat_bubble_outline_rounded,
                                size: 14, color: muted),
                            const SizedBox(width: 4),
                            Text(
                              '${p.numComments}',
                              style: TextStyle(
                                color: muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                          const Spacer(),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: Image.asset(
                              'assets/icon/athena_icon.png',
                              width: 18,
                              height: 18,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Athena',
                            style: TextStyle(
                              color: muted,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Hide usernames (privacy)'),
                    value: _hideUsernames,
                    onChanged: (v) => setState(() => _hideUsernames = v),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Show subreddit name'),
                    value: _showSubreddit,
                    onChanged: (v) => setState(() => _showSubreddit = v),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Show score & comment count'),
                    value: _showStats,
                    onChanged: (v) => setState(() => _showStats = v),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Dark card background'),
                    value: _darkCard,
                    onChanged: (v) => setState(() => _darkCard = v),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
