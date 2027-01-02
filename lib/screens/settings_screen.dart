import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';
import '../services/custom_json_endpoint_service.dart';
import '../services/openapi_discovery_service.dart';
import '../services/update_checker_service.dart';
import '../theme/athena_themes.dart';
import '../widgets/ios_grouped_section.dart';
import '../widgets/update_dialog.dart';
import 'morphe_tweaks_screen.dart';
import 'spoof_client_setup_screen.dart';

class SettingsScreen extends StatefulWidget {
  final AppState appState;
  final bool embeddedInTab;

  const SettingsScreen({
    super.key,
    required this.appState,
    this.embeddedInTab = false,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _searchQuery = '';

  late final TextEditingController _customBaseUrlCtrl;
  late final TextEditingController _customProfileTplCtrl;
  late final TextEditingController _customPostsTplCtrl;
  late final TextEditingController _customHeadersCtrl;
  late final TextEditingController _customNamePathCtrl;
  late final TextEditingController _customAvatarPathCtrl;
  late final TextEditingController _customHeaderPathCtrl;
  late final TextEditingController _customPostsArrayPathCtrl;
  late final TextEditingController _customMediaArrayPathCtrl;
  late final TextEditingController _customDetectUrlCtrl;
  bool _detectingOpenApi = false;
  String? _detectOpenApiError;
  bool _checkingUpdates = false;

  Future<void> _checkForUpdatesManually() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    try {
      final release = await UpdateCheckerService.checkForUpdate(
        client: widget.appState.httpClient,
        throwOnError: true,
      );
      await widget.appState.markUpdateCheckedNow();
      if (!mounted) return;
      widget.appState.setAvailableUpdate(release);
      setState(() => _checkingUpdates = false);
      if (release != null) {
        await showAthenaUpdateDialog(
          context: context,
          appState: widget.appState,
          release: release,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'You\'re up to date (Athena v${UpdateCheckerService.currentVersion}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingUpdates = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not check for updates: $e')),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    final s = widget.appState;
    _customBaseUrlCtrl = TextEditingController(text: s.customApiBaseUrl);
    _customProfileTplCtrl =
        TextEditingController(text: s.customApiProfileTemplate);
    _customPostsTplCtrl = TextEditingController(text: s.customApiPostsTemplate);
    _customHeadersCtrl = TextEditingController(text: s.customApiHeadersJson);
    _customNamePathCtrl = TextEditingController(text: s.customApiNamePath);
    _customAvatarPathCtrl = TextEditingController(text: s.customApiAvatarPath);
    _customHeaderPathCtrl = TextEditingController(text: s.customApiHeaderPath);
    _customPostsArrayPathCtrl =
        TextEditingController(text: s.customApiPostsArrayPath);
    _customMediaArrayPathCtrl =
        TextEditingController(text: s.customApiMediaArrayPath);
    _customDetectUrlCtrl = TextEditingController(text: s.customApiBaseUrl);
  }

  @override
  void dispose() {
    _customBaseUrlCtrl.dispose();
    _customProfileTplCtrl.dispose();
    _customPostsTplCtrl.dispose();
    _customHeadersCtrl.dispose();
    _customNamePathCtrl.dispose();
    _customAvatarPathCtrl.dispose();
    _customHeaderPathCtrl.dispose();
    _customPostsArrayPathCtrl.dispose();
    _customMediaArrayPathCtrl.dispose();
    _customDetectUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _clearAllCustomApiSettings() async {
    await widget.appState.clearCustomApiSettings();
    if (!mounted) return;
    setState(() {
      _detectOpenApiError = null;
      _customDetectUrlCtrl.clear();
      _customBaseUrlCtrl.clear();
      _customProfileTplCtrl.clear();
      _customPostsTplCtrl.clear();
      _customHeadersCtrl.clear();
      _customNamePathCtrl.text = r'$.name';
      _customAvatarPathCtrl.text = r'$.avatar';
      _customHeaderPathCtrl.text = r'$.header';
      _customPostsArrayPathCtrl.text = r'$.posts';
      _customMediaArrayPathCtrl.text = r'$.media';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Custom JSON endpoint settings cleared.')),
    );
  }

  Future<void> _openPasteOpenApiSpecDialog() async {
    final specCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste OpenAPI JSON / YAML'),
        content: TextField(
          controller: specCtrl,
          maxLines: 10,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
          decoration: const InputDecoration(
            hintText: 'Paste raw OpenAPI 3.x / Swagger 2.0 JSON or YAML here...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final raw = specCtrl.text.trim();
              if (raw.isEmpty) return;
              final fallbackBase = _customBaseUrlCtrl.text.trim().isNotEmpty
                  ? _customBaseUrlCtrl.text.trim()
                  : (_customDetectUrlCtrl.text.trim().isNotEmpty
                      ? _customDetectUrlCtrl.text.trim()
                      : 'https://example.com');
              final parsed = OpenApiDiscoveryService.tryParseOpenApiDocument(
                raw,
                fallbackBaseUrl: fallbackBase,
                specUrl: 'pasted-spec',
              );
              if (parsed == null) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Could not parse OpenAPI JSON/YAML — make sure it contains a `paths` section.',
                    ),
                  ),
                );
                return;
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (parsed.baseUrl != 'https://example.com' &&
                  _customBaseUrlCtrl.text.trim().isEmpty) {
                _customBaseUrlCtrl.text = parsed.baseUrl;
                await widget.appState.setCustomApiBaseUrl(parsed.baseUrl);
              }
              await widget.appState.saveCustomApiDiscovery(
                docsTitle: parsed.version.isNotEmpty
                    ? '${parsed.title} (${parsed.version})'
                    : parsed.title,
                endpoints: parsed.endpoints,
              );
              if (!mounted) return;
              setState(() => _detectOpenApiError = null);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Imported ${parsed.endpoints.length} GET endpoint${parsed.endpoints.length == 1 ? '' : 's'} from ${parsed.title}',
                  ),
                ),
              );
            },
            child: const Text('Import'),
          ),
        ],
      ),
    );
  }

  Future<void> _runOpenApiAutoDetect() async {
    final rawUrl = _customDetectUrlCtrl.text.trim().isNotEmpty
        ? _customDetectUrlCtrl.text.trim()
        : _customBaseUrlCtrl.text.trim();
    if (rawUrl.isEmpty) {
      setState(() => _detectOpenApiError = 'Enter a base URL or OpenAPI docs URL first.');
      return;
    }
    setState(() {
      _detectingOpenApi = true;
      _detectOpenApiError = null;
    });
    try {
      final headers = CustomJsonEndpointService.parseHeadersJson(
        _customHeadersCtrl.text,
      );
      final result = await OpenApiDiscoveryService.discover(
        rawUrl: rawUrl,
        headers: headers,
      );
      if (!mounted) return;
      _customBaseUrlCtrl.text = result.baseUrl;
      await widget.appState.setCustomApiBaseUrl(result.baseUrl);
      await widget.appState.saveCustomApiDiscovery(
        docsTitle: result.version.isNotEmpty
            ? '${result.title} (${result.version})'
            : result.title,
        endpoints: result.endpoints,
      );

      // Auto-populate empty profile/posts templates with top suggested matches
      final profileMatch = result.endpoints
          .where((e) => e.suggestedRole == 'profile')
          .firstOrNull;
      final postsMatch = result.endpoints
          .where((e) => e.suggestedRole == 'posts')
          .firstOrNull;
      if (_customProfileTplCtrl.text.trim().isEmpty && profileMatch != null) {
        final tpl = profileMatch.toAthenaTemplate(includeOffsetIfPresent: false);
        _customProfileTplCtrl.text = tpl;
        await widget.appState.setCustomApiProfileTemplate(tpl);
      }
      if (_customPostsTplCtrl.text.trim().isEmpty && postsMatch != null) {
        final tpl = postsMatch.toAthenaTemplate(includeOffsetIfPresent: true);
        _customPostsTplCtrl.text = tpl;
        await widget.appState.setCustomApiPostsTemplate(tpl);
      }

      if (!mounted) return;
      setState(() => _detectingOpenApi = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Detected ${result.endpoints.length} GET endpoint${result.endpoints.length == 1 ? '' : 's'} from ${result.title}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detectingOpenApi = false;
        _detectOpenApiError = e.toString();
      });
    }
  }

  Future<void> _saveAllCustomApiFields() async {
    final s = widget.appState;
    await Future.wait([
      s.setCustomApiBaseUrl(_customBaseUrlCtrl.text),
      s.setCustomApiProfileTemplate(_customProfileTplCtrl.text),
      s.setCustomApiPostsTemplate(_customPostsTplCtrl.text),
      s.setCustomApiHeadersJson(_customHeadersCtrl.text),
      s.setCustomApiNamePath(_customNamePathCtrl.text),
      s.setCustomApiAvatarPath(_customAvatarPathCtrl.text),
      s.setCustomApiHeaderPath(_customHeaderPathCtrl.text),
      s.setCustomApiPostsArrayPath(_customPostsArrayPathCtrl.text),
      s.setCustomApiMediaArrayPath(_customMediaArrayPathCtrl.text),
    ]);
  }

  Color _iconColor() {
    final p = widget.appState.palette;
    return widget.appState.morphe.themeSettingsIcons ? p.accent : p.mutedText;
  }

  Widget _jsonField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required Future<void> Function(String) onSaved,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        onChanged: (v) => onSaved(v),
        onSubmitted: (v) => onSaved(v),
        onTapOutside: (_) {
          onSaved(controller.text);
          FocusManager.instance.primaryFocus?.unfocus();
        },
      ),
    );
  }

  bool _matches(String text) {
    if (_searchQuery.trim().isEmpty) return true;
    return text.toLowerCase().contains(_searchQuery.trim().toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final state = widget.appState;
        final palette = state.palette;
        final materialLayout = state.morphe.materialSettingsLayout;
        final session = state.activeSession;

        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.embeddedInTab,
            centerTitle: true,
            title: const Text('Settings'),
          ),
          body: SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                10,
                16,
                state.liquidGlassNav ? 104 : 36,
              ),
              children: [
                if (materialLayout) ...[
                  TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search Settings, Browser, uBlock & Morphe...',
                      prefixIcon: Icon(Icons.search_rounded),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                  const SizedBox(height: 14),
                ],

                // --- PROMINENT MORPHE TWEAKS ENTRY (iOS badge style) ---
                if (_matches('Morphe Tweaks Boost patches undelete media swipe'))
                  Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      leading: const IosIconBadge(
                        icon: Icons.extension_rounded,
                        color: Color(0xFFBF5AF2),
                        size: 36,
                      ),
                      title: const Text(
                        'Morphe Tweaks',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: Text(
                        'All 48 Boost patches • media, archives, /r/all, /s/, Redgifs, refresh rate',
                        style: TextStyle(
                          color: palette.mutedText,
                          fontSize: 12.5,
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MorpheTweaksScreen(appState: state),
                        ),
                      ),
                    ),
                  ),

                // --- IN-APP BROWSER & UBLOCK ORIGIN SHIELD ---
                if (_matches(
                    'In-App Browser uBlock Origin Shield ad blocker tracker cosmetic filter list external default')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('In-App Browser & uBlock Shield'),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          secondary: Icon(
                            Icons.public_rounded,
                            color: _iconColor(),
                          ),
                          title: const Text('Use In-App Browser (default)'),
                          subtitle: Text(
                            state.useInAppBrowser
                                ? 'Opens links inside Athena with built-in uBlock Shield'
                                : 'Opens links in your system default browser',
                          ),
                          value: state.useInAppBrowser,
                          onChanged: state.setUseInAppBrowser,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const Icon(
                            Icons.shield_rounded,
                            color: Color(0xFF34C759),
                          ),
                          title: const Text('Athena uBlock Shield'),
                          subtitle: Text(
                            '${state.ublock.totalRulesCount} active EasyList / EasyPrivacy / uBO rules',
                          ),
                          value: state.ublockEnabled,
                          onChanged: state.setUBlockEnabled,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: Icon(Icons.auto_fix_high_rounded,
                              color: _iconColor()),
                          title: const Text('Cosmetic ad & banner hiding'),
                          subtitle: const Text(
                            'Injects uBO CSS selectors to collapse ad slots & sponsored boxes',
                          ),
                          value: state.ublockCosmeticFiltering,
                          onChanged: state.setUBlockCosmeticFiltering,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: Icon(Icons.cookie_outlined,
                              color: _iconColor()),
                          title: const Text('Block cookie & consent popups'),
                          value: state.ublockBlockAnnoyances,
                          onChanged: state.setUBlockBlockAnnoyances,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary:
                              Icon(Icons.link_off_rounded, color: _iconColor()),
                          title: const Text('Strip URL tracking parameters'),
                          subtitle: const Text(
                            'Removes utm_*, fbclid, gclid, igsh, si & similar trackers',
                          ),
                          value: state.ublockStripTrackingParams,
                          onChanged: state.setUBlockStripTrackingParams,
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: Icon(Icons.edit_note_rounded,
                              color: _iconColor()),
                          title: const Text('Custom uBlock filter rules'),
                          subtitle: Text(
                            state.ublockCustomRules.trim().isEmpty
                                ? 'Add custom ||domain^ or ##selector rules'
                                : '${state.ublockCustomRules.trim().split('\n').length} custom line(s)',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openCustomUBlockRulesDialog(context),
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: Icon(Icons.cloud_download_outlined,
                              color: _iconColor()),
                          title: const Text('Import remote uBO / EasyList URL'),
                          subtitle: Text(
                            state.ublockRemoteListUrl.isEmpty
                                ? 'Fetch any EasyList or uBlock Origin filter .txt URL'
                                : state.ublockRemoteListUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openRemoteFilterListDialog(context),
                        ),
                      ],
                    ),
                  ),
                ],

                // --- SPOOF CLIENT CONNECTION ---
                if (_matches(
                    'Reddit Connection Spoof Client OAuth RedReader account')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Reddit Connection'),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading:
                              Icon(Icons.vpn_key_rounded, color: _iconColor()),
                          title: const Text(
                            'Configure Spoof Client',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            session != null
                                ? 'Connected as u/${session.username} • ${state.spoofConfig.redirectUri}'
                                : 'Default auth: ${state.spoofConfig.redirectUri} (${state.spoofConfig.userAgent})',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SpoofClientSetupScreen(
                                appState: state,
                                isStandaloneSettings: true,
                              ),
                            ),
                          ),
                        ),
                        if (state.sessions.length > 1) ...[
                          const Divider(indent: 56),
                          ListTile(
                            leading: Icon(Icons.switch_account_rounded,
                                color: _iconColor()),
                            title: const Text('Switch Reddit Account'),
                            subtitle:
                                Text('${state.sessions.length} signed-in accounts'),
                            onTap: () => _showAccountSwitcher(context),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                // --- SWIPE GESTURES ---
                if (_matches('Swipe Gestures short long upvote downvote save hide')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Swipe Gestures'),
                  Card(
                    child: Column(
                      children: [
                        _swipeTile(
                          title: 'Right swipe (short)',
                          current: state.swipeRightShort,
                          onPicked: (a) => state.setSwipeAction(rightShort: a),
                        ),
                        const Divider(indent: 56),
                        _swipeTile(
                          title: 'Right swipe (long)',
                          current: state.swipeRightLong,
                          onPicked: (a) => state.setSwipeAction(rightLong: a),
                        ),
                        const Divider(indent: 56),
                        _swipeTile(
                          title: 'Left swipe (short)',
                          current: state.swipeLeftShort,
                          onPicked: (a) => state.setSwipeAction(leftShort: a),
                        ),
                        const Divider(indent: 56),
                        _swipeTile(
                          title: 'Left swipe (long)',
                          current: state.swipeLeftLong,
                          onPicked: (a) => state.setSwipeAction(leftLong: a),
                        ),
                      ],
                    ),
                  ),
                ],

                // --- APPEARANCE & THEME ENGINE ---
                if (_matches(
                    'Appearance Themes Liquid Glass Accent Midnight Black Outrun Compact Bold Hide Username Profile Privacy')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Appearance & Theme Engine'),
                  Card(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                          child: SizedBox(
                            height: 82,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: kAthenaThemes.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 10),
                              itemBuilder: (_, i) {
                                final theme = kAthenaThemes[i];
                                final selected = theme.id == state.themeId;
                                return GestureDetector(
                                  onTap: () => state.setTheme(theme.id),
                                  child: Container(
                                    width: 112,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: theme.card,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: selected
                                            ? theme.accent
                                            : theme.separator,
                                        width: selected ? 2.2 : 1,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            CircleAvatar(
                                              radius: 7,
                                              backgroundColor: theme.accent,
                                            ),
                                            const SizedBox(width: 5),
                                            CircleAvatar(
                                              radius: 7,
                                              backgroundColor:
                                                  theme.secondaryAccent,
                                            ),
                                            const Spacer(),
                                            if (selected)
                                              Icon(
                                                Icons.check_circle_rounded,
                                                size: 16,
                                                color: theme.accent,
                                              ),
                                          ],
                                        ),
                                        Text(
                                          theme.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: theme.text,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        const Divider(),
                        ListTile(
                          leading:
                              Icon(Icons.colorize_rounded, color: _iconColor()),
                          title: const Text('Custom accent color'),
                          subtitle: Text(
                            state.customAccentHex ?? 'Using theme default',
                          ),
                          trailing: CircleAvatar(
                            radius: 12,
                            backgroundColor: palette.accent,
                          ),
                          onTap: () => _openAccentColorDialog(context),
                        ),
                        const Divider(indent: 56),
                        // Comment Thread Color Theme selector (Rainbow / Ocean / Sunset / Monochrome)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Comment thread color theme',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: kCommentThreadThemes.map((ct) {
                                  final selected =
                                      ct.id == state.commentThreadThemeId;
                                  return ChoiceChip(
                                    selected: selected,
                                    onSelected: (_) =>
                                        state.setCommentThreadTheme(ct.id),
                                    label: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final col in ct.colors.take(4))
                                          Container(
                                            width: 4,
                                            height: 12,
                                            margin:
                                                const EdgeInsets.only(right: 2),
                                            decoration: BoxDecoration(
                                              color: col,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        const SizedBox(width: 5),
                                        Text(ct.name),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.blur_circular_rounded,
                            color: Color(0xFF5AC8FA),
                          ),
                          title: const Text('Floating Liquid Glass tab bar'),
                          subtitle: const Text(
                            'Off = classic docked iOS tab bar • On = floating glass pill',
                          ),
                          value: state.liquidGlassNav,
                          onChanged: state.setLiquidGlassNav,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.swap_vert_rounded,
                            color: Color(0xFF5E5CE6),
                          ),
                          title: const Text('Hide tab bar when scrolling'),
                          subtitle: const Text(
                            'Optional — off by default so the tab bar stays visible',
                          ),
                          value: state.autoHideBottomBar,
                          onChanged: state.setAutoHideBottomBar,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.view_headline_rounded,
                            color: Color(0xFF0A84FF),
                          ),
                          title: const Text('Compact post cards'),
                          subtitle: Text(
                            state.compactThumbnailOnLeft
                                ? 'Compact rows with left-side thumbnails'
                                : 'Compact rows with right-side thumbnails',
                          ),
                          value: state.compactPosts,
                          onChanged: state.setCompactPosts,
                        ),
                        if (state.compactPosts) ...[
                          const Divider(indent: 56),
                          SwitchListTile(
                            secondary: const IosIconBadge(
                              icon: Icons.photo_size_select_large_rounded,
                              color: Color(0xFF32ADE6),
                            ),
                            title: const Text('Thumbnails on left side'),
                            subtitle: const Text(
                              'Classic iOS compact layout puts thumbnails on the left',
                            ),
                            value: state.compactThumbnailOnLeft,
                            onChanged: state.setCompactThumbnailOnLeft,
                          ),
                        ],
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.format_bold_rounded,
                            color: Color(0xFFFF9F0A),
                          ),
                          title: const Text('Bold post titles'),
                          value: state.boldPostTitles,
                          onChanged: state.setBoldPostTitles,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.arrow_upward_rounded,
                            color: Color(0xFFFF6B35),
                          ),
                          title: const Text('Vote arrows use theme accent'),
                          value: state.voteArrowsUseAccent,
                          onChanged: state.setVoteArrowsUseAccent,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.visibility_off_rounded,
                            color: Color(0xFF8E8E93),
                          ),
                          title: const Text('Hide username'),
                          subtitle: const Text(
                            'Shows "Account" instead of your username in the tab bar and Account header',
                          ),
                          value: state.hideUsername,
                          onChanged: state.setHideUsername,
                        ),
                      ],
                    ),
                  ),
                ],

                // --- FEED, COMMENTS & FILTERS ---
                if (_matches(
                    'Filters NSFW Spoiler Pinned Comments Keywords Subreddits Users Video Autoplay Inline')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Feed, Comments & Content Filters'),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: Icon(Icons.smart_display_outlined,
                              color: _iconColor()),
                          title: const Text('Inline muted video previews'),
                          subtitle: Text(
                            'Autoplay in feed: ${state.inlineVideoAutoplay.label}',
                          ),
                          trailing: DropdownButton<InlineVideoAutoplay>(
                            value: state.inlineVideoAutoplay,
                            underline: const SizedBox.shrink(),
                            items: InlineVideoAutoplay.values
                                .map(
                                  (v) => DropdownMenuItem(
                                    value: v,
                                    child: Text(v.label),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) state.setInlineVideoAutoplay(v);
                            },
                          ),
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: Icon(Icons.visibility_off_outlined,
                              color: _iconColor()),
                          title: const Text('Blur NSFW media'),
                          value: state.blurNsfw,
                          onChanged: state.setBlurNsfw,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary:
                              Icon(Icons.blur_on_rounded, color: _iconColor()),
                          title: const Text('Blur Spoiler media'),
                          value: state.blurSpoilers,
                          onChanged: state.setBlurSpoilers,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: Icon(Icons.push_pin_outlined,
                              color: _iconColor()),
                          title: const Text('Auto-collapse pinned comments'),
                          value: state.collapsePinnedComments,
                          onChanged: state.setCollapsePinnedComments,
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: Icon(Icons.filter_list_rounded,
                              color: _iconColor()),
                          title: const Text('Content Filters'),
                          subtitle: Text(
                            '${state.filteredKeywords.length} keywords • '
                            '${state.filteredSubreddits.length} subreddits • '
                            '${state.filteredUsers.length} users',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => _openFiltersSheet(context),
                        ),
                      ],
                    ),
                  ),
                ],

                // --- CUSTOM JSON ENDPOINT ---
                if (_matches('Custom JSON Endpoint API JSONPath URL headers OpenAPI Swagger Auto Detect')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Custom JSON Endpoint'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            secondary:
                                Icon(Icons.api_rounded, color: _iconColor()),
                            title: const Text('Enable Custom JSON section'),
                            subtitle: const Text(
                              'Shows your configured JSON endpoint inside the profile Links tab',
                            ),
                            value: state.customApiEnabled,
                            onChanged: state.setCustomApiEnabled,
                          ),
                          const Divider(),
                          Text(
                            'AUTO-DETECT FROM OPENAPI / DOCS URL',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: palette.accent,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _customDetectUrlCtrl,
                                  textInputAction: TextInputAction.go,
                                  onSubmitted: (_) => _runOpenApiAutoDetect(),
                                  decoration: const InputDecoration(
                                    labelText: 'Docs or OpenAPI JSON URL',
                                    hintText: 'https://api.example.com/openapi.json',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonalIcon(
                                onPressed: _detectingOpenApi
                                    ? null
                                    : _runOpenApiAutoDetect,
                                icon: _detectingOpenApi
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.auto_fix_high_rounded,
                                        size: 17),
                                label: Text(
                                    _detectingOpenApi ? '...' : 'Detect'),
                              ),
                            ],
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: _openPasteOpenApiSpecDialog,
                              icon: const Icon(Icons.paste_rounded, size: 15),
                              label: const Text(
                                'Paste OpenAPI JSON / YAML directly',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          if (_detectOpenApiError != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _detectOpenApiError!,
                              style: const TextStyle(
                                color: Color(0xFFFF5A5F),
                                fontSize: 12,
                              ),
                            ),
                          ],
                          if (state.customApiDiscoveredEndpoints.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'DETECTED ENDPOINTS • ${state.customApiDocsTitle} (${state.customApiDiscoveredEndpoints.length})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                      color: palette.mutedText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Container(
                              constraints: const BoxConstraints(maxHeight: 280),
                              decoration: BoxDecoration(
                                color: palette.elevated.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: palette.separator.withValues(alpha: 0.6),
                                ),
                              ),
                              child: ListView.separated(
                                shrinkWrap: true,
                                itemCount:
                                    state.customApiDiscoveredEndpoints.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, idx) {
                                  final ep =
                                      state.customApiDiscoveredEndpoints[idx];
                                  return Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      10,
                                      8,
                                      6,
                                      8,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 5,
                                                vertical: 1.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: palette.accent
                                                    .withValues(alpha: 0.16),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                ep.method,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w800,
                                                  color: palette.accent,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                ep.path,
                                                style: const TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            Switch(
                                              value: ep.enabled,
                                              onChanged: (v) => state
                                                  .toggleDiscoveredApiEndpoint(
                                                idx,
                                                v,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (ep.summary.isNotEmpty)
                                          Text(
                                            ep.summary,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: palette.text,
                                            ),
                                          ),
                                        if (ep.description.isNotEmpty &&
                                            ep.description != ep.summary)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 2),
                                            child: Text(
                                              ep.description,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: palette.mutedText,
                                              ),
                                            ),
                                          ),
                                        if (ep.parameters.isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 4),
                                            child: Text(
                                              'Params: ${ep.parameters.join(', ')}',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: palette.mutedText,
                                              ),
                                            ),
                                          ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          children: [
                                            ActionChip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: const Text(
                                                'Use as Profile',
                                                style: TextStyle(fontSize: 11),
                                              ),
                                              onPressed: () async {
                                                final tpl = ep.toAthenaTemplate(
                                                  includeOffsetIfPresent: false,
                                                );
                                                _customProfileTplCtrl.text =
                                                    tpl;
                                                await state
                                                    .setCustomApiProfileTemplate(
                                                  tpl,
                                                );
                                                if (!ep.enabled) {
                                                  await state
                                                      .toggleDiscoveredApiEndpoint(
                                                    idx,
                                                    true,
                                                  );
                                                }
                                              },
                                            ),
                                            ActionChip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: const Text(
                                                'Use as Posts',
                                                style: TextStyle(fontSize: 11),
                                              ),
                                              onPressed: () async {
                                                final tpl = ep.toAthenaTemplate(
                                                  includeOffsetIfPresent: true,
                                                );
                                                _customPostsTplCtrl.text = tpl;
                                                await state
                                                    .setCustomApiPostsTemplate(
                                                  tpl,
                                                );
                                                if (!ep.enabled) {
                                                  await state
                                                      .toggleDiscoveredApiEndpoint(
                                                    idx,
                                                    true,
                                                  );
                                                }
                                              },
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          const Divider(),
                          _jsonField(
                            controller: _customBaseUrlCtrl,
                            label: 'Base URL',
                            hint: 'https://example.com',
                            onSaved: state.setCustomApiBaseUrl,
                          ),
                          _jsonField(
                            controller: _customProfileTplCtrl,
                            label: 'Profile Path Template',
                            hint: '/api/user/{id}',
                            onSaved: state.setCustomApiProfileTemplate,
                          ),
                          _jsonField(
                            controller: _customPostsTplCtrl,
                            label: 'Posts Path Template',
                            hint: '/api/user/{id}/items?offset={offset}',
                            onSaved: state.setCustomApiPostsTemplate,
                          ),
                          _jsonField(
                            controller: _customHeadersCtrl,
                            label: 'Extra Headers (JSON or Key: Value lines)',
                            hint: 'Accept: application/json',
                            onSaved: state.setCustomApiHeadersJson,
                            maxLines: 2,
                          ),
                          _jsonField(
                            controller: _customNamePathCtrl,
                            label: 'Display Name JSONPath',
                            hint: r'$.name',
                            onSaved: state.setCustomApiNamePath,
                          ),
                          _jsonField(
                            controller: _customAvatarPathCtrl,
                            label: 'Avatar JSONPath',
                            hint: r'$.avatar',
                            onSaved: state.setCustomApiAvatarPath,
                          ),
                          _jsonField(
                            controller: _customHeaderPathCtrl,
                            label: 'Header JSONPath',
                            hint: r'$.header',
                            onSaved: state.setCustomApiHeaderPath,
                          ),
                          _jsonField(
                            controller: _customPostsArrayPathCtrl,
                            label: 'Posts Array JSONPath',
                            hint: r'$.posts',
                            onSaved: state.setCustomApiPostsArrayPath,
                          ),
                          _jsonField(
                            controller: _customMediaArrayPathCtrl,
                            label: 'Media Array JSONPath (per post)',
                            hint: r'$.media',
                            onSaved: state.setCustomApiMediaArrayPath,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _clearAllCustomApiSettings,
                                icon: const Icon(
                                  Icons.delete_sweep_outlined,
                                  size: 18,
                                ),
                                label: const Text('Clear'),
                              ),
                              const SizedBox(width: 10),
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  await _saveAllCustomApiFields();
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Custom JSON endpoint settings saved.',
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.save_rounded, size: 18),
                                label: const Text('Save Endpoint'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                // --- BACKUP & ABOUT ---
                if (_matches('Backup Export About Athena version Update Updates GitHub Check')) ...[
                  const SizedBox(height: 16),
                  _sectionLabel('Backup & About'),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const IosIconBadge(
                            icon: Icons.system_update_rounded,
                            color: Color(0xFF34C759),
                          ),
                          title: const Text('Check for Updates'),
                          subtitle: Text(
                            state.availableUpdate != null
                                ? 'Update available: ${state.availableUpdate!.tagName} (tap to update)'
                                : 'Installed: v${UpdateCheckerService.currentVersion} • Checks GitHub releases',
                          ),
                          trailing: _checkingUpdates
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : state.availableUpdate != null
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.accent
                                            .withValues(alpha: 0.18),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        state.availableUpdate!.tagName,
                                        style: TextStyle(
                                          color: palette.accent,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    )
                                  : const Icon(Icons.chevron_right_rounded),
                          onTap: _checkForUpdatesManually,
                        ),
                        const Divider(indent: 56),
                        SwitchListTile(
                          secondary: const IosIconBadge(
                            icon: Icons.notifications_active_outlined,
                            color: Color(0xFF0A84FF),
                          ),
                          title: const Text('Automatically check for updates'),
                          subtitle: const Text(
                            'Prompts when a newer Athena release is published on GitHub',
                          ),
                          value: state.autoCheckUpdates,
                          onChanged: state.setAutoCheckUpdates,
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: Icon(Icons.backup_outlined,
                              color: _iconColor()),
                          title: const Text('Copy Settings Backup JSON'),
                          subtitle: const Text(
                            'Copies Athena, Spoof Client, uBlock & Morphe settings',
                          ),
                          onTap: () async {
                            await Clipboard.setData(
                              ClipboardData(text: state.exportSettingsJson()),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Settings backup JSON copied.'),
                              ),
                            );
                          },
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/icon/athena_icon.png',
                              width: 34,
                              height: 34,
                            ),
                          ),
                          title: const Text(
                            'Athena for Reddit',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: const Text(
                            'v${UpdateCheckerService.currentVersion} • Spoof Client OAuth • uBlock Shield Browser • Wayback & Native Removal Scanner • 48 Morphe Tweaks',
                          ),
                        ),
                        const Divider(indent: 56),
                        ListTile(
                          leading: Icon(Icons.favorite_outline_rounded,
                              color: _iconColor()),
                          title: const Text('Credits'),
                          subtitle: const Text(
                            'Design & feature acknowledgements',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Credits'),
                              content: const Text(
                                'Athena is an independent Android Reddit client built with Flutter.\n\n'
                                '• Inspired by the craft and UX of Apollo for Reddit, Apollo-Reborn, and Artemis.\n'
                                '• Morphe Tweaks & Spoof Client architecture ported from brealorg/breal-morphe-patches and Patcheddit.\n'
                                '• Archive lookups powered by Arctic Shift, PullPush, and the Internet Archive Wayback Machine.\n'
                                '• In-App Browser filter rules compatible with uBlock Origin / EasyList syntax.',
                                style: TextStyle(height: 1.45),
                              ),
                              actions: [
                                FilledButton(
                                  onPressed: () => Navigator.of(ctx).pop(),
                                  child: const Text('Close'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _swipeTile({
    required String title,
    required SwipeAction current,
    required ValueChanged<SwipeAction> onPicked,
  }) {
    return ListTile(
      leading: Icon(current.icon, color: current.color),
      title: Text(title),
      subtitle: Text(current.label),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        final chosen = await showDialog<SwipeAction>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text(title),
            children: SwipeAction.values
                .where(
                  (a) => a != SwipeAction.reply && a != SwipeAction.collapse,
                )
                .map(
                  (a) => ListTile(
                    leading: Icon(a.icon, color: a.color),
                    title: Text(a.label),
                    trailing: a == current
                        ? Icon(Icons.check_rounded,
                            color: widget.appState.palette.accent)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(a),
                  ),
                )
                .toList(),
          ),
        );
        if (chosen != null) onPicked(chosen);
      },
    );
  }

  Widget _sectionLabel(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          color: widget.appState.palette.accent,
        ),
      ),
    );
  }

  Future<void> _openAccentColorDialog(BuildContext context) async {
    const presets = [
      ('Athena Gold', '#F2B649'),
      ('Sapphire Blue', '#3B9EFF'),
      ('Aegean Mint', '#2CD4BF'),
      ('Neon Coral', '#FF5E7E'),
      ('Electric Violet', '#8E7CFF'),
      ('Emerald', '#34C759'),
    ];
    final hexCtrl =
        TextEditingController(text: widget.appState.customAccentHex ?? '');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Accent Color'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: presets
                  .map(
                    (p) => GestureDetector(
                      onTap: () {
                        widget.appState.setCustomAccentHex(p.$2);
                        Navigator.of(ctx).pop();
                      },
                      child: Chip(
                        avatar: CircleAvatar(
                          backgroundColor: Color(
                            0xFF000000 |
                                int.parse(p.$2.replaceFirst('#', ''), radix: 16),
                          ),
                        ),
                        label: Text(p.$1),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: hexCtrl,
              decoration: const InputDecoration(
                labelText: 'Custom Hex (#RRGGBB)',
                hintText: '#F2B649',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              widget.appState.setCustomAccentHex(null);
              Navigator.of(ctx).pop();
            },
            child: const Text('Reset'),
          ),
          FilledButton(
            onPressed: () {
              widget.appState.setCustomAccentHex(hexCtrl.text.trim());
              Navigator.of(ctx).pop();
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  Future<void> _openCustomUBlockRulesDialog(BuildContext context) async {
    final ctrl = TextEditingController(text: widget.appState.ublockCustomRules);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom uBlock Rules'),
        content: TextField(
          controller: ctrl,
          maxLines: 9,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: const InputDecoration(
            hintText: '||ads.example.com^\n@@||trusted.example.com^\n##.annoying-banner',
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
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _openRemoteFilterListDialog(BuildContext context) async {
    final ctrl = TextEditingController(
      text: widget.appState.ublockRemoteListUrl.isEmpty
          ? 'https://easylist.to/easylist/easylist.txt'
          : widget.appState.ublockRemoteListUrl,
    );
    bool importing = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Import uBlock / EasyList URL'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                  labelText: 'Filter List URL (.txt)',
                  hintText: 'https://easylist.to/easylist/easylist.txt',
                ),
              ),
              if (importing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: importing ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: importing
                  ? null
                  : () async {
                      setDialogState(() => importing = true);
                      try {
                        final total = await widget.appState
                            .importRemoteUBlockFilterList(ctrl.text);
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        if (!mounted) return;
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(
                            content:
                                Text('Imported! $total active uBlock rules.'),
                          ),
                        );
                      } catch (e) {
                        setDialogState(() => importing = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(content: Text('Import failed: $e')),
                          );
                        }
                      }
                    },
              child: const Text('Import'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAccountSwitcher(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Switch Account',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            ...widget.appState.sessions.map(
              (s) => ListTile(
                leading: const Icon(Icons.account_circle_rounded),
                title: Text('u/${s.username}'),
                trailing:
                    widget.appState.activeSession?.username == s.username
                        ? Icon(Icons.check_rounded,
                            color: widget.appState.palette.accent)
                        : null,
                onTap: () {
                  widget.appState.switchAccount(s.username);
                  Navigator.of(ctx).pop();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openFiltersSheet(BuildContext context) {
    final kwCtrl = TextEditingController();
    final subCtrl = TextEditingController();
    final userCtrl = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => AnimatedBuilder(
        animation: widget.appState,
        builder: (_, _) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Content Filters',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: kwCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Filter keyword',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        widget.appState.addFilteredKeyword(kwCtrl.text);
                        kwCtrl.clear();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: widget.appState.filteredKeywords
                      .map(
                        (k) => Chip(
                          label: Text(k),
                          onDeleted: () =>
                              widget.appState.removeFilteredKeyword(k),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: subCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Filter subreddit',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        widget.appState.addFilteredSubreddit(subCtrl.text);
                        subCtrl.clear();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: widget.appState.filteredSubreddits
                      .map(
                        (s) => Chip(
                          label: Text('r/$s'),
                          onDeleted: () =>
                              widget.appState.removeFilteredSubreddit(s),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Filter user (u/username)',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        widget.appState.addFilteredUser(userCtrl.text);
                        userCtrl.clear();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: widget.appState.filteredUsers
                      .map(
                        (u) => Chip(
                          label: Text('u/$u'),
                          onDeleted: () =>
                              widget.appState.removeFilteredUser(u),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
