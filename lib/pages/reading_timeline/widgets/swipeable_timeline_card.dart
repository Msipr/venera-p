import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Shared horizontal swipe-action shell for timeline entry and reply cards.
///
/// Preserves vertical scroll priority, unified swipe unlock/open thresholds,
/// desktop secondary-click context menu, and consistent Edit / Delete strips.
class SwipeableTimelineCard extends StatefulWidget {
  final String itemKeyId;
  final bool isSwipeEnabled;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final Widget Function(
    BuildContext context,
    bool isSwipeOpen,
    VoidCallback closeSwipe,
  )
  builder;

  const SwipeableTimelineCard({
    super.key,
    required this.itemKeyId,
    required this.builder,
    this.isSwipeEnabled = true,
    this.onEdit,
    this.onDelete,
  });

  @override
  State<SwipeableTimelineCard> createState() => _SwipeableTimelineCardState();
}

class _SwipeableTimelineCardState extends State<SwipeableTimelineCard> {
  static const double _actionExtent = 124.0;
  static const double _swipeOpenThreshold = 64.0;
  static const double _swipeUnlockThreshold = 20.0;
  static const double _swipeDirectionRatio = 1.6;

  double _dragOffset = 0.0;
  double _dragStartOffset = 0.0;
  Offset? _dragOrigin;
  bool _isDragging = false;
  bool _swipeUnlocked = false;

  @override
  void didUpdateWidget(covariant SwipeableTimelineCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isSwipeEnabled && _dragOffset != 0.0) {
      _dragOffset = 0.0;
      _isDragging = false;
      _swipeUnlocked = false;
      _dragOrigin = null;
    }
  }

  bool get _canSwipe =>
      widget.isSwipeEnabled &&
      (widget.onEdit != null || widget.onDelete != null);

  void _closeSwipe() {
    if (_dragOffset != 0.0) {
      setState(() {
        _dragOffset = 0.0;
        _isDragging = false;
      });
    }
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (!_canSwipe) return;
    _dragOrigin = details.globalPosition;
    _dragStartOffset = _dragOffset;
    _isDragging = true;
    _swipeUnlocked = _dragStartOffset != 0.0;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_canSwipe) return;
    final origin = _dragOrigin;
    if (origin == null) return;
    final dx = details.globalPosition.dx - origin.dx;
    final dy = details.globalPosition.dy - origin.dy;

    if (!_swipeUnlocked) {
      if (dx.abs() >= _swipeUnlockThreshold &&
          dx.abs() >= dy.abs() * _swipeDirectionRatio) {
        _swipeUnlocked = true;
      } else {
        return;
      }
    }

    final nextOffset = (_dragStartOffset + dx).clamp(
      -_actionExtent,
      _actionExtent,
    );
    if (nextOffset != _dragOffset) {
      setState(() => _dragOffset = nextOffset);
    }
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (!_canSwipe) return;
    final origin = _dragOrigin;
    final dx = origin != null ? details.globalPosition.dx - origin.dx : 0.0;
    final dy = origin != null ? details.globalPosition.dy - origin.dy : 0.0;

    double target = 0.0;
    if (_dragStartOffset != 0.0) {
      final movedTowardCenter =
          (_dragStartOffset < 0 && dx >= 24.0) ||
          (_dragStartOffset > 0 && dx <= -24.0);
      target = movedTowardCenter ? 0.0 : _dragStartOffset;
    } else if (_swipeUnlocked &&
        dx.abs() >= _swipeOpenThreshold &&
        dx.abs() >= dy.abs() * _swipeDirectionRatio) {
      target = dx < 0 ? -_actionExtent : _actionExtent;
    }

    setState(() {
      _dragOffset = target;
      _isDragging = false;
      _swipeUnlocked = false;
      _dragOrigin = null;
    });
  }

  void _handleHorizontalDragCancel() {
    if (!_isDragging && _dragOrigin == null) return;
    setState(() {
      _dragOffset = _dragStartOffset;
      _isDragging = false;
      _swipeUnlocked = false;
      _dragOrigin = null;
    });
  }

  Widget _buildSwipeActionStrip(BuildContext context, {required bool isRight}) {
    final scheme = Theme.of(context).colorScheme;
    final id = widget.itemKeyId;

    return Positioned.fill(
      child: Align(
        alignment: isRight ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: _actionExtent,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (widget.onEdit != null)
                _SwipeActionButton(
                  key: ValueKey('swipe_edit_$id'),
                  icon: Icons.edit_outlined,
                  label: '编辑'.tl,
                  color: scheme.primary,
                  onTap: () {
                    _closeSwipe();
                    widget.onEdit?.call();
                  },
                ),
              if (widget.onDelete != null)
                _SwipeActionButton(
                  key: ValueKey('swipe_delete_$id'),
                  icon: Icons.delete_outline,
                  label: '删除'.tl,
                  color: scheme.error,
                  onTap: () {
                    _closeSwipe();
                    widget.onDelete?.call();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasActions = widget.onEdit != null || widget.onDelete != null;
    final isSwipeOpen = _dragOffset.abs() > 1.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _canSwipe ? _handleHorizontalDragStart : null,
        onHorizontalDragUpdate: _canSwipe ? _handleHorizontalDragUpdate : null,
        onHorizontalDragEnd: _canSwipe ? _handleHorizontalDragEnd : null,
        onHorizontalDragCancel: _canSwipe ? _handleHorizontalDragCancel : null,
        onSecondaryTapUp: (widget.isSwipeEnabled && hasActions)
            ? (details) => showReadingEntryActionMenu(
                context,
                globalPosition: details.globalPosition,
                onEdit: widget.onEdit,
                onDelete: widget.onDelete,
              )
            : null,
        child: Stack(
          children: [
            if (isSwipeOpen)
              _buildSwipeActionStrip(
                context,
                isRight: _dragOffset < 0,
              ),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: _dragOffset),
              duration: _isDragging
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, animatedOffset, child) =>
                  Transform.translate(
                    offset: Offset(animatedOffset, 0),
                    child: child,
                  ),
              child: widget.builder(context, isSwipeOpen, _closeSwipe),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwipeActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _SwipeActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
