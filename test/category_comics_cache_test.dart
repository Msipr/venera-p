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
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/network/cache.dart';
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
      'test_cat_source',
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
    tempDir = await Directory.systemTemp.createTemp('cat_cache_test_');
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
  });

  setUp(() async {
    final storeDir = Directory('${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}');
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');
  });

  tearDown(() {
    ComicSourceManager().remove('test_cat_source');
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
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      await Future.delayed(const Duration(milliseconds: 25));
      await tester.pump();
      if (await condition()) {
        return;
      }
    }
    throw TimeoutException('Timed out waiting for condition');
  }

  Future<void> pumpFrames(WidgetTester tester, [int count = 5]) async {
    for (int i = 0; i < count; i++) {
      await Future.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  }

  ComicSource registerMockSource({
    required Future<Res<List<Comic>>> Function(String category, String? param, List<String> options, int page) loader,
    Map<String, String>? sortOptions,
  }) {
    ComicSourceManager().remove('test_cat_source');

    final optionsMap = LinkedHashMap<String, String>.from(sortOptions ?? {'latest': 'Latest', 'popular': 'Popular'});
    final catOptions = [
      CategoryComicsOptions('Sort', optionsMap, const [], null),
    ];

    final source = ComicSource(
      'Test Cat Source',
      'test_cat_source',
      null,
      CategoryData(title: 'Categories', categories: const [], enableRankingPage: false, key: 'test_cat_source'),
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

  testWidgets('1. Cold start loads page 1, records listQueryIdentity, and does NOT persist list data to TabListCacheStore', (tester) async {
    int loadCount = 0;
    registerMockSource(
      loader: (cat, param, opts, page) async {
        loadCount++;
        return Res(_createTestComics('cat', page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_1',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );

      for (int i = 0; i < 50; i++) {
        await Future.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (find.text('cat Item p1_0').evaluate().isNotEmpty &&
            hostTab.listQueryIdentity != null) {
          break;
        }
      }

      // Now ComicList should be mounted and loaded page 1
      expect(find.byType(ComicList), findsOneWidget);
      expect(loadCount, 1);
      expect(find.text('cat Item p1_0'), findsOneWidget);

      // Verify TabItem received listQueryIdentity for navigation restoration,
      // and NO listCacheEntryId or disk shard was created
      expect(hostTab.listQueryIdentity, isNotNull);
      expect(hostTab.listCacheEntryId, isNull);
      final summaries =
          await testStore.findByQueryIdentity(hostTab.listQueryIdentity!);
      expect(summaries, isEmpty);
    });
  });

  testWidgets('2. Re-entering category re-requests source and displays updated comics without reading disk cache', (tester) async {
    int loadCount = 0;
    String prefix = 'old_cat';
    registerMockSource(
      loader: (cat, param, opts, page) async {
        loadCount++;
        return Res(_createTestComics(prefix, page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_2',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      // First visit: gets old comics
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('old_cat Item p1_0').evaluate().isNotEmpty);
      expect(loadCount, 1);
      expect(hostTab.listQueryIdentity, isNotNull);

      // Unmount page (simulate tab/page destruction) and source updates its list
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await pumpFrames(tester, 3);
      prefix = 'new_cat';

      // Second visit: mount again with the same hostTab
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('new_cat Item p1_0').evaluate().isNotEmpty);

      // Must re-request page 1 and display fresh comics
      expect(find.byType(ComicList), findsOneWidget);
      expect(find.text('new_cat Item p1_0'), findsOneWidget);
      expect(find.text('old_cat Item p1_0'), findsNothing);
      expect(loadCount, 2);
      expect(hostTab.listCacheEntryId, isNull);
    });
  });

  testWidgets('3. Loading next page and returning to previous page uses in-memory ComicList cache without writing disk cache', (tester) async {
    int loadCount = 0;
    registerMockSource(
      loader: (cat, param, opts, page) async {
        loadCount++;
        return Res(_createTestComics('cat', page, 5), subData: 3);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_3',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('cat Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != null);
      expect(loadCount, 1);

      // Navigate to page 2 via ComicListState
      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      await comicListState.boundaryNextPage();
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('cat Item p2_0').evaluate().isNotEmpty);

      expect(loadCount, 2);
      expect(comicListState.page, 2);
      expect(find.text('cat Item p2_0'), findsOneWidget);

      // Return to page 1 from in-memory cache without another network request
      await comicListState.boundaryPrevPage();
      await pumpUntil(tester, () => comicListState.page == 1 && find.text('cat Item p1_0').evaluate().isNotEmpty);
      expect(loadCount, 2);

      // Verify nothing written to TabListCacheStore
      expect(hostTab.listCacheEntryId, isNull);
      final summaries =
          await testStore.findByQueryIdentity(hostTab.listQueryIdentity!);
      expect(summaries, isEmpty);
    });
  });

  testWidgets('4. Switching category option switches QueryIdentity and loads new option fresh without disk cache', (tester) async {
    registerMockSource(
      loader: (cat, param, opts, page) async {
        final opt = opts.firstOrNull ?? 'latest';
        return Res(_createTestComics(opt, page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_4',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('latest Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != null);

      final latestQid = hostTab.listQueryIdentity!;

      // Tap 'Popular' option chip
      await tester.tap(find.text('Popular'));
      await pumpUntil(tester, () => find.text('popular Item p1_0').evaluate().isNotEmpty && hostTab.listQueryIdentity != latestQid);

      // Verify now showing 'popular' items, not 'latest'
      expect(find.text('popular Item p1_0'), findsOneWidget);
      expect(find.text('latest Item p1_0'), findsNothing);

      // Verify QueryIdentity updated and NO disk cache written
      final popularQid = hostTab.listQueryIdentity!;
      expect(popularQid, isNot(equals(latestQid)));
      expect(hostTab.listCacheEntryId, isNull);
      expect(await testStore.findByQueryIdentity(latestQid), isEmpty);
      expect(await testStore.findByQueryIdentity(popularQid), isEmpty);
    });
  });

  testWidgets('5. Stale in-flight request is discarded by generation check and does not pollute state', (tester) async {
    final completer1 = Completer<Res<List<Comic>>>();

    registerMockSource(
      loader: (cat, param, opts, page) {
        if (page == 1 && opts.first == 'latest') {
          return completer1.future;
        }
        return Future.value(Res(_createTestComics('popular', page, 5), subData: 5));
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_5',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      // Wait until 'Popular' chip is rendered
      await pumpUntil(tester, () => find.text('Popular').evaluate().isNotEmpty);

      // While page 1 ('latest') is still awaiting, switch to 'Popular'
      await tester.tap(find.text('Popular'));
      await pumpUntil(tester, () => find.text('popular Item p1_0').evaluate().isNotEmpty);

      // Now resolve the stale request from 'latest'
      completer1.complete(Res(_createTestComics('stale_latest', 1, 5), subData: 5));
      await pumpFrames(tester, 5);

      // Verify stale response did NOT overwrite current list
      expect(find.text('popular Item p1_0'), findsOneWidget);
      expect(find.text('stale_latest Item p1_0'), findsNothing);
    });
  });

  testWidgets('6. AppBar refresh button resets current tab to page 1 without clearing global NetworkCacheManager, and handles failure cleanly', (tester) async {
    bool shouldFail = false;
    String prefix = 'v1';
    final cachedUri = Uri.parse('https://example.com/category/action');
    registerMockSource(
      loader: (cat, param, opts, page) async {
        if (shouldFail) {
          return const Res.error('Simulated network error');
        }
        return Res(_createTestComics(prefix, page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_6',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('v1 Item p1_0').evaluate().isNotEmpty);

      // Seed NetworkCacheManager and flip to page 2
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
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('v1 Item p2_0').evaluate().isNotEmpty);

      // Tap AppBar refresh button with updated source data
      prefix = 'v2';
      await tester.tap(find.byIcon(Icons.refresh));
      await pumpUntil(tester, () => find.text('v2 Item p1_0').evaluate().isNotEmpty);
      expect(comicListState.page, 1);
      // Unrelated NetworkCacheManager entries for other requests remain intact
      expect(NetworkCacheManager().getCache(cachedUri), isNotNull);

      // Now make network fail and trigger refresh via AppBar button
      shouldFail = true;
      await tester.tap(find.byIcon(Icons.refresh));
      await pumpUntil(tester, () => find.byType(NetworkError).evaluate().isNotEmpty);
      expect(find.byType(NetworkError), findsOneWidget);
    });
  });

  testWidgets('7. Subsequent page failure retains already-loaded list without full-screen error', (tester) async {
    registerMockSource(
      loader: (cat, param, opts, page) async {
        if (page == 2) {
          return const Res.error('Page 2 failed');
        }
        return Res(_createTestComics('cat', page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_7',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('cat Item p1_0').evaluate().isNotEmpty);

      // Flip to page 2 (fails)
      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      final success = await comicListState.boundaryNextPage();
      await pumpFrames(tester, 5);

      expect(success, isFalse);
      // Page 1 is still rendered and NOT replaced by full-screen NetworkError
      expect(comicListState.page, 1);
      expect(find.text('cat Item p1_0'), findsOneWidget);
      expect(find.byType(NetworkError), findsNothing);
    });
  });

  testWidgets('8. Snapshot page and scroll offset restore correctly on re-entry without initialData by re-requesting target page', (tester) async {
    final requestedPages = <int>[];
    String prefix = 'v1';
    registerMockSource(
      loader: (cat, param, opts, page) async {
        requestedPages.add(page);
        return Res(_createTestComics(prefix, page, 30), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_8',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      // First visit: load page 1 and page 2, then scroll down
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.text('v1 Item p1_0').evaluate().isNotEmpty);

      final comicListState = tester.state<ComicListState>(find.byType(ComicList));
      await comicListState.boundaryNextPage();
      await pumpUntil(tester, () => comicListState.page == 2 && find.text('v1 Item p2_0').evaluate().isNotEmpty);
      expect(comicListState.page, 2);

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ComicList), matching: find.byType(Scrollable)).first,
      );
      scrollable.position.jumpTo(180.0);
      await pumpFrames(tester, 2);

      // Trigger snapshot capture (simulating tab switch or session save)
      hostTab.captureLatestSnapshot();
      expect(hostTab.progressSnapshot?.pageIndex, 2);
      expect(hostTab.progressSnapshot?.scrollOffset, closeTo(180.0, 1.0));

      // Unmount and update source data
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await pumpFrames(tester, 3);
      prefix = 'v2';
      requestedPages.clear();

      // Re-mount: verify it directly requests page 2 from source and restores scrollOffset
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.byType(ComicList).evaluate().isNotEmpty && find.text('v2 Item p2_0').evaluate().isNotEmpty);
      await pumpFrames(tester, 3);

      final restoredListState = tester.state<ComicListState>(find.byType(ComicList));
      expect(restoredListState.page, 2);
      expect(requestedPages, [2]);
      expect(find.text('v2 Item p2_0'), findsOneWidget);
      expect(restoredListState.currentScrollOffset, closeTo(180.0, 1.0));
    });
  });

  testWidgets('9. Unregister snapshot capture cleans up callback on dispose', (tester) async {
    registerMockSource(
      loader: (cat, param, opts, page) async {
        return Res(_createTestComics('cat', page, 5), subData: 5);
      },
    );

    final hostTab = TabItem(
      id: 'tab_test_9',
      title: 'Action',
      initialWidget: const SizedBox.shrink(),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabItemScope(
              tab: hostTab,
              child: const CategoryComicsPage(
                category: 'Action',
                categoryKey: 'test_cat_source',
                sourceKey: 'test_cat_source',
              ),
            ),
          ),
        ),
      );
      await pumpUntil(tester, () => find.byType(ComicList).evaluate().isNotEmpty);

      // Verify snapshot capture callback is registered
      final snap1 = hostTab.captureLatestSnapshot();
      expect(snap1, isNotNull);

      // Dispose page
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
      await pumpFrames(tester, 3);

      // Clear progressSnapshot and verify callback is no longer invoked to repopulate it
      hostTab.progressSnapshot = null;
      final snap2 = hostTab.captureLatestSnapshot();
      expect(snap2, isNull);
    });
  });
}
