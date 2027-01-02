import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/athena_themes.dart';

/// Authentic iOS-style inset grouped container with 12px corner radius,
/// crisp 0.5px hairline dividers, and optional uppercase section header/footer.
class IosGroupedSection extends StatelessWidget {
  final AthenaThemePalette palette;
  final String? header;
  final String? footer;
  final String? trailingActionLabel;
  final VoidCallback? onTrailingAction;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;

  const IosGroupedSection({
    super.key,
    required this.palette,
    this.header,
    this.footer,
    this.trailingActionLabel,
    this.onTrailingAction,
    required this.children,
    this.margin = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      header!.toUpperCase(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                        color: palette.mutedText,
                      ),
                    ),
                  ),
                  if (trailingActionLabel != null && onTrailingAction != null)
                    GestureDetector(
                      onTap: onTrailingAction,
                      child: Text(
                        trailingActionLabel!,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: palette.separator.withValues(alpha: 0.5),
                  width: 0.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.only(left: 54),
                        child: Divider(
                          height: 0.5,
                          thickness: 0.5,
                          color: palette.separator.withValues(alpha: 0.6),
                        ),
                      ),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
              child: Text(
                footer!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  color: palette.mutedText,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Iconic 28×28 iOS Settings rounded-square colored icon badge.
class IosIconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const IosIconBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 29,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(size * 0.25),
      ),
      child: Icon(
        icon,
        color: Colors.white,
        size: size * 0.58,
      ),
    );
  }
}

/// Crisp iOS inset grouped navigation row with rounded-square icon badge,
/// optional subtitle/trailing value, and disclosure chevron.
class IosSettingsRow extends StatelessWidget {
  final AthenaThemePalette palette;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  const IosSettingsRow({
    super.key,
    required this.palette,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.showChevron = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              IosIconBadge(icon: icon, color: iconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        color: palette.text,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 1.5),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null)
                trailing!
              else ...[
                if (trailingText != null && trailingText!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 130),
                    child: Text(
                      trailingText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.mutedText,
                      ),
                    ),
                  ),
                ],
                if (showChevron && onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: palette.mutedText.withValues(alpha: 0.65),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Smooth iOS-style sliding segmented control for Inbox, Search, and Profile.
class IosSegmentedControl<T> extends StatelessWidget {
  final AthenaThemePalette palette;
  final List<({T value, String label})> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  const IosSegmentedControl({
    super.key,
    required this.palette,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.elevated,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final seg in segments)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (seg.value != selected) {
                    HapticFeedback.selectionClick();
                    onChanged(seg.value);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                  decoration: BoxDecoration(
                    color: seg.value == selected
                        ? palette.card
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7.5),
                    boxShadow: seg.value == selected
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.14),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    seg.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: seg.value == selected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: seg.value == selected
                          ? palette.text
                          : palette.mutedText,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Returns the dynamic sort icon matching the currently active feed/comment sort.
IconData iconForRedditSort(String sort) {
  return switch (sort.toLowerCase()) {
    'best' => Icons.auto_awesome_rounded,
    'hot' => Icons.local_fire_department_rounded,
    'new' => Icons.schedule_rounded,
    'top' => Icons.emoji_events_rounded,
    'rising' => Icons.trending_up_rounded,
    'controversial' => Icons.bolt_rounded,
    'qa' => Icons.forum_rounded,
    'old' => Icons.history_rounded,
    _ => Icons.sort_rounded,
  };
}

/// iOS-style Markdown formatting accessory toolbar for reply & post composers.
class MarkdownFormatToolbar extends StatelessWidget {
  final TextEditingController controller;
  final AthenaThemePalette palette;
  final VoidCallback? onUploadImage;
  final VoidCallback? onInsertGif;

  const MarkdownFormatToolbar({
    super.key,
    required this.controller,
    required this.palette,
    this.onUploadImage,
    this.onInsertGif,
  });

  void _wrap(String prefix, String suffix, {String placeholder = 'text'}) {
    final value = controller.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final selected = start < end ? text.substring(start, end) : placeholder;
    final nextText = text.replaceRange(start, end, '$prefix$selected$suffix');
    final nextStart = start + prefix.length;
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: nextStart,
        extentOffset: nextStart + selected.length,
      ),
    );
  }

  void _prefixLine(String prefix) {
    final value = controller.value;
    final text = value.text;
    final pos = value.selection.isValid ? value.selection.start : text.length;
    final needsNewline = pos > 0 && text[pos - 1] != '\n';
    final insert = '${needsNewline ? '\n' : ''}$prefix';
    final nextText = text.replaceRange(pos, pos, insert);
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: pos + insert.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = <({IconData icon, String tip, VoidCallback onTap})>[
      (icon: Icons.format_bold_rounded, tip: 'Bold', onTap: () => _wrap('**', '**')),
      (icon: Icons.format_italic_rounded, tip: 'Italic', onTap: () => _wrap('*', '*')),
      (icon: Icons.strikethrough_s_rounded, tip: 'Strikethrough', onTap: () => _wrap('~~', '~~')),
      (icon: Icons.code_rounded, tip: 'Inline code', onTap: () => _wrap('`', '`')),
      (icon: Icons.format_quote_rounded, tip: 'Quote', onTap: () => _prefixLine('> ')),
      (icon: Icons.visibility_off_outlined, tip: 'Spoiler', onTap: () => _wrap('>!', '!<')),
      (icon: Icons.link_rounded, tip: 'Link', onTap: () => _wrap('[', '](https://)', placeholder: 'link')),
      (icon: Icons.format_list_bulleted_rounded, tip: 'Bullet list', onTap: () => _prefixLine('- ')),
      if (onUploadImage != null)
        (icon: Icons.image_outlined, tip: 'Upload image', onTap: onUploadImage!),
      if (onInsertGif != null)
        (icon: Icons.gif_box_outlined, tip: 'Insert GIF', onTap: onInsertGif!),
    ];

    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: palette.elevated,
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 2),
        itemBuilder: (_, i) {
          final item = items[i];
          return IconButton(
            tooltip: item.tip,
            visualDensity: VisualDensity.compact,
            icon: Icon(item.icon, size: 19, color: palette.text),
            onPressed: () {
              HapticFeedback.selectionClick();
              item.onTap();
            },
          );
        },
      ),
    );
  }
}
