import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/explore_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_tab_restore_integration_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_tab_restore_integration_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return App.dataPath;
      },
    );

    await appdata.init();
    final historyDb = HistoryManager();
    await historyDb.init();
    historyDb.clearHistory();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await LocalFavoritesManager().init();
  });

  tearDownAll(() {
    try {
      LocalFavoritesManager().close();
    } catch (_) {}
    try {
      LocalFavoritesManager.cache = null;
    } catch (_) {}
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

  setUp(() {
    TabRouter.ensureSessionProvidersInitialized();
    TabSessionManager.instance.resetForTest(isWritingProtected: false);
    appdata.settings['tabsEnabled'] = true;
    appdata.tabRestoreSessionOnLaunch = true;
  });

  tearDown(() {
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabRouter.singlePaneController = null;
    TabletDualPaneController.leftTabController = null;
    TabletDualPaneController.rightTabController = null;
  });

  group('Session Restoration Real Page & Lifecycle Integration Tests', () {
    testWidgets('1. Settings Tab save, destroy, and restore renders real SettingsPage', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final tab = TabRouter.createTabFromIntent(
        const TabIntent(type: 'settings', title: 'Settings'),
      )!;
      single.addTab(tab, activate: true);

      await TabSessionManager.instance.flushSave();
      final json = appdata.tabCurrentSession!;

      // Destroy
      single.tabs.clear();
      single.notifyListeners();
      expect(single.tabs, isEmpty);

      // Restore
      final restoredSession = TabWorkingSession.fromJson(json)!;
      expect(restoredSession.hasEffectiveBusinessTabs, isTrue);

      final restoredTab = TabRouter.createTabFromIntent(
        restoredSession.singlePane!.tabs.firstWhere((t) => t.id != 'single_home').intent,
        tabId: 'settings_page',
        isRestored: true,
        hydrateImmediately: true,
      )!;
      single.addTab(restoredTab, activate: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: single,
              showTabBar: true,
              allowCrossPaneDrag: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
    });

    testWidgets('2. Favorites Tab save, destroy, and restore renders real FavoritesPage', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final tab = TabRouter.createTabFromIntent(
        const TabIntent(
          type: 'nav_page',
          title: 'Favorites',
          params: {'navIndex': 1, 'page': 'nav_page_1'},
        ),
      )!;
      single.addTab(tab, activate: true);

      await TabSessionManager.instance.flushSave();
      final json = appdata.tabCurrentSession!;

      // Destroy
      single.tabs.clear();

      // Restore
      final restoredSession = TabWorkingSession.fromJson(json)!;
      final entry = restoredSession.singlePane!.tabs.firstWhere((t) => t.id != 'single_home');
      final restoredTab = TabRouter.createTabFromIntent(
        entry.intent,
        tabId: entry.id,
        isRestored: true,
        hydrateImmediately: true,
      )!;
      single.addTab(restoredTab, activate: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: single,
              showTabBar: true,
              allowCrossPaneDrag: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FavoritesPage), findsOneWidget);
    });

    testWidgets('3. Explore Tab save, destroy, and restore renders real ExplorePage', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final tab = TabRouter.createTabFromIntent(
        const TabIntent(
          type: 'nav_page',
          title: 'Explore',
          params: {'navIndex': 3, 'page': 'nav_page_3'},
        ),
      )!;
      single.addTab(tab, activate: true);

      await TabSessionManager.instance.flushSave();
      final json = appdata.tabCurrentSession!;

      // Destroy
      single.tabs.clear();

      // Restore
      final restoredSession = TabWorkingSession.fromJson(json)!;
      final entry = restoredSession.singlePane!.tabs.firstWhere((t) => t.id != 'single_home');
      final restoredTab = TabRouter.createTabFromIntent(
        entry.intent,
        tabId: entry.id,
        isRestored: true,
        hydrateImmediately: true,
      )!;
      single.addTab(restoredTab, activate: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: single,
              showTabBar: true,
              allowCrossPaneDrag: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ExplorePage), findsOneWidget);
    });

    testWidgets('4. ComicDetails Tab restore instantiates functional ComicPage with backward compatible keys', (tester) async {
      final tabWithCid = TabRouter.createTabFromIntent(
        const TabIntent(
          type: 'comic',
          title: 'Test Comic With CID',
          sourceKey: 'test_src',
          params: {'cid': 'comic_cid_99', 'sourceKey': 'test_src'},
        ),
        isRestored: true,
      )!;

      expect(tabWithCid.initialWidget, isA<ComicPage>());
      final comicPage = tabWithCid.initialWidget as ComicPage;
      expect(comicPage.id, 'comic_cid_99');
      expect(comicPage.sourceKey, 'test_src');
      expect(tabWithCid.historySyncUnlocked, isFalse);
    });

    testWidgets('5. Reader Tab restore instantiates ReaderHostWidget, preserves snapshot and locks history sync', (tester) async {
      final tab = TabRouter.createTabFromIntent(
        const TabIntent(
          type: 'reader',
          title: 'Reader Test',
          sourceKey: 'test_src',
          params: {'cid': 'reader_cid_88', 'sourceKey': 'test_src'},
        ),
        snapshot: const TabProgressSnapshot(ep: 3, page: 42, group: 1),
        isRestored: true,
      )!;

      expect(tab.pageBuilder, isNotNull);
      expect(tab.progressSnapshot?.ep, 3);
      expect(tab.progressSnapshot?.page, 42);
      expect(tab.progressSnapshot?.group, 1);
      expect(tab.historySyncUnlocked, isFalse);
    });

    testWidgets('6. Inactive Tab hydrates properly upon user switching (selectTab)', (tester) async {
      final single = TabPaneController(name: 'single');
      TabRouter.singlePaneController = single;

      final tab0 = TabItem(
        id: 'tab0',
        title: 'Tab 0',
        initialWidget: const Text('Tab 0 Active'),
        isHydrated: true,
      );
      final tab1 = TabItem(
        id: 'tab1',
        title: 'Tab 1',
        initialWidget: const Text('Tab 1 Inactive'),
        isHydrated: false,
      );

      single.tabs.addAll([tab0, tab1]);
      single.activeIndex = 0;

      expect(tab1.isHydrated, isFalse);

      // User switches to tab 1
      single.selectTab(1);

      expect(single.activeIndex, 1);
      expect(tab1.isHydrated, isTrue);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('7. Single pane session full restoration preserves ordering and active tab', (tester) async {
      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final sessionJson = {
        'version': 1,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'tabletTabMode': 'listPaneOnly',
        'isDualPane': false,
        'singlePane': {
          'paneName': 'single',
          'activeIndex': 2,
          'activeTabId': 'settings_page',
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'search_page',
              'title': 'Search',
              'intent': {'type': 'search_page', 'title': 'Search'},
              'isHydrated': false,
            },
            {
              'id': 'settings_page',
              'title': 'Settings',
              'intent': {'type': 'settings', 'title': 'Settings'},
              'isHydrated': false,
            },
          ],
        },
      };

      appdata.tabCurrentSession = sessionJson;
      await TabRouter.handleLaunchSession(isDualPane: false, tabletTabMode: 'listPaneOnly');

      expect(single.tabs.length, 3); // Home + search + settings
      expect(single.tabs.any((t) => t.id == 'search_page'), isTrue);
      expect(single.tabs.any((t) => t.id == 'settings_page'), isTrue);
      expect(single.activeTab?.id, 'settings_page');
      expect(single.activeTab?.isHydrated, isTrue);
    });

    testWidgets('8. Dual pane session full restoration across bothPanes', (tester) async {
      final left = TabPaneController(
        name: 'left',
        initialTabs: [TabItem(id: 'left_home', title: 'Home', isHydrated: true)],
      );
      final right = TabPaneController(name: 'right');
      TabletDualPaneController.leftTabController = left;
      TabletDualPaneController.rightTabController = right;

      final sessionJson = {
        'version': 1,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'tabletTabMode': 'bothPanes',
        'isDualPane': true,
        'leftPane': {
          'paneName': 'left',
          'activeIndex': 1,
          'activeTabId': 'nav_page_1',
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'nav_page_1',
              'title': 'Favorites',
              'intent': {
                'type': 'nav_page',
                'title': 'Favorites',
                'params': {'navIndex': 1, 'page': 'nav_page_1'},
              },
              'isHydrated': false,
            },
          ],
        },
        'rightPane': {
          'paneName': 'right',
          'activeIndex': 0,
          'activeTabId': 'settings_tab',
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'settings_tab',
              'title': 'Settings',
              'intent': {'type': 'settings', 'title': 'Settings'},
              'isHydrated': false,
            },
          ],
        },
      };

      appdata.tabCurrentSession = sessionJson;
      await TabRouter.handleLaunchSession(isDualPane: true, tabletTabMode: 'bothPanes');

      expect(left.tabs.length, 2); // Home + favorites
      expect(left.tabs.any((t) => t.id == 'nav_page_1'), isTrue);
      expect(left.activeTab?.id, 'nav_page_1');
      expect(left.activeTab?.isHydrated, isTrue);

      expect(right.tabs.length, 1);
      expect(right.tabs.first.id, 'settings_tab');
      expect(right.activeTab?.isHydrated, isTrue);
    });

    testWidgets('9. Dual pane session restored when window is narrowed to single pane merges gracefully', (tester) async {
      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final sessionJson = {
        'version': 1,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'tabletTabMode': 'bothPanes',
        'isDualPane': true,
        'leftPane': {
          'paneName': 'left',
          'activeIndex': 1,
          'activeTabId': 'tab_left_fav',
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'tab_left_fav',
              'title': 'Favorites',
              'intent': {
                'type': 'nav_page',
                'title': 'Favorites',
                'params': {'navIndex': 1, 'page': 'nav_page_1'},
              },
            },
          ],
        },
        'rightPane': {
          'paneName': 'right',
          'activeIndex': 0,
          'activeTabId': 'tab_right_set',
          'isHomeActive': false,
          'tabs': [
            {
              'id': 'tab_right_set',
              'title': 'Settings',
              'intent': {'type': 'settings', 'title': 'Settings'},
            },
          ],
        },
      };

      appdata.tabCurrentSession = sessionJson;
      // Launched under narrow single-pane mode
      await TabRouter.handleLaunchSession(isDualPane: false, tabletTabMode: 'listPaneOnly');

      expect(single.tabs.length, 3); // Home + tab_left_fav + tab_right_set
      expect(single.tabs.any((t) => t.id == 'tab_left_fav'), isTrue);
      expect(single.tabs.any((t) => t.id == 'tab_right_set'), isTrue);
      expect(single.activeTab?.isHydrated, isTrue);
    });

    testWidgets('10. Restoring tabs does not duplicate existing tabs or pollute reading history', (tester) async {
      final single = TabPaneController(
        name: 'single',
        initialTabs: [TabItem(id: 'single_home', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = single;

      final historyManager = HistoryManager();
      final initialHistoryCount = historyManager.getAll().length;

      final existingTab = TabRouter.createTabFromIntent(
        const TabIntent(
          type: 'reader',
          title: 'Existing Reader',
          sourceKey: 'test_src',
          params: {'cid': 'c_exist', 'sourceKey': 'test_src'},
        ),
        snapshot: const TabProgressSnapshot(ep: 1, page: 5),
      )!;
      single.addTab(existingTab, activate: true);

      expect(single.tabs.length, 2); // Home + existingTab

      // Restore session with same tab ID and same snapshot
      final sessionJson = {
        'version': 1,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'tabletTabMode': 'listPaneOnly',
        'isDualPane': false,
        'singlePane': {
          'paneName': 'single',
          'activeIndex': 1,
          'activeTabId': existingTab.id,
          'isHomeActive': false,
          'tabs': [
            {
              'id': existingTab.id,
              'title': 'Existing Reader',
              'intent': {
                'type': 'reader',
                'title': 'Existing Reader',
                'sourceKey': 'test_src',
                'params': {'cid': 'c_exist', 'sourceKey': 'test_src'},
              },
              'snapshot': {'ep': 1, 'page': 5},
            },
          ],
        },
      };

      appdata.tabCurrentSession = sessionJson;
      await TabRouter.handleLaunchSession(isDualPane: false, tabletTabMode: 'listPaneOnly');

      // Zero duplication: still 2 tabs (Home + existingTab)
      expect(single.tabs.length, 2);
      // Zero reading history pollution
      expect(historyManager.getAll().length, initialHistoryCount);
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}
