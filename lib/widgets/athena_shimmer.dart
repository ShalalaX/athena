import 'package:flutter/material.dart';

import '../theme/athena_themes.dart';

/// Lightweight zero-dependency pulsing skeleton loader for feeds and profiles.
class AthenaFeedSkeleton extends StatefulWidget {
  final AthenaThemePalette palette;
  final int count;

  const AthenaFeedSkeleton({
    super.key,
    required this.palette,
    this.count = 4,
  });

  @override
  State<AthenaFeedSkeleton> createState() => _AthenaFeedSkeletonState();
}

class _AthenaFeedSkeletonState extends State<AthenaFeedSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.palette.elevated;
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) {
        final alpha = 0.45 + (_controller.value * 0.45);
        final bone = base.withValues(alpha: alpha);
        return ListView.separated(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: widget.count,
          separatorBuilder: (_, _) => Divider(
            height: 0.7,
            thickness: 0.7,
            color: widget.palette.separator.withValues(alpha: 0.5),
          ),
          itemBuilder: (_, index) => Container(
            color: widget.palette.card,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(bone, width: double.infinity, height: 15),
                const SizedBox(height: 8),
                _bar(bone, width: 220, height: 15),
                if (index.isEven) ...[
                  const SizedBox(height: 12),
                  Container(
                    height: 190,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: bone,
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    _bar(bone, width: 84, height: 11),
                    const SizedBox(width: 12),
                    _bar(bone, width: 64, height: 11),
                    const Spacer(),
                    _bar(bone, width: 42, height: 11),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _bar(Color color, {required double width, required double height}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}
