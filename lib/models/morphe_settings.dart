import 'dart:convert';

enum InlinePreviewSize {
  compact('Compact', 140),
  balanced('Balanced', 220),
  large('Large', 320);

  final String label;
  final double maxHeight;
  const InlinePreviewSize(this.label, this.maxHeight);

  static InlinePreviewSize fromName(String? value) {
    return InlinePreviewSize.values.firstWhere(
      (e) => e.name == value,
      orElse: () => InlinePreviewSize.balanced,
    );
  }
}

enum InlinePreviewAlignment {
  left('Left'),
  center('Center'),
  right('Right');

  final String label;
  const InlinePreviewAlignment(this.label);

  static InlinePreviewAlignment fromName(String? value) {
    return InlinePreviewAlignment.values.firstWhere(
      (e) => e.name == value,
      orElse: () => InlinePreviewAlignment.center,
    );
  }
}

enum MediaTapAction {
  imageViewer('Image viewer'),
  videoViewer('Video viewer'),
  externalBrowser('External browser');

  final String label;
  const MediaTapAction(this.label);

  static MediaTapAction fromName(String? value, MediaTapAction fallback) {
    return MediaTapAction.values.firstWhere(
      (e) => e.name == value,
      orElse: () => fallback,
    );
  }
}

enum ExternalImageHost {
  imgur('Imgur (default)'),
  imgbb('ImgBB (API key)');

  final String label;
  const ExternalImageHost(this.label);

  static ExternalImageHost fromName(String? value) {
    return ExternalImageHost.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ExternalImageHost.imgur,
    );
  }
}

/// Complete preferences model covering all Boost for Reddit patches from
/// `brealorg/breal-morphe-patches` (v1.4.123, 48 Boost patches).
class MorpheTweaksSettings {
  // Media previews
  final bool inlineMediaPreviewsEnabled;
  final InlinePreviewSize inlinePreviewSize;
  final InlinePreviewAlignment inlinePreviewAlignment;
  final bool inlinePreviewShowSourceText;
  final bool animateGalleryPreviews;

  // Image & video viewer
  /// 12 = original Boost (15% drag, no quick flick),
  /// 50 = quick flicks + 15% drag,
  /// 100 (default) = quick flicks + 10% drag threshold.
  final int imageDismissSensitivity;
  final bool videoRewindBackBuffer;
  final bool fixVideoDownloadAudio;
  final bool visibleDownloadCompleteNotification;

  // Open behavior & links
  final MediaTapAction directRedditGifTapAction;
  final MediaTapAction giphyPreviewTapAction;
  final MediaTapAction staticPreviewTapAction;
  final bool openRedditImageLinksInApp;
  final bool youtubePlaybackExternalFallback;
  final bool resolveSLinks;
  final bool archiveLinksInContextMenu;

  // Media uploads & composer
  final ExternalImageHost commentImageHost;
  final String imgurClientId;
  final String imgBbApiKey;
  final bool restoreGifUrlInsertion;
  final bool supportKeyboardGifInsertion;

  // Feed & discovery
  final bool fixRAllJsonEndpoint;
  final bool autoLoadNextPageAfterFiltered;
  final bool showEndOfFeedFooter;
  final bool fixRandomSubreddit;
  final bool searchDefaultDiscovery;
  final bool searchOpenKeyboardOnEntry;
  final bool restoreSidebarTrending;
  final int sidebarTrendingLimit;

  // Comments & formatting
  final bool fixCodeBlockRendering;
  final bool cleanCommentsToolbar;
  final bool readableFlairContrast;
  final bool fastGiphyMp4Loading;
  final bool fixRedgifsApi;

  // Navigation & interface
  final bool standardizeBottomNavigation;
  final bool anchorSnackbarsAboveNav;
  final bool fabNestedScrollClearance;
  final bool removeObsoleteProfileTabs;
  final bool preferHighRefreshRate;
  final bool themeSettingsIcons;
  final bool materialSettingsLayout;

  // Recovery & archives (opt-in OFF by default matching Morphe policy)
  final bool autoUndeleteRedditContent;
  final bool autoUndeleteImgurImages;

  // Login, sync & developer
  final bool modifyLoginWebView;
  final String customSynccitUrl;
  final String synccitUsername;
  final String synccitAuthCode;
  final bool hookExceptionHandler;

