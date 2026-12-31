import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/local_comics_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('venera_nav_tab_sync_');
  late ComicSource mockSource;

  ComicSource createMockSource() {
    return ComicSource(
      'Nav Sync Test Source',
      'nav_sync_source',
      null,
      const CategoryData(
        title: 'Categories',
        categories: [],
        enableRankingPage: false,
        key: 'nav_sync_source',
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
      (cid) async => Res(
        ComicDetails.fromJson({
          'title': 'Comic $cid',
          'sourceKey': 'nav_sync_source',
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': {'c1': 'Chapter 1'},
        }),
      ),
      null,
      (cid, chapterId) async => const Res(<String>[]),
      null,
      null,
      'nav_sync_test.js',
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
  }

  setUpAll(() async {
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = false;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => tempDir.path,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (MethodCall methodCall) async => false,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/charging'),
      (MethodCall methodCall) async => null,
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
  });

  setUp(() {
    App.isInitialized = false;
    mockSource = createMockSource();
    ComicSourceManager().add(mockSource);

    appdata.settings['tabsEnabled'] = true;
    appdata.settings['tabPreviewEnabled'] = false;
    appdata.settings['tabletDualPaneEnabled'] = false;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabletDualPaneRatio'] = 0.42;
    appdata.settings['launcherHomeEnabled'] = false;
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['eventsEnabled'] = false;
    appdata.settings['enablePageAnimation'] = false;
    appdata.settings['navPosition'] = 'original';
    appdata.settings['navBehavior'] = 'auto';
    appdata.settings['initialPage'] = '0';
    appdata.tabRestoreSessionOnLaunch = false;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;

    WindowFrame.titleStripOwners.value = 0;
    TabRouter.clearControllerOverrides();
    TabletDualPaneController.clearControllerOverrides();
    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    TabSessionManager.instance.hasHandledLaunch = true;
  });

  tearDown(() {
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    DesktopManager.instance.resetForTest();
    ComicSourceManager().remove('nav_sync_source');
    WindowFrame.titleStripOwners.value = 0;
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  Future<void> pumpMainPage(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          App.registerForceRebuild(() {
            if (context.mounted) {
              void rebuild(Element el) {
                el.markNeedsBuild();
                el.visitChildren(rebuild);
              }
              (context as Element).visitChildren(rebuild);
              setState(() {});
            }
          });
          return MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  NaviPaneState findNaviPaneState(WidgetTester tester) {
    return tester.state<NaviPaneState>(find.byType(NaviPane));
  }

  bool isSideNavItemHighlighted(WidgetTester tester, int index) {
    final container = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byKey(ValueKey('navi-side-$index')),
        matching: find.byType(AnimatedContainer),
      ),
    );
    final decoration = container.decoration as BoxDecoration?;
    return decoration?.color != null;
  }

  IconData sideNavItemIcon(WidgetTester tester, int index) {
    final icon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(ValueKey('navi-side-$index')),
        matching: find.byType(Icon),
      ),
    );
    return icon.icon!;
  }

  IconData bottomNavItemIcon(WidgetTester tester, int index) {
    final icon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(ValueKey('navi-bottom-$index')),
        matching: find.byType(Icon),
      ),
    );
    return icon.icon!;
  }

  TabItem makeNonNavTab({
    required String id,
    required String title,
    required TabIntent intent,
    required Widget widget,
  }) {
    return TabItem(
      id: id,
      title: title,
      icon: Icons.tab,
      intent: intent,
      initialWidget: widget,
    );
  }

  group('1. Tab mode enabled: navigation bar sync & empty selection state', () {
    testWidgets(
      '1-5: initial Home highlighted -> Search clears selection -> Favorites highlights Favorites -> non-nav tabs do not highlight Home -> clicking Home reactivates Home tab without duplicate',
      (tester) async {
        await pumpMainPage(tester, size: const Size(1200, 800));

        final leftCtrl = DesktopManager.instance.activeDesktop.leftController;
        final naviState = findNaviPaneState(tester);

        // 1. Initial Home Tab highlights Home
        expect(leftCtrl.activeTab?.isHome, isTrue);
        expect(naviState.selectedPage, 0);
        expect(naviState.currentPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
        expect(sideNavItemIcon(tester, 0), Icons.home);
        expect(isSideNavItemHighlighted(tester, 1), isFalse);
        expect(find.byType(HomePage), findsOneWidget);

        // 2. Switch to Search Tab -> empty selection state (no nav item highlighted)
        leftCtrl.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const SearchPage(),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();

        expect(leftCtrl.activeTab?.id, 'search_page');
        expect(naviState.selectedPage, isNull);
        for (var i = 0; i < 5; i++) {
          expect(isSideNavItemHighlighted(tester, i), isFalse);
        }
        expect(sideNavItemIcon(tester, 0), Icons.home_outlined);
        expect(find.byType(SearchPage), findsOneWidget);

        // 5. From empty selection state (even though currentPage == 0), tapping Home reactivates left_home without creating duplicate tab
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();

        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(
          leftCtrl.tabs.where((t) => t.isHome).length,
          1,
          reason: 'Must not create duplicate Home tab',
        );
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
        expect(sideNavItemIcon(tester, 0), Icons.home);
        expect(find.byType(HomePage), findsOneWidget);

        // 3. Click Favorites nav item -> opens/highlights Favorites
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();

        expect(leftCtrl.activeTab?.id, 'nav_page_1');
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 0), isFalse);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);
        expect(sideNavItemIcon(tester, 1), Icons.local_activity);
        expect(find.byType(FavoritesPage), findsOneWidget);

        // 4. Non-nav tabs (Settings, Comic Details, Reader, Aggregated Search) never highlight Home
        final nonNavTabs = <TabItem>[
          makeNonNavTab(
            id: 'settings_page',
            title: 'Settings',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Settings',
              params: {'page': 'settings_page'},
            ),
            widget: const SettingsPage(),
          ),
          makeNonNavTab(
            id: 'comic_nav_sync_source_c1',
            title: 'Comic C1',
            intent: const TabIntent(
              type: 'comic',
              title: 'Comic C1',
              sourceKey: 'nav_sync_source',
              params: {'id': 'c1', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Mock Comic Details'),
          ),
          makeNonNavTab(
            id: 'reader_nav_sync_source_c1',
            title: 'Reader C1',
            intent: const TabIntent(
              type: 'reader',
              title: 'Reader C1',
              sourceKey: 'nav_sync_source',
              params: {'cid': 'c1', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Mock Reader'),
          ),
        ];

        for (final tab in nonNavTabs) {
          leftCtrl.addTab(tab, activate: true);
          await tester.pumpAndSettle();
          expect(leftCtrl.activeTab?.id, tab.id);
          expect(naviState.selectedPage, isNull);
          for (var i = 0; i < 5; i++) {
            expect(isSideNavItemHighlighted(tester, i), isFalse);
          }
          expect(sideNavItemIcon(tester, 0), Icons.home_outlined);
        }
      },
    );

    testWidgets(
      '7 & 8: sequential multi-tab switching via TabBar and closing active tab restores nav selection',
      (tester) async {
        await pumpMainPage(tester, size: const Size(1200, 800));

        final leftCtrl = DesktopManager.instance.activeDesktop.leftController;
        final naviState = findNaviPaneState(tester);

        // Open Search, Favorites, Comic Details tabs
        leftCtrl.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'Search Tab',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const Text('Search Body'),
          ),
          activate: false,
        );
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        leftCtrl.addTab(
          makeNonNavTab(
            id: 'comic_nav_sync_source_c2',
            title: 'Comic Tab',
            intent: const TabIntent(
              type: 'comic',
              title: 'Comic Tab',
              sourceKey: 'nav_sync_source',
              params: {'id': 'c2', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Comic Body'),
          ),
          activate: false,
        );
        await tester.pumpAndSettle();

        // Sequence: Favorites -> Search Tab (via TabBar tap) -> Favorites -> Comic Tab -> Home
        expect(naviState.selectedPage, 1);

        await tester.tap(find.text('Search Tab'));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'search_page');
        expect(naviState.selectedPage, isNull);

        await tester.tap(find.text('Favorites').first);
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'nav_page_1');
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);

        await tester.tap(find.text('Comic Tab'));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'comic_nav_sync_source_c2');
        expect(naviState.selectedPage, isNull);

        await tester.tap(find.text('Home'));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);

        // Switch to Search Tab, then close it -> history falls back to Home -> Home highlighted
        leftCtrl.selectTab(leftCtrl.tabs.indexWhere((t) => t.id == 'search_page'));
        await tester.pumpAndSettle();
        expect(naviState.selectedPage, isNull);

        final searchIdx = leftCtrl.tabs.indexWhere((t) => t.id == 'search_page');
        leftCtrl.closeTab(searchIdx);
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);

        // Activate Favorites then Comic Tab, close Comic Tab -> falls back to Favorites -> Favorites highlighted
        leftCtrl.selectTab(leftCtrl.tabs.indexWhere((t) => t.id == 'nav_page_1'));
        leftCtrl.selectTab(
          leftCtrl.tabs.indexWhere((t) => t.id == 'comic_nav_sync_source_c2'),
        );
        await tester.pumpAndSettle();
        expect(naviState.selectedPage, isNull);

        leftCtrl.closeTab(
          leftCtrl.tabs.indexWhere((t) => t.id == 'comic_nav_sync_source_c2'),
        );
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'nav_page_1');
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);
      },
    );

    testWidgets(
      'Bottom nav mode (narrow width < 600) supports empty selection and Home re-activation',
      (tester) async {
        await pumpMainPage(tester, size: const Size(450, 800));

        final leftCtrl = DesktopManager.instance.activeDesktop.leftController;
        final naviState = findNaviPaneState(tester);

        expect(find.byKey(const ValueKey('navi-bottom-0')), findsOneWidget);
        expect(naviState.selectedPage, 0);
        expect(bottomNavItemIcon(tester, 0), Icons.home);

        // Open Search tab -> bottom nav clears highlight
        leftCtrl.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const Text('Bottom Search'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();

        expect(naviState.selectedPage, isNull);
        expect(bottomNavItemIcon(tester, 0), Icons.home_outlined);
        expect(bottomNavItemIcon(tester, 1), Icons.local_activity_outlined);
        expect(find.text('Bottom Search'), findsOneWidget);

        // Tap Home in bottom nav -> reactivates Home tab & restores Home highlight
        await tester.tap(find.byKey(const ValueKey('navi-bottom-0')));
        await tester.pumpAndSettle();

        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);
        expect(bottomNavItemIcon(tester, 0), Icons.home);
        expect(find.byType(HomePage), findsOneWidget);
      },
    );

    testWidgets(
      'PaneAction Search and Settings open independent tabs, clear nav selection, and Home reactivates Home tab',
      (tester) async {
        await pumpMainPage(tester, size: const Size(1200, 800));

        final leftCtrl = DesktopManager.instance.activeDesktop.leftController;
        final naviState = findNaviPaneState(tester);

        // From Home, tap Settings paneAction
        await tester.tap(find.byIcon(Icons.settings));
        await tester.pumpAndSettle();

        expect(leftCtrl.activeTab?.id, 'settings_page');
        expect(naviState.selectedPage, isNull);
        expect(isSideNavItemHighlighted(tester, 0), isFalse);
        expect(find.byType(SettingsPage), findsOneWidget);

        // Tap Home -> back to Home
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);

        // Switch to Favorites, then tap Search paneAction
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        expect(naviState.selectedPage, 1);

        await tester.tap(find.byIcon(Icons.search).last);
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'search_page');
        expect(naviState.selectedPage, isNull);
        expect(isSideNavItemHighlighted(tester, 1), isFalse);
        expect(find.byType(SearchPage), findsOneWidget);

        // Tap Home -> activates Home tab
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
      },
    );
  });

  group('2. Repeated tap on active nav button (pop to root & idempotency)', () {
    testWidgets(
      '6 & supplementary: re-tapping Home at root is idempotent; re-tapping from HistoryPage / LocalComicsPage / deeper subpage / Favorites subpage pops to root',
      (tester) async {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await pumpMainPage(tester, size: const Size(1200, 800));

        final desktop = DesktopManager.instance.activeDesktop;
        final leftCtrl = desktop.leftController;
        final rightCtrl = desktop.rightController;
        final naviState = findNaviPaneState(tester);

        // Add a right-pane tab to ensure dual-pane right state is preserved
        rightCtrl.addTab(
          makeNonNavTab(
            id: 'comic_nav_sync_source_r1',
            title: 'Right Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Right Comic',
              sourceKey: 'nav_sync_source',
              params: {'id': 'r1', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Right Pane Content'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();
        expect(find.text('Right Pane Content'), findsOneWidget);

        // Root idempotency check
        final homeTab = leftCtrl.activeTab!;
        expect(homeTab.id, 'left_home');
        expect(homeTab.navigatorKey.currentState!.canPop(), isFalse);
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(leftCtrl.tabs.length, 1);
        expect(leftCtrl.activeTab?.id, 'left_home');
        expect(naviState.selectedPage, 0);

        // Home -> HistoryPage -> tap Home -> returns to Home root
        await tester.tap(find.text('History'));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsOneWidget);
        expect(homeTab.navigatorKey.currentState!.canPop(), isTrue);

        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);
        expect(homeTab.navigatorKey.currentState!.canPop(), isFalse);
        expect(find.text('Right Pane Content'), findsOneWidget);

        // Home -> LocalComicsPage -> tap Home -> returns to Home root
        await tester.tap(find.text('Local'));
        await tester.pumpAndSettle();
        expect(find.byType(LocalComicsPage), findsOneWidget);
        expect(homeTab.navigatorKey.currentState!.canPop(), isTrue);

        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.byType(LocalComicsPage), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);
        expect(homeTab.navigatorKey.currentState!.canPop(), isFalse);

        // Home -> deeper nested subpage (3 levels) -> tap Home -> returns to Home root
        homeTab.navigatorKey.currentState!.push(
          MaterialPageRoute(builder: (_) => const Text('Level 2 Subpage')),
        );
        homeTab.navigatorKey.currentState!.push(
          MaterialPageRoute(builder: (_) => const Text('Level 3 Subpage')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Level 3 Subpage'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.text('Level 3 Subpage'), findsNothing);
        expect(find.text('Level 2 Subpage'), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);

        // Non-Home nav page (Favorites) generic subpage pop-to-root
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        final favTab = leftCtrl.activeTab!;
        expect(favTab.id, 'nav_page_1');
        expect(naviState.selectedPage, 1);

        favTab.navigatorKey.currentState!.push(
          MaterialPageRoute(builder: (_) => const Text('Fav Subpage')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Fav Subpage'), findsOneWidget);
        expect(favTab.navigatorKey.currentState!.canPop(), isTrue);

        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        expect(find.text('Fav Subpage'), findsNothing);
        expect(find.byType(FavoritesPage), findsOneWidget);
        expect(favTab.navigatorKey.currentState!.canPop(), isFalse);
        expect(naviState.selectedPage, 1);
        expect(rightCtrl.activeTab?.id, 'comic_nav_sync_source_r1');
      },
    );

    testWidgets(
      '9: Dual-pane right pane tab switches do not overwrite left nav selection',
      (tester) async {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await pumpMainPage(tester, size: const Size(1200, 800));

        final desktop = DesktopManager.instance.activeDesktop;
        final leftCtrl = desktop.leftController;
        final rightCtrl = desktop.rightController;
        final naviState = findNaviPaneState(tester);

        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        expect(leftCtrl.activeTab?.id, 'nav_page_1');
        expect(naviState.selectedPage, 1);

        // Open and switch multiple right-pane tabs
        rightCtrl.addTab(
          makeNonNavTab(
            id: 'comic_nav_sync_source_10',
            title: 'Right 10',
            intent: const TabIntent(
              type: 'comic',
              title: 'Right 10',
              sourceKey: 'nav_sync_source',
              params: {'id': '10', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Right Body 10'),
          ),
          activate: true,
        );
        rightCtrl.addTab(
          makeNonNavTab(
            id: 'reader_nav_sync_source_11',
            title: 'Right 11',
            intent: const TabIntent(
              type: 'reader',
              title: 'Right 11',
              sourceKey: 'nav_sync_source',
              params: {'cid': '11', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Right Body 11'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();

        expect(rightCtrl.activeTab?.id, 'reader_nav_sync_source_11');
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);

        rightCtrl.selectTab(0);
        await tester.pumpAndSettle();
        expect(rightCtrl.activeTab?.id, 'comic_nav_sync_source_10');
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);
      },
    );

    testWidgets(
      'Single-pane & listPaneOnly dual-pane re-tap pops active tab subpages without affecting independent tabs or detail pane',
      (tester) async {
        // Part A: Single-pane tabsEnabled == true
        appdata.settings['tabletDualPaneEnabled'] = false;
        await pumpMainPage(tester, size: const Size(900, 800));

        final desktop = DesktopManager.instance.activeDesktop;
        final leftCtrl = desktop.leftController;
        final naviState = findNaviPaneState(tester);

        // Open an independent Search tab in background
        leftCtrl.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'BG Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const Text('BG Search Body'),
          ),
          activate: false,
        );

        final homeTab = leftCtrl.activeTab!;
        homeTab.navigatorKey.currentState!.push(
          MaterialPageRoute(builder: (_) => const Text('Single Pane Subpage')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Single Pane Subpage'), findsOneWidget);

        // Re-tap Home -> pops subpage back to Home root, keeps BG Search tab intact
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.text('Single Pane Subpage'), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);
        expect(leftCtrl.tabs.any((t) => t.id == 'search_page'), isTrue);
        expect(naviState.selectedPage, 0);

        // Part B: Dual-pane listPaneOnly
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'listPaneOnly';
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pumpAndSettle();
        DesktopManager.instance.resetForTest();
        await pumpMainPage(tester, size: const Size(1200, 800));

        final dualDesktop = DesktopManager.instance.activeDesktop;
        final dualLeftCtrl = dualDesktop.leftController;
        final dualNaviState = findNaviPaneState(tester);

        // Push a detail page onto right detail navigator
        dualDesktop.dualDetailNavigatorKey.currentState!.push(
          MaterialPageRoute(builder: (_) => const Text('Detail Pane Content')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Detail Pane Content'), findsOneWidget);

        // Push History on left Home tab
        await tester.tap(find.text('History'));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsOneWidget);

        // Re-tap Home -> pops left History back to HomePage, leaves Detail Pane Content untouched
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);
        expect(find.text('Detail Pane Content'), findsOneWidget);
        expect(dualNaviState.selectedPage, 0);

        // Opening non-nav tab in leftController clears nav selection
        dualLeftCtrl.addTab(
          makeNonNavTab(
            id: 'comic_nav_sync_source_lp1',
            title: 'Left Comic',
            intent: const TabIntent(
              type: 'comic',
              title: 'Left Comic',
              sourceKey: 'nav_sync_source',
              params: {'id': 'lp1', 'sourceKey': 'nav_sync_source'},
            ),
            widget: const Text('Left Comic Body'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();
        expect(dualNaviState.selectedPage, isNull);
      },
    );
  });

  group('3. Lifecycle & listener leak prevention', () {
    testWidgets(
      '10: mounting, switching desktops, and unmounting leaves no leaked listeners or exceptions',
      (tester) async {
        await pumpMainPage(tester, size: const Size(1200, 800));
        final d1 = DesktopManager.instance.activeDesktop;

        // Create second desktop and switch between them
        final d2 = DesktopManager.instance.createDesktop(
          name: 'Desktop 2',
          activate: true,
        );
        await tester.pumpAndSettle();

        d2.leftController.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'D2 Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const Text('D2 Search Body'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();

        // Switch back to d1 -> d1 still highlights Home
        DesktopManager.instance.switchDesktop(d1.desktopId);
        await tester.pumpAndSettle();
        expect(d1.leftController.activeTab?.isHome, isTrue);

        // Unmount MainPage
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Mutating controllers after unmount must not throw or crash
        d1.leftController.addTab(
          makeNonNavTab(
            id: 'search_page_after_dispose',
            title: 'After Dispose',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const SizedBox(),
          ),
          activate: true,
        );
        d2.leftController.selectTab(0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('4. Backward compatibility: Tab mode OFF (tabsEnabled == false)', () {
    testWidgets(
      'Preserves original selection, page switching, shell Navigator pop-to-root, and no null selection',
      (tester) async {
        appdata.settings['tabsEnabled'] = false;
        await pumpMainPage(tester, size: const Size(1200, 800));

        final desktop = DesktopManager.instance.activeDesktop;
        final naviState = findNaviPaneState(tester);

        expect(find.byType(TabBarWidget), findsNothing);
        expect(naviState.currentPage, 0);
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
        expect(find.byType(HomePage), findsOneWidget);

        // Switch to Favorites -> highlights Favorites, displays FavoritesPage
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        expect(naviState.currentPage, 1);
        expect(naviState.selectedPage, 1);
        expect(isSideNavItemHighlighted(tester, 1), isTrue);
        expect(find.byType(FavoritesPage), findsOneWidget);

        // Switch back to Home, push HistoryPage via shell navigator, tap Home -> pops to Home root
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(naviState.currentPage, 0);
        expect(naviState.selectedPage, 0);

        await tester.tap(find.text('History'));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsOneWidget);
        expect(desktop.shellNavigatorKey.currentState!.canPop(), isTrue);

        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(find.byType(HistoryPage), findsNothing);
        expect(find.byType(HomePage), findsOneWidget);
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);

        // Mutating leftController while tabsEnabled == false must NOT introduce empty selection
        desktop.leftController.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const Text('Should not appear'),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();
        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
      },
    );

    testWidgets(
      'Standalone NaviPane with tabsEnabled == false keeps onPageChanged idempotent when currentPage == index',
      (tester) async {
        appdata.settings['tabsEnabled'] = false;
        int onPageChangedCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 900,
              height: 800,
              child: NaviPane(
                paneItems: [
                  PaneItemEntry(
                    label: 'Home',
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home,
                  ),
                  PaneItemEntry(
                    label: 'Favorites',
                    icon: Icons.local_activity_outlined,
                    activeIcon: Icons.local_activity,
                  ),
                ],
                paneActions: const [],
                pageBuilder: (page) => Text('Page $page'),
                onPageChanged: (_) => onPageChangedCalls++,
                observer: NaviObserver(),
                navigatorKey: GlobalKey<NavigatorState>(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final naviState = findNaviPaneState(tester);
        expect(naviState.selectedPage, 0);
        expect(onPageChangedCalls, 0);

        // Tap already active item 0 -> onPageChanged must NOT be called
        await tester.tap(find.byKey(const ValueKey('navi-side-0')));
        await tester.pumpAndSettle();
        expect(onPageChangedCalls, 0);

        // Tap item 1 -> onPageChanged called once
        await tester.tap(find.byKey(const ValueKey('navi-side-1')));
        await tester.pumpAndSettle();
        expect(onPageChangedCalls, 1);
        expect(naviState.selectedPage, 1);
      },
    );

    testWidgets(
      'Turning tabsEnabled from true to false restores highlighted nav selection',
      (tester) async {
        appdata.settings['tabsEnabled'] = true;
        await pumpMainPage(tester, size: const Size(1200, 800));

        final leftCtrl = DesktopManager.instance.activeDesktop.leftController;
        final naviState = findNaviPaneState(tester);

        leftCtrl.addTab(
          makeNonNavTab(
            id: 'search_page',
            title: 'Search',
            intent: const TabIntent(
              type: 'nav_page',
              title: 'Search',
              params: {'page': 'search_page'},
            ),
            widget: const SearchPage(),
          ),
          activate: true,
        );
        await tester.pumpAndSettle();
        expect(naviState.selectedPage, isNull);

        appdata.settings['tabsEnabled'] = false;
        App.forceRebuild();
        await tester.pumpAndSettle();

        expect(naviState.selectedPage, 0);
        expect(isSideNavItemHighlighted(tester, 0), isTrue);
      },
    );
  });
}
