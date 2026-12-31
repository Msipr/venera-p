import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/dual_pane_layout.dart';
import 'package:venera/foundation/desktop_session.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:window_manager/window_manager.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/aggregated_search_page.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/category_comics_page.dart';
import 'package:venera/pages/explore_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/utils/translations.dart';

class TabletPaneSlot {
  const TabletPaneSlot({required this.name, required this.navigatorKey});

  final String name;
  final GlobalKey<NavigatorState> navigatorKey;
}

class TabletDualPaneController {
  static DualPaneLayoutMode get layoutMode => parseDualPaneLayoutMode(
    appdata.settings['dualPaneLayoutMode'],
    legacyEnabled: appdata.settings['tabletDualPaneEnabled'] == true,
  );

  static bool get enabled => layoutMode != DualPaneLayoutMode.original;

  static bool get detailFirst =>
      appdata.settings['dualPaneDetailFirst'] == true ||
      appdata.settings['tabletDefaultDetailSide'] == 'left';

  static DetailOpenStrategy get detailOpenStrategy =>
      parseDetailOpenStrategy(appdata.settings['dualPaneDetailTarget']);

  static bool detailTargetFirst() => detailTargetIsFirst(
    strategy: detailOpenStrategy,
    detailFirst: detailFirst,
    sourceFirst: QuickNavController.instance.activePane != QuickNavPane.right,
  );

  static bool get tabsEnabled => appdata.settings['tabsEnabled'] == true;

  static String get tabletTabMode =>
      (appdata.settings['tabletTabMode'] ?? 'listPaneOnly').toString();

  static String get defaultDetailSide =>
      (appdata.settings['tabletDefaultDetailSide'] ?? 'right').toString();

  static bool get isRightWorkspaceActive => App.isTabletDetailActive;
  static set isRightWorkspaceActive(bool value) =>
      App.isTabletDetailActive = value;

  static bool _hasLeftOverride = false;
  static TabPaneController? _leftOverride;
  static bool _hasRightOverride = false;
  static TabPaneController? _rightOverride;
  static bool _overrideCallbackRegistered = false;

  static bool get hasExplicitDualOverrides =>
      (_hasLeftOverride && _leftOverride != null) ||
      (_hasRightOverride && _rightOverride != null);

  static void _ensureOverrideCallbackRegistered() {
    if (_overrideCallbackRegistered) return;
    _overrideCallbackRegistered = true;
    DesktopManager.instance.registerOverrideClearCallback(
      clearControllerOverrides,
    );
  }

  static void clearControllerOverrides() {
    _hasLeftOverride = false;
    _leftOverride = null;
    _hasRightOverride = false;
    _rightOverride = null;
  }

  static bool isDualPaneLayoutMounted = false;

  static bool get isDualPaneUIActive {
    if (!enabled) return false;
    if (DesktopManager.instance.isWorkspaceShellMounted) {
      return isDualPaneLayoutMounted;
    }
    return leftTabController != null && rightTabController != null;
  }

  static TabPaneController? get leftTabController {
    _ensureOverrideCallbackRegistered();
    return _hasLeftOverride
        ? _leftOverride
        : DesktopManager.instance.activeDesktop.leftController;
  }

  static set leftTabController(TabPaneController? value) {
    _ensureOverrideCallbackRegistered();
    _hasLeftOverride = true;
    _leftOverride = value;
  }

  static TabPaneController? get rightTabController {
    _ensureOverrideCallbackRegistered();
    return _hasRightOverride
        ? _rightOverride
        : DesktopManager.instance.activeDesktop.rightController;
  }

  static set rightTabController(TabPaneController? value) {
    _ensureOverrideCallbackRegistered();
    _hasRightOverride = true;
    _rightOverride = value;
  }

  static final Set<String> _panelReaderKeys = <String>{};
  static final Map<String, Set<Object>> _panelReaderTokens =
      <String, Set<Object>>{};
  static bool _pendingPanelReaderNotify = false;

  static final ValueNotifier<Set<String>> activePanelReaderKeys =
      ValueNotifier<Set<String>>({});

