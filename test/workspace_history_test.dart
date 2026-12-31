import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createTestComics(String prefix, int page, int count) {
  return List.generate(count, (i) {
    return Comic(
      '$prefix Item p${page}_$i',
      'cover_p${page}_$i',
      '${prefix}_p${page}_$i',
      'Subtitle $i',
      ['tag1', 'tag2'],
      'Description',
      'test_ws_source',
      null,
      'en',
    );
  });
}

TabItem _makeCategoryTab({
  required String id,
  required String title,
  String? originPane,
  TabProgressSnapshot? snapshot,
  String? listCacheEntryId,
  String? listQueryIdentity,
  bool isHydrated = false,
}) {
  return TabItem(
    id: id,
    title: title,
    intent: TabIntent(
      type: 'category',
      title: title,
      sourceKey: 'test_ws_source',
      params: {
        'category': title,
        'categoryKey': 'test_ws_source',
        'sourceKey': 'test_ws_source',
        'options': ['latest'],
      },
    ),
    originPane: originPane,
    progressSnapshot: snapshot,
    listCacheEntryId: listCacheEntryId,
    listQueryIdentity: listQueryIdentity,
    isHydrated: isHydrated,
    initialWidget: Text(title),
  );
}

TabPaneSessionData _makePaneSession({
  required String paneName,
  required List<String> tabIds,
  String? activeTabId,
  int activeIndex = 1,
  bool isHomeActive = false,
  Map<String, TabProgressSnapshot>? snapshots,
  Map<String, String>? cacheIds,
  Map<String, String>? queryIds,
  String? originPane,
}) {
  return TabPaneSessionData(
    paneName: paneName,
    activeIndex: activeIndex,
    activeTabId: activeTabId ?? (isHomeActive ? null : tabIds.first),
    isHomeActive: isHomeActive,
    tabs: [
      for (final id in tabIds)
        TabSessionEntry(
          id: id,
          intent: TabIntent(
            type: 'category',
            title: 'Title $id',
            sourceKey: 'test_ws_source',
            params: {
              'category': 'Title $id',
              'categoryKey': 'test_ws_source',
              'sourceKey': 'test_ws_source',
              'options': ['latest'],
            },
          ),
          snapshot: snapshots?[id],
          originPane: originPane ?? paneName,
          listCacheEntryId: cacheIds?[id],
          listQueryIdentity: queryIds?[id],
        ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late TabListCacheStore testStore;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('workspace_history_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    AppTranslation.translations = {};

    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['tabsEnabled'] = true;
  });

  setUp(() async {
    final storeDir = Directory(
      '${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}',
    );
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');

    App.dataPath = tempDir.path;
    App.isInitialized = true;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;
    appdata.tabRestoreSessionOnLaunch = true;
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabsEnabled'] = true;

    TabClosedHistoryManager.instance.clearAll();
    TabHistoryManager.instance.clearAll();
    WorkspaceHistoryManager.instance.resetForTest(clearPersisted: true);
    TabSessionManager.instance.resetForTest(isWritingProtected: false);
    TabRouter.ensureSessionProvidersInitialized();
  });

  tearDown(() {
    ComicSourceManager().remove('test_ws_source');
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabRouter.singlePaneController = null;
    TabletDualPaneController.leftTabController = null;
    TabletDualPaneController.rightTabController = null;
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  ComicSource registerMockSource({
    required Future<Res<List<Comic>>> Function(
      String category,
      String? param,
      List<String> options,
      int page,
    ) loader,
  }) {
    ComicSourceManager().remove('test_ws_source');
    final optionsMap = LinkedHashMap<String, String>.from({
      'latest': 'Latest',
      'popular': 'Popular',
    });
    final catOptions = [
      CategoryComicsOptions('Sort', optionsMap, const [], null),
    ];

    final source = ComicSource(
      'Test WS Source',
      'test_ws_source',
      null,
      CategoryData(
        title: 'Categories',
        categories: const [],
        enableRankingPage: false,
        key: 'test_ws_source',
      ),
      CategoryComicsData(options: catOptions, load: loader),
      null,
      const [],
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      '',
      '',
      '1.0.0',
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      false,
      false,
      null,
      null,
    );
    ComicSourceManager().add(source);
    return source;
  }

  group('Venera-P Phase 1: Workspace History Pools, Deduplication & Eviction', () {
    test('1. Left and right workspace history pools are completely independent and separate from closed tabs', () {
      final mgr = WorkspaceHistoryManager.instance;

      final leftRec = mgr.recordPaneSession(
        paneSide: WorkspaceHistoryRecord.paneLeft,
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['l1', 'l2']),
        savedAt: 1000,
      );
      final rightRec = mgr.recordPaneSession(
        paneSide: WorkspaceHistoryRecord.paneRight,
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r1'],
          activeIndex: 0,
        ),
        savedAt: 2000,
      );

      expect(leftRec, isNotNull);
      expect(rightRec, isNotNull);
      expect(leftRec!.paneSide, 'left');
      expect(rightRec!.paneSide, 'right');

      expect(mgr.leftRecords.length, 1);
      expect(mgr.rightRecords.length, 1);
      expect(mgr.leftRecords.first.id, leftRec.id);
      expect(mgr.rightRecords.first.id, rightRec.id);
      expect(mgr.allRecords.map((r) => r.id).toList(), [rightRec.id, leftRec.id]);

      // Workspace history never splits into TabClosedRecord
      expect(TabClosedHistoryManager.instance.records, isEmpty);

      // Removing/clearing left does NOT affect right
      mgr.removeRecord(leftRec.id);
      expect(mgr.leftRecords, isEmpty);
      expect(mgr.rightRecords.length, 1);
      expect(mgr.rightRecords.first.id, rightRec.id);

      // Re-add left and clear right -> left untouched
      final leftRec2 = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['l3']),
        savedAt: 3000,
      )!;
      mgr.clearPane('right');
      expect(mgr.rightRecords, isEmpty);
      expect(mgr.leftRecords.length, 1);
      expect(mgr.leftRecords.first.id, leftRec2.id);
    });

    test('2. Left pool keeps at most 5 records and eviction does not affect right pool', () {
      final mgr = WorkspaceHistoryManager.instance;

      final right1 = mgr.recordPaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(paneName: 'right', tabIds: ['r1'], activeIndex: 0),
        savedAt: 100,
      )!;
      final right2 = mgr.recordPaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(paneName: 'right', tabIds: ['r2'], activeIndex: 0),
        savedAt: 200,
      )!;

      final leftIds = <String>[];
      for (int i = 1; i <= 6; i++) {
        final rec = mgr.recordPaneSession(
          paneSide: 'left',
          paneSession: _makePaneSession(paneName: 'left', tabIds: ['l_$i']),
          savedAt: 1000 + i,
        )!;
        leftIds.add(rec.id);
      }

      expect(mgr.leftRecords.length, 5);
      // Oldest (l_1) evicted; newest 5 (l_6..l_2) retained in reverse order
      expect(
        mgr.leftRecords.map((r) => r.paneSession.tabs.first.id).toList(),
        ['l_6', 'l_5', 'l_4', 'l_3', 'l_2'],
      );
      expect(mgr.leftRecords.any((r) => r.id == leftIds.first), isFalse);

      // Right pool completely unaffected
      expect(mgr.rightRecords.length, 2);
      expect(mgr.rightRecords.map((r) => r.id).toList(), [right2.id, right1.id]);
    });

    test('3. Right pool keeps at most 5 records and eviction does not affect left pool', () {
      final mgr = WorkspaceHistoryManager.instance;

      final left1 = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['l1']),
        savedAt: 100,
      )!;
      final left2 = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['l2']),
        savedAt: 200,
      )!;

      final rightIds = <String>[];
      for (int i = 1; i <= 6; i++) {
        final rec = mgr.recordPaneSession(
          paneSide: 'right',
          paneSession: _makePaneSession(
            paneName: 'right',
            tabIds: ['r_$i'],
            activeIndex: 0,
          ),
          savedAt: 1000 + i,
        )!;
        rightIds.add(rec.id);
      }

      expect(mgr.rightRecords.length, 5);
      expect(
        mgr.rightRecords.map((r) => r.paneSession.tabs.first.id).toList(),
        ['r_6', 'r_5', 'r_4', 'r_3', 'r_2'],
      );
      expect(mgr.rightRecords.any((r) => r.id == rightIds.first), isFalse);

      // Left pool completely unaffected
      expect(mgr.leftRecords.length, 2);
      expect(mgr.leftRecords.map((r) => r.id).toList(), [left2.id, left1.id]);
    });

    test('4. Identical snapshot deduplication & sensitivity to active tab, order, and progress snapshot', () {
      final mgr = WorkspaceHistoryManager.instance;

      final sessionA = TabPaneSessionData(
        paneName: 'left',
        activeIndex: 1,
        activeTabId: 't1',
        isHomeActive: false,
        tabs: [
          TabSessionEntry(
            id: 't1',
            intent: const TabIntent(
              type: 'category',
              title: 'Cat A',
              sourceKey: 's1',
              params: {'a': 1, 'b': 2},
            ),
            snapshot: const TabProgressSnapshot(pageIndex: 3),
            originPane: 'left',
            listCacheEntryId: 'c1',
            listQueryIdentity: 'q1',
          ),
        ],
      );

      // Same content, different map key insertion order in params
      final sessionAEquivalent = TabPaneSessionData(
        paneName: 'left',
        activeIndex: 1,
        activeTabId: 't1',
        isHomeActive: false,
        tabs: [
          TabSessionEntry(
            id: 't1',
            intent: const TabIntent(
              type: 'category',
              title: 'Cat A',
              sourceKey: 's1',
              params: {'b': 2, 'a': 1},
            ),
            snapshot: const TabProgressSnapshot(pageIndex: 3),
            originPane: 'left',
            listCacheEntryId: 'c1',
            listQueryIdentity: 'q1',
          ),
        ],
      );

      final sessionB = _makePaneSession(paneName: 'left', tabIds: ['t2']);

      final rA1 = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: sessionA,
        savedAt: 1000,
      )!;
      final rB = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: sessionB,
        savedAt: 2000,
      )!;
      expect(mgr.leftRecords.length, 2);
      expect(mgr.leftRecords.first.id, rB.id);

      // Saving equivalent snapshot deduplicates and promotes rA1 to index 0
      final rA2 = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: sessionAEquivalent,
        savedAt: 3000,
      )!;
      expect(mgr.leftRecords.length, 2);
      expect(rA2.id, rA1.id);
      expect(mgr.leftRecords.first.id, rA1.id);
      expect(mgr.leftRecords.first.savedAt, 3000);

      // Different snapshot creates a distinct record
      final sessionADifferentProgress = TabPaneSessionData(
        paneName: 'left',
        activeIndex: 1,
        activeTabId: 't1',
        isHomeActive: false,
        tabs: [
          TabSessionEntry(
            id: 't1',
            intent: sessionA.tabs.first.intent,
            snapshot: const TabProgressSnapshot(pageIndex: 4),
            originPane: 'left',
            listCacheEntryId: 'c1',
            listQueryIdentity: 'q1',
          ),
        ],
      );
      mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: sessionADifferentProgress,
        savedAt: 4000,
      );
      expect(mgr.leftRecords.length, 3);
    });

    test('5. Manual save & auto save share deduplication/eviction rules and work when tabRestoreSessionOnLaunch is false', () async {
      appdata.tabRestoreSessionOnLaunch = false;

      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_shared', title: 'Shared', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final mgr = WorkspaceHistoryManager.instance;

      // Auto save then manual save of identical state -> 1 record
      final autoRec = mgr.saveCurrentPane('left', controller: left, trigger: 'auto', savedAt: 1000)!;
      final manualRec = mgr.saveManualForController(left, savedAt: 2000)!;

      expect(mgr.leftRecords.length, 1);
      expect(manualRec.id, autoRec.id);
      expect(manualRec.trigger, 'manual');
      expect(manualRec.savedAt, 2000);

      // Manual save + auto save share 5-record cap
      for (int i = 1; i <= 5; i++) {
        left.performBatchOperation(() {
          left.tabs.removeWhere((t) => !t.isHome);
          left.tabs.add(_makeCategoryTab(id: 'l_gen_$i', title: 'Gen $i', originPane: 'left'));
          left.activeIndex = 1;
        });
        mgr.saveCurrentPane(
          'left',
          controller: left,
          trigger: i.isEven ? 'manual' : 'auto',
          savedAt: 3000 + i,
        );
      }
      expect(mgr.leftRecords.length, 5);
      expect(mgr.leftRecords.any((r) => r.id == autoRec.id), isFalse);

      // Manual restore STILL works when tabRestoreSessionOnLaunch is false
      final res = await TabSessionManager.instance.restoreWorkspaceHistory(
        WorkspaceHistoryRecord(
          paneSide: 'left',
          paneSession: _makePaneSession(paneName: 'left', tabIds: ['l_manual_restored']),
        ),
      );
      expect(res, WorkspaceRestoreStatus.restored);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_manual_restored']);
    });
  });

  group('Venera-P Phase 1: Single-Side & Full Dual-Pane Restoration', () {
    test('6. Restoring left workspace replaces ONLY left pane, leaves right pane intact, and auto-saves overwritten left pane', () async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_cur_1', title: 'Left Current 1', originPane: 'left'),
          _makeCategoryTab(
            id: 'l_cur_2',
            title: 'Left Current 2',
            originPane: 'left',
            snapshot: const TabProgressSnapshot(pageIndex: 7),
            isHydrated: true,
          ),
        ],
      )..activeIndex = 2;

      final rightTab1 = _makeCategoryTab(id: 'r_cur_1', title: 'Right Current 1', originPane: 'right');
      final rightTab2 = _makeCategoryTab(
        id: 'r_cur_2',
        title: 'Right Current 2',
        originPane: 'right',
        snapshot: const TabProgressSnapshot(ep: 3, page: 19),
        isHydrated: true,
      );
      final right = TabPaneController(
        name: 'right',
        initialTabs: [rightTab1, rightTab2],
      )..activeIndex = 1;

      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final targetLeftRecord = WorkspaceHistoryRecord(
        paneSide: 'left',
        paneSession: _makePaneSession(
          paneName: 'left',
          tabIds: ['l_old_1', 'l_old_2'],
          activeTabId: 'l_old_1',
          activeIndex: 1,
          snapshots: {'l_old_1': const TabProgressSnapshot(pageIndex: 2)},
          cacheIds: {'l_old_2': 'cache_l_old_2'},
          queryIds: {'l_old_2': 'qid_l_old_2'},
        ),
      );

      final res = await TabSessionManager.instance.restoreWorkspaceHistory(targetLeftRecord);
      expect(res, WorkspaceRestoreStatus.restored);

      // Left pane replaced
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_old_1', 'l_old_2']);
      expect(left.activeIndex, 1);
      expect(left.activeTab?.id, 'l_old_1');
      expect(left.tabs[1].isHydrated, isTrue);
      expect(left.tabs[1].progressSnapshot?.pageIndex, 2);
      expect(left.tabs[2].isHydrated, isFalse); // lazy
      expect(left.tabs[2].listCacheEntryId, 'cache_l_old_2');
      expect(left.tabs[2].listQueryIdentity, 'qid_l_old_2');

      // Right pane completely unchanged (same instances & active state)
      expect(right.tabs.length, 2);
      expect(identical(right.tabs[0], rightTab1), isTrue);
      expect(identical(right.tabs[1], rightTab2), isTrue);
      expect(right.activeIndex, 1);
      expect(right.activeTab?.progressSnapshot?.ep, 3);
      expect(right.activeTab?.progressSnapshot?.page, 19);

      // Previous left workspace was auto-saved into left pool (right pool remains empty)
      final mgr = WorkspaceHistoryManager.instance;
      expect(mgr.leftRecords.length, 1);
      expect(mgr.leftRecords.first.paneSession.tabs.map((t) => t.id).toList(), ['l_cur_1', 'l_cur_2']);
      expect(mgr.leftRecords.first.paneSession.activeTabId, 'l_cur_2');
      expect(mgr.rightRecords, isEmpty);
    });

    test('7. Restoring right workspace replaces ONLY right pane, leaves left pane intact, and auto-saves overwritten right pane', () async {
      final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
      final leftTab1 = _makeCategoryTab(
        id: 'l_cur_1',
        title: 'Left Current 1',
        originPane: 'left',
        isHydrated: true,
      );
      final left = TabPaneController(
        name: 'left',
        initialTabs: [leftHome, leftTab1],
      )..activeIndex = 1;

      final right = TabPaneController(
        name: 'right',
        initialTabs: [
          _makeCategoryTab(
            id: 'r_cur_1',
            title: 'Right Current 1',
            originPane: 'right',
            snapshot: const TabProgressSnapshot(ep: 1, page: 8),
            isHydrated: true,
          ),
        ],
      )..activeIndex = 0;

      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final targetRightRecord = WorkspaceHistoryRecord(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r_old_1', 'r_old_2'],
          activeTabId: 'r_old_2',
          activeIndex: 1,
          snapshots: {'r_old_2': const TabProgressSnapshot(ep: 5, page: 22)},
          originPane: 'right',
        ),
      );

      final res = await TabSessionManager.instance.restoreWorkspaceHistory(targetRightRecord);
      expect(res, WorkspaceRestoreStatus.restored);

      // Right pane replaced
      expect(right.tabs.map((t) => t.id).toList(), ['r_old_1', 'r_old_2']);
      expect(right.activeIndex, 1);
      expect(right.activeTab?.id, 'r_old_2');
      expect(right.tabs[0].isHydrated, isFalse); // lazy
      expect(right.tabs[1].isHydrated, isTrue);
      expect(right.tabs[1].progressSnapshot?.ep, 5);
      expect(right.tabs[1].progressSnapshot?.page, 22);

      // Left pane completely unchanged
      expect(left.tabs.length, 2);
      expect(identical(left.tabs[0], leftHome), isTrue);
      expect(identical(left.tabs[1], leftTab1), isTrue);
      expect(left.activeIndex, 1);

      // Previous right workspace was auto-saved into right pool (left pool remains empty)
      final mgr = WorkspaceHistoryManager.instance;
      expect(mgr.rightRecords.length, 1);
      expect(mgr.rightRecords.first.paneSession.tabs.map((t) => t.id).toList(), ['r_cur_1']);
      expect(mgr.leftRecords, isEmpty);
    });

    test('8. Full dual-pane session restoration restores both panes, order, active tabs, and lazy hydration', () async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final session = TabWorkingSession(
        isDualPane: true,
        tabletTabMode: 'bothPanes',
        leftPane: _makePaneSession(
          paneName: 'left',
          tabIds: ['l1', 'l2'],
          activeTabId: 'l2',
          activeIndex: 2,
          snapshots: {'l1': const TabProgressSnapshot(pageIndex: 4)},
        ),
        rightPane: _makePaneSession(
          paneName: 'right',
          tabIds: ['r1', 'r2'],
          activeTabId: 'r1',
          activeIndex: 0,
          snapshots: {'r1': const TabProgressSnapshot(ep: 2, page: 10)},
          originPane: 'right',
        ),
      );

      await TabSessionManager.instance.restoreSession(
        session,
        isDualPane: true,
        tabletTabMode: 'bothPanes',
      );

      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l1', 'l2']);
      expect(left.activeIndex, 2);
      expect(left.tabs[1].isHydrated, isFalse);
      expect(left.tabs[2].isHydrated, isTrue);

      expect(right.tabs.map((t) => t.id).toList(), ['r1', 'r2']);
      expect(right.activeIndex, 0);
      expect(right.tabs[0].isHydrated, isTrue);
      expect(right.tabs[0].progressSnapshot?.ep, 2);
      expect(right.tabs[1].isHydrated, isFalse);
    });
  });

  group('Venera-P Phase 1: Lazy Hydration, List Cache & Shard Retention', () {
    testWidgets('9. Creating and restoring workspace history keeps background tabs lazy (0 network calls)', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        final activeCatTab = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'category',
            title: 'ActiveCat',
            sourceKey: 'test_ws_source',
            params: {
              'category': 'ActiveCat',
              'categoryKey': 'test_ws_source',
              'sourceKey': 'test_ws_source',
              'options': ['latest'],
            },
          ),
          tabId: 'cat_active',
          hydrateImmediately: true,
        )!;
        final bgCatTab = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'category',
            title: 'BgCat',
            sourceKey: 'test_ws_source',
            params: {
              'category': 'BgCat',
              'categoryKey': 'test_ws_source',
              'sourceKey': 'test_ws_source',
              'options': ['latest'],
            },
          ),
          tabId: 'cat_bg',
          isRestored: true,
          hydrateImmediately: false,
        )!;
        bgCatTab.isHydrated = false;

        final left = TabPaneController(
          name: 'left',
          initialTabs: [
            TabItem(id: 'left_home', title: 'Home', isHydrated: true),
            activeCatTab,
            bgCatTab,
          ],
        )..activeIndex = 1;
        final right = TabPaneController(name: 'right');
        TabletDualPaneController.leftTabController = left;
        TabletDualPaneController.rightTabController = right;

        // Saving workspace history MUST NOT hydrate bgCatTab
        final saved = WorkspaceHistoryManager.instance.saveManualForController(left)!;
        expect(bgCatTab.isHydrated, isFalse);
        expect(networkCalls, 0);

        // Clear left to simulate another state and restore saved workspace
        left.performBatchOperation(() {
          left.tabs.removeWhere((t) => !t.isHome);
          left.tabs.add(_makeCategoryTab(id: 'other', title: 'Other'));
          left.activeIndex = 1;
        });

        await TabSessionManager.instance.restoreWorkspaceHistory(saved);

        final restoredActive = left.tabs[1];
        final restoredBg = left.tabs[2];
        expect(restoredActive.id, 'cat_active');
        expect(restoredActive.isHydrated, isTrue);
        expect(restoredBg.id, 'cat_bg');
        expect(restoredBg.isHydrated, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: left,
                builder: (context, _) {
                  return IndexedStack(
                    index: left.activeIndex,
                    children: left.tabs.map((tab) {
                      if (!tab.isHydrated) {
                        return const SizedBox.shrink();
                      }
                      return TabItemScope(
                        tab: tab,
                        child: tab.initialWidget,
                      );
                    }).toList(),
                  );
                },
              ),
            ),
          ),
        );

        for (int i = 0; i < 15; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }

        // Only ActiveCat loaded (1 network call); BgCat remained unhydrated (0 extra calls)
        expect(restoredBg.isHydrated, isFalse);
        expect(networkCalls, 1);
      });
    });

    testWidgets('10. Restoring workspace history hits valid TabListCacheStore and cold-loads on missing cache reference', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics('cold_$cat', page, 4), subData: 4);
          },
        );

        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_ws_source',
          categoryKey: 'test_ws_source',
          category: 'CachedGenre',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const validCacheId = 'ws_valid_cache_1';

        await testStore.write(ListCacheEntry(
          cacheEntryId: validCacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('cached', 1, 4)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        final left = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final right = TabPaneController(name: 'right');
        TabletDualPaneController.leftTabController = left;
        TabletDualPaneController.rightTabController = right;

        final record = WorkspaceHistoryRecord(
          paneSide: 'left',
          paneSession: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 1,
            activeTabId: 'cached_tab',
            isHomeActive: false,
            tabs: [
              TabSessionEntry(
                id: 'cached_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'CachedGenre',
                  sourceKey: 'test_ws_source',
                  params: {
                    'category': 'CachedGenre',
                    'categoryKey': 'test_ws_source',
                    'sourceKey': 'test_ws_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: validCacheId,
                listQueryIdentity: qid,
              ),
              TabSessionEntry(
                id: 'expired_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'ExpiredGenre',
                  sourceKey: 'test_ws_source',
                  params: {
                    'category': 'ExpiredGenre',
                    'categoryKey': 'test_ws_source',
                    'sourceKey': 'test_ws_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: 'missing_cache_id_999',
                listQueryIdentity: 'missing_qid_999',
              ),
            ],
          ),
        );

        await TabSessionManager.instance.restoreWorkspaceHistory(record);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: left,
                builder: (context, _) {
                  return IndexedStack(
                    index: left.activeIndex,
                    children: left.tabs.map((tab) {
                      if (!tab.isHydrated) return const SizedBox.shrink();
                      return TabItemScope(tab: tab, child: tab.initialWidget);
                    }).toList(),
                  );
                },
              ),
            ),
          ),
        );

        for (int i = 0; i < 40; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('cold_CachedGenre Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        // Legacy disk cache is ignored -> fresh network request made
        expect(find.text('cold_CachedGenre Item p1_0'), findsOneWidget);
        expect(find.text('cached Item p1_0'), findsNothing);
        expect(networkCalls, 1);

        // Switch to second tab (missing cache ref) -> cold load as well
        left.selectTab(2);
        for (int i = 0; i < 40; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('cold_ExpiredGenre Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.text('cold_ExpiredGenre Item p1_0'), findsOneWidget);
        expect(networkCalls, 2);
      });
    });

    test('11. Deleting, evicting, or clearing workspace history NEVER deletes shared TabListCacheStore shards', () async {
      const cacheId = 'shared_ws_cache_shard';
      final descriptor = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'test_ws_source',
        categoryKey: 'test_ws_source',
        category: 'Fantasy',
        categoryParam: null,
        rawOptions: const ['latest'],
      );
      final qid = descriptor.computeQueryIdentity();

      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('fantasy', 1, 3)},
        paginationState: ListPaginationState.forPageNumber(
          loadedPages: [1],
          nextPageToLoad: 2,
          maxPage: 5,
          hasMore: true,
        ),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));

      final mgr = WorkspaceHistoryManager.instance;
      final rec = mgr.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(
          paneName: 'left',
          tabIds: ['t_shared'],
          cacheIds: {'t_shared': cacheId},
          queryIds: {'t_shared': qid},
        ),
      )!;

      // Delete individual record
      mgr.removeRecord(rec.id);
      expect(await testStore.read(cacheId), isNotNull);

      // Evict by saving 6 more records on left and clearAll
      for (int i = 0; i < 6; i++) {
        mgr.recordPaneSession(
          paneSide: 'left',
          paneSession: _makePaneSession(
            paneName: 'left',
            tabIds: ['t_evict_$i'],
            cacheIds: {'t_evict_$i': cacheId},
            queryIds: {'t_evict_$i': qid},
          ),
          savedAt: 1000 + i,
        );
      }
      mgr.clearAll();

      final persisted = await testStore.read(cacheId);
      expect(persisted, isNotNull);
      expect(persisted!.pagesData[1]?.length, 3);
    });
  });

  group('Venera-P Phase 1: Legacy Compatibility & Crash Persistence', () {
    test('12. Legacy session & workspace history JSON compatibility', () async {
      // Legacy TabWorkingSession without originPane, cache fields, activeTabId, snapshot
      final legacySessionJson = <String, dynamic>{
        'version': 1,
        'isDualPane': true,
        'leftPane': {
          'paneName': 'left',
          'activeIndex': 1,
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'legacy_cat_1',
              'intent': {
                'type': 'category',
                'title': 'Legacy Category',
                'sourceKey': 'test_ws_source',
                'params': {'category': 'Legacy Category', 'categoryKey': 'test_ws_source'},
              },
            },
          ],
        },
        'rightPane': {
          'paneName': 'right',
          'activeIndex': 0,
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'legacy_comic_1',
              'intent': {
                'type': 'comic',
                'title': 'Legacy Comic',
                'sourceKey': 'test_ws_source',
                'params': {'id': 'c_1', 'sourceKey': 'test_ws_source', 'ep': 2, 'page': 9},
              },
            },
          ],
        },
      };

      final parsedSession = TabWorkingSession.fromJson(legacySessionJson)!;
      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      await TabSessionManager.instance.restoreSession(
        parsedSession,
        isDualPane: true,
        tabletTabMode: 'bothPanes',
      );
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'legacy_cat_1']);
      expect(left.activeIndex, 1);
      expect(right.tabs.map((t) => t.id).toList(), ['legacy_comic_1']);
      expect(right.activeIndex, 0);

      // Legacy WorkspaceHistoryRecord JSON missing version, id, savedAt, trigger, fingerprint, paneSide
      final legacyWorkspaceJson = <String, dynamic>{
        'paneSession': {
          'paneName': 'right',
          'activeIndex': 0,
          'tabs': [
            {
              'id': 'legacy_ws_tab',
              'intent': {'type': 'comic', 'title': 'Legacy WS Comic'},
            },
          ],
        },
      };

      final parsedWs = WorkspaceHistoryRecord.fromJson(legacyWorkspaceJson);
      expect(parsedWs, isNotNull);
      expect(parsedWs!.paneSide, 'right');
      expect(parsedWs.id, isNotEmpty);
      expect(parsedWs.fingerprint, isNotEmpty);
      expect(parsedWs.paneSession.tabs.length, 1);
    });

    test('13. Crash / abnormal exit retains Current Session on disk via continuous debounced persistence without exit callbacks', () async {
      // Clear any existing appdata.json on disk first
      final appdataFile = File('${tempDir.path}/appdata.json');
      if (appdataFile.existsSync()) {
        appdataFile.deleteSync();
      }

      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      // Mutate tabs & progress WITHOUT calling WindowFrame._onClose, lifecycle detached, or manual flushSave()
      final leftTab = _makeCategoryTab(
        id: 'crash_left_cat',
        title: 'Crash Left Category',
        originPane: 'left',
        isHydrated: true,
      );
      final rightTab = TabItem(
        id: 'crash_right_reader',
        title: 'Crash Right Reader',
        intent: const TabIntent(
          type: 'reader',
          title: 'Crash Right Reader',
          sourceKey: 'test_ws_source',
          params: {'cid': 'r_crash', 'sourceKey': 'test_ws_source'},
        ),
        originPane: 'right',
        isHydrated: true,
        initialWidget: const Text('Reader'),
      );

      left.addTab(leftTab, activate: true);
      right.addTab(rightTab, activate: true);

      // Wait for 200ms topology debounce to flush automatically to disk
      await Future.delayed(const Duration(milliseconds: 350));

      // Update reading progress snapshot (1500ms progress debounce)
      rightTab.progressSnapshot = const TabProgressSnapshot(ep: 4, page: 27);
      await Future.delayed(const Duration(milliseconds: 1700));

      // Verify appdata.json was written to disk autonomously
      expect(appdataFile.existsSync(), isTrue);
      final diskJson = jsonDecode(appdataFile.readAsStringSync()) as Map<String, dynamic>;
      final diskSession = TabWorkingSession.fromJson(
        Map<String, dynamic>.from(diskJson['settings']['tabCurrentSession'] as Map),
      );
      expect(diskSession, isNotNull);
      expect(diskSession!.leftPane?.tabs.map((t) => t.id).toList(), ['crash_left_cat']);
      expect(diskSession.rightPane?.tabs.map((t) => t.id).toList(), ['crash_right_reader']);
      expect(diskSession.rightPane?.tabs.first.snapshot?.ep, 4);
      expect(diskSession.rightPane?.tabs.first.snapshot?.page, 27);

      // Simulate abrupt process kill & cold restart:
      // wipe in-memory state and attach fresh empty controllers
      appdata.tabCurrentSession = null;
      appdata.tabLastSession = null;
      TabSessionManager.instance.resetForTest(isWritingProtected: true);

      final freshLeft = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final freshRight = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = freshLeft;
      TabletDualPaneController.rightTabController = freshRight;

      // Reload from disk and run cold-launch session handler
      await appdata.reloadFromDiskForTesting();
      await TabSessionManager.instance.handleLaunchSession(
        isDualPane: true,
        tabletTabMode: 'bothPanes',
      );

      expect(freshLeft.tabs.map((t) => t.id).toList(), ['left_home', 'crash_left_cat']);
      expect(freshLeft.activeIndex, 1);
      expect(freshRight.tabs.map((t) => t.id).toList(), ['crash_right_reader']);
      expect(freshRight.activeIndex, 0);
      expect(freshRight.tabs.first.progressSnapshot?.ep, 4);
      expect(freshRight.tabs.first.progressSnapshot?.page, 27);
    });
  });

  group('Venera-P Phase 1: Unified History UI Integration', () {
    testWidgets('14. History modal shows Workspaces tab, supports manual save, distinguishes Left/Right, restores single side, and deletes without side effects', (tester) async {
      App.isInitialized = false;
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'ui_l1', title: 'UI Left Tab', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final rightTab = _makeCategoryTab(
        id: 'ui_r1',
        title: 'UI Right Tab',
        originPane: 'right',
        isHydrated: true,
      );
      final right = TabPaneController(
        name: 'right',
        initialTabs: [rightTab],
      )..activeIndex = 0;
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      // Seed an older left workspace and a right workspace in history
      final olderLeft = WorkspaceHistoryManager.instance.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['ui_l_old']),
        savedAt: 1000,
      )!;
      final rightRec = WorkspaceHistoryManager.instance.recordPaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['ui_r_old'],
          activeIndex: 0,
        ),
        savedAt: 1500,
      )!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabOverviewOverlay(controller: left),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open History sheet
      await tester.tap(find.byKey(const ValueKey('overview_header_history')));
      await tester.pumpAndSettle();

      // Manual save button saves current left pane and switches to Workspaces tab
      final saveBtn = find.byKey(const ValueKey('overview_history_save_workspace'));
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(WorkspaceHistoryManager.instance.leftRecords.length, 2);
      expect(find.textContaining('Left Workspace'), findsWidgets);
      expect(find.textContaining('Right Workspace'), findsWidgets);

      // Delete the right record via ⋯ menu without affecting left or right pane tabs
      await tester.tap(find.byKey(ValueKey('workspace_history_menu_${rightRec.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_history_delete_${rightRec.id}')));
      await tester.pumpAndSettle();
      expect(WorkspaceHistoryManager.instance.rightRecords, isEmpty);
      expect(WorkspaceHistoryManager.instance.leftRecords.length, 2);

      // Tap older left record to restore ONLY left pane
      await tester.tap(find.byKey(ValueKey('workspace_history_item_${olderLeft.id}')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'ui_l_old']);
      // Right pane remained untouched
      expect(right.tabs.length, 1);
      expect(identical(right.tabs.first, rightTab), isTrue);
    });
  });

  group('Venera-P Stage 1: Cross-Pane Restoration, Atomic Pre-validation & Panel-Scoped Modals', () {
    setUp(() {
      WorkspaceBookmarkManager.instance.resetForTest(clearPersisted: true);
    });

    test('15. saveCurrentPane right-side checks isRightPaneAvailable consistently with WorkspaceBookmarkManager', () {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';

      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(
        name: 'right',
        initialTabs: [_makeCategoryTab(id: 'r_hidden', title: 'Right Hidden')],
      );
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      expect(TabSessionManager.instance.isRightPaneAvailable, isFalse);
      expect(WorkspaceHistoryManager.instance.saveCurrentPane('right'), isNull);
      expect(WorkspaceBookmarkManager.instance.saveCurrentPane('right'), isNull);
      expect(WorkspaceHistoryManager.instance.rightRecords, isEmpty);
    });

    test('16. Cross-pane restore Left->Right & Right->Left updates originPane, enforces Home rules, saves targetSide pool, keeps other side intact & lazy', () async {
      final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
      final leftCur = _makeCategoryTab(id: 'l_cur', title: 'Left Cur', originPane: 'left', isHydrated: true);
      final left = TabPaneController(name: 'left', initialTabs: [leftHome, leftCur])
        ..activeIndex = 1;

      final rightCur = _makeCategoryTab(id: 'r_cur', title: 'Right Cur', originPane: 'right', isHydrated: true);
      final right = TabPaneController(name: 'right', initialTabs: [rightCur])
        ..activeIndex = 0;

      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      // Left-sourced record (with isHomeActive=true and abnormal left_home entry) restored to RIGHT
      final leftSourceRecord = WorkspaceHistoryRecord(
        paneSide: 'left',
        paneSession: TabPaneSessionData(
          paneName: 'left',
          activeIndex: 0,
          activeTabId: null,
          isHomeActive: true,
          tabs: [
            TabSessionEntry(
              id: 'left_home',
              intent: const TabIntent(type: 'home', title: 'Home'),
              originPane: 'left',
            ),
            TabSessionEntry(
              id: 'from_left_1',
              intent: const TabIntent(type: 'category', title: 'From Left 1', sourceKey: 'test_ws_source'),
              originPane: 'left',
            ),
            TabSessionEntry(
              id: 'from_left_2',
              intent: const TabIntent(type: 'category', title: 'From Left 2', sourceKey: 'test_ws_source'),
              originPane: 'left',
            ),
          ],
        ),
      );

      final resL2R = await TabRouter.restoreWorkspaceHistory(
        leftSourceRecord,
        targetSide: 'right',
      );
      expect(resL2R, WorkspaceRestoreStatus.restored);
      // Original record paneSide stays 'left'
      expect(leftSourceRecord.paneSide, 'left');
      // Right has NO home tab, ignores isHomeActive, hydrates active tab only, updates originPane to 'right'
      expect(right.tabs.map((t) => t.id).toList(), ['from_left_1', 'from_left_2']);
      expect(right.tabs.any((t) => t.isHome), isFalse);
      expect(right.tabs.every((t) => t.originPane == 'right'), isTrue);
      expect(right.activeIndex, 0);
      expect(right.tabs[0].isHydrated, isTrue);
      expect(right.tabs[1].isHydrated, isFalse);
      // Left untouched
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_cur']);
      // Overwritten right saved into right pool
      expect(WorkspaceHistoryManager.instance.rightRecords.length, 1);
      expect(WorkspaceHistoryManager.instance.rightRecords.first.paneSession.tabs.first.id, 'r_cur');
      expect(WorkspaceHistoryManager.instance.leftRecords, isEmpty);

      // Right-sourced record restored to LEFT
      final rightSourceRecord = WorkspaceHistoryRecord(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['from_right_1', 'from_right_2'],
          activeTabId: 'from_right_2',
          activeIndex: 1,
          originPane: 'right',
        ),
      );

      final resR2L = await TabRouter.restoreWorkspaceHistory(
        rightSourceRecord,
        targetSide: 'left',
      );
      expect(resR2L, WorkspaceRestoreStatus.restored);
      expect(rightSourceRecord.paneSide, 'right');
      // Left preserves Home, updates originPane to 'left', hydrates active tab only
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'from_right_1', 'from_right_2']);
      expect(left.tabs[0].isHome, isTrue);
      expect(left.tabs[1].originPane, 'left');
      expect(left.tabs[2].originPane, 'left');
      expect(left.activeIndex, 2);
      expect(left.tabs[1].isHydrated, isFalse);
      expect(left.tabs[2].isHydrated, isTrue);
      // Right untouched
      expect(right.tabs.map((t) => t.id).toList(), ['from_left_1', 'from_left_2']);
      // Overwritten left saved into left pool
      expect(WorkspaceHistoryManager.instance.leftRecords.length, 1);
      expect(WorkspaceHistoryManager.instance.leftRecords.first.paneSession.tabs.first.id, 'l_cur');
    });

    test('17. Atomic pre-validation prevents partial restoration, auto-save pollution, and record loss on empty/home-only/throwing builds', () async {
      final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
      final leftCur = _makeCategoryTab(id: 'l_atomic_cur', title: 'Keep Me', originPane: 'left', isHydrated: true);
      final left = TabPaneController(name: 'left', initialTabs: [leftHome, leftCur])
        ..activeIndex = 1;
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      // Case A: Home-only snapshot -> emptySnapshot, no mutation, no auto-save
      final homeOnlyRec = WorkspaceHistoryRecord(
        paneSide: 'left',
        paneSession: TabPaneSessionData(
          paneName: 'left',
          activeIndex: 0,
          isHomeActive: true,
          tabs: [
            TabSessionEntry(
              id: 'left_home',
              intent: const TabIntent(type: 'home', title: 'Home'),
            ),
          ],
        ),
      );
      final resEmpty = await TabRouter.restoreWorkspaceHistory(homeOnlyRec);
      expect(resEmpty, WorkspaceRestoreStatus.emptySnapshot);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_atomic_cur']);
      expect(WorkspaceHistoryManager.instance.leftRecords, isEmpty);

      // Case B: Mid-build exception on 2nd tab -> restoreFailed, 1st temp tab disposed, workspace & history untouched
      final savedRec = WorkspaceHistoryManager.instance.recordPaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['good_1', 'boom_2']),
      )!;
      final builtTempTabs = <TabItem>[];
      final prevFactory = TabSessionManager.tabFactory;
      TabSessionManager.tabFactory = (
        intent, {
        tabId,
        snapshot,
        isRestored = false,
        hydrateImmediately = true,
        originPane,
        listCacheEntryId,
        listQueryIdentity,
      }) {
        if (tabId == 'boom_2') {
          throw StateError('Simulated build failure');
        }
        final t = TabItem(
          id: tabId ?? 'tmp',
          title: intent.title,
          intent: intent,
          originPane: originPane,
          initialWidget: const SizedBox.shrink(),
        );
        builtTempTabs.add(t);
        return t;
      };

      try {
        final resFail = await TabRouter.restoreWorkspaceHistory(savedRec);
        expect(resFail, WorkspaceRestoreStatus.restoreFailed);
        expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_atomic_cur']);
        expect(identical(left.tabs[1], leftCur), isTrue);
        expect(builtTempTabs.length, 1);
        expect(builtTempTabs.first.isClosed, isTrue);
        // Auto-save did NOT overwrite history pool; original savedRec remains intact
        expect(WorkspaceHistoryManager.instance.leftRecords.length, 1);
        expect(WorkspaceHistoryManager.instance.leftRecords.first.id, savedRec.id);
      } finally {
        TabSessionManager.tabFactory = prevFactory;
      }
    });

    testWidgets('18. Single-pane tap on right history record keeps modal open, prompts dialog, and Restoring to Left Pane succeeds while preserving paneSide', (tester) async {
      App.isInitialized = false;
      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';

      final single = TabPaneController(
        name: 'single',
        initialTabs: [
          TabItem(id: 'single_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 's_cur', title: 'Current Single', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      TabRouter.singlePaneController = single;
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;

      final rightRec = WorkspaceHistoryManager.instance.recordPaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r_src_1', 'r_src_2'],
          activeTabId: 'r_src_2',
          activeIndex: 1,
          originPane: 'right',
        ),
        savedAt: 5000,
      )!;

      single.openOverview();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 700,
              child: TabOverviewOverlay(controller: single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_header_history')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview_history_tab_workspaces')));
      await tester.pumpAndSettle();

      // Tap right record -> rightPaneUnavailable dialog appears, modal & overview stay open
      await tester.tap(find.byKey(ValueKey('workspace_history_item_${rightRec.id}')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace_restore_right_unavailable_dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('overview_history_modal')), findsOneWidget);
      expect(single.isOverviewOpen, isTrue);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 's_cur']);

      // Tap Cancel -> still open, workspace unchanged
      await tester.tap(find.byKey(const ValueKey('workspace_restore_right_unavailable_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview_history_modal')), findsOneWidget);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 's_cur']);

      // Tap again -> tap Restore to Left Pane -> restores into single pane & closes modal/overview
      await tester.tap(find.byKey(ValueKey('workspace_history_item_${rightRec.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace_restore_right_unavailable_to_left')));
      await tester.pumpAndSettle();

      expect(single.isOverviewOpen, isFalse);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 'r_src_1', 'r_src_2']);
      expect(single.tabs[1].originPane, 'left');
      expect(single.tabs[2].originPane, 'left');
      expect(single.activeIndex, 2);
      // Original record paneSide stays 'right'
      expect(WorkspaceHistoryManager.instance.rightRecords.first.id, rightRec.id);
      expect(WorkspaceHistoryManager.instance.rightRecords.first.paneSide, 'right');
    });

    testWidgets('19. Long press, secondary click & ⋯ menu support cross-pane restore, unavailable right prompt, and Convert to Bookmark preserving paneSide & cache shard', (tester) async {
      App.isInitialized = false;
      const sharedCacheId = 'stage1_hist_to_bm_cache';
      final descriptor = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'test_ws_source',
        categoryKey: 'test_ws_source',
        category: 'SciFi',
        categoryParam: null,
        rawOptions: const ['latest'],
      );
      final qid = descriptor.computeQueryIdentity();
      await tester.runAsync(() async {
        await testStore.write(ListCacheEntry(
          cacheEntryId: sharedCacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('scifi', 1, 2)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 3,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));
      });

      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_orig', title: 'L Orig', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(
        name: 'right',
        initialTabs: [_makeCategoryTab(id: 'r_orig', title: 'R Orig', originPane: 'right', isHydrated: true)],
      )..activeIndex = 0;
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final histRec = WorkspaceHistoryManager.instance.recordPaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['hist_bm_1'],
          activeIndex: 0,
          cacheIds: {'hist_bm_1': sharedCacheId},
          queryIds: {'hist_bm_1': qid},
          originPane: 'right',
        ),
        savedAt: DateTime(2026, 5, 1, 14, 30).millisecondsSinceEpoch,
      )!;

      left.openOverview();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabOverviewOverlay(controller: left),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_header_history')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview_history_tab_workspaces')));
      await tester.pumpAndSettle();

      // Long press opens menu -> Convert to Bookmark
      await tester.longPress(find.byKey(ValueKey('workspace_history_item_${histRec.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_history_to_bookmark_${histRec.id}')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace_history_to_bookmark_dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('workspace_history_to_bookmark_input')),
        'Converted Right BM',
      );
      await tester.tap(find.byKey(const ValueKey('workspace_history_to_bookmark_confirm')));
      await tester.pumpAndSettle();

      expect(WorkspaceBookmarkManager.instance.bookmarks.length, 1);
      final convertedBm = WorkspaceBookmarkManager.instance.bookmarks.first;
      expect(convertedBm.name, 'Converted Right BM');
      expect(convertedBm.paneSide, 'right');
      expect(convertedBm.paneSession.tabs.first.id, 'hist_bm_1');
      expect(convertedBm.paneSession.tabs.first.listCacheEntryId, sharedCacheId);

      // Delete original history -> bookmark remains intact
      WorkspaceHistoryManager.instance.removeRecord(histRec.id);
      expect(WorkspaceBookmarkManager.instance.bookmarks.length, 1);
      expect(WorkspaceBookmarkManager.instance.bookmarks.first.id, convertedBm.id);

      // Switch to single-pane and open right-click menu on converted bookmark -> right item shows Unavailable & clicking shows dialog
      appdata.settings['tabletDualPaneEnabled'] = false;
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;
      TabRouter.singlePaneController = left;

      await tester.tap(find.byKey(const ValueKey('overview_header_bookmarks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview_bookmarks_tab_workspaces')));
      await tester.pumpAndSettle();

      // Secondary mouse click (right-click) opens unified menu
      final itemCenter = tester.getCenter(find.byKey(ValueKey('workspace_bookmark_item_${convertedBm.id}')));
      await tester.tapAt(itemCenter, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('workspace_bookmark_restore_left_${convertedBm.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('workspace_bookmark_restore_right_${convertedBm.id}')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('workspace_bookmark_restore_right_${convertedBm.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace_restore_right_unavailable_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace_restore_right_unavailable_cancel')));
      await tester.pumpAndSettle();

      // Now restore to left pane explicitly via ⋯ menu
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_menu_${convertedBm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_restore_left_${convertedBm.id}')));
      await tester.pumpAndSettle();

      expect(left.isOverviewOpen, isFalse);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'hist_bm_1']);
      expect(left.tabs[1].originPane, 'left');
      expect(convertedBm.paneSide, 'right');

      // Deleting bookmark does NOT delete shared TabListCacheStore shard
      WorkspaceBookmarkManager.instance.removeBookmark(convertedBm.id);
      final retained = await tester.runAsync(() => testStore.read(sharedCacheId));
      expect(retained, isNotNull);
    });

    testWidgets('20. Panel-scoped History & Bookmarks modals occupy ~90% x 75-85% of their own pane in dual-pane and narrow layouts without crossing divider', (tester) async {
      App.isInitialized = false;
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(
        name: 'right',
        initialTabs: [_makeCategoryTab(id: 'r_size', title: 'R Size')],
      );
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      // Case A: Dual-pane layout (window 900x700 -> left 378x700, right 518x700)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 700,
              child: Row(
                children: [
                  SizedBox(
                    key: const ValueKey('test_left_pane'),
                    width: 378,
                    height: 700,
                    child: TabOverviewOverlay(controller: left),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    key: const ValueKey('test_right_pane'),
                    width: 518,
                    height: 700,
                    child: TabOverviewOverlay(controller: right),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open History modal in left pane & Bookmarks modal in right pane
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('test_left_pane')),
          matching: find.byKey(const ValueKey('overview_header_history')),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('test_right_pane')),
          matching: find.byKey(const ValueKey('overview_header_bookmarks')),
        ),
      );
      await tester.pumpAndSettle();

      final leftPaneRect = tester.getRect(find.byKey(const ValueKey('test_left_pane')));
      final rightPaneRect = tester.getRect(find.byKey(const ValueKey('test_right_pane')));
      final histModalRect = tester.getRect(find.byKey(const ValueKey('overview_history_modal')));
      final bmModalRect = tester.getRect(find.byKey(const ValueKey('overview_bookmarks_modal')));

      expect(histModalRect.width / leftPaneRect.width, closeTo(0.90, 0.02));
      expect(histModalRect.height / leftPaneRect.height, inInclusiveRange(0.75, 0.85));
      expect(histModalRect.left, greaterThanOrEqualTo(leftPaneRect.left));
      expect(histModalRect.right, lessThanOrEqualTo(leftPaneRect.right));

      expect(bmModalRect.width / rightPaneRect.width, closeTo(0.90, 0.02));
      expect(bmModalRect.height / rightPaneRect.height, inInclusiveRange(0.75, 0.85));
      expect(bmModalRect.left, greaterThanOrEqualTo(rightPaneRect.left));
      expect(bmModalRect.right, lessThanOrEqualTo(rightPaneRect.right));

      // Case B: Narrow phone layout (360x640) adapts cleanly without overflow
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              key: const ValueKey('test_narrow_pane'),
              width: 360,
              height: 640,
              child: TabOverviewOverlay(controller: left),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_header_history')));
      await tester.pumpAndSettle();

      final narrowPaneRect = tester.getRect(find.byKey(const ValueKey('test_narrow_pane')));
      final narrowHistRect = tester.getRect(find.byKey(const ValueKey('overview_history_modal')));
      expect(narrowHistRect.width / narrowPaneRect.width, closeTo(0.90, 0.02));
      expect(narrowHistRect.height / narrowPaneRect.height, inInclusiveRange(0.75, 0.85));
      expect(narrowHistRect.right, lessThanOrEqualTo(narrowPaneRect.right));
    });
  });
}
