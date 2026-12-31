import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_state_record.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/tab_system.dart';

/// Inherited scope exposing the enclosing [DesktopInstance.desktopId] to
/// descendant pages, PaneScopes, TabPaneWidgets, and Reader/Comic hosts.
class DesktopScope extends InheritedWidget {
  const DesktopScope({
    super.key,
    required this.desktopId,
    required super.child,
  });

  final String desktopId;

  static String? maybeOf(BuildContext context) {
    final widget = context.getInheritedWidgetOfExactType<DesktopScope>();
    return widget?.desktopId;
  }

  @override
  bool updateShouldNotify(covariant DesktopScope oldWidget) =>
      oldWidget.desktopId != desktopId;
}

/// Owns the complete in-memory workspace state for a single desktop.
///
/// UI shells ([MainPage], [TabletDualPaneShell]) render from a [DesktopInstance]
/// without owning tab controllers or migrating/destroying right-pane state on
/// collapse.
class DesktopInstance extends ChangeNotifier {
  DesktopInstance({
    required this.desktopId,
    required String name,
    double? splitRatio,
    TabPaneController? leftController,
    TabPaneController? rightController,
    int? navIndex,
    this.lastLeftActiveTabId,
    this.lastRightActiveTabId,
    bool hasMounted = false,
  }) : _name = name,
       _splitRatio = _clampRatio(splitRatio ?? _readDefaultRatioFromSettings()),
       _navIndex =
           navIndex ??
           (int.tryParse(appdata.settings['initialPage'].toString()) ?? 0),
       _hasMounted = hasMounted {
    this.leftController =
        leftController ??
        TabPaneController(
          name: 'left',
          desktopId: desktopId,
          initialTabs: [
            TabItem(
              id: 'left_home',
              title: 'Home',
              icon: Icons.home,
              intent: const TabIntent(type: 'home', title: 'Home'),
              isHydrated: true,
              desktopId: desktopId,
            ),
          ],
        );
    this.leftController.desktopId = desktopId;
    for (final tab in this.leftController.tabs) {
      tab.desktopId = desktopId;
    }

    this.rightController =
        rightController ??
        TabPaneController(name: 'right', desktopId: desktopId, initialTabs: []);
    this.rightController.desktopId = desktopId;
    for (final tab in this.rightController.tabs) {
      tab.desktopId = desktopId;
    }
  }

  static double get defaultSplitRatio =>
      _clampRatio(_readDefaultRatioFromSettings());

  static double _readDefaultRatioFromSettings() {
    final raw = appdata.settings['tabletDualPaneRatio'];
    if (raw is num) {
      return raw.toDouble();
    }
    return 0.42;
  }

  static double _clampRatio(double ratio) => ratio.clamp(0.01, 0.99);

  final String desktopId;