  const MorpheTweaksSettings({
    this.inlineMediaPreviewsEnabled = true,
    this.inlinePreviewSize = InlinePreviewSize.balanced,
    this.inlinePreviewAlignment = InlinePreviewAlignment.center,
    this.inlinePreviewShowSourceText = false,
    this.animateGalleryPreviews = true,
    this.imageDismissSensitivity = 100,
    this.videoRewindBackBuffer = true,
    this.fixVideoDownloadAudio = true,
    this.visibleDownloadCompleteNotification = true,
    this.directRedditGifTapAction = MediaTapAction.imageViewer,
    this.giphyPreviewTapAction = MediaTapAction.videoViewer,
    this.staticPreviewTapAction = MediaTapAction.imageViewer,
    this.openRedditImageLinksInApp = true,
    this.youtubePlaybackExternalFallback = true,
    this.resolveSLinks = true,
    this.archiveLinksInContextMenu = true,
    this.commentImageHost = ExternalImageHost.imgur,
    this.imgurClientId = '',
    this.imgBbApiKey = '',
    this.restoreGifUrlInsertion = true,
    this.supportKeyboardGifInsertion = true,
    this.fixRAllJsonEndpoint = true,
    this.autoLoadNextPageAfterFiltered = true,
    this.showEndOfFeedFooter = true,
    this.fixRandomSubreddit = true,
    this.searchDefaultDiscovery = true,
    this.searchOpenKeyboardOnEntry = false,
    this.restoreSidebarTrending = true,
    this.sidebarTrendingLimit = 10,
    this.fixCodeBlockRendering = true,
    this.cleanCommentsToolbar = true,
    this.readableFlairContrast = true,
    this.fastGiphyMp4Loading = true,
    this.fixRedgifsApi = true,
    this.standardizeBottomNavigation = true,
    this.anchorSnackbarsAboveNav = true,
    this.fabNestedScrollClearance = true,
    this.removeObsoleteProfileTabs = true,
    this.preferHighRefreshRate = true,
    this.themeSettingsIcons = true,
    this.materialSettingsLayout = true,
    this.autoUndeleteRedditContent = false,
    this.autoUndeleteImgurImages = false,
    this.modifyLoginWebView = true,
    this.customSynccitUrl = 'https://api.synccit.com/api.php',
    this.synccitUsername = '',
    this.synccitAuthCode = '',
    this.hookExceptionHandler = false,
  });

