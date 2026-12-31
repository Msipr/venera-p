import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/foundation/desktop_session.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/foundation/dual_pane_layout.dart';
import 'package:venera/utils/translations.dart';

import '../components/components.dart';
import '../foundation/app.dart';
import 'explore_page.dart';
import 'favorites/favorites_page.dart';
import 'home_page.dart';

/// Main-nav follow badge count (Stage 8-FollowHomeIntegration-1).
int computeMainNavFollowBadgeCount({
  required TopicFollowConfig config,
  required int unseenEventsCount,
}) => config.homeBadgeIndicator && config.hasAnyFollowTargets
    ? unseenEventsCount
    : 0;

/// Split main-nav follow badge counts (Stage 16-2d-1):
/// `hard` is red unseen updates; `soft` is secondary stale/idle reminders
/// shown only when `hard == 0`.
({int hard, int soft}) computeMainNavFollowBadges({
  required TopicFollowConfig config,
  required int unseenEventsCount,
  required int staleCount,
  required bool isOnHomeRoot,
}) {
  if (!config.homeBadgeIndicator) return (hard: 0, soft: 0);
  if (config.navBadgeOnlyOutsideHome && isOnHomeRoot) {
    return (hard: 0, soft: 0);
  }
  final hard = unseenEventsCount > 0 ? unseenEventsCount : 0;
  final soft = (hard == 0 && config.navBadgeIncludeStale && staleCount > 0)
      ? staleCount
      : 0;
  return (hard: hard, soft: soft);
}

class MainPage extends StatefulWidget {
  const MainPage({super.key});

  static bool activateHomeTabIfPresent(
    TabPaneController controller, {
    required bool isTabletDualPane,
  }) {
    final homeIndex = controller.tabs.indexWhere(
      (tab) => tab.id == 'left_home' || tab.isHome,
    );
    if (homeIndex < 0) {
      return false;
    }

    controller.selectTab(homeIndex);
    return true;
  }

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  final Set<DesktopInstance> _mountedDesktops = <DesktopInstance>{};

  void _onDesktopManagerChanged() {
    if (!mounted) return;
    _syncActiveDesktopGlobals();
    setState(() {});
  }

  void _syncActiveDesktopGlobals() {
    final active = DesktopManager.instance.activeDesktop;
    App.contentNavigatorKey = active.shellNavigatorKey;
    TabletDualPaneController.syncActivePanelReaderKeysFromDesktop(active);

    final dualActive = TabletDualPaneController.isDualPaneUIActive;
    if (!dualActive) {
      App.mainNavigatorKey = active.shellNavigatorKey;
      App.tabletDetailNavigatorKey = null;
      App.isTabletDetailActive = false;
    } else if (TabletDualPaneController.tabsEnabled) {
      App.mainNavigatorKey =
          active.leftController.activeTab?.navigatorKey ??
          active.dualLeftNavigatorKey;
      if (TabletDualPaneController.tabletTabMode == 'bothPanes') {
        App.isTabletDetailActive = false;
        App.tabletDetailNavigatorKey =
            active.rightController.activeTab?.navigatorKey;
      } else {
        App.tabletDetailNavigatorKey = active.dualDetailNavigatorKey;
      }
    } else {
      App.mainNavigatorKey = active.dualLeftNavigatorKey;
      App.tabletDetailNavigatorKey = active.dualDetailNavigatorKey;
    }
  }

