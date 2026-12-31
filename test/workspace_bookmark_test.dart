import 'dart:collection';
import 'dart:io';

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
      'test_wb_source',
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
      sourceKey: 'test_wb_source',
      params: {
        'category': title,
        'categoryKey': 'test_wb_source',
        'sourceKey': 'test_wb_source',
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
            sourceKey: 'test_wb_source',
            params: {
              'category': 'Title $id',
              'categoryKey': 'test_wb_source',
              'sourceKey': 'test_wb_source',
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
    tempDir = await Directory.systemTemp.createTemp('workspace_bookmark_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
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

    App.isInitialized = false;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;
    appdata.tabRestoreSessionOnLaunch = true;
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabsEnabled'] = true;

    TabBookmarkManager.instance.clearAll();
    TabClosedHistoryManager.instance.clearAll();
    WorkspaceHistoryManager.instance.resetForTest(clearPersisted: true);
    WorkspaceBookmarkManager.instance.resetForTest(clearPersisted: true);
    TabSessionManager.instance.resetForTest(isWritingProtected: false);
    TabRouter.ensureSessionProvidersInitialized();
  });

  tearDown(() {
    ComicSourceManager().remove('test_wb_source');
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
    ComicSourceManager().remove('test_wb_source');
    final optionsMap = LinkedHashMap<String, String>.from({
      'latest': 'Latest',
      'popular': 'Popular',
    });
    final catOptions = [
      CategoryComicsOptions('Sort', optionsMap, const [], null),
    ];

    final source = ComicSource(
      'Test WB Source',
      'test_wb_source',
      null,
      CategoryData(
        title: 'Categories',
        categories: const [],
        enableRankingPage: false,
        key: 'test_wb_source',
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

  group('Phase 2: WorkspaceBookmark Model, Naming, Independence & Limits', () {
    test('1. Default naming format uses actual save time for left and right', () {
      final tsLeft = DateTime(2026, 11, 26, 9, 5).millisecondsSinceEpoch;
      final tsRight = DateTime(2026, 1, 3, 21, 47).millisecondsSinceEpoch;

      final leftBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: WorkspaceBookmark.paneLeft,
        paneSession: _makePaneSession(paneName: 'left', tabIds: ['l1']),
        savedAt: tsLeft,
      )!;
      final rightBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: WorkspaceBookmark.paneRight,
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r1'],
          activeIndex: 0,
        ),
        savedAt: tsRight,
      )!;

      expect(leftBm.name, '左侧工作区 · 2026-11-26 09:05');
      expect(leftBm.paneSide, 'left');
      expect(leftBm.createdAt, tsLeft);
      expect(leftBm.updatedAt, tsLeft);

      expect(rightBm.name, '右侧工作区 · 2026-01-03 21:47');
      expect(rightBm.paneSide, 'right');
      expect(rightBm.createdAt, tsRight);
      expect(rightBm.updatedAt, tsRight);
    });

    test('2. Unlimited long-term storage & complete independence from history and single-tab bookmarks', () {
      final wbMgr = WorkspaceBookmarkManager.instance;
      final whMgr = WorkspaceHistoryManager.instance;

      // Save > 5 bookmarks on each side (no 5-record cap)
      for (int i = 1; i <= 8; i++) {
        wbMgr.savePaneSession(
          paneSide: 'left',
          paneSession: _makePaneSession(paneName: 'left', tabIds: ['l_$i']),
          name: 'Left BM $i',
          savedAt: 1000 + i,
        );
        wbMgr.savePaneSession(
          paneSide: 'right',
          paneSession: _makePaneSession(
            paneName: 'right',
            tabIds: ['r_$i'],
            activeIndex: 0,
          ),
          name: 'Right BM $i',
          savedAt: 2000 + i,
        );
      }

      expect(wbMgr.leftBookmarks.length, 8);
      expect(wbMgr.rightBookmarks.length, 8);
      expect(wbMgr.bookmarks.length, 16);

      // History eviction & clearing do NOT affect WorkspaceBookmarkManager
      for (int i = 1; i <= 7; i++) {
        whMgr.recordPaneSession(
          paneSide: 'left',
          paneSession: _makePaneSession(paneName: 'left', tabIds: ['h_$i']),
        );
      }
      whMgr.clearAll();
      expect(wbMgr.bookmarks.length, 16);

      // Single-tab bookmark operations do NOT affect WorkspaceBookmarkManager
      TabBookmarkManager.instance.addBookmarkFromTab(
        _makeCategoryTab(id: 'single_bm_tab', title: 'Single'),
      );
      TabBookmarkManager.instance.clearAll();
      expect(wbMgr.bookmarks.length, 16);
    });

    test('3. Rename updates only name and updatedAt without mutating paneSide or paneSession; deleting bookmark never deletes TabListCacheStore', () async {
      const cacheId = 'wb_shared_cache_shard';
      final descriptor = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'test_wb_source',
        categoryKey: 'test_wb_source',
        category: 'Action',
        categoryParam: null,
        rawOptions: const ['latest'],
      );
      final qid = descriptor.computeQueryIdentity();
      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('action', 1, 3)},
        paginationState: ListPaginationState.forPageNumber(
          loadedPages: [1],
          nextPageToLoad: 2,
          maxPage: 5,
          hasMore: true,
        ),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));

      final mgr = WorkspaceBookmarkManager.instance;
      final bm = mgr.savePaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r_1', 'r_2'],
          activeTabId: 'r_2',
          activeIndex: 1,
          snapshots: {'r_2': const TabProgressSnapshot(ep: 4, page: 11)},
          cacheIds: {'r_1': cacheId},
          queryIds: {'r_1': qid},
        ),
        name: 'Initial Right',
        savedAt: 5000,
      )!;

      // Blank rename is rejected
      expect(mgr.renameBookmark(bm.id, '   '), isFalse);
      expect(mgr.bookmarks.first.name, 'Initial Right');

      // Valid rename preserves paneSide, createdAt, and full paneSession
      expect(mgr.renameBookmark(bm.id, 'Renamed Right', updatedAt: 9000), isTrue);
      final renamed = mgr.bookmarks.first;
      expect(renamed.id, bm.id);
      expect(renamed.name, 'Renamed Right');
      expect(renamed.createdAt, 5000);
      expect(renamed.updatedAt, 9000);
      expect(renamed.paneSide, 'right');
      expect(renamed.paneSession.activeTabId, 'r_2');
      expect(renamed.paneSession.tabs.map((t) => t.id).toList(), ['r_1', 'r_2']);
      expect(renamed.paneSession.tabs[1].snapshot?.ep, 4);
      expect(renamed.paneSession.tabs[1].snapshot?.page, 11);
      expect(renamed.paneSession.tabs[0].listQueryIdentity, qid);
      // Serialized JSON no longer persists listCacheEntryId, while keeping listQueryIdentity
      final serializedTabs = (renamed.toJson()['paneSession']
          as Map<String, dynamic>)['tabs'] as List<dynamic>;
      final firstSerializedTab = serializedTabs[0] as Map<String, dynamic>;
      expect(firstSerializedTab.containsKey('listCacheEntryId'), isFalse);
      expect(firstSerializedTab['listQueryIdentity'], qid);

      // Removing bookmark NEVER deletes TabListCacheStore shard
      mgr.removeBookmark(bm.id);
      expect(mgr.bookmarks, isEmpty);
      final cached = await testStore.read(cacheId);
      expect(cached, isNotNull);
      expect(cached!.pagesData[1]?.length, 3);
    });

    test('4. Pane ownership stays locked across layout mode changes & legacy JSON compatibility', () {
      final bm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(paneName: 'right', tabIds: ['r_locked']),
        name: 'Locked Right',
        savedAt: 7000,
      )!;

      // Switch to single pane / listPaneOnly -> locked right ownership remains 'right'
      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      WorkspaceBookmarkManager.instance.resetForTest(clearPersisted: false);
      WorkspaceBookmarkManager.instance.init();
      expect(WorkspaceBookmarkManager.instance.bookmarks.first.id, bm.id);
      expect(WorkspaceBookmarkManager.instance.bookmarks.first.paneSide, 'right');

      // Legacy / partial JSON parsing
      final legacyJson = <String, dynamic>{
        'paneSession': {
          'paneName': 'right',
          'activeIndex': 0,
          'tabs': [
            {
              'id': 'legacy_tab',
              'intent': {'type': 'comic', 'title': 'Legacy Comic'},
            },
          ],
        },
      };
      final parsedLegacy = WorkspaceBookmark.fromJson(legacyJson);
      expect(parsedLegacy, isNotNull);
      expect(parsedLegacy!.paneSide, 'right');
      expect(parsedLegacy.name, startsWith('右侧工作区 · '));
      expect(parsedLegacy.paneSession.tabs.length, 1);

      // Unsupported future version rejected safely
      final futureJson = <String, dynamic>{
        'version': 999,
        'paneSide': 'left',
        'paneSession': _makePaneSession(paneName: 'left', tabIds: ['x']).toJson(),
      };
      expect(WorkspaceBookmark.fromJson(futureJson), isNull);
    });
  });

  group('Phase 2: Ownership Enforcement, Single-Side Restore & Lazy Cache Fallback', () {
    test('5. Right bookmark is blocked in single-pane and listPaneOnly modes and NEVER injected into left/single pane', () async {
      final rightBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r_bm_1', 'r_bm_2'],
          activeIndex: 0,
        ),
        name: 'Right Only',
      )!;

      // Case A: Single-pane mode (no right pane)
      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      final singleHome = TabItem(id: 'single_home', title: 'Home', isHydrated: true);
      final singleTab = _makeCategoryTab(id: 's_cur', title: 'Single Cur', isHydrated: true);
      final single = TabPaneController(name: 'single', initialTabs: [singleHome, singleTab])
        ..activeIndex = 1;
      TabRouter.singlePaneController = single;
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;

      expect(TabSessionManager.instance.isRightPaneAvailable, isFalse);
      final singleRes = await TabRouter.restoreWorkspaceBookmark(rightBm);
      expect(singleRes, WorkspaceBookmarkRestoreStatus.rightPaneUnavailable);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 's_cur']);

      // Case B: Dual-pane hardware with tabletTabMode == 'listPaneOnly'
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_cur', title: 'Left Cur', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      expect(TabSessionManager.instance.isRightPaneAvailable, isFalse);
      final listOnlyRes = await TabRouter.restoreWorkspaceBookmark(rightBm);
      expect(listOnlyRes, WorkspaceBookmarkRestoreStatus.rightPaneUnavailable);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_cur']);
      expect(right.tabs, isEmpty);
    });

    test('6. Restoring left/right bookmark replaces only target side, preserves other side, and auto-saves overwritten pane', () async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_cur', title: 'Left Cur', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(
        name: 'right',
        initialTabs: [
          _makeCategoryTab(
            id: 'r_cur',
            title: 'Right Cur',
            originPane: 'right',
            snapshot: const TabProgressSnapshot(ep: 2, page: 6),
            isHydrated: true,
          ),
        ],
      )..activeIndex = 0;
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final leftBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(
          paneName: 'left',
          tabIds: ['l_bm_1', 'l_bm_2'],
          activeTabId: 'l_bm_2',
          activeIndex: 2,
        ),
        name: 'Left BM',
      )!;
      final rightBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['r_bm_1', 'r_bm_2'],
          activeTabId: 'r_bm_1',
          activeIndex: 0,
        ),
        name: 'Right BM',
      )!;

      // Restore left bookmark -> right untouched, old left saved to WorkspaceHistoryManager
      final resLeft = await TabRouter.restoreWorkspaceBookmark(leftBm);
      expect(resLeft, WorkspaceBookmarkRestoreStatus.restored);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_bm_1', 'l_bm_2']);
      expect(left.activeIndex, 2);
      expect(left.tabs[1].isHydrated, isFalse);
      expect(left.tabs[2].isHydrated, isTrue);
      expect(right.tabs.map((t) => t.id).toList(), ['r_cur']);
      expect(WorkspaceHistoryManager.instance.leftRecords.length, 1);
      expect(
        WorkspaceHistoryManager.instance.leftRecords.first.paneSession.tabs.map((t) => t.id).toList(),
        ['l_cur'],
      );

      // Restore right bookmark -> left untouched, old right saved to WorkspaceHistoryManager
      final resRight = await TabRouter.restoreWorkspaceBookmark(rightBm);
      expect(resRight, WorkspaceBookmarkRestoreStatus.restored);
      expect(right.tabs.map((t) => t.id).toList(), ['r_bm_1', 'r_bm_2']);
      expect(right.activeIndex, 0);
      expect(right.tabs[0].isHydrated, isTrue);
      expect(right.tabs[1].isHydrated, isFalse);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_bm_1', 'l_bm_2']);
      expect(WorkspaceHistoryManager.instance.rightRecords.length, 1);
      expect(
        WorkspaceHistoryManager.instance.rightRecords.first.paneSession.tabs.map((t) => t.id).toList(),
        ['r_cur'],
      );
    });

    testWidgets('7. Restoring bookmark keeps background tabs lazy, ignores legacy disk cache, and requests fresh data', (tester) async {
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
          sourceKey: 'test_wb_source',
          categoryKey: 'test_wb_source',
          category: 'CachedWB',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const validCacheId = 'wb_valid_cache_entry';

        await testStore.write(ListCacheEntry(
          cacheEntryId: validCacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('cached_wb', 1, 4)},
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

        final bm = WorkspaceBookmarkManager.instance.savePaneSession(
          paneSide: 'left',
          paneSession: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 1,
            activeTabId: 'wb_cached_tab',
            isHomeActive: false,
            tabs: [
              TabSessionEntry(
                id: 'wb_cached_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'CachedWB',
                  sourceKey: 'test_wb_source',
                  params: {
                    'category': 'CachedWB',
                    'categoryKey': 'test_wb_source',
                    'sourceKey': 'test_wb_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: validCacheId,
                listQueryIdentity: qid,
              ),
              TabSessionEntry(
                id: 'wb_missing_cache_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'ColdWB',
                  sourceKey: 'test_wb_source',
                  params: {
                    'category': 'ColdWB',
                    'categoryKey': 'test_wb_source',
                    'sourceKey': 'test_wb_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: 'missing_wb_cache_999',
                listQueryIdentity: 'missing_wb_qid_999',
              ),
            ],
          ),
          name: 'Cache Test BM',
        )!;

        await TabRouter.restoreWorkspaceBookmark(bm);
        expect(left.tabs[1].isHydrated, isTrue);
        expect(left.tabs[2].isHydrated, isFalse);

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
          if (find.text('cold_CachedWB Item p1_0').evaluate().isNotEmpty) break;
        }

        expect(find.text('cold_CachedWB Item p1_0'), findsOneWidget);
        expect(find.text('cached_wb Item p1_0'), findsNothing);
        expect(left.tabs[2].isHydrated, isFalse);
        expect(networkCalls, 1);

        left.selectTab(2);
        for (int i = 0; i < 40; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('cold_ColdWB Item p1_0').evaluate().isNotEmpty) break;
        }
        expect(find.text('cold_ColdWB Item p1_0'), findsOneWidget);
        expect(networkCalls, 2);
      });
    });
  });

  group('Phase 2: Bookmarks Modal UI Workflows', () {
    testWidgets('8. Empty pane save is safely intercepted with notice without opening save dialog', (tester) async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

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

      await tester.tap(find.byKey(const ValueKey('overview_header_bookmarks')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_bookmarks_save_workspace')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace_bookmark_save_dialog')), findsNothing);
      expect(WorkspaceBookmarkManager.instance.bookmarks, isEmpty);
      expect(find.text('No business tabs to bookmark in this pane'), findsOneWidget);
    });

    testWidgets('9. Save dialog pre-fills default name, supports custom name, rename & delete confirmation via more menu', (tester) async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'ui_bm_l1', title: 'Action Tabs', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(
        name: 'right',
        initialTabs: [
          _makeCategoryTab(id: 'ui_bm_r1', title: 'Reader Tabs', originPane: 'right', isHydrated: true),
        ],
      )..activeIndex = 0;
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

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

      await tester.tap(find.byKey(const ValueKey('overview_header_bookmarks')));
      await tester.pumpAndSettle();

      // Open save dialog and verify default name format
      await tester.tap(find.byKey(const ValueKey('overview_bookmarks_save_workspace')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace_bookmark_save_dialog')), findsOneWidget);
      final inputField = tester.widget<TextField>(
        find.byKey(const ValueKey('workspace_bookmark_name_input')),
      );
      expect(
        RegExp(r'^左侧工作区 · \d{4}-\d{2}-\d{2} \d{2}:\d{2}$').hasMatch(
          inputField.controller!.text,
        ),
        isTrue,
      );

      // Edit to custom name and save
      await tester.enterText(
        find.byKey(const ValueKey('workspace_bookmark_name_input')),
        'My Study Left',
      );
      await tester.tap(find.byKey(const ValueKey('workspace_bookmark_save_confirm')));
      await tester.pumpAndSettle();

      expect(WorkspaceBookmarkManager.instance.leftBookmarks.length, 1);
      final bm = WorkspaceBookmarkManager.instance.leftBookmarks.first;
      expect(bm.name, 'My Study Left');
      expect(find.text('My Study Left'), findsOneWidget);
      expect(find.textContaining('Action Tabs'), findsWidgets);

      // Open ⋯ menu -> Rename
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_menu_${bm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_rename_${bm.id}')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('workspace_bookmark_rename_input')),
        'Renamed Study Left',
      );
      await tester.tap(find.byKey(const ValueKey('workspace_bookmark_rename_confirm')));
      await tester.pumpAndSettle();

      expect(WorkspaceBookmarkManager.instance.leftBookmarks.first.name, 'Renamed Study Left');
      expect(WorkspaceBookmarkManager.instance.leftBookmarks.first.paneSide, 'left');
      expect(find.text('Renamed Study Left'), findsOneWidget);

      // Open ⋯ menu -> Delete -> Cancel first (must stay)
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_menu_${bm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_delete_${bm.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace_bookmark_delete_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace_bookmark_delete_cancel')));
      await tester.pumpAndSettle();
      expect(WorkspaceBookmarkManager.instance.leftBookmarks.length, 1);

      // Open ⋯ menu -> Delete -> Confirm
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_menu_${bm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_delete_${bm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace_bookmark_delete_confirm')));
      await tester.pumpAndSettle();

      expect(WorkspaceBookmarkManager.instance.leftBookmarks, isEmpty);
    });

    testWidgets('10. Right bookmark appears unavailable in single-pane UI; tapping keeps modal open and offers Restore to Left Pane without mutating bookmark paneSide', (tester) async {
      final rightBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'right',
        paneSession: _makePaneSession(
          paneName: 'right',
          tabIds: ['ui_right_only'],
          activeIndex: 0,
        ),
        name: 'Saved Right Workspace',
      )!;

      // Single-pane mode
      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      final single = TabPaneController(
        name: 'single',
        initialTabs: [
          TabItem(id: 'single_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 's_keep', title: 'Keep Single', isHydrated: true),
        ],
      )..activeIndex = 1;
      TabRouter.singlePaneController = single;
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;

      single.openOverview();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabOverviewOverlay(controller: single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_header_bookmarks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('overview_bookmarks_tab_workspaces')));
      await tester.pumpAndSettle();

      expect(find.text('Saved Right Workspace'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('workspace_bookmark_item_${rightBm.id}')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('workspace_restore_right_unavailable_dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('overview_bookmarks_modal')), findsOneWidget);
      expect(single.isOverviewOpen, isTrue);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 's_keep']);

      // Cancel keeps modal & workspace intact
      await tester.tap(find.byKey(const ValueKey('workspace_restore_right_unavailable_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview_bookmarks_modal')), findsOneWidget);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 's_keep']);

      // Tap again and choose Restore to Left Pane -> restores to main pane, preserves bookmark.paneSide == 'right'
      await tester.tap(find.byKey(ValueKey('workspace_bookmark_item_${rightBm.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace_restore_right_unavailable_to_left')));
      await tester.pumpAndSettle();

      expect(single.isOverviewOpen, isFalse);
      expect(single.tabs.map((t) => t.id).toList(), ['single_home', 'ui_right_only']);
      expect(single.tabs[1].originPane, 'left');
      expect(WorkspaceBookmarkManager.instance.bookmarks.first.paneSide, 'right');
    });

    test('11. Cross-pane bookmark restore Left<->Right and atomic pre-validation rollback', () async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [
          TabItem(id: 'left_home', title: 'Home', isHydrated: true),
          _makeCategoryTab(id: 'l_bm_cur', title: 'L Cur', originPane: 'left', isHydrated: true),
        ],
      )..activeIndex = 1;
      final right = TabPaneController(
        name: 'right',
        initialTabs: [
          _makeCategoryTab(id: 'r_bm_cur', title: 'R Cur', originPane: 'right', isHydrated: true),
        ],
      )..activeIndex = 0;
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final leftBm = WorkspaceBookmarkManager.instance.savePaneSession(
        paneSide: 'left',
        paneSession: _makePaneSession(
          paneName: 'left',
          tabIds: ['bm_l2r_1', 'bm_l2r_2'],
          activeTabId: 'bm_l2r_2',
          activeIndex: 2,
          originPane: 'left',
        ),
        name: 'BM Left',
      )!;

      final resL2R = await TabRouter.restoreWorkspaceBookmark(leftBm, targetSide: 'right');
      expect(resL2R, WorkspaceRestoreStatus.restored);
      expect(leftBm.paneSide, 'left');
      expect(right.tabs.map((t) => t.id).toList(), ['bm_l2r_1', 'bm_l2r_2']);
      expect(right.tabs.every((t) => t.originPane == 'right'), isTrue);
      expect(right.activeIndex, 1);
      expect(right.tabs[0].isHydrated, isFalse);
      expect(right.tabs[1].isHydrated, isTrue);
      expect(left.tabs.map((t) => t.id).toList(), ['left_home', 'l_bm_cur']);
      expect(WorkspaceHistoryManager.instance.rightRecords.length, 1);
      expect(WorkspaceHistoryManager.instance.rightRecords.first.paneSession.tabs.first.id, 'r_bm_cur');

      // Atomic failure on empty/invalid build leaves right pane untouched
      final badBm = WorkspaceBookmark(
        paneSide: 'right',
        paneSession: _makePaneSession(paneName: 'right', tabIds: ['ok_tab', '']),
      );
      final badRes = await TabRouter.restoreWorkspaceBookmark(badBm);
      expect(badRes, WorkspaceRestoreStatus.restoreFailed);
      expect(right.tabs.map((t) => t.id).toList(), ['bm_l2r_1', 'bm_l2r_2']);
    });
  });
}