  MorpheTweaksSettings copyWith({
    bool? inlineMediaPreviewsEnabled,
    InlinePreviewSize? inlinePreviewSize,
    InlinePreviewAlignment? inlinePreviewAlignment,
    bool? inlinePreviewShowSourceText,
    bool? animateGalleryPreviews,
    int? imageDismissSensitivity,
    bool? videoRewindBackBuffer,
    bool? fixVideoDownloadAudio,
    bool? visibleDownloadCompleteNotification,
    MediaTapAction? directRedditGifTapAction,
    MediaTapAction? giphyPreviewTapAction,
    MediaTapAction? staticPreviewTapAction,
    bool? openRedditImageLinksInApp,
    bool? youtubePlaybackExternalFallback,
    bool? resolveSLinks,
    bool? archiveLinksInContextMenu,
    ExternalImageHost? commentImageHost,
    String? imgurClientId,
    String? imgBbApiKey,
    bool? restoreGifUrlInsertion,
    bool? supportKeyboardGifInsertion,
    bool? fixRAllJsonEndpoint,
    bool? autoLoadNextPageAfterFiltered,
    bool? showEndOfFeedFooter,
    bool? fixRandomSubreddit,
    bool? searchDefaultDiscovery,
    bool? searchOpenKeyboardOnEntry,
    bool? restoreSidebarTrending,
    int? sidebarTrendingLimit,
    bool? fixCodeBlockRendering,
    bool? cleanCommentsToolbar,
    bool? readableFlairContrast,
    bool? fastGiphyMp4Loading,
    bool? fixRedgifsApi,
    bool? standardizeBottomNavigation,
    bool? anchorSnackbarsAboveNav,
    bool? fabNestedScrollClearance,
    bool? removeObsoleteProfileTabs,
    bool? preferHighRefreshRate,
    bool? themeSettingsIcons,
    bool? materialSettingsLayout,
    bool? autoUndeleteRedditContent,
    bool? autoUndeleteImgurImages,
    bool? modifyLoginWebView,
    String? customSynccitUrl,
    String? synccitUsername,
    String? synccitAuthCode,
    bool? hookExceptionHandler,
  }) {
    return MorpheTweaksSettings(
      inlineMediaPreviewsEnabled:
          inlineMediaPreviewsEnabled ?? this.inlineMediaPreviewsEnabled,
      inlinePreviewSize: inlinePreviewSize ?? this.inlinePreviewSize,
      inlinePreviewAlignment:
          inlinePreviewAlignment ?? this.inlinePreviewAlignment,
      inlinePreviewShowSourceText:
          inlinePreviewShowSourceText ?? this.inlinePreviewShowSourceText,
      animateGalleryPreviews:
          animateGalleryPreviews ?? this.animateGalleryPreviews,
      imageDismissSensitivity:
          imageDismissSensitivity ?? this.imageDismissSensitivity,
      videoRewindBackBuffer:
          videoRewindBackBuffer ?? this.videoRewindBackBuffer,
      fixVideoDownloadAudio:
          fixVideoDownloadAudio ?? this.fixVideoDownloadAudio,
      visibleDownloadCompleteNotification:
          visibleDownloadCompleteNotification ??
              this.visibleDownloadCompleteNotification,
      directRedditGifTapAction:
          directRedditGifTapAction ?? this.directRedditGifTapAction,
      giphyPreviewTapAction:
          giphyPreviewTapAction ?? this.giphyPreviewTapAction,
      staticPreviewTapAction:
          staticPreviewTapAction ?? this.staticPreviewTapAction,
      openRedditImageLinksInApp:
          openRedditImageLinksInApp ?? this.openRedditImageLinksInApp,
      youtubePlaybackExternalFallback: youtubePlaybackExternalFallback ??
          this.youtubePlaybackExternalFallback,
      resolveSLinks: resolveSLinks ?? this.resolveSLinks,
      archiveLinksInContextMenu:
          archiveLinksInContextMenu ?? this.archiveLinksInContextMenu,
      commentImageHost: commentImageHost ?? this.commentImageHost,
      imgurClientId: imgurClientId ?? this.imgurClientId,
      imgBbApiKey: imgBbApiKey ?? this.imgBbApiKey,
      restoreGifUrlInsertion:
          restoreGifUrlInsertion ?? this.restoreGifUrlInsertion,
      supportKeyboardGifInsertion:
          supportKeyboardGifInsertion ?? this.supportKeyboardGifInsertion,
      fixRAllJsonEndpoint: fixRAllJsonEndpoint ?? this.fixRAllJsonEndpoint,
      autoLoadNextPageAfterFiltered:
          autoLoadNextPageAfterFiltered ?? this.autoLoadNextPageAfterFiltered,
      showEndOfFeedFooter: showEndOfFeedFooter ?? this.showEndOfFeedFooter,
      fixRandomSubreddit: fixRandomSubreddit ?? this.fixRandomSubreddit,
      searchDefaultDiscovery:
          searchDefaultDiscovery ?? this.searchDefaultDiscovery,
      searchOpenKeyboardOnEntry:
          searchOpenKeyboardOnEntry ?? this.searchOpenKeyboardOnEntry,
      restoreSidebarTrending:
          restoreSidebarTrending ?? this.restoreSidebarTrending,
      sidebarTrendingLimit: sidebarTrendingLimit ?? this.sidebarTrendingLimit,
      fixCodeBlockRendering:
          fixCodeBlockRendering ?? this.fixCodeBlockRendering,
      cleanCommentsToolbar: cleanCommentsToolbar ?? this.cleanCommentsToolbar,
      readableFlairContrast:
          readableFlairContrast ?? this.readableFlairContrast,
      fastGiphyMp4Loading: fastGiphyMp4Loading ?? this.fastGiphyMp4Loading,
      fixRedgifsApi: fixRedgifsApi ?? this.fixRedgifsApi,
      standardizeBottomNavigation:
          standardizeBottomNavigation ?? this.standardizeBottomNavigation,
      anchorSnackbarsAboveNav:
          anchorSnackbarsAboveNav ?? this.anchorSnackbarsAboveNav,
      fabNestedScrollClearance:
          fabNestedScrollClearance ?? this.fabNestedScrollClearance,
      removeObsoleteProfileTabs:
          removeObsoleteProfileTabs ?? this.removeObsoleteProfileTabs,
      preferHighRefreshRate:
          preferHighRefreshRate ?? this.preferHighRefreshRate,
      themeSettingsIcons: themeSettingsIcons ?? this.themeSettingsIcons,
      materialSettingsLayout:
          materialSettingsLayout ?? this.materialSettingsLayout,
      autoUndeleteRedditContent:
          autoUndeleteRedditContent ?? this.autoUndeleteRedditContent,
      autoUndeleteImgurImages:
          autoUndeleteImgurImages ?? this.autoUndeleteImgurImages,
      modifyLoginWebView: modifyLoginWebView ?? this.modifyLoginWebView,
      customSynccitUrl: customSynccitUrl ?? this.customSynccitUrl,
      synccitUsername: synccitUsername ?? this.synccitUsername,
      synccitAuthCode: synccitAuthCode ?? this.synccitAuthCode,
      hookExceptionHandler: hookExceptionHandler ?? this.hookExceptionHandler,
    );
  }