  @override
  void initState() {
    super.initState();
    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.attachWorkspaceShell(this);
    DesktopManager.instance.addListener(_onDesktopManagerChanged);
    DesktopManager.instance.addActiveDesktopChangedListener(
      _syncActiveDesktopGlobals,
    );

    final active = DesktopManager.instance.activeDesktop;
    active.markMounted();
    _mountedDesktops.add(active);
    App.contentNavigatorKey = active.shellNavigatorKey;
    App.mainNavigatorKey = active.shellNavigatorKey;

    if (!DesktopSessionManager.instance.hasTakenOverLaunch &&
        !TabSessionManager.instance.hasHandledLaunch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            DesktopSessionManager.instance.hasTakenOverLaunch ||
            TabSessionManager.instance.hasHandledLaunch) {
          return;
        }
        final expectDualPane =
            TabletDualPaneController.enabled &&
            (TabletDualPaneController.layoutMode ==
                    DualPaneLayoutMode.vertical ||
                MediaQuery.sizeOf(context).width >= changePoint);
        if (expectDualPane) {
          TabRouter.tryHandleLaunchSessionAfterControllersReady(
            expectDualPane: true,
            tabletTabMode: TabletDualPaneController.tabletTabMode,
          );
        } else {
          TabRouter.tryHandleLaunchSessionAfterControllersReady(
            expectDualPane: false,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    TabletDualPaneController.isDualPaneLayoutMounted = false;
    DesktopManager.instance.removeListener(_onDesktopManagerChanged);
    DesktopManager.instance.removeActiveDesktopChangedListener(
      _syncActiveDesktopGlobals,
    );
    DesktopManager.instance.detachWorkspaceShell(this);

    for (final desktop in _mountedDesktops) {
      if (identical(App.contentNavigatorKey, desktop.shellNavigatorKey)) {
        App.contentNavigatorKey = null;
      }
      if (identical(App.mainNavigatorKey, desktop.shellNavigatorKey) ||
          identical(App.mainNavigatorKey, desktop.dualLeftNavigatorKey) ||
          desktop.leftController.tabs.any(
            (t) => identical(App.mainNavigatorKey, t.navigatorKey),
          )) {
        App.mainNavigatorKey = null;
      }
      if (identical(
            App.tabletDetailNavigatorKey,
            desktop.dualDetailNavigatorKey,
          ) ||
          desktop.rightController.tabs.any(
            (t) => identical(App.tabletDetailNavigatorKey, t.navigatorKey),
          )) {
        App.tabletDetailNavigatorKey = null;
      }
      if (!desktop.isClosed) {
        desktop.resetNavigatorKeysOnShellUnmount();
      }
    }
    _mountedDesktops.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTabletDualPane =
        TabletDualPaneController.enabled &&
        (TabletDualPaneController.layoutMode == DualPaneLayoutMode.vertical ||
            MediaQuery.sizeOf(context).width >= changePoint);
    TabletDualPaneController.isDualPaneLayoutMounted = isTabletDualPane;

    final manager = DesktopManager.instance;
    final activeDesktop = manager.activeDesktop;
    activeDesktop.markMounted();
    _mountedDesktops.add(activeDesktop);

    QuickNavController.instance.setActiveDesktop(
      activeDesktop.desktopId,
      isDualPaneActive: isTabletDualPane,
    );

    final children = <Widget>[];
    for (final desktop in manager.desktops) {
      if (!desktop.hasMounted) continue;
      _mountedDesktops.add(desktop);
      final isActive = desktop.desktopId == activeDesktop.desktopId;
      children.add(
        KeyedSubtree(
          key: ValueKey('desktop_host_${desktop.desktopId}'),
          child: Offstage(
            offstage: !isActive,
            child: TickerMode(
              enabled: isActive,
              child: HeroMode(
                enabled: isActive,
                child: HeroControllerScope(
                  controller: desktop.heroController,
                  child: PageStorage(
                    bucket: desktop.pageStorageBucket,
                    child: DesktopScope(
                      desktopId: desktop.desktopId,
                      child: _DesktopWorkspaceView(
                        key: ObjectKey(desktop),
                        desktop: desktop,
                        isActive: isActive,
                        isTabletDualPane: isTabletDualPane,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(fit: StackFit.expand, children: children);
  }
}

class _DesktopWorkspaceView extends StatefulWidget {
  const _DesktopWorkspaceView({
    super.key,
    required this.desktop,
    required this.isActive,
    required this.isTabletDualPane,
  });

  final DesktopInstance desktop;
  final bool isActive;
  final bool isTabletDualPane;

  @override
  State<_DesktopWorkspaceView> createState() => _DesktopWorkspaceViewState();
}

class _DesktopWorkspaceViewState extends State<_DesktopWorkspaceView> {
  final GlobalKey<NaviPaneState> _naviPaneKey = GlobalKey<NaviPaneState>();
  late final NaviObserver _observer = NaviObserver();
  NaviObserver? _activeTabObserver;
  late int index = widget.desktop.navIndex;
  bool _lastTabsEnabled = appdata.settings['tabsEnabled'] == true;
  bool _pendingTabSync = false;
  bool _followRebuildScheduled = false;

  final _pages = const [
    HomePage(),
    FavoritesPage(key: PageStorageKey('favorites')),
    RecordsHubPage(key: PageStorageKey('records_hub')),
    ExplorePage(key: PageStorageKey('explore')),
    CategoriesPage(key: PageStorageKey('categories')),
  ];

  int? _resolveNavIndexForTab(TabItem? tab) {
    if (tab == null) return null;
    if (tab.isHome) return 0;

    final intent = tab.effectiveIntent;
    if (intent.type == 'nav_page') {
      final pageName = intent.params['page']?.toString() ?? tab.id;
      if (pageName == 'search_page' ||
          pageName == 'Search' ||
          pageName == 'search' ||
          pageName == 'settings_page' ||
          pageName == 'Settings' ||
          pageName == 'settings') {
        return null;
      }

      final rawNavIndex = intent.params['navIndex'];
      final int? navIndex;
      if (rawNavIndex is num) {
        navIndex = rawNavIndex.toInt();
      } else if (rawNavIndex is String) {
        navIndex = int.tryParse(rawNavIndex);
      } else if (pageName.startsWith('nav_page_')) {
        navIndex = int.tryParse(pageName.replaceFirst('nav_page_', ''));
      } else if (tab.id.startsWith('nav_page_')) {
        navIndex = int.tryParse(tab.id.replaceFirst('nav_page_', ''));
      } else {
        navIndex = null;
      }

      if (navIndex != null && navIndex >= 0 && navIndex < _pages.length) {
        return navIndex;
      }
    }

    return null;
  }

  void _syncActiveTabObserver() {
    final nextObserver = appdata.settings['tabsEnabled'] == true
        ? widget.desktop.leftController.activeTab?.observer
        : null;
    if (identical(_activeTabObserver, nextObserver)) return;
    _activeTabObserver?.removeListener(_scheduleFollowRebuild);
    _activeTabObserver = nextObserver;
    _activeTabObserver?.addListener(_scheduleFollowRebuild);
  }

  void _syncNavSelectionFromLeftTab() {
    if (!mounted) return;
    _syncActiveTabObserver();
    if (appdata.settings['tabsEnabled'] != true) {
      _naviPaneKey.currentState?.setNavigationSelection(index);
      return;
    }
    final nextSelection = _resolveNavIndexForTab(
      widget.desktop.leftController.activeTab,
    );
    _naviPaneKey.currentState?.setNavigationSelection(nextSelection);
    if (nextSelection != null && index != nextSelection) {
      widget.desktop.updateNavIndex(nextSelection);
      setState(() {
        index = nextSelection;
      });
    }
  }

  void _reportSingleOverviewOpen() {
    GestureButtonsController.instance.reportOverviewOpen(
      widget.desktop.desktopId,
      'single',
      widget.desktop.leftController.isOverviewOpen,
    );
  }

  void _scheduleSingleOverviewReport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportSingleOverviewOpen();
    });
  }

  void _onLeftTabChanged() {
    _reportSingleOverviewOpen();
    if (!mounted) return;
    if (appdata.settings['tabsEnabled'] != true) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_pendingTabSync) return;
      _pendingTabSync = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingTabSync = false;
        _syncNavSelectionFromLeftTab();
      });
      return;
    }
    _syncNavSelectionFromLeftTab();
  }

  bool get _isUsingLauncherHome {
    final previewEnabled = appdata.settings['launcherHomeEnabled'] == true;
    if (!previewEnabled) return false;

    final raw = appdata.settings['launcherHomeConfig'];
    final config = raw is Map
        ? LauncherHomeConfig.fromJson(raw)
        : LauncherHomeConfig.defaultConfig();

    return config.homeStyle == LauncherHomeStyle.eInkLauncher;
  }

  Widget _buildHomePageContent() {
    return _isUsingLauncherHome ? const LauncherHomePage() : const HomePage();
  }

  bool _needsSyncUnifiedHomeTab() {
    const homeTabId = 'left_home';
    final controller = widget.desktop.leftController;
    final existingIndex = controller.tabs.indexWhere(
      (tab) => tab.id == homeTabId || tab.isHome,
    );
    if (existingIndex < 0) return true;
    final homeWidget = _buildHomePageContent();
    final currentTab = controller.tabs[existingIndex];
    return currentTab.id != homeTabId ||
        currentTab.initialWidget.runtimeType != homeWidget.runtimeType ||
        currentTab.initialWidget.key != homeWidget.key;
  }

  void _syncUnifiedHomeTab({bool notify = true}) {
    const homeTabId = 'left_home';
    final controller = widget.desktop.leftController;
    final existingIndex = controller.tabs.indexWhere(
      (tab) => tab.id == homeTabId || tab.isHome,
    );
    final homeWidget = _buildHomePageContent();
    if (existingIndex < 0) {
      controller.addTab(
        TabItem(
          id: homeTabId,
          title: 'Home',
          icon: Icons.home,
          intent: const TabIntent(type: 'home', title: 'Home'),
          initialWidget: homeWidget,
          navigatorKey: GlobalKey<NavigatorState>(),
          desktopId: widget.desktop.desktopId,
        ),
        activate: true,
        notify: notify,
      );
      return;
    }

    final currentTab = controller.tabs[existingIndex];
    final shouldReplace =
        currentTab.id != homeTabId ||
        currentTab.initialWidget.runtimeType != homeWidget.runtimeType ||
        currentTab.initialWidget.key != homeWidget.key;
    if (!shouldReplace) return;

    final nextTab = TabItem(
      id: homeTabId,
      title: 'Home',
      icon: Icons.home,
      intent: const TabIntent(type: 'home', title: 'Home'),
      initialWidget: homeWidget,
      navigatorKey: currentTab.navigatorKey,
      desktopId: widget.desktop.desktopId,
    );

    final isHomeActive = controller.activeIndex == existingIndex;
    controller.replaceTab(
      currentTab.id,
      nextTab,
      activate: isHomeActive,
      notify: notify,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = currentTab.navigatorKey.currentState;
      if (nav != null && nav.mounted) {
        nav.popUntil((route) => route.isFirst);
        nav.pushReplacement(
          MaterialPageRoute(builder: (_) => nextTab.initialWidget),
        );
      }
    });
  }

  void _syncShellNavigatorKeys() {
    if (!widget.isActive) return;
    App.contentNavigatorKey = widget.desktop.shellNavigatorKey;
    if (!widget.isTabletDualPane) {
      App.mainNavigatorKey = widget.desktop.shellNavigatorKey;
      App.tabletDetailNavigatorKey = null;
      App.isTabletDetailActive = false;
    }
  }

  void to(
    Widget Function() widgetBuilder, {
    bool preventDuplicate = false,
  }) async {
    if (preventDuplicate) {
      final page = widgetBuilder();
      if (_observer.routes.isNotEmpty &&
          "/${page.runtimeType}" == _observer.routes.last.toString()) {
        return;
      }
    }
    if (widget.isTabletDualPane && TabletDualPaneController.enabled) {
      TabletDualPaneController.openLeftPage(widgetBuilder());
      return;
    }
    widget.desktop.shellNavigatorKey.currentContext?.to(widgetBuilder);
  }

  void back() {
    final nav = widget.desktop.shellNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.pop();
    }
  }

  void _openAsTab(TabItem item) {
    widget.desktop.leftController.addTab(item, activate: true);
  }

  void _activateHomeTabIfPresent() {
    if (!MainPage.activateHomeTabIfPresent(
      widget.desktop.leftController,
      isTabletDualPane: widget.isTabletDualPane,
    )) {
      _syncUnifiedHomeTab();
    }
  }

  void _activateOrOpenNavTab(int i) {
    if (i < 0 || i >= _pages.length) return;
    if (i == 0) {
      _activateHomeTabIfPresent();
      return;
    }

    final page = _pages[i];
    const titles = ['Home', 'Favorites', 'Records', 'Explore', 'Categories'];
    const icons = [
      Icons.home,
      Icons.local_activity,
      Icons.timeline,
      Icons.explore,
      Icons.category,
    ];
    final navTabId = 'nav_page_$i';
    final targetController = widget.desktop.leftController;

    final existingIndex = targetController.tabs.indexWhere(
      (tab) => tab.id == navTabId || _resolveNavIndexForTab(tab) == i,
    );
    if (existingIndex >= 0) {
      targetController.selectTab(existingIndex);
      return;
    }

    final tabItem = TabItem(
      id: navTabId,
      title: titles[i].tl,
      icon: icons[i],
      intent: TabIntent(
        type: 'nav_page',
        title: titles[i].tl,
        params: {'navIndex': i, 'page': navTabId},
      ),
      initialWidget: page,
      desktopId: widget.desktop.desktopId,
    );
    targetController.addTab(tabItem, activate: true);
  }

  void _handleNavPageReselected(int i) {
    if (appdata.settings['tabsEnabled'] != true) return;
    // Re-tapping the active nav destination while its pane is in
    // multitask/overview closes the overview and jumps to that page.
    if (widget.desktop.leftController.isOverviewOpen) {
      widget.desktop.leftController.closeOverview();
      _activateOrOpenNavTab(i);
      return;
    }
    final activeTab = widget.desktop.leftController.activeTab;
    if (_resolveNavIndexForTab(activeTab) != i) {
      _activateOrOpenNavTab(i);
      return;
    }
    final tabNav = activeTab?.navigatorKey.currentState;
    if (tabNav != null && tabNav.canPop()) {
      tabNav.popUntil((route) => route.isFirst);
    }
  }

  @override
  void initState() {
    super.initState();
    _syncUnifiedHomeTab(notify: false);
    if (appdata.settings['tabsEnabled'] == true) {
      final activeNavIndex = _resolveNavIndexForTab(
        widget.desktop.leftController.activeTab,
      );
      if (activeNavIndex != null) {
        index = activeNavIndex;
      }
    }
    widget.desktop.leftController.addListener(_onLeftTabChanged);
    // G-3: single-pane overview may already be open before first listener fire.
    _scheduleSingleOverviewReport();
    FollowUpdateStore().revision.addListener(_onFollowRevision);
    FollowUpdateStore().navBadgeState.addListener(_onFollowRevision);
    _observer.addListener(_scheduleFollowRebuild);
    _syncActiveTabObserver();
    _syncShellNavigatorKeys();
  }

  @override
  void didUpdateWidget(covariant _DesktopWorkspaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.desktop != widget.desktop) {
      oldWidget.desktop.leftController.removeListener(_onLeftTabChanged);
      widget.desktop.leftController.addListener(_onLeftTabChanged);
      _syncActiveTabObserver();
    }
    // G-3: wide dual-pane -> narrow single-pane (or desktop swap) must
    // re-report 'single' overview state post-frame, never in build.
    if (!widget.isTabletDualPane) _scheduleSingleOverviewReport();
    _syncShellNavigatorKeys();
  }

  void _scheduleFollowRebuild() {
    if (!mounted || _followRebuildScheduled) return;
    _followRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followRebuildScheduled = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onFollowRevision() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle) {
      _scheduleFollowRebuild();
      return;
    }
    setState(() {});
  }

  bool get _isOnHomeRoot {
    if (appdata.settings['tabsEnabled'] == true) {
      final activeTab = widget.desktop.leftController.activeTab;
      final activeNavIndex = _resolveNavIndexForTab(activeTab);
      final tabNav = activeTab?.navigatorKey.currentState;
      return activeNavIndex == 0 && !(tabNav?.canPop() ?? false);
    }
    return index == 0 && _observer.routes.length <= 1;
  }

  ({int hard, int soft}) get _followBadges {
    try {
      final config = TopicRepository().loadScope().followConfig;
      final navState = FollowUpdateStore().navBadgeState.value;
      final unseen = FollowUpdateStore().countUnseenEvents();
      if (!config.hasAnyFollowTargets) return (hard: 0, soft: 0);
      return computeMainNavFollowBadges(
        config: config,
        unseenEventsCount: unseen,
        staleCount: navState.staleCount,
        isOnHomeRoot: _isOnHomeRoot,
      );
    } catch (_) {
      return (hard: 0, soft: 0);
    }
  }

  @override
  void dispose() {
    _activeTabObserver?.removeListener(_scheduleFollowRebuild);
    _activeTabObserver = null;
    _observer.removeListener(_scheduleFollowRebuild);
    FollowUpdateStore().navBadgeState.removeListener(_onFollowRevision);
    FollowUpdateStore().revision.removeListener(_onFollowRevision);
    widget.desktop.leftController.removeListener(_onLeftTabChanged);
    if (identical(App.contentNavigatorKey, widget.desktop.shellNavigatorKey)) {
      App.contentNavigatorKey = null;
    }
    if (identical(App.mainNavigatorKey, widget.desktop.shellNavigatorKey)) {
      App.mainNavigatorKey = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_needsSyncUnifiedHomeTab()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncUnifiedHomeTab();
        }
      });
    }
    final tabsEnabled = appdata.settings['tabsEnabled'] == true;
    if (tabsEnabled != _lastTabsEnabled) {
      _lastTabsEnabled = tabsEnabled;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncNavSelectionFromLeftTab();
        }
      });
    }
    _syncShellNavigatorKeys();

    final navPosition = appdata.settings['navPosition'] as String;
    final navBehavior = appdata.settings['navBehavior'] as String;
    final desktopId = widget.desktop.desktopId;

    final followBadges = _followBadges;
    // FollowFinalPolish / Stage 16-2d-1: the badge rides the Home nav icon via
    // PaneItemEntry.badgeCount / softBadgeCount (Badge in NaviPane, all forms);
    // no page-corner Stack overlay.
    return ThemeBackgroundLayer(
      pageId: const [
        'home',
        'favorites',
        'history',
        'explore',
        'explore',
      ][index.clamp(0, 4)],
      child: NaviPane(
        key: _naviPaneKey,
        initialPage: index,
        hasInitialSelectedPage: tabsEnabled,
        initialSelectedPage: tabsEnabled
            ? _resolveNavIndexForTab(widget.desktop.leftController.activeTab)
            : index,
        observer: _observer,
        navigatorKey: widget.desktop.shellNavigatorKey,
        navPosition: navPosition,
        navBehavior: navBehavior,
        paneItems: () {
          final holiday = resolveThemeSystem().holiday;
          const slots = [
            'nav_home',
            'nav_favorites',
            'nav_records',
            'nav_explore',
            'nav_categories',
          ];
          PaneItemEntry item(
            int i,
            String label,
            IconData icon,
            IconData active, {
            int badgeCount = 0,
            int softBadgeCount = 0,
          }) {
            final h = holidayNavIcon(holiday, i);
            return PaneItemEntry(
              label: label,
              icon: h?.icon ?? icon,
              activeIcon: h?.active ?? active,
              iconSlot: slots[i],
              badgeCount: badgeCount,
              softBadgeCount: softBadgeCount,
            );
          }

          return [
            item(
              0,
              'Home'.tl,
              Icons.home_outlined,
              Icons.home,
              badgeCount: followBadges.hard,
              softBadgeCount: followBadges.soft,
            ),
            item(
              1,
              'Favorites'.tl,
              Icons.local_activity_outlined,
              Icons.local_activity,
            ),
            item(2, 'Records'.tl, Icons.timeline_outlined, Icons.timeline),
            item(3, 'Explore'.tl, Icons.explore_outlined, Icons.explore),
            item(4, 'Categories'.tl, Icons.category_outlined, Icons.category),
          ];
        }(),
        onPageChanged: (i) {
          if (index != i) {
            setState(() {
              index = i;
              widget.desktop.updateNavIndex(i);
            });
          } else {
            widget.desktop.updateNavIndex(i);
          }
          if (appdata.settings['tabsEnabled'] == true) {
            _activateOrOpenNavTab(i);
          }
        },
        onPageReselected: _handleNavPageReselected,
        paneActions: [
          if (index != 0 || _isUsingLauncherHome)
            PaneActionEntry(
              icon: Icons.search,
              iconSlot: 'nav_search',
              label: "Search".tl,
              onTap: () {
                if (appdata.settings['tabsEnabled'] == true) {
                  _openAsTab(
                    TabItem(
                      id: 'search_page',
                      title: 'Search'.tl,
                      icon: Icons.search,
                      intent: TabIntent(
                        type: 'nav_page',
                        title: 'Search'.tl,
                        params: const {'page': 'search_page'},
                      ),
                      initialWidget: const SearchPage(),
                      desktopId: desktopId,
                    ),
                  );
                  return;
                }
                to(() => const SearchPage(), preventDuplicate: true);
              },
            ),
          PaneActionEntry(
            icon: Icons.settings,
            iconSlot: 'nav_settings',
            label: "Settings".tl,
            // Long-press / right-click: gesture button style/size/combo settings.
            onLongPress: (context) => showGestureButtonsSettings(context),
            onTap: () {
              if (appdata.settings['tabsEnabled'] == true) {
                _openAsTab(
                  TabItem(
                    id: 'settings_page',
                    title: 'Settings'.tl,
                    icon: Icons.settings,
                    intent: TabIntent(
                      type: 'nav_page',
                      title: 'Settings'.tl,
                      params: const {'page': 'settings_page'},
                    ),
                    initialWidget: const SettingsPage(),
                    desktopId: desktopId,
                  ),
                );
                return;
              }
              to(() => const SettingsPage(), preventDuplicate: true);
            },
          ),
        ],
        pageBuilder: (pageIndex) {
          final page = _pages[pageIndex];
          final homeContent = _buildHomePageContent();
          if (widget.isTabletDualPane) {
            final usingLauncherHome = _isUsingLauncherHome;
            final tabsEnabled = appdata.settings['tabsEnabled'] == true;
            if (usingLauncherHome) {
              return TabletDualPaneShell(
                key: ValueKey('tablet_launcher_home_content_$desktopId'),
                desktop: widget.desktop,
                left: (pageIndex == 0 || tabsEnabled)
                    ? const LauncherHomePage(
                        mode: LauncherHomePageMode.leftPane,
                      )
                    : page,
                right: const LauncherHomePage(
                  mode: LauncherHomePageMode.rightPane,
                ),
              );
            }

            return TabletDualPaneShell(
              key: ValueKey('tablet_main_content_$desktopId'),
              desktop: widget.desktop,
              left: (pageIndex == 0 || tabsEnabled) ? homeContent : page,
            );
          }

          final singleContent = appdata.settings['tabsEnabled'] == true
              ? TabPaneWidget(
                  controller: widget.desktop.leftController,
                  showTabBar: true,
                  allowCrossPaneDrag: false,
                )
              : (pageIndex == 0 ? homeContent : page);

          return PaneScope(
            pane: QuickNavPane.single,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => QuickNavController.instance.setActivePane(
                QuickNavPane.single,
                desktopId: desktopId,
              ),
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  QuickNavController.instance.setActivePane(
                    QuickNavPane.single,
                    desktopId: desktopId,
                  );
                }
              },
              child: singleContent,
            ),
          );
        },
      ),
    );
  }
}
