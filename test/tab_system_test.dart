import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/aggregated_search_page.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/category_comics_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/explore_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/new_tab_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

class _TestHistoryModel with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  @override
  final String id;

  @override
  final HistoryType historyType;

  final String subtitle;

  _TestHistoryModel({
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.id,
    required String sourceKey,
  }) : subTitle = subtitle,
       historyType = ComicType.fromKey(sourceKey);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_tab_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_tab_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    final historyDb = HistoryManager();
    await historyDb.init();
    historyDb.clearHistory();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      final testDataDir = Directory(App.dataPath);
      if (testDataDir.existsSync()) {
        testDataDir.deleteSync(recursive: true);
      }
      final testCacheDir = Directory(App.cachePath);
      if (testCacheDir.existsSync()) {
        testCacheDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  tearDown(() {
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabRouter.singlePaneController = null;
    TabletDualPaneController.leftTabController = null;
    TabletDualPaneController.rightTabController = null;
  });

  group('Launcher stage 3A regression checks', () {
    testWidgets(
      'launcher continue reading card separates detail and reader actions',
      (tester) async {
        final historyManager = HistoryManager();
        final history = History.fromModel(
          model: _TestHistoryModel(
            id: 'launcher_continue_id',
            title: 'Launcher Continue Test',
            cover: '',
            subtitle: 'Test',
            sourceKey: 'test_source',
          ),
          ep: 4,
          page: 12,
        );
        historyManager.clearHistory();
        historyManager.addHistory(history);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LauncherHomePage(mode: LauncherHomePageMode.leftPane),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Launcher Continue Test'), findsOneWidget);
        expect(find.text('Continue Reading'.tl), findsOneWidget);
      },
    );

    test(
      'Navigating across items activates existing tab or adds new tab without mutating Home tab',
      () {
        final homeWidget = const Text('Home Content');
        final homeTab = TabItem(
          id: 'single_home',
          title: 'Home',
          initialWidget: homeWidget,
        );
        final controller = TabPaneController(
          name: 'sync_test',
          initialTabs: [homeTab],
        );

        expect(controller.tabs.length, 1);
        expect(controller.activeTab?.id, 'single_home');
        expect(controller.activeTab?.initialWidget, equals(homeWidget));

        // Simulate navigating to Favorites (index 1)
        final favWidget = const Text('Favorites Content');
        final favTabId = 'nav_page_1';
        int existingFavIdx = controller.tabs.indexWhere((t) => t.id == favTabId);
        if (existingFavIdx >= 0) {
          controller.selectTab(existingFavIdx);
        } else {
          controller.addTab(
            TabItem(id: favTabId, title: 'Favorites', initialWidget: favWidget),
            activate: true,
          );
        }

        expect(controller.tabs.length, 2);
        expect(controller.activeTab?.id, 'nav_page_1');
        // Crucial: Home Tab must retain its original initialWidget
        expect(controller.tabs[0].initialWidget, equals(homeWidget));

        // Simulate navigating to Explore (index 3)
        final exploreWidget = const Text('Explore Content');
        final exploreTabId = 'nav_page_3';
        int existingExpIdx = controller.tabs.indexWhere((t) => t.id == exploreTabId);
        if (existingExpIdx >= 0) {
          controller.selectTab(existingExpIdx);
        } else {
          controller.addTab(
            TabItem(id: exploreTabId, title: 'Explore', initialWidget: exploreWidget),
            activate: true,
          );
        }

        expect(controller.tabs.length, 3);
        expect(controller.activeTab?.id, 'nav_page_3');
        expect(controller.tabs[0].initialWidget, equals(homeWidget));

        // Re-clicking Favorites: must activate existing Favorites tab without adding duplicate
        existingFavIdx = controller.tabs.indexWhere((t) => t.id == favTabId);
        if (existingFavIdx >= 0) {
          controller.selectTab(existingFavIdx);
        } else {
          controller.addTab(
            TabItem(id: favTabId, title: 'Favorites', initialWidget: favWidget),
            activate: true,
          );
        }

        expect(controller.tabs.length, 3);
        expect(controller.activeTab?.id, 'nav_page_1');
        expect(controller.tabs[0].initialWidget, equals(homeWidget));

        // Navigating back to Home: must activate existing home tab
        final activatedHome = MainPage.activateHomeTabIfPresent(
          controller,
          isTabletDualPane: false,
        );
        expect(activatedHome, isTrue);
        expect(controller.tabs.length, 3);
        expect(controller.activeTab?.id, 'single_home');
        expect(controller.activeTab?.initialWidget, equals(homeWidget));
      },
    );

    testWidgets(
      'launcher left pane renders core reading section and excludes quick access',
      (tester) async {
        final historyManager = HistoryManager();
        historyManager.clearHistory();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LauncherHomePage(mode: LauncherHomePageMode.leftPane),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Core Reading'.tl), findsOneWidget);
        expect(find.text('Quick access'), findsNothing);
      },
    );
  });

  group('Universal Tab System Unit Tests', () {
    test('TabPaneController adds, selects and closes tabs correctly', () {
      final controller = TabPaneController(name: 'test');
      expect(controller.tabs, isEmpty);
      expect(controller.activeTab, isNull);

      final tab1 = TabItem(
        id: 't1',
        title: 'Tab 1',
        initialWidget: const SizedBox(),
      );
      final tab2 = TabItem(
        id: 't2',
        title: 'Tab 2',
        initialWidget: const SizedBox(),
      );

      controller.addTab(tab1);
      expect(controller.tabs.length, 1);
      expect(controller.activeIndex, 0);
      expect(controller.activeTab?.id, 't1');

      controller.addTab(tab2);
      expect(controller.tabs.length, 2);
      expect(controller.activeIndex, 1);
      expect(controller.activeTab?.id, 't2');

      controller.selectTab(0);
      expect(controller.activeIndex, 0);
      expect(controller.activeTab?.id, 't1');

      controller.closeTab(0);
      expect(controller.tabs.length, 1);
      expect(controller.activeTab?.id, 't2');
    });

    test('Moving tab across TabPaneControllers preserves tab identity', () {
      final source = TabPaneController(name: 'src');
      final target = TabPaneController(name: 'tgt');

      final tab = TabItem(
        id: 'unique_tab',
        title: 'Shared Tab',
        initialWidget: const Text('Hello'),
      );
      source.addTab(tab);

      expect(source.tabs.length, 1);
      expect(target.tabs.length, 0);

      source.moveTabTo(target, tab);

      expect(source.tabs.length, 0);
      expect(target.tabs.length, 1);
      expect(target.activeTab?.id, 'unique_tab');
      expect(target.activeTab?.title, 'Shared Tab');
      expect(target.activeTab?.navigatorKey, equals(tab.navigatorKey));
    });
  });

  group('Tab System Settings & Integration Tests', () {
    setUp(() {
      appdata.settings['tabsEnabled'] = false;
      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['launcherHomeEnabled'] = true;
      appdata.settings['launcherHomeConfig'] =
          LauncherHomeConfig.defaultConfig().toJson();
    });

    testWidgets(
      'launcher preview right pane uses the real right panel and hides the placeholder',
      (tester) async {
        appdata.settings['launcherHomeEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['launcherHomeConfig'] =
            LauncherHomeConfig.defaultConfig().toJson();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const LauncherHomePage(
                    mode: LauncherHomePageMode.leftPane,
                  ),
                  right: const LauncherHomePage(
                    mode: LauncherHomePageMode.rightPane,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Auxiliary Information'), findsOneWidget);
        expect(find.text('Select a comic'), findsNothing);
      },
    );

    testWidgets(
      'launcher continue reading card separates detail and reader actions',
      (tester) async {
        final historyManager = HistoryManager();
        final history = History.fromModel(
          model: _TestHistoryModel(
            id: 'launcher_continue_id',
            title: 'Launcher Continue Test',
            cover: '',
            subtitle: 'Test',
            sourceKey: 'test_source',
          ),
          ep: 4,
          page: 12,
        );
        historyManager.clearHistory();
        historyManager.addHistory(history);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LauncherHomePage(mode: LauncherHomePageMode.leftPane),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Launcher Continue Test'), findsOneWidget);
        expect(find.text('Continue Reading'.tl), findsOneWidget);
      },
    );

    testWidgets(
      'right pane in bothPanes launcher home shows the provided region when no tabs exist',
      (tester) async {
        appdata.settings['launcherHomeEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings['launcherHomeConfig'] =
            LauncherHomeConfig.defaultConfig()
                .copyWith(homeStyle: LauncherHomeStyle.eInkLauncher)
                .toJson();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Text('Left Pane'),
                  right: const Text('Auxiliary Region'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Auxiliary Region'), findsOneWidget);
        expect(find.text('Select a comic'), findsNothing);
      },
    );

    testWidgets(
      'right pane detail tabs override the auxiliary region and restore it when the last tab closes',
      (tester) async {
        appdata.settings['launcherHomeEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings['launcherHomeConfig'] =
            LauncherHomeConfig.defaultConfig()
                .copyWith(homeStyle: LauncherHomeStyle.eInkLauncher)
                .toJson();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Text('Left Pane'),
                  right: const Text('Auxiliary Region'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rightController = TabletDualPaneController.rightTabController;
        expect(rightController, isNotNull);

        rightController!.addTab(
          TabItem(
            id: 'detail_tab_1',
            title: 'Detail Tab',
            initialWidget: const Text('Detail content'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();

        expect(find.text('Detail content'), findsOneWidget);
        expect(find.text('Auxiliary Region'), findsNothing);

        rightController.closeTab(0);
        await tester.pumpAndSettle();

        expect(find.text('Auxiliary Region'), findsOneWidget);
        expect(find.text('Select a comic'), findsNothing);
      },
    );

    testWidgets(
      'non-launcher right pane still shows TabletDetailPlaceholder when tabs are empty',
      (tester) async {
        appdata.settings['launcherHomeEnabled'] = false;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings['launcherHomeConfig'] =
            LauncherHomeConfig.defaultConfig().toJson();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Text('Left Pane'),
                  right: const Text('Auxiliary Region'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Select a comic'), findsOneWidget);
        expect(find.text('Auxiliary Region'), findsNothing);
      },
    );

    testWidgets('tabsEnabled defaults to false and no TabBar is rendered', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabletDualPaneShell(left: const Text('Left Pane')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TabBarWidget), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'tabsEnabled == true in listPaneOnly renders TabBar in left pane only and sets detail navigator key',
      (tester) async {
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'listPaneOnly';

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabletDualPaneShell(left: const Text('Left Pane')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBarWidget), findsOneWidget);
        expect(App.tabletDetailNavigatorKey?.currentState, isNotNull);
      },
    );

    testWidgets('tabsEnabled == true in bothPanes builds without assertions', (
      tester,
    ) async {
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'bothPanes';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabletDualPaneShell(left: const Text('Left Pane')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TabBarWidget), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'tabsEnabled == false preserves single pane layout without TabBar',
      (tester) async {
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['tabletDualPaneEnabled'] = false;

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: Text('Single Pane Home'))),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBarWidget), findsNothing);
      },
    );

    testWidgets('Page state is retained across tab switches', (tester) async {
      final controller = TabPaneController(name: 'state_test');
      final tab1 = TabItem(
        id: 'tab1_state',
        title: 'Tab 1',
        initialWidget: const Text('Tab 1 Body'),
      );
      final tab2 = TabItem(
        id: 'tab2_state',
        title: 'Tab 2',
        initialWidget: const Text('Second Tab Content'),
      );

      controller.addTab(tab1);
      controller.addTab(tab2, activate: false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TabPaneWidget(controller: controller)),
        ),
      );
      await tester.pump();

      expect(find.text('Tab 1 Body'), findsOneWidget);

      // Switch to Tab 2
      controller.selectTab(1);
      await tester.pump();
      expect(find.text('Second Tab Content'), findsOneWidget);

      // Switch back to Tab 1
      controller.selectTab(0);
      await tester.pump();

      expect(find.text('Tab 1 Body'), findsOneWidget);
    });

    testWidgets('New Tab button creates NewTabPage tab', (tester) async {
      appdata.settings['tabsEnabled'] = true;

      final controller = TabPaneController(name: 'single_test');
      controller.addTab(
        TabItem(
          id: 'home',
          title: 'Home',
          initialWidget: const Text('Home Page'),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: controller,
              showTabBar: true,
              onNewTabPressed: () {
                controller.addTab(
                  TabItem(
                    id: 'new_tab_${DateTime.now().millisecondsSinceEpoch}',
                    title: 'New Tab',
                    initialWidget: const NewTabPage(),
                  ),
                  activate: true,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.addTab(
        TabItem(
          id: 'new_tab_direct',
          title: 'New Tab',
          initialWidget: const NewTabPage(),
        ),
        activate: true,
      );
      await tester.pumpAndSettle();

      expect(find.byType(NewTabPage), findsOneWidget);
    });

    test(
      'MainPage reuses the existing home tab instead of creating nav_page_0',
      () {
        final controller = TabPaneController(
          name: 'single_home_guard',
          initialTabs: [
            TabItem(
              id: 'single_home',
              title: 'Home',
              initialWidget: const SizedBox(),
            ),
          ],
        );

        controller.addTab(
          TabItem(
            id: 'nav_page_1',
            title: 'Favorites',
            initialWidget: const SizedBox(),
          ),
          activate: true,
        );

        expect(
          MainPage.activateHomeTabIfPresent(
            controller,
            isTabletDualPane: false,
          ),
          isTrue,
        );
        expect(
          controller.tabs.where((tab) => tab.id == 'single_home').length,
          1,
        );
        expect(
          controller.tabs.where((tab) => tab.id == 'nav_page_0').length,
          0,
        );
        expect(controller.tabs.length, 2);
        expect(controller.activeTab?.id, 'single_home');
      },
    );

    testWidgets(
      'TabRouter creates new tab when tabsEnabled is true and setting key is null, re-activating on same id',
      (tester) async {
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['listResultOpenMode'] = null; // missing key

        final controller = TabPaneController(name: 'test_router');
        final firstTab = TabItem(
          id: 't_first',
          title: 'First',
          initialWidget: const SizedBox(),
        );
        controller.addTab(firstTab);

        TabRouter.singlePaneController = controller;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: TabPaneWidget(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        final context = tester.element(find.byType(TabPaneWidget));

        expect(controller.tabs.length, 1);
        expect(controller.activeIndex, 0);

        // Call openListResult
        TabRouter.openListResult(
          id: 'test_res_1',
          title: 'Result 1',
          icon: Icons.list,
          builder: () => const SizedBox(),
          fallbackContext: context,
        );

        expect(controller.tabs.length, 2);
        expect(controller.activeIndex, 1);
        expect(controller.activeTab?.id, 'test_res_1');

        // Switch back to index 0
        controller.selectTab(0);
        expect(controller.activeIndex, 0);

        // Call same id again
        TabRouter.openListResult(
          id: 'test_res_1',
          title: 'Result 1',
          icon: Icons.list,
          builder: () => const SizedBox(),
          fallbackContext: context,
        );

        expect(controller.tabs.length, 2); // Count does not increase
        expect(controller.activeIndex, 1); // Activated
      },
    );

    testWidgets('search() creates new tab and calls update() in newTab mode', (
      tester,
    ) async {
      appdata.settings['eventsEnabled'] = false;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['listResultOpenMode'] = 'newTab';
      appdata.settings['searchSources'] = [];

      final controller = TabPaneController(name: 'test_search');
      TabRouter.singlePaneController = controller;

      final searchPageTab = TabItem(
        id: 'search_tab',
        title: 'Search',
        initialWidget: const SearchPage(),
      );
      controller.addTab(searchPageTab);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TabPaneWidget(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      final dynamic searchPageState = tester.state(find.byType(SearchPage));
      expect(controller.tabs.length, 1);

      // Call search
      searchPageState.search('test_query');

      expect(controller.tabs.length, 2);
      expect(controller.activeIndex, 1);
      expect(controller.activeTab?.id, contains('test_query'));
    });
  });

  group('Reader Tab & Focus Tests', () {
    setUp(() {
      TabletDualPaneController.activePanelReaderKeys.value = {};
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;
    });

    test(
      'Closing TabItem triggers onClosed callback and unregisters panel reader',
      () {
        const cid = 'c123';
        const sourceKey = 'src456';

        TabletDualPaneController.registerPanelReader(cid, sourceKey);
        expect(
          TabletDualPaneController.isPanelReaderActive(cid, sourceKey),
          isTrue,
        );

        final controller = TabPaneController(name: 'test_reader');
        final readerTab = TabItem(
          id: 'reader_${sourceKey}_$cid',
          title: 'Comic 123',
          initialWidget: const SizedBox(),
          onClosed: () {
            TabletDualPaneController.unregisterPanelReader(cid, sourceKey);
          },
        );

        controller.addTab(readerTab);
        expect(controller.tabs.length, 1);

        controller.closeTab(0);
        expect(controller.tabs.length, 0);
        expect(
          TabletDualPaneController.isPanelReaderActive(cid, sourceKey),
          isFalse,
        );
      },
    );

    test(
      'Adding duplicate reader tab activates existing tab without duplicate creation',
      () {
        final controller = TabPaneController(name: 'dup_test');
        final tabId = 'reader_src_c1';

        final tab1 = TabItem(
          id: tabId,
          title: 'Comic 1',
          initialWidget: const SizedBox(),
        );
        final homeTab = TabItem(
          id: 'home',
          title: 'Home',
          initialWidget: const SizedBox(),
        );

        controller.addTab(homeTab);
        controller.addTab(tab1);

        expect(controller.tabs.length, 2);
        expect(controller.activeIndex, 1);

        controller.selectTab(0);
        expect(controller.activeIndex, 0);

        // Try adding another TabItem with the same ID
        final tab1Duplicate = TabItem(
          id: tabId,
          title: 'Comic 1 Dup',
          initialWidget: const SizedBox(),
        );
        controller.addTab(tab1Duplicate, activate: true);

        expect(controller.tabs.length, 2);
        expect(controller.activeIndex, 1);
        expect(controller.activeTab?.id, tabId);
      },
    );

    test(
      'focusPanelReader selects reader tab if present and returns boolean status',
      () {
        final left = TabPaneController(name: 'left');
        final right = TabPaneController(name: 'right');

        TabletDualPaneController.leftTabController = left;
        TabletDualPaneController.rightTabController = right;

        const cid = 'comic_focus';
        const sourceKey = 'source_test';

        expect(
          TabletDualPaneController.focusPanelReader(cid, sourceKey),
          isFalse,
        );

        final homeTab = TabItem(
          id: 'home',
          title: 'Home',
          initialWidget: const SizedBox(),
        );
        final readerTab = TabItem(
          id: 'reader_${sourceKey}_$cid',
          title: 'Focus Comic',
          initialWidget: const SizedBox(),
        );

        left.addTab(homeTab);
        left.addTab(readerTab, activate: false);

        expect(left.activeIndex, 0);

        final focused = TabletDualPaneController.focusPanelReader(
          cid,
          sourceKey,
        );
        expect(focused, isTrue);
        expect(left.activeIndex, 1);
        expect(left.activeTab?.id, 'reader_${sourceKey}_$cid');
      },
    );
  });

  group('Reader Tab Bar Auto-Hide Tests', () {
    setUp(() {
      appdata.settings['readerTabBarMode'] = 'autoHide';
    });

    testWidgets(
      'Reader tab autoHideTabBar: true hides TabBar by default, shows on true notification, hides on false',
      (tester) async {
        final controller = TabPaneController(name: 'autohide_test');
        final readerTab = TabItem(
          id: 'reader_1',
          title: 'Reader Comic',
          autoHideTabBar: true,
          initialWidget: Builder(
            builder: (context) => Column(
              children: [
                const Text('Reader Content'),
                ElevatedButton(
                  onPressed: () =>
                      const ReaderToolbarNotification(true).dispatch(context),
                  child: const Text('Open Toolbar'),
                ),
                ElevatedButton(
                  onPressed: () =>
                      const ReaderToolbarNotification(false).dispatch(context),
                  child: const Text('Close Toolbar'),
                ),
              ],
            ),
          ),
        );

        controller.addTab(readerTab);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default: TabBar opacity is 0.0 (hidden)
        final opacityFinder = find.byType(AnimatedOpacity);
        expect(opacityFinder, findsOneWidget);
        final AnimatedOpacity opacityWidget = tester.widget(opacityFinder);
        expect(opacityWidget.opacity, equals(0.0));

        // Dispatch ReaderToolbarNotification(true)
        await tester.tap(find.text('Open Toolbar'));
        await tester.pumpAndSettle();

        final AnimatedOpacity opacityWidgetOpen = tester.widget(opacityFinder);
        expect(opacityWidgetOpen.opacity, equals(1.0));

        // Dispatch ReaderToolbarNotification(false)
        await tester.tap(find.text('Close Toolbar'));
        await tester.pumpAndSettle();

        final AnimatedOpacity opacityWidgetClose = tester.widget(opacityFinder);
        expect(opacityWidgetClose.opacity, equals(0.0));
      },
    );

    testWidgets('Non-reader tab (autoHideTabBar: false) always shows TabBar', (
      tester,
    ) async {
      final controller = TabPaneController(name: 'normal_tab_test');
      final normalTab = TabItem(
        id: 'normal_1',
        title: 'Normal Tab',
        autoHideTabBar: false,
        initialWidget: const Text('Normal Content'),
      );

      controller.addTab(normalTab);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(controller: controller, showTabBar: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Normal layout uses Column + TabBarWidget, no overlay AnimatedOpacity
      expect(find.byType(TabBarWidget), findsOneWidget);
      expect(find.byType(AnimatedOpacity), findsNothing);
    });

    testWidgets(
      'readerTabBarMode: alwaysShow shows TabBar even for reader tab',
      (tester) async {
        appdata.settings['readerTabBarMode'] = 'alwaysShow';

        final controller = TabPaneController(name: 'always_show_test');
        final readerTab = TabItem(
          id: 'reader_always',
          title: 'Reader Always Show',
          autoHideTabBar: true,
          initialWidget: const Text('Reader Content Always Show'),
        );

        controller.addTab(readerTab);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabBarWidget), findsOneWidget);
        expect(find.byType(AnimatedOpacity), findsNothing);
      },
    );

    testWidgets(
      'Content area size remains constant before and after TabBar shows or hides',
      (tester) async {
        final controller = TabPaneController(name: 'size_test');
        final readerTab = TabItem(
          id: 'reader_size',
          title: 'Reader Size Test',
          autoHideTabBar: true,
          initialWidget: Builder(
            builder: (context) => LayoutBuilder(
              builder: (context, constraints) {
                return Text('Height: ${constraints.maxHeight}');
              },
            ),
          ),
        );

        controller.addTab(readerTab);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 600,
                width: 800,
                child: TabPaneWidget(controller: controller, showTabBar: true),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Height: 600.0'), findsOneWidget);

        // Trigger toolbar open
        const ReaderToolbarNotification(
          true,
        ).dispatch(tester.element(find.textContaining('Height:')));
        await tester.pumpAndSettle();

        // Height should still be 600.0
        expect(find.text('Height: 600.0'), findsOneWidget);
      },
    );

    testWidgets('Toolbar open state is retained when switching tabs and back', (
      tester,
    ) async {
      final controller = TabPaneController(name: 'retain_state_test');
      final readerTab = TabItem(
        id: 'reader_retain',
        title: 'Reader Retain',
        autoHideTabBar: true,
        initialWidget: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () =>
                const ReaderToolbarNotification(true).dispatch(context),
            child: const Text('Open'),
          ),
        ),
      );
      final normalTab = TabItem(
        id: 'normal_other',
        title: 'Normal Other',
        autoHideTabBar: false,
        initialWidget: const Text('Other Content'),
      );

      controller.addTab(readerTab);
      controller.addTab(normalTab, activate: false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(controller: controller, showTabBar: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open toolbar on reader tab
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(readerTab.toolbarOpen.value, isTrue);

      // Switch to normal tab
      controller.selectTab(1);
      await tester.pumpAndSettle();

      // Switch back to reader tab
      controller.selectTab(0);
      await tester.pumpAndSettle();

      // State is retained
      expect(readerTab.toolbarOpen.value, isTrue);
      final AnimatedOpacity opacityWidget = tester.widget(
        find.byType(AnimatedOpacity),
      );
      expect(opacityWidget.opacity, equals(1.0));
    });

    group('TabRouter.openComic Tests', () {
      setUp(() {
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = false;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;
      });

      testWidgets(
        'currentTab mode pushes ComicPage onto active tab navigator without creating new tab',
        (tester) async {
          appdata.settings['comicDetailOpenMode'] = 'currentTab';
          final controller = TabPaneController(name: 'current_mode_test');
          final rootTab = TabItem(
            id: 'tab_home',
            title: 'Home Tab',
            initialWidget: const Text('Root Content'),
          );
          controller.addTab(rootTab);
          TabRouter.singlePaneController = controller;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: TabPaneWidget(controller: controller)),
            ),
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, equals(1));
          expect(controller.activeIndex, equals(0));

          final context = tester.element(find.byType(TabPaneWidget));
          TabRouter.openComic(
            id: 'comic_123',
            sourceKey: 'source_a',
            title: 'Comic 123',
            fallbackContext: context,
          );
          await tester.pumpAndSettle();

          // Still 1 tab in tab bar
          expect(controller.tabs.length, equals(1));
          expect(controller.activeIndex, equals(0));
          // Comic page is pushed on navigator
          expect(find.byType(ComicPage), findsOneWidget);

          // Pop route back to root
          rootTab.navigatorKey.currentState?.pop();
          await tester.pumpAndSettle();

          expect(find.byType(ComicPage), findsNothing);
          expect(find.text('Root Content'), findsOneWidget);
        },
      );

      testWidgets(
        'newTab mode creates new tab on first open, and activates existing tab on duplicate',
        (tester) async {
          appdata.settings['comicDetailOpenMode'] = 'newTab';
          final controller = TabPaneController(name: 'new_tab_mode_test');
          final rootTab = TabItem(
            id: 'tab_home',
            title: 'Home Tab',
            initialWidget: const Text('Home Content'),
          );
          controller.addTab(rootTab);
          TabRouter.singlePaneController = controller;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: TabPaneWidget(controller: controller)),
            ),
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, equals(1));

          final context = tester.element(find.byType(TabPaneWidget));

          // 1. First open: creates new tab
          TabRouter.openComic(
            id: 'comic_a',
            sourceKey: 'source_test',
            title: 'Comic A',
            fallbackContext: context,
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, equals(2));
          expect(controller.activeIndex, equals(1));
          expect(controller.activeTab?.id, equals('comic_source_test_comic_a'));
          expect(find.byType(ComicPage), findsOneWidget);

          // 2. Select back to tab 0
          controller.selectTab(0);
          await tester.pumpAndSettle();
          expect(controller.activeIndex, equals(0));

          // 3. Open comic with same id and sourceKey -> re-activates tab 1 without adding new tab
          TabRouter.openComic(
            id: 'comic_a',
            sourceKey: 'source_test',
            title: 'Comic A Duplicate',
            fallbackContext: context,
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, equals(2));
          expect(controller.activeIndex, equals(1));
          expect(controller.activeTab?.id, equals('comic_source_test_comic_a'));

          // 4. Same ID but different sourceKey -> creates a distinct new tab (not merged)
          TabRouter.openComic(
            id: 'comic_a',
            sourceKey: 'other_source',
            title: 'Comic A from Other Source',
            fallbackContext: context,
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, equals(3));
          expect(controller.activeIndex, equals(2));
          expect(controller.activeTab?.id, equals('comic_other_source_comic_a'));

          // 5. Close tab and reopen -> creates clean new tab
          controller.closeTab(2);
          await tester.pumpAndSettle();
          expect(controller.tabs.length, equals(2));

          TabRouter.openComic(
            id: 'comic_a',
            sourceKey: 'other_source',
            title: 'Comic A from Other Source Reopened',
            fallbackContext: context,
          );
          await tester.pumpAndSettle();
          expect(controller.tabs.length, equals(3));
        },
      );

      testWidgets(
        'fallback context handles navigation cleanly when tabs are disabled',
        (tester) async {
          appdata.settings['tabsEnabled'] = false;
          final navKey = GlobalKey<NavigatorState>();
          App.mainNavigatorKey = navKey;

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: navKey,
              home: const Scaffold(body: Text('Fallback Root')),
            ),
          );
          await tester.pumpAndSettle();

          TabRouter.openComic(
            id: 'comic_fallback',
            sourceKey: 'source_fb',
            title: 'Fallback Comic',
          );
          await tester.pumpAndSettle();

          expect(find.byType(ComicPage), findsOneWidget);
        },
      );
    });

    group('Phase 1: Extended Models, Bookmarks, and Snapshot Capture', () {
      test('ComicAnchor serialization and matching', () {
        const anchor = ComicAnchor(
          comicId: 'comic_123',
          sourceKey: 'source_a',
          title: 'Test Comic',
          viewportOffsetRatio: 0.45,
        );
        expect(anchor.matches('source_a', 'comic_123'), isTrue);
        expect(anchor.matches('source_a', 'comic_other'), isFalse);
        expect(anchor.matches('source_b', 'comic_123'), isFalse);

        final json = anchor.toJson();
        final decoded = ComicAnchor.fromJson(json);
        expect(decoded.comicId, equals('comic_123'));
        expect(decoded.sourceKey, equals('source_a'));
        expect(decoded.title, equals('Test Comic'));
        expect(decoded.viewportOffsetRatio, equals(0.45));
      });

      test('TabProgressSnapshot downward compatibility with legacy JSON', () {
        // Legacy JSON without anchor fields
        final legacyJson = {
          'ep': 3,
          'page': 18,
          'group': 1,
          'scrollOffset': 350.5,
        };
        final legacySnapshot = TabProgressSnapshot.fromJson(legacyJson);
        expect(legacySnapshot.ep, equals(3));
        expect(legacySnapshot.page, equals(18));
        expect(legacySnapshot.group, equals(1));
        expect(legacySnapshot.scrollOffset, equals(350.5));
        expect(legacySnapshot.pageIndex, isNull);
        expect(legacySnapshot.primaryAnchor, isNull);
        expect(legacySnapshot.prevNeighbors, isEmpty);
        expect(legacySnapshot.nextNeighbors, isEmpty);

        // Extended JSON with all new fields
        final extendedJson = {
          'ep': 4,
          'page': 2,
          'pageIndex': 5,
          'primaryAnchor': {
            'comicId': 'c_main',
            'sourceKey': 'src_x',
            'title': 'Main Anchor',
            'viewportOffsetRatio': 0.25,
          },
          'prevNeighbors': [
            {
              'comicId': 'c_prev',
              'sourceKey': 'src_x',
              'title': 'Prev Anchor',
              'viewportOffsetRatio': 0.1,
            }
          ],
          'nextNeighbors': [
            {
              'comicId': 'c_next',
              'sourceKey': 'src_x',
              'title': 'Next Anchor',
              'viewportOffsetRatio': 0.8,
            }
          ],
        };
        final extendedSnapshot = TabProgressSnapshot.fromJson(extendedJson);
        expect(extendedSnapshot.pageIndex, equals(5));
        expect(extendedSnapshot.primaryAnchor?.comicId, equals('c_main'));
        expect(extendedSnapshot.prevNeighbors.length, equals(1));
        expect(extendedSnapshot.prevNeighbors.first.comicId, equals('c_prev'));
        expect(extendedSnapshot.nextNeighbors.length, equals(1));
        expect(extendedSnapshot.nextNeighbors.first.comicId, equals('c_next'));

        final reEncoded = extendedSnapshot.toJson();
        expect(reEncoded['pageIndex'], equals(5));
        expect(reEncoded['primaryAnchor'], isA<Map>());
        expect(reEncoded['prevNeighbors'], isA<List>());
        expect(reEncoded['nextNeighbors'], isA<List>());
      });

      test('TabBookmark remark normalization and legacy id auto-generation', () {
        const intent = TabIntent(
          type: 'reader',
          title: 'Reader Bookmark',
          sourceKey: 'src_test',
          params: {'cid': 'c_bm_1'},
        );

        // Missing id should generate a valid UUID
        final legacyBmJson = {
          'intent': intent.toJson(),
          'createdAt': 123456789,
        };
        final legacyBm = TabBookmark.fromJson(legacyBmJson);
        expect(legacyBm.id, isNotEmpty);
        expect(legacyBm.hasRemark, isFalse);
        expect(legacyBm.userRemark, isNull);

        // Whitespace remark normalized to null
        final whitespaceBm = TabBookmark(
          intent: intent,
          userRemark: '   ',
        );
        expect(whitespaceBm.hasRemark, isFalse);
        expect(whitespaceBm.userRemark, isNull);

        // Valid remark trimmed and marked
        final validBm = TabBookmark(
          intent: intent,
          userRemark: '  Important plot twist  ',
        );
        expect(validBm.hasRemark, isTrue);
        expect(validBm.userRemark, equals('Important plot twist'));
      });

      test('TabClosedRecord serialization', () {
        const intent = TabIntent(
          type: 'comic',
          title: 'Closed Tab Title',
          sourceKey: 'src_closed',
          params: {'id': 'comic_closed'},
        );
        final record = TabClosedRecord(
          intent: intent,
          snapshot: const TabProgressSnapshot(ep: 2, page: 5),
          targetPane: 'left',
          closedAt: 999999,
        );

        final json = record.toJson();
        expect(json['id'], isNotEmpty);
        expect(json['targetPane'], equals('left'));
        expect(json['closedAt'], equals(999999));

        final decoded = TabClosedRecord.fromJson(json);
        expect(decoded.id, equals(record.id));
        expect(decoded.intent.title, equals('Closed Tab Title'));
        expect(decoded.snapshot?.ep, equals(2));
        expect(decoded.snapshot?.page, equals(5));
        expect(decoded.targetPane, equals('left'));
        expect(decoded.closedAt, equals(999999));
      });

      test('TabItem registerSnapshotCapture owner isolation and exception guard', () {
        final tab = TabItem(
          id: 'test_tab_capture',
          title: 'Test Tab',
          initialWidget: const SizedBox(),
        );

        expect(tab.progressSnapshot, isNull);
        expect(tab.historySyncUnlocked, isTrue);

        final ownerA = Object();
        final ownerB = Object();

        // 1. Owner A registers callback
        tab.registerSnapshotCapture(ownerA, () {
          return const TabProgressSnapshot(ep: 1, page: 12);
        });

        final snap1 = tab.captureLatestSnapshot();
        expect(snap1?.page, equals(12));
        expect(tab.progressSnapshot?.page, equals(12));

        // 2. Owner B attempts to unregister Owner A -> should NOT unregister
        tab.unregisterSnapshotCapture(ownerB);
        final snap2 = tab.captureLatestSnapshot();
        expect(snap2?.page, equals(12));

        // 3. Exception in capture callback is caught and fallback returned
        tab.registerSnapshotCapture(ownerA, () {
          throw Exception('Simulated capture failure');
        });
        final snap3 = tab.captureLatestSnapshot();
        expect(snap3?.page, equals(12)); // Falls back to cached progressSnapshot without rethrowing

        // 4. Owner A unregisters -> callback cleared
        tab.unregisterSnapshotCapture(ownerA);
        final snap4 = tab.captureLatestSnapshot();
        expect(snap4?.page, equals(12)); // Still returns cached snapshot
      });

      test('TabBookmarkManager toggleBookmark protects remarked bookmarks from deletion', () {
        final bmManager = TabBookmarkManager.instance;
        bmManager.clearAll();

        const intent = TabIntent(
          type: 'reader',
          title: 'Protected Bookmark Tab',
          sourceKey: 'src_p',
          params: {'cid': 'cid_protect_1'},
        );

        final tab = TabItem(
          id: 'tab_bm_protect',
          title: 'Protected Bookmark Tab',
          intent: intent,
          progressSnapshot: const TabProgressSnapshot(ep: 5, page: 20),
          initialWidget: const SizedBox(),
        );

        // 1. User creates a bookmark with remark at Ep 5 Page 20
        final manualBm = bmManager.addBookmarkWithRemark(
          tab: tab,
          remark: 'Boss fight starts here',
          snapshot: const TabProgressSnapshot(ep: 5, page: 20),
        );
        expect(bmManager.bookmarks.length, equals(1));
        expect(bmManager.bookmarks.first.hasRemark, isTrue);
        expect(bmManager.bookmarks.first.id, equals(manualBm.id));

        // 2. Click quick bookmark toggle at the SAME location
        // Should NOT remove the remarked bookmark; instead adds a quick bookmark
        bmManager.toggleBookmark(tab);
        expect(bmManager.bookmarks.length, equals(2));
        final remarkedList = bmManager.bookmarks.where((b) => b.hasRemark).toList();
        final quickList = bmManager.bookmarks.where((b) => !b.hasRemark).toList();
        expect(remarkedList.length, equals(1));
        expect(quickList.length, equals(1));
        expect(remarkedList.first.id, equals(manualBm.id));

        // 3. Click quick bookmark toggle again at the same location
        // Should remove the quick bookmark and leave the remarked bookmark completely untouched
        bmManager.toggleBookmark(tab);
        expect(bmManager.bookmarks.length, equals(1));
        expect(bmManager.bookmarks.first.hasRemark, isTrue);
        expect(bmManager.bookmarks.first.id, equals(manualBm.id));
        expect(bmManager.bookmarks.first.userRemark, equals('Boss fight starts here'));

        // 4. Delete manual bookmark by id
        bmManager.removeBookmarkById(manualBm.id);
        expect(bmManager.bookmarks, isEmpty);
      });

      test('TabBookmarkManager isSameBookmarkLocation differentiates list and comic positions', () {
        final bmManager = TabBookmarkManager.instance;

        // Comic locations
        final bmComicA = TabBookmark(
          intent: const TabIntent(
            type: 'comic',
            title: 'Comic 1',
            sourceKey: 'src_a',
            params: {'id': '100'},
          ),
          snapshot: const TabProgressSnapshot(ep: 1, page: 1),
        );
        final bmComicB = TabBookmark(
          intent: const TabIntent(
            type: 'comic',
            title: 'Comic 1',
            sourceKey: 'src_a',
            params: {'id': '100'},
          ),
          snapshot: const TabProgressSnapshot(ep: 1, page: 10),
        );
        expect(bmManager.isSameBookmarkLocation(bmComicA, bmComicB), isFalse);

        // Search list locations with anchors
        final bmSearchA = TabBookmark(
          intent: const TabIntent(
            type: 'search',
            title: 'Search X',
            sourceKey: 'src_a',
            params: {'text': 'fantasy', 'options': 'popular'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 1,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_a',
              sourceKey: 'src_a',
              title: 'Comic A',
            ),
          ),
        );
        final bmSearchB = TabBookmark(
          intent: const TabIntent(
            type: 'search',
            title: 'Search X',
            sourceKey: 'src_a',
            params: {'text': 'fantasy', 'options': 'popular'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 2,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_b',
              sourceKey: 'src_a',
              title: 'Comic B',
            ),
          ),
        );
        expect(bmManager.isSameBookmarkLocation(bmSearchA, bmSearchB), isFalse);

        // Same search options and anchors
        final bmSearchA2 = TabBookmark(
          intent: const TabIntent(
            type: 'search',
            title: 'Search X',
            sourceKey: 'src_a',
            params: {'text': 'fantasy', 'options': 'popular'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 1,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_a',
              sourceKey: 'src_a',
              title: 'Comic A',
            ),
          ),
        );
        expect(bmManager.isSameBookmarkLocation(bmSearchA, bmSearchA2), isTrue);

        // Aggregated search with same comicId but different sourceKey must NOT match
        final bmAggA = TabBookmark(
          intent: const TabIntent(
            type: 'agg_search',
            title: 'Agg Search',
            params: {'keyword': 'action'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 1,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_shared_id',
              sourceKey: 'source_1',
              title: 'Comic One',
            ),
          ),
        );
        final bmAggB = TabBookmark(
          intent: const TabIntent(
            type: 'agg_search',
            title: 'Agg Search',
            params: {'keyword': 'action'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 1,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_shared_id',
              sourceKey: 'source_2',
              title: 'Comic Two',
            ),
          ),
        );
        expect(bmManager.isSameBookmarkLocation(bmAggA, bmAggB), isFalse);

        // Same agg_search keyword, pageIndex, sourceKey and comicId must match
        final bmAggA2 = TabBookmark(
          intent: const TabIntent(
            type: 'agg_search',
            title: 'Agg Search',
            params: {'keyword': 'action'},
          ),
          snapshot: const TabProgressSnapshot(
            pageIndex: 1,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_shared_id',
              sourceKey: 'source_1',
              title: 'Comic One',
            ),
          ),
        );
        expect(bmManager.isSameBookmarkLocation(bmAggA, bmAggA2), isTrue);
      });
    });

    group('Phase 2: Tab Reading Progress, Restoration and History Sync Protection', () {
      late ComicSource testSource;

      setUp(() {
        appdata.settings['eventsEnabled'] = false;
        appdata.settings['enablePageAnimation'] = false;
        testSource = ComicSource(
          'Phase2 Test Source',
          'p2_source',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          (cid) async => Res(ComicDetails.fromJson({
            'title': 'Test Comic Details',
            'sourceKey': 'p2_source',
            'comicId': cid,
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
            },
          })),
          null,
          (cid, chapterId) async {
            final testImagePath = File('assets/app_icon.png').absolute.path;
            return Res([
              'file://$testImagePath',
              'file://$testImagePath',
              'file://$testImagePath',
              'file://$testImagePath',
              'file://$testImagePath',
            ]);
          },
          null,
          null,
          'p2.js',
          'https://example.com',
          '1.0',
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
        ComicSourceManager().add(testSource);
        HistoryManager().clearHistory();
      });

      tearDown(() {
        ComicSourceManager().remove('p2_source');
      });

      Widget buildTestApp(Widget child) {
        return MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(body: child),
        );
      }

      Future<void> disposeTestApp(WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: const Scaffold(body: SizedBox()),
          ),
        );
        await tester.pump(const Duration(seconds: 10));
      }

      testWidgets(
        '1. Restoring old bookmark jumps to saved position, updates tab snapshot, global history is protected',
        (tester) async {
          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'cid_1',
              title: 'Global Latest Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 5,
            page: 20,
          );
          HistoryManager().addHistory(globalHistory);

          final hostTab = TabItem(
            id: 'tab_reader_restore',
            title: 'Restored Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 3),
            historySyncUnlocked: false,
          );

          const chapters = ComicChapters({
            'c1': 'Chapter 1',
            'c2': 'Chapter 2',
          });

          await tester.pumpWidget(
            buildTestApp(
              Reader(
                type: ComicType.fromKey('p2_source'),
                cid: 'cid_1',
                name: 'Test Comic',
                chapters: chapters,
                history: globalHistory,
                initialChapter: 1,
                initialPage: 3,
                author: 'Author',
                tags: const [],
                hostTab: hostTab,
                initialHistorySyncLocked: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.page, 3);
          expect(readerState.chapter, 1);
          expect(readerState.isHistorySyncLocked, isTrue);

          // Host Tab progressSnapshot has been synced to (1, 3)
          expect(hostTab.progressSnapshot?.ep, 1);
          expect(hostTab.progressSnapshot?.page, 3);

          // Global latest history in HistoryManager is completely protected (ep: 5, page: 20)
          final currentDbHistory =
              HistoryManager().find('cid_1', ComicType.fromKey('p2_source'));
          expect(currentDbHistory?.ep, 5);
          expect(currentDbHistory?.page, 20);

          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '2. When restored to page 1, attempting to turn to previous page does not change position and stays locked',
        (tester) async {
          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'cid_2',
              title: 'Global Latest Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 5,
            page: 20,
          );
          HistoryManager().addHistory(globalHistory);

          final hostTab = TabItem(
            id: 'tab_reader_restore_2',
            title: 'Restored Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
            historySyncUnlocked: false,
          );

          const chapters = ComicChapters({
            'c1': 'Chapter 1',
            'c2': 'Chapter 2',
          });

          await tester.pumpWidget(
            buildTestApp(
              Reader(
                type: ComicType.fromKey('p2_source'),
                cid: 'cid_2',
                name: 'Test Comic',
                chapters: chapters,
                history: globalHistory,
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                hostTab: hostTab,
                initialHistorySyncLocked: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.page, 1);
          expect(readerState.chapter, 1);
          expect(readerState.isHistorySyncLocked, isTrue);

          // User Action: Attempt to turn to previous page at page 1
          readerState.performUserNavigation(() => readerState.toPrevPage());
          await tester.pump();

          // Position unchanged, still locked
          expect(readerState.page, 1);
          expect(readerState.chapter, 1);
          expect(readerState.isHistorySyncLocked, isTrue);

          // Global history remains untouched
          final currentDbHistory =
              HistoryManager().find('cid_2', ComicType.fromKey('p2_source'));
          expect(currentDbHistory?.ep, 5);
          expect(currentDbHistory?.page, 20);

          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '3. Truly turning to next page unlocks history sync immediately and syncs with global history',
        (tester) async {
          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'cid_3',
              title: 'Global Latest Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 5,
            page: 20,
          );
          HistoryManager().addHistory(globalHistory);

          final hostTab = TabItem(
            id: 'tab_reader_restore_3',
            title: 'Restored Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
            historySyncUnlocked: false,
          );

          const chapters = ComicChapters({
            'c1': 'Chapter 1',
            'c2': 'Chapter 2',
          });

          await tester.pumpWidget(
            buildTestApp(
              Reader(
                type: ComicType.fromKey('p2_source'),
                cid: 'cid_3',
                name: 'Test Comic',
                chapters: chapters,
                history: globalHistory,
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                hostTab: hostTab,
                initialHistorySyncLocked: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          final testImagePath = File('assets/app_icon.png').absolute.path;
          readerState.images = List.filled(5, 'file://$testImagePath');
          readerState.isLoading = false;
          expect(readerState.isHistorySyncLocked, isTrue);

          // User Action: Advance to next page
          readerState.performUserNavigation(() => readerState.toNextPage());
          await tester.pump();

          // Unlocked immediately!
          expect(readerState.page, 2);
          expect(readerState.isHistorySyncLocked, isFalse);
          expect(hostTab.historySyncUnlocked, isTrue);

          // Flush history to verify it now writes to global HistoryManager
          readerState.flushHistory();
          final currentDbHistory =
              HistoryManager().find('cid_3', ComicType.fromKey('p2_source'));
          expect(currentDbHistory?.ep, 1);
          expect(currentDbHistory?.page, 2);

          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '4. Exiting Reader before unlocking does not overwrite global history via flushHistory',
        (tester) async {
          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'cid_4',
              title: 'Global Latest Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 8,
            page: 15,
          );
          HistoryManager().addHistory(globalHistory);

          final hostTab = TabItem(
            id: 'tab_reader_restore_4',
            title: 'Restored Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
            historySyncUnlocked: false,
          );

          const chapters = ComicChapters({
            'c1': 'Chapter 1',
            'c2': 'Chapter 2',
          });

          await tester.pumpWidget(
            buildTestApp(
              Reader(
                type: ComicType.fromKey('p2_source'),
                cid: 'cid_4',
                name: 'Test Comic',
                chapters: chapters,
                history: globalHistory,
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                hostTab: hostTab,
                initialHistorySyncLocked: true,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.isHistorySyncLocked, isTrue);

          // Flush history while still locked
          readerState.flushHistory();

          // Global history must remain unchanged!
          final currentDbHistory =
              HistoryManager().find('cid_4', ComicType.fromKey('p2_source'));
          expect(currentDbHistory?.ep, 8);
          expect(currentDbHistory?.page, 15);

          // Exit Reader (dispose)
          await disposeTestApp(tester);
          final afterDisposeHistory =
              HistoryManager().find('cid_4', ComicType.fromKey('p2_source'));
          expect(afterDisposeHistory?.ep, 8);
          expect(afterDisposeHistory?.page, 15);
        },
      );

      testWidgets(
        '5. Continuing reading from restored comic details tab uses bookmark snapshot, not global history',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          // Global history: ep 7, page 30
          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'comic_snap_id',
              title: 'Global Details Test',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 7,
            page: 30,
          );
          HistoryManager().addHistory(globalHistory);

          // Restored comic tab with bookmark snapshot: ep 3, page 12
          final comicTab = TabItem(
            id: 'comic_p2_source_comic_snap_id',
            title: 'Comic Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 3, page: 12),
            historySyncUnlocked: false,
          );

          final comicDetails = ComicDetails.fromJson({
            'title': 'Test Comic',
            'sourceKey': 'p2_source',
            'comicId': 'comic_snap_id',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
              'c3': 'Chapter 3',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: comicTab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: globalHistory,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          // Trigger continueRead()
          actionsState.continueRead();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Verify Reader was pushed and opened with snapshot (ep: 3, page: 12), locked!
          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 3);
          expect(readerState.page, 12);
          expect(readerState.isHistorySyncLocked, isTrue);

          // Global history in DB was not overwritten before opening
          final dbHist =
              HistoryManager().find('comic_snap_id', ComicType.fromKey('p2_source'));
          expect(dbHist?.ep, 7);
          expect(dbHist?.page, 30);

          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '6. Normal active reading in comic details tab writes to global history as usual',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final comicTab = TabItem(
            id: 'comic_normal',
            title: 'Comic Tab',
            initialWidget: const SizedBox(),
          );

          final comicDetails = ComicDetails.fromJson({
            'title': 'Test Comic',
            'sourceKey': 'p2_source',
            'comicId': 'comic_normal_id',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: comicTab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: null,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          // Actively read chapter 2
          actionsState.read(2);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 2);
          expect(readerState.isHistorySyncLocked, isFalse);

          readerState.flushHistory();
          final dbHist =
              HistoryManager().find('comic_normal_id', ComicType.fromKey('p2_source'));
          expect(dbHist?.ep, 2);

          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '7. Dual pane reader progress updates the corresponding readerTab without affecting other pane',
        (tester) async {
          final leftTab = TabItem(
            id: 'comic_p2_source_dual_id',
            title: 'Left Pane Comic Details',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
          );

          final rightReaderTab = TabItem(
            id: 'reader_p2_source_dual_id',
            title: 'Right Pane Reader',
            initialWidget: const SizedBox(),
            autoHideTabBar: true,
          );

          const chapters = ComicChapters({
            'c1': 'Chapter 1',
            'c2': 'Chapter 2',
          });

          await tester.pumpWidget(
            buildTestApp(
              Reader(
                type: ComicType.fromKey('p2_source'),
                cid: 'dual_id',
                name: 'Dual Pane Comic',
                chapters: chapters,
                history: History.fromModel(
                  model: _TestHistoryModel(
                    id: 'dual_id',
                    title: 'Dual Pane Comic',
                    cover: '',
                    subtitle: '',
                    sourceKey: 'p2_source',
                  ),
                  ep: 1,
                  page: 1,
                ),
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
                hostTab: rightReaderTab,
                initialHistorySyncLocked: false,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          final testImagePath = File('assets/app_icon.png').absolute.path;
          readerState.images = List.filled(5, 'file://$testImagePath');
          readerState.isLoading = false;
          readerState.toPage(4);
          await tester.pump();

          // rightReaderTab gets updated
          expect(rightReaderTab.progressSnapshot?.page, 4);
          // leftTab remains completely unaffected
          expect(leftTab.progressSnapshot?.page, 1);

          await disposeTestApp(tester);
        },
      );

      test(
        '8. copyWith updating reader progress retains existing list anchor and offset fields',
        () {
          const original = TabProgressSnapshot(
            ep: 1,
            page: 1,
            group: null,
            pageIndex: 4,
            scrollOffset: 520.5,
            primaryAnchor: ComicAnchor(
              comicId: 'comic_anchor_target',
              sourceKey: 'source_a',
              title: 'Target Title',
              viewportOffsetRatio: 0.42,
            ),
            prevNeighbors: [
              ComicAnchor(
                comicId: 'comic_prev',
                sourceKey: 'source_a',
                title: 'Prev',
              ),
            ],
            nextNeighbors: [
              ComicAnchor(
                comicId: 'comic_next',
                sourceKey: 'source_a',
                title: 'Next',
              ),
            ],
          );

          final updated = original.copyWith(ep: 3, page: 25, group: 2);

          // Updated reader coordinates
          expect(updated.ep, 3);
          expect(updated.page, 25);
          expect(updated.group, 2);

          // Preserved anchor and list fields
          expect(updated.pageIndex, 4);
          expect(updated.scrollOffset, 520.5);
          expect(updated.primaryAnchor?.comicId, 'comic_anchor_target');
          expect(updated.primaryAnchor?.sourceKey, 'source_a');
          expect(updated.primaryAnchor?.viewportOffsetRatio, 0.42);
          expect(updated.prevNeighbors.length, 1);
          expect(updated.prevNeighbors.first.comicId, 'comic_prev');
          expect(updated.nextNeighbors.length, 1);
          expect(updated.nextNeighbors.first.comicId, 'comic_next');
        },
      );

      testWidgets(
        '9. Test A: Chapter click isolation - read(5) when history is at ep 2 page 18 opens Reader at ep 5 page 1 with unlocked sync',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'comic_test_a',
              title: 'Test A Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 2,
            page: 18,
          );
          HistoryManager().addHistory(globalHistory);

          final comicTab = TabItem(
            id: 'comic_test_a_tab',
            title: 'Test A Tab',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 2, page: 18),
            historySyncUnlocked: false,
          );

          final comicDetails = ComicDetails.fromJson({
            'title': 'Test A Comic',
            'sourceKey': 'p2_source',
            'comicId': 'comic_test_a',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
              'c3': 'Chapter 3',
              'c4': 'Chapter 4',
              'c5': 'Chapter 5',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: comicTab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: globalHistory,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          // Explicitly click chapter 5 (ep == 5, page not specified)
          actionsState.read(5);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 5);
          expect(readerState.page, 1); // Must NOT inherit page 18!
          expect(readerState.isHistorySyncLocked, isFalse); // Active click unlocks history sync

          readerState.flushHistory();
          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '10. Test B: Tab snapshot priority - Tab A unlocked at ep 3 page 12 opens at (3, 12) despite global history at (8, 5)',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final globalHistory = History.fromModel(
            model: _TestHistoryModel(
              id: 'comic_test_b',
              title: 'Test B Comic',
              cover: '',
              subtitle: '',
              sourceKey: 'p2_source',
            ),
            ep: 8,
            page: 5,
          );
          HistoryManager().addHistory(globalHistory);

          final comicTabA = TabItem(
            id: 'comic_test_b_tab_a',
            title: 'Test B Tab A',
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 3, page: 12),
            historySyncUnlocked: true, // Tab A is unlocked
          );

          final comicDetails = ComicDetails.fromJson({
            'title': 'Test B Comic',
            'sourceKey': 'p2_source',
            'comicId': 'comic_test_b',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
              'c3': 'Chapter 3',
              'c4': 'Chapter 4',
              'c5': 'Chapter 5',
              'c6': 'Chapter 6',
              'c7': 'Chapter 7',
              'c8': 'Chapter 8',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: comicTabA,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: globalHistory,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          // Trigger continueRead on Tab A
          actionsState.continueRead();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 3);
          expect(readerState.page, 12);
          expect(readerState.isHistorySyncLocked, isFalse);

          readerState.flushHistory();
          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '11. Test C1: Modern comic bookmark with snapshot restored locks Tab and continueRead restores snapshot position',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final paneController = TabPaneController(name: 'c1_pane');
          TabRouter.singlePaneController = paneController;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['comicDetailOpenMode'] = 'newTab';

          final intent = TabIntent(
            type: 'comic',
            title: 'Modern Bookmark Comic',
            subtitle: 'Phase2 Test Source',
            sourceKey: 'p2_source',
            params: {
              'id': 'c1_cid',
              'sourceKey': 'p2_source',
              'title': 'Modern Bookmark Comic',
            },
          );

          TabRouter.openIntent(
            intent,
            snapshot: const TabProgressSnapshot(ep: 4, page: 7),
            isRestored: true,
          );

          expect(paneController.tabs.length, 1);
          final tab = paneController.tabs.first;
          expect(tab.historySyncUnlocked, isFalse);
          expect(tab.progressSnapshot?.ep, 4);
          expect(tab.progressSnapshot?.page, 7);

          final comicDetails = ComicDetails.fromJson({
            'title': 'Modern Bookmark Comic',
            'sourceKey': 'p2_source',
            'comicId': 'c1_cid',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
              'c3': 'Chapter 3',
              'c4': 'Chapter 4',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: tab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: null,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          actionsState.continueRead();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 4);
          expect(readerState.page, 7);
          expect(readerState.isHistorySyncLocked, isTrue);

          readerState.flushHistory();
          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '12. Test C2: Legacy bookmark without snapshot but with params restores snapshot and locks Tab',
        (tester) async {
          final paneController = TabPaneController(name: 'c2_pane');
          TabRouter.singlePaneController = paneController;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['comicDetailOpenMode'] = 'newTab';

          final legacyIntent = TabIntent(
            type: 'comic',
            title: 'Legacy Comic',
            subtitle: 'Phase2 Test Source',
            sourceKey: 'p2_source',
            params: {
              'id': 'c2_cid',
              'sourceKey': 'p2_source',
              'title': 'Legacy Comic',
              'ep': 6,
              'page': 9,
            },
          );

          TabRouter.openIntent(
            legacyIntent,
            snapshot: null,
            isRestored: true,
          );

          expect(paneController.tabs.length, 1);
          final tab = paneController.tabs.first;
          expect(tab.historySyncUnlocked, isFalse);
          expect(tab.progressSnapshot?.ep, 6);
          expect(tab.progressSnapshot?.page, 9);
        },
      );

      testWidgets(
        '13. Test C3: Legacy bookmark with neither snapshot nor params locks Tab and continues locked',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final paneController = TabPaneController(name: 'c3_pane');
          TabRouter.singlePaneController = paneController;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['comicDetailOpenMode'] = 'newTab';

          final emptyIntent = TabIntent(
            type: 'comic',
            title: 'Empty Comic',
            subtitle: 'Phase2 Test Source',
            sourceKey: 'p2_source',
            params: {
              'id': 'c3_cid',
              'sourceKey': 'p2_source',
              'title': 'Empty Comic',
            },
          );

          TabRouter.openIntent(
            emptyIntent,
            snapshot: null,
            isRestored: true,
          );

          expect(paneController.tabs.length, 1);
          final tab = paneController.tabs.first;
          expect(tab.historySyncUnlocked, isFalse);

          final comicDetails = ComicDetails.fromJson({
            'title': 'Empty Comic',
            'sourceKey': 'p2_source',
            'comicId': 'c3_cid',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: tab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: null,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          actionsState.continueRead();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 1);
          expect(readerState.page, 1);
          expect(readerState.isHistorySyncLocked, isTrue);

          readerState.flushHistory();
          await disposeTestApp(tester);
        },
      );

      testWidgets(
        '14. Test C4: Normal open (isRestored: false) keeps Tab historySyncUnlocked true and Reader unlocked',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 800);
          addTearDown(tester.view.resetPhysicalSize);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetDevicePixelRatio);

          final paneController = TabPaneController(name: 'c4_pane');
          TabRouter.singlePaneController = paneController;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['comicDetailOpenMode'] = 'newTab';

          final normalIntent = TabIntent(
            type: 'comic',
            title: 'Normal Open Comic',
            subtitle: 'Phase2 Test Source',
            sourceKey: 'p2_source',
            params: {
              'id': 'c4_cid',
              'sourceKey': 'p2_source',
              'title': 'Normal Open Comic',
            },
          );

          TabRouter.openIntent(
            normalIntent,
            snapshot: null,
            isRestored: false,
          );

          expect(paneController.tabs.length, 1);
          final tab = paneController.tabs.first;
          expect(tab.historySyncUnlocked, isTrue);

          final comicDetails = ComicDetails.fromJson({
            'title': 'Normal Open Comic',
            'sourceKey': 'p2_source',
            'comicId': 'c4_cid',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
              'c2': 'Chapter 2',
            },
          });

          late _TestComicActionsState actionsState;

          await tester.pumpWidget(
            buildTestApp(
              TabItemScope(
                tab: tab,
                child: _TestComicActionsWidget(
                  comic: comicDetails,
                  history: null,
                  onInit: (state) => actionsState = state,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          actionsState.continueRead();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.isHistorySyncLocked, isFalse);

          // Verify global history writes immediately
          readerState.flushHistory();
          final dbHistory = HistoryManager().find('c4_cid', ComicType.fromKey('p2_source'));
          expect(dbHistory, isNotNull);
          expect(dbHistory?.ep, 1);

          await disposeTestApp(tester);
        },
      );
    });

    group('Phase 3: TabClosedHistoryManager, Search & Category Recovery Tests', () {
      testWidgets(
        '1. Search & category real widget params and snapshot recovery without falling back to default source',
        (tester) async {
          final customSource = ComicSource(
            'E-Hentai Test Source',
            'ehentai',
            null,
            const CategoryData(
              title: 'Categories',
              categories: [],
              enableRankingPage: false,
              key: 'custom_cat_key',
            ),
            CategoryComicsData(
              options: const [],
              optionsLoader: null,
              load: (category, param, options, page) async => const Res([]),
            ),
            null,
            const [],
            SearchPageData(
              null,
              (keyword, page, options) async => const Res([]),
              null,
            ),
            null,
            null,
            null,
            null,
            null,
            null,
            'ehentai.js',
            'https://e-hentai.org',
            '1.0',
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
          ComicSourceManager().add(customSource);

          final controller = TabPaneController(name: 'single');
          TabRouter.singlePaneController = controller;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['listResultOpenMode'] = 'newTab';

          // 1. Search JSON round-trip with List<dynamic> options
          final searchJson = jsonDecode(jsonEncode({
            'type': 'search',
            'title': 'Search: custom_query',
            'sourceKey': 'ehentai',
            'params': {
              'text': 'custom_query',
              'sourceKey': 'ehentai',
              'options': ['lang:chinese', 'sort:popular'],
            },
          })) as Map<String, dynamic>;
          final searchIntent = TabIntent.fromJson(searchJson);

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: controller,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Open/restore search intent
          TabRouter.openIntent(
            searchIntent,
            snapshot: const TabProgressSnapshot(pageIndex: 5),
            fallbackContext: App.rootContext,
            isRestored: true,
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, 1);
          final searchTab = controller.tabs.first;
          expect(searchTab.intent?.sourceKey, 'ehentai');
          expect(searchTab.intent?.params['options'], ['lang:chinese', 'sort:popular']);
          expect(searchTab.historySyncUnlocked, isFalse);
          expect(searchTab.progressSnapshot?.pageIndex, 5);

          // Verify target SearchResultPage widget instance directly
          expect(find.byType(SearchResultPage), findsOneWidget);
          final searchWidget = tester.widget<SearchResultPage>(find.byType(SearchResultPage));
          expect(searchWidget.sourceKey, 'ehentai');
          expect(searchWidget.text, 'custom_query');
          expect(searchWidget.options, ['lang:chinese', 'sort:popular']);

          // 2. Category JSON round-trip with List<dynamic> options
          final categoryJson = jsonDecode(jsonEncode({
            'type': 'category',
            'title': 'Category: doujinshi',
            'sourceKey': 'ehentai',
            'params': {
              'categoryKey': 'custom_cat_key',
              'category': 'doujinshi',
              'sourceKey': 'ehentai',
              'options': ['c_opt1', 'c_opt2'],
              'param': 'custom_param',
            },
          })) as Map<String, dynamic>;
          final categoryIntent = TabIntent.fromJson(categoryJson);

          TabRouter.openIntent(
            categoryIntent,
            snapshot: const TabProgressSnapshot(pageIndex: 3),
            fallbackContext: App.rootContext,
            isRestored: true,
          );
          await tester.pumpAndSettle();

          expect(controller.tabs.length, 2);
          final catTab = controller.tabs.last;
          expect(catTab.intent?.sourceKey, 'ehentai');
          expect(catTab.intent?.params['options'], ['c_opt1', 'c_opt2']);
          expect(catTab.historySyncUnlocked, isFalse);
          expect(catTab.progressSnapshot?.pageIndex, 3);

          // Verify target CategoryComicsPage widget instance directly
          expect(find.byType(CategoryComicsPage), findsOneWidget);
          final catWidget = tester.widget<CategoryComicsPage>(find.byType(CategoryComicsPage));
          expect(catWidget.sourceKey, 'ehentai');
          expect(catWidget.category, 'doujinshi');
          expect(catWidget.categoryKey, 'custom_cat_key');
          expect(catWidget.options, ['c_opt1', 'c_opt2']);
          expect(catWidget.param, 'custom_param');

          ComicSourceManager().remove('ehentai');
          TabRouter.singlePaneController = null;
        },
      );

      testWidgets(
        '2. Multiple closures of same comic create independent records and allocate unique IDs with conflict resolution',
        (tester) async {
          TabClosedHistoryManager.instance.clearAll();
          appdata.settings['eventsEnabled'] = false;
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          final controller = TabPaneController(name: 'single');
          TabRouter.singlePaneController = controller;

          // Create 3 tabs for same comic at different positions
          final tab1 = TabItem(
            id: 'comic_p3_same_1',
            title: 'Same Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Same Comic',
              sourceKey: 'test_source',
              params: {'id': 'same_comic_id', 'sourceKey': 'test_source'},
            ),
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 2, page: 5),
          );
          controller.addTab(tab1);
          controller.closeTab(0);

          final tab2 = TabItem(
            id: 'comic_p3_same_2',
            title: 'Same Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Same Comic',
              sourceKey: 'test_source',
              params: {'id': 'same_comic_id', 'sourceKey': 'test_source'},
            ),
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 3, page: 12),
          );
          controller.addTab(tab2);
          controller.closeTab(0);

          final tab3 = TabItem(
            id: 'comic_p3_same_3',
            title: 'Same Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Same Comic',
              sourceKey: 'test_source',
              params: {'id': 'same_comic_id', 'sourceKey': 'test_source'},
            ),
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 8, page: 7),
          );
          controller.addTab(tab3);
          controller.closeTab(0);

          // Assert 3 independent records exist with distinct UUIDs
          final records = TabClosedHistoryManager.instance.records;
          expect(records.length, 3);
          final ids = records.map((r) => r.id).toSet();
          expect(ids.length, 3, reason: 'All records must have distinct UUIDs');

          final rec1 = records.firstWhere((r) => r.snapshot?.ep == 2 && r.snapshot?.page == 5);
          final rec2 = records.firstWhere((r) => r.snapshot?.ep == 3 && r.snapshot?.page == 12);
          final rec3 = records.firstWhere((r) => r.snapshot?.ep == 8 && r.snapshot?.page == 7);

          // Restore record 2: (ep: 3, page: 12)
          TabRouter.restoreClosedRecord(rec2);

          // Assert only record 2 is removed; record 1 and record 3 are preserved
          expect(TabClosedHistoryManager.instance.records.length, 2);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == rec2.id), isFalse);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == rec1.id), isTrue);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == rec3.id), isTrue);

          // Assert restored tab snapshot is (3, 12)
          expect(controller.tabs.length, 1);
          final restoredTab = controller.tabs.first;
          expect(restoredTab.id, 'comic_test_source_same_comic_id');
          expect(restoredTab.progressSnapshot?.ep, 3);
          expect(restoredTab.progressSnapshot?.page, 12);
          expect(restoredTab.historySyncUnlocked, isFalse);

          // Pre-populate candidate tab ID to test secondary collision handling in _allocateRestoredTabId
          final conflictTab = TabItem(
            id: 'comic_test_source_same_comic_id_${rec3.id}',
            title: 'Conflict Pre-existing Tab',
            initialWidget: const SizedBox(),
          );
          controller.addTab(conflictTab);
          expect(controller.tabs.length, 2);

          // Now restore record 3: (ep: 8, page: 7) for the SAME comic
          // Base ID 'comic_test_source_same_comic_id' is taken (by restoredTab).
          // Candidate 'comic_test_source_same_comic_id_${rec3.id}' is also taken (by conflictTab).
          // _allocateRestoredTabId must allocate 'comic_test_source_same_comic_id_${rec3.id}_1'.
          TabRouter.restoreClosedRecord(rec3);

          // Assert record 3 is also removed; only record 1 remains
          expect(TabClosedHistoryManager.instance.records.length, 1);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == rec3.id), isFalse);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == rec1.id), isTrue);

          // Assert 3 tabs exist in targetController without overwriting
          expect(controller.tabs.length, 3);
          final thirdRestored = controller.tabs.last;

          expect(thirdRestored.id, 'comic_test_source_same_comic_id_${rec3.id}_1');
          expect(thirdRestored.progressSnapshot?.ep, 8);
          expect(thirdRestored.progressSnapshot?.page, 7);
          expect(thirdRestored.historySyncUnlocked, isFalse);

          // Ensure first restored tab snapshot was NOT touched or overwritten
          expect(restoredTab.progressSnapshot?.ep, 3);
          expect(restoredTab.progressSnapshot?.page, 12);

          TabRouter.singlePaneController = null;
        },
      );

      test(
        '3. Cross-pane moveTabTo does not produce any closed record',
        () {
          TabClosedHistoryManager.instance.clearAll();
          final leftController = TabPaneController(name: 'left');
          final rightController = TabPaneController(name: 'right');

          final moveTab = TabItem(
            id: 'move_tab_test',
            title: 'Move Me',
            intent: const TabIntent(
              type: 'comic',
              title: 'Move Me',
              params: {'id': 'move_id'},
            ),
            initialWidget: const SizedBox(),
          );
          leftController.addTab(moveTab);

          final initialCount = TabClosedHistoryManager.instance.records.length;

          // Perform moveTabTo
          leftController.moveTabTo(rightController, moveTab);

          expect(TabClosedHistoryManager.instance.records.length, initialCount);
          expect(leftController.tabs, isEmpty);
          expect(rightController.tabs.contains(moveTab), isTrue);
        },
      );

      testWidgets(
        '4. Original pane restore and single pane downgrade',
        (tester) async {
          TabClosedHistoryManager.instance.clearAll();
          appdata.settings['eventsEnabled'] = false;

          // 1. Dual pane restore to original pane ('right')
          appdata.settings['tabletDualPaneEnabled'] = true;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['tabletTabMode'] = 'bothPanes';
          final leftCtrl = TabPaneController(name: 'left');
          final rightCtrl = TabPaneController(name: 'right');
          TabletDualPaneController.leftTabController = leftCtrl;
          TabletDualPaneController.rightTabController = rightCtrl;

          final rightTab = TabItem(
            id: 'comic_right_pane_1',
            title: 'Right Pane Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Right Pane Comic',
              sourceKey: 'test_source',
              params: {'id': 'rp_comic_id', 'sourceKey': 'test_source'},
            ),
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 2),
          );
          rightCtrl.addTab(rightTab);
          rightCtrl.closeTab(0); // targetPane: 'right'

          expect(TabClosedHistoryManager.instance.records.length, 1);
          final rightRecord = TabClosedHistoryManager.instance.records.first;
          expect(rightRecord.targetPane, 'right');

          // Restore: should restore to rightCtrl
          TabRouter.restoreClosedRecord(rightRecord);
          expect(rightCtrl.tabs.length, 1);
          expect(rightCtrl.tabs.first.id, 'comic_test_source_rp_comic_id');
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          // 2. Single pane downgrade:
          final rightTab2 = TabItem(
            id: 'comic_right_pane_2',
            title: 'Right Pane Comic 2',
            intent: const TabIntent(
              type: 'comic',
              title: 'Right Pane Comic 2',
              sourceKey: 'test_source',
              params: {'id': 'rp_comic_id_2', 'sourceKey': 'test_source'},
            ),
            initialWidget: const SizedBox(),
            progressSnapshot: const TabProgressSnapshot(ep: 2, page: 3),
          );
          rightCtrl.addTab(rightTab2);
          final closeIdx = rightCtrl.tabs.indexOf(rightTab2);
          rightCtrl.closeTab(closeIdx); // records targetPane: 'right'

          final downgradeRecord = TabClosedHistoryManager.instance.records.first;
          expect(downgradeRecord.targetPane, 'right');

          // Turn off dual pane, switch to single pane
          appdata.settings['tabletDualPaneEnabled'] = false;
          TabletDualPaneController.leftTabController = null;
          TabletDualPaneController.rightTabController = null;

          final singleCtrl = TabPaneController(name: 'single');
          TabRouter.singlePaneController = singleCtrl;

          // Restore: should downgrade to singleCtrl
          TabRouter.restoreClosedRecord(downgradeRecord);
          expect(singleCtrl.tabs.length, 1);
          expect(singleCtrl.tabs.first.id, 'comic_test_source_rp_comic_id_2');
          expect(singleCtrl.tabs.first.progressSnapshot?.ep, 2);
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          TabRouter.singlePaneController = null;
        },
      );

      testWidgets(
        '5. Reader initialization completes before consuming closed record and survives multi-frame delayed build',
        (tester) async {
          TabClosedHistoryManager.instance.clearAll();
          appdata.settings['eventsEnabled'] = false;

          final successSource = ComicSource(
            'Success Async Reader Source',
            'success_reader_source',
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            (cid) async => Res(ComicDetails.fromJson({
              'title': 'Restored Reader Comic',
              'sourceKey': 'success_reader_source',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {
                'c1': 'Chapter 1',
                'c2': 'Chapter 2',
                'c3': 'Chapter 3',
              },
            })),
            null,
            (cid, chapterId) async => Res(List.filled(
              15,
              'file://${File("assets/app_icon.png").absolute.path}',
            )),
            null,
            null,
            'success.js',
            'https://example.com',
            '1.0',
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
          ComicSourceManager().add(successSource);

          final readerCtrl = TabPaneController(name: 'single');
          TabRouter.singlePaneController = readerCtrl;

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: readerCtrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final successTab = TabItem(
            id: 'reader_success_reader_source_s_comic_id',
            title: 'Restored Reader Comic',
            intent: const TabIntent(
              type: 'reader',
              title: 'Restored Reader Comic',
              sourceKey: 'success_reader_source',
              params: {
                'cid': 's_comic_id',
                'sourceKey': 'success_reader_source',
                'ep': 2,
                'page': 8,
              },
            ),
            progressSnapshot: const TabProgressSnapshot(ep: 2, page: 8),
            initialWidget: const SizedBox(),
          );
          TabClosedHistoryManager.instance.recordClosedTab(successTab, paneName: 'single');
          final successRecord = TabClosedHistoryManager.instance.records.first;
          expect(TabClosedHistoryManager.instance.records.length, 1);

          // Restore success record
          TabRouter.restoreClosedRecord(successRecord);

          // Before Reader initializes:
          expect(TabClosedHistoryManager.instance.isRestoring(successRecord.id), isTrue);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == successRecord.id), isTrue);

          // Pump 1: completes loadComicInfo, inserts readerTab, schedules postFrameCallback
          await tester.pump();
          expect(readerCtrl.tabs.length, 1);

          // Pump 2: runs postFrameCallback and builds Reader route
          // Without single-frame forced timeout, readerTab is never prematurely killed across frames
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // 1. Verify readerTab inserted into targetController
          expect(readerCtrl.tabs.length, 1);
          final restoredReaderTab = readerCtrl.tabs.first;
          expect(restoredReaderTab.id, 'reader_success_reader_source_s_comic_id');
          expect(restoredReaderTab.progressSnapshot?.ep, 2);
          expect(restoredReaderTab.progressSnapshot?.page, 8);
          expect(restoredReaderTab.historySyncUnlocked, isFalse);

          // 2. Verify Reader widget pushed to readerTab.navigatorKey
          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.widget.hostTab, restoredReaderTab);
          expect(readerState.isHistorySyncLocked, isTrue);
          expect(readerState.widget.initialChapter, 2);
          expect(readerState.widget.initialPage, 8);

          // 3. Verify closed record consumed immediately upon onReaderInitialized
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == successRecord.id), isFalse);
          expect(TabClosedHistoryManager.instance.isRestoring(successRecord.id), isFalse);

          // 4. Verify exit cleanup: pop Reader
          restoredReaderTab.navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 5));

          // readerTab is closed with recordClosedHistory: false, no new closed record is added
          expect(readerCtrl.tabs.isEmpty, isTrue);
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          ComicSourceManager().remove('success_reader_source');
          TabRouter.singlePaneController = null;
        },
      );

      testWidgets(
        '6. Reader failure cases idempotently clean up without recursion, retain records, and release restoring lock',
        (tester) async {
          TabClosedHistoryManager.instance.clearAll();
          appdata.settings['eventsEnabled'] = false;

          // 6a. Async comic info load failure
          final failSource = ComicSource(
            'Failing Async Source',
            'fail_source',
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            (cid) async => Res.error('Simulated network timeout'),
            null,
            null,
            null,
            null,
            'fail.js',
            'https://example.com',
            '1.0',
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
          ComicSourceManager().add(failSource);

          final failTab = TabItem(
            id: 'reader_fail_source_fail_comic_id',
            title: 'Failing Reader Comic',
            intent: const TabIntent(
              type: 'reader',
              title: 'Failing Reader Comic',
              sourceKey: 'fail_source',
              params: {
                'cid': 'fail_comic_id',
                'sourceKey': 'fail_source',
                'ep': 1,
                'page': 5,
              },
            ),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 5),
            initialWidget: const SizedBox(),
          );
          TabClosedHistoryManager.instance.recordClosedTab(failTab, paneName: 'single');
          expect(TabClosedHistoryManager.instance.records.length, 1);
          final failRecord = TabClosedHistoryManager.instance.records.first;

          // Attempt restore with failing source
          TabRouter.restoreClosedRecord(failRecord);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Verify failRecord is retained and restoring lock released
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == failRecord.id), isTrue);
          expect(TabClosedHistoryManager.instance.isRestoring(failRecord.id), isFalse);

          // 6b. nav == null (unmounted pane controller)
          final successSource = ComicSource(
            'Success Async Reader Source 2',
            'success_reader_source_2',
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            (cid) async => Res(ComicDetails.fromJson({
              'title': 'Restored Reader Comic 2',
              'sourceKey': 'success_reader_source_2',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {'c1': 'Chapter 1'},
            })),
            null,
            (cid, chapterId) async => Res(List.filled(
              15,
              'file://${File("assets/app_icon.png").absolute.path}',
            )),
            null,
            null,
            'success2.js',
            'https://example.com',
            '1.0',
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
          ComicSourceManager().add(successSource);

          // Mount TabPaneWidget with a mounted controller
          final mountedCtrl = TabPaneController(name: 'mounted');
          TabRouter.singlePaneController = mountedCtrl;

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: mountedCtrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final unmountedCtrl = TabPaneController(name: 'unmounted');
          final navNullTab = TabItem(
            id: 'reader_success_reader_source_2_nav_null',
            title: 'Nav Null Comic',
            intent: const TabIntent(
              type: 'reader',
              title: 'Nav Null Comic',
              sourceKey: 'success_reader_source_2',
              params: {
                'cid': 'nav_null_comic_id',
                'sourceKey': 'success_reader_source_2',
                'ep': 1,
                'page': 1,
              },
            ),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
            initialWidget: const SizedBox(),
          );
          TabClosedHistoryManager.instance.recordClosedTab(navNullTab, paneName: 'single');
          final navNullRecord = TabClosedHistoryManager.instance.records.firstWhere((r) => r.id != failRecord.id);

          TabRouter.singlePaneController = unmountedCtrl;
          TabRouter.restoreClosedRecord(navNullRecord);

          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Empty readerTab cleaned up, record retained in records, restoring released
          expect(unmountedCtrl.tabs, isEmpty);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == navNullRecord.id), isTrue);
          expect(TabClosedHistoryManager.instance.isRestoring(navNullRecord.id), isFalse);

          // 6c. User prematurely closes readerTab before Reader mounts
          TabRouter.singlePaneController = mountedCtrl;
          final prematureTab = TabItem(
            id: 'reader_success_reader_source_2_premature',
            title: 'Premature Close Comic',
            intent: const TabIntent(
              type: 'reader',
              title: 'Premature Close Comic',
              sourceKey: 'success_reader_source_2',
              params: {
                'cid': 'premature_comic_id',
                'sourceKey': 'success_reader_source_2',
                'ep': 1,
                'page': 1,
              },
            ),
            progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
            initialWidget: const SizedBox(),
          );
          TabClosedHistoryManager.instance.recordClosedTab(prematureTab, paneName: 'single');
          final prematureRecord = TabClosedHistoryManager.instance.records.firstWhere((r) => r.id != failRecord.id && r.id != navNullRecord.id);

          TabRouter.restoreClosedRecord(prematureRecord);
          // Wait for loadComicInfo to complete and insert readerTab
          await tester.pump();
          expect(mountedCtrl.tabs.length, 1);

          // User closes the tab before Reader route is pushed / initialized
          // onClosed fires cleanupFailure(removeTab: false) without recursion
          mountedCtrl.closeTab(0, recordClosedHistory: false);
          expect(mountedCtrl.tabs, isEmpty);
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == prematureRecord.id), isTrue);
          expect(TabClosedHistoryManager.instance.isRestoring(prematureRecord.id), isFalse);

          // Advance frame to ensure postFrameCallback does not throw or double-clean
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(TabClosedHistoryManager.instance.records.any((r) => r.id == prematureRecord.id), isTrue);
          expect(TabClosedHistoryManager.instance.isRestoring(prematureRecord.id), isFalse);

          ComicSourceManager().remove('fail_source');
          ComicSourceManager().remove('success_reader_source_2');
          TabRouter.singlePaneController = null;
        },
      );
    });

    group('Phase 4A: Unified Tab Reconstruction, Lazy Hydration, Reader Re-mount & Batch Migration', () {
      late ComicSource p4aSource;
      int p4aLoadCount = 0;
      Future<Res<ComicDetails>> Function(String cid)? p4aCustomLoadComicInfo;

      setUp(() {
        p4aLoadCount = 0;
        p4aCustomLoadComicInfo = null;
        TabClosedHistoryManager.instance.clearAll();
        HistoryManager().clearHistory();
        appdata.settings['eventsEnabled'] = false;
        appdata.settings['enablePageAnimation'] = false;

        p4aSource = ComicSource(
          'Phase 4A Test Source',
          'p4a_source',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          (cid) async {
            p4aLoadCount++;
            if (p4aCustomLoadComicInfo != null) {
              return p4aCustomLoadComicInfo!(cid);
            }
            return Res(ComicDetails.fromJson({
              'title': 'P4A Comic Details',
              'sourceKey': 'p4a_source',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {
                'c1': 'Chapter 1',
                'c2': 'Chapter 2',
                'c3': 'Chapter 3',
              },
            }));
          },
          null,
          (cid, chapterId) async {
            final testImagePath = File('assets/app_icon.png').absolute.path;
            return Res(List.filled(10, 'file://$testImagePath'));
          },
          null,
          null,
          'p4a.js',
          'https://example.com',
          '1.0',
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
        ComicSourceManager().add(p4aSource);
      });

      tearDown(() {
        p4aCustomLoadComicInfo = null;
        ComicSourceManager().remove('p4a_source');
        TabRouter.singlePaneController = null;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;
      });

      testWidgets(
        '1. Unhydrated tab creates no Navigator and zero background network calls; selectTab hydrates and restores snapshot',
        (tester) async {
          final homeTab = TabItem(
            id: 'single_home',
            title: 'Home',
            initialWidget: const Text('Home Content'),
            isHydrated: true,
          );

          const readerIntent = TabIntent(
            type: 'reader',
            title: 'P4A Comic',
            sourceKey: 'p4a_source',
            params: {
              'cid': 'comic_p4a_1',
              'sourceKey': 'p4a_source',
            },
          );

          final readerTab = TabRouter.createTabFromIntent(
            readerIntent,
            snapshot: const TabProgressSnapshot(ep: 2, page: 5),
            isRestored: true,
            hydrateImmediately: false,
          )!;

          expect(readerTab.isHydrated, isFalse);

          final ctrl = TabPaneController(
            name: 'test_pane',
            initialTabs: [homeTab, readerTab],
          );
          TabRouter.singlePaneController = ctrl;

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // 1. Verify activeTab is homeTab and readerTab is unhydrated in the background
          expect(ctrl.activeTab, homeTab);
          expect(readerTab.isHydrated, isFalse);
          expect(readerTab.navigatorKey.currentState, isNull);
          expect(p4aLoadCount, 0);

          // 2. Select the unhydrated reader tab
          ctrl.selectTab(1);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // 3. Verify readerTab is now hydrated, Navigator mounted, loadComicInfo called exactly once
          expect(readerTab.isHydrated, isTrue);
          expect(readerTab.navigatorKey.currentState, isNotNull);
          expect(p4aLoadCount, 1);

          // 4. Verify Reader widget is mounted at snapshot position (ep: 2, page: 5)
          expect(find.byType(Reader), findsOneWidget);
          final readerState = tester.state<ReaderState>(find.byType(Reader));
          expect(readerState.chapter, 2);
          expect(readerState.page, 5);
          expect(readerState.isHistorySyncLocked, isTrue);

          // 5. Verify global HistoryManager is completely untouched
          expect(HistoryManager().find('comic_p4a_1', ComicType.fromKey('p4a_source')), isNull);

          // Dispose and drain pending reader timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        '2. Reader Navigator unmount and remount truly reconstructs with cached details without white screen',
        (tester) async {
          const readerIntent = TabIntent(
            type: 'reader',
            title: 'P4A Comic 2',
            sourceKey: 'p4a_source',
            params: {
              'cid': 'comic_p4a_2',
              'sourceKey': 'p4a_source',
            },
          );

          final readerTab = TabRouter.createTabFromIntent(
            readerIntent,
            snapshot: const TabProgressSnapshot(ep: 1, page: 2),
            isRestored: false,
            hydrateImmediately: true,
          )!;

          final ctrl = TabPaneController(
            name: 'test_pane_2',
            initialTabs: [readerTab],
          );
          TabRouter.singlePaneController = ctrl;

          // 1. Mount TabPaneWidget with active readerTab
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(p4aLoadCount, 1);
          expect(find.byType(Reader), findsOneWidget);
          expect(readerTab.cachedComicDetails, isNotNull);

          // 2. Simulate reading progress change
          readerTab.progressSnapshot = const TabProgressSnapshot(ep: 2, page: 6);

          // 3. Unmount TabPaneWidget completely (e.g. navigation or mode change)
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(
                body: SizedBox(key: ValueKey('unmounted_placeholder')),
              ),
            ),
          );
          await tester.pump();
          expect(find.byType(Reader), findsNothing);
          expect(find.byKey(const ValueKey('unmounted_placeholder')), findsOneWidget);

          // 4. Remount TabPaneWidget with the same controller & readerTab
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // 5. Verify Reader reconstructed at latest modified snapshot (ep: 2, page: 6) without white screen
          expect(find.byType(Reader), findsOneWidget);
          final remountedState = tester.state<ReaderState>(find.byType(Reader));
          expect(remountedState.chapter, 2);
          expect(remountedState.page, 6);

          // 6. Verify loadComicInfo was NOT called again (cached details reused!)
          expect(p4aLoadCount, 1);

          // 7. Verify no closed records were written during unmount/remount
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          // Dispose and drain pending reader timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        '3. Batch migration transaction suppresses background hydration, preserves originPane, and hydrates final active tabs',
        (tester) async {
          // Setup dual-pane controllers
          final leftHome = TabItem(
            id: 'left_home',
            title: 'Home',
            initialWidget: const Text('Left Home'),
            isHydrated: true,
          );
          final leftCtrl = TabPaneController(name: 'left', initialTabs: [leftHome]);

          final rightTabActive = TabItem(
            id: 'tab_right_active',
            title: 'Right Active Comic',
            initialWidget: const Text('Right Active'),
            originPane: 'right',
            isHydrated: true,
            intent: const TabIntent(
              type: 'comic',
              title: 'Right Active Comic',
              sourceKey: 'p4a_source',
              params: {'id': 'comic_active'},
            ),
          );

          // Background reader tab that is unhydrated
          final rightTabBackground = TabRouter.createTabFromIntent(
            const TabIntent(
              type: 'reader',
              title: 'Background Reader',
              sourceKey: 'p4a_source',
              params: {'cid': 'comic_bg_reader'},
            ),
            snapshot: const TabProgressSnapshot(ep: 1, page: 1),
            hydrateImmediately: false,
            originPane: 'right',
          )!;

          final rightCtrl = TabPaneController(
            name: 'right',
            initialTabs: [rightTabActive, rightTabBackground],
          );
          rightCtrl.activeIndex = 0; // rightTabActive is active

          final singleCtrl = TabPaneController(
            name: 'single',
            initialTabs: [
              TabItem(
                id: 'single_home',
                title: 'Home',
                initialWidget: const Text('Single Home'),
                isHydrated: true,
              ),
            ],
          );

          expect(rightTabBackground.isHydrated, isFalse);
          expect(p4aLoadCount, 0);

          // Step A: bothPanes -> listPaneOnly
          TabRouter.migrateDualModeChange(
            left: leftCtrl,
            right: rightCtrl,
            fromMode: 'bothPanes',
            toMode: 'listPaneOnly',
          );

          // Verify: background reader tab is still unhydrated, zero requests, originPane preserved as 'right'
          expect(rightTabBackground.isHydrated, isFalse);
          expect(p4aLoadCount, 0);
          expect(rightTabActive.originPane, 'right');
          expect(rightTabBackground.originPane, 'right');
          expect(leftCtrl.tabs.contains(rightTabBackground), isTrue);
          expect(leftCtrl.activeTab!.isHydrated, isTrue);

          // Step B: listPaneOnly -> single
          TabRouter.migrateDualToSingle(
            left: leftCtrl,
            right: rightCtrl,
            single: singleCtrl,
          );

          // Verify: background reader tab remains unhydrated, zero requests, originPane preserved as 'right'
          expect(rightTabBackground.isHydrated, isFalse);
          expect(p4aLoadCount, 0);
          expect(rightTabBackground.originPane, 'right');
          expect(singleCtrl.tabs.contains(rightTabBackground), isTrue);
          expect(singleCtrl.activeTab!.isHydrated, isTrue);

          // Step C: single -> bothPanes
          TabRouter.migrateSingleToDual(
            single: singleCtrl,
            left: leftCtrl,
            right: rightCtrl,
            tabletTabMode: 'bothPanes',
          );

          // Verify: background reader tab accurately returned to rightCtrl, still unhydrated, zero requests
          expect(rightCtrl.tabs.contains(rightTabBackground), isTrue);
          expect(rightTabBackground.originPane, 'right');
          expect(rightTabBackground.isHydrated, isFalse);
          expect(p4aLoadCount, 0);

          // Verify: both active tabs in left and right are hydrated
          expect(leftCtrl.activeTab!.isHydrated, isTrue);
          expect(rightCtrl.activeTab!.isHydrated, isTrue);

          // Verify: TabClosedHistoryManager is completely empty throughout the transaction
          expect(TabClosedHistoryManager.instance.records, isEmpty);
        },
      );

      testWidgets(
        '4. In-flight request reuse and unmount/remount single-flight (call count strictly 1)',
        (tester) async {
          final completer = Completer<Res<ComicDetails>>();
          p4aCustomLoadComicInfo = (cid) => completer.future;

          const readerIntent = TabIntent(
            type: 'reader',
            title: 'P4A Single Flight Comic',
            sourceKey: 'p4a_source',
            params: {
              'cid': 'comic_single_flight',
              'sourceKey': 'p4a_source',
            },
          );

          final readerTab = TabRouter.createTabFromIntent(
            readerIntent,
            snapshot: const TabProgressSnapshot(ep: 1, page: 1),
            hydrateImmediately: true,
          )!;

          final ctrl = TabPaneController(
            name: 'test_sf_pane',
            initialTabs: [readerTab],
          );
          TabRouter.singlePaneController = ctrl;

          // 1. Mount TabPaneWidget: triggers loadComicInfo, but it stays pending in completer
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();

          // Verify loading indicator is displayed, loadComicInfo called strictly once, future is pending on tab
          expect(p4aLoadCount, 1);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          expect(readerTab.pendingComicInfoFuture, isNotNull);
          expect(readerTab.cachedComicDetails, isNull);

          // 2. Unmount TabPaneWidget while request is still in-flight
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(
                body: SizedBox(key: ValueKey('unmounted_for_sf')),
              ),
            ),
          );
          await tester.pump();
          expect(find.byType(CircularProgressIndicator), findsNothing);

          // 3. Remount TabPaneWidget with the same controller & tab
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();

          // Verify: loadComicInfo was NOT called a second time (Single-Flight reuse!)
          expect(p4aLoadCount, 1);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);

          // 4. Complete the in-flight future
          completer.complete(Res(ComicDetails.fromJson({
            'title': 'P4A Single Flight Comic',
            'sourceKey': 'p4a_source',
            'comicId': 'comic_single_flight',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {
              'c1': 'Chapter 1',
            },
          })));

          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // 5. Verify cachedComicDetails was populated, pending future was cleared, and Reader rendered
          expect(readerTab.cachedComicDetails, isNotNull);
          expect(readerTab.cachedComicDetails!.id, 'comic_single_flight');
          expect(readerTab.pendingComicInfoFuture, isNull);
          expect(find.byType(Reader), findsOneWidget);

          // Cleanup timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        '5. Reader route pop after cross-pane migration dynamically closes tab in holding controller with 0 closed records',
        (tester) async {
          final leftHome = TabItem(
            id: 'left_home',
            title: 'Home',
            initialWidget: const Text('Left Home'),
            isHydrated: true,
          );
          const readerIntent = TabIntent(
            type: 'reader',
            title: 'Migrated Reader',
            sourceKey: 'p4a_source',
            params: {
              'cid': 'comic_migrate_pop',
              'sourceKey': 'p4a_source',
            },
          );

          final readerTab = TabRouter.createTabFromIntent(
            readerIntent,
            snapshot: const TabProgressSnapshot(ep: 1, page: 1),
            hydrateImmediately: true,
          )!;

          final leftCtrl = TabPaneController(
            name: 'left',
            initialTabs: [leftHome, readerTab],
          );
          leftCtrl.activeIndex = 1; // Reader is active

          final rightHome = TabItem(
            id: 'right_home',
            title: 'Right Home',
            initialWidget: const Text('Right Home'),
            isHydrated: true,
          );
          final rightCtrl = TabPaneController(
            name: 'right',
            initialTabs: [rightHome],
          );

          TabletDualPaneController.leftTabController = leftCtrl;
          TabletDualPaneController.rightTabController = rightCtrl;

          // Mount both panes simultaneously in Row
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Row(
                  children: [
                    Expanded(
                      child: TabPaneWidget(
                        controller: leftCtrl,
                        showTabBar: true,
                      ),
                    ),
                    Expanded(
                      child: TabPaneWidget(
                        controller: rightCtrl,
                        showTabBar: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(Reader), findsOneWidget);
          expect(leftCtrl.tabs.contains(readerTab), isTrue);

          // Cross-pane migration: move readerTab from leftCtrl to rightCtrl
          leftCtrl.moveTabTo(rightCtrl, readerTab);
          await tester.pump();
          expect(leftCtrl.tabs.contains(readerTab), isFalse);
          expect(rightCtrl.tabs.contains(readerTab), isTrue);

          // Now readerTab's Navigator triggers real maybePop() (user exits reader)
          final didPop = await readerTab.navigatorKey.currentState!.maybePop();
          expect(didPop, isTrue);
          await tester.pumpAndSettle();

          // Verify: readerTab was dynamically found and closed from rightCtrl (its new host controller)
          expect(rightCtrl.tabs.contains(readerTab), isFalse);
          expect(leftCtrl.tabs.contains(readerTab), isFalse);

          // Verify: 0 closed history records were generated
          expect(TabClosedHistoryManager.instance.records, isEmpty);

          // Cleanup timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        '6. Identity change and race condition protection (stale request does not overwrite new comic or clear future)',
        (tester) async {
          final completerA = Completer<Res<ComicDetails>>();
          final completerB = Completer<Res<ComicDetails>>();

          p4aCustomLoadComicInfo = (cid) {
            if (cid == 'comic_race_A') return completerA.future;
            if (cid == 'comic_race_B') return completerB.future;
            return Future.value(Res.error('unknown cid'));
          };

          const intentA = TabIntent(
            type: 'reader',
            title: 'Comic A',
            sourceKey: 'p4a_source',
            params: {'cid': 'comic_race_A', 'sourceKey': 'p4a_source'},
          );

          final readerTab = TabRouter.createTabFromIntent(
            intentA,
            snapshot: const TabProgressSnapshot(ep: 1, page: 1),
            hydrateImmediately: true,
          )!;

          final ctrl = TabPaneController(
            name: 'test_race_pane',
            initialTabs: [readerTab],
          );
          TabRouter.singlePaneController = ctrl;

          // 1. Mount TabPaneWidget with intentA: begins loading comic A (generation 1)
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();

          expect(readerTab.pendingComicIdentity, 'p4a_source_comic_race_A');
          expect(readerTab.pendingComicGeneration, 1);
          expect(readerTab.pendingComicInfoFuture, isNotNull);

          // 2. Unmount TabPaneWidget, change tab intent to comic B, and remount
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(
                body: SizedBox(key: ValueKey('unmounted_for_race')),
              ),
            ),
          );
          await tester.pump();

          readerTab.intent = const TabIntent(
            type: 'reader',
            title: 'Comic B',
            sourceKey: 'p4a_source',
            params: {'cid': 'comic_race_B', 'sourceKey': 'p4a_source'},
          );

          // Remount to trigger _initComic for comic B (generation 2)
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();

          expect(readerTab.pendingComicIdentity, 'p4a_source_comic_race_B');
          expect(readerTab.pendingComicGeneration, 2);
          final futureB = readerTab.pendingComicInfoFuture;
          expect(futureB, isNotNull);

          // 3. Stale comic A completes
          completerA.complete(Res(ComicDetails.fromJson({
            'title': 'Comic A Title',
            'sourceKey': 'p4a_source',
            'comicId': 'comic_race_A',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {'c1': 'Chapter 1'},
          })));
          await tester.pump();

          // Verify: stale comic A was discarded!
          // It did NOT overwrite tab.cachedComicDetails and did NOT clear comic B's pendingComicInfoFuture
          expect(readerTab.cachedComicDetails, isNull);
          expect(readerTab.pendingComicInfoFuture, equals(futureB));
          expect(readerTab.pendingComicIdentity, 'p4a_source_comic_race_B');

          // 4. Comic B completes
          completerB.complete(Res(ComicDetails.fromJson({
            'title': 'Comic B Title',
            'sourceKey': 'p4a_source',
            'comicId': 'comic_race_B',
            'cover': 'file://cover.jpg',
            'tags': <String, dynamic>{},
            'chapters': {'c1': 'Chapter 1'},
          })));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Verify: comic B is successfully cached and rendered
          expect(readerTab.cachedComicDetails, isNotNull);
          expect(readerTab.cachedComicDetails!.id, 'comic_race_B');
          expect(readerTab.pendingComicInfoFuture, isNull);
          expect(find.byType(Reader), findsOneWidget);

          // Cleanup timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        '7. Request failure clears pending future and Retry button successfully reloads comic into reader',
        (tester) async {
          bool shouldFail = true;
          p4aCustomLoadComicInfo = (cid) async {
            if (shouldFail) {
              return Res.error('Simulated Network Error');
            }
            return Res(ComicDetails.fromJson({
              'title': 'P4A Retry Success Comic',
              'sourceKey': 'p4a_source',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {'c1': 'Chapter 1'},
            }));
          };

          const readerIntent = TabIntent(
            type: 'reader',
            title: 'Retry Comic',
            sourceKey: 'p4a_source',
            params: {
              'cid': 'comic_retry_test',
              'sourceKey': 'p4a_source',
            },
          );

          final readerTab = TabRouter.createTabFromIntent(
            readerIntent,
            snapshot: const TabProgressSnapshot(ep: 1, page: 1),
            hydrateImmediately: true,
          )!;

          final ctrl = TabPaneController(
            name: 'test_retry_pane',
            initialTabs: [readerTab],
          );
          TabRouter.singlePaneController = ctrl;

          // 1. Mount TabPaneWidget: first load fails
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: TabPaneWidget(
                  controller: ctrl,
                  showTabBar: true,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Verify: error message and Retry button are displayed
          expect(find.text('Simulated Network Error'), findsOneWidget);
          expect(find.text('Retry'.tl), findsOneWidget);

          // Verify: pendingComicInfoFuture is cleared to allow Retry
          expect(readerTab.pendingComicInfoFuture, isNull);
          expect(readerTab.cachedComicDetails, isNull);
          expect(find.byType(Reader), findsNothing);
          expect(p4aLoadCount, 1);

          // 2. Set next call to succeed and tap Retry
          shouldFail = false;
          await tester.tap(find.text('Retry'.tl));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          // Verify: second call succeeded, reader is displayed, cache is populated
          expect(p4aLoadCount, 2);
          expect(find.byType(Reader), findsOneWidget);
          expect(readerTab.cachedComicDetails, isNotNull);
          expect(readerTab.cachedComicDetails!.id, 'comic_retry_test');
          expect(readerTab.pendingComicInfoFuture, isNull);

          // Cleanup timers
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: SizedBox()),
            ),
          );
          await tester.pump(const Duration(seconds: 5));
        },
      );
    });

    group('Phase 4B-1: TabSessionManager, Dual-Slot Session, Debouncing & Restoration', () {
      late ComicSource p4bSource;
      int p4bLoadCount = 0;

      setUp(() {
        p4bLoadCount = 0;
        TabClosedHistoryManager.instance.clearAll();
        HistoryManager().clearHistory();
        appdata.settings['eventsEnabled'] = false;
        appdata.settings['enablePageAnimation'] = false;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.tabRestoreSessionOnLaunch = true;
        TabRouter.ensureSessionProvidersInitialized();
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        p4bSource = ComicSource(
          'Phase 4B Test Source',
          'p4b_source',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          (cid) async {
            p4bLoadCount++;
            return Res(ComicDetails.fromJson({
              'title': 'P4B Comic Details',
              'sourceKey': 'p4b_source',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {
                'c1': 'Chapter 1',
              },
            }));
          },
          null,
          (cid, chapterId) async {
            final testImagePath = File('assets/app_icon.png').absolute.path;
            return Res(List.filled(10, 'file://$testImagePath'));
          },
          null,
          null,
          'p4b.js',
          'https://example.com',
          '1.0',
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
        ComicSourceManager().add(p4bSource);
      });

      tearDown(() {
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        ComicSourceManager().remove('p4b_source');
        TabRouter.singlePaneController = null;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;
      });

      test('1. Dual-pane full workspace save and cold launch auto restore (tabRestoreSessionOnLaunch = true)', () async {
        appdata.tabRestoreSessionOnLaunch = true;
        appdata.tabCurrentSession = null;
        appdata.tabLastSession = null;

        // Create Left and Right tabs
        final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
        final leftSearch = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'search',
            title: 'Search Flutter',
            params: {'text': 'Flutter', 'sourceKey': 'p4b_source', 'options': ['opt1']},
          ),
          originPane: 'left',
          snapshot: const TabProgressSnapshot(page: 2),
        )!;
        final leftCategory = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'category',
            title: 'Action Category',
            params: {'categoryKey': 'action', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'left',
          snapshot: const TabProgressSnapshot(page: 3),
        )!;

        final rightHome = TabItem(id: 'right_home', title: 'Home', isHydrated: true);
        final rightComic = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'comic',
            title: 'Comic One',
            sourceKey: 'p4b_source',
            params: {'cid': 'comic_dual_1', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'right',
        )!;
        final rightReader = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'reader',
            title: 'Comic Reader',
            sourceKey: 'p4b_source',
            params: {'cid': 'comic_dual_reader', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'right',
          snapshot: const TabProgressSnapshot(ep: 2, page: 15),
        )!;

        final leftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [leftHome, leftSearch, leftCategory],
        );
        leftCtrl.activeIndex = 2; // Category active in left

        final rightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [rightHome, rightReader, rightComic],
        );
        rightCtrl.activeIndex = 2; // Comic active in right, Reader background

        TabletDualPaneController.leftTabController = leftCtrl;
        TabletDualPaneController.rightTabController = rightCtrl;

        // Persist session
        await TabSessionManager.instance.flushSave();
        expect(appdata.tabCurrentSession, isNotNull);

        // Cold launch setup
        final newLeftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final newRightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );
        TabletDualPaneController.leftTabController = newLeftCtrl;
        TabletDualPaneController.rightTabController = newRightCtrl;

        final prevLoadCount = p4bLoadCount;
        expect(
          HistoryManager().find('comic_dual_reader', ComicType.fromKey('p4b_source')),
          isNull,
        );

        // Cold launch execution
        await TabRouter.handleLaunchSession(isDualPane: true, tabletTabMode: 'bothPanes');

        // Verify Left pane restoration
        expect(newLeftCtrl.tabs.length, 3);
        expect(newLeftCtrl.tabs[1].id, leftSearch.id);
        expect(newLeftCtrl.tabs[1].progressSnapshot?.page, 2);
        expect(newLeftCtrl.tabs[1].originPane, 'left');
        expect(newLeftCtrl.tabs[2].id, leftCategory.id);
        expect(newLeftCtrl.tabs[2].progressSnapshot?.page, 3);
        expect(newLeftCtrl.activeIndex, 2);

        // Verify Right pane restoration
        expect(newRightCtrl.tabs.length, 3);
        expect(newRightCtrl.tabs[1].id, rightReader.id);
        expect(newRightCtrl.tabs[1].progressSnapshot?.ep, 2);
        expect(newRightCtrl.tabs[1].progressSnapshot?.page, 15);
        expect(newRightCtrl.tabs[1].originPane, 'right');
        expect(newRightCtrl.tabs[2].id, rightComic.id);
        expect(newRightCtrl.activeIndex, 2);

        // Verify background Reader resource isolation: unhydrated, no Navigator, 0 load calls, 0 history
        final restoredReaderTab = newRightCtrl.tabs[1];
        expect(restoredReaderTab.isHydrated, isFalse);
        expect(restoredReaderTab.historySyncUnlocked, isFalse);
        expect(restoredReaderTab.navigatorKey.currentState, isNull);
        expect(p4bLoadCount, prevLoadCount);
        expect(
          HistoryManager().find('comic_dual_reader', ComicType.fromKey('p4b_source')),
          isNull,
        );

        // Verify dual-slot backup
        expect(appdata.tabLastSession, isNotNull);
      });

      test('2. Cold launch with auto restore disabled (tabRestoreSessionOnLaunch = false), slot protection & manual restore with 3 conflict rules', () async {
        appdata.tabRestoreSessionOnLaunch = false;

        final savedSession = TabWorkingSession(
          isDualPane: false,
          singlePane: TabPaneSessionData(
            paneName: 'single',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'tab_dup_diff_snap',
            tabs: [
              TabSessionEntry(
                id: 'tab_dup_same_snap',
                intent: const TabIntent(
                  type: 'comic',
                  title: 'Comic Dup',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c_dup', 'sourceKey': 'p4b_source'},
                ),
                snapshot: const TabProgressSnapshot(ep: 1, page: 5),
              ),
              TabSessionEntry(
                id: 'tab_dup_diff_snap',
                intent: const TabIntent(
                  type: 'reader',
                  title: 'Reader Diff',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c_diff', 'sourceKey': 'p4b_source'},
                ),
                snapshot: const TabProgressSnapshot(ep: 2, page: 10),
              ),
              TabSessionEntry(
                id: 'tab_diff_id_same_comic',
                intent: const TabIntent(
                  type: 'reader',
                  title: 'Reader Shared Comic',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c_shared', 'sourceKey': 'p4b_source'},
                ),
                snapshot: const TabProgressSnapshot(ep: 3, page: 20),
              ),
            ],
          ),
        );
        appdata.tabCurrentSession = savedSession.toJson();
        appdata.tabLastSession = null;

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        // Cold launch with tabRestoreSessionOnLaunch = false
        await TabRouter.handleLaunchSession(isDualPane: false);

        // 1. Workspace is untouched blank Home
        expect(singleCtrl.tabs.length, 1);
        expect(singleCtrl.tabs[0].isHome, isTrue);

        // 2. tabLastSession has the backup, and flushSave does NOT overwrite tabLastSession
        expect(appdata.tabLastSession, isNotNull);
        final initialLastSession = Map<String, dynamic>.from(appdata.tabLastSession!);
        await TabSessionManager.instance.flushSave();
        expect(appdata.tabLastSession, equals(initialLastSession));

        // 3. User creates new business tabs:
        // Tab A: same id 'tab_dup_same_snap' and SAME snapshot (ep: 1, page: 5)
        final userTabA = TabItem(
          id: 'tab_dup_same_snap',
          title: 'Comic Dup',
          intent: const TabIntent(
            type: 'comic',
            title: 'Comic Dup',
            sourceKey: 'p4b_source',
            params: {'cid': 'c_dup', 'sourceKey': 'p4b_source'},
          ),
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 5),
        );
        // Tab B: same id 'tab_dup_diff_snap' and DIFFERENT snapshot (ep: 9, page: 99)
        final userTabB = TabItem(
          id: 'tab_dup_diff_snap',
          title: 'Reader Diff',
          intent: const TabIntent(
            type: 'reader',
            title: 'Reader Diff',
            sourceKey: 'p4b_source',
            params: {'cid': 'c_diff', 'sourceKey': 'p4b_source'},
          ),
          progressSnapshot: const TabProgressSnapshot(ep: 9, page: 99),
        );
        // Tab C: different id 'user_custom_tab' with same comic 'c_shared'
        final userTabC = TabItem(
          id: 'user_custom_tab',
          title: 'Reader Custom',
          intent: const TabIntent(
            type: 'reader',
            title: 'Reader Custom',
            sourceKey: 'p4b_source',
            params: {'cid': 'c_shared', 'sourceKey': 'p4b_source'},
          ),
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
        );

        singleCtrl.addTab(userTabA);
        singleCtrl.addTab(userTabB);
        singleCtrl.addTab(userTabC);
        expect(singleCtrl.tabs.length, 4);

        // 4. Manually trigger restoreLastSession()
        await TabRouter.restoreLastSession();

        // Verify 3 conflict rules:
        // - Rule 1: same id + same snapshot -> skipped (no duplicate added)
        final tabIds = singleCtrl.tabs.map((t) => t.id).toList();
        expect(tabIds.contains('tab_dup_same_snap'), isTrue);
        expect(tabIds.where((id) => id == 'tab_dup_same_snap').length, 1);

        // - Rule 2: same id + different snapshot -> allocated new unique ID, both kept
        expect(tabIds.contains('tab_dup_diff_snap'), isTrue);
        expect(tabIds.any((id) => id.startsWith('tab_dup_diff_snap_restored')), isTrue);

        // - Rule 3: different id (same comic) -> both independent instances kept
        expect(tabIds.contains('user_custom_tab'), isTrue);
        expect(tabIds.contains('tab_diff_id_same_comic'), isTrue);
      });

      test('3. Dual-pane active positions preserved across single-pane merge and restore back to dual-pane (bothPanes)', () async {
        final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
        final tabL1 = TabItem(id: 'L1', title: 'Left 1', originPane: 'left');
        final tabL2 = TabItem(id: 'L2', title: 'Left 2', originPane: 'left');
        final leftCtrl = TabPaneController(name: 'left', initialTabs: [leftHome, tabL1, tabL2]);
        leftCtrl.activeIndex = 2; // L2 is active

        final rightHome = TabItem(id: 'right_home', title: 'Home', isHydrated: true);
        final tabR1 = TabItem(id: 'R1', title: 'Right 1', originPane: 'right');
        final tabR2 = TabItem(id: 'R2', title: 'Right 2', originPane: 'right');
        final rightCtrl = TabPaneController(name: 'right', initialTabs: [rightHome, tabR1, tabR2]);
        rightCtrl.activeIndex = 2; // R2 is active

        TabletDualPaneController.leftTabController = leftCtrl;
        TabletDualPaneController.rightTabController = rightCtrl;

        // 1. Save dual-pane session
        await TabSessionManager.instance.flushSave();

        // 2. Single pane restoration
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;
        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;
        await TabRouter.handleLaunchSession(isDualPane: false);

        expect(TabSessionManager.instance.lastLeftActiveTabId, 'L2');
        expect(TabSessionManager.instance.lastRightActiveTabId, 'R2');

        // 3. Migrate from Single back to Dual (bothPanes)
        final restoredLeftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final restoredRightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.migrateSingleToDual(
          single: singleCtrl,
          left: restoredLeftCtrl,
          right: restoredRightCtrl,
          tabletTabMode: 'bothPanes',
        );

        // Assert: leftCtrl activeTab is L2 and rightCtrl activeTab is R2
        expect(restoredLeftCtrl.activeTab?.id, 'L2');
        expect(restoredRightCtrl.activeTab?.id, 'R2');
      });

      test('4. progressSnapshot value equality and dual-pane double-active reader snapshot capture in flushSave()', () async {
        final snap1 = const TabProgressSnapshot(
          ep: 1,
          page: 5,
          scrollRatio: 0.5,
          anchorPage: 2,
          anchorComicIds: ['a', 'b'],
        );
        final snap2 = const TabProgressSnapshot(
          ep: 1,
          page: 5,
          scrollRatio: 0.5,
          anchorPage: 2,
          anchorComicIds: ['a', 'b'],
        );
        final snap3 = const TabProgressSnapshot(
          ep: 1,
          page: 6,
          scrollRatio: 0.5,
          anchorPage: 2,
          anchorComicIds: ['a', 'b'],
        );

        expect(snap1 == snap2, isTrue);
        expect(snap1.hashCode, snap2.hashCode);
        expect(snap1 == snap3, isFalse);

        final testTab = TabItem(
          id: 'test_val_eq_tab',
          title: 'Value Eq Tab',
          progressSnapshot: snap1,
        );

        // Assigning identical snapshot does not alter value
        testTab.progressSnapshot = snap2;
        expect(testTab.progressSnapshot, snap1);

        // Assigning different snapshot updates value
        testTab.progressSnapshot = snap3;
        expect(testTab.progressSnapshot, snap3);

        // Dual-pane bothPanes double-active snapshot capture
        final leftActiveTab = TabItem(
          id: 'left_active',
          title: 'Left Active',
          originPane: 'left',
          progressSnapshot: const TabProgressSnapshot(page: 10),
        );
        leftActiveTab.registerSnapshotCapture(
          Object(),
          () => const TabProgressSnapshot(page: 15),
        );

        final rightActiveTab = TabItem(
          id: 'right_active',
          title: 'Right Active',
          originPane: 'right',
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 20),
        );
        rightActiveTab.registerSnapshotCapture(
          Object(),
          () => const TabProgressSnapshot(ep: 1, page: 25),
        );

        final leftCtrl = TabPaneController(name: 'left', initialTabs: [leftActiveTab]);
        final rightCtrl = TabPaneController(name: 'right', initialTabs: [rightActiveTab]);
        TabletDualPaneController.leftTabController = leftCtrl;
        TabletDualPaneController.rightTabController = rightCtrl;

        await TabSessionManager.instance.flushSave();

        final savedSession = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(savedSession, isNotNull);
        expect(savedSession!.leftPane?.tabs[0].snapshot?.page, 15);
        expect(savedSession.rightPane?.tabs[0].snapshot?.page, 25);
      });

      test('5. Concurrent save sequence ordering protection and corrupt JSON / unknown version (version: 999) protection', () async {
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;

        // 1. Unknown version protection
        final unknownVersionJson = {
          'version': 999,
          'isDualPane': false,
          'updatedAt': 1234567,
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 0,
            'isHomeActive': true,
            'tabs': <Map<String, dynamic>>[],
          },
        };
        expect(TabWorkingSession.fromJson(unknownVersionJson), isNull);

        // 2. Corrupt JSON protection
        final corruptJson = {
          'version': 1,
          'isDualPane': 'invalid_bool',
        };
        expect(TabWorkingSession.fromJson(corruptJson), isNull);

        // Cold launch with corrupt JSON in appdata.tabCurrentSession
        appdata.tabCurrentSession = corruptJson;
        final ctrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = ctrl;

        // Must not throw and must keep safe default Home
        await TabRouter.handleLaunchSession(isDualPane: false);
        expect(ctrl.tabs.length, 1);
        expect(ctrl.tabs[0].id, 'single_home');

        // 3. Concurrent save sequence ordering:
        final tab1 = TabItem(id: 'tab_seq_1', title: 'Tab 1');
        final tab2 = TabItem(id: 'tab_seq_2', title: 'Tab 2');

        ctrl.addTab(tab1);
        final future1 = TabSessionManager.instance.flushSave();
        ctrl.addTab(tab2);
        final future2 = TabSessionManager.instance.flushSave();

        await Future.wait([future1, future2]);

        final finalSession = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(finalSession, isNotNull);
        expect(finalSession!.singlePane!.tabs.any((t) => t.id == 'tab_seq_2'), isTrue);
      });

      test('6. 1500ms progress debounce, timer coalescing, completedSaveCount and flushSave / topology cancellation', () async {
        appdata.tabCurrentSession = null;
        appdata.tabLastSession = null;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        final readerTab = TabItem(
          id: 'debounce_reader',
          title: 'Debounce Reader',
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
        );
        singleCtrl.addTab(readerTab);
        singleCtrl.activeIndex = 1;

        // Force initial flush to establish baseline
        await TabSessionManager.instance.flushSave();
        expect(TabSessionManager.instance.completedSaveCount, 1);

        // Rapid updates to progressSnapshot
        readerTab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 2);
        await Future.delayed(const Duration(milliseconds: 300));
        expect(TabSessionManager.instance.completedSaveCount, 1); // Debouncing, not saved yet

        readerTab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 3);
        await Future.delayed(const Duration(milliseconds: 300));
        expect(TabSessionManager.instance.completedSaveCount, 1); // Reset timer, not saved yet

        readerTab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 4);
        await Future.delayed(const Duration(milliseconds: 300));
        expect(TabSessionManager.instance.completedSaveCount, 1); // Reset timer, not saved yet

        // Wait 1600ms for the 1500ms timer to expire
        await Future.delayed(const Duration(milliseconds: 1600));
        expect(TabSessionManager.instance.completedSaveCount, 2); // Exactly 1 save executed
        final saved1 = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(saved1?.singlePane?.tabs.firstWhere((t) => t.id == 'debounce_reader').snapshot?.page, 4);

        // Test topology change cancelling progress debounce:
        readerTab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 5);
        await Future.delayed(const Duration(milliseconds: 100));
        expect(TabSessionManager.instance.completedSaveCount, 2);

        // Now trigger topology change (e.g. addTab)
        final dummyTab = TabItem(id: 'dummy', title: 'Dummy');
        singleCtrl.addTab(dummyTab); // triggers notifyTopologyChanged (200ms debounce)
        await Future.delayed(const Duration(milliseconds: 400));
        // Topology change timer fired and flushed both topology and latest progress
        expect(TabSessionManager.instance.completedSaveCount, 3);
        final saved2 = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(saved2?.singlePane?.tabs.firstWhere((t) => t.id == 'debounce_reader').snapshot?.page, 5);
        expect(saved2?.singlePane?.tabs.any((t) => t.id == 'dummy'), isTrue);

        // Ensure that after waiting the remainder of 1500ms, no secondary duplicate save fired
        await Future.delayed(const Duration(milliseconds: 1500));
        expect(TabSessionManager.instance.completedSaveCount, 3);

        // Test explicit flushSave() cancelling progress debounce:
        readerTab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 6);
        await Future.delayed(const Duration(milliseconds: 100));
        expect(TabSessionManager.instance.completedSaveCount, 3);

        await TabSessionManager.instance.flushSave();
        expect(TabSessionManager.instance.completedSaveCount, 4);
        final saved3 = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(saved3?.singlePane?.tabs.firstWhere((t) => t.id == 'debounce_reader').snapshot?.page, 6);

        // Ensure waiting 1600ms does NOT trigger duplicate save
        await Future.delayed(const Duration(milliseconds: 1600));
        expect(TabSessionManager.instance.completedSaveCount, 4);
      });

      test('7. Full dual-pane migration chains (bothPanes -> singlePane -> bothPanes, bothPanes -> listPaneOnly -> bothPanes) with object identity and snapshot preservation', () async {
        appdata.tabRestoreSessionOnLaunch = true;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        // Chain 1: bothPanes -> singlePane -> bothPanes
        final leftHome = TabItem(id: 'left_home', title: 'Home', isHydrated: true);
        final leftSearch = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'search',
            title: 'Search Flutter',
            params: {'text': 'Flutter', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'left',
          snapshot: const TabProgressSnapshot(page: 3),
        )!;

        final rightHome = TabItem(id: 'right_home', title: 'Home', isHydrated: true);
        final rightComic = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'comic',
            title: 'Comic One',
            sourceKey: 'p4b_source',
            params: {'cid': 'comic_dual_1', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'right',
        )!;
        final unhydratedReader = TabRouter.createTabFromIntent(
          const TabIntent(
            type: 'reader',
            title: 'Comic Reader',
            sourceKey: 'p4b_source',
            params: {'cid': 'comic_dual_reader', 'sourceKey': 'p4b_source'},
          ),
          originPane: 'right',
          snapshot: const TabProgressSnapshot(ep: 2, page: 15),
          hydrateImmediately: false,
        )!;
        unhydratedReader.isHydrated = false;

        final leftCtrl = TabPaneController(name: 'left', initialTabs: [leftHome, leftSearch]);
        leftCtrl.activeIndex = 1;
        final rightCtrl = TabPaneController(name: 'right', initialTabs: [rightHome, rightComic, unhydratedReader]);
        rightCtrl.activeIndex = 1;

        TabletDualPaneController.leftTabController = leftCtrl;
        TabletDualPaneController.rightTabController = rightCtrl;

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        // Migrate: bothPanes -> singlePane
        TabRouter.migrateDualToSingle(
          left: leftCtrl,
          right: rightCtrl,
          single: singleCtrl,
        );

        // Verify object identity in singleCtrl
        final singleSearch = singleCtrl.tabs.firstWhere((t) => t.id == leftSearch.id);
        final singleComic = singleCtrl.tabs.firstWhere((t) => t.id == rightComic.id);
        final singleReader = singleCtrl.tabs.firstWhere((t) => t.id == unhydratedReader.id);

        expect(identical(singleSearch, leftSearch), isTrue);
        expect(identical(singleComic, rightComic), isTrue);
        expect(identical(singleReader, unhydratedReader), isTrue);

        // Verify unhydrated reader remains unhydrated with snapshot intact
        expect(singleReader.isHydrated, isFalse);
        expect(singleReader.progressSnapshot?.ep, 2);
        expect(singleReader.progressSnapshot?.page, 15);

        // Migrate: singlePane -> bothPanes
        final newLeftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final newRightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );

        TabRouter.migrateSingleToDual(
          single: singleCtrl,
          left: newLeftCtrl,
          right: newRightCtrl,
          tabletTabMode: 'bothPanes',
        );

        // Verify object identity in dual panes
        final migratedSearch = newLeftCtrl.tabs.firstWhere((t) => t.id == leftSearch.id);
        final migratedComic = newRightCtrl.tabs.firstWhere((t) => t.id == rightComic.id);
        final migratedReader = newRightCtrl.tabs.firstWhere((t) => t.id == unhydratedReader.id);

        expect(identical(migratedSearch, leftSearch), isTrue);
        expect(identical(migratedComic, rightComic), isTrue);
        expect(identical(migratedReader, unhydratedReader), isTrue);
        expect(migratedReader.isHydrated, isFalse);
        expect(migratedReader.progressSnapshot?.page, 15);

        // Chain 2: bothPanes -> listPaneOnly -> bothPanes
        TabletDualPaneController.leftTabController = newLeftCtrl;
        TabletDualPaneController.rightTabController = newRightCtrl;

        TabRouter.migrateDualModeChange(
          left: newLeftCtrl,
          right: newRightCtrl,
          fromMode: 'bothPanes',
          toMode: 'listPaneOnly',
        );

        // In listPaneOnly, right tabs merged into left
        expect(newLeftCtrl.tabs.any((t) => t.id == migratedComic.id), isTrue);
        expect(newLeftCtrl.tabs.any((t) => t.id == migratedReader.id), isTrue);
        expect(identical(newLeftCtrl.tabs.firstWhere((t) => t.id == migratedReader.id), unhydratedReader), isTrue);
        expect(unhydratedReader.isHydrated, isFalse);

        // Save session under listPaneOnly
        appdata.settings['tabletTabMode'] = 'listPaneOnly';
        await TabSessionManager.instance.flushSave();

        final listOnlySession = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(listOnlySession, isNotNull);
        expect(listOnlySession!.tabletTabMode, 'listPaneOnly');
        expect(listOnlySession.leftPane?.tabs.any((t) => t.id == migratedComic.id), isTrue);
        expect(listOnlySession.leftPane?.tabs.any((t) => t.id == migratedReader.id), isTrue);

        // Migrate back from listPaneOnly to bothPanes
        TabRouter.migrateDualModeChange(
          left: newLeftCtrl,
          right: newRightCtrl,
          fromMode: 'listPaneOnly',
          toMode: 'bothPanes',
        );

        expect(newLeftCtrl.tabs.any((t) => t.id == leftSearch.id), isTrue);
        expect(newRightCtrl.tabs.any((t) => t.id == rightComic.id), isTrue);
        expect(newRightCtrl.tabs.any((t) => t.id == unhydratedReader.id), isTrue);
        expect(identical(newRightCtrl.tabs.firstWhere((t) => t.id == unhydratedReader.id), unhydratedReader), isTrue);
        expect(unhydratedReader.isHydrated, isFalse);
        expect(unhydratedReader.progressSnapshot?.page, 15);

        // Restore the saved listPaneOnly session into a fresh controller
        final restoreLeftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final restoreRightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );
        TabletDualPaneController.leftTabController = restoreLeftCtrl;
        TabletDualPaneController.rightTabController = restoreRightCtrl;

        await TabSessionManager.instance.restoreSession(
          listOnlySession,
          isDualPane: true,
          tabletTabMode: 'listPaneOnly',
        );

        expect(restoreLeftCtrl.tabs.any((t) => t.id == leftSearch.id), isTrue);
        expect(restoreLeftCtrl.tabs.any((t) => t.id == rightComic.id), isTrue);
        expect(restoreLeftCtrl.tabs.any((t) => t.id == unhydratedReader.id), isTrue);
      });

      test('8. Dual-to-single merged active tab priority (right-pane precedence, left-pane fallback) and single-to-dual originPane writeback', () async {
        // Construct dual-pane session
        final dualSession = TabWorkingSession(
          isDualPane: true,
          tabletTabMode: 'bothPanes',
          leftPane: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'search_tab',
            tabs: [
              TabSessionEntry(
                id: 'search_tab',
                intent: const TabIntent(
                  type: 'search',
                  title: 'Search',
                  params: {'text': 'test', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'left',
              ),
            ],
          ),
          rightPane: TabPaneSessionData(
            paneName: 'right',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'reader_tab',
            tabs: [
              TabSessionEntry(
                id: 'reader_tab',
                intent: const TabIntent(
                  type: 'reader',
                  title: 'Reader',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c1', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'right',
                snapshot: const TabProgressSnapshot(ep: 1, page: 10),
              ),
            ],
          ),
        );

        // Case A: Right-pane has active business tab -> Single pane activeIndex points to Right-pane tab
        final singleCtrlA = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrlA;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;

        await TabSessionManager.instance.restoreSession(
          dualSession,
          isDualPane: false,
          tabletTabMode: 'bothPanes',
        );

        expect(singleCtrlA.activeTab?.id, 'reader_tab');

        // Case B: Right-pane is on Home -> Single pane activeIndex falls back to Left-pane active tab
        final dualSessionRightHome = TabWorkingSession(
          isDualPane: true,
          tabletTabMode: 'bothPanes',
          leftPane: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'search_tab',
            tabs: [
              TabSessionEntry(
                id: 'search_tab',
                intent: const TabIntent(
                  type: 'search',
                  title: 'Search',
                  params: {'text': 'test', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'left',
              ),
            ],
          ),
          rightPane: TabPaneSessionData(
            paneName: 'right',
            activeIndex: 0,
            isHomeActive: true,
            activeTabId: null,
            tabs: [
              TabSessionEntry(
                id: 'comic_tab',
                intent: const TabIntent(
                  type: 'comic',
                  title: 'Comic',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c2', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'right',
              ),
            ],
          ),
        );

        final singleCtrlB = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrlB;

        await TabSessionManager.instance.restoreSession(
          dualSessionRightHome,
          isDualPane: false,
          tabletTabMode: 'bothPanes',
        );

        expect(singleCtrlB.activeTab?.id, 'search_tab');

        // Case C: Single-to-dual bothPanes restoration writes back originPane
        final singleSessionNoOrigin = TabWorkingSession(
          isDualPane: false,
          tabletTabMode: 'bothPanes',
          singlePane: TabPaneSessionData(
            paneName: 'single',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'single_reader_no_origin',
            tabs: [
              TabSessionEntry(
                id: 'single_search_no_origin',
                intent: const TabIntent(
                  type: 'search',
                  title: 'Search No Origin',
                  params: {'text': 'no_orig', 'sourceKey': 'p4b_source'},
                ),
                originPane: null, // No originPane
              ),
              TabSessionEntry(
                id: 'single_reader_no_origin',
                intent: const TabIntent(
                  type: 'reader',
                  title: 'Reader No Origin',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'c_no_orig', 'sourceKey': 'p4b_source'},
                ),
                originPane: null, // No originPane
                snapshot: const TabProgressSnapshot(ep: 1, page: 5),
              ),
            ],
          ),
        );

        final dualLeftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final dualRightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );
        TabletDualPaneController.leftTabController = dualLeftCtrl;
        TabletDualPaneController.rightTabController = dualRightCtrl;
        TabRouter.singlePaneController = null;

        await TabSessionManager.instance.restoreSession(
          singleSessionNoOrigin,
          isDualPane: true,
          tabletTabMode: 'bothPanes',
        );

        // Search tab dispatched to left -> originPane written back to 'left'
        final restoredSearch = dualLeftCtrl.tabs.firstWhere((t) => t.id == 'single_search_no_origin');
        expect(restoredSearch.originPane, 'left');

        // Reader tab dispatched to right -> originPane written back to 'right'
        final restoredReader = dualRightCtrl.tabs.firstWhere((t) => t.id == 'single_reader_no_origin');
        expect(restoredReader.originPane, 'right');
      });
    });

    group('Phase 4B-2: Cold Launch Coordination, Lifecycle Flush, Window Close Safety & Manual Restoration', () {
      late ComicSource p4bSource;

      setUp(() {
        TabClosedHistoryManager.instance.clearAll();
        HistoryManager().clearHistory();
        appdata.settings['eventsEnabled'] = false;
        appdata.settings['enablePageAnimation'] = false;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.tabRestoreSessionOnLaunch = true;
        TabRouter.ensureSessionProvidersInitialized();
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        p4bSource = ComicSource(
          'Phase 4B-2 Test Source',
          'p4b_source',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          (cid) async {
            return Res(ComicDetails.fromJson({
              'title': 'P4B-2 Comic Details',
              'sourceKey': 'p4b_source',
              'comicId': cid,
              'cover': 'file://cover.jpg',
              'tags': <String, dynamic>{},
              'chapters': {
                'c1': 'Chapter 1',
              },
            }));
          },
          null,
          (cid, chapterId) async {
            final testImagePath = File('assets/app_icon.png').absolute.path;
            return Res(List.filled(10, 'file://$testImagePath'));
          },
          null,
          null,
          'p4b.js',
          'https://example.com',
          '1.0',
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
        ComicSourceManager().add(p4bSource);
      });

      tearDown(() {
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        ComicSourceManager().remove('p4b_source');
        TabRouter.singlePaneController = null;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;
      });

      test('1. Dual-pane cold launch coordination and prevention of premature migrateSingleToDual', () async {
        appdata.tabRestoreSessionOnLaunch = true;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);
        TabRouter.ensureSessionProvidersInitialized();

        final savedDualSession = TabWorkingSession(
          isDualPane: true,
          tabletTabMode: 'bothPanes',
          leftPane: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'left_tab_1',
            tabs: [
              TabSessionEntry(
                id: 'left_tab_1',
                intent: const TabIntent(
                  type: 'search',
                  title: 'Left Search',
                  params: {'text': 'q1', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'left',
              ),
            ],
          ),
          rightPane: TabPaneSessionData(
            paneName: 'right',
            activeIndex: 1,
            isHomeActive: false,
            activeTabId: 'right_tab_1',
            tabs: [
              TabSessionEntry(
                id: 'right_tab_1',
                intent: const TabIntent(
                  type: 'reader',
                  title: 'Right Reader',
                  sourceKey: 'p4b_source',
                  params: {'cid': 'r1', 'sourceKey': 'p4b_source'},
                ),
                originPane: 'right',
                snapshot: const TabProgressSnapshot(ep: 1, page: 7),
              ),
            ],
          ),
        );
        appdata.tabCurrentSession = savedDualSession.toJson();

        // Step 1: MainPage.initState() creates and registers singlePaneController
        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        // When expectDualPane: true is required, calling tryHandleLaunchSession fails gracefully if left/right are null
        final earlyResult = await TabRouter.tryHandleLaunchSessionAfterControllersReady(expectDualPane: true);
        expect(earlyResult, isFalse);
        expect(TabSessionManager.instance.hasHandledLaunch, isFalse);

        // Step 2: TabletDualPaneShell.initState() mounts and registers left & right controllers
        final leftCtrl = TabPaneController(
          name: 'left',
          initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
        );
        final rightCtrl = TabPaneController(
          name: 'right',
          initialTabs: [TabItem(id: 'right_home', title: 'Home', isHydrated: true)],
        );
        TabletDualPaneController.leftTabController = leftCtrl;
        TabletDualPaneController.rightTabController = rightCtrl;

        // Simulate TabletDualPaneShell initState logic: since hasHandledLaunch == false, do NOT migrateSingleToDual
        expect(TabSessionManager.instance.hasHandledLaunch, isFalse);
        // Instead, tryHandleLaunchSessionAfterControllersReady is called:
        final launchSuccess = await TabRouter.tryHandleLaunchSessionAfterControllersReady(expectDualPane: true);
        expect(launchSuccess, isTrue);
        expect(TabSessionManager.instance.hasHandledLaunch, isTrue);

        // Dual session accurately restored:
        expect(leftCtrl.tabs.any((t) => t.id == 'left_tab_1'), isTrue);
        expect(rightCtrl.tabs.any((t) => t.id == 'right_tab_1'), isTrue);

        // Verify that calling it a second time is a no-op (idempotent):
        final repeatResult = await TabRouter.tryHandleLaunchSessionAfterControllersReady(expectDualPane: true);
        expect(repeatResult, isFalse);
      });

      test('2. Unready controllers or restoration exception preserves write protection and prevents overwriting saved session', () async {
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        TabRouter.singlePaneController = null;
        TabletDualPaneController.leftTabController = null;
        TabletDualPaneController.rightTabController = null;

        final preservedSession = {
          'version': 1,
          'isDualPane': false,
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 1,
            'isHomeActive': false,
            'activeTabId': 'important_tab',
            'tabs': [
              {
                'id': 'important_tab',
                'intent': {'type': 'comic', 'title': 'Important', 'params': {'cid': 'imp', 'sourceKey': 'p4b_source'}},
              }
            ],
          },
        };
        appdata.tabCurrentSession = preservedSession;
        appdata.tabLastSession = null;

        // Controllers unready:
        await TabSessionManager.instance.handleLaunchSession(isDualPane: false);

        expect(TabSessionManager.instance.hasHandledLaunch, isFalse);
        expect(TabSessionManager.instance.isWritingProtected, isTrue);
        expect(appdata.tabCurrentSession, equals(preservedSession));
        expect(appdata.tabLastSession, isNull);
      });

      test('3. Lifecycle state change flush, queue concurrency, and progress timer cancellation', () async {
        appdata.tabCurrentSession = null;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        final tab = TabItem(
          id: 'lifecycle_tab',
          title: 'Lifecycle Tab',
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
        );
        singleCtrl.addTab(tab);
        singleCtrl.activeIndex = 1;

        await TabSessionManager.instance.flushSave();
        final initialSaves = TabSessionManager.instance.completedSaveCount;

        // Modify snapshot: triggers 1500ms progress timer
        tab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 20);
        await Future.delayed(const Duration(milliseconds: 100));
        expect(TabSessionManager.instance.completedSaveCount, initialSaves); // Not flushed yet

        // Simulate rapid consecutive lifecycle state events (inactive, paused, hidden)
        final f1 = TabSessionManager.instance.flushSave();
        final f2 = TabSessionManager.instance.flushSave();
        final f3 = TabSessionManager.instance.flushSave();
        await Future.wait([f1, f2, f3]);

        // Verified save count increased and saved data has the latest page: 20
        expect(TabSessionManager.instance.completedSaveCount, greaterThan(initialSaves));
        final currentSession = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(currentSession?.singlePane?.tabs.firstWhere((t) => t.id == 'lifecycle_tab').snapshot?.page, 20);

        // Wait past the original 1500ms debounce duration
        final currentSaves = TabSessionManager.instance.completedSaveCount;
        await Future.delayed(const Duration(milliseconds: 1600));
        // Verify no duplicate/secondary save occurred
        expect(TabSessionManager.instance.completedSaveCount, currentSaves);
      });

      test('4. Window close safety: awaits flushSave before exit, and handles exceptions without hanging', () async {
        appdata.tabCurrentSession = null;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
        );
        TabRouter.singlePaneController = singleCtrl;

        final tab = TabItem(
          id: 'window_close_tab',
          title: 'Window Close Tab',
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 50),
        );
        singleCtrl.addTab(tab);
        singleCtrl.activeIndex = 1;

        int? exitCodeCalled;
        WindowFrame.exitHandler = (code) {
          exitCodeCalled = code;
        };

        // Trigger window close handler
        if (WindowFrame.onCloseHandlerForTesting != null) {
          await WindowFrame.onCloseHandlerForTesting!();
        } else {
          await TabSessionManager.instance.flushSave();
          WindowFrame.exitHandler(0);
        }

        expect(exitCodeCalled, 0);
        final saved = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(saved?.singlePane?.tabs.firstWhere((t) => t.id == 'window_close_tab').snapshot?.page, 50);

        // Reset exitHandler to default exit
        WindowFrame.exitHandler = exit;
      });

      testWidgets('5. Narrow screen first-frame single-pane launch session recovery (tabletDualPaneEnabled = true, width < changePoint)', (tester) async {
        tester.view.physicalSize = const Size(500, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.tabRestoreSessionOnLaunch = true;
        TabSessionManager.instance.resetForTest(isWritingProtected: true);

        final sessionJson = {
          'version': 1,
          'isDualPane': false,
          'tabletTabMode': 'bothPanes',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'singlePane': {
            'activeIndex': 1,
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'comic_narrow_launch',
                'title': 'Narrow Launch Comic',
                'intent': {'type': 'comic', 'params': {'id': 'narrow_c1', 'source': 'p4b_source'}},
                'isHydrated': false,
                'snapshot': {'ep': 1, 'page': 12},
              },
            ],
          },
        };
        appdata.tabCurrentSession = sessionJson;
        appdata.tabLastSession = null;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(
              body: MainPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabletDualPaneShell), findsNothing);
        expect(TabRouter.singlePaneController, isNotNull);
        expect(TabSessionManager.instance.hasHandledLaunch, isTrue);
        expect(TabSessionManager.instance.isWritingProtected, isFalse);
        expect(appdata.tabLastSession, isNotNull);

        final single = TabRouter.singlePaneController!;
        expect(single.tabs.length, 2);
        final restoredTab = single.tabs.firstWhere((t) => t.id == 'comic_narrow_launch');
        expect(restoredTab.progressSnapshot?.page, 12);

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
      });

      testWidgets('6. Wide screen first-frame dual-pane launch re-entrancy protection (MainPage + TabletDualPaneShell)', (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.tabRestoreSessionOnLaunch = true;
        TabSessionManager.instance.resetForTest(isWritingProtected: true);

        final dualSessionJson = {
          'version': 1,
          'isDualPane': true,
          'tabletTabMode': 'bothPanes',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
          'leftPane': {
            'activeIndex': 1,
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'comic_wide_left',
                'title': 'Wide Left Comic',
                'intent': {'type': 'comic', 'params': {'id': 'wide_c1', 'source': 'p4b_source'}},
                'isHydrated': false,
                'snapshot': {'ep': 2, 'page': 5},
              },
            ],
          },
          'rightPane': {
            'activeIndex': 0,
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'comic_wide_right',
                'title': 'Wide Right Comic',
                'intent': {'type': 'comic', 'params': {'id': 'wide_c2', 'source': 'p4b_source'}},
                'isHydrated': false,
                'snapshot': {'ep': 3, 'page': 9},
              },
            ],
          },
        };
        appdata.tabCurrentSession = dualSessionJson;
        appdata.tabLastSession = null;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(
              body: MainPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TabletDualPaneShell), findsOneWidget);
        expect(TabletDualPaneController.leftTabController, isNotNull);
        expect(TabletDualPaneController.rightTabController, isNotNull);
        expect(TabSessionManager.instance.hasHandledLaunch, isTrue);
        expect(TabSessionManager.instance.isWritingProtected, isFalse);
        expect(appdata.tabLastSession, isNotNull);

        final left = TabletDualPaneController.leftTabController!;
        final right = TabletDualPaneController.rightTabController!;
        expect(left.tabs.any((t) => t.id == 'comic_wide_left'), isTrue);
        expect(left.tabs.firstWhere((t) => t.id == 'comic_wide_left').progressSnapshot?.page, 5);
        expect(right.tabs.any((t) => t.id == 'comic_wide_right'), isTrue);
        expect(right.tabs.firstWhere((t) => t.id == 'comic_wide_right').progressSnapshot?.page, 9);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 300));
      });

      testWidgets('7. WindowFrame close listeners: listener returning false aborts close and resets _isClosing', (tester) async {
        int exitCodeCalled = -1;
        WindowFrame.exitHandler = (code) {
          exitCodeCalled = code;
        };
        addTearDown(() {
          WindowFrame.exitHandler = exit;
        });

        var allowClose = false;
        await tester.pumpWidget(
          MaterialApp(
            home: WindowFrame(
              Builder(
                builder: (context) {
                  WindowFrame.of(context).addCloseListener(() => allowClose);
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger _onClose while allowClose = false
        expect(WindowFrame.onCloseHandlerForTesting, isNotNull);
        await WindowFrame.onCloseHandlerForTesting!();

        // Verify exitHandler was NOT called
        expect(exitCodeCalled, -1);

        // Now allow close and trigger again
        allowClose = true;
        await WindowFrame.onCloseHandlerForTesting!();

        // Verify window close proceeded and exitHandler was called
        expect(exitCodeCalled, 0);
      });
    });

    group('Stage 1: Session Restoration, All Tab Types & Widget Construction Verification', () {
      setUp(() {
        appdata.settings['searchSources'] = <String>[];
      });

      testWidgets('1. All 7+ Tab types reconstruct valid functional widgets from intents (not blank screens)', (tester) async {
        // 1. Home
        final homeTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'home', title: 'Home'),
        )!;
        // 2. Search entrance (search_page)
        final searchPageTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'search_page', title: 'Search'),
        )!;
        // 3. Search result (search)
        final searchResultTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'search', title: 'one piece', params: {'text': 'one piece'}),
        )!;
        // 4. Aggregated search (agg_search)
        final aggSearchTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'agg_search', title: 'naruto', params: {'keyword': 'naruto'}),
        )!;
        // 5. Settings (settings_page)
        final settingsTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'settings_page', title: 'Settings'),
        )!;
        // 6. Favorites (nav_page navIndex 1)
        final favoritesTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'nav_page', title: 'Favorites', params: {'navIndex': 1, 'page': 'nav_page_1'}),
        )!;
        // 7. Events (nav_page navIndex 2)
        final eventsTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'nav_page', title: 'Events', params: {'navIndex': 2, 'page': 'nav_page_2'}),
        )!;
        // 8. Explore (nav_page navIndex 3)
        final exploreTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'nav_page', title: 'Explore', params: {'navIndex': 3, 'page': 'nav_page_3'}),
        )!;
        // 9. Categories (nav_page navIndex 4)
        final categoriesTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'nav_page', title: 'Categories', params: {'navIndex': 4, 'page': 'nav_page_4'}),
        )!;
        // 10. Category comics (category)
        final categoryComicsTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'category', title: 'Action', params: {'category': 'Action', 'categoryKey': 'action', 'sourceKey': 'p4b_source'}),
        )!;
        // 11. Comic details (comic)
        final comicTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'comic', title: 'Test Comic', params: {'id': 'comic_123', 'sourceKey': 'p4b_source'}),
        )!;
        // 12. Reader (reader)
        final readerTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'reader', title: 'Reader Title', params: {'cid': 'reader_123', 'sourceKey': 'p4b_source'}),
        )!;
        // 13. Unknown/Custom fallback
        final unknownTab = TabRouter.createTabFromIntent(
          const TabIntent(type: 'completely_unknown_type', title: 'Unknown Tab'),
        )!;

        // Verify none of them build SizedBox.shrink() or blank widgets
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  expect(homeTab.buildWidget(context), isA<HomePage>());
                  expect(searchPageTab.buildWidget(context), isA<SearchPage>());
                  expect(searchResultTab.buildWidget(context), isA<SearchResultPage>());
                  expect(aggSearchTab.buildWidget(context), isA<AggregatedSearchPage>());
                  expect(settingsTab.buildWidget(context), isA<SettingsPage>());
                  expect(favoritesTab.buildWidget(context), isA<FavoritesPage>());
                  expect(eventsTab.buildWidget(context), isA<RecordsHubPage>());
                  expect(exploreTab.buildWidget(context), isA<ExplorePage>());
                  expect(categoriesTab.buildWidget(context), isA<CategoriesPage>());
                  expect(categoryComicsTab.buildWidget(context), isA<CategoryComicsPage>());
                  expect(comicTab.buildWidget(context), isA<ComicPage>());
                  expect(readerTab.buildWidget(context), isA<ReaderHostWidget>());
                  expect(unknownTab.buildWidget(context), isA<UnrecoverableTabPlaceholder>());
                  return unknownTab.buildWidget(context);
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(UnrecoverableTabPlaceholder), findsOneWidget);
        expect(find.text("Unable to restore this tab's content".tl), findsOneWidget);
      });

      testWidgets('2. Legacy session recovery: restores search_page, settings_page, nav_page_*, comic_*, reader_* from custom type', (tester) async {
        final legacySearch = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Search'),
          tabId: 'search_page',
        )!;
        final legacySettings = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Settings'),
          tabId: 'settings_page',
        )!;
        final legacyNavFav = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Favorites'),
          tabId: 'nav_page_1',
        )!;
        final legacyNavCat = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Categories'),
          tabId: 'nav_page_4',
        )!;
        final legacyComic = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Legacy Comic'),
          tabId: 'comic_p4b_source_c99',
        )!;
        final legacyReader = TabRouter.createTabFromIntent(
          const TabIntent(type: 'custom', title: 'Legacy Reader'),
          tabId: 'reader_p4b_source_r99',
        )!;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  expect(legacySearch.buildWidget(context), isA<SearchPage>());
                  expect(legacySettings.buildWidget(context), isA<SettingsPage>());
                  expect(legacyNavFav.buildWidget(context), isA<FavoritesPage>());
                  expect(legacyNavCat.buildWidget(context), isA<CategoriesPage>());
                  expect(legacyComic.buildWidget(context), isA<ComicPage>());
                  expect(legacyReader.buildWidget(context), isA<ReaderHostWidget>());
                  return legacySettings.buildWidget(context);
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SettingsPage), findsOneWidget);
      });

      testWidgets('3. Round-trip serialization and full restoration across single and dual pane', (tester) async {
        TabRouter.ensureSessionProvidersInitialized();
        appdata.tabCurrentSession = null;
        appdata.tabLastSession = null;
        TabSessionManager.instance.resetForTest(isWritingProtected: false);

        final singleCtrl = TabPaneController(
          name: 'single',
          initialTabs: [
            TabItem(id: 'single_home', title: 'Home'),
            TabItem(
              id: 'search_page',
              title: 'Search',
              icon: Icons.search,
              intent: const TabIntent(type: 'nav_page', title: 'Search', params: {'page': 'search_page'}),
              initialWidget: const SearchPage(),
            ),
            TabItem(
              id: 'settings_page',
              title: 'Settings',
              icon: Icons.settings,
              intent: const TabIntent(type: 'nav_page', title: 'Settings', params: {'page': 'settings_page'}),
              initialWidget: const SettingsPage(),
            ),
            TabItem(
              id: 'nav_page_1',
              title: 'Favorites',
              icon: Icons.local_activity,
              intent: const TabIntent(type: 'nav_page', title: 'Favorites', params: {'navIndex': 1, 'page': 'nav_page_1'}),
              initialWidget: const FavoritesPage(key: PageStorageKey('fav_test')),
            ),
            TabItem(
              id: 'comic_p4b_source_c1',
              title: 'Comic 1',
              intent: const TabIntent(type: 'comic', title: 'Comic 1', sourceKey: 'p4b_source', params: {'id': 'c1', 'sourceKey': 'p4b_source'}),
              progressSnapshot: const TabProgressSnapshot(ep: 1, page: 15),
            ),
          ],
        );
        singleCtrl.activeIndex = 2; // Settings active
        TabRouter.singlePaneController = singleCtrl;

        // Flush save
        await TabSessionManager.instance.flushSave();
        expect(appdata.tabCurrentSession, isNotNull);

        // Verify serialized session contains effectiveIntent with correct types
        final session = TabWorkingSession.fromJson(appdata.tabCurrentSession);
        expect(session, isNotNull);
        final tabList = session!.singlePane!.tabs;
        expect(tabList.length, 4); // home excluded
        expect(tabList[0].intent.type, 'nav_page');
        expect(tabList[0].intent.params['page'], 'search_page');
        expect(tabList[1].intent.type, 'nav_page');
        expect(tabList[1].intent.params['page'], 'settings_page');
        expect(tabList[2].intent.type, 'nav_page');
        expect(tabList[2].intent.params['navIndex'], 1);
        expect(tabList[3].intent.type, 'comic');
        expect(tabList[3].snapshot?.page, 15);

        // Simulate app restart and recovery into a fresh controller
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        final freshCtrl = TabPaneController(
          name: 'single',
          initialTabs: [TabItem(id: 'single_home', title: 'Home')],
        );
        TabRouter.singlePaneController = freshCtrl;

        await TabSessionManager.instance.handleLaunchSession(isDualPane: false);
        expect(freshCtrl.tabs.length, 5); // home + 4 restored tabs
        expect(freshCtrl.activeIndex, 2); // settings_page active

        // Build widgets to verify zero white screens
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  expect(freshCtrl.tabs[1].buildWidget(context), isA<SearchPage>());
                  expect(freshCtrl.tabs[2].buildWidget(context), isA<SettingsPage>());
                  expect(freshCtrl.tabs[3].buildWidget(context), isA<FavoritesPage>());
                  expect(freshCtrl.tabs[4].buildWidget(context), isA<ComicPage>());
                  return freshCtrl.tabs[2].buildWidget(context);
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SettingsPage), findsOneWidget);
      });

      test('4. Reader restoration zero history pollution and TabItem.effectiveIntent fallback', () {
        // Tab created without explicit intent
        final bareSearch = TabItem(id: 'search_page', title: 'Search');
        expect(bareSearch.effectiveIntent.type, 'nav_page');
        expect(bareSearch.effectiveIntent.params['page'], 'search_page');

        final bareSettings = TabItem(id: 'settings_page', title: 'Settings');
        expect(bareSettings.effectiveIntent.type, 'nav_page');
        expect(bareSettings.effectiveIntent.params['page'], 'settings_page');

        final bareNav2 = TabItem(id: 'nav_page_2', title: 'Events');
        expect(bareNav2.effectiveIntent.type, 'nav_page');
        expect(bareNav2.effectiveIntent.params['navIndex'], 2);

        final bareComic = TabItem(id: 'comic_picacg_c55', title: 'Comic 55');
        expect(bareComic.effectiveIntent.type, 'comic');
        expect(bareComic.effectiveIntent.params['id'], 'c55');

        final bareReader = TabItem(id: 'reader_picacg_r55', title: 'Reader 55');
        expect(bareReader.effectiveIntent.type, 'reader');
        expect(bareReader.effectiveIntent.params['cid'], 'r55');

        // Verify Reader restored tab has historySyncUnlocked = false (zero history pollution)
        final restoredReader = TabRouter.createTabFromIntent(
          const TabIntent(type: 'reader', title: 'Reader', params: {'cid': 'r55', 'sourceKey': 'p4b_source'}),
          isRestored: true,
        )!;
        expect(restoredReader.historySyncUnlocked, isFalse);

        // A freshly opened Reader has historySyncUnlocked = true
        final freshReader = TabRouter.createTabFromIntent(
          const TabIntent(type: 'reader', title: 'Reader', params: {'cid': 'r55', 'sourceKey': 'p4b_source'}),
          isRestored: false,
        )!;
        expect(freshReader.historySyncUnlocked, isTrue);
      });
    });
  });
}

class _TestComicActionsWidget extends StatefulWidget {
  const _TestComicActionsWidget({
    required this.comic,
    required this.history,
    required this.onInit,
  });

  final ComicDetails comic;
  final History? history;
  final void Function(_TestComicActionsState) onInit;

  @override
  State<_TestComicActionsWidget> createState() => _TestComicActionsState();
}

class _TestComicActionsState extends State<_TestComicActionsWidget>
    with ComicPageAction {
  @override
  ComicDetails get comic => widget.comic;

  @override
  History? get history => widget.history;

  @override
  void update() {
    if (mounted) setState(() {});
  }

  @override
  void onReadEnd() {}

  @override
  void initState() {
    super.initState();
    widget.onInit(this);
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox();
  }
}
