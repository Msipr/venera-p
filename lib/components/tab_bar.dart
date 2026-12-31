import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_bar_position.dart';
import 'package:venera/components/status_cluster.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/components/custom_icon.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

class TabDragPayload {
  const TabDragPayload({
    required this.sourceController,
    required this.tab,
    this.desktopId,
  });

  final TabPaneController sourceController;
  final TabItem tab;
  final String? desktopId;
}

class _DelayedTabPointerState extends MultiDragPointerState {
  _DelayedTabPointerState(
    super.initialPosition,
    Duration delay,
    super.kind,
    super.gestureSettings,
  ) {
    _timer = Timer(delay, _delayPassed);
  }

  Timer? _timer;
  GestureMultiDragStartCallback? _starter;

  void _delayPassed() {
    assert(_timer != null);
    assert(pendingDelta != null);
    assert(pendingDelta!.distance <= computeHitSlop(kind, gestureSettings));
    _timer = null;
    if (_starter != null) {
      _starter!(initialPosition);
      _starter = null;
    } else {
      resolve(GestureDisposition.accepted);
    }
    assert(_starter == null);
  }

  void _ensureTimerStopped() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    assert(_starter == null);
    if (_timer == null) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
  }

  @override
  void checkForResolutionAfterMove() {
    if (_timer == null) {
      assert(_starter != null);
      return;
    }
    assert(pendingDelta != null);
    if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.rejected);
      _ensureTimerStopped();
    }
  }

  @override
  void rejected() {
    _ensureTimerStopped();
    super.rejected();
  }

  @override
  void dispose() {
    _ensureTimerStopped();
    super.dispose();
  }
}

class _AdaptiveTabMultiDragGestureRecognizer
    extends MultiDragGestureRecognizer {
  _AdaptiveTabMultiDragGestureRecognizer({
    this.delay = const Duration(milliseconds: 180),
    super.debugOwner,
    super.allowedButtonsFilter,
  });

  final Duration delay;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) {
    return _DelayedTabPointerState(
      event.position,
      delay,
      event.kind,
      gestureSettings,
    );
  }

  @override
  String get debugDescription => 'adaptive tab multidrag';
}

class _AdaptiveTabDraggable<T extends Object> extends Draggable<T> {
  const _AdaptiveTabDraggable({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.axis,
    super.childWhenDragging,
    super.feedbackOffset,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    super.onDragEnd,
    super.onDragCompleted,
    super.ignoringFeedbackSemantics,
    super.rootOverlay,
    super.hitTestBehavior,
    this.delay = const Duration(milliseconds: 180),
  });

  final Duration delay;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    return _AdaptiveTabMultiDragGestureRecognizer(
      delay: delay,
      allowedButtonsFilter: allowedButtonsFilter,
    )..onStart = onStart;
  }
}

class TabBarWidget extends StatefulWidget {
  const TabBarWidget({
    super.key,
    required this.controller,
    this.allowCrossPaneDrag = false,
    this.acceptCrossPaneDrop,
    this.onNewTabPressed,
    this.onOverviewPressed,
    this.showOverviewButton = true,
    this.reserveWindowButtons = true,
    this.isDesktopTitleBarMode = false,
    this.enableStatusClusterSlot = false,
    this.position,
  });

  /// Null follows the `tabBarPosition` setting (per pane, same config).
  final TabBarPosition? position;

  final bool enableStatusClusterSlot;

  final TabPaneController controller;
  final bool allowCrossPaneDrag;
  final bool? acceptCrossPaneDrop;
  final VoidCallback? onNewTabPressed;
  final VoidCallback? onOverviewPressed;
  final bool showOverviewButton;
  final bool reserveWindowButtons;
  final bool isDesktopTitleBarMode;

  @override
  State<TabBarWidget> createState() => _TabBarWidgetState();
}

class _TabBarWidgetState extends State<TabBarWidget> {
  final ScrollController _scrollController = ScrollController();
  double? _dragVerticalWidth;
  bool _hoverExpanded = false;
  double _lastExpandedWidth = kVerticalTabBarWidth;
  int _lastActiveIndex = -1;
  int _lastTabCount = 0;

  static const double plusWidth = 32.0;
  static const double dragMinWidth = 48.0;
  static const double tabMinWidth = 88.0;
  static const double tabMaxWidth = 220.0;

