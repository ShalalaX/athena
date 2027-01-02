import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/morphe_settings.dart';
import '../models/reddit_models.dart';
import '../models/spoof_client_config.dart';
import '../theme/athena_themes.dart';
import 'athena_http_client.dart';
import 'morphe_patch_services.dart';
import 'morphe_platform_channel.dart';
import 'openapi_discovery_service.dart';
import 'reddit_api_service.dart';
import 'ublock_engine.dart';
import 'update_checker_service.dart';

enum SwipeAction {
  upvote('Upvote', Icons.arrow_upward_rounded, Color(0xFFFF6B35)),
  downvote('Downvote', Icons.arrow_downward_rounded, Color(0xFF7C8BFF)),
  save('Save', Icons.bookmark_rounded, Color(0xFF34C759)),
  reply('Reply', Icons.reply_rounded, Color(0xFF0A84FF)),
  collapse('Collapse', Icons.unfold_less_rounded, Color(0xFFBF5AF2)),
  hide('Hide', Icons.visibility_off_rounded, Color(0xFFFF5A5F)),
  profile('View Author', Icons.person_rounded, Color(0xFF5AC8FA)),
  share('Share', Icons.share_rounded, Color(0xFFF2B649)),
  none('Disabled', Icons.block_rounded, Color(0xFF8E8E93));

  final String label;
  final IconData icon;
  final Color color;
  const SwipeAction(this.label, this.icon, this.color);

  static SwipeAction fromName(String? raw, SwipeAction fallback) {
    return SwipeAction.values.firstWhere(
      (a) => a.name == raw,
      orElse: () => fallback,
    );
  }
}

enum InlineVideoAutoplay {
  wifiOnly('Wi-Fi only'),
  always('Always'),
  off('Off');

  final String label;
  const InlineVideoAutoplay(this.label);

  static InlineVideoAutoplay fromName(String? raw) {
    return InlineVideoAutoplay.values.firstWhere(
      (v) => v.name == raw,
      orElse: () => InlineVideoAutoplay.wifiOnly,
    );
  }
}

class AppState extends ChangeNotifier {
  static const String _keySpoofConfig = 'athena_spoof_client_config';
  static const String _keySessions = 'athena_reddit_sessions';
  static const String _keyActiveUser = 'athena_active_username';
  static const String _keyReadOnlyBypass = 'athena_readonly_mode';
  static const String _keyMorphe = 'athena_morphe_tweaks';
  static const String _keyThemeId = 'athena_theme_id';
  static const String _keyCustomAccent = 'athena_custom_accent_hex';
  static const String _keyLiquidGlassNav = 'athena_liquid_glass_nav_v2';
  static const String _keyAutoHideBottomBar = 'athena_auto_hide_bottom_bar_v2';
  static const String _keyInlineVideoAutoplay = 'athena_inline_video_autoplay';
  static const String _keyCompactMode = 'athena_compact_mode';
  static const String _keyCompactThumbOnLeft = 'athena_compact_thumb_on_left';
  static const String _keyShowUpvotePct = 'athena_show_upvote_pct';
  static const String _keyCommentThreadTheme = 'athena_comment_thread_theme';
  static const String _keyBoldTitles = 'athena_bold_titles';
  static const String _keyBlurNsfw = 'athena_blur_nsfw';
  static const String _keyBlurSpoilers = 'athena_blur_spoilers';
  static const String _keyCollapsePinned = 'athena_collapse_pinned';
  static const String _keyVoteArrowsAccent = 'athena_vote_arrows_accent';
  static const String _keyHideUsername = 'athena_hide_username';
  static const String _keyAutoCheckUpdates = 'athena_auto_check_updates';
  static const String _keySkippedUpdateVersion = 'athena_skipped_update_version';
  static const String _keyLastUpdateCheckMs = 'athena_last_update_check_ms';
  static const String _keyFavorites = 'athena_favorite_subreddits';
  static const String _keyCustomMultis = 'athena_custom_multireddits';
  static const String _keyRecentSubreddits = 'athena_recent_subreddits';
  static const String _keyFilteredKeywords = 'athena_filtered_keywords';
  static const String _keyFilteredSubreddits = 'athena_filtered_subreddits';
  static const String _keyFilteredUsers = 'athena_filtered_users';
  static const String _keyHiddenPostIds = 'athena_hidden_post_ids';
  static const String _keyReadPostIds = 'athena_read_post_ids';
  static const String _keyRecentPosts = 'athena_recent_posts';
  static const String _keySavedCategories = 'athena_saved_categories';

  // Custom JSON Endpoint (generic, user-configurable)
  static const String _keyCustomApiEnabled = 'athena_custom_api_enabled';
  static const String _keyCustomApiBaseUrl = 'athena_custom_api_base_url';
  static const String _keyCustomApiProfileTemplate = 'athena_custom_api_profile_template';
  static const String _keyCustomApiPostsTemplate = 'athena_custom_api_posts_template';
  static const String _keyCustomApiHeadersJson = 'athena_custom_api_headers_json';
  static const String _keyCustomApiNamePath = 'athena_custom_api_name_path';
  static const String _keyCustomApiAvatarPath = 'athena_custom_api_avatar_path';
  static const String _keyCustomApiHeaderPath = 'athena_custom_api_header_path';
  static const String _keyCustomApiPostsArrayPath = 'athena_custom_api_posts_array_path';
  static const String _keyCustomApiMediaArrayPath = 'athena_custom_api_media_array_path';
  static const String _keyCustomApiDiscoveredEndpoints =
      'athena_custom_api_discovered_endpoints';
  static const String _keyCustomApiDocsTitle = 'athena_custom_api_docs_title';

  // Browser & uBlock Shield keys
  static const String _keyUseInAppBrowser = 'athena_use_in_app_browser';
  static const String _keyUBlockEnabled = 'athena_ublock_enabled';
  static const String _keyUBlockCosmetic = 'athena_ublock_cosmetic';
  static const String _keyUBlockAnnoyances = 'athena_ublock_annoyances';
  static const String _keyUBlockStripTracking = 'athena_ublock_strip_tracking';
  static const String _keyUBlockCustomRules = 'athena_ublock_custom_rules';
  static const String _keyUBlockRemoteUrl = 'athena_ublock_remote_url';
  static const String _keyUBlockRemoteBody = 'athena_ublock_remote_body';
  static const String _keyUBlockDisabledDomains = 'athena_ublock_disabled_domains';

  // Apollo / Artemis 2-stage Swipe Gestures
  static const String _keySwipeRightShort = 'athena_swipe_right_short';
  static const String _keySwipeRightLong = 'athena_swipe_right_long';
  static const String _keySwipeLeftShort = 'athena_swipe_left_short';
  static const String _keySwipeLeftLong = 'athena_swipe_left_long';

  SharedPreferences? _prefs;
  bool _initialized = false;

