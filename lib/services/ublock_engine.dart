import 'dart:convert';

import 'package:http/http.dart' as http;

/// Athena uBlock Shield — a lightweight, uBlock Origin / EasyList-compatible
/// network, cosmetic, and URL-tracking-parameter blocker built into Athena's
/// in-app browser.
class UBlockEngine {
  static const List<String> _trackingParams = [
    'utm_source',
    'utm_medium',
    'utm_campaign',
    'utm_term',
    'utm_content',
    'utm_id',
    'utm_name',
    'utm_cid',
    'fbclid',
    'gclid',
    'gbraid',
    'wbraid',
    'dclid',
    'msclkid',
    'mc_cid',
    'mc_eid',
    'igsh',
    'igshid',
    'si',
    'yclid',
    '_hsenc',
    '_hsmi',
    'mkt_tok',
    'ref_src',
    'ref_url',
    'spm',
    'vero_id',
    'oly_anon_id',
    'oly_enc_id',
  ];

  /// Curated uBlock Origin / EasyList / EasyPrivacy / Annoyances core ruleset.
  static const String builtInFilterList = '''
! Athena uBlock Shield Core (EasyList + EasyPrivacy + uBO Filters + Annoyances)
||doubleclick.net^
||googlesyndication.com^
||googleadservices.com^
||googletagmanager.com^
||google-analytics.com^
||googletagservices.com^
||adservice.google.com^
||pagead2.googlesyndication.com^
||tpc.googlesyndication.com^
||imasdk.googleapis.com^
||amazon-adsystem.com^
||aax.amazon-adsystem.com^
||adnxs.com^
||adsrvr.org^
||adform.net^
||adroll.com^
||adcolony.com^
||admob.com^
||ads-twitter.com^
||analytics.twitter.com^
||taboola.com^
||trc.taboola.com^
||outbrain.com^
||widgets.outbrain.com^
||criteo.com^
||criteo.net^
||pubmatic.com^
||rubiconproject.com^
||openx.net^
||casalemedia.com^
||indexww.com^
||lijit.com^
||smartadserver.com^
||sharethrough.com^
||triplelift.com^
||medianet.com^
||media.net^
||mgid.com^
||revcontent.com^
||zemanta.com^
||yieldmo.com^
||33across.com^
||teads.tv^
||spotxchange.com^
||springserve.com^
||serving-sys.com^
||flashtalking.com^
||moatads.com^
||doubleverify.com^
||adsafeprotected.com^
||scorecardresearch.com^
||quantserve.com^
||quantcount.com^
||chartbeat.com^
||chartbeat.net^
||parsely.com^
||omtrdc.net^
||demdex.net^
||krxd.net^
||bluekai.com^
||rlcdn.com^
||crwdcntrl.net^
||tapad.com^
||agkn.com^
||exelator.com^
||eyeota.net^
||lotame.com^
||liveramp.com^
||id5-sync.com^
||connect.facebook.net^
||pixel.facebook.com^
||an.facebook.com^
||analytics.tiktok.com^
||ads.tiktok.com^
||pixel.wp.com^
||stats.wp.com^
||hotjar.com^
||static.hotjar.com^
||fullstory.com^
||mouseflow.com^
||crazyegg.com^
||clarity.ms^
||mixpanel.com^
||amplitude.com^
||segment.io^
||segment.com^
||heap.io^
||heapanalytics.com^
||intercom.io^
||sentry.io^
||bugsnag.com^
||newrelic.com^
||bam.nr-data.net^
||optimizely.com^
||branch.io^
||app.link^
||adjust.com^
||appsflyer.com^
||kochava.com^
||onesignal.com^
||pushengage.com^
||permutive.com^
||piano.io^
||tinypass.com^
||zephr.com^
||cookiebot.com^
||onetrust.com^
||cdn.cookielaw.org^
||trustarc.com^
||quantcast.mgr.consensu.org^
||didomi.io^
||sourcepoint.mgr.consensu.org^
||fundingchoicesmessages.google.com^
/adserver/
/pagead/
/ads/js/
/gpt/pubads
/prebid.js
/adsbygoogle.js
##ins.adsbygoogle
##.adsbygoogle
##[id^="google_ads_iframe"]
##[id^="div-gpt-ad"]
##[data-ad-slot]
##[data-ad-unit]
##[data-testid="ad-slot"]
##.ad-container
##.ad-wrapper
##.ad-banner
##.ad-slot
##.advertisement
##.sponsored-content
##.taboola-container
##.trc_related_container
##.OUTBRAIN
##.ob-widget
##.revcontent
##.mgid-widget
##[class*="ad-banner"]
##[class*="sponsored-ad"]
##[aria-label="Advertisement"]
##[aria-label="Sponsored"]
###onetrust-consent-sdk
###CybotCookiebotDialog
##.fc-consent-root
##.qc-cmp2-container
##.sp_message_container
##.didomi-popup-container
##[id*="cookie-banner"]
##[class*="cookie-banner"]
##[class*="cookie-consent"]
##[class*="consent-banner"]
''';

