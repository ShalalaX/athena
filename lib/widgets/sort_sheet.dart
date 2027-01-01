import 'package:flutter/material.dart';

import '../theme/athena_themes.dart';

class RedditSortOption {
  final String id;
  final String label;
  final IconData icon;
  final bool supportsTimeFilter;

  const RedditSortOption({
    required this.id,
    required this.label,
    required this.icon,
    this.supportsTimeFilter = false,
  });
}

class RedditTimeFilter {
  final String id;
  final String label;
  final String shortLabel;

  const RedditTimeFilter({
    required this.id,
    required this.label,
    required this.shortLabel,
  });
}

const List<RedditTimeFilter> kRedditTimeFilters = [
  RedditTimeFilter(id: 'hour', label: 'Past Hour', shortLabel: 'HOUR'),
  RedditTimeFilter(id: 'day', label: 'Past 24 Hours', shortLabel: 'DAY'),
  RedditTimeFilter(id: 'week', label: 'Past Week', shortLabel: 'WEEK'),
  RedditTimeFilter(id: 'month', label: 'Past Month', shortLabel: 'MONTH'),
  RedditTimeFilter(id: 'year', label: 'Past Year', shortLabel: 'YEAR'),
  RedditTimeFilter(id: 'all', label: 'All Time', shortLabel: 'ALL'),
];

List<RedditSortOption> buildFeedSortOptions({required bool isHome}) => [
      if (isHome)
        const RedditSortOption(
          id: 'best',
          label: 'Best',
          icon: Icons.auto_awesome_rounded,
        ),
      const RedditSortOption(
        id: 'hot',
        label: 'Hot',
        icon: Icons.local_fire_department_rounded,
      ),
      const RedditSortOption(
        id: 'new',
        label: 'New',
        icon: Icons.new_releases_outlined,
      ),
      const RedditSortOption(
        id: 'top',
        label: 'Top',
        icon: Icons.leaderboard_rounded,
        supportsTimeFilter: true,
      ),
      const RedditSortOption(
        id: 'rising',
        label: 'Rising',
        icon: Icons.trending_up_rounded,
      ),
      const RedditSortOption(
        id: 'controversial',
        label: 'Controversial',
        icon: Icons.bolt_rounded,
        supportsTimeFilter: true,
      ),
    ];

const List<RedditSortOption> kSearchSortOptions = [
  RedditSortOption(
    id: 'relevance',
    label: 'Relevance',
    icon: Icons.manage_search_rounded,
    supportsTimeFilter: true,
  ),
  RedditSortOption(
    id: 'top',
    label: 'Top',
    icon: Icons.leaderboard_rounded,
    supportsTimeFilter: true,
  ),
  RedditSortOption(
    id: 'new',
    label: 'New',
    icon: Icons.new_releases_outlined,
  ),
  RedditSortOption(
    id: 'hot',
    label: 'Hot',
    icon: Icons.local_fire_department_rounded,
  ),
  RedditSortOption(
    id: 'comments',
    label: 'Most Comments',
    icon: Icons.forum_outlined,
    supportsTimeFilter: true,
  ),
];

const List<RedditSortOption> kProfileSortOptions = [
  RedditSortOption(
    id: 'new',
    label: 'New',
    icon: Icons.new_releases_outlined,
  ),
  RedditSortOption(
    id: 'hot',
    label: 'Hot',
    icon: Icons.local_fire_department_rounded,
  ),
  RedditSortOption(
    id: 'top',
    label: 'Top',
    icon: Icons.leaderboard_rounded,
    supportsTimeFilter: true,
  ),
  RedditSortOption(
    id: 'controversial',
    label: 'Controversial',
    icon: Icons.bolt_rounded,
    supportsTimeFilter: true,
  ),
];

const List<RedditSortOption> kCommentSortOptions = [
  RedditSortOption(
    id: 'best',
    label: 'Best',
    icon: Icons.auto_awesome_rounded,
  ),
  RedditSortOption(
    id: 'top',
    label: 'Top',
    icon: Icons.leaderboard_rounded,
  ),
  RedditSortOption(
    id: 'new',
    label: 'New',
    icon: Icons.new_releases_outlined,
  ),
  RedditSortOption(
    id: 'controversial',
    label: 'Controversial',
    icon: Icons.bolt_rounded,
  ),
  RedditSortOption(
    id: 'old',
    label: 'Old',
    icon: Icons.history_rounded,
  ),
  RedditSortOption(
    id: 'qa',
    label: 'Q&A',
    icon: Icons.question_answer_outlined,
  ),
];