  SpoofClientConfig _spoofConfig = const SpoofClientConfig();
  final List<RedditSession> _sessions = [];
  String? _activeUsername;
  bool _readOnlyMode = false;
  bool _customApiEnabled = false;
  String _customApiBaseUrl = '';
  String _customApiProfileTemplate = '';
  String _customApiPostsTemplate = '';
  String _customApiHeadersJson = '';
  String _customApiNamePath = r'$.name';
  String _customApiAvatarPath = r'$.avatar';
  String _customApiHeaderPath = r'$.header';
  String _customApiPostsArrayPath = r'$.posts';
  String _customApiMediaArrayPath = r'$.media';
  String _customApiDocsTitle = '';
  List<DiscoveredApiEndpoint> _customApiDiscoveredEndpoints = [];

  MorpheTweaksSettings _morphe = const MorpheTweaksSettings();
  String _themeId = 'pure_black';
  String? _customAccentHex;
  bool _liquidGlassNav = false;
  bool _autoHideBottomBar = false;
  InlineVideoAutoplay _inlineVideoAutoplay = InlineVideoAutoplay.wifiOnly;
  bool _compactPosts = false;
  bool _compactThumbnailOnLeft = true;
  bool _showUpvotePercentage = true;
  String _commentThreadThemeId = 'rainbow';
  bool _boldPostTitles = true;
  bool _blurNsfw = true;
  bool _blurSpoilers = true;
  bool _collapsePinnedComments = true;
  bool _voteArrowsUseAccent = false;
  bool _hideUsername = false;
  bool _autoCheckUpdates = true;
  String _skippedUpdateVersion = '';
  int _lastUpdateCheckMs = 0;
  AthenaReleaseInfo? _availableUpdate;

  // Browser + uBlock Shield (In-App Browser is the DEFAULT!)
  bool _useInAppBrowser = true;
  bool _ublockEnabled = true;
  bool _ublockCosmeticFiltering = true;
  bool _ublockBlockAnnoyances = true;
  bool _ublockStripTrackingParams = true;
  String _ublockCustomRules = '';
  String _ublockRemoteListUrl = '';
  String _ublockRemoteListBody = '';
  final Set<String> _ublockDisabledDomains = {};

  // 2-stage Swipe Gestures
  SwipeAction _swipeRightShort = SwipeAction.upvote;
  SwipeAction _swipeRightLong = SwipeAction.downvote;
  SwipeAction _swipeLeftShort = SwipeAction.save;
  SwipeAction _swipeLeftLong = SwipeAction.hide;

  /// Fires ONLY when top-level app shell / theme / auth state changes so
  /// scrolling and marking posts read never trigger full MaterialApp rebuilds.
  final ValueNotifier<int> shellRevision = ValueNotifier<int>(0);
  void _bumpShell() => shellRevision.value++;

  /// Dedicated notifier for crash logs so errors never trigger global rebuilds.
  final ValueNotifier<int> crashLogRevision = ValueNotifier<int>(0);
  bool _crashNotifyScheduled = false;

  // Single-flight OAuth token refresh state & failure backoff
  Future<RedditSession?>? _refreshInFlight;
  DateTime? _lastRefreshFailure;

  // Debounced disk persistence for read/recent post history
  Timer? _readPersistTimer;
  bool _readIdsDirty = false;
  bool _recentPostsDirty = false;

  // Cached resolved theme palette (avoids hex parsing & allocation per build)
  AthenaThemePalette? _cachedPalette;

  static const int _maxReadPostIds = 1500;
  static const int _maxHiddenPostIds = 2000;
  static const int _maxSavedCategories = 2000;

  List<String> _favoriteSubreddits = [
    'Android',
    'FlutterDev',
    'technology',
    'AskReddit',
    'programming',
  ];
  List<RedditMultireddit> _customMultireddits = [];
  List<String> _recentSubreddits = [];
  List<String> _filteredKeywords = [];
  List<String> _filteredSubreddits = [];
  List<String> _filteredUsers = [];
  final Set<String> _hiddenPostIds = {};
  final Set<String> _readPostIds = {};
  final List<Map<String, dynamic>> _recentlyReadPosts = [];
  Map<String, String> _savedCategories = {};
  final List<String> _crashLogs = [];

  /// Single shared, lifecycle-resettable HTTP client across all Athena services.
  final AthenaHttpClient httpClient = AthenaHttpClient();
  late final RedditApiService api = RedditApiService(client: httpClient);
  late final WaybackMachineService wayback =
      WaybackMachineService(client: httpClient);
  late final RedgifsService redgifs = RedgifsService(client: httpClient);
  late final MediaDownloadService downloads =
      MediaDownloadService(client: httpClient);
  late final ImageUploadService uploads = ImageUploadService(client: httpClient);
  late final SynccitService synccit = SynccitService(client: httpClient);
  final UBlockEngine ublock = UBlockEngine();

  /// Recycles keep-alive HTTP sockets after Android backgrounding/Doze.
  void resetHttpClients() {
    httpClient.reset();
  }

