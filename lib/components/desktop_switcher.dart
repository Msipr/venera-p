import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera/components/desktop_overview.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/utils/translations.dart';

/// Placement orientation for the desktop switcher and its hover name label.
enum DesktopSwitcherPlacement {
  leftSidebar,
  rightSidebar,
  topBar,
}

/// Pure windowing calculation for single-axis (`1×N` / `N×1`) desktop switchers.
class DesktopSwitcherLayout {
  const DesktopSwitcherLayout({
    required this.visibleIndices,
    required this.showAddButton,
    required this.showOverviewButton,
    required this.isOverflow,
  });

  final List<int> visibleIndices;
  final bool showAddButton;
  final bool showOverviewButton;
  final bool isOverflow;

  static DesktopSwitcherLayout compute({
    required double availableExtent,
    required double itemExtent,
    required double spacing,
    required int totalCount,
    required int activeIndex,
  }) {
    if (!availableExtent.isFinite ||
        availableExtent < itemExtent ||
        totalCount <= 0) {
      return const DesktopSwitcherLayout(
        visibleIndices: <int>[],
        showAddButton: false,
        showOverviewButton: false,
        isOverflow: false,
      );
    }

    final maxSlots =
        ((availableExtent + spacing) / (itemExtent + spacing)).floor();
    if (maxSlots <= 0) {
      return const DesktopSwitcherLayout(
        visibleIndices: <int>[],
        showAddButton: false,
        showOverviewButton: false,
        isOverflow: false,
      );
    }

    // No overflow: show all existing desktops plus compact '+' button at the end.
    if (maxSlots >= totalCount + 1) {
      return DesktopSwitcherLayout(
        visibleIndices: List<int>.generate(totalCount, (i) => i),
        showAddButton: true,
        showOverviewButton: false,
        isOverflow: false,
      );
    }

    // Overflow: reserve last visible slot for the desktop multitasking button,
    // and ensure the active desktop is always included in the visible slice.
    if (maxSlots == 1) {
      return const DesktopSwitcherLayout(
        visibleIndices: <int>[],
        showAddButton: false,
        showOverviewButton: true,
        isOverflow: true,
      );
    }

    final visibleDesktopSlots = math.min(totalCount, maxSlots - 1);
    final safeActive = activeIndex.clamp(0, totalCount - 1);
    var start = safeActive - (visibleDesktopSlots ~/ 2);
    start = start.clamp(0, totalCount - visibleDesktopSlots);

    return DesktopSwitcherLayout(
      visibleIndices: List<int>.generate(
        visibleDesktopSlots,
        (offset) => start + offset,
      ),
      showAddButton: false,
      showOverviewButton: true,
      isOverflow: true,
    );
  }
}

Future<void> _showDesktopTileMenu(
  BuildContext context,
  Offset globalPosition,
  DesktopInstance desktop, {
  DesktopCloseSnapshotStore? snapshotStore,
}) async {
  final overlay =
      Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
  final position = overlay != null
      ? RelativeRect.fromRect(
          Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
          Offset.zero & overlay.size,
        )
      : const RelativeRect.fromLTRB(0, 0, 0, 0);

  final action = await showMenu<String>(
    context: context,
    position: position,
    items: [
      PopupMenuItem(
        value: 'switch',
        child: Row(
          children: [
            const Icon(Icons.desktop_windows_outlined, size: 18),
            const SizedBox(width: 8),
            Text('Switch'.tl),
          ],
        ),
      ),
      PopupMenuItem(
        value: 'rename',
        child: Row(
          children: [
            const Icon(Icons.edit_outlined, size: 18),
            const SizedBox(width: 8),
            Text('Rename'.tl),
          ],
        ),
      ),
      PopupMenuItem(
        value: 'close',
        child: Row(
          children: [
            const Icon(Icons.close, size: 18),
            const SizedBox(width: 8),
            Text('Close desktop'.tl),
          ],
        ),
      ),
      PopupMenuItem(
        value: 'overview',
        child: Row(
          children: [
            const Icon(Icons.view_carousel_outlined, size: 18),
            const SizedBox(width: 8),
            Text('Manage desktops'.tl),
          ],
        ),
      ),
    ],
  );

  if (!context.mounted || action == null) return;
  switch (action) {
    case 'switch':
      DesktopManager.instance.switchDesktop(desktop.desktopId);
      break;
    case 'rename':
      await showRenameDesktopDialog(context, desktop);
      break;
    case 'close':
      await runSafeCloseDesktopWithFeedback(
        context,
        desktop,
        snapshotStore: snapshotStore,
      );
      break;
    case 'overview':
      await DesktopOverviewSheet.show(context, snapshotStore: snapshotStore);
      break;
  }
}

