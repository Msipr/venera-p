part of 'components.dart';

class PaneItemEntry {
  String label;

  IconData icon;

  IconData activeIcon;

  /// Custom-icon slot key (see customIconSlots); a user assignment
  /// overrides both the default and holiday icons.
  String? iconSlot;

  /// Follow-update badge count shown on the nav icon
  /// (FollowFinalPolish); 0 hides the badge.
  int badgeCount;

  /// Soft/secondary badge count (e.g. stale/idle reminder) shown only
  /// when [badgeCount] is 0.
  int softBadgeCount;

  PaneItemEntry({
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.iconSlot,
    this.badgeCount = 0,
    this.softBadgeCount = 0,
  });
}

/// Wraps a nav [icon] in a Material [Badge] when [badgeCount] or
/// [softBadgeCount] is positive; every NaviPane form (side titled/compact and
/// bottom labeled/icon-only) shares this so the follow badge
/// follows the icon instead of a page-corner overlay.
Widget badgedNavIcon(
  Widget icon,
  int badgeCount, {
  int softBadgeCount = 0,
  ColorScheme? colorScheme,
}) {
  if (badgeCount > 0) {
    return Badge(
      key: const ValueKey('main_nav_follow_badge'),
      label: Text('$badgeCount'),
      child: icon,
    );
  }
  if (softBadgeCount > 0) {
    final bg = colorScheme?.secondaryContainer ?? const Color(0xFFE0E4EC);
    final fg = colorScheme?.onSecondaryContainer ?? const Color(0xFF3E4759);
    return Badge(
      key: const ValueKey('main_nav_follow_soft_badge'),
      backgroundColor: bg,
      textColor: fg,
      label: Text('$softBadgeCount'),
      child: icon,
    );
  }
  return icon;
}

class PaneActionEntry {
  String label;

  IconData icon;

  VoidCallback onTap;

  /// Stationary long-press / right-click action (e.g. settings button
  /// opens the gesture-button settings sheet).
  void Function(BuildContext context)? onLongPress;

  String? iconSlot;

  PaneActionEntry({
    required this.label,
    required this.icon,
    required this.onTap,
    this.onLongPress,
    this.iconSlot,
  });
}

class NaviPane extends StatefulWidget {
  const NaviPane({
    required this.paneItems,
    required this.paneActions,
    required this.pageBuilder,
    this.initialPage = 0,
    this.initialSelectedPage,
    this.hasInitialSelectedPage = false,
    this.onPageChanged,
    this.onPageReselected,
    required this.observer,
    required this.navigatorKey,
    this.navPosition = 'original',
    this.navBehavior = 'auto',
    super.key,
  });

  final List<PaneItemEntry> paneItems;

  final List<PaneActionEntry> paneActions;

  final Widget Function(int page) pageBuilder;

  final void Function(int index)? onPageChanged;

  final void Function(int index)? onPageReselected;

  final int initialPage;

  final int? initialSelectedPage;

  final bool hasInitialSelectedPage;

  final NaviObserver observer;

  final GlobalKey<NavigatorState> navigatorKey;

  final String navPosition;

  final String navBehavior;

  @override
  State<NaviPane> createState() => NaviPaneState();

  static NaviPaneState? maybeOf(BuildContext context) {
    return context.findAncestorStateOfType<NaviPaneState>();
  }

  static NaviPaneState of(BuildContext context) {
    return maybeOf(context)!;
  }
}

typedef NaviItemTapListener = void Function(int);

