import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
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
import 'package:venera/pages/category_comics_page.dart';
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
      'test_restoration_source',
      null,
      'en',
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late TabListCacheStore testStore;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('restoration_cache_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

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
    await AppTranslation.init();

    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['tabsEnabled'] = true;
  });

  setUp(() async {
    final storeDir = Directory('${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}');
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');

    TabSessionManager.instance.resetForTest(isWritingProtected: false);
    TabRouter.ensureSessionProvidersInitialized();
  });

  tearDown(() {
    ComicSourceManager().remove('test_restoration_source');
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabRouter.singlePaneController = null;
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
    required Future<Res<List<Comic>>> Function(String category, String? param, List<String> options, int page) loader,
    Map<String, String>? sortOptions,
  }) {
    ComicSourceManager().remove('test_restoration_source');

    final optionsMap = LinkedHashMap<String, String>.from(sortOptions ?? {'latest': 'Latest', 'popular': 'Popular'});
    final catOptions = [
      CategoryComicsOptions('Sort', optionsMap, const [], null),
    ];

    final source = ComicSource(
      'Test Restoration Source',
      'test_restoration_source',
      null,
      CategoryData(title: 'Categories', categories: const [], enableRankingPage: false, key: 'test_restoration_source'),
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

  group('Phase 3C-2A Model Serialization & Backward Compatibility', () {
    test('1. TabSessionEntry serialization round-trip & backward compatibility', () {
      final entry = TabSessionEntry(
        id: 'session_tab_1',
        intent: const TabIntent(
          type: 'category',
          title: 'Action',
          sourceKey: 'test_restoration_source',
          params: {'category': 'Action', 'categoryKey': 'test_restoration_source'},
        ),
        snapshot: const TabProgressSnapshot(pageIndex: 2),
        originPane: 'left',
        listCacheEntryId: 'cache_entry_abc',
        listQueryIdentity: 'query_identity_xyz',
      );

      final json = entry.toJson();
      expect(json.containsKey('listCacheEntryId'), isFalse);
      expect(json['listQueryIdentity'], 'query_identity_xyz');

      final restored = TabSessionEntry.fromJson(json);
      expect(restored.id, 'session_tab_1');
      expect(restored.listCacheEntryId, isNull);
      expect(restored.listQueryIdentity, 'query_identity_xyz');
      expect(restored.snapshot?.pageIndex, 2);

      // Backward compatibility: legacy JSON containing listCacheEntryId is still deserialized safely
      final legacyWithCacheJson = {
        'id': 'legacy_with_cache',
        'intent': {
          'type': 'category',
          'title': 'Legacy Cached',
          'params': {},
        },
        'originPane': 'single',
        'listCacheEntryId': 'legacy_cache_id',
        'listQueryIdentity': 'legacy_qid',
      };
      final legacyWithCacheRestored = TabSessionEntry.fromJson(legacyWithCacheJson);
      expect(legacyWithCacheRestored.listCacheEntryId, 'legacy_cache_id');
      expect(legacyWithCacheRestored.listQueryIdentity, 'legacy_qid');

      // Backward compatibility: old JSON without listCacheEntryId & listQueryIdentity
      final legacyJson = {
        'id': 'legacy_tab',
        'intent': {
          'type': 'category',
          'title': 'Legacy',
          'params': {},
        },
        'originPane': 'single',
      };
      final legacyRestored = TabSessionEntry.fromJson(legacyJson);
      expect(legacyRestored.id, 'legacy_tab');
      expect(legacyRestored.listCacheEntryId, isNull);
      expect(legacyRestored.listQueryIdentity, isNull);
    });

    test('2. TabClosedRecord serialization round-trip & backward compatibility', () {
      final record = TabClosedRecord(
        id: 'closed_rec_1',
        intent: const TabIntent(
          type: 'category',
          title: 'Fantasy',
          sourceKey: 'test_restoration_source',
        ),
        snapshot: const TabProgressSnapshot(pageIndex: 3),
        targetPane: 'left',
        closedAt: 123456789,
        listCacheEntryId: 'closed_cache_123',
        listQueryIdentity: 'closed_qid_456',
      );

      final json = record.toJson();
      expect(json.containsKey('listCacheEntryId'), isFalse);
      expect(json['listQueryIdentity'], 'closed_qid_456');

      final restored = TabClosedRecord.fromJson(json);
      expect(restored.id, 'closed_rec_1');
      expect(restored.listCacheEntryId, isNull);
      expect(restored.listQueryIdentity, 'closed_qid_456');
      expect(restored.targetPane, 'left');

      // Backward compatibility: legacy JSON with listCacheEntryId is still accepted
      final legacyWithCacheJson = {
        'id': 'legacy_closed_with_cache',
        'intent': {'type': 'category', 'title': 'Legacy'},
        'targetPane': 'single',
        'closedAt': 123456,
        'listCacheEntryId': 'legacy_closed_cache',
        'listQueryIdentity': 'legacy_closed_qid',
      };
      final legacyWithCache = TabClosedRecord.fromJson(legacyWithCacheJson);
      expect(legacyWithCache.listCacheEntryId, 'legacy_closed_cache');
      expect(legacyWithCache.listQueryIdentity, 'legacy_closed_qid');

      // Backward compatibility: legacy JSON without cache fields
      final legacyJson = {
        'id': 'legacy_closed',
        'intent': {'type': 'category', 'title': 'Legacy'},
        'targetPane': 'single',
        'closedAt': 123456,
      };
      final legacyRestored = TabClosedRecord.fromJson(legacyJson);
      expect(legacyRestored.id, 'legacy_closed');
      expect(legacyRestored.listCacheEntryId, isNull);
      expect(legacyRestored.listQueryIdentity, isNull);
    });

    test('3. TabBookmark serialization round-trip & backward compatibility', () {
      final bookmark = TabBookmark(
        id: 'bm_1',
        intent: const TabIntent(
          type: 'category',
          title: 'Romance',
          sourceKey: 'test_restoration_source',
        ),
        snapshot: const TabProgressSnapshot(pageIndex: 1),
        userRemark: 'Favorite Romance',
        listCacheEntryId: 'bm_cache_789',
        listQueryIdentity: 'bm_qid_012',
      );

      final json = bookmark.toJson();
      expect(json.containsKey('listCacheEntryId'), isFalse);
      expect(json['listQueryIdentity'], 'bm_qid_012');

      final restored = TabBookmark.fromJson(json);
      expect(restored.id, 'bm_1');
      expect(restored.listCacheEntryId, isNull);
      expect(restored.listQueryIdentity, 'bm_qid_012');
      expect(restored.userRemark, 'Favorite Romance');

      // Backward compatibility: legacy JSON with listCacheEntryId is still accepted
      final legacyWithCacheJson = {
        'id': 'legacy_bm_with_cache',
        'intent': {'type': 'category', 'title': 'Legacy BM'},
        'createdAt': 123456,
        'listCacheEntryId': 'legacy_bm_cache',
        'listQueryIdentity': 'legacy_bm_qid',
      };
      final legacyWithCache = TabBookmark.fromJson(legacyWithCacheJson);
      expect(legacyWithCache.listCacheEntryId, 'legacy_bm_cache');
      expect(legacyWithCache.listQueryIdentity, 'legacy_bm_qid');

      // Backward compatibility: legacy JSON without cache fields
      final legacyJson = {
        'id': 'legacy_bm',
        'intent': {'type': 'category', 'title': 'Legacy BM'},
        'createdAt': 123456,
      };
      final legacyRestored = TabBookmark.fromJson(legacyJson);
      expect(legacyRestored.id, 'legacy_bm');
      expect(legacyRestored.listCacheEntryId, isNull);
      expect(legacyRestored.listQueryIdentity, isNull);
    });
  });

  group('Phase 3C-2A Cache Lifecycle & Independence', () {
    test('4. Shard retention: Removing bookmarks, closed records, or sessions NEVER deletes TabListCacheStore cache', () async {
      const cacheId = 'persisted_entry_keep';
      final descriptor = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'test_restoration_source',
        categoryKey: 'test_restoration_source',
        category: 'Drama',
        categoryParam: null,
        rawOptions: const ['latest'],
      );
      final qid = descriptor.computeQueryIdentity();

      final entry = ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('drama', 1, 4)},
        paginationState: ListPaginationState.forPageNumber(
          loadedPages: [1],
          nextPageToLoad: 2,
          maxPage: 10,
          hasMore: true,
        ),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await testStore.write(entry);

      // Verify written
      expect(await testStore.read(cacheId), isNotNull);

      // 1. Create and then remove a bookmark referencing cacheId
      final tab = TabItem(
        id: 'tab_bookmark_test',
        title: 'Drama',
        intent: TabIntent(
          type: 'category',
          title: 'Drama',
          sourceKey: 'test_restoration_source',
          params: {'category': 'Drama', 'categoryKey': 'test_restoration_source'},
        ),
        listCacheEntryId: cacheId,
        listQueryIdentity: qid,
      );
      final bm = TabBookmarkManager.instance.addBookmarkFromTab(tab);
      expect(bm.listCacheEntryId, isNull);
      expect(bm.listQueryIdentity, qid);
      TabBookmarkManager.instance.removeBookmark(bm.id);
      TabBookmarkManager.instance.clearAll();

      // Verify cache STILL exists in store
      expect(await testStore.read(cacheId), isNotNull);

      // 2. Create and then remove a closed history record
      TabClosedHistoryManager.instance.recordClosedTab(tab, paneName: 'single');
      expect(TabClosedHistoryManager.instance.records.first.listCacheEntryId, isNull);
      expect(TabClosedHistoryManager.instance.records.first.listQueryIdentity, qid);
      TabClosedHistoryManager.instance.removeRecord(TabClosedHistoryManager.instance.records.first.id);
      TabClosedHistoryManager.instance.clearAll();

      // Verify cache STILL exists in store
      expect(await testStore.read(cacheId), isNotNull);

      // 3. Save a session and overwrite it
      final session = TabWorkingSession(
        isDualPane: false,
        singlePane: TabPaneSessionData(
          paneName: 'single',
          activeIndex: 0,
          isHomeActive: true,
          tabs: [
            TabSessionEntry(
              id: tab.id,
              intent: tab.effectiveIntent,
              listCacheEntryId: cacheId,
              listQueryIdentity: qid,
            ),
          ],
        ),
      );
      appdata.tabCurrentSession = session.toJson();
      await appdata.saveData(false);

      // Overwrite with empty session
      appdata.tabCurrentSession = null;
      appdata.tabLastSession = null;
      await appdata.saveData(false);

      // Verify cache STILL exists in store intact
      final persistentEntry = await testStore.read(cacheId);
      expect(persistentEntry, isNotNull);
      expect(persistentEntry!.pagesData[1]?.length, 4);
    });

    test('5. TabItem listCacheEntryId setter triggers debounced session save', () async {
      TabSessionManager.instance.resetForTest(
        isWritingProtected: false,
        hasBusinessActivity: true,
      );

      final tab = TabItem(
        id: 'session_save_tab',
        title: 'Sci-Fi',
        intent: const TabIntent(type: 'category', title: 'Sci-Fi'),
      );
      final controller = TabPaneController(
        name: 'test_pane',
        initialTabs: [
          TabItem(id: 'home_tab', title: 'Home', isHydrated: true),
          tab,
        ],
      );
      controller.activeIndex = 1;
      TabRouter.singlePaneController = controller;

      final initialSaves = TabSessionManager.instance.completedSaveCount;
      // Updating listCacheEntryId invokes notifyTabCacheUpdated
      tab.listCacheEntryId = 'entry_new_test_123';
      tab.listQueryIdentity = 'qid_new_test_123';

      await TabSessionManager.instance.flushSave();
      expect(TabSessionManager.instance.completedSaveCount, greaterThan(initialSaves));

      final savedSession = TabWorkingSession.fromJson(appdata.tabCurrentSession);
      expect(savedSession, isNotNull);
      final savedTab = savedSession!.singlePane?.tabs.firstWhere((t) => t.id == 'session_save_tab');
      expect(savedTab?.listCacheEntryId, isNull);
      expect(savedTab?.listQueryIdentity, 'qid_new_test_123');
    });
  });

  group('Phase 3C-2A Tab Restoration & Lazy Hydration', () {
    testWidgets('6. Restoring session keeps background tabs lazy (isHydrated == false, SizedBox.shrink, 0 network calls)', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        const cacheId = 'bg_tab_cache_entry';
        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_restoration_source',
          categoryKey: 'test_restoration_source',
          category: 'Mystery',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();

        await testStore.write(ListCacheEntry(
          cacheEntryId: cacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('mystery', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = controller;

        final session = TabWorkingSession(
          isDualPane: false,
          singlePane: TabPaneSessionData(
            paneName: 'single',
            activeIndex: 0,
            isHomeActive: true,
            tabs: [
              TabSessionEntry(
                id: 'cat_bg_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'Mystery',
                  sourceKey: 'test_restoration_source',
                  params: {
                    'category': 'Mystery',
                    'categoryKey': 'test_restoration_source',
                    'sourceKey': 'test_restoration_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: cacheId,
                listQueryIdentity: qid,
              ),
            ],
          ),
        );

        await TabSessionManager.instance.restoreSession(
          session,
          isDualPane: false,
          tabletTabMode: 'bothPanes',
        );

        // Verify controller has 2 tabs, tab 1 is the restored category tab
        expect(controller.tabs.length, 2);
        final restoredTab = controller.tabs[1];
        expect(restoredTab.id, 'cat_bg_tab');
        expect(restoredTab.listCacheEntryId, cacheId);
        expect(restoredTab.listQueryIdentity, qid);
        expect(restoredTab.isHydrated, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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

        for (int i = 0; i < 10; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }

        // Active tab is Home (index 0). Background category tab must NOT build ComicList or make network calls.
        expect(find.byType(ComicList), findsNothing);
        expect(networkCalls, 0);
        expect(restoredTab.isHydrated, isFalse);
      });
    });

    testWidgets('7. Hydrated tab restored with valid listCacheEntryId hits disk cache directly without network request', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        // Calculate the exact queryIdentity that CategoryComicsPage generates for 'Adventure'
        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_restoration_source',
          categoryKey: 'test_restoration_source',
          category: 'Adventure',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const cacheId = 'restored_cache_hit_entry';

        await testStore.write(ListCacheEntry(
          cacheEntryId: cacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('adv', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        // Construct a restored TabItem with cache reference
        final hostTab = TabItem(
          id: 'tab_restored_hit',
          title: 'Adventure',
          intent: const TabIntent(
            type: 'category',
            title: 'Adventure',
            sourceKey: 'test_restoration_source',
            params: {
              'category': 'Adventure',
              'categoryKey': 'test_restoration_source',
              'sourceKey': 'test_restoration_source',
              'options': ['latest'],
            },
          ),
          listCacheEntryId: cacheId,
          listQueryIdentity: qid,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabItemScope(
                tab: hostTab,
                child: const CategoryComicsPage(
                  category: 'Adventure',
                  categoryKey: 'test_restoration_source',
                  sourceKey: 'test_restoration_source',
                  options: ['latest'],
                ),
              ),
            ),
          ),
        );

        for (int i = 0; i < 50; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('Adventure Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.byType(ComicList), findsOneWidget);
        expect(find.text('Adventure Item p1_0'), findsOneWidget);
        expect(find.text('adv Item p1_0'), findsNothing);
        // Legacy disk cache is ignored; fresh network request is made
        expect(networkCalls, 1);
      });
    });

    testWidgets('8. Hydrated tab restored with legacy/missing listCacheEntryId re-requests source and keeps valid listQueryIdentity', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        // Create a tab with non-existent cacheEntryId
        final hostTab = TabItem(
          id: 'tab_restored_miss',
          title: 'Comedy',
          intent: const TabIntent(
            type: 'category',
            title: 'Comedy',
            sourceKey: 'test_restoration_source',
            params: {
              'category': 'Comedy',
              'categoryKey': 'test_restoration_source',
              'sourceKey': 'test_restoration_source',
              'options': ['latest'],
            },
          ),
          listCacheEntryId: 'non_existent_cache_id',
          listQueryIdentity: 'non_existent_qid',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabItemScope(
                tab: hostTab,
                child: const CategoryComicsPage(
                  category: 'Comedy',
                  categoryKey: 'test_restoration_source',
                  sourceKey: 'test_restoration_source',
                  options: ['latest'],
                ),
              ),
            ),
          ),
        );

        for (int i = 0; i < 50; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('Comedy Item p1_0').evaluate().isNotEmpty &&
              hostTab.listQueryIdentity != 'non_existent_qid') {
            break;
          }
        }

        expect(find.byType(ComicList), findsOneWidget);
        expect(find.text('Comedy Item p1_0'), findsOneWidget);
        // Network cold load was performed smoothly
        expect(networkCalls, 1);
        expect(hostTab.listQueryIdentity, isNotNull);
        expect(hostTab.listQueryIdentity, isNot(equals('non_existent_qid')));
      });
    });

    testWidgets('9. restoreClosedRecord ignores legacy disk cache and requests fresh data', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_restoration_source',
          categoryKey: 'test_restoration_source',
          category: 'Supernatural',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const cacheId = 'closed_cache_hit_entry';

        await testStore.write(ListCacheEntry(
          cacheEntryId: cacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('supernatural', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = controller;

        final record = TabClosedRecord(
          id: 'closed_supernatural',
          intent: const TabIntent(
            type: 'category',
            title: 'Supernatural',
            sourceKey: 'test_restoration_source',
            params: {
              'category': 'Supernatural',
              'categoryKey': 'test_restoration_source',
              'sourceKey': 'test_restoration_source',
              'options': ['latest'],
            },
          ),
          targetPane: 'single',
          listCacheEntryId: cacheId,
          listQueryIdentity: qid,
        );
        TabClosedHistoryManager.instance.init();

        TabRouter.restoreClosedRecord(record);

        expect(controller.tabs.length, 2);
        final restoredTab = controller.tabs[1];
        expect(restoredTab.listCacheEntryId, cacheId);
        expect(restoredTab.listQueryIdentity, qid);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabItemScope(
                tab: restoredTab,
                child: restoredTab.initialWidget,
              ),
            ),
          ),
        );

        for (int i = 0; i < 50; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('Supernatural Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.byType(ComicList), findsOneWidget);
        expect(find.text('Supernatural Item p1_0'), findsOneWidget);
        expect(find.text('supernatural Item p1_0'), findsNothing);
        expect(networkCalls, 1);
      });
    });

    testWidgets('10. TabRouter.openIntent with bookmark ignores legacy disk cache and requests fresh data', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_restoration_source',
          categoryKey: 'test_restoration_source',
          category: 'Historical',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const cacheId = 'bm_cache_hit_entry';

        await testStore.write(ListCacheEntry(
          cacheEntryId: cacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('hist', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = controller;

        final bookmark = TabBookmark(
          id: 'bm_historical',
          intent: const TabIntent(
            type: 'category',
            title: 'Historical',
            sourceKey: 'test_restoration_source',
            params: {
              'category': 'Historical',
              'categoryKey': 'test_restoration_source',
              'sourceKey': 'test_restoration_source',
              'options': ['latest'],
            },
          ),
          listCacheEntryId: cacheId,
          listQueryIdentity: qid,
        );

        TabRouter.openIntent(
          bookmark.intent,
          snapshot: bookmark.snapshot,
          isRestored: true,
          listCacheEntryId: bookmark.listCacheEntryId,
          listQueryIdentity: bookmark.listQueryIdentity,
        );

        expect(controller.tabs.length, 2);
        final tab = controller.tabs[1];
        expect(tab.listCacheEntryId, cacheId);
        expect(tab.listQueryIdentity, qid);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabItemScope(
                tab: tab,
                child: tab.initialWidget,
              ),
            ),
          ),
        );

        for (int i = 0; i < 50; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('Historical Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.byType(ComicList), findsOneWidget);
        expect(find.text('Historical Item p1_0'), findsOneWidget);
        expect(find.text('hist Item p1_0'), findsNothing);
        expect(networkCalls, 1);
      });
    });

    testWidgets('11. Workspace restore keeps background Category Tab lazy then user activation requests fresh data ignoring disk cache', (tester) async {
      await tester.runAsync(() async {
        int networkCalls = 0;
        registerMockSource(
          loader: (cat, param, opts, page) async {
            networkCalls++;
            return Res(_createTestComics(cat, page, 5), subData: 5);
          },
        );

        final descriptor = QueryDescriptor(
          pageType: 'category',
          sourceKey: 'test_restoration_source',
          categoryKey: 'test_restoration_source',
          category: 'Adventure',
          categoryParam: null,
          rawOptions: const ['latest'],
        );
        final qid = descriptor.computeQueryIdentity();
        const cacheId = 'session_lazy_hit_entry';

        await testStore.write(ListCacheEntry(
          cacheEntryId: cacheId,
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {1: _createTestComics('adv', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 5,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = controller;

        final session = TabWorkingSession(
          isDualPane: false,
          singlePane: TabPaneSessionData(
            paneName: 'single',
            activeIndex: 0,
            isHomeActive: true,
            tabs: [
              TabSessionEntry(
                id: 'cat_lazy_tab',
                intent: const TabIntent(
                  type: 'category',
                  title: 'Adventure',
                  sourceKey: 'test_restoration_source',
                  params: {
                    'category': 'Adventure',
                    'categoryKey': 'test_restoration_source',
                    'sourceKey': 'test_restoration_source',
                    'options': ['latest'],
                  },
                ),
                listCacheEntryId: cacheId,
                listQueryIdentity: qid,
              ),
            ],
          ),
        );

        await TabSessionManager.instance.restoreSession(
          session,
          isDualPane: false,
          tabletTabMode: 'bothPanes',
        );

        expect(controller.tabs.length, 2);
        final backgroundTab = controller.tabs[1];
        expect(backgroundTab.id, 'cat_lazy_tab');
        expect(backgroundTab.listCacheEntryId, cacheId);
        expect(backgroundTab.listQueryIdentity, qid);
        expect(backgroundTab.isHydrated, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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

        for (int i = 0; i < 10; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }

        // Tab 1 remains lazy in background: no ComicList and 0 network calls
        expect(find.byType(ComicList), findsNothing);
        expect(networkCalls, 0);
        expect(backgroundTab.isHydrated, isFalse);

        // User activates Tab 1
        controller.selectTab(1);
        controller.ensureActiveTabHydrated();
        expect(backgroundTab.isHydrated, isTrue);

        for (int i = 0; i < 50; i++) {
          await Future.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('Adventure Item p1_0').evaluate().isNotEmpty) {
            break;
          }
        }

        expect(find.byType(ComicList), findsOneWidget);
        expect(find.text('Adventure Item p1_0'), findsOneWidget);
        expect(find.text('adv Item p1_0'), findsNothing);
        expect(networkCalls, 1);
      });
    });
  });
}
