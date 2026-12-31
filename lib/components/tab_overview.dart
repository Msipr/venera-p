import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/tab_bar_position.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/components/tab_bar.dart' show TabDragPayload;
import 'package:venera/components/custom_icon.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:sliver_tools/sliver_tools.dart';

enum _OverviewSheet { none, bookmarks, history }

/// Phase 1C-2I centralized drag parameters. Hover-open dwell is in
/// the 300-500ms band; a quicker drop joins directly without
/// opening. Overlay auto-close is debounced so briefly crossing the
/// scrim (or returning into the window) does not close it. Edge
/// zones are the outer [edgeFraction] of a group target; the center
/// merges.
abstract final class _GroupDragParams {
  static const Duration hoverOpenDelay = Duration(milliseconds: 400);
  static const Duration overlayCloseDebounce = Duration(milliseconds: 220);
  static const Duration hoverReopenCooldown = Duration(milliseconds: 600);
  static const Duration longPressDelay = Duration(milliseconds: 200);
  static const Duration stationaryMenuDelay = Duration(milliseconds: 500);
  static const double stationaryMenuSlop = 12;
  static const double edgeFraction = 0.3;
}

/// Whole-group long-press drag payload (main overview only; inner
/// preview thumbs never start a tab drag, section inner tabs do).
class _GroupDragPayload {
  const _GroupDragPayload(this.entry);
  final OrganizedTabGroup entry;
}

/// Phase 1C-2G.2: top-bar source button cycles these three modes.
/// Idle is a temporary overlay on top and never mutates this mode.
enum _SourceViewMode { normal, sourceSections, sourceGroups }

/// One organized entry plus its search-filtered tabs and collapse
/// state for the current pane (Phase 1C-2H.2).
class _OrgDisplay {
  const _OrgDisplay({
    required this.entry,
    required this.tabs,
    required this.collapsed,
    required this.tempExpanded,
    required this.expanded,
  });
  final OrganizedTabGroup entry;
  final List<TabItem> tabs;
  final bool collapsed;
  final bool tempExpanded;
  final bool expanded;
}

class _CardSizeConfig {
  const _CardSizeConfig({
    required this.minWidth,
    required this.targetWidth,
    required this.maxWidth,
    required this.maxColumns,
  });

  final double minWidth;
  final double targetWidth;
  final double maxWidth;
  final int maxColumns;
}

const _compactConfig = _CardSizeConfig(
  minWidth: 112.0,
  targetWidth: 128.0,
  maxWidth: 152.0,
  maxColumns: 8,
);

const _adaptiveConfig = _CardSizeConfig(
  minWidth: 128.0,
  targetWidth: 152.0,
  maxWidth: 184.0,
  maxColumns: 8,
);

const _largeConfig = _CardSizeConfig(
  minWidth: 164.0,
  targetWidth: 196.0,
  maxWidth: 230.0,
  maxColumns: 7,
);

/// Phase 1C-2G.1: single source of truth for tab-card height, shared by
/// _buildCardBody (rendering) and the source-view SliverGrid
/// mainAxisExtent, so the grid extent is exact and maxScrollExtent is
/// stable from the first frame. Mirrors _buildCardBody exactly:
/// preview AspectRatio 0.75 clamped to [minPreviewHeight, 520], then a
/// 4/6 gap and a 28/40 title row; compact iff cardWidth < 155.
({
  bool isCompact,
  double minPreviewHeight,
  double gap,
  double titleHeight,
  double totalHeight,
})
_tabCardMetrics(double cardWidth) {
  final bool isCompact = cardWidth < 155.0;
  final double closeBtnSize = isCompact ? 32.0 : 36.0;
  final double closeBtnInset = isCompact ? 4.0 : 6.0;
  final double minPreviewHeight = closeBtnSize + closeBtnInset * 2;
  final double previewHeight = (cardWidth / 0.75)
      .clamp(minPreviewHeight, 520.0)
      .toDouble();
  final double gap = isCompact ? 4.0 : 6.0;
  final double titleHeight = isCompact ? 28.0 : 40.0;
  return (
    isCompact: isCompact,
    minPreviewHeight: minPreviewHeight,
    gap: gap,
    titleHeight: titleHeight,
    totalHeight: previewHeight + gap + titleHeight,
  );
}

class TabOverviewOverlay extends StatefulWidget {
  const TabOverviewOverlay({
    super.key,
    required this.controller,
    this.allowCrossPaneDrag = false,
    this.reserveWindowButtons = true,
    this.isDesktopTitleBarMode = false,
    this.nowMsProvider,
    this.isKnownSource,
    this.sourceNameOf,
    this.sourceManagerInitialized,
  });

  final TabPaneController controller;
  final bool allowCrossPaneDrag;
  final bool reserveWindowButtons;
  final bool isDesktopTitleBarMode;

  /// Test injection for idle-tab derivation; defaults to wall clock.
  final int Function()? nowMsProvider;

  /// Test injection for source-group derivation; defaults to ComicSource.
  final bool Function(String key)? isKnownSource;
  final String? Function(String key)? sourceNameOf;

  /// Test injection for ComicSourceManager initialization state;
  /// defaults to the real Init.ensureInit() completion. Never derived
  /// from whether the source list is empty.
  final bool? sourceManagerInitialized;

  @override
  State<TabOverviewOverlay> createState() => _TabOverviewOverlayState();
}

class _OrgLocateLayout {
  const _OrgLocateLayout({
    required this.mode,
    required this.displays,
    required this.crossAxisCount,
    required this.cardWidth,
    required this.sectionCardWidth,
    required this.verticalPadding,
    required this.spacing,
  });

  final _SourceViewMode mode;
  final List<_OrgDisplay> displays;
  final int crossAxisCount;
  final double cardWidth;
  final double sectionCardWidth;
  final double verticalPadding;
  final double spacing;
}

class _OverlayLocateLayout {
  const _OverlayLocateLayout({
    required this.groupId,
    required this.detailTabs,
    required this.crossAxisCount,
    required this.cardHeight,
    required this.verticalPadding,
    required this.spacing,
  });

  final String groupId;
  final List<TabItem> detailTabs;
  final int crossAxisCount;
  final double cardHeight;
  final double verticalPadding;
  final double spacing;
}

enum _AutoLocateState {
  idle,
  locating,
  located,
  stoppedAtBoundary,
  timedOut,
  cancelled,
}

/// One mounted card instance. Identity of the entry object itself is the
/// token: a new element registering before an old element disposes can
/// never delete the new registration (set semantics per tab.id).
class _MountedCardEntry {
  _MountedCardEntry(this.tabId, this.key);

  final String tabId;

  /// Resident probe key; the only key ever read for geometry. There is
  /// deliberately no separate dynamic "active card" GlobalKey, so
  /// switching/cancelling never unmounts and remounts a card subtree.
  final GlobalKey key;
}

/// Reports mount/unmount of a single card so the overlay can distinguish
/// three states that must never be conflated:
///  1. mounted children (includes cacheExtent, may be off-viewport),
///  2. children geometrically visible in the current viewport,
///  3. the locate target being mounted and measurable.
class _TabCardMountProbe extends StatefulWidget {
  const _TabCardMountProbe({
    super.key,
    required this.tabId,
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final String tabId;
  final void Function(_MountedCardEntry entry) onMount;
  final void Function(_MountedCardEntry entry) onUnmount;
  final Widget child;

  @override
  State<_TabCardMountProbe> createState() => _TabCardMountProbeState();
}

class _TabCardMountProbeState extends State<_TabCardMountProbe> {
  final GlobalKey _probeKey = GlobalKey();
  late _MountedCardEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = _MountedCardEntry(widget.tabId, _probeKey);
    widget.onMount(_entry);
  }

  @override
  void didUpdateWidget(covariant _TabCardMountProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabId != widget.tabId) {
      widget.onUnmount(_entry);
      _entry = _MountedCardEntry(widget.tabId, _probeKey);
      widget.onMount(_entry);
    }
  }

  @override
  void dispose() {
    widget.onUnmount(_entry);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(key: _probeKey, child: widget.child);
  }
}