  /// Flushes any debounced read-history writes immediately (e.g. on app pause).
  Future<void> flushPendingWrites() async {
    _readPersistTimer?.cancel();
    _readPersistTimer = null;
    if (_readIdsDirty) {
      _readIdsDirty = false;
      await _prefs?.setStringList(_keyReadPostIds, _readPostIds.toList());
    }
    if (_recentPostsDirty) {
      _recentPostsDirty = false;
      await _prefs?.setString(_keyRecentPosts, jsonEncode(_recentlyReadPosts));
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _readPersistTimer?.cancel();
    httpClient.close();
    shellRevision.dispose();
    crashLogRevision.dispose();
    super.dispose();
  }

  bool get customApiEnabled => _customApiEnabled;
  String get customApiBaseUrl => _customApiBaseUrl;
  String get customApiProfileTemplate => _customApiProfileTemplate;
  String get customApiPostsTemplate => _customApiPostsTemplate;
  String get customApiHeadersJson => _customApiHeadersJson;
  String get customApiNamePath => _customApiNamePath;
  String get customApiAvatarPath => _customApiAvatarPath;
  String get customApiHeaderPath => _customApiHeaderPath;
  String get customApiPostsArrayPath => _customApiPostsArrayPath;
  String get customApiMediaArrayPath => _customApiMediaArrayPath;
  String get customApiDocsTitle => _customApiDocsTitle;
  List<DiscoveredApiEndpoint> get customApiDiscoveredEndpoints =>
      List.unmodifiable(_customApiDiscoveredEndpoints);

  bool get customApiConfigured =>
      _customApiEnabled && _customApiBaseUrl.trim().isNotEmpty;

  bool get initialized => _initialized;
  SpoofClientConfig get spoofConfig => _spoofConfig;
  List<RedditSession> get sessions => List.unmodifiable(_sessions);
  bool get readOnlyMode => _readOnlyMode;
  MorpheTweaksSettings get morphe => _morphe;
  String get themeId => _themeId;
  String? get customAccentHex => _customAccentHex;
  bool get liquidGlassNav => _liquidGlassNav;
  bool get autoHideBottomBar => _autoHideBottomBar;
  InlineVideoAutoplay get inlineVideoAutoplay => _inlineVideoAutoplay;
  bool get compactPosts => _compactPosts;
  bool get compactThumbnailOnLeft => _compactThumbnailOnLeft;
  bool get showUpvotePercentage => _showUpvotePercentage;
  String get commentThreadThemeId => _commentThreadThemeId;
  List<Color> get threadDepthColors =>
      resolveThreadDepthColors(_commentThreadThemeId);
  bool get boldPostTitles => _boldPostTitles;
  bool get blurNsfw => _blurNsfw;
  bool get blurSpoilers => _blurSpoilers;
  bool get collapsePinnedComments => _collapsePinnedComments;
  bool get voteArrowsUseAccent => _voteArrowsUseAccent;
  bool get hideUsername => _hideUsername;
  bool get autoCheckUpdates => _autoCheckUpdates;
  String get skippedUpdateVersion => _skippedUpdateVersion;
  AthenaReleaseInfo? get availableUpdate => _availableUpdate;
  bool get shouldRunAutoUpdateCheck {
    if (!_autoCheckUpdates) return false;
    final elapsedMs =
        DateTime.now().millisecondsSinceEpoch - _lastUpdateCheckMs;
    return elapsedMs >= const Duration(hours: 6).inMilliseconds;
  }

  bool get useInAppBrowser => _useInAppBrowser;
  bool get ublockEnabled => _ublockEnabled;
  bool get ublockCosmeticFiltering => _ublockCosmeticFiltering;
  bool get ublockBlockAnnoyances => _ublockBlockAnnoyances;
  bool get ublockStripTrackingParams => _ublockStripTrackingParams;
  String get ublockCustomRules => _ublockCustomRules;
  String get ublockRemoteListUrl => _ublockRemoteListUrl;
  Set<String> get ublockDisabledDomains =>
      Set.unmodifiable(_ublockDisabledDomains);

  SwipeAction get swipeRightShort => _swipeRightShort;
  SwipeAction get swipeRightLong => _swipeRightLong;
  SwipeAction get swipeLeftShort => _swipeLeftShort;
  SwipeAction get swipeLeftLong => _swipeLeftLong;

  List<String> get favoriteSubreddits => List.unmodifiable(_favoriteSubreddits);
  List<RedditMultireddit> get customMultireddits =>
      List.unmodifiable(_customMultireddits);
  List<String> get recentSubreddits => List.unmodifiable(_recentSubreddits);
  List<String> get filteredKeywords => List.unmodifiable(_filteredKeywords);
  List<String> get filteredSubreddits => List.unmodifiable(_filteredSubreddits);
  List<String> get filteredUsers => List.unmodifiable(_filteredUsers);
  Set<String> get hiddenPostIds => _hiddenPostIds;
  Set<String> get readPostIds => _readPostIds;
  List<Map<String, dynamic>> get recentlyReadPosts =>
      List.unmodifiable(_recentlyReadPosts);
  Map<String, String> get savedCategories => Map.unmodifiable(_savedCategories);
  List<String> get crashLogs => List.unmodifiable(_crashLogs);

  AthenaThemePalette get palette => _cachedPalette ??= _computePalette();

  AthenaThemePalette _computePalette() {
    final base = resolveThemePalette(_themeId);
    final customAccent = FlairContrastHelper.parseHex(_customAccentHex);
    if (customAccent == null) return base;
    return AthenaThemePalette(
      id: base.id,
      name: base.name,
      subtitle: base.subtitle,
      brightness: base.brightness,
      background: base.background,
      card: base.card,
      elevated: base.elevated,
      bar: base.bar,
      accent: customAccent,
      secondaryAccent: base.secondaryAccent,
      text: base.text,
      mutedText: base.mutedText,
      separator: base.separator,
      upvote: base.upvote,
      downvote: base.downvote,
      save: base.save,
    );
  }

  RedditSession? get activeSession {
    if (_sessions.isEmpty) return null;
    if (_activeUsername == null) return _sessions.first;
    return _sessions.firstWhere(
      (s) => s.username.toLowerCase() == _activeUsername!.toLowerCase(),
      orElse: () => _sessions.first,
    );
  }

  bool get requiresSpoofClientOnboarding =>
      activeSession == null && !_readOnlyMode;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _spoofConfig = SpoofClientConfig.decode(_prefs!.getString(_keySpoofConfig));
    _morphe = MorpheTweaksSettings.decode(_prefs!.getString(_keyMorphe));
    _readOnlyMode = _prefs!.getBool(_keyReadOnlyBypass) ?? false;
    final storedThemeId = _prefs!.getString(_keyThemeId) ?? 'athena_midnight';
    _themeId = normalizeThemeId(storedThemeId);
    if (_themeId != storedThemeId) {
      await _prefs!.setString(_keyThemeId, _themeId);
    }
    _customAccentHex = _prefs!.getString(_keyCustomAccent);
    _cachedPalette = _computePalette();
    _liquidGlassNav = _prefs!.getBool(_keyLiquidGlassNav) ?? false;
    _autoHideBottomBar = _prefs!.getBool(_keyAutoHideBottomBar) ?? false;
    _inlineVideoAutoplay = InlineVideoAutoplay.fromName(
      _prefs!.getString(_keyInlineVideoAutoplay),
    );
    _compactPosts = _prefs!.getBool(_keyCompactMode) ?? false;
    _compactThumbnailOnLeft = _prefs!.getBool(_keyCompactThumbOnLeft) ?? true;
    _showUpvotePercentage = _prefs!.getBool(_keyShowUpvotePct) ?? true;
    _commentThreadThemeId =
        _prefs!.getString(_keyCommentThreadTheme) ?? 'rainbow';
    _boldPostTitles = _prefs!.getBool(_keyBoldTitles) ?? true;
    _blurNsfw = _prefs!.getBool(_keyBlurNsfw) ?? true;
    _blurSpoilers = _prefs!.getBool(_keyBlurSpoilers) ?? true;
    _collapsePinnedComments = _prefs!.getBool(_keyCollapsePinned) ?? true;
    _voteArrowsUseAccent = _prefs!.getBool(_keyVoteArrowsAccent) ?? false;
    _hideUsername = _prefs!.getBool(_keyHideUsername) ?? false;
    _autoCheckUpdates = _prefs!.getBool(_keyAutoCheckUpdates) ?? true;
    _skippedUpdateVersion =
        _prefs!.getString(_keySkippedUpdateVersion) ?? '';
    _lastUpdateCheckMs = _prefs!.getInt(_keyLastUpdateCheckMs) ?? 0;

    _customApiEnabled = _prefs!.getBool(_keyCustomApiEnabled) ?? false;
    _customApiBaseUrl = _prefs!.getString(_keyCustomApiBaseUrl) ?? '';
    _customApiProfileTemplate =
        _prefs!.getString(_keyCustomApiProfileTemplate) ?? '';
    _customApiPostsTemplate =
        _prefs!.getString(_keyCustomApiPostsTemplate) ?? '';
    _customApiHeadersJson =
        _prefs!.getString(_keyCustomApiHeadersJson) ?? '';
    _customApiNamePath =
        _prefs!.getString(_keyCustomApiNamePath) ?? r'$.name';
    _customApiAvatarPath =
        _prefs!.getString(_keyCustomApiAvatarPath) ?? r'$.avatar';
    _customApiHeaderPath =
        _prefs!.getString(_keyCustomApiHeaderPath) ?? r'$.header';
    _customApiPostsArrayPath =
        _prefs!.getString(_keyCustomApiPostsArrayPath) ?? r'$.posts';
    _customApiMediaArrayPath =
        _prefs!.getString(_keyCustomApiMediaArrayPath) ?? r'$.media';
    _customApiDocsTitle = _prefs!.getString(_keyCustomApiDocsTitle) ?? '';
    final rawDiscovered = _prefs!.getString(_keyCustomApiDiscoveredEndpoints);
    if (rawDiscovered != null && rawDiscovered.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawDiscovered) as List;
        _customApiDiscoveredEndpoints = decoded
            .whereType<Map<String, dynamic>>()
            .map(DiscoveredApiEndpoint.fromJson)
            .where((e) => e.path.isNotEmpty)
            .toList();
      } catch (_) {}
    }

    // Browser & uBlock Shield
    _useInAppBrowser = _prefs!.getBool(_keyUseInAppBrowser) ?? true;
    _ublockEnabled = _prefs!.getBool(_keyUBlockEnabled) ?? true;
    _ublockCosmeticFiltering = _prefs!.getBool(_keyUBlockCosmetic) ?? true;
    _ublockBlockAnnoyances = _prefs!.getBool(_keyUBlockAnnoyances) ?? true;
    _ublockStripTrackingParams =
        _prefs!.getBool(_keyUBlockStripTracking) ?? true;
    _ublockCustomRules = _prefs!.getString(_keyUBlockCustomRules) ?? '';
    _ublockRemoteListUrl = _prefs!.getString(_keyUBlockRemoteUrl) ?? '';
    final hasRemoteList = _ublockRemoteListUrl.isNotEmpty ||
        _prefs!.containsKey(_keyUBlockRemoteBody);
    _ublockRemoteListBody =
        hasRemoteList ? await _loadRemoteUBlockListMigratingPrefs() : '';
    _ublockDisabledDomains
      ..clear()
      ..addAll(_prefs!.getStringList(_keyUBlockDisabledDomains) ?? const []);
    // Skip redundant built-in-only compile if user has no custom/remote rules
    if (_ublockCustomRules.isNotEmpty || _ublockRemoteListBody.isNotEmpty) {
      await ublock.rebuildAsync(
        customFilters: _ublockCustomRules,
        remoteFilters: _ublockRemoteListBody,
      );
      // Free multi-MB raw string from RAM once compiled
      _ublockRemoteListBody = '';
    }

    // Swipe gestures
    _swipeRightShort = SwipeAction.fromName(
      _prefs!.getString(_keySwipeRightShort),
      SwipeAction.upvote,
    );
    _swipeRightLong = SwipeAction.fromName(
      _prefs!.getString(_keySwipeRightLong),
      SwipeAction.downvote,
    );
    _swipeLeftShort = SwipeAction.fromName(
      _prefs!.getString(_keySwipeLeftShort),
      SwipeAction.save,
    );
    _swipeLeftLong = SwipeAction.fromName(
      _prefs!.getString(_keySwipeLeftLong),
      SwipeAction.hide,
    );

    final rawSessions = _prefs!.getString(_keySessions);
    if (rawSessions != null && rawSessions.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSessions) as List;
        _sessions
          ..clear()
          ..addAll(
            decoded
                .whereType<Map<String, dynamic>>()
                .map(RedditSession.fromJson),
          );
      } catch (_) {}
    }
    _activeUsername = _prefs!.getString(_keyActiveUser);

    final favs = _prefs!.getStringList(_keyFavorites);
    if (favs != null) _favoriteSubreddits = favs;
    final rawMultis = _prefs!.getString(_keyCustomMultis);
    if (rawMultis != null && rawMultis.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMultis) as List;
        _customMultireddits = decoded
            .whereType<Map<String, dynamic>>()
            .map(RedditMultireddit.fromLocalJson)
            .toList();
      } catch (_) {}
    }
    _recentSubreddits = _prefs!.getStringList(_keyRecentSubreddits) ?? [];
    _filteredKeywords = _prefs!.getStringList(_keyFilteredKeywords) ?? [];
    _filteredSubreddits = _prefs!.getStringList(_keyFilteredSubreddits) ?? [];
    _filteredUsers = _prefs!.getStringList(_keyFilteredUsers) ?? [];
    _hiddenPostIds.addAll(_prefs!.getStringList(_keyHiddenPostIds) ?? const []);
    _readPostIds.addAll(_prefs!.getStringList(_keyReadPostIds) ?? const []);

    final rawRecent = _prefs!.getString(_keyRecentPosts);
    if (rawRecent != null && rawRecent.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawRecent) as List;
        _recentlyReadPosts
          ..clear()
          ..addAll(decoded.whereType<Map<String, dynamic>>());
      } catch (_) {}
    }

    final rawCats = _prefs!.getString(_keySavedCategories);
    if (rawCats != null && rawCats.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCats) as Map<String, dynamic>;
        _savedCategories = decoded.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {}
    }

    _initialized = true;
    _bumpShell();
    notifyListeners();

    // Apply refresh rate preference after first frame so window.attributes
    // never races with Activity surface creation on cold start.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        MorphePlatformChannel.setHighRefreshRate(_morphe.preferHighRefreshRate),
      );
    });
  }

  Future<File?> _ublockRemoteFile() async {
    try {
      final dir = await getApplicationSupportDirectory()
          .timeout(const Duration(seconds: 2));
      return File('${dir.path}/ublock_remote.txt');
    } catch (_) {
      return null;
    }
  }

  Future<String> _loadRemoteUBlockListMigratingPrefs() async {
    final legacy = _prefs?.getString(_keyUBlockRemoteBody) ?? '';
    final file = await _ublockRemoteFile();
    if (legacy.isNotEmpty) {
      if (file != null) {
        try {
          await file.writeAsString(legacy, flush: true);
          await _prefs?.remove(_keyUBlockRemoteBody);
        } catch (_) {}
      }
      return legacy;
    }
    if (file != null && await file.exists()) {
      try {
        return await file.readAsString();
      } catch (_) {}
    }
    return '';
  }

  Future<void> updateSpoofConfig(SpoofClientConfig config) async {
    _spoofConfig = config;
    await _prefs?.setString(_keySpoofConfig, config.encode());
    notifyListeners();
  }

  Future<void> addOrUpdateSession(RedditSession session) async {
    _sessions.removeWhere(
      (s) => s.username.toLowerCase() == session.username.toLowerCase(),
    );
    _sessions.insert(0, session);
    _activeUsername = session.username;
    _readOnlyMode = false;
    await _persistSessions();
    await _prefs?.setBool(_keyReadOnlyBypass, false);
    _bumpShell();
    notifyListeners();
  }

  Future<void> switchAccount(String username) async {
    _activeUsername = username;
    await _prefs?.setString(_keyActiveUser, username);
    _bumpShell();
    notifyListeners();
  }

  Future<void> signOutActiveAccount() async {
    final active = activeSession;
    if (active == null) return;
    final tokenToRevoke = active.refreshToken;
    _sessions.removeWhere(
      (s) => s.username.toLowerCase() == active.username.toLowerCase(),
    );
    _activeUsername = _sessions.isNotEmpty ? _sessions.first.username : null;
    await _persistSessions();
    _bumpShell();
    notifyListeners();
    // Revoke server-side token in background so offline sign-out is instant
    unawaited(
      api.authService.revokeToken(
        config: _spoofConfig,
        token: tokenToRevoke,
      ),
    );
  }

  Future<void> enableReadOnlyFallback(bool enabled) async {
    _readOnlyMode = enabled;
    await _prefs?.setBool(_keyReadOnlyBypass, enabled);
    _bumpShell();
    notifyListeners();
  }

  /// Single-flight OAuth session refresh with 20s failure cooldown.
  /// Updates the active session in-place WITHOUT calling `_bumpShell()` so
  /// background token refreshes never rebuild `MaterialApp` from the root.
  Future<RedditSession?> refreshActiveSession({bool force = false}) {
    final current = activeSession;
    if (current == null || current.refreshToken.isEmpty) {
      return Future.value(current);
    }
    if (!force && !current.isExpired) {
      return Future.value(current);
    }
    if (_refreshInFlight != null) {
      return _refreshInFlight!;
    }
    if (!force &&
        _lastRefreshFailure != null &&
        DateTime.now().difference(_lastRefreshFailure!) <
            const Duration(seconds: 20)) {
      return Future.value(current);
    }

    final future = _doRefreshActiveSession(current);
    _refreshInFlight = future;
    future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
    return future;
  }

  Future<RedditSession?> _doRefreshActiveSession(RedditSession current) async {
    try {
      final refreshed = await api.authService.refreshSession(
        config: _spoofConfig,
        session: current,
      );
      _lastRefreshFailure = null;
      // Guard against sign-out having removed this account while refresh was in flight
      final stillPresent = _sessions.any(
        (s) => s.username.toLowerCase() == current.username.toLowerCase(),
      );
      if (!stillPresent) return null;
      _sessions.removeWhere(
        (s) => s.username.toLowerCase() == refreshed.username.toLowerCase(),
      );
      _sessions.insert(0, refreshed);
      _activeUsername = refreshed.username;
      await _persistSessions();
      return refreshed;
    } catch (e) {
      _lastRefreshFailure = DateTime.now();
      recordCrash('Token refresh error: $e');
      return current;
    }
  }

  Future<void> _persistSessions() async {
    await _prefs?.setString(
      _keySessions,
      jsonEncode(_sessions.map((s) => s.toJson()).toList()),
    );
    if (_activeUsername != null) {
      await _prefs?.setString(_keyActiveUser, _activeUsername!);
    } else {
      await _prefs?.remove(_keyActiveUser);
    }
  }

  Future<void> updateMorphe(MorpheTweaksSettings next) async {
    final refreshChanged =
        next.preferHighRefreshRate != _morphe.preferHighRefreshRate;
    _morphe = next;
    await _prefs?.setString(_keyMorphe, next.encode());
    if (refreshChanged) {
      await MorphePlatformChannel.setHighRefreshRate(next.preferHighRefreshRate);
    }
    notifyListeners();
  }

  Future<void> setTheme(String themeId) async {
    _themeId = normalizeThemeId(themeId);
    _cachedPalette = _computePalette();
    await _prefs?.setString(_keyThemeId, _themeId);
    _bumpShell();
    notifyListeners();
  }

  Future<void> setCustomAccentHex(String? hex) async {
    _customAccentHex = (hex != null && hex.trim().isNotEmpty) ? hex.trim() : null;
    _cachedPalette = _computePalette();
    if (_customAccentHex == null) {
      await _prefs?.remove(_keyCustomAccent);
    } else {
      await _prefs?.setString(_keyCustomAccent, _customAccentHex!);
    }
    _bumpShell();
    notifyListeners();
  }

  Future<void> setCustomApiEnabled(bool value) async {
    _customApiEnabled = value;
    await _prefs?.setBool(_keyCustomApiEnabled, value);
    notifyListeners();
  }

  Future<void> setCustomApiBaseUrl(String value) async {
    _customApiBaseUrl = value.trim();
    await _prefs?.setString(_keyCustomApiBaseUrl, _customApiBaseUrl);
    notifyListeners();
  }

  Future<void> setCustomApiProfileTemplate(String value) async {
    _customApiProfileTemplate = value.trim();
    await _prefs?.setString(_keyCustomApiProfileTemplate, _customApiProfileTemplate);
    notifyListeners();
  }

  Future<void> setCustomApiPostsTemplate(String value) async {
    _customApiPostsTemplate = value.trim();
    await _prefs?.setString(_keyCustomApiPostsTemplate, _customApiPostsTemplate);
    notifyListeners();
  }

  Future<void> setCustomApiHeadersJson(String value) async {
    _customApiHeadersJson = value.trim();
    await _prefs?.setString(_keyCustomApiHeadersJson, _customApiHeadersJson);
    notifyListeners();
  }

  Future<void> setCustomApiNamePath(String value) async {
    _customApiNamePath = value.trim();
    await _prefs?.setString(_keyCustomApiNamePath, _customApiNamePath);
    notifyListeners();
  }

  Future<void> setCustomApiAvatarPath(String value) async {
    _customApiAvatarPath = value.trim();
    await _prefs?.setString(_keyCustomApiAvatarPath, _customApiAvatarPath);
    notifyListeners();
  }

  Future<void> setCustomApiHeaderPath(String value) async {
    _customApiHeaderPath = value.trim();
    await _prefs?.setString(_keyCustomApiHeaderPath, _customApiHeaderPath);
    notifyListeners();
  }

  Future<void> setCustomApiPostsArrayPath(String value) async {
    _customApiPostsArrayPath = value.trim();
    await _prefs?.setString(_keyCustomApiPostsArrayPath, _customApiPostsArrayPath);
    notifyListeners();
  }

  Future<void> setCustomApiMediaArrayPath(String value) async {
    _customApiMediaArrayPath = value.trim();
    await _prefs?.setString(_keyCustomApiMediaArrayPath, _customApiMediaArrayPath);
    notifyListeners();
  }

  Future<void> saveCustomApiDiscovery({
    required String docsTitle,
    required List<DiscoveredApiEndpoint> endpoints,
  }) async {
    _customApiDocsTitle = docsTitle.trim();
    _customApiDiscoveredEndpoints = List<DiscoveredApiEndpoint>.from(endpoints);
    await _prefs?.setString(_keyCustomApiDocsTitle, _customApiDocsTitle);
    await _prefs?.setString(
      _keyCustomApiDiscoveredEndpoints,
      jsonEncode(_customApiDiscoveredEndpoints.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> toggleDiscoveredApiEndpoint(int index, bool enabled) async {
    if (index < 0 || index >= _customApiDiscoveredEndpoints.length) return;
    _customApiDiscoveredEndpoints =
        List<DiscoveredApiEndpoint>.from(_customApiDiscoveredEndpoints)
          ..[index] = _customApiDiscoveredEndpoints[index].copyWith(
            enabled: enabled,
          );
    await _prefs?.setString(
      _keyCustomApiDiscoveredEndpoints,
      jsonEncode(_customApiDiscoveredEndpoints.map((e) => e.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> clearCustomApiSettings() async {
    _customApiEnabled = false;
    _customApiBaseUrl = '';
    _customApiProfileTemplate = '';
    _customApiPostsTemplate = '';
    _customApiHeadersJson = '';
    _customApiNamePath = r'$.name';
    _customApiAvatarPath = r'$.avatar';
    _customApiHeaderPath = r'$.header';
    _customApiPostsArrayPath = r'$.posts';
    _customApiMediaArrayPath = r'$.media';
    _customApiDocsTitle = '';
    _customApiDiscoveredEndpoints = [];

    await Future.wait([
      _prefs?.setBool(_keyCustomApiEnabled, false) ?? Future.value(),
      _prefs?.remove(_keyCustomApiBaseUrl) ?? Future.value(),
      _prefs?.remove(_keyCustomApiProfileTemplate) ?? Future.value(),
      _prefs?.remove(_keyCustomApiPostsTemplate) ?? Future.value(),
      _prefs?.remove(_keyCustomApiHeadersJson) ?? Future.value(),
      _prefs?.setString(_keyCustomApiNamePath, r'$.name') ?? Future.value(),
      _prefs?.setString(_keyCustomApiAvatarPath, r'$.avatar') ?? Future.value(),
      _prefs?.setString(_keyCustomApiHeaderPath, r'$.header') ?? Future.value(),
      _prefs?.setString(_keyCustomApiPostsArrayPath, r'$.posts') ?? Future.value(),
      _prefs?.setString(_keyCustomApiMediaArrayPath, r'$.media') ?? Future.value(),
      _prefs?.remove(_keyCustomApiDocsTitle) ?? Future.value(),
      _prefs?.remove(_keyCustomApiDiscoveredEndpoints) ?? Future.value(),
    ]);
    notifyListeners();
  }

  Future<void> setLiquidGlassNav(bool value) async {
    _liquidGlassNav = value;
    await _prefs?.setBool(_keyLiquidGlassNav, value);
    _bumpShell();
    notifyListeners();
  }

  Future<void> setAutoHideBottomBar(bool value) async {
    _autoHideBottomBar = value;
    await _prefs?.setBool(_keyAutoHideBottomBar, value);
    _bumpShell();
    notifyListeners();
  }

  Future<void> setInlineVideoAutoplay(InlineVideoAutoplay value) async {
    _inlineVideoAutoplay = value;
    await _prefs?.setString(_keyInlineVideoAutoplay, value.name);
    notifyListeners();
  }

  Future<void> setCompactPosts(bool value) async {
    _compactPosts = value;
    await _prefs?.setBool(_keyCompactMode, value);
    notifyListeners();
  }

  Future<void> setCompactThumbnailOnLeft(bool value) async {
    _compactThumbnailOnLeft = value;
    await _prefs?.setBool(_keyCompactThumbOnLeft, value);
    notifyListeners();
  }

  Future<void> setShowUpvotePercentage(bool value) async {
    _showUpvotePercentage = value;
    await _prefs?.setBool(_keyShowUpvotePct, value);
    notifyListeners();
  }

  Future<void> setCommentThreadTheme(String themeId) async {
    _commentThreadThemeId = themeId;
    await _prefs?.setString(_keyCommentThreadTheme, themeId);
    notifyListeners();
  }

  Future<void> setBoldPostTitles(bool value) async {
    _boldPostTitles = value;
    await _prefs?.setBool(_keyBoldTitles, value);
    notifyListeners();
  }

  Future<void> setBlurNsfw(bool value) async {
    _blurNsfw = value;
    await _prefs?.setBool(_keyBlurNsfw, value);
    notifyListeners();
  }

  Future<void> setBlurSpoilers(bool value) async {
    _blurSpoilers = value;
    await _prefs?.setBool(_keyBlurSpoilers, value);
    notifyListeners();
  }

  Future<void> setCollapsePinnedComments(bool value) async {
    _collapsePinnedComments = value;
    await _prefs?.setBool(_keyCollapsePinned, value);
    notifyListeners();
  }

  Future<void> setVoteArrowsUseAccent(bool value) async {
    _voteArrowsUseAccent = value;
    await _prefs?.setBool(_keyVoteArrowsAccent, value);
    _bumpShell();
    notifyListeners();
  }

  Future<void> setHideUsername(bool value) async {
    _hideUsername = value;
    await _prefs?.setBool(_keyHideUsername, value);
    _bumpShell();
    notifyListeners();
  }

  Future<void> setAutoCheckUpdates(bool value) async {
    _autoCheckUpdates = value;
    await _prefs?.setBool(_keyAutoCheckUpdates, value);
    notifyListeners();
  }

  Future<void> setSkippedUpdateVersion(String version) async {
    _skippedUpdateVersion = UpdateCheckerService.normalizeVersion(version);
    await _prefs?.setString(_keySkippedUpdateVersion, _skippedUpdateVersion);
    notifyListeners();
  }

  Future<void> markUpdateCheckedNow() async {
    _lastUpdateCheckMs = DateTime.now().millisecondsSinceEpoch;
    await _prefs?.setInt(_keyLastUpdateCheckMs, _lastUpdateCheckMs);
  }

  void setAvailableUpdate(AthenaReleaseInfo? release) {
    _availableUpdate = release;
    notifyListeners();
  }

  Future<void> addCustomMultireddit({
    required String name,
    required List<String> subreddits,
  }) async {
    final cleanName = name.trim();
    final cleanSubs = subreddits
        .map((s) => s.trim().replaceFirst(RegExp(r'^r/'), ''))
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    if (cleanName.isEmpty || cleanSubs.isEmpty) return;
    _customMultireddits.removeWhere(
      (m) => m.name.toLowerCase() == cleanName.toLowerCase(),
    );
    _customMultireddits.add(
      RedditMultireddit(
        name: cleanName,
        displayName: cleanName,
        path: '/local/m/$cleanName',
        subreddits: cleanSubs,
        isLocal: true,
      ),
    );
    await _prefs?.setString(
      _keyCustomMultis,
      jsonEncode(_customMultireddits.map((m) => m.toJson()).toList()),
    );
    notifyListeners();
  }

  Future<void> removeCustomMultireddit(String name) async {
    _customMultireddits.removeWhere(
      (m) => m.name.toLowerCase() == name.toLowerCase(),
    );
    await _prefs?.setString(
      _keyCustomMultis,
      jsonEncode(_customMultireddits.map((m) => m.toJson()).toList()),
    );
    notifyListeners();
  }

  // --- Browser & uBlock Shield setters ---
  Future<void> setUseInAppBrowser(bool value) async {
    _useInAppBrowser = value;
    await _prefs?.setBool(_keyUseInAppBrowser, value);
    notifyListeners();
  }

  Future<void> setUBlockEnabled(bool value) async {
    _ublockEnabled = value;
    await _prefs?.setBool(_keyUBlockEnabled, value);
    notifyListeners();
  }

  Future<void> setUBlockCosmeticFiltering(bool value) async {
    _ublockCosmeticFiltering = value;
    await _prefs?.setBool(_keyUBlockCosmetic, value);
    notifyListeners();
  }

  Future<void> setUBlockBlockAnnoyances(bool value) async {
    _ublockBlockAnnoyances = value;
    await _prefs?.setBool(_keyUBlockAnnoyances, value);
    notifyListeners();
  }

  Future<void> setUBlockStripTrackingParams(bool value) async {
    _ublockStripTrackingParams = value;
    await _prefs?.setBool(_keyUBlockStripTracking, value);
    notifyListeners();
  }

  Future<void> setUBlockCustomRules(String rules) async {
    _ublockCustomRules = rules;
    await _prefs?.setString(_keyUBlockCustomRules, rules);
    final remoteBody = await _loadRemoteUBlockListMigratingPrefs();
    await ublock.rebuildAsync(
      customFilters: _ublockCustomRules,
      remoteFilters: remoteBody,
    );
    notifyListeners();
  }

  Future<int> importRemoteUBlockFilterList(String url) async {
    final body = await UBlockEngine.fetchFilterListFromUrl(
      url,
      client: httpClient,
    );
    _ublockRemoteListUrl = url.trim();
    await _prefs?.setString(_keyUBlockRemoteUrl, _ublockRemoteListUrl);
    final file = await _ublockRemoteFile();
    if (file != null) {
      await file.writeAsString(body, flush: true);
      await _prefs?.remove(_keyUBlockRemoteBody);
    }
    await ublock.rebuildAsync(
      customFilters: _ublockCustomRules,
      remoteFilters: body,
    );
    notifyListeners();
    return ublock.totalRulesCount;
  }

  Future<void> toggleUBlockForDomain(String domain) async {
    final clean = domain.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (_ublockDisabledDomains.contains(clean)) {
      _ublockDisabledDomains.remove(clean);
    } else {
      _ublockDisabledDomains.add(clean);
    }
    await _prefs?.setStringList(
      _keyUBlockDisabledDomains,
      _ublockDisabledDomains.toList(),
    );
    notifyListeners();
  }

  // --- Swipe Gesture setters ---
  Future<void> setSwipeAction({
    SwipeAction? rightShort,
    SwipeAction? rightLong,
    SwipeAction? leftShort,
    SwipeAction? leftLong,
  }) async {
    if (rightShort != null) {
      _swipeRightShort = rightShort;
      await _prefs?.setString(_keySwipeRightShort, rightShort.name);
    }
    if (rightLong != null) {
      _swipeRightLong = rightLong;
      await _prefs?.setString(_keySwipeRightLong, rightLong.name);
    }
    if (leftShort != null) {
      _swipeLeftShort = leftShort;
      await _prefs?.setString(_keySwipeLeftShort, leftShort.name);
    }
    if (leftLong != null) {
      _swipeLeftLong = leftLong;
      await _prefs?.setString(_keySwipeLeftLong, leftLong.name);
    }
    notifyListeners();
  }

  Future<void> recordSubredditVisit(String subreddit) async {
    final clean = subreddit.trim();
    if (clean.isEmpty ||
        clean.toLowerCase() == 'home' ||
        clean.toLowerCase() == 'popular' ||
        clean.toLowerCase() == 'all') {
      return;
    }
    _recentSubreddits.removeWhere((s) => s.toLowerCase() == clean.toLowerCase());
    _recentSubreddits.insert(0, clean);
    if (_recentSubreddits.length > 20) {
      _recentSubreddits = _recentSubreddits.sublist(0, 20);
    }
    await _prefs?.setStringList(_keyRecentSubreddits, _recentSubreddits);
    notifyListeners();
  }

  Future<void> toggleFavoriteSubreddit(String subreddit) async {
    final clean = subreddit.trim();
    if (clean.isEmpty) return;
    final idx = _favoriteSubreddits
        .indexWhere((s) => s.toLowerCase() == clean.toLowerCase());
    if (idx >= 0) {
      _favoriteSubreddits.removeAt(idx);
    } else {
      _favoriteSubreddits.add(clean);
    }
    await _prefs?.setStringList(_keyFavorites, _favoriteSubreddits);
    notifyListeners();
  }

  bool isFavoriteSubreddit(String subreddit) => _favoriteSubreddits
      .any((s) => s.toLowerCase() == subreddit.trim().toLowerCase());

  Future<void> addFilteredKeyword(String keyword) async {
    final clean = keyword.trim().toLowerCase();
    if (clean.isEmpty || _filteredKeywords.contains(clean)) return;
    _filteredKeywords = [..._filteredKeywords, clean];
    await _prefs?.setStringList(_keyFilteredKeywords, _filteredKeywords);
    notifyListeners();
  }

  Future<void> removeFilteredKeyword(String keyword) async {
    _filteredKeywords = _filteredKeywords.where((k) => k != keyword).toList();
    await _prefs?.setStringList(_keyFilteredKeywords, _filteredKeywords);
    notifyListeners();
  }

  Future<void> addFilteredSubreddit(String subreddit) async {
    final clean =
        subreddit.trim().toLowerCase().replaceFirst(RegExp(r'^r/'), '');
    if (clean.isEmpty || _filteredSubreddits.contains(clean)) return;
    _filteredSubreddits = [..._filteredSubreddits, clean];
    await _prefs?.setStringList(_keyFilteredSubreddits, _filteredSubreddits);
    notifyListeners();
  }

  Future<void> removeFilteredSubreddit(String subreddit) async {
    _filteredSubreddits =
        _filteredSubreddits.where((s) => s != subreddit).toList();
    await _prefs?.setStringList(_keyFilteredSubreddits, _filteredSubreddits);
    notifyListeners();
  }

  Future<void> addFilteredUser(String username) async {
    final clean =
        username.trim().toLowerCase().replaceFirst(RegExp(r'^u/'), '');
    if (clean.isEmpty || _filteredUsers.contains(clean)) return;
    _filteredUsers = [..._filteredUsers, clean];
    await _prefs?.setStringList(_keyFilteredUsers, _filteredUsers);
    notifyListeners();
  }

  Future<void> removeFilteredUser(String username) async {
    _filteredUsers = _filteredUsers.where((u) => u != username).toList();
    await _prefs?.setStringList(_keyFilteredUsers, _filteredUsers);
    notifyListeners();
  }

  bool isPostFiltered(RedditPost post) {
    if (_hiddenPostIds.contains(post.id)) return true;
    if (_filteredSubreddits.contains(post.subreddit.toLowerCase())) return true;
    if (_filteredUsers.contains(post.author.toLowerCase())) return true;
    final titleLower = post.title.toLowerCase();
    for (final kw in _filteredKeywords) {
      if (titleLower.contains(kw)) return true;
    }
    return false;
  }

  Future<void> markPostHidden(RedditPost post) async {
    _hiddenPostIds.remove(post.id);
    _hiddenPostIds.add(post.id);
    while (_hiddenPostIds.length > _maxHiddenPostIds) {
      _hiddenPostIds.remove(_hiddenPostIds.first);
    }
    await _prefs?.setStringList(_keyHiddenPostIds, _hiddenPostIds.toList());
    notifyListeners();
    if (activeSession != null) {
      try {
        await api.hidePost(
          fullname: post.fullname,
          config: _spoofConfig,
          session: activeSession,
          onRefreshSession: refreshActiveSession,
        );
      } catch (_) {}
    }
  }

  /// Hide all already-read posts in the current listing.
  Future<int> hideAllReadPosts(List<RedditPost> currentPosts) async {
    var count = 0;
    for (final p in currentPosts) {
      if (_readPostIds.contains(p.id) && _hiddenPostIds.add(p.id)) {
        count++;
      }
    }
    while (_hiddenPostIds.length > _maxHiddenPostIds) {
      _hiddenPostIds.remove(_hiddenPostIds.first);
    }
    if (count > 0) {
      await _prefs?.setStringList(_keyHiddenPostIds, _hiddenPostIds.toList());
      notifyListeners();
    }
    return count;
  }

  Future<void> markPostRead(RedditPost post) async {
    final alreadyRead = _readPostIds.contains(post.id);
    // Keep insertion order as LRU so eviction drops the OLDEST entries, never new ones!
    if (alreadyRead) {
      _readPostIds.remove(post.id);
    }
    _readPostIds.add(post.id);
    while (_readPostIds.length > _maxReadPostIds) {
      _readPostIds.remove(_readPostIds.first);
    }

    _recentlyReadPosts.removeWhere((p) => p['id'] == post.id);
    _recentlyReadPosts.insert(0, {
      'id': post.id,
      'title': post.title,
      'subreddit': post.subreddit,
      'permalink': post.permalink,
      'author': post.author,
      'score': post.score,
      'numComments': post.numComments,
      'readAt': DateTime.now().toIso8601String(),
    });
    if (_recentlyReadPosts.length > 100) {
      _recentlyReadPosts.removeRange(100, _recentlyReadPosts.length);
    }

    if (!alreadyRead) {
      _readIdsDirty = true;
      unawaited(synccit.markRead(morphe: _morphe, postId: post.id));
    }
    _recentPostsDirty = true;
    _scheduleReadHistoryPersist();
  }

  void _scheduleReadHistoryPersist() {
    _readPersistTimer?.cancel();
    _readPersistTimer = Timer(const Duration(milliseconds: 1500), () {
      unawaited(flushPendingWrites());
    });
  }

  Future<void> setSavedCategory(String postId, String category) async {
    _savedCategories.remove(postId);
    _savedCategories[postId] = category;
    while (_savedCategories.length > _maxSavedCategories) {
      _savedCategories.remove(_savedCategories.keys.first);
    }
    await _prefs?.setString(_keySavedCategories, jsonEncode(_savedCategories));
    notifyListeners();
  }

  void recordCrash(String entry) {
    final truncated =
        entry.length > 2000 ? '${entry.substring(0, 2000)}…' : entry;
    final stamped = '[${DateTime.now().toIso8601String()}] $truncated';
    _crashLogs.insert(0, stamped);
    if (_crashLogs.length > 50) {
      _crashLogs.removeRange(50, _crashLogs.length);
    }
    // Defer notification to post-frame via crashLogRevision so FlutterError.onError
    // during build/layout can NEVER trigger a re-entrant setState/notifyListeners loop!
    if (_initialized && !_crashNotifyScheduled && !_disposed) {
      _crashNotifyScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _crashNotifyScheduled = false;
        if (!_disposed) {
          crashLogRevision.value++;
        }
      });
    }
  }

  void clearCrashLogs() {
    _crashLogs.clear();
    crashLogRevision.value++;
    notifyListeners();
  }

  String exportSettingsJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'Athena',
      'themeId': _themeId,
      'customAccentHex': _customAccentHex,
      'liquidGlassNav': _liquidGlassNav,
      'autoHideBottomBar': _autoHideBottomBar,
      'inlineVideoAutoplay': _inlineVideoAutoplay.name,
      'compactPosts': _compactPosts,
      'boldPostTitles': _boldPostTitles,
      'hideUsername': _hideUsername,
      'autoCheckUpdates': _autoCheckUpdates,
      'useInAppBrowser': _useInAppBrowser,
      'ublock': {
        'enabled': _ublockEnabled,
        'cosmetic': _ublockCosmeticFiltering,
        'annoyances': _ublockBlockAnnoyances,
        'stripTracking': _ublockStripTrackingParams,
        'customRules': _ublockCustomRules,
      },
      'swipeGestures': {
        'rightShort': _swipeRightShort.name,
        'rightLong': _swipeRightLong.name,
        'leftShort': _swipeLeftShort.name,
        'leftLong': _swipeLeftLong.name,
      },
      'favoriteSubreddits': _favoriteSubreddits,
      'filteredKeywords': _filteredKeywords,
      'filteredSubreddits': _filteredSubreddits,
      'filteredUsers': _filteredUsers,
      'spoofClient': _spoofConfig.toJson(),
      'morpheTweaks': _morphe.toJson(),
    });
  }
}