  final Set<String> _blockedDomains = {};
  final Set<String> _exceptionDomains = {};
  final List<String> _blockedSubstrings = [];
  final List<String> _globalCosmeticSelectors = [];
  final Map<String, List<String>> _domainCosmeticSelectors = {};

  int get totalRulesCount =>
      _blockedDomains.length +
      _exceptionDomains.length +
      _blockedSubstrings.length +
      _globalCosmeticSelectors.length +
      _domainCosmeticSelectors.values.fold(0, (a, b) => a + b.length);

  UBlockEngine({String customFilters = ''}) {
    rebuild(customFilters: customFilters);
  }

  void rebuild({String customFilters = '', String remoteFilters = ''}) {
    _blockedDomains.clear();
    _exceptionDomains.clear();
    _blockedSubstrings.clear();
    _globalCosmeticSelectors.clear();
    _domainCosmeticSelectors.clear();

    _parseList(builtInFilterList);
    if (remoteFilters.isNotEmpty) _parseList(remoteFilters);
    if (customFilters.isNotEmpty) _parseList(customFilters);
  }

  void _parseList(String raw) {
    for (final rawLine in raw.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('!') || line.startsWith('[')) {
        continue;
      }

      // Cosmetic filter: ##selector or domain1,domain2##selector
      final cosmeticIdx = line.indexOf('##');
      if (cosmeticIdx >= 0 && !line.contains('#@#')) {
        final domainsPart = line.substring(0, cosmeticIdx).trim();
        final selector = line.substring(cosmeticIdx + 2).trim();
        if (selector.isEmpty) continue;
        if (domainsPart.isEmpty) {
          _globalCosmeticSelectors.add(selector);
        } else {
          for (final d in domainsPart.split(',')) {
            final clean = d.trim().toLowerCase();
            if (clean.isEmpty || clean.startsWith('~')) continue;
            _domainCosmeticSelectors.putIfAbsent(clean, () => []).add(selector);
          }
        }
        continue;
      }

      // Exception rule: @@||example.com^
      if (line.startsWith('@@||')) {
        final domain = _extractRuleDomain(line.substring(4));
        if (domain != null) _exceptionDomains.add(domain);
        continue;
      }

      // Network domain rule: ||example.com^
      if (line.startsWith('||')) {
        final domain = _extractRuleDomain(line.substring(2));
        if (domain != null) _blockedDomains.add(domain);
        continue;
      }

      // Plain path/substring pattern (ignore complex regexes/options)
      if (!line.contains('\$') && line.length >= 4 && !line.startsWith('@@')) {
        _blockedSubstrings.add(line.toLowerCase());
      }
    }
  }

  String? _extractRuleDomain(String body) {
    final cleaned = body
        .split('^')
        .first
        .split('\$')
        .first
        .split('/')
        .first
        .trim()
        .toLowerCase();
    if (cleaned.isEmpty || !cleaned.contains('.')) return null;
    return cleaned;
  }

  bool _hostMatchesSet(String host, Set<String> set) {
    var current = host.toLowerCase();
    while (current.isNotEmpty) {
      if (set.contains(current)) return true;
      final dot = current.indexOf('.');
      if (dot < 0) break;
      current = current.substring(dot + 1);
    }
    return false;
  }

  /// Returns true if [url] should be blocked by the active uBlock filter lists.
  bool shouldBlockUrl(String url, {bool enabled = true}) {
    if (!enabled) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;

    if (_hostMatchesSet(host, _exceptionDomains)) return false;
    if (_hostMatchesSet(host, _blockedDomains)) return true;

    final lower = url.toLowerCase();
    for (final pattern in _blockedSubstrings) {
      if (lower.contains(pattern)) return true;
    }
    return false;
  }

  /// Strips tracking query parameters (`utm_*`, `fbclid`, `gclid`, etc.).
  static String stripTrackingParams(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.queryParameters.isEmpty) return url;
    final cleaned = Map<String, String>.from(uri.queryParameters)
      ..removeWhere((key, _) => _trackingParams.contains(key.toLowerCase()));
    if (cleaned.length == uri.queryParameters.length) return url;
    return uri
        .replace(queryParameters: cleaned.isEmpty ? null : cleaned)
        .toString();
  }

  List<String> cosmeticSelectorsForHost(String host) {
    final out = <String>[..._globalCosmeticSelectors];
    var current = host.toLowerCase();
    while (current.isNotEmpty) {
      final list = _domainCosmeticSelectors[current];
      if (list != null) out.addAll(list);
      final dot = current.indexOf('.');
      if (dot < 0) break;
      current = current.substring(dot + 1);
    }
    return out;
  }

  /// Builds a lightweight JavaScript + CSS injection payload that enforces
  /// uBlock network subresource blocking (`fetch`/`XHR`/`sendBeacon`/`script`)
  /// and cosmetic element hiding inside Android WebView.
  String buildWebViewShieldScript({
    required String pageHost,
    required bool cosmeticEnabled,
    required bool blockAnnoyances,
  }) {
    final domainsJson = jsonEncode(_blockedDomains.toList());
    final substringsJson = jsonEncode(_blockedSubstrings);
    final selectors = cosmeticEnabled
        ? cosmeticSelectorsForHost(pageHost)
            .where((s) => blockAnnoyances || !s.toLowerCase().contains('cookie'))
            .toList()
        : <String>[];
    final cssRules = selectors.isEmpty
        ? ''
        : '${selectors.join(', ')} { display: none !important; visibility: hidden !important; opacity: 0 !important; pointer-events: none !important; }';
    final cssJson = jsonEncode(cssRules);
    final selectorsJson = jsonEncode(selectors);

    return '''
(function() {
  if (window.__athenaUBlockInstalled) return;
  window.__athenaUBlockInstalled = true;

  var blockedDomains = new Set($domainsJson);
  var blockedSubstrings = $substringsJson;

  function reportBlocked(kind, target) {
    try {
      if (window.AthenaUBlock && window.AthenaUBlock.postMessage) {
        window.AthenaUBlock.postMessage(JSON.stringify({ kind: kind, target: String(target || '') }));
      }
    } catch (e) {}
  }

  function isBlockedUrl(rawUrl) {
    if (!rawUrl || typeof rawUrl !== 'string') return false;
    try {
      var u = new URL(rawUrl, window.location.href);
      var h = (u.hostname || '').toLowerCase();
      while (h) {
        if (blockedDomains.has(h)) return h;
        var idx = h.indexOf('.');
        if (idx < 0) break;
        h = h.slice(idx + 1);
      }
      var lower = u.href.toLowerCase();
      for (var i = 0; i < blockedSubstrings.length; i++) {
        if (lower.indexOf(blockedSubstrings[i]) !== -1) return u.hostname || blockedSubstrings[i];
      }
    } catch (e) {}
    return false;
  }

  // 1. Hook fetch()
  if (window.fetch) {
    var origFetch = window.fetch;
    window.fetch = function(input, init) {
      var url = typeof input === 'string' ? input : (input && input.url);
      var hit = isBlockedUrl(url);
      if (hit) {
        reportBlocked('network', hit);
        return Promise.resolve(new Response('', { status: 204, statusText: 'Blocked by Athena uBlock' }));
      }
      return origFetch.apply(this, arguments);
    };
  }

  // 2. Hook XMLHttpRequest
  if (window.XMLHttpRequest) {
    var origOpen = XMLHttpRequest.prototype.open;
    var origSend = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function(method, url) {
      this.__athenaBlockedHit = isBlockedUrl(url);
      return origOpen.apply(this, arguments);
    };
    XMLHttpRequest.prototype.send = function() {
      if (this.__athenaBlockedHit) {
        reportBlocked('network', this.__athenaBlockedHit);
        return;
      }
      return origSend.apply(this, arguments);
    };
  }

  // 3. Hook navigator.sendBeacon
  if (navigator.sendBeacon) {
    var origBeacon = navigator.sendBeacon.bind(navigator);
    navigator.sendBeacon = function(url, data) {
      var hit = isBlockedUrl(url);
      if (hit) {
        reportBlocked('network', hit);
        return true;
      }
      return origBeacon(url, data);
    };
  }

  // 4. Inject cosmetic CSS stylesheet
  var cssText = $cssJson;
  if (cssText && document.head) {
    var style = document.getElementById('__athena_ublock_css');
    if (!style) {
      style = document.createElement('style');
      style.id = '__athena_ublock_css';
      style.textContent = cssText;
      document.head.appendChild(style);
    }
  }

  // 5. Sweep dynamic ad iframes & cosmetic nodes
  var cosmeticSelectors = $selectorsJson;
  function sweepDom() {
    var hiddenCount = 0;
    try {
      var iframes = document.querySelectorAll('iframe[src]');
      for (var i = 0; i < iframes.length; i++) {
        var hit = isBlockedUrl(iframes[i].src);
        if (hit && !iframes[i].__athenaHidden) {
          iframes[i].__athenaHidden = true;
          iframes[i].style.setProperty('display', 'none', 'important');
          reportBlocked('network', hit);
        }
      }
      for (var j = 0; j < cosmeticSelectors.length; j++) {
        var nodes = document.querySelectorAll(cosmeticSelectors[j]);
        for (var k = 0; k < nodes.length; k++) {
          if (!nodes[k].__athenaHidden) {
            nodes[k].__athenaHidden = true;
            nodes[k].style.setProperty('display', 'none', 'important');
            hiddenCount++;
          }
        }
      }
      if (hiddenCount > 0) {
        reportBlocked('cosmetic', hiddenCount + ' element(s)');
      }
    } catch (e) {}
  }

  sweepDom();
  if (window.MutationObserver && document.documentElement) {
    var timer = null;
    var observer = new MutationObserver(function() {
      if (timer) return;
      timer = setTimeout(function() {
        timer = null;
        sweepDom();
      }, 350);
    });
    observer.observe(document.documentElement, { childList: true, subtree: true });
  }
})();
''';
  }

  /// Fetches an external uBlock Origin / EasyList filter list text from [url].
  static Future<String> fetchFilterListFromUrl(String url) async {
    final res = await http
        .get(Uri.parse(url.trim()))
        .timeout(const Duration(seconds: 20));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Could not fetch filter list (HTTP ${res.statusCode})');
    }
    return res.body;
  }
}