class NaviPaneState extends State<NaviPane>
    with SingleTickerProviderStateMixin {
  bool _canPop = true;

  late int _currentPage = widget.initialPage;

  late int? _selectedPage = widget.hasInitialSelectedPage
      ? _normalizeSelectedPage(widget.initialSelectedPage)
      : widget.initialPage;

  int get currentPage => _currentPage;

  int? get selectedPage => _selectedPage;

  int? _normalizeSelectedPage(int? value) {
    if (value == null) return null;
    if (value < 0 || value >= widget.paneItems.length) return null;
    return value;
  }

  set currentPage(int value) {
    if (value == _currentPage && _selectedPage == value) return;
    final pageChanged = _currentPage != value;
    _currentPage = value;
    _selectedPage = value;
    if (pageChanged) {
      widget.onPageChanged?.call(value);
    }
  }

  void Function()? mainViewUpdateHandler;

  late AnimationController controller;

  final _naviItemTapListeners = <NaviItemTapListener>[];

  void addNaviItemTapListener(NaviItemTapListener listener) {
    _naviItemTapListeners.add(listener);
  }

  void removeNaviItemTapListener(NaviItemTapListener listener) {
    _naviItemTapListeners.remove(listener);
  }

  static const _kBottomBarHeight = 58.0;

  static const _kFoldedSideBarWidth = 72.0;

  static const _kSideBarWidth = 224.0;

  static const _kTopBarHeight = 48.0;

  double get bottomBarHeight =>
      _kBottomBarHeight + MediaQuery.of(context).padding.bottom;

  void onNavigatorStateChange() {
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onRebuild(context);
      });
    }
  }

  /// Synchronizes the navigation bar's highlighted item without triggering
  /// [NaviPane.onPageChanged]. Passing `null` clears the highlight when an
  /// independent non-navigation tab is active.
  void setNavigationSelection(int? index) {
    final normalized = _normalizeSelectedPage(index);
    final nextCurrentPage = normalized ?? _currentPage;
    if (_selectedPage == normalized && _currentPage == nextCurrentPage) {
      return;
    }
    if (!mounted) {
      _selectedPage = normalized;
      _currentPage = nextCurrentPage;
      return;
    }
    final pageChanged = _currentPage != nextCurrentPage;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _selectedPage = normalized;
      _currentPage = nextCurrentPage;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {});
        if (pageChanged || isBottomNavMode) {
          mainViewUpdateHandler?.call();
        }
      });
      return;
    }
    setState(() {
      _selectedPage = normalized;
      _currentPage = nextCurrentPage;
    });
    if (pageChanged || isBottomNavMode) {
      mainViewUpdateHandler?.call();
    }
  }

  void updatePage(int index) {
    for (var listener in List<NaviItemTapListener>.from(
      _naviItemTapListeners,
    )) {
      listener(index);
    }
    final nav = widget.navigatorKey.currentState;
    if (nav != null && widget.observer.routes.length > 1 && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
    if (appdata.settings['tabsEnabled'] == true) {
      if (index < 0 || index >= widget.paneItems.length) {
        return;
      }
      if (_selectedPage == index) {
        widget.onPageReselected?.call(index);
        return;
      }
      final pageChanged = _currentPage != index;
      setState(() {
        _selectedPage = index;
        _currentPage = index;
      });
      widget.onPageChanged?.call(index);
      if (pageChanged || isBottomNavMode) {
        mainViewUpdateHandler?.call();
      }
      return;
    }
    if (currentPage == index) {
      return;
    }
    setState(() {
      _selectedPage = index;
      _currentPage = index;
    });
    widget.onPageChanged?.call(index);
    mainViewUpdateHandler?.call();
  }

  late final HeroController _heroController =
      MaterialApp.createMaterialHeroController();
  late List<NavigatorObserver> _observers = <NavigatorObserver>[
    widget.observer,
  ];
  late final Listenable _buildListenable = Listenable.merge([
    NavConfigNotifier.instance,
    controller,
  ]);
  bool _didSyncInitialControllerTarget = false;

  @override
  void initState() {
    controller = AnimationController(
      duration: const Duration(milliseconds: 250),
      lowerBound: 0,
      upperBound: 3,
      vsync: this,
    );
    widget.observer.addListener(onNavigatorStateChange);
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didSyncInitialControllerTarget) {
      _didSyncInitialControllerTarget = true;
      final initialTarget = targetFormContext(context);
      controller.value = initialTarget;
      animationTarget = initialTarget;
    }
  }

  @override
  void didUpdateWidget(covariant NaviPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.observer != widget.observer) {
      oldWidget.observer.removeListener(onNavigatorStateChange);
      widget.observer.addListener(onNavigatorStateChange);
      _observers = <NavigatorObserver>[widget.observer];
    }
  }

  @override
  void dispose() {
    controller.dispose();
    _heroController.dispose();
    widget.observer.removeListener(onNavigatorStateChange);
    super.dispose();
  }

  bool get isBottomNavMode =>
      _effectiveNavPosition == 'original' &&
      MediaQuery.sizeOf(context).width < changePoint;

  double targetFormContext(BuildContext context) {
    if (_effectiveNavPosition == 'left' || _effectiveNavPosition == 'right') {
      var width = MediaQuery.of(context).size.width;
      if (width > changePoint2) {
        return 3;
      }
      return 2;
    }
    var width = MediaQuery.of(context).size.width;
    double target = 0;
    if (width > changePoint) {
      target = 2;
    }
    if (width > changePoint2) {
      target = 3;
    }
    return target;
  }

  double? animationTarget;

  void onRebuild(BuildContext context) {
    double target = targetFormContext(context);
    if (controller.value != target || animationTarget != target) {
      if (controller.isAnimating) {
        if (animationTarget == target) {
          return;
        } else {
          controller.stop();
        }
      }
      controller.animateTo(target);
      animationTarget = target;
    }
  }

  String get _effectiveNavPosition {
    final configured = appdata.settings['navPosition'];
    if (configured is String &&
        {'original', 'left', 'right'}.contains(configured)) {
      return configured;
    }
    return {'original', 'left', 'right'}.contains(widget.navPosition)
        ? widget.navPosition
        : 'original';
  }

  String get _effectiveNavBehavior {
    final configured = appdata.settings['navBehavior'];
    if (configured is String &&
        {
          'original',
          'compact',
          'labeled',
          'auto',
          'overlay',
        }.contains(configured)) {
      return configured;
    }
    return {
          'original',
          'compact',
          'labeled',
          'auto',
          'overlay',
        }.contains(widget.navBehavior)
        ? widget.navBehavior
        : 'auto';
  }

  Widget _buildSideLayout({required bool isLeft}) {
    final navBar = buildLeft(isLeft: isLeft);
    final content = KeyedSubtree(
      key: const ValueKey('navi-main-view'),
      child: buildMainView(),
    );
    final rowChildren = <Widget>[
      if (isLeft) navBar,
      Expanded(child: content),
      if (!isLeft) navBar,
    ];
    return Row(children: rowChildren);
  }

  Widget _buildOverlayShell() {
    if (_effectiveNavPosition == 'original' &&
        MediaQuery.sizeOf(context).width < changePoint) {
      return const SizedBox.shrink();
    }

    final isLeft = _effectiveNavPosition != 'right';
    final edgeWidth = appdata.settings.edgeSwipeWidth;
    final drawerWidth = (MediaQuery.sizeOf(context).width * 0.72).clamp(
      220.0,
      320.0,
    );
    final overlayOpen = _overlayOpen;
    final canUseEdgeSwipe = appdata.settings['edgeSwipeEnabled'] == true;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_overlayOpen) {
            setState(() => _overlayOpen = false);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: !overlayOpen,
          onPopInvokedWithResult: (didPop, result) {
            if (overlayOpen) {
              setState(() => _overlayOpen = false);
              return;
            }
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: canUseEdgeSwipe
                      ? (details) {
                          final nearEdge = isLeft
                              ? details.globalPosition.dx <= edgeWidth
                              : details.globalPosition.dx >=
                                    MediaQuery.sizeOf(context).width -
                                        edgeWidth;
                          if (nearEdge && !_overlayOpen) {
                            setState(() => _overlayOpen = true);
                          }
                        }
                      : null,
                  child: buildMainView(),
                ),
              ),
              if (_overlayOpen)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _overlayOpen = false),
                    child: Container(color: const Color(0x47000000)),
                  ),
                ),
              if (_overlayOpen)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: isLeft ? 0 : null,
                  right: isLeft ? null : 0,
                  width: drawerWidth,
                  child: Material(
                    elevation: 8,
                    child: buildLeft(forceShowTitle: true, isLeft: isLeft),
                  ),
                ),
              Positioned(
                left: isLeft ? 12 : null,
                right: isLeft ? null : 12,
                top: MediaQuery.of(context).padding.top + 12,
                child: Material(
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: IconButton(
                    onPressed: () {
                      setState(() => _overlayOpen = !_overlayOpen);
                    },
                    icon: const Icon(Icons.menu),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _overlayOpen = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _buildListenable,
      builder: (context, _) {
        onRebuild(context);
        final mq = MediaQuery.of(context);
        final sideInsets =
            (App.isMobile && mq.orientation == Orientation.landscape)
            ? EdgeInsets.only(
                left: math.max(
                  mq.viewPadding.left,
                  mq.systemGestureInsets.left,
                ),
                right: math.max(
                  mq.viewPadding.right,
                  mq.systemGestureInsets.right,
                ),
              )
            : EdgeInsets.zero;

        final isOriginalMobile =
            _effectiveNavPosition == 'original' &&
            MediaQuery.sizeOf(context).width < changePoint;

        if (isOriginalMobile) {
          return _NaviPopScope(
            action: () {
              if (App.mainNavigatorKey!.currentState!.canPop()) {
                App.mainNavigatorKey!.currentState!.maybePop();
              } else {
                SystemNavigator.pop();
              }
            },
            popGesture: App.isIOS && context.width >= changePoint,
            child: buildMainView(),
          );
        }

        if (_effectiveNavBehavior == 'overlay') {
          return _buildOverlayShell();
        }

        if (_effectiveNavPosition == 'left' ||
            _effectiveNavPosition == 'right') {
          final row = _buildSideLayout(isLeft: _effectiveNavPosition == 'left');
          final wrapped = sideInsets == EdgeInsets.zero
              ? row
              : Padding(padding: sideInsets, child: row);
          return _NaviPopScope(
            action: () {
              if (App.mainNavigatorKey!.currentState!.canPop()) {
                App.mainNavigatorKey!.currentState!.maybePop();
              } else {
                SystemNavigator.pop();
              }
            },
            popGesture: App.isIOS && context.width >= changePoint,
            child: wrapped,
          );
        }

        return _NaviPopScope(
          action: () {
            if (App.mainNavigatorKey!.currentState!.canPop()) {
              App.mainNavigatorKey!.currentState!.maybePop();
            } else {
              SystemNavigator.pop();
            }
          },
          popGesture: App.isIOS && context.width >= changePoint,
          child: Row(
            children: [
              buildLeft(),
              Expanded(
                child: KeyedSubtree(
                  key: const ValueKey('navi-main-view'),
                  child: buildMainView(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget buildMainView() {
    return HeroControllerScope(
      controller: _heroController,
      child: PopScope(
        canPop: _canPop,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) {
            return;
          }
          widget.navigatorKey.currentState?.maybePop(result);
        },
        child: NotificationListener<NavigationNotification>(
          onNotification: (NavigationNotification notification) {
            final bool nextCanPop = !notification.canHandlePop;
            if (nextCanPop != _canPop) {
              setState(() {
                _canPop = nextCanPop;
              });
            }
            return false;
          },
          child: Navigator(
            observers: _observers,
            key: widget.navigatorKey,
            onGenerateRoute: (settings) => AppPageRoute(
              preventRebuild: false,
              builder: (context) {
                return _NaviMainView(state: this);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget buildMainViewContent() {
    final page = widget.pageBuilder(currentPage);
    return HeroMode(enabled: true, child: page);
  }

  Widget buildTop() {
    return NavTopStatusBar(paneActions: widget.paneActions);
  }

  Widget buildBottom() {
    final navBehavior = _effectiveNavBehavior;
    final showLabel = navBehavior == 'labeled';
    return NavDockReporter(
      side: NavDockSide.bottom,
      child: Material(
        textStyle: Theme.of(context).textTheme.labelSmall,
        elevation: 0,
        child: Container(
          height: _kBottomBarHeight,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: 1,
              ),
            ),
          ),
          child: Row(
            children: [
              // Docked gesture buttons stay visible in bottom nav
              // (previously docking there made them disappear).
              if (appdata.settings['quickNavEnabled'] == true)
                const _BottomDockedGestureButtons(),
              ...List<Widget>.generate(widget.paneItems.length, (index) {
                return Expanded(
                  child: _SingleBottomNaviWidget(
                    enabled: _selectedPage == index,
                    entry: widget.paneItems[index],
                    showLabel: showLabel,
                    onTap: () {
                      updatePage(index);
                    },
                    key: ValueKey('navi-bottom-$index'),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildLeft({bool forceShowTitle = false, bool isLeft = true}) {
    final value = controller.value;
    const paddingHorizontal = 12.0;
    final navBehavior = _effectiveNavBehavior;
    final isCompact = navBehavior == 'compact';
    final isLabeled = navBehavior == 'labeled';
    final forceCompact =
        navBehavior == 'auto' &&
        (TabletDualPaneController.enabled ||
            MediaQuery.sizeOf(context).width < 1100);
    final showTitle =
        forceShowTitle ||
        isLabeled ||
        (!isCompact && !forceCompact && value == 3);
    final width = forceShowTitle
        ? 220.0
        : isCompact
        ? 60.0
        : isLabeled
        ? 92.0
        : forceCompact
        ? 60.0
        : _kFoldedSideBarWidth +
              (_kSideBarWidth - _kFoldedSideBarWidth) *
                  ((value - 2).clamp(0, 1));
    return NavDockReporter(
      side: isLeft ? NavDockSide.left : NavDockSide.right,
      child: Material(
        child: Container(
          width: width,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: paddingHorizontal),
          decoration: BoxDecoration(
            border: Border(
              right: isLeft
                  ? BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      width: 1.0,
                    )
                  : BorderSide.none,
              left: !isLeft
                  ? BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                      width: 1.0,
                    )
                  : BorderSide.none,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, leftConstraints) {
              final showStatusTime =
                  appdata.settings['navStatusShowTime'] ?? true;
              final showStatusBtn =
                  appdata.settings['navStatusButtonEnabled'] ?? true;
              final headerEstimate = (showStatusTime && showStatusBtn)
                  ? 110.0
                  : (showStatusTime || showStatusBtn)
                  ? 56.0
                  : 12.0;
              final minContentHeight =
                  16.0 +
                  MediaQuery.of(context).padding.top +
                  headerEstimate +
                  widget.paneItems.length * 46.0 +
                  widget.paneActions.length * 46.0 +
                  (appdata.settings['quickNavEnabled'] == true ? 176.0 : 44.0) +
                  16.0;
              final colHeight = math.max(
                leftConstraints.maxHeight,
                minContentHeight,
              );
              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: SizedBox(
                  height: colHeight,
                  child: ListenableBuilder(
                    listenable: GestureButtonsController.instance,
                    builder: (context, _) => Column(
                      children: [
                        const SizedBox(height: 16),
                        (App.isLinux || App.isWindows)
                            ? DragToMoveArea(
                                child: SizedBox(
                                  height: MediaQuery.of(context).padding.top,
                                  width: double.infinity,
                                ),
                              )
                            : SizedBox(
                                height: MediaQuery.of(context).padding.top,
                              ),
                        NavBarStatusHeader(isVertical: !showTitle),
                        ..._buildNavSlotChildren(
                          showTitle: showTitle,
                          isLeft: isLeft,
                          navWidth: width,
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Every nav icon is an individual slot; the ^/v gesture pair is one
  /// combined slot that can be inserted between any two slots (nav items,
  /// desktop switcher area, read/switch, pane actions). While dragging the
  /// pair, a live placeholder at the hovered insertion index shifts the
  /// neighbouring slots.
  List<Widget> _buildNavSlotChildren({
    required bool showTitle,
    required bool isLeft,
    required double navWidth,
  }) {
    GestureButtonsController.instance.ensureLoaded();
    final quickNavEnabled = appdata.settings['quickNavEnabled'] == true;
    final slots = <({Widget child, bool expanded})>[
      for (var i = 0; i < widget.paneItems.length; i++)
        (
          child: _SideNaviWidget(
            enabled: _selectedPage == i,
            entry: widget.paneItems[i],
            showTitle: showTitle,
            onTap: () => updatePage(i),
            key: ValueKey('navi-side-$i'),
          ),
          expanded: false,
        ),
      (
        // Desktop switcher strip: restore the pre-slot-refactor bounded
        // layout. SidebarDesktopSwitcher needs a finite maxHeight to compute
        // visible desktop tiles; an Align+SingleChildScrollView wrapper gave
        // it unbounded height and every desktop icon vanished.
        child: LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(0.0, constraints.maxHeight - 12),
              ),
              child: SizedBox(
                width: double.infinity,
                child: SidebarDesktopSwitcher(
                  showTitle: showTitle,
                  isLeftSidebar: isLeft,
                  onDesktopSelected: () {
                    if (_overlayOpen) {
                      setState(() => _overlayOpen = false);
                    }
                  },
                ),
              ),
            ),
          ),
        ),
        expanded: true,
      ),
      if (quickNavEnabled)
        (child: QuickNavButtonGroup(showTitle: showTitle), expanded: false),
      for (var i = 0; i < widget.paneActions.length; i++)
        (
          child: _PaneActionWidget(
            entry: widget.paneActions[i],
            showTitle: showTitle,
            key: ValueKey(i + widget.paneItems.length),
          ),
          expanded: false,
        ),
    ];
    final c = GestureButtonsController.instance;
    final quickNavSlot = widget.paneItems.length + 1;
    final pairIndex = c.state.navIndex < 0
        ? quickNavSlot.clamp(0, slots.length)
        : c.state.navIndex.clamp(0, slots.length);
    final children = <Widget>[];
    for (var i = 0; i <= slots.length; i++) {
      if (quickNavEnabled &&
          c.state.pairCombined &&
          !c.state.isFloating &&
          i == pairIndex) {
        children.add(
          DockedGesturePair(
            showTitle: showTitle,
            isLeft: isLeft,
            navWidth: navWidth,
          ),
        );
      }
      if (c.pairDragging &&
          c.navSlotWillAcceptPairDrag &&
          c.hoverNavIndex != null &&
          i == c.hoverNavIndex!.clamp(0, slots.length)) {
        children.add(const _GesturePairPlaceholder());
      }
      if (i < slots.length) {
        children.add(
          _GesturePairDropSlot(
            index: i,
            expanded: slots[i].expanded,
            child: slots[i].child,
          ),
        );
      }
    }
    return children;
  }
}

class _SideNaviWidget extends StatelessWidget {
  const _SideNaviWidget({
    required this.enabled,
    required this.entry,
    required this.onTap,
    required this.showTitle,
    super.key,
  });

  final bool enabled;

  final PaneItemEntry entry;

  final VoidCallback onTap;

  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final icon = badgedNavIcon(
      CustomSlotIcon(
        slot: entry.iconSlot,
        fallback: enabled ? entry.activeIcon : entry.icon,
        active: enabled,
      ),
      entry.badgeCount,
      softBadgeCount: entry.softBadgeCount,
      colorScheme: colorScheme,
    );

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(horizontal: showTitle ? 12 : 6),
        height: 38,
        decoration: BoxDecoration(
          color: enabled ? colorScheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: showTitle
            ? Row(
                children: [
                  icon,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colorScheme.onSurface),
                    ),
                  ),
                ],
              )
            : Align(alignment: Alignment.center, child: icon),
      ),
    ).paddingVertical(4);
  }
}

class _PaneActionWidget extends StatelessWidget {
  const _PaneActionWidget({
    required this.entry,
    required this.showTitle,
    super.key,
  });

  final PaneActionEntry entry;

  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final icon = CustomSlotIcon(slot: entry.iconSlot, fallback: entry.icon);
    final child = InkWell(
      onTap: entry.onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(horizontal: showTitle ? 12 : 6),
        height: 38,
        child: showTitle
            ? Row(
                children: [
                  icon,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              )
            : Align(alignment: Alignment.center, child: icon),
      ),
    ).paddingVertical(4);
    if (entry.onLongPress == null) return child;
    return StationaryMenu(
      onMenu: (_) => entry.onLongPress!(context),
      child: child,
    );
  }
}

class _SingleBottomNaviWidget extends StatefulWidget {
  const _SingleBottomNaviWidget({
    required this.enabled,
    required this.entry,
    required this.onTap,
    required this.showLabel,
    super.key,
  });

  final bool enabled;

  final PaneItemEntry entry;

  final VoidCallback onTap;

  final bool showLabel;

  @override
  State<_SingleBottomNaviWidget> createState() =>
      _SingleBottomNaviWidgetState();
}

class _SingleBottomNaviWidgetState extends State<_SingleBottomNaviWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController controller;

  bool isHovering = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _SingleBottomNaviWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      if (widget.enabled) {
        controller.forward(from: 0);
      } else {
        controller.reverse(from: 1);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    controller = AnimationController(
      value: widget.enabled ? 1 : 0,
      vsync: this,
      duration: _fastAnimationDuration,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: CurvedAnimation(parent: controller, curve: Curves.ease),
      builder: (context, child) {
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (details) => setState(() => isHovering = true),
          onExit: (details) => setState(() => isHovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onTap,
            child: buildContent(),
          ),
        );
      },
    );
  }

  Widget buildContent() {
    final value = controller.value;
    final colorScheme = Theme.of(context).colorScheme;
    final icon = badgedNavIcon(
      CustomSlotIcon(
        slot: widget.entry.iconSlot,
        fallback: widget.enabled ? widget.entry.activeIcon : widget.entry.icon,
        active: widget.enabled,
      ),
      widget.entry.badgeCount,
      softBadgeCount: widget.entry.softBadgeCount,
      colorScheme: colorScheme,
    );
    final content = widget.showLabel
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 4),
              Text(
                widget.entry.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          )
        : icon;
    return Center(
      child: Container(
        constraints: BoxConstraints(
          minWidth: widget.showLabel ? 72 : 64,
          maxWidth: widget.showLabel ? 120 : 64,
        ),
        height: 28,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(Radius.circular(32)),
          color: isHovering ? colorScheme.surfaceContainer : Colors.transparent,
        ),
        child: Center(
          child: widget.showLabel
              ? content
              : Container(
                  width: 32 + value * 32,
                  height: 28,
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(32)),
                    color: value != 0
                        ? colorScheme.secondaryContainer
                        : Colors.transparent,
                  ),
                  child: Center(child: icon),
                ),
        ),
      ),
    );
  }
}

class NaviObserver extends NavigatorObserver implements Listenable {
  var routes = Queue<Route>();

  int get pageCount {
    int count = 0;
    for (var route in routes) {
      if (route is AppPageRoute) {
        count++;
      }
    }
    return count;
  }

  bool _pendingQuickNavNotify = false;
  NavigatorState? _lastObservedNavigator;

  void _notifyListenersPostFrame() {
    if (appdata.settings['quickNavEnabled'] != true) return;
    if (_pendingQuickNavNotify) return;
    _pendingQuickNavNotify = true;
    _lastObservedNavigator = navigator;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingQuickNavNotify = false;
      if (appdata.settings['quickNavEnabled'] != true) return;
      if (_lastObservedNavigator != null &&
          (!_lastObservedNavigator!.mounted ||
              !_lastObservedNavigator!.context.mounted)) {
        return;
      }
      if (navigator != null &&
          (!navigator!.mounted || !navigator!.context.mounted)) {
        return;
      }
      if (!QuickNavController.instance.hasListeners) return;
      QuickNavController.instance.notifyListeners();
    });
  }

  @override
  void didPop(Route route, Route? previousRoute) {
    routes.removeLast();
    notifyListeners();
    _notifyListenersPostFrame();
  }

  @override
  void didPush(Route route, Route? previousRoute) {
    routes.addLast(route);
    notifyListeners();
    _notifyListenersPostFrame();
  }

  @override
  void didRemove(Route route, Route? previousRoute) {
    routes.remove(route);
    notifyListeners();
    _notifyListenersPostFrame();
  }

  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    routes.remove(oldRoute);
    if (newRoute != null) {
      routes.add(newRoute);
    }
    notifyListeners();
    _notifyListenersPostFrame();
  }

  List<VoidCallback> listeners = [];

  @override
  void addListener(VoidCallback listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners.remove(listener);
  }

  void notifyListeners() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (var listener in List<VoidCallback>.from(listeners)) {
          listener();
        }
      });
    } else {
      for (var listener in List<VoidCallback>.from(listeners)) {
        listener();
      }
    }
  }
}

class _NaviPopScope extends StatelessWidget {
  const _NaviPopScope({
    required this.child,
    this.popGesture = false,
    required this.action,
  });

  final Widget child;
  final bool popGesture;
  final VoidCallback action;

  static bool panStartAtEdge = false;

  @override
  Widget build(BuildContext context) {
    Widget res = child;
    if (popGesture) {
      res = GestureDetector(
        onPanStart: (details) {
          if (details.globalPosition.dx < 64) {
            panStartAtEdge = true;
          }
        },
        onPanEnd: (details) {
          if (details.velocity.pixelsPerSecond.dx < 0 ||
              details.velocity.pixelsPerSecond.dx > 0) {
            if (panStartAtEdge) {
              action();
            }
          }
          panStartAtEdge = false;
        },
        child: res,
      );
    }
    return res;
  }
}

class _NaviMainView extends StatefulWidget {
  const _NaviMainView({required this.state});

  final NaviPaneState state;

  @override
  State<_NaviMainView> createState() => _NaviMainViewState();
}

class _NaviMainViewState extends State<_NaviMainView> {
  NaviPaneState get state => widget.state;

  void _handleMainViewUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    state.mainViewUpdateHandler = _handleMainViewUpdate;
    super.initState();
  }

  @override
  void didUpdateWidget(covariant _NaviMainView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      if (identical(
        oldWidget.state.mainViewUpdateHandler,
        _handleMainViewUpdate,
      )) {
        oldWidget.state.mainViewUpdateHandler = null;
      }
      state.mainViewUpdateHandler = _handleMainViewUpdate;
    }
  }

  @override
  void dispose() {
    if (identical(state.mainViewUpdateHandler, _handleMainViewUpdate)) {
      state.mainViewUpdateHandler = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: NavConfigNotifier.instance,
      builder: (context, _) {
        final isBottomNav = state.isBottomNavMode;
        return Column(
          children: [
            if (isBottomNav) state.buildTop().paddingTop(context.padding.top),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: isBottomNav,
                child: (appdata.settings['tabsEnabled'] == true)
                    ? state.buildMainViewContent()
                    : AnimatedSwitcher(
                        duration: _fastAnimationDuration,
                        child: state.buildMainViewContent(),
                      ),
              ),
            ),
            if (isBottomNav)
              state.buildBottom().paddingBottom(context.padding.bottom),
          ],
        );
      },
    );
  }
}

class QuickNavButtonGroup extends StatelessWidget {
  const QuickNavButtonGroup({required this.showTitle, super.key});

  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        QuickNavController.instance,
        GestureButtonsController.instance,
      ]),
      builder: (context, _) {
        GestureButtonsController.instance.ensureLoaded();
        final res = QuickNavController.instance.resolve();
        final isReader = res.actionType == QuickNavActionType.reader;
        final isDualPane = QuickNavController.instance.isDualPaneActive;
        final activePane = QuickNavController.instance.activePane;

        final readIcon = isReader ? Icons.close : Icons.auto_stories;
        final readLabel = isReader
            ? "Exit reading".tl
            : (res.readLabel ?? "Read".tl);
        final readOnTap = isReader
            ? (res.canExit
                  ? () => QuickNavController.instance.handleExit()
                  : null)
            : (res.canReadComic
                  ? () => QuickNavController.instance.handleReadComic()
                  : null);

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (GestureButtonsController.instance.state.readFloating == null)
              StationaryMenu(
                onMenu: (pos) => showGestureReadMenu(context, pos),
                child: LongPressDraggable<String>(
                  delay: const Duration(milliseconds: 300),
                  data: gestureReadDragData,
                  feedback: Material(
                    type: MaterialType.transparency,
                    child: Icon(readIcon, size: 40),
                  ),
                  childWhenDragging: const SizedBox(height: 38),
                  onDragEnd: (details) {
                    final c = GestureButtonsController.instance;
                    if (c.suppressNextDrop) {
                      c.suppressNextDrop = false;
                      return;
                    }
                    final screen = MediaQuery.sizeOf(context);
                    // Centre of the 40px feedback icon above.
                    final center = details.offset + const Offset(20, 20);
                    if (!c.isInNavDock(center)) {
                      final single = c.state.cappedSize(screen);
                      c.setReadFloating(
                        Offset(
                          center.dx / screen.width,
                          center.dy / screen.height,
                        ),
                        (single.width < single.height
                                ? single.width
                                : single.height) *
                            0.9,
                        screenSize: screen,
                      );
                    }
                  },
                  child: _QuickNavItem(
                    key: const ValueKey('quick-nav-read'),
                    iconSlot: isReader ? null : 'gesture_docked_read',
                    icon: readIcon,
                    label: readLabel,
                    showTitle: showTitle,
                    showTooltip: false,
                    onTap: readOnTap,
                  ),
                ),
              ),
            if (isDualPane &&
                !GestureButtonsController.instance.state.trioIsFloating)
              StationaryMenu(
                onMenu: (pos) =>
                    showGestureTrioMenu(context, pos, const Offset(0.85, 0.3)),
                child: LongPressDraggable<String>(
                  delay: const Duration(milliseconds: 300),
                  data: gestureTrioDragData,
                  feedback: Material(
                    type: MaterialType.transparency,
                    child: gestureTrioColumn(context, tappable: false),
                  ),
                  childWhenDragging: const SizedBox(height: 38),
                  onDragEnd: (details) {
                    final c = GestureButtonsController.instance;
                    if (c.suppressNextDrop) {
                      c.suppressNextDrop = false;
                      return;
                    }
                    final screen = MediaQuery.sizeOf(context);
                    final unit = c.state.trioUnitSize(screen);
                    final center =
                        details.offset +
                        Offset(unit.width / 2, unit.height / 2);
                    if (!c.isInNavDock(center)) {
                      // Dragged out: floating trio (panel + prev/next tab).
                      c.setTrioFloating(
                        Offset(
                          center.dx / screen.width,
                          center.dy / screen.height,
                        ),
                      );
                    }
                  },
                  child: _QuickNavItem(
                    key: const ValueKey('quick-nav-switch-pane'),
                    iconSlot: 'gesture_docked_panel',
                    icon: Icons.view_column_outlined,
                    customIconBuilder: (color) => _DualPaneIndicatorIcon(
                      activePane: activePane,
                      color: color,
                    ),
                    label: activePane == QuickNavPane.right
                        ? "Switch active pane (Current: Right)".tl
                        : "Switch active pane (Current: Left)".tl,
                    showTitle: showTitle,
                    // No Tooltip: its long-press recognizer wins the arena and
                    // blocks dragging the trio out (same fix as ^/v pair).
                    showTooltip: false,
                    onTap: () => QuickNavController.instance.toggleActivePane(),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

/// Bottom navigation (phone width) gesture entry (G-2): a single
/// compact button. Ordinary drag (no long-press) out of the bottom
/// bar floats the scroll pair; stationary long-press / right-click
/// opens the pair menu; tap scrolls/pages down (the former bottom
/// pair-down tap). Panel/trio and read no longer render here.
class _BottomDockedGestureButtons extends StatelessWidget {
  const _BottomDockedGestureButtons();
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        QuickNavController.instance,
        GestureButtonsController.instance,
      ]),
      builder: (context, _) {
        final c = GestureButtonsController.instance;
        final modeKey = QuickNavController.instance.displayReaderModeKey;
        final screen = MediaQuery.sizeOf(context);
        final unitSize = c.state.pairUnitSize(screen, modeKey);
        return StationaryMenu(
          claimLongPressArena: true,
          onMenu: (pos) =>
              showGesturePairMenu(context, pos, const Offset(0.5, 0.9)),
          child: Draggable<String>(
            data: gesturePairDragData,
            feedback: Material(
              type: MaterialType.transparency,
              child: gesturePairColumn(context, modeKey, tappable: false),
            ),
            childWhenDragging: const Opacity(
              opacity: 0.35,
              child: Icon(Icons.swap_vert),
            ),
            onDragStarted: () => c.setPairDragging(true),
            onDraggableCanceled: (_, __) => c.setPairDragging(false),
            onDragEnd: (details) {
              c.setPairDragging(false);
              if (c.suppressNextDrop) {
                c.suppressNextDrop = false;
                c.consumeNavSlotAcceptedPairDrag();
                return;
              }
              final center =
                  details.offset +
                  Offset(unitSize.width / 2, unitSize.height / 2);
              if (c.isInNavDock(center)) return; // released in bar: no float
              final norm = Offset(
                center.dx / screen.width,
                center.dy / screen.height,
              );
              if (c.state.pairCombined) {
                c.setFloatingPair(norm);
              } else {
                c.combinePair(norm);
              }
            },
            child: IconButton(
              key: const ValueKey('bottom-gesture-entry'),
              visualDensity: VisualDensity.compact,
              icon: CustomSlotIcon(
                slot: 'gesture_docked_down',
                fallbackSlot: 'gesture_down',
                fallback: gestureIcon(
                  'down',
                  modeKey,
                  horizontalList:
                      QuickNavController.instance.activeListHorizontal,
                ),
              ),
              onPressed: () => QuickNavController.instance.handleGestureDown(),
            ),
          ),
        );
      },
    );
  }
}

/// Docked form of the combined ^/v pair: one nav slot, long-press drags the
/// pair together — within the nav bar to another insertion slot (live
/// placeholder shifts neighbours), or out of the bar to float as a pair.
/// Hidden with the nav bar in fullscreen reader; the floating pair remains.
class DockedGesturePair extends StatelessWidget {
  const DockedGesturePair({
    required this.showTitle,
    this.isLeft = true,
    this.navWidth = 72,
    super.key,
  });
  final bool showTitle;
  final bool isLeft;
  final double navWidth;
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        QuickNavController.instance,
        GestureButtonsController.instance,
      ]),
      builder: (context, _) {
        final c = GestureButtonsController.instance;
        final res = QuickNavController.instance.resolve();
        final modeKey = QuickNavController.instance.displayReaderModeKey;
        final isReader = modeKey != null;
        Widget item(String gid) => _QuickNavItem(
          key: ValueKey('quick-nav-$gid'),
          iconSlot: 'gesture_docked_$gid',
          icon: gestureIcon(
            gid,
            modeKey,
            horizontalList: QuickNavController.instance.activeListHorizontal,
          ),
          label: gid == 'up'
              ? (isReader
                    ? "Previous page".tl
                    : (res.upLabel ?? "Scroll up".tl))
              : (isReader
                    ? "Next page".tl
                    : (res.downLabel ?? "Scroll down".tl)),
          showTitle: showTitle,
          showTooltip: false,
          itemHeight: 34,
          // Always dispatch: resolve() inside handleUp/Down finds the
          // reader (incl. other pane); a stale canUp must not eat clicks.
          onTap: () => gid == 'up'
              ? QuickNavController.instance.handleGestureUp()
              : QuickNavController.instance.handleGestureDown(),
        );
        final pair = Listener(
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            key: const ValueKey('docked-gesture-pair'),
            height: 76, // exactly 2 nav icon slots
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [for (final gid in c.state.order) item(gid)],
            ),
          ),
        );
        return StationaryMenu(
          onMenu: (pos) =>
              showGesturePairMenu(context, pos, const Offset(0.85, 0.5)),
          child: LongPressDraggable<String>(
            delay: const Duration(milliseconds: 300),
            data: gesturePairDragData,
            feedback: Material(
              type: MaterialType.transparency,
              child: gesturePairColumn(context, modeKey, tappable: false),
            ),
            // Collapse the docked slot while dragging: the live placeholder
            // (same 76px = 2 slots) takes its place, so pair+placeholder
            // never occupy 3+ slots or squeeze out the desktop strip.
            childWhenDragging: const SizedBox.shrink(),
            onDragStarted: () => c.setPairDragging(true),
            onDraggableCanceled: (_, __) => c.setPairDragging(false),
            onDragEnd: (details) {
              c.setPairDragging(false);
              // Acceptor flag, not wasAccepted/geometry: a nav slot
              // already docked the pair there (in-bar reorder, also
              // with autoMergeDock off). Edge grab / large rectangle
              // feedback centre can lie outside the nav inflate, and
              // a panel target accepting the drag (wasAccepted) must
              // still float below.
              final navSlotAccepted = c.consumeNavSlotAcceptedPairDrag();
              if (c.suppressNextDrop) {
                c.suppressNextDrop = false;
                return;
              }
              if (navSlotAccepted) return;
              final screen = MediaQuery.sizeOf(context);
              final unit = c.state.pairUnitSize(screen, modeKey);
              final center =
                  details.offset + Offset(unit.width / 2, unit.height / 2);
              if (!c.isInNavDock(center)) {
                c.setFloatingPair(
                  Offset(center.dx / screen.width, center.dy / screen.height),
                );
              } // else snap back to its slot
            },
            child: pair,
          ),
        );
      },
    );
  }
}

