import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_state.dart';

/// Athena 2-stage horizontal swipe gesture container:
/// Short swipe triggers the primary action; pulling past the long threshold
/// triggers the secondary action with distinct haptic feedback and color pop.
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

class _ApolloSwipeTileState extends State<ApolloSwipeTile>
    with SingleTickerProviderStateMixin {
  double _dragDx = 0;
  int _lastStage = 0; // 0 none, 1 short, 2 long

  static const double _shortThreshold = 68;
  static const double _longThreshold = 152;

  SwipeAction get _activeAction {
    if (_dragDx > 0) {
      if (_dragDx >= _longThreshold && widget.rightLong != SwipeAction.none) {
        return widget.rightLong;
      }
      return widget.rightShort;
    } else if (_dragDx < 0) {
      if (_dragDx.abs() >= _longThreshold &&
          widget.leftLong != SwipeAction.none) {
        return widget.leftLong;
      }
      return widget.leftShort;
    }
    return SwipeAction.none;
  }

  int get _currentStage {
    final abs = _dragDx.abs();
    final hasLong = (_dragDx > 0 && widget.rightLong != SwipeAction.none) ||
        (_dragDx < 0 && widget.leftLong != SwipeAction.none);
    if (hasLong && abs >= _longThreshold) return 2;
    if (abs >= _shortThreshold) return 1;
    return 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final nextDx = (_dragDx + details.delta.dx).clamp(-220.0, 220.0);
    // Prevent dragging in a direction where both short & long are disabled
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

    setState(() => _dragDx = nextDx);
    final stage = _currentStage;
    if (stage != _lastStage) {
      if (stage == 1) HapticFeedback.selectionClick();
      if (stage == 2) HapticFeedback.mediumImpact();
      _lastStage = stage;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final stage = _currentStage;
    final action = _activeAction;
    setState(() {
      _dragDx = 0;
      _lastStage = 0;
    });
    if (stage > 0 && action != SwipeAction.none) {
      widget.onAction(action);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Zero-overhead fast path while scrolling at rest (no Stack/Matrix4 allocation)
    if (_dragDx == 0) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        child: widget.child,
      );
    }

    final action = _activeAction;
    final stage = _currentStage;
    final isRight = _dragDx > 0;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => setState(() {
        _dragDx = 0;
        _lastStage = 0;
      }),
      child: Stack(
        children: [
          if (action != SwipeAction.none)
            Positioned.fill(
              child: Container(
                color: action.color.withValues(alpha: stage > 0 ? 0.28 : 0.12),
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
            offset: Offset(_dragDx, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
