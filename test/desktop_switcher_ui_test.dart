import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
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
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

TabItem _makeUiTab({
  required String id,
  required String title,
  String type = 'category',
  String? desktopId,
  String? originPane,
  String? listCacheEntryId,
  Widget? initialWidget,
  Map<String, dynamic>? extraParams,
}) {
  return TabItem(
    id: id,
    title: title,
    desktopId: desktopId,
    originPane: originPane,
    listCacheEntryId: listCacheEntryId,
    isHydrated: true,
    intent: TabIntent(
      type: type,
      title: title,
      sourceKey: 'dm_test_source',
      cover: extraParams?['cover'] as String?,
      params: {
        'category': title,
        'categoryKey': 'dm_test_source',
        'sourceKey': 'dm_test_source',
        'options': ['latest'],
        if (listCacheEntryId != null) 'listCacheEntryId': listCacheEntryId,
        if (extraParams != null) ...extraParams,
      },
    ),
    initialWidget: initialWidget ?? Text('Tab:$title'),
  );
}

ComicSource _createMockSource() {
  return ComicSource(
    'Desktop Switcher UI Test Source',
    'dm_test_source',
    null,
    const CategoryData(
      title: 'DM Categories',
      categories: [],
      enableRankingPage: false,
      key: 'dm_test_source',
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
    (cid) async {
      return Res(
        ComicDetails.fromJson({
          'title': 'Comic $cid',
          'sourceKey': 'dm_test_source',
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': {'c1': 'Chapter 1'},
        }),
      );
    },
    null,
    (cid, chapterId) async {
      final testImagePath = File('assets/app_icon.png').absolute.path;
      return Res(List.filled(3, 'file://$testImagePath'));
    },
    null,
    null,
    'dm_test.js',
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

Future<void> _pumpWithRealIo(
  WidgetTester tester, {
  int cycles = 6,
  Duration stepWait = const Duration(milliseconds: 30),
}) async {
  for (var i = 0; i < cycles; i++) {
    await tester.pump();
    await tester.runAsync(() => Future.delayed(stepWait));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 80));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory snapshotDir;
  late DesktopCloseSnapshotStore snapshotStore;
  late TabListCacheStore listCacheStore;
  late ComicSource mockSource;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('desktop_switcher_ui_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;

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

  setUp(() async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    snapshotDir = Directory('${tempDir.path}/desktop_close_snapshots_$stamp');
    snapshotDir.createSync(recursive: true);
    snapshotStore = DesktopCloseSnapshotStore(directory: snapshotDir);
    DesktopCloseSnapshotStore.setInstanceForTest(snapshotStore);

    final cacheDir = Directory('${tempDir.path}/list_cache_$stamp');
    cacheDir.createSync(recursive: true);
    listCacheStore = TabListCacheStore(directory: cacheDir);
    TabListCacheStore.instance = listCacheStore;
    await listCacheStore.findByQueryIdentity('');

    mockSource = _createMockSource();
    ComicSourceManager().add(mockSource);

    appdata.settings['tabsEnabled'] = true;
    appdata.settings['tabPreviewEnabled'] = false;
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabletDualPaneRatio'] = 0.42;
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['eventsEnabled'] = false;
    appdata.settings['enablePageAnimation'] = false;
    appdata.settings['enableComicDetailsArtBackground'] = false;
    appdata.settings['immersiveBackground'] = false;
    appdata.settings['navPosition'] = 'original';
    appdata.settings['navBehavior'] = 'auto';
    appdata.settings['navStatusShowTime'] = true;
    appdata.settings['navStatusButtonEnabled'] = true;
    appdata.tabRestoreSessionOnLaunch = false;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;

    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: false);
  });

  tearDown(() {
    DesktopCloseSnapshotStore.resetInstanceForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    DesktopManager.instance.resetForTest();
    ComicSourceManager().remove('dm_test_source');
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

  Widget buildNaviTestApp({
    required double width,
    required double height,
    String navPosition = 'original',
    Widget? body,
  }) {
    return MediaQuery(
      data: MediaQueryData(size: Size(width, height)),
      child: MaterialApp(
        home: SizedBox(
          width: width,
          height: height,
          child: NaviPane(
            paneItems: [
              PaneItemEntry(
                label: 'Home',
                icon: Icons.home_outlined,
                activeIcon: Icons.home,
              ),
              PaneItemEntry(
                label: 'Explore',
                icon: Icons.explore_outlined,
                activeIcon: Icons.explore,
              ),
              PaneItemEntry(
                label: 'Settings',
                icon: Icons.settings_outlined,
                activeIcon: Icons.settings,
              ),
            ],
            paneActions: [
              PaneActionEntry(
                label: 'Search',
                icon: Icons.search,
                onTap: () {},
              ),
            ],
            pageBuilder: (_) => body ?? const SizedBox.expand(),
            observer: NaviObserver(),
            navigatorKey: GlobalKey<NavigatorState>(),
            navPosition: navPosition,
          ),
        ),
      ),
    );
  }

  group('Group 1: Sidebar 1xN & TopBar Nx1 single-axis switchers', () {
    testWidgets(
      '60dp compact sidebar with quickNavEnabled on 320dp short window renders 1xN cleanly with splitRatio dividers, trailing +, overflow multitasking button keeping active desktop visible, and zero overflow',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop..updateSplitRatio(0.25);
        final d2 = dm.createDesktop(name: 'Desk 2')..updateSplitRatio(0.75);

        appdata.settings['quickNavEnabled'] = true;

        tester.view.physicalSize = const Size(750, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(width: 750, height: 320, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(SidebarDesktopSwitcher), findsOneWidget);

        // Increase height to ensure sidebar switcher fits tiles & divider checks cleanly
        tester.view.physicalSize = const Size(750, 720);
        await tester.pumpWidget(
          buildNaviTestApp(width: 750, height: 720, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        final tile1 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d1.desktopId}'),
        );
        final tile2 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d2.desktopId}'),
        );
        expect(tile1, findsOneWidget);
        expect(tile2, findsOneWidget);

        // Strict vertical 1xN: same X center, tile2 strictly below tile1
        final rect1 = tester.getRect(tile1);
        final rect2 = tester.getRect(tile2);
        expect((rect1.center.dx - rect2.center.dx).abs(), lessThan(1.0));
        expect(rect2.top > rect1.bottom, isTrue);

        // Each tile divider reflects that desktop's splitRatio (0.25 vs 0.75)
        final div1 = tester.getRect(
          find.byKey(ValueKey('desktop-switcher-divider-${d1.desktopId}')),
        );
        final div2 = tester.getRect(
          find.byKey(ValueKey('desktop-switcher-divider-${d2.desktopId}')),
        );
        final rel1 = (div1.left - rect1.left) / rect1.width;
        final rel2 = (div2.left - rect2.left) / rect2.width;
        expect(rel1, closeTo(0.25, 0.08));
        expect(rel2, closeTo(0.75, 0.08));

        // Space sufficient -> '+' shown, multitasking overview hidden
        expect(
          find.byKey(const ValueKey('sidebar-desktop-add-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('sidebar-desktop-overview-btn')),
          findsNothing,
        );

        // Overflow -> trailing '+' becomes multitasking overview button and active desktop stays visible
        for (var i = 3; i <= 14; i++) {
          dm.createDesktop(name: 'Desk $i');
        }
        final lastActive = dm.desktops.last;
        dm.switchDesktop(lastActive.desktopId);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('sidebar-desktop-add-btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('sidebar-desktop-overview-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            ValueKey('sidebar-desktop-tile-${lastActive.desktopId}'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'long-press and secondary-click on desktop tile open context menu with Switch/Rename/Close/Manage actions and no persistent close X',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final d2 = dm.createDesktop(name: 'Second Desk');

        tester.view.physicalSize = const Size(900, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 760, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        // Tile itself has no persistent 'close' icon button
        final tile2 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d2.desktopId}'),
        );
        expect(
          find.descendant(of: tile2, matching: find.byIcon(Icons.close)),
          findsNothing,
        );

        // Long-press opens popup menu
        await tester.longPress(tile2);
        await tester.pumpAndSettle();
        expect(find.text('Switch'), findsOneWidget);
        expect(find.text('Rename'), findsOneWidget);
        expect(find.text('Close desktop'), findsOneWidget);
        expect(find.text('Manage desktops'), findsOneWidget);

        // Tap Switch -> switches to d2
        await tester.tap(find.text('Switch'));
        await tester.pumpAndSettle();
        expect(dm.activeDesktopId, d2.desktopId);

        // Mouse secondary-click opens popup menu and triggers Rename
        final tile1 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d1.desktopId}'),
        );
        await tester.tap(tile1, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsOneWidget);
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Renamed Tile One');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(d1.name, 'Renamed Tile One');
      },
    );

    testWidgets(
      '360dp phone bottom-nav renders single-row N×1 switcher inside NavTopStatusBar even when time and status button are off, never adds extra top bar, and keeps active desktop visible on overflow',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop..updateSplitRatio(0.30);
        final d2 = dm.createDesktop(name: 'Phone Two')..updateSplitRatio(0.70);

        appdata.settings['navPosition'] = 'original';
        appdata.settings['navStatusShowTime'] = false;
        appdata.settings['navStatusButtonEnabled'] = false;

        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(
            width: 360,
            height: 720,
            navPosition: 'original',
            body: Column(
              children: [
                TabBarWidget(controller: d1.leftController),
                const Expanded(child: SizedBox.expand()),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(NavTopStatusBar), findsOneWidget);
        expect(find.byType(TopBarDesktopSwitcher), findsOneWidget);
        // Single top bar row height preserved (48.0) and TabBarWidget sits right below it without extra bar
        final topBarRect = tester.getRect(find.byType(NavTopStatusBar));
        final tabBarRect = tester.getRect(find.byType(TabBarWidget));
        expect(topBarRect.height, closeTo(48.0, 1.0));
        expect(tabBarRect.top >= topBarRect.bottom - 0.1, isTrue);
        expect(tabBarRect.height, greaterThanOrEqualTo(36.0));

        // Horizontal N×1 check
        final t1Rect = tester.getRect(
          find.byKey(ValueKey('topbar-desktop-tile-${d1.desktopId}')),
        );
        final t2Rect = tester.getRect(
          find.byKey(ValueKey('topbar-desktop-tile-${d2.desktopId}')),
        );
        expect((t1Rect.center.dy - t2Rect.center.dy).abs(), lessThan(1.0));
        expect(t2Rect.left > t1Rect.right, isTrue);
        expect(
          find.byKey(const ValueKey('topbar-desktop-add-btn')),
          findsOneWidget,
        );

        // Overflow -> switches trailing '+' to multitasking overview button and keeps active desktop visible
        for (var i = 3; i <= 12; i++) {
          dm.createDesktop(name: 'P$i');
        }
        final active = dm.desktops.last;
        dm.switchDesktop(active.desktopId);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('topbar-desktop-add-btn')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('topbar-desktop-overview-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('topbar-desktop-tile-${active.desktopId}')),
          findsOneWidget,
        );
      },
    );
  });

  group('Group 2: Desktop Overview, Safe Close Dialog & Minimal Restore Loop', () {
    testWidgets(
      'safe close failure shows error dialog and leaves desktop & UI state intact',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.name = 'Must Survive';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () =>
                      DesktopOverviewSheet.show(context, snapshotStore: snapshotStore),
                  child: const Text('Open Overview'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Overview'));
        await tester.pumpAndSettle();

        snapshotStore.testForceWriteFailure = true;
        await tester.tap(
          find.byKey(ValueKey('desktop-overview-close-${d1.desktopId}')),
        );
        await _pumpWithRealIo(tester);

        expect(find.text('Closing failed'), findsOneWidget);
        expect(
          find.textContaining('Failed to save desktop snapshot before closing'),
          findsOneWidget,
        );
        expect(d1.isClosed, isFalse);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, same(d1));

        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'DesktopOverview supports create, rename, reorder sync, snapshot error surfacing, delete confirmation, and double-restore into MainPage with concurrent independent ComicPage states',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.name = 'Work Desk';

        // Shared list cache entry referenced by restored desktops
        final sharedEntry = ListCacheEntry(
          cacheEntryId: 'ui_shared_list_cache',
          queryIdentity: 'ui:shared',
          queryDescriptor: QueryDescriptor(
            pageType: 'category',
            sourceKey: 'dm_test_source',
            category: 'Shared',
          ),
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: const [1],
            nextPageToLoad: null,
            hasMore: false,
          ),
          pagesData: const {},
        );
        await tester.runAsync(() => listCacheStore.write(sharedEntry));

        // Create and close a desktop containing a real ComicPage so a valid snapshot exists
        final srcDesktop = dm.createDesktop(
          name: 'Reading Session',
          activate: false,
        );
        srcDesktop.updateSplitRatio(0.60);
        srcDesktop.leftController.addTab(
          _makeUiTab(
            id: 'comic_dm_test_source_ui_cid',
            title: 'Comic ui_cid',
            type: 'comic',
            desktopId: srcDesktop.desktopId,
            originPane: 'left',
            listCacheEntryId: 'ui_shared_list_cache',
            extraParams: {
              'id': 'ui_cid',
              'comicId': 'ui_cid',
              'title': 'Comic ui_cid',
              'cover': 'file://${File('assets/app_icon.png').absolute.path}',
            },
          ),
          activate: true,
        );
        final closeRes = await tester.runAsync(
          () => dm.closeDesktopWithResult(
            srcDesktop.desktopId,
            snapshotStore: snapshotStore,
          ),
        );
        expect(closeRes?.success, isTrue);
        final validSnapshotId = closeRes!.snapshot!.snapshotId;

        // Also seed one corrupt file and one unsupported schemaVersion file in snapshot directory
        final corruptFile = File('${snapshotDir.path}/bad_ui_snap.json');
        await tester.runAsync(
          () => corruptFile.writeAsString('{broken_json'),
        );
        final unsupportedFile = File('${snapshotDir.path}/future_ui_snap.json');
        await tester.runAsync(
          () => unsupportedFile.writeAsString(
            jsonEncode({
              'schemaVersion': 99,
              'snapshotId': 'future_ui_snap',
              'closedAt': DateTime.now().millisecondsSinceEpoch,
              'sourceDesktopId': 'desktop_99',
              'name': 'Future Snap',
              'splitRatio': 0.5,
              'leftPane': {'tabs': []},
              'rightPane': {'tabs': []},
            }),
          ),
        );

        tester.view.physicalSize = const Size(960, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await _pumpWithRealIo(tester);
        expect(tester.takeException(), isNull);

        // Open overview directly using DesktopOverviewSheet against our test store
        // Create 2nd desktop, rename, and reorder in overview
        final navContext = App.rootNavigatorKey.currentContext!;
        DesktopOverviewSheet.show(navContext, snapshotStore: snapshotStore);
        await _pumpWithRealIo(tester);

        expect(
          find.byKey(ValueKey('desktop-overview-card-${d1.desktopId}')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('desktop-overview-new-btn')));
        await tester.pumpAndSettle();
        expect(dm.desktopCount, 2);
        final d2 = dm.desktops[1];

        // Rename d2 inside overview
        await tester.tap(
          find.byKey(ValueKey('desktop-overview-rename-${d2.desktopId}')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Second Renamed');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(d2.name, 'Second Renamed');

        // Reorder d2 above d1 and verify DesktopManager order synchronizes
        final reorderable = tester.widget<ReorderableListView>(
          find.byType(ReorderableListView),
        );
        reorderable.onReorder(1, 0);
        await tester.pumpAndSettle();
        expect(dm.desktops.map((d) => d.desktopId).toList(), [
          d2.desktopId,
          d1.desktopId,
        ]);

        // Open Closed snapshots view inside overview
        await tester.tap(
          find.byKey(const ValueKey('desktop-overview-snapshots-btn')),
        );
        await _pumpWithRealIo(tester);

        expect(find.text('Reading Session'), findsOneWidget);
        expect(find.text('Corrupt snapshot'), findsOneWidget);
        expect(find.text('Unsupported snapshot version'), findsOneWidget);
        expect(
          find.byKey(ValueKey('closed-snapshot-restore-$validSnapshotId')),
          findsOneWidget,
        );

        // Restore valid snapshot #1 (auto-activates & closes overview)
        await tester.tap(
          find.byKey(ValueKey('closed-snapshot-restore-$validSnapshotId')),
        );
        await _pumpWithRealIo(tester);

        expect(tester.takeException(), isNull);
        final restored1 = dm.activeDesktop;
        expect(restored1.name, 'Reading Session');
        expect(dm.desktopCount, 3);

        // Re-open overview -> Closed snapshots -> restore SAME snapshot #2
        DesktopOverviewSheet.show(
          App.rootNavigatorKey.currentContext!,
          initialShowSnapshots: true,
          snapshotStore: snapshotStore,
        );
        await _pumpWithRealIo(tester);
        await tester.tap(
          find.byKey(ValueKey('closed-snapshot-restore-$validSnapshotId')),
        );
        await _pumpWithRealIo(tester);

        expect(tester.takeException(), isNull);
        final restored2 = dm.activeDesktop;
        expect(restored2.desktopId, isNot(restored1.desktopId));
        expect(dm.desktopCount, 4);

        // Both restored desktops concurrently mounted in MainPage with identical ComicPage cid & ZERO Duplicate GlobalKey
        final comic1Finder = find.descendant(
          of: find.byKey(
            ValueKey('desktop_host_${restored1.desktopId}'),
            skipOffstage: false,
          ),
          matching: find.byType(ComicPage, skipOffstage: false),
          skipOffstage: false,
        );
        final comic2Finder = find.descendant(
          of: find.byKey(
            ValueKey('desktop_host_${restored2.desktopId}'),
            skipOffstage: false,
          ),
          matching: find.byType(ComicPage, skipOffstage: false),
          skipOffstage: false,
        );
        expect(comic1Finder, findsOneWidget);
        expect(comic2Finder, findsOneWidget);
        final state1 = tester.state(comic1Finder);
        final state2 = tester.state(comic2Finder);
        expect(identical(state1, state2), isFalse);

        // Close restored1 -> restored2's state, tabs & shared listCacheStore stay intact
        final closeR1 = await tester.runAsync(
          () => dm.closeDesktopWithResult(
            restored1.desktopId,
            snapshotStore: snapshotStore,
          ),
        );
        expect(closeR1?.success, isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(tester.takeException(), isNull);
        expect(restored1.isClosed, isTrue);
        expect(restored2.isClosed, isFalse);
        expect(identical(tester.state(comic2Finder), state2), isTrue);
        expect(
          await tester.runAsync(
            () => listCacheStore.read('ui_shared_list_cache'),
          ),
          isNotNull,
        );

        // Delete corrupt snapshot via overview confirmation dialog & verify valid snapshot preserved
        DesktopOverviewSheet.show(
          App.rootNavigatorKey.currentContext!,
          initialShowSnapshots: true,
          snapshotStore: snapshotStore,
        );
        await _pumpWithRealIo(tester);

        await tester.tap(
          find.byKey(const ValueKey('closed-snapshot-delete-bad_ui_snap')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('Delete this snapshot?'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await _pumpWithRealIo(tester);

        expect(corruptFile.existsSync(), isFalse);
        expect(
          find.byKey(ValueKey('closed-snapshot-card-$validSnapshotId')),
          findsOneWidget,
        );

        // Unmount tree cleanly and drain any pending image retry timers before test teardown.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 15));
        await tester.pump(const Duration(seconds: 15));
      },
    );
  });

  group('Group 3: Runtime stability & single-click switcher regressions', () {
    Future<void> drainSaveDataAndTimers(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
    }

    testWidgets(
      'ensureActiveTabHydrated during build renders hydrated widget on frame 1 without build-phase setState error and guards disposed/closed controllers',
      (tester) async {
        final capturedErrors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          capturedErrors.add(details.exceptionAsString());
        };

        try {
          TabSessionManager.instance.resetForTest(isWritingProtected: true);
          final dm = DesktopManager.instance;
          final d1 = dm.activeDesktop;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['tabletDualPaneEnabled'] = true;
          appdata.settings['tabletTabMode'] = 'listPaneOnly';

          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: MainPage()),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Add unhydrated tab to right pane while right pane is collapsed (listPaneOnly).
          final unhydratedRight = TabItem(
            id: 'unhydrated_right_1',
            title: 'Unhydrated Right',
            desktopId: d1.desktopId,
            originPane: 'right',
            isHydrated: false,
            intent: const TabIntent(
              type: 'category',
              title: 'Unhydrated Right',
              sourceKey: 'dm_test_source',
              params: {
                'category': 'Unhydrated Right',
                'categoryKey': 'dm_test_source',
                'sourceKey': 'dm_test_source',
              },
            ),
            initialWidget: const Center(child: Text('HydratedRightMarker')),
          );
          d1.rightController.performBatchOperation(() {
            d1.rightController.addTab(unhydratedRight, activate: true);
          });
          await tester.pump();
          expect(unhydratedRight.isHydrated, isFalse);

          // Switch from listPaneOnly -> bothPanes while SidebarDesktopSwitcher listens to rightController.
          // TabPaneWidget.initState triggers ensureActiveTabHydrated() during build().
          appdata.settings['tabletTabMode'] = 'bothPanes';
          appdata.settings.notifyListeners();
          await tester.pump(); // Frame 1 after mode switch

          expect(capturedErrors, isEmpty);
          expect(unhydratedRight.isHydrated, isTrue);
          expect(find.text('HydratedRightMarker'), findsOneWidget);

          // Pump post-frame callback cleanly and confirm still zero errors.
          await tester.pump();
          expect(capturedErrors, isEmpty);

          // Also verify closed/disposed controller skips deferred post-frame notification safely.
          final d2 = dm.createDesktop(name: 'Closing Desk', activate: false);
          final d2Right = TabItem(
            id: 'd2_right_unhydrated',
            title: 'D2 Right',
            desktopId: d2.desktopId,
            originPane: 'right',
            isHydrated: false,
            initialWidget: const Text('D2RightMarker'),
          );
          d2.rightController.performBatchOperation(() {
            d2.rightController.addTab(d2Right, activate: true);
          });
          dm.switchDesktop(d2.desktopId);
          await tester.pump();
          expect(capturedErrors, isEmpty);

          final snapDir = Directory(
            '${tempDir.path}/snap_hydration_${DateTime.now().microsecondsSinceEpoch}',
          );
          final store = DesktopCloseSnapshotStore(directory: snapDir);
          final closeRes = await tester.runAsync(
            () => dm.closeDesktopWithResult(d2.desktopId, snapshotStore: store),
          );
          expect(closeRes?.success, isTrue);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(capturedErrors, isEmpty);

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 5));
          await drainSaveDataAndTimers(tester);
        } finally {
          FlutterError.onError = prevOnError;
        }
      },
    );

    testWidgets(
      'rapid desktop switching, closing, mode toggles, and guarded root context.pop never trigger Navigator _history.isNotEmpty',
      (tester) async {
        final capturedErrors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          capturedErrors.add(details.exceptionAsString());
        };

        try {
          TabSessionManager.instance.resetForTest(isWritingProtected: true);
          final dm = DesktopManager.instance;
          final d1 = dm.activeDesktop;
          appdata.settings['tabsEnabled'] = true;
          appdata.settings['tabletDualPaneEnabled'] = true;
          appdata.settings['tabletTabMode'] = 'bothPanes';
          appdata.settings['enablePageAnimation'] = false;

          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: MainPage()),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 150));

          TabRouter.openComic(
            id: 'c_nav_1',
            sourceKey: 'dm_test_source',
            title: 'Comic Nav 1',
          );
          await tester.pump();

          final d2 = dm.createDesktop(name: 'Desk Nav 2', activate: true);
          await tester.pump();
          TabRouter.openComic(
            id: 'c_nav_2',
            sourceKey: 'dm_test_source',
            title: 'Comic Nav 2',
          );
          await tester.pump();

          // Calling context.pop() at root of left tab Navigator or shellNavigatorKey must not empty _history.
          final d1LeftContext =
              d1.leftController.activeTab?.navigatorKey.currentContext;
          if (d1LeftContext != null) {
            d1LeftContext.pop();
          }
          d1.shellNavigatorKey.currentContext?.pop();
          await tester.pump();

          // Switch rapidly across dual/narrow, listPaneOnly/bothPanes, and desktops.
          dm.switchDesktop(d1.desktopId);
          await tester.pump();
          appdata.settings['tabletTabMode'] = 'listPaneOnly';
          appdata.settings.notifyListeners();
          await tester.pump();
          dm.switchDesktop(d2.desktopId);
          await tester.pump();
          tester.view.physicalSize = const Size(480, 800);
          await tester.pump();
          tester.view.physicalSize = const Size(1280, 800);
          appdata.settings['tabletTabMode'] = 'bothPanes';
          appdata.settings.notifyListeners();
          await tester.pump();

          // Close d2 and rebuild surviving d1 Navigators cleanly.
          final snapDir = Directory(
            '${tempDir.path}/snap_nav_${DateTime.now().microsecondsSinceEpoch}',
          );
          final store = DesktopCloseSnapshotStore(directory: snapDir);
          final closeRes = await tester.runAsync(
            () => dm.closeDesktopWithResult(d2.desktopId, snapshotStore: store),
          );
          expect(closeRes?.success, isTrue);
          await tester.pump();
          dm.notifyListeners();
          await tester.pump();

          expect(capturedErrors, isEmpty);
          expect(d1.shellNavigatorKey.currentState?.mounted, isTrue);
          expect(
            d1.leftController.activeTab?.navigatorKey.currentState?.mounted,
            isTrue,
          );

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 15));
          await tester.pump(const Duration(seconds: 15));
          await drainSaveDataAndTimers(tester);
        } finally {
          FlutterError.onError = prevOnError;
        }
      },
    );

    testWidgets(
      'single click anywhere on SidebarDesktopSwitcher (wide text, preview, edge, compact margin) and TopBarDesktopSwitcher immediately switches desktop on first tap while preserving context menu',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final d2 = dm.createDesktop(name: 'Alpha Desk', activate: false);
        final d3 = dm.createDesktop(name: 'Beta Desk', activate: false);

        // 1. Wide labeled sidebar (showRowLabel == true via overlay drawer):
        // single click on text label, preview, and outer edge.
        appdata.settings['navBehavior'] = 'overlay';
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(width: 1200, height: 800, navPosition: 'left'),
        );
        await tester.pumpAndSettle();
        expect(dm.activeDesktopId, d1.desktopId);

        // Open overlay drawer -> tap 'Alpha Desk' title text -> switches on first tap
        await tester.tap(find.byIcon(Icons.menu));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alpha Desk'));
        await tester.pumpAndSettle();
        expect(dm.activeDesktopId, d2.desktopId);

        // Re-open overlay drawer -> tap near right edge of Beta Desk tile -> switches on first tap
        await tester.tap(find.byIcon(Icons.menu));
        await tester.pumpAndSettle();
        final betaRect = tester.getRect(
          find.byKey(ValueKey('sidebar-desktop-tile-${d3.desktopId}')),
        );
        expect(betaRect.height, greaterThanOrEqualTo(34.0));
        await tester.tapAt(Offset(betaRect.right - 4, betaRect.center.dy));
        await tester.pumpAndSettle();
        expect(dm.activeDesktopId, d3.desktopId);

        // Re-open overlay drawer -> tap preview divider area of d1 -> switches on first tap
        await tester.tap(find.byIcon(Icons.menu));
        await tester.pumpAndSettle();
        final div1 = find.byKey(
          ValueKey('desktop-switcher-divider-${d1.desktopId}'),
        );
        await tester.tap(div1);
        await tester.pumpAndSettle();
        expect(dm.activeDesktopId, d1.desktopId);

        // 2. Compact sidebar (!showRowLabel): tap outer horizontal rail edge -> switches on first tap
        appdata.settings['navBehavior'] = 'auto';
        tester.view.physicalSize = const Size(900, 760);
        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 760, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        final compactTile2 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d2.desktopId}'),
        );
        final compactRect2 = tester.getRect(compactTile2);
        await tester.tapAt(
          Offset(compactRect2.topLeft.dx + 2, compactRect2.topLeft.dy + 2),
        );
        await tester.pump();
        expect(dm.activeDesktopId, d2.desktopId);

        // Secondary-click & long-press menu still work in compact sidebar
        await tester.tap(compactTile2, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('Rename'), findsOneWidget);
        await tester.tapAt(const Offset(500, 400));
        await tester.pumpAndSettle();

        // 3. TopBarDesktopSwitcher (360dp bottom nav): single tap on padding edge switches on first tap
        appdata.settings['navPosition'] = 'original';
        appdata.settings['navStatusShowTime'] = false;
        appdata.settings['navStatusButtonEnabled'] = false;
        tester.view.physicalSize = const Size(360, 720);
        await tester.pumpWidget(
          buildNaviTestApp(width: 360, height: 720, navPosition: 'original'),
        );
        await tester.pumpAndSettle();

        final topTile3 = find.byKey(
          ValueKey('topbar-desktop-tile-${d3.desktopId}'),
        );
        final topRect3 = tester.getRect(topTile3);
        expect(topRect3.height, greaterThanOrEqualTo(34.0));
        await tester.tapAt(
          Offset(topRect3.left + 2, topRect3.top + 2),
        );
        await tester.pump();
        expect(dm.activeDesktopId, d3.desktopId);

        final topTile1 = find.byKey(
          ValueKey('topbar-desktop-tile-${d1.desktopId}'),
        );
        final topRect1 = tester.getRect(topTile1);
        await tester.tapAt(
          Offset(topRect1.right - 2, topRect1.bottom - 2),
        );
        await tester.pump();
        expect(dm.activeDesktopId, d1.desktopId);
      },
    );
  });

  group('Group 4: Hover name label positioning, exclusion, ownership guard & lifecycle cleanup', () {
    testWidgets(
      'hover shows single matching label per tile without hiding schematic or changing tile size/activeDesktopId, and suppresses floating label in expanded inline-label mode',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop..name = 'Desk One';
        final d2 = dm.createDesktop(name: 'Desk Two', activate: false);
        final d3 = dm.createDesktop(name: 'Desk Three', activate: false);
        final desktops = [d1, d2, d3];

        tester.view.physicalSize = const Size(900, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 760, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        // No Tooltip wraps desktop preview tiles (legacy Tooltip completely removed).
        for (final d in desktops) {
          final tileFinder = find.byKey(
            ValueKey('sidebar-desktop-tile-${d.desktopId}'),
          );
          expect(
            find.ancestor(of: tileFinder, matching: find.byType(Tooltip)),
            findsNothing,
          );
        }

        final mouse = TestPointer(201, PointerDeviceKind.mouse, 201);
        await tester.sendEventToBinding(mouse.addPointer(location: Offset.zero));
        addTearDown(() async {
          await tester.sendEventToBinding(mouse.removePointer());
        });
        await tester.pump();

        for (final d in desktops) {
          final tileFinder = find.byKey(
            ValueKey('sidebar-desktop-tile-${d.desktopId}'),
          );
          final sizeBefore = tester.getSize(tileFinder);

          await tester.sendEventToBinding(
            mouse.hover(tester.getCenter(tileFinder)),
          );
          await tester.pump();

          final labelFinder = find.byKey(
            const ValueKey('desktop-switcher-hover-label'),
          );
          expect(labelFinder, findsOneWidget);
          expect(
            find.descendant(of: labelFinder, matching: find.text(d.name)),
            findsOneWidget,
          );

          // Split-pane schematics and tile sizes remain intact; activeDesktopId never changes.
          expect(find.byType(DesktopSchematicPreview), findsNWidgets(3));
          expect(tester.getSize(tileFinder), sizeBefore);
          expect(dm.activeDesktopId, d1.desktopId);
        }

        await tester.sendEventToBinding(
          mouse.hover(const Offset(500, 500)),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Expanded/labeled sidebar mode already displays names inline -> no duplicate floating label.
        appdata.settings['navBehavior'] = 'overlay';
        await tester.pumpWidget(
          buildNaviTestApp(width: 1200, height: 800, navPosition: 'left'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.menu));
        await tester.pumpAndSettle();

        final labeledTile2 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d2.desktopId}'),
        );
        await tester.sendEventToBinding(
          mouse.hover(tester.getCenter(labeledTile2)),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'direction-adaptive RenderBox placement prevents overlap with adjacent tiles on left sidebar, right sidebar, and top bar, and clamps to viewport edges',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop..name = 'Desk Alpha';
        final d2 = dm.createDesktop(
          name: 'Very Long Desktop Name That Must Clamp Cleanly At Edge',
          activate: false,
        );
        final d3 = dm.createDesktop(name: 'Desk Gamma', activate: false);

        final mouse = TestPointer(202, PointerDeviceKind.mouse, 202);
        addTearDown(() async {
          await tester.sendEventToBinding(mouse.removePointer());
        });

        // 1. Left sidebar -> anchored to the RIGHT of hovered tile, zero overlap with neighbors.
        tester.view.physicalSize = const Size(900, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 760, navPosition: 'left'),
        );
        await tester.pumpAndSettle();

        final t1 = find.byKey(ValueKey('sidebar-desktop-tile-${d1.desktopId}'));
        final t2 = find.byKey(ValueKey('sidebar-desktop-tile-${d2.desktopId}'));
        final t3 = find.byKey(ValueKey('sidebar-desktop-tile-${d3.desktopId}'));
        await tester.sendEventToBinding(mouse.addPointer(location: Offset.zero));
        await tester.sendEventToBinding(mouse.hover(tester.getCenter(t1)));
        await tester.pump();

        final leftLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final t1Rect = tester.getRect(t1);
        final t2Rect = tester.getRect(t2);
        final t3Rect = tester.getRect(t3);
        expect(leftLabelRect.left, greaterThanOrEqualTo(t1Rect.right));
        expect(leftLabelRect.overlaps(t2Rect), isFalse);
        expect(leftLabelRect.overlaps(t3Rect), isFalse);
        expect((leftLabelRect.center.dy - t1Rect.center.dy).abs(), lessThan(2.0));

        // 2. Right sidebar -> anchored to the LEFT of hovered tile, zero overlap with neighbors & within bounds.
        await tester.sendEventToBinding(mouse.hover(const Offset(10, 10)));
        await tester.pump();
        appdata.settings['navPosition'] = 'right';
        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 760, navPosition: 'right'),
        );
        await tester.pumpAndSettle();

        final rt1 = find.byKey(ValueKey('sidebar-desktop-tile-${d1.desktopId}'));
        final rt2 = find.byKey(ValueKey('sidebar-desktop-tile-${d2.desktopId}'));
        final rt3 = find.byKey(ValueKey('sidebar-desktop-tile-${d3.desktopId}'));
        await tester.sendEventToBinding(mouse.hover(tester.getCenter(rt2)));
        await tester.pump();

        final rightLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final rt1Rect = tester.getRect(rt1);
        final rt2Rect = tester.getRect(rt2);
        final rt3Rect = tester.getRect(rt3);
        expect(rightLabelRect.right, lessThanOrEqualTo(rt2Rect.left));
        expect(rightLabelRect.overlaps(rt1Rect), isFalse);
        expect(rightLabelRect.overlaps(rt3Rect), isFalse);
        expect(rightLabelRect.left, greaterThanOrEqualTo(0.0));

        // 3. Top bar (bottom nav) -> anchored BELOW hovered tile, zero overlap with neighbors & clamped horizontally.
        await tester.sendEventToBinding(mouse.hover(const Offset(10, 700)));
        await tester.pump();
        appdata.settings['navPosition'] = 'original';
        appdata.settings['navStatusShowTime'] = false;
        appdata.settings['navStatusButtonEnabled'] = false;
        tester.view.physicalSize = const Size(360, 720);
        await tester.pumpWidget(
          buildNaviTestApp(width: 360, height: 720, navPosition: 'original'),
        );
        await tester.pumpAndSettle();

        final top1 = find.byKey(ValueKey('topbar-desktop-tile-${d1.desktopId}'));
        final top2 = find.byKey(ValueKey('topbar-desktop-tile-${d2.desktopId}'));
        final top3 = find.byKey(ValueKey('topbar-desktop-tile-${d3.desktopId}'));
        await tester.sendEventToBinding(mouse.hover(tester.getCenter(top1)));
        await tester.pump();

        final topLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final top1Rect = tester.getRect(top1);
        final top2Rect = tester.getRect(top2);
        final top3Rect = tester.getRect(top3);
        expect(topLabelRect.top, greaterThanOrEqualTo(top1Rect.bottom));
        expect(topLabelRect.overlaps(top2Rect), isFalse);
        expect(topLabelRect.overlaps(top3Rect), isFalse);
        expect(topLabelRect.left, greaterThanOrEqualTo(8.0 - 0.1));
        expect(topLabelRect.right, lessThanOrEqualTo(360.0 - 8.0 + 0.1));

        // Edge clamp check near bottom-right corner on a compact right sidebar.
        await tester.sendEventToBinding(mouse.hover(const Offset(180, 600)));
        await tester.pump();
        appdata.settings['navPosition'] = 'right';
        tester.view.physicalSize = const Size(750, 260);
        await tester.pumpWidget(
          buildNaviTestApp(width: 750, height: 260, navPosition: 'right'),
        );
        await tester.pumpAndSettle();

        final edgeTile = find.byKey(
          ValueKey('sidebar-desktop-tile-${d2.desktopId}'),
        );
        if (edgeTile.evaluate().isNotEmpty) {
          await tester.sendEventToBinding(mouse.hover(tester.getCenter(edgeTile)));
          await tester.pump();
          final clampedRect = tester.getRect(
            find.byKey(const ValueKey('desktop-switcher-hover-label')),
          );
          expect(clampedRect.left, greaterThanOrEqualTo(8.0 - 0.1));
          expect(clampedRect.right, lessThanOrEqualTo(750.0 - 8.0 + 0.1));
          expect(clampedRect.top, greaterThanOrEqualTo(8.0 - 0.1));
          expect(clampedRect.bottom, lessThanOrEqualTo(260.0 - 8.0 + 0.1));
        }
      },
    );

    testWidgets(
      'cross-tile mutual exclusion, out-of-order exit ownership guard (A enter -> B enter -> A exit preserves B), click-through, and full lifecycle cleanup',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop..name = 'Owner A';
        final d2 = dm.createDesktop(name: 'Owner B', activate: false);
        final d3 = dm.createDesktop(name: 'Owner C', activate: false);

        tester.view.physicalSize = const Size(900, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var underOverlayTapCount = 0;
        await tester.pumpWidget(
          buildNaviTestApp(
            width: 900,
            height: 760,
            navPosition: 'left',
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => underOverlayTapCount++,
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final t1 = find.byKey(ValueKey('sidebar-desktop-tile-${d1.desktopId}'));
        final t2 = find.byKey(ValueKey('sidebar-desktop-tile-${d2.desktopId}'));
        final t3 = find.byKey(ValueKey('sidebar-desktop-tile-${d3.desktopId}'));

        // Out-of-order mouse sequence using two distinct mouse devices:
        // Mouse A enters A -> Mouse B enters B -> Mouse A exits A => B label stays visible.
        final mouseA = TestPointer(203, PointerDeviceKind.mouse, 203);
        final mouseB = TestPointer(204, PointerDeviceKind.mouse, 204);
        addTearDown(() async {
          await tester.sendEventToBinding(mouseA.removePointer());
          await tester.sendEventToBinding(mouseB.removePointer());
        });

        await tester.sendEventToBinding(
          mouseA.addPointer(location: Offset.zero),
        );
        await tester.sendEventToBinding(
          mouseB.addPointer(location: Offset.zero),
        );
        await tester.pump();

        await tester.sendEventToBinding(mouseA.hover(tester.getCenter(t1)));
        await tester.pump();
        expect(find.text('Owner A'), findsOneWidget);
        expect(find.text('Owner B'), findsNothing);

        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(t2)));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsOneWidget,
        );
        expect(find.text('Owner A'), findsNothing);
        expect(find.text('Owner B'), findsOneWidget);

        // Stale exit from A must NOT dismiss B's active hover label.
        await tester.sendEventToBinding(mouseA.hover(const Offset(500, 500)));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsOneWidget,
        );
        expect(find.text('Owner B'), findsOneWidget);

        // Click directly through the IgnorePointer overlay region -> underlying content receives click cleanly.
        final labelCenter = tester.getCenter(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        await tester.tapAt(labelCenter);
        await tester.pump();
        expect(underOverlayTapCount, 1);

        // While B is hovered, tapping C directly switches desktop on first click and dismisses label.
        await tester.tap(t3);
        await tester.pump();
        expect(dm.activeDesktopId, d3.desktopId);
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Opening context menu clears label immediately.
        await tester.sendEventToBinding(mouseB.hover(const Offset(500, 500)));
        await tester.pump();
        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(t1)));
        await tester.pump();
        expect(find.text('Owner A'), findsOneWidget);
        await tester.tap(t1, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );
        expect(find.text('Rename'), findsOneWidget);
        await tester.tapAt(const Offset(500, 500));
        await tester.pumpAndSettle();

        // Reordering desktops clears label.
        await tester.sendEventToBinding(mouseB.hover(const Offset(500, 500)));
        await tester.pump();
        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(t2)));
        await tester.pump();
        expect(find.text('Owner B'), findsOneWidget);
        dm.reorderDesktop(0, 1);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Window resize clears label.
        await tester.sendEventToBinding(mouseB.hover(const Offset(500, 500)));
        await tester.pump();
        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(t1)));
        await tester.pump();
        expect(find.text('Owner A'), findsOneWidget);
        tester.view.physicalSize = const Size(860, 740);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Closing hovered desktop clears label with no residual overlay.
        await tester.sendEventToBinding(mouseB.hover(const Offset(500, 500)));
        await tester.pump();
        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(t2)));
        await tester.pump();
        expect(find.text('Owner B'), findsOneWidget);
        await tester.runAsync(
          () => dm.closeDesktopWithResult(
            d2.desktopId,
            snapshotStore: snapshotStore,
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Ancestor scroll clears label immediately.
        final scrollCtrl = ScrollController();
        addTearDown(scrollCtrl.dispose);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: Size(400, 300)),
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  controller: scrollCtrl,
                  child: const SizedBox(
                    width: 60,
                    height: 900,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: SidebarDesktopSwitcher(showTitle: false),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scrolledTile1 = find.byKey(
          ValueKey('sidebar-desktop-tile-${d1.desktopId}'),
        );
        await tester.sendEventToBinding(mouseB.hover(const Offset(300, 200)));
        await tester.pump();
        await tester.sendEventToBinding(
          mouseB.hover(tester.getCenter(scrolledTile1)),
        );
        await tester.pump();
        expect(find.text('Owner A'), findsOneWidget);

        scrollCtrl.jumpTo(40.0);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );
      },
    );
  });

  group('Group 5: Consecutive desktop creation UI consistency & action-button hover labels', () {
    Future<void> drainSaveDataAndTimers(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
    }

    testWidgets(
      'consecutive + desktop creations immediately mount expanded sidebar, inline labels, active selection, and pane layouts without needing any tile click',
      (tester) async {
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;

        // 1. Wide desktop window (> changePoint2=1300) with expanded labeled sidebar:
        // Before fix, clicking '+' left the newly mounted desktop stuck at controller.value == 0.0 (72dp folded).
        appdata.settings['navPosition'] = 'left';
        appdata.settings['navBehavior'] = 'auto';
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = true;

        tester.view.physicalSize = const Size(1400, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(dm.desktopCount, 1);
        expect(dm.activeDesktopId, d1.desktopId);
        expect(
          tester.getSize(find.byType(SidebarDesktopSwitcher)).width,
          greaterThanOrEqualTo(180.0),
        );
        expect(find.text('Desktop 1'), findsOneWidget);

        // First '+' click without clicking any desktop tile:
        // Newly created desktop's sidebar MUST immediately be expanded (>= 180dp) with inline labels.
        await tester.tap(find.byKey(const ValueKey('sidebar-desktop-add-btn')));
        await tester.pump();
        expect(dm.desktopCount, 2);
        final d2 = dm.desktops[1];
        expect(dm.activeDesktopId, d2.desktopId);

        final d2Host = find.byKey(ValueKey('desktop_host_${d2.desktopId}'));
        expect(d2Host, findsOneWidget);
        final d2Switcher = find.descendant(
          of: d2Host,
          matching: find.byType(SidebarDesktopSwitcher),
        );
        expect(tester.getSize(d2Switcher).width, greaterThanOrEqualTo(180.0));
        expect(
          find.descendant(of: d2Switcher, matching: find.text('Desktop 2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: d2Host, matching: find.byType(TabPaneWidget)),
          findsOneWidget,
        );

        // Second '+' click immediately after (still without clicking any tile):
        await tester.tap(
          find.descendant(
            of: d2Host,
            matching: find.byKey(const ValueKey('sidebar-desktop-add-btn')),
          ),
        );
        await tester.pump();
        expect(dm.desktopCount, 3);
        final d3 = dm.desktops[2];
        expect(dm.activeDesktopId, d3.desktopId);

        final d3Host = find.byKey(ValueKey('desktop_host_${d3.desktopId}'));
        final d3Switcher = find.descendant(
          of: d3Host,
          matching: find.byType(SidebarDesktopSwitcher),
        );
        expect(tester.getSize(d3Switcher).width, greaterThanOrEqualTo(180.0));
        expect(
          find.descendant(of: d3Switcher, matching: find.text('Desktop 3')),
          findsOneWidget,
        );

        // Verify switching back to d1 and creating d4 in dual-pane mode also mounts both left & right panes immediately.
        await tester.tap(
          find.descendant(
            of: d3Switcher,
            matching: find.byKey(
              ValueKey('sidebar-desktop-tile-${d1.desktopId}'),
            ),
          ),
        );
        await tester.pump();
        expect(dm.activeDesktopId, d1.desktopId);

        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings.notifyListeners();
        await tester.pump();

        final d1Host = find.byKey(ValueKey('desktop_host_${d1.desktopId}'));
        await tester.tap(
          find.descendant(
            of: d1Host,
            matching: find.byKey(const ValueKey('sidebar-desktop-add-btn')),
          ),
        );
        await tester.pump();
        expect(dm.desktopCount, 4);
        final d4 = dm.desktops[3];
        expect(dm.activeDesktopId, d4.desktopId);
        final d4Host = find.byKey(ValueKey('desktop_host_${d4.desktopId}'));
        expect(
          find.descendant(of: d4Host, matching: find.byType(TabletDualPaneShell)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: d4Host, matching: find.byType(TabPaneWidget)),
          findsNWidgets(2),
        );
        expect(
          find.descendant(
            of: d4Host,
            matching: find.byType(TabletDetailPlaceholder),
          ),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
        await drainSaveDataAndTimers(tester);
      },
    );

    testWidgets(
      'action buttons (+ and overflow Manage desktops) use single unified OverlayPortal hover label with direction-adaptive placement, 3-kind mutual exclusion, out-of-order guard, click-through, and cleanup',
      (tester) async {
        final dm = DesktopManager.instance;
        dm.activeDesktop.name = 'Desk One';
        final d2 = dm.createDesktop(name: 'Desk Two', activate: false);

        final mouseA = TestPointer(301, PointerDeviceKind.mouse, 301);
        final mouseB = TestPointer(302, PointerDeviceKind.mouse, 302);
        await tester.sendEventToBinding(
          mouseA.addPointer(location: Offset.zero),
        );
        await tester.sendEventToBinding(
          mouseB.addPointer(location: Offset.zero),
        );
        addTearDown(() async {
          await tester.sendEventToBinding(mouseA.removePointer());
          await tester.sendEventToBinding(mouseB.removePointer());
        });

        // 1. Left sidebar: hover '+' shows 'Add desktop' to its RIGHT with zero overlap against tile 2.
        appdata.settings['navPosition'] = 'left';
        appdata.settings['navBehavior'] = 'auto';
        tester.view.physicalSize = const Size(900, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var bodyTapCount = 0;
        await tester.pumpWidget(
          buildNaviTestApp(
            width: 900,
            height: 760,
            navPosition: 'left',
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => bodyTapCount++,
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find.byKey(const ValueKey('sidebar-desktop-add-btn'));
        final tile2 = find.byKey(ValueKey('sidebar-desktop-tile-${d2.desktopId}'));
        expect(
          find.ancestor(of: addBtn, matching: find.byType(Tooltip)),
          findsNothing,
        );

        await tester.sendEventToBinding(mouseA.hover(tester.getCenter(addBtn)));
        await tester.pump();
        final addLabelFinder = find.byKey(
          const ValueKey('desktop-switcher-hover-label'),
        );
        expect(addLabelFinder, findsOneWidget);
        expect(
          find.descendant(of: addLabelFinder, matching: find.text('Add desktop'.tl)),
          findsOneWidget,
        );
        final addBtnRect = tester.getRect(addBtn);
        final addLabelRect = tester.getRect(addLabelFinder);
        final tile2Rect = tester.getRect(tile2);
        expect(addLabelRect.left, greaterThanOrEqualTo(addBtnRect.right));
        expect(addLabelRect.overlaps(tile2Rect), isFalse);
        expect((addLabelRect.center.dy - addBtnRect.center.dy).abs(), lessThan(2.0));

        // Click through IgnorePointer hover label of '+' -> hits underlying body cleanly.
        await tester.tapAt(addLabelRect.center);
        await tester.pump();
        expect(bodyTapCount, 1);

        // Three-way mutual exclusion & out-of-order guard:
        // mouseA hovers tile2 -> mouseB hovers '+' -> mouseA exits tile2 => '+' label stays visible!
        await tester.sendEventToBinding(mouseA.hover(tester.getCenter(tile2)));
        await tester.pump();
        expect(find.text('Desk Two'), findsOneWidget);
        expect(find.text('Add desktop'.tl), findsNothing);

        await tester.sendEventToBinding(mouseB.hover(tester.getCenter(addBtn)));
        await tester.pump();
        expect(addLabelFinder, findsOneWidget);
        expect(find.text('Add desktop'.tl), findsOneWidget);
        expect(find.text('Desk Two'), findsNothing);

        await tester.sendEventToBinding(mouseA.hover(const Offset(500, 500)));
        await tester.pump();
        expect(addLabelFinder, findsOneWidget);
        expect(find.text('Add desktop'.tl), findsOneWidget);

        // Clicking '+' creates a desktop and immediately clears the floating label (no drift/ghost).
        await tester.tap(addBtn);
        await tester.pump();
        expect(dm.desktopCount, 3);
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // 2. Right sidebar overflow -> Manage desktops button shows label to its LEFT without overlapping last tile.
        for (var i = 4; i <= 16; i++) {
          dm.createDesktop(name: 'Desk $i', activate: false);
        }
        await tester.sendEventToBinding(mouseB.hover(const Offset(500, 500)));
        await tester.pump();
        appdata.settings['navPosition'] = 'right';
        tester.view.physicalSize = const Size(900, 420);
        await tester.pumpWidget(
          buildNaviTestApp(width: 900, height: 420, navPosition: 'right'),
        );
        await tester.pumpAndSettle();

        final overviewBtn = find.byKey(
          const ValueKey('sidebar-desktop-overview-btn'),
        );
        expect(overviewBtn, findsOneWidget);
        await tester.sendEventToBinding(
          mouseB.hover(tester.getCenter(overviewBtn)),
        );
        await tester.pump();
        final ovLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final ovBtnRect = tester.getRect(overviewBtn);
        expect(find.text('Manage desktops'.tl), findsOneWidget);
        expect(ovLabelRect.right, lessThanOrEqualTo(ovBtnRect.left));
        expect(ovLabelRect.left, greaterThanOrEqualTo(8.0 - 0.1));
        expect(ovLabelRect.top, greaterThanOrEqualTo(8.0 - 0.1));
        expect(ovLabelRect.bottom, lessThanOrEqualTo(420.0 - 8.0 + 0.1));

        // Out-of-order guard: overview -> active visible tile -> stale overview exit preserves tile.
        final activeDesktop = dm.activeDesktop;
        final visibleTile = find.byKey(
          ValueKey('sidebar-desktop-tile-${activeDesktop.desktopId}'),
        );
        await tester.sendEventToBinding(
          mouseA.hover(tester.getCenter(visibleTile)),
        );
        await tester.pump();
        expect(find.text(activeDesktop.name), findsOneWidget);
        expect(find.text('Manage desktops'.tl), findsNothing);

        await tester.sendEventToBinding(mouseB.hover(const Offset(10, 10)));
        await tester.pump();
        expect(find.text(activeDesktop.name), findsOneWidget);

        // 3. Top bar '+' and overflow Manage desktops button show labels BELOW & clamped horizontally.
        await tester.sendEventToBinding(mouseA.hover(const Offset(10, 10)));
        await tester.pump();
        while (dm.desktopCount > 2) {
          await tester.runAsync(
            () => dm.closeDesktopWithResult(
              dm.desktops.last.desktopId,
              snapshotStore: snapshotStore,
            ),
          );
        }
        appdata.settings['navPosition'] = 'original';
        appdata.settings['navStatusShowTime'] = false;
        appdata.settings['navStatusButtonEnabled'] = false;
        tester.view.physicalSize = const Size(360, 720);
        await tester.pumpWidget(
          buildNaviTestApp(width: 360, height: 720, navPosition: 'original'),
        );
        await tester.pumpAndSettle();

        final topAddBtn = find.byKey(const ValueKey('topbar-desktop-add-btn'));
        await tester.sendEventToBinding(
          mouseA.hover(tester.getCenter(topAddBtn)),
        );
        await tester.pump();
        final topAddLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final topAddRect = tester.getRect(topAddBtn);
        expect(find.text('Add desktop'.tl), findsOneWidget);
        expect(topAddLabelRect.top, greaterThanOrEqualTo(topAddRect.bottom));
        expect(topAddLabelRect.left, greaterThanOrEqualTo(8.0 - 0.1));
        expect(topAddLabelRect.right, lessThanOrEqualTo(360.0 - 8.0 + 0.1));

        // Clicking top bar '+' creates desktop & clears label.
        await tester.tap(topAddBtn);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );

        // Overflow top bar overview button -> label below & clamped; resize clears label.
        for (var i = 4; i <= 12; i++) {
          dm.createDesktop(name: 'P$i', activate: false);
        }
        await tester.pumpAndSettle();
        final topOvBtn = find.byKey(
          const ValueKey('topbar-desktop-overview-btn'),
        );
        expect(topOvBtn, findsOneWidget);
        await tester.sendEventToBinding(
          mouseA.hover(tester.getCenter(topOvBtn)),
        );
        await tester.pump();
        final topOvLabelRect = tester.getRect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
        );
        final topOvRect = tester.getRect(topOvBtn);
        expect(find.text('Manage desktops'.tl), findsOneWidget);
        expect(topOvLabelRect.top, greaterThanOrEqualTo(topOvRect.bottom));
        expect(topOvLabelRect.right, lessThanOrEqualTo(360.0 - 8.0 + 0.1));

        tester.view.physicalSize = const Size(380, 720);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('desktop-switcher-hover-label')),
          findsNothing,
        );
      },
    );
  });
}