/// Wraps one individual nav slot; hovering the dragged pair over it sets the
/// insertion index before/after this slot (live placeholder in the column).
class _GesturePairDropSlot extends StatelessWidget {
  const _GesturePairDropSlot({
    required this.index,
    required this.expanded,
    required this.child,
  });
  final int index;
  final bool expanded;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final target = DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          d.data == gesturePairDragData &&
          GestureButtonsController.instance.navSlotWillAcceptPairDrag,
      onMove: (d) {
        final c = GestureButtonsController.instance;
        // onMove also fires for rejected drags (floating pair with
        // autoMergeDock off): no placeholder for a drop that will
        // not be accepted. Docked in-bar reorder still accepts.
        if (!c.navSlotWillAcceptPairDrag) {
          if (c.hoverNavIndex == index || c.hoverNavIndex == index + 1) {
            c.setHoverNavIndex(null);
          }
          return;
        }
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        final slotCenterY =
            box.localToGlobal(Offset.zero).dy + box.size.height / 2;
        final unit = c.state.pairUnitSize(
          MediaQuery.sizeOf(context),
          QuickNavController.instance.displayReaderModeKey,
        );
        final dragCenterY = d.offset.dy + unit.height / 2;
        c.setHoverNavIndex(dragCenterY < slotCenterY ? index : index + 1);
      },
      onLeave: (_) {
        final c = GestureButtonsController.instance;
        if (c.hoverNavIndex == index || c.hoverNavIndex == index + 1) {
          c.setHoverNavIndex(null);
        }
      },
      onAcceptWithDetails: (_) {
        final c = GestureButtonsController.instance;
        // Tell the draggable's onDragEnd this nav slot accepted, so
        // it does not revert to floating by feedback-centre geometry.
        c.markNavSlotAcceptedPairDrag();
        c.dockPair(navIndex: c.hoverNavIndex ?? index);
      },
      builder: (context, candidate, rejected) => child,
    );
    return expanded ? Expanded(child: target) : target;
  }
}