  String _name;
  String get name => _name;
  set name(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == _name) return;
    _name = trimmed;
    notifyListeners();
  }

  double _splitRatio;
  double get splitRatio => _splitRatio;

  void updateSplitRatio(double ratio) {
    final clamped = _clampRatio(ratio);
    if ((clamped - _splitRatio).abs() <= 0.00001) return;
    _splitRatio = clamped;
    notifyListeners();
  }

  late final TabPaneController leftController;
  late final TabPaneController rightController;

  final PageStorageBucket pageStorageBucket = PageStorageBucket();
  final HeroController heroController =
      MaterialApp.createMaterialHeroController();

  GlobalKey<NavigatorState> _shellNavigatorKey = GlobalKey<NavigatorState>();
  GlobalKey<NavigatorState> get shellNavigatorKey => _shellNavigatorKey;

  GlobalKey<NavigatorState> _dualLeftNavigatorKey = GlobalKey<NavigatorState>();
  GlobalKey<NavigatorState> get dualLeftNavigatorKey => _dualLeftNavigatorKey;

  GlobalKey<NavigatorState> _dualDetailNavigatorKey =
      GlobalKey<NavigatorState>();
  GlobalKey<NavigatorState> get dualDetailNavigatorKey =>
      _dualDetailNavigatorKey;

  /// Rotates navigator keys when the outer shell unmounts completely so a
  /// fresh mount gets fresh [NavigatorState]s without reusing stale states.
  void resetNavigatorKeysOnShellUnmount() {
    _shellNavigatorKey = GlobalKey<NavigatorState>();
    _dualLeftNavigatorKey = GlobalKey<NavigatorState>();
    _dualDetailNavigatorKey = GlobalKey<NavigatorState>();
  }

  int _navIndex;
  int get navIndex => _navIndex;

  void updateNavIndex(int index) {
    if (index == _navIndex) return;
    _navIndex = index;
    notifyListeners();
  }

  String? lastLeftActiveTabId;
  String? lastRightActiveTabId;

  /// Captures a serializable [DesktopStateRecord] from this desktop without
  /// mounting or hydrating unmounted desktops or folded right panes.
  DesktopStateRecord toStateRecord({bool captureMountedSnapshots = true}) {
    if (captureMountedSnapshots) {
      for (final ctrl in [leftController, rightController]) {
        final active = ctrl.activeTab;
        if (active != null && active.hasSnapshotCapture) {
          active.captureLatestSnapshot(notify: false);
        }
        for (final tab in ctrl.tabs) {
          if (!identical(tab, active) && tab.hasSnapshotCapture) {
            tab.captureLatestSnapshot(notify: false);
          }
        }
      }
    }

    final leftPane =
        TabSessionManager.instance.dumpPaneSession(leftController) ??
        TabPaneSessionData(
          paneName: 'left',
          activeIndex: 0,
          isHomeActive: true,
          tabs: const [],
        );
    final rightPane =
        TabSessionManager.instance.dumpPaneSession(rightController) ??
        TabPaneSessionData(
          paneName: 'right',
          activeIndex: 0,
          isHomeActive: false,
          tabs: const [],
        );

    return DesktopStateRecord(
      desktopId: desktopId,
      name: name,
      splitRatio: splitRatio,
      navIndex: _navIndex,
      leftPane: leftPane,
      rightPane: rightPane,
    );
  }

  bool _hasMounted;
  bool get hasMounted => _hasMounted;
  void markMounted() {
    if (!_hasMounted) {
      _hasMounted = true;
    }
  }

  bool isClosed = false;
  bool _resourcesDisposed = false;

  // Desktop-scoped panel reader tracking (prevents cross-desktop bleed).
  final Set<String> panelReaderKeys = <String>{};
  final Map<String, Set<Object>> panelReaderTokens = <String, Set<Object>>{};
  final ValueNotifier<Set<String>> activePanelReaderKeys =
      ValueNotifier<Set<String>>({});
  bool pendingPanelReaderNotify = false;

  final List<TabItem> _releasedTabs = <TabItem>[];

  void releaseExclusiveTabsAndTracking() {
    isClosed = true;
    for (final ctrl in [leftController, rightController]) {
      ctrl.closeOverview();
      final snapshotTabs = List<TabItem>.from(ctrl.tabs);
      _releasedTabs.addAll(snapshotTabs);
      ctrl.tabs.clear();
      ctrl.activeIndex = 0;
      for (final tab in snapshotTabs) {
        tab.isClosed = true;
        try {
          tab.onClosed?.call();
        } catch (_) {}
      }
    }
    panelReaderKeys.clear();
    panelReaderTokens.clear();
    pendingPanelReaderNotify = false;
    activePanelReaderKeys.value = <String>{};
  }

  void disposeOwnedNotifiers() {
    if (_resourcesDisposed) return;
    _resourcesDisposed = true;
    for (final tab in _releasedTabs) {
      try {
        tab.focusScopeNode.dispose();
      } catch (_) {}
      try {
        tab.toolbarOpen.dispose();
      } catch (_) {}
    }
    _releasedTabs.clear();
    for (final ctrl in [leftController, rightController]) {
      for (final tab in ctrl.tabs) {
        try {
          tab.focusScopeNode.dispose();
        } catch (_) {}
        try {
          tab.toolbarOpen.dispose();
        } catch (_) {}
      }
      ctrl.dispose();
    }
    activePanelReaderKeys.dispose();
    super.dispose();
  }
}

typedef DesktopBeforeCloseCallback =
    Future<bool> Function(DesktopInstance desktop);

enum DesktopCloseStatus {
  closed,
  aborted,
  alreadyClosing,
  notFound,
  snapshotFailed,
}

class DesktopCloseResult {
  const DesktopCloseResult({required this.status, this.snapshot, this.error});

  final DesktopCloseStatus status;
  final DesktopCloseSnapshot? snapshot;
  final Object? error;

  bool get success => status == DesktopCloseStatus.closed;
}

enum DesktopRestoreStatus {
  restored,
  unsupportedVersion,
  corruptSnapshot,
  restoreFailed,
}

class DesktopRestoreResult {
  const DesktopRestoreResult({required this.status, this.desktop, this.error});

  final DesktopRestoreStatus status;
  final DesktopInstance? desktop;
  final Object? error;

  bool get success => status == DesktopRestoreStatus.restored;
}

class DesktopWorkspaceReplaceResult {
  const DesktopWorkspaceReplaceResult({
    required this.success,
    this.error,
    this.skippedDetails = const [],
  });

  final bool success;
  final Object? error;
  final List<({String desktopId, String? tabId, String reason})> skippedDetails;
}

class _ControllerSnapshotSignature {
  _ControllerSnapshotSignature(TabPaneController ctrl)
    : revision = ctrl.topologyRevision,
      activeIndex = ctrl.activeIndex,
      tabIds = ctrl.tabs.map((t) => t.id).toList();

  final int revision;
  final int activeIndex;
  final List<String> tabIds;

  bool matches(TabPaneController ctrl) {
    if (revision != ctrl.topologyRevision || activeIndex != ctrl.activeIndex) {
      return false;
    }
    if (tabIds.length != ctrl.tabs.length) return false;
    for (var i = 0; i < tabIds.length; i++) {
      if (tabIds[i] != ctrl.tabs[i].id) return false;
    }
    return true;
  }
}

