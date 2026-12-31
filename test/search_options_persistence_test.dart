import 'dart:async';
import 'dart:collection';
import 'dart:convert';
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
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createTestComics(String prefix, int page, int count) {
  return List.generate(count, (i) {
    return Comic(
      '$prefix Item p${page}_$i',
      'cover_p${page}_$i',
      '${prefix}_p${page}_$i',
      'Subtitle $i',
      const ['tag1'],
      'Description',
      'ehentai_test',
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
    tempDir = await Directory.systemTemp.createTemp('search_options_test_');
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
    final storeDir = Directory(
      '${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}',
    );
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');

    TabSessionManager.instance.resetForTest(isWritingProtected: false);
    TabRouter.ensureSessionProvidersInitialized();
  });

  tearDown(() {
    ComicSourceManager().remove('ehentai_test');
    appdata.settings['searchSources'] = <String>[];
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
    int maxTries = 60,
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

  List<SearchOptions> buildEHentaiLikeOptions() {
    return [
      SearchOptions(
        LinkedHashMap<String, String>.from({
          'doujinshi': 'Doujinshi',
          'manga': 'Manga',
          'cosplay': 'Cosplay',
          'misc': 'Misc',
        }),
        'Category',
        'multi-select',
        '["doujinshi","manga"]',
      ),
      SearchOptions(
        LinkedHashMap<String, String>.from({
          '0': 'None',
          '2': '2 Stars',
          '3': '3 Stars',
          '4': '4 Stars',
          '5': '5 Stars',
        }),
        'Min Stars',
        'dropdown',
        '0',
      ),
      SearchOptions(
        LinkedHashMap<String, String>.from({
          'all': 'All',
          'chinese': 'Chinese',
          'english': 'English',
          'japanese': 'Japanese',
        }),
        'Language',
        'dropdown',
        'all',
      ),
    ];
  }

  ComicSource registerEHentaiLikeSource({
    required List<({String keyword, int page, List<String> options})> calls,
  }) {
    ComicSourceManager().remove('ehentai_test');
    final source = ComicSource(
      'E-Hentai Test',
      'ehentai_test',
      null,
      null,
      null,
      null,
      const [],
      SearchPageData(
        buildEHentaiLikeOptions(),
        (keyword, page, opts) async {
          calls.add((
            keyword: keyword,
            page: page,
            options: List<String>.from(opts),
          ));
          return Res(_createTestComics('${keyword}_p$page', page, 5), subData: 3);
        },
        null,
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
    appdata.settings['searchSources'] = ['ehentai_test'];
    appdata.settings['defaultSearchTarget'] = 'ehentai_test';
    return source;
  }

  OptionChip findDialogChipByText(WidgetTester tester, String label) {
    final dialogFinder = find.byType(ContentDialog);
    final textFinder = find.descendant(
      of: dialogFinder,
      matching: find.text(label),
    );
    final chipFinder = find.ancestor(
      of: textFinder,
      matching: find.byType(OptionChip),
    );
    return tester.widget<OptionChip>(chipFinder.first);
  }

  List<Select> findDialogSelects(WidgetTester tester) {
    return tester
        .widgetList<Select>(
          find.descendant(
            of: find.byType(ContentDialog),
            matching: find.byType(Select),
          ),
        )
        .toList();
  }

  Future<void> tapInScope(
    WidgetTester tester,
    Finder scope,
    String label,
  ) async {
    final finder = find.descendant(of: scope, matching: find.text(label)).first;
    await tester.ensureVisible(finder);
    await pumpFrames(tester, 2);
    await tester.tap(finder);
    await pumpFrames(tester, 2);
  }

  Future<void> selectDropdownValueInScope(
    WidgetTester tester,
    Finder scope,
    int selectIndex,
    String itemText,
  ) async {
    final selectFinder =
        find.descendant(of: scope, matching: find.byType(Select)).at(selectIndex);
    await tester.ensureVisible(selectFinder);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(selectFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(itemText).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> openResultSettingsDialog(WidgetTester tester) async {
    final tuneFinder = find.descendant(
      of: find.byType(SearchResultPage),
      matching: find.byIcon(Icons.tune),
    ).first;
    await tester.tap(tuneFinder);
    await pumpFrames(tester, 5);
  }

  group('SearchOptions defaults & serialization', () {
    test('SearchOptions.defaultValue handles multi-select, dropdown, and select cleanly', () {
      final multiNullDefault = SearchOptions(
        LinkedHashMap<String, String>.from({'2': 'Doujinshi', '64': 'Cosplay'}),
        'Category',
        'multi-select',
        null,
      );
      expect(multiNullDefault.defaultValue, '[]');

      final multiNumericListDefault = SearchOptions(
        LinkedHashMap<String, String>.from({'2': 'Doujinshi', '64': 'Cosplay'}),
        'Category',
        'multi-select',
        '[2, 64]',
      );
      expect(multiNumericListDefault.defaultValue, '["2","64"]');

      final dropdownDefault = SearchOptions(
        LinkedHashMap<String, String>.from({'0': 'None', '3': '3 Stars'}),
        'Min Stars',
        'dropdown',
        '0',
      );
      expect(dropdownDefault.defaultValue, '0');

      final dropdownNullDefault = SearchOptions(
        LinkedHashMap<String, String>.from({'': 'None', '3': '3 Stars'}),
        'Min Stars',
        'dropdown',
        null,
      );
      expect(dropdownNullDefault.defaultValue, '');
    });
  });

  group('SearchPage -> SearchResultPage -> Pagination -> Re-enter E2E', () {
    testWidgets('1. Modify Category only: passed to search.load, retained in UI, pagination, and re-enter', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final calls = <({String keyword, int page, List<String> options})>[];
        registerEHentaiLikeSource(calls: calls);

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [
            TabItem(
              id: 'search_home',
              title: 'Search',
              isHydrated: true,
              initialWidget: const SearchPage(),
            ),
          ],
        );
        TabRouter.singlePaneController = controller;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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

        await pumpFrames(tester, 5);

        // Toggle Category: uncheck Doujinshi & Manga, select Cosplay & Misc
        final searchPageScope = find.byType(SearchPage);
        await tapInScope(tester, searchPageScope, 'Doujinshi');
        await tapInScope(tester, searchPageScope, 'Manga');
        await tapInScope(tester, searchPageScope, 'Cosplay');
        await tapInScope(tester, searchPageScope, 'Misc');
        await pumpFrames(tester, 3);

        // Submit search
        await tester.enterText(find.byType(TextField).first, 'test_cat');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpUntil(tester, () => calls.isNotEmpty && find.byType(ComicList).evaluate().isNotEmpty);
        await pumpFrames(tester, 5);

        expect(calls.length, 1);
        expect(calls.first.page, 1);
        expect(jsonDecode(calls.first.options[0]), ['cosplay', 'misc']);
        expect(calls.first.options[1], '0');
        expect(calls.first.options[2], 'all');

        // 5. Check controls inside SearchResultPage settings dialog
        await openResultSettingsDialog(tester);
        expect(findDialogChipByText(tester, 'Doujinshi').isSelected, isFalse);
        expect(findDialogChipByText(tester, 'Manga').isSelected, isFalse);
        expect(findDialogChipByText(tester, 'Cosplay').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Misc').isSelected, isTrue);
        final selects = findDialogSelects(tester);
        expect(selects[0].current, 'None');
        expect(selects[1].current, 'All');

        // Close dialog
        await tester.tap(find.text('Confirm'.tl));
        await pumpFrames(tester, 3);

        // 6. Load next page and verify options are preserved
        final comicListState = tester.state<ComicListState>(find.byType(ComicList));
        await comicListState.boundaryNextPage();
        await pumpFrames(tester, 5);

        expect(calls.length, 2);
        expect(calls[1].page, 2);
        expect(jsonDecode(calls[1].options[0]), ['cosplay', 'misc']);
        expect(calls[1].options[1], '0');
        expect(calls[1].options[2], 'all');

        // 7. Leave search results (switch to tab 0) and return (switch back to tab 1)
        controller.selectTab(0);
        await pumpFrames(tester, 3);
        controller.selectTab(1);
        await pumpFrames(tester, 3);

        await openResultSettingsDialog(tester);
        expect(findDialogChipByText(tester, 'Cosplay').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Misc').isSelected, isTrue);
      });
    });

    testWidgets('2. Modify Min Stars only: passed to search.load and retained in UI', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final calls = <({String keyword, int page, List<String> options})>[];
        registerEHentaiLikeSource(calls: calls);

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [
            TabItem(
              id: 'search_home',
              title: 'Search',
              isHydrated: true,
              initialWidget: const SearchPage(),
            ),
          ],
        );
        TabRouter.singlePaneController = controller;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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
        await pumpFrames(tester, 5);

        // Select 4 Stars in Min Stars dropdown (index 0)
        await selectDropdownValueInScope(
          tester,
          find.byType(SearchPage),
          0,
          '4 Stars',
        );

        await tester.enterText(find.byType(TextField).first, 'test_stars');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpUntil(tester, () => calls.isNotEmpty && find.byType(ComicList).evaluate().isNotEmpty);
        await pumpFrames(tester, 5);

        expect(calls.first.options, ['["doujinshi","manga"]', '4', 'all']);

        await openResultSettingsDialog(tester);
        final selects = findDialogSelects(tester);
        expect(selects[0].current, '4 Stars');
        expect(selects[1].current, 'All');
      });
    });

    testWidgets('3. Modify Language only: passed to search.load and retained in UI', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final calls = <({String keyword, int page, List<String> options})>[];
        registerEHentaiLikeSource(calls: calls);

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [
            TabItem(
              id: 'search_home',
              title: 'Search',
              isHydrated: true,
              initialWidget: const SearchPage(),
            ),
          ],
        );
        TabRouter.singlePaneController = controller;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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
        await pumpFrames(tester, 5);

        // Select Chinese in Language dropdown (index 1)
        await selectDropdownValueInScope(
          tester,
          find.byType(SearchPage),
          1,
          'Chinese',
        );

        await tester.enterText(find.byType(TextField).first, 'test_lang');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpUntil(tester, () => calls.isNotEmpty && find.byType(ComicList).evaluate().isNotEmpty);
        await pumpFrames(tester, 5);

        expect(calls.first.options, ['["doujinshi","manga"]', '0', 'chinese']);

        await openResultSettingsDialog(tester);
        final selects = findDialogSelects(tester);
        expect(selects[0].current, 'None');
        expect(selects[1].current, 'Chinese');
      });
    });

    testWidgets('4, 5, 6, 7. Modify all 3 options simultaneously + modify inside SearchResultPage + paginate + unmount & restore from TabIntent', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final calls = <({String keyword, int page, List<String> options})>[];
        registerEHentaiLikeSource(calls: calls);

        final controller = TabPaneController(
          name: 'single',
          initialTabs: [
            TabItem(
              id: 'search_home',
              title: 'Search',
              isHydrated: true,
              initialWidget: const SearchPage(),
            ),
          ],
        );
        TabRouter.singlePaneController = controller;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: AnimatedBuilder(
                animation: controller,
                builder: (context, _) {
                  return IndexedStack(
                    index: controller.activeIndex,
                    children: controller.tabs.map((tab) {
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
        await pumpFrames(tester, 5);

        // Modify all 3 on SearchPage
        final searchPageScope = find.byType(SearchPage);
        await tapInScope(tester, searchPageScope, 'Doujinshi'); // deselect
        await tapInScope(tester, searchPageScope, 'Cosplay'); // select
        await selectDropdownValueInScope(tester, searchPageScope, 0, '3 Stars');
        await selectDropdownValueInScope(tester, searchPageScope, 1, 'Chinese');

        await tester.enterText(find.byType(TextField).first, 'test_all');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpUntil(tester, () => calls.isNotEmpty && find.byType(ComicList).evaluate().isNotEmpty);
        await pumpFrames(tester, 5);

        expect(calls.length, 1);
        expect(jsonDecode(calls[0].options[0]), ['manga', 'cosplay']);
        expect(calls[0].options[1], '3');
        expect(calls[0].options[2], 'chinese');

        // Verify SearchResultPage settings dialog reflects all 3
        await openResultSettingsDialog(tester);
        final dialogScope = find.byType(ContentDialog);
        expect(findDialogChipByText(tester, 'Doujinshi').isSelected, isFalse);
        expect(findDialogChipByText(tester, 'Manga').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Cosplay').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Misc').isSelected, isFalse);
        var selects = findDialogSelects(tester);
        expect(selects[0].current, '3 Stars');
        expect(selects[1].current, 'Chinese');

        // Modify options directly inside SearchResultPage dialog (add Misc, change to 5 Stars & Japanese)
        await tapInScope(tester, dialogScope, 'Misc');
        await selectDropdownValueInScope(tester, dialogScope, 0, '5 Stars');
        await selectDropdownValueInScope(tester, dialogScope, 1, 'Japanese');
        await tester.tap(find.text('Confirm'.tl));
        await pumpUntil(tester, () => calls.length == 2);
        await pumpFrames(tester, 5);

        expect(calls[1].page, 1);
        expect(jsonDecode(calls[1].options[0]), ['manga', 'cosplay', 'misc']);
        expect(calls[1].options[1], '5');
        expect(calls[1].options[2], 'japanese');

        // Verify SearchPage's own options were NOT mutated by SearchResultPage
        final resultTab = controller.tabs[1];
        expect(
          resultTab.intent?.params['options'],
          ['["manga","cosplay","misc"]', '5', 'japanese'],
        );

        // Load page 2 after dialog modification
        final comicListState = tester.state<ComicListState>(find.byType(ComicList));
        await comicListState.boundaryNextPage();
        await pumpFrames(tester, 5);

        expect(calls.length, 3);
        expect(calls[2].page, 2);
        expect(jsonDecode(calls[2].options[0]), ['manga', 'cosplay', 'misc']);
        expect(calls[2].options[1], '5');
        expect(calls[2].options[2], 'japanese');

        // Verify queryIdentity is recorded without persisting disk list cache
        await pumpUntil(tester, () => resultTab.listQueryIdentity != null);
        final savedIntent = resultTab.intent!;
        final savedQid = resultTab.listQueryIdentity!;

        // 7. Unmount and restore SearchResultPage from TabIntent (legacy cache id ignored, fresh request uses persisted options)
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.shrink())));
        await pumpFrames(tester, 3);

        final restoredController = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = restoredController;

        TabRouter.openIntent(
          savedIntent,
          isRestored: true,
          listCacheEntryId: 'legacy_ignored_cache_id',
          listQueryIdentity: savedQid,
        );

        final restoredTab = restoredController.tabs[1];
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: TabItemScope(
                tab: restoredTab,
                child: restoredTab.initialWidget,
              ),
            ),
          ),
        );

        await pumpUntil(
          tester,
          () => calls.length >= 4 && find.text('test_all_p1 Item p1_0').evaluate().isNotEmpty,
        );
        await pumpFrames(tester, 5);

        // Fresh network request was made on restore using the persisted multi-select + dropdown options
        expect(calls.length, 4);
        expect(calls[3].page, 1);
        expect(jsonDecode(calls[3].options[0]), ['manga', 'cosplay', 'misc']);
        expect(calls[3].options[1], '5');
        expect(calls[3].options[2], 'japanese');

        // Verify restored UI controls still display modified options
        await openResultSettingsDialog(tester);
        expect(findDialogChipByText(tester, 'Doujinshi').isSelected, isFalse);
        expect(findDialogChipByText(tester, 'Manga').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Cosplay').isSelected, isTrue);
        expect(findDialogChipByText(tester, 'Misc').isSelected, isTrue);
        selects = findDialogSelects(tester);
        expect(selects[0].current, '5 Stars');
        expect(selects[1].current, 'Japanese');
      });
    });
  });
}
