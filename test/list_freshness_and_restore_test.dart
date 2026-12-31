import 'dart:async';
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
import 'package:venera/foundation/storage/storage_manager.dart';
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/network/cache.dart';
import 'package:venera/pages/category_comics_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _makeComics(
  String prefix,
  int page,
  int count, {
  String sourceKey = 'fresh_test_source',
}) {
  return List.generate(count, (i) {
    return Comic(
      '$prefix Item p${page}_$i',
      'cover_p${page}_$i',
      '${prefix}_p${page}_$i',
      'Subtitle $i',
      ['tag1'],
      'Description',
      sourceKey,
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
    tempDir = await Directory.systemTemp.createTemp('freshness_restore_test_');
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
  });

  setUp(() async {
    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavEnabled'] = false;
    NetworkCacheManager().clear();
    final storeDir = Directory(
      '${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}',
    );
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');
  });

  tearDown(() {
    ComicSourceManager().remove('fresh_test_source');
    NetworkCacheManager().clear();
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

  void registerMockSource({
    Future<Res<List<Comic>>> Function(
      String category,
      String? param,
      List<String> options,
      int page,
    )? categoryLoad,
    Future<Res<List<Comic>>> Function(
      String keyword,
      int page,
      List<String> options,
    )? searchLoad,
    Future<Res<List<Comic>>> Function(
      String keyword,
      String? next,
      List<String> options,
    )? searchLoadNext,
  }) {
    ComicSourceManager().remove('fresh_test_source');
    final source = ComicSource(
      'Fresh Test Source',
      'fresh_test_source',
      null,
      const CategoryData(
        title: 'Fresh Cat',
        categories: [],
        enableRankingPage: false,
        key: 'fresh_test_source',
      ),
      CategoryComicsData(
        options: const [],
        load: categoryLoad ??
            (cat, param, opts, page) async =>
                Res(_makeComics(cat, page, 12), subData: 5),
      ),
      null,
      const [],
      SearchPageData(
        null,
        searchLoad,
        searchLoadNext,
      ),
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
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    FutureOr<bool> Function() condition, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 20));
      await tester.pump();
      if (await condition()) return;
    }
    await tester.pump();
  }

  testWidgets(
      '1. E2E freshness: source updates between visits are shown immediately for category & search',
      (tester) async {
    await tester.runAsync(() async {
      String version = 'v1_old';
      registerMockSource(
        categoryLoad: (cat, param, opts, page) async =>
            Res(_makeComics('Cat_$version', page, 5), subData: 3),
        searchLoad: (kw, page, opts) async =>
            Res(_makeComics('Search_$version', page, 5), subData: 3),
      );

      // Visit 1: Category & Search receive v1_old
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CategoryComicsPage(
              category: 'Action',
              categoryKey: 'fresh_test_source',
              sourceKey: 'fresh_test_source',
              options: ['latest'],
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Cat_v1_old Item p1_0').evaluate().isNotEmpty,
      );
      expect(find.text('Cat_v1_old Item p1_0'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SearchResultPage(
              text: 'magic',
              sourceKey: 'fresh_test_source',
              options: [],
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Search_v1_old Item p1_0').evaluate().isNotEmpty,
      );
      expect(find.text('Search_v1_old Item p1_0'), findsOneWidget);

      // Write stale disk shards simulating legacy cache on disk
      final catDesc = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'fresh_test_source',
        categoryKey: 'fresh_test_source',
        category: 'Action',
        rawOptions: const ['latest'],
      );
      await testStore.write(
        ListCacheEntry(
          cacheEntryId: 'stale_cat_shard',
          queryIdentity: catDesc.computeQueryIdentity(),
          queryDescriptor: catDesc,
          pagesData: {1: _makeComics('DiskStaleCat', 1, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            maxPage: 3,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );

      // Source updates to v2_new
      version = 'v2_new';

      // Re-open category (even with legacy listCacheEntryId attached to TabItem)
      final catTab = TabItem(
        id: 'cat_reopen',
        title: 'Action',
        listCacheEntryId: 'stale_cat_shard',
        listQueryIdentity: catDesc.computeQueryIdentity(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: catTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'fresh_test_source',
                sourceKey: 'fresh_test_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Cat_v2_new Item p1_0').evaluate().isNotEmpty,
      );
      expect(find.text('Cat_v2_new Item p1_0'), findsOneWidget);
      expect(find.text('DiskStaleCat Item p1_0'), findsNothing);
      expect(find.text('Cat_v1_old Item p1_0'), findsNothing);

      // Re-open search -> sees Search_v2_new
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SearchResultPage(
              text: 'magic',
              sourceKey: 'fresh_test_source',
              options: [],
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Search_v2_new Item p1_0').evaluate().isNotEmpty,
      );
      expect(find.text('Search_v2_new Item p1_0'), findsOneWidget);
      expect(find.text('Search_v1_old Item p1_0'), findsNothing);
    });
  });

  testWidgets(
      '2. Restoration with initialData == null: paging page+scrollOffset & continuous mode page 1+scrollOffset',
      (tester) async {
    await tester.runAsync(() async {
      final catPages = <int>[];
      final searchPages = <int>[];
      registerMockSource(
        categoryLoad: (cat, param, opts, page) async {
          catPages.add(page);
          return Res(_makeComics('Cat', page, 24), subData: 5);
        },
        searchLoad: (kw, page, opts) async {
          searchPages.add(page);
          return Res(_makeComics('Search', page, 24), subData: 5);
        },
      );

      // Paging mode Category restore at page 3, offset 240
      final catTab = TabItem(
        id: 'cat_p3',
        title: 'Action',
        progressSnapshot: const TabProgressSnapshot(
          page: 3,
          scrollOffset: 240.0,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: catTab,
                child: const CategoryComicsPage(
                  category: 'Action',
                  categoryKey: 'fresh_test_source',
                  sourceKey: 'fresh_test_source',
                  options: ['latest'],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => catPages.contains(3) && find.byType(ComicList).evaluate().isNotEmpty,
      );
      await pumpUntil(
        tester,
        () => tester.state<ComicListState>(find.byType(ComicList)).currentScrollOffset > 200.0,
      );
      await tester.pump();
      expect(catPages, [3]);
      final catState = tester.state<ComicListState>(find.byType(ComicList));
      expect(catState.page, 3);
      expect(catState.currentScrollOffset, closeTo(240.0, 2.0));

      // Paging mode integer Search restore at page 4, offset 180
      final searchTab = TabItem(
        id: 'search_p4',
        title: 'Search',
        progressSnapshot: const TabProgressSnapshot(
          page: 4,
          scrollOffset: 180.0,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: searchTab,
                child: const SearchResultPage(
                  text: 'hero',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => searchPages.contains(4) && find.byType(ComicList).evaluate().isNotEmpty,
      );
      await pumpUntil(
        tester,
        () => tester.state<ComicListState>(find.byType(ComicList)).currentScrollOffset > 150.0,
      );
      await tester.pump();
      expect(searchPages, [4]);
      final searchState = tester.state<ComicListState>(find.byType(ComicList));
      expect(searchState.page, 4);
      expect(searchState.currentScrollOffset, closeTo(180.0, 2.0));

      // Continuous mode minimal change: loads page 1 only & best-effort scrollOffset
      appdata.settings['comicListDisplayMode'] = 'continuous';
      catPages.clear();
      final contTab = TabItem(
        id: 'cat_cont',
        title: 'Action',
        progressSnapshot: const TabProgressSnapshot(
          page: 4,
          scrollOffset: 160.0,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: contTab,
                child: const CategoryComicsPage(
                  category: 'Action',
                  categoryKey: 'fresh_test_source',
                  sourceKey: 'fresh_test_source',
                  options: ['latest'],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => catPages.contains(1) && find.byType(ComicList).evaluate().isNotEmpty,
      );
      await pumpUntil(
        tester,
        () => tester.state<ComicListState>(find.byType(ComicList)).currentScrollOffset > 130.0,
      );
      await tester.pump();
      expect(catPages, [1]);
      final contState = tester.state<ComicListState>(find.byType(ComicList));
      expect(contState.currentScrollOffset, closeTo(160.0, 2.0));
    });
  });

  testWidgets(
      '3. Out-of-bounds page fallback: loadPage (subData known & unknown) and loadNext cursor',
      (tester) async {
    await tester.runAsync(() async {
      // Case A: loadPage with known maxPage = 3 when restored page = 6
      registerMockSource(
        categoryLoad: (cat, param, opts, page) async {
          if (page > 3) {
            return const Res([], subData: 3);
          }
          return Res(_makeComics('KnownMax', page, 12), subData: 3);
        },
        // Case B: loadPage with unknown maxPage (subData: null) when restored page = 6
        searchLoad: (kw, page, opts) async {
          if (page > 2) {
            return const Res([]);
          }
          return Res(_makeComics('UnknownMax', page, 12));
        },
        // Case C: loadNext cursor with only 2 pages available when restored page = 4
        searchLoadNext: (kw, next, opts) async {
          if (next == null) {
            return Res(_makeComics('CursorOOB', 1, 12), subData: 'tok2');
          }
          if (next == 'tok2') {
            return Res(_makeComics('CursorOOB', 2, 12));
          }
          return const Res([]);
        },
      );

      // A: Falls back to maxPage = 3 and discards saved scrollOffset
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: TabItem(
                  id: 'oob_known',
                  title: 'Action',
                  progressSnapshot: const TabProgressSnapshot(
                    page: 6,
                    scrollOffset: 300.0,
                  ),
                ),
                child: const CategoryComicsPage(
                  category: 'Action',
                  categoryKey: 'fresh_test_source',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('KnownMax Item p3_0').evaluate().isNotEmpty,
      );
      expect(find.text('KnownMax Item p3_0'), findsOneWidget);
      expect(find.text('Page 3 / 3'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final knownState = tester.state<ComicListState>(find.byType(ComicList));
      expect(knownState.currentScrollOffset, 0.0);

      // B: Unknown maxPage -> falls back to page 1 without infinite spinner
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: TabItem(
                  id: 'oob_unknown',
                  title: 'Search',
                  progressSnapshot: const TabProgressSnapshot(
                    page: 6,
                    scrollOffset: 250.0,
                  ),
                ),
                child: const SearchResultPage(
                  key: ValueKey('oob_unknown'),
                  text: 'test',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('UnknownMax Item p1_0').evaluate().isNotEmpty,
      );
      expect(find.text('UnknownMax Item p1_0'), findsOneWidget);
      expect(find.text('Page 1 / ?'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final unknownState = tester.state<ComicListState>(find.byType(ComicList));
      expect(unknownState.currentScrollOffset, 0.0);

      // C: Cursor source with 2 pages when restored page = 4 -> stops at page 2
      ComicSourceManager().remove('fresh_test_source');
      registerMockSource(
        searchLoadNext: (kw, next, opts) async {
          if (next == null) {
            return Res(_makeComics('CursorOOB', 1, 12), subData: 'tok2');
          }
          if (next == 'tok2') {
            return Res(_makeComics('CursorOOB', 2, 12));
          }
          return const Res([]);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: TabItem(
                  id: 'oob_cursor',
                  title: 'Cursor',
                  progressSnapshot: const TabProgressSnapshot(
                    page: 4,
                    scrollOffset: 200.0,
                  ),
                ),
                child: const SearchResultPage(
                  key: ValueKey('oob_cursor'),
                  text: 'cursor',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('CursorOOB Item p2_0').evaluate().isNotEmpty,
      );
      expect(find.text('CursorOOB Item p2_0'), findsOneWidget);
      expect(find.text('Page 2 / 2'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final cursorState = tester.state<ComicListState>(find.byType(ComicList));
      expect(cursorState.currentScrollOffset, 0.0);
    });
  });

  testWidgets(
      '4. Cursor source restore cap (defaultCursorRestoreMaxPages = 5) stops cleanly and discards scrollOffset, while manual paging stays uncapped',
      (tester) async {
    await tester.runAsync(() async {
      final seenTokens = <String?>[];
      registerMockSource(
        searchLoadNext: (kw, next, opts) async {
          seenTokens.add(next);
          final pageNum = next == null ? 1 : int.parse(next.substring(1));
          return Res(
            _makeComics('CursorCap', pageNum, 24),
            subData: 'c${pageNum + 1}',
          );
        },
      );

      final tab = TabItem(
        id: 'cursor_cap_tab',
        title: 'CursorCap',
        progressSnapshot: const TabProgressSnapshot(
          page: 8,
          scrollOffset: 300.0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: tab,
                child: const SearchResultPage(
                  text: 'cursor_cap',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );

      await pumpUntil(
        tester,
        () => find.text('CursorCap Item p5_0').evaluate().isNotEmpty,
      );
      await tester.pump();

      expect(ComicList.defaultCursorRestoreMaxPages, 5);
      expect(seenTokens, [null, 'c2', 'c3', 'c4', 'c5']);
      expect(find.text('Page 5 / ?'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final state = tester.state<ComicListState>(find.byType(ComicList));
      expect(state.currentScrollOffset, 0.0);

      // Manual in-session paging past cap (page 6+) is NOT restricted
      final turned = await state.boundaryNextPage();
      expect(turned, isTrue);
      await pumpUntil(
        tester,
        () => find.text('CursorCap Item p6_0').evaluate().isNotEmpty,
      );
      expect(seenTokens, [null, 'c2', 'c3', 'c4', 'c5', 'c6']);
      expect(find.text('Page 6 / ?'), findsOneWidget);
    });
  });

  testWidgets(
      '5. Legacy snapshots (TabSessionEntry / TabClosedRecord / TabBookmark) ignore disk cache, restore page & queryIdentity, and new toJson omits listCacheEntryId',
      (tester) async {
    await tester.runAsync(() async {
      final descriptor = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'fresh_test_source',
        categoryKey: 'fresh_test_source',
        category: 'Action',
        rawOptions: const [],
      );
      final qid = descriptor.computeQueryIdentity();
      await testStore.write(
        ListCacheEntry(
          cacheEntryId: 'legacy_shard_v1',
          queryIdentity: qid,
          queryDescriptor: descriptor,
          pagesData: {2: _makeComics('LegacyDisk', 2, 5)},
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [2],
            nextPageToLoad: 3,
            maxPage: 4,
            hasMore: true,
          ),
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );

      final legacySessionEntry = TabSessionEntry.fromJson({
        'id': 'legacy_s1',
        'intent': {
          'type': 'category',
          'title': 'Action',
          'sourceKey': 'fresh_test_source',
          'params': {
            'category': 'Action',
            'categoryKey': 'fresh_test_source',
            'sourceKey': 'fresh_test_source',
            'options': <String>[],
          },
        },
        'snapshot': {'page': 2, 'scrollOffset': 120.0},
        'originPane': 'single',
        'listCacheEntryId': 'legacy_shard_v1',
        'listQueryIdentity': qid,
      });
      expect(legacySessionEntry.listCacheEntryId, 'legacy_shard_v1');
      expect(legacySessionEntry.listQueryIdentity, qid);
      expect(legacySessionEntry.snapshot?.page, 2);
      expect(legacySessionEntry.snapshot?.scrollOffset, 120.0);

      final reSerializedSession = legacySessionEntry.toJson();
      expect(reSerializedSession.containsKey('listCacheEntryId'), isFalse);
      expect(reSerializedSession['listQueryIdentity'], qid);

      final legacyClosed = TabClosedRecord.fromJson({
        'id': 'legacy_c1',
        'intent': legacySessionEntry.intent.toJson(),
        'snapshot': {'page': 2, 'scrollOffset': 120.0},
        'targetPane': 'single',
        'closedAt': 12345,
        'listCacheEntryId': 'legacy_shard_v1',
        'listQueryIdentity': qid,
      });
      expect(legacyClosed.toJson().containsKey('listCacheEntryId'), isFalse);
      expect(legacyClosed.toJson()['listQueryIdentity'], qid);

      final legacyBookmark = TabBookmark.fromJson({
        'id': 'legacy_b1',
        'intent': legacySessionEntry.intent.toJson(),
        'snapshot': {'page': 2, 'scrollOffset': 120.0},
        'createdAt': 12345,
        'listCacheEntryId': 'legacy_shard_v1',
        'listQueryIdentity': qid,
      });
      expect(legacyBookmark.toJson().containsKey('listCacheEntryId'), isFalse);
      expect(legacyBookmark.toJson()['listQueryIdentity'], qid);

      // End-to-end: restore from legacy session entry ignores LegacyDisk and requests page 2
      final requestedPages = <int>[];
      registerMockSource(
        categoryLoad: (cat, param, opts, page) async {
          requestedPages.add(page);
          return Res(_makeComics('FreshRestored', page, 12), subData: 4);
        },
      );

      final controller = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = controller;

      final restoredTab = TabItem(
        id: legacySessionEntry.id,
        title: legacySessionEntry.intent.title,
        intent: legacySessionEntry.intent,
        progressSnapshot: legacySessionEntry.snapshot,
        listCacheEntryId: legacySessionEntry.listCacheEntryId,
        listQueryIdentity: legacySessionEntry.listQueryIdentity,
        isHydrated: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: TabItemScope(
                tab: restoredTab,
                child: const CategoryComicsPage(
                  category: 'Action',
                  categoryKey: 'fresh_test_source',
                  sourceKey: 'fresh_test_source',
                  options: [],
                ),
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('FreshRestored Item p2_0').evaluate().isNotEmpty,
      );
      expect(requestedPages, [2]);
      expect(find.text('FreshRestored Item p2_0'), findsOneWidget);
      expect(find.text('LegacyDisk Item p2_0'), findsNothing);
    });
  });

  test(
      '6. Startup cleanTabListCache(rescan: false) cleans tab_list_cache while keeping image/cover cache intact',
      () async {
    final tabCacheDir = Directory('${App.cachePath}/tab_list_cache');
    final imageCacheDir = Directory('${App.cachePath}/cache');
    tabCacheDir.createSync(recursive: true);
    imageCacheDir.createSync(recursive: true);

    final legacyShard = File('${tabCacheDir.path}/entry_old.json')
      ..writeAsStringSync('{"stale":true}');
    final protectedCover = File('${imageCacheDir.path}/cover_keep.bin')
      ..writeAsBytesSync([1, 2, 3, 4]);

    final result = await StorageManager().cleanTabListCache(rescan: false);
    expect(result.success, isTrue);
    expect(legacyShard.existsSync(), isFalse);
    expect(protectedCover.existsSync(), isTrue);
    expect(protectedCover.readAsBytesSync(), [1, 2, 3, 4]);
  });

  testWidgets(
      '7. AppBar refresh in CategoryComicsPage & SearchResultPage resets only active tab in-place to page 1 without clearing global NetworkCacheManager',
      (tester) async {
    await tester.runAsync(() async {
      String catVersion = 'old';
      String searchVersion = 'old';
      registerMockSource(
        categoryLoad: (cat, param, opts, page) async =>
            Res(_makeComics('Cat_$catVersion', page, 12), subData: 5),
        searchLoad: (kw, page, opts) async =>
            Res(_makeComics('Search_$searchVersion', page, 12), subData: 5),
      );

      final otherTab = TabItem(
        id: 'other_tab',
        title: 'Other',
        intent: const TabIntent(type: 'home', title: 'Other'),
        isHydrated: true,
        progressSnapshot: const TabProgressSnapshot(page: 4),
        initialWidget: const SizedBox.shrink(),
      );
      const catIntent = TabIntent(
        type: 'category',
        title: 'Action',
        sourceKey: 'fresh_test_source',
        params: {
          'category': 'Action',
          'categoryKey': 'fresh_test_source',
          'sourceKey': 'fresh_test_source',
          'options': ['latest'],
        },
      );
      final catTab = TabItem(
        id: 'cat_refresh_tab',
        title: 'Action',
        intent: catIntent,
        isHydrated: true,
        progressSnapshot: const TabProgressSnapshot(page: 2),
      );

      final controller = TabPaneController(
        name: 'single',
        initialTabs: [
          TabItem(id: 'home', title: 'Home', isHydrated: true),
          catTab,
          otherTab,
        ],
      );
      controller.selectTab(1);
      TabRouter.singlePaneController = controller;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: catTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'fresh_test_source',
                sourceKey: 'fresh_test_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Cat_old Item p2_0').evaluate().isNotEmpty,
      );
      expect(find.text('Page 2 / 5'), findsOneWidget);

      // Seed NetworkCacheManager and update source
      final probeUri = Uri.parse('https://example.com/category/page1');
      NetworkCacheManager().setCache(
        NetworkCache(
          uri: probeUri,
          requestHeaders: const {},
          responseHeaders: const {},
          data: 'cached',
          time: DateTime.now(),
          size: 6,
        ),
      );
      catVersion = 'new';

      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      await pumpUntil(
        tester,
        () => find.text('Cat_new Item p1_0').evaluate().isNotEmpty,
      );

      expect(NetworkCacheManager().getCache(probeUri), isNotNull);
      expect(find.text('Cat_new Item p1_0'), findsOneWidget);
      expect(find.text('Page 1 / 5'), findsOneWidget);
      expect(controller.tabs.length, 3);
      expect(identical(controller.tabs[1], catTab), isTrue);
      expect(catTab.intent, catIntent);
      expect(otherTab.progressSnapshot?.page, 4);

      // SearchResultPage in-place refresh
      const searchIntent = TabIntent(
        type: 'search_result',
        title: 'magic',
        sourceKey: 'fresh_test_source',
        params: {
          'text': 'magic',
          'sourceKey': 'fresh_test_source',
          'options': <String>[],
        },
      );
      final searchTab = TabItem(
        id: 'search_refresh_tab',
        title: 'magic',
        intent: searchIntent,
        isHydrated: true,
        progressSnapshot: const TabProgressSnapshot(page: 2),
      );
      controller.tabs[1] = searchTab;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: searchTab,
              child: const SearchResultPage(
                text: 'magic',
                sourceKey: 'fresh_test_source',
                options: [],
              ),
            ),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Search_old Item p2_0').evaluate().isNotEmpty,
      );
      expect(find.text('Page 2 / 5'), findsOneWidget);

      NetworkCacheManager().setCache(
        NetworkCache(
          uri: probeUri,
          requestHeaders: const {},
          responseHeaders: const {},
          data: 'cached',
          time: DateTime.now(),
          size: 6,
        ),
      );
      searchVersion = 'new';

      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      await pumpUntil(
        tester,
        () => find.text('Search_new Item p1_0').evaluate().isNotEmpty,
      );

      expect(NetworkCacheManager().getCache(probeUri), isNotNull);
      expect(find.text('Search_new Item p1_0'), findsOneWidget);
      expect(find.text('Page 1 / 5'), findsOneWidget);
      expect(identical(controller.tabs[1], searchTab), isTrue);
      expect(searchTab.intent, searchIntent);
      expect(otherTab.progressSnapshot?.page, 4);
    });
  });
}
