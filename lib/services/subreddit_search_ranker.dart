import 'dart:math' as math;

import '../models/reddit_models.dart';

class SubredditRankedResult {
  final List<RedditSubreddit> ranked;
  final RedditSubreddit? bestMatch;

  /// True when the top match corrects a spelling typo or space difference
  /// (Google-style "Did you mean r/...?" suggestion).
  final bool isTypoCorrection;

  const SubredditRankedResult({
    required this.ranked,
    required this.bestMatch,
    required this.isTypoCorrection,
  });
}

/// Google-style fuzzy relevance ranker for subreddit search & autocomplete.
/// Combines exact match, prefix match, substring match, Levenshtein typo
/// tolerance, word-token description hits, subscriber popularity, and user
/// favorites/recents affinity.
class SubredditSearchRanker {
  SubredditSearchRanker._();

  /// Computes Levenshtein edit distance between two lowercase strings.
  static int levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = List<int>.generate(b.length + 1, (j) => j);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = math.min(math.min(del, ins), sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }

  /// Normalizes a query by stripping leading `r/` or `/r/`, lowercasing,
  /// and returning both the spaced and compact forms.
  static String normalizeQuery(String raw) {
    return raw
        .trim()
        .replaceFirst(RegExp(r'^/?r/', caseSensitive: false), '')
        .toLowerCase();
  }

  /// Deduplicates and ranks [candidates] against [query].
  static SubredditRankedResult rank({
    required String query,
    required List<RedditSubreddit> candidates,
    List<String> favorites = const [],
    List<String> recents = const [],
  }) {
    final qSpaced = normalizeQuery(query);
    final qCompact = qSpaced.replaceAll(RegExp(r'[\s_\-]+'), '');
    if (qCompact.isEmpty) {
      return SubredditRankedResult(
        ranked: candidates,
        bestMatch: null,
        isTypoCorrection: false,
      );
    }

    final favSet = favorites.map((s) => s.toLowerCase()).toSet();
    final recentSet = recents.map((s) => s.toLowerCase()).toSet();
    final qTokens = qSpaced
        .split(RegExp(r'[\s_\-]+'))
        .where((t) => t.length >= 2)
        .toList();

    // Deduplicate candidates by lowercase subreddit name, keeping richest entry.
    final deduped = <String, RedditSubreddit>{};
    for (final c in candidates) {
      final key = c.name.trim().toLowerCase();
      if (key.isEmpty) continue;
      final existing = deduped[key];
      if (existing == null) {
        deduped[key] = c;
      } else {
        final existingScore =
            (existing.iconUrl != null ? 2 : 0) +
            (existing.description.isNotEmpty ? 1 : 0) +
            (existing.subscribers > 0 ? 1 : 0);
        final nextScore =
            (c.iconUrl != null ? 2 : 0) +
            (c.description.isNotEmpty ? 1 : 0) +
            (c.subscribers > 0 ? 1 : 0);
        if (nextScore > existingScore ||
            (nextScore == existingScore &&
                c.subscribers > existing.subscribers)) {
          deduped[key] = c;
        }
      }
    }

    final scored = <(RedditSubreddit sub, int score, int dist)>[];
    for (final sub in deduped.values) {
      final nameLower = sub.name.toLowerCase();
      final nameCompact = nameLower.replaceAll(RegExp(r'[\s_\-]+'), '');
      final dist = levenshtein(qCompact, nameCompact);
      final maxLen = math.max(qCompact.length, nameCompact.length);
      final similarity = maxLen > 0 ? 1.0 - (dist / maxLen) : 0.0;

      var score = 0;

      if (nameCompact == qCompact) {
        score += 10000;
      } else if (nameCompact.startsWith(qCompact)) {
        final excess = nameCompact.length - qCompact.length;
        score += math.max(3200, 6000 - excess * 45);
      } else if (nameCompact.contains(qCompact)) {
        final idx = nameCompact.indexOf(qCompact);
        score += math.max(2000, 3600 - idx * 60);
      } else if (dist <= 2 || similarity >= 0.55) {
        score += (similarity * 4600).round() - dist * 320;
      } else if (qCompact.length >= 4) {
        // Check prefix fuzzy match against first qCompact.length chars of sub name
        final prefixSlice = nameCompact.length > qCompact.length
            ? nameCompact.substring(0, qCompact.length)
            : nameCompact;
        final prefixDist = levenshtein(qCompact, prefixSlice);
        if (prefixDist <= 2) {
          score += 2200 - prefixDist * 500;
        }
      }

      // Token hits in subreddit title & description
      if (qTokens.isNotEmpty) {
        final titleLower = sub.title.toLowerCase();
        final descLower = sub.description.toLowerCase();
        for (final tok in qTokens) {
          if (nameLower.contains(tok)) score += 320;
          if (titleLower.contains(tok)) score += 260;
          if (descLower.contains(tok)) score += 120;
        }
      }

      // Subscriber popularity tie-breaker (smooth log curve so huge subs win ties
      // without overriding a strong exact/prefix match)
      if (sub.subscribers > 0) {
        score += (math.log(sub.subscribers + 1) * 95).round();
      }

      if (favSet.contains(nameLower)) score += 240;
      if (recentSet.contains(nameLower)) score += 110;

      scored.add((sub, score, dist));
    }

    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      if (cmp != 0) return cmp;
      return b.$1.subscribers.compareTo(a.$1.subscribers);
    });

    final ranked = scored.map((e) => e.$1).toList();
    RedditSubreddit? bestMatch;
    var isTypoCorrection = false;

    if (scored.isNotEmpty && scored.first.$2 >= 1800) {
      bestMatch = scored.first.$1;
      final bestCompact =
          bestMatch.name.toLowerCase().replaceAll(RegExp(r'[\s_\-]+'), '');
      final bestDist = scored.first.$3;
      isTypoCorrection = bestCompact != qCompact &&
          !bestCompact.startsWith(qCompact) &&
          bestDist > 0 &&
          bestDist <= 4;
    }

    return SubredditRankedResult(
      ranked: ranked,
      bestMatch: bestMatch,
      isTypoCorrection: isTypoCorrection,
    );
  }
}
