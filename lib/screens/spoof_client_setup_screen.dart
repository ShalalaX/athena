import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../models/spoof_client_config.dart';
import '../services/app_state.dart';

/// Configure Spoof Client screen — the ONLY default Reddit connection flow in
/// Athena. Users configure their OAuth Client ID, matching Redirect URI
/// (default `redreader://rr_oauth_redir`), and User-Agent (default
/// `org.quantumbadger.redreader/1.25.1`), then sign in via Reddit OAuth2.
class SpoofClientSetupScreen extends StatefulWidget {
  final AppState appState;
  final bool isStandaloneSettings;

  const SpoofClientSetupScreen({
    super.key,
    required this.appState,
    this.isStandaloneSettings = false,
  });

  @override
  State<SpoofClientSetupScreen> createState() => _SpoofClientSetupScreenState();
}

class _SpoofClientSetupScreenState extends State<SpoofClientSetupScreen> {
  late final TextEditingController _clientIdCtrl;
  late final TextEditingController _redirectUriCtrl;
  late final TextEditingController _userAgentCtrl;
  bool _isAuthenticating = false;
  String? _errorText;
  bool _showGuide = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.appState.spoofConfig;
    _clientIdCtrl = TextEditingController(text: cfg.clientId);
    _redirectUriCtrl = TextEditingController(text: cfg.redirectUri);
    _userAgentCtrl = TextEditingController(text: cfg.userAgent);
    // Show the step-by-step RedReader OAuth guide expanded by default on first
    // welcome/login, and neatly collapsible when opened from Settings later.
    _showGuide = !widget.isStandaloneSettings;
  }

  @override
  void dispose() {
    _clientIdCtrl.dispose();
    _redirectUriCtrl.dispose();
    _userAgentCtrl.dispose();
    super.dispose();
  }

  SpoofClientConfig get _draftConfig => SpoofClientConfig(
        clientId: _clientIdCtrl.text.trim(),
        redirectUri: _redirectUriCtrl.text.trim(),
        userAgent: _userAgentCtrl.text.trim(),
      );

  Future<void> _saveOnly() async {
    final draft = _draftConfig;
    final validation = draft.validate();
    if (validation != null) {
      setState(() => _errorText = validation);
      return;
    }
    setState(() => _errorText = null);
    await widget.appState.updateSpoofConfig(draft);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Spoof Client configuration saved.')),
    );
  }

  void _applyRedReaderDefaults() {
    setState(() {
      _redirectUriCtrl.text = SpoofClientConfig.defaultRedirectUri;
      _userAgentCtrl.text = SpoofClientConfig.defaultUserAgent;
      _errorText = null;
    });
  }

  Future<void> _startOAuthLogin() async {
    final draft = _draftConfig;
    final validation = draft.validate();
    if (validation != null) {
      setState(() => _errorText = validation);
      return;
    }
    setState(() {
      _errorText = null;
      _isAuthenticating = true;
    });

    await widget.appState.updateSpoofConfig(draft);
    final stateToken = widget.appState.api.authService.generateState();
    final authUri = widget.appState.api.authService.buildAuthorizeUri(
      config: draft,
      state: stateToken,
    );

    if (!mounted) return;
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _SpoofClientOAuthWebView(
          appState: widget.appState,
          config: draft,
          authorizeUri: authUri,
          expectedState: stateToken,
        ),
      ),
    );

    if (!mounted) return;
    if (code == null || code.isEmpty) {
      setState(() => _isAuthenticating = false);
      return;
    }

    try {
      final session = await widget.appState.api.authService
          .exchangeAuthorizationCode(config: draft, code: code);
      await widget.appState.addOrUpdateSession(session);
      if (!mounted) return;
      setState(() => _isAuthenticating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Connected as u/${session.username}')),
      );
      if (widget.isStandaloneSettings) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAuthenticating = false;
        _errorText = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final session = widget.appState.activeSession;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isStandaloneSettings
              ? 'Reddit Connection (Spoof Client)'
              : 'Welcome to Athena',
        ),
        actions: [
          if (!widget.isStandaloneSettings)
            IconButton(
              tooltip: 'RedReader defaults',
              onPressed: _applyRedReaderDefaults,
              icon: const Icon(Icons.restore_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: palette.accent.withValues(alpha: 0.28),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Image.asset(
                    'assets/icon/athena_icon.png',
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Configure Spoof Client',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: palette.text,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Athena connects to Reddit exclusively through your configured '
              'OAuth Client ID, matching Redirect URI, and User-Agent — no APK '
              'patching required.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: palette.mutedText,
                height: 1.4,
              ),
            ),
            if (session != null) ...[
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: palette.accent.withValues(alpha: 0.2),
                    child: Icon(Icons.verified_user_rounded, color: palette.accent),
                  ),
                  title: Text(
                    'Signed in as u/${session.username}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text('${session.totalKarma} karma • OAuth active'),
                  trailing: TextButton(
                    onPressed: () async {
                      await widget.appState.signOutActiveAccount();
                      if (mounted) setState(() {});
                    },
                    child: const Text('Sign out'),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.vpn_key_rounded, size: 18, color: palette.accent),
                        const SizedBox(width: 8),
                        Text(
                          'Spoof Client Credentials',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: palette.text,
                          ),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          onPressed: _applyRedReaderDefaults,
                          icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                          label: const Text('RedReader'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _clientIdCtrl,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: 'OAuth Client ID (required)',
                        hintText: '22-character App ID from Reddit email',
                        suffixIcon: IconButton(
                          tooltip: 'Paste from clipboard',
                          icon: const Icon(Icons.content_paste_rounded, size: 20),
                          onPressed: () async {
                            final data = await Clipboard.getData('text/plain');
                            if (data?.text != null) {
                              setState(() {
                                _clientIdCtrl.text = data!.text!.trim();
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _redirectUriCtrl,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'Redirect URI',
                        hintText: SpoofClientConfig.defaultRedirectUri,
                        helperText: 'Default: redreader://rr_oauth_redir',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _userAgentCtrl,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'User-Agent',
                        hintText: SpoofClientConfig.defaultUserAgent,
                        helperText: 'Default: org.quantumbadger.redreader/1.25.1',
                      ),
                    ),
                    if (_errorText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF5A5F).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0xFFFF5A5F).withValues(alpha: 0.5),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: Color(0xFFFF5A5F),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorText!,
                                style: const TextStyle(
                                  color: Color(0xFFFF7B7F),
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _isAuthenticating ? null : _startOAuthLogin,
                        icon: _isAuthenticating
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.login_rounded),
                        label: Text(
                          _isAuthenticating
                              ? 'Authenticating...'
                              : 'Sign In with Reddit (Spoof Client)',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: _saveOnly,
                        child: const Text('Save Spoof Credentials Only'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _buildRedReaderGuideCard(palette),
            if (!widget.isStandaloneSettings) ...[
              const SizedBox(height: 16),
              Center(
                child: TextButton(
                  onPressed: () async {
                    await widget.appState.updateSpoofConfig(_draftConfig);
                    await widget.appState.enableReadOnlyFallback(true);
                  },
                  child: Text(
                    'Browse Read-Only Without Signing In (public .json)',
                    style: TextStyle(color: palette.mutedText, fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRedReaderGuideCard(dynamic palette) {
    Widget stepRow(String number, String title, String body) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(top: 1),
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                number,
                style: TextStyle(
                  color: palette.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 13,
                    color: palette.mutedText,
                    height: 1.45,
                  ),
                  children: [
                    TextSpan(
                      text: '$title ',
                      style: TextStyle(
                        color: palette.text,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextSpan(text: body),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      child: ExpansionTile(
        initiallyExpanded: _showGuide,
        onExpansionChanged: (v) => setState(() => _showGuide = v),
        leading: Icon(Icons.menu_book_rounded, color: palette.accent),
        title: const Text(
          'How to register with RedReader (4 steps)',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Text(
          'Same Spoof Client flow as patched Boost — no APK patching needed',
          style: TextStyle(fontSize: 12, color: palette.mutedText),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          stepRow(
            '1',
            'Install & sign in to RedReader:',
            'Download RedReader from the Play Store or F-Droid and log into your Reddit account.',
          ),
          stepRow(
            '2',
            'Copy your 22-character App ID:',
            'Open the email from Reddit titled "You\'ve authorized a new app in your Reddit account" and copy the App ID string.',
          ),
          stepRow(
            '3',
            'Paste below with RedReader defaults:',
            'Paste the App ID into OAuth Client ID. Keep Redirect URI as redreader://rr_oauth_redir and User-Agent as org.quantumbadger.redreader/1.25.1 (no trailing spaces or slashes).',
          ),
          stepRow(
            '4',
            'Sign in & finish:',
            'Tap Sign In with Reddit below and approve access. You can uninstall RedReader afterward — just do not revoke the app in Reddit\'s account settings.',
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: palette.accent.withValues(alpha: 0.30),
              ),
            ),
            child: Text(
              'Tip: Do not mix a RedReader App ID with a Boost redirect URI (or vice versa) — the Client ID, Redirect URI, and User-Agent must match the same client.',
              style: TextStyle(
                fontSize: 12,
                color: palette.text,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Embedded Reddit OAuth WebView with Morphe's `Modify login WebView`
/// adjustments built in so any custom Redirect URI scheme works seamlessly.
class _SpoofClientOAuthWebView extends StatefulWidget {
  final AppState appState;
  final SpoofClientConfig config;
  final Uri authorizeUri;
  final String expectedState;

  const _SpoofClientOAuthWebView({
    required this.appState,
    required this.config,
    required this.authorizeUri,
    required this.expectedState,
  });

  @override
  State<_SpoofClientOAuthWebView> createState() =>
      _SpoofClientOAuthWebViewState();
}

class _SpoofClientOAuthWebViewState extends State<_SpoofClientOAuthWebView> {
  late final WebViewController _controller;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(widget.appState.palette.background)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p / 100.0);
          },
          onNavigationRequest: (request) {
            final callback = widget.appState.api.authService.parseCallback(
              navUrl: request.url,
              config: widget.config,
              expectedState: widget.expectedState,
            );
            if (callback != null) {
              if (callback.error != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(callback.error!)),
                );
                Navigator.of(context).pop(null);
              } else {
                Navigator.of(context).pop(callback.code);
              }
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (url) {
            // Morphe `Modify login WebView`: clean up mobile viewport & cookie prompts
            if (widget.appState.morphe.modifyLoginWebView) {
              _controller.runJavaScript('''
                (function() {
                  try {
                    var meta = document.querySelector('meta[name=viewport]');
                    if (!meta) {
                      meta = document.createElement('meta');
                      meta.name = 'viewport';
                      document.head.appendChild(meta);
                    }
                    meta.content = 'width=device-width, initial-scale=1.0';
                  } catch (e) {}
                })();
              ''');
            }
          },
        ),
      );

    // Apply clean mobile Chrome UA when Modify login WebView is enabled so
    // Reddit's login form doesn't block embedded WebViews.
    if (widget.appState.morphe.modifyLoginWebView) {
      _controller.setUserAgent(
        'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      );
    } else {
      _controller.setUserAgent(widget.config.userAgent);
    }

    _controller.loadRequest(widget.authorizeUri);
  }

  @override
  void dispose() {
    _controller
      ..setNavigationDelegate(NavigationDelegate())
      ..loadRequest(Uri.parse('about:blank'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reddit Spoof OAuth Login'),
        bottom: _progress < 1.0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(value: _progress),
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Reload',
            onPressed: () => _controller.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(child: WebViewWidget(controller: _controller)),
    );
  }
}