class _TabOverviewOverlayState extends State<TabOverviewOverlay> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';
  bool _isIdleView = false;
  // Stage I-3b: idle presentation reuses the main three-state mode
  // semantics but is panel-local state: entering idle inherits
  // _viewMode, cycling inside idle never mutates _viewMode, never
  // persists scoped prefs and never crosses pane/desktop.
  _SourceViewMode _idleSourceMode = _SourceViewMode.normal;
  bool _idleTimeBySource = false;
  String? _idleOverlayGroupId;
  String _idleOverlayQuery = '';
  final Set<String> _idleCollapsedGroupKeys = {};
  _SourceViewMode _viewMode = _SourceViewMode.normal;
  bool get _isSourceView => _viewMode != _SourceViewMode.normal;
  // Phase 1C-2H.3 group overlay: large floating window over the
  // dimmed main overview (replaces the 2G.2 in-place secondary view).
  // _overlayMemory is the persisted per-(desktopId,pane) groupId-only
  // memory; _overlayGroupId/_overlayOpen are the live window state.
  // Outside tap / close button close the window but keep the memory,
  // so the next overview open (incl. after restart, or after
  // activating a tab from the overlay) returns to the overlay.
  // Explicit back and dissolve/unpin clear the memory.
  String? _overlayMemory;
  String? _overlayGroupId;
  bool _overlayOpen = false;
  // Explicit-close latch (per scope+groupId): after the user closes
  // the auto-restored overlay in this overview session, no secondary
  // auto-open may resurrect it — not via State recreation /
  // _restoreOverlayMemory (which bypasses _openGroupOverlay guards),
  // group drag, or long-press menu. Static so it survives State
  // recreation while the overview stays open; cleared when the
  // overview itself closes (dispose with isOverviewOpen false) so
  // the next overview entry auto-restores again, and cleared by an
  // explicit open (tap group / menu open / tab hover-center).
  static final Set<String> _overlayClosedLatch = {};
  String _overlayLatchKey(String groupId) => '$_prefsScope|$groupId';
  // Last resolved entry, so closing the last tab of a nonpinned /
  // Other group keeps an empty (returnable) overlay instead of
  // vanishing; dissolved custom groups never use the snapshot.
  OrganizedTabGroup? _overlayCachedEntry;
  String _groupDetailQuery = '';
  final TextEditingController _groupDetailSearchController =
      TextEditingController();
  final FocusNode _groupDetailSearchFocusNode = FocusNode();
  bool _overviewSearchHadFocus = false;
  // Phase 1C-2G.3: (desktopKey, paneName) scoped prefs.
  String _prefsScope = '';
  bool get _isFormalDesktop =>
      !isTemporaryDesktopId(widget.controller.desktopId);
  String get _paneName => normalizeSourcePaneName(widget.controller.name);

  String _computePrefsScope() => sourcePrefsScopeKey(
    desktopId: widget.controller.desktopId,
    paneName: widget.controller.name,
    temporaryIdentity: widget.controller,
  );

  void _loadScopedPrefs() {
    _prefsScope = _computePrefsScope();
    if (!_isFormalDesktop) {
      // Temporary shell: in-memory per-instance scope only.
      _viewMode = switch (SourceGroupCollapseStore.instance.viewModeIn(
        _prefsScope,
      )) {
        'sourceSections' => _SourceViewMode.sourceSections,
        'sourceGroups' => _SourceViewMode.sourceGroups,
        _ => _SourceViewMode.normal,
      };
      _restoreOverlayMemory(
        SourceGroupCollapseStore.instance.overlayGroupIdIn(_prefsScope),
      );
      return;
    }
    final desktopId = widget.controller.desktopId!;
    final collapse = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    final rawKeys = collapse[desktopId]?[_paneName];
    SourceGroupCollapseStore.instance.loadScope(
      _prefsScope,
      rawKeys is List ? rawKeys.whereType<String>() : const [],
    );
    final view = parseVersionedSourcePrefs(
      appdata.settings['tabSourceViewPrefs'],
    );
    _viewMode = switch (view[desktopId]?[_paneName]) {
      'sourceSections' => _SourceViewMode.sourceSections,
      'sourceGroups' => _SourceViewMode.sourceGroups,
      _ => _SourceViewMode.normal,
    };
    _restoreOverlayMemory(
      groupOverlayMemoryIn(
        appdata.settings[tabGroupOverlayPrefsKey],
        desktopId: desktopId,
        paneName: _paneName,
      ),
    );
  }

  /// Overview (re)open returns to the remembered overlay; validity
  /// (empty persistent allowed, dissolved/nonexistent invalid) is
  /// resolved in build against the live pane.
  void _restoreOverlayMemory(String? groupId) {
    _overlayMemory = groupId;
    final latched =
        groupId != null &&
        (_overlayClosedLatch.contains(_overlayLatchKey(groupId)) ||
            _groupDragging ||
            _menuSuppressDrop);
    _overlayGroupId = latched ? null : groupId;
    _overlayOpen = groupId != null && !latched;
    _overlayCachedEntry = null;
    _groupDetailQuery = '';
    _groupDetailSearchController.clear();
  }

  /// Resolves the overlay groupId of the cardGroup containing the active tab
  /// under the current view mode using the exact same inputs as build().
  /// In normal mode only persistent cardGroups are considered; in
  /// sourceSections/sourceGroups all cardGroups (custom, source, other) apply.
  String? _resolveActiveTabCardGroupOverlayId() {
    final activeTabId = _currentActiveTabId();
    if (activeTabId == null) return null;
    final organized = organizeTabGroups(
      tabs: _activeViewTabs(),
      groups: _persistentGroups,
      view: switch (_viewMode) {
        _SourceViewMode.normal => TabOrganizationView.normal,
        _SourceViewMode.sourceSections => TabOrganizationView.sourceSections,
        _SourceViewMode.sourceGroups => TabOrganizationView.sourceGroups,
      },
      isKnownSource:
          widget.isKnownSource ?? (key) => ComicSource.find(key) != null,
      managerInitialized:
          widget.sourceManagerInitialized ?? _managerInitialized,
      sourceNameOf: widget.sourceNameOf ?? (key) => ComicSource.find(key)?.name,
      displayPrefs: _displayPrefs,
      tempUngroupedTabIds: _tempIdsFor(widget.controller),
      autoSortOrder: parseAutoGroupSortOrder(
        appdata.settings[tabAutoGroupSortPrefsKey],
      ),
    );
    for (final entry in organized) {
      if (entry.form != OrganizedGroupForm.cardGroup) continue;
      if (_viewMode == _SourceViewMode.normal && !entry.isPersistent) continue;
      if (entry.tabs.any((t) => t.id == activeTabId)) {
        return overlayGroupIdOf(entry);
      }
    }
    return null;
  }

  void _suppressIrrelevantRestoredOverlay(String? activeTabId) {
    if (!_overlayOpen || _overlayGroupId == null || activeTabId == null) {
      return;
    }
    final resolved = resolveGroupOverlayEntry(
      tabs: _activeViewTabs(),
      groups: _persistentGroups,
      groupId: _overlayGroupId!,
      isKnownSource:
          widget.isKnownSource ?? (key) => ComicSource.find(key) != null,
      managerInitialized:
          widget.sourceManagerInitialized ?? _managerInitialized,
      sourceNameOf: widget.sourceNameOf ?? (key) => ComicSource.find(key)?.name,
      displayPrefs: _displayPrefs,
      tempUngroupedTabIds: _tempIdsFor(widget.controller),
    );
    // Let build() handle dissolved/nonexistent memory fallback and clearing.
    if (resolved == null) return;
    // Preserve empty custom/pinned group overlay restore (2H.3 L3421).
    if (resolved.tabs.isEmpty) return;
    if (!resolved.tabs.any((t) => t.id == activeTabId)) {
      _overlayOpen = false;
      _overlayGroupId = null;
      _overlayCachedEntry = null;
      _groupDetailQuery = '';
      _groupDetailSearchController.clear();
    }
  }

  /// Option B (overview entry only): auto-open the cardGroup overlay holding
  /// the active tab on first frame, and suppress any non-empty remembered
  /// overlay that does not contain the active tab. Never called on manual
  /// view switches inside an already-open overview.
  void _syncInitialOverlayForActiveTab() {
    if (_isIdleView || _searchQuery.trim().isNotEmpty) return;
    final activeTabId = _currentActiveTabId();
    final targetOverlayId = _resolveActiveTabCardGroupOverlayId();
    if (targetOverlayId != null) {
      final latched =
          _overlayClosedLatch.contains(_overlayLatchKey(targetOverlayId)) ||
          _groupDragging ||
          _menuSuppressDrop;
      if (!latched) {
        _overlayGroupId = targetOverlayId;
        _overlayOpen = true;
        _overlayHiddenForDrag = false;
        _overlayCachedEntry = null;
        _groupDetailQuery = '';
        _groupDetailSearchController.clear();
        return;
      }
      _suppressIrrelevantRestoredOverlay(activeTabId);
      return;
    }
    _suppressIrrelevantRestoredOverlay(activeTabId);
  }

  void _setOverlayMemory(String? groupId) {
    _overlayMemory = groupId;
    if (!_isFormalDesktop) {
      SourceGroupCollapseStore.instance.setOverlayGroupIdIn(
        _prefsScope,
        groupId,
      );
      return;
    }
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
      appdata.settings[tabGroupOverlayPrefsKey],
      desktopId: widget.controller.desktopId!,
      paneName: _paneName,
      groupId: groupId,
    );
    appdata.saveData(false);
  }

  void _persistScopedPrefs() {
    if (!_isFormalDesktop) {
      SourceGroupCollapseStore.instance.setViewModeIn(
        _prefsScope,
        _viewMode.name,
      );
      return;
    }
    final desktopId = widget.controller.desktopId!;
    final collapse = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    collapse.putIfAbsent(desktopId, () => {})[_paneName] =
        SourceGroupCollapseStore.instance.collapsedKeysIn(_prefsScope).toList()
          ..sort();
    appdata.settings['tabSourceCollapsePrefs'] = encodeVersionedSourcePrefs(
      collapse,
    );
    final view = parseVersionedSourcePrefs(
      appdata.settings['tabSourceViewPrefs'],
    );
    view.putIfAbsent(desktopId, () => {})[_paneName] = _viewMode.name;
    appdata.settings['tabSourceViewPrefs'] = encodeVersionedSourcePrefs(view);
    // saveData coalesces under the persist gate: only the final state
    // is written once the gate is released.
    appdata.saveData(false);
  }

  void _toggleCollapseScoped(String key) {
    SourceGroupCollapseStore.instance.toggleIn(_prefsScope, key);
    _persistScopedPrefs();
  }

  // Phase 1C-2H.2: overview reads V2 persistent groups (valid V2 is
  // the sole authority; missing/invalid falls back to old pinned
  // containers read-only). Every mutation writes V2 only, through
  // writableTabGroupsV2 so a first write materializes V2 from old
  // keys instead of ever writing them. B/C prefs are untouched here.
  bool _managerInitialized = false;
  List<UnifiedTabGroup> get _persistentGroups => overviewPersistentGroups(
    v2Raw: appdata.settings[tabGroupsV2Key],
    oldPinnedSources: appdata.settings['tabPinnedSources'],
  );
  Map<String, SourceDisplayPrefs> get _displayPrefs =>
      parseSourceDisplayPrefs(appdata.settings['tabSourceDisplayPrefs']);

  void _mutateV2(TabGroupsV2Data Function(TabGroupsV2Data data) mutate) {
    final before = appdata.settings[tabGroupsV2Key];
    final data = writableTabGroupsV2(
      v2Raw: before,
      oldTabGroups: appdata.settings['tabGroups'],
      oldPinnedSources: appdata.settings['tabPinnedSources'],
      nowMs: _nowMs(),
    );
    final next = mutate(data);
    // No-op on an already-valid V2 writes nothing.
    if (parseValidTabGroupsV2(before) != null &&
        canonicalJson(next.toJson()) == canonicalJson(data.toJson())) {
      return;
    }
    writeTabGroupsV2(next);
    if (mounted) setState(() {});
  }

  /// Pin materializes the autoSource record with the current form;
  /// unpin removes the record only (dissolve auto = unpin only).
  void _togglePinSource(
    String key, {
    TabGroupPresentationType presentation = TabGroupPresentationType.section,
  }) {
    if (!isPinnableSourceKey(key)) return;
    // Unpin is dissolve for autoSource: it clears the overlay memory
    // (and closes the overlay if it shows this group). Pinning keeps
    // the same src:<key> identity, so an open overlay stays open.
    final pinnedNow = _persistentGroups.any(
      (g) => g.isPinned && g.sourceKey == key.trim(),
    );
    if (pinnedNow) {
      _clearOverlayMemoryIf(UnifiedTabGroup.pinnedGroupId(key.trim()));
    }
    _mutateV2(
      (data) => data.isSourcePinned(key)
          ? data.unpinSource(key)
          : data.pinSource(
              key,
              presentationType: presentation,
              createdAt: _nowMs(),
            ),
    );
  }

  void _movePersistentGroup(String groupId, int delta) =>
      _mutateV2((data) => data.movePersistentGroup(groupId, delta));

  Future<void> _createCustomGroup() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: const ValueKey('overview_create_group_dialog'),
        inputKey: const ValueKey('overview_create_group_input'),
        cancelKey: const ValueKey('overview_create_group_cancel'),
        confirmKey: const ValueKey('overview_create_group_confirm'),
        title: 'New group'.tl,
        initialValue: '',
        fallbackOnEmpty: 'New group'.tl,
        labelText: 'Group name'.tl,
      ),
    );
    if (name == null || !mounted) return;
    final now = _nowMs();
    var id = 'custom:$now';
    var suffix = 1;
    while (_persistentGroups.any((g) => g.groupId == id)) {
      id = 'custom:$now:${suffix++}';
    }
    _mutateV2(
      (data) => data.createCustomGroup(
        groupId: id,
        name: name,
        presentationType: _viewMode == _SourceViewMode.sourceGroups
            ? TabGroupPresentationType.cardGroup
            : TabGroupPresentationType.section,
        createdAt: now,
      ),
    );
  }

  Future<void> _renameGroup(OrganizedTabGroup entry) async {
    final group = entry.group;
    if (group == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: ValueKey('overview_rename_group_dialog_${entry.key}'),
        inputKey: ValueKey('overview_rename_group_input_${entry.key}'),
        cancelKey: ValueKey('overview_rename_group_cancel_${entry.key}'),
        confirmKey: ValueKey('overview_rename_group_confirm_${entry.key}'),
        title: 'Rename group'.tl,
        initialValue: group.nameOverride ?? entry.displayName,
        // Pinned: empty clears the override (B/source name returns).
        // Custom: empty is ignored by renameGroup (name kept).
        allowEmpty: true,
        labelText: 'Group name'.tl,
      ),
    );
    if (name == null || !mounted) return;
    // Group-level override only; B display prefs are never written.
    _mutateV2((data) => data.renameGroup(group.groupId, name));
  }

  Future<void> _dissolveCustomGroup(OrganizedTabGroup entry) async {
    final group = entry.group;
    if (group == null || !entry.isCustom) return;
    // Real members of the current pane only; other panes' tabs are
    // never closed or ungrouped from here.
    final memberIds = [for (final t in entry.tabs) t.id];
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: ValueKey('overview_dissolve_dialog_${entry.key}'),
        title: Text('Dissolve group'.tl),
        content: Text(
          '${entry.displayName} · ${memberIds.length} ${'tabs in this pane'.tl}',
        ),
        actions: [
          TextButton(
            key: ValueKey('overview_dissolve_cancel_${entry.key}'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('Cancel'.tl),
          ),
          TextButton(
            key: ValueKey('overview_dissolve_keep_${entry.key}'),
            onPressed: () => Navigator.of(dialogContext).pop('keep'),
            child: Text('Keep tabs'.tl),
          ),
          FilledButton(
            key: ValueKey('overview_dissolve_close_tabs_${entry.key}'),
            onPressed: () => Navigator.of(dialogContext).pop('close'),
            child: Text('Close member tabs'.tl),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'keep') {
      // Synchronous clear in one batch (2I): the async queued
      // assignTabGroup could land after the record removal below
      // and validate against a store that no longer has the group.
      widget.controller.performBatchOperation(() {
        for (final tab in widget.controller.tabs) {
          if (memberIds.contains(tab.id)) tab.groupId = null;
        }
        // Dissolve-keep shows members normally (auto re-derives);
        // no temp-ungrouped record may shield them.
        _updateTempIdsFor(
          widget.controller,
          (ids) => {...ids}..removeAll(memberIds),
        );
      });
    } else {
      for (final id in memberIds) {
        _closeTabById(id);
      }
    }
    // Dissolve clears the overlay memory and closes its window.
    _clearOverlayMemoryIf(group.groupId);
    _mutateV2((data) => data.dissolveCustomGroup(group.groupId));
  }

  /// Rename / convert form / dissolve-or-unpin menu for persistent
  /// groups (pinned + custom), plus Stage I-3 idle policy. Nonpinned
  /// auto entries get an idle-policy-only menu (SourceDisplayPrefs).
  Widget _buildGroupMenu(OrganizedTabGroup entry, {bool idle = false}) {
    final group = entry.group;
    final toCardGroup =
        group?.presentationType == TabGroupPresentationType.section;
    return PopupMenuButton<String>(
      key: ValueKey('overview_group_menu_${entry.key}'),
      tooltip: 'Group actions'.tl,
      icon: const Icon(Icons.more_vert_rounded, size: 16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      onSelected: (value) {
        // Stage I-3b: idle group menu is policy-only; rename/convert/
        // dissolve/unpin write operations are disabled in idle.
        if (idle && value != 'idlePolicy') return;
        switch (value) {
          case 'rename':
            _renameGroup(entry);
          case 'convert':
            if (group == null) return;
            _mutateV2(
              (data) => data.convertGroupPresentation(
                group.groupId,
                toCardGroup
                    ? TabGroupPresentationType.cardGroup
                    : TabGroupPresentationType.section,
              ),
            );
          case 'idlePolicy':
            _showGroupIdlePolicyDialog(entry);
          case 'dissolve':
            if (entry.isCustom) {
              _dissolveCustomGroup(entry);
            } else if (entry.sourceKey != null) {
              _togglePinSource(entry.sourceKey!);
            }
        }
      },
      itemBuilder: (_) => [
        if (group != null && !idle) ...[
          PopupMenuItem(
            key: ValueKey('overview_group_rename_${entry.key}'),
            value: 'rename',
            child: Text('Rename group'.tl),
          ),
          PopupMenuItem(
            key: ValueKey('overview_group_convert_${entry.key}'),
            value: 'convert',
            child: Text(
              toCardGroup
                  ? 'Convert to card group'.tl
                  : 'Convert to section'.tl,
            ),
          ),
        ],
        PopupMenuItem(
          key: const ValueKey('overview_group_menu_idle_policy'),
          value: 'idlePolicy',
          child: Text('Idle policy'.tl),
        ),
        if (group != null && !idle)
          PopupMenuItem(
            key: ValueKey('overview_group_dissolve_${entry.key}'),
            value: 'dissolve',
            child: Text(
              entry.isCustom ? 'Dissolve group'.tl : 'Unpin source'.tl,
            ),
          ),
      ],
    );
  }

  void _onComicSourceManagerChanged() {
    if (mounted) setState(() {});
  }

  /// Phase 1C-2F: the search field expands to the full row while it has
  /// focus or a non-empty query; otherwise it shares the row 50/50 with
  /// the idle entry card.
  bool get _searchExpanded =>
      _searchFocusNode.hasFocus || _searchQuery.isNotEmpty;

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  void _onCollapseStoreChanged() {
    if (!mounted) return;
    // A sibling pane loading its scoped prefs in initState notifies
    // during the build phase; defer instead of setState-during-build.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// Clear (✕) only clears the query: focus and view mode are kept, so
  /// a focused field stays expanded after clearing.
  void _clearSearchKeepFocus() {
    final hadFocus = _searchFocusNode.hasFocus;
    _searchController.clear();
    setState(() => _searchQuery = '');
    if (hadFocus) _searchFocusNode.requestFocus();
  }

  /// Exit search (←): clear the query and drop focus, restoring the
  /// 50/50 row. Idle/source view mode is deliberately untouched.
  void _exitSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
    _searchFocusNode.unfocus();
  }

  TabIdlePolicyContext _idlePolicyContext() {
    final settings = appdata.settings;
    return TabIdlePolicyContext(
      enabled: settings.tabIdleEnabled,
      defaultDays: settings.tabIdleThresholdDays,
      activeTabId: _currentActiveTabId(),
      exemptTabIds: settings.tabIdleExemptTabIds.toSet(),
      groups: _persistentGroups,
      displayPrefs: _displayPrefs,
      applyToAutoGroups: settings.tabIdleApplyToAutoGroups,
      applyToCustomGroups: settings.tabIdleApplyToCustomGroups,
      nullBaselineByTabId: settings.tabIdleNullBaselineForScope(_prefsScope),
    );
  }

  bool _persistentGroupHasAnyMember(
    OrganizedTabGroup entry,
    List<TabItem> allTabs,
  ) {
    final group = entry.group;
    if (group == null) return false;
    if (entry.isCustom) {
      return allTabs.any((t) => t.groupId == group.groupId);
    }
    // Pinned auto: members carry the source key and no custom group
    // that exists (custom membership wins in organizeTabGroups).
    final customIds = {
      for (final g in _persistentGroups)
        if (g.originType == TabGroupOriginType.custom) g.groupId,
    };
    final tempIds = _tempIdsFor(widget.controller);
    return allTabs.any(
      (t) =>
          !customIds.contains(t.groupId) &&
          !tempIds.contains(t.id) &&
          t.intent?.sourceKey == entry.sourceKey,
    );
  }

  /// Stage I-2: non-idle view tabs (strict mutual exclusion with the
  /// idle view). Home/active are exempt via the policy engine.
  List<TabItem> _activeViewTabs() {
    final all = widget.controller.tabs;
    final idleIds = {
      for (final t in idleTabsWithPolicy(
        all,
        ctx: _idlePolicyContext(),
        nowMs: _nowMs(),
      ))
        t.id,
    };
    if (idleIds.isEmpty) return all;
    return [
      for (final t in all)
        if (!idleIds.contains(t.id)) t,
    ];
  }

  /// Decision A: register first-seen baselines for untimestamped tabs
  /// in this pane scope; prune entries for closed/timestamped tabs.
  /// Non-build only (init/didUpdate/controller change, post-frame).
  void _syncNullBaselines() {
    if (!mounted) return;
    final settings = appdata.settings;
    final current = settings.tabIdleNullBaselineForScope(_prefsScope);
    final next = <String, int>{};
    final now = _nowMs();
    for (final tab in widget.controller.tabs) {
      if (tab.isHome || tab.lastActivatedAt != null) continue;
      next[tab.id] = current[tab.id] ?? now;
    }
    var same = next.length == current.length;
    if (same) {
      for (final e in next.entries) {
        if (current[e.key] != e.value) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    settings.setTabIdleNullBaselineForScope(_prefsScope, next);
    appdata.saveData(false);
  }

  void _scheduleNullBaselineSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncNullBaselines();
    });
  }

  /// Decision B: mark this pane's untimestamped eligible tabs idle.
  /// Only widget.controller.tabs are touched.
  void _markUntimestampedIdle() {
    final ctx = _idlePolicyContext();
    final now = _nowMs();
    final targets = untimestampedEligibleTabsOf(
      widget.controller.tabs,
      ctx: ctx,
      nowMs: now,
    );
    if (targets.isEmpty) return;
    for (final tab in targets) {
      final days = resolveTabIdleThresholdDays(tab, ctx: ctx)!;
      tab.lastActivatedAt = now - idleThresholdMsForDays(days);
    }
    final settings = appdata.settings;
    final baseline = {...settings.tabIdleNullBaselineForScope(_prefsScope)};
    for (final tab in targets) {
      baseline.remove(tab.id);
    }
    settings.setTabIdleNullBaselineForScope(_prefsScope, baseline);
    appdata.saveData(false);
    widget.controller.markTabsChangedExternally();
    if (mounted) setState(() {});
  }

  void _toggleIdleView() {
    // Idle is a temporary overlay: entering/leaving it never changes
    // the underlying three-state mode, search, or detail state.
    // Stage I-1: entering only invalidates the in-flight locate task;
    // it must not arm _locateSessionCancelled, so leaving idle does
    // not permanently lock out auto-locate for the session.
    if (!_isIdleView) _invalidateLocateTask();
    setState(() {
      _isIdleView = !_isIdleView;
      if (_isIdleView) {
        // Stage I-3b: default follows this pane's main mode.
        _idleSourceMode = _viewMode;
        _idleTimeBySource = false;
        _idleOverlayGroupId = null;
        _idleOverlayQuery = '';
        _idleCollapsedGroupKeys.clear();
      } else {
        _idleOverlayGroupId = null;
        _idleTimeBySource = false;
      }
    });
  }

  /// Stage I-3: exempt one idle tab; it immediately leaves the idle
  /// set and reappears in the non-idle view.
  void _exemptIdleTab(TabItem tab) {
    appdata.settings.setTabIdleExempt(tab.id, true);
    appdata.saveData(false);
    if (mounted) setState(() {});
  }

  /// Stage I-3: close-all idle with confirmation. Only the current
  /// pane's idle set is closed (home/active/exempt are never idle).
  Future<void> _confirmCloseAllIdle(List<TabItem> idleTabs) async {
    final ids = [for (final t in idleTabs) t.id];
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('overview_idle_close_all_dialog'),
        title: Text('Close all idle tabs'.tl),
        content: Text(
          'Close @count idle tabs?'.tlParams({'count': ids.length}),
        ),
        actions: [
          TextButton(
            key: const ValueKey('overview_idle_close_all_cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            key: const ValueKey('overview_idle_close_all_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Close all idle tabs'.tl),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    for (final id in ids) {
      _closeTabById(id);
    }
    setState(() => _idleOverlayGroupId = null);
  }

  /// Stage I-3: group idle policy dialog. Persistent groups persist
  /// on UnifiedTabGroup (V2); nonpinned source groups persist on
  /// SourceDisplayPrefs. Inherit/exempt/customDays(1..365).
  Future<void> _showGroupIdlePolicyDialog(OrganizedTabGroup entry) async {
    final group = entry.group;
    final sourceKey = entry.sourceKey;
    if (group == null &&
        (sourceKey == null || !isPinnableSourceKey(sourceKey))) {
      return;
    }
    var policy =
        group?.idlePolicy ??
        _displayPrefs[sourceKey]?.idlePolicy ??
        TabIdleGroupPolicy.inherit;
    var daysText =
        '${group?.idleDaysOverride ?? _displayPrefs[sourceKey]?.idleDaysOverride ?? appdata.settings.tabIdleThresholdDays}';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          key: const ValueKey('overview_idle_policy_dialog'),
          title: Text('Idle policy'.tl),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    key: const ValueKey('overview_idle_policy_inherit'),
                    label: Text('Follow global'.tl),
                    selected: policy == TabIdleGroupPolicy.inherit,
                    onSelected: (_) => setDialogState(
                      () => policy = TabIdleGroupPolicy.inherit,
                    ),
                  ),
                  ChoiceChip(
                    key: const ValueKey('overview_idle_policy_exempt'),
                    label: Text('Exempt from idle'.tl),
                    selected: policy == TabIdleGroupPolicy.exempt,
                    onSelected: (_) => setDialogState(
                      () => policy = TabIdleGroupPolicy.exempt,
                    ),
                  ),
                  ChoiceChip(
                    key: const ValueKey('overview_idle_policy_customDays'),
                    label: Text('Custom days'.tl),
                    selected: policy == TabIdleGroupPolicy.customDays,
                    onSelected: (_) => setDialogState(
                      () => policy = TabIdleGroupPolicy.customDays,
                    ),
                  ),
                ],
              ),
              if (policy == TabIdleGroupPolicy.customDays) ...[
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('overview_idle_policy_days'),
                  initialValue: daysText,
                  onChanged: (v) => daysText = v,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Custom days'.tl,
                    hintText: '1-365',
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              key: const ValueKey('overview_idle_policy_cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              key: const ValueKey('overview_idle_policy_save'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('Save'.tl),
            ),
          ],
        ),
      ),
    );
    final rawDays = int.tryParse(daysText.trim());
    if (saved != true || !mounted) return;
    final days = policy == TabIdleGroupPolicy.customDays
        ? (rawDays ?? appdata.settings.tabIdleThresholdDays).clamp(1, 365)
        : null;
    if (group != null) {
      _mutateV2(
        (data) => data.withGroups([
          for (final g in data.groups)
            if (g.groupId == group.groupId)
              g.copyWith(
                idlePolicy: policy,
                idleDaysOverride: days,
                clearIdleDaysOverride: days == null,
              )
            else
              g,
        ]),
      );
    } else {
      final prefs = {..._displayPrefs};
      final current = prefs[sourceKey] ?? const SourceDisplayPrefs();
      prefs[sourceKey!] = current.copyWith(
        idlePolicy: policy,
        idleDaysOverride: days,
        clearIdleDaysOverride: days == null,
      );
      appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs(
        prefs,
      );
      appdata.saveData(false);
      if (mounted) setState(() {});
    }
  }

  Widget _buildIdleToolbar(ColorScheme colors, List<TabItem> idleTabs) {
    // Stage I-3b: only idle-specific light buttons remain; the
    // three-state presentation is cycled by the shared top-bar
    // view-switch button inside idle.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              key: const ValueKey('overview_idle_mode_time_source'),
              label: Text('By time and source'.tl),
              selected: _idleTimeBySource,
              onSelected: (_) => setState(() {
                _idleTimeBySource = !_idleTimeBySource;
                _idleOverlayGroupId = null;
              }),
            ),
            const SizedBox(width: 16),
            TextButton.icon(
              key: const ValueKey('overview_idle_close_all'),
              onPressed: () => _confirmCloseAllIdle(idleTabs),
              icon: const Icon(Icons.delete_sweep_rounded, size: 16),
              label: Text('Close all idle tabs'.tl),
            ),
          ],
        ),
      ),
    );
  }

  List<OrganizedTabGroup> _idleOrganized(
    List<TabItem> tabs, {
    _SourceViewMode mode = _SourceViewMode.sourceGroups,
  }) => organizeTabGroups(
    tabs: tabs,
    groups: _persistentGroups,
    view: switch (mode) {
      _SourceViewMode.normal => TabOrganizationView.normal,
      _SourceViewMode.sourceSections => TabOrganizationView.sourceSections,
      _SourceViewMode.sourceGroups => TabOrganizationView.sourceGroups,
    },
    isKnownSource:
        widget.isKnownSource ?? (key) => ComicSource.find(key) != null,
    managerInitialized: widget.sourceManagerInitialized ?? _managerInitialized,
    sourceNameOf: widget.sourceNameOf ?? (key) => ComicSource.find(key)?.name,
    displayPrefs: _displayPrefs,
    tempUngroupedTabIds: _tempIdsFor(widget.controller),
  ).where((e) => e.tabs.isNotEmpty).toList();

  Widget _buildIdleTimeSourceView({
    required ColorScheme colors,
    required List<TabItem> filteredIdleTabs,
    required TabIdlePolicyContext idleCtx,
    required int idleNowMs,
    required int activeIndex,
    required double horizontalPadding,
    required double verticalPadding,
    required double spacing,
    required double cardWidth,
    required double defaultPaneAspectRatio,
  }) {
    final grouped = groupIdleTabsByTimeAndSource(
      filteredIdleTabs,
      ctx: idleCtx,
      nowMs: idleNowMs,
    );
    String bucketLabel(IdleTimeBucket bucket) => switch (bucket) {
      IdleTimeBucket.over30Days => '30+ days'.tl,
      IdleTimeBucket.days7To30 => '7-30 days'.tl,
      IdleTimeBucket.under7Days => 'Under 7 days'.tl,
    };
    return ListView(
      controller: _idleScrollController,
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: verticalPadding,
      ),
      children: [
        for (final bucketEntry in grouped.entries) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              bucketLabel(bucketEntry.key),
              key: ValueKey('overview_idle_bucket_${bucketEntry.key.name}'),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: colors.onSurface,
              ),
            ),
          ),
          for (final sourceEntry in bucketEntry.value.entries) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '${sourceEntry.key == 'Other' ? 'Other'.tl : (_displayPrefs[sourceEntry.key]?.displayName ?? (widget.sourceNameOf?.call(sourceEntry.key) ?? ComicSource.find(sourceEntry.key)?.name) ?? sourceEntry.key)} · ${sourceEntry.value.length}',
                key: ValueKey(
                  'overview_idle_time_source_${bucketEntry.key.name}_${sourceEntry.key}',
                ),
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final tab in sourceEntry.value)
                  SizedBox(
                    width: cardWidth,
                    child: _buildCardBody(
                      context: context,
                      tab: tab,
                      actualIndex: widget.controller.tabs.indexOf(tab),
                      isActive:
                          widget.controller.tabs.indexOf(tab) == activeIndex,
                      isReorderTarget: false,
                      defaultPaneAspectRatio: defaultPaneAspectRatio,
                      cardWidth: cardWidth,
                      idleAgeDays: idleAgeDaysOf(
                        tab,
                        ctx: idleCtx,
                        nowMs: idleNowMs,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  void _toggleSourceView() {
    if (_isIdleView) {
      // Stage I-3b: shared button cycles only this pane's idle
      // presentation. No _viewMode mutation, no scoped-prefs
      // persistence, no temp-ungrouped clearing, no locate work.
      setState(() {
        if (_idleTimeBySource) {
          _idleTimeBySource = false;
        } else {
          _idleSourceMode = switch (_idleSourceMode) {
            _SourceViewMode.normal => _SourceViewMode.sourceSections,
            _SourceViewMode.sourceSections => _SourceViewMode.sourceGroups,
            _SourceViewMode.sourceGroups => _SourceViewMode.normal,
          };
        }
        _idleOverlayGroupId = null;
      });
      return;
    }
    // Cancel the previous view's in-flight locate without setting
    // _locateSessionCancelled, so the newly entered view can run its
    // one-shot locate if not already located or user-scrolled.
    _invalidateLocateTask();
    if (_locateState == _AutoLocateState.locating) {
      _locateState = _AutoLocateState.idle;
    }
    _persistentLocateGeneration++;
    setState(() {
      _viewMode = switch (_viewMode) {
        _SourceViewMode.normal => _SourceViewMode.sourceSections,
        _SourceViewMode.sourceSections => _SourceViewMode.sourceGroups,
        _SourceViewMode.sourceGroups => _SourceViewMode.normal,
      };
      // B rule: switching view mode clears this pane's temp-ungrouped
      // records; tabs re-enter source auto-classification.
      _updateTempIdsFor(widget.controller, (_) => {});
      // Overlay memory is view-independent and kept (the window is
      // closed whenever the main view can be toggled).
    });
    _persistScopedPrefs();
    // Cancel any in-flight locate from the previous view.
    _orgLocateGeneration++;
    _orgLocateAttempts = 0;
    _orgLocateWaitFrames = 0;
    _orgLocateCalibrating = false;
    _orgLocateJumpCount = 0;
    _orgLocateLastDirection = 0;
    _orgLocateLastPixels = null;
    _orgLocateStallCount = 0;
    if ((_viewMode == _SourceViewMode.sourceSections ||
            _viewMode == _SourceViewMode.sourceGroups) &&
        !_orgLocatedViews.contains(_viewMode) &&
        !_userScrolledOrgViews.contains(_viewMode) &&
        !_locateSessionCancelled &&
        _searchQuery.trim().isEmpty &&
        !_overlayOpen) {
      _scheduleOrgLocate(_currentActiveTabId());
    }
  }

  /// Card-group tap / section title-entry: open the overlay and
  /// remember it (groupId only) for this (desktopId, pane).
  void _openGroupOverlay(OrganizedTabGroup entry, {bool fromMenu = false}) {
    // A whole-group long-press drag must never open the overlay
    // (tap race / stale hover timer while dragging the card).
    if (_groupDragging || (_menuSuppressDrop && !fromMenu)) return;
    final endedAt = _lastGroupDragEndedAt;
    if (!fromMenu &&
        endedAt != null &&
        _lastGroupDragEntryId == overlayGroupIdOf(entry) &&
        DateTime.now().difference(endedAt) <
            const Duration(milliseconds: 700)) {
      return;
    }
    _overviewSearchHadFocus = _searchFocusNode.hasFocus;
    _searchFocusNode.unfocus();
    final groupId = overlayGroupIdOf(entry);
    // Explicit open (tap / menu / tab hover-center) clears the latch.
    _overlayClosedLatch.remove(_overlayLatchKey(groupId));
    _setOverlayMemory(groupId);
    // Reopening the drag's origin group cancels the pending
    // drag-out landing; opening any other group must not clear it.
    if (groupId == _dragOriginGroupId) _pendingOverlayDragOut = null;
    setState(() {
      _overlayGroupId = groupId;
      _overlayOpen = true;
      _overlayHiddenForDrag = false;
      _overlayCachedEntry = entry;
      _groupDetailQuery = '';
      _groupDetailSearchController.clear();
    });
    _resetAndScheduleOverlayLocate(groupId: groupId);
  }

  /// Stage I-3b: open the shared group overlay in idle isolation:
  /// never writes _overlayMemory / tabGroupOverlayPrefs.
  void _openIdleGroupOverlay(OrganizedTabGroup entry) {
    _searchFocusNode.unfocus();
    setState(() {
      _idleOverlayGroupId = overlayGroupIdOf(entry);
      _idleOverlayQuery = '';
      _idleOverlaySearchController.clear();
    });
  }

  void _closeIdleGroupOverlay() {
    if (_idleOverlayGroupId == null) return;
    setState(() {
      _idleOverlayGroupId = null;
      _idleOverlayQuery = '';
      _idleOverlaySearchController.clear();
    });
    _restoreOverviewSearchFocus();
  }

  void _restoreOverviewSearchFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Overview search text was never overwritten by the overlay's
      // independent inner search; restore its focus if it had focus
      // before the overlay opened.
      if (_overviewSearchHadFocus) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  /// Outside tap / close button: close the window, KEEP the memory.
  void _closeGroupOverlayKeepMemory() {
    if (!_overlayOpen) return;
    if (_overlayGroupId != null) {
      _overlayClosedLatch.add(_overlayLatchKey(_overlayGroupId!));
    }
    _cancelHoverOpen();
    _cancelOverlayClose();
    _pendingOverlayDragOut = null;
    setState(() {
      _overlayOpen = false;
      _overlayHiddenForDrag = false;
    });
    if (!_locateSessionCancelled && _searchQuery.trim().isEmpty) {
      final activeTabId = _currentActiveTabId();
      if (activeTabId != null) {
        if (_viewMode == _SourceViewMode.sourceSections ||
            _viewMode == _SourceViewMode.sourceGroups) {
          if (!_userScrolledOrgViews.contains(_viewMode) &&
              !_orgLocatedViews.contains(_viewMode)) {
            _scheduleOrgLocate(activeTabId);
          }
        } else if (_viewMode == _SourceViewMode.normal) {
          final inFlatTabs =
              _lastNormalFlatTabs?.any((t) => t.id == activeTabId) ?? false;
          if (inFlatTabs) {
            _adoptLocateTarget(activeTabId, start: true);
          } else if (_persistentGroups.isNotEmpty &&
              !_persistentLocateCancelled &&
              !_persistentLocateDone) {
            _schedulePersistentLocate(activeTabId);
          }
        }
      }
    }
    _restoreOverviewSearchFocus();
  }

  /// Explicit back: close the window and CLEAR the memory.
  void _exitGroupOverlayBack() {
    _cancelHoverOpen();
    _cancelOverlayClose();
    _pendingOverlayDragOut = null;
    _setOverlayMemory(null);
    setState(() {
      _overlayOpen = false;
      _overlayGroupId = null;
      _overlayCachedEntry = null;
      _groupDetailQuery = '';
      _groupDetailSearchController.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_groupScrollController.hasClients) {
        _groupScrollController.jumpTo(0);
      }
    });
    _restoreOverviewSearchFocus();
  }

  /// Dissolve/unpin of [groupId]: clear its memory; close the window
  /// if it shows that group. Other groups' memory is untouched.
  void _clearOverlayMemoryIf(String groupId) {
    if (_overlayMemory == groupId) _setOverlayMemory(null);
    if (_overlayGroupId == groupId && _overlayOpen) {
      setState(() {
        _overlayOpen = false;
        _overlayGroupId = null;
        _overlayCachedEntry = null;
        _groupDetailQuery = '';
        _groupDetailSearchController.clear();
      });
      _restoreOverviewSearchFocus();
    } else if (_overlayGroupId == groupId) {
      _overlayGroupId = null;
      _overlayCachedEntry = null;
    }
  }

  // ---- Phase 1C-2H.4 drag attribution + temp-ungrouped (B rule) ----
  // Records are read/written per (desktopId, pane) on every use (no
  // cached copy), so a cross-pane drop can delete the origin pane's
  // record and the origin overview rebuilds from the same source.
  // Formal desktops persist in tabTempUngroupedPrefs (local-only);
  // temporary shells keep them in the in-memory store. No cleanup is
  // ever based on a tab being currently missing: there is no reliable
  // hydration-completion signal (_suppressHydration only suppresses
  // topology notifications), so possibly-stale records are retained
  // until tab close / view-mode switch / drag into a group.
  bool _isKnownSourceKey(String key) =>
      widget.isKnownSource?.call(key) ?? ComicSource.find(key) != null;

  Set<String> get _pinnedSourceKeys => {
    for (final g in _persistentGroups)
      if (g.isPinned && g.sourceKey != null) g.sourceKey!,
  };

  String _tempScopeOf(TabPaneController c) => sourcePrefsScopeKey(
    desktopId: c.desktopId,
    paneName: c.name,
    temporaryIdentity: c,
  );

  Set<String> _tempIdsFor(TabPaneController c) {
    if (isTemporaryDesktopId(c.desktopId)) {
      return SourceGroupCollapseStore.instance.tempUngroupedIn(_tempScopeOf(c));
    }
    return tempUngroupedTabIdsIn(
      appdata.settings[tabTempUngroupedPrefsKey],
      desktopId: c.desktopId!,
      paneName: normalizeSourcePaneName(c.name),
    );
  }

  void _updateTempIdsFor(
    TabPaneController c,
    Set<String> Function(Set<String> current) update,
  ) {
    if (isTemporaryDesktopId(c.desktopId)) {
      final scope = _tempScopeOf(c);
      SourceGroupCollapseStore.instance.setTempUngroupedIn(
        scope,
        update(SourceGroupCollapseStore.instance.tempUngroupedIn(scope)),
      );
      return;
    }
    appdata.settings[tabTempUngroupedPrefsKey] = encodeTempUngroupedUpdate(
      appdata.settings[tabTempUngroupedPrefsKey],
      desktopId: c.desktopId!,
      paneName: normalizeSourcePaneName(c.name),
      update: update,
    );
    appdata.saveData(false);
  }

  // Set while a cross-source-rejected target is hovered, so the
  // whole-pane cross-pane target (an ancestor DragTarget, which would
  // otherwise also accept) rejects the same landing. Cleared on leave.
  bool _dragRejectedHover = false;
  String? _pendingRejectNotice;

  // ---- Phase 1C-2I drag-session state (in-memory only) ----
  // Tab drag: hover-open timer/feedback, overlay close debounce,
  // offstage proxy so dragging out of the overlay keeps one
  // continuous Draggable session over the main overview.
  bool _tabDragging = false;
  String? _draggingTabId;
  bool _dragStartedInOverlay = false;
  String? _dragOriginGroupId;
  bool _overlayHiddenForDrag = false;
  TabDragPayload? _pendingOverlayDragOut;
  Timer? _hoverOpenTimer;
  String? _hoverOpenKey;
  Timer? _overlayCloseTimer;
  // Stage A.1 two independent reopen guards: suppression lasts
  // while the pointer stays on the original group (cleared when
  // target != that group); cooldown is a fixed 600ms window from
  // drag-out close, NOT cleared by target becoming null, blocking
  // A -> blank -> A edge sway. Both cleared at session start/end.
  String? _hoverSuppressedGroupId;
  String? _hoverCooldownGroupId;
  Timer? _hoverCooldownTimer;
  int _hoverCooldownGeneration = 0;
  final GlobalKey _overlayWindowKey = GlobalKey();
  final GlobalKey _bottomBarKey = GlobalKey();
  bool _hasVisibleUngrouped = false;
  // Group drag: original order + REAL placeholder preview order.
  // Preview lives only here; drop commits once, cancel discards.
  bool _groupDragging = false;
  OrganizedTabGroup? _groupDragSource;
  List<String> _groupDragOriginalOrder = const [];
  Map<String, GroupSortZone> _groupDragZones = const {};
  List<String>? _groupPreviewOrder;
  String? _groupHintKey;
  GroupDropMode? _groupHintMode;
  bool _groupDropHandled = false;
  // Stationary long-press menu (Chrome-like): pointer held in place
  // past stationaryMenuDelay opens an anchored menu; moving first
  // keeps the drag. While the menu is up, drops are suppressed.
  Timer? _stationaryMenuTimer;
  int _stationaryMenuGeneration = 0;
  Offset? _stationaryPointerDown;
  double _dragTravel = 0;
  bool _menuSuppressDrop = false;
  DateTime? _lastGroupDragEndedAt;
  String? _lastGroupDragEntryId;

  void _cancelHoverOpen() {
    _hoverOpenTimer?.cancel();
    _hoverOpenTimer = null;
    if (_hoverOpenKey != null && mounted) {
      setState(() => _hoverOpenKey = null);
    } else {
      _hoverOpenKey = null;
    }
  }

  void _cancelOverlayClose() {
    _overlayCloseTimer?.cancel();
    _overlayCloseTimer = null;
  }

  bool _pointerOverBottomBar(Offset global) {
    final box = _bottomBarKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  bool _pointerInsideOverlayWindow(Offset global) {
    final box = _overlayWindowKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final origin = box.localToGlobal(Offset.zero);
    return (origin & box.size).contains(global);
  }

  /// Debounced auto-close while a tab drag leaves the overlay: the
  /// window goes offstage (proxy) instead of unmounting, so the
  /// in-flight Draggable and its landing callbacks survive.
  void _scheduleOverlayCloseForDrag(TabDragPayload payload) {
    if (!_overlayOpen || _overlayHiddenForDrag) return;
    if (_overlayCloseTimer?.isActive ?? false) return;
    _overlayCloseTimer = Timer(_GroupDragParams.overlayCloseDebounce, () {
      _overlayCloseTimer = null;
      if (!mounted || !_tabDragging || !_overlayOpen) return;
      final member =
          _overlayCachedEntry?.tabs.any((t) => t.id == payload.tab.id) ?? false;
      final closedId = _overlayGroupId;
      if (closedId != null) {
        _hoverSuppressedGroupId = closedId;
        _hoverCooldownGroupId = closedId;
        _hoverCooldownTimer?.cancel();
        final generation = ++_hoverCooldownGeneration;
        late final Timer timer;
        timer = Timer(_GroupDragParams.hoverReopenCooldown, () {
          if (!mounted) return;
          if (generation != _hoverCooldownGeneration) return;
          if (!identical(_hoverCooldownTimer, timer)) return;
          _hoverCooldownTimer = null;
          _hoverCooldownGroupId = null;
          // Expiry clears cooldown only, never suppression.
        });
        _hoverCooldownTimer = timer;
      }
      setState(() {
        _overlayHiddenForDrag = true;
        // Only a real member dragged out becomes the B-rule
        // drag-out landing; a hover-opened overlay closing under a
        // foreign tab is a plain cancel, never a temp-ungroup.
        if (member) _pendingOverlayDragOut = payload;
      });
    });
  }

  void _clearHoverReopenGuards() {
    _hoverSuppressedGroupId = null;
    _hoverCooldownGroupId = null;
    _hoverCooldownGeneration++;
    _hoverCooldownTimer?.cancel();
    _hoverCooldownTimer = null;
  }

  void _finishOverlayDragSession() {
    _clearHoverReopenGuards();
    _cancelHoverOpen();
    _cancelOverlayClose();
    if (_overlayHiddenForDrag && mounted) {
      if (_overlayGroupId != null) {
        _overlayClosedLatch.add(_overlayLatchKey(_overlayGroupId!));
      }
      setState(() {
        _overlayOpen = false;
        _overlayHiddenForDrag = false;
      });
    }
  }

  /// Merge identity migration: overlay memory pointing at the
  /// dissolved/converted source follows to the result group; memory
  /// pointing elsewhere is untouched.
  void _migrateOverlayMemory(String fromId, String toId) {
    if (fromId == toId) return;
    if (_overlayMemory == fromId) _setOverlayMemory(toId);
    if (_overlayGroupId == fromId) _overlayGroupId = toId;
  }

  TabDropOutcome _outcomeFor(TabDragPayload payload, OrganizedTabGroup? t) =>
      evaluateTabDrop(
        tab: payload.tab,
        target: t,
        isKnownSource: _isKnownSourceKey,
        pinnedSourceKeys: _pinnedSourceKeys,
      );

  bool _canAcceptDrop(
    TabDragPayload payload,
    OrganizedTabGroup? target, {
    bool acceptNoOp = true,
    bool isOverlayScrim = false,
  }) {
    // Scrim landing only ungroups a real member dragged out of the
    // overlay; a foreign tab over a hover-opened overlay's scrim is
    // a no-place cancel, never a temp-ungroup.
    if (isOverlayScrim && !_dragStartedInOverlay) return false;
    final payloadDesktopId =
        payload.desktopId ?? payload.sourceController.desktopId;
    if (payloadDesktopId != widget.controller.desktopId) return false;
    final crossPane = payload.sourceController != widget.controller;
    if (crossPane && !widget.allowCrossPaneDrag) return false;
    final outcome = _outcomeFor(payload, target);
    if (outcome == TabDropOutcome.rejectedCrossSource) {
      _dragRejectedHover = true;
      _pendingRejectNotice = 'Cannot move tab to a different source group'.tl;
      return false;
    }
    if (outcome == TabDropOutcome.noOp && !acceptNoOp && !crossPane) {
      return false;
    }
    return true;
  }

  /// Apply an accepted drop. Cross-pane uses the existing same-
  /// instance moveTabTo (no tab_system change); the origin temp
  /// record is deleted and never follows the tab. Custom assignment
  /// writes TabItem.groupId directly: TabSessionManager.assignTabGroup
  /// validates against the old tabGroups key only and would null out
  /// V2-only custom ids (restore-side validate is a known blocked
  /// residual, see 2H.4 evidence). Controller order is never changed
  /// here except moveTabTo's existing cross-pane behavior.
  void _acceptDrop(TabDragPayload payload, OrganizedTabGroup? target) {
    _dragRejectedHover = false;
    // Quick drop on a group joins directly; the pending hover-open
    // must not fire afterwards.
    _cancelHoverOpen();
    _cancelOverlayClose();
    _pendingOverlayDragOut = null;
    final tab = payload.tab;
    final origin = payload.sourceController;
    final crossPane = origin != widget.controller;
    final outcome = _outcomeFor(payload, target);
    var originHadTemp = false;
    if (crossPane) {
      originHadTemp = _tempIdsFor(origin).contains(tab.id);
      if (originHadTemp) {
        _updateTempIdsFor(origin, (ids) => {...ids}..remove(tab.id));
      }
      origin.moveTabTo(widget.controller, tab);
    }
    // performBatchOperation notifies listeners + topology (session
    // persistence) once for the attribution mutation.
    widget.controller.performBatchOperation(() {
      switch (outcome) {
        case TabDropOutcome.assignCustom:
          tab.groupId = target!.group!.groupId;
          _updateTempIdsFor(
            widget.controller,
            (ids) => {...ids}..remove(tab.id),
          );
        case TabDropOutcome.derivedAuto:
          tab.groupId = null;
          _updateTempIdsFor(
            widget.controller,
            (ids) => {...ids}..remove(tab.id),
          );
        case TabDropOutcome.tempUngroup:
          tab.groupId = null;
          _updateTempIdsFor(widget.controller, (ids) => {...ids, tab.id});
        case TabDropOutcome.noOp:
        case TabDropOutcome.rejectedCrossSource:
          break;
      }
    });
    if (mounted) {
      setState(() {
        _tabDragging = false;
        _draggingTabId = null;
        _dragStartedInOverlay = false;
        _dragOriginGroupId = null;
      });
    }
    if (crossPane && originHadTemp && mounted) {
      _showOverviewNotice(
        context,
        'Temporary ungrouping does not follow across panels'.tl,
      );
    }
  }

  void _onTabDragEnd(DraggableDetails details) {
    _stationaryMenuGeneration++;
    _stationaryMenuTimer?.cancel();
    _stationaryMenuTimer = null;
    final notice = _pendingRejectNotice;
    _pendingRejectNotice = null;
    _dragRejectedHover = false;
    // Dragged out of the overlay (auto-closed offstage) and released
    // over the main overview without a nested target accepting:
    // that is the drag-out-to-ungroup landing (B rule), same
    // continuous session.
    final dragOut = _pendingOverlayDragOut;
    _pendingOverlayDragOut = null;
    if (dragOut != null && !details.wasAccepted) {
      _acceptDrop(dragOut, null);
    }
    _finishOverlayDragSession();
    if (mounted && _tabDragging) {
      setState(() {
        _tabDragging = false;
        _draggingTabId = null;
        _dragStartedInOverlay = false;
        _dragOriginGroupId = null;
      });
    }
    if (!details.wasAccepted && notice != null && mounted) {
      _showOverviewNotice(context, notice);
    }
  }

  /// Hover attribution for tab drags (2I): dwell on a main-overview
  /// group auto-opens its overlay; leaving the overlay window over
  /// the scrim schedules the debounced auto-close. Incompatible
  /// (cross-source) hover never opens and shows no-place feedback
  /// through the rejected border/label in [_dropTarget].
  void _onTabDragMove(
    DragTargetDetails<TabDragPayload> details,
    OrganizedTabGroup? target, {
    bool isOverlayScrim = false,
  }) {
    if (isOverlayScrim) {
      if (_pointerInsideOverlayWindow(details.offset)) {
        _cancelOverlayClose();
      } else {
        _scheduleOverlayCloseForDrag(details.data);
      }
      return;
    }
    if (target == null) {
      // Suppression clears on leaving; cooldown does NOT.
      _hoverSuppressedGroupId = null;
      return;
    }
    if (_overlayOpen && !_overlayHiddenForDrag) {
      // Inside the open overlay window: returning cancels close.
      if (_overlayGroupId == overlayGroupIdOf(target)) {
        _cancelOverlayClose();
      }
      return;
    }
    if (target.kind == OrganizedGroupKind.other ||
        target.kind == OrganizedGroupKind.flat) {
      return;
    }
    final targetId = groupDragIdOf(target);
    // Degradation (explicit): while drag-out hidden, hover-opening a
    // DIFFERENT group g2 is deferred — dual keepalive of g1's
    // Draggable subtree plus g2's window cannot be done safely
    // without a second overlay proxy/key. Quick drop onto g2 and
    // reopening origin g1 remain supported.
    if (_overlayHiddenForDrag &&
        _dragOriginGroupId != null &&
        targetId != _dragOriginGroupId) {
      return;
    }
    if (_groupDragging) return;
    // Never hover-open the dragged tab's OWN group (incl. temp-
    // ungrouped members absent from target.tabs, and autoSource
    // membership by sourceKey): that is the active/dragged tab's
    // overlay auto-opening under the pointer.
    final dragged = details.data.tab;
    final ownGroup =
        target.tabs.any((t) => t.id == dragged.id) ||
        (target.group != null && dragged.groupId == target.group!.groupId) ||
        (target.sourceKey != null &&
            tabStableSourceKey(dragged) == target.sourceKey);
    if (ownGroup &&
        !(_overlayHiddenForDrag && targetId == _dragOriginGroupId)) {
      return;
    }
    _stationaryMenuGeneration++;
    _stationaryMenuTimer?.cancel();
    _stationaryMenuTimer = null;
    if (_outcomeFor(details.data, target) ==
        TabDropOutcome.rejectedCrossSource) {
      return;
    }
    final id = targetId;
    if (_hoverSuppressedGroupId != null && _hoverSuppressedGroupId != id) {
      _hoverSuppressedGroupId = null;
    }
    if (_hoverSuppressedGroupId == id) return;
    if (_hoverCooldownGroupId == id &&
        (_hoverCooldownTimer?.isActive ?? false)) {
      return;
    }
    if (_hoverOpenKey == id && (_hoverOpenTimer?.isActive ?? false)) return;
    _hoverOpenTimer?.cancel();
    setState(() => _hoverOpenKey = id);
    final entry = target;
    _hoverOpenTimer = Timer(_GroupDragParams.hoverOpenDelay, () {
      _hoverOpenTimer = null;
      if (!mounted ||
          !_tabDragging ||
          _groupDragging ||
          (_overlayOpen && !_overlayHiddenForDrag)) {
        return;
      }
      if (_hoverOpenKey != id) return;
      setState(() => _hoverOpenKey = null);
      _openGroupOverlay(entry);
    });
  }

  /// DragTarget for one organized entry (or the ungrouped landing
  /// when [target] is null) with landing feedback: primary border for
  /// an acceptable hover, error border for a rejected cross-source
  /// hover.
  Widget _dropTarget({
    required OrganizedTabGroup? target,
    required Widget child,
    Key? key,
    bool acceptNoOp = true,
    bool isOverlayScrim = false,
    bool enabled = true,
  }) {
    if (!enabled) return KeyedSubtree(key: key, child: child);
    return DragTarget<TabDragPayload>(
      key: key,
      hitTestBehavior: HitTestBehavior.translucent,
      // Scrim must stay a candidate even for a foreign tab that
      // hover-opened the overlay: DragTarget.onMove only fires for
      // candidates, and drag-out auto-close is driven from onMove.
      // The landing itself is guarded in onAcceptWithDetails.
      onWillAcceptWithDetails: (details) =>
          isOverlayScrim ||
          _canAcceptDrop(
            details.data,
            target,
            acceptNoOp: acceptNoOp,
            isOverlayScrim: isOverlayScrim,
          ),
      onMove: (details) {
        _onTabDragMove(details, target, isOverlayScrim: isOverlayScrim);
      },
      onLeave: (details) {
        _dragRejectedHover = false;
        // Leaving the open overlay window during a tab drag closes
        // it (debounced, offstage proxy), even if the scrim target
        // never becomes candidate under the pointer.
        if (_tabDragging &&
            _overlayOpen &&
            !_overlayHiddenForDrag &&
            target != null &&
            _overlayGroupId == overlayGroupIdOf(target) &&
            details != null) {
          _scheduleOverlayCloseForDrag(details);
        }
        if (target != null &&
            _hoverSuppressedGroupId == groupDragIdOf(target)) {
          _hoverSuppressedGroupId = null;
        }
        if (target != null && _hoverOpenKey == groupDragIdOf(target)) {
          _cancelHoverOpen();
        }
      },
      onAcceptWithDetails: (details) {
        if (_menuSuppressDrop) return;
        // Foreign tab released on the scrim of a hover-opened
        // overlay: plain cancel, never temp-ungroup.
        if (isOverlayScrim && !_dragStartedInOverlay) return;
        _acceptDrop(details.data, target);
      },
      builder: (context, candidateData, rejectedData) {
        final colors = Theme.of(context).colorScheme;
        return Stack(
          children: [
            child,
            if ((candidateData.isNotEmpty &&
                    !(isOverlayScrim && !_dragStartedInOverlay)) ||
                rejectedData.isNotEmpty ||
                (target != null && _hoverOpenKey == groupDragIdOf(target)))
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    key:
                        target != null && _hoverOpenKey == groupDragIdOf(target)
                        ? ValueKey('overview_hover_open_feedback_${target.key}')
                        : null,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: rejectedData.isNotEmpty
                            ? colors.error
                            : colors.primary,
                        width: 3,
                      ),
                      color:
                          (rejectedData.isNotEmpty
                                  ? colors.error
                                  : colors.primary)
                              .withValues(alpha: 0.08),
                    ),
                    child: rejectedData.isNotEmpty
                        ? Align(
                            alignment: Alignment.topCenter,
                            child: Container(
                              margin: const EdgeInsets.only(top: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.errorContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Cannot move tab to a different source group'
                                    .tl,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: colors.onErrorContainer,
                                ),
                              ),
                            ),
                          )
                        : (target != null &&
                              _hoverOpenKey == groupDragIdOf(target))
                        ? Align(
                            alignment: Alignment.topCenter,
                            child: Container(
                              margin: const EdgeInsets.only(top: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Release to join group'.tl,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: colors.onPrimary,
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _dragFeedback(TabItem tab, ColorScheme colors) => Material(
    elevation: 8,
    borderRadius: BorderRadius.circular(16),
    color: colors.surfaceContainerHighest,
    shadowColor: Colors.black.withValues(alpha: 0.3),
    child: Container(
      width: 200,
      height: 160,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.primary, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(tab.icon ?? Icons.tab, size: 16, color: colors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tab.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: colors.onSurface,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Center(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.primaryContainer,
              ),
              child: Icon(
                tab.icon ?? Icons.tab,
                size: 26,
                color: colors.onPrimaryContainer,
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    ),
  );

  /// Listener wrapper: stationary long-press opens [menu] anchored
  /// at the pointer; movement beyond slop cancels it so the
  /// long-press drag proceeds untouched.
  Widget _stationaryMenuWrap(Widget child, void Function(Offset) menu) {
    return Listener(
      onPointerDown: (event) {
        if (event.buttons & kSecondaryMouseButton != 0) {
          _menuSuppressDrop = true;
          menu(event.position);
          return;
        }
        _stationaryMenuTimer?.cancel();
        _stationaryPointerDown = event.position;
        _dragTravel = 0;
        final downAt = event.position;
        final generation = ++_stationaryMenuGeneration;
        _stationaryMenuTimer = Timer(_GroupDragParams.stationaryMenuDelay, () {
          if (generation != _stationaryMenuGeneration) return;
          _stationaryMenuTimer = null;
          if (!mounted || _stationaryPointerDown == null) return;
          // Drag already moved onto a target (hint/hover/preview
          // changed): this is a drag, not a stationary menu press.
          if ((_groupHintKey != null &&
                  _groupDragSource != null &&
                  _groupHintKey != _groupDragSource!.key) ||
              _hoverOpenKey != null) {
            return;
          }
          final preview = _groupPreviewOrder;
          if (preview != null &&
              preview.join('|') != _groupDragOriginalOrder.join('|')) {
            return;
          }
          _menuSuppressDrop = true;
          if (_groupDragging) _clearGroupDragState(recordEnd: false);
          menu(downAt);
        });
      },
      onPointerMove: (event) {
        final down = _stationaryPointerDown;
        if (down != null &&
            (event.position - down).distance >
                _GroupDragParams.stationaryMenuSlop) {
          _stationaryMenuGeneration++;
          _stationaryMenuTimer?.cancel();
          _stationaryMenuTimer = null;
        }
      },
      onPointerUp: (_) {
        _stationaryMenuTimer?.cancel();
        _stationaryMenuTimer = null;
        _stationaryPointerDown = null;
      },
      onPointerCancel: (_) {
        _stationaryMenuTimer?.cancel();
        _stationaryMenuTimer = null;
        _stationaryPointerDown = null;
      },
      child: child,
    );
  }

  void _onDragUpdateForMenu(DragUpdateDetails details) {
    _dragTravel += details.delta.distance;
    if (_dragTravel > _GroupDragParams.stationaryMenuSlop) {
      _stationaryMenuGeneration++;
      _stationaryMenuTimer?.cancel();
      _stationaryMenuTimer = null;
    }
  }

  RelativeRect _menuPosition(Offset global) {
    final overlayBox =
        Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    final size = overlayBox?.size ?? MediaQuery.of(context).size;
    return RelativeRect.fromRect(
      Rect.fromLTWH(global.dx, global.dy, 1, 1),
      Offset.zero & size,
    );
  }

  List<OrganizedTabGroup> _menuTargetGroups() {
    final org = organizeTabGroups(
      tabs: widget.controller.tabs,
      groups: _persistentGroups,
      view: TabOrganizationView.sourceGroups,
      isKnownSource: widget.isKnownSource ?? (k) => ComicSource.find(k) != null,
      managerInitialized:
          widget.sourceManagerInitialized ?? _managerInitialized,
      sourceNameOf: widget.sourceNameOf ?? (k) => ComicSource.find(k)?.name,
      displayPrefs: _displayPrefs,
      tempUngroupedTabIds: _tempIdsFor(widget.controller),
    );
    return org;
  }

  Future<void> _createGroupWithTab(
    TabItem tab,
    TabGroupPresentationType form,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: const ValueKey('overview_create_group_dialog'),
        inputKey: const ValueKey('overview_create_group_input'),
        cancelKey: const ValueKey('overview_create_group_cancel'),
        confirmKey: const ValueKey('overview_create_group_confirm'),
        title: 'New group'.tl,
        initialValue: '',
        fallbackOnEmpty: 'New group'.tl,
        labelText: 'Group name'.tl,
      ),
    );
    if (name == null || !mounted) return;
    final now = _nowMs();
    var id = 'custom:$now';
    var suffix = 1;
    while (_persistentGroups.any((g) => g.groupId == id)) {
      id = 'custom:$now:${suffix++}';
    }
    _mutateV2(
      (data) => data.createCustomGroup(
        groupId: id,
        name: name,
        presentationType: form,
        createdAt: now,
      ),
    );
    widget.controller.performBatchOperation(() => tab.groupId = id);
    if (mounted) setState(() {});
  }

  void _classifyTabInto(TabItem tab, OrganizedTabGroup target) {
    if (target.isCustom) {
      widget.controller.performBatchOperation(() {
        tab.groupId = target.group!.groupId;
        _updateTempIdsFor(widget.controller, (ids) => {...ids}..remove(tab.id));
      });
    } else if (target.sourceKey != null &&
        tabStableSourceKey(tab) == target.sourceKey) {
      widget.controller.performBatchOperation(() {
        tab.groupId = null;
        _updateTempIdsFor(widget.controller, (ids) => {...ids}..remove(tab.id));
      });
    } else {
      _showOverviewNotice(
        context,
        'Cannot move tab to a different source group'.tl,
      );
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _showTabMenu(TabItem tab, Offset global) async {
    final targets = _menuTargetGroups()
        .where(
          (e) =>
              e.kind != OrganizedGroupKind.other &&
              e.kind != OrganizedGroupKind.flat,
        )
        .toList();
    final selected = await showMenu<String>(
      context: context,
      position: _menuPosition(global),
      items: [
        PopupMenuItem(
          key: ValueKey('overview_tab_menu_close_${tab.id}'),
          value: 'close',
          child: Text('Close tab'.tl),
        ),
        const PopupMenuDivider(),
        for (final e in targets)
          PopupMenuItem(
            key: ValueKey('overview_tab_menu_into_${tab.id}_${e.key}'),
            value: 'into:${groupDragIdOf(e)}',
            child: Text('${'Add to group'.tl}: ${_entryName(e)}'),
          ),
        PopupMenuItem(
          key: ValueKey('overview_tab_menu_new_card_${tab.id}'),
          value: 'newCard',
          child: Text('New card group'.tl),
        ),
        PopupMenuItem(
          key: ValueKey('overview_tab_menu_new_section_${tab.id}'),
          value: 'newSection',
          child: Text('New section group'.tl),
        ),
      ],
    );
    _menuSuppressDrop = false;
    if (!mounted || selected == null) return;
    if (selected == 'close') {
      _closeTabById(tab.id);
    } else if (selected == 'newCard') {
      await _createGroupWithTab(tab, TabGroupPresentationType.cardGroup);
    } else if (selected == 'newSection') {
      await _createGroupWithTab(tab, TabGroupPresentationType.section);
    } else if (selected.startsWith('into:')) {
      final id = selected.substring(5);
      for (final e in targets) {
        if (groupDragIdOf(e) == id) _classifyTabInto(tab, e);
      }
    }
  }

  Future<void> _showGroupMenu(OrganizedTabGroup entry, Offset global) async {
    final targets = _menuTargetGroups()
        .where(
          (e) =>
              groupDragIdOf(e) != groupDragIdOf(entry) &&
              e.kind != OrganizedGroupKind.other &&
              e.kind != OrganizedGroupKind.flat,
        )
        .toList();
    final selected = await showMenu<String>(
      context: context,
      position: _menuPosition(global),
      items: [
        PopupMenuItem(
          key: ValueKey('overview_group_menu_open_${entry.key}'),
          value: 'open',
          child: Text('Open group'.tl),
        ),
        if (entry.isPersistent)
          PopupMenuItem(
            key: ValueKey('overview_group_menu_rename_${entry.key}'),
            value: 'rename',
            child: Text('Rename group'.tl),
          ),
        PopupMenuItem(
          key: ValueKey('overview_group_menu_close_${entry.key}'),
          value: 'closeTabs',
          child: Text('Close group tabs'.tl),
        ),
        if (entry.isCustom)
          PopupMenuItem(
            key: ValueKey('overview_group_menu_dissolve_${entry.key}'),
            value: 'dissolve',
            child: Text('Dissolve group'.tl),
          )
        else if (entry.isPinned)
          PopupMenuItem(
            key: ValueKey('overview_group_menu_unpin_${entry.key}'),
            value: 'unpin',
            child: Text('Unpin source'.tl),
          )
        else if (_isAutoEntry(entry))
          PopupMenuItem(
            key: ValueKey('overview_group_menu_pin_${entry.key}'),
            value: 'pin',
            child: Text('Pin source'.tl),
          ),
        const PopupMenuDivider(),
        for (final e in targets)
          PopupMenuItem(
            key: ValueKey('overview_group_menu_merge_${entry.key}_${e.key}'),
            value: 'merge:${groupDragIdOf(e)}',
            child: Text('${'Merge into group'.tl}: ${_entryName(e)}'),
          ),
        PopupMenuItem(
          key: ValueKey('overview_group_menu_new_${entry.key}'),
          value: 'newGroup',
          child: Text('New group'.tl),
        ),
      ],
    );
    _menuSuppressDrop = false;
    if (!mounted || selected == null) return;
    switch (selected) {
      case 'open':
        _openGroupOverlay(entry, fromMenu: true);
      case 'rename':
        await _renameGroup(entry);
      case 'closeTabs':
        for (final t in [...entry.tabs]) {
          _closeTabById(t.id);
        }
      case 'dissolve':
        await _dissolveCustomGroup(entry);
      case 'unpin':
      case 'pin':
        _togglePinSource(entry.sourceKey!);
      case 'newGroup':
        await _createCustomGroup();
      default:
        if (selected.startsWith('merge:')) {
          final id = selected.substring(6);
          for (final e in targets) {
            if (groupDragIdOf(e) == id) _mergeGroups(entry, e);
          }
        }
    }
  }

  /// Long-press draggable tab card (section / persistent / overlay /
  /// preview cell). Same payload as the flat grid and tab bar, so
  /// cross-pane and cross-group drops share one attribution path.
  Widget _draggableTab(
    TabItem tab, {
    required Widget child,
    bool fromOverlay = false,
    bool enabled = true,
  }) {
    if (!enabled) return child;
    final effectiveChild = child;
    final colors = Theme.of(context).colorScheme;
    return _stationaryMenuWrap(
      LongPressDraggable<TabDragPayload>(
        data: TabDragPayload(
          sourceController: widget.controller,
          tab: tab,
          desktopId: widget.controller.desktopId,
        ),
        delay: _GroupDragParams.longPressDelay,
        hapticFeedbackOnStart: true,
        feedback: _dragFeedback(tab, colors),
        childWhenDragging: Opacity(opacity: 0.25, child: effectiveChild),
        onDragStarted: () {
          if (mounted) {
            _clearHoverReopenGuards();
            setState(() {
              _tabDragging = true;
              _draggingTabId = tab.id;
              _dragStartedInOverlay = fromOverlay && _overlayOpen;
              _dragOriginGroupId = _dragStartedInOverlay
                  ? _overlayGroupId
                  : null;
            });
          }
        },
        onDragUpdate: _onDragUpdateForMenu,
        onDragEnd: _onTabDragEnd,
        child: effectiveChild,
      ),
      (global) => _showTabMenu(tab, global),
    );
  }

  // ---- Phase 1C-2I whole-group drag: reorder / merge / ungroup ----
  bool _isGroupDragSource(OrganizedTabGroup entry) =>
      _groupDragging &&
      _groupDragSource != null &&
      groupDragIdOf(_groupDragSource!) == groupDragIdOf(entry);

  /// Long-press drags the whole group. [ordered] is the visible
  /// display order at drag start; it seeds the in-memory preview.
  Widget _groupDraggable(
    OrganizedTabGroup entry,
    Widget child, {
    required List<OrganizedTabGroup> ordered,
    bool enabled = true,
  }) {
    if (!enabled || !isGroupDraggable(entry)) return child;
    final colors = Theme.of(context).colorScheme;
    return _stationaryMenuWrap(
      LongPressDraggable<_GroupDragPayload>(
        data: _GroupDragPayload(entry),
        // Pointer-anchored so DragTargetDetails.offset is the pointer,
        // making edge/center fraction computation exact.
        dragAnchorStrategy: pointerDragAnchorStrategy,
        delay: _GroupDragParams.longPressDelay,
        hapticFeedbackOnStart: true,
        feedback: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          color: colors.surfaceContainerHighest,
          child: Container(
            width: 180,
            height: 120,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.primary, width: 2),
            ),
            child: Text(
              '${_entryName(entry)} · ${entry.tabs.length}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: colors.onSurface,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: child),
        onDragStarted: () {
          _clearHoverReopenGuards();
          _cancelHoverOpen();
          _cancelOverlayClose();
          final draggable = [
            for (final e in ordered)
              if (isGroupDraggable(e)) e,
          ];
          setState(() {
            _groupDragging = true;
            _groupDragSource = entry;
            _groupDragOriginalOrder = [
              for (final e in draggable) groupDragIdOf(e),
            ];
            _groupDragZones = {
              for (final e in draggable) groupDragIdOf(e): groupSortZoneOf(e),
            };
            _groupPreviewOrder = List.of(_groupDragOriginalOrder);
            _groupHintKey = null;
            _groupHintMode = null;
            _groupDropHandled = false;
          });
        },
        onDragUpdate: _onDragUpdateForMenu,
        onDragEnd: (_) => _clearGroupDragState(),
        child: child,
      ),
      (global) => _showGroupMenu(entry, global),
    );
  }

  /// Group drop target: edge = insertion with REAL placeholder
  /// preview (layout reorders in memory), center = merge,
  /// cross-zone edge = snap to zone boundary, Other = no-place.
  /// [vertical] selects the fraction axis (section form stacks
  /// vertically; card form inserts horizontally).
  Widget _groupDropTarget({
    required OrganizedTabGroup entry,
    required Widget child,
    bool vertical = false,
    bool enabled = true,
  }) {
    if (!enabled) return child;
    return Builder(
      builder: (targetContext) => DragTarget<_GroupDragPayload>(
        hitTestBehavior: HitTestBehavior.translucent,
        onWillAcceptWithDetails: (d) =>
            isGroupDraggable(entry) &&
            groupDragIdOf(d.data.entry) != groupDragIdOf(entry),
        onMove: (d) {
          if (groupDragIdOf(d.data.entry) != groupDragIdOf(entry)) {
            _stationaryMenuGeneration++;
            _stationaryMenuTimer?.cancel();
            _stationaryMenuTimer = null;
          }
          // Bottom ungroup bar overlays the list: it takes
          // precedence over any group target beneath it.
          if (_pointerOverBottomBar(d.offset)) {
            if (_groupHintKey != null && mounted) {
              setState(() {
                _groupHintKey = null;
                _groupHintMode = null;
                _groupPreviewOrder = List.of(_groupDragOriginalOrder);
              });
            }
            return;
          }
          final source = _groupDragSource ?? d.data.entry;
          final box = targetContext.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return;
          final local = box.globalToLocal(d.offset);
          final fraction = vertical
              ? (box.size.height > 0 ? local.dy / box.size.height : 0.5)
              : (box.size.width > 0 ? local.dx / box.size.width : 0.5);
          final mode = evaluateGroupDrop(
            source: source,
            target: entry,
            fraction: fraction,
            edgeFraction: _GroupDragParams.edgeFraction,
          );
          final preview =
              mode == GroupDropMode.merge || mode == GroupDropMode.rejected
              ? List.of(_groupDragOriginalOrder)
              : groupReorderPreview(
                  orderedIds: _groupDragOriginalOrder,
                  zoneOf: _groupDragZones,
                  sourceId: groupDragIdOf(source),
                  targetId: groupDragIdOf(entry),
                  mode: mode,
                );
          final changed =
              _groupHintKey != entry.key ||
              _groupHintMode != mode ||
              preview.join('|') != (_groupPreviewOrder ?? const []).join('|');
          if (changed && mounted) {
            setState(() {
              _groupHintKey = entry.key;
              _groupHintMode = mode;
              _groupPreviewOrder = preview;
            });
          }
        },
        onLeave: (_) {
          if (_groupHintKey == entry.key && mounted) {
            setState(() {
              _groupHintKey = null;
              _groupHintMode = null;
              _groupPreviewOrder = List.of(_groupDragOriginalOrder);
            });
          }
        },
        onAcceptWithDetails: (d) {
          if (_menuSuppressDrop) return;
          if (_pointerOverBottomBar(d.offset)) return;
          _acceptGroupDrop(d.data.entry, entry);
        },
        builder: (context, candidate, rejected) {
          final colors = Theme.of(context).colorScheme;
          final hinted = _groupHintKey == entry.key && candidate.isNotEmpty;
          final noPlace = rejected.isNotEmpty && _groupDragging;
          if (!hinted && !noPlace) return child;
          final mode = _groupHintMode;
          final label = noPlace
              ? 'Cannot place here'.tl
              : switch (mode) {
                  GroupDropMode.merge => 'Merge groups'.tl,
                  GroupDropMode.snapToZoneBoundary =>
                    'Groups keep their zone order'.tl,
                  _ => null,
                };
          return Stack(
            children: [
              child,
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    key: ValueKey(
                      noPlace
                          ? 'overview_group_noplace_hint_${entry.key}'
                          : mode == GroupDropMode.merge
                          ? 'overview_group_merge_hint_${entry.key}'
                          : 'overview_group_insert_hint_${entry.key}',
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: noPlace ? colors.error : colors.primary,
                        width: 3,
                      ),
                      color: (noPlace ? colors.error : colors.primary)
                          .withValues(alpha: 0.08),
                    ),
                    child: label == null
                        ? Align(
                            alignment: vertical
                                ? (mode == GroupDropMode.insertBefore
                                      ? Alignment.topCenter
                                      : Alignment.bottomCenter)
                                : (mode == GroupDropMode.insertBefore
                                      ? Alignment.centerLeft
                                      : Alignment.centerRight),
                            child: Container(
                              width: vertical ? null : 6,
                              height: vertical ? 6 : null,
                              margin: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          )
                        : Align(
                            alignment: Alignment.center,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: noPlace ? colors.error : colors.primary,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: noPlace
                                      ? colors.onError
                                      : colors.onPrimary,
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// REAL placeholder occupying the source group's preview slot:
  /// exact-size dashed slot (the real child stays mounted beneath,
  /// invisible, so the Draggable session survives reordering).
  Widget _groupPlaceholderOverlay(OrganizedTabGroup entry) {
    final colors = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          key: ValueKey('overview_group_placeholder_${entry.key}'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.primary, width: 2),
            color: colors.primary.withValues(alpha: 0.10),
          ),
          alignment: Alignment.center,
          child: Text(
            _entryName(entry),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: colors.primary,
            ),
          ),
        ),
      ),
    );
  }

  /// Clear group-drag session state. Called on drag end AND in the
  /// accept path: a handled drop may unmount the source card
  /// (merge dissolve / unpin), in which case onDragEnd never fires
  /// and the bottom bar / preview would stick forever.
  void _clearGroupDragState({bool recordEnd = true}) {
    _stationaryMenuGeneration++;
    _stationaryMenuTimer?.cancel();
    _stationaryMenuTimer = null;
    if (recordEnd) {
      _lastGroupDragEndedAt = DateTime.now();
      _lastGroupDragEntryId = _groupDragSource == null
          ? null
          : groupDragIdOf(_groupDragSource!);
    }
    _clearHoverReopenGuards();
    if (!mounted || !_groupDragging) return;
    setState(() {
      _groupDragging = false;
      _groupDragSource = null;
      _groupPreviewOrder = null;
      _groupHintKey = null;
      _groupHintMode = null;
    });
  }

  void _acceptGroupDrop(OrganizedTabGroup source, OrganizedTabGroup target) {
    if (_groupDropHandled) return;
    _groupDropHandled = true;
    final mode = _groupHintMode;
    if (mode == GroupDropMode.merge) {
      _mergeGroups(source, target);
      _clearGroupDragState();
      return;
    }
    // Reorder commit, exactly once, from the preview order.
    final preview = _groupPreviewOrder ?? _groupDragOriginalOrder;
    if (preview.join('|') == _groupDragOriginalOrder.join('|')) {
      _clearGroupDragState();
      return;
    }
    if (groupSortZoneOf(source) == GroupSortZone.persistent) {
      final ids = [
        for (final id in preview)
          if (_groupDragZones[id] == GroupSortZone.persistent) id,
      ];
      _mutateV2((data) => data.reorderPersistentGroups(ids));
    } else {
      final visibleKeys = [
        for (final id in preview)
          if (_groupDragZones[id] == GroupSortZone.unpinnedAuto)
            id.substring('src:'.length),
      ];
      appdata.settings[tabAutoGroupSortPrefsKey] = encodeAutoGroupSortOrder(
        mergeAutoGroupSortOrder(
          previewVisibleOrder: visibleKeys,
          previousOrder: parseAutoGroupSortOrder(
            appdata.settings[tabAutoGroupSortPrefsKey],
          ),
        ),
      );
      appdata.saveData(false);
      if (mounted) setState(() {});
    }
    _clearGroupDragState();
  }

  /// Merge matrix execution. Only current-pane members migrate;
  /// other panes/desktops keep membership (fail-closed source
  /// custom record retention). No tab is copied or closed;
  /// sourceKey is never rewritten.
  void _mergeGroups(OrganizedTabGroup source, OrganizedTabGroup target) {
    final outcome = evaluateGroupMerge(source: source, target: target);
    if (outcome == GroupMergeOutcome.rejected) {
      _showOverviewNotice(context, 'Cannot place here'.tl);
      return;
    }
    final data = writableTabGroupsV2(
      v2Raw: appdata.settings[tabGroupsV2Key],
      oldTabGroups: appdata.settings['tabGroups'],
      oldPinnedSources: appdata.settings['tabPinnedSources'],
      nowMs: _nowMs(),
    );
    // Fail-closed retain (Stage A.1): allControllersProvider is
    // registered in desktop_session.dart to return every live
    // desktop's left+right controllers (including current pane).
    // Null provider / abnormal empty set, any other live member
    // referencing the source custom group, or the absence of a
    // reliable uninstantiated persisted-session enumeration (none
    // exists in the current architecture) all force retention.
    // Only a provable global absence would allow deletion; that
    // proof is currently unavailable, so a source custom record
    // is conservatively retained here.
    var retainSourceRecord = false;
    if (source.isCustom) {
      final provider = TabSessionManager.allControllersProvider;
      final all = provider?.call();
      retainSourceRecord = true;
      if (all != null && all.isNotEmpty) {
        final migrating = source.tabs.map((t) => t.id).toSet();
        final otherRefs = [
          for (final c in all)
            for (final t in c.tabs)
              if (t.groupId == source.group!.groupId &&
                  !migrating.contains(t.id))
                t,
        ];
        // Live scan is recorded for evidence; persisted-session
        // references cannot be enumerated, so retention stands
        // regardless of otherRefs.isEmpty.
        if (otherRefs.isNotEmpty) retainSourceRecord = true;
      }
    }
    final merged = data.mergeGroupRecords(
      source: source,
      target: target,
      createdAt: _nowMs(),
      retainSourceRecord: retainSourceRecord,
    );
    final resultId = merged.resultGroupId;
    // Member assignment first (batch = one topology notify), then
    // the record write through the Persist Gate.
    widget.controller.performBatchOperation(() {
      for (final tab in source.tabs) {
        tab.groupId = resultId;
      }
      if (!target.isCustom) {
        // Converted auto target: its current-pane members become
        // real custom members; other panes keep deriving by source.
        for (final tab in target.tabs) {
          tab.groupId = resultId;
        }
      }
      _updateTempIdsFor(
        widget.controller,
        (ids) => {...ids}
          ..removeAll(source.tabs.map((t) => t.id))
          ..removeAll(target.tabs.map((t) => t.id)),
      );
    });
    // Stage A.1: no cross-pane TabItem.groupId rewrite; other
    // panes/desktops keep their membership and overlay memory.
    writeTabGroupsV2(merged.data);
    _migrateOverlayMemory(groupDragIdOf(source), resultId);
    _migrateOverlayMemory(groupDragIdOf(target), resultId);
    if (mounted) setState(() {});
  }

  /// Bottom-bar ungroup for a whole group: auto = temp-ungroup
  /// (B rule, per desktop/pane; view switch regroups), pinned =
  /// unpin + temp-expand with no empty container left, custom =
  /// dissolve confirm (keep/close real current-pane members).
  void _ungroupGroup(OrganizedTabGroup entry) {
    if (entry.isCustom) {
      _dissolveCustomGroup(entry);
      return;
    }
    if (entry.isPinned && entry.sourceKey != null) {
      _clearOverlayMemoryIf(UnifiedTabGroup.pinnedGroupId(entry.sourceKey!));
      _mutateV2((data) => data.unpinSource(entry.sourceKey!));
    }
    widget.controller.performBatchOperation(() {
      _updateTempIdsFor(
        widget.controller,
        (ids) => {...ids, ...entry.tabs.map((t) => t.id)},
      );
    });
    if (mounted) setState(() {});
  }

  /// Fixed bottom bar, visible ONLY during a group drag, with
  /// highlight while hovered. Also hosts the single-tab temp
  /// ungroup placeholder when no ungrouped area is visible.
  Widget _buildDragBottomBar(ColorScheme colors) {
    final groupBar = _groupDragging;
    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: groupBar
          ? DragTarget<_GroupDragPayload>(
              key: const ValueKey('overview_ungrouped_drop_zone'),
              onWillAcceptWithDetails: (d) => isGroupDraggable(d.data.entry),
              onAcceptWithDetails: (d) {
                if (_groupDropHandled) return;
                _groupDropHandled = true;
                _ungroupGroup(d.data.entry);
                _clearGroupDragState();
              },
              builder: (context, candidate, rejected) =>
                  _bottomBarBody(colors, candidate.isNotEmpty),
            )
          : DragTarget<TabDragPayload>(
              key: const ValueKey('overview_temp_ungroup_placeholder'),
              onWillAcceptWithDetails: (d) =>
                  _canAcceptDrop(d.data, null, acceptNoOp: false),
              onAcceptWithDetails: (d) => _acceptDrop(d.data, null),
              builder: (context, candidate, rejected) =>
                  _bottomBarBody(colors, candidate.isNotEmpty),
            ),
    );
  }

  Widget _bottomBarBody(ColorScheme colors, bool highlighted) {
    return Container(
      key: _bottomBarKey,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlighted ? colors.error : colors.outlineVariant,
          width: highlighted ? 3 : 1,
        ),
        color: colors.surfaceContainerHighest.withValues(alpha: 0.95),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.group_off_rounded,
            size: 18,
            color: highlighted ? colors.error : colors.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            'Drag here to ungroup'.tl,
            style: TextStyle(
              fontSize: 13,
              fontWeight: highlighted ? FontWeight.bold : FontWeight.normal,
              color: highlighted ? colors.error : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  _OverviewSheet _activeSheet = _OverviewSheet.none;
  final TextEditingController _sheetSearchController = TextEditingController();
  String _sheetSearchQuery = '';
  int _historySubTab =
      0; // 0: Recently Closed, 1: Visited History, 2: Workspaces
  int _bookmarksSubTab = 0; // 0: Tab Bookmarks, 1: Workspaces

  int? _hoverReorderTargetIndex;

  // Phase 1B v3: auto-locate the active tab when the overview opens.
  // Each overlay State (left/right pane) owns its own ScrollController,
  // mount registry and locate state, so panes never interfere.
  // The locate target is tracked by stable tab.id, never by index alone.
  final ScrollController _overviewScrollController = ScrollController();
  // Stage I-1: idle view has its own scroll position; never shares
  // the main overview controller / auto-locate state.
  final ScrollController _idleScrollController = ScrollController();
  // Stage I-3: independent idle group overlay scroll position.
  final ScrollController _idleOverlayScrollController = ScrollController();
  // Stage I-3b: idle persistent area + idle overlay search isolation.
  final ScrollController _idlePersistentScrollController = ScrollController();
  final TextEditingController _idleOverlaySearchController =
      TextEditingController();
  final FocusNode _idleOverlaySearchFocusNode = FocusNode();
  // Dedicated controller for _buildPersistentArea in normal mode.
  final ScrollController _persistentAreaScrollController = ScrollController();
  // Phase 1C-2G.1: dedicated controller for the source-group view only.
  // Never shared with _overviewScrollController (flat grid / 1B
  // auto-locate), so the two views keep independent scroll positions.
  final ScrollController _sourceScrollController = ScrollController();
  // Phase 1C-2G.2: dedicated controllers for group overview / detail.
  final ScrollController _groupScrollController = ScrollController();
  final ScrollController _groupDetailScrollController = ScrollController();
  final Map<String, Set<_MountedCardEntry>> _mountedCards = {};
  final Map<String, Set<_MountedCardEntry>> _persistentMountedTabs = {};
  final Map<String, Set<_MountedCardEntry>> _persistentMountedGroups = {};
  final Map<String, Set<_MountedCardEntry>> _orgMountedTabs = {};
  final Map<String, Set<_MountedCardEntry>> _orgMountedGroups = {};
  final Map<String, Set<_MountedCardEntry>> _overlayMountedTabs = {};
  _AutoLocateState _locateState = _AutoLocateState.idle;
  String? _locateTargetTabId;
  int _locateGeneration = 0;
  bool _locateSessionCancelled = false;
  bool _locateProgrammatic = false;
  bool _locateScheduled = false;
  bool _locateHintUsed = false;
  bool _locateCalibrating = false;
  int _locateStepCount = 0;
  int _locateJumpCount = 0;
  int _locateStallCount = 0;
  int _locateWaitFrames = 0;
  int _locateConflictWaits = 0;
  int _locateCalibrationAttempts = 0;
  int _locateLastDirection = 0;
  int _locateReversalCount = 0;
  double _locateStepFraction = 0.9;
  double? _locateLastStepStartPixels;

  // Read-only layout snapshots recorded during LayoutBuilder (never setState).
  List<TabItem>? _lastNormalFlatTabs;
  Set<String> _lastPersistentTabIds = const {};
  Map<String, String> _lastPersistentGroupDragIdByTabId = const {};
  _OrgLocateLayout? _lastOrgLayout;
  _OverlayLocateLayout? _lastOverlayLayout;

  // Persistent-area locate state (normal mode with persistent groups).
  bool _persistentLocateCancelled = false;
  bool _persistentLocateProgrammatic = false;
  bool _persistentLocateScheduled = false;
  int _persistentLocateGeneration = 0;
  int _persistentLocateWaitFrames = 0;
  bool _persistentLocateDone = false;

  // Organized-view locate state (sourceSections & sourceGroups).
  final Set<_SourceViewMode> _orgLocatedViews = {};
  final Set<_SourceViewMode> _userScrolledOrgViews = {};
  bool _orgLocateProgrammatic = false;
  bool _orgLocateScheduled = false;
  int _orgLocateScheduledGeneration = -1;
  int _orgLocateGeneration = 0;
  int _orgLocateAttempts = 0;
  int _orgLocateWaitFrames = 0;
  bool _orgLocateCalibrating = false;
  int _orgLocateJumpCount = 0;
  int _orgLocateLastDirection = 0;
  double? _orgLocateLastPixels;
  int _orgLocateStallCount = 0;
  String? _orgLocateTargetTabId;

  // Group overlay detail locate state (_groupDetailScrollController).
  bool _overlayLocateCancelled = false;
  bool _overlayLocateProgrammatic = false;
  bool _overlayLocateScheduled = false;
  int _overlayLocateGeneration = 0;
  int _overlayLocateWaitFrames = 0;
  int _overlayLocateAttempts = 0;
  int _overlayLocateJumpCount = 0;
  String? _overlayLocateGroupId;
  String? _overlayLocateTabId;
  bool _overlayLocateDone = false;

  static const int _orgLocateMaxAttempts = 40;
  static const int _orgLocateMaxWaitFrames = 30;
  static const int _orgLocateMaxStalls = 3;
  static const int _overlayLocateMaxAttempts = 4;

  // Budget: the one-time top hint covers most of the distance; pure
  // stepping at 0.9 viewport/step over ~200 tabs (~100 rows) could
  // otherwise need >60 jumps on a short viewport, hence 120. Stalls
  // only count steps that produced no pixel progress.
  static const int _locateMaxSteps = 120;
  static const int _locateMaxStalls = 3;
  static const int _locateMaxWaitFrames = 30;
  static const int _locateMaxConflictWaits = 5;
  static const int _locateMaxCalibrationAttempts = 3;
  static const double _locateCalibrateTolerancePx = 2.0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChangedForAutoLocate);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _loadScopedPrefs();
    _syncInitialOverlayForActiveTab();
    SourceGroupCollapseStore.instance.addListener(_onCollapseStoreChanged);
    ComicSourceManager().addListener(_onComicSourceManagerChanged);
    if (widget.sourceManagerInitialized == null) {
      // Real initialization signal: Init.ensureInit() completes only
      // after ComicSourceManager.init()/doInit() finished.
      ComicSourceManager().ensureInit().then((_) {
        if (mounted) setState(() => _managerInitialized = true);
      });
    }
    _adoptLocateTarget(_currentActiveTabId(), start: true);
    _scheduleNullBaselineSync();
  }

  @override
  void didUpdateWidget(covariant TabOverviewOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        _computePrefsScope() != _prefsScope) {
      if (oldWidget.controller != widget.controller) {
        oldWidget.controller.removeListener(_onControllerChangedForAutoLocate);
        widget.controller.addListener(_onControllerChangedForAutoLocate);
      }
      // New scope: restore that pane's own overlay memory.
      _loadScopedPrefs();
      // Replacing the controller ends the cancel session and drops all
      // per-controller state so nothing pollutes the new one.
      _invalidateLocateTask();
      _locateSessionCancelled = false;
      _orgLocatedViews.clear();
      _userScrolledOrgViews.clear();
      _orgLocateGeneration++;
      _persistentLocateGeneration++;
      _persistentLocateCancelled = false;
      _persistentLocateDone = false;
      _persistentLocateWaitFrames = 0;
      _overlayLocateGeneration++;
      _overlayLocateCancelled = false;
      _overlayLocateDone = false;
      _overlayLocateWaitFrames = 0;
      _overlayLocateAttempts = 0;
      _overlayLocateJumpCount = 0;
      // Stage I-3b: controller/scope switch resets idle presentation.
      _idleSourceMode = _SourceViewMode.normal;
      _idleTimeBySource = false;
      _idleOverlayGroupId = null;
      _idleOverlayQuery = '';
      _idleCollapsedGroupKeys.clear();
      _lastNormalFlatTabs = null;
      _lastPersistentTabIds = const {};
      _lastPersistentGroupDragIdByTabId = const {};
      _lastOrgLayout = null;
      _lastOverlayLayout = null;
      _syncInitialOverlayForActiveTab();
      _adoptLocateTarget(_currentActiveTabId(), start: true);
      _scheduleNullBaselineSync();
    }
  }

  String? _currentActiveTabId() {
    final tabs = widget.controller.tabs;
    final index = widget.controller.activeIndex;
    if (index < 0 || index >= tabs.length) return null;
    return tabs[index].id;
  }

  /// Immediately kills any in-flight task: the generation bump makes
  /// every delayed post-frame callback a no-op. No GlobalKey is
  /// created or swapped here, so no card subtree is remounted.
  void _invalidateLocateTask() {
    _locateGeneration++;
    _locateStepCount = 0;
    _locateJumpCount = 0;
    _locateStallCount = 0;
    _locateWaitFrames = 0;
    _locateConflictWaits = 0;
    _locateCalibrationAttempts = 0;
    _locateLastDirection = 0;
    _locateReversalCount = 0;
    _locateStepFraction = 0.9;
    _locateHintUsed = false;
    _locateCalibrating = false;
    _locateLastStepStartPixels = null;
  }

  void _adoptLocateTarget(String? tabId, {required bool start}) {
    _locateTargetTabId = tabId;
    if (tabId == null) {
      _locateState = _AutoLocateState.idle;
      return;
    }
    if (!start || _locateSessionCancelled || _searchQuery.trim().isNotEmpty) {
      // Session-level cancel (or active search): never seize scrolling
      // again until the overview is closed/reopened or the controller
      // is replaced.
      _locateState = _locateSessionCancelled
          ? _AutoLocateState.cancelled
          : _AutoLocateState.idle;
      return;
    }
    if (_overlayOpen && _overlayGroupId != null) {
      // Preserves _overlayMemory restore contract; auto-scroll only inside
      // the restored overlay when it contains the active tab.
      _locateState = _AutoLocateState.idle;
      _resetAndScheduleOverlayLocate(groupId: _overlayGroupId!);
      return;
    }
    if (_viewMode == _SourceViewMode.sourceSections ||
        _viewMode == _SourceViewMode.sourceGroups) {
      _locateState = _AutoLocateState.idle;
      if (!_orgLocatedViews.contains(_viewMode) &&
          !_userScrolledOrgViews.contains(_viewMode)) {
        _scheduleOrgLocate(tabId);
      }
      return;
    }
    _locateState = _AutoLocateState.locating;
    _scheduleLocateStep();
    if (_persistentGroups.isNotEmpty &&
        !_persistentLocateCancelled &&
        !_persistentLocateDone) {
      _schedulePersistentLocate(tabId);
    }
  }

  void _onControllerChangedForAutoLocate() {
    if (!mounted) return;
    _scheduleNullBaselineSync();
    final tabId = _currentActiveTabId();
    if (tabId == _locateTargetTabId) {
      // Unrelated notifyListeners(): do not bump generation or restart.
      return;
    }
    // Target really changed (e.g. mounted t5 -> unmounted t25): cancel
    // the old task first, then decide by session/search state. Even
    // when session-cancelled, the old task/key state is invalidated
    // immediately; scrolling is simply never seized again.
    _invalidateLocateTask();
    _orgLocateGeneration++;
    _orgLocateAttempts = 0;
    _orgLocateWaitFrames = 0;
    _orgLocateCalibrating = false;
    _orgLocateJumpCount = 0;
    _orgLocateLastDirection = 0;
    _orgLocateLastPixels = null;
    _orgLocateStallCount = 0;
    _persistentLocateGeneration++;
    _persistentLocateDone = false;
    _persistentLocateWaitFrames = 0;
    if (_overlayOpen && _overlayGroupId != null && !_overlayLocateCancelled) {
      _resetAndScheduleOverlayLocate(groupId: _overlayGroupId!);
    }
    _adoptLocateTarget(tabId, start: true);
  }

  /// Semantics by state: locating/idle -> cancelled (session-level);
  /// located/stoppedAtBoundary/timedOut keep their terminal state but
  /// still arm the session cancel so a later active-tab switch in this
  /// session never re-seizes scrolling.
  void _cancelAutoLocate() {
    _locateSessionCancelled = true;
    _persistentLocateCancelled = true;
    _persistentLocateGeneration++;
    _orgLocateGeneration++;
    if (_viewMode == _SourceViewMode.sourceSections ||
        _viewMode == _SourceViewMode.sourceGroups) {
      _orgLocatedViews.add(_viewMode);
    }
    if (_locateState == _AutoLocateState.locating ||
        _locateState == _AutoLocateState.idle) {
      _invalidateLocateTask();
      _locateState = _AutoLocateState.cancelled;
    }
  }

  void _cancelOrgLocateForUserScroll(_SourceViewMode mode) {
    _userScrolledOrgViews.add(mode);
    _orgLocatedViews.add(mode);
    _orgLocateGeneration++;
  }

  void _cancelPersistentLocateForUserScroll() {
    _persistentLocateCancelled = true;
    _persistentLocateGeneration++;
    _cancelAutoLocate();
  }

  void _cancelOverlayLocateForUserScroll() {
    _overlayLocateCancelled = true;
    _overlayLocateGeneration++;
    _overlayLocateDone = true;
  }

  bool _onOverviewScrollNotification(ScrollNotification notification) {
    // Idle view scrolls on its own controller and must not cancel
    // the main view's auto-locate session.
    if (_isIdleView) return false;
    if (!_locateProgrammatic) {
      final userDrag =
          notification is ScrollStartNotification &&
          notification.dragDetails != null;
      final userScroll =
          notification is UserScrollNotification &&
          notification.direction != ScrollDirection.idle;
      if (userDrag || userScroll) {
        _cancelAutoLocate();
      }
    }
    return false;
  }

  bool _onPersistentScrollNotification(ScrollNotification notification) {
    if (!_persistentLocateProgrammatic) {
      final userDrag =
          notification is ScrollStartNotification &&
          notification.dragDetails != null;
      final userScroll =
          notification is UserScrollNotification &&
          notification.direction != ScrollDirection.idle;
      if (userDrag || userScroll) {
        _cancelPersistentLocateForUserScroll();
      }
    }
    return false;
  }

  bool _onOrgScrollNotification(
    _SourceViewMode mode,
    ScrollNotification notification,
  ) {
    if (!_orgLocateProgrammatic) {
      final userDrag =
          notification is ScrollStartNotification &&
          notification.dragDetails != null;
      final userScroll =
          notification is UserScrollNotification &&
          notification.direction != ScrollDirection.idle;
      if (userDrag || userScroll) {
        _cancelOrgLocateForUserScroll(mode);
      }
    }
    return false;
  }

  bool _onOverlayScrollNotification(ScrollNotification notification) {
    if (!_overlayLocateProgrammatic) {
      final userDrag =
          notification is ScrollStartNotification &&
          notification.dragDetails != null;
      final userScroll =
          notification is UserScrollNotification &&
          notification.direction != ScrollDirection.idle;
      if (userDrag || userScroll) {
        _cancelOverlayLocateForUserScroll();
      }
    }
    return false;
  }

  void _registerIn(
    Map<String, Set<_MountedCardEntry>> map,
    _MountedCardEntry entry,
  ) {
    (map[entry.tabId] ??= <_MountedCardEntry>{}).add(entry);
  }

  void _unregisterIn(
    Map<String, Set<_MountedCardEntry>> map,
    _MountedCardEntry entry,
  ) {
    final entries = map[entry.tabId];
    if (entries == null) return;
    entries.remove(entry);
    if (entries.isEmpty) map.remove(entry.tabId);
  }

  RenderBox? _measurableBoxIn(
    Map<String, Set<_MountedCardEntry>> map,
    String id,
  ) {
    final entries = map[id];
    if (entries == null) return null;
    for (final entry in entries) {
      final cardContext = entry.key.currentContext;
      if (cardContext == null || !cardContext.mounted) continue;
      final renderObject = cardContext.findRenderObject();
      if (renderObject is RenderBox &&
          renderObject.attached &&
          renderObject.hasSize) {
        return renderObject;
      }
    }
    return null;
  }

  void _jumpWithFlag(
    ScrollController controller,
    double offset,
    void Function(bool) setProgrammatic,
  ) {
    if (!controller.hasClients) return;
    final position = controller.position;
    final clamped = offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    setProgrammatic(true);
    try {
      controller.jumpTo(clamped);
    } finally {
      setProgrammatic(false);
    }
  }

  void _schedulePersistentLocate(String tabId) {
    if (_persistentLocateScheduled ||
        _persistentLocateCancelled ||
        _persistentLocateDone) {
      return;
    }
    _persistentLocateScheduled = true;
    final gen = _persistentLocateGeneration;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _persistentLocateScheduled = false;
      if (!mounted) return;
      _persistentLocateStep(gen, tabId);
    });
  }

  void _persistentLocateStep(int generation, String targetTabId) {
    if (!mounted ||
        generation != _persistentLocateGeneration ||
        _persistentLocateCancelled ||
        _persistentLocateDone ||
        _locateSessionCancelled ||
        _overlayOpen ||
        _viewMode != _SourceViewMode.normal ||
        _searchQuery.trim().isNotEmpty) {
      return;
    }
    if (_lastNormalFlatTabs != null &&
        _lastNormalFlatTabs!.any((t) => t.id == targetTabId)) {
      _persistentLocateDone = true;
      return;
    }
    if (!_lastPersistentTabIds.contains(targetTabId)) {
      if (++_persistentLocateWaitFrames > _locateMaxWaitFrames) {
        _persistentLocateDone = true;
        return;
      }
      _schedulePersistentLocate(targetTabId);
      return;
    }
    if (!_persistentAreaScrollController.hasClients ||
        !_persistentAreaScrollController.position.hasContentDimensions) {
      if (++_persistentLocateWaitFrames > _locateMaxWaitFrames) {
        _persistentLocateDone = true;
        return;
      }
      _schedulePersistentLocate(targetTabId);
      return;
    }
    RenderBox? targetBox = _measurableBoxIn(
      _persistentMountedTabs,
      targetTabId,
    );
    if (targetBox == null) {
      final dragId = _lastPersistentGroupDragIdByTabId[targetTabId];
      if (dragId != null) {
        targetBox = _measurableBoxIn(_persistentMountedGroups, dragId);
      }
    }
    if (targetBox == null) {
      if (++_persistentLocateWaitFrames > _locateMaxWaitFrames) {
        _persistentLocateDone = true;
        return;
      }
      _schedulePersistentLocate(targetTabId);
      return;
    }
    final top = _cardTop(targetBox);
    if (top == null) {
      _persistentLocateDone = true;
      return;
    }
    final position = _persistentAreaScrollController.position;
    final pixels = position.pixels;
    final vp = position.viewportDimension;
    final relativeTop = top - pixels;
    final fullyVisible =
        relativeTop >= -0.5 && relativeTop + targetBox.size.height <= vp + 0.5;
    final tallCardTopVisible =
        targetBox.size.height > vp * 0.75 &&
        relativeTop >= -0.5 &&
        relativeTop <= vp * 0.5;
    if (!fullyVisible && !tallCardTopVisible) {
      final desired = targetBox.size.height >= vp - 24.0
          ? top - 8.0
          : top - (vp - targetBox.size.height) / 2;
      _jumpWithFlag(
        _persistentAreaScrollController,
        desired,
        (v) => _persistentLocateProgrammatic = v,
      );
    }
    _persistentLocateDone = true;
  }

  void _scheduleOrgLocate(String? tabId) {
    if (tabId == null) return;
    _orgLocateTargetTabId = tabId;
    final gen = _orgLocateGeneration;
    if (_orgLocateScheduled && _orgLocateScheduledGeneration == gen) return;
    _orgLocateScheduled = true;
    _orgLocateScheduledGeneration = gen;
    final mode = _viewMode;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_orgLocateScheduledGeneration == gen) {
        _orgLocateScheduled = false;
      }
      if (!mounted) return;
      _orgLocateStep(gen, mode, _orgLocateTargetTabId);
    });
  }

  /// Estimates the section header height matching _buildSectionSliver L4722–4830.
  double _estimateSectionHeaderHeight({required bool expanded}) {
    // outer padding: top 8 + bottom (expanded ? 4 : 8)
    // inkwell padding: vertical 8 * 2 = 16
    // content row: icon button minHeight/compact height ~36-40dp
    return 8.0 + (expanded ? 4.0 : 8.0) + 16.0 + 40.0;
  }

  ({String? groupId, String? tabId, double top, double height, int orderIndex})?
  _estimateOrgTarget(_OrgLocateLayout layout, String targetTabId) {
    final cardHeight = _tabCardMetrics(layout.cardWidth).totalHeight;
    final sectionCardHeight = _tabCardMetrics(
      layout.sectionCardWidth,
    ).totalHeight;
    const double innerH = 10.0;
    double y = layout.verticalPadding;
    int orderIdx = 0;

    if (layout.mode == _SourceViewMode.sourceSections) {
      for (var i = 0; i < layout.displays.length; i++) {
        final d = layout.displays[i];
        if (i > 0) y += 8.0;
        if (d.entry.form == OrganizedGroupForm.cardGroup) {
          if (d.tabs.any((t) => t.id == targetTabId)) {
            return (
              groupId: groupDragIdOf(d.entry),
              tabId: null,
              top: y,
              height: cardHeight,
              orderIndex: orderIdx,
            );
          }
          y += cardHeight;
          orderIdx++;
        } else {
          final headerH = _estimateSectionHeaderHeight(expanded: d.expanded);
          if (d.expanded && d.tabs.isNotEmpty) {
            final rows =
                (d.tabs.length + layout.crossAxisCount - 1) ~/
                layout.crossAxisCount;
            final tabIdx = d.tabs.indexWhere((t) => t.id == targetTabId);
            if (tabIdx >= 0) {
              final row = tabIdx ~/ layout.crossAxisCount;
              final itemTop =
                  y +
                  headerH +
                  4.0 +
                  row * (sectionCardHeight + layout.spacing);
              return (
                groupId: null,
                tabId: targetTabId,
                top: itemTop,
                height: sectionCardHeight,
                orderIndex: orderIdx + tabIdx,
              );
            }
            final gridH =
                rows * sectionCardHeight + (rows - 1) * layout.spacing;
            y += headerH + 4.0 + gridH + innerH;
            orderIdx += d.tabs.length;
          } else if (d.expanded) {
            y += headerH + 4.0 + 18.0 + innerH;
            orderIdx++;
          } else {
            y += headerH;
            orderIdx++;
          }
        }
      }
      return null;
    }

    // sourceGroups: cardGroup entries in grid runs; locked sections inline.
    final displays = layout.displays;
    var first = true;
    var i = 0;
    while (i < displays.length) {
      if (displays[i].entry.form == OrganizedGroupForm.cardGroup) {
        final runStart = i;
        while (i < displays.length &&
            displays[i].entry.form == OrganizedGroupForm.cardGroup) {
          i++;
        }
        final runCount = i - runStart;
        if (!first) y += 8.0;
        first = false;
        for (var j = 0; j < runCount; j++) {
          final d = displays[runStart + j];
          if (d.tabs.any((t) => t.id == targetTabId)) {
            final row = j ~/ layout.crossAxisCount;
            final itemTop = y + row * (cardHeight + layout.spacing);
            return (
              groupId: groupDragIdOf(d.entry),
              tabId: null,
              top: itemTop,
              height: cardHeight,
              orderIndex: orderIdx + j,
            );
          }
        }
        final rows =
            (runCount + layout.crossAxisCount - 1) ~/ layout.crossAxisCount;
        y += rows * cardHeight + (rows - 1) * layout.spacing;
        orderIdx += runCount;
      } else {
        final d = displays[i];
        i++;
        if (!first) y += 8.0;
        first = false;
        final headerH = _estimateSectionHeaderHeight(expanded: d.expanded);
        if (d.expanded && d.tabs.isNotEmpty) {
          final rows =
              (d.tabs.length + layout.crossAxisCount - 1) ~/
              layout.crossAxisCount;
          final tabIdx = d.tabs.indexWhere((t) => t.id == targetTabId);
          if (tabIdx >= 0) {
            final row = tabIdx ~/ layout.crossAxisCount;
            final itemTop =
                y + headerH + 4.0 + row * (sectionCardHeight + layout.spacing);
            return (
              groupId: null,
              tabId: targetTabId,
              top: itemTop,
              height: sectionCardHeight,
              orderIndex: orderIdx + tabIdx,
            );
          }
          final gridH = rows * sectionCardHeight + (rows - 1) * layout.spacing;
          y += headerH + 4.0 + gridH + innerH;
          orderIdx += d.tabs.length;
        } else if (d.expanded) {
          y += headerH + 4.0 + 18.0 + innerH;
          orderIdx++;
        } else {
          y += headerH;
          orderIdx++;
        }
      }
    }
    return null;
  }

  /// Map every tabId/groupDragId in [layout] to its monotonic order index.
  Map<String, int> _orgOrderIndexById(_OrgLocateLayout layout) {
    final map = <String, int>{};
    int orderIdx = 0;
    for (final d in layout.displays) {
      if (d.entry.form == OrganizedGroupForm.cardGroup) {
        map['g:${groupDragIdOf(d.entry)}'] = orderIdx++;
      } else if (d.expanded && d.tabs.isNotEmpty) {
        for (final t in d.tabs) {
          map['t:${t.id}'] = orderIdx++;
        }
      } else {
        orderIdx++;
      }
    }
    return map;
  }

  void _orgLocateStep(
    int generation,
    _SourceViewMode mode,
    String? targetTabId,
  ) {
    if (!mounted ||
        generation != _orgLocateGeneration ||
        mode != _viewMode ||
        targetTabId == null ||
        _locateSessionCancelled ||
        _userScrolledOrgViews.contains(mode) ||
        _orgLocatedViews.contains(mode) ||
        _overlayOpen ||
        _isIdleView ||
        _searchQuery.trim().isNotEmpty) {
      return;
    }
    final scrollController = mode == _SourceViewMode.sourceSections
        ? _sourceScrollController
        : _groupScrollController;
    final layout = _lastOrgLayout;
    if (layout == null ||
        layout.mode != mode ||
        !scrollController.hasClients ||
        !scrollController.position.hasContentDimensions) {
      if (++_orgLocateWaitFrames > _orgLocateMaxWaitFrames) {
        _orgLocatedViews.add(mode);
        return;
      }
      _scheduleOrgLocate(targetTabId);
      return;
    }
    _orgLocateWaitFrames = 0;
    final target = _estimateOrgTarget(layout, targetTabId);
    if (target == null) {
      _orgLocatedViews.add(mode);
      return;
    }

    final position = scrollController.position;
    final pixels = position.pixels;
    final vp = position.viewportDimension;

    final RenderBox? targetBox = target.groupId != null
        ? _measurableBoxIn(_orgMountedGroups, target.groupId!)
        : _measurableBoxIn(_orgMountedTabs, target.tabId!);
    final targetTop = targetBox == null ? null : _cardTop(targetBox);

    if (targetBox != null && targetTop != null) {
      final relativeTop = targetTop - pixels;
      final fullyVisible =
          relativeTop >= -0.5 &&
          relativeTop + targetBox.size.height <= vp + 0.5;
      if (_orgLocateJumpCount == 0 && fullyVisible) {
        _orgLocatedViews.add(mode);
        return;
      }
      final desired = (targetTop - (vp - targetBox.size.height) / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((desired - pixels).abs() <= _locateCalibrateTolerancePx ||
          (_orgLocateCalibrating && _orgLocateAttempts >= 2)) {
        _orgLocatedViews.add(mode);
        return;
      }
      _orgLocateCalibrating = true;
      _orgLocateAttempts++;
      _orgLocateJumpCount++;
      _jumpWithFlag(
        scrollController,
        desired,
        (v) => _orgLocateProgrammatic = v,
      );
      _scheduleOrgLocate(targetTabId);
      return;
    }

    // Target not mounted yet: use layout estimate on first jump, then
    // monotonic mounted-index stepping if header height differed.
    if (_orgLocateAttempts >= _orgLocateMaxAttempts) {
      _orgLocatedViews.add(mode);
      return;
    }
    _orgLocateAttempts++;
    double dest;
    if (_orgLocateJumpCount == 0) {
      dest = (target.top - (vp - target.height) / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
    } else {
      final orderMap = _orgOrderIndexById(layout);
      var strictAbove = false;
      var strictBelow = false;
      int? minIdx;
      int? maxIdx;
      void inspect(String key, RenderBox? box) {
        final idx = orderMap[key];
        if (idx == null || box == null) return;
        final top = _cardTop(box);
        if (top == null) return;
        if (minIdx == null || idx < minIdx!) minIdx = idx;
        if (maxIdx == null || idx > maxIdx!) maxIdx = idx;
        if (idx > target.orderIndex && top < pixels) strictAbove = true;
        if (idx < target.orderIndex && top >= pixels + vp) strictBelow = true;
      }

      for (final id in _orgMountedGroups.keys) {
        inspect('g:$id', _measurableBoxIn(_orgMountedGroups, id));
      }
      for (final id in _orgMountedTabs.keys) {
        inspect('t:$id', _measurableBoxIn(_orgMountedTabs, id));
      }
      int direction;
      if (strictAbove && !strictBelow) {
        direction = -1;
      } else if (strictBelow && !strictAbove) {
        direction = 1;
      } else if (maxIdx != null && maxIdx! < target.orderIndex) {
        direction = 1;
      } else if (minIdx != null && minIdx! > target.orderIndex) {
        direction = -1;
      } else if (_orgLocateLastDirection != 0) {
        direction = _orgLocateLastDirection;
      } else {
        direction = 1;
      }
      _orgLocateLastDirection = direction;
      dest = (pixels + direction * vp * 0.85)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
    }
    if ((dest - pixels).abs() < 0.5) {
      if (_orgLocateLastPixels != null &&
          (pixels - _orgLocateLastPixels!).abs() < 0.5) {
        if (++_orgLocateStallCount >= _orgLocateMaxStalls) {
          _orgLocatedViews.add(mode);
          return;
        }
      }
    } else {
      _orgLocateStallCount = 0;
    }
    _orgLocateLastPixels = pixels;
    _orgLocateJumpCount++;
    _jumpWithFlag(scrollController, dest, (v) => _orgLocateProgrammatic = v);
    _scheduleOrgLocate(targetTabId);
  }

  void _resetAndScheduleOverlayLocate({required String groupId}) {
    _overlayLocateGeneration++;
    _overlayLocateCancelled = false;
    _overlayLocateDone = false;
    _overlayLocateGroupId = groupId;
    _overlayLocateTabId = _currentActiveTabId();
    _overlayLocateWaitFrames = 0;
    _overlayLocateAttempts = 0;
    _overlayLocateJumpCount = 0;
    _scheduleOverlayLocate();
  }

  void _scheduleOverlayLocate() {
    if (_overlayLocateScheduled ||
        _overlayLocateCancelled ||
        _overlayLocateDone) {
      return;
    }
    _overlayLocateScheduled = true;
    final gen = _overlayLocateGeneration;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayLocateScheduled = false;
      if (!mounted) return;
      _overlayLocateStep(gen);
    });
  }

  void _overlayLocateStep(int generation) {
    if (!mounted ||
        generation != _overlayLocateGeneration ||
        !_overlayOpen ||
        _overlayLocateCancelled ||
        _overlayLocateDone ||
        _groupDetailQuery.trim().isNotEmpty) {
      return;
    }
    final targetTabId = _overlayLocateTabId;
    final targetGroupId = _overlayLocateGroupId;
    if (targetTabId == null ||
        targetGroupId == null ||
        targetGroupId != _overlayGroupId) {
      _overlayLocateDone = true;
      return;
    }
    final layout = _lastOverlayLayout;
    if (layout == null ||
        layout.groupId != targetGroupId ||
        !_groupDetailScrollController.hasClients ||
        !_groupDetailScrollController.position.hasContentDimensions) {
      if (++_overlayLocateWaitFrames > _locateMaxWaitFrames) {
        _overlayLocateDone = true;
        return;
      }
      _scheduleOverlayLocate();
      return;
    }
    _overlayLocateWaitFrames = 0;
    final targetIndex = layout.detailTabs.indexWhere(
      (t) => t.id == targetTabId,
    );
    if (targetIndex < 0) {
      // Remembered overlay does not contain the active tab: keep overlay
      // memory behavior intact without scrolling.
      _overlayLocateDone = true;
      return;
    }
    final position = _groupDetailScrollController.position;
    final pixels = position.pixels;
    final vp = position.viewportDimension;
    final targetBox = _measurableBoxIn(_overlayMountedTabs, targetTabId);
    final targetTop = targetBox == null ? null : _cardTop(targetBox);

    if (targetBox != null && targetTop != null) {
      final relativeTop = targetTop - pixels;
      final fullyVisible =
          relativeTop >= -0.5 &&
          relativeTop + targetBox.size.height <= vp + 0.5;
      if (_overlayLocateJumpCount == 0 && fullyVisible) {
        _overlayLocateDone = true;
        return;
      }
      final desired = (targetTop - (vp - targetBox.size.height) / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((desired - pixels).abs() <= _locateCalibrateTolerancePx ||
          _overlayLocateAttempts >= _overlayLocateMaxAttempts) {
        _overlayLocateDone = true;
        return;
      }
      _overlayLocateAttempts++;
      _overlayLocateJumpCount++;
      _jumpWithFlag(
        _groupDetailScrollController,
        desired,
        (v) => _overlayLocateProgrammatic = v,
      );
      _scheduleOverlayLocate();
      return;
    }

    if (_overlayLocateAttempts >= _overlayLocateMaxAttempts) {
      _overlayLocateDone = true;
      return;
    }
    final row = targetIndex ~/ layout.crossAxisCount;
    final itemTop =
        layout.verticalPadding + row * (layout.cardHeight + layout.spacing);
    final dest = (itemTop - (vp - layout.cardHeight) / 2)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (_overlayLocateJumpCount == 0 &&
        itemTop >= pixels - 0.5 &&
        itemTop + layout.cardHeight <= pixels + vp + 0.5) {
      _overlayLocateDone = true;
      return;
    }
    _overlayLocateAttempts++;
    _overlayLocateJumpCount++;
    _jumpWithFlag(
      _groupDetailScrollController,
      dest,
      (v) => _overlayLocateProgrammatic = v,
    );
    _scheduleOverlayLocate();
  }

  void _registerMountedCard(_MountedCardEntry entry) {
    (_mountedCards[entry.tabId] ??= <_MountedCardEntry>{}).add(entry);
  }

  void _unregisterMountedCard(_MountedCardEntry entry) {
    final entries = _mountedCards[entry.tabId];
    if (entries == null) return;
    entries.remove(entry);
    if (entries.isEmpty) _mountedCards.remove(entry.tabId);
  }

  /// Single-flight scheduling: rapid active-tab switches coalesce into
  /// one post-frame run that always reads the latest target/generation,
  /// so restarts cannot pile up or run in parallel. ensureVisualUpdate
  /// guarantees a frame is produced even if nothing else is dirty, so
  /// sampling always happens after layout (and after any
  /// scrollOffsetCorrection from the previous jump has been applied).
  void _scheduleLocateStep() {
    if (_locateScheduled) return;
    _locateScheduled = true;
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _locateScheduled = false;
      if (!mounted) return;
      _autoLocateStep(_locateGeneration, _locateTargetTabId);
    });
  }

  void _jumpOverviewTo(double offset) {
    if (!_overviewScrollController.hasClients) return;
    final position = _overviewScrollController.position;
    final clamped = offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    _locateProgrammatic = true;
    try {
      _overviewScrollController.jumpTo(clamped);
    } finally {
      // Synchronous reset: deferring to the next frame would open a
      // window where real user input is mistaken for programmatic.
      _locateProgrammatic = false;
    }
    _locateJumpCount++;
  }

  /// Zero-cost in release: callers pass a closure, so no string is
  /// built (and nothing is retained) unless kDebugMode. Every call
  /// site must use () => '...' -- never interpolate before the call.
  void _locateLog(String Function() build) {
    if (!kDebugMode) return;
    debugPrint('AUTO_LOCATE ${build()}');
  }

  /// Measurable RenderBox for [tabId] via its resident probe key, or
  /// null. Checks mounted + attached + hasSize on every read.
  RenderBox? _measurableCardBox(String tabId) {
    final entries = _mountedCards[tabId];
    if (entries == null) return null;
    for (final entry in entries) {
      final cardContext = entry.key.currentContext;
      if (cardContext == null || !cardContext.mounted) continue;
      final renderObject = cardContext.findRenderObject();
      if (renderObject is RenderBox &&
          renderObject.attached &&
          renderObject.hasSize) {
        return renderObject;
      }
    }
    return null;
  }

  /// Top coordinate of a card in scroll-offset space:
  /// getOffsetToReveal(box, 0).offset. Verified against
  /// flutter_staggered_grid_view 0.7.0: this equals the masonry
  /// layoutOffset plus a constant (sliver padding / preceding extent;
  /// anchor is 0 here), so it inherits layoutOffset's monotonicity in
  /// item index. Bottom edges are NOT monotonic and are never used
  /// for direction.
  double? _cardTop(RenderBox box) {
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return null;
    return viewport.getOffsetToReveal(box, 0.0).offset;
  }

  // Iterative, cancellable locate with strict geometric criteria.
  // Direction is only *proven* by mounted-card tops:
  //   above (-1): exists mounted index > target && cardTop < pixels
  //   below (+1): exists mounted index < target && cardTop >= pixels+vp
  // Both follow from layoutOffset monotonicity in index. If neither
  // holds we are in the uncertain zone and explore with a budgeted,
  // logged step (never a silent default guess, never "located").
  // If both hold, layout may be transiently disordered (reverse
  // reinsertion / scrollOffsetCorrection): wait bounded frames for it
  // to settle, then timedOut. No claim of guaranteed reachability.
  void _autoLocateStep(int generation, String? targetTabId) {
    if (!mounted ||
        generation != _locateGeneration ||
        targetTabId == null ||
        targetTabId != _locateTargetTabId ||
        _locateState != _AutoLocateState.locating) {
      return;
    }
    if (_locateSessionCancelled ||
        _searchQuery.trim().isNotEmpty ||
        _overlayOpen ||
        _viewMode != _SourceViewMode.normal) {
      _locateState = _locateSessionCancelled
          ? _AutoLocateState.cancelled
          : _AutoLocateState.idle;
      return;
    }
    // When persistent groups exist in normal mode, MasonryGridView renders
    // flatTabs rather than widget.controller.tabs. Wait briefly until the
    // first build populates _lastNormalFlatTabs / _lastPersistentTabIds.
    if (_persistentGroups.isNotEmpty) {
      if (_lastNormalFlatTabs == null) {
        if (++_locateWaitFrames > _locateMaxWaitFrames) {
          _locateState = _AutoLocateState.timedOut;
          return;
        }
        _scheduleLocateStep();
        return;
      }
      if (_lastPersistentTabIds.contains(targetTabId)) {
        // Active tab lives inside _buildPersistentArea; never scroll normalGrid.
        _locateState = _AutoLocateState.idle;
        return;
      }
    }
    // Search empty (trim) => when no persistent groups exist, filteredTabs
    // is widget.controller.tabs itself; otherwise _lastNormalFlatTabs matches
    // the rendered flat MasonryGridView list.
    // Stage I-2: rendered normal grid is flatTabs (idle filtered),
    // regardless of persistent groups.
    final tabs = _lastNormalFlatTabs ?? _activeViewTabs();
    final indexById = <String, int>{
      for (var i = 0; i < tabs.length; i++) tabs[i].id: i,
    };
    final targetIndex = indexById[targetTabId];
    if (targetIndex == null) {
      _locateState = _AutoLocateState.idle;
      return;
    }
    if (!_overviewScrollController.hasClients ||
        !_overviewScrollController.position.hasContentDimensions) {
      // Temporarily unable to continue (no clients / not laid out):
      // bounded waiting, distinct from boundary failure.
      if (++_locateWaitFrames > _locateMaxWaitFrames) {
        _locateState = _AutoLocateState.timedOut;
        _locateLog(
          () =>
              'timedOut reason=waitingForClients '
              'target=$targetTabId reversals=$_locateReversalCount '
              'stalls=$_locateStallCount',
        );
        return;
      }
      _scheduleLocateStep();
      return;
    }
    _locateWaitFrames = 0;
    final position = _overviewScrollController.position;
    final pixels = position.pixels;
    final vp = position.viewportDimension;

    // State 3: target mounted and measurable via its probe key.
    final targetBox = _measurableCardBox(targetTabId);
    final targetTop = targetBox == null ? null : _cardTop(targetBox);
    if (targetBox != null && targetTop != null) {
      final relativeTop = targetTop - pixels;
      final fullyVisible =
          relativeTop >= -0.5 &&
          relativeTop + targetBox.size.height <= vp + 0.5;
      if (_locateCalibrating) {
        // Verify one frame after the calibration jump, so any
        // scrollOffsetCorrection / extent shrink is already applied.
        final desired = targetTop - 0.25 * vp;
        final atBoundary =
            (desired <= position.minScrollExtent + 0.5 &&
                pixels <= position.minScrollExtent + 0.5) ||
            (desired >= position.maxScrollExtent - 0.5 &&
                pixels >= position.maxScrollExtent - 0.5);
        if ((relativeTop - 0.25 * vp).abs() <= _locateCalibrateTolerancePx ||
            atBoundary) {
          _locateState = _AutoLocateState.located;
          _locateLog(
            () =>
                'located reason=calibrated '
                'target=$targetTabId pixels=$pixels '
                'relativeTop=$relativeTop vpRatio=${relativeTop / vp} '
                'atBoundary=$atBoundary '
                'reversals=$_locateReversalCount '
                'stalls=$_locateStallCount',
          );
          return;
        }
        if (_locateCalibrationAttempts >= _locateMaxCalibrationAttempts) {
          _locateState = _AutoLocateState.timedOut;
          _locateLog(
            () =>
                'timedOut reason=calibration '
                'target=$targetTabId pixels=$pixels '
                'relativeTop=$relativeTop '
                'reversals=$_locateReversalCount '
                'stalls=$_locateStallCount',
          );
          return;
        }
        _locateCalibrationAttempts++;
        _jumpOverviewTo(desired);
        _scheduleLocateStep();
        return;
      }
      if (_locateJumpCount == 0 && fullyVisible) {
        // Initially fully visible: do not scroll at all.
        _locateState = _AutoLocateState.located;
        _locateLog(
          () =>
              'located reason=initialFullyVisible '
              'target=$targetTabId pixels=$pixels '
              'relativeTop=$relativeTop vpRatio=${relativeTop / vp} '
              'reversals=$_locateReversalCount '
              'stalls=$_locateStallCount',
        );
        return;
      }
      // Partially visible initially, or only entered the viewport
      // after hint/stepping: calibrate top to ~25% viewport, then
      // verify next frame before claiming located.
      _locateCalibrating = true;
      _locateCalibrationAttempts = 1;
      final calibrateDest = targetTop - 0.25 * vp;
      _locateLog(
        () =>
            'calibrate target=$targetTabId '
            'beforePixels=$pixels dest=$calibrateDest '
            'delta=${calibrateDest - pixels} uncertain=false '
            'reversals=$_locateReversalCount stalls=$_locateStallCount',
      );
      _jumpOverviewTo(calibrateDest);
      _scheduleLocateStep();
      return;
    }
    _locateCalibrating = false;

    // Target not mounted/measurable yet: never mark located here.
    if (_locateStepCount >= _locateMaxSteps) {
      _locateState = _AutoLocateState.timedOut;
      _locateLog(
        () =>
            'timedOut reason=maxSteps '
            'target=$targetTabId pixels=$pixels '
            'reversals=$_locateReversalCount stalls=$_locateStallCount',
      );
      return;
    }
    _locateStepCount++;

    // One-time proportional hint, only near the top: with
    // flutter_staggered_grid_view 0.7.0, maxScrollExtent can be
    // inflated several-fold when neither at the top nor at the
    // bottom, so the ratio is meaningless mid-scroll.
    if (!_locateHintUsed &&
        pixels <= vp * 0.5 &&
        tabs.length > 1 &&
        position.maxScrollExtent > 0) {
      _locateHintUsed = true;
      final dest = position.maxScrollExtent * targetIndex / (tabs.length - 1);
      _locateLog(
        () =>
            'hint target=$targetTabId '
            'beforePixels=$pixels dest=$dest delta=${dest - pixels} '
            'uncertain=false reversals=$_locateReversalCount '
            'stalls=$_locateStallCount mounted=false',
      );
      _jumpOverviewTo(dest);
      _scheduleLocateStep();
      return;
    }
    _locateHintUsed = true;

    // Mounted geometry snapshot (state 1), indices resolved live.
    var strictAbove = false;
    var strictBelow = false;
    int? minMountedIndex;
    int? maxMountedIndex;
    for (final tabId in _mountedCards.keys) {
      final index = indexById[tabId];
      if (index == null) continue;
      final box = _measurableCardBox(tabId);
      final top = box == null ? null : _cardTop(box);
      if (top == null) continue;
      if (minMountedIndex == null || index < minMountedIndex) {
        minMountedIndex = index;
      }
      if (maxMountedIndex == null || index > maxMountedIndex) {
        maxMountedIndex = index;
      }
      if (index > targetIndex && top < pixels) strictAbove = true;
      if (index < targetIndex && top >= pixels + vp) strictBelow = true;
    }

    if (strictAbove && strictBelow) {
      // Same-frame direction conflict: layout may be transiently
      // disordered. Wait bounded frames to settle; do not step.
      if (++_locateConflictWaits > _locateMaxConflictWaits) {
        _locateState = _AutoLocateState.timedOut;
        _locateLog(
          () =>
              'timedOut reason=conflict '
              'target=$targetTabId pixels=$pixels '
              'reversals=$_locateReversalCount '
              'stalls=$_locateStallCount',
        );
        return;
      }
      _locateLog(
        () =>
            'conflictWait target=$targetTabId '
            'pixels=$pixels waits=$_locateConflictWaits '
            'uncertain=true reversals=$_locateReversalCount '
            'stalls=$_locateStallCount mounted=false',
      );
      _scheduleLocateStep();
      return;
    }
    _locateConflictWaits = 0;

    final int direction;
    final bool uncertain;
    if (strictAbove) {
      direction = -1;
      uncertain = false;
    } else if (strictBelow) {
      direction = 1;
      uncertain = false;
    } else {
      // Uncertain zone: neither strict criterion holds. Explore
      // toward the side the mounted range has not covered yet; this
      // is a budgeted probe, not a direction proof, and flips decay
      // the step (floor 0.25 viewport).
      uncertain = true;
      if (maxMountedIndex != null && maxMountedIndex < targetIndex) {
        direction = 1;
      } else if (minMountedIndex != null && minMountedIndex > targetIndex) {
        direction = -1;
      } else if (_locateLastDirection != 0) {
        direction = _locateLastDirection;
      } else {
        direction = 1;
      }
    }
    if (_locateLastDirection != 0 && direction != _locateLastDirection) {
      _locateReversalCount++;
      _locateStepFraction = (_locateStepFraction / 2)
          .clamp(0.25, 0.9)
          .toDouble();
    } else if (!uncertain && _locateReversalCount == 0) {
      // Only restore full step before any reversal in this locate
      // cycle; once decayed, oscillation must not reset it to 0.9.
      _locateStepFraction = 0.9;
    }
    final step = direction * vp * _locateStepFraction;
    final next = (pixels + step)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    _locateLog(
      () =>
          'step target=$targetTabId '
          'beforePixels=$pixels dest=$next delta=${next - pixels} '
          'strictAbove=$strictAbove strictBelow=$strictBelow '
          'uncertain=$uncertain direction=$direction '
          'fraction=$_locateStepFraction '
          'reversals=$_locateReversalCount stalls=$_locateStallCount '
          'mounted=false '
          'mountedRange=$minMountedIndex..$maxMountedIndex',
    );
    if (next == pixels) {
      // At the scroll boundary and target still unmounted: explicit
      // failure state, never marked located.
      _locateState = _AutoLocateState.stoppedAtBoundary;
      _locateLog(
        () =>
            'stoppedAtBoundary reason=boundaryUnmounted '
            'target=$targetTabId pixels=$pixels '
            'reversals=$_locateReversalCount stalls=$_locateStallCount',
      );
      return;
    }
    if (_locateLastStepStartPixels != null &&
        (pixels - _locateLastStepStartPixels!).abs() < 0.5) {
      if (++_locateStallCount >= _locateMaxStalls) {
        _locateState = _AutoLocateState.timedOut;
        _locateLog(
          () =>
              'timedOut reason=stall '
              'target=$targetTabId pixels=$pixels '
              'reversals=$_locateReversalCount '
              'stalls=$_locateStallCount',
        );
        return;
      }
    } else {
      _locateStallCount = 0;
    }
    _locateLastStepStartPixels = pixels;
    _locateLastDirection = direction;
    _jumpOverviewTo(next);
    _scheduleLocateStep();
  }

  int _nowMs() =>
      widget.nowMsProvider?.call() ?? DateTime.now().millisecondsSinceEpoch;

  void _activateTabById(String tabId) {
    final realIndex = widget.controller.tabs.indexWhere((t) => t.id == tabId);
    if (realIndex < 0) return;
    // refreshActivation: clicking the already-active (timed-out) tab
    // still revives its lastActivatedAt (Stage I-1).
    widget.controller.selectTab(realIndex, refreshActivation: true);
    // Activating exits the overview but KEEPS the overlay memory:
    // reopening the overview returns to that overlay. The underlying
    // view mode is preserved (not reset to normal).
    setState(() {
      _isIdleView = false;
      _overlayOpen = false;
    });
    widget.controller.closeOverview();
  }

  void _closeTabById(String tabId) {
    final realIndex = widget.controller.tabs.indexWhere((t) => t.id == tabId);
    if (realIndex < 0) return;
    // Tab close clears its temp-ungrouped record in this pane.
    if (_tempIdsFor(widget.controller).contains(tabId)) {
      _updateTempIdsFor(widget.controller, (ids) => {...ids}..remove(tabId));
    }
    widget.controller.closeTab(realIndex);
  }

  @override
  void dispose() {
    // Overview itself closing ends the session: next entry may
    // auto-restore. State recreation while overview stays open
    // keeps the latch (no secondary auto-open).
    if (!widget.controller.isOverviewOpen) {
      _overlayClosedLatch.removeWhere((k) => k.startsWith('$_prefsScope|'));
    }
    _stationaryMenuTimer?.cancel();
    _hoverOpenTimer?.cancel();
    _overlayCloseTimer?.cancel();
    _hoverCooldownGeneration++;
    _hoverCooldownTimer?.cancel();
    widget.controller.removeListener(_onControllerChangedForAutoLocate);
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    SourceGroupCollapseStore.instance.removeListener(_onCollapseStoreChanged);
    ComicSourceManager().removeListener(_onComicSourceManagerChanged);
    _overviewScrollController.dispose();
    _idleScrollController.dispose();
    _idleOverlayScrollController.dispose();
    _idlePersistentScrollController.dispose();
    _idleOverlaySearchController.dispose();
    _idleOverlaySearchFocusNode.dispose();
    _persistentAreaScrollController.dispose();
    _sourceScrollController.dispose();
    _groupScrollController.dispose();
    _groupDetailScrollController.dispose();
    _groupDetailSearchController.dispose();
    _groupDetailSearchFocusNode.dispose();
    _mountedCards.clear();
    _persistentMountedTabs.clear();
    _persistentMountedGroups.clear();
    _orgMountedTabs.clear();
    _orgMountedGroups.clear();
    _overlayMountedTabs.clear();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _sheetSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        TabBookmarkManager.instance,
        TabHistoryManager.instance,
        TabClosedHistoryManager.instance,
        WorkspaceHistoryManager.instance,
        WorkspaceBookmarkManager.instance,
        appdata.settings,
        TabSnapshotManager.instance,
        TabSessionManager.instance,
      ]),
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final topInset = MediaQuery.of(context).padding.top;
        final headerHeight = widget.isDesktopTitleBarMode
            ? (topInset > 0 ? topInset : 40.0)
            : 48.0 + topInset;

        final allTabs = widget.controller.tabs;
        final activeIndex = widget.controller.activeIndex;

        final idleThresholdDays = appdata.settings.tabIdleThresholdDays;
        final idleEnabled = appdata.settings.tabIdleEnabled;
        // Disabled master switch: safely leave idle view (post-frame;
        // never setState during build) and hide the entry below.
        if (!idleEnabled && _isIdleView) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _isIdleView && !appdata.settings.tabIdleEnabled) {
              setState(() => _isIdleView = false);
            }
          });
        }
        final idleCtx = _idlePolicyContext();
        final idleNowMs = _nowMs();
        final idleTabs = idleTabsWithPolicy(
          allTabs,
          ctx: idleCtx,
          nowMs: idleNowMs,
        );
        final untimestampedEligible = untimestampedEligibleTabsOf(
          allTabs,
          ctx: idleCtx,
          nowMs: idleNowMs,
        );
        // Stage I-2 strict mutual exclusion: every non-idle surface
        // (normal/sections/groups/overlay) organizes activeViewTabs.
        final idleIdSet = {for (final t in idleTabs) t.id};
        final activeViewTabs = idleIdSet.isEmpty
            ? allTabs
            : [
                for (final t in allTabs)
                  if (!idleIdSet.contains(t.id)) t,
              ];
        // Phase 1C-2H.2: unified organization for this pane.
        // Persistent groups (custom + pinned) keep their locked form
        // in every view and are always retained (even empty, even
        // under search); nonpinned auto / Other follow the view.
        final organized = organizeTabGroups(
          tabs: activeViewTabs,
          groups: _persistentGroups,
          view: switch (_viewMode) {
            _SourceViewMode.normal => TabOrganizationView.normal,
            _SourceViewMode.sourceSections =>
              TabOrganizationView.sourceSections,
            _SourceViewMode.sourceGroups => TabOrganizationView.sourceGroups,
          },
          isKnownSource:
              widget.isKnownSource ?? (key) => ComicSource.find(key) != null,
          managerInitialized:
              widget.sourceManagerInitialized ?? _managerInitialized,
          sourceNameOf:
              widget.sourceNameOf ?? (key) => ComicSource.find(key)?.name,
          displayPrefs: _displayPrefs,
          tempUngroupedTabIds: _tempIdsFor(widget.controller),
          autoSortOrder: parseAutoGroupSortOrder(
            appdata.settings[tabAutoGroupSortPrefsKey],
          ),
        );
        final hasPersistent = organized.any((e) => e.isPersistent);
        final activeTabId = (activeIndex >= 0 && activeIndex < allTabs.length)
            ? allTabs[activeIndex].id
            : null;
        bool matchesSearch(TabItem t) {
          if (_searchQuery.trim().isEmpty) return true;
          final q = _searchQuery.trim().toLowerCase();
          return t.title.toLowerCase().contains(q) ||
              t.subtitle?.toLowerCase().contains(q) == true ||
              t.intent?.sourceKey?.toLowerCase().contains(q) == true;
        }

        // Search filters tabs inside each container and hides
        // zero-match nonpersistent containers; persistent containers
        // are never deleted by search. In sourceGroups a query
        // matching the group name/key shows all its tabs. Collapse
        // (section form only) comes from the per-(desktop,pane)
        // store; a collapsed section holding this pane's active tab
        // is temporarily expanded for this pane only (derived here,
        // never written to the store).
        final collapseStore = SourceGroupCollapseStore.instance;
        final orgDisplay = <_OrgDisplay>[];
        for (final entry in organized) {
          if (entry.form == OrganizedGroupForm.flat) continue;
          // Stage I-2: a persistent (custom/pinned) group whose every
          // member is idle is hidden in non-idle views; a truly empty
          // (0-member in allTabs) group keeps its restore contract.
          if (entry.isPersistent &&
              entry.tabs.isEmpty &&
              idleIdSet.isNotEmpty &&
              _persistentGroupHasAnyMember(entry, allTabs)) {
            continue;
          }
          final q = _searchQuery.trim().toLowerCase();
          final nameMatch =
              _viewMode == _SourceViewMode.sourceGroups &&
              q.isNotEmpty &&
              (entry.displayName.toLowerCase().contains(q) ||
                  entry.key.toLowerCase().contains(q) ||
                  (entry.kind == OrganizedGroupKind.other &&
                      'Other'.tl.toLowerCase().contains(q)));
          final matched = nameMatch
              ? entry.tabs
              : entry.tabs.where(matchesSearch).toList();
          if (q.isNotEmpty && matched.isEmpty && !entry.isPersistent) {
            continue;
          }
          final collapsed =
              entry.form == OrganizedGroupForm.section &&
              collapseStore.isCollapsedIn(_prefsScope, entry.key);
          final isActiveSection =
              activeTabId != null && entry.tabs.any((t) => t.id == activeTabId);
          final tempExpanded = collapsed && isActiveSection;
          orgDisplay.add(
            _OrgDisplay(
              entry: entry,
              tabs: matched,
              collapsed: collapsed,
              tempExpanded: tempExpanded,
              expanded: !collapsed || tempExpanded,
            ),
          );
        }
        final flatTabs = [
          for (final entry in organized)
            if (entry.form == OrganizedGroupForm.flat)
              ...entry.tabs.where(matchesSearch),
        ];
        // Stage I-3b: idle reuses the main three-state organization
        // over idleTabs only; only groups with >=1 idle tab show and
        // the non-idle all-idle-group hiding rule is not applied.
        final idleOrganized = _isIdleView
            ? _idleOrganized(idleTabs, mode: _idleSourceMode)
            : const <OrganizedTabGroup>[];
        final idleOrgDisplay = <_OrgDisplay>[];
        if (_isIdleView) {
          final q = _searchQuery.trim().toLowerCase();
          for (final entry in idleOrganized) {
            if (entry.form == OrganizedGroupForm.flat) continue;
            final nameMatch =
                _idleSourceMode == _SourceViewMode.sourceGroups &&
                q.isNotEmpty &&
                (entry.displayName.toLowerCase().contains(q) ||
                    entry.key.toLowerCase().contains(q) ||
                    (entry.kind == OrganizedGroupKind.other &&
                        'Other'.tl.toLowerCase().contains(q)));
            final matched = nameMatch
                ? entry.tabs
                : entry.tabs.where(matchesSearch).toList();
            if (matched.isEmpty) continue;
            final collapsed =
                entry.form == OrganizedGroupForm.section &&
                _idleCollapsedGroupKeys.contains(entry.key);
            idleOrgDisplay.add(
              _OrgDisplay(
                entry: entry,
                tabs: matched,
                collapsed: collapsed,
                tempExpanded: false,
                expanded: !collapsed,
              ),
            );
          }
        }
        final idleFlatTabs = [
          for (final entry in idleOrganized)
            if (entry.form == OrganizedGroupForm.flat)
              ...entry.tabs.where(matchesSearch),
        ];
        final idleHasPersistent = idleOrgDisplay.any(
          (d) => d.entry.isPersistent,
        );
        // 2I: REAL placeholder preview - displays reorder in memory
        // to the preview order (source slot = placeholder); the
        // persisted order is untouched until drop commits once.
        if (_groupDragging && _groupPreviewOrder != null) {
          final preview = _groupPreviewOrder!;
          int rank(_OrgDisplay d) {
            final i = preview.indexOf(groupDragIdOf(d.entry));
            return i < 0 ? preview.length + 1 : i;
          }

          final indexed = orgDisplay.indexed.toList()
            ..sort((a, b) {
              final byRank = rank(a.$2).compareTo(rank(b.$2));
              return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
            });
          orgDisplay
            ..clear()
            ..addAll([for (final e in indexed) e.$2]);
        }
        _hasVisibleUngrouped =
            orgDisplay.any((d) => d.entry.kind == OrganizedGroupKind.other) ||
            flatTabs.isNotEmpty;
        // Phase 1C-2H.3 group overlay resolution, independent of the
        // main view's form/search/idle state. Empty custom/pinned
        // groups resolve; dissolved/nonexistent memory is invalid and
        // falls back to the main overview (memory cleared). Closing
        // the last tab of a nonpinned/Other group keeps an empty
        // overlay via the cached snapshot (returnable by back /
        // outside tap); a dissolved custom group never snapshots.
        OrganizedTabGroup? overlayEntry;
        if (_overlayOpen && _overlayGroupId != null) {
          overlayEntry = resolveGroupOverlayEntry(
            tabs: activeViewTabs,
            groups: _persistentGroups,
            groupId: _overlayGroupId!,
            isKnownSource:
                widget.isKnownSource ?? (key) => ComicSource.find(key) != null,
            managerInitialized:
                widget.sourceManagerInitialized ?? _managerInitialized,
            sourceNameOf:
                widget.sourceNameOf ?? (key) => ComicSource.find(key)?.name,
            displayPrefs: _displayPrefs,
            tempUngroupedTabIds: _tempIdsFor(widget.controller),
          );
          if (overlayEntry != null) {
            _overlayCachedEntry = overlayEntry;
          } else if (_overlayCachedEntry != null &&
              overlayGroupIdOf(_overlayCachedEntry!) == _overlayGroupId &&
              !(_overlayCachedEntry!.isCustom &&
                  !_persistentGroups.any(
                    (g) => g.groupId == _overlayGroupId,
                  ))) {
            final cached = _overlayCachedEntry!;
            overlayEntry = OrganizedTabGroup(
              key: cached.key,
              kind: cached.kind,
              form: cached.form,
              displayName: cached.displayName,
              tabs: const [],
              group: cached.group,
              sourceKey: cached.sourceKey,
              pinnedState: cached.pinnedState,
            );
          } else {
            final invalidId = _overlayGroupId;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _overlayOpen && _overlayGroupId == invalidId) {
                _clearOverlayMemoryIf(invalidId!);
              }
            });
          }
        }
        final isGroupOverlayOpen = overlayEntry != null;
        OrganizedTabGroup? idleOverlayEntry;
        if (_isIdleView && _idleOverlayGroupId != null) {
          for (final e in _idleOrganized(
            idleTabs,
            mode: _SourceViewMode.sourceGroups,
          )) {
            if (overlayGroupIdOf(e) == _idleOverlayGroupId) {
              idleOverlayEntry = e;
              break;
            }
          }
        }
        final baseTabs = _isIdleView ? idleTabs : activeViewTabs;
        final filteredTabs = _isIdleView
            ? baseTabs.where(matchesSearch).toList()
            : [for (final d in orgDisplay) ...d.tabs, ...flatTabs];

        final tabBarPosition = resolveTabBarPosition(
          appdata.settings['tabBarPosition'],
          appdata.settings[tabBarPositionKeyForPane(switch (PaneScope.maybeOf(
                context,
              )) {
                QuickNavPane.left => 'left',
                QuickNavPane.right => 'right',
                _ => null,
              }) ??
              ''],
        );
        // Header actions shared by the top row (horizontal bar) and
        // the vertical sidebar column (left/right bar). Search and
        // idle entry are NOT here: they stay in their top row.
        final overviewCountBadge = Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${allTabs.length}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: colors.onPrimaryContainer,
            ),
          ),
        );
        final overviewHeaderActions = <Widget>[
          // Create custom group (empty group;
          // form follows the current view).
          IconButton(
            key: const ValueKey('overview_create_group'),
            icon: const CustomSlotIcon(
              slot: 'overview_create_group',
              fallback: Icons.create_new_folder_outlined,
              size: 20,
            ),
            tooltip: 'New group'.tl,
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.all(4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: _createCustomGroup,
          ),
          const SizedBox(width: 4),

          // Group-by-source toggle: leftmost of the
          // right action group, immediately left of
          // the restore button when present.
          IconButton(
            // Stage I-3b: shared button reflects/cycles the idle
            // presentation while idle, the main mode otherwise.
            key: ValueKey(switch (_isIdleView ? _idleSourceMode : _viewMode) {
              _SourceViewMode.normal => 'overview_source_entry',
              _SourceViewMode.sourceSections => 'overview_source_back',
              _SourceViewMode.sourceGroups => 'overview_source_groups',
            }),
            icon: CustomSlotIcon(
              slot: 'overview_source',
              fallback: switch (_isIdleView ? _idleSourceMode : _viewMode) {
                _SourceViewMode.normal => Icons.source_outlined,
                _SourceViewMode.sourceSections => Icons.source_rounded,
                _SourceViewMode.sourceGroups =>
                  Icons.dashboard_customize_rounded,
              },
              size: 20,
            ),
            tooltip: switch (_isIdleView ? _idleSourceMode : _viewMode) {
              _SourceViewMode.normal => 'Group by source'.tl,
              _SourceViewMode.sourceSections => 'Source groups'.tl,
              _SourceViewMode.sourceGroups => 'Back to all tabs'.tl,
            },
            color:
                ((_isIdleView ? _idleSourceMode : _viewMode) !=
                    _SourceViewMode.normal)
                ? colors.onPrimaryContainer
                : null,
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.all(4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor:
                  ((_isIdleView ? _idleSourceMode : _viewMode) !=
                      _SourceViewMode.normal)
                  ? colors.primaryContainer
                  : null,
            ),
            onPressed: _toggleSourceView,
          ),
          const SizedBox(width: 4),

          if (TabSessionManager.instance.hasRestorableLastSession) ...[
            IconButton(
              key: const ValueKey('overview_restore_last_session'),
              icon: const Icon(Icons.restore_page_rounded, size: 20),
              tooltip: 'Restore Previous Workspace'.tl,
              style: IconButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.all(4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () async {
                await TabRouter.restoreLastSession();
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(width: 4),
          ],

          // History Button
          IconButton(
            key: const ValueKey('overview_header_history'),
            icon: const CustomSlotIcon(
              slot: 'overview_history',
              fallback: Icons.history_rounded,
              size: 20,
            ),
            tooltip: 'History'.tl,
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.all(4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () {
              setState(() {
                _sheetSearchQuery = '';
                _sheetSearchController.clear();
                _activeSheet = _activeSheet == _OverviewSheet.history
                    ? _OverviewSheet.none
                    : _OverviewSheet.history;
              });
            },
          ),
          const SizedBox(width: 4),

          // Bookmarks Button
          IconButton(
            key: const ValueKey('overview_header_bookmarks'),
            icon: CustomSlotIcon(
              slot: 'overview_bookmarks',
              fallback: _activeSheet == _OverviewSheet.bookmarks
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_outline_rounded,
              size: 20,
            ),
            tooltip: 'Bookmarks'.tl,
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.all(4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () {
              setState(() {
                _sheetSearchQuery = '';
                _sheetSearchController.clear();
                _activeSheet = _activeSheet == _OverviewSheet.bookmarks
                    ? _OverviewSheet.none
                    : _OverviewSheet.bookmarks;
              });
            },
          ),
          const SizedBox(width: 4),

          // Close Overview Button
          IconButton(
            key: const ValueKey('overview_header_close'),
            icon: const CustomSlotIcon(
              slot: 'overview_close',
              fallback: Icons.close,
              size: 20,
            ),
            tooltip: 'Close'.tl,
            style: IconButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.all(4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: widget.controller.closeOverview,
          ),
        ];
        // Vertical bar: actions anchor to the BOTTOM of the sidebar
        // column at the bar's inner edge, so the close button (last)
        // sits where the tab-bar overview trigger is (bottom, inner
        // edge). Width matches the bar content (minus resize handle).
        Widget overviewSidebarActions() => Container(
          key: const ValueKey('overview_sidebar_actions'),
          width:
              (parseVerticalTabBarWidth(
                        appdata.settings[kTabBarVerticalWidthKey],
                      ) -
                      6)
                  .clamp(0.0, MediaQuery.of(context).size.width * 0.4),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).padding.bottom + 4,
          ),
          child: Column(
            crossAxisAlignment: tabBarPosition == TabBarPosition.left
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              const Spacer(),
              overviewCountBadge,
              const SizedBox(height: 8),
              ...overviewHeaderActions,
            ],
          ),
        );

        // Horizontal bar: header row mirrors the tab bar itself -
        // top bar -> row at top, bottom bar -> row at bottom - with
        // the close button at the right end where the overview
        // trigger sits (right padding 2 centers it on the 32px
        // trigger slot; window-button reserve kept on top/desktop).
        Widget overviewHeaderRow({required bool bottom}) {
          final inset = bottom
              ? MediaQuery.of(context).padding.bottom
              : topInset;
          return Container(
            key: ValueKey(
              bottom ? 'overview_header_bottom' : 'overview_header_top',
            ),
            height: widget.isDesktopTitleBarMode && !bottom
                ? headerHeight
                : kTabBarHeight + inset,
            padding: EdgeInsets.only(
              top: bottom || widget.isDesktopTitleBarMode ? 0 : topInset,
              bottom: bottom ? inset : 0,
              left: 16,
              right: 2,
            ),
            color: Colors.transparent,
            child: LayoutBuilder(
              builder: (context, headerConstraints) {
                final canReserve =
                    !bottom &&
                    widget.isDesktopTitleBarMode &&
                    widget.reserveWindowButtons &&
                    headerConstraints.maxWidth > (kWindowButtonsWidth + 180);
                return Row(
                  children: [
                    overviewCountBadge,
                    const Spacer(),
                    ...overviewHeaderActions,
                    if (canReserve) const SizedBox(width: kWindowButtonsWidth),
                  ],
                );
              },
            ),
          );
        }

        Widget overviewContent = Stack(
          children: [
            // Background blur and tap to dismiss, clipped to avoid leaking outside panel bounds
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_activeSheet != _OverviewSheet.none) {
                    setState(() => _activeSheet = _OverviewSheet.none);
                  } else {
                    widget.controller.closeOverview();
                  }
                },
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Container(
                      color: colors.surface.withValues(alpha: 0.92),
                    ),
                  ),
                ),
              ),
            ),

            // Main Overview Panel (inert + dimmed behind the group
            // overlay window; the scrim absorbs outside taps).
            Positioned.fill(
              child: AbsorbPointer(
                absorbing: isGroupOverlayOpen && !_overlayHiddenForDrag,
                child: Row(
                  children: [
                    if (tabBarPosition == TabBarPosition.left)
                      overviewSidebarActions(),
                    Expanded(
                      child: Column(
                        children: [
                          // Header row mirrors the tab bar: top bar
                          // here, bottom bar at the column bottom,
                          // vertical bar in the sidebar column.
                          if (tabBarPosition == TabBarPosition.top)
                            overviewHeaderRow(bottom: false),

                          // Phase 1C-2F: search + idle entry share one row at
                          // equal height (46). By default each takes 50% with an
                          // 8dp gap; while search is expanded (focus or query)
                          // the gap and idle card are not rendered and the
                          // TextField takes the full row. The TextField stays
                          // in the same Expanded with a stable key either way.
                          if (!isGroupOverlayOpen)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 6,
                              ),
                              child: SizedBox(
                                height: 46,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        key: const ValueKey(
                                          'overview_search_field',
                                        ),
                                        controller: _searchController,
                                        focusNode: _searchFocusNode,
                                        onChanged: (val) {
                                          // Typing cancels any in-flight locate
                                          // for the whole session; clearing must
                                          // not re-locate.
                                          _cancelAutoLocate();
                                          setState(() {
                                            _searchQuery = val;
                                          });
                                        },
                                        style: const TextStyle(fontSize: 13),
                                        decoration: InputDecoration(
                                          hintText: 'Search tabs...'.tl,
                                          hintStyle: TextStyle(
                                            fontSize: 13,
                                            color: colors.onSurfaceVariant
                                                .withValues(alpha: 0.7),
                                          ),
                                          prefixIcon: _searchExpanded
                                              ? IconButton(
                                                  key: const ValueKey(
                                                    'overview_search_exit',
                                                  ),
                                                  icon: const Icon(
                                                    Icons.arrow_back_rounded,
                                                    size: 18,
                                                  ),
                                                  color:
                                                      colors.onSurfaceVariant,
                                                  tooltip: 'Back'.tl,
                                                  onPressed: _exitSearch,
                                                )
                                              : Icon(
                                                  Icons.search,
                                                  size: 18,
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          suffixIcon: _searchQuery.isNotEmpty
                                              ? IconButton(
                                                  key: const ValueKey(
                                                    'overview_search_clear',
                                                  ),
                                                  icon: const Icon(
                                                    Icons.clear,
                                                    size: 16,
                                                  ),
                                                  onPressed:
                                                      _clearSearchKeepFocus,
                                                )
                                              : null,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                vertical: 0,
                                                horizontal: 12,
                                              ),
                                          filled: true,
                                          fillColor: colors
                                              .surfaceContainerHighest
                                              .withValues(alpha: 0.6),
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                            borderSide: BorderSide.none,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (!_searchExpanded && idleEnabled) ...[
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Material(
                                          color: _isIdleView
                                              ? colors.primaryContainer
                                              : colors.surfaceContainerHighest
                                                    .withValues(alpha: 0.6),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: InkWell(
                                            key: ValueKey(
                                              _isIdleView
                                                  ? 'overview_idle_back'
                                                  : 'overview_idle_entry',
                                            ),
                                            onTap: _toggleIdleView,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                  ),
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    _isIdleView
                                                        ? Icons
                                                              .arrow_back_rounded
                                                        : Icons
                                                              .schedule_rounded,
                                                    size: 18,
                                                    color: _isIdleView
                                                        ? colors
                                                              .onPrimaryContainer
                                                        : colors.primary,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          'Idle tabs'.tl,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 13,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: _isIdleView
                                                                ? colors
                                                                      .onPrimaryContainer
                                                                : colors
                                                                      .onSurface,
                                                          ),
                                                        ),
                                                        Text(
                                                          _isIdleView
                                                              ? 'Back to all tabs'
                                                                    .tl
                                                              : 'Not opened for over @days days'
                                                                    .tlParams({
                                                                      'days':
                                                                          idleThresholdDays,
                                                                    }),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: _isIdleView
                                                                ? colors
                                                                      .onPrimaryContainer
                                                                      .withValues(
                                                                        alpha:
                                                                            0.8,
                                                                      )
                                                                : colors
                                                                      .onSurfaceVariant,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    key: const ValueKey(
                                                      'overview_idle_badge',
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 1,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: colors.primary,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      idleTabs.length > 99
                                                          ? '99+'
                                                          : '${idleTabs.length}',
                                                      maxLines: 1,
                                                      softWrap: false,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: colors.onPrimary,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),

                          if (idleEnabled &&
                              !isGroupOverlayOpen &&
                              !_searchExpanded &&
                              untimestampedEligible.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  key: const ValueKey(
                                    'overview_idle_mark_untimestamped',
                                  ),
                                  onPressed: _markUntimestampedIdle,
                                  icon: const Icon(
                                    Icons.schedule_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    'Mark @count untimestamped tabs as idle'
                                        .tlParams({
                                          'count': untimestampedEligible.length,
                                        }),
                                  ),
                                ),
                              ),
                            ),

                          if (_isIdleView && idleTabs.isNotEmpty)
                            _buildIdleToolbar(colors, idleTabs),

                          const Divider(height: 1),

                          // Cards Grid or Empty State
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                if (_isIdleView && idleTabs.isEmpty) {
                                  return Center(
                                    key: const ValueKey('overview_idle_empty'),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.schedule_rounded,
                                          size: 48,
                                          color: colors.outline,
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'No idle tabs'.tl,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          key: const ValueKey(
                                            'overview_idle_empty_threshold',
                                          ),
                                          '${'Idle tab threshold (days)'.tl}: $idleThresholdDays',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        TextButton(
                                          key: const ValueKey(
                                            'overview_idle_empty_back',
                                          ),
                                          onPressed: _toggleIdleView,
                                          child: Text('Back to all tabs'.tl),
                                        ),
                                      ],
                                    ),
                                  );
                                }

                                if (allTabs.isEmpty && !hasPersistent) {
                                  return Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.tab_outlined,
                                          size: 64,
                                          color: colors.outline,
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          'No tabs open'.tl,
                                          style: TextStyle(
                                            fontSize: 15,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        if (TabSessionManager
                                            .instance
                                            .hasRestorableLastSession) ...[
                                          FilledButton.icon(
                                            key: const ValueKey(
                                              'overview_empty_restore_session',
                                            ),
                                            icon: const Icon(
                                              Icons.restore_page_rounded,
                                              size: 18,
                                            ),
                                            label: Text(
                                              'Restore Previous Workspace'.tl,
                                            ),
                                            onPressed: () async {
                                              await TabRouter.restoreLastSession();
                                              if (mounted) setState(() {});
                                            },
                                          ),
                                          const SizedBox(height: 8),
                                        ],
                                        FilledButton.tonal(
                                          onPressed:
                                              widget.controller.closeOverview,
                                          child: Text('Close'.tl),
                                        ),
                                      ],
                                    ),
                                  );
                                }

                                if (filteredTabs.isEmpty &&
                                    (_isIdleView || !hasPersistent)) {
                                  return Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.search_off_rounded,
                                          size: 48,
                                          color: colors.outline,
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          'No matching tabs'.tl,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        TextButton(
                                          key: const ValueKey(
                                            'overview_clear_search_empty',
                                          ),
                                          onPressed: _clearSearchKeepFocus,
                                          child: Text('Clear search'.tl),
                                        ),
                                      ],
                                    ),
                                  );
                                }

                                final availableWidth = constraints.maxWidth;
                                final availableHeight = constraints.maxHeight;
                                final defaultPaneAspectRatio =
                                    (availableHeight > 0)
                                    ? (availableWidth / availableHeight)
                                    : 0.65;

                                final cardSizeSetting =
                                    appdata.settings['tabCardSize'] ??
                                    'adaptive';

                                final bool isUltraNarrow =
                                    availableWidth < 340.0;
                                final bool isNarrow = availableWidth < 500.0;
                                final double horizontalPadding = isUltraNarrow
                                    ? 8.0
                                    : (isNarrow ? 10.0 : 14.0);
                                final double verticalPadding = isUltraNarrow
                                    ? 10.0
                                    : (isNarrow ? 12.0 : 14.0);
                                final double paddingH = horizontalPadding * 2;
                                final double spacing = isUltraNarrow
                                    ? 6.0
                                    : (isNarrow ? 8.0 : 12.0);

                                final config = switch (cardSizeSetting) {
                                  'compact' => _compactConfig,
                                  'large' => _largeConfig,
                                  _ => _adaptiveConfig,
                                };

                                // Use the actual pane width, not the physical window width.
                                final double innerWidth = math.max(
                                  0.0,
                                  availableWidth - paddingH,
                                );

                                // Rounding switches to the next column near the midpoint, avoiding
                                // large dead side margins before the next floor threshold.
                                final int desiredColumns = math.max(
                                  1,
                                  ((innerWidth + spacing) /
                                          (config.targetWidth + spacing))
                                      .round(),
                                );

                                // Guardrail so rounding never squeezes cards below minWidth.
                                final int maxColumnsByMinWidth = math.max(
                                  1,
                                  ((innerWidth + spacing) /
                                          (config.minWidth + spacing))
                                      .floor(),
                                );

                                // Wide-screen column cap applied after the minWidth guardrail.
                                final int cappedColumns = math.min(
                                  config.maxColumns,
                                  math.min(
                                    desiredColumns,
                                    maxColumnsByMinWidth,
                                  ),
                                );

                                // Intentional narrow-pane exception: force 2 columns when width >= 240dp,
                                // which may yield cardWidth < config.minWidth (especially in large mode).
                                final int minColumns = availableWidth >= 240.0
                                    ? 2
                                    : 1;
                                final int crossAxisCount = math.max(
                                  minColumns,
                                  cappedColumns,
                                );

                                final effectiveMaxGridWidth =
                                    crossAxisCount * config.maxWidth +
                                    (crossAxisCount - 1) * spacing +
                                    paddingH;
                                final effectiveGridWidth = math.min(
                                  availableWidth,
                                  effectiveMaxGridWidth,
                                );
                                final cardWidth = math.max(
                                  1.0,
                                  (effectiveGridWidth -
                                          paddingH -
                                          (crossAxisCount - 1) * spacing) /
                                      crossAxisCount,
                                );

                                if (_isIdleView &&
                                    !_idleTimeBySource &&
                                    _idleSourceMode ==
                                        _SourceViewMode.sourceGroups) {
                                  return _buildSourceGroupsView(
                                    context: context,
                                    colors: colors,
                                    groups: idleOrgDisplay,
                                    activeIndex: activeIndex,
                                    effectiveGridWidth: effectiveGridWidth,
                                    horizontalPadding: horizontalPadding,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    defaultPaneAspectRatio:
                                        defaultPaneAspectRatio,
                                    idle: true,
                                    idleCtx: idleCtx,
                                    idleNowMs: idleNowMs,
                                  );
                                }
                                if (_isIdleView &&
                                    !_idleTimeBySource &&
                                    _idleSourceMode ==
                                        _SourceViewMode.sourceSections) {
                                  return _buildOrganizedSectionsView(
                                    context: context,
                                    colors: colors,
                                    displays: idleOrgDisplay,
                                    activeIndex: activeIndex,
                                    effectiveGridWidth: effectiveGridWidth,
                                    horizontalPadding: horizontalPadding,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    defaultPaneAspectRatio:
                                        defaultPaneAspectRatio,
                                    idle: true,
                                    idleCtx: idleCtx,
                                    idleNowMs: idleNowMs,
                                  );
                                }
                                if (!_isIdleView &&
                                    _viewMode == _SourceViewMode.sourceGroups) {
                                  const double innerH = 10.0;
                                  final double sectionCardWidth = math.max(
                                    1.0,
                                    (effectiveGridWidth -
                                            horizontalPadding * 2 -
                                            innerH * 2 -
                                            (crossAxisCount - 1) * spacing) /
                                        crossAxisCount,
                                  );
                                  _lastOrgLayout = _OrgLocateLayout(
                                    mode: _SourceViewMode.sourceGroups,
                                    displays: orgDisplay,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    sectionCardWidth: sectionCardWidth,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                  );
                                  return _buildSourceGroupsView(
                                    context: context,
                                    colors: colors,
                                    groups: orgDisplay,
                                    activeIndex: activeIndex,
                                    effectiveGridWidth: effectiveGridWidth,
                                    horizontalPadding: horizontalPadding,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    defaultPaneAspectRatio:
                                        defaultPaneAspectRatio,
                                  );
                                }
                                if (!_isIdleView &&
                                    _viewMode ==
                                        _SourceViewMode.sourceSections) {
                                  const double innerH = 10.0;
                                  final double sectionCardWidth = math.max(
                                    1.0,
                                    (effectiveGridWidth -
                                            horizontalPadding * 2 -
                                            innerH * 2 -
                                            (crossAxisCount - 1) * spacing) /
                                        crossAxisCount,
                                  );
                                  _lastOrgLayout = _OrgLocateLayout(
                                    mode: _SourceViewMode.sourceSections,
                                    displays: orgDisplay,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    sectionCardWidth: sectionCardWidth,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                  );
                                  return _buildOrganizedSectionsView(
                                    context: context,
                                    colors: colors,
                                    displays: orgDisplay,
                                    activeIndex: activeIndex,
                                    effectiveGridWidth: effectiveGridWidth,
                                    horizontalPadding: horizontalPadding,
                                    verticalPadding: verticalPadding,
                                    spacing: spacing,
                                    crossAxisCount: crossAxisCount,
                                    cardWidth: cardWidth,
                                    defaultPaneAspectRatio:
                                        defaultPaneAspectRatio,
                                  );
                                }
                                if (!_isIdleView &&
                                    _viewMode == _SourceViewMode.normal) {
                                  _lastNormalFlatTabs = flatTabs;
                                  final persistentIds = <String>{};
                                  final persistentDragIds = <String, String>{};
                                  for (final d in orgDisplay) {
                                    if (!d.entry.isPersistent) continue;
                                    final dragId = groupDragIdOf(d.entry);
                                    for (final t in d.tabs) {
                                      persistentIds.add(t.id);
                                      persistentDragIds[t.id] = dragId;
                                    }
                                  }
                                  _lastPersistentTabIds = persistentIds;
                                  _lastPersistentGroupDragIdByTabId =
                                      persistentDragIds;
                                }

                                final normalGrid = Align(
                                  alignment: Alignment.topCenter,
                                  child: SizedBox(
                                    width: effectiveGridWidth,
                                    child: NotificationListener<ScrollNotification>(
                                      onNotification:
                                          _onOverviewScrollNotification,
                                      child: Listener(
                                        // No onPointerDown cancel: a plain tap
                                        // must not be mistaken for the user
                                        // taking over scrolling. Wheel, drag
                                        // and UserScrollNotification still cancel.
                                        onPointerSignal: (event) {
                                          if (!_isIdleView &&
                                              event is PointerScrollEvent) {
                                            _cancelAutoLocate();
                                          }
                                        },
                                        child: MasonryGridView.count(
                                          controller: _isIdleView
                                              ? _idleScrollController
                                              : _overviewScrollController,
                                          padding: EdgeInsets.symmetric(
                                            horizontal: horizontalPadding,
                                            vertical: verticalPadding,
                                          ),
                                          crossAxisCount: crossAxisCount,
                                          mainAxisSpacing: spacing,
                                          crossAxisSpacing: spacing,
                                          itemCount:
                                              (_isIdleView
                                                      ? idleFlatTabs
                                                      : flatTabs)
                                                  .length,
                                          itemBuilder: (context, index) {
                                            final tab = (_isIdleView
                                                ? idleFlatTabs
                                                : flatTabs)[index];
                                            final actualIndex = widget
                                                .controller
                                                .tabs
                                                .indexOf(tab);
                                            final isActive =
                                                actualIndex == activeIndex;
                                            final isReorderTarget =
                                                _hoverReorderTargetIndex ==
                                                actualIndex;

                                            if (_isIdleView) {
                                              // Derived view: reuse the card body
                                              // (activate/close by tab.id) with no
                                              // mount probe and no drag-reorder.
                                              return _buildCardBody(
                                                context: context,
                                                tab: tab,
                                                actualIndex: actualIndex,
                                                isActive: isActive,
                                                isReorderTarget: false,
                                                defaultPaneAspectRatio:
                                                    defaultPaneAspectRatio,
                                                cardWidth: cardWidth,
                                                idleAgeDays: idleAgeDaysOf(
                                                  tab,
                                                  ctx: idleCtx,
                                                  nowMs: idleNowMs,
                                                ),
                                              );
                                            }
                                            return _TabCardMountProbe(
                                              key: ValueKey(
                                                'mount_probe_${tab.id}',
                                              ),
                                              tabId: tab.id,
                                              onMount: _registerMountedCard,
                                              onUnmount: _unregisterMountedCard,
                                              child: _buildTabCard(
                                                context: context,
                                                tab: tab,
                                                actualIndex: actualIndex,
                                                isActive: isActive,
                                                isReorderTarget:
                                                    isReorderTarget,
                                                defaultPaneAspectRatio:
                                                    defaultPaneAspectRatio,
                                                cardWidth: cardWidth,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                                if (_isIdleView) {
                                  if (_idleTimeBySource) {
                                    return _buildIdleTimeSourceView(
                                      colors: colors,
                                      filteredIdleTabs: filteredTabs,
                                      idleCtx: idleCtx,
                                      idleNowMs: idleNowMs,
                                      activeIndex: activeIndex,
                                      horizontalPadding: horizontalPadding,
                                      verticalPadding: verticalPadding,
                                      spacing: spacing,
                                      cardWidth: cardWidth,
                                      defaultPaneAspectRatio:
                                          defaultPaneAspectRatio,
                                    );
                                  }
                                  // Idle normal: main同款 persistent area
                                  // above the flat grid (idle-isolated).
                                  if (!idleHasPersistent) return normalGrid;
                                  return Column(
                                    key: const ValueKey(
                                      'overview_idle_normal_pinned_area',
                                    ),
                                    children: [
                                      _buildPersistentArea(
                                        context: context,
                                        colors: colors,
                                        displays: [
                                          for (final d in idleOrgDisplay)
                                            if (d.entry.isPersistent) d,
                                        ],
                                        activeIndex: activeIndex,
                                        horizontalPadding: horizontalPadding,
                                        spacing: spacing,
                                        cardWidth: cardWidth,
                                        defaultPaneAspectRatio:
                                            defaultPaneAspectRatio,
                                        idle: true,
                                        idleCtx: idleCtx,
                                        idleNowMs: idleNowMs,
                                      ),
                                      Expanded(child: normalGrid),
                                    ],
                                  );
                                }
                                if (!hasPersistent) {
                                  return _dropTarget(
                                    key: const ValueKey(
                                      'overview_flat_ungroup_zone',
                                    ),
                                    target: null,
                                    acceptNoOp: false,
                                    child: normalGrid,
                                  );
                                }
                                // Normal: persistent group area (sortOrder,
                                // locked forms) above the flat Masonry area.
                                // No persistent group -> the original single
                                // MasonryGridView unchanged.
                                return Column(
                                  key: const ValueKey(
                                    'overview_normal_pinned_area',
                                  ),
                                  children: [
                                    _buildPersistentArea(
                                      context: context,
                                      colors: colors,
                                      displays: [
                                        for (final d in orgDisplay)
                                          if (d.entry.isPersistent) d,
                                      ],
                                      activeIndex: activeIndex,
                                      horizontalPadding: horizontalPadding,
                                      spacing: spacing,
                                      cardWidth: cardWidth,
                                      defaultPaneAspectRatio:
                                          defaultPaneAspectRatio,
                                    ),
                                    Expanded(
                                      child: _dropTarget(
                                        key: const ValueKey(
                                          'overview_flat_ungroup_zone',
                                        ),
                                        target: null,
                                        acceptNoOp: false,
                                        child: normalGrid,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          if (tabBarPosition == TabBarPosition.bottom)
                            overviewHeaderRow(bottom: true),
                        ],
                      ),
                    ),
                    if (tabBarPosition == TabBarPosition.right)
                      overviewSidebarActions(),
                  ],
                ),
              ),
            ),

            // Bookmarks Modal Sheet
            if (_activeSheet == _OverviewSheet.bookmarks)
              Positioned.fill(
                child: _buildBookmarksModal(context, colors, headerHeight),
              ),

            // History Modal Sheet
            if (_activeSheet == _OverviewSheet.history)
              Positioned.fill(
                child: _buildHistoryModal(context, colors, headerHeight),
              ),

            // Phase 1C-2H.3 group overlay: floating window over the
            // dimmed main overview.
            if (overlayEntry != null)
              Positioned.fill(
                // Offstage proxy during drag-out: visually closed,
                // main overview interactive, Draggable session alive.
                child: Offstage(
                  offstage: _overlayHiddenForDrag,
                  child: _buildGroupOverlay(
                    context: context,
                    colors: colors,
                    entry: overlayEntry,
                    activeIndex: activeIndex,
                  ),
                ),
              ),
            if (idleOverlayEntry != null)
              Positioned.fill(
                child: _buildGroupOverlay(
                  context: context,
                  colors: colors,
                  entry: idleOverlayEntry,
                  activeIndex: activeIndex,
                  idle: true,
                  idleCtx: idleCtx,
                  idleNowMs: idleNowMs,
                ),
              ),
            // 2I bottom ungroup bar only during a group drag; a
            // single-tab drag gets the temp placeholder only when
            // no ungrouped area (Other/flat) is visible.
            if (_groupDragging ||
                (_tabDragging &&
                    _draggingTabId != null &&
                    _isSourceView &&
                    !(_overlayOpen && !_overlayHiddenForDrag) &&
                    !_hasVisibleUngrouped))
              _buildDragBottomBar(colors),
          ],
        );

        Widget result = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerMove: (event) {
            final down = _stationaryPointerDown;
            if (down != null &&
                (event.position - down).distance >
                    _GroupDragParams.stationaryMenuSlop) {
              _stationaryMenuTimer?.cancel();
              _stationaryMenuTimer = null;
            }
          },
          child: overviewContent,
        );

        if (widget.allowCrossPaneDrag) {
          result = DragTarget<TabDragPayload>(
            onWillAcceptWithDetails: (details) {
              // A nested entry target already rejected this landing
              // (cross-source): the whole-pane fallback must not
              // accept it as a plain cross-pane move.
              if (_dragRejectedHover) return false;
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
                // Temp-ungrouped never follows across panes; groupId
                // (custom) is retained, auto membership re-derives.
                // A nested entry/flat target may already have moved
                // the tab; moveTabTo then no-ops.
                final originHadTemp = _tempIdsFor(
                  payload.sourceController,
                ).contains(payload.tab.id);
                if (originHadTemp) {
                  _updateTempIdsFor(
                    payload.sourceController,
                    (ids) => {...ids}..remove(payload.tab.id),
                  );
                }
                payload.sourceController.moveTabTo(
                  widget.controller,
                  payload.tab,
                );
                if (originHadTemp && mounted) {
                  _showOverviewNotice(
                    context,
                    'Temporary ungrouping does not follow across panels'.tl,
                  );
                }
              }
            },
            builder: (context, candidateData, rejectedData) {
              final isHovered = candidateData.isNotEmpty;
              return Container(
                decoration: isHovered
                    ? BoxDecoration(
                        border: Border.all(color: colors.primary, width: 3.0),
                      )
                    : null,
                child: Stack(
                  children: [
                    overviewContent,
                    if (isHovered)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            color: colors.primary.withValues(alpha: 0.12),
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.primaryContainer,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.2,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.move_to_inbox,
                                      color: colors.onPrimaryContainer,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Move to this panel'.tl,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: colors.onPrimaryContainer,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        }

        return ClipRect(child: result);
      },
    );
  }

  Widget _buildTabCard({
    required BuildContext context,
    required TabItem tab,
    required int actualIndex,
    required bool isActive,
    required bool isReorderTarget,
    required double defaultPaneAspectRatio,
    required double cardWidth,
  }) {
    final colors = Theme.of(context).colorScheme;
    final reorderMode = appdata.settings['tabReorderMode'] ?? 'insertion';

    // Slot-level DragTarget to support intra-panel reordering (insertion or swapping)
    Widget cardSlot = DragTarget<TabDragPayload>(
      onWillAcceptWithDetails: (details) {
        final payloadDesktopId =
            details.data.desktopId ?? details.data.sourceController.desktopId;
        if (payloadDesktopId != widget.controller.desktopId) {
          return false;
        }
        // Attribution drags (tab currently in a custom/pinned group)
        // must not reorder controller.tabs; the flat-area target
        // handles them as drag-out-to-ungrouped instead.
        final dragged = details.data.tab;
        final draggedGrouped =
            _persistentGroups.any(
              (g) =>
                  g.originType == TabGroupOriginType.custom &&
                  g.groupId == dragged.groupId,
            ) ||
            (_pinnedSourceKeys.contains(tabStableSourceKey(dragged)) &&
                !_tempIdsFor(widget.controller).contains(dragged.id));
        final accept =
            details.data.sourceController == widget.controller &&
            details.data.tab != tab &&
            !draggedGrouped;
        if (accept) {
          if (reorderMode == 'insertion') {
            final fromIdx = widget.controller.tabs.indexOf(details.data.tab);
            final toIdx = widget.controller.tabs.indexOf(tab);
            if (fromIdx >= 0 && toIdx >= 0 && fromIdx != toIdx) {
              widget.controller.reorderTab(fromIdx, toIdx);
            }
          } else {
            if (_hoverReorderTargetIndex != actualIndex) {
              setState(() => _hoverReorderTargetIndex = actualIndex);
            }
          }
        }
        return accept;
      },
      onLeave: (_) {
        if (_hoverReorderTargetIndex == actualIndex) {
          setState(() => _hoverReorderTargetIndex = null);
        }
      },
      onAcceptWithDetails: (details) {
        setState(() => _hoverReorderTargetIndex = null);
        if (reorderMode == 'swapping') {
          final fromIndex = widget.controller.tabs.indexOf(details.data.tab);
          final toIndex = widget.controller.tabs.indexOf(tab);
          if (fromIndex >= 0 && toIndex >= 0 && fromIndex != toIndex) {
            widget.controller.swapTab(fromIndex, toIndex);
          }
        }
      },
      builder: (context, candidateData, rejectedData) {
        final cardBody = _buildCardBody(
          context: context,
          tab: tab,
          actualIndex: actualIndex,
          isActive: isActive,
          isReorderTarget: isReorderTarget || candidateData.isNotEmpty,
          defaultPaneAspectRatio: defaultPaneAspectRatio,
          cardWidth: cardWidth,
        );

        return _stationaryMenuWrap(
          LongPressDraggable<TabDragPayload>(
            data: TabDragPayload(
              sourceController: widget.controller,
              tab: tab,
              desktopId: widget.controller.desktopId,
            ),
            delay: const Duration(milliseconds: 200),
            hapticFeedbackOnStart: true,
            feedback: _dragFeedback(tab, colors),
            onDragStarted: () {
              _clearHoverReopenGuards();
              if (mounted) {
                setState(() {
                  _tabDragging = true;
                  _draggingTabId = tab.id;
                  _dragStartedInOverlay = false;
                  _dragOriginGroupId = null;
                });
              }
            },
            onDragUpdate: _onDragUpdateForMenu,
            onDragEnd: _onTabDragEnd,
            childWhenDragging: Opacity(opacity: 0.25, child: cardBody),
            child: cardBody,
          ),
          (global) => _showTabMenu(tab, global),
        );
      },
    );

    // Left-swipe to delete (right swipe does NOT trigger deletion)
    final swipeDismissEnabled =
        appdata.settings['tabSwipeDismissEnabled'] ?? true;
    if (!swipeDismissEnabled) {
      return cardSlot;
    }

    return Dismissible(
      key: ValueKey('dismiss_${tab.id}'),
      direction: DismissDirection.endToStart, // Only fast left swipe
      dismissThresholds: const {DismissDirection.endToStart: 0.35},
      onDismissed: (_) {
        _closeTabById(tab.id);
      },
      background: Container(),
      secondaryBackground: Container(
        decoration: BoxDecoration(
          color: colors.errorContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(
          Icons.delete_outline,
          color: colors.onErrorContainer,
          size: 28,
        ),
      ),
      child: cardSlot,
    );
  }

  /// Phase 1C-2G.2: source-group overview (2x2 preview cards) and its
  /// in-place detail view. Derived view only: no mount probe, no
  /// drag-reorder, no Navigator/tab creation, order/groupId untouched.

  /// Phase 1C-2G.4 normal-view pinned area: one independent container
  /// per A sourceKey (empty/unavailable retained, search filters tabs
  /// inside only), unpin + reorder controls rewrite A metadata only.
  String _entryName(OrganizedTabGroup entry) =>
      entry.kind == OrganizedGroupKind.other ? 'Other'.tl : entry.displayName;

  bool _isAutoEntry(OrganizedTabGroup entry) =>
      entry.kind == OrganizedGroupKind.pinnedAuto ||
      entry.kind == OrganizedGroupKind.nonpinnedAuto;

  Widget _buildPinToggle(OrganizedTabGroup entry, {required bool groupStyle}) {
    final pinned = entry.isPinned;
    return IconButton(
      key: ValueKey(
        groupStyle
            ? 'overview_pin_toggle_group_${entry.key}'
            : 'overview_pin_toggle_${entry.key}',
      ),
      tooltip: pinned ? 'Unpin source'.tl : 'Pin source'.tl,
      icon: Icon(
        pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        size: groupStyle ? 15 : 16,
      ),
      visualDensity: VisualDensity.compact,
      padding: groupStyle ? EdgeInsets.zero : null,
      constraints: groupStyle
          ? const BoxConstraints(minWidth: 28, minHeight: 28)
          : null,
      onPressed: () => _togglePinSource(
        entry.key,
        presentation: groupStyle
            ? TabGroupPresentationType.cardGroup
            : TabGroupPresentationType.section,
      ),
    );
  }

  /// Section title-entry into the group overlay (cardGroup form
  /// opens by tapping the card itself).
  Widget _buildOverlayOpenButton(OrganizedTabGroup entry, {bool idle = false}) {
    return IconButton(
      key: ValueKey('overview_group_overlay_open_${entry.key}'),
      tooltip: 'Open group'.tl,
      icon: const Icon(Icons.open_in_full_rounded, size: 15),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      onPressed: () =>
          idle ? _openIdleGroupOverlay(entry) : _openGroupOverlay(entry),
    );
  }

  /// Normal view persistent area: locked-form containers in sortOrder
  /// above the flat grid. Section form = full-width container with
  /// member cards; cardGroup form = preview cards in a Wrap run.
  /// Empty persistent groups (custom incl. dual-pane, pinned) are
  /// retained as empty containers.
  Widget _buildPersistentArea({
    required BuildContext context,
    required ColorScheme colors,
    required List<_OrgDisplay> displays,
    required int activeIndex,
    required double horizontalPadding,
    required double spacing,
    required double cardWidth,
    required double defaultPaneAspectRatio,
    bool idle = false,
    TabIdlePolicyContext? idleCtx,
    int idleNowMs = 0,
  }) {
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          displays.any((d) => d.entry.isCustom)
              ? 'Tab groups'.tl
              : 'Pinned sources'.tl,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    ];
    var cardRun = <_OrgDisplay>[];
    void flushCardRun() {
      if (cardRun.isEmpty) return;
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final d in cardRun)
                SizedBox(
                  key: ValueKey('org_display_${groupDragIdOf(d.entry)}'),
                  width: cardWidth,
                  child: idle
                      ? _buildGroupCard(
                          context: context,
                          colors: colors,
                          display: d,
                          cardWidth: cardWidth,
                          ordered: [for (final x in displays) x.entry],
                          idle: true,
                        )
                      : _TabCardMountProbe(
                          key: ValueKey(
                            'persistent_group_probe_${groupDragIdOf(d.entry)}',
                          ),
                          tabId: groupDragIdOf(d.entry),
                          onMount: (entry) =>
                              _registerIn(_persistentMountedGroups, entry),
                          onUnmount: (entry) =>
                              _unregisterIn(_persistentMountedGroups, entry),
                          child: _buildGroupCard(
                            context: context,
                            colors: colors,
                            display: d,
                            cardWidth: cardWidth,
                            ordered: [for (final x in displays) x.entry],
                          ),
                        ),
                ),
            ],
          ),
        ),
      );
      cardRun = [];
    }

    for (final display in displays) {
      final entry = display.entry;
      if (entry.form == OrganizedGroupForm.cardGroup) {
        cardRun.add(display);
        continue;
      }
      flushCardRun();
      children.add(
        KeyedSubtree(
          key: ValueKey('org_display_${groupDragIdOf(entry)}'),
          child: _groupDropTarget(
            entry: entry,
            vertical: true,
            enabled: !idle,
            child: _dropTarget(
              target: entry,
              enabled: !idle,
              child: Stack(
                children: [
                  Container(
                    key: ValueKey(
                      entry.isPinned
                          ? 'overview_pinned_container_${entry.key}'
                          : 'overview_group_container_${entry.key}',
                    ),
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _groupDraggable(
                          entry,
                          Row(
                            children: [
                              Icon(
                                entry.isCustom
                                    ? Icons.folder_rounded
                                    : Icons.push_pin_rounded,
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _entryName(entry),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (entry.pinnedState ==
                                  PinnedSourceState.unavailable)
                                Text(
                                  'Source unavailable'.tl,
                                  key: ValueKey(
                                    'overview_pinned_unavailable_${entry.key}',
                                  ),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: colors.error,
                                  ),
                                ),
                              Text(
                                ' ${display.tabs.length}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              _buildOverlayOpenButton(entry, idle: idle),
                              if (!idle)
                                IconButton(
                                  key: ValueKey(
                                    entry.isPinned
                                        ? 'overview_pinned_move_left_${entry.key}'
                                        : 'overview_group_move_left_${entry.key}',
                                  ),
                                  icon: const Icon(
                                    Icons.arrow_back_rounded,
                                    size: 15,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _movePersistentGroup(
                                    entry.group!.groupId,
                                    -1,
                                  ),
                                ),
                              if (!idle)
                                IconButton(
                                  key: ValueKey(
                                    entry.isPinned
                                        ? 'overview_pinned_move_right_${entry.key}'
                                        : 'overview_group_move_right_${entry.key}',
                                  ),
                                  icon: const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 15,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _movePersistentGroup(
                                    entry.group!.groupId,
                                    1,
                                  ),
                                ),
                              if (_isAutoEntry(entry) && !idle)
                                _buildPinToggle(entry, groupStyle: false),
                              _buildGroupMenu(entry, idle: idle),
                            ],
                          ),
                          ordered: [for (final x in displays) x.entry],
                          enabled: !idle,
                        ),
                        if (display.tabs.isEmpty)
                          Text(
                            entry.pinnedState == PinnedSourceState.unavailable
                                ? 'Source unavailable'.tl
                                : 'No tabs'.tl,
                            key: ValueKey(
                              entry.isPinned
                                  ? 'overview_pinned_empty_${entry.key}'
                                  : 'overview_group_empty_${entry.key}',
                            ),
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          )
                        else
                          Wrap(
                            spacing: spacing,
                            runSpacing: spacing,
                            children: [
                              for (final tab in display.tabs)
                                SizedBox(
                                  width: cardWidth,
                                  height: _tabCardMetrics(
                                    cardWidth,
                                  ).totalHeight,
                                  child: _TabCardMountProbe(
                                    key: ValueKey('persistent_probe_${tab.id}'),
                                    tabId: tab.id,
                                    onMount: (entry) {
                                      if (!idle) {
                                        _registerIn(
                                          _persistentMountedTabs,
                                          entry,
                                        );
                                      }
                                    },
                                    onUnmount: (entry) {
                                      if (!idle) {
                                        _unregisterIn(
                                          _persistentMountedTabs,
                                          entry,
                                        );
                                      }
                                    },
                                    child: _draggableTab(
                                      tab,
                                      enabled: !idle,
                                      child: _buildCardBody(
                                        context: context,
                                        tab: tab,
                                        actualIndex: widget.controller.tabs
                                            .indexWhere((t) => t.id == tab.id),
                                        isActive:
                                            widget.controller.tabs.indexWhere(
                                              (t) => t.id == tab.id,
                                            ) ==
                                            activeIndex,
                                        isReorderTarget: false,
                                        defaultPaneAspectRatio:
                                            defaultPaneAspectRatio,
                                        cardWidth: cardWidth,
                                        idleAgeDays: idle && idleCtx != null
                                            ? idleAgeDaysOf(
                                                tab,
                                                ctx: idleCtx,
                                                nowMs: idleNowMs,
                                              )
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  if (!idle && _isGroupDragSource(entry))
                    _groupPlaceholderOverlay(entry),
                ],
              ),
            ),
          ),
        ),
      );
    }
    flushCardRun();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 300),
      child: NotificationListener<ScrollNotification>(
        onNotification: idle ? (_) => false : _onPersistentScrollNotification,
        child: Listener(
          onPointerSignal: (event) {
            if (!idle && event is PointerScrollEvent) {
              _cancelPersistentLocateForUserScroll();
            }
          },
          child: SingleChildScrollView(
            key: ValueKey(
              idle ? 'overview_idle_pinned_scroll' : 'overview_pinned_scroll',
            ),
            controller: idle
                ? _idlePersistentScrollController
                : _persistentAreaScrollController,
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              8,
              horizontalPadding,
              4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );
  }

  /// One section-form container as a sliver (shared by sourceSections
  /// and by locked section groups inside sourceGroups). Collapse,
  /// blank-area tap-to-collapse and tempExpanded semantics are the
  /// 2G.1 ones; cards activate/close by tab.id, no drag-reorder.
  Widget _buildSectionSliver({
    required BuildContext context,
    required ColorScheme colors,
    required _OrgDisplay display,
    required int activeIndex,
    required double horizontalPadding,
    required double topGap,
    required double spacing,
    required int crossAxisCount,
    required double sectionCardWidth,
    required double defaultPaneAspectRatio,
    List<OrganizedTabGroup> ordered = const [],
    bool idle = false,
    TabIdlePolicyContext? idleCtx,
    int idleNowMs = 0,
  }) {
    final entry = display.entry;
    void toggleCollapse() {
      if (idle) {
        setState(() {
          if (!_idleCollapsedGroupKeys.remove(entry.key)) {
            _idleCollapsedGroupKeys.add(entry.key);
          }
        });
      } else {
        _toggleCollapseScoped(entry.key);
      }
    }

    const double innerH = 10.0;
    final double sectionCardHeight = _tabCardMetrics(
      sectionCardWidth,
    ).totalHeight;
    return SliverPadding(
      key: ValueKey('org_display_${groupDragIdOf(entry)}'),
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topGap,
        horizontalPadding,
        0,
      ),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: display.tempExpanded
              ? colors.primaryContainer.withValues(alpha: 0.45)
              : display.expanded
              ? colors.surfaceContainer.withValues(alpha: 0.55)
              : colors.surfaceContainerLow.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        sliver: SliverStack(
          children: [
            if (display.expanded)
              SliverPositioned.fill(
                child: GestureDetector(
                  key: ValueKey('overview_source_section_blank_${entry.key}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: display.tempExpanded ? null : toggleCollapse,
                  child: const SizedBox.expand(),
                ),
              ),
            SliverMainAxisGroup(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    innerH,
                    8,
                    innerH,
                    display.expanded ? 4 : 8,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _groupDraggable(
                      entry,
                      Material(
                        color: display.tempExpanded
                            ? colors.primaryContainer
                            : display.expanded
                            ? colors.surfaceContainerHighest.withValues(
                                alpha: 0.6,
                              )
                            : colors.surfaceContainer.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: ValueKey('overview_source_section_${entry.key}'),
                          onTap: display.tempExpanded ? null : toggleCollapse,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _entryName(entry),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: display.tempExpanded
                                          ? colors.onPrimaryContainer
                                          : display.expanded
                                          ? colors.onSurface
                                          : colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (entry.pinnedState ==
                                    PinnedSourceState.unavailable)
                                  Text(
                                    'Source unavailable'.tl,
                                    key: ValueKey(
                                      'overview_pinned_unavailable_${entry.key}',
                                    ),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.error,
                                    ),
                                  ),
                                _buildOverlayOpenButton(entry, idle: idle),
                                if (_isAutoEntry(entry) && !idle)
                                  _buildPinToggle(entry, groupStyle: false),
                                if (entry.isPersistent ||
                                    (idle &&
                                        entry.kind != OrganizedGroupKind.other))
                                  _buildGroupMenu(entry, idle: idle),
                                const SizedBox(width: 6),
                                Text(
                                  '${display.tabs.length}',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: display.tempExpanded
                                        ? colors.onPrimaryContainer
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                                if (display.tempExpanded) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.push_pin_rounded,
                                    key: ValueKey(
                                      'overview_source_section_temp_${entry.key}',
                                    ),
                                    size: 14,
                                    color: colors.onPrimaryContainer,
                                  ),
                                ],
                                const SizedBox(width: 2),
                                Icon(
                                  display.expanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  key: ValueKey(
                                    'overview_source_section_arrow_${entry.key}',
                                  ),
                                  size: 18,
                                  color: display.tempExpanded
                                      ? colors.onPrimaryContainer
                                      : colors.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      ordered: ordered.isEmpty ? [entry] : ordered,
                      enabled: !idle,
                    ),
                  ),
                ),
                if (display.expanded && display.tabs.isEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        entry.pinnedState == PinnedSourceState.unavailable
                            ? 'Source unavailable'.tl
                            : 'No tabs'.tl,
                        key: ValueKey(
                          'overview_source_section_empty_${entry.key}',
                        ),
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                if (display.expanded && display.tabs.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(innerH, 4, innerH, 10),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: spacing,
                        crossAxisSpacing: spacing,
                        mainAxisExtent: sectionCardHeight,
                      ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final tab = display.tabs[index];
                        final actualIndex = widget.controller.tabs.indexWhere(
                          (t) => t.id == tab.id,
                        );
                        return _TabCardMountProbe(
                          key: ValueKey('org_probe_${tab.id}'),
                          tabId: tab.id,
                          onMount: (entry) {
                            if (!idle) _registerIn(_orgMountedTabs, entry);
                          },
                          onUnmount: (entry) {
                            if (!idle) _unregisterIn(_orgMountedTabs, entry);
                          },
                          child: _draggableTab(
                            tab,
                            enabled: !idle,
                            child: _buildCardBody(
                              context: context,
                              tab: tab,
                              actualIndex: actualIndex,
                              isActive: actualIndex == activeIndex,
                              isReorderTarget: false,
                              defaultPaneAspectRatio: defaultPaneAspectRatio,
                              cardWidth: sectionCardWidth,
                              idleAgeDays: idle && idleCtx != null
                                  ? idleAgeDaysOf(
                                      tab,
                                      ctx: idleCtx,
                                      nowMs: idleNowMs,
                                    )
                                  : null,
                            ),
                          ),
                        );
                      }, childCount: display.tabs.length),
                    ),
                  ),
              ],
            ),
            // Drop target covering the whole section, topmost in the
            // stack (translucent + IgnorePointer highlight, so card
            // taps/drag-starts and blank-collapse taps below still
            // receive hits after it registers in the hit path).
            SliverPositioned.fill(
              child: _dropTarget(
                target: entry,
                enabled: !idle,
                child: const SizedBox.expand(),
              ),
            ),
            SliverPositioned.fill(
              child: _groupDropTarget(
                entry: entry,
                vertical: true,
                enabled: !idle,
                child: const SizedBox.expand(),
              ),
            ),
            if (!idle && _isGroupDragSource(entry))
              SliverPositioned.fill(
                child: Stack(children: [_groupPlaceholderOverlay(entry)]),
              ),
          ],
        ),
      ),
    );
  }

  /// One cardGroup-form preview card (2x2, +N) with title row.
  /// Tapping opens the existing secondary detail view.
  Widget _buildGroupCard({
    required BuildContext context,
    required ColorScheme colors,
    required _OrgDisplay display,
    required double cardWidth,
    List<OrganizedTabGroup> ordered = const [],
    bool idle = false,
  }) {
    final entry = display.entry;
    final tabs = display.tabs;
    final metrics = _tabCardMetrics(cardWidth);
    final cellCount = tabs.length > 4 ? 4 : tabs.length;
    // Whole card long-press drags the group; inner preview thumbs
    // never start a tab drag, a plain tap opens the overlay.
    return _groupDropTarget(
      entry: entry,
      enabled: !idle,
      child: _dropTarget(
        target: entry,
        enabled: !idle,
        child: _groupDraggable(
          entry,
          Stack(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: colors.surfaceContainer,
                    elevation: 1,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey('overview_source_group_${entry.key}'),
                      onTap: () => idle
                          ? _openIdleGroupOverlay(entry)
                          : _openGroupOverlay(entry),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: metrics.minPreviewHeight,
                          maxHeight: 520,
                        ),
                        child: AspectRatio(
                          aspectRatio: 0.75,
                          child: Stack(
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: GridView.builder(
                                  physics: const NeverScrollableScrollPhysics(),
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisSpacing: 6,
                                        crossAxisSpacing: 6,
                                        childAspectRatio: 0.75,
                                      ),
                                  itemCount: cellCount,
                                  itemBuilder: (context, cell) {
                                    if (tabs.length > 4 && cell == 3) {
                                      return Container(
                                        key: ValueKey(
                                          'overview_source_group_more_${entry.key}',
                                        ),
                                        decoration: BoxDecoration(
                                          color: colors.surfaceContainerHighest,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          '+${tabs.length - 3}',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      );
                                    }
                                    return ClipRRect(
                                      key: ValueKey(
                                        'overview_source_group_preview_${entry.key}_$cell',
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                      child: _buildGroupPreviewCell(
                                        colors,
                                        tabs[cell],
                                      ),
                                    );
                                  },
                                ),
                              ),
                              if (tabs.isEmpty)
                                Center(
                                  child: Text(
                                    entry.pinnedState ==
                                            PinnedSourceState.unavailable
                                        ? 'Source unavailable'.tl
                                        : 'No tabs'.tl,
                                    key: ValueKey(
                                      entry.pinnedState ==
                                              PinnedSourceState.unavailable
                                          ? 'overview_pinned_unavailable_${entry.key}'
                                          : 'overview_source_group_empty_${entry.key}',
                                    ),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color:
                                          entry.pinnedState ==
                                              PinnedSourceState.unavailable
                                          ? colors.error
                                          : colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: metrics.gap),
                  SizedBox(
                    height: metrics.titleHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _entryName(entry),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: metrics.isCompact ? 12 : 12.5,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                        if (_isAutoEntry(entry) && !idle)
                          _buildPinToggle(entry, groupStyle: true),
                        if (entry.isPersistent ||
                            (idle && entry.kind != OrganizedGroupKind.other))
                          _buildGroupMenu(entry, idle: idle),
                        const SizedBox(width: 6),
                        Text(
                          '${tabs.length}',
                          key: ValueKey(
                            'overview_source_group_count_${entry.key}',
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (!idle && _isGroupDragSource(entry))
                _groupPlaceholderOverlay(entry),
            ],
          ),
          ordered: ordered.isEmpty ? [entry] : ordered,
          enabled: !idle,
        ),
      ),
    );
  }

  Widget _scrollWrap({
    required BuildContext context,
    required double effectiveGridWidth,
    required Key scrollbarKey,
    required ScrollController controller,
    required Widget child,
  }) {
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: effectiveGridWidth,
        child: Scrollbar(
          key: scrollbarKey,
          controller: controller,
          thumbVisibility: true,
          interactive: true,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: child,
          ),
        ),
      ),
    );
  }

  /// sourceSections: section-form entries stacked; locked cardGroup
  /// entries keep card form inline. Dedicated _sourceScrollController.
  Widget _buildOrganizedSectionsView({
    required BuildContext context,
    required ColorScheme colors,
    required List<_OrgDisplay> displays,
    required int activeIndex,
    required double effectiveGridWidth,
    required double horizontalPadding,
    required double verticalPadding,
    required double spacing,
    required int crossAxisCount,
    required double cardWidth,
    required double defaultPaneAspectRatio,
    bool idle = false,
    TabIdlePolicyContext? idleCtx,
    int idleNowMs = 0,
  }) {
    const double innerH = 10.0;
    final double sectionCardWidth = math.max(
      1.0,
      (effectiveGridWidth -
              horizontalPadding * 2 -
              innerH * 2 -
              (crossAxisCount - 1) * spacing) /
          crossAxisCount,
    );
    return _scrollWrap(
      context: context,
      effectiveGridWidth: effectiveGridWidth,
      scrollbarKey: ValueKey(
        idle ? 'overview_idle_source_scrollbar' : 'overview_source_scrollbar',
      ),
      controller: idle ? _idleScrollController : _sourceScrollController,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => idle
            ? false
            : _onOrgScrollNotification(_SourceViewMode.sourceSections, n),
        child: Listener(
          onPointerSignal: (event) {
            if (!idle && event is PointerScrollEvent) {
              _cancelOrgLocateForUserScroll(_SourceViewMode.sourceSections);
            }
          },
          child: CustomScrollView(
            key: ValueKey(
              idle ? 'overview_idle_source_scroll' : 'overview_source_scroll',
            ),
            controller: idle ? _idleScrollController : _sourceScrollController,
            primary: false,
            slivers: [
              SliverPadding(padding: EdgeInsets.only(top: verticalPadding)),
              for (final (index, display) in displays.indexed)
                if (display.entry.form == OrganizedGroupForm.cardGroup)
                  SliverPadding(
                    key: ValueKey(
                      'org_display_${groupDragIdOf(display.entry)}',
                    ),
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      index == 0 ? 0 : 8,
                      horizontalPadding,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: cardWidth,
                          child: _TabCardMountProbe(
                            key: ValueKey(
                              'org_group_probe_${groupDragIdOf(display.entry)}',
                            ),
                            tabId: groupDragIdOf(display.entry),
                            onMount: (entry) {
                              if (!idle) {
                                _registerIn(_orgMountedGroups, entry);
                              }
                            },
                            onUnmount: (entry) {
                              if (!idle) {
                                _unregisterIn(_orgMountedGroups, entry);
                              }
                            },
                            child: _buildGroupCard(
                              context: context,
                              colors: colors,
                              display: display,
                              cardWidth: cardWidth,
                              ordered: [for (final x in displays) x.entry],
                              idle: idle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  _buildSectionSliver(
                    context: context,
                    colors: colors,
                    display: display,
                    activeIndex: activeIndex,
                    horizontalPadding: horizontalPadding,
                    topGap: index == 0 ? 0 : 8,
                    spacing: spacing,
                    crossAxisCount: crossAxisCount,
                    sectionCardWidth: sectionCardWidth,
                    defaultPaneAspectRatio: defaultPaneAspectRatio,
                    ordered: [for (final x in displays) x.entry],
                    idle: idle,
                    idleCtx: idleCtx,
                    idleNowMs: idleNowMs,
                  ),
              SliverPadding(padding: EdgeInsets.only(bottom: verticalPadding)),
            ],
          ),
        ),
      ),
    );
  }

  /// Phase 1C-2H.3 group overlay: large floating window (most of
  /// the pane, Chrome-style) over the dimmed main overview. Outside
  /// tap (scrim) or the close button closes keeping memory; the back
  /// button clears it. Inner search is independent of the overview
  /// search. Tabs activate/close by tab.id; no Navigator or real Tab
  /// is created. Closing the last tab keeps the empty overlay.
  Widget _buildGroupOverlay({
    required BuildContext context,
    required ColorScheme colors,
    required OrganizedTabGroup entry,
    required int activeIndex,
    bool idle = false,
    TabIdlePolicyContext? idleCtx,
    int idleNowMs = 0,
  }) {
    // Stage I-3b: idle reuse is persistMemory:false — this path
    // never reads/writes _overlayMemory or tabGroupOverlayPrefs,
    // uses independent scroll/search state and disables drag writes.
    return Stack(
      key: idle ? const ValueKey('overview_idle_overlay') : null,
      children: [
        Positioned.fill(
          // Dragging a tab out of the overlay onto the scrim/main
          // overview = drag out of the group (B rule temp-ungroup).
          child: _dropTarget(
            key: const ValueKey('overview_group_overlay_scrim_drop'),
            target: null,
            isOverlayScrim: true,
            enabled: !idle,
            child: GestureDetector(
              key: ValueKey(
                idle
                    ? 'overview_idle_overlay_scrim'
                    : 'overview_group_overlay_scrim',
              ),
              behavior: HitTestBehavior.opaque,
              onTap: idle
                  ? _closeIdleGroupOverlay
                  : _closeGroupOverlayKeepMemory,
              child: Container(color: colors.scrim.withValues(alpha: 0.45)),
            ),
          ),
        ),
        Center(
          child: FractionallySizedBox(
            widthFactor: 0.92,
            heightFactor: 0.88,
            child: _dropTarget(
              target: entry,
              enabled: !idle,
              child: Material(
                key: _overlayWindowKey,
                child: Material(
                  key: ValueKey('overview_source_group_detail_${entry.key}'),
                  color: colors.surface,
                  elevation: 8,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableWidth = constraints.maxWidth;
                      final availableHeight = constraints.maxHeight;
                      final defaultPaneAspectRatio = availableHeight > 0
                          ? availableWidth / availableHeight
                          : 0.65;
                      final bool isUltraNarrow = availableWidth < 340.0;
                      final bool isNarrow = availableWidth < 500.0;
                      final double horizontalPadding = isUltraNarrow
                          ? 8.0
                          : (isNarrow ? 10.0 : 14.0);
                      final double verticalPadding = isUltraNarrow
                          ? 10.0
                          : (isNarrow ? 12.0 : 14.0);
                      final double spacing = isUltraNarrow
                          ? 6.0
                          : (isNarrow ? 8.0 : 12.0);
                      final config = switch (appdata.settings['tabCardSize'] ??
                          'adaptive') {
                        'compact' => _compactConfig,
                        'large' => _largeConfig,
                        _ => _adaptiveConfig,
                      };
                      final double innerWidth = math.max(
                        0.0,
                        availableWidth - horizontalPadding * 2,
                      );
                      final int desiredColumns = math.max(
                        1,
                        ((innerWidth + spacing) /
                                (config.targetWidth + spacing))
                            .round(),
                      );
                      final int maxColumnsByMinWidth = math.max(
                        1,
                        ((innerWidth + spacing) / (config.minWidth + spacing))
                            .floor(),
                      );
                      final int crossAxisCount = math.max(
                        availableWidth >= 240.0 ? 2 : 1,
                        math.min(
                          config.maxColumns,
                          math.min(desiredColumns, maxColumnsByMinWidth),
                        ),
                      );
                      final double effectiveGridWidth = math.min(
                        availableWidth,
                        crossAxisCount * config.maxWidth +
                            (crossAxisCount - 1) * spacing +
                            horizontalPadding * 2,
                      );
                      final double cardWidth = math.max(
                        1.0,
                        (effectiveGridWidth -
                                horizontalPadding * 2 -
                                (crossAxisCount - 1) * spacing) /
                            crossAxisCount,
                      );
                      final cardHeight = _tabCardMetrics(cardWidth).totalHeight;
                      final detailTabs = entry.tabs.where((t) {
                        final q = (idle ? _idleOverlayQuery : _groupDetailQuery)
                            .trim()
                            .toLowerCase();
                        if (q.isEmpty) return true;
                        return t.title.toLowerCase().contains(q) ||
                            t.subtitle?.toLowerCase().contains(q) == true;
                      }).toList();
                      final currentOverlayGroupId = overlayGroupIdOf(entry);
                      if (!idle) {
                        _lastOverlayLayout = _OverlayLocateLayout(
                          groupId: currentOverlayGroupId,
                          detailTabs: detailTabs,
                          crossAxisCount: crossAxisCount,
                          cardHeight: cardHeight,
                          verticalPadding: verticalPadding,
                          spacing: spacing,
                        );
                      }
                      return Column(
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPadding,
                              8,
                              horizontalPadding,
                              4,
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  key: const ValueKey(
                                    'overview_source_group_back',
                                  ),
                                  icon: const Icon(
                                    Icons.arrow_back_rounded,
                                    size: 20,
                                  ),
                                  tooltip: 'Back'.tl,
                                  onPressed: idle
                                      ? _closeIdleGroupOverlay
                                      : _exitGroupOverlayBack,
                                ),
                                Expanded(
                                  child: Text(
                                    _entryName(entry),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: colors.onSurface,
                                    ),
                                  ),
                                ),
                                if (entry.pinnedState ==
                                    PinnedSourceState.unavailable)
                                  Text(
                                    'Source unavailable'.tl,
                                    key: ValueKey(
                                      'overview_pinned_unavailable_${entry.key}',
                                    ),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: colors.error,
                                    ),
                                  ),
                                if (_isAutoEntry(entry) && !idle)
                                  _buildPinToggle(entry, groupStyle: true),
                                if (entry.isPersistent ||
                                    (idle &&
                                        entry.kind != OrganizedGroupKind.other))
                                  _buildGroupMenu(entry, idle: idle),
                                Text(
                                  '${entry.tabs.length}',
                                  key: const ValueKey(
                                    'overview_source_group_detail_count',
                                  ),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey(
                                    idle
                                        ? 'overview_idle_overlay_close'
                                        : 'overview_group_overlay_close',
                                  ),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 20,
                                  ),
                                  tooltip: 'Close'.tl,
                                  onPressed: idle
                                      ? _closeIdleGroupOverlay
                                      : _closeGroupOverlayKeepMemory,
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: horizontalPadding,
                              vertical: 4,
                            ),
                            child: SizedBox(
                              height: 40,
                              child: TextField(
                                key: ValueKey(
                                  idle
                                      ? 'overview_idle_overlay_search'
                                      : 'overview_source_group_search',
                                ),
                                controller: idle
                                    ? _idleOverlaySearchController
                                    : _groupDetailSearchController,
                                focusNode: idle
                                    ? _idleOverlaySearchFocusNode
                                    : _groupDetailSearchFocusNode,
                                onChanged: (v) {
                                  if (idle) {
                                    setState(() => _idleOverlayQuery = v);
                                  } else {
                                    _cancelOverlayLocateForUserScroll();
                                    setState(() => _groupDetailQuery = v);
                                  }
                                },
                                style: const TextStyle(fontSize: 13),
                                decoration: InputDecoration(
                                  hintText: 'Search tabs...'.tl,
                                  prefixIcon: const Icon(
                                    Icons.search,
                                    size: 18,
                                  ),
                                  suffixIcon:
                                      (idle
                                              ? _idleOverlayQuery
                                              : _groupDetailQuery)
                                          .isNotEmpty
                                      ? IconButton(
                                          key: const ValueKey(
                                            'overview_source_group_search_clear',
                                          ),
                                          icon: const Icon(
                                            Icons.clear,
                                            size: 16,
                                          ),
                                          onPressed: () {
                                            if (idle) {
                                              _idleOverlaySearchController
                                                  .clear();
                                              setState(
                                                () => _idleOverlayQuery = '',
                                              );
                                            } else {
                                              _groupDetailSearchController
                                                  .clear();
                                              setState(
                                                () => _groupDetailQuery = '',
                                              );
                                            }
                                          },
                                        )
                                      : null,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  filled: true,
                                  fillColor: colors.surfaceContainerHighest
                                      .withValues(alpha: 0.6),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(20),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: detailTabs.isEmpty
                                ? Center(
                                    key: const ValueKey(
                                      'overview_source_group_empty',
                                    ),
                                    child: Text(
                                      entry.tabs.isEmpty
                                          ? (entry.pinnedState ==
                                                    PinnedSourceState
                                                        .unavailable
                                                ? 'Source unavailable'.tl
                                                : 'No tabs'.tl)
                                          : 'No matching tabs'.tl,
                                      style: TextStyle(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  )
                                : _scrollWrap(
                                    context: context,
                                    effectiveGridWidth: effectiveGridWidth,
                                    scrollbarKey: ValueKey(
                                      idle
                                          ? 'overview_idle_overlay_scrollbar'
                                          : 'overview_source_group_detail_scrollbar',
                                    ),
                                    controller: idle
                                        ? _idleOverlayScrollController
                                        : _groupDetailScrollController,
                                    child: NotificationListener<ScrollNotification>(
                                      onNotification: idle
                                          ? (_) => false
                                          : _onOverlayScrollNotification,
                                      child: Listener(
                                        onPointerSignal: (event) {
                                          if (!idle &&
                                              event is PointerScrollEvent) {
                                            _cancelOverlayLocateForUserScroll();
                                          }
                                        },
                                        child: GridView.builder(
                                          key: ValueKey(
                                            idle
                                                ? 'overview_idle_overlay_scroll'
                                                : 'overview_source_group_detail_scroll',
                                          ),
                                          controller: idle
                                              ? _idleOverlayScrollController
                                              : _groupDetailScrollController,
                                          primary: false,
                                          padding: EdgeInsets.symmetric(
                                            horizontal: horizontalPadding,
                                            vertical: verticalPadding,
                                          ),
                                          gridDelegate:
                                              SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: crossAxisCount,
                                                mainAxisSpacing: spacing,
                                                crossAxisSpacing: spacing,
                                                mainAxisExtent: cardHeight,
                                              ),
                                          itemCount: detailTabs.length,
                                          itemBuilder: (context, index) {
                                            final tab = detailTabs[index];
                                            final actualIndex = widget
                                                .controller
                                                .tabs
                                                .indexWhere(
                                                  (t) => t.id == tab.id,
                                                );
                                            final body = _TabCardMountProbe(
                                              key: ValueKey(
                                                'overlay_probe_${tab.id}',
                                              ),
                                              tabId: tab.id,
                                              onMount: (entry) {
                                                if (!idle) {
                                                  _registerIn(
                                                    _overlayMountedTabs,
                                                    entry,
                                                  );
                                                }
                                              },
                                              onUnmount: (entry) {
                                                if (!idle) {
                                                  _unregisterIn(
                                                    _overlayMountedTabs,
                                                    entry,
                                                  );
                                                }
                                              },
                                              child: _draggableTab(
                                                tab,
                                                fromOverlay: true,
                                                enabled: !idle,
                                                child: _buildCardBody(
                                                  context: context,
                                                  tab: tab,
                                                  actualIndex: actualIndex,
                                                  isActive:
                                                      actualIndex ==
                                                      activeIndex,
                                                  isReorderTarget: false,
                                                  defaultPaneAspectRatio:
                                                      defaultPaneAspectRatio,
                                                  cardWidth: cardWidth,
                                                  idleAgeDays:
                                                      idle && idleCtx != null
                                                      ? idleAgeDaysOf(
                                                          tab,
                                                          ctx: idleCtx,
                                                          nowMs: idleNowMs,
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            );
                                            final swipeDismissEnabled =
                                                appdata
                                                    .settings['tabSwipeDismissEnabled'] ??
                                                true;
                                            if (idle || !swipeDismissEnabled) {
                                              return body;
                                            }
                                            return Dismissible(
                                              key: ValueKey(
                                                'group_detail_dismiss_${tab.id}',
                                              ),
                                              direction:
                                                  DismissDirection.endToStart,
                                              dismissThresholds: const {
                                                DismissDirection.endToStart:
                                                    0.35,
                                              },
                                              onDismissed: (_) =>
                                                  _closeTabById(tab.id),
                                              background: Container(),
                                              secondaryBackground: Container(
                                                decoration: BoxDecoration(
                                                  color: colors.errorContainer,
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                ),
                                                alignment:
                                                    Alignment.centerRight,
                                                padding: const EdgeInsets.only(
                                                  right: 20,
                                                ),
                                                child: Icon(
                                                  Icons.delete_outline,
                                                  color:
                                                      colors.onErrorContainer,
                                                  size: 28,
                                                ),
                                              ),
                                              child: body,
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// sourceGroups: cardGroup-form entries in grid runs; locked
  /// section entries keep section form. Tapping a card opens the
  /// group overlay above the dimmed main overview.
  Widget _buildSourceGroupsView({
    required BuildContext context,
    required ColorScheme colors,
    required List<_OrgDisplay> groups,
    required int activeIndex,
    required double effectiveGridWidth,
    required double horizontalPadding,
    required double verticalPadding,
    required double spacing,
    required int crossAxisCount,
    required double cardWidth,
    required double defaultPaneAspectRatio,
    bool idle = false,
    TabIdlePolicyContext? idleCtx,
    int idleNowMs = 0,
  }) {
    final cardHeight = _tabCardMetrics(cardWidth).totalHeight;
    const double innerH = 10.0;
    final double sectionCardWidth = math.max(
      1.0,
      (effectiveGridWidth -
              horizontalPadding * 2 -
              innerH * 2 -
              (crossAxisCount - 1) * spacing) /
          crossAxisCount,
    );
    final slivers = <Widget>[
      SliverPadding(padding: EdgeInsets.only(top: verticalPadding)),
    ];
    var run = <_OrgDisplay>[];
    var first = true;
    void flushRun() {
      if (run.isEmpty) return;
      final items = run;
      run = [];
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            first ? 0 : 8,
            horizontalPadding,
            0,
          ),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
              mainAxisExtent: cardHeight,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => KeyedSubtree(
                key: ValueKey(
                  'org_display_${groupDragIdOf(items[index].entry)}',
                ),
                child: _TabCardMountProbe(
                  key: ValueKey(
                    'org_group_probe_${groupDragIdOf(items[index].entry)}',
                  ),
                  tabId: groupDragIdOf(items[index].entry),
                  onMount: (entry) {
                    if (!idle) _registerIn(_orgMountedGroups, entry);
                  },
                  onUnmount: (entry) {
                    if (!idle) _unregisterIn(_orgMountedGroups, entry);
                  },
                  child: _buildGroupCard(
                    context: context,
                    colors: colors,
                    display: items[index],
                    cardWidth: cardWidth,
                    ordered: [for (final x in groups) x.entry],
                    idle: idle,
                  ),
                ),
              ),
              childCount: items.length,
              findChildIndexCallback: (key) {
                final i = items.indexWhere(
                  (d) =>
                      ValueKey('org_display_${groupDragIdOf(d.entry)}') == key,
                );
                return i < 0 ? null : i;
              },
            ),
          ),
        ),
      );
      first = false;
    }

    for (final display in groups) {
      if (display.entry.form == OrganizedGroupForm.cardGroup) {
        run.add(display);
        continue;
      }
      flushRun();
      slivers.add(
        _buildSectionSliver(
          context: context,
          colors: colors,
          display: display,
          activeIndex: activeIndex,
          horizontalPadding: horizontalPadding,
          topGap: first ? 0 : 8,
          spacing: spacing,
          crossAxisCount: crossAxisCount,
          sectionCardWidth: sectionCardWidth,
          defaultPaneAspectRatio: defaultPaneAspectRatio,
          ordered: [for (final x in groups) x.entry],
          idle: idle,
          idleCtx: idleCtx,
          idleNowMs: idleNowMs,
        ),
      );
      first = false;
    }
    flushRun();
    slivers.add(
      SliverPadding(padding: EdgeInsets.only(bottom: verticalPadding)),
    );
    return _scrollWrap(
      context: context,
      effectiveGridWidth: effectiveGridWidth,
      scrollbarKey: ValueKey(
        idle
            ? 'overview_idle_source_groups_scrollbar'
            : 'overview_source_groups_scrollbar',
      ),
      controller: idle ? _idleScrollController : _groupScrollController,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => idle
            ? false
            : _onOrgScrollNotification(_SourceViewMode.sourceGroups, n),
        child: Listener(
          onPointerSignal: (event) {
            if (!idle && event is PointerScrollEvent) {
              _cancelOrgLocateForUserScroll(_SourceViewMode.sourceGroups);
            }
          },
          child: CustomScrollView(
            key: ValueKey(
              idle
                  ? 'overview_idle_source_groups_scroll'
                  : 'overview_source_groups_scroll',
            ),
            controller: idle ? _idleScrollController : _groupScrollController,
            primary: false,
            slivers: slivers,
          ),
        ),
      ),
    );
  }

  Widget _buildGroupPreviewCell(ColorScheme colors, TabItem tab) {
    Widget fallback() => Container(
      color: colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        tab.icon ?? Icons.tab,
        size: 20,
        color: colors.onSurfaceVariant,
      ),
    );
    if (!appdata.settings.tabPreviewEnabled) return fallback();
    final snapshot = TabSnapshotManager.instance.getSnapshot(
      tab.id,
      desktopId: widget.controller.desktopId ?? tab.desktopId,
    );
    if (snapshot != null) {
      return RawImage(
        image: snapshot,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
      );
    }
    if (tab.cover != null && tab.cover!.isNotEmpty) {
      return Image(
        image: CachedImageProvider(tab.cover!),
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        errorBuilder: (_, __, ___) => fallback(),
      );
    }
    return fallback();
  }

  Widget _buildCardBody({
    required BuildContext context,
    required TabItem tab,
    required int actualIndex,
    required bool isActive,
    required bool isReorderTarget,
    required double defaultPaneAspectRatio,
    required double cardWidth,
    int? idleAgeDays,
  }) {
    final colors = Theme.of(context).colorScheme;
    final isBookmarked = TabBookmarkManager.instance.isTabBookmarked(tab);
    final previewEnabled = appdata.settings.tabPreviewEnabled;
    final metrics = _tabCardMetrics(cardWidth);
    final bool isCompactCard = metrics.isCompact;
    final double closeBtnSize = isCompactCard ? 32.0 : 36.0;
    final double closeBtnInset = isCompactCard ? 4.0 : 6.0;
    final double minPreviewHeight = metrics.minPreviewHeight;
    final double bookmarkBtnSize = isCompactCard ? 24.0 : 26.0;

    // Fixed 3:4 card preview ratio: card geometry controls thumbnail box, not snapshot dimensions.
    const double previewAspectRatio = 0.75;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Upper section: Snapshot Card Body
        Material(
          color: colors.surfaceContainer,
          elevation: isActive ? 3 : 1,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              _activateTabById(tab.id);
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: minPreviewHeight,
                maxHeight: 520,
              ),
              child: AspectRatio(
                aspectRatio: previewAspectRatio,
                child: ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 1) Bottom snapshot/fallback preview layer
                      previewEnabled
                          ? _buildCardPreview(
                              colors,
                              tab,
                              isActive,
                              isCompactCard: isCompactCard,
                            )
                          : _buildFallbackPreview(
                              colors,
                              tab,
                              isActive,
                              isCompactCard: isCompactCard,
                            ),

                      // 2) Active / Reorder target outline overlay
                      if (isReorderTarget || isActive)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isReorderTarget
                                      ? colors.tertiary
                                      : colors.primary,
                                  width: isReorderTarget ? 3.0 : 2.0,
                                ),
                              ),
                            ),
                          ),
                        ),

                      // 3) Floating close button (top right)
                      Positioned(
                        top: closeBtnInset,
                        right: closeBtnInset,
                        child: GestureDetector(
                          key: ValueKey('overview_close_${tab.id}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _closeTabById(tab.id),
                          child: Container(
                            width: closeBtnSize,
                            height: closeBtnSize,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close,
                              size: isCompactCard ? 15 : 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      if (idleAgeDays != null) ...[
                        Positioned(
                          top: closeBtnInset,
                          left: closeBtnInset,
                          child: Container(
                            key: ValueKey('overview_idle_age_${tab.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${idleAgeDays}d',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: closeBtnInset,
                          left: closeBtnInset,
                          child: Tooltip(
                            message: 'Exempt this tab from idle'.tl,
                            child: GestureDetector(
                              key: ValueKey('overview_idle_exempt_${tab.id}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _exemptIdleTab(tab),
                              child: Container(
                                width: closeBtnSize,
                                height: closeBtnSize,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.shield_rounded,
                                  size: isCompactCard ? 15 : 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),

        SizedBox(height: metrics.gap),

        // Lower section: Fixed-height Externalized Title Row
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _activateTabById(tab.id);
          },
          child: SizedBox(
            height: metrics.titleHeight,
            child: Row(
              key: ValueKey('overview_card_header_${tab.id}'),
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  tab.icon ?? Icons.tab,
                  size: isCompactCard ? 12 : 14,
                  color: isActive ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tab.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isCompactCard ? 12.0 : 12.5,
                          fontWeight: isActive
                              ? FontWeight.bold
                              : FontWeight.w600,
                          color: isActive
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      if (!isCompactCard &&
                          tab.subtitle != null &&
                          tab.subtitle!.isNotEmpty)
                        Text(
                          tab.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: colors.onSurfaceVariant.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: isBookmarked
                      ? 'Bookmarked'.tl
                      : 'Add to bookmarks'.tl,
                  child: GestureDetector(
                    key: ValueKey('overview_bookmark_${tab.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      TabBookmarkManager.instance.toggleBookmark(tab);
                      setState(() {});
                    },
                    child: Container(
                      width: bookmarkBtnSize,
                      height: bookmarkBtnSize,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isBookmarked
                            ? colors.primaryContainer
                            : colors.surfaceContainerHighest.withValues(
                                alpha: 0.6,
                              ),
                        shape: BoxShape.circle,
                        border: isBookmarked
                            ? Border.all(
                                color: colors.primary.withValues(alpha: 0.6),
                                width: 1.0,
                              )
                            : null,
                      ),
                      child: Icon(
                        isBookmarked
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_outline_rounded,
                        size: isCompactCard ? 13 : 14,
                        color: isBookmarked
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String? _resolveReaderProgressText(TabItem tab) {
    final intent = tab.effectiveIntent;
    int? ep;
    int? page;
    final cid =
        intent.params['cid']?.toString() ?? intent.params['id']?.toString();
    final sourceKey = intent.sourceKey;
    if (cid != null && sourceKey != null) {
      final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
      if (hist != null) {
        ep = hist.ep;
        page = hist.page;
      }
    }
    if (ep == null && intent.params['ep'] != null) {
      ep = intent.params['ep'] as int?;
    }
    if (page == null && intent.params['page'] != null) {
      page = intent.params['page'] as int?;
    }
    return (ep != null && ep > 0)
        ? (page != null && page > 0 ? 'Ch. $ep · P. $page' : 'Ch. $ep')
        : (page != null && page > 0 ? 'P. $page' : null);
  }

  Widget _buildReaderProgressOverlay(Widget child, String? progressText) {
    if (progressText == null) {
      return child;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 6,
          right: 6,
          bottom: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.auto_stories, size: 11, color: Colors.white),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    progressText,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCardPreview(
    ColorScheme colors,
    TabItem tab,
    bool isActive, {
    required bool isCompactCard,
  }) {
    final snapshot = TabSnapshotManager.instance.getSnapshot(
      tab.id,
      desktopId: widget.controller.desktopId ?? tab.desktopId,
    );
    if (snapshot != null) {
      final imageWidget = RawImage(
        image: snapshot,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        width: double.infinity,
        height: double.infinity,
      );
      if (tab.effectiveIntent.type == 'reader' && !isCompactCard) {
        return _buildReaderProgressOverlay(
          imageWidget,
          _resolveReaderProgressText(tab),
        );
      }
      return imageWidget;
    }

    final intent = tab.effectiveIntent;

    switch (intent.type) {
      case 'comic':
        if (tab.cover != null && tab.cover!.isNotEmpty) {
          return Image(
            image: CachedImageProvider(tab.cover!),
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => _buildFallbackPreview(
              colors,
              tab,
              isActive,
              isCompactCard: isCompactCard,
            ),
          );
        }
        return _buildFallbackPreview(
          colors,
          tab,
          isActive,
          isCompactCard: isCompactCard,
        );

      case 'reader':
        final hasCover = tab.cover != null && tab.cover!.isNotEmpty;
        final progressText = isCompactCard
            ? null
            : _resolveReaderProgressText(tab);

        if (hasCover) {
          return _buildReaderProgressOverlay(
            Image(
              image: CachedImageProvider(tab.cover!),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, __, ___) => _buildFallbackPreview(
                colors,
                tab,
                isActive,
                isCompactCard: isCompactCard,
              ),
            ),
            progressText,
          );
        }

        return Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isCompactCard ? 8 : 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: isCompactCard ? 36 : 44,
                  height: isCompactCard ? 36 : 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primaryContainer,
                  ),
                  child: Icon(
                    Icons.auto_stories,
                    size: isCompactCard ? 18 : 22,
                    color: colors.onPrimaryContainer,
                  ),
                ),
                if (progressText != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      progressText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: colors.primary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );

      case 'search':
        final query = intent.params['text']?.toString() ?? tab.title;
        final source = tab.subtitle ?? intent.sourceKey;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            isCompactCard ? 8 : 12,
            isCompactCard ? 28 : 12,
            isCompactCard ? 8 : 12,
            isCompactCard ? 8 : 12,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompactCard ? 6 : 8,
                  vertical: isCompactCard ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colors.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 14, color: colors.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        query,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isCompactCard && source != null && source.isNotEmpty) ...[
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      source,
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onSecondaryContainer,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      case 'agg_search':
        final query = intent.params['keyword']?.toString() ?? tab.title;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            isCompactCard ? 8 : 12,
            isCompactCard ? 28 : 12,
            isCompactCard ? 8 : 12,
            isCompactCard ? 8 : 12,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompactCard ? 6 : 8,
                  vertical: isCompactCard ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.manage_search, size: 16, color: colors.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        query,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isCompactCard) ...[
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.tertiaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Aggregated Search'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: colors.onTertiaryContainer,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      case 'category':
        final category = intent.params['category']?.toString() ?? tab.title;
        final source = tab.subtitle ?? intent.sourceKey;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            isCompactCard ? 8 : 12,
            isCompactCard ? 28 : 12,
            isCompactCard ? 8 : 12,
            isCompactCard ? 8 : 12,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompactCard ? 8 : 10,
                    vertical: isCompactCard ? 4 : 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.category,
                        size: 14,
                        color: colors.onPrimaryContainer,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          category,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.onPrimaryContainer,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!isCompactCard && source != null && source.isNotEmpty) ...[
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest.withValues(
                        alpha: 0.6,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      source,
                      style: TextStyle(
                        fontSize: 10,
                        color: colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

      default:
        if (tab.cover != null && tab.cover!.isNotEmpty) {
          return Image(
            image: CachedImageProvider(tab.cover!),
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => _buildFallbackPreview(
              colors,
              tab,
              isActive,
              isCompactCard: isCompactCard,
            ),
          );
        }
        return _buildFallbackPreview(
          colors,
          tab,
          isActive,
          isCompactCard: isCompactCard,
        );
    }
  }

  Widget _buildFallbackPreview(
    ColorScheme colors,
    TabItem tab,
    bool isActive, {
    required bool isCompactCard,
  }) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: isCompactCard ? 6 : 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: isCompactCard ? 38 : 48,
              height: isCompactCard ? 38 : 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isActive
                    ? colors.primaryContainer
                    : colors.surfaceContainer,
              ),
              child: Icon(
                tab.icon ?? Icons.tab,
                size: isCompactCard ? 20 : 24,
                color: isActive
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
            if (!isCompactCard &&
                tab.subtitle != null &&
                tab.subtitle!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  tab.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showOverviewNotice(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger != null) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSaveWorkspaceBookmarkPressed(BuildContext context) async {
    if (!widget.controller.tabs.any((t) => !t.isHome)) {
      _showOverviewNotice(
        context,
        'No business tabs to bookmark in this pane'.tl,
      );
      return;
    }
    final side = widget.controller.name == WorkspaceBookmark.paneRight
        ? WorkspaceBookmark.paneRight
        : WorkspaceBookmark.paneLeft;
    if (side == WorkspaceBookmark.paneRight &&
        !TabSessionManager.instance.isRightPaneAvailable) {
      _showOverviewNotice(
        context,
        'Switch to dual-pane mode (Both Panes) to bookmark right workspace'.tl,
      );
      return;
    }

    final saveTime = DateTime.now().millisecondsSinceEpoch;
    final defaultName = WorkspaceBookmark.defaultNameFor(
      paneSide: side,
      timestampMs: saveTime,
    );
    final confirmedName = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: const ValueKey('workspace_bookmark_save_dialog'),
        inputKey: const ValueKey('workspace_bookmark_name_input'),
        cancelKey: const ValueKey('workspace_bookmark_save_cancel'),
        confirmKey: const ValueKey('workspace_bookmark_save_confirm'),
        title: 'Bookmark Current Workspace'.tl,
        initialValue: defaultName,
        fallbackOnEmpty: defaultName,
      ),
    );

    if (confirmedName == null) return;
    final saved = TabRouter.saveWorkspaceBookmark(
      widget.controller,
      name: confirmedName,
      savedAt: saveTime,
    );
    if (saved == null && context.mounted) {
      _showOverviewNotice(
        context,
        'No business tabs to bookmark in this pane'.tl,
      );
      return;
    }
    if (mounted) {
      setState(() => _bookmarksSubTab = 1);
    }
  }

  Future<void> _showRenameWorkspaceBookmarkDialog(
    BuildContext context,
    WorkspaceBookmark bookmark,
  ) async {
    final updatedName = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: const ValueKey('workspace_bookmark_rename_dialog'),
        inputKey: const ValueKey('workspace_bookmark_rename_input'),
        cancelKey: const ValueKey('workspace_bookmark_rename_cancel'),
        confirmKey: const ValueKey('workspace_bookmark_rename_confirm'),
        title: 'Rename Workspace'.tl,
        initialValue: bookmark.name,
      ),
    );

    if (updatedName != null && updatedName.trim().isNotEmpty) {
      WorkspaceBookmarkManager.instance.renameBookmark(
        bookmark.id,
        updatedName,
      );
      if (mounted) setState(() {});
    }
  }

  Future<void> _showDeleteWorkspaceBookmarkDialog(
    BuildContext context,
    WorkspaceBookmark bookmark,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('workspace_bookmark_delete_dialog'),
        title: Text('Delete Workspace Bookmark'.tl),
        content: Text(
          'Delete workspace bookmark "@name"?'.tlParams({
            'name': bookmark.name,
          }),
        ),
        actions: [
          TextButton(
            key: const ValueKey('workspace_bookmark_delete_cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            key: const ValueKey('workspace_bookmark_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('Delete'.tl),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      WorkspaceBookmarkManager.instance.removeBookmark(bookmark.id);
      if (mounted) setState(() {});
    }
  }

  Widget _buildPaneModalFrame({
    required BuildContext context,
    required ColorScheme colors,
    required double headerHeight,
    required Key modalKey,
    required Widget child,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 420.0;
        final maxH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 520.0;
        final horizontalMargin = (maxW * 0.05).clamp(8.0, 24.0);
        final verticalMargin = (maxH * 0.08).clamp(8.0, 28.0);
        final availW = (maxW - horizontalMargin * 2).clamp(0.0, maxW);
        final availH = (maxH - verticalMargin * 2).clamp(0.0, maxH);
        final modalWidth = (maxW * 0.90).clamp(0.0, availW);
        final modalHeight = (maxH * 0.80).clamp(0.0, availH);
        final safeTopBarrier = headerHeight.clamp(0.0, maxH);

        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
              ),
            ),
            Positioned(
              top: safeTopBarrier,
              left: 0,
              right: 0,
              bottom: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _activeSheet = _OverviewSheet.none),
                child: const SizedBox.expand(),
              ),
            ),
            Center(
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  key: modalKey,
                  width: modalWidth,
                  height: modalHeight,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.3),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleWorkspaceRestore({
    required BuildContext context,
    WorkspaceHistoryRecord? historyRecord,
    WorkspaceBookmark? bookmark,
    String? targetSide,
  }) async {
    assert(historyRecord != null || bookmark != null);
    final sourceSide = historyRecord?.paneSide ?? bookmark!.paneSide;
    final effectiveSide = WorkspaceHistoryRecord.normalizePaneSide(
      targetSide ?? sourceSide,
    );

    final status = historyRecord != null
        ? await TabRouter.restoreWorkspaceHistory(
            historyRecord,
            targetSide: effectiveSide,
          )
        : await TabRouter.restoreWorkspaceBookmark(
            bookmark!,
            targetSide: effectiveSide,
          );
    if (!mounted || !context.mounted) return;

    if (status == WorkspaceRestoreStatus.restored) {
      setState(() => _activeSheet = _OverviewSheet.none);
      widget.controller.closeOverview();
      return;
    }

    if (status == WorkspaceRestoreStatus.rightPaneUnavailable) {
      final shouldRestoreLeft = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('workspace_restore_right_unavailable_dialog'),
          title: Text('Right Pane Unavailable'.tl),
          content: Text(
            'Right pane is unavailable in current layout mode. You can restore this workspace to the left pane instead.'
                .tl,
          ),
          actions: [
            TextButton(
              key: const ValueKey('workspace_restore_right_unavailable_cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              key: const ValueKey(
                'workspace_restore_right_unavailable_to_left',
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('Restore to Left Pane'.tl),
            ),
          ],
        ),
      );
      if (shouldRestoreLeft == true && mounted && context.mounted) {
        await _handleWorkspaceRestore(
          context: context,
          historyRecord: historyRecord,
          bookmark: bookmark,
          targetSide: WorkspaceHistoryRecord.paneLeft,
        );
      }
      return;
    }

    final failureMessage = switch (status) {
      WorkspaceRestoreStatus.leftPaneUnavailable =>
        'Left pane is currently unavailable for restoration'.tl,
      WorkspaceRestoreStatus.emptySnapshot =>
        'This workspace snapshot has no restorable tabs'.tl,
      WorkspaceRestoreStatus.restoreFailed =>
        'Failed to restore workspace tabs. Your current workspace has not been modified.'
            .tl,
      _ => 'Failed to restore workspace'.tl,
    };

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('workspace_restore_error_dialog'),
        title: Text('Restore Failed'.tl),
        content: Text(failureMessage),
        actions: [
          TextButton(
            key: const ValueKey('workspace_restore_error_ok'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
  }

  Future<void> _convertHistoryToBookmark(
    BuildContext context,
    WorkspaceHistoryRecord record,
  ) async {
    final defaultName = WorkspaceBookmark.defaultNameFor(
      paneSide: record.paneSide,
      timestampMs: record.savedAt,
    );
    final confirmedName = await showDialog<String>(
      context: context,
      builder: (_) => _WorkspaceNameDialog(
        dialogKey: const ValueKey('workspace_history_to_bookmark_dialog'),
        inputKey: const ValueKey('workspace_history_to_bookmark_input'),
        cancelKey: const ValueKey('workspace_history_to_bookmark_cancel'),
        confirmKey: const ValueKey('workspace_history_to_bookmark_confirm'),
        title: 'Bookmark Workspace'.tl,
        initialValue: defaultName,
        fallbackOnEmpty: defaultName,
      ),
    );
    if (confirmedName == null || !mounted || !context.mounted) return;

    final saved = WorkspaceBookmarkManager.instance.savePaneSession(
      paneSide: record.paneSide,
      paneSession: record.paneSession,
      name: confirmedName,
    );
    if (saved != null && context.mounted) {
      _showOverviewNotice(context, 'Workspace bookmarked'.tl);
      setState(() {});
    }
  }

  List<PopupMenuEntry<String>> _buildWorkspaceRestoreMenuItems({
    required ColorScheme colors,
    required String keyPrefix,
    required String itemId,
    required bool isRightPaneAvailable,
  }) {
    final isSingleLayout =
        !isRightPaneAvailable && TabRouter.singlePaneController != null;
    return [
      PopupMenuItem<String>(
        key: ValueKey('${keyPrefix}_restore_left_$itemId'),
        value: 'restore_left',
        child: Row(
          children: [
            const Icon(Icons.view_sidebar_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isSingleLayout
                    ? '${'Restore to Left Pane'.tl} (${'Current main pane'.tl})'
                    : 'Restore to Left Pane'.tl,
              ),
            ),
          ],
        ),
      ),
      PopupMenuItem<String>(
        key: ValueKey('${keyPrefix}_restore_right_$itemId'),
        value: 'restore_right',
        child: Row(
          children: [
            Icon(
              Icons.vertical_split_outlined,
              size: 18,
              color: isRightPaneAvailable ? null : colors.outline,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Restore to Right Pane'.tl,
                    style: isRightPaneAvailable
                        ? null
                        : TextStyle(color: colors.onSurfaceVariant),
                  ),
                  if (!isRightPaneAvailable)
                    Text(
                      '${'Unavailable'.tl} · ${'Switch to dual-pane mode to restore'.tl}',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _showWorkspaceContextMenu({
    required BuildContext context,
    required Offset globalPosition,
    required List<PopupMenuEntry<String>> items,
    required Future<void> Function(String value) onSelected,
  }) async {
    final overlayState = Overlay.maybeOf(context);
    final overlayBox = overlayState?.context.findRenderObject() as RenderBox?;
    final overlaySize = overlayBox?.size ?? const Size(800, 600);
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlaySize,
      ),
      items: items,
    );
    if (selected != null && mounted && context.mounted) {
      await onSelected(selected);
    }
  }

  Widget _buildBookmarksModal(
    BuildContext context,
    ColorScheme colors,
    double headerHeight,
  ) {
    final bookmarks = TabBookmarkManager.instance.bookmarks;
    final workspaceBookmarks = WorkspaceBookmarkManager.instance.bookmarks;
    final isTabBookmarks = _bookmarksSubTab == 0;
    final activeCount = isTabBookmarks
        ? bookmarks.length
        : workspaceBookmarks.length;

    final q = _sheetSearchQuery.toLowerCase();
    final List<dynamic> filtered = isTabBookmarks
        ? (_sheetSearchQuery.trim().isEmpty
              ? bookmarks
              : bookmarks.where((b) {
                  return b.intent.title.toLowerCase().contains(q) ||
                      (b.intent.subtitle?.toLowerCase().contains(q) == true);
                }).toList())
        : (_sheetSearchQuery.trim().isEmpty
              ? workspaceBookmarks
              : workspaceBookmarks.where((b) {
                  if (b.name.toLowerCase().contains(q) ||
                      b.paneSide.toLowerCase().contains(q)) {
                    return true;
                  }
                  return b.paneSession.tabs.any(
                    (t) =>
                        t.intent.title.toLowerCase().contains(q) ||
                        (t.intent.subtitle?.toLowerCase().contains(q) == true),
                  );
                }).toList());

    Widget buildBodyList({required bool shrinkWrap}) {
      if (filtered.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isTabBookmarks
                      ? Icons.bookmark_border_rounded
                      : Icons.workspaces_outlined,
                  size: 48,
                  color: colors.outline,
                ),
                const SizedBox(height: 12),
                Text(
                  (isTabBookmarks
                          ? bookmarks.isEmpty
                          : workspaceBookmarks.isEmpty)
                      ? (isTabBookmarks
                            ? 'No bookmarks saved'.tl
                            : 'No workspace bookmarks saved'.tl)
                      : 'No matching bookmarks'.tl,
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return ListView.separated(
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(8),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, idx) {
          if (!isTabBookmarks) {
            return _buildWorkspaceBookmarkTile(
              context,
              colors,
              filtered[idx] as WorkspaceBookmark,
            );
          }
          final b = filtered[idx] as TabBookmark;
          return ListTile(
            leading: b.intent.cover != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image(
                      image: CachedImageProvider(b.intent.cover!),
                      width: 40,
                      height: 52,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 40,
                        height: 52,
                        color: colors.surfaceContainerLow,
                        child: const Icon(Icons.menu_book),
                      ),
                    ),
                  )
                : Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      b.intent.type == 'search'
                          ? Icons.search
                          : b.intent.type == 'category'
                          ? Icons.category
                          : Icons.tab,
                      color: colors.primary,
                    ),
                  ),
            title: Text(
              b.intent.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              [
                if (b.intent.subtitle != null) b.intent.subtitle!,
                if (b.snapshot?.ep != null)
                  'Chapter @ep'.tlParams({'ep': b.snapshot!.ep!}),
                if (b.snapshot?.page != null)
                  'Page @page'.tlParams({'page': b.snapshot!.page!}),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: 'Delete'.tl,
              onPressed: () {
                TabBookmarkManager.instance.removeBookmark(b.id);
                setState(() {});
              },
            ),
            onTap: () {
              setState(() => _activeSheet = _OverviewSheet.none);
              widget.controller.closeOverview();
              TabRouter.openIntent(
                b.intent,
                snapshot: b.snapshot,
                fallbackContext: context,
                isRestored: true,
                listCacheEntryId: b.listCacheEntryId,
                listQueryIdentity: b.listQueryIdentity,
              );
            },
          );
        },
      );
    }

    final headerWidgets = <Widget>[
      // Header
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
        child: Row(
          children: [
            Icon(Icons.bookmark_rounded, color: colors.primary, size: 20),
            const SizedBox(width: 8),
            Text(
              'Bookmarks'.tl,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$activeCount',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              onPressed: () =>
                  setState(() => _activeSheet = _OverviewSheet.none),
            ),
          ],
        ),
      ),

      // Bookmark current workspace action
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: OutlinedButton.icon(
          key: const ValueKey('overview_bookmarks_save_workspace'),
          icon: const Icon(Icons.bookmark_add_outlined, size: 18),
          label: Text('Bookmark Current Workspace'.tl),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(36),
          ),
          onPressed: () => _handleSaveWorkspaceBookmarkPressed(context),
        ),
      ),

      // Sub-tab switch: Tab Bookmarks vs Workspaces
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: ChoiceChip(
                key: const ValueKey('overview_bookmarks_tab_tabs'),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                label: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${'Tab Bookmarks'.tl} (${bookmarks.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                selected: isTabBookmarks,
                onSelected: (val) {
                  if (val) setState(() => _bookmarksSubTab = 0);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChoiceChip(
                key: const ValueKey('overview_bookmarks_tab_workspaces'),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                label: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${'Workspaces'.tl} (${workspaceBookmarks.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                selected: !isTabBookmarks,
                onSelected: (val) {
                  if (val) setState(() => _bookmarksSubTab = 1);
                },
              ),
            ),
          ],
        ),
      ),

      // Search Bar
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: SizedBox(
          height: 38,
          child: TextField(
            controller: _sheetSearchController,
            onChanged: (val) {
              _cancelAutoLocate();
              setState(() => _sheetSearchQuery = val);
            },
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: isTabBookmarks
                  ? 'Search bookmarks...'.tl
                  : 'Search workspace bookmarks...'.tl,
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _sheetSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        _sheetSearchController.clear();
                        setState(() => _sheetSearchQuery = '');
                      },
                    )
                  : null,
              contentPadding: EdgeInsets.zero,
              filled: true,
              fillColor: colors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),

      const Divider(height: 1),
    ];

    return _buildPaneModalFrame(
      context: context,
      colors: colors,
      headerHeight: headerHeight,
      modalKey: const ValueKey('overview_bookmarks_modal'),
      child: LayoutBuilder(
        builder: (context, modalConstraints) {
          if (modalConstraints.maxHeight < 280) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [...headerWidgets, buildBodyList(shrinkWrap: true)],
              ),
            );
          }
          return Column(
            children: [
              ...headerWidgets,
              Expanded(child: buildBodyList(shrinkWrap: false)),
            ],
          );
        },
      ),
    );
  }

  List<PopupMenuEntry<String>> _buildWorkspaceBookmarkMenuItems(
    ColorScheme colors,
    WorkspaceBookmark bookmark,
    bool isRightPaneAvailable,
  ) {
    return [
      ..._buildWorkspaceRestoreMenuItems(
        colors: colors,
        keyPrefix: 'workspace_bookmark',
        itemId: bookmark.id,
        isRightPaneAvailable: isRightPaneAvailable,
      ),
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        key: ValueKey('workspace_bookmark_rename_${bookmark.id}'),
        value: 'rename',
        child: Row(
          children: [
            const Icon(Icons.edit_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Rename'.tl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      PopupMenuItem<String>(
        key: ValueKey('workspace_bookmark_delete_${bookmark.id}'),
        value: 'delete',
        child: Row(
          children: [
            const Icon(Icons.delete_outline, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delete'.tl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _handleWorkspaceBookmarkMenuAction(
    BuildContext context,
    String value,
    WorkspaceBookmark bookmark,
  ) async {
    if (value == 'restore_left') {
      await _handleWorkspaceRestore(
        context: context,
        bookmark: bookmark,
        targetSide: WorkspaceBookmark.paneLeft,
      );
    } else if (value == 'restore_right') {
      await _handleWorkspaceRestore(
        context: context,
        bookmark: bookmark,
        targetSide: WorkspaceBookmark.paneRight,
      );
    } else if (value == 'rename') {
      await _showRenameWorkspaceBookmarkDialog(context, bookmark);
    } else if (value == 'delete') {
      await _showDeleteWorkspaceBookmarkDialog(context, bookmark);
    }
  }

  Widget _buildWorkspaceBookmarkTile(
    BuildContext context,
    ColorScheme colors,
    WorkspaceBookmark bookmark,
  ) {
    final isRightPaneAvailable =
        TabSessionManager.instance.isRightPaneAvailable;
    final isUnavailable = bookmark.isRight && !isRightPaneAvailable;
    final sideLabel = bookmark.isLeft ? 'Left'.tl : 'Right'.tl;
    final activeTitle = bookmark.activeTabEntry?.intent.title;
    final timeStr = WorkspaceBookmark.formatTimestamp(bookmark.updatedAt);
    final tabCountLabel = '@count tabs'.tlParams({'count': bookmark.tabCount});

    return Builder(
      builder: (tileContext) => GestureDetector(
        onSecondaryTapUp: (details) {
          _showWorkspaceContextMenu(
            context: tileContext,
            globalPosition: details.globalPosition,
            items: _buildWorkspaceBookmarkMenuItems(
              colors,
              bookmark,
              isRightPaneAvailable,
            ),
            onSelected: (value) =>
                _handleWorkspaceBookmarkMenuAction(context, value, bookmark),
          );
        },
        child: ListTile(
          key: ValueKey('workspace_bookmark_item_${bookmark.id}'),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              bookmark.isLeft
                  ? Icons.view_sidebar_outlined
                  : Icons.vertical_split_outlined,
              color: isUnavailable ? colors.outline : colors.primary,
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  bookmark.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isUnavailable
                        ? colors.onSurfaceVariant
                        : colors.onSurface,
                  ),
                ),
              ),
              if (isUnavailable) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Text(
                    'Unavailable'.tl,
                    style: TextStyle(
                      fontSize: 10,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          subtitle: Text(
            [
              sideLabel,
              tabCountLabel,
              if (activeTitle != null && activeTitle.isNotEmpty) activeTitle,
              timeStr,
              if (isUnavailable) 'Switch to dual-pane mode to restore'.tl,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
          ),
          trailing: PopupMenuButton<String>(
            key: ValueKey('workspace_bookmark_menu_${bookmark.id}'),
            icon: const Icon(Icons.more_horiz, size: 18),
            tooltip: 'More'.tl,
            onSelected: (value) =>
                _handleWorkspaceBookmarkMenuAction(context, value, bookmark),
            itemBuilder: (_) => _buildWorkspaceBookmarkMenuItems(
              colors,
              bookmark,
              isRightPaneAvailable,
            ),
          ),
          onTap: () =>
              _handleWorkspaceRestore(context: context, bookmark: bookmark),
          onLongPress: () {
            final box = tileContext.findRenderObject() as RenderBox?;
            final pos = box != null
                ? box.localToGlobal(box.size.center(Offset.zero))
                : Offset.zero;
            _showWorkspaceContextMenu(
              context: tileContext,
              globalPosition: pos,
              items: _buildWorkspaceBookmarkMenuItems(
                colors,
                bookmark,
                isRightPaneAvailable,
              ),
              onSelected: (value) =>
                  _handleWorkspaceBookmarkMenuAction(context, value, bookmark),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHistoryModal(
    BuildContext context,
    ColorScheme colors,
    double headerHeight,
  ) {
    final closedRecords = TabClosedHistoryManager.instance.records;
    final visitedRecords = TabHistoryManager.instance.records;
    final workspaceRecords = WorkspaceHistoryManager.instance.allRecords;
    final isClosedTab = _historySubTab == 0;
    final isVisitedTab = _historySubTab == 1;
    final isWorkspaceTab = _historySubTab == 2;
    final hasSaveableWorkspace = widget.controller.tabs.any((t) => !t.isHome);
    final activeCount = isClosedTab
        ? closedRecords.length
        : isVisitedTab
        ? visitedRecords.length
        : workspaceRecords.length;

    final q = _sheetSearchQuery.toLowerCase();
    final List<dynamic> filtered = isClosedTab
        ? (_sheetSearchQuery.trim().isEmpty
              ? closedRecords
              : closedRecords.where((r) {
                  return r.intent.title.toLowerCase().contains(q) ||
                      (r.intent.subtitle?.toLowerCase().contains(q) == true);
                }).toList())
        : isVisitedTab
        ? (_sheetSearchQuery.trim().isEmpty
              ? visitedRecords
              : visitedRecords.where((r) {
                  return r.intent.title.toLowerCase().contains(q) ||
                      (r.intent.subtitle?.toLowerCase().contains(q) == true);
                }).toList())
        : (_sheetSearchQuery.trim().isEmpty
              ? workspaceRecords
              : workspaceRecords.where((r) {
                  if (r.paneSide.toLowerCase().contains(q)) return true;
                  return r.paneSession.tabs.any(
                    (t) =>
                        t.intent.title.toLowerCase().contains(q) ||
                        (t.intent.subtitle?.toLowerCase().contains(q) == true),
                  );
                }).toList());

    Widget buildBodyList({required bool shrinkWrap}) {
      if (filtered.isEmpty) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isWorkspaceTab
                      ? Icons.workspaces_outlined
                      : isClosedTab
                      ? Icons.tab_unselected_rounded
                      : Icons.history_toggle_off_rounded,
                  size: 48,
                  color: colors.outline,
                ),
                const SizedBox(height: 12),
                Text(
                  (isClosedTab
                          ? closedRecords.isEmpty
                          : isVisitedTab
                          ? visitedRecords.isEmpty
                          : workspaceRecords.isEmpty)
                      ? (isClosedTab
                            ? 'No closed tabs recorded'.tl
                            : isVisitedTab
                            ? 'No history recorded'.tl
                            : 'No workspace history recorded'.tl)
                      : 'No matching history'.tl,
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return ListView.separated(
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.all(8),
        itemCount: filtered.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, idx) {
          final item = filtered[idx];
          if (isWorkspaceTab) {
            return _buildWorkspaceHistoryTile(
              context,
              colors,
              item as WorkspaceHistoryRecord,
            );
          }
          final TabIntent intent = isClosedTab
              ? (item as TabClosedRecord).intent
              : (item as TabHistoryRecord).intent;
          final TabProgressSnapshot? snapshot = isClosedTab
              ? (item as TabClosedRecord).snapshot
              : (item as TabHistoryRecord).snapshot;
          final int timestamp = isClosedTab
              ? (item as TabClosedRecord).closedAt
              : (item as TabHistoryRecord).visitedAt;
          final String id = isClosedTab
              ? (item as TabClosedRecord).id
              : (item as TabHistoryRecord).id;
          final String? targetPane = isClosedTab
              ? (item as TabClosedRecord).targetPane
              : null;

          final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
          final timeStr =
              '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

          return ListTile(
            leading: intent.cover != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image(
                      image: CachedImageProvider(intent.cover!),
                      width: 40,
                      height: 52,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 40,
                        height: 52,
                        color: colors.surfaceContainerLow,
                        child: const Icon(Icons.menu_book),
                      ),
                    ),
                  )
                : Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      intent.type == 'search'
                          ? Icons.search
                          : intent.type == 'category'
                          ? Icons.category
                          : Icons.tab,
                      color: colors.primary,
                    ),
                  ),
            title: Text(
              intent.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              [
                if (targetPane != null) '[$targetPane]',
                if (intent.subtitle != null) intent.subtitle!,
                if (snapshot?.ep != null)
                  'Chapter @ep'.tlParams({'ep': snapshot!.ep!}),
                if (snapshot?.page != null)
                  'Page @page'.tlParams({'page': snapshot!.page!}),
                timeStr,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
            ),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: 'Delete'.tl,
              onPressed: () {
                if (isClosedTab) {
                  TabClosedHistoryManager.instance.removeRecord(id);
                } else {
                  TabHistoryManager.instance.removeRecord(id);
                }
                setState(() {});
              },
            ),
            onTap: () {
              setState(() => _activeSheet = _OverviewSheet.none);
              widget.controller.closeOverview();
              if (isClosedTab) {
                TabRouter.restoreClosedRecord(
                  item as TabClosedRecord,
                  fallbackContext: context,
                );
              } else {
                TabRouter.openIntent(
                  intent,
                  snapshot: snapshot,
                  fallbackContext: context,
                  isRestored: true,
                );
              }
            },
          );
        },
      );
    }

    final headerWidgets = <Widget>[
      // Header
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
        child: Row(
          children: [
            Icon(Icons.history_rounded, color: colors.primary, size: 20),
            const SizedBox(width: 8),
            Text(
              'History'.tl,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$activeCount',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
            const Spacer(),
            if (activeCount > 0)
              TextButton(
                onPressed: () {
                  if (isClosedTab) {
                    TabClosedHistoryManager.instance.clearAll();
                  } else if (isVisitedTab) {
                    TabHistoryManager.instance.clearAll();
                  } else {
                    WorkspaceHistoryManager.instance.clearAll();
                  }
                  setState(() {});
                },
                child: Text('Clear'.tl),
              ),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              onPressed: () =>
                  setState(() => _activeSheet = _OverviewSheet.none),
            ),
          ],
        ),
      ),

      if (TabSessionManager.instance.hasRestorableLastSession)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: OutlinedButton.icon(
            key: const ValueKey('overview_history_sheet_restore_session'),
            icon: const Icon(Icons.restore_page_rounded, size: 18),
            label: Text('Restore Previous Workspace'.tl),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(36),
            ),
            onPressed: () async {
              await TabRouter.restoreLastSession();
              if (mounted) setState(() {});
            },
          ),
        ),

      if (hasSaveableWorkspace)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: OutlinedButton.icon(
            key: const ValueKey('overview_history_save_workspace'),
            icon: const Icon(Icons.save_outlined, size: 18),
            label: Text('Save Current Workspace'.tl),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(36),
            ),
            onPressed: () {
              final side =
                  widget.controller.name == WorkspaceHistoryRecord.paneRight
                  ? WorkspaceHistoryRecord.paneRight
                  : WorkspaceHistoryRecord.paneLeft;
              if (side == WorkspaceHistoryRecord.paneRight &&
                  !TabSessionManager.instance.isRightPaneAvailable) {
                _showOverviewNotice(
                  context,
                  'Switch to dual-pane mode (Both Panes) to save right workspace'
                      .tl,
                );
                return;
              }
              TabRouter.saveCurrentPaneWorkspaceHistory(widget.controller);
              if (mounted) {
                setState(() => _historySubTab = 2);
              }
            },
          ),
        ),

      // Tab switch: Recently Closed vs Visited History vs Workspaces
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: ChoiceChip(
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                label: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${'Recently Closed'.tl} (${closedRecords.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                selected: isClosedTab,
                onSelected: (val) {
                  if (val) setState(() => _historySubTab = 0);
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: ChoiceChip(
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                label: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${'Visited History'.tl} (${visitedRecords.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                selected: isVisitedTab,
                onSelected: (val) {
                  if (val) setState(() => _historySubTab = 1);
                },
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: ChoiceChip(
                key: const ValueKey('overview_history_tab_workspaces'),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                label: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${'Workspaces'.tl} (${workspaceRecords.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                selected: isWorkspaceTab,
                onSelected: (val) {
                  if (val) setState(() => _historySubTab = 2);
                },
              ),
            ),
          ],
        ),
      ),

      // Search Bar
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: SizedBox(
          height: 38,
          child: TextField(
            controller: _sheetSearchController,
            onChanged: (val) {
              _cancelAutoLocate();
              setState(() => _sheetSearchQuery = val);
            },
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: isClosedTab
                  ? 'Search closed tabs...'.tl
                  : isVisitedTab
                  ? 'Search history...'.tl
                  : 'Search workspaces...'.tl,
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _sheetSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      onPressed: () {
                        _sheetSearchController.clear();
                        setState(() => _sheetSearchQuery = '');
                      },
                    )
                  : null,
              contentPadding: EdgeInsets.zero,
              filled: true,
              fillColor: colors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),

      const Divider(height: 1),
    ];

    return _buildPaneModalFrame(
      context: context,
      colors: colors,
      headerHeight: headerHeight,
      modalKey: const ValueKey('overview_history_modal'),
      child: LayoutBuilder(
        builder: (context, modalConstraints) {
          if (modalConstraints.maxHeight < 280) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [...headerWidgets, buildBodyList(shrinkWrap: true)],
              ),
            );
          }
          return Column(
            children: [
              ...headerWidgets,
              Expanded(child: buildBodyList(shrinkWrap: false)),
            ],
          );
        },
      ),
    );
  }

  List<PopupMenuEntry<String>> _buildWorkspaceHistoryMenuItems(
    ColorScheme colors,
    WorkspaceHistoryRecord record,
    bool isRightPaneAvailable,
  ) {
    return [
      ..._buildWorkspaceRestoreMenuItems(
        colors: colors,
        keyPrefix: 'workspace_history',
        itemId: record.id,
        isRightPaneAvailable: isRightPaneAvailable,
      ),
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        key: ValueKey('workspace_history_to_bookmark_${record.id}'),
        value: 'bookmark',
        child: Row(
          children: [
            const Icon(Icons.bookmark_add_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Convert to Bookmark'.tl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      PopupMenuItem<String>(
        key: ValueKey('workspace_history_delete_${record.id}'),
        value: 'delete',
        child: Row(
          children: [
            const Icon(Icons.delete_outline, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Delete'.tl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _handleWorkspaceHistoryMenuAction(
    BuildContext context,
    String value,
    WorkspaceHistoryRecord record,
  ) async {
    if (value == 'restore_left') {
      await _handleWorkspaceRestore(
        context: context,
        historyRecord: record,
        targetSide: WorkspaceHistoryRecord.paneLeft,
      );
    } else if (value == 'restore_right') {
      await _handleWorkspaceRestore(
        context: context,
        historyRecord: record,
        targetSide: WorkspaceHistoryRecord.paneRight,
      );
    } else if (value == 'bookmark') {
      await _convertHistoryToBookmark(context, record);
    } else if (value == 'delete') {
      WorkspaceHistoryManager.instance.removeRecord(record.id);
      if (mounted) setState(() {});
    }
  }

  Widget _buildWorkspaceHistoryTile(
    BuildContext context,
    ColorScheme colors,
    WorkspaceHistoryRecord record,
  ) {
    final isRightPaneAvailable =
        TabSessionManager.instance.isRightPaneAvailable;
    final isUnavailable = record.isRight && !isRightPaneAvailable;
    final date = DateTime.fromMillisecondsSinceEpoch(record.savedAt);
    final timeStr =
        '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final sideLabel = record.isLeft
        ? 'Left Workspace'.tl
        : 'Right Workspace'.tl;
    final activeTitle = record.activeTabEntry?.intent.title;
    final titleText = (activeTitle != null && activeTitle.isNotEmpty)
        ? '$sideLabel · $activeTitle'
        : sideLabel;
    final tabCountLabel = '@count tabs'.tlParams({'count': record.tabCount});

    return Builder(
      builder: (tileContext) => GestureDetector(
        onSecondaryTapUp: (details) {
          _showWorkspaceContextMenu(
            context: tileContext,
            globalPosition: details.globalPosition,
            items: _buildWorkspaceHistoryMenuItems(
              colors,
              record,
              isRightPaneAvailable,
            ),
            onSelected: (value) =>
                _handleWorkspaceHistoryMenuAction(context, value, record),
          );
        },
        child: ListTile(
          key: ValueKey('workspace_history_item_${record.id}'),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              record.isLeft
                  ? Icons.view_sidebar_outlined
                  : Icons.vertical_split_outlined,
              color: isUnavailable ? colors.outline : colors.primary,
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  titleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isUnavailable
                        ? colors.onSurfaceVariant
                        : colors.onSurface,
                  ),
                ),
              ),
              if (isUnavailable) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Text(
                    'Unavailable'.tl,
                    style: TextStyle(
                      fontSize: 10,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          subtitle: Text(
            [
              '[${record.paneSide}]',
              tabCountLabel,
              if (record.tabTitlesSummary.isNotEmpty) record.tabTitlesSummary,
              timeStr,
              if (isUnavailable) 'Switch to dual-pane mode to restore'.tl,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
          ),
          trailing: PopupMenuButton<String>(
            key: ValueKey('workspace_history_menu_${record.id}'),
            icon: const Icon(Icons.more_horiz, size: 18),
            tooltip: 'More'.tl,
            onSelected: (value) =>
                _handleWorkspaceHistoryMenuAction(context, value, record),
            itemBuilder: (_) => _buildWorkspaceHistoryMenuItems(
              colors,
              record,
              isRightPaneAvailable,
            ),
          ),
          onTap: () =>
              _handleWorkspaceRestore(context: context, historyRecord: record),
          onLongPress: () {
            final box = tileContext.findRenderObject() as RenderBox?;
            final pos = box != null
                ? box.localToGlobal(box.size.center(Offset.zero))
                : Offset.zero;
            _showWorkspaceContextMenu(
              context: tileContext,
              globalPosition: pos,
              items: _buildWorkspaceHistoryMenuItems(
                colors,
                record,
                isRightPaneAvailable,
              ),
              onSelected: (value) =>
                  _handleWorkspaceHistoryMenuAction(context, value, record),
            );
          },
        ),
      ),
    );
  }
}

class _WorkspaceNameDialog extends StatefulWidget {
  const _WorkspaceNameDialog({
    required this.dialogKey,
    required this.inputKey,
    required this.cancelKey,
    required this.confirmKey,
    required this.title,
    required this.initialValue,
    this.fallbackOnEmpty,
    this.allowEmpty = false,
    this.labelText,
  });

  final Key dialogKey;
  final Key inputKey;
  final Key cancelKey;
  final Key confirmKey;
  final String title;
  final String initialValue;
  final String? fallbackOnEmpty;
  final bool allowEmpty;
  final String? labelText;

  @override
  State<_WorkspaceNameDialog> createState() => _WorkspaceNameDialogState();
}

class _WorkspaceNameDialogState extends State<_WorkspaceNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) {
      Navigator.of(context).pop(trimmed);
    } else if (widget.fallbackOnEmpty != null) {
      Navigator.of(context).pop(widget.fallbackOnEmpty);
    } else if (widget.allowEmpty) {
      Navigator.of(context).pop('');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: widget.dialogKey,
      title: Text(widget.title),
      content: TextField(
        key: widget.inputKey,
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: widget.labelText ?? 'Workspace Name'.tl,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: _submit,
      ),
      actions: [
        TextButton(
          key: widget.cancelKey,
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          key: widget.confirmKey,
          onPressed: () => _submit(_controller.text),
          child: Text('Save'.tl),
        ),
      ],
    );
  }
}