class _GesturePairPlaceholder extends StatelessWidget {
  const _GesturePairPlaceholder();
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(
      key: const ValueKey('gesture-pair-placeholder'),
      duration: const Duration(milliseconds: 160),
      height: 76, // exactly 2 nav icon slots, same as the docked pair
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.keyboard_arrow_up,
            size: 20,
            color: color.withValues(alpha: 0.6),
          ),
          Icon(
            Icons.keyboard_arrow_down,
            size: 20,
            color: color.withValues(alpha: 0.6),
          ),
        ],
      ),
    );
  }
}

class _DualPaneIndicatorIcon extends StatelessWidget {
  const _DualPaneIndicatorIcon({required this.activePane, required this.color});

  final QuickNavPane activePane;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isLeft = activePane != QuickNavPane.right;
    return SizedBox(
      width: 20,
      height: 16,
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: isLeft ? color : null,
                border: Border.all(color: color, width: 1.5),
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(2),
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: !isLeft ? color : null,
                border: Border.all(color: color, width: 1.5),
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickNavItem extends StatelessWidget {
  const _QuickNavItem({
    this.icon,
    this.iconSlot,
    this.customIconBuilder,
    required this.label,
    required this.showTitle,
    required this.onTap,
    this.showTooltip = true,
    this.itemHeight = 38,
    super.key,
  }) : assert(icon != null || customIconBuilder != null);

  final IconData? icon;
  final String? iconSlot;
  final Widget Function(Color color)? customIconBuilder;
  final String label;
  final bool showTitle;
  final VoidCallback? onTap;
  final bool showTooltip;
  final double itemHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isEnabled = onTap != null;
    final foregroundColor = isEnabled
        ? colorScheme.onSurface
        : colorScheme.onSurface.toOpacity(0.38);

    final iconWidget =
        iconSlot != null &&
            icon != null &&
            (loadCustomIconsConfig().specFor(iconSlot) ??
                    loadCustomIconsConfig().specFor(
                      iconSlot!.replaceFirst('gesture_docked_', 'gesture_'),
                    )) !=
                null
        ? CustomSlotIcon(
            slot: iconSlot,
            fallbackSlot: iconSlot!.replaceFirst('gesture_docked_', 'gesture_'),
            fallback: icon!,
            color: foregroundColor,
          )
        : customIconBuilder != null
        ? customIconBuilder!(foregroundColor)
        : Icon(icon, color: foregroundColor);

    final item = Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: InkWell(
        onTap: onTap,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: itemHeight,
          padding: EdgeInsets.symmetric(horizontal: showTitle ? 12 : 6),
          child: showTitle
              ? Row(
                  children: [
                    iconWidget,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: foregroundColor),
                      ),
                    ),
                  ],
                )
              : Align(alignment: Alignment.center, child: iconWidget),
        ),
      ).paddingVertical(2),
    );
    return showTooltip ? Tooltip(message: label, child: item) : item;
  }
}