/// Distinct target kinds handled by the shared hover overlay host.
enum DesktopSwitcherHoverTargetKind {
  desktopTile,
  addDesktopButton,
  overviewButton,
}

@immutable
class _DesktopHoverTarget {
  const _DesktopHoverTarget.desktopTile(String this.desktopId)
    : kind = DesktopSwitcherHoverTargetKind.desktopTile,
      id = desktopId;

  const _DesktopHoverTarget.addButton()
    : kind = DesktopSwitcherHoverTargetKind.addDesktopButton,
      desktopId = null,
      id = '__action_add_desktop__';

  const _DesktopHoverTarget.overviewButton()
    : kind = DesktopSwitcherHoverTargetKind.overviewButton,
      desktopId = null,
      id = '__action_overview__';

  final DesktopSwitcherHoverTargetKind kind;
  final String? desktopId;
  final String id;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _DesktopHoverTarget && kind == other.kind && id == other.id);

  @override
  int get hashCode => Object.hash(kind, id);
}

class _DesktopHoverCallbacks {
  const _DesktopHoverCallbacks({
    required this.hoverEnabled,
    required this.anchorKeyFor,
    required this.handleEnter,
    required this.handleExit,
    required this.clearHover,
  });

  final bool hoverEnabled;
  final GlobalKey Function(_DesktopHoverTarget target) anchorKeyFor;
  final void Function(_DesktopHoverTarget target, GlobalKey anchorKey)
  handleEnter;
  final void Function(_DesktopHoverTarget target) handleExit;
  final VoidCallback clearHover;
}

class _DesktopHoverLabelLayoutDelegate extends SingleChildLayoutDelegate {
  _DesktopHoverLabelLayoutDelegate({
    required this.anchorRect,
    required this.placement,
    required this.hoveredTarget,
  });

  static const double _gap = 8.0;
  static const double _viewportPadding = 8.0;

  final Rect anchorRect;
  final DesktopSwitcherPlacement placement;
  final _DesktopHoverTarget hoveredTarget;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW = math.max(
      0.0,
      math.min(180.0, constraints.maxWidth - _viewportPadding * 2),
    );
    final maxH = math.max(0.0, constraints.maxHeight - _viewportPadding * 2);
    return BoxConstraints(maxWidth: maxW, maxHeight: maxH);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    late double rawX;
    late double rawY;
    switch (placement) {
      case DesktopSwitcherPlacement.leftSidebar:
        rawX = anchorRect.right + _gap;
        rawY = anchorRect.center.dy - childSize.height / 2;
        break;
      case DesktopSwitcherPlacement.rightSidebar:
        rawX = anchorRect.left - _gap - childSize.width;
        rawY = anchorRect.center.dy - childSize.height / 2;
        break;
      case DesktopSwitcherPlacement.topBar:
        rawX = anchorRect.center.dx - childSize.width / 2;
        rawY = anchorRect.bottom + _gap;
        break;
    }

    final maxX = math.max(
      _viewportPadding,
      size.width - childSize.width - _viewportPadding,
    );
    final maxY = math.max(
      _viewportPadding,
      size.height - childSize.height - _viewportPadding,
    );
    final clampedX = rawX.clamp(_viewportPadding, maxX).toDouble();
    final clampedY = rawY.clamp(_viewportPadding, maxY).toDouble();
    return Offset(clampedX, clampedY);
  }

  @override
  bool shouldRelayout(covariant _DesktopHoverLabelLayoutDelegate oldDelegate) {
    return oldDelegate.hoveredTarget != hoveredTarget ||
        oldDelegate.anchorRect != anchorRect ||
        oldDelegate.placement != placement;
  }
}

/// Parent-scoped hover overlay coordinator holding a single [OverlayPortal] and
/// enforcing mutual exclusion, ownership guards, and full lifecycle cleanup.
class _DesktopSwitcherHoverHost extends StatefulWidget {
  const _DesktopSwitcherHoverHost({
    required this.placement,
    required this.hoverEnabled,
    required this.builder,
  });