  Map<String, dynamic> toJson() => {
        'inlineMediaPreviewsEnabled': inlineMediaPreviewsEnabled,
        'inlinePreviewSize': inlinePreviewSize.name,
        'inlinePreviewAlignment': inlinePreviewAlignment.name,
        'inlinePreviewShowSourceText': inlinePreviewShowSourceText,
        'animateGalleryPreviews': animateGalleryPreviews,
        'imageDismissSensitivity': imageDismissSensitivity,
        'videoRewindBackBuffer': videoRewindBackBuffer,
        'fixVideoDownloadAudio': fixVideoDownloadAudio,
        'visibleDownloadCompleteNotification':
            visibleDownloadCompleteNotification,
        'directRedditGifTapAction': directRedditGifTapAction.name,
        'giphyPreviewTapAction': giphyPreviewTapAction.name,
        'staticPreviewTapAction': staticPreviewTapAction.name,
        'openRedditImageLinksInApp': openRedditImageLinksInApp,
        'youtubePlaybackExternalFallback': youtubePlaybackExternalFallback,
        'resolveSLinks': resolveSLinks,
        'archiveLinksInContextMenu': archiveLinksInContextMenu,
        'commentImageHost': commentImageHost.name,
        'imgurClientId': imgurClientId,
        'imgBbApiKey': imgBbApiKey,
        'restoreGifUrlInsertion': restoreGifUrlInsertion,
        'supportKeyboardGifInsertion': supportKeyboardGifInsertion,
        'fixRAllJsonEndpoint': fixRAllJsonEndpoint,
        'autoLoadNextPageAfterFiltered': autoLoadNextPageAfterFiltered,
        'showEndOfFeedFooter': showEndOfFeedFooter,
        'fixRandomSubreddit': fixRandomSubreddit,
        'searchDefaultDiscovery': searchDefaultDiscovery,
        'searchOpenKeyboardOnEntry': searchOpenKeyboardOnEntry,
        'restoreSidebarTrending': restoreSidebarTrending,
        'sidebarTrendingLimit': sidebarTrendingLimit,
        'fixCodeBlockRendering': fixCodeBlockRendering,
        'cleanCommentsToolbar': cleanCommentsToolbar,
        'readableFlairContrast': readableFlairContrast,
        'fastGiphyMp4Loading': fastGiphyMp4Loading,
        'fixRedgifsApi': fixRedgifsApi,
        'standardizeBottomNavigation': standardizeBottomNavigation,
        'anchorSnackbarsAboveNav': anchorSnackbarsAboveNav,
        'fabNestedScrollClearance': fabNestedScrollClearance,
        'removeObsoleteProfileTabs': removeObsoleteProfileTabs,
        'preferHighRefreshRate': preferHighRefreshRate,
        'themeSettingsIcons': themeSettingsIcons,
        'materialSettingsLayout': materialSettingsLayout,
        'autoUndeleteRedditContent': autoUndeleteRedditContent,
        'autoUndeleteImgurImages': autoUndeleteImgurImages,
        'modifyLoginWebView': modifyLoginWebView,
        'customSynccitUrl': customSynccitUrl,
        'synccitUsername': synccitUsername,
        'synccitAuthCode': synccitAuthCode,
        'hookExceptionHandler': hookExceptionHandler,
      };