class _DesktopObserverBinding {
  _DesktopObserverBinding({
    required this.desktop,
    required this.desktopListener,
    required this.leftListener,
    required this.rightListener,
    required this.lastLeftSig,
    required this.lastRightSig,
  });

  final DesktopInstance desktop;
  final VoidCallback desktopListener;
  final VoidCallback leftListener;
  final VoidCallback rightListener;
  _ControllerSnapshotSignature lastLeftSig;
  _ControllerSnapshotSignature lastRightSig;
}

/// Coordinates multiple [DesktopInstance] workspaces in memory.
class DesktopManager extends ChangeNotifier {
  DesktopManager._() {
    TabPaneController.desktopAliveCheck = (id) {
      final desktop = findById(id);
      return desktop != null && !desktop.isClosed;
    };
    _initDefaultDesktop();
  }

  static final DesktopManager instance = DesktopManager._();

  int _idCounter = 0;
  final List<DesktopInstance> _desktops = <DesktopInstance>[];
  late String _activeDesktopId;
  final Set<String> _closingDesktopIds = <String>{};
  final Map<String, _DesktopObserverBinding> _observerBindings =
      <String, _DesktopObserverBinding>{};
  bool _isBulkReplacing = false;

  /// Invoked whenever any registered desktop's metadata (`name`, `splitRatio`,
  /// `navIndex`), controller topology, or desktop list/active desktop changes.
  void Function(String? desktopId)? onWorkspaceTopologyChanged;

  bool isClosingDesktop(String desktopId) =>
      _closingDesktopIds.contains(desktopId);

  /// Hook reserved for Stage 4 pre-close snapshot persistence confirmation.
  DesktopBeforeCloseCallback? onBeforeCloseDesktop;

  final Set<Object> _attachedShells = <Object>{};
  bool get isWorkspaceShellMounted => _attachedShells.isNotEmpty;

  final List<VoidCallback> _onActiveDesktopChangedListeners = <VoidCallback>[];
  final List<void Function()> _onResetControllerOverrides = <void Function()>[];

  void addActiveDesktopChangedListener(VoidCallback listener) {
    if (!_onActiveDesktopChangedListeners.contains(listener)) {
      _onActiveDesktopChangedListeners.add(listener);
    }
  }

  void removeActiveDesktopChangedListener(VoidCallback listener) {
    _onActiveDesktopChangedListeners.remove(listener);
  }

  void registerOverrideClearCallback(void Function() cb) {
    if (!_onResetControllerOverrides.contains(cb)) {
      _onResetControllerOverrides.add(cb);
    }
  }

  void _clearLegacyControllerOverrides() {
    for (final cb in List<void Function()>.from(_onResetControllerOverrides)) {
      cb();
    }
  }

  void attachWorkspaceShell(Object shellToken) {
    _attachedShells.add(shellToken);
    _clearLegacyControllerOverrides();
    QuickNavController.instance.setActiveDesktop(_activeDesktopId);
  }

  void detachWorkspaceShell(Object shellToken) {
    _attachedShells.remove(shellToken);
  }

  void _attachDesktopListeners(DesktopInstance desktop) {
    if (_observerBindings.containsKey(desktop.desktopId)) return;

    void onDesktopMetaChanged() {
      if (_isBulkReplacing || desktop.isClosed) return;
      onWorkspaceTopologyChanged?.call(desktop.desktopId);
    }

    late _DesktopObserverBinding binding;
    void onControllerChanged(TabPaneController ctrl, bool isLeft) {
      if (_isBulkReplacing || desktop.isClosed || ctrl.isDisposed) return;
      final prevSig = isLeft ? binding.lastLeftSig : binding.lastRightSig;
      if (prevSig.matches(ctrl)) {
        return;
      }
      final nextSig = _ControllerSnapshotSignature(ctrl);
      if (isLeft) {
        binding.lastLeftSig = nextSig;
      } else {
        binding.lastRightSig = nextSig;
      }
      onWorkspaceTopologyChanged?.call(desktop.desktopId);
    }

    void leftListener() => onControllerChanged(desktop.leftController, true);
    void rightListener() => onControllerChanged(desktop.rightController, false);

    binding = _DesktopObserverBinding(
      desktop: desktop,
      desktopListener: onDesktopMetaChanged,
      leftListener: leftListener,
      rightListener: rightListener,
      lastLeftSig: _ControllerSnapshotSignature(desktop.leftController),
      lastRightSig: _ControllerSnapshotSignature(desktop.rightController),
    );
    _observerBindings[desktop.desktopId] = binding;
    desktop.addListener(onDesktopMetaChanged);
    desktop.leftController.addListener(leftListener);
    desktop.rightController.addListener(rightListener);
  }

  void _detachDesktopListeners(DesktopInstance desktop) {
    final binding = _observerBindings.remove(desktop.desktopId);
    if (binding == null) return;
    desktop.removeListener(binding.desktopListener);
    desktop.leftController.removeListener(binding.leftListener);
    desktop.rightController.removeListener(binding.rightListener);
  }