  static void _syncActiveNotifierFromSet(
    ValueNotifier<Set<String>> notifier,
    Set<String> sourceKeys,
    void Function(bool pending) setPending,
    bool Function() getPending,
  ) {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (getPending()) return;
      setPending(true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setPending(false);
        notifier.value = Set<String>.from(sourceKeys);
      });
    } else {
      notifier.value = Set<String>.from(sourceKeys);
    }
  }

  static void _notifyActivePanelReaderKeys() {
    _syncActiveNotifierFromSet(
      activePanelReaderKeys,
      _panelReaderKeys,
      (v) => _pendingPanelReaderNotify = v,
      () => _pendingPanelReaderNotify,
    );
  }

  static void syncActivePanelReaderKeysFromDesktop(DesktopInstance desktop) {
    _syncActiveNotifierFromSet(
      activePanelReaderKeys,
      desktop.panelReaderKeys,
      (v) => _pendingPanelReaderNotify = v,
      () => _pendingPanelReaderNotify,
    );
  }

  static ValueNotifier<Set<String>> activePanelReaderListenableFor(
    String? desktopId,
  ) {
    final desktop = DesktopManager.instance.findById(desktopId);
    if (desktop != null) {
      return desktop.activePanelReaderKeys;
    }
    return activePanelReaderKeys;
  }

  static void registerPanelReader(
    String cid,
    String sourceKey, [
    Object? token,
    String? desktopId,
  ]) {
    if (cid.isEmpty || sourceKey.isEmpty) return;
    final key = '$cid@$sourceKey';
    final tokenToUse = token ?? key;

    final desktop = DesktopManager.instance.findById(desktopId);
    if (desktop != null) {
      final set = desktop.panelReaderTokens.putIfAbsent(key, () => <Object>{});
      set.add(tokenToUse);
      if (desktop.panelReaderKeys.add(key)) {
        _syncActiveNotifierFromSet(
          desktop.activePanelReaderKeys,
          desktop.panelReaderKeys,
          (v) => desktop.pendingPanelReaderNotify = v,
          () => desktop.pendingPanelReaderNotify,
        );
        if (desktop.desktopId == DesktopManager.instance.activeDesktopId) {
          syncActivePanelReaderKeysFromDesktop(desktop);
        }
      }
      return;
    }

    final set = _panelReaderTokens.putIfAbsent(key, () => <Object>{});
    set.add(tokenToUse);
    if (_panelReaderKeys.add(key)) {
      _notifyActivePanelReaderKeys();
    }
  }

  static void unregisterPanelReader(
    String cid,
    String sourceKey, [
    Object? token,
    String? desktopId,
  ]) {
    if (cid.isEmpty || sourceKey.isEmpty) return;
    final key = '$cid@$sourceKey';

    final desktop = DesktopManager.instance.findById(desktopId);
    if (desktop != null) {
      final set = desktop.panelReaderTokens[key];
      var changed = false;
      if (set != null) {
        if (token != null) {
          set.remove(token);
        } else if (set.contains(key)) {
          set.remove(key);
        } else if (set.isNotEmpty) {
          set.remove(set.first);
        }
        if (set.isEmpty) {
          desktop.panelReaderTokens.remove(key);
          changed = desktop.panelReaderKeys.remove(key);
        }
      } else {
        changed = desktop.panelReaderKeys.remove(key);
      }
      if (changed) {
        _syncActiveNotifierFromSet(
          desktop.activePanelReaderKeys,
          desktop.panelReaderKeys,
          (v) => desktop.pendingPanelReaderNotify = v,
          () => desktop.pendingPanelReaderNotify,
        );
        if (desktop.desktopId == DesktopManager.instance.activeDesktopId) {
          syncActivePanelReaderKeysFromDesktop(desktop);
        }
      }
      return;
    }

    final set = _panelReaderTokens[key];
    if (set != null) {
      if (token != null) {
        set.remove(token);
      } else {
        if (set.contains(key)) {
          set.remove(key);
        } else if (set.isNotEmpty) {
          set.remove(set.first);
        }
      }
      if (set.isEmpty) {
        _panelReaderTokens.remove(key);
        if (_panelReaderKeys.remove(key)) {
          _notifyActivePanelReaderKeys();
        }
      }
    } else {
      if (_panelReaderKeys.remove(key)) {
        _notifyActivePanelReaderKeys();
      }
    }
  }

  static bool isPanelReaderActive(
    String cid,
    String sourceKey, {
    String? desktopId,
  }) {
    final key = '$cid@$sourceKey';
    final desktop = DesktopManager.instance.findById(desktopId);
    if (desktop != null) {
      return desktop.panelReaderKeys.contains(key) ||
          desktop.activePanelReaderKeys.value.contains(key);
    }
    if (!_pendingPanelReaderNotify && activePanelReaderKeys.value.isEmpty) {
      _panelReaderKeys.clear();
      _panelReaderTokens.clear();
      return false;
    }
    return _panelReaderKeys.contains(key) ||
        activePanelReaderKeys.value.contains(key);
  }

  static bool focusPanelReader(
    String cid,
    String sourceKey, {
    String? desktopId,
  }) {
    final tabId = 'reader_${sourceKey}_$cid';
    final desktop = DesktopManager.instance.findById(desktopId);
    final leftCtrl = desktop?.leftController ?? leftTabController;
    final rightCtrl = desktop?.rightController ?? rightTabController;
    if (leftCtrl != null) {
      final idx = leftCtrl.tabs.indexWhere((t) => t.id == tabId);
      if (idx >= 0) {
        leftCtrl.selectTab(idx);
        return true;
      }
    }
    if (rightCtrl != null) {
      final idx = rightCtrl.tabs.indexWhere((t) => t.id == tabId);
      if (idx >= 0) {
        rightCtrl.selectTab(idx);
        return true;
      }
    }
    return false;
  }

  static bool get hasSecondaryNavigator =>
      enabled && App.tabletDetailNavigatorKey?.currentState != null;

  static NavigatorState? get detailNavigator =>
      App.tabletDetailNavigatorKey?.currentState;

  static NavigatorState? get primaryNavigator =>
      App.mainNavigatorKey?.currentState;

  static void openLeftPage(Widget page, {bool replaceRoot = false}) {
    final navigator = App.mainNavigatorKey?.currentState;
    if (enabled && navigator != null) {
      if (replaceRoot) {
        navigator.popUntil((route) => route.isFirst);
        navigator.pushReplacement(AppPageRoute(builder: (_) => page));
      } else {
        navigator.push(AppPageRoute(builder: (_) => page));
      }
      return;
    }

    final context = App.rootNavigatorKey.currentContext ?? App.rootContext;
    if (replaceRoot) {
      Navigator.of(context).pushReplacement(AppPageRoute(builder: (_) => page));
      return;
    }
    Navigator.of(context).push(AppPageRoute(builder: (_) => page));
  }

  static void openComicPage(Widget comicPage, {bool forceDetail = false}) {
    if (!enabled) {
      final context = App.mainNavigatorKey?.currentContext;
      context?.to(() => comicPage);
      return;
    }

    final useDetail = forceDetail || defaultDetailSide == 'right';
    final targetNavigator = useDetail
        ? App.tabletDetailNavigatorKey?.currentState
        : App.mainNavigatorKey?.currentState;

    if (targetNavigator == null) {
      final context = App.mainNavigatorKey?.currentContext ?? App.rootContext;
      context.to(() => comicPage);
      return;
    }

    if (useDetail) {
      while (targetNavigator.canPop()) {
        targetNavigator.pop();
      }
      targetNavigator.pushReplacement(AppPageRoute(builder: (_) => comicPage));
      return;
    }

    targetNavigator.push(AppPageRoute(builder: (_) => comicPage));
  }

  static void openComicFromList({
    required String id,
    required String sourceKey,
    String? cover,
    String? title,
    int? heroID,
    bool fromRecommend = false,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? groupId,
  }) {
    final comicPage = ComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
    );

    final dualPaneActive = DesktopManager.instance.isWorkspaceShellMounted
        ? isDualPaneUIActive
        : enabled;
    if (!dualPaneActive) {
      TabRouter.openComic(
        id: id,
        sourceKey: sourceKey,
        cover: cover,
        title: title,
        heroID: heroID,
        snapshot: snapshot,
        isRestored: isRestored,
        groupId: groupId,
      );
      return;
    }

    final targetFirst = detailTargetFirst();
    final targetController = targetFirst
        ? leftTabController
        : rightTabController;
    final otherController = targetFirst
        ? rightTabController
        : leftTabController;

    if (tabsEnabled &&
        tabletTabMode == 'bothPanes' &&
        targetController != null) {
      final tabId = 'comic_${sourceKey}_$id';
      final altTabId = '$id@$sourceKey';
      // Check if tab already exists in target pane
      final existingIndex = targetController.tabs.indexWhere(
        (t) => t.id == tabId || t.id == altTabId,
      );
      if (existingIndex >= 0) {
        if (snapshot != null) {
          targetController.tabs[existingIndex].progressSnapshot = snapshot;
        }
        if (groupId != null) {
          targetController.tabs[existingIndex].groupId = TabGroupManager
              .instance
              .validate(groupId);
        }
        targetController.tabs[existingIndex].historySyncUnlocked = !isRestored;
        targetController.selectTab(existingIndex);
        return;
      }
      // Also check other pane if open there
      if (otherController != null) {
        final leftIndex = otherController!.tabs.indexWhere(
          (t) => t.id == tabId || t.id == altTabId,
        );
        if (leftIndex >= 0) {
          if (snapshot != null) {
            otherController!.tabs[leftIndex].progressSnapshot = snapshot;
          }
          if (groupId != null) {
            otherController!.tabs[leftIndex].groupId = TabGroupManager.instance
                .validate(groupId);
          }
          otherController!.tabs[leftIndex].historySyncUnlocked = !isRestored;
          otherController!.selectTab(leftIndex);
          return;
        }
      }

      final tabTitle = title ?? 'Comic';
      final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
      final newTab = TabItem(
        id: tabId,
        title: tabTitle,
        subtitle: sourceName,
        cover: cover,
        intent: TabIntent(
          type: 'comic',
          title: tabTitle,
          subtitle: sourceName,
          sourceKey: sourceKey,
          cover: cover,
          params: {
            'id': id,
            'sourceKey': sourceKey,
            'title': title,
            'cover': cover,
            'heroID': heroID,
          },
        ),
        groupId: TabGroupManager.instance.validate(groupId),
        icon: Icons.menu_book,
        initialWidget: comicPage,
      );
      if (snapshot != null || isRestored) {
        if (snapshot != null) {
          newTab.progressSnapshot = snapshot;
        }
        newTab.historySyncUnlocked = !isRestored;
      }
      targetController.addTab(newTab, activate: true);
      return;
    }

    if (targetFirst) {
      App.mainNavigatorKey?.currentState?.push(
        AppPageRoute(builder: (_) => comicPage),
      );
      return;
    }
    final targetNavigator = App.tabletDetailNavigatorKey?.currentState;
    if (targetNavigator == null) {
      final mainNav = App.mainNavigatorKey?.currentState;
      if (mainNav != null) {
        mainNav.push(AppPageRoute(builder: (_) => comicPage));
        return;
      }
      final context = App.mainNavigatorKey?.currentContext ?? App.rootContext;
      context.to(() => comicPage);
      return;
    }

    if (!fromRecommend) {
      while (targetNavigator.canPop()) {
        targetNavigator.pop();
      }
      targetNavigator.pushReplacement(AppPageRoute(builder: (_) => comicPage));
      return;
    }

    targetNavigator.push(AppPageRoute(builder: (_) => comicPage));
  }

  static void openJumpTarget(PageJumpTarget target) {
    final listContext = App.mainNavigatorKey?.currentContext;
    if (listContext == null) {
      return;
    }
    TabRouter.openJumpTarget(target, listContext);
  }
}

class TabletDualPaneShell extends StatefulWidget {
  const TabletDualPaneShell({
    required this.left,
    this.right,
    this.desktop,
    super.key,
  });

  final Widget left;
  final Widget? right;
  final DesktopInstance? desktop;

  static const double separatorSlotWidth = 4.0;