  factory MorpheTweaksSettings.fromJson(Map<String, dynamic> j) {
    bool b(String key, bool fallback) => (j[key] as bool?) ?? fallback;
    int i(String key, int fallback) => (j[key] as num?)?.toInt() ?? fallback;
    String s(String key, String fallback) => (j[key] as String?) ?? fallback;

    return MorpheTweaksSettings(
      inlineMediaPreviewsEnabled: b('inlineMediaPreviewsEnabled', true),
      inlinePreviewSize:
          InlinePreviewSize.fromName(j['inlinePreviewSize'] as String?),
      inlinePreviewAlignment: InlinePreviewAlignment.fromName(
        j['inlinePreviewAlignment'] as String?,
      ),
      inlinePreviewShowSourceText: b('inlinePreviewShowSourceText', false),
      animateGalleryPreviews: b('animateGalleryPreviews', true),
      imageDismissSensitivity: i('imageDismissSensitivity', 100).clamp(12, 100),
      videoRewindBackBuffer: b('videoRewindBackBuffer', true),
      fixVideoDownloadAudio: b('fixVideoDownloadAudio', true),
      visibleDownloadCompleteNotification:
          b('visibleDownloadCompleteNotification', true),
      directRedditGifTapAction: MediaTapAction.fromName(
        j['directRedditGifTapAction'] as String?,
        MediaTapAction.imageViewer,
      ),
      giphyPreviewTapAction: MediaTapAction.fromName(
        j['giphyPreviewTapAction'] as String?,
        MediaTapAction.videoViewer,
      ),
      staticPreviewTapAction: MediaTapAction.fromName(
        j['staticPreviewTapAction'] as String?,
        MediaTapAction.imageViewer,
      ),
      openRedditImageLinksInApp: b('openRedditImageLinksInApp', true),
      youtubePlaybackExternalFallback:
          b('youtubePlaybackExternalFallback', true),
      resolveSLinks: b('resolveSLinks', true),
      archiveLinksInContextMenu: b('archiveLinksInContextMenu', true),
      commentImageHost:
          ExternalImageHost.fromName(j['commentImageHost'] as String?),
      imgurClientId: s('imgurClientId', ''),
      imgBbApiKey: s('imgBbApiKey', ''),
      restoreGifUrlInsertion: b('restoreGifUrlInsertion', true),
      supportKeyboardGifInsertion: b('supportKeyboardGifInsertion', true),
      fixRAllJsonEndpoint: b('fixRAllJsonEndpoint', true),
      autoLoadNextPageAfterFiltered: b('autoLoadNextPageAfterFiltered', true),
      showEndOfFeedFooter: b('showEndOfFeedFooter', true),
      fixRandomSubreddit: b('fixRandomSubreddit', true),
      searchDefaultDiscovery: b('searchDefaultDiscovery', true),
      searchOpenKeyboardOnEntry: b('searchOpenKeyboardOnEntry', false),
      restoreSidebarTrending: b('restoreSidebarTrending', true),
      sidebarTrendingLimit: i('sidebarTrendingLimit', 10).clamp(3, 25),
      fixCodeBlockRendering: b('fixCodeBlockRendering', true),
      cleanCommentsToolbar: b('cleanCommentsToolbar', true),
      readableFlairContrast: b('readableFlairContrast', true),
      fastGiphyMp4Loading: b('fastGiphyMp4Loading', true),
      fixRedgifsApi: b('fixRedgifsApi', true),
      standardizeBottomNavigation: b('standardizeBottomNavigation', true),
      anchorSnackbarsAboveNav: b('anchorSnackbarsAboveNav', true),
      fabNestedScrollClearance: b('fabNestedScrollClearance', true),
      removeObsoleteProfileTabs: b('removeObsoleteProfileTabs', true),
      preferHighRefreshRate: b('preferHighRefreshRate', true),
      themeSettingsIcons: b('themeSettingsIcons', true),
      materialSettingsLayout: b('materialSettingsLayout', true),
      autoUndeleteRedditContent: b('autoUndeleteRedditContent', false),
      autoUndeleteImgurImages: b('autoUndeleteImgurImages', false),
      modifyLoginWebView: b('modifyLoginWebView', true),
      customSynccitUrl:
          s('customSynccitUrl', 'https://api.synccit.com/api.php'),
      synccitUsername: s('synccitUsername', ''),
      synccitAuthCode: s('synccitAuthCode', ''),
      hookExceptionHandler: b('hookExceptionHandler', false),
    );
  }

