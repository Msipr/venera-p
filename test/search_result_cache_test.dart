import 'dart:async';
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
import 'package:venera/network/cache.dart';
import 'package:venera/pages/search_result_page.dart';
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
      'test_search_source',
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
    tempDir = await Directory.systemTemp.createTemp('search_cache_test_');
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
    appdata.settings['autoAddLanguageFilter'] = 'none';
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
    ComicSourceManager().remove('test_search_source');
    ComicSourceManager().remove('test_cursor_source');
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

  Future<void> pumpUntil(
    WidgetTester tester,
    FutureOr<bool> Function() condition, {
    int maxTries = 50,
  }) async {
    for (int i = 0; i < maxTries; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
      await tester.pump();
      if (await condition()) {
        return;
      }
    }
  }

  Future<void> pumpFrames(WidgetTester tester, [int count = 5]) async {
    for (int i = 0; i < count; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  }

  ComicSource registerMockSearchSource({
    String key = 'test_search_source',
    String name = 'Test Search Source',
    SearchFunction? loadPage,
    SearchNextFunction? loadNext,
    List<SearchOptions>? searchOptions,
  }) {
    ComicSourceManager().remove(key);

    final defaultOptions = searchOptions ?? [
      SearchOptions(
        LinkedHashMap<String, String>.from({'latest': 'Latest', 'popular': 'Popular'}),
        'Sort',
        'select',
        'latest',
      ),
    ];

    final source = ComicSource(
      name,
      key,
      null, // account
      null, // categoryData
      null, // categoryComicsData
      null, // favoriteData
      const [], // explorePages
      SearchPageData(defaultOptions, loadPage, loadNext), // searchPageData
      null, // settings
      null, // loadComicInfo
      null, // loadComicThumbnail
      null, // loadComicPages
      null, // getImageLoadingConfig
      null, // getThumbnailLoadingConfig
      '', // filePath
      '', // url
      '1.0.0', // version
      null, // commentsLoader
      null, // sendCommentFunc
      null, // chapterCommentsLoader
      null, // sendChapterCommentFunc
      null, // likeOrUnlikeComic
      null, // voteCommentFunc
      null, // likeCommentFunc
      null, // idMatcher
      null, // translations
      null, // handleClickTagEvent
      null, // onTagSuggestionSelected
      null, // linkHandler
      false, // enableTagsSuggestions
      false, // enableTagsTranslate
      null, // starRatingFunc
      null, // archiveDownloader
    );

    ComicSourceManager().add(source);
    return source;
  }

  testWidgets('1. loadPage search source: cold start records listQueryIdentity without disk cache -> re-enter re-requests fresh data -> page 2/back works in memory', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      String resultPrefix = 'naruto_v1';
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics(resultPrefix, page, 5), subData: 5);
        },
      );

      final hostTab = TabItem(
        id: 'search_tab_1',
        title: 'naruto',
        initialWidget: const SizedBox.shrink(),
      );

      // 1. Cold start
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'naruto',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('naruto_v1 Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != null);

      expect(find.byType(ComicList), findsOneWidget);
      expect(loadCount, 1);
      expect(find.text('naruto_v1 Item p1_0'), findsOneWidget);
      expect(hostTab.listCacheEntryId, isNull);

      final originalQid = hostTab.listQueryIdentity!;
      expect(await testStore.findByQueryIdentity(originalQid), isEmpty);

      // 2. Unmount, update source results, and re-enter
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await pumpFrames(tester, 3);
      resultPrefix = 'naruto_v2';

      final reenterTab = TabItem(
        id: 'search_tab_1_reenter',
        title: 'naruto',
        listQueryIdentity: originalQid,
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: reenterTab,
              child: const SearchResultPage(
                text: 'naruto',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('naruto_v2 Item p1_0').evaluate().isNotEmpty);

      // Re-requested fresh results from source
      expect(loadCount, 2);
      expect(find.text('naruto_v2 Item p1_0'), findsOneWidget);
      expect(find.text('naruto_v1 Item p1_0'), findsNothing);
      expect(reenterTab.listCacheEntryId, isNull);
      expect(reenterTab.listQueryIdentity, originalQid);

      // 3. Load page 2, then return to page 1 in memory
      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      await comicListState.boundaryNextPage();
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('naruto_v2 Item p2_0').evaluate().isNotEmpty);
      expect(loadCount, 3);
      expect(find.text('naruto_v2 Item p2_0'), findsOneWidget);

      await comicListState.boundaryPrevPage();
      await pumpUntil(tester, () => comicListState.page == 1 && find.text('naruto_v2 Item p1_0').evaluate().isNotEmpty);
      expect(loadCount, 3);
      expect(await testStore.findByQueryIdentity(originalQid), isEmpty);
    });
  });

  testWidgets('2. loadNext cursor search source: cold start does not persist cursor -> re-enter re-requests from null cursor -> page turn & boundary lock work', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      const rawCursor = 'cursor_token_batch1_abc';
      final receivedCursors = <String?>[];

      registerMockSearchSource(
        key: 'test_cursor_source',
        name: 'Test Cursor Source',
        loadNext: (keyword, cursor, opts) async {
          loadCount++;
          receivedCursors.add(cursor);
          if (cursor == null) {
            return Res(_createTestComics(keyword, 1, 5), subData: rawCursor);
          } else if (cursor == rawCursor) {
            return Res(_createTestComics(keyword, 2, 5), subData: null);
          } else {
            return const Res.error('Unexpected cursor');
          }
        },
      );

      final hostTab = TabItem(
        id: 'cursor_tab_1',
        title: 'one piece',
        initialWidget: const SizedBox.shrink(),
      );

      // Cold start
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'one piece',
                sourceKey: 'test_cursor_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('one piece Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != null);

      expect(loadCount, 1);
      expect(receivedCursors, [null]);
      expect(hostTab.listCacheEntryId, isNull);
      final qid = hostTab.listQueryIdentity!;
      expect(await testStore.findByQueryIdentity(qid), isEmpty);

      // Re-enter
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await pumpFrames(tester, 3);

      final reenterTab = TabItem(
        id: 'cursor_tab_reenter',
        title: 'one piece',
        listQueryIdentity: qid,
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: reenterTab,
              child: const SearchResultPage(
                text: 'one piece',
                sourceKey: 'test_cursor_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('one piece Item p1_0').evaluate().isNotEmpty);
      expect(loadCount, 2);
      expect(receivedCursors, [null, null]);

      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      expect(comicListState.nextUrl, rawCursor);

      // Page turn with raw cursor
      final nextSuccess = await comicListState.boundaryNextPage();
      expect(nextSuccess, isTrue);
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('one piece Item p2_0').evaluate().isNotEmpty);

      expect(loadCount, 3);
      expect(receivedCursors, [null, null, rawCursor]);

      // Boundary lock: batch 2 returned null cursor so hasMore is false
      expect(comicListState.nextUrl, isNull);
      expect(comicListState.hasMorePages, isFalse);

      // Further boundaryNextPage call should return false and not fire network requests
      final subsequentSuccess = await comicListState.boundaryNextPage();
      expect(subsequentSuccess, isFalse);
      expect(loadCount, 3);
      expect(await testStore.findByQueryIdentity(qid), isEmpty);
    });
  });

  testWidgets('3. Keyword switch determines valid options and computes new QueryIdentity without writing disk cache', (tester) async {
    await tester.runAsync(() async {
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          return Res(_createTestComics(keyword, page, 5), subData: 5);
        },
      );

      final hostTab = TabItem(
        id: 'search_switch_tab',
        title: 'bleach',
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'bleach',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('bleach Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != null);
      final bleachQid = hostTab.listQueryIdentity!;

      // Find search bar and trigger new keyword
      final searchBar = tester.widget<SliverSearchBar>(find.byType(SliverSearchBar).first);
      searchBar.controller.onSearch?.call('dragon ball');

      await pumpUntil(tester, () => find.text('dragon ball Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != bleachQid);

      final dbQid = hostTab.listQueryIdentity!;
      expect(dbQid, isNot(equals(bleachQid)));
      expect(hostTab.listCacheEntryId, isNull);
      expect(await testStore.findByQueryIdentity(bleachQid), isEmpty);
      expect(await testStore.findByQueryIdentity(dbQid), isEmpty);
    });
  });

  testWidgets('4. OptionCompatibilityValidator degradation safely degrades obsolete options to valid defaults and requests fresh data (ignores disk cache)', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics('${keyword}_fresh', page, 5), subData: 5);
        },
      );

      // Pre-populate legacy disk cache for 'latest' (should be ignored!)
      final descriptor = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'test_search_source',
        keyword: 'hunter',
        rawOptions: const ['latest'],
        optionSchemas: [
          OptionSchema(
            index: 0,
            label: 'Sort',
            type: 'select',
            defaultValue: 'latest',
            options: const {'latest': 'Latest', 'popular': 'Popular'},
            selectedValue: 'latest',
          ),
        ],
      );
      final validQid = descriptor.computeQueryIdentity();
      const cacheId = 'valid_degraded_cache_id';

      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: validQid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('hunter_stale', 1, 5)},
        paginationState: ListPaginationState.forPageNumber(
          loadedPages: [1],
          nextPageToLoad: 2,
          maxPage: 5,
          hasMore: true,
        ),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ));

      final hostTab = TabItem(
        id: 'degrade_tab',
        title: 'hunter',
        listCacheEntryId: cacheId,
        listQueryIdentity: validQid,
        initialWidget: const SizedBox.shrink(),
      );

      // Pass an obsolete option value not in {'latest', 'popular'}
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'hunter',
                sourceKey: 'test_search_source',
                options: ['obsolete_unknown_value'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('hunter_fresh Item p1_0').evaluate().isNotEmpty);

      // Ignored stale disk cache and fetched fresh results with degraded ['latest'] option
      expect(loadCount, 1);
      expect(find.text('hunter_fresh Item p1_0'), findsOneWidget);
      expect(find.text('hunter_stale Item p1_0'), findsNothing);
      expect(hostTab.listQueryIdentity, validQid);
    });
  });

  testWidgets('5. Generation discard: delayed/slow response from superseded search query is discarded', (tester) async {
    await tester.runAsync(() async {
      final slowCompleter = Completer<Res<List<Comic>>>();

      registerMockSearchSource(
        loadPage: (keyword, page, opts) {
          if (keyword == 'slow_query') {
            return slowCompleter.future;
          }
          return Future.value(Res(_createTestComics(keyword, page, 5), subData: 5));
        },
      );

      final hostTab = TabItem(
        id: 'generation_test_tab',
        title: 'slow_query',
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'slow_query',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.byType(AppSearchBar).evaluate().isNotEmpty);

      // While slow_query is still in flight, search for fast_query
      final searchBar = tester.widget<AppSearchBar>(find.byType(AppSearchBar).first);
      searchBar.controller.onSearch?.call('fast_query');

      await pumpUntil(tester, () => find.text('fast_query Item p1_0').evaluate().isNotEmpty);

      // Now complete the stale slow_query request
      slowCompleter.complete(Res(_createTestComics('slow_query', 1, 5), subData: 5));
      await pumpFrames(tester, 5);

      // UI continues to show fast_query, stale slow_query did not pollute state
      expect(find.text('fast_query Item p1_0'), findsOneWidget);
      expect(find.text('slow_query Item p1_0'), findsNothing);
    });
  });

  testWidgets('6. Refresh button resets current tab to page 1 without clearing global NetworkCacheManager, and handles refresh failure cleanly', (tester) async {
    await tester.runAsync(() async {
      bool shouldFail = false;
      String resultPrefix = 'inuyasha_v1';
      final cachedUri = Uri.parse('https://example.com/search/inuyasha');
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          if (shouldFail) {
            return const Res.error('Simulated network failure on refresh');
          }
          return Res(_createTestComics(resultPrefix, page, 5), subData: 5);
        },
      );

      final hostTab = TabItem(
        id: 'refresh_failure_tab',
        title: 'inuyasha',
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'inuyasha',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('inuyasha_v1 Item p1_0').evaluate().isNotEmpty);

      NetworkCacheManager().setCache(
        NetworkCache(
          uri: cachedUri,
          requestHeaders: const {},
          responseHeaders: const {},
          data: 'stale',
          time: DateTime.now(),
          size: 5,
        ),
      );
      expect(NetworkCacheManager().getCache(cachedUri), isNotNull);

      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      await comicListState.boundaryNextPage();
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('inuyasha_v1 Item p2_0').evaluate().isNotEmpty);

      // Tap refresh icon in SearchBar actions
      resultPrefix = 'inuyasha_v2';
      await tester.tap(find.byIcon(Icons.refresh));
      await pumpUntil(tester, () => find.text('inuyasha_v2 Item p1_0').evaluate().isNotEmpty);
      expect(comicListState.page, 1);
      expect(NetworkCacheManager().getCache(cachedUri), isNotNull);

      // Make network fail and trigger refresh
      shouldFail = true;
      await tester.tap(find.byIcon(Icons.refresh));
      await pumpUntil(tester, () => find.byType(NetworkError).evaluate().isNotEmpty);
      expect(find.byType(NetworkError), findsOneWidget);
    });
  });

  testWidgets('7. Page turn failure retains already loaded list without full-screen error', (tester) async {
    await tester.runAsync(() async {
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          if (page == 2) {
            return const Res.error('Page 2 network timeout');
          }
          return Res(_createTestComics(keyword, page, 5), subData: 5);
        },
      );

      final hostTab = TabItem(
        id: 'page_fail_tab',
        title: 'gintama',
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'gintama',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('gintama Item p1_0').evaluate().isNotEmpty);

      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      final success = await comicListState.boundaryNextPage();
      await pumpFrames(tester, 5);

      expect(success, isFalse);
      expect(comicListState.page, 1);
      expect(find.text('gintama Item p1_0'), findsOneWidget);
      expect(find.byType(NetworkError), findsNothing);
    });
  });

  testWidgets('8. Session restoration: background search tab remains lazy, ignores stale disk cache on activation and requests fresh data', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics('${keyword}_fresh', page, 5), subData: 5);
        },
      );

      final descriptor = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'test_search_source',
        keyword: 'conan',
        rawOptions: const ['latest'],
        optionSchemas: [
          OptionSchema(
            index: 0,
            label: 'Sort',
            type: 'select',
            defaultValue: 'latest',
            options: const {'latest': 'Latest', 'popular': 'Popular'},
            selectedValue: 'latest',
          ),
        ],
      );
      final qid = descriptor.computeQueryIdentity();
      const cacheId = 'session_search_hit_cache_id';

      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('conan_stale', 1, 5)},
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
              id: 'search_bg_tab',
              intent: const TabIntent(
                type: 'search',
                title: 'Search: conan',
                sourceKey: 'test_search_source',
                params: {
                  'text': 'conan',
                  'sourceKey': 'test_search_source',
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
      expect(backgroundTab.id, 'search_bg_tab');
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

      // Background tab is lazy: no ComicList and 0 network calls
      expect(find.byType(ComicList), findsNothing);
      expect(loadCount, 0);
      expect(backgroundTab.isHydrated, isFalse);

      // User activates search tab
      controller.selectTab(1);
      controller.ensureActiveTabHydrated();
      expect(backgroundTab.isHydrated, isTrue);

      await pumpUntil(tester, () => find.text('conan_fresh Item p1_0').evaluate().isNotEmpty);

      expect(find.byType(ComicList), findsOneWidget);
      expect(find.text('conan_fresh Item p1_0'), findsOneWidget);
      expect(find.text('conan_stale Item p1_0'), findsNothing);
      expect(loadCount, 1);
    });
  });

  testWidgets('9. Closed history restoration: restoreClosedRecord ignores legacy disk cache and requests fresh data at restored page', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics('${keyword}_fresh', page, 5), subData: 5);
        },
      );

      final descriptor = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'test_search_source',
        keyword: 'berserk',
        rawOptions: const ['latest'],
        optionSchemas: [
          OptionSchema(
            index: 0,
            label: 'Sort',
            type: 'select',
            defaultValue: 'latest',
            options: const {'latest': 'Latest', 'popular': 'Popular'},
            selectedValue: 'latest',
          ),
        ],
      );
      final qid = descriptor.computeQueryIdentity();
      const cacheId = 'closed_search_hit_cache_id';

      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('berserk_stale', 1, 5)},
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
        id: 'closed_berserk_record',
        intent: const TabIntent(
          type: 'search',
          title: 'Search: berserk',
          sourceKey: 'test_search_source',
          params: {
            'text': 'berserk',
            'sourceKey': 'test_search_source',
            'options': ['latest'],
          },
        ),
        snapshot: const TabProgressSnapshot(pageIndex: 2, page: 2),
        targetPane: 'single',
        listCacheEntryId: cacheId,
        listQueryIdentity: qid,
      );
      TabClosedHistoryManager.instance.init();

      TabRouter.restoreClosedRecord(record);

      expect(controller.tabs.length, 2);
      final restoredTab = controller.tabs[1];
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

      await pumpUntil(tester, () => find.text('berserk_fresh Item p2_0').evaluate().isNotEmpty);

      expect(find.byType(ComicList), findsOneWidget);
      expect(find.text('berserk_fresh Item p2_0'), findsOneWidget);
      expect(find.text('berserk_stale Item p1_0'), findsNothing);
      expect(loadCount, 1);
    });
  });

  testWidgets('10. Bookmark restoration: openIntent ignores stale disk cache, requests fresh data; reusing existing tab preserves listQueryIdentity', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics('${keyword}_fresh', page, 5), subData: 5);
        },
      );

      final descriptor = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'test_search_source',
        keyword: 'zoro',
        rawOptions: const ['latest'],
        optionSchemas: [
          OptionSchema(
            index: 0,
            label: 'Sort',
            type: 'select',
            defaultValue: 'latest',
            options: const {'latest': 'Latest', 'popular': 'Popular'},
            selectedValue: 'latest',
          ),
        ],
      );
      final qid = descriptor.computeQueryIdentity();
      const cacheId = 'bm_search_hit_cache_id';

      await testStore.write(ListCacheEntry(
        cacheEntryId: cacheId,
        queryIdentity: qid,
        queryDescriptor: descriptor,
        pagesData: {1: _createTestComics('zoro_stale', 1, 5)},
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
        id: 'bm_zoro',
        intent: const TabIntent(
          type: 'search',
          title: 'Search: zoro',
          sourceKey: 'test_search_source',
          params: {
            'text': 'zoro',
            'sourceKey': 'test_search_source',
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
      final searchTab = controller.tabs[1];
      expect(searchTab.listQueryIdentity, qid);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: searchTab,
              child: searchTab.initialWidget,
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('zoro_fresh Item p1_0').evaluate().isNotEmpty);

      expect(find.byType(ComicList), findsOneWidget);
      expect(find.text('zoro_fresh Item p1_0'), findsOneWidget);
      expect(find.text('zoro_stale Item p1_0'), findsNothing);
      expect(loadCount, 1);

      // Re-trigger openSearch without passing queryIdentity (null)
      TabRouter.openSearch(
        text: 'zoro',
        sourceKey: 'test_search_source',
        options: const ['latest'],
      );

      // Existing TabItem is reused and its valid listQueryIdentity is NOT overwritten with null!
      expect(controller.tabs.length, 2);
      expect(controller.tabs[1].listQueryIdentity, qid);
    });
  });

  testWidgets('11. Legacy listCacheEntryId on TabItem is ignored cleanly and fresh network load succeeds without writing TabListCacheStore', (tester) async {
    await tester.runAsync(() async {
      int loadCount = 0;
      registerMockSearchSource(
        loadPage: (keyword, page, opts) async {
          loadCount++;
          return Res(_createTestComics(keyword, page, 5), subData: 5);
        },
      );

      final hostTab = TabItem(
        id: 'expired_cache_tab',
        title: 'sasuke',
        listCacheEntryId: 'non_existent_expired_cache_id',
        listQueryIdentity: 'non_existent_expired_qid',
        initialWidget: const SizedBox.shrink(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const SearchResultPage(
                text: 'sasuke',
                sourceKey: 'test_search_source',
                options: ['latest'],
              ),
            ),
          ),
        ),
      );

      await pumpUntil(tester, () => find.text('sasuke Item p1_0').evaluate().isNotEmpty);

      expect(find.byType(ComicList), findsOneWidget);
      expect(find.text('sasuke Item p1_0'), findsOneWidget);
      expect(loadCount, 1);
      expect(hostTab.listQueryIdentity, isNotNull);
      expect(hostTab.listQueryIdentity, isNot(equals('non_existent_expired_qid')));
      expect(await testStore.findByQueryIdentity(hostTab.listQueryIdentity!), isEmpty);
    });
  });
}