  /// Enlarged divider hit area for touch/stylus only. Mouse/trackpad
  /// use the narrow [separatorSlotWidth] handle so the enlarged area
  /// does not cover pane scrollbars on desktop.
  static const double touchHitWidth = 32.0;
  static const Set<PointerDeviceKind> touchDividerDevices = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };
  static const Set<PointerDeviceKind> mouseDividerDevices = {
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };

  static ({
    double minRatio,
    double maxRatio,
    double minLeftWidth,
    double maxLeftWidth,
  })
  calculatePaneBounds({
    required double totalWidth,
    required String detailSide,
  }) {
    final safeTotal = totalWidth > 0 ? totalWidth : 1.0;
    final maxBudget = safeTotal > separatorSlotWidth
        ? safeTotal - separatorSlotWidth
        : safeTotal;
    final paneWidthBudget = (safeTotal - separatorSlotWidth).clamp(
      0.0,
      maxBudget,
    );
    if (paneWidthBudget <= 0) {
      return (
        minRatio: 0.5,
        maxRatio: 0.5,
        minLeftWidth: 0.0,
        maxLeftWidth: 0.0,
      );
    }
    final isDetailLeft = detailSide == 'left';
    const minDetailWidth = 150.0;
    const minListWidth = 120.0;

    final minLeftNeeded = isDetailLeft ? minDetailWidth : minListWidth;
    final minRightNeeded = isDetailLeft ? minListWidth : minDetailWidth;

    double minLeftWidth;
    double maxLeftWidth;

    if (paneWidthBudget >= minLeftNeeded + minRightNeeded) {
      minLeftWidth = minLeftNeeded;
      maxLeftWidth = paneWidthBudget - minRightNeeded;
    } else {
      final ratio = minLeftNeeded / (minLeftNeeded + minRightNeeded);
      minLeftWidth = (paneWidthBudget * ratio).clamp(0.0, paneWidthBudget);
      maxLeftWidth = minLeftWidth;
    }

    final minRatio = (minLeftWidth / paneWidthBudget).clamp(0.01, 0.99);
    final maxRatio = (maxLeftWidth / paneWidthBudget).clamp(0.01, 0.99);

    return (
      minRatio: minRatio,
      maxRatio: maxRatio,
      minLeftWidth: minLeftWidth,
      maxLeftWidth: maxLeftWidth,
    );
  }

  static double resolveRatioFromDrag({
    required double totalWidth,
    required double currentLeftWidth,
    required double deltaX,
    String detailSide = 'right',
  }) {
    final safeTotal = totalWidth > 0 ? totalWidth : 1.0;
    final maxBudget = safeTotal > separatorSlotWidth
        ? safeTotal - separatorSlotWidth
        : safeTotal;
    final paneWidthBudget = (safeTotal - separatorSlotWidth).clamp(
      0.001,
      maxBudget,
    );
    final bounds = calculatePaneBounds(
      totalWidth: safeTotal,
      detailSide: detailSide,
    );

    final minL = bounds.minLeftWidth <= bounds.maxLeftWidth
        ? bounds.minLeftWidth
        : bounds.maxLeftWidth;
    final maxL = bounds.maxLeftWidth >= bounds.minLeftWidth
        ? bounds.maxLeftWidth
        : bounds.minLeftWidth;

    final targetLeftWidth = (currentLeftWidth + deltaX).clamp(minL, maxL);
    final targetRatio = targetLeftWidth / paneWidthBudget;

    final minR = bounds.minRatio <= bounds.maxRatio
        ? bounds.minRatio
        : bounds.maxRatio;
    final maxR = bounds.maxRatio >= bounds.minRatio
        ? bounds.maxRatio
        : bounds.minRatio;
    return targetRatio.clamp(minR, maxR);
  }

  static double calculateLeftWidth({
    required double totalWidth,
    required double ratio,
    String detailSide = 'right',
  }) {
    const separatorSlotWidth = TabletDualPaneShell.separatorSlotWidth;
    final safeTotal = totalWidth > 0 ? totalWidth : 0.0;
    if (safeTotal <= separatorSlotWidth) {
      return 0.0;
    }
    final paneWidthBudget = safeTotal - separatorSlotWidth;
    final bounds = calculatePaneBounds(
      totalWidth: safeTotal,
      detailSide: detailSide,
    );

    final minL = bounds.minLeftWidth <= bounds.maxLeftWidth
        ? bounds.minLeftWidth
        : bounds.maxLeftWidth;
    final maxL = bounds.maxLeftWidth >= bounds.minLeftWidth
        ? bounds.maxLeftWidth
        : bounds.minLeftWidth;

    final rawLeftWidth = paneWidthBudget * ratio;
    return rawLeftWidth.clamp(minL, maxL);
  }

  @override
  State<TabletDualPaneShell> createState() => _TabletDualPaneShellState();
}

class _TabletDualPaneShellState extends State<TabletDualPaneShell> {
  DesktopInstance? _standaloneDesktop;
  bool _pendingLeftSyncNotify = false;

  DesktopInstance get _effectiveDesktop =>
      widget.desktop ?? _standaloneDesktop!;

  String? get _scopeDesktopId =>
      widget.desktop?.desktopId ?? DesktopScope.maybeOf(context);

  bool get _isActiveDesktopShell =>
      widget.desktop == null ||
      widget.desktop!.desktopId == DesktopManager.instance.activeDesktopId;

  GlobalKey<NavigatorState> get _leftNavigatorKey =>
      _effectiveDesktop.dualLeftNavigatorKey;
  GlobalKey<NavigatorState> get _detailNavigatorKey =>
      _effectiveDesktop.dualDetailNavigatorKey;

  TabPaneController get _leftTabController => _effectiveDesktop.leftController;
  TabPaneController get _rightTabController =>
      _effectiveDesktop.rightController;

  late final TabletPaneSlot leftSlot = TabletPaneSlot(
    name: 'left',
    navigatorKey: _leftNavigatorKey,
  );

  late final TabletPaneSlot rightSlot = TabletPaneSlot(
    name: 'detail',
    navigatorKey: _detailNavigatorKey,
  );

  double _ratio = 0.42;
  double _ratioV = dualPaneVerticalDefaultRatio;
  double? _lastDragGlobalY;
  double? _lastSettingsRatio;
  double? _lastDragGlobalX;
  bool? _lastTabsEnabled;
  String? _lastTabletTabMode;

  bool _shouldUseRightPlaceholderFromWidget() {
    if (widget.right == null) return false;
    if (appdata.settings['launcherHomeEnabled'] != true) return false;
    if (appdata.settings['tabletDualPaneEnabled'] != true) return false;
    if (appdata.settings['tabletTabMode'] != 'bothPanes') return false;

    final raw = appdata.settings['launcherHomeConfig'];
    final config = raw is Map
        ? LauncherHomeConfig.fromJson(raw)
        : LauncherHomeConfig.defaultConfig();

    return config.homeStyle == LauncherHomeStyle.eInkLauncher;
  }

  void _reportGestureScene() {
    final g = GestureButtonsController.instance;
    g.reportOverviewOpen(
      _scopeDesktopId,
      'left',
      _leftTabController.isOverviewOpen,
    );
    g.reportOverviewOpen(
      _scopeDesktopId,
      'right',
      _rightTabController.isOverviewOpen,
    );
  }

  void _syncNavigatorKeys() {
    _reportGestureScene();
    if (!_isActiveDesktopShell) return;
    if (TabletDualPaneController.tabsEnabled) {
      if (_leftTabController.activeTab != null) {
        App.mainNavigatorKey = _leftTabController.activeTab!.navigatorKey;
      }
      if (TabletDualPaneController.tabletTabMode == 'bothPanes') {
        App.isTabletDetailActive = false;
        if (_rightTabController.activeTab != null) {
          App.tabletDetailNavigatorKey =
              _rightTabController.activeTab!.navigatorKey;
        } else {
          App.tabletDetailNavigatorKey = null;
        }
      } else {
        App.tabletDetailNavigatorKey = _detailNavigatorKey;
      }
    } else {
      App.mainNavigatorKey = _leftNavigatorKey;
      App.tabletDetailNavigatorKey = _detailNavigatorKey;
    }
  }

