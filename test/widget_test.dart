import 'dart:convert';

import 'package:athena/models/morphe_settings.dart';
import 'package:athena/models/reddit_models.dart';
import 'package:athena/models/spoof_client_config.dart';
import 'package:athena/screens/home_shell.dart';
import 'package:athena/screens/morphe_tweaks_screen.dart';
import 'package:athena/screens/settings_screen.dart';
import 'package:athena/screens/spoof_client_setup_screen.dart';
import 'package:athena/screens/subscriptions_screen.dart';
import 'package:athena/services/app_state.dart';
import 'package:athena/services/custom_json_endpoint_service.dart';
import 'package:athena/services/media_dedupe_service.dart';
import 'package:athena/services/morphe_patch_services.dart';
import 'package:athena/services/openapi_discovery_service.dart';
import 'package:athena/services/profile_links_extractor.dart';
import 'package:athena/services/reddit_api_service.dart';
import 'package:athena/services/reddit_auth_service.dart';
import 'package:athena/services/subreddit_search_ranker.dart';
import 'package:athena/services/ublock_engine.dart';
import 'package:athena/services/update_checker_service.dart';
import 'package:athena/theme/athena_themes.dart';
import 'package:athena/widgets/athena_resilient_image.dart';
import 'package:athena/widgets/comment_tile.dart';
import 'package:athena/widgets/ios_grouped_section.dart';
import 'package:athena/widgets/reddit_markdown_view.dart';
import 'package:athena/widgets/sort_sheet.dart';
import 'package:athena/widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpoofClientConfig & OAuth', () {
    test('defaults to RedReader Redirect URI and User-Agent with empty client ID', () {
      const config = SpoofClientConfig();
      expect(config.clientId, isEmpty);
      expect(config.redirectUri, 'redreader://rr_oauth_redir');
      expect(config.userAgent, 'org.quantumbadger.redreader/1.25.1');
      expect(config.isValid, isFalse);
      expect(config.validate(), isNotNull);
    });

    test('validates 22-char OAuth client ID and parses callback', () {
      const config = SpoofClientConfig(
        clientId: 'AbCdEfGhIjKlMnOpQrStUv',
        redirectUri: 'redreader://rr_oauth_redir',
        userAgent: 'org.quantumbadger.redreader/1.25.1',
      );
      expect(config.isValid, isTrue);
      expect(config.matchesStrict22CharId, isTrue);

      final auth = RedditAuthService();
      final uri = auth.buildAuthorizeUri(config: config, state: 'xyz123');
      expect(uri.queryParameters['client_id'], 'AbCdEfGhIjKlMnOpQrStUv');
      expect(uri.queryParameters['redirect_uri'], 'redreader://rr_oauth_redir');
      expect(uri.queryParameters['duration'], 'permanent');

      final callback = auth.parseCallback(
        navUrl: 'redreader://rr_oauth_redir?state=xyz123&code=my_auth_code',
        config: config,
        expectedState: 'xyz123',
      );
      expect(callback, isNotNull);
      expect(callback!.error, isNull);
      expect(callback.code, 'my_auth_code');
    });

    test('r/all keeps oauth.reddit.com when authenticated (no 403 public hijack)', () {
      final authRAll = RedditApiService.buildPrimaryFeedUri(
        subreddit: 'all',
        sort: 'hot',
        isAuthenticated: true,
        fixRAllJsonEndpoint: true,
      );
      expect(authRAll.host, 'oauth.reddit.com');
      expect(authRAll.path, '/r/all/hot/.json');

      final unauthRAll = RedditApiService.buildPrimaryFeedUri(
        subreddit: 'all',
        sort: 'hot',
        isAuthenticated: false,
        fixRAllJsonEndpoint: true,
      );
      expect(unauthRAll.host, 'www.reddit.com');
      expect(unauthRAll.path, '/r/all/hot.json');
    });
  });

  group('Athena uBlock Origin-style Shield', () {
    test('blocks known ad/tracker domains and honors @@ exception rules', () {
      final engine = UBlockEngine(
        customFilters: '''
||custom-tracker.example^
@@||allowed.doubleclick.net^
news.example##.paywall-box
''',
      );

      expect(engine.totalRulesCount, greaterThan(100));
      expect(
        engine.shouldBlockUrl('https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js'),
        isTrue,
      );
      expect(
        engine.shouldBlockUrl('https://sub.custom-tracker.example/pixel.gif'),
        isTrue,
      );
      expect(
        engine.shouldBlockUrl('https://allowed.doubleclick.net/ok'),
        isFalse,
      );
      expect(
        engine.shouldBlockUrl('https://en.wikipedia.org/wiki/Athena'),
        isFalse,
      );
      expect(
        engine.cosmeticSelectorsForHost('news.example'),
        contains('.paywall-box'),
      );
    });

    test('strips URL tracking parameters while preserving real query params', () {
      final cleaned = UBlockEngine.stripTrackingParams(
        'https://example.com/article?id=42&utm_source=reddit&fbclid=abc123&ref_src=tw',
      );
      expect(cleaned, 'https://example.com/article?id=42');
    });
  });

  group('Boost Morphe patch engines', () {
    test('catalog tracks all 48 Boost for Reddit patches', () {
      expect(kBoostMorphePatchCatalog.length, 48);
    });

    test('FlairContrastHelper enforces WCAG 3:1 contrast on pale backgrounds', () {
      const paleYellow = Color(0xFFFFF59D);
      final fixed = FlairContrastHelper.readableTextColor(Colors.white, paleYellow);
      expect(fixed, Colors.black);

      const darkNavy = Color(0xFF0B0D1D);
      final kept = FlairContrastHelper.readableTextColor(Colors.white, darkNavy);
      expect(kept, Colors.white);
    });

    test('ImageDismissTuningHelper matches Boost Morphe 12 / 50 / 100 math', () {
      expect(ImageDismissTuningHelper.isFlingEnabled(12), isFalse);
      expect(ImageDismissTuningHelper.backFactor(12), closeTo(0.15, 0.001));

      expect(ImageDismissTuningHelper.isFlingEnabled(50), isTrue);
      expect(ImageDismissTuningHelper.backFactor(50), closeTo(0.15, 0.001));

      expect(ImageDismissTuningHelper.isFlingEnabled(100), isTrue);
      expect(ImageDismissTuningHelper.backFactor(100), closeTo(0.10, 0.001));
    });

    test('CodeBlockNormalizer fixes parenthesized links and malformed fences', () {
      const input =
          'See [Wiki](https://en.wikipedia.org/wiki/Athena_(disambiguation)) now';
      final normalized = CodeBlockNormalizer.normalizeMarkdown(input);
      expect(
        normalized,
        contains('https://en.wikipedia.org/wiki/Athena_%28disambiguation%29'),
      );
    });

    test('WaybackMachineService prefers HTTP 200 capture timestamp', () {
      final snapshots = [
        ['urlkey', 'timestamp', 'original', 'mimetype', 'statuscode'],
        ['k', '20240101000000', 'https://i.imgur.com/x.png', 'image/png', '302'],
        ['k', '20240505123456', 'https://i.imgur.com/x.png', 'image/png', '200'],
      ];
      expect(WaybackMachineService.pickTimestamp(snapshots), '20240505123456');
    });

    test('Giphy, Redgifs, and /s/ helpers extract expected targets', () {
      expect(
        GiphyResolverService.directMp4Url(
          'https://giphy.com/gifs/cat-coding-3o7aD2saalBwwftBIY',
        ),
        'https://i.giphy.com/media/3o7aD2saalBwwftBIY/giphy.mp4',
      );
      expect(
        RedgifsService.extractId('https://www.redgifs.com/watch/CalmGoldenOwl'),
        'calmgoldenowl',
      );
      expect(
        SLinkResolverService.isSLink('https://www.reddit.com/r/Android/s/abc123XYZ'),
        isTrue,
      );
    });

    test('MorpheTweaksSettings round-trips JSON with opt-in undelete OFF by default', () {
      const defaults = MorpheTweaksSettings();
      expect(defaults.autoUndeleteRedditContent, isFalse);
      expect(defaults.autoUndeleteImgurImages, isFalse);
      expect(defaults.imageDismissSensitivity, 100);

      final modified = defaults.copyWith(
        autoUndeleteRedditContent: true,
        imageDismissSensitivity: 50,
        customSynccitUrl: 'https://sync.example.com/api.php',
      );
      final restored = MorpheTweaksSettings.decode(modified.encode());
      expect(restored.autoUndeleteRedditContent, isTrue);
      expect(restored.imageDismissSensitivity, 50);
      expect(restored.customSynccitUrl, 'https://sync.example.com/api.php');
    });
  });

  group('Athena UI smoke tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.athena.athena/morphe'),
        (call) async {
          if (call.method == 'setHighRefreshRate') return 120.0;
          if (call.method == 'getInitialDeepLink') return null;
          if (call.method == 'isOnWifi') return true;
          return true;
        },
      );
    });

    testWidgets('SpoofClientSetupScreen shows Configure Spoof Client and defaults',
        (tester) async {
      final state = AppState();
      await tester.runAsync(() => state.init());

      await tester.pumpWidget(
        MaterialApp(
          theme: state.palette.toThemeData(),
          home: SpoofClientSetupScreen(appState: state),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Configure Spoof Client'), findsOneWidget);
      expect(find.text('redreader://rr_oauth_redir'), findsAtLeastNWidgets(1));
      expect(
        find.text('org.quantumbadger.redreader/1.25.1'),
        findsAtLeastNWidgets(1),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(
        find.text('How to register with RedReader (4 steps)'),
        findsOneWidget,
      );
    });

    testWidgets('MorpheTweaksScreen renders categories and patch bundle badge',
        (tester) async {
      final state = AppState();
      await tester.runAsync(() => state.init());

      await tester.pumpWidget(
        MaterialApp(
          theme: state.palette.toThemeData(),
          home: MorpheTweaksScreen(appState: state),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Morphe Tweaks'), findsOneWidget);
      expect(find.text('Boost for Reddit Morphe Bundle (48/48)'), findsOneWidget);
      expect(find.text('Enable inline media previews'), findsOneWidget);
    });

    testWidgets('SettingsScreen defaults to In-App Browser with uBlock Shield enabled',
        (tester) async {
      final state = AppState();
      await tester.runAsync(() => state.init());

      expect(state.useInAppBrowser, isTrue);
      expect(state.ublockEnabled, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          theme: state.palette.toThemeData(),
          home: SettingsScreen(appState: state),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Morphe Tweaks'), findsOneWidget);
      expect(find.text('Use In-App Browser (default)'), findsOneWidget);
      expect(find.text('Athena uBlock Shield'), findsOneWidget);
    });

    test('RedditPost selects optimal 640-1080px preview resolution and clamps aspect ratio', () {
      final post = RedditPost.fromJson({
        'id': 'abc',
        'title': 'Perf test',
        'subreddit': 'Android',
        'author': 'dev',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://i.redd.it/huge_4000px.jpg', 'width': 4000, 'height': 3000},
              'resolutions': [
                {'url': 'https://preview.redd.it/small.jpg?w=320', 'width': 320, 'height': 240},
                {'url': 'https://preview.redd.it/med.jpg?w=960', 'width': 960, 'height': 720},
              ],
            }
          ]
        }
      });
      expect(post.previewImageUrl, 'https://preview.redd.it/med.jpg?w=960');
      expect(post.previewWidth, 960);
      expect(post.previewHeight, 720);
      expect(post.mediaAspectRatio, closeTo(4 / 3, 0.01));
    });

    test('WaybackMachineService parses posts from archived HTML and JSON snapshots', () {
      const sampleHtml = '''
        <div class="thing">
          <a class="title" href="/r/Android/comments/xyz123/athena_release_notes/">Athena Release Notes</a>
          <a href="/r/Android/comments/xyz123/athena_release_notes/">42 comments</a>
        </div>
      ''';
      final htmlEntries = WaybackMachineService.parseSnapshotBody(
        body: sampleHtml,
        snapshotDate: '2025-04-01 12:00',
        archiveUrl: 'https://web.archive.org/web/20250401120000/https://reddit.com/user/dev',
      );
      expect(htmlEntries.length, 1);
      expect(htmlEntries.first.title, 'Athena Release Notes');
      expect(htmlEntries.first.subreddit, 'Android');
      expect(htmlEntries.first.permalink, '/r/Android/comments/xyz123/athena_release_notes/');

      const sampleJson = '''
        {"data":{"children":[{"data":{"title":"Archived JSON Post","subreddit":"technology","permalink":"/r/technology/comments/abc999/test/","selftext":"Hello Wayback"}}]}}
      ''';
      final jsonEntries = WaybackMachineService.parseSnapshotBody(
        body: sampleJson,
        snapshotDate: '2025-04-01 12:00',
        archiveUrl: 'https://web.archive.org/web/20250401120000/https://reddit.com/user/dev.json',
      );
      expect(jsonEntries.length, 1);
      expect(jsonEntries.first.title, 'Archived JSON Post');
      expect(jsonEntries.first.snippet, 'Hello Wayback');
    });

    test('Native Reveddit removal classifier detects mod, Reddit, deleted & shadow removals', () {
      final shadowRemoved = RedditPost.fromJson({
        'id': 'p1',
        'title': 'Shadow removed post',
        'subreddit': 'test',
        'author': 'alice',
        'is_robot_indexable': false,
      });
      expect(
        RedditApiService.classifyPostRemovalStatus(shadowRemoved),
        'QUIETLY REMOVED (MOD)',
      );

      final modRemoved = RedditPost.fromJson({
        'id': 'p2',
        'title': 'Mod removed',
        'subreddit': 'test',
        'author': 'alice',
        'removed_by_category': 'moderator',
      });
      expect(
        RedditApiService.classifyPostRemovalStatus(modRemoved),
        'MOD REMOVED',
      );

      final healthy = RedditPost.fromJson({
        'id': 'p3',
        'title': 'Normal post',
        'subreddit': 'test',
        'author': 'alice',
        'is_robot_indexable': true,
      });
      expect(RedditApiService.classifyPostRemovalStatus(healthy), isNull);
    });

    testWidgets('SubscriptionsScreen renders Feeds, Favorites & Multireddits',
        (tester) async {
      final state = AppState();
      await tester.runAsync(() => state.init());

      await tester.pumpWidget(
        MaterialApp(
          theme: state.palette.toThemeData(),
          home: SubscriptionsScreen(appState: state),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Subreddits'), findsOneWidget);
      expect(find.text('FEEDS'), findsOneWidget);
      expect(find.text('FAVORITES'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump();
      expect(find.text('MULTIREDDITS'), findsOneWidget);
    });

    test('Legacy OLED theme ID migrates cleanly to Pure Black on init', () async {
      SharedPreferences.setMockInitialValues({
        'athena_theme_id': 'apollo_pure_black',
      });
      expect(normalizeThemeId('apollo_pure_black'), 'pure_black');
      expect(resolveThemePalette('apollo_pure_black').id, 'pure_black');

      final state = AppState();
      await state.init();
      expect(state.themeId, 'pure_black');
      expect(state.palette.id, 'pure_black');
      expect(state.palette.background, const Color(0xFF000000));
    });

    test('Archived gallery posts unescape &amp;amp; and prioritize unsigned i.redd.it URLs', () {
      final post = RedditPost.fromJson({
        'id': 'arch1',
        'title': 'Archived Gallery',
        'subreddit': 'pics',
        'author': 'alice',
        'is_gallery': true,
        'gallery_data': {
          'items': [
            {'media_id': 'abc123xyz'},
            {'media_id': 'def456uvw'},
          ],
        },
        'media_metadata': {
          'abc123xyz': {
            'm': 'image/jpeg',
            's': {
              'u': 'https://preview.redd.it/abc123xyz.jpg?width=640&amp;amp;s=expired',
              'x': 800,
              'y': 1000,
            },
          },
          'def456uvw': {
            'm': 'image/png',
          },
        },
      }).copyWith(isRestoredFromArchive: true);

      expect(post.galleryItems.length, 2);
      expect(post.galleryItems.first.canonicalUrl, 'https://i.redd.it/abc123xyz.jpg');
      expect(
        post.galleryItems.first.url,
        'https://preview.redd.it/abc123xyz.jpg?width=640&s=expired',
      );
      expect(post.galleryItems[1].canonicalUrl, 'https://i.redd.it/def456uvw.png');

      final candidates = post.previewImageCandidates();
      expect(candidates.first, 'https://i.redd.it/abc123xyz.jpg');
      expect(candidates, contains('https://i.redd.it/abc123xyz.jpeg'));
      expect(
        candidates,
        contains('https://preview.redd.it/abc123xyz.jpg?width=640&s=expired'),
      );
    });

    test('SubscriptionsScreen computes deterministic A-Z scrubber scroll offsets', () {
      final offsetA = SubscriptionsScreen.computeLetterScrollOffset(
        topPadding: 6,
        topSectionsHeight: 400,
        sortedLetters: ['A', 'B', 'C'],
        letterItemCounts: {'A': 2, 'B': 3, 'C': 1},
        targetLetter: 'A',
      );
      expect(offsetA, 406.0);

      final offsetB = SubscriptionsScreen.computeLetterScrollOffset(
        topPadding: 6,
        topSectionsHeight: 400,
        sortedLetters: ['A', 'B', 'C'],
        letterItemCounts: {'A': 2, 'B': 3, 'C': 1},
        targetLetter: 'B',
      );
      // 406 + 36 (header) + 2*56 (rows) + 0.6 (1 hairline) + 1.2 (border) = 555.8
      expect(offsetB, closeTo(555.8, 0.01));
    });

    test('OAuth /api/info hydration upgrades hidden-profile posts with fresh media and preserves deleted text', () {
      final archivedHidden = RedditPost.fromJson({
        'id': 'hid1',
        'title': 'Hidden gallery post',
        'subreddit': 'pics',
        'author': 'alice',
        'score': 5,
        'is_gallery': true,
        'gallery_data': {
          'items': [
            {'media_id': 'img1'},
          ],
        },
        'media_metadata': {
          'img1': {
            'm': 'image/jpeg',
            's': {'u': 'https://preview.redd.it/img1.jpg?s=expired'},
          },
        },
      }).copyWith(isRestoredFromArchive: true);

      final liveHydrated = RedditPost.fromJson({
        'id': 'hid1',
        'title': 'Hidden gallery post',
        'subreddit': 'pics',
        'author': 'alice',
        'score': 420,
        'is_gallery': true,
        'is_robot_indexable': true,
        'gallery_data': {
          'items': [
            {'media_id': 'img1'},
          ],
        },
        'media_metadata': {
          'img1': {
            'm': 'image/jpeg',
            's': {'u': 'https://preview.redd.it/img1.jpg?s=fresh_live_sig'},
          },
        },
      });

      final mergedHidden = RedditApiService.mergeArchivedWithLiveInfo(
        archived: archivedHidden,
        live: liveHydrated,
        inLiveProfile: false,
      );
      expect(mergedHidden, isNotNull);
      expect(mergedHidden!.archiveStatusLabel, 'HIDDEN FROM PROFILE');
      expect(mergedHidden.score, 420);
      expect(mergedHidden.isRestoredFromArchive, isFalse);
      expect(
        mergedHidden.galleryItems.first.url,
        'https://preview.redd.it/img1.jpg?s=fresh_live_sig',
      );

      // Deleted post: live `/api/info` strips selftext and author -> archived text preserved
      final archivedDeleted = RedditPost.fromJson({
        'id': 'del1',
        'title': 'Original Title',
        'subreddit': 'test',
        'author': 'alice',
        'selftext': 'Original archived body text',
        'url': 'https://i.redd.it/del1.jpg',
      }).copyWith(isRestoredFromArchive: true);

      final liveDeleted = RedditPost.fromJson({
        'id': 'del1',
        'title': 'Original Title',
        'subreddit': 'test',
        'author': '[deleted]',
        'selftext': '[deleted]',
        'removed_by_category': 'deleted',
      });

      final mergedDeleted = RedditApiService.mergeArchivedWithLiveInfo(
        archived: archivedDeleted,
        live: liveDeleted,
        inLiveProfile: false,
      );
      expect(mergedDeleted, isNotNull);
      expect(mergedDeleted!.archiveStatusLabel, 'DELETED');
      expect(mergedDeleted.author, 'alice');
      expect(mergedDeleted.selftext, 'Original archived body text');
      expect(mergedDeleted.isRestoredFromArchive, isTrue);
    });

    test('RedditComment.parentPostPermalink resolves parent post from permalink or linkId', () {
      final fromPermalink = RedditComment(
        id: 'p8sgs6r',
        fullname: 't1_p8sgs6r',
        author: 'alice',
        body: 'Nice!',
        score: 1,
        createdUtc: DateTime.utc(2026),
        depth: 0,
        subreddit: 'Android',
        linkId: 't3_1vl39dr',
        permalink: '/r/Android/comments/1vl39dr/athena_update/p8sgs6r/',
      );
      expect(
        fromPermalink.parentPostPermalink,
        '/r/Android/comments/1vl39dr/athena_update/',
      );

      final fromLinkId = RedditComment(
        id: 'c2',
        fullname: 't1_c2',
        author: 'alice',
        body: 'Hi',
        score: 1,
        createdUtc: DateTime.utc(2026),
        depth: 0,
        subreddit: 'FlutterDev',
        linkId: 't3_abc987',
      );
      expect(fromLinkId.parentPostPermalink, '/r/FlutterDev/comments/abc987/');
    });

    test('Bottom bar stays always visible by default (autoHideBottomBar OFF)', () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.init();
      expect(state.autoHideBottomBar, isFalse);
    });

    test('Sort options expose Top & Controversial time filters and hide Best off Home', () {
      final homeOpts = buildFeedSortOptions(isHome: true);
      final subOpts = buildFeedSortOptions(isHome: false);
      expect(homeOpts.any((o) => o.id == 'best'), isTrue);
      expect(subOpts.any((o) => o.id == 'best'), isFalse);
      expect(sortSupportsTimeFilter('top', subOpts), isTrue);
      expect(sortSupportsTimeFilter('controversial', subOpts), isTrue);
      expect(sortSupportsTimeFilter('hot', subOpts), isFalse);
      expect(kRedditTimeFilters.map((t) => t.id).toList(), [
        'hour',
        'day',
        'week',
        'month',
        'year',
        'all',
      ]);
      expect(
        formatSortSubtitle(sort: 'top', timeFilter: 'week', options: subOpts),
        'TOP • WEEK',
      );
      expect(
        formatSortSubtitle(
          sort: 'controversial',
          timeFilter: 'all',
          options: subOpts,
        ),
        'CONTROVERSIAL • ALL',
      );
    });

    test('ProfileLinksExtractor extracts social links and handles across bio, posts & comments', () {
      final result = ProfileLinksExtractor.extract(
        username: 'creator_dev',
        about: {
          'subreddit': {
            'public_description':
                'Check my links: linktr.ee/creator_dev • IG: @creator.grams',
          },
        },
        posts: [
          RedditPost.fromJson({
            'id': 'p1',
            'title': 'Pinned intro',
            'subreddit': 'u_creator_dev',
            'author': 'creator_dev',
            'stickied': true,
            'is_self': true,
            'selftext': 'GitHub: https://github.com/athena-dev and https://i.redd.it/ignored.jpg and https://i.redgifs.com/i/ignoredclip',
          }),
        ],
        comments: [
          RedditComment(
            id: 'c1',
            fullname: 't1_c1',
            author: 'creator_dev',
            body: 'Also on https://youtube.com/@athenadev',
            score: 5,
            createdUtc: DateTime.utc(2026),
            depth: 0,
          ),
        ],
      );

      expect(result.links.length, 4);
      expect(result.links.any((l) => l.platform == 'Linktree' && l.source == 'Profile Bio'), isTrue);
      expect(result.links.any((l) => l.platform == 'Instagram' && l.handle == 'creator.grams'), isTrue);
      expect(result.links.any((l) => l.platform == 'GitHub' && l.source == 'Pinned Post'), isTrue);
      expect(result.links.any((l) => l.platform == 'YouTube' && l.source == 'Comment'), isTrue);
      expect(result.links.any((l) => l.url.contains('i.redd.it')), isFalse);
      expect(result.links.any((l) => l.url.contains('redgifs.com')), isFalse);
      expect(result.detectedHandles, containsAll(['creator_dev', 'creator.grams', 'athena-dev']));
    });

    test('CustomJsonEndpointService evaluates bare paths, wildcard lists, and relative URLs', () {
      final sample = {
        'name': 'Demo User',
        'posts': [
          {
            'media': [
              {'path': '/img/one.jpg'},
              {'url': 'https://cdn.example.org/two.png'},
            ],
          },
        ],
      };

      expect(CustomJsonEndpointService.evaluateJsonPath(sample, 'name'), 'Demo User');
      expect(CustomJsonEndpointService.evaluateJsonPath(sample, r'$.name'), 'Demo User');
      final posts = CustomJsonEndpointService.evaluateJsonPath(sample, r'$.posts');
      expect(posts, isA<List>());
      final mediaPaths = CustomJsonEndpointService.evaluateJsonPath(
        (posts as List).first,
        r'$.media[*].path',
      );
      expect(mediaPaths, ['/img/one.jpg']);
      final allMedia = CustomJsonEndpointService.evaluateJsonPath(
        posts.first,
        r'$.media',
      );
      final urls = CustomJsonEndpointService.extractUrls(
        allMedia,
        baseUrl: 'https://api.example.org',
      );
      expect(urls, [
        'https://api.example.org/img/one.jpg',
        'https://cdn.example.org/two.png',
      ]);
    });

    test('OpenApiDiscoveryService parses OpenAPI 3 GET endpoints with docs and HTML spec links', () {
      final spec = {
        'openapi': '3.0.3',
        'info': {
          'title': 'Example Creator API',
          'version': '1.0',
          'description': 'Public JSON API',
        },
        'servers': [
          {'url': 'https://api.example.org'},
        ],
        'paths': {
          '/users/{user_id}/profile': {
            'get': {
              'summary': 'Fetch user profile',
              'description': 'Returns display name and avatar metadata.',
              'parameters': [
                {'name': 'user_id', 'in': 'path'},
              ],
            },
          },
          '/users/{user_id}/posts': {
            'get': {
              'summary': 'List user posts',
              'description': 'Returns paginated posts with media links.',
              'parameters': [
                {'name': 'user_id', 'in': 'path'},
                {'name': 'offset', 'in': 'query'},
              ],
            },
            'post': {
              'summary': 'Create post (should be skipped)',
            },
          },
        },
      };

      final parsed = OpenApiDiscoveryService.parseOpenApiJson(
        spec,
        fallbackBaseUrl: 'https://fallback.example.org',
        specUrl: 'https://api.example.org/openapi.json',
      );
      expect(parsed.title, 'Example Creator API');
      expect(parsed.baseUrl, 'https://api.example.org');
      expect(parsed.endpoints.length, 2);
      expect(parsed.endpoints[0].suggestedRole, 'profile');
      expect(parsed.endpoints[0].summary, 'Fetch user profile');
      expect(
        parsed.endpoints[0].toAthenaTemplate(includeOffsetIfPresent: false),
        '/users/{id}/profile',
      );
      expect(parsed.endpoints[1].suggestedRole, 'posts');
      expect(
        parsed.endpoints[1].toAthenaTemplate(includeOffsetIfPresent: true),
        '/users/{id}/posts?offset={offset}',
      );

      final htmlSpecs = OpenApiDiscoveryService.extractSpecUrlsFromHtml(
        '<redoc spec-url="/docs/openapi.json"></redoc>',
        pageUri: Uri.parse('https://api.example.org/docs'),
      );
      expect(htmlSpecs, ['https://api.example.org/docs/openapi.json']);

      // Verify YAML OpenAPI 3.0 parsing + Swagger UI initializer JS extraction
      const sampleYaml = '''
openapi: 3.0.3
info:
  title: YAML Demo API
  version: "2.1"
servers:
  - url: https://yaml.example.org/api
paths:
  /users/{id}/profile:
    get:
      summary: Get creator profile
      description: Returns public metadata
      parameters:
        - name: id
          in: path
  /users/{id}/posts:
    get:
      summary: Get creator posts
      parameters:
        - name: id
          in: path
        - name: o
          in: query
''';
      final yamlParsed = OpenApiDiscoveryService.tryParseOpenApiDocument(
        sampleYaml,
        fallbackBaseUrl: 'https://yaml.example.org',
        specUrl: 'https://yaml.example.org/api/openapi.yaml',
      );
      expect(yamlParsed, isNotNull);
      expect(yamlParsed!.title, 'YAML Demo API');
      expect(yamlParsed.baseUrl, 'https://yaml.example.org/api');
      expect(yamlParsed.endpoints.length, 2);
      expect(
        yamlParsed.endpoints[1].toAthenaTemplate(includeOffsetIfPresent: true),
        '/users/{id}/posts?o={offset}',
      );

      final initJsSpecs = OpenApiDiscoveryService.extractSpecUrlsFromHtml(
        'window.ui = SwaggerUIBundle({ url: "/api/v1/schema.txt" });',
        pageUri: Uri.parse('https://yaml.example.org/api/swagger-initializer.js'),
      );
      expect(initJsSpecs, ['https://yaml.example.org/api/v1/schema.txt']);

      // Verify Key: Value header parsing + HTML docs endpoint fallback
      final kvHeaders = CustomJsonEndpointService.parseHeadersJson(
        'Accept: text/css\nX-Test: 123',
      );
      expect(kvHeaders, {'Accept': 'text/css', 'X-Test': '123'});

      final htmlFallback =
          OpenApiDiscoveryService.extractDocumentedEndpointsFromHtml(
        '<html><title>Demo API</title><body><code>GET /api/v1/users/:id/profile</code> Fetch user info <code>GET /api/v1/users/:id/posts</code> List posts</body></html>',
        fallbackBaseUrl: 'https://demo.example.org',
        pageUrl: 'https://demo.example.org/docs',
      );
      expect(htmlFallback, isNotNull);
      expect(htmlFallback!.endpoints.length, 2);
      expect(htmlFallback.endpoints.first.path, '/api/v1/users/{id}/profile');
    });

    test('RedditPost extracts HLS video & MP4 GIF variants and joinUrl deduplicates path prefixes', () {
      final gifPost = RedditPost.fromJson({
        'id': 'g1',
        'title': 'Smooth GIF',
        'subreddit': 'gifs',
        'author': 'dev',
        'url': 'https://i.redd.it/sample.gif',
        'domain': 'i.redd.it',
        'preview': {
          'images': [
            {
              'source': {'url': 'https://preview.redd.it/sample.gif', 'width': 640, 'height': 480},
              'variants': {
                'mp4': {
                  'resolutions': [
                    {'url': 'https://preview.redd.it/sample.mp4?w=640&amp;s=ok', 'width': 640, 'height': 480},
                  ],
                },
              },
            },
          ],
        },
        'secure_media': {
          'reddit_video': {
            'fallback_url': 'https://v.redd.it/abc/DASH_720.mp4',
            'hls_url': 'https://v.redd.it/abc/HLSPlaylist.m3u8?a=1&amp;b=2',
          },
        },
      });
      expect(gifPost.mp4PreviewUrl, 'https://preview.redd.it/sample.mp4?w=640&s=ok');
      expect(gifPost.hlsUrl, 'https://v.redd.it/abc/HLSPlaylist.m3u8?a=1&b=2');

      expect(
        CustomJsonEndpointService.joinUrl(
          'https://api.example.org/api/v1',
          '/api/v1/users/alice/posts',
        ),
        'https://api.example.org/api/v1/users/alice/posts',
      );
      expect(
        CustomJsonEndpointService.unresolvedTokens('/api/v1/{service}/user/alice'),
        ['service'],
      );
    });

    test('RedditComment parses media_metadata for AnimatedImage, Image, and Giphy v1 URLs', () {
      final tree = RedditComment.parseTree({
        'data': {
          'children': [
            {
              'kind': 't1',
              'data': {
                'id': 'c_anim',
                'author': 'Allergic2Stereotypes',
                'body': '![gif](giphy|abc123XYZ|downsized)',
                'score': 1006,
                'created_utc': 1700000000,
                'media_metadata': {
                  'giphy|abc123XYZ|downsized': {
                    'status': 'valid',
                    'e': 'AnimatedImage',
                    'm': 'image/gif',
                    's': {
                      'gif': 'https://media.giphy.com/media/v1.Y2lkPTc5MGI3/abc123XYZ/giphy.gif?cid=1&amp;rid=2',
                      'mp4': 'https://media.giphy.com/media/abc123XYZ/giphy.mp4',
                      'x': 480,
                      'y': 270,
                    },
                  },
                },
              },
            },
            {
              'kind': 't1',
              'data': {
                'id': 'c_img',
                'author': 'photo_user',
                'body': '![img](nativeImg999)',
                'score': 42,
                'created_utc': 1700000001,
                'media_metadata': {
                  'nativeImg999': {
                    'status': 'valid',
                    'e': 'Image',
                    'm': 'image/jpeg',
                    's': {
                      'u': 'https://preview.redd.it/nativeImg999.jpeg?width=640&amp;s=abc',
                      'x': 640,
                      'y': 480,
                    },
                  },
                },
              },
            },
          ],
        },
      });

      expect(tree.length, 2);
      final gifMeta = tree[0].mediaMetadata['giphy|abc123XYZ|downsized'];
      expect(gifMeta, isNotNull);
      expect(gifMeta!.isAnimated, isTrue);
      expect(
        gifMeta.gifUrl,
        'https://media.giphy.com/media/v1.Y2lkPTc5MGI3/abc123XYZ/giphy.gif?cid=1&rid=2',
      );
      expect(gifMeta.mp4Url, 'https://media.giphy.com/media/abc123XYZ/giphy.mp4');
      expect(gifMeta.width, 480);

      final imgMeta = tree[1].mediaMetadata['nativeImg999'];
      expect(imgMeta, isNotNull);
      expect(imgMeta!.isAnimated, isFalse);
      expect(imgMeta.canonicalUrl, 'https://i.redd.it/nativeImg999.jpg');
      expect(imgMeta.candidateImageUrls(), contains('https://i.redd.it/nativeImg999.jpg'));

      // Verify GiphyResolverService handles v1.<token> URLs without capturing "v1"
      expect(
        GiphyResolverService.extractId(
          'https://media.giphy.com/media/v1.Y2lkPTc5MGI3/abc123XYZ/giphy.gif',
        ),
        'abc123XYZ',
      );
      expect(
        GiphyResolverService.extractId('https://i.giphy.com/xyz789.gif'),
        'xyz789',
      );
    });

    testWidgets('RedditMarkdownView renders media-only comments without collapsing blank', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final appState = AppState();
      await appState.init();

      final meta = RedditMediaMetadataItem.parseMap({
        'gifOnlyId': {
          'status': 'valid',
          'e': 'AnimatedImage',
          'm': 'image/gif',
          's': {
            'gif': 'https://i.redd.it/gifOnlyId.gif',
            'x': 320,
            'y': 240,
          },
        },
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                // Blank body + orphan media_metadata (must render image + GIF badge!)
                RedditMarkdownView(
                  text: '\u200b',
                  mediaMetadata: meta,
                  appState: appState,
                ),
                // Giphy-only tag (must render non-zero AthenaResilientImage!)
                RedditMarkdownView(
                  text: '![gif](giphy|abc123XYZ|downsized)',
                  appState: appState,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(AthenaResilientImage), findsNWidgets(2));
      expect(find.text('GIF'), findsNWidgets(2));
      final firstSize = tester.getSize(find.byType(AthenaResilientImage).first);
      expect(firstSize.width, greaterThan(50));
      expect(firstSize.height, greaterThan(50));
    });

    testWidgets('Athena 2.0 HomeShell renders classic 5-tab layout (Posts, Inbox, Account, Search, Settings)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final appState = AppState();
      await appState.init();

      await tester.pumpWidget(
        MaterialApp(
          theme: appState.palette.toThemeData(),
          home: HomeShell(appState: appState),
        ),
      );
      await tester.pump();

      expect(find.text('Posts'), findsOneWidget);
      expect(find.text('Inbox'), findsOneWidget);
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      // Posts tab starts on Home with `< Subreddits` iOS back button
      expect(find.text('Subreddits'), findsOneWidget);
      expect(appState.liquidGlassNav, isFalse);
      expect(appState.compactThumbnailOnLeft, isTrue);
      expect(resolveThreadDepthColors('ocean').length, 6);
      expect(iconForRedditSort('top'), Icons.emoji_events_rounded);
      expect(iconForRedditSort('hot'), Icons.local_fire_department_rounded);
    });
  });

  group('Athena 2.1 Hide Username, Dedupe, Pagination & Fuzzy Search', () {
    testWidgets('hideUsername hides signed-in username in HomeShell tab bar and persists', (tester) async {
      final session = RedditSession(
        username: 'athena_user',
        accessToken: 'tok_123',
        refreshToken: 'ref_123',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
      SharedPreferences.setMockInitialValues({
        'athena_reddit_sessions': jsonEncode([session.toJson()]),
        'athena_active_username': 'athena_user',
      });
      final appState = AppState();
      await appState.init();

      expect(appState.hideUsername, isFalse);

      await tester.pumpWidget(
        ValueListenableBuilder<int>(
          valueListenable: appState.shellRevision,
          builder: (_, _, _) => MaterialApp(
            theme: appState.palette.toThemeData(),
            home: HomeShell(appState: appState),
          ),
        ),
      );
      await tester.pump();

      // Default: shows truncated username in tab bar
      expect(find.text('athena_us…'), findsOneWidget);
      expect(find.text('Account'), findsNothing);

      // Enable Hide Username
      await appState.setHideUsername(true);
      await tester.pump();
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('athena_us…'), findsNothing);

      // Verify persistence across AppState reload
      final reloaded = AppState();
      await reloaded.init();
      expect(reloaded.hideUsername, isTrue);
    });

    test('MediaDedupeService collapses canonical duplicates, crossposts, and visual dHash matches', () {
      RedditPost makeImgPost({
        required String id,
        required String title,
        required String url,
        int w = 1080,
        int h = 1350,
      }) {
        return RedditPost.fromJson({
          'kind': 't3',
          'data': {
            'id': id,
            'name': 't3_$id',
            'title': title,
            'author': 'tester',
            'subreddit': 'pics',
            'url': url,
            'permalink': '/r/pics/comments/$id/test/',
            'post_hint': 'image',
            'preview': {
              'images': [
                {
                  'source': {'url': url, 'width': w, 'height': h},
                },
              ],
            },
          },
        });
      }

      final p1 = makeImgPost(
        id: 'p1',
        title: 'Sunset over the lake tonight',
        url: 'https://i.redd.it/abc12345.jpg',
      );
      // Same canonical ID via preview.redd.it with query string
      final p2 = makeImgPost(
        id: 'p2',
        title: 'Completely different title',
        url: 'https://preview.redd.it/abc12345.jpg?width=640&s=xyz',
      );
      // Crosspost re-upload: different i.redd.it ID, same title + exact dimensions
      final p3 = makeImgPost(
        id: 'p3',
        title: 'Sunset over the lake tonight!',
        url: 'https://i.redd.it/newupload99.jpg',
      );
      // Different upload & different title, but visually near-identical dHash
      final p4 = makeImgPost(
        id: 'p4',
        title: 'Another subreddit caption',
        url: 'https://i.redd.it/reencoded88.jpg',
        w: 800,
        h: 1000,
      );
      // Distinct image
      final p5 = makeImgPost(
        id: 'p5',
        title: 'Morning coffee',
        url: 'https://i.redd.it/distinct77.jpg',
        w: 900,
        h: 900,
      );

      // Build two nearly identical 9x8 gradients and one inverted gradient
      final gradA = List<int>.generate(72, (i) => ((i % 9) * 28).clamp(0, 255));
      final gradNear = List<int>.from(gradA);
      gradNear[0] = 250; // flip just 1 bit
      final gradOpposite =
          List<int>.generate(72, (i) => (255 - (i % 9) * 28).clamp(0, 255));

      final hA = MediaDedupeService.computeDHashFromLuminance(gradA);
      final hNear = MediaDedupeService.computeDHashFromLuminance(gradNear);
      final hOpp = MediaDedupeService.computeDHashFromLuminance(gradOpposite);

      expect(MediaDedupeService.hammingDistance(hA, hNear), lessThanOrEqualTo(2));
      expect(MediaDedupeService.hammingDistance(hA, hOpp), greaterThan(30));

      final result = MediaDedupeService.filterUniqueMedia(
        [p1, p2, p3, p4, p5],
        visualHashes: {'p1': hA, 'p4': hNear, 'p5': hOpp},
      );

      expect(result.unique.map((p) => p.id).toList(), ['p1', 'p5']);
      expect(result.duplicateCount, 3);
    });

    test('SubredditSearchRanker provides Google-style exact, spacing, and typo closest match', () {
      const candidates = [
        RedditSubreddit(
          name: 'androidgaming',
          title: 'Android Gaming',
          description: 'Games on Android',
          subscribers: 320000,
          over18: false,
        ),
        RedditSubreddit(
          name: 'androidapps',
          title: 'Android Apps',
          description: 'Best apps for Android',
          subscribers: 410000,
          over18: false,
        ),
        RedditSubreddit(
          name: 'FlutterDev',
          title: 'Flutter Dev',
          description: 'Flutter UI toolkit',
          subscribers: 150000,
          over18: false,
        ),
      ];

      // Typo query ("androdapps") -> closest match r/androidapps + typo flag
      final typo = SubredditSearchRanker.rank(
        query: 'androdapps',
        candidates: candidates,
      );
      expect(typo.bestMatch?.name, 'androidapps');
      expect(typo.isTypoCorrection, isTrue);

      // Spaced query ("android apps") -> exact compact match r/androidapps
      final spaced = SubredditSearchRanker.rank(
        query: 'android apps',
        candidates: candidates,
      );
      expect(spaced.bestMatch?.name, 'androidapps');
      expect(spaced.isTypoCorrection, isFalse);
      expect(spaced.ranked.first.name, 'androidapps');
    });

    test('RedditApiService paginated user & search endpoints forward after cursors and parse autocomplete', () async {
      final seenUris = <Uri>[];
      final mockClient = MockClient((req) async {
        seenUris.add(req.url);
        if (req.url.path.contains('subreddit_autocomplete_v2')) {
          return http.Response(
            jsonEncode({
              'data': {
                'children': [
                  {
                    'kind': 't5',
                    'data': {
                      'display_name': 'FlutterDev',
                      'title': 'Flutter Dev',
                      'public_description': 'Flutter community',
                      'subscribers': 145000,
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        if (req.url.path.contains('/subreddits/search')) {
          return http.Response(
            jsonEncode({
              'data': {
                'after': 't5_nextcursor',
                'children': [
                  {
                    'kind': 't5',
                    'data': {
                      'display_name': 'androidapps',
                      'subscribers': 400000,
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'data': {
              'after': 't3_page2cursor',
              'children': [
                {
                  'kind': 't3',
                  'data': {
                    'id': 'post_a',
                    'name': 't3_post_a',
                    'title': 'Paginated Post',
                    'author': 'tester',
                    'subreddit': 'FlutterDev',
                    'permalink': '/r/FlutterDev/comments/post_a/test/',
                  },
                },
              ],
            },
          }),
          200,
        );
      });

      final api = RedditApiService(client: mockClient);
      const cfg = SpoofClientConfig();
      Future<RedditSession?> noopRefresh() async => null;

      final userPage = await api.fetchUserPostsPage(
        username: 'tester',
        section: 'submitted',
        limit: 50,
        after: 't3_prev',
        config: cfg,
        session: null,
        onRefreshSession: noopRefresh,
      );
      expect(userPage.posts.length, 1);
      expect(userPage.after, 't3_page2cursor');
      expect(seenUris.last.queryParameters['after'], 't3_prev');
      expect(seenUris.last.queryParameters['limit'], '50');

      final searchPosts = await api.searchPostsPage(
        query: 'flutter',
        limit: 30,
        after: 't3_s1',
        config: cfg,
        session: null,
        onRefreshSession: noopRefresh,
      );
      expect(searchPosts.posts.length, 1);
      expect(searchPosts.after, 't3_page2cursor');
      expect(seenUris.last.queryParameters['after'], 't3_s1');

      final searchSubs = await api.searchSubredditsPage(
        query: 'android',
        limit: 30,
        after: 't5_s1',
        config: cfg,
        session: null,
        onRefreshSession: noopRefresh,
      );
      expect(searchSubs.subreddits.length, 1);
      expect(searchSubs.after, 't5_nextcursor');
      expect(seenUris.last.queryParameters['after'], 't5_s1');

      final auto = await api.autocompleteSubreddits(
        query: 'r/flutt',
        config: cfg,
        session: null,
        onRefreshSession: noopRefresh,
      );
      expect(auto.length, 1);
      expect(auto.first.name, 'FlutterDev');
      expect(seenUris.last.queryParameters['query'], 'flutt');
    });

    test('UpdateCheckerService compares semver, validates trusted URLs, and parses GitHub releases', () async {
      expect(UpdateCheckerService.isNewerVersion('v2.3.0', '2.2.0'), isTrue);
      expect(UpdateCheckerService.isNewerVersion('v2.10.0', '2.2.0'), isTrue);
      expect(UpdateCheckerService.isNewerVersion('v2.2.1', '2.2.0'), isTrue);
      expect(UpdateCheckerService.isNewerVersion('v2.2.0', '2.2.0'), isFalse);
      expect(UpdateCheckerService.isNewerVersion('v2.1.9', '2.2.0'), isFalse);
      expect(
        UpdateCheckerService.isNewerVersion('2.2.0', '2.2.0-beta.1'),
        isTrue,
      );

      expect(
        UpdateCheckerService.isTrustedReleaseUrl(
          'https://github.com/ShalalaX/athena/releases/download/v2.3.0/athena-v2.3.0.apk',
        ),
        isTrue,
      );
      expect(
        UpdateCheckerService.isTrustedReleaseUrl('https://athena.shalala.io/apk'),
        isTrue,
      );
      expect(
        UpdateCheckerService.isTrustedReleaseUrl('http://github.com/evil.apk'),
        isFalse,
      );
      expect(
        UpdateCheckerService.isTrustedReleaseUrl('https://evil.example/a.apk'),
        isFalse,
      );

      final mockClient = MockClient((req) async {
        expect(req.url.toString(), UpdateCheckerService.latestReleaseApiUrl);
        return http.Response(
          jsonEncode({
            'tag_name': 'v2.3.0',
            'name': 'Athena v2.3.0',
            'body': '- Faster feed scrolling\n- Bug fixes',
            'html_url': 'https://github.com/ShalalaX/athena/releases/tag/v2.3.0',
            'draft': false,
            'assets': [
              {
                'name': 'athena-v2.3.0.apk',
                'size': 64487424,
                'browser_download_url':
                    'https://github.com/ShalalaX/athena/releases/download/v2.3.0/athena-v2.3.0.apk',
              },
            ],
          }),
          200,
        );
      });

      final found = await UpdateCheckerService.checkForUpdate(
        client: mockClient,
        installedVersion: '2.2.0',
      );
      expect(found, isNotNull);
      expect(found!.tagName, 'v2.3.0');
      expect(found.version, '2.3.0');
      expect(found.formattedSize, '61.5 MB');
      expect(
        found.apkDownloadUrl,
        'https://github.com/ShalalaX/athena/releases/download/v2.3.0/athena-v2.3.0.apk',
      );

      // Already on 2.3.0 -> returns null
      final upToDate = await UpdateCheckerService.checkForUpdate(
        client: mockClient,
        installedVersion: '2.3.0',
      );
      expect(upToDate, isNull);
    });

    testWidgets('showAthenaUpdateDialog renders release notes and Skip persists skippedUpdateVersion', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final appState = AppState();
      await appState.init();

      const release = AthenaReleaseInfo(
        tagName: 'v2.3.0',
        version: '2.3.0',
        title: 'Athena v2.3.0',
        releaseNotes: 'Brand new update notes',
        htmlUrl: 'https://github.com/ShalalaX/athena/releases/tag/v2.3.0',
        apkDownloadUrl:
            'https://github.com/ShalalaX/athena/releases/download/v2.3.0/athena-v2.3.0.apk',
        apkSizeBytes: 64487424,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: appState.palette.toThemeData(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showAthenaUpdateDialog(
                  context: ctx,
                  appState: appState,
                  release: release,
                ),
                child: const Text('Prompt'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Prompt'));
      await tester.pumpAndSettle();

      expect(find.text('Update Available'), findsOneWidget);
      expect(find.text('Brand new update notes'), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);

      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      expect(appState.skippedUpdateVersion, '2.3.0');
    });

    testWidgets('CommentTile shows "score hidden" when score_hidden is true and formats large scores', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final appState = AppState();
      await appState.init();

      final parsed = RedditComment.parseTree({
        'data': {
          'children': [
            {
              'kind': 't1',
              'data': {
                'id': 'c_hidden',
                'author': 'alice',
                'body': 'Hidden score comment',
                'score': 1,
                'score_hidden': true,
                'created_utc': 1700000000,
              },
            },
            {
              'kind': 't1',
              'data': {
                'id': 'c_popular',
                'author': 'bob',
                'body': 'High score comment',
                'score': 2450,
                'score_hidden': false,
                'created_utc': 1700000000,
              },
            },
          ],
        },
      });

      expect(parsed[0].scoreHidden, isTrue);
      expect(parsed[1].scoreHidden, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          theme: appState.palette.toThemeData(),
          home: Scaffold(
            body: Column(
              children: [
                CommentTile(
                  comment: parsed[0],
                  appState: appState,
                  collapsed: false,
                  hiddenChildCount: 0,
                  onToggleCollapse: () {},
                  onUpvote: () {},
                  onDownvote: () {},
                  onReply: () {},
                ),
                CommentTile(
                  comment: parsed[1],
                  appState: appState,
                  collapsed: false,
                  hiddenChildCount: 0,
                  onToggleCollapse: () {},
                  onUpvote: () {},
                  onDownvote: () {},
                  onReply: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('score hidden'), findsOneWidget);
      expect(find.text('1 pts'), findsNothing);
      expect(find.text('2.5k pts'), findsOneWidget);
    });
  });
}
