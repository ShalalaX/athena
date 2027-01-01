import 'package:flutter/material.dart';

import '../models/morphe_settings.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import 'spoof_client_setup_screen.dart';

/// Dedicated "Morphe Tweaks" settings page implementing every Boost for Reddit
/// patch from `brealorg/breal-morphe-patches` (v1.4.123, 48 Boost patches).
class MorpheTweaksScreen extends StatefulWidget {
  final AppState appState;

  const MorpheTweaksScreen({super.key, required this.appState});

  @override
  State<MorpheTweaksScreen> createState() => _MorpheTweaksScreenState();
}

class _MorpheTweaksScreenState extends State<MorpheTweaksScreen> {
  String _search = '';

  bool _matches(String title, String subtitle) {
    if (_search.trim().isEmpty) return true;
    final q = _search.trim().toLowerCase();
    return title.toLowerCase().contains(q) ||
        subtitle.toLowerCase().contains(q);
  }

  Color _iconColor() {
    final p = widget.appState.palette;
    return widget.appState.morphe.themeSettingsIcons ? p.accent : p.mutedText;
  }

  void _update(MorpheTweaksSettings next) {
    widget.appState.updateMorphe(next);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final m = widget.appState.morphe;
        final palette = widget.appState.palette;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Morphe Tweaks'),
            actions: [
              IconButton(
                tooltip: 'All 48 Boost patches',
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: () => _openPatchCatalogSheet(context),
              ),
              IconButton(
                tooltip: 'Reset to Morphe defaults',
                icon: const Icon(Icons.restart_alt_rounded),
                onPressed: () async {
                  await widget.appState
                      .updateMorphe(const MorpheTweaksSettings());
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Morphe Tweaks reset to defaults.'),
                    ),
                  );
                },
              ),
            ],
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
              children: [
                TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search Morphe Tweaks...',
                    prefixIcon: Icon(Icons.search_rounded),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: palette.accent.withValues(alpha: 0.16),
                      child: Icon(Icons.extension_rounded, color: palette.accent),
                    ),
                    title: const Text(
                      'Boost for Reddit Morphe Bundle (48/48)',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Ported from brealorg/breal-morphe-patches v1.4.123. Tap to inspect every patch.',
                      style: TextStyle(color: palette.mutedText, fontSize: 12.5),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openPatchCatalogSheet(context),
                  ),
                ),

                // --- MEDIA PREVIEWS ---
                _buildCategoryHeader('Media previews'),
                if (_matches('Enable inline media previews', 'Giphy static comments'))
                  SwitchListTile(
                    secondary: Icon(Icons.photo_library_outlined, color: _iconColor()),
                    title: const Text('Enable inline media previews'),
                    subtitle: const Text(
                      'Show Giphy and direct static image previews directly in comments.',
                    ),
                    value: m.inlineMediaPreviewsEnabled,
                    onChanged: (v) => _update(m.copyWith(inlineMediaPreviewsEnabled: v)),
                  ),
                if (_matches('Preview size', m.inlinePreviewSize.label))
                  ListTile(
                    leading: Icon(Icons.aspect_ratio_rounded, color: _iconColor()),
                    title: const Text('Preview size'),
                    subtitle: Text(m.inlinePreviewSize.label),
                    onTap: () => _pickEnum<InlinePreviewSize>(
                      title: 'Preview size',
                      values: InlinePreviewSize.values,
                      current: m.inlinePreviewSize,
                      labelOf: (e) => e.label,
                      onSelected: (v) => _update(m.copyWith(inlinePreviewSize: v)),
                    ),
                  ),
                if (_matches('Preview alignment', m.inlinePreviewAlignment.label))
                  ListTile(
                    leading: Icon(Icons.format_align_center_rounded, color: _iconColor()),
                    title: const Text('Preview alignment'),
                    subtitle: Text(m.inlinePreviewAlignment.label),
                    onTap: () => _pickEnum<InlinePreviewAlignment>(
                      title: 'Preview alignment',
                      values: InlinePreviewAlignment.values,
                      current: m.inlinePreviewAlignment,
                      labelOf: (e) => e.label,
                      onSelected: (v) =>
                          _update(m.copyWith(inlinePreviewAlignment: v)),
                    ),
                  ),
                if (_matches('Show source text with preview', 'original link text'))
                  SwitchListTile(
                    secondary: Icon(Icons.link_rounded, color: _iconColor()),
                    title: const Text('Show source text with preview'),
                    subtitle: const Text(
                      'Keep the original link text visible alongside inline comment previews.',
                    ),
                    value: m.inlinePreviewShowSourceText,
                    onChanged: (v) =>
                        _update(m.copyWith(inlinePreviewShowSourceText: v)),
                  ),
                if (_matches('Animate media in gallery previews', 'GIF video gallery'))
                  SwitchListTile(
                    secondary: Icon(Icons.animation_rounded, color: _iconColor()),
                    title: const Text('Animate media in gallery previews'),
                    subtitle: const Text(
                      'Play GIFs and animated items inside Reddit gallery previews.',
                    ),
                    value: m.animateGalleryPreviews,
                    onChanged: (v) => _update(m.copyWith(animateGalleryPreviews: v)),
                  ),

                // --- IMAGE & VIDEO VIEWER ---
                _buildCategoryHeader('Image & video viewer'),
                if (_matches('Swipe image away faster', 'dismiss sensitivity flick'))
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.swipe_vertical_rounded,
                                  size: 20, color: _iconColor()),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Swipe image away faster (${m.imageDismissSensitivity})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${ImageDismissTuningHelper.describeMode(m.imageDismissSensitivity)}. '
                            'Default 100 = quick flicks + 10% drag; 50 = 15% drag + flick; 12 = original Boost.',
                            style: TextStyle(fontSize: 12.5, color: palette.mutedText),
                          ),
                          Slider(
                            min: 12,
                            max: 100,
                            divisions: 88,
                            value: m.imageDismissSensitivity.toDouble(),
                            label: '${m.imageDismissSensitivity}',
                            onChanged: (v) => _update(
                              m.copyWith(imageDismissSensitivity: v.round()),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_matches('Video rewind back-buffer', '30 seconds rewind'))
                  SwitchListTile(
                    secondary: Icon(Icons.replay_30_rounded, color: _iconColor()),
                    title: const Text('Video rewind back-buffer (30s)'),
                    subtitle: const Text(
                      'Keep the last 30 seconds buffered so rewinding plays immediately.',
                    ),
                    value: m.videoRewindBackBuffer,
                    onChanged: (v) => _update(m.copyWith(videoRewindBackBuffer: v)),
                  ),
                if (_matches('Fix missing audio in video downloads', 'v.redd.it DASH'))
                  SwitchListTile(
                    secondary: Icon(Icons.audiotrack_rounded, color: _iconColor()),
                    title: const Text('Fix missing audio in video downloads'),
                    subtitle: const Text(
                      'Parse v.redd.it DASHPlaylist.mpd to download matching audio & video streams.',
                    ),
                    value: m.fixVideoDownloadAudio,
                    onChanged: (v) => _update(m.copyWith(fixVideoDownloadAudio: v)),
                  ),
                if (_matches('Download completed notification visibility', 'quiet progress'))
                  SwitchListTile(
                    secondary: Icon(Icons.notifications_active_outlined, color: _iconColor()),
                    title: const Text('Visible download completed notifications'),
                    subtitle: const Text(
                      'Show a visible notification when downloads finish while keeping progress quiet.',
                    ),
                    value: m.visibleDownloadCompleteNotification,
                    onChanged: (v) => _update(
                      m.copyWith(visibleDownloadCompleteNotification: v),
                    ),
                  ),

                // --- OPEN BEHAVIOR & LINKS ---
                _buildCategoryHeader('Open behavior & links'),
                if (_matches('Direct Reddit GIF tap action', m.directRedditGifTapAction.label))
                  ListTile(
                    leading: Icon(Icons.gif_box_outlined, color: _iconColor()),
                    title: const Text('Direct Reddit GIF tap action'),
                    subtitle: Text(m.directRedditGifTapAction.label),
                    onTap: () => _pickEnum<MediaTapAction>(
                      title: 'Direct Reddit GIF tap action',
                      values: MediaTapAction.values,
                      current: m.directRedditGifTapAction,
                      labelOf: (e) => e.label,
                      onSelected: (v) =>
                          _update(m.copyWith(directRedditGifTapAction: v)),
                    ),
                  ),
                if (_matches('Giphy preview tap action', m.giphyPreviewTapAction.label))
                  ListTile(
                    leading: Icon(Icons.movie_outlined, color: _iconColor()),
                    title: const Text('Giphy preview tap action'),
                    subtitle: Text(m.giphyPreviewTapAction.label),
                    onTap: () => _pickEnum<MediaTapAction>(
                      title: 'Giphy preview tap action',
                      values: MediaTapAction.values,
                      current: m.giphyPreviewTapAction,
                      labelOf: (e) => e.label,
                      onSelected: (v) =>
                          _update(m.copyWith(giphyPreviewTapAction: v)),
                    ),
                  ),
                if (_matches('Static preview tap action', m.staticPreviewTapAction.label))
                  ListTile(
                    leading: Icon(Icons.image_outlined, color: _iconColor()),
                    title: const Text('Static preview tap action'),
                    subtitle: Text(m.staticPreviewTapAction.label),
                    onTap: () => _pickEnum<MediaTapAction>(
                      title: 'Static preview tap action',
                      values: MediaTapAction.values,
                      current: m.staticPreviewTapAction,
                      labelOf: (e) => e.label,
                      onSelected: (v) =>
                          _update(m.copyWith(staticPreviewTapAction: v)),
                    ),
                  ),
                if (_matches('Open i.redd.it image links in-app', 'image viewer'))
                  SwitchListTile(
                    secondary: Icon(Icons.open_in_full_rounded, color: _iconColor()),
                    title: const Text('Open Reddit image links in-app'),
                    subtitle: const Text(
                      'Open i.redd.it links directly in Athena\'s image viewer.',
                    ),
                    value: m.openRedditImageLinksInApp,
                    onChanged: (v) =>
                        _update(m.copyWith(openRedditImageLinksInApp: v)),
                  ),
                if (_matches('YouTube playback external fallback', 'youtube'))
                  SwitchListTile(
                    secondary: Icon(Icons.smart_display_outlined, color: _iconColor()),
                    title: const Text('YouTube external playback fallback'),
                    subtitle: const Text(
                      'Open original YouTube links externally instead of failing in an embedded player.',
                    ),
                    value: m.youtubePlaybackExternalFallback,
                    onChanged: (v) =>
                        _update(m.copyWith(youtubePlaybackExternalFallback: v)),
                  ),
                if (_matches('Fix /s/ share links', 'resolve share links'))
                  SwitchListTile(
                    secondary: Icon(Icons.shortcut_rounded, color: _iconColor()),
                    title: const Text('Fix /s/ share links'),
                    subtitle: const Text(
                      'Resolve Reddit /s/ share URLs to their target post automatically.',
                    ),
                    value: m.resolveSLinks,
                    onChanged: (v) => _update(m.copyWith(resolveSLinks: v)),
                  ),
                if (_matches('Add archive links to context menu', 'Wayback Machine Archive.is'))
                  SwitchListTile(
                    secondary: Icon(Icons.archive_outlined, color: _iconColor()),
                    title: const Text('Archive links in context menu'),
                    subtitle: const Text(
                      'Add "Open with Wayback Machine" and "Open with Archive.is" to link menus.',
                    ),
                    value: m.archiveLinksInContextMenu,
                    onChanged: (v) =>
                        _update(m.copyWith(archiveLinksInContextMenu: v)),
                  ),

                // --- MEDIA UPLOADS & COMPOSER ---
                _buildCategoryHeader('Media uploads & composer'),
                if (_matches('Image hosting', 'Imgur ImgBB API key upload'))
                  ListTile(
                    leading: Icon(Icons.cloud_upload_outlined, color: _iconColor()),
                    title: const Text('Image hosting'),
                    subtitle: Text(
                      'Comments & text posts: ${m.commentImageHost.label}',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openImageHostingDialog(context, m),
                  ),
                if (_matches('Restore GIF URL insertion', 'insert GIF URL'))
                  SwitchListTile(
                    secondary: Icon(Icons.add_link_rounded, color: _iconColor()),
                    title: const Text('Restore GIF URL insertion'),
                    subtitle: const Text(
                      'Add an "Insert GIF from URL" button to the composer toolbar.',
                    ),
                    value: m.restoreGifUrlInsertion,
                    onChanged: (v) => _update(m.copyWith(restoreGifUrlInsertion: v)),
                  ),
                if (_matches('Support keyboard GIF insertion', 'Gboard IME'))
                  SwitchListTile(
                    secondary: Icon(Icons.keyboard_outlined, color: _iconColor()),
                    title: const Text('Support keyboard GIF insertion'),
                    subtitle: const Text(
                      'Insert GIFs & images directly from Android keyboards (Gboard).',
                    ),
                    value: m.supportKeyboardGifInsertion,
                    onChanged: (v) =>
                        _update(m.copyWith(supportKeyboardGifInsertion: v)),
                  ),

                // --- FEED & DISCOVERY ---
                _buildCategoryHeader('Feed & discovery'),
                if (_matches('Fix /r/all', '.json endpoint'))
                  SwitchListTile(
                    secondary: Icon(Icons.public_rounded, color: _iconColor()),
                    title: const Text('Fix /r/all (.json endpoint)'),
                    subtitle: const Text(
                      'Load /r/all through Reddit\'s .json endpoint so posts always appear.',
                    ),
                    value: m.fixRAllJsonEndpoint,
                    onChanged: (v) => _update(m.copyWith(fixRAllJsonEndpoint: v)),
                  ),
                if (_matches('Auto-load next page after filtered results', 'filtered'))
                  SwitchListTile(
                    secondary: Icon(Icons.filter_alt_outlined, color: _iconColor()),
                    title: const Text('Auto-load next page after filtered results'),
                    subtitle: const Text(
                      'Automatically fetch the next page when content filters hide all posts.',
                    ),
                    value: m.autoLoadNextPageAfterFiltered,
                    onChanged: (v) =>
                        _update(m.copyWith(autoLoadNextPageAfterFiltered: v)),
                  ),
                if (_matches('Show end of feed', 'refresh footer'))
                  SwitchListTile(
                    secondary: Icon(Icons.vertical_align_bottom_rounded, color: _iconColor()),
                    title: const Text('Show end of feed footer'),
                    subtitle: const Text(
                      'Display an "End of feed" row with a Refresh button at the bottom.',
                    ),
                    value: m.showEndOfFeedFooter,
                    onChanged: (v) => _update(m.copyWith(showEndOfFeedFooter: v)),
                  ),
                if (_matches('Fix Random subreddit', 'active non-NSFW'))
                  SwitchListTile(
                    secondary: Icon(Icons.shuffle_rounded, color: _iconColor()),
                    title: const Text('Fix Random subreddit'),
                    subtitle: const Text(
                      'Pick an active, non-NSFW subreddit via seeded Reddit search.',
                    ),
                    value: m.fixRandomSubreddit,
                    onChanged: (v) => _update(m.copyWith(fixRandomSubreddit: v)),
                  ),
                if (_matches('Show active subreddits in Search', 'default discovery'))
                  SwitchListTile(
                    secondary: Icon(Icons.explore_outlined, color: _iconColor()),
                    title: const Text('Show active subreddits in Search'),
                    subtitle: const Text(
                      'Open Search directly onto a list of active communities.',
                    ),
                    value: m.searchDefaultDiscovery,
                    onChanged: (v) =>
                        _update(m.copyWith(searchDefaultDiscovery: v)),
                  ),
                if (_matches('Open keyboard when entering Search', 'focus search field'))
                  SwitchListTile(
                    secondary: Icon(Icons.search_rounded, color: _iconColor()),
                    title: const Text('Open keyboard when entering Search'),
                    subtitle: const Text(
                      'Focus the search field and pop up the keyboard immediately.',
                    ),
                    value: m.searchOpenKeyboardOnEntry,
                    onChanged: (v) =>
                        _update(m.copyWith(searchOpenKeyboardOnEntry: v)),
                  ),
                if (_matches('Restore Trending Today', 'sidebar trending limit'))
                  SwitchListTile(
                    secondary: Icon(Icons.trending_up_rounded, color: _iconColor()),
                    title: const Text('Restore Trending Today'),
                    subtitle: Text(
                      'Show Trending Today (limit: ${m.sidebarTrendingLimit} communities) with hot fallback.',
                    ),
                    value: m.restoreSidebarTrending,
                    onChanged: (v) =>
                        _update(m.copyWith(restoreSidebarTrending: v)),
                  ),

                // --- COMMENTS & FORMATTING ---
                _buildCategoryHeader('Comments & media APIs'),
                if (_matches('Fix code block rendering', 'parentheses URLs markdown'))
                  SwitchListTile(
                    secondary: Icon(Icons.code_rounded, color: _iconColor()),
                    title: const Text('Fix code blocks & parenthesized URLs'),
                    subtitle: const Text(
                      'Repair fenced code blocks and links whose URLs contain parentheses.',
                    ),
                    value: m.fixCodeBlockRendering,
                    onChanged: (v) => _update(m.copyWith(fixCodeBlockRendering: v)),
                  ),
                if (_matches('Clean comments toolbar', 'Lemmy-style duplicate title'))
                  SwitchListTile(
                    secondary: Icon(Icons.view_agenda_outlined, color: _iconColor()),
                    title: const Text('Clean comments toolbar'),
                    subtitle: const Text(
                      'Remove duplicate title above comments, keeping sort label clean.',
                    ),
                    value: m.cleanCommentsToolbar,
                    onChanged: (v) => _update(m.copyWith(cleanCommentsToolbar: v)),
                  ),
                if (_matches('Readable flair labels', 'WCAG contrast black white'))
                  SwitchListTile(
                    secondary: Icon(Icons.contrast_rounded, color: _iconColor()),
                    title: const Text('Readable flair labels'),
                    subtitle: const Text(
                      'Auto-adjust flair text to black/white when contrast is below 3:1.',
                    ),
                    value: m.readableFlairContrast,
                    onChanged: (v) => _update(m.copyWith(readableFlairContrast: v)),
                  ),
                if (_matches('Fix Redgifs API', 'fresh temporary token'))
                  SwitchListTile(
                    secondary: Icon(Icons.video_library_outlined, color: _iconColor()),
                    title: const Text('Fix Redgifs API'),
                    subtitle: const Text(
                      'Fetch a fresh temporary Redgifs v2 token so Redgifs videos play.',
                    ),
                    value: m.fixRedgifsApi,
                    onChanged: (v) => _update(m.copyWith(fixRedgifsApi: v)),
                  ),
                if (_matches('Fix slow Giphy loading', 'direct MP4'))
                  SwitchListTile(
                    secondary: Icon(Icons.speed_rounded, color: _iconColor()),
                    title: const Text('Fast Giphy MP4 loading'),
                    subtitle: const Text(
                      'Load Giphy posts directly via MP4 instead of waiting for Giphy API.',
                    ),
                    value: m.fastGiphyMp4Loading,
                    onChanged: (v) => _update(m.copyWith(fastGiphyMp4Loading: v)),
                  ),

                // --- NAVIGATION & DISPLAY ---
                _buildCategoryHeader('Navigation & display'),
                if (_matches('Prefer high refresh rate', '120Hz adaptive display'))
                  SwitchListTile(
                    secondary: Icon(Icons.bolt_rounded, color: _iconColor()),
                    title: const Text('Prefer high refresh rate'),
                    subtitle: const Text(
                      'Request the highest display refresh rate on adaptive Android screens.',
                    ),
                    value: m.preferHighRefreshRate,
                    onChanged: (v) => _update(m.copyWith(preferHighRefreshRate: v)),
                  ),
                if (_matches('Standardize 5-tab bottom navigation', 'Home Search Subs Inbox Profile'))
                  SwitchListTile(
                    secondary: Icon(Icons.space_dashboard_outlined, color: _iconColor()),
                    title: const Text('Standardize 5-tab bottom navigation'),
                    subtitle: const Text(
                      'Keep Home, Search, Subscriptions, Inbox & Profile consistent everywhere.',
                    ),
                    value: m.standardizeBottomNavigation,
                    onChanged: (v) =>
                        _update(m.copyWith(standardizeBottomNavigation: v)),
                  ),
                if (_matches('Anchor Snackbars above bottom navigation', 'snackbar'))
                  SwitchListTile(
                    secondary: Icon(Icons.subtitles_outlined, color: _iconColor()),
                    title: const Text('Anchor Snackbars above bottom nav'),
                    subtitle: const Text(
                      'Keep Snackbars clear of the bottom navigation bar.',
                    ),
                    value: m.anchorSnackbarsAboveNav,
                    onChanged: (v) =>
                        _update(m.copyWith(anchorSnackbarsAboveNav: v)),
                  ),
                if (_matches('FAB nested scroll & nav clearance', 'floating action button'))
                  SwitchListTile(
                    secondary: Icon(Icons.smart_button_rounded, color: _iconColor()),
                    title: const Text('FAB nested scroll & nav clearance'),
                    subtitle: const Text(
                      'Hide/show FAB with scroll and keep it clear of bottom navigation.',
                    ),
                    value: m.fabNestedScrollClearance,
                    onChanged: (v) =>
                        _update(m.copyWith(fabNestedScrollClearance: v)),
                  ),
                if (_matches('Remove obsolete profile tabs', 'Gilded Friends'))
                  SwitchListTile(
                    secondary: Icon(Icons.person_remove_outlined, color: _iconColor()),
                    title: const Text('Remove obsolete profile tabs'),
                    subtitle: const Text(
                      'Hide Reddit\'s legacy Gilded and Friends tabs on user profiles.',
                    ),
                    value: m.removeObsoleteProfileTabs,
                    onChanged: (v) =>
                        _update(m.copyWith(removeObsoleteProfileTabs: v)),
                  ),
                if (_matches('Theme settings icons', 'accent color'))
                  SwitchListTile(
                    secondary: Icon(Icons.palette_outlined, color: _iconColor()),
                    title: const Text('Theme settings icons'),
                    subtitle: const Text(
                      'Tint settings icons to match Athena\'s active theme accent.',
                    ),
                    value: m.themeSettingsIcons,
                    onChanged: (v) => _update(m.copyWith(themeSettingsIcons: v)),
                  ),
                if (_matches('Material settings', 'task-based searchable classic'))
                  SwitchListTile(
                    secondary: Icon(Icons.tune_rounded, color: _iconColor()),
                    title: const Text('Material settings layout'),
                    subtitle: const Text(
                      'Use Morphe\'s modern searchable Settings layout (off = classic).',
                    ),
                    value: m.materialSettingsLayout,
                    onChanged: (v) =>
                        _update(m.copyWith(materialSettingsLayout: v)),
                  ),

                // --- RECOVERY & ARCHIVES (OPT-IN OFF BY DEFAULT) ---
                _buildCategoryHeader('Recovery & archives (opt-in)'),
                if (_matches('Automatically undelete Reddit content', 'Arctic Shift Wayback'))
                  SwitchListTile(
                    secondary: Icon(Icons.restore_page_outlined, color: _iconColor()),
                    title: const Text('Automatically undelete Reddit content'),
                    subtitle: const Text(
                      'Restore removed posts & comments from Arctic Shift and Wayback Machine. '
                      'Sends removed post/comment IDs to third-party archives. Off by default.',
                    ),
                    value: m.autoUndeleteRedditContent,
                    onChanged: (v) =>
                        _update(m.copyWith(autoUndeleteRedditContent: v)),
                  ),
                if (_matches('Automatically undelete Imgur images', 'Wayback Machine'))
                  SwitchListTile(
                    secondary: Icon(Icons.image_search_rounded, color: _iconColor()),
                    title: const Text('Automatically undelete Imgur images'),
                    subtitle: const Text(
                      'Restore missing Imgur images from the Wayback Machine. Off by default.',
                    ),
                    value: m.autoUndeleteImgurImages,
                    onChanged: (v) =>
                        _update(m.copyWith(autoUndeleteImgurImages: v)),
                  ),

                // --- LOGIN, SYNC & DEVELOPER ---
                _buildCategoryHeader('Login, sync & advanced'),
                if (_matches('Spoof client', 'OAuth client ID redirect URI user agent'))
                  ListTile(
                    leading: Icon(Icons.vpn_key_outlined, color: _iconColor()),
                    title: const Text('Spoof client credentials'),
                    subtitle: Text(
                      '${widget.appState.spoofConfig.redirectUri} • ${widget.appState.spoofConfig.userAgent}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SpoofClientSetupScreen(
                          appState: widget.appState,
                          isStandaloneSettings: true,
                        ),
                      ),
                    ),
                  ),
                if (_matches('Modify login WebView', 'sign-in compatibility'))
                  SwitchListTile(
                    secondary: Icon(Icons.web_asset_rounded, color: _iconColor()),
                    title: const Text('Modify login WebView'),
                    subtitle: const Text(
                      'Adjust Reddit login WebView viewport & UA to prevent sign-in errors.',
                    ),
                    value: m.modifyLoginWebView,
                    onChanged: (v) => _update(m.copyWith(modifyLoginWebView: v)),
                  ),
                if (_matches('Custom Synccit URL', 'self-hosted read sync'))
                  ListTile(
                    leading: Icon(Icons.sync_rounded, color: _iconColor()),
                    title: const Text('Custom Synccit URL'),
                    subtitle: Text(
                      m.synccitUsername.isEmpty
                          ? m.customSynccitUrl
                          : '${m.customSynccitUrl} (${m.synccitUsername})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openSynccitDialog(context, m),
                  ),
                if (_matches('Hook exception handler', 'crash logs debugging'))
                  SwitchListTile(
                    secondary: Icon(Icons.bug_report_outlined, color: _iconColor()),
                    title: const Text('Hook exception handler (dev)'),
                    subtitle: Text(
                      'Capture unhandled errors locally (${widget.appState.crashLogs.length} recorded).',
                    ),
                    value: m.hookExceptionHandler,
                    onChanged: (v) => _update(m.copyWith(hookExceptionHandler: v)),
                  ),
                if (m.hookExceptionHandler &&
                    widget.appState.crashLogs.isNotEmpty)
                  ListTile(
                    leading: Icon(Icons.receipt_long_rounded, color: _iconColor()),
                    title: const Text('View captured crash logs'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openCrashLogsDialog(context),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCategoryHeader(String title) {
    final palette = widget.appState.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          color: palette.accent,
        ),
      ),
    );
  }

  Future<void> _pickEnum<T>({
    required String title,
    required List<T> values,
    required T current,
    required String Function(T) labelOf,
    required void Function(T) onSelected,
  }) async {
    final chosen = await showDialog<T>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: values
            .map(
              (v) => ListTile(
                title: Text(labelOf(v)),
                trailing: v == current
                    ? Icon(Icons.check_rounded,
                        color: widget.appState.palette.accent)
                    : null,
                onTap: () => Navigator.of(ctx).pop(v),
              ),
            )
            .toList(),
      ),
    );
    if (chosen != null) onSelected(chosen);
  }

  Future<void> _openImageHostingDialog(
    BuildContext context,
    MorpheTweaksSettings m,
  ) async {
    var selectedHost = m.commentImageHost;
    final imgurCtrl = TextEditingController(text: m.imgurClientId);
    final imgBbCtrl = TextEditingController(text: m.imgBbApiKey);

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Image hosting (Morphe)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Choose how images added to comments and text posts are uploaded:',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 10),
                ...ExternalImageHost.values.map(
                  (host) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(host.label),
                    trailing: host == selectedHost
                        ? Icon(Icons.check_rounded,
                            color: widget.appState.palette.accent)
                        : null,
                    onTap: () => setModalState(() => selectedHost = host),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: imgurCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Imgur Client ID (optional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: imgBbCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ImgBB API Key (api.imgbb.com)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                _update(
                  m.copyWith(
                    commentImageHost: selectedHost,
                    imgurClientId: imgurCtrl.text.trim(),
                    imgBbApiKey: imgBbCtrl.text.trim(),
                  ),
                );
                Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSynccitDialog(
    BuildContext context,
    MorpheTweaksSettings m,
  ) async {
    final urlCtrl = TextEditingController(text: m.customSynccitUrl);
    final userCtrl = TextEditingController(text: m.synccitUsername);
    final authCtrl = TextEditingController(text: m.synccitAuthCode);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Synccit URL'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Synccit API URL (including api.php)',
                  hintText: 'https://api.synccit.com/api.php',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: userCtrl,
                decoration: const InputDecoration(labelText: 'Synccit Username'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: authCtrl,
                decoration: const InputDecoration(labelText: 'Synccit Auth Code'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              _update(
                m.copyWith(
                  customSynccitUrl: urlCtrl.text.trim().isEmpty
                      ? 'https://api.synccit.com/api.php'
                      : urlCtrl.text.trim(),
                  synccitUsername: userCtrl.text.trim(),
                  synccitAuthCode: authCtrl.text.trim(),
                ),
              );
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _openCrashLogsDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Captured Crash Logs'),
        content: SizedBox(
          width: double.maxFinite,
          height: 300,
          child: ListView.separated(
            itemCount: widget.appState.crashLogs.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (_, i) => Text(
              widget.appState.crashLogs[i],
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              widget.appState.clearCrashLogs();
              Navigator.of(ctx).pop();
            },
            child: const Text('Clear'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _openPatchCatalogSheet(BuildContext context) {
    final palette = widget.appState.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: palette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        builder: (_, controller) => Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: palette.separator,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.verified_rounded, color: palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'All ${kBoostMorphePatchCatalog.length} Boost Morphe Patches',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.separated(
                controller: controller,
                itemCount: kBoostMorphePatchCatalog.length,
                separatorBuilder: (_, _) => const Divider(indent: 16),
                itemBuilder: (_, index) {
                  final patch = kBoostMorphePatchCatalog[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.check_circle_rounded,
                      color: palette.accent,
                      size: 20,
                    ),
                    title: Text(
                      patch.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${patch.category} • ${patch.integrationNote}',
                      style: TextStyle(color: palette.mutedText, fontSize: 12),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