  void _scheduleLeftControllerPostFrameNotify() {
    if (_pendingLeftSyncNotify) return;
    _pendingLeftSyncNotify = true;
    final controller = _leftTabController;
    final boundDesktopId = controller.desktopId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingLeftSyncNotify = false;
      if (!mounted || controller.isDisposed) return;
      if (boundDesktopId != null &&
          !(TabPaneController.desktopAliveCheck?.call(boundDesktopId) ??
              true)) {
        return;
      }
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      controller.notifyListeners();
    });
  }

  void _syncLeftHomeTabIfNeeded() {
    const homeTabId = 'left_home';
    final existingIndex = _leftTabController.tabs.indexWhere(
      (tab) => tab.id == homeTabId || tab.isHome,
    );
    final desiredWidget = widget.left;

    if (existingIndex < 0) {
      _leftTabController.addTab(
        TabItem(
          id: homeTabId,
          title: 'Home',
          icon: Icons.home,
          intent: const TabIntent(type: 'home', title: 'Home'),
          initialWidget: desiredWidget,
          navigatorKey: GlobalKey<NavigatorState>(),
          desktopId: _leftTabController.desktopId,
        ),
        activate: true,
        notify: false,
      );
      _scheduleLeftControllerPostFrameNotify();
      return;
    }

    final currentTab = _leftTabController.tabs[existingIndex];
    final shouldReplace =
        currentTab.id != homeTabId ||
        currentTab.initialWidget.runtimeType != desiredWidget.runtimeType ||
        currentTab.initialWidget.key != desiredWidget.key;
    if (!shouldReplace) return;

    final replacement = TabItem(
      id: homeTabId,
      title: 'Home',
      icon: Icons.home,
      intent: const TabIntent(type: 'home', title: 'Home'),
      initialWidget: desiredWidget,
      navigatorKey: currentTab.navigatorKey,
      desktopId: _leftTabController.desktopId,
    );

    final isHomeActive = _leftTabController.activeIndex == existingIndex;
    _leftTabController.replaceTab(
      currentTab.id,
      replacement,
      activate: isHomeActive,
      notify: false,
    );
    _scheduleLeftControllerPostFrameNotify();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = currentTab.navigatorKey.currentState;
      if (nav != null && nav.mounted) {
        if (nav.canPop()) {
          nav.popUntil((route) => route.isFirst);
        }
        nav.pushReplacement(
          MaterialPageRoute(builder: (_) => replacement.initialWidget),
        );
      }
    });
  }

  void _onDesktopChanged() {
    if (!mounted) return;
    final nextRatio = _effectiveDesktop.splitRatio;
    if ((nextRatio - _ratio).abs() > 0.0001) {
      setState(() {
        _ratio = nextRatio;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.desktop == null) {
      final standaloneId = '_standalone_shell_${identityHashCode(this)}';
      _standaloneDesktop = DesktopInstance(
        desktopId: standaloneId,
        name: 'Standalone',
        hasMounted: true,
        leftController: TabPaneController(
          name: 'left',
          desktopId: standaloneId,
          initialTabs: [
            TabItem(
              id: 'left_home',
              title: 'Home',
              icon: Icons.home,
              intent: const TabIntent(type: 'home', title: 'Home'),
              initialWidget: widget.left,
              desktopId: standaloneId,
            ),
          ],
        ),
      );
      TabletDualPaneController.leftTabController = _leftTabController;
      TabletDualPaneController.rightTabController = _rightTabController;
    }
    _lastTabsEnabled = TabletDualPaneController.tabsEnabled;
    _lastTabletTabMode = TabletDualPaneController.tabletTabMode;
    _lastSettingsRatio =
        ((appdata.settings['tabletDualPaneRatio'] ?? 0.42) as num)
            .toDouble()
            .clamp(0.01, 0.99);
    _ratio = _effectiveDesktop.splitRatio;
    _ratioV =
        ((appdata.settings['dualPaneVerticalRatio'] ??
                    dualPaneVerticalDefaultRatio)
                as num)
            .toDouble()
            .clamp(0.01, 0.99);
    _effectiveDesktop.addListener(_onDesktopChanged);
    _syncNavigatorKeys();
    _leftTabController.addListener(_syncNavigatorKeys);
    _rightTabController.addListener(_syncNavigatorKeys);

    if (!DesktopSessionManager.instance.hasTakenOverLaunch &&
        !TabSessionManager.instance.hasHandledLaunch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            DesktopSessionManager.instance.hasTakenOverLaunch ||
            TabSessionManager.instance.hasHandledLaunch) {
          return;
        }
        TabRouter.tryHandleLaunchSessionAfterControllersReady(
          expectDualPane: true,
          tabletTabMode: _lastTabletTabMode ?? 'bothPanes',
        );
      });
    }
    appdata.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    if (_isActiveDesktopShell) {
      App.isTabletDetailActive = false;
    }
    _leftTabController.removeListener(_syncNavigatorKeys);
    _rightTabController.removeListener(_syncNavigatorKeys);
    _effectiveDesktop.removeListener(_onDesktopChanged);
    // Lossless collapse: never migrate/destroy rightController tabs or call notifyListeners() on shared controllers.
    if (_isActiveDesktopShell &&
        (identical(App.tabletDetailNavigatorKey, _detailNavigatorKey) ||
            _rightTabController.tabs.any(
              (t) => identical(App.tabletDetailNavigatorKey, t.navigatorKey),
            ))) {
      App.tabletDetailNavigatorKey = null;
    }
    if (widget.desktop == null) {
      if (identical(
        TabletDualPaneController.leftTabController,
        _leftTabController,
      )) {
        TabletDualPaneController.leftTabController = null;
      }
      if (identical(
        TabletDualPaneController.rightTabController,
        _rightTabController,
      )) {
        TabletDualPaneController.rightTabController = null;
      }
      _standaloneDesktop?.releaseExclusiveTabsAndTracking();
      _standaloneDesktop?.disposeOwnedNotifiers();
    }
    appdata.settings.removeListener(_onSettingsChanged);
    QuickNavController.instance.setDualPaneActive(
      false,
      desktopId: widget.desktop?.desktopId,
    );
    GestureButtonsController.instance.reportPaneLayout(dualPane: false);
    super.dispose();
  }

  void _onSettingsChanged() {
    final newSettingsRatio =
        ((appdata.settings['tabletDualPaneRatio'] ?? 0.42) as num)
            .toDouble()
            .clamp(0.01, 0.99);
    final newTabsEnabled = TabletDualPaneController.tabsEnabled;
    final newTabMode = TabletDualPaneController.tabletTabMode;

    var ratioChangedFromSettings = false;
    if (_lastSettingsRatio == null ||
        (newSettingsRatio - _lastSettingsRatio!).abs() > 0.0001) {
      _lastSettingsRatio = newSettingsRatio;
      _effectiveDesktop.updateSplitRatio(newSettingsRatio);
      ratioChangedFromSettings = true;
    }

    bool needsSync = false;
    if (_lastTabsEnabled != newTabsEnabled ||
        _lastTabletTabMode != newTabMode) {
      // Lossless mode switch: rightController remains intact in DesktopInstance when tabletTabMode becomes listPaneOnly.
      _lastTabsEnabled = newTabsEnabled;
      _lastTabletTabMode = newTabMode;
      needsSync = true;
    }

    final newRatioV =
        ((appdata.settings['dualPaneVerticalRatio'] ??
                    dualPaneVerticalDefaultRatio)
                as num)
            .toDouble()
            .clamp(0.01, 0.99);
    if ((newRatioV - _ratioV).abs() > 0.0001) {
      _ratioV = newRatioV;
      needsSync = true;
    }
    needsSync = true; // layout mode / role changes rebuild shell
    final targetRatio = ratioChangedFromSettings
        ? newSettingsRatio
        : _effectiveDesktop.splitRatio;
    if ((targetRatio - _ratio).abs() > 0.0001 || needsSync) {
      if (needsSync) {
        _syncNavigatorKeys();
      }
      setState(() {
        _ratio = targetRatio;
      });
    }
  }

  @override
  void didUpdateWidget(covariant TabletDualPaneShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.desktop != widget.desktop && oldWidget.desktop != null) {
      oldWidget.desktop!.leftController.removeListener(_syncNavigatorKeys);
      oldWidget.desktop!.rightController.removeListener(_syncNavigatorKeys);
      oldWidget.desktop!.removeListener(_onDesktopChanged);
      _effectiveDesktop.addListener(_onDesktopChanged);
      _leftTabController.addListener(_syncNavigatorKeys);
      _rightTabController.addListener(_syncNavigatorKeys);
      _ratio = _effectiveDesktop.splitRatio;
    }
    _syncNavigatorKeys();

    final pageChanged =
        oldWidget.left != widget.left ||
        oldWidget.left.key != widget.left.key ||
        oldWidget.left.runtimeType != widget.left.runtimeType;
    if (!pageChanged) {
      return;
    }

    final navigator = _leftNavigatorKey.currentState;
    if (navigator == null || !navigator.mounted) {
      return;
    }

    if (navigator.canPop()) {
      navigator.popUntil((route) => route.isFirst);
    }
    navigator.pushReplacement(AppPageRoute(builder: (_) => widget.left));
  }

  double _leftWidthForRatio(double totalWidth) {
    return TabletDualPaneShell.calculateLeftWidth(
      totalWidth: totalWidth,
      ratio: _ratio,
      detailSide: TabletDualPaneController.defaultDetailSide,
    );
  }

  void _saveRatioToSettings() {
    _effectiveDesktop.updateSplitRatio(_ratio);
  }

  void _handleDragStart(DragStartDetails details) {
    _lastDragGlobalX = details.globalPosition.dx;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final currentGlobalX = details.globalPosition.dx;
    final deltaX = currentGlobalX - (_lastDragGlobalX ?? currentGlobalX);
    _lastDragGlobalX = currentGlobalX;

    final renderBox = context.findRenderObject() as RenderBox?;
    final totalWidth = (renderBox != null && renderBox.hasSize)
        ? renderBox.size.width
        : MediaQuery.sizeOf(context).width;

    final currentLeftWidth = _leftWidthForRatio(totalWidth);
    final nextRatio = TabletDualPaneShell.resolveRatioFromDrag(
      totalWidth: totalWidth,
      currentLeftWidth: currentLeftWidth,
      deltaX: deltaX,
      detailSide: TabletDualPaneController.defaultDetailSide,
    );
    if ((nextRatio - _ratio).abs() > 0.00001) {
      _effectiveDesktop.updateSplitRatio(nextRatio);
      setState(() => _ratio = nextRatio);
    }
  }

  void _handleDragEnd() {
    _lastDragGlobalX = null;
    _saveRatioToSettings();
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    _lastDragGlobalY = details.globalPosition.dy;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final y = details.globalPosition.dy;
    final deltaY = y - (_lastDragGlobalY ?? y);
    _lastDragGlobalY = y;
    final renderBox = context.findRenderObject() as RenderBox?;
    final totalHeight = (renderBox != null && renderBox.hasSize)
        ? renderBox.size.height
        : MediaQuery.sizeOf(context).height;
    final currentTop = TabletDualPaneShell.calculateLeftWidth(
      totalWidth: totalHeight,
      ratio: _ratioV,
      detailSide: TabletDualPaneController.detailFirst ? 'left' : 'right',
    );
    final next = TabletDualPaneShell.resolveRatioFromDrag(
      totalWidth: totalHeight,
      currentLeftWidth: currentTop,
      deltaX: deltaY,
      detailSide: TabletDualPaneController.detailFirst ? 'left' : 'right',
    );
    if ((next - _ratioV).abs() > 0.00001) {
      setState(() => _ratioV = next);
    }
  }

  void _handleVerticalDragEnd() {
    _lastDragGlobalY = null;
    appdata.settings['dualPaneVerticalRatio'] = _ratioV;
    appdata.saveData(false);
  }

  void _openReaderInNavigator(
    NavigatorState navigator,
    ComicDetails comic, {
    TabProgressSnapshot? snapshot,
    bool initialHistorySyncLocked = false,
    VoidCallback? onMounted,
    bool replaceRoot = false,
  }) {
    App.isTabletDetailActive = true;
    Widget readerWidget = buildStandaloneReader(
      comic: comic,
      snapshot: snapshot,
      initialHistorySyncLocked: initialHistorySyncLocked,
    );

    if (onMounted != null) {
      readerWidget = _TransferMountWrapper(
        onMounted: onMounted,
        child: readerWidget,
      );
    }

    final route = AppPageRoute(builder: (_) => readerWidget);

    final desktopId = _scopeDesktopId;
    TabletDualPaneController.registerPanelReader(
      comic.id,
      comic.sourceKey,
      route,
      desktopId,
    );

    if (replaceRoot) {
      while (navigator.canPop()) {
        navigator.pop();
      }
      navigator.pushReplacement(route).then((_) {
        TabletDualPaneController.unregisterPanelReader(
          comic.id,
          comic.sourceKey,
          route,
          desktopId,
        );
      });
    } else {
      navigator.push(route).then((_) {
        TabletDualPaneController.unregisterPanelReader(
          comic.id,
          comic.sourceKey,
          route,
          desktopId,
        );
      });
    }
  }

  void _openReaderTabInPanel(
    TabPaneController controller,
    ComicDetails comic, {
    TabProgressSnapshot? snapshot,
  }) {
    final tabId = 'reader_${comic.sourceKey}_${comic.id}';
    final existingIdx = controller.tabs.indexWhere((t) => t.id == tabId);
    if (existingIdx >= 0) {
      if (snapshot != null) {
        controller.tabs[existingIdx].progressSnapshot = snapshot;
        controller.tabs[existingIdx].historySyncUnlocked = false;
      }
      controller.selectTab(existingIdx);
      return;
    }

    final sourceName =
        ComicSource.find(comic.sourceKey)?.name ?? comic.sourceKey;
    final readerIntent = TabIntent(
      type: 'reader',
      title: comic.title,
      subtitle: sourceName,
      sourceKey: comic.sourceKey,
      cover: comic.cover,
      params: {
        'cid': comic.id,
        'sourceKey': comic.sourceKey,
        'title': comic.title,
        'cover': comic.cover,
        if (snapshot?.ep != null) 'ep': snapshot!.ep,
        if (snapshot?.page != null) 'page': snapshot!.page,
        if (snapshot?.group != null) 'group': snapshot!.group,
      },
    );

    final readerTab = TabRouter.createTabFromIntent(
      readerIntent,
      tabId: tabId,
      snapshot: snapshot,
      isRestored: snapshot != null,
      hydrateImmediately: true,
      originPane: 'right',
    )!;
    readerTab.cachedComicDetails = comic;

    controller.addTab(readerTab, activate: true);
  }

  void _openComicFromDrop(Object payload, {required bool isLeftPane}) {
    if (payload is TabDragPayload) {
      if (!TabletDualPaneController.tabsEnabled) {
        return;
      }
      final payloadDesktopId =
          payload.desktopId ?? payload.sourceController.desktopId;
      if (payloadDesktopId != _leftTabController.desktopId) {
        return;
      }
      if (TabletDualPaneController.tabletTabMode == 'bothPanes') {
        final targetController = isLeftPane
            ? _leftTabController
            : _rightTabController;
        if (payload.sourceController != targetController) {
          payload.sourceController.moveTabTo(targetController, payload.tab);
        }
        return;
      }

      if (TabletDualPaneController.tabletTabMode == 'listPaneOnly' &&
          !isLeftPane) {
        final tab = payload.tab;
        final sourceController = payload.sourceController;

        // Phase 1: Prepare & Validation
        final nav = _detailNavigatorKey.currentState;
        if (nav == null || !mounted) return;
        if (tab.isHome || !sourceController.tabs.contains(tab)) return;

        tab.captureLatestSnapshot();

        Widget? pageWidget;
        try {
          pageWidget = _buildIndependentPageForTransfer(tab);
        } catch (_) {
          return;
        }
        if (pageWidget == null) return;

        // Phase 2: Root mount confirmation
        bool committed = false;
        void onMountedCommit() {
          if (committed) return;
          committed = true;
          // Phase 3: Commit removal
          final curIdx = sourceController.tabs.indexOf(tab);
          if (curIdx >= 0 && !tab.isClosed) {
            sourceController.closeTab(curIdx, recordClosedHistory: false);
          }
        }

        final wrappedWidget = _TransferMountWrapper(
          onMounted: onMountedCommit,
          child: pageWidget,
        );

        App.isTabletDetailActive = true;
        while (nav.canPop()) {
          nav.pop();
        }
        nav.pushReplacement(AppPageRoute(builder: (_) => wrappedWidget));
        return;
      }
      return;
    }

    if (payload is ComicDetails) {
      if (TabletDualPaneController.tabsEnabled &&
          TabletDualPaneController.tabletTabMode == 'bothPanes') {
        final controller = isLeftPane
            ? _leftTabController
            : _rightTabController;
        _openReaderTabInPanel(controller, payload);
        return;
      }

      final nav = isLeftPane
          ? _leftNavigatorKey.currentState
          : _detailNavigatorKey.currentState;
      if (nav != null) {
        _openReaderInNavigator(nav, payload);
      }
      return;
    }

    if (payload is Comic) {
      final comicPage = ComicPage(
        id: payload.id,
        sourceKey: payload.sourceKey,
        cover: payload.cover,
        title: payload.title,
      );

      if (TabletDualPaneController.tabsEnabled &&
          TabletDualPaneController.tabletTabMode == 'bothPanes') {
        final controller = isLeftPane
            ? _leftTabController
            : _rightTabController;
        final tabId = 'comic_${payload.sourceKey}_${payload.id}';
        final existingIdx = controller.tabs.indexWhere(
          (tab) => tab.id == tabId,
        );
        if (existingIdx >= 0) {
          controller.selectTab(existingIdx);
          return;
        }

        final tabTitle = payload.title.isNotEmpty ? payload.title : 'Comic';
        final sourceName =
            ComicSource.find(payload.sourceKey)?.name ?? payload.sourceKey;
        controller.addTab(
          TabItem(
            id: tabId,
            title: tabTitle,
            subtitle: sourceName,
            cover: payload.cover,
            intent: TabIntent(
              type: 'comic',
              title: tabTitle,
              subtitle: sourceName,
              sourceKey: payload.sourceKey,
              cover: payload.cover,
              params: {
                'id': payload.id,
                'sourceKey': payload.sourceKey,
                'title': payload.title,
                'cover': payload.cover,
              },
            ),
            icon: Icons.menu_book,
            initialWidget: comicPage,
          ),
          activate: true,
        );
        return;
      }

      final nav = isLeftPane
          ? _leftNavigatorKey.currentState
          : _detailNavigatorKey.currentState;
      if (nav != null) {
        nav.push(AppPageRoute(builder: (_) => comicPage));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncLeftHomeTabIfNeeded();
    final scopeDesktopId = _scopeDesktopId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        QuickNavController.instance.setDualPaneActive(
          true,
          desktopId: scopeDesktopId,
        );
        _reportGestureScene();
      }
    });
    const separatorSlotWidth = TabletDualPaneShell.separatorSlotWidth;
    const separatorThickness = 1.0;

    final media =
        MediaQuery.maybeOf(context) ??
        MediaQueryData.fromView(View.of(context));
    final totalWidth = media.size.width;
    final totalHeight = media.size.height;

    final safeLeftWidth = _leftWidthForRatio(totalWidth);
    final maxBudget = totalWidth > separatorSlotWidth
        ? totalWidth - separatorSlotWidth
        : totalWidth;
    final paneWidthBudget = (totalWidth - separatorSlotWidth).clamp(
      0.0,
      maxBudget,
    );
    final rightWidth = (paneWidthBudget - safeLeftWidth).clamp(
      0.0,
      paneWidthBudget,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // G-2: report the divider in whole-window coordinates so a
        // left sidebar offset does not skew pane-side determination.
        double? splitXNorm;
        if (totalWidth > 0) {
          final box = context.findRenderObject() as RenderBox?;
          if (box != null && box.hasSize && box.size.width > 0) {
            // Actual pane widths derive from the container width
            // (layout delegate constraints), not MediaQuery width:
            // the sidebar narrows the container without overriding
            // MediaQuery.size. Numerator uses the real left width;
            // denominator is the whole-window width, matching
            // FloatingGestureLayer centerNormX coordinates.
            final actualLeftWidth = _leftWidthForRatio(box.size.width);
            final viewWidth = MediaQueryData.fromView(
              View.of(context),
            ).size.width;
            splitXNorm =
                box
                    .localToGlobal(
                      Offset(actualLeftWidth + separatorSlotWidth / 2, 0),
                    )
                    .dx /
                (viewWidth > 0 ? viewWidth : totalWidth);
          } else {
            splitXNorm = (safeLeftWidth + separatorSlotWidth / 2) / totalWidth;
          }
        }
        GestureButtonsController.instance.reportPaneLayout(
          dualPane: true,
          splitXNorm: splitXNorm,
        );
      }
    });

    final isVertical = dualPaneIsVertical(
      TabletDualPaneController.layoutMode,
      totalWidth,
      totalHeight,
    );
    Widget dividerHandle({
      required Key key,
      required Set<PointerDeviceKind> devices,
    }) {
      return GestureDetector(
        key: key,
        behavior: HitTestBehavior.translucent,
        supportedDevices: devices,
        onHorizontalDragStart: isVertical ? null : _handleDragStart,
        onHorizontalDragUpdate: isVertical ? null : _handleDragUpdate,
        onHorizontalDragEnd: isVertical ? null : (_) => _handleDragEnd(),
        onHorizontalDragCancel: isVertical ? null : _handleDragEnd,
        onVerticalDragStart: isVertical ? _handleVerticalDragStart : null,
        onVerticalDragUpdate: isVertical ? _handleVerticalDragUpdate : null,
        onVerticalDragEnd: isVertical ? (_) => _handleVerticalDragEnd() : null,
        onVerticalDragCancel: isVertical ? _handleVerticalDragEnd : null,
        child: const SizedBox.expand(),
      );
    }

    final safeTopHeight = TabletDualPaneShell.calculateLeftWidth(
      totalWidth: totalHeight,
      ratio: _ratioV,
      detailSide: TabletDualPaneController.detailFirst ? 'left' : 'right',
    );
    final bottomHeight = (totalHeight - separatorSlotWidth - safeTopHeight)
        .clamp(0.0, totalHeight);
    final leftMedia = media.copyWith(
      size: isVertical
          ? Size(totalWidth, safeTopHeight.clamp(0.0, totalHeight))
          : Size(safeLeftWidth.clamp(0.0, totalWidth), totalHeight),
      padding: isVertical
          ? media.padding.copyWith(bottom: 0)
          : media.padding.copyWith(right: 0),
      viewPadding: isVertical
          ? media.viewPadding.copyWith(bottom: 0)
          : media.viewPadding.copyWith(right: 0),
      viewInsets: media.viewInsets,
      systemGestureInsets: media.systemGestureInsets,
    );
    final rightMedia = media.copyWith(
      size: isVertical
          ? Size(totalWidth, bottomHeight)
          : Size(rightWidth.clamp(0.0, totalWidth), totalHeight),
      // Second pane is not at the screen edge: inheriting the top/left
      // safe-area inset left a large blank strip above its tab bar.
      padding: isVertical
          ? media.padding.copyWith(top: 0)
          : media.padding.copyWith(left: 0),
      viewPadding: isVertical
          ? media.viewPadding.copyWith(top: 0)
          : media.viewPadding.copyWith(left: 0),
      viewInsets: media.viewInsets,
      systemGestureInsets: media.systemGestureInsets,
    );

    final tabsEnabled = TabletDualPaneController.tabsEnabled;
    final tabMode = TabletDualPaneController.tabletTabMode;

    Widget leftContent;
    if (tabsEnabled) {
      leftContent = TabPaneWidget(
        paneSide: 'left',
        controller: _leftTabController,
        showTabBar: true,
        allowCrossPaneDrag: true,
        acceptCrossPaneDrop: tabMode == 'bothPanes',
        reserveWindowButtons: false,
      );
    } else {
      leftContent = Navigator(
        key: _leftNavigatorKey,
        onGenerateRoute: (settings) =>
            AppPageRoute(builder: (_) => widget.left),
      );
    }

    Widget rightContent;
    if (tabsEnabled && tabMode == 'bothPanes') {
      final useLauncherRightPlaceholder =
          _shouldUseRightPlaceholderFromWidget();
      rightContent = TabPaneWidget(
        paneSide: 'right',
        controller: _rightTabController,
        showTabBar: true,
        allowCrossPaneDrag: true,
        reserveWindowButtons: true,
        placeholderWidget: useLauncherRightPlaceholder
            ? widget.right!
            : const TabletDetailPlaceholder(),
      );
    } else {
      var isFrameVisible = true;
      try {
        isFrameVisible = !WindowFrame.of(context).isWindowFrameHidden;
      } catch (_) {}
      final isDesktopTitleBarMode =
          (App.isLinux || App.isWindows) && isFrameVisible;

      final rawRightNavigator = Navigator(
        key: _detailNavigatorKey,
        onGenerateRoute: (settings) => AppPageRoute(
          builder: (_) => widget.right ?? const TabletDetailPlaceholder(),
        ),
      );

      if (tabsEnabled && tabMode == 'listPaneOnly' && isDesktopTitleBarMode) {
        final topInset = MediaQuery.of(context).padding.top;
        final barHeight = topInset > 0 ? topInset : 36.0;
        rightContent = Column(
          children: [
            Container(
              height: barHeight,
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Row(
                children: const [
                  Expanded(child: DragToMoveArea(child: SizedBox.expand())),
                  SizedBox(width: kWindowButtonsWidth),
                ],
              ),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: rawRightNavigator,
              ),
            ),
          ],
        );
      } else {
        rightContent = rawRightNavigator;
      }
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!_isActiveDesktopShell) return;
        if (!didPop) {
          if (App.contentNavigatorKey?.currentState?.canPop() ?? false) {
            App.contentNavigatorKey!.currentState!.pop();
            return;
          }
          if (App.tabletDetailNavigatorKey?.currentState?.canPop() ?? false) {
            App.tabletDetailNavigatorKey!.currentState!.pop();
            return;
          }
          final tabMode = TabletDualPaneController.tabletTabMode;
          if (tabMode == 'listPaneOnly' &&
              App.isTabletDetailActive &&
              App.tabletDetailNavigatorKey?.currentState != null) {
            // Right workspace at root in listPaneOnly: consume back event, do not pop mainNavigatorKey
            return;
          }
          if (App.mainNavigatorKey?.currentState?.canPop() ?? false) {
            App.mainNavigatorKey!.currentState!.pop();
            return;
          }
        }
      },
      child: CustomMultiChildLayout(
        delegate: _TabletDualPaneLayoutDelegate(
          ratio: isVertical ? _ratioV : _ratio,
          detailSide: TabletDualPaneController.detailFirst ? 'left' : 'right',
          vertical: isVertical,
        ),
        children: [
          LayoutId(
            id: _TabletPaneLayoutSlot.left,
            child: MediaQuery(
              data: leftMedia,
              child: DragTarget<Object>(
                onWillAcceptWithDetails: (details) {
                  final data = details.data;
                  // Gesture pair drops on a panel must float, not be
                  // swallowed as a comic drop.
                  if (data == gesturePairDragData) return false;
                  if (data is TabDragPayload) {
                    if (!tabsEnabled || tabMode != 'bothPanes') {
                      return false;
                    }
                    final payloadDesktopId =
                        data.desktopId ?? data.sourceController.desktopId;
                    if (payloadDesktopId != _leftTabController.desktopId) {
                      return false;
                    }
                    return data.sourceController != _leftTabController;
                  }
                  return true;
                },
                onAcceptWithDetails: (details) {
                  _openComicFromDrop(details.data, isLeftPane: true);
                },
                builder: (context, candidateData, rejectedData) {
                  final isHovered = candidateData.isNotEmpty;
                  return Container(
                    decoration: isHovered
                        ? BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2.0,
                            ),
                          )
                        : null,
                    child: PaneScope(
                      pane: QuickNavPane.left,
                      vertical: isVertical,
                      // Hover does not activate; pointer down does.
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) =>
                            QuickNavController.instance.setActivePane(
                              QuickNavPane.left,
                              desktopId: scopeDesktopId,
                            ),
                        onPointerSignal: (event) {
                          if (event is PointerScrollEvent) {
                            QuickNavController.instance.setActivePane(
                              QuickNavPane.left,
                              desktopId: scopeDesktopId,
                            );
                          }
                        },
                        child: leftContent,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          LayoutId(
            id: _TabletPaneLayoutSlot.separator,
            child: Center(
              child: Container(
                width: isVertical ? double.infinity : separatorThickness,
                height: isVertical ? separatorThickness : double.infinity,
                color: Theme.of(context).dividerColor,
              ),
            ),
          ),
          LayoutId(
            id: _TabletPaneLayoutSlot.right,
            child: MediaQuery(
              data: rightMedia,
              child: DragTarget<Object>(
                onWillAcceptWithDetails: (details) {
                  final data = details.data;
                  // Gesture pair drops on a panel must float, not be
                  // swallowed as a comic drop.
                  if (data == gesturePairDragData) return false;
                  if (data is TabDragPayload) {
                    if (!tabsEnabled) {
                      return false;
                    }
                    final payloadDesktopId =
                        data.desktopId ?? data.sourceController.desktopId;
                    if (payloadDesktopId != _rightTabController.desktopId) {
                      return false;
                    }
                    if (tabMode == 'bothPanes') {
                      return data.sourceController != _rightTabController;
                    }
                    if (tabMode == 'listPaneOnly') {
                      if (data.tab.isHome) return false;
                      return data.sourceController == _leftTabController;
                    }
                    return false;
                  }
                  return true;
                },
                onAcceptWithDetails: (details) {
                  _openComicFromDrop(details.data, isLeftPane: false);
                },
                builder: (context, candidateData, rejectedData) {
                  final isHovered = candidateData.isNotEmpty;
                  return Container(
                    decoration: isHovered
                        ? BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2.0,
                            ),
                          )
                        : null,
                    child: PaneScope(
                      pane: QuickNavPane.right,
                      vertical: isVertical,
                      // Hover does not activate; pointer down does.
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) =>
                            QuickNavController.instance.setActivePane(
                              QuickNavPane.right,
                              desktopId: scopeDesktopId,
                            ),
                        onPointerSignal: (event) {
                          if (event is PointerScrollEvent) {
                            QuickNavController.instance.setActivePane(
                              QuickNavPane.right,
                              desktopId: scopeDesktopId,
                            );
                          }
                        },
                        child: rightContent,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          LayoutId(
            id: _TabletPaneLayoutSlot.handle,
            child: dividerHandle(
              key: const ValueKey('dual-pane-divider-touch-handle'),
              devices: TabletDualPaneShell.touchDividerDevices,
            ),
          ),
          LayoutId(
            id: _TabletPaneLayoutSlot.handleMouse,
            child: MouseRegion(
              cursor: isVertical
                  ? SystemMouseCursors.resizeRow
                  : SystemMouseCursors.resizeColumn,
              child: dividerHandle(
                key: const ValueKey('dual-pane-divider-mouse-handle'),
                devices: TabletDualPaneShell.mouseDividerDevices,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _TabletPaneLayoutSlot { left, separator, right, handle, handleMouse }

class _TabletDualPaneLayoutDelegate extends MultiChildLayoutDelegate {
  final double ratio;
  final String detailSide;
  final bool vertical;

  _TabletDualPaneLayoutDelegate({
    required this.ratio,
    required this.detailSide,
    this.vertical = false,
  });

  @override
  Size getSize(BoxConstraints constraints) {
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : (constraints.minWidth > 0 ? constraints.minWidth : 0.0);
    final height = constraints.hasBoundedHeight
        ? constraints.maxHeight
        : (constraints.minHeight > 0 ? constraints.minHeight : 0.0);
    return Size(width, height);
  }

  @override
  void performLayout(Size size) {
    final totalWidth = size.width;
    final totalHeight = size.height;

    if (totalWidth <= 0 || totalHeight <= 0) {
      for (final slot in _TabletPaneLayoutSlot.values) {
        if (hasChild(slot)) {
          layoutChild(slot, BoxConstraints.tight(Size.zero));
          positionChild(slot, Offset.zero);
        }
      }
      return;
    }

    const separatorSlotWidth = TabletDualPaneShell.separatorSlotWidth;
    const touchHitWidth = TabletDualPaneShell.touchHitWidth;

    if (vertical) {
      final topHeight = TabletDualPaneShell.calculateLeftWidth(
        totalWidth: totalHeight,
        ratio: ratio,
        detailSide: detailSide,
      ).clamp(0.0, totalHeight);
      final sepH = separatorSlotWidth.clamp(
        0.0,
        (totalHeight - topHeight).clamp(0.0, totalHeight),
      );
      final bottomHeight = (totalHeight - topHeight - sepH).clamp(
        0.0,
        totalHeight,
      );
      if (hasChild(_TabletPaneLayoutSlot.left)) {
        layoutChild(
          _TabletPaneLayoutSlot.left,
          BoxConstraints.tightFor(width: totalWidth, height: topHeight),
        );
        positionChild(_TabletPaneLayoutSlot.left, Offset.zero);
      }
      if (hasChild(_TabletPaneLayoutSlot.separator)) {
        layoutChild(
          _TabletPaneLayoutSlot.separator,
          BoxConstraints.tightFor(width: totalWidth, height: sepH),
        );
        positionChild(_TabletPaneLayoutSlot.separator, Offset(0, topHeight));
      }
      if (hasChild(_TabletPaneLayoutSlot.right)) {
        layoutChild(
          _TabletPaneLayoutSlot.right,
          BoxConstraints.tightFor(width: totalWidth, height: bottomHeight),
        );
        positionChild(_TabletPaneLayoutSlot.right, Offset(0, topHeight + sepH));
      }
      if (hasChild(_TabletPaneLayoutSlot.handle)) {
        final hit = touchHitWidth.clamp(0.0, totalHeight);
        final top = (topHeight + sepH / 2 - hit / 2).clamp(
          0.0,
          totalHeight > hit ? totalHeight - hit : 0.0,
        );
        layoutChild(
          _TabletPaneLayoutSlot.handle,
          BoxConstraints.tightFor(width: totalWidth, height: hit),
        );
        positionChild(_TabletPaneLayoutSlot.handle, Offset(0, top));
      }
      if (hasChild(_TabletPaneLayoutSlot.handleMouse)) {
        // Mouse: narrow handle only, enlarged area disabled so it
        // does not cover pane scrollbars.
        final hit = separatorSlotWidth.clamp(0.0, totalHeight);
        final top = (topHeight + sepH / 2 - hit / 2).clamp(
          0.0,
          totalHeight > hit ? totalHeight - hit : 0.0,
        );
        layoutChild(
          _TabletPaneLayoutSlot.handleMouse,
          BoxConstraints.tightFor(width: totalWidth, height: hit),
        );
        positionChild(_TabletPaneLayoutSlot.handleMouse, Offset(0, top));
      }
      return;
    }

    final safeLeftWidth = TabletDualPaneShell.calculateLeftWidth(
      totalWidth: totalWidth,
      ratio: ratio,
      detailSide: detailSide,
    ).clamp(0.0, totalWidth);

    final safeSeparatorWidth = separatorSlotWidth.clamp(
      0.0,
      (totalWidth - safeLeftWidth).clamp(0.0, totalWidth),
    );
    final rightWidth = (totalWidth - safeLeftWidth - safeSeparatorWidth).clamp(
      0.0,
      totalWidth,
    );

    // 1. Left pane
    if (hasChild(_TabletPaneLayoutSlot.left)) {
      layoutChild(
        _TabletPaneLayoutSlot.left,
        BoxConstraints.tightFor(width: safeLeftWidth, height: totalHeight),
      );
      positionChild(_TabletPaneLayoutSlot.left, Offset.zero);
    }

    // 2. Separator line slot
    if (hasChild(_TabletPaneLayoutSlot.separator)) {
      layoutChild(
        _TabletPaneLayoutSlot.separator,
        BoxConstraints.tightFor(width: safeSeparatorWidth, height: totalHeight),
      );
      positionChild(
        _TabletPaneLayoutSlot.separator,
        Offset(safeLeftWidth, 0.0),
      );
    }

    // 3. Right pane
    if (hasChild(_TabletPaneLayoutSlot.right)) {
      layoutChild(
        _TabletPaneLayoutSlot.right,
        BoxConstraints.tightFor(width: rightWidth, height: totalHeight),
      );
      positionChild(
        _TabletPaneLayoutSlot.right,
        Offset(safeLeftWidth + safeSeparatorWidth, 0.0),
      );
    }

    // 4. Hit-test drag handle (centered over separatorSlotWidth)
    if (hasChild(_TabletPaneLayoutSlot.handle)) {
      final safeTouchHitWidth = touchHitWidth.clamp(0.0, totalWidth);
      final handleLeft =
          (safeLeftWidth + safeSeparatorWidth / 2 - safeTouchHitWidth / 2)
              .clamp(
                0.0,
                totalWidth > safeTouchHitWidth
                    ? totalWidth - safeTouchHitWidth
                    : 0.0,
              );
      layoutChild(
        _TabletPaneLayoutSlot.handle,
        BoxConstraints.tightFor(width: safeTouchHitWidth, height: totalHeight),
      );
      positionChild(_TabletPaneLayoutSlot.handle, Offset(handleLeft, 0.0));
    }
    if (hasChild(_TabletPaneLayoutSlot.handleMouse)) {
      final hit = separatorSlotWidth.clamp(0.0, totalWidth);
      final handleLeft = (safeLeftWidth + safeSeparatorWidth / 2 - hit / 2)
          .clamp(0.0, totalWidth > hit ? totalWidth - hit : 0.0);
      layoutChild(
        _TabletPaneLayoutSlot.handleMouse,
        BoxConstraints.tightFor(width: hit, height: totalHeight),
      );
      positionChild(_TabletPaneLayoutSlot.handleMouse, Offset(handleLeft, 0.0));
    }
  }

  @override
  bool shouldRelayout(covariant _TabletDualPaneLayoutDelegate oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.detailSide != detailSide ||
        oldDelegate.vertical != vertical;
  }
}

class TabletDetailPlaceholder extends StatelessWidget {
  const TabletDetailPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.article_outlined, size: 52, color: colors.outline),
              const SizedBox(height: 12),
              Text(
                'Select a comic',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Choose a comic from the list pane to preview details.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransferMountWrapper extends StatefulWidget {
  const _TransferMountWrapper({required this.onMounted, required this.child});

  final VoidCallback onMounted;
  final Widget child;

  @override
  State<_TransferMountWrapper> createState() => _TransferMountWrapperState();
}

class _TransferMountWrapperState extends State<_TransferMountWrapper> {
  bool _didNotify = false;

  @override
  void initState() {
    super.initState();
    if (!_didNotify) {
      _didNotify = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onMounted();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

Widget buildStandaloneReader({
  required ComicDetails comic,
  TabProgressSnapshot? snapshot,
  bool initialHistorySyncLocked = false,
}) {
  final history = HistoryManager().find(comic.id, comic.comicType);

  final targetEp =
      snapshot?.ep ??
      (history != null && history.ep > 0 ? history.ep : null) ??
      1;
  final targetPage =
      snapshot?.page ??
      (history != null && history.page > 0 ? history.page : null) ??
      1;
  final targetGroup =
      snapshot?.group ??
      (history != null && history.group != null && history.group! > 0
          ? history.group
          : null);

  History useHistory;
  if (history != null) {
    useHistory = HistoryManager.upgradeHistoryFromModel(history, comic);
    if (snapshot != null) {
      useHistory.ep = targetEp;
      useHistory.page = targetPage;
      if (targetGroup != null) {
        useHistory.group = targetGroup;
      }
    }
    if (!initialHistorySyncLocked && useHistory.title != history.title) {
      HistoryManager().addHistory(useHistory);
    }
  } else {
    useHistory = History.fromModel(
      model: comic,
      ep: targetEp,
      page: targetPage,
      group: targetGroup,
    );
  }

  return Reader(
    type: comic.comicType,
    cid: comic.id,
    name: comic.title,
    chapters: comic.chapters,
    initialChapter: targetEp,
    initialPage: targetPage,
    initialChapterGroup: targetGroup,
    history: useHistory,
    author: comic.findAuthor() ?? '',
    tags: comic.plainTags,
    tagsMap: comic.tags,
    initialHistorySyncLocked: initialHistorySyncLocked,
  );
}

class _StandaloneReaderHost extends StatefulWidget {
  const _StandaloneReaderHost({
    required this.cid,
    required this.sourceKey,
    required this.title,
    this.cover,
    this.initialComic,
    this.snapshot,
    this.initialHistorySyncLocked = false,
  });

  final String cid;
  final String sourceKey;
  final String title;
  final String? cover;
  final ComicDetails? initialComic;
  final TabProgressSnapshot? snapshot;
  final bool initialHistorySyncLocked;

  @override
  State<_StandaloneReaderHost> createState() => _StandaloneReaderHostState();
}

class _StandaloneReaderHostState extends State<_StandaloneReaderHost> {
  ComicDetails? _comic;
  bool _isLoading = false;
  String? _errorMessage;
  String? _desktopId;
  bool _panelRegistered = false;

  @override
  void initState() {
    super.initState();
    _comic = widget.initialComic;
    if (_comic == null) {
      _loadComic();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextDesktopId = DesktopScope.maybeOf(context);
    if (!_panelRegistered) {
      _desktopId = nextDesktopId;
      _panelRegistered = true;
      TabletDualPaneController.registerPanelReader(
        widget.cid,
        widget.sourceKey,
        this,
        _desktopId,
      );
    } else if (_desktopId != nextDesktopId) {
      TabletDualPaneController.unregisterPanelReader(
        widget.cid,
        widget.sourceKey,
        this,
        _desktopId,
      );
      _desktopId = nextDesktopId;
      TabletDualPaneController.registerPanelReader(
        widget.cid,
        widget.sourceKey,
        this,
        _desktopId,
      );
    }
  }

  @override
  void didUpdateWidget(covariant _StandaloneReaderHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cid != widget.cid ||
        oldWidget.sourceKey != widget.sourceKey) {
      if (_panelRegistered) {
        TabletDualPaneController.unregisterPanelReader(
          oldWidget.cid,
          oldWidget.sourceKey,
          this,
          _desktopId,
        );
      }
      _panelRegistered = true;
      TabletDualPaneController.registerPanelReader(
        widget.cid,
        widget.sourceKey,
        this,
        _desktopId,
      );
    }
  }

  void _loadComic() {
    final source = ComicSource.find(widget.sourceKey);
    if (source == null || source.loadComicInfo == null) {
      setState(() {
        _errorMessage = 'Source not found: ${widget.sourceKey}';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    source.loadComicInfo!(widget.cid)
        .then((res) {
          if (!mounted) return;
          if (res.success) {
            setState(() {
              _comic = res.data;
              _isLoading = false;
            });
          } else {
            setState(() {
              _errorMessage =
                  res.errorMessage ?? 'Failed to load comic details';
              _isLoading = false;
            });
          }
        })
        .catchError((e) {
          if (!mounted) return;
          setState(() {
            _errorMessage = e.toString();
            _isLoading = false;
          });
        });
  }

  @override
  void dispose() {
    if (_panelRegistered) {
      TabletDualPaneController.unregisterPanelReader(
        widget.cid,
        widget.sourceKey,
        this,
        _desktopId,
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_comic != null) {
      return buildStandaloneReader(
        comic: _comic!,
        snapshot: widget.snapshot,
        initialHistorySyncLocked: widget.initialHistorySyncLocked,
      );
    }
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_errorMessage ?? 'Failed to load comic'),
            const SizedBox(height: 12),
            FilledButton(onPressed: _loadComic, child: Text('Retry'.tl)),
          ],
        ),
      ),
    );
  }
}

Widget? _buildIndependentPageForTransfer(TabItem tab) {
  if (tab.isHome) return null;
  final intent = tab.intent;
  final type =
      intent?.type ??
      (tab.id.startsWith('comic_')
          ? 'comic'
          : tab.id.startsWith('reader_')
          ? 'reader'
          : '');

  if (type == 'comic') {
    final details = tab.cachedComicDetails;
    final id =
        details?.id ??
        intent?.params['id']?.toString() ??
        intent?.params['cid']?.toString();
    final sourceKey =
        details?.sourceKey ??
        intent?.sourceKey ??
        intent?.params['sourceKey']?.toString() ??
        intent?.params['source']?.toString();
    if (id == null || id.isEmpty || sourceKey == null || sourceKey.isEmpty) {
      return null;
    }
    final title =
        details?.title ??
        (intent != null && intent.title.isNotEmpty ? intent.title : tab.title);
    final cover = details?.cover ?? intent?.cover ?? tab.cover;
    final heroID = (intent?.params['heroID'] as num?)?.toInt();
    return ComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
    );
  }

  if (type == 'reader') {
    final details = tab.cachedComicDetails;
    final cid =
        details?.id ??
        intent?.params['cid']?.toString() ??
        intent?.params['id']?.toString() ??
        (tab.id.startsWith('reader_')
            ? tab.id.split('_').sublist(2).join('_')
            : null);
    final sourceKey =
        details?.sourceKey ??
        intent?.sourceKey ??
        intent?.params['sourceKey']?.toString() ??
        intent?.params['source']?.toString() ??
        (tab.id.startsWith('reader_') ? tab.id.split('_')[1] : null);
    if (cid == null || cid.isEmpty || sourceKey == null || sourceKey.isEmpty) {
      return null;
    }
    final title =
        details?.title ??
        (intent != null && intent.title.isNotEmpty ? intent.title : tab.title);
    final cover = details?.cover ?? intent?.cover ?? tab.cover;
    return _StandaloneReaderHost(
      cid: cid,
      sourceKey: sourceKey,
      title: title,
      cover: cover,
      initialComic: details,
      snapshot: tab.progressSnapshot,
      initialHistorySyncLocked: !tab.historySyncUnlocked,
    );
  }

  if (type == 'search') {
    final text =
        intent?.params['text']?.toString() ??
        (intent != null && intent.title.isNotEmpty ? intent.title : tab.title);
    final sourceKey =
        intent?.sourceKey ?? intent?.params['sourceKey']?.toString() ?? '';
    final rawOptions = intent?.params['options'];
    final List<String> options = (rawOptions is List)
        ? rawOptions.map((e) => e.toString()).toList()
        : <String>[];
    if (text.isEmpty && tab.title.isEmpty) return null;
    return SearchResultPage(
      text: text.isNotEmpty ? text : tab.title,
      sourceKey: sourceKey,
      options: options,
    );
  }

  if (type == 'agg_search') {
    if (appdata.settings['searchSources'] is! List) return null;
    final keyword =
        intent?.params['keyword']?.toString() ??
        (intent != null && intent.title.isNotEmpty ? intent.title : tab.title);
    if (keyword.isEmpty) return null;
    return AggregatedSearchPage(keyword: keyword);
  }

  if (type == 'category') {
    final categoryKey = intent?.params['categoryKey']?.toString() ?? '';
    final category =
        intent?.params['category']?.toString() ??
        (intent != null && intent.title.isNotEmpty ? intent.title : tab.title);
    final sourceKey =
        intent?.sourceKey ?? intent?.params['sourceKey']?.toString() ?? '';
    final rawOptions = intent?.params['options'];
    final List<String> options = (rawOptions is List)
        ? rawOptions.map((e) => e.toString()).toList()
        : <String>[];
    final param = intent?.params['param']?.toString();
    return CategoryComicsPage(
      categoryKey: categoryKey,
      category: category,
      options: options,
      param: param,
      sourceKey: sourceKey,
    );
  }

  if (type == 'nav_page') {
    final pageName = intent?.params['page']?.toString() ?? tab.id;
    if (pageName == 'search_page' ||
        pageName == 'Search' ||
        pageName == 'search') {
      return const SearchPage();
    }
    if (pageName == 'settings_page' ||
        pageName == 'Settings' ||
        pageName == 'settings') {
      return const SettingsPage();
    }
    final navIndex = (intent?.params['navIndex'] as num?)?.toInt();
    switch (navIndex) {
      case 1:
        return const FavoritesPage(key: PageStorageKey('favorites'));
      case 2:
        return const RecordsHubPage(key: PageStorageKey('records_hub'));
      case 3:
        return const ExplorePage(key: PageStorageKey('explore'));
      case 4:
        return const CategoriesPage(key: PageStorageKey('categories'));
      default:
        return null;
    }
  }

  return null;
}