bool sortSupportsTimeFilter(String sort, List<RedditSortOption> options) {
  return options.any((o) => o.id == sort && o.supportsTimeFilter);
}

String formatSortSubtitle({
  required String sort,
  String? timeFilter,
  required List<RedditSortOption> options,
}) {
  final opt = options.firstWhere(
    (o) => o.id == sort,
    orElse: () => RedditSortOption(
      id: sort,
      label: sort.toUpperCase(),
      icon: Icons.sort_rounded,
    ),
  );
  if (opt.supportsTimeFilter && timeFilter != null && timeFilter.isNotEmpty) {
    final tf = kRedditTimeFilters.firstWhere(
      (t) => t.id == timeFilter,
      orElse: () => RedditTimeFilter(
        id: timeFilter,
        label: timeFilter,
        shortLabel: timeFilter.toUpperCase(),
      ),
    );
    return '${opt.label.toUpperCase()} • ${tf.shortLabel}';
  }
  return opt.label.toUpperCase();
}

/// 2-step bottom sheet for picking Sort + Time Range (Past Hour / 24h / Week /
/// Month / Year / All Time) for Top, Controversial, and Search sorts.
Future<({String sort, String timeFilter})?> showAthenaSortSheet({
  required BuildContext context,
  required AthenaThemePalette palette,
  required String title,
  required List<RedditSortOption> options,
  required String currentSort,
  required String currentTimeFilter,
}) {
  return showModalBottomSheet<({String sort, String timeFilter})>(
    context: context,
    backgroundColor: palette.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      RedditSortOption? pendingTimeSort;
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.separator,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Row(
                    children: [
                      if (pendingTimeSort != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_back_rounded, size: 20),
                          onPressed: () =>
                              setSheetState(() => pendingTimeSort = null),
                        ),
                      Text(
                        pendingTimeSort == null
                            ? title
                            : '${pendingTimeSort!.label} • Time Range',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (pendingTimeSort == null)
                  ...options.map((opt) {
                    final selected = opt.id == currentSort;
                    return ListTile(
                      leading: Icon(
                        opt.icon,
                        color: selected ? palette.accent : palette.mutedText,
                      ),
                      title: Text(
                        opt.label,
                        style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? palette.accent : palette.text,
                        ),
                      ),
                      subtitle: opt.supportsTimeFilter
                          ? Text(
                              selected
                                  ? 'Currently: ${kRedditTimeFilters.firstWhere((t) => t.id == currentTimeFilter, orElse: () => kRedditTimeFilters[1]).label}'
                                  : 'Choose Hour, Day, Week, Month, Year, or All',
                              style: TextStyle(
                                color: palette.mutedText,
                                fontSize: 12,
                              ),
                            )
                          : null,
                      trailing: opt.supportsTimeFilter
                          ? Icon(
                              Icons.chevron_right_rounded,
                              color:
                                  selected ? palette.accent : palette.mutedText,
                            )
                          : (selected
                              ? Icon(Icons.check_rounded, color: palette.accent)
                              : null),
                      onTap: () {
                        if (opt.supportsTimeFilter) {
                          setSheetState(() => pendingTimeSort = opt);
                        } else {
                          Navigator.of(ctx).pop((
                            sort: opt.id,
                            timeFilter: currentTimeFilter,
                          ));
                        }
                      },
                    );
                  })
                else
                  ...kRedditTimeFilters.map((tf) {
                    final selected = pendingTimeSort!.id == currentSort &&
                        tf.id == currentTimeFilter;
                    return ListTile(
                      leading: Icon(
                        Icons.schedule_rounded,
                        color: selected ? palette.accent : palette.mutedText,
                      ),
                      title: Text(
                        tf.label,
                        style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? palette.accent : palette.text,
                        ),
                      ),
                      trailing: selected
                          ? Icon(Icons.check_rounded, color: palette.accent)
                          : null,
                      onTap: () => Navigator.of(ctx).pop((
                        sort: pendingTimeSort!.id,
                        timeFilter: tf.id,
                      )),
                    );
                  }),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      );
    },
  );
}