  final DesktopSwitcherPlacement placement;
  final bool hoverEnabled;
  final Widget Function(BuildContext context, _DesktopHoverCallbacks hover)
  builder;

  @override
  State<_DesktopSwitcherHoverHost> createState() =>
      _DesktopSwitcherHoverHostState();
}

class _DesktopSwitcherHoverHostState extends State<_DesktopSwitcherHoverHost>
    with WidgetsBindingObserver {
  final OverlayPortalController _overlayController = OverlayPortalController();
  final Map<_DesktopHoverTarget, GlobalKey> _anchorKeys =
      <_DesktopHoverTarget, GlobalKey>{};
  final Set<ScrollPosition> _observedScrollPositions = <ScrollPosition>{};

  _DesktopHoverTarget? _hoveredTarget;
  GlobalKey? _hoveredAnchorKey;
  String? _lastActiveDesktopId;
  List<String> _lastDesktopIds = const <String>[];
  bool _pendingPostFrameClear = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DesktopManager.instance.addListener(_onDesktopManagerChanged);
    appdata.settings.addListener(_onSettingsChanged);
    _syncManagerSnapshot();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncScrollListeners();
  }

  @override
  void didUpdateWidget(covariant _DesktopSwitcherHoverHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.placement != widget.placement ||
        (!widget.hoverEnabled && oldWidget.hoverEnabled)) {
      _scheduleClearHoverIfNeeded();
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _clearHover();
  }

  @override
  void dispose() {
    _hoveredTarget = null;
    _hoveredAnchorKey = null;
    _detachScrollListeners();
    WidgetsBinding.instance.removeObserver(this);
    DesktopManager.instance.removeListener(_onDesktopManagerChanged);
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _syncManagerSnapshot() {
    final manager = DesktopManager.instance;
    _lastActiveDesktopId = manager.activeDesktopId;
    _lastDesktopIds = manager.desktops.map((d) => d.desktopId).toList();
  }

  void _syncScrollListeners() {
    final nextPositions = <ScrollPosition>{};
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final pos = (element.state as ScrollableState).position;
        nextPositions.add(pos);
      }
      return true;
    });

    final toRemove = _observedScrollPositions
        .where((pos) => !nextPositions.contains(pos))
        .toList();
    for (final pos in toRemove) {
      pos.removeListener(_onAncestorScroll);
      _observedScrollPositions.remove(pos);
    }

    for (final pos in nextPositions) {
      if (_observedScrollPositions.add(pos)) {
        pos.addListener(_onAncestorScroll);
      }
    }
  }

  void _detachScrollListeners() {
    for (final pos in _observedScrollPositions) {
      pos.removeListener(_onAncestorScroll);
    }
    _observedScrollPositions.clear();
  }

  void _onAncestorScroll() {
    _clearHover();
  }

  void _onSettingsChanged() {
    _scheduleClearHoverIfNeeded();
  }

  void _onDesktopManagerChanged() {
    if (!mounted) return;
    final manager = DesktopManager.instance;
    final nextActiveId = manager.activeDesktopId;
    final nextIds = manager.desktops.map((d) => d.desktopId).toList();

    final topologyOrActiveChanged =
        nextActiveId != _lastActiveDesktopId ||
        !listEquals(nextIds, _lastDesktopIds);

    _lastActiveDesktopId = nextActiveId;
    _lastDesktopIds = nextIds;

    // Prune stale anchor keys for closed desktops while retaining action button keys.
    final validIdSet = nextIds.toSet();
    _anchorKeys.removeWhere(
      (target, _) =>
          target.kind == DesktopSwitcherHoverTargetKind.desktopTile &&
          !validIdSet.contains(target.desktopId),
    );

    final hovered = _hoveredTarget;
    final hoveredTileMissing =
        hovered != null &&
        hovered.kind == DesktopSwitcherHoverTargetKind.desktopTile &&
        !validIdSet.contains(hovered.desktopId);
    if (hovered != null && (topologyOrActiveChanged || hoveredTileMissing)) {
      _scheduleClearHoverIfNeeded();
    }
  }

  void _scheduleClearHoverIfNeeded() {
    if (_hoveredTarget == null && !_overlayController.isShowing) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_pendingPostFrameClear) return;
      _pendingPostFrameClear = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _pendingPostFrameClear = false;
        if (!mounted) return;
        _clearHover();
      });
      return;
    }
    _clearHover();
  }

  GlobalKey _anchorKeyFor(_DesktopHoverTarget target) {
    return _anchorKeys.putIfAbsent(
      target,
      () => GlobalKey(debugLabel: 'desktop-switcher-anchor-${target.id}'),
    );
  }

  void _handleHoverEnter(_DesktopHoverTarget target, GlobalKey anchorKey) {
    if (!mounted || !widget.hoverEnabled) return;
    if (target.kind == DesktopSwitcherHoverTargetKind.desktopTile) {
      final desktop = DesktopManager.instance.findById(target.desktopId!);
      if (desktop == null || desktop.isClosed) return;
    }

    Tooltip.dismissAllToolTips();
    final sameOwner =
        _hoveredTarget == target && _hoveredAnchorKey == anchorKey;
    _hoveredTarget = target;
    _hoveredAnchorKey = anchorKey;

    if (!_overlayController.isShowing) {
      _overlayController.show();
    } else if (!sameOwner) {
      setState(() {});
    }
  }

  void _handleHoverExit(_DesktopHoverTarget target) {
    if (!mounted) return;
    // Ownership guard: never let an earlier target's delayed exit hide a newer owner's label.
    if (_hoveredTarget != target) return;
    _clearHover();
  }

  void _clearHover() {
    if (_hoveredTarget == null && !_overlayController.isShowing) return;
    _hoveredTarget = null;
    _hoveredAnchorKey = null;
    if (mounted && _overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  Widget _buildHoverPill(
    ThemeData theme,
    ColorScheme cs,
    String text,
  ) {
    return Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('desktop-switcher-hover-label'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: cs.inverseSurface,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: cs.onInverseSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildHoverOverlay(BuildContext overlayContext) {
    final target = _hoveredTarget;
    final anchorKey = _hoveredAnchorKey;
    if (!widget.hoverEnabled || target == null || anchorKey == null) {
      return const SizedBox.shrink();
    }

    DesktopInstance? desktop;
    String? staticLabel;
    switch (target.kind) {
      case DesktopSwitcherHoverTargetKind.desktopTile:
        desktop = DesktopManager.instance.findById(target.desktopId!);
        if (desktop == null || desktop.isClosed) {
          return const SizedBox.shrink();
        }
        break;
      case DesktopSwitcherHoverTargetKind.addDesktopButton:
        staticLabel = 'Add desktop'.tl;
        break;
      case DesktopSwitcherHoverTargetKind.overviewButton:
        staticLabel = 'Manage desktops'.tl;
        break;
    }

    final anchorObj = anchorKey.currentContext?.findRenderObject();
    final overlay =
        Overlay.maybeOf(context, rootOverlay: false) ??
        Overlay.maybeOf(overlayContext, rootOverlay: true);
    final overlayBox = overlay?.context.findRenderObject() as RenderBox?;
    if (anchorObj is! RenderBox ||
        !anchorObj.attached ||
        !anchorObj.hasSize ||
        overlayBox == null ||
        !overlayBox.attached ||
        !overlayBox.hasSize) {
      return const SizedBox.shrink();
    }

    final anchorRect =
        anchorObj.localToGlobal(Offset.zero, ancestor: overlayBox) &
        anchorObj.size;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return IgnorePointer(
      ignoring: true,
      child: SizedBox.expand(
        child: CustomSingleChildLayout(
          delegate: _DesktopHoverLabelLayoutDelegate(
            anchorRect: anchorRect,
            placement: widget.placement,
            hoveredTarget: target,
          ),
          child: desktop != null
              ? ListenableBuilder(
                  listenable: desktop,
                  builder: (context, _) =>
                      _buildHoverPill(theme, cs, desktop!.name),
                )
              : _buildHoverPill(theme, cs, staticLabel!),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final callbacks = _DesktopHoverCallbacks(
      hoverEnabled: widget.hoverEnabled,
      anchorKeyFor: _anchorKeyFor,
      handleEnter: _handleHoverEnter,
      handleExit: _handleHoverExit,
      clearHover: _clearHover,
    );
    return OverlayPortal(
      controller: _overlayController,
      overlayChildBuilder: _buildHoverOverlay,
      child: widget.builder(context, callbacks),
    );
  }
}

class _DesktopPreviewTile extends StatelessWidget {
  const _DesktopPreviewTile({
    super.key,
    required this.desktop,
    required this.isActive,
    required this.tileWidth,
    required this.tileHeight,
    this.slotWidth,
    this.slotHeight,
    this.showLabel = false,
    this.onTap,
    this.snapshotStore,
    this.onHoverEnter,
    this.onHoverExit,
    this.onInteractionClearHover,
  });

  final DesktopInstance desktop;
  final bool isActive;
  final double tileWidth;
  final double tileHeight;
  final double? slotWidth;
  final double? slotHeight;
  final bool showLabel;
  final VoidCallback? onTap;
  final DesktopCloseSnapshotStore? snapshotStore;
  final VoidCallback? onHoverEnter;
  final VoidCallback? onHoverExit;
  final VoidCallback? onInteractionClearHover;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveSlotHeight = math.max(tileHeight, slotHeight ?? tileHeight);
    void handleTap() {
      onInteractionClearHover?.call();
      if (onTap != null) {
        onTap!();
      } else {
        DesktopManager.instance.switchDesktop(desktop.desktopId);
      }
    }

    void openMenu(Offset globalPosition) {
      onInteractionClearHover?.call();
      _showDesktopTileMenu(
        context,
        globalPosition,
        desktop,
        snapshotStore: snapshotStore,
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        desktop,
        desktop.leftController,
        desktop.rightController,
      ]),
      builder: (context, _) {
        final hasLeftBiz = desktop.leftController.tabs.any((t) => !t.isHome);
        final hasRightBiz = desktop.rightController.tabs.isNotEmpty;
        final hasCustomDesktopIcon =
            loadCustomIconsConfig().specForDesktop(desktop.desktopId) != null;
        final Widget preview = hasCustomDesktopIcon
            ? Container(
                width: tileWidth,
                height: tileHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isActive ? cs.primary : cs.outlineVariant,
                    width: isActive ? 1.6 : 1,
                  ),
                  color: isActive
                      ? cs.primaryContainer.withValues(alpha: 0.25)
                      : Colors.transparent,
                ),
                child: CustomSlotIcon(
                  slot: desktopIconSlot(desktop.desktopId),
                  fallback: Icons.desktop_windows_outlined,
                  size: tileHeight - 6,
                  active: isActive,
                  color: isActive ? cs.primary : cs.onSurfaceVariant,
                ),
              )
            : DesktopSchematicPreview(
          splitRatio: desktop.splitRatio,
          hasLeftBusinessTabs: hasLeftBiz,
          hasRightBusinessTabs: hasRightBiz,
          isActive: isActive,
          width: tileWidth,
          height: tileHeight,
          dividerKey: ValueKey('desktop-switcher-divider-${desktop.desktopId}'),
        );

        final child = showLabel
            ? Row(
                children: [
                  preview,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      desktop.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: isActive ? FontWeight.w600 : null,
                        color: isActive ? cs.primary : cs.onSurface,
                      ),
                    ),
                  ),
                ],
              )
            : preview;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: onHoverEnter != null ? (_) => onHoverEnter!() : null,
          onExit: onHoverExit != null ? (_) => onHoverExit!() : null,
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => onInteractionClearHover?.call(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: (details) => openMenu(details.globalPosition),
              onSecondaryTapUp: (details) => openMenu(details.globalPosition),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: handleTap,
                  child: Container(
                    width: slotWidth,
                    height: effectiveSlotHeight,
                    padding: showLabel
                        ? const EdgeInsets.symmetric(horizontal: 6)
                        : EdgeInsets.zero,
                    decoration: showLabel && isActive
                        ? BoxDecoration(
                            color: cs.primaryContainer.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(8),
                          )
                        : null,
                    alignment: showLabel ? Alignment.centerLeft : Alignment.center,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DesktopSwitcherActionButton extends StatelessWidget {
  const _DesktopSwitcherActionButton({
    super.key,
    required this.icon,
    this.iconSlot,
    required this.semanticsLabel,
    required this.width,
    required this.height,
    required this.onTap,
    this.slotWidth,
    this.slotHeight,
    this.label,
    this.onHoverEnter,
    this.onHoverExit,
    this.onInteractionClearHover,
  });

  final IconData icon;
  final String? iconSlot;
  final String semanticsLabel;
  final double width;
  final double height;
  final double? slotWidth;
  final double? slotHeight;
  final VoidCallback onTap;
  final String? label;
  final VoidCallback? onHoverEnter;
  final VoidCallback? onHoverExit;
  final VoidCallback? onInteractionClearHover;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveSlotHeight = math.max(height, slotHeight ?? height);
    final box = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cs.outlineVariant),
        color: cs.surfaceContainerLow,
      ),
      alignment: Alignment.center,
      child: CustomSlotIcon(slot: iconSlot, fallback: icon, size: 15, color: cs.onSurfaceVariant),
    );

    final content = label != null
        ? Row(
            children: [
              box,
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          )
        : Center(child: box);

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: onHoverEnter != null ? (_) => onHoverEnter!() : null,
        onExit: onHoverExit != null ? (_) => onHoverExit!() : null,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => onInteractionClearHover?.call(),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                onInteractionClearHover?.call();
                onTap();
              },
              child: Container(
                width: slotWidth,
                height: effectiveSlotHeight,
                padding: label != null
                    ? const EdgeInsets.symmetric(horizontal: 6)
                    : EdgeInsets.zero,
                alignment: label != null ? Alignment.centerLeft : Alignment.center,
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Vertical `1×N` desktop switcher mounted inside left/right navigation sidebars.
class SidebarDesktopSwitcher extends StatelessWidget {
  const SidebarDesktopSwitcher({
    super.key,
    required this.showTitle,
    this.isLeftSidebar = true,
    this.onDesktopSelected,
    this.snapshotStore,
  });

  final bool showTitle;
  final bool isLeftSidebar;
  final VoidCallback? onDesktopSelected;
  final DesktopCloseSnapshotStore? snapshotStore;

  @override
  Widget build(BuildContext context) {
    final placement = isLeftSidebar
        ? DesktopSwitcherPlacement.leftSidebar
        : DesktopSwitcherPlacement.rightSidebar;

    return ListenableBuilder(
      listenable: DesktopManager.instance,
      builder: (context, _) {
        final manager = DesktopManager.instance;
        final desktops = manager.desktops;
        return LayoutBuilder(
          builder: (context, constraints) {
            final showRowLabel = showTitle && constraints.maxWidth >= 110;
            final tileWidth = showRowLabel
                ? 34.0
                : math.min(44.0, constraints.maxWidth);
            final tileHeight = 24.0;
            final slotHeight = showRowLabel ? 36.0 : 34.0;
            const spacing = 2.0;

            final layout = DesktopSwitcherLayout.compute(
              availableExtent: constraints.maxHeight,
              itemExtent: slotHeight,
              spacing: spacing,
              totalCount: desktops.length,
              activeIndex: manager.activeIndex,
            );

            if (layout.visibleIndices.isEmpty &&
                !layout.showAddButton &&
                !layout.showOverviewButton) {
              return const SizedBox.shrink();
            }

            return _DesktopSwitcherHoverHost(
              placement: placement,
              hoverEnabled: !showRowLabel,
              builder: (context, hover) {
                const addTarget = _DesktopHoverTarget.addButton();
                const overviewTarget = _DesktopHoverTarget.overviewButton();
                final addAnchorKey = hover.anchorKeyFor(addTarget);
                final overviewAnchorKey = hover.anchorKeyFor(overviewTarget);

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < layout.visibleIndices.length; i++) ...[
                      if (i > 0) const SizedBox(height: spacing),
                      Builder(
                        builder: (_) {
                          final d = desktops[layout.visibleIndices[i]];
                          final target = _DesktopHoverTarget.desktopTile(
                            d.desktopId,
                          );
                          final anchorKey = hover.anchorKeyFor(target);
                          void openMenu(Offset pos) {
                            hover.clearHover();
                            _showDesktopTileMenu(
                              context,
                              pos,
                              d,
                              snapshotStore: snapshotStore,
                            );
                          }

                          void selectDesktop() {
                            hover.clearHover();
                            manager.switchDesktop(d.desktopId);
                            onDesktopSelected?.call();
                          }

                          final tile = _DesktopPreviewTile(
                            key: ValueKey('sidebar-desktop-tile-${d.desktopId}'),
                            desktop: d,
                            isActive: d.desktopId == manager.activeDesktopId,
                            tileWidth: tileWidth,
                            tileHeight: tileHeight,
                            slotWidth: showRowLabel ? null : tileWidth,
                            slotHeight: slotHeight,
                            showLabel: showRowLabel,
                            snapshotStore: snapshotStore,
                            onTap: selectDesktop,
                            onInteractionClearHover: hover.clearHover,
                          );
                          if (showRowLabel) {
                            return KeyedSubtree(key: anchorKey, child: tile);
                          }
                          // Expand full horizontal rail slot for compact tiles while keeping
                          // the keyed preview tile width identical to its schematic box.
                          return KeyedSubtree(
                            key: anchorKey,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: hover.hoverEnabled
                                  ? (_) =>
                                        hover.handleEnter(target, anchorKey)
                                  : null,
                              onExit: hover.hoverEnabled
                                  ? (_) => hover.handleExit(target)
                                  : null,
                              child: Listener(
                                behavior: HitTestBehavior.translucent,
                                onPointerDown: (_) => hover.clearHover(),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onLongPressStart: (details) =>
                                      openMenu(details.globalPosition),
                                  onSecondaryTapUp: (details) =>
                                      openMenu(details.globalPosition),
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: selectDesktop,
                                      child: Center(child: tile),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    if (layout.showAddButton) ...[
                      if (layout.visibleIndices.isNotEmpty)
                        const SizedBox(height: spacing),
                      KeyedSubtree(
                        key: addAnchorKey,
                        child: _DesktopSwitcherActionButton(
                          key: const ValueKey('sidebar-desktop-add-btn'),
                          icon: Icons.add,
                          iconSlot: 'desktop_add',
                          semanticsLabel: 'Add desktop'.tl,
                          width: tileWidth,
                          height: tileHeight,
                          slotWidth: showRowLabel ? null : constraints.maxWidth,
                          slotHeight: slotHeight,
                          label: showRowLabel ? 'New desktop'.tl : null,
                          onHoverEnter: hover.hoverEnabled
                              ? () => hover.handleEnter(addTarget, addAnchorKey)
                              : null,
                          onHoverExit: hover.hoverEnabled
                              ? () => hover.handleExit(addTarget)
                              : null,
                          onInteractionClearHover: hover.clearHover,
                          onTap: () {
                            hover.clearHover();
                            manager.createDesktop();
                          },
                        ),
                      ),
                    ],
                    if (layout.showOverviewButton) ...[
                      if (layout.visibleIndices.isNotEmpty)
                        const SizedBox(height: spacing),
                      KeyedSubtree(
                        key: overviewAnchorKey,
                        child: _DesktopSwitcherActionButton(
                          key: const ValueKey('sidebar-desktop-overview-btn'),
                          icon: Icons.grid_view_rounded,
                          iconSlot: 'desktop_overview',
                          semanticsLabel: 'Manage desktops'.tl,
                          width: tileWidth,
                          height: tileHeight,
                          slotWidth: showRowLabel ? null : constraints.maxWidth,
                          slotHeight: slotHeight,
                          label: showRowLabel ? 'Manage desktops'.tl : null,
                          onHoverEnter: hover.hoverEnabled
                              ? () => hover.handleEnter(
                                  overviewTarget,
                                  overviewAnchorKey,
                                )
                              : null,
                          onHoverExit: hover.hoverEnabled
                              ? () => hover.handleExit(overviewTarget)
                              : null,
                          onInteractionClearHover: hover.clearHover,
                          onTap: () {
                            hover.clearHover();
                            DesktopOverviewSheet.show(
                              context,
                              snapshotStore: snapshotStore,
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Horizontal `N×1` desktop switcher mounted in [NavTopStatusBar] between time
/// and trailing action/status controls.
class TopBarDesktopSwitcher extends StatelessWidget {
  const TopBarDesktopSwitcher({
    super.key,
    this.snapshotStore,
  });

  final DesktopCloseSnapshotStore? snapshotStore;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DesktopManager.instance,
      builder: (context, _) {
        final manager = DesktopManager.instance;
        final desktops = manager.desktops;
        return LayoutBuilder(
          builder: (context, constraints) {
            const tileWidth = 30.0;
            const tileHeight = 22.0;
            const slotWidth = 36.0;
            const slotHeight = 36.0;
            const actionWidth = 28.0;
            const spacing = 2.0;

            final layout = DesktopSwitcherLayout.compute(
              availableExtent: constraints.maxWidth,
              itemExtent: slotWidth,
              spacing: spacing,
              totalCount: desktops.length,
              activeIndex: manager.activeIndex,
            );

            if (layout.visibleIndices.isEmpty &&
                !layout.showAddButton &&
                !layout.showOverviewButton) {
              return const SizedBox.shrink();
            }

            return _DesktopSwitcherHoverHost(
              placement: DesktopSwitcherPlacement.topBar,
              hoverEnabled: true,
              builder: (context, hover) {
                const addTarget = _DesktopHoverTarget.addButton();
                const overviewTarget = _DesktopHoverTarget.overviewButton();
                final addAnchorKey = hover.anchorKeyFor(addTarget);
                final overviewAnchorKey = hover.anchorKeyFor(overviewTarget);

                return Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < layout.visibleIndices.length; i++) ...[
                        if (i > 0) const SizedBox(width: spacing),
                        Builder(
                          builder: (_) {
                            final d = desktops[layout.visibleIndices[i]];
                            final target = _DesktopHoverTarget.desktopTile(
                              d.desktopId,
                            );
                            final anchorKey = hover.anchorKeyFor(target);
                            return KeyedSubtree(
                              key: anchorKey,
                              child: _DesktopPreviewTile(
                                key: ValueKey(
                                  'topbar-desktop-tile-${d.desktopId}',
                                ),
                                desktop: d,
                                isActive: d.desktopId == manager.activeDesktopId,
                                tileWidth: tileWidth,
                                tileHeight: tileHeight,
                                slotWidth: slotWidth,
                                slotHeight: slotHeight,
                                snapshotStore: snapshotStore,
                                onHoverEnter: () =>
                                    hover.handleEnter(target, anchorKey),
                                onHoverExit: () => hover.handleExit(target),
                                onInteractionClearHover: hover.clearHover,
                                onTap: () {
                                  hover.clearHover();
                                  manager.switchDesktop(d.desktopId);
                                },
                              ),
                            );
                          },
                        ),
                      ],
                      if (layout.showAddButton) ...[
                        if (layout.visibleIndices.isNotEmpty)
                          const SizedBox(width: spacing),
                        KeyedSubtree(
                          key: addAnchorKey,
                          child: _DesktopSwitcherActionButton(
                            key: const ValueKey('topbar-desktop-add-btn'),
                            icon: Icons.add,
                            semanticsLabel: 'Add desktop'.tl,
                            width: actionWidth,
                            height: tileHeight,
                            slotWidth: slotWidth,
                            slotHeight: slotHeight,
                            onHoverEnter: () =>
                                hover.handleEnter(addTarget, addAnchorKey),
                            onHoverExit: () => hover.handleExit(addTarget),
                            onInteractionClearHover: hover.clearHover,
                            onTap: () {
                              hover.clearHover();
                              manager.createDesktop();
                            },
                          ),
                        ),
                      ],
                      if (layout.showOverviewButton) ...[
                        if (layout.visibleIndices.isNotEmpty)
                          const SizedBox(width: spacing),
                        KeyedSubtree(
                          key: overviewAnchorKey,
                          child: _DesktopSwitcherActionButton(
                            key: const ValueKey('topbar-desktop-overview-btn'),
                            icon: Icons.grid_view_rounded,
                            semanticsLabel: 'Manage desktops'.tl,
                            width: actionWidth,
                            height: tileHeight,
                            slotWidth: slotWidth,
                            slotHeight: slotHeight,
                            onHoverEnter: () => hover.handleEnter(
                              overviewTarget,
                              overviewAnchorKey,
                            ),
                            onHoverExit: () => hover.handleExit(overviewTarget),
                            onInteractionClearHover: hover.clearHover,
                            onTap: () {
                              hover.clearHover();
                              DesktopOverviewSheet.show(
                                context,
                                snapshotStore: snapshotStore,
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