  String encode() => jsonEncode(toJson());

  factory MorpheTweaksSettings.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const MorpheTweaksSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return MorpheTweaksSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const MorpheTweaksSettings();
  }
}

/// Complete catalog of all 48 Boost for Reddit patches from
/// `brealorg/breal-morphe-patches` (v1.4.123) for auditing inside Morphe Tweaks.
class MorphePatchCatalogEntry {
  final String name;
  final String category;
  final String description;
  final String integrationNote;

  const MorphePatchCatalogEntry({
    required this.name,
    required this.category,
    required this.description,
    required this.integrationNote,
  });
}

const List<MorphePatchCatalogEntry> kBoostMorphePatchCatalog = [
  MorphePatchCatalogEntry(
    name: 'Spoof client',
    category: 'Login & API',
    description: 'Uses custom OAuth client ID, Redirect URI, and User-Agent.',
    integrationNote: 'Only default Reddit auth flow in Athena.',
  ),
  MorphePatchCatalogEntry(
    name: 'Modify login WebView',
    category: 'Login & API',
    description: 'Adjusts Reddit login WebView to prevent sign-in issues.',
    integrationNote: 'Built into Spoof Client OAuth WebView (configurable).',
  ),
  MorphePatchCatalogEntry(
    name: 'Custom Synccit URL',
    category: 'Login & API',
    description: 'Supports self-hosted Synccit API endpoint for read-sync.',
    integrationNote: 'Configurable endpoint + credentials in Morphe Tweaks.',
  ),
  MorphePatchCatalogEntry(
    name: 'Add archive links to context menu',
    category: 'Links',
    description: 'Adds Open with Wayback Machine and Archive.is to link menus.',
    integrationNote: 'Active on every link & post long-press menu.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix /s/ links',
    category: 'Links',
    description: 'Resolves Reddit /s/ share links to canonical posts.',
    integrationNote: 'Resolved transparently via HTTP redirect inspection.',
  ),
  MorphePatchCatalogEntry(
    name: 'Open Reddit image links in Boost',
    category: 'Links',
    description: 'Opens i.redd.it image links directly in the in-app viewer.',
    integrationNote: 'Routes i.redd.it images into Athena Media Viewer.',
  ),
  MorphePatchCatalogEntry(
    name: 'Add Boost Search bottom navigation',
    category: 'Navigation',
    description: 'Shows five-tab bottom navigation in Search and Go To.',
    integrationNote: 'Standardized persistent 5-tab navigation shell.',
  ),
  MorphePatchCatalogEntry(
    name: 'Anchor Boost Snackbars above bottom navigation',
    category: 'Navigation',
    description: 'Displays Snackbars above the visible bottom nav bar.',
    integrationNote: 'Floating Snackbars anchored clear of nav bar.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost FAB nested scroll',
    category: 'Navigation',
    description: 'Hides/shows FAB in step with scroll on collapsing headers.',
    integrationNote: 'Scroll-reactive FAB hide/show in feeds and threads.',
  ),
  MorphePatchCatalogEntry(
    name: 'Stabilize Boost subreddit bottom navigation surface',
    category: 'Navigation',
    description: 'Proper contrast & gesture nav insets on subreddit bottom nav.',
    integrationNote: 'Edge-to-edge SafeArea + theme-tinted nav bar.',
  ),
  MorphePatchCatalogEntry(
    name: 'Standardize Boost bottom navigation',
    category: 'Navigation',
    description: 'Consistent bottom navigation across every primary screen.',
    integrationNote: 'Unified 5-tab shell across Home/Search/Subs/Inbox/Profile.',
  ),
  MorphePatchCatalogEntry(
    name: 'Standardize Boost bottom-navigation FAB clearance',
    category: 'Navigation',
    description: 'Keeps FABs clear of the bottom navigation bar.',
    integrationNote: 'Scaffold FAB positioning + bottom clearance padding.',
  ),
  MorphePatchCatalogEntry(
    name: 'Standardize Boost Home bottom navigation',
    category: 'Navigation',
    description: 'Shows 5-tab bottom navigation on Home with Home highlighted.',
    integrationNote: 'Home tab active in unified 5-tab bottom bar.',
  ),
  MorphePatchCatalogEntry(
    name: 'Standardize Boost Inbox and Profile bottom navigation',
    category: 'Navigation',
    description: 'Shows the same 5-tab bottom navigation in Inbox and Profile.',
    integrationNote: 'Inbox & Profile live in the unified 5-tab shell.',
  ),
  MorphePatchCatalogEntry(
    name: 'Animate media in Boost gallery previews',
    category: 'Media',
    description: 'Animates GIFs/videos in Reddit gallery previews.',
    integrationNote: 'Configurable in Morphe Tweaks → Media Previews.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost YouTube playback fallback',
    category: 'Media',
    description: 'Opens YouTube externally if inline playback is unavailable.',
    integrationNote: 'Automatic external YouTube handoff (configurable).',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost video rewind back buffer',
    category: 'Media',
    description: 'Keeps recent video buffered for instant 30s rewind.',
    integrationNote: 'Instant seek-back buffer in Athena Video Viewer.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix download completed notification visibility',
    category: 'Media',
    description: 'Visible notification on completion; quiet during progress.',
    integrationNote: 'Native Android NotificationChannel bridge.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix missing audio in video downloads',
    category: 'Media',
    description: 'Resolves v.redd.it DASHPlaylist.mpd audio & video streams.',
    integrationNote: 'Full MPD XML parser in MediaDownloadService.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Redgifs API',
    category: 'Media',
    description: 'Fetches fresh Redgifs v2 temporary token with matching UA.',
    integrationNote: '23h cached Redgifs token manager in RedgifsService.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix slow Giphy loading',
    category: 'Media',
    description: 'Resolves direct Giphy MP4 URLs without slow API waits.',
    integrationNote: 'Direct media.giphy.com MP4 resolver.',
  ),
  MorphePatchCatalogEntry(
    name: 'Tune Boost image dismissal',
    category: 'Media',
    description: 'Quick flick + tunable drag distance (12–100) to close viewer.',
    integrationNote: 'Exact 12–100 sensitivity slider & back-factor math.',
  ),
  MorphePatchCatalogEntry(
    name: 'Auto-load next page after filtered results',
    category: 'Feed',
    description: 'Fetches next page automatically if filters hide all posts.',
    integrationNote: 'Built into FeedScreen pagination loop.',
  ),
  MorphePatchCatalogEntry(
    name: 'Boost search default discovery',
    category: 'Feed',
    description: 'Opens Search directly onto active subreddits.',
    integrationNote: 'Active communities load immediately in Search tab.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix /r/all',
    category: 'Feed',
    description: 'Routes /r/all requests through Reddit .json endpoint.',
    integrationNote: 'Automatic .json fallback in RedditApiService.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Hide crash',
    category: 'Feed',
    description: 'Prevents list jumps and crashes when hiding read posts.',
    integrationNote: 'Immutable keyed list updates when hiding posts.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Random subreddit',
    category: 'Feed',
    description: 'Picks an active non-NSFW subreddit via seeded Reddit search.',
    integrationNote: 'Ported RandomSubredditResolver with 24-sub recents.',
  ),
  MorphePatchCatalogEntry(
    name: 'Restore Boost sidebar Trending today',
    category: 'Feed',
    description: 'Restores Trending Today with hot fallback & custom limit.',
    integrationNote: 'Shown in Subscriptions/Explore with configurable limit.',
  ),
  MorphePatchCatalogEntry(
    name: 'Show end of feed',
    category: 'Feed',
    description: 'Shows End of Feed footer with Refresh button at bottom.',
    integrationNote: 'Displayed at feed end when enabled.',
  ),
  MorphePatchCatalogEntry(
    name: 'Automatically undelete Imgur images',
    category: 'Undelete',
    description: 'Loads deleted Imgur images from Wayback Machine.',
    integrationNote: 'Opt-in (OFF by default) CDX timemap fallback.',
  ),
  MorphePatchCatalogEntry(
    name: 'Automatically undelete Reddit content',
    category: 'Undelete',
    description: 'Restores deleted posts/comments via Arctic Shift & Wayback.',
    integrationNote: 'Opt-in (OFF by default) with 60s outage cooldown.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost code block rendering',
    category: 'Comments & posting',
    description: 'Fixes fenced code blocks and URLs containing parentheses.',
    integrationNote: 'Ported CodeBlockNormalizer in RedditMarkdownView.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost comments Lemmy-style toolbar UI',
    category: 'Comments & posting',
    description: 'Avoids duplicate title above comments, preserves sort bar.',
    integrationNote: 'Clean single-toolbar post detail layout.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost native image upload',
    category: 'Comments & posting',
    description: 'Supports Reddit native / Imgur / ImgBB image uploads.',
    integrationNote: 'Configurable host + ImgBB & Imgur multipart uploaders.',
  ),
  MorphePatchCatalogEntry(
    name: 'Restore GIF URL insertion',
    category: 'Comments & posting',
    description: 'Adds Insert GIF from URL action to composer toolbar.',
    integrationNote: 'Built into comment & post composers.',
  ),
  MorphePatchCatalogEntry(
    name: 'Show inline Giphy previews in comments',
    category: 'Comments & posting',
    description: 'Renders Giphy and static image previews inline in comments.',
    integrationNote: 'Full size, alignment, tap-action & source-text controls.',
  ),
  MorphePatchCatalogEntry(
    name: 'Support keyboard GIF insertion',
    category: 'Comments & posting',
    description: 'Inserts GIFs/images from Gboard & Android keyboards.',
    integrationNote: 'Wired via Flutter ContentInsertionConfiguration.',
  ),
  MorphePatchCatalogEntry(
    name: 'Boost Morphe settings',
    category: 'Interface',
    description: 'Adds Morphe Tweaks section & searchable Material settings.',
    integrationNote: 'Dedicated Morphe Tweaks page + Settings search.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost image widget click target',
    category: 'Interface',
    description: 'Ensures image preview taps open the exact displayed post.',
    integrationNote: 'Direct post-ID binding on every media preview card.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost navigation bar overlap',
    category: 'Interface',
    description: 'Keeps bottom controls clear of Android 15+ system nav bar.',
    integrationNote: 'WindowCompat edge-to-edge + SafeArea insets.',
  ),
  MorphePatchCatalogEntry(
    name: 'Fix Boost target SDK 35 compatibility',
    category: 'Interface',
    description: 'Targets Android 15 (SDK 35) cleanly without legacy billing bugs.',
    integrationNote: 'Configured targetSdk = 35 in Gradle.',
  ),
  MorphePatchCatalogEntry(
    name: 'Prefer high refresh rate',
    category: 'Interface',
    description: 'Requests highest display refresh rate on adaptive screens.',
    integrationNote: 'Native Android Display.Mode channel toggle.',
  ),
  MorphePatchCatalogEntry(
    name: 'Readable Boost flair labels',
    category: 'Interface',
    description: 'Enforces WCAG 3:1 contrast on opaque subreddit flairs.',
    integrationNote: 'Exact BoostFlairContrast luminance calculation.',
  ),
  MorphePatchCatalogEntry(
    name: 'Remove obsolete profile tabs',
    category: 'Interface',
    description: 'Hides legacy Gilded and Friends tabs from user profiles.',
    integrationNote: 'Toggleable in Morphe Tweaks (ON by default).',
  ),
  MorphePatchCatalogEntry(
    name: 'Theme Boost settings icons',
    category: 'Interface',
    description: 'Tints settings icons to match the active theme accent.',
    integrationNote: 'Applied across Settings & Morphe Tweaks.',
  ),
  MorphePatchCatalogEntry(
    name: 'Disable ads',
    category: 'Ads & tracking',
    description: 'Zero ad SDKs and zero promoted posts in feeds/comments.',
    integrationNote: 'Built-in: Athena ships with zero ad SDKs.',
  ),
  MorphePatchCatalogEntry(
    name: 'Disable Boost Crashlytics startup network calls',
    category: 'Ads & tracking',
    description: 'No Crashlytics or telemetry network calls at startup.',
    integrationNote: 'Built-in: zero Firebase/Crashlytics dependencies.',
  ),
  MorphePatchCatalogEntry(
    name: 'Hook exception handler',
    category: 'Advanced',
    description: 'Captures unhandled crashes locally for developer debugging.',
    integrationNote: 'Opt-in crash log recorder viewable in Morphe Tweaks.',
  ),
];
