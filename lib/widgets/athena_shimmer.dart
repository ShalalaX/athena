import 'package:flutter/material.dart';

import '../theme/athena_themes.dart';

/// Lightweight zero-rebuild pulsing skeleton loader for feeds and profiles.
/// Uses a single compositor `FadeTransition` inside `RepaintBoundary` so zero
/// widgets rebuild per frame.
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
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _opacity = Tween<double>(begin: 0.45, end: 0.92).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bone = widget.palette.elevated;
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _opacity,
        child: ListView.separated(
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
        ),
      ),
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
