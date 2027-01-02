import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../services/ublock_engine.dart';
import '../widgets/inline_feed_video_player.dart';
import 'user_profile_screen.dart';

/// Athena In-App Browser powered by WebView + built-in uBlock Origin-style
/// Ad/Tracker/Cosmetic Shield, Reader Mode, and Archive links.
class InAppBrowserScreen extends StatefulWidget {
  final AppState appState;
  final String initialUrl;
  final String? initialTitle;

  const InAppBrowserScreen({
    super.key,
    required this.appState,
    required this.initialUrl,
    this.initialTitle,
  });

  @override
  State<InAppBrowserScreen> createState() => _InAppBrowserScreenState();
}

class _InAppBrowserScreenState extends State<InAppBrowserScreen> {
  late final WebViewController _controller;
  late String _currentUrl;
  String _pageTitle = '';
  double _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _readerMode = false;

  final ValueNotifier<int> _blockedCount = ValueNotifier<int>(0);
  final List<String> _blockedLog = [];

  @override
  void initState() {
    super.initState();
    InlineVideoCoordinator.releaseAll();
    _currentUrl = widget.appState.ublockStripTrackingParams
        ? UBlockEngine.stripTrackingParams(widget.initialUrl)
        : widget.initialUrl;
    _pageTitle = widget.initialTitle ?? _hostOf(_currentUrl);

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(widget.appState.palette.background)
      ..addJavaScriptChannel(
        'AthenaUBlock',
        onMessageReceived: (msg) {
          if (!mounted) return;
          try {
            final decoded = jsonDecode(msg.message) as Map<String, dynamic>;
            final kind = decoded['kind'] as String? ?? 'network';
            final target = decoded['target'] as String? ?? '';
            final label = '[$kind] $target';
            if (!_blockedLog.contains(label)) {
              _blockedLog.insert(0, label);
              if (_blockedLog.length > 60) _blockedLog.removeLast();
            }
            _blockedCount.value = _blockedCount.value + 1;
          } catch (_) {}
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100.0);
          },
          onPageStarted: (url) {
            if (!mounted) return;
            _blockedLog.clear();
            _blockedCount.value = 0;
            setState(() {
              _currentUrl = url;
              _readerMode = false;
            });
            _injectUBlockIfActive(url);
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            await _injectUBlockIfActive(url);
            if (!mounted) return;
            final title = await _controller.getTitle();
            if (!mounted) return;
            final back = await _controller.canGoBack();
            if (!mounted) return;
            final fwd = await _controller.canGoForward();
            if (!mounted) return;
            setState(() {
              _currentUrl = url;
              if (title != null && title.trim().isNotEmpty) {
                _pageTitle = title.trim();
              }
              _canGoBack = back;
              _canGoForward = fwd;
            });
          },
          onNavigationRequest: (request) {
            final reqUri = Uri.tryParse(request.url);
            final scheme = (reqUri?.scheme ?? '').toLowerCase();
            // Block dangerous non-HTTP(S) schemes (file://, javascript:, content:, intent:)
            if (scheme != 'http' && scheme != 'https') {
              return NavigationDecision.prevent;
            }
            final shieldActive = _isShieldActiveFor(_currentUrl);
            if (shieldActive &&
                widget.appState.ublock.shouldBlockUrl(request.url)) {
              final hitHost = _hostOf(request.url);
              if (mounted) {
                final entry = '[nav] $hitHost';
                if (!_blockedLog.contains(entry)) {
                  _blockedLog.insert(0, entry);
                  if (_blockedLog.length > 60) _blockedLog.removeLast();
                }
                _blockedCount.value = _blockedCount.value + 1;
              }
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );

    _controller.loadRequest(Uri.parse(_currentUrl));
  }

  @override
  void dispose() {
    _blockedCount.dispose();
    _controller
      ..removeJavaScriptChannel('AthenaUBlock')
      ..setNavigationDelegate(NavigationDelegate())
      ..loadRequest(Uri.parse('about:blank'));
    super.dispose();
  }

  String _hostOf(String url) =>
      (Uri.tryParse(url)?.host ?? url).replaceFirst('www.', '');

  bool _isShieldActiveFor(String url) {
    if (!widget.appState.ublockEnabled) return false;
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    return !widget.appState.ublockDisabledDomains.contains(host);
  }

  String? _revedditUserFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.host.toLowerCase().contains('reveddit.com')) {
      return null;
    }
    final segs = uri.pathSegments;
    if (segs.length >= 2 && (segs[0] == 'y' || segs[0] == 'u' || segs[0] == 'user')) {
      return segs[1];
    }
    return null;
  }

  Future<void> _injectUBlockIfActive(String url) async {
    // On reveddit.com, hide the "Install browser extension" prompt banner since
    // Athena has native removal scanning built right in!
    if ((Uri.tryParse(url)?.host ?? '').toLowerCase().contains('reveddit.com')) {
      try {
        await _controller.runJavaScript('''
          (function() {
            var style = document.createElement('style');
            style.textContent = '.extension-banner, [class*="extension"], .modal-extension { display: none !important; }';
            if (document.head) document.head.appendChild(style);
          })();
        ''');
      } catch (_) {}
    }

    if (!_isShieldActiveFor(url)) return;
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    final script = widget.appState.ublock.buildWebViewShieldScript(
      pageHost: host,
      cosmeticEnabled: widget.appState.ublockCosmeticFiltering,
      blockAnnoyances: widget.appState.ublockBlockAnnoyances,
    );
    try {
      await _controller.runJavaScript(script);
    } catch (_) {}
  }

  Future<void> _toggleReaderMode() async {
    if (_readerMode) {
      setState(() => _readerMode = false);
      await _controller.reload();
      return;
    }
    final palette = widget.appState.palette;
    final bgHex =
        '#${(palette.background.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final fgHex =
        '#${(palette.text.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final accentHex =
        '#${(palette.accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

    await _controller.runJavaScript('''
      (function() {
        var source = document.querySelector('article, main, [role="main"]') || document.body;
        var clone = source ? source.cloneNode(true) : document.createElement('div');
        clone.querySelectorAll('script,iframe,object,embed,style,nav,header,footer,aside,form,.ad,.ads').forEach(function(el){ el.remove(); });
        clone.querySelectorAll('*').forEach(function(el){
          Array.from(el.attributes).forEach(function(attr){
            var n = attr.name.toLowerCase();
            if (n.startsWith('on') || ((n === 'href' || n === 'src') && attr.value.trim().toLowerCase().startsWith('javascript:'))) {
              el.removeAttribute(attr.name);
            }
          });
        });
        var titleText = document.title || '';
        document.documentElement.innerHTML =
          '<head><meta name="viewport" content="width=device-width,initial-scale=1">' +
          '<style>body{background:$bgHex;color:$fgHex;font-family:-apple-system,Roboto,sans-serif;' +
          'line-height:1.68;font-size:17px;padding:18px 20px 64px;max-width:720px;margin:0 auto;}' +
          'img,video{max-width:100%;height:auto;border-radius:10px;}a{color:$accentHex;}</style></head>' +
          '<body><h1 id="athena-reader-title" style="font-size:23px;line-height:1.3;"></h1><div id="athena-reader-body"></div></body>';
        var h1 = document.getElementById('athena-reader-title');
        if (h1) h1.textContent = titleText;
        var bodyHost = document.getElementById('athena-reader-body');
        if (bodyHost) bodyHost.appendChild(clone);
      })();
    ''');
    if (mounted) setState(() => _readerMode = true);
  }

  void _openUBlockPanel() {
    final host = (Uri.tryParse(_currentUrl)?.host ?? '').toLowerCase();
    final palette = widget.appState.palette;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => AnimatedBuilder(
        animation: widget.appState,
        builder: (_, _) {
          final active = _isShieldActiveFor(_currentUrl);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.separator,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Icon(
                        Icons.shield_rounded,
                        color: active ? const Color(0xFF34C759) : palette.mutedText,
                        size: 26,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Athena uBlock Shield',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                            Text(
                              host.isEmpty ? 'Active page' : host,
                              style: TextStyle(
                                color: palette.mutedText,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Iconic uBlock Origin Power Button
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          await widget.appState.toggleUBlockForDomain(host);
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          await _controller.reload();
                        },
                        icon: Icon(
                          Icons.power_settings_new_rounded,
                          color: active ? const Color(0xFF34C759) : palette.mutedText,
                        ),
                        label: Text(active ? 'ON' : 'OFF'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _statBox(
                          label: 'Blocked on page',
                          value: '${_blockedCount.value}',
                          palette: palette,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _statBox(
                          label: 'Active uBO rules',
                          value: '${widget.appState.ublock.totalRulesCount}',
                          palette: palette,
                        ),
                      ),
                    ],
                  ),
                  if (_blockedLog.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'RECENTLY BLOCKED',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: palette.accent,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _blockedLog.length,
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            _blockedLog[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: palette.mutedText,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _openCustomFilterDialog();
                          },
                          icon: const Icon(Icons.filter_alt_outlined, size: 18),
                          label: const Text('Custom Filters'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            launchUrl(
                              Uri.parse(_currentUrl),
                              mode: LaunchMode.externalApplication,
                            );
                          },
                          icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                          label: const Text('External'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _statBox({
    required String label,
    required String value,
    required dynamic palette,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.elevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: palette.mutedText),
          ),
        ],
      ),
    );
  }

  Future<void> _openCustomFilterDialog() async {
    final ctrl = TextEditingController(text: widget.appState.ublockCustomRules);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom uBlock Rules'),
        content: TextField(
          controller: ctrl,
          maxLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            hintText: '||ads.example.com^\nexample.com##.promo-banner',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await widget.appState.setUBlockCustomRules(ctrl.text);
              if (ctx.mounted) Navigator.of(ctx).pop();
              await _controller.reload();
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final shieldActive = _isShieldActiveFor(_currentUrl);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _pageTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            Row(
              children: [
                Icon(
                  _currentUrl.startsWith('https://')
                      ? Icons.lock_rounded
                      : Icons.lock_open_rounded,
                  size: 11,
                  color: palette.mutedText,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _hostOf(_currentUrl),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: palette.mutedText),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          // uBlock Origin Shield badge button
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _openUBlockPanel,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: shieldActive
                    ? const Color(0xFF34C759).withValues(alpha: 0.18)
                    : palette.elevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: shieldActive
                      ? const Color(0xFF34C759).withValues(alpha: 0.5)
                      : palette.separator,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.shield_rounded,
                    size: 16,
                    color: shieldActive
                        ? const Color(0xFF34C759)
                        : palette.mutedText,
                  ),
                  const SizedBox(width: 4),
                  ValueListenableBuilder<int>(
                    valueListenable: _blockedCount,
                    builder: (_, count, _) => Text(
                      shieldActive ? '$count' : 'OFF',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: shieldActive
                            ? const Color(0xFF34C759)
                            : palette.mutedText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'external':
                  launchUrl(
                    Uri.parse(_currentUrl),
                    mode: LaunchMode.externalApplication,
                  );
                case 'wayback':
                  launchUrl(
                    Uri.parse(
                        WaybackMachineService.waybackPageUrl(_currentUrl)),
                    mode: LaunchMode.externalApplication,
                  );
                case 'archiveis':
                  launchUrl(
                    Uri.parse(WaybackMachineService.archiveIsUrl(_currentUrl)),
                    mode: LaunchMode.externalApplication,
                  );
                case 'copy':
                  Clipboard.setData(ClipboardData(text: _currentUrl));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('URL copied')),
                  );
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'external',
                child: Text('Open in default browser'),
              ),
              if (widget.appState.morphe.archiveLinksInContextMenu) ...[
                const PopupMenuItem(
                  value: 'wayback',
                  child: Text('Open with Wayback Machine'),
                ),
                const PopupMenuItem(
                  value: 'archiveis',
                  child: Text('Open with Archive.is'),
                ),
              ],
              const PopupMenuItem(value: 'copy', child: Text('Copy URL')),
            ],
          ),
        ],
        bottom: _progress < 1.0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2.5),
                child: LinearProgressIndicator(value: _progress),
              )
            : null,
      ),
      body: Column(
        children: [
          if (_revedditUserFromUrl(_currentUrl) != null)
            Material(
              color: palette.accent.withValues(alpha: 0.14),
              child: InkWell(
                onTap: () {
                  final user = _revedditUserFromUrl(_currentUrl)!;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => UserProfileScreen(
                        appState: widget.appState,
                        username: user,
                        initialTabIndex: UserProfileScreen.kTabRemoved,
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.bolt_rounded, size: 18, color: palette.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'No extension needed — run native Removal Check for u/${_revedditUserFromUrl(_currentUrl)} in Athena',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: palette.accent),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: palette.bar,
          border: Border(top: BorderSide(color: palette.separator, width: 0.7)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: _canGoBack ? () => _controller.goBack() : null,
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
              ),
              IconButton(
                tooltip: 'Forward',
                onPressed: _canGoForward ? () => _controller.goForward() : null,
                icon: const Icon(Icons.arrow_forward_ios_rounded, size: 19),
              ),
              IconButton(
                tooltip: _readerMode ? 'Exit Reader Mode' : 'Reader Mode',
                onPressed: _toggleReaderMode,
                icon: Icon(
                  Icons.chrome_reader_mode_rounded,
                  color: _readerMode ? palette.accent : null,
                ),
              ),
              IconButton(
                tooltip: 'Reload',
                onPressed: () => _controller.reload(),
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: 'Share clean link',
                onPressed: () {
                  final clean = widget.appState.ublockStripTrackingParams
                      ? UBlockEngine.stripTrackingParams(_currentUrl)
                      : _currentUrl;
                  Share.share(clean);
                },
                icon: const Icon(Icons.share_outlined, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