  void _initDefaultDesktop() {
    _idCounter = 1;
    final desktop = DesktopInstance(
      desktopId: 'desktop_1',
      name: 'Desktop 1',
      hasMounted: false,
    );
    _desktops
      ..clear()
      ..add(desktop);
    _activeDesktopId = desktop.desktopId;
    _attachDesktopListeners(desktop);
  }

  List<DesktopInstance> get desktops =>
      List<DesktopInstance>.unmodifiable(_desktops);

  int get desktopCount => _desktops.length;

  String get activeDesktopId => _activeDesktopId;

  int get activeIndex {
    final idx = _desktops.indexWhere((d) => d.desktopId == _activeDesktopId);
    return idx >= 0 ? idx : 0;
  }

  DesktopInstance get activeDesktop {
    final existing = findById(_activeDesktopId);
    if (existing != null) return existing;
    if (_desktops.isEmpty) {
      _initDefaultDesktop();
    }
    _activeDesktopId = _desktops.first.desktopId;
    return _desktops.first;
  }

  DesktopInstance? findById(String? desktopId) {
    if (desktopId == null || desktopId.isEmpty) return null;
    for (final d in _desktops) {
      if (d.desktopId == desktopId) return d;
    }
    return null;
  }

  String _nextDesktopId() {
    _idCounter++;
    var candidate = 'desktop_$_idCounter';
    while (_desktops.any((d) => d.desktopId == candidate)) {
      _idCounter++;
      candidate = 'desktop_$_idCounter';
    }
    return candidate;
  }

  String _nextDefaultName() {
    return 'Desktop ${_desktops.length + 1}';
  }

  void _notifyActiveDesktopSync() {
    QuickNavController.instance.setActiveDesktop(_activeDesktopId);
    for (final listener in List<VoidCallback>.from(
      _onActiveDesktopChangedListeners,
    )) {
      listener();
    }
  }

  /// Creates a brand-new blank dual-pane desktop without copying current tabs.
  DesktopInstance createDesktop({
    String? name,
    double? splitRatio,
    bool activate = true,
  }) {
    final id = _nextDesktopId();
    final trimmedName = name?.trim();
    final desktop = DesktopInstance(
      desktopId: id,
      name: (trimmedName != null && trimmedName.isNotEmpty)
          ? trimmedName
          : _nextDefaultName(),
      splitRatio: splitRatio,
      hasMounted: false,
    );
    _desktops.add(desktop);
    _attachDesktopListeners(desktop);

    if (activate) {
      final prev = findById(_activeDesktopId);
      _captureActiveSnapshotsForDesktop(prev);
      _activeDesktopId = desktop.desktopId;
      _notifyActiveDesktopSync();
    }

    notifyListeners();
    if (!_isBulkReplacing) {
      onWorkspaceTopologyChanged?.call(desktop.desktopId);
    }
    return desktop;
  }

  bool switchDesktop(String desktopId) {
    final target = findById(desktopId);
    if (target == null) return false;
    if (target.desktopId == _activeDesktopId) return true;

    final prev = findById(_activeDesktopId);
    _captureActiveSnapshotsForDesktop(prev);

    _activeDesktopId = target.desktopId;
    _notifyActiveDesktopSync();
    notifyListeners();
    if (!_isBulkReplacing) {
      onWorkspaceTopologyChanged?.call(target.desktopId);
    }
    return true;
  }

  bool renameDesktop(String desktopId, String newName) {
    final target = findById(desktopId);
    if (target == null) return false;
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;
    if (target.name == trimmed) return true;
    target.name = trimmed;
    notifyListeners();
    return true;
  }

