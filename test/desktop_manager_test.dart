import 'dart:io';
import 'dart:ui' as ui;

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
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

Future<ui.Image> _createTestImage([int width = 10, int height = 10]) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF42A5F5),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

TabItem _makeTestTab({
  required String id,
  required String title,
  String type = 'category',
  String? desktopId,
  String? originPane,
  TabProgressSnapshot? snapshot,
  Widget? initialWidget,
  bool isHydrated = true,
  Map<String, dynamic>? extraParams,
}) {
  return TabItem(
    id: id,
    title: title,
    desktopId: desktopId,
    originPane: originPane,
    progressSnapshot: snapshot,
    isHydrated: isHydrated,
    intent: TabIntent(
      type: type,
      title: title,
      sourceKey: 'dm_test_source',
      params: {
        'category': title,
        'categoryKey': 'dm_test_source',
        'sourceKey': 'dm_test_source',
        'options': ['latest'],
        if (extraParams != null) ...extraParams,
      },
    ),
    initialWidget: initialWidget ?? Text('Tab:$title'),
  );
}

ComicSource _createMockSource() {
  return ComicSource(
    'Desktop Manager Test Source',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late TabListCacheStore testStore;
  late ComicSource mockSource;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('desktop_manager_test_');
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
    final storeDir = Directory(
      '${tempDir.path}/store_${DateTime.now().microsecondsSinceEpoch}',
    );
    storeDir.createSync(recursive: true);
    testStore = TabListCacheStore(directory: storeDir);
    TabListCacheStore.instance = testStore;
    await testStore.findByQueryIdentity('');

    mockSource = _createMockSource();
    ComicSourceManager().add(mockSource);

    appdata.settings['tabsEnabled'] = true;
    appdata.settings['tabPreviewEnabled'] = true;
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabletDualPaneRatio'] = 0.42;
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['eventsEnabled'] = false;
    appdata.settings['enablePageAnimation'] = false;
    appdata.settings['enableComicDetailsArtBackground'] = true;
    appdata.settings['immersiveBackground'] = true;
    appdata.tabRestoreSessionOnLaunch = false;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;

    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: false);
  });

  tearDown(() {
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

  group('Group 1: DesktopManager lifecycle', () {
    test('initializes with 1 real desktop (no 4-slot cap or empty slots)', () {
      final dm = DesktopManager.instance;
      expect(dm.desktopCount, 1);
      expect(dm.desktops.length, 1);
      final d1 = dm.activeDesktop;
      expect(d1.leftController.tabs.length, 1);
      expect(d1.leftController.tabs.first.id, 'left_home');
      expect(d1.rightController.tabs, isEmpty);
      expect(d1.splitRatio, closeTo(0.42, 0.001));
    });

    test('createDesktop creates blank dual-pane without copying business tabs', () {
      final dm = DesktopManager.instance;
      final d1 = dm.activeDesktop;
      d1.leftController.addTab(
        _makeTestTab(id: 'biz_left', title: 'Left Biz', desktopId: d1.desktopId),
      );
      d1.rightController.addTab(
        _makeTestTab(id: 'biz_right', title: 'Right Biz', desktopId: d1.desktopId),
      );

      final d2 = dm.createDesktop(name: 'Reading Desk');
      expect(dm.desktopCount, 2);
      expect(dm.activeDesktop, same(d2));
      expect(d2.name, 'Reading Desk');
      expect(d2.leftController.tabs.length, 1);
      expect(d2.leftController.tabs.first.id, 'left_home');
      expect(d2.rightController.tabs, isEmpty);
      // Unbounded creation past 4 works cleanly
      dm.createDesktop();
      dm.createDesktop();
      dm.createDesktop();
      expect(dm.desktopCount, 5);
    });

    test('switchDesktop, renameDesktop, and reorderDesktop preserve state', () {
      final dm = DesktopManager.instance;
      final d1 = dm.activeDesktop;
      final d2 = dm.createDesktop(name: 'Second', activate: false);
      final d3 = dm.createDesktop(name: 'Third', activate: false);

      expect(dm.activeDesktop, same(d1));
      expect(dm.switchDesktop(d2.desktopId), isTrue);
      expect(dm.activeDesktop, same(d2));

      expect(dm.renameDesktop(d2.desktopId, 'Renamed Second'), isTrue);
      expect(d2.name, 'Renamed Second');

      dm.reorderDesktop(2, 0); // move d3 before d1
      expect(dm.desktops.map((d) => d.desktopId).toList(), [
        d3.desktopId,
        d1.desktopId,
        d2.desktopId,
      ]);
      expect(dm.activeDesktop, same(d2));
    });

    testWidgets(
      'closeDesktop respects beforeClose abort/confirm, releases only closed desktop resources, and recreates blank default on last close',
      (tester) async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final d2 = dm.createDesktop(name: 'Desk 2');

        // Shared TabListCacheStore entry must remain intact after closing d2
        final sharedEntry = ListCacheEntry(
          cacheEntryId: CacheEntryIdGenerator.generate(),
          queryIdentity: 'shared_q',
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
        await tester.runAsync(() => testStore.write(sharedEntry));

        final img1 = (await tester.runAsync(() => _createTestImage(8, 8)))!;
        final img2 = (await tester.runAsync(() => _createTestImage(12, 12)))!;
        TabSnapshotManager.instance.registerTab(
          'same_tab',
          desktopId: d1.desktopId,
        );
        TabSnapshotManager.instance.registerTab(
          'same_tab',
          desktopId: d2.desktopId,
        );
        TabSnapshotManager.instance.setSnapshot(
          'same_tab',
          img1,
          desktopId: d1.desktopId,
        );
        TabSnapshotManager.instance.setSnapshot(
          'same_tab',
          img2,
          desktopId: d2.desktopId,
        );
        TabletDualPaneController.registerPanelReader(
          'c1',
          'dm_test_source',
          'tok_d1',
          d1.desktopId,
        );
        TabletDualPaneController.registerPanelReader(
          'c1',
          'dm_test_source',
          'tok_d2',
          d2.desktopId,
        );

        // Abort close when beforeClose returns false
        final aborted = await dm.closeDesktop(
          d2.desktopId,
          beforeClose: (_) async => false,
        );
        expect(aborted, isFalse);
        expect(dm.desktopCount, 2);
        expect(d2.isClosed, isFalse);
        expect(
          TabSnapshotManager.instance.hasSnapshot('same_tab', desktopId: d2.desktopId),
          isTrue,
        );

        // Confirm close when beforeClose returns true
        final closed = await tester.runAsync(
          () => dm.closeDesktop(
            d2.desktopId,
            beforeClose: (_) async => true,
          ),
        );
        expect(closed, isTrue);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, same(d1));
        expect(d2.isClosed, isTrue);

        await tester.pump();

        // Only d2 exclusive resources cleaned; d1 & shared TabListCacheStore preserved
        expect(
          TabSnapshotManager.instance.hasSnapshot('same_tab', desktopId: d2.desktopId),
          isFalse,
        );
        expect(
          TabSnapshotManager.instance.hasSnapshot('same_tab', desktopId: d1.desktopId),
          isTrue,
        );
        expect(
          TabletDualPaneController.isPanelReaderActive(
            'c1',
            'dm_test_source',
            desktopId: d1.desktopId,
          ),
          isTrue,
        );
        expect(
          await tester.runAsync(() => testStore.read(sharedEntry.cacheEntryId)),
          isNotNull,
        );

        // Closing last desktop automatically creates a fresh blank default desktop
        final closedLast = await tester.runAsync(
          () => dm.closeDesktop(d1.desktopId),
        );
        expect(closedLast, isTrue);
        expect(d1.isClosed, isTrue);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, isNot(same(d1)));
        expect(dm.activeDesktop.leftController.tabs.map((t) => t.id), ['left_home']);
        expect(dm.activeDesktop.rightController.tabs, isEmpty);
      },
    );
  });

  group('Group 2: Multi-desktop workspace independence', () {
    test('each desktop retains independent splitRatio, left/right tabs, and active tabs', () {
      final dm = DesktopManager.instance;
      final dA = dm.activeDesktop;
      dA.updateSplitRatio(0.70);
      dA.leftController.addTab(
        _makeTestTab(id: 'a_left_1', title: 'A Left', desktopId: dA.desktopId),
      );
      dA.rightController.addTab(
        _makeTestTab(id: 'a_right_1', title: 'A Right', desktopId: dA.desktopId),
      );

      final dB = dm.createDesktop(name: 'Desk B', splitRatio: 0.40);
      dB.leftController.addTab(
        _makeTestTab(id: 'b_left_1', title: 'B Left 1', desktopId: dB.desktopId),
      );
      dB.leftController.addTab(
        _makeTestTab(id: 'b_left_2', title: 'B Left 2', desktopId: dB.desktopId),
      );
      dB.leftController.selectTab(1);
      dB.rightController.addTab(
        _makeTestTab(id: 'b_right_1', title: 'B Right', desktopId: dB.desktopId),
      );

      // Verify proxy points to active desktop B
      expect(TabletDualPaneController.leftTabController, same(dB.leftController));
      expect(TabletDualPaneController.rightTabController, same(dB.rightController));
      expect(TabRouter.singlePaneController, same(dB.leftController));

      // Switch back to A -> verify 70:30 & A's tabs
      dm.switchDesktop(dA.desktopId);
      expect(dA.splitRatio, closeTo(0.70, 0.001));
      expect(dB.splitRatio, closeTo(0.40, 0.001));
      expect(TabletDualPaneController.leftTabController, same(dA.leftController));
      expect(dA.leftController.tabs.map((t) => t.id), ['left_home', 'a_left_1']);
      expect(dA.rightController.tabs.map((t) => t.id), ['a_right_1']);
      expect(dB.leftController.activeTab?.id, 'b_left_1');
      expect(dB.leftController.tabs.map((t) => t.id), [
        'left_home',
        'b_left_1',
        'b_left_2',
      ]);
      expect(dB.rightController.tabs.map((t) => t.id), ['b_right_1']);
    });
  });

  group('Group 3: TabSnapshotManager explicit desktopId isolation', () {
    testWidgets('same tab.id across desktops does not collide and clearDesktop only clears target', (tester) async {
      final imgA = (await tester.runAsync(() => _createTestImage(10, 14)))!;
      final imgB = (await tester.runAsync(() => _createTestImage(24, 32)))!;

      TabSnapshotManager.instance.registerTab(
        'shared_tab_id',
        desktopId: 'desktop_a',
      );
      TabSnapshotManager.instance.registerTab(
        'shared_tab_id',
        desktopId: 'desktop_b',
      );
      TabSnapshotManager.instance.setSnapshot(
        'shared_tab_id',
        imgA,
        viewportSize: const Size(300, 500),
        desktopId: 'desktop_a',
      );
      TabSnapshotManager.instance.setSnapshot(
        'shared_tab_id',
        imgB,
        viewportSize: const Size(700, 900),
        desktopId: 'desktop_b',
      );

      expect(
        TabSnapshotManager.instance
            .getSnapshot('shared_tab_id', desktopId: 'desktop_a')
            ?.width,
        10,
      );
      expect(
        TabSnapshotManager.instance
            .getViewportSize('shared_tab_id', desktopId: 'desktop_a'),
        const Size(300, 500),
      );
      expect(
        TabSnapshotManager.instance
            .getSnapshot('shared_tab_id', desktopId: 'desktop_b')
            ?.width,
        24,
      );
      expect(
        TabSnapshotManager.instance
            .getViewportSize('shared_tab_id', desktopId: 'desktop_b'),
        const Size(700, 900),
      );

      TabSnapshotManager.instance.clearDesktop('desktop_a');
      await tester.pump();

      expect(
        TabSnapshotManager.instance
            .hasSnapshot('shared_tab_id', desktopId: 'desktop_a'),
        isFalse,
      );
      expect(
        TabSnapshotManager.instance
            .hasSnapshot('shared_tab_id', desktopId: 'desktop_b'),
        isTrue,
      );
      expect(
        TabSnapshotManager.instance
            .getSnapshot('shared_tab_id', desktopId: 'desktop_b')
            ?.width,
        24,
      );
    });
  });

  group('Group 4: Widget-level lossless collapse lifecycle', () {
    testWidgets(
      'MainPage preserves folded right tabs and splitRatio across narrow single-pane and listPaneOnly cycles without build-time setState errors',
      (tester) async {
        App.isInitialized = false;
        addTearDown(() => App.isInitialized = true);
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final capturedErrors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          capturedErrors.add(details);
          prevOnError?.call(details);
        };

        try {
          TabSessionManager.instance.resetForTest(isWritingProtected: true);
          TabSessionManager.instance.hasHandledLaunch = true;

          final dm = DesktopManager.instance;
          final d1 = dm.activeDesktop;
          d1.updateSplitRatio(0.62);
          d1.leftController.addTab(
            _makeTestTab(
              id: 'collapse_left_1',
              title: 'Collapse Left',
              desktopId: d1.desktopId,
              originPane: 'left',
            ),
          );
          d1.leftController.selectTab(1);
          d1.rightController.addTab(
            _makeTestTab(
              id: 'collapse_right_1',
              title: 'Collapse Right 1',
              desktopId: d1.desktopId,
              originPane: 'right',
            ),
          );
          d1.rightController.addTab(
            _makeTestTab(
              id: 'collapse_right_2',
              title: 'Collapse Right 2',
              desktopId: d1.desktopId,
              originPane: 'right',
            ),
          );
          d1.rightController.selectTab(1);

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) => WindowFrame(child ?? const SizedBox()),
              home: const Scaffold(body: MainPage()),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(TabletDualPaneShell), findsOneWidget);
          expect(find.text('Tab:Collapse Left'), findsOneWidget);
          expect(find.text('Tab:Collapse Right 2'), findsOneWidget);

          // 1. Dual -> Narrow single-pane (< changePoint)
          tester.view.physicalSize = const Size(500, 800);
          await tester.pumpAndSettle();

          expect(find.byType(TabletDualPaneShell), findsNothing);
          expect(d1.leftController.tabs.map((t) => t.id), ['left_home', 'collapse_left_1']);
          expect(d1.rightController.tabs.map((t) => t.id), [
            'collapse_right_1',
            'collapse_right_2',
          ]);
          expect(d1.rightController.activeIndex, 1);
          expect(d1.splitRatio, closeTo(0.62, 0.001));

          // Flush save while folded in single-pane mode -> rightPane preserved in session JSON
          TabSessionManager.instance.isWritingProtected = false;
          await TabSessionManager.instance.flushSave();
          TabSessionManager.instance.isWritingProtected = true;
          final savedFolded = TabWorkingSession.fromJson(appdata.tabCurrentSession);
          expect(savedFolded?.rightPane?.tabs.map((t) => t.id), [
            'collapse_right_1',
            'collapse_right_2',
          ]);
          expect(savedFolded?.rightPane?.activeIndex, 1);

          // 2. Narrow single-pane -> Dual wide
          tester.view.physicalSize = const Size(1200, 800);
          await tester.pumpAndSettle();

          expect(find.byType(TabletDualPaneShell), findsOneWidget);
          expect(d1.rightController.tabs.map((t) => t.id), [
            'collapse_right_1',
            'collapse_right_2',
          ]);
          expect(d1.rightController.activeTab?.id, 'collapse_right_2');
          expect(find.text('Tab:Collapse Right 2'), findsOneWidget);
          expect(d1.splitRatio, closeTo(0.62, 0.001));

          // 3. Dual bothPanes -> listPaneOnly -> bothPanes
          appdata.settings['tabletTabMode'] = 'listPaneOnly';
          await tester.pumpAndSettle();

          expect(d1.leftController.tabs.map((t) => t.id), ['left_home', 'collapse_left_1']);
          expect(d1.rightController.tabs.map((t) => t.id), [
            'collapse_right_1',
            'collapse_right_2',
          ]);
          expect(d1.splitRatio, closeTo(0.62, 0.001));

          appdata.settings['tabletTabMode'] = 'bothPanes';
          await tester.pumpAndSettle();

          expect(d1.rightController.tabs.map((t) => t.id), [
            'collapse_right_1',
            'collapse_right_2',
          ]);
          expect(d1.rightController.activeIndex, 1);
          expect(find.text('Tab:Collapse Right 2'), findsOneWidget);
          expect(d1.splitRatio, closeTo(0.62, 0.001));
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 15));
          await tester.pump(const Duration(seconds: 15));
        } finally {
          FlutterError.onError = prevOnError;
        }
        expect(capturedErrors, isEmpty);
      },
    );
  });

  group('Group 5: Multi-desktop Offstage concurrent residency and isolation', () {
    testWidgets(
      'lazy-mounts unvisited desktops, avoids Duplicate GlobalKey with identical Comic IDs, isolates panel reader badge, PageStorage/QuickNav, and cross-desktop TabDragPayload drops',
      (tester) async {
        App.isInitialized = false;
        addTearDown(() => App.isInitialized = true);
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        TabSessionManager.instance.hasHandledLaunch = true;

        final dm = DesktopManager.instance;
        final dA = dm.activeDesktop;
        final dB = dm.createDesktop(name: 'Desk B', activate: false);
        final dC = dm.createDesktop(name: 'Desk C (Lazy)', activate: false);

        final testImagePath = File('assets/app_icon.png').absolute.path;

        // Give A and B identical tab ID & same ComicPage (same cid/sourceKey)
        dA.leftController.addTab(
          _makeTestTab(
            id: 'comic_dm_test_source_same_cid',
            title: 'Comic A',
            type: 'comic',
            desktopId: dA.desktopId,
            initialWidget: ComicPage(
              id: 'same_cid',
              sourceKey: 'dm_test_source',
              cover: 'file://$testImagePath',
            ),
          ),
        );
        dA.leftController.selectTab(1);
        dA.rightController.addTab(
          _makeTestTab(
            id: 'scroll_tab',
            title: 'Scroll A',
            desktopId: dA.desktopId,
            initialWidget: ListView.builder(
              key: const PageStorageKey('shared_scroll_list'),
              itemCount: 30,
              itemExtent: 80,
              itemBuilder: (_, i) => Text('DeskA Item $i'),
            ),
          ),
        );

        dB.leftController.addTab(
          _makeTestTab(
            id: 'comic_dm_test_source_same_cid',
            title: 'Comic B',
            type: 'comic',
            desktopId: dB.desktopId,
            initialWidget: ComicPage(
              id: 'same_cid',
              sourceKey: 'dm_test_source',
              cover: 'file://$testImagePath',
            ),
          ),
        );
        dB.leftController.selectTab(1);
        dB.rightController.addTab(
          _makeTestTab(
            id: 'scroll_tab',
            title: 'Scroll B',
            desktopId: dB.desktopId,
            initialWidget: ListView.builder(
              key: const PageStorageKey('shared_scroll_list'),
              itemCount: 30,
              itemExtent: 80,
              itemBuilder: (_, i) => Text('DeskB Item $i'),
            ),
          ),
        );

        dC.leftController.addTab(
          _makeTestTab(
            id: 'lazy_tab_c',
            title: 'Lazy C',
            desktopId: dC.desktopId,
            initialWidget: const Text('Lazy Desktop C Marker'),
          ),
        );
        dC.leftController.selectTab(1);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));

        // A is mounted; B & C not visited yet -> lazy-mounted after visit
        expect(dA.hasMounted, isTrue);
        expect(dB.hasMounted, isFalse);
        expect(dC.hasMounted, isFalse);
        expect(find.text('Lazy Desktop C Marker', skipOffstage: false), findsNothing);

        // Register panel reader ONLY in Desktop A for same_cid
        TabletDualPaneController.registerPanelReader(
          'same_cid',
          'dm_test_source',
          'panel_tok_a',
          dA.desktopId,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Reading in Panel'.tl), findsWidgets);
        final comicPageAOnstage = find.descendant(
          of: find.byKey(ValueKey('desktop_host_${dA.desktopId}')),
          matching: find.byType(ComicPage),
        );
        final initialComicStateA = tester.state(comicPageAOnstage);

        // Register distinct QuickNav targets on Desktop A & Desktop B
        QuickNavController.instance.register(
          QuickNavPane.right,
          'qn_tok_a',
          (_) {},
          downLabel: () => 'DeskA Down',
          desktopId: dA.desktopId,
        );
        QuickNavController.instance.register(
          QuickNavPane.right,
          'qn_tok_b',
          (_) {},
          downLabel: () => 'DeskB Down',
          desktopId: dB.desktopId,
        );
        QuickNavController.instance.setActivePane(
          QuickNavPane.right,
          desktopId: dA.desktopId,
        );
        expect(QuickNavController.instance.resolve().downLabel, 'DeskA Down');

        // Scroll Desk A list down
        final listA = find.descendant(
          of: find.byKey(ValueKey('desktop_host_${dA.desktopId}')),
          matching: find.byKey(const PageStorageKey('shared_scroll_list')),
        );
        final scrollableA = find.descendant(
          of: listA,
          matching: find.byType(Scrollable),
        );
        await tester.drag(listA, const Offset(0, -600));
        await tester.pump();
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
        final scrollPosA = tester.state<ScrollableState>(scrollableA).position.pixels;
        expect(scrollPosA, greaterThan(100));

        // Switch to Desk B -> mounts B, keeps A Offstage with independent state
        dm.switchDesktop(dB.desktopId);
        await tester.pump();
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));

        expect(dB.hasMounted, isTrue);
        expect(dC.hasMounted, isFalse);
        expect(find.text('Lazy Desktop C Marker', skipOffstage: false), findsNothing);

        // Desk A panel reader is active in A, NOT active in B
        expect(
          TabletDualPaneController.isPanelReaderActive(
            'same_cid',
            'dm_test_source',
            desktopId: dA.desktopId,
          ),
          isTrue,
        );
        expect(
          TabletDualPaneController.isPanelReaderActive(
            'same_cid',
            'dm_test_source',
            desktopId: dB.desktopId,
          ),
          isFalse,
        );
        expect(QuickNavController.instance.activeDesktopId, dB.desktopId);
        QuickNavController.instance.setActivePane(
          QuickNavPane.right,
          desktopId: dB.desktopId,
        );
        expect(QuickNavController.instance.resolve().downLabel, 'DeskB Down');

        // Desk B ComicPage must NOT show 'Reading in Panel', while Desk A ComicPage shows it
        final comicPageB = find.descendant(
          of: find.byKey(ValueKey('desktop_host_${dB.desktopId}')),
          matching: find.byType(ComicPage),
        );
        final initialComicStateB = tester.state(comicPageB);
        expect(identical(initialComicStateA, initialComicStateB), isFalse);
        final comicPageA = find.descendant(
          of: find.byKey(
            ValueKey('desktop_host_${dA.desktopId}'),
            skipOffstage: false,
          ),
          matching: find.byType(ComicPage, skipOffstage: false),
          skipOffstage: false,
        );
        expect(identical(tester.state(comicPageA), initialComicStateA), isTrue);
        expect(
          find.descendant(
            of: comicPageA,
            matching: find.text('Reading in Panel'.tl, skipOffstage: false),
            skipOffstage: false,
          ),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: comicPageB,
            matching: find.text('Reading in Panel'.tl),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: comicPageB,
            matching: find.text('Read'.tl),
          ),
          findsWidgets,
        );

        // Desk B independent PageStorage scroll starts near 0 despite Desk A scrolled down
        final listB = find.descendant(
          of: find.byKey(ValueKey('desktop_host_${dB.desktopId}')),
          matching: find.byKey(const PageStorageKey('shared_scroll_list')),
        );
        final scrollableB = find.descendant(
          of: listB,
          matching: find.byType(Scrollable),
        );
        expect(tester.state<ScrollableState>(scrollableB).position.pixels, 0.0);

        // Verify cross-desktop DragTarget<TabDragPayload> rejects payload from another desktop
        final dragTargetsB = tester.widgetList<DragTarget<TabDragPayload>>(
          find.descendant(
            of: find.byKey(ValueKey('desktop_host_${dB.desktopId}')),
            matching: find.byType(DragTarget<TabDragPayload>),
          ),
        );
        expect(dragTargetsB, isNotEmpty);
        final payloadFromA = TabDragPayload(
          sourceController: dA.leftController,
          tab: dA.leftController.tabs.last,
          desktopId: dA.desktopId,
        );
        for (final target in dragTargetsB) {
          final accepted = target.onWillAcceptWithDetails?.call(
            DragTargetDetails<TabDragPayload>(
              data: payloadFromA,
              offset: Offset.zero,
            ),
          );
          expect(accepted, isFalse);
        }

        // Switch back to A -> Scroll position and both ComicPage states preserved, 0 Duplicate GlobalKey errors
        dm.switchDesktop(dA.desktopId);
        await tester.pump();
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(QuickNavController.instance.activeDesktopId, dA.desktopId);
        expect(QuickNavController.instance.resolve().downLabel, 'DeskA Down');
        expect(tester.state<ScrollableState>(scrollableA).position.pixels, closeTo(scrollPosA, 1.0));
        expect(identical(tester.state(comicPageAOnstage), initialComicStateA), isTrue);
        final comicPageBOffstage = find.descendant(
          of: find.byKey(
            ValueKey('desktop_host_${dB.desktopId}'),
            skipOffstage: false,
          ),
          matching: find.byType(ComicPage, skipOffstage: false),
          skipOffstage: false,
        );
        expect(identical(tester.state(comicPageBOffstage), initialComicStateB), isTrue);

        // Close Desktop A -> Desktop B's controllers, widget state, QuickNav, and TabListCacheStore remain intact
        await tester.runAsync(() => dm.closeDesktop(dA.desktopId));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(dA.isClosed, isTrue);
        expect(dB.isClosed, isFalse);
        expect(dB.leftController.tabs.any((t) => t.id == 'comic_dm_test_source_same_cid'), isTrue);
        expect(identical(tester.state(comicPageB), initialComicStateB), isTrue);
        expect(QuickNavController.instance.resolve().downLabel, 'DeskB Down');

        // Visit C -> lazy-mounts C now
        dm.switchDesktop(dC.desktopId);
        await tester.pump();
        await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(dC.hasMounted, isTrue);
        expect(find.text('Lazy Desktop C Marker'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 15));
        await tester.pump(const Duration(seconds: 15));
      },
    );
  });

  group('Group 6: Transitional flushSave and prioritized deserialization', () {
    test('flushSave preserves folded rightPane under single-pane mode and restoreSession prioritizes leftPane/rightPane over singlePane', () async {
      final dm = DesktopManager.instance;
      final d1 = dm.activeDesktop;
      d1.leftController.addTab(
        _makeTestTab(
          id: 'save_left_1',
          title: 'Save Left',
          desktopId: d1.desktopId,
          originPane: 'left',
        ),
      );
      d1.rightController.addTab(
        _makeTestTab(
          id: 'save_right_1',
          title: 'Save Right',
          desktopId: d1.desktopId,
          originPane: 'right',
          snapshot: const TabProgressSnapshot(ep: 2, page: 14),
        ),
      );

      // Simulate single-pane narrow mode while DesktopInstance keeps folded rightController
      appdata.settings['tabletDualPaneEnabled'] = false;
      TabSessionManager.leftControllerProvider = () => d1.leftController;
      TabSessionManager.rightControllerProvider = () => d1.rightController;
      TabSessionManager.singleControllerProvider = () => d1.leftController;
      TabSessionManager.isDualPaneProvider = () => false;

      await TabSessionManager.instance.flushSave();

      final saved = TabWorkingSession.fromJson(appdata.tabCurrentSession);
      expect(saved, isNotNull);
      expect(saved!.leftPane, isNotNull);
      expect(saved.rightPane, isNotNull);
      expect(saved.leftPane!.tabs.map((t) => t.id), ['save_left_1']);
      expect(saved.rightPane!.tabs.map((t) => t.id), ['save_right_1']);
      expect(saved.rightPane!.tabs.first.snapshot?.page, 14);

      // Deserialization priority: non-empty leftPane/rightPane ignores stale singlePane
      final mixedSession = TabWorkingSession(
        isDualPane: true,
        tabletTabMode: 'bothPanes',
        singlePane: TabPaneSessionData(
          paneName: 'single',
          activeIndex: 0,
          isHomeActive: false,
          activeTabId: 'stale_single_tab',
          tabs: [
            TabSessionEntry(
              id: 'stale_single_tab',
              intent: const TabIntent(
                type: 'category',
                title: 'Stale Single',
                sourceKey: 'dm_test_source',
                params: {'category': 'Stale', 'sourceKey': 'dm_test_source'},
              ),
            ),
          ],
        ),
        leftPane: TabPaneSessionData(
          paneName: 'left',
          activeIndex: 1,
          isHomeActive: false,
          activeTabId: 'priority_left_tab',
          tabs: [
            TabSessionEntry(
              id: 'priority_left_tab',
              intent: const TabIntent(
                type: 'category',
                title: 'Priority Left',
                sourceKey: 'dm_test_source',
                params: {'category': 'Left', 'sourceKey': 'dm_test_source'},
              ),
              originPane: 'left',
            ),
          ],
        ),
        rightPane: TabPaneSessionData(
          paneName: 'right',
          activeIndex: 0,
          isHomeActive: false,
          activeTabId: 'priority_right_tab',
          tabs: [
            TabSessionEntry(
              id: 'priority_right_tab',
              intent: const TabIntent(
                type: 'category',
                title: 'Priority Right',
                sourceKey: 'dm_test_source',
                params: {'category': 'Right', 'sourceKey': 'dm_test_source'},
              ),
              originPane: 'right',
            ),
          ],
        ),
      );

      final d2 = dm.createDesktop(name: 'Restore Target');
      TabSessionManager.leftControllerProvider = () => d2.leftController;
      TabSessionManager.rightControllerProvider = () => d2.rightController;
      TabSessionManager.singleControllerProvider = () => d2.leftController;
      TabSessionManager.isDualPaneProvider = () => true;

      await TabSessionManager.instance.restoreSession(
        mixedSession,
        isDualPane: true,
        tabletTabMode: 'bothPanes',
      );

      expect(d2.leftController.tabs.map((t) => t.id), ['left_home', 'priority_left_tab']);
      expect(d2.rightController.tabs.map((t) => t.id), ['priority_right_tab']);
      expect(
        d2.leftController.tabs.any((t) => t.id == 'stale_single_tab') ||
            d2.rightController.tabs.any((t) => t.id == 'stale_single_tab'),
        isFalse,
      );

      // Backward compatibility: legacy singlePane-only containing 'single_home' migrates without duplicate Home
      final legacyOnly = TabWorkingSession(
        isDualPane: false,
        tabletTabMode: 'bothPanes',
        singlePane: TabPaneSessionData(
          paneName: 'single',
          activeIndex: 1,
          isHomeActive: false,
          activeTabId: 'legacy_comic',
          tabs: [
            TabSessionEntry(
              id: 'single_home',
              intent: const TabIntent(type: 'home', title: 'Home'),
            ),
            TabSessionEntry(
              id: 'legacy_comic',
              intent: const TabIntent(
                type: 'comic',
                title: 'Legacy Comic',
                sourceKey: 'dm_test_source',
                params: {'id': 'lc_1', 'sourceKey': 'dm_test_source'},
              ),
              originPane: null,
            ),
          ],
        ),
      );

      await TabSessionManager.instance.restoreSession(
        legacyOnly,
        isDualPane: true,
        tabletTabMode: 'bothPanes',
      );

      expect(d2.leftController.tabs.where((t) => t.isHome).length, 1);
      expect(d2.leftController.tabs.first.id, 'left_home');
      expect(d2.rightController.tabs.map((t) => t.id), ['legacy_comic']);
      expect(d2.rightController.tabs.first.originPane, 'right');
      expect(d2.rightController.tabs.first.desktopId, d2.desktopId);
    });
  });
}
