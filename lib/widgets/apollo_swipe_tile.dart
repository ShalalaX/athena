import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';

/// Athena 2-stage horizontal swipe gesture container:
/// - Keeps a **single stable widget tree** so swiping NEVER unmounts/remounts
///   child `PostCard`s, images, galleries, or video players!
/// - Drives translation & reveal badge via `ValueNotifier<double>` so horizontal
///   drag updates never rebuild `widget.child`.
class ApolloSwipeTile extends StatefulWidget {
  final Widget child;
  final SwipeAction rightShort;
  final SwipeAction rightLong;
  final SwipeAction leftShort;
  final SwipeAction leftLong;
  final void Function(SwipeAction action) onAction;

  const ApolloSwipeTile({
    super.key,
    required this.child,
    required this.rightShort,
    required this.rightLong,
    required this.leftShort,
    required this.leftLong,
    required this.onAction,
  });

  @override
  State<ApolloSwipeTile> createState() => _ApolloSwipeTileState();
}

class _ApolloSwipeTileState extends State<ApolloSwipeTile> {
  final ValueNotifier<double> _dragDx = ValueNotifier<double>(0);
  int _lastStage = 0; // 0 none, 1 short, 2 long

  static const double _shortThreshold = 68;
  static const double _longThreshold = 152;

  @override
  void dispose() {
    _dragDx.dispose();
    super.dispose();
  }

  SwipeAction _actionFor(double dx) {
    if (dx > 0) {
      if (dx >= _longThreshold && widget.rightLong != SwipeAction.none) {
        return widget.rightLong;
      }
      return widget.rightShort;
    } else if (dx < 0) {
      if (dx.abs() >= _longThreshold && widget.leftLong != SwipeAction.none) {
        return widget.leftLong;
      }
      return widget.leftShort;
    }
    return SwipeAction.none;
  }

  int _stageFor(double dx) {
    final abs = dx.abs();
    final hasLong = (dx > 0 && widget.rightLong != SwipeAction.none) ||
        (dx < 0 && widget.leftLong != SwipeAction.none);
    if (hasLong && abs >= _longThreshold) return 2;
    if (abs >= _shortThreshold) return 1;
    return 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final nextDx = (_dragDx.value + details.delta.dx).clamp(-220.0, 220.0);
    if (nextDx > 0 &&
        widget.rightShort == SwipeAction.none &&
        widget.rightLong == SwipeAction.none) {
      return;
    }
    if (nextDx < 0 &&
        widget.leftShort == SwipeAction.none &&
        widget.leftLong == SwipeAction.none) {
      return;
    }

    _dragDx.value = nextDx;
    final stage = _stageFor(nextDx);
    if (stage != _lastStage) {
      if (stage == 1) HapticFeedback.selectionClick();
      if (stage == 2) HapticFeedback.mediumImpact();
      _lastStage = stage;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final dx = _dragDx.value;
    final stage = _stageFor(dx);
    final action = _actionFor(dx);
    _dragDx.value = 0;
    _lastStage = 0;
    if (stage > 0 && action != SwipeAction.none) {
      widget.onAction(action);
    }
  }

  void _onDragCancel() {
    _dragDx.value = 0;
    _lastStage = 0;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: ValueListenableBuilder<double>(
        valueListenable: _dragDx,
        child: widget.child,
        builder: (context, dx, child) {
          final action = dx == 0 ? SwipeAction.none : _actionFor(dx);
          final stage = dx == 0 ? 0 : _stageFor(dx);
          final isRight = dx > 0;

          return Stack(
            children: [
              if (dx != 0 && action != SwipeAction.none)
                Positioned.fill(
                  child: Container(
                    color:
                        action.color.withValues(alpha: stage > 0 ? 0.28 : 0.12),
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    alignment:
                        isRight ? Alignment.centerLeft : Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isRight) ...[
                          Icon(
                            action.icon,
                            color: action.color,
                            size: stage == 2 ? 26 : 22,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            action.label,
                            style: TextStyle(
                              color: action.color,
                              fontWeight: FontWeight.w800,
                              fontSize: stage == 2 ? 14 : 12.5,
                            ),
                          ),
                        ] else ...[
                          Text(
                            action.label,
                            style: TextStyle(
                              color: action.color,
                              fontWeight: FontWeight.w800,
                              fontSize: stage == 2 ? 14 : 12.5,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            action.icon,
                            color: action.color,
                            size: stage == 2 ? 26 : 22,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(dx, 0),
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}