  bool reorderDesktop(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _desktops.length) return false;
    if (newIndex < 0 || newIndex >= _desktops.length) return false;
    if (oldIndex == newIndex) return false;
    final item = _desktops.removeAt(oldIndex);
    _desktops.insert(newIndex, item);
    notifyListeners();
    if (!_isBulkReplacing) {
      onWorkspaceTopologyChanged?.call(item.desktopId);
    }
    return true;
  }

  /// Closes [desktopId] atomically: acquires per-desktop concurrency lock,
  /// captures and flushes a [DesktopCloseSnapshot] to disk via [snapshotStore],
  /// and aborts with zero mutation to existing desktops if saving fails.
  ///
  /// Only exclusive resources of the closed desktop are freed; shared caches,
  /// [TabListCacheStore] shards, and other desktops are never cleared.
  /// If the last remaining desktop is closed after snapshot persistence succeeds,
  /// a fresh blank default desktop is automatically created and activated.
  Future<bool> closeDesktop(
    String desktopId, {
    DesktopBeforeCloseCallback? beforeClose,
    DesktopCloseSnapshotStore? snapshotStore,
  }) async {
    final res = await closeDesktopWithResult(
      desktopId,
      beforeClose: beforeClose,
      snapshotStore: snapshotStore,
    );
    return res.success;
  }

  Future<DesktopCloseResult> closeDesktopWithResult(
    String desktopId, {
    DesktopBeforeCloseCallback? beforeClose,
    DesktopCloseSnapshotStore? snapshotStore,
  }) async {
    if (_closingDesktopIds.contains(desktopId)) {
      return const DesktopCloseResult(
        status: DesktopCloseStatus.alreadyClosing,
      );
    }

    final initialIndex = _desktops.indexWhere((d) => d.desktopId == desktopId);
    if (initialIndex < 0) {
      return const DesktopCloseResult(status: DesktopCloseStatus.notFound);
    }

    _closingDesktopIds.add(desktopId);
    notifyListeners();

    try {
      final target = findById(desktopId);
      if (target == null) {
        return const DesktopCloseResult(status: DesktopCloseStatus.notFound);
      }

      final hook = beforeClose ?? onBeforeCloseDesktop;
      if (hook != null) {
        final allowed = await hook(target);
        if (!allowed) {
          return const DesktopCloseResult(status: DesktopCloseStatus.aborted);
        }
      }

      final DesktopCloseSnapshot savedSnapshot;
      try {
        final captured = DesktopCloseSnapshot.captureFromDesktop(target);
        final store = snapshotStore ?? DesktopCloseSnapshotStore.instance;
        savedSnapshot = await store.saveSnapshot(captured);
      } catch (e) {
        return DesktopCloseResult(
          status: DesktopCloseStatus.snapshotFailed,
          error: e,
        );
      }

      final currentIndex = _desktops.indexWhere(
        (d) => d.desktopId == desktopId,
      );
      if (currentIndex < 0) {
        return const DesktopCloseResult(status: DesktopCloseStatus.notFound);
      }

      final wasActive = _activeDesktopId == desktopId;
      final tabsToClean = <TabItem>[
        ...target.leftController.tabs,
        ...target.rightController.tabs,
      ];

      _detachDesktopListeners(target);
      _desktops.removeAt(currentIndex);

      if (_desktops.isEmpty) {
        final replacementId = _nextDesktopId();
        final replacement = DesktopInstance(
          desktopId: replacementId,
          name: 'Desktop 1',
          hasMounted: false,
        );
        _desktops.add(replacement);
        _attachDesktopListeners(replacement);
        _activeDesktopId = replacement.desktopId;
      } else if (wasActive) {
        final nextIndex = currentIndex.clamp(0, _desktops.length - 1);
        _activeDesktopId = _desktops[nextIndex].desktopId;
      }

      target.releaseExclusiveTabsAndTracking();
      TabSnapshotManager.instance.clearDesktop(desktopId);
      QuickNavController.instance.clearDesktop(desktopId);

      for (final tab in tabsToClean) {
        tab.isClosed = true;
      }

      _notifyActiveDesktopSync();
      notifyListeners();
      if (!_isBulkReplacing) {
        onWorkspaceTopologyChanged?.call(_activeDesktopId);
      }

      if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle ||
          WidgetsBinding.instance.hasScheduledFrame) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          target.disposeOwnedNotifiers();
        });
      } else {
        target.disposeOwnedNotifiers();
      }

      return DesktopCloseResult(
        status: DesktopCloseStatus.closed,
        snapshot: savedSnapshot,
      );
    } finally {
      _closingDesktopIds.remove(desktopId);
      notifyListeners();
    }
  }

  static DesktopStateRecord closeSnapshotToRecord(
    DesktopCloseSnapshot snapshot,
  ) {
    return DesktopStateRecord(
      desktopId: snapshot.sourceDesktopId,
      name: snapshot.name,
      splitRatio: snapshot.splitRatio,
      navIndex: 0,
      leftPane: snapshot.leftPane,
      rightPane: snapshot.rightPane,
    );
  }

  String _allocateDesktopIdExcluding(Set<String> reservedIds) {
    _idCounter++;
    var candidate = 'desktop_$_idCounter';
    while (_desktops.any((d) => d.desktopId == candidate) ||
        reservedIds.contains(candidate)) {
      _idCounter++;
      candidate = 'desktop_$_idCounter';
    }
    return candidate;
  }

  void _advanceIdCounterPast(String desktopId) {
    if (desktopId.startsWith('desktop_')) {
      final parsed = int.tryParse(desktopId.substring('desktop_'.length));
      if (parsed != null && parsed > _idCounter) {
        _idCounter = parsed;
      }
    }
  }

  DesktopInstance _buildDesktopFromRecord(
    DesktopStateRecord record, {
    required bool preserveDesktopId,
    required bool strictValidation,
    required bool hydrateActiveTabs,
    Set<String>? reservedIds,
    List<({String desktopId, String? tabId, String reason})>? skippedDetails,
  }) {
    final sessionMgr = TabSessionManager.instance;
    if (TabSessionManager.tabFactory == null) {
      throw StateError('TabSessionManager.tabFactory is not initialized');
    }

    final usedIds = reservedIds ?? <String>{};
    final String targetDesktopId;
    if (preserveDesktopId &&
        record.desktopId.trim().isNotEmpty &&
        !usedIds.contains(record.desktopId)) {
      targetDesktopId = record.desktopId;
      _advanceIdCounterPast(targetDesktopId);
    } else {
      targetDesktopId = _allocateDesktopIdExcluding(usedIds);
    }
    usedIds.add(targetDesktopId);

    final leftBatch = <TabItem>[];
    final rightBatch = <TabItem>[];

    try {
      final leftEntries = record.leftPane.tabs
          .where((e) => !sessionMgr.isHomeSessionEntry(e))
          .toList();
      final rightEntries = record.rightPane.tabs
          .where((e) => !sessionMgr.isHomeSessionEntry(e))
          .toList();

      for (final item in leftEntries) {
        if (item.id.trim().isEmpty || item.intent.type.trim().isEmpty) {
          if (strictValidation) {
            throw FormatException('Invalid left tab entry: ${item.id}');
          }
          skippedDetails?.add((
            desktopId: targetDesktopId,
            tabId: item.id.isEmpty ? null : item.id,
            reason: 'Invalid left tab entry id or intent type',
          ));
          continue;
        }
        final tab = sessionMgr.buildRestoredTabForDesktop(
          item,
          desktopId: targetDesktopId,
          originPane: 'left',
        );
        if (tab == null || tab.id.trim().isEmpty || tab.isHome) {
          if (tab != null) {
            sessionMgr.disposeTemporaryTabs([tab]);
          }
          if (strictValidation) {
            throw StateError('Failed to build left tab ${item.id}');
          }
          skippedDetails?.add((
            desktopId: targetDesktopId,
            tabId: item.id,
            reason: 'Failed to build left tab',
          ));
          continue;
        }
        leftBatch.add(tab);
      }

      for (final item in rightEntries) {
        if (item.id.trim().isEmpty || item.intent.type.trim().isEmpty) {
          if (strictValidation) {
            throw FormatException('Invalid right tab entry: ${item.id}');
          }
          skippedDetails?.add((
            desktopId: targetDesktopId,
            tabId: item.id.isEmpty ? null : item.id,
            reason: 'Invalid right tab entry id or intent type',
          ));
          continue;
        }
        final tab = sessionMgr.buildRestoredTabForDesktop(
          item,
          desktopId: targetDesktopId,
          originPane: 'right',
        );
        if (tab == null || tab.id.trim().isEmpty || tab.isHome) {
          if (tab != null) {
            sessionMgr.disposeTemporaryTabs([tab]);
          }
          if (strictValidation) {
            throw StateError('Failed to build right tab ${item.id}');
          }
          skippedDetails?.add((
            desktopId: targetDesktopId,
            tabId: item.id,
            reason: 'Failed to build right tab',
          ));
          continue;
        }
        rightBatch.add(tab);
      }
    } catch (_) {
      sessionMgr.disposeTemporaryTabs(leftBatch);
      sessionMgr.disposeTemporaryTabs(rightBatch);
      rethrow;
    }

    final leftCtrl = TabPaneController(
      name: 'left',
      desktopId: targetDesktopId,
      initialTabs: [
        TabItem(
          id: 'left_home',
          title: 'Home',
          icon: Icons.home,
          intent: const TabIntent(type: 'home', title: 'Home'),
          isHydrated: true,
          desktopId: targetDesktopId,
        ),
        ...leftBatch,
      ],
    );

    final rightCtrl = TabPaneController(
      name: 'right',
      desktopId: targetDesktopId,
      initialTabs: rightBatch,
    );

    leftCtrl.activeIndex = sessionMgr.determineActiveIndexForController(
      leftCtrl,
      isHomeActive: record.leftPane.isHomeActive,
      activeTabId: record.leftPane.activeTabId,
      savedActiveIndex: record.leftPane.activeIndex,
    );

    if (rightCtrl.tabs.isNotEmpty) {
      rightCtrl.activeIndex = sessionMgr.determineActiveIndexForController(
        rightCtrl,
        isHomeActive: false,
        activeTabId: record.rightPane.activeTabId,
        savedActiveIndex: record.rightPane.activeIndex,
      );
    }

    if (hydrateActiveTabs) {
      leftCtrl.ensureActiveTabHydrated();
      if (rightCtrl.tabs.isNotEmpty) {
        final isDual = TabSessionManager.isDualPaneProvider?.call() ?? false;
        final tabMode =
            TabSessionManager.tabletTabModeProvider?.call() ?? 'bothPanes';
        if (isDual && tabMode == 'bothPanes') {
          rightCtrl.ensureActiveTabHydrated();
        }
      }
    }

    return DesktopInstance(
      desktopId: targetDesktopId,
      name: record.name,
      splitRatio: record.splitRatio,
      navIndex: record.navIndex,
      leftController: leftCtrl,
      rightController: rightCtrl,
      lastLeftActiveTabId: record.leftPane.activeTabId,
      lastRightActiveTabId: record.rightPane.activeTabId,
      hasMounted: false,
    );
  }

  /// Atomically pre-builds and swaps the entire desktop workspace from [records]
  /// (Stage 3 launch / whole-workspace restore).
  ///
  /// Uses in-place [preserveDesktopId] mode and keeps all desktops `hasMounted: false`
  /// and all restored business tabs `isHydrated: false` for lazy hydration on mount.
  DesktopWorkspaceReplaceResult replaceDesktopsFromRecords(
    List<DesktopStateRecord> records, {
    String? activeDesktopId,
    bool preserveDesktopId = true,
  }) {
    if (records.isEmpty) {
      resetToDefaultBlankDesktop();
      return const DesktopWorkspaceReplaceResult(success: true);
    }

    final skipped = <({String desktopId, String? tabId, String reason})>[];
    final builtDesktops = <DesktopInstance>[];
    final reservedIds = <String>{};

    try {
      for (final record in records) {
        final desktop = _buildDesktopFromRecord(
          record,
          preserveDesktopId: preserveDesktopId,
          strictValidation: false,
          hydrateActiveTabs: false,
          reservedIds: reservedIds,
          skippedDetails: skipped,
        );
        builtDesktops.add(desktop);
      }
    } catch (e) {
      for (final d in builtDesktops) {
        d.releaseExclusiveTabsAndTracking();
        d.disposeOwnedNotifiers();
      }
      return DesktopWorkspaceReplaceResult(
        success: false,
        error: e,
        skippedDetails: skipped,
      );
    }

    if (builtDesktops.isEmpty) {
      return DesktopWorkspaceReplaceResult(
        success: false,
        error: StateError('No valid desktops could be constructed'),
        skippedDetails: skipped,
      );
    }

    _commitDesktopWorkspaceReplacement(
      builtDesktops,
      preferredActiveDesktopId: activeDesktopId,
    );
    return DesktopWorkspaceReplaceResult(
      success: true,
      skippedDetails: skipped,
    );
  }

  /// Resets the workspace to a single blank default desktop without emitting
  /// a topology mutation event to [onWorkspaceTopologyChanged].
  void resetToDefaultBlankDesktop() {
    _isBulkReplacing = true;
    final oldDesktops = List<DesktopInstance>.from(_desktops);
    try {
      for (final d in oldDesktops) {
        _detachDesktopListeners(d);
        d.releaseExclusiveTabsAndTracking();
        TabSnapshotManager.instance.clearDesktop(d.desktopId);
        QuickNavController.instance.clearDesktop(d.desktopId);
      }
      _desktops.clear();
      _closingDesktopIds.clear();
      _initDefaultDesktop();
      _notifyActiveDesktopSync();
      notifyListeners();
    } finally {
      _isBulkReplacing = false;
    }
    _scheduleDisposeDesktops(oldDesktops);
  }

  void _commitDesktopWorkspaceReplacement(
    List<DesktopInstance> nextDesktops, {
    String? preferredActiveDesktopId,
  }) {
    _isBulkReplacing = true;
    final oldDesktops = List<DesktopInstance>.from(_desktops);
    try {
      for (final d in oldDesktops) {
        _detachDesktopListeners(d);
        d.releaseExclusiveTabsAndTracking();
        TabSnapshotManager.instance.clearDesktop(d.desktopId);
        QuickNavController.instance.clearDesktop(d.desktopId);
      }
      _desktops
        ..clear()
        ..addAll(nextDesktops);
      _closingDesktopIds.clear();

      for (final d in _desktops) {
        _attachDesktopListeners(d);
      }

      if (preferredActiveDesktopId != null &&
          _desktops.any((d) => d.desktopId == preferredActiveDesktopId)) {
        _activeDesktopId = preferredActiveDesktopId;
      } else {
        _activeDesktopId = _desktops.first.desktopId;
      }

      _notifyActiveDesktopSync();
      notifyListeners();
    } finally {
      _isBulkReplacing = false;
    }
    _scheduleDisposeDesktops(oldDesktops);
  }

  void _scheduleDisposeDesktops(List<DesktopInstance> desktops) {
    if (desktops.isEmpty) return;
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle ||
        WidgetsBinding.instance.hasScheduledFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final d in desktops) {
          d.disposeOwnedNotifiers();
        }
      });
    } else {
      for (final d in desktops) {
        d.disposeOwnedNotifiers();
      }
    }
  }

  /// Validates and pre-builds all controllers and [TabItem] instances from a
  /// persisted [DesktopCloseSnapshotEntry] before registering the new desktop.
  ///
  /// The original snapshot file is never deleted or modified on either failure
  /// or success, enabling idempotent multi-instance restoration.
  Future<DesktopCloseSnapshot> bookmarkDesktop(
    String desktopId, {
    String? name,
    DesktopCloseSnapshotStore? snapshotStore,
  }) async {
    final desktop = findById(desktopId);
    if (desktop == null) throw StateError('Desktop not found: $desktopId');
    final snap = DesktopCloseSnapshot.captureFromDesktop(
      desktop,
      kind: DesktopSnapshotKind.bookmark,
      name: name,
    );
    return (snapshotStore ?? DesktopCloseSnapshotStore.instance).saveSnapshot(
      snap,
    );
  }

  /// Cross-desktop tab move preserving the live [TabItem] (state/snapshot).
  bool moveTabAcrossDesktops({
    required String sourceDesktopId,
    required String sourcePane,
    required String tabId,
    required String targetDesktopId,
    required String targetPane,
    bool activate = true,
  }) {
    final src = findById(sourceDesktopId);
    final dst = findById(targetDesktopId);
    if (src == null || dst == null || src.isClosed || dst.isClosed) {
      return false;
    }
    final srcCtrl = sourcePane == 'right'
        ? src.rightController
        : src.leftController;
    final dstCtrl = targetPane == 'right'
        ? dst.rightController
        : dst.leftController;
    final idx = srcCtrl.tabs.indexWhere((t) => t.id == tabId);
    if (idx < 0 || srcCtrl.tabs[idx].isHome) return false;
    if (dstCtrl.tabs.any((t) => t.id == tabId)) return false;
    srcCtrl.moveTabTo(
      dstCtrl,
      srcCtrl.tabs[idx],
      activate: activate,
      allowCrossDesktop: true,
    );
    onWorkspaceTopologyChanged?.call(sourceDesktopId);
    onWorkspaceTopologyChanged?.call(targetDesktopId);
    notifyListeners();
    return dstCtrl.tabs.any((t) => t.id == tabId);
  }

  Future<DesktopRestoreResult> restoreFromCloseSnapshot(
    DesktopCloseSnapshotEntry entry, {
    DesktopCloseSnapshotStore? snapshotStore,
    bool replaceCurrent = false,
  }) async {
    final store = snapshotStore ?? DesktopCloseSnapshotStore.instance;
    final DesktopCloseSnapshot snapshot;
    try {
      snapshot = await store.loadValidatedSnapshot(entry);
    } on UnsupportedDesktopSnapshotVersionException catch (e) {
      return DesktopRestoreResult(
        status: DesktopRestoreStatus.unsupportedVersion,
        error: e,
      );
    } catch (e) {
      return DesktopRestoreResult(
        status: DesktopRestoreStatus.corruptSnapshot,
        error: e,
      );
    }

    final DesktopInstance restoredDesktop;
    try {
      restoredDesktop = _buildDesktopFromRecord(
        closeSnapshotToRecord(snapshot),
        preserveDesktopId: false,
        strictValidation: true,
        hydrateActiveTabs: true,
      );
    } catch (e) {
      return DesktopRestoreResult(
        status: DesktopRestoreStatus.restoreFailed,
        error: e,
      );
    }

    final prev = findById(_activeDesktopId);
    _captureActiveSnapshotsForDesktop(prev);
    if (replaceCurrent && prev != null) {
      // Safety: snapshot current desktop to history before replacing.
      try {
        await (snapshotStore ?? DesktopCloseSnapshotStore.instance)
            .saveSnapshot(DesktopCloseSnapshot.captureFromDesktop(prev));
      } catch (e) {
        restoredDesktop.releaseExclusiveTabsAndTracking();
        restoredDesktop.disposeOwnedNotifiers();
        return DesktopRestoreResult(
          status: DesktopRestoreStatus.restoreFailed,
          error: e,
        );
      }
      _detachDesktopListeners(prev);
      _desktops.remove(prev);
      prev.releaseExclusiveTabsAndTracking();
      TabSnapshotManager.instance.clearDesktop(prev.desktopId);
      QuickNavController.instance.clearDesktop(prev.desktopId);
      _scheduleDisposeDesktops([prev]);
    }
    _desktops.add(restoredDesktop);
    _attachDesktopListeners(restoredDesktop);
    _activeDesktopId = restoredDesktop.desktopId;
    _notifyActiveDesktopSync();
    notifyListeners();
    if (!_isBulkReplacing) {
      onWorkspaceTopologyChanged?.call(restoredDesktop.desktopId);
    }

    return DesktopRestoreResult(
      status: DesktopRestoreStatus.restored,
      desktop: restoredDesktop,
    );
  }

  void _captureActiveSnapshotsForDesktop(DesktopInstance? desktop) {
    if (desktop == null || desktop.isClosed) return;
    final leftActive = desktop.leftController.activeTab;
    if (leftActive != null) {
      leftActive.captureLatestSnapshot();
      TabSnapshotManager.instance.captureTab(
        leftActive,
        desktopId: desktop.desktopId,
      );
    }
    final rightActive = desktop.rightController.activeTab;
    if (rightActive != null) {
      rightActive.captureLatestSnapshot();
      TabSnapshotManager.instance.captureTab(
        rightActive,
        desktopId: desktop.desktopId,
      );
    }
  }

  @visibleForTesting
  void resetForTest() {
    _isBulkReplacing = true;
    try {
      for (final desktop in List<DesktopInstance>.from(_desktops)) {
        _detachDesktopListeners(desktop);
        desktop.releaseExclusiveTabsAndTracking();
        TabSnapshotManager.instance.clearDesktop(desktop.desktopId);
        QuickNavController.instance.clearDesktop(desktop.desktopId);
        desktop.disposeOwnedNotifiers();
      }
      _observerBindings.clear();
      _desktops.clear();
      _closingDesktopIds.clear();
      _attachedShells.clear();
      onBeforeCloseDesktop = null;
      _clearLegacyControllerOverrides();
      _initDefaultDesktop();
      _notifyActiveDesktopSync();
      notifyListeners();
    } finally {
      _isBulkReplacing = false;
    }
  }
}