  void _showTabBarHistoryMenu(BuildContext context, Offset position) async {
    final colors = Theme.of(context).colorScheme;
    final items = <PopupMenuEntry<String>>[];
    if (TabSessionManager.instance.hasRestorableLastSession) {
      items.add(
        PopupMenuItem<String>(
          value: 'restore_workspace',
          child: Row(
            children: [
              Icon(Icons.restore_page_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 8),
              Text('Restore Previous Workspace'.tl),
            ],
          ),
        ),
      );
    }
    items.add(
      PopupMenuItem<String>(
        value: 'overview',
        child: Row(
          children: [
            Icon(Icons.grid_view_rounded, size: 18, color: colors.onSurface),
            const SizedBox(width: 8),
            Text('Tabs Overview'.tl),
          ],
        ),
      ),
    );

    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx + 1,
        position.dy + 1,
      ),
      items: items,
    );

    if (selected == 'restore_workspace') {
      await TabRouter.restoreLastSession();
    } else if (selected == 'overview') {
      (widget.onOverviewPressed ?? widget.controller.toggleOverview)();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Stage I-2: tabs shown in the bar. When idle hiding is on, idle
  /// tabs are filtered via the Stage I-1 policy engine (home and the
  /// current active tab are always exempt/visible).
  List<TabItem> get _visibleTabs {
    final all = widget.controller.tabs;
    final settings = appdata.settings;
    if (!settings.tabIdleEnabled || !settings.tabBarHideIdleTabs) {
      return all;
    }
    final scope = sourcePrefsScopeKey(
      desktopId: widget.controller.desktopId,
      paneName: widget.controller.name,
      temporaryIdentity: widget.controller,
    );
    final ctx = TabIdlePolicyContext(
      enabled: true,
      defaultDays: settings.tabIdleThresholdDays,
      activeTabId: widget.controller.activeTab?.id,
      exemptTabIds: settings.tabIdleExemptTabIds.toSet(),
      groups: overviewPersistentGroups(
        v2Raw: settings[tabGroupsV2Key],
        oldPinnedSources: settings['tabPinnedSources'],
      ),
      displayPrefs: parseSourceDisplayPrefs(
        settings['tabSourceDisplayPrefs'],
      ),
      applyToAutoGroups: settings.tabIdleApplyToAutoGroups,
      applyToCustomGroups: settings.tabIdleApplyToCustomGroups,
      nullBaselineByTabId: settings.tabIdleNullBaselineForScope(scope),
    );
    final idleIds = {
      for (final t in idleTabsWithPolicy(
        all,
        ctx: ctx,
        nowMs: TabPaneController.nowMsProvider(),
      ))
        t.id,
    };
    if (idleIds.isEmpty) return all;
    return [for (final t in all) if (!idleIds.contains(t.id)) t];
  }

  int _realIndexOf(TabItem tab) =>
      widget.controller.tabs.indexWhere((t) => t.id == tab.id);

  void _scrollToActiveTabIfNeeded({
    required double tabAreaWidth,
    required double tabWidth,
    required bool isScrollable,
  }) {
    if (!isScrollable ||
        !_scrollController.hasClients ||
        widget.controller.tabs.isEmpty) {
      return;
    }

    final visible = _visibleTabs;
    final visibleActiveIndex = visible.indexWhere(
      (t) => t.id == widget.controller.activeTab?.id,
    );
    if (visibleActiveIndex < 0 || visibleActiveIndex >= visible.length) {
      return;
    }

    final leftEdge = visibleActiveIndex * tabWidth;
    final rightEdge = (visibleActiveIndex + 1) * tabWidth;
    final currentScroll = _scrollController.offset;
    final maxExtent = _scrollController.position.maxScrollExtent;

    double? targetOffset;
    if (leftEdge < currentScroll) {
      targetOffset = leftEdge;
    } else if (rightEdge > currentScroll + tabAreaWidth) {
      targetOffset = rightEdge - tabAreaWidth;
    }

    if (targetOffset != null) {
      final safeMax = maxExtent > 0 ? maxExtent : 0.0;
      final finalOffset = targetOffset.clamp(
        0.0,
        targetOffset > safeMax ? targetOffset : safeMax,
      );
      _scrollController.animateTo(
        finalOffset,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  TabBarPosition get _position =>
      widget.position ??
      parseTabBarPosition(appdata.settings['tabBarPosition']);

  double get _verticalWidth =>
      _dragVerticalWidth ??
      parseVerticalTabBarWidth(appdata.settings[kTabBarVerticalWidthKey]);

  double? _resizeStartX;
  double? _resizeStartWidth;

  void _resizeVerticalBar(double globalDx) {
    // Total displacement from drag start (not incremental deltas, so
    // gesture slop does not make the handle lag the pointer).
    // Left sidebar grows rightward, right sidebar grows leftward.
    final startX = _resizeStartX;
    final startWidth = _resizeStartWidth;
    if (startX == null || startWidth == null) return;
    final delta = globalDx - startX;
    final signed = _position == TabBarPosition.left ? delta : -delta;
    setState(() {
      _dragVerticalWidth = (startWidth + signed).clamp(
        kVerticalTabBarMinWidth,
        kVerticalTabBarMaxWidth,
      );
    });
  }

  void _persistVerticalWidth() {
    final w = _dragVerticalWidth;
    if (w == null) return;
    appdata.settings[kTabBarVerticalWidthKey] = w;
    appdata.saveData(false);
  }

  Widget _verticalResizeHandle(ColorScheme colors, double effectiveWidth) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        key: const ValueKey('vertical_tab_bar_resize_handle'),
        behavior: HitTestBehavior.opaque,
        // DragDown fires at pointer-down, before slop, so the handle
        // tracks the pointer 1:1 from the grab point.
        onHorizontalDragDown: (d) {
          _resizeStartX = d.globalPosition.dx;
          _resizeStartWidth = effectiveWidth;
        },
        onHorizontalDragStart: (_) => _dragVerticalWidth = effectiveWidth,
        onHorizontalDragUpdate: (d) => _resizeVerticalBar(d.globalPosition.dx),
        onHorizontalDragEnd: (_) {
          if ((_dragVerticalWidth ?? 0) >= kVerticalTabBarCollapseWidth) {
            _lastExpandedWidth = _dragVerticalWidth!;
            _hoverExpanded = false;
          }
          _persistVerticalWidth();
        },
        onDoubleTap: () {
          setState(() => _dragVerticalWidth = kVerticalTabBarWidth);
          _persistVerticalWidth();
        },
        child: Container(
          width: 6,
          color: colors.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
    );
  }

  Widget _buildVerticalBar(BuildContext context, ColorScheme colors) {
    final tabs = _visibleTabs;
    final activeTabId = widget.controller.activeTab?.id;
    final mq = MediaQuery.of(context);
    Widget tile(int index, {bool collapsed = false}) {
      final tab = tabs[index];
      final isActive = tab.id == activeTabId;
      Widget rawTile() => InkWell(
        onTap: () => widget.controller.selectTab(
          _realIndexOf(tab),
          refreshActivation: true,
        ),
        child: Container(
          height: kVerticalTabTileHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: isActive ? colors.surface : Colors.transparent,
            border: Border(
              left: _position == TabBarPosition.left
                  ? BorderSide(
                      color: isActive ? colors.primary : Colors.transparent,
                      width: 2,
                    )
                  : BorderSide.none,
              right: _position == TabBarPosition.right
                  ? BorderSide(
                      color: isActive ? colors.primary : Colors.transparent,
                      width: 2,
                    )
                  : BorderSide.none,
            ),
          ),
          child: collapsed
              ? Tooltip(
                  message: tab.title,
                  child: Center(
                    child: Icon(
                      tab.icon ?? Icons.article_outlined,
                      size: 18,
                      color: isActive
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                )
              : Row(
                  children: [
                    if (tab.icon != null) ...[
                      Icon(
                        tab.icon,
                        size: 16,
                        color: isActive
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isActive
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () =>
                          widget.controller.closeTab(_realIndexOf(tab)),
                      child: Icon(
                        Icons.close,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
        ),
      );
      Widget t = rawTile();
      if (widget.allowCrossPaneDrag && !tab.isHome) {
        t = _AdaptiveTabDraggable<TabDragPayload>(
          data: TabDragPayload(
            sourceController: widget.controller,
            tab: tab,
            desktopId: widget.controller.desktopId,
          ),
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            color: colors.surfaceContainerHigh,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 220),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                tab.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          // Distinct instances: reusing one widget instance in both
          // slots triggers child._parent assertion when dragging.
          childWhenDragging: Opacity(opacity: 0.4, child: rawTile()),
          child: rawTile(),
        );
      }
      return t;
    }

    final collapsed = _verticalWidth < kVerticalTabBarCollapseWidth;
    Widget barRow(double totalWidth, bool iconOnly) {
      final bar = Container(
        // Total sidebar width (incl. 6px handle) is the persisted width.
        width: totalWidth > 6 ? totalWidth - 6 : totalWidth,
        padding: EdgeInsets.only(
          top: mq.padding.top,
          bottom: mq.padding.bottom,
        ),
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                itemCount: tabs.length,
                itemBuilder: (_, i) => tile(i, collapsed: iconOnly),
              ),
            ),
            if (widget.showOverviewButton)
              Align(
                // Inner edge, bottom: the overview close button lands
                // at this exact spot (see overviewSidebarActions).
                alignment: _position == TabBarPosition.left
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: IconButton(
                  key: const ValueKey('tab_bar_overview_trigger'),
                  icon: const CustomSlotIcon(
                    slot: 'overview',
                    fallback: Icons.grid_view_rounded,
                    size: 18,
                  ),
                  padding: const EdgeInsets.all(8),
                  constraints: const BoxConstraints(),
                  tooltip: 'Tabs Overview'.tl,
                  onPressed:
                      widget.onOverviewPressed ??
                      widget.controller.toggleOverview,
                ),
              ),
          ],
        ),
      );
      // Drag handle on the inner edge (facing the pane content).
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_position == TabBarPosition.right)
            _verticalResizeHandle(colors, totalWidth),
          bar,
          if (_position == TabBarPosition.left)
            _verticalResizeHandle(colors, totalWidth),
        ],
      );
    }

    Widget content = Material(
      color: colors.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Never feed unbounded constraints below: fall back to the
          // viewport size and clamp to the pane.
          final desired = _verticalWidth;
          final width = constraints.hasBoundedWidth
              ? desired.clamp(
                  0.0,
                  constraints.maxWidth < desired
                      ? constraints.maxWidth
                      : (constraints.maxWidth * 0.4 < desired
                            ? constraints.maxWidth * 0.4
                            : desired),
                )
              : desired;
          final height = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : mq.size.height;
          final hoverOverlay = collapsed && _hoverExpanded;
          final expandedWidth = _lastExpandedWidth.clamp(
            120.0,
            kVerticalTabBarMaxWidth,
          );
          return MouseRegion(
            onEnter: (_) {
              if (collapsed && !_hoverExpanded) {
                setState(() => _hoverExpanded = true);
              }
            },
            onExit: (_) {
              if (_hoverExpanded) setState(() => _hoverExpanded = false);
            },
            child: hoverOverlay
                // Layout keeps the collapsed width; the expanded bar
                // floats over the pane content (browser-style).
                ? Stack(
                    clipBehavior: Clip.none,
                    children: [
                      SizedBox(width: width, height: height),
                      Positioned(
                        top: 0,
                        bottom: 0,
                        left: _position == TabBarPosition.left ? 0 : null,
                        right: _position == TabBarPosition.right ? 0 : null,
                        width: expandedWidth,
                        child: Material(
                          key: const ValueKey('vertical_tab_bar_hover_overlay'),
                          elevation: 8,
                          color: colors.surfaceContainerLow,
                          child: barRow(expandedWidth, false),
                        ),
                      ),
                    ],
                  )
                : SizedBox(
                    width: width,
                    height: height,
                    child: barRow(width, collapsed),
                  ),
          );
        },
      ),
    );
    if (widget.acceptCrossPaneDrop ?? widget.allowCrossPaneDrag) {
      // Capture before reassigning: the builder closure runs later, and
      // reading `content` then would return the DragTarget itself,
      // recursing forever (stack overflow / freeze in dual pane).
      final inner = content;
      content = DragTarget<TabDragPayload>(
        onWillAcceptWithDetails: (d) =>
            (d.data.desktopId ?? d.data.sourceController.desktopId) ==
                widget.controller.desktopId &&
            d.data.sourceController != widget.controller,
        onAcceptWithDetails: (d) =>
            d.data.sourceController.moveTabTo(widget.controller, d.data.tab),
        builder: (context, candidate, _) => Container(
          decoration: candidate.isNotEmpty
              ? BoxDecoration(
                  border: Border.all(color: colors.primary, width: 2),
                )
              : null,
          child: inner,
        ),
      );
    }
    return content;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, appdata.settings]),
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        if (widget.controller.tabs.isEmpty && !widget.isDesktopTitleBarMode) {
          return const SizedBox.shrink();
        }
        // Vertical position always wins over desktop title-bar mode: the
        // pane places this bar in a Row, where the horizontal bar would
        // receive unbounded width (LayoutBuilder infinity + Expanded in
        // its inner Row) and throw/freeze. Title-strip registration is
        // separately gated to the top position in _checkRegistration.
        if (_position.isVertical) {
          return _buildVerticalBar(context, colors);
        }

        final mqPadding = MediaQuery.of(context).padding;
        final topInset = _position == TabBarPosition.top ? mqPadding.top : 0.0;
        final bottomInset = _position == TabBarPosition.bottom
            ? mqPadding.bottom
            : 0.0;
        final barHeight = widget.isDesktopTitleBarMode
            ? (mqPadding.top > 0 ? mqPadding.top : 36.0)
            : kTabBarHeight + topInset + bottomInset;

        final tabs = _visibleTabs;
        final activeIndex = widget.controller.activeIndex;
        final activeTabId = widget.controller.activeTab?.id;

        Widget tabBarContent = Material(
          color: colors.surfaceContainerLow,
          child: Container(
            height: barHeight,
            padding: widget.isDesktopTitleBarMode
                ? EdgeInsets.zero
                : EdgeInsets.only(top: topInset, bottom: bottomInset),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Guard against unbounded width (e.g. placed in a Row):
                // infinity here breaks tab sizing and the inner Expanded.
                final totalWidth = constraints.hasBoundedWidth
                    ? constraints.maxWidth
                    : MediaQuery.of(context).size.width;
                final reservedWidth =
                    (widget.isDesktopTitleBarMode &&
                        widget.reserveWindowButtons)
                    ? kWindowButtonsWidth
                    : 0.0;
                final showOverview = widget.showOverviewButton;
                final overviewBtnWidth = showOverview ? plusWidth : 0.0;

                final rawTabArea =
                    totalWidth -
                    overviewBtnWidth -
                    dragMinWidth -
                    reservedWidth;
                final tabAreaWidth = rawTabArea > 0 ? rawTabArea : 0.0;

                final n = tabs.length;
                final double idealTabWidth = (n > 0)
                    ? (tabAreaWidth / n).clamp(tabMinWidth, tabMaxWidth)
                    : tabMaxWidth;
                final bool isScrollable = (n * tabMinWidth) > tabAreaWidth;

                final double tabWidth = isScrollable
                    ? tabMinWidth
                    : idealTabWidth;

                if (activeIndex != _lastActiveIndex || n != _lastTabCount) {
                  _lastActiveIndex = activeIndex;
                  _lastTabCount = n;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    _scrollToActiveTabIfNeeded(
                      tabAreaWidth: tabAreaWidth,
                      tabWidth: tabWidth,
                      isScrollable: isScrollable,
                    );
                  });
                }

                Widget buildTabTile(int index) {
                  final tab = tabs[index];
                  final isActive = tab.id == activeTabId;

                  Widget rawTile() => InkWell(
                    onTap: () => widget.controller.selectTab(
                      _realIndexOf(tab),
                      refreshActivation: true,
                    ),
                    child: Container(
                      width: tabWidth,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: isActive ? colors.surface : Colors.transparent,
                        border: Border(
                          bottom: _position == TabBarPosition.top
                              ? BorderSide(
                                  color: isActive
                                      ? colors.primary
                                      : Colors.transparent,
                                  width: 2.0,
                                )
                              : BorderSide.none,
                          top: _position == TabBarPosition.bottom
                              ? BorderSide(
                                  color: isActive
                                      ? colors.primary
                                      : Colors.transparent,
                                  width: 2.0,
                                )
                              : BorderSide.none,
                        ),
                      ),
                      child: Row(
                        children: [
                          if (tab.icon != null) ...[
                            Icon(
                              tab.icon,
                              size: 16,
                              color: isActive
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              tab.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isActive
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: isActive
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          GestureDetector(
                            onTap: () => widget.controller.closeTab(
                              _realIndexOf(tab),
                            ),
                            child: Icon(
                              Icons.close,
                              size: 14,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  Widget tile = rawTile();
                  if (widget.allowCrossPaneDrag && !tab.isHome) {
                    tile = _AdaptiveTabDraggable<TabDragPayload>(
                      data: TabDragPayload(
                        sourceController: widget.controller,
                        tab: tab,
                        desktopId: widget.controller.desktopId,
                      ),
                      feedback: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(8),
                        color: colors.surfaceContainerHigh,
                        shadowColor: Colors.black.withValues(alpha: 0.3),
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: tabMinWidth,
                            maxWidth: tabMaxWidth,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: colors.outlineVariant.withValues(
                                alpha: 0.5,
                              ),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (tab.icon != null) ...[
                                Icon(tab.icon, size: 16, color: colors.primary),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: Text(
                                  tab.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: colors.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: 0.4,
                        child: rawTile(),
                      ),
                      child: rawTile(),
                    );
                  }

                  return tile;
                }

                Widget overviewButton = showOverview
                    ? SizedBox(
                        width: plusWidth,
                        child: GestureDetector(
                          onSecondaryTapDown: (details) {
                            _showTabBarHistoryMenu(
                              context,
                              details.globalPosition,
                            );
                          },
                          onLongPressStart: (details) {
                            _showTabBarHistoryMenu(
                              context,
                              details.globalPosition,
                            );
                          },
                          child: IconButton(
                            key: const ValueKey('tab_bar_overview_trigger'),
                            icon: const CustomSlotIcon(
                              slot: 'overview',
                              fallback: Icons.grid_view_rounded,
                              size: 18,
                            ),
                            padding: const EdgeInsets.all(8),
                            constraints: const BoxConstraints(),
                            tooltip: 'Tabs Overview'.tl,
                            onPressed:
                                widget.onOverviewPressed ??
                                widget.controller.toggleOverview,
                          ),
                        ),
                      )
                    : const SizedBox.shrink();

                Widget? statusClusterItem;
                if (widget.enableStatusClusterSlot) {
                  final rawLauncherConfig =
                      appdata.settings['launcherHomeConfig'];
                  LauncherHomeConfig? lConfig;
                  if (rawLauncherConfig is Map) {
                    final Map<String, dynamic> converted = {};
                    for (final e in rawLauncherConfig.entries) {
                      converted[e.key.toString()] = e.value;
                    }
                    lConfig = LauncherHomeConfig.fromJson(converted);
                  }
                  final sClusterConfig =
                      lConfig?.statusCluster ?? const StatusClusterConfig();
                  if (sClusterConfig.enabled) {
                    statusClusterItem = Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4.0),
                      child: StatusClusterWidget(
                        config: sClusterConfig,
                        slot: StatusSlotPreference.tabBarRight,
                        isVertical: false,
                      ),
                    );
                  }
                }

                Widget trailingDragArea = Expanded(
                  child: DragToMoveArea(
                    child: Container(
                      color: Colors.transparent,
                      child: const SizedBox.expand(),
                    ),
                  ),
                );

                if (n == 0) {
                  return Row(
                    children: [
                      trailingDragArea,
                      if (statusClusterItem != null)
                        Flexible(fit: FlexFit.loose, child: statusClusterItem),
                      if (showOverview) overviewButton,
                      if (widget.isDesktopTitleBarMode &&
                          widget.reserveWindowButtons)
                        const SizedBox(width: kWindowButtonsWidth),
                    ],
                  );
                }

                if (!isScrollable) {
                  final tabsContainerWidth = n * tabWidth;
                  return Row(
                    children: [
                      SizedBox(
                        width: tabsContainerWidth,
                        child: Row(
                          children: List.generate(n, (i) => buildTabTile(i)),
                        ),
                      ),
                      trailingDragArea,
                      if (statusClusterItem != null)
                        Flexible(fit: FlexFit.loose, child: statusClusterItem),
                      if (showOverview) overviewButton,
                      if (widget.isDesktopTitleBarMode &&
                          widget.reserveWindowButtons)
                        const SizedBox(width: kWindowButtonsWidth),
                    ],
                  );
                } else {
                  return Row(
                    children: [
                      Expanded(
                        child: Listener(
                          onPointerSignal: (pointerSignal) {
                            if (pointerSignal is PointerScrollEvent) {
                              final dy = pointerSignal.scrollDelta.dy;
                              final dx = pointerSignal.scrollDelta.dx;
                              final delta = dy.abs() >= dx.abs() ? dy : dx;
                              if (delta != 0 && _scrollController.hasClients) {
                                GestureBinding.instance.pointerSignalResolver
                                    .register(pointerSignal, (event) {
                                      final targetOffset =
                                          (_scrollController.offset + delta)
                                              .clamp(
                                                0.0,
                                                _scrollController
                                                    .position
                                                    .maxScrollExtent,
                                              );
                                      _scrollController.jumpTo(targetOffset);
                                    });
                              }
                            }
                          },
                          child: ListView.builder(
                            controller: _scrollController,
                            scrollDirection: Axis.horizontal,
                            itemCount: n,
                            itemBuilder: (context, index) =>
                                buildTabTile(index),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: dragMinWidth,
                        child: DragToMoveArea(
                          child: Container(
                            color: Colors.transparent,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                      if (statusClusterItem != null)
                        Flexible(fit: FlexFit.loose, child: statusClusterItem),
                      if (showOverview) overviewButton,
                      if (widget.isDesktopTitleBarMode &&
                          widget.reserveWindowButtons)
                        const SizedBox(width: kWindowButtonsWidth),
                    ],
                  );
                }
              },
            ),
          ),
        );

        if (widget.acceptCrossPaneDrop ?? widget.allowCrossPaneDrag) {
          return DragTarget<TabDragPayload>(
            onWillAcceptWithDetails: (details) {
              final payloadDesktopId =
                  details.data.desktopId ??
                  details.data.sourceController.desktopId;
              if (payloadDesktopId != widget.controller.desktopId) {
                return false;
              }
              return details.data.sourceController != widget.controller;
            },
            onAcceptWithDetails: (details) {
              final payload = details.data;
              final payloadDesktopId =
                  payload.desktopId ?? payload.sourceController.desktopId;
              if (payloadDesktopId == widget.controller.desktopId &&
                  payload.sourceController != widget.controller) {
                payload.sourceController.moveTabTo(
                  widget.controller,
                  payload.tab,
                );
              }
            },
            builder: (context, candidateData, rejectedData) {
              final isHovered = candidateData.isNotEmpty;
              return Container(
                decoration: isHovered
                    ? BoxDecoration(
                        border: Border.all(color: colors.primary, width: 2.0),
                      )
                    : null,
                child: tabBarContent,
              );
            },
          );
        }

        return tabBarContent;
      },
    );
  }
}

class TabPaneWidget extends StatefulWidget {
  const TabPaneWidget({
    super.key,
    required this.controller,
    this.showTabBar = true,
    this.allowCrossPaneDrag = false,
    this.acceptCrossPaneDrop,
    this.onNewTabPressed,
    this.onOverviewPressed,
    this.placeholderWidget,
    this.reserveWindowButtons = true,
    this.paneSide,
  });

  /// Dual-pane side ('left'/'right') for the optional per-pane tab
  /// bar position override; null = single pane, global setting only.
  final String? paneSide;

  final TabPaneController controller;
  final bool showTabBar;
  final bool allowCrossPaneDrag;
  final bool? acceptCrossPaneDrop;
  final VoidCallback? onNewTabPressed;
  final VoidCallback? onOverviewPressed;
  final Widget? placeholderWidget;
  final bool reserveWindowButtons;

  @override
  State<TabPaneWidget> createState() => _TabPaneWidgetState();
}

class _TabPaneWidgetState extends State<TabPaneWidget> {
  bool _registeredAsTitleOwner = false;
  bool _isDesktopTitleBarMode = false;
  TabItem? _lastActiveTab;
  TabBarPosition? _lastTabBarPosition;

  @override
  void initState() {
    super.initState();
    _checkRegistration();
    widget.controller.ensureActiveTabHydrated();
    _lastActiveTab = widget.controller.activeTab;
    widget.controller.addListener(_onTabControllerChanged);
    if (_lastActiveTab != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.controller.activeTab != null) {
          TabSnapshotManager.instance.scheduleCapture(
            widget.controller.activeTab!,
            desktopId: widget.controller.desktopId,
          );
        }
      });
    }
  }

  void _onTabControllerChanged() {
    widget.controller.ensureActiveTabHydrated();
    final currentActiveTab = widget.controller.activeTab;
    if (_lastActiveTab != null && _lastActiveTab != currentActiveTab) {
      TabSnapshotManager.instance.captureTab(
        _lastActiveTab!,
        desktopId: widget.controller.desktopId,
      );
    }
    _lastActiveTab = currentActiveTab;

    if (currentActiveTab != null) {
      TabSnapshotManager.instance.scheduleCapture(
        currentActiveTab,
        desktopId: widget.controller.desktopId,
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        QuickNavController.instance.notifyListeners();
      }
    });
  }

  @override
  void didUpdateWidget(covariant TabPaneWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTabControllerChanged);
      widget.controller.addListener(_onTabControllerChanged);
    }
    // Always re-check: tabBarPosition may have changed in settings
    // (forceRebuild), and a stale desktop title-bar mode must not
    // survive a switch away from the top position.
    _checkRegistration();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTabControllerChanged);
    for (final tab in widget.controller.tabs) {
      TabSnapshotManager.instance.cancelPending(
        tab.id,
        desktopId: widget.controller.desktopId,
      );
    }
    if (_registeredAsTitleOwner) {
      _registeredAsTitleOwner = false;
      WindowFrame.adjustTitleStripOwners(-1);
    }
    super.dispose();
  }

  void _checkRegistration() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isDesktop = App.isLinux || App.isWindows;
      var isFrameVisible = true;
      try {
        final frameController = WindowFrame.of(context);
        isFrameVisible = !frameController.isWindowFrameHidden;
      } catch (_) {
        // WindowFrame inherited widget not found in hierarchy or context
      }

      final renderObject = context.findRenderObject();
      final renderBox = renderObject is RenderBox ? renderObject : null;
      if (renderBox == null || !renderBox.hasSize) {
        return;
      }

      final topY = renderBox.localToGlobal(Offset.zero).dy;
      final isAtTop = topY <= 4.0;

      final shouldRegister =
          widget.showTabBar &&
          isDesktop &&
          isFrameVisible &&
          isAtTop &&
          resolveTabBarPosition(
                appdata.settings['tabBarPosition'],
                appdata.settings[tabBarPositionKeyForPane(widget.paneSide) ??
                    ''],
              ) ==
              TabBarPosition.top;

      if (shouldRegister != _registeredAsTitleOwner) {
        _registeredAsTitleOwner = shouldRegister;
        WindowFrame.adjustTitleStripOwners(shouldRegister ? 1 : -1);
      }

      if (shouldRegister != _isDesktopTitleBarMode) {
        final nextMode = shouldRegister;
        Future.microtask(() {
          if (mounted && _isDesktopTitleBarMode != nextMode) {
            setState(() {
              _isDesktopTitleBarMode = nextMode;
            });
          }
        });
      }
    });
  }

  TabPaneController? _findControllerHoldingTab(
    TabPaneController preferred,
    TabItem tab,
  ) {
    if (preferred.tabs.any((t) => identical(t, tab))) return preferred;
    final scopeDesktopId = preferred.desktopId ?? tab.desktopId;
    if (scopeDesktopId != null) {
      final desktop = DesktopManager.instance.findById(scopeDesktopId);
      if (desktop == null || desktop.isClosed) return null;
      if (desktop.leftController.tabs.any((t) => identical(t, tab))) {
        return desktop.leftController;
      }
      if (desktop.rightController.tabs.any((t) => identical(t, tab))) {
        return desktop.rightController;
      }
      return null;
    }
    final single = TabRouter.singlePaneController;
    if (single != null &&
        single.desktopId == null &&
        single.tabs.any((t) => identical(t, tab))) {
      return single;
    }
    final left = TabletDualPaneController.leftTabController;
    if (left != null &&
        left.desktopId == null &&
        left.tabs.any((t) => identical(t, tab))) {
      return left;
    }
    final right = TabletDualPaneController.rightTabController;
    if (right != null &&
        right.desktopId == null &&
        right.tabs.any((t) => identical(t, tab))) {
      return right;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;

        Widget content;
        if (widget.controller.tabs.isEmpty) {
          content =
              widget.placeholderWidget ??
              Center(
                child: Text(
                  'No tabs open',
                  style: TextStyle(color: colors.outline),
                ),
              );
        } else {
          content = IndexedStack(
            index: widget.controller.activeIndex,
            children: widget.controller.tabs.map((tab) {
              if (!tab.isHydrated) {
                return KeyedSubtree(
                  key: ValueKey(tab.id),
                  child: const SizedBox.shrink(),
                );
              }
              final isActive = widget.controller.activeTab == tab;
              return KeyedSubtree(
                key: ValueKey(tab.id),
                child: TabItemScope(
                  tab: tab,
                  child: TickerMode(
                    enabled: isActive,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification is ScrollEndNotification && isActive) {
                          TabSnapshotManager.instance.scheduleCapture(
                            tab,
                            desktopId: widget.controller.desktopId,
                          );
                        }
                        return false;
                      },
                      child: RepaintBoundary(
                        key: tab.repaintBoundaryKey,
                        child: NotificationListener<ReaderToolbarNotification>(
                          onNotification: (notification) {
                            if (tab.toolbarOpen.value != notification.isOpen) {
                              tab.toolbarOpen.value = notification.isOpen;
                              if (mounted) {
                                setState(() {});
                              }
                            }
                            return true;
                          },
                          child: Navigator(
                            key: tab.navigatorKey,
                            observers: tab.navigatorObservers,
                            onGenerateInitialRoutes:
                                tab.intent?.type == 'reader'
                                ? (navigator, initialRoute) {
                                    final rootRoute = AppPageRoute(
                                      builder: (_) => const SizedBox.shrink(),
                                    );
                                    final readerRoute = AppPageRoute(
                                      builder: (ctx) => tab.buildWidget(ctx),
                                    );
                                    readerRoute.popped.then((_) {
                                      final cid =
                                          tab.intent?.params['cid']
                                              ?.toString() ??
                                          tab.intent?.params['id']
                                              ?.toString() ??
                                          '';
                                      final sourceKey =
                                          tab.intent?.sourceKey ??
                                          tab.intent?.params['sourceKey']
                                              ?.toString() ??
                                          '';
                                      TabletDualPaneController.unregisterPanelReader(
                                        cid,
                                        sourceKey,
                                        tab,
                                        tab.desktopId ??
                                            widget.controller.desktopId,
                                      );
                                      final holder = _findControllerHoldingTab(
                                        widget.controller,
                                        tab,
                                      );
                                      if (holder != null) {
                                        final idx = holder.tabs.indexOf(tab);
                                        if (idx >= 0) {
                                          holder.closeTab(
                                            idx,
                                            recordClosedHistory: false,
                                          );
                                        }
                                      }
                                    });
                                    return [rootRoute, readerRoute];
                                  }
                                : Navigator.defaultGenerateInitialRoutes,
                            onGenerateRoute: (settings) => AppPageRoute(
                              builder: (ctx) => tab.buildWidget(ctx),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        }

        if (widget.acceptCrossPaneDrop ?? widget.allowCrossPaneDrag) {
          final paneContent = content;
          content = DragTarget<TabDragPayload>(
            onWillAcceptWithDetails: (details) {
              final payloadDesktopId =
                  details.data.desktopId ??
                  details.data.sourceController.desktopId;
              if (payloadDesktopId != widget.controller.desktopId) {
                return false;
              }
              return details.data.sourceController != widget.controller;
            },
            onAcceptWithDetails: (details) {
              final payload = details.data;
              final payloadDesktopId =
                  payload.desktopId ?? payload.sourceController.desktopId;
              if (payloadDesktopId == widget.controller.desktopId &&
                  payload.sourceController != widget.controller) {
                payload.sourceController.moveTabTo(
                  widget.controller,
                  payload.tab,
                );
              }
            },
            builder: (context, candidateData, rejectedData) {
              final isHovered = candidateData.isNotEmpty;
              return Container(
                decoration: isHovered
                    ? BoxDecoration(
                        border: Border.all(color: colors.primary, width: 2.0),
                      )
                    : null,
                child: paneContent,
              );
            },
          );
        }

        if (!widget.showTabBar) {
          if (!widget.controller.isOverviewOpen) {
            return content;
          }
          return Stack(
            children: [
              content,
              Positioned.fill(
                child: TabOverviewOverlay(
                  controller: widget.controller,
                  allowCrossPaneDrag: widget.allowCrossPaneDrag,
                  reserveWindowButtons: widget.reserveWindowButtons,
                  isDesktopTitleBarMode: _isDesktopTitleBarMode,
                ),
              ),
            ],
          );
        }

        final mode = (appdata.settings['readerTabBarMode'] ?? 'autoHide')
            .toString();
        final currentTab = widget.controller.activeTab;
        final isReaderTab = currentTab?.autoHideTabBar == true;
        final isToolbarOpen = currentTab?.toolbarOpen.value == true;
        final isAutoHideMode = isReaderTab && mode != 'alwaysShow';

        final tabBarPosition = resolveTabBarPosition(
          appdata.settings['tabBarPosition'],
          appdata.settings[tabBarPositionKeyForPane(widget.paneSide) ?? ''],
        );
        if (_lastTabBarPosition != tabBarPosition) {
          _lastTabBarPosition = tabBarPosition;
          _checkRegistration();
        }
        if (isAutoHideMode) {
          final topInset = MediaQuery.of(context).padding.top;
          final extraTopPadding =
              isToolbarOpen && tabBarPosition == TabBarPosition.top
              ? kTabBarHeight
              : 0.0;
          final readerContent = MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: MediaQuery.of(
                context,
              ).padding.copyWith(top: topInset + extraTopPadding),
            ),
            child: content,
          );

          final tabBarWidget = TabBarWidget(
            controller: widget.controller,
            allowCrossPaneDrag: widget.allowCrossPaneDrag,
            acceptCrossPaneDrop: widget.acceptCrossPaneDrop,
            onNewTabPressed: widget.onNewTabPressed,
            onOverviewPressed: widget.onOverviewPressed,
            reserveWindowButtons: widget.reserveWindowButtons,
            isDesktopTitleBarMode:
                _isDesktopTitleBarMode && !tabBarPosition.isVertical,
            enableStatusClusterSlot: widget.reserveWindowButtons,
            position: tabBarPosition,
          );

          final readerStack = Stack(
            children: [
              Positioned.fill(child: readerContent),
              Positioned(
                top: tabBarPosition == TabBarPosition.bottom ? null : 0,
                bottom:
                    tabBarPosition == TabBarPosition.bottom ||
                        tabBarPosition.isVertical
                    ? 0
                    : null,
                left: tabBarPosition == TabBarPosition.right ? null : 0,
                right: tabBarPosition == TabBarPosition.left ? null : 0,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 180),
                  offset: isToolbarOpen
                      ? Offset.zero
                      : switch (tabBarPosition) {
                          TabBarPosition.top => const Offset(0, -1),
                          TabBarPosition.bottom => const Offset(0, 1),
                          TabBarPosition.left => const Offset(-1, 0),
                          TabBarPosition.right => const Offset(1, 0),
                        },
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: isToolbarOpen ? 1.0 : 0.0,
                    child: tabBarWidget,
                  ),
                ),
              ),
            ],
          );

          if (!widget.controller.isOverviewOpen) {
            return readerStack;
          }

          return Stack(
            children: [
              readerStack,
              Positioned.fill(
                child: ClipRect(
                  child: TabOverviewOverlay(
                    controller: widget.controller,
                    allowCrossPaneDrag: widget.allowCrossPaneDrag,
                    reserveWindowButtons: widget.reserveWindowButtons,
                    isDesktopTitleBarMode: _isDesktopTitleBarMode,
                  ),
                ),
              ),
            ],
          );
        }

        final bodyContent = widget.controller.tabs.isNotEmpty
            ? MediaQuery.removePadding(
                context: context,
                removeTop: tabBarPosition == TabBarPosition.top,
                removeBottom: tabBarPosition == TabBarPosition.bottom,
                removeLeft: tabBarPosition == TabBarPosition.left,
                removeRight: tabBarPosition == TabBarPosition.right,
                child: content,
              )
            : content;

        final bar = TabBarWidget(
          controller: widget.controller,
          allowCrossPaneDrag: widget.allowCrossPaneDrag,
          acceptCrossPaneDrop: widget.acceptCrossPaneDrop,
          onNewTabPressed: widget.onNewTabPressed,
          onOverviewPressed: widget.onOverviewPressed,
          reserveWindowButtons: widget.reserveWindowButtons,
          isDesktopTitleBarMode:
              _isDesktopTitleBarMode && tabBarPosition == TabBarPosition.top,
          enableStatusClusterSlot: widget.reserveWindowButtons,
          position: tabBarPosition,
        );
        final standardPane = switch (tabBarPosition) {
          TabBarPosition.top => Column(
            children: [
              bar,
              Expanded(child: bodyContent),
            ],
          ),
          TabBarPosition.bottom => Column(
            children: [
              Expanded(child: bodyContent),
              bar,
            ],
          ),
          TabBarPosition.left => Row(
            children: [
              bar,
              Expanded(child: bodyContent),
            ],
          ),
          TabBarPosition.right => Row(
            children: [
              Expanded(child: bodyContent),
              bar,
            ],
          ),
        };

        if (!widget.controller.isOverviewOpen) {
          return standardPane;
        }

        return Stack(
          children: [
            standardPane,
            Positioned.fill(
              child: ClipRect(
                child: TabOverviewOverlay(
                  controller: widget.controller,
                  allowCrossPaneDrag: widget.allowCrossPaneDrag,
                  reserveWindowButtons: widget.reserveWindowButtons,
                  isDesktopTitleBarMode: _isDesktopTitleBarMode,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
