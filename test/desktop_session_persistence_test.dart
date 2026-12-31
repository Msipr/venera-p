import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/desktop_session.dart';
import 'package:venera/foundation/desktop_state_record.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/utils/translations.dart';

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

TabItem _makeSessionTab({
  required String id,
  required String title,
  String type = 'category',
  String sourceKey = 'dm_test_source',
  String? desktopId,
  String? originPane,
  TabProgressSnapshot? progressSnapshot,
  String? listCacheEntryId,
  bool isHydrated = true,
  Map<String, dynamic>? extraParams,
}) {
  return TabItem(
    id: id,
    title: title,
    desktopId: desktopId,
    originPane: originPane,
    progressSnapshot: progressSnapshot,
    listCacheEntryId: listCacheEntryId,
    isHydrated: isHydrated,
    intent: TabIntent(
      type: type,
      title: title,
      sourceKey: sourceKey,
      params: {
        if (type == 'category') ...{
          'category': title,
          'categoryKey': sourceKey,
          'sourceKey': sourceKey,
          'options': ['latest'],
        },
        if (type == 'comic') ...{
          'id': extraParams?['id'] ?? id,
          'sourceKey': sourceKey,
        },
        if (type == 'search') ...{
          'text': title,
          'sourceKey': sourceKey,
          'options': <String>[],
        },
        if (extraParams != null) ...extraParams,
      },
    ),
    initialWidget: Text('Tab:$title'),
  );
}

ComicSource _createMockSource({String key = 'dm_test_source'}) {
  return ComicSource(
    'Desktop Session Test Source',
    key,
    null,
    CategoryData(
      title: 'DM Categories',
      categories: const [],
      enableRankingPage: false,
      key: key,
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
          'sourceKey': key,
          'comicId': cid,
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': {'c1': 'Chapter 1'},
        }),
      );
    },
    null,
    (cid, chapterId) async => const Res(<String>[]),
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

class _FaultyLastReadDesktopSessionStore extends DesktopSessionStore {
  _FaultyLastReadDesktopSessionStore({required super.directory});

  @override
  Future<ParsedWorkspaceSession?> readLastSession() async {
    throw const FileSystemException('Simulated last_session read failure');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory sessionsDir;
  late Directory closeSnapDir;
  late DesktopSessionStore sessionStore;
  late DesktopCloseSnapshotStore closeSnapshotStore;
  late TabListCacheStore listCacheStore;
  late ComicSource mockSource;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('desktop_session_test_');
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
    sessionsDir = Directory('${tempDir.path}/desktop_sessions_$stamp');
    sessionsDir.createSync(recursive: true);
    sessionStore = DesktopSessionStore(directory: sessionsDir);

    closeSnapDir = Directory('${tempDir.path}/desktop_close_snapshots_$stamp');
    closeSnapDir.createSync(recursive: true);
    closeSnapshotStore = DesktopCloseSnapshotStore(directory: closeSnapDir);
    DesktopCloseSnapshotStore.setInstanceForTest(closeSnapshotStore);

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
    appdata.tabRestoreSessionOnLaunch = true;
    appdata.tabCurrentSession = null;
    appdata.tabLastSession = null;

    TabRouter.ensureSessionProvidersInitialized();
    DesktopManager.instance.resetForTest();
    TabSessionManager.instance.resetForTest(isWritingProtected: true);
    DesktopSessionManager.instance.resetForTest(store: sessionStore);
  });

  tearDown(() {
    WindowFrame.exitHandler = exit;
    DesktopCloseSnapshotStore.resetInstanceForTest();
    DesktopSessionManager.instance.resetForTest();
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

  group('1. Multi-desktop atomic persistence & inactive desktop fidelity', () {
    test(
      'persists all desktops (active, unmounted inactive, folded right pane, splitRatio, navIndex, order) to desktop_sessions/current_session.json without appdata double-write or background hydration',
      () async {
        // Verify default App.dataPath path isolation
        final defaultStore = DesktopSessionStore();
        expect(
          defaultStore.currentSessionFile.path,
          '${App.dataPath}/desktop_sessions/current_session.json',
        );
        expect(
          defaultStore.lastSessionFile.path,
          '${App.dataPath}/desktop_sessions/last_session.json',
        );

        DesktopSessionManager.instance.activateForTest(store: sessionStore);
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.name = 'Main Work';
        d1.updateSplitRatio(0.35);
        d1.updateNavIndex(2);
        d1.leftController.addTab(
          _makeSessionTab(
            id: 'd1_l1',
            title: 'D1 Left',
            desktopId: d1.desktopId,
            originPane: 'left',
            progressSnapshot: const TabProgressSnapshot(
              pageIndex: 4,
              scrollOffset: 240.0,
            ),
          ),
          activate: true,
        );
        d1.rightController.addTab(
          _makeSessionTab(
            id: 'd1_r1',
            title: 'D1 Right',
            type: 'comic',
            desktopId: d1.desktopId,
            originPane: 'right',
            isHydrated: false,
            progressSnapshot: const TabProgressSnapshot(ep: 2, page: 18),
          ),
          activate: false,
        );

        // Second unmounted inactive desktop with folded right pane
        final d2 = dm.createDesktop(name: 'Second Desk', activate: false);
        d2.updateSplitRatio(0.64);
        d2.updateNavIndex(3);
        d2.leftController.addTab(
          _makeSessionTab(
            id: 'd2_l1',
            title: 'D2 Left',
            desktopId: d2.desktopId,
            originPane: 'left',
            isHydrated: false,
          ),
          activate: false,
        );
        d2.leftController.activeIndex = 1;
        d2.rightController.addTab(
          _makeSessionTab(
            id: 'd2_r1',
            title: 'D2 Right Folded',
            type: 'comic',
            desktopId: d2.desktopId,
            originPane: 'right',
            isHydrated: false,
            progressSnapshot: const TabProgressSnapshot(ep: 5, page: 99),
          ),
          activate: false,
        );

        // Reorder d2 before d1
        dm.reorderDesktop(1, 0);

        // Mutate inactive unmounted desktop d2 while d1 is active and narrow single-pane
        TabSessionManager.isDualPaneProvider = () => false;
        d2.leftController.addTab(
          _makeSessionTab(
            id: 'd2_l2',
            title: 'D2 Left 2',
            desktopId: d2.desktopId,
            originPane: 'left',
            isHydrated: false,
          ),
          activate: false,
        );

        await DesktopSessionManager.instance.flushSave();

        // Must NOT trigger mounting or hydrating of inactive d2 or folded right pane
        expect(d2.hasMounted, isFalse);
        expect(d2.rightController.tabs.single.isHydrated, isFalse);
        expect(d1.rightController.tabs.single.isHydrated, isFalse);

        // Must NOT double-write to appdata.json legacy slots
        expect(appdata.tabCurrentSession, isNull);
        expect(appdata.tabLastSession, isNull);

        expect(sessionStore.currentSessionFile.existsSync(), isTrue);
        expect(sessionStore.lastSessionFile.existsSync(), isFalse);

        final parsed = await sessionStore.readCurrentSession();
        expect(parsed?.session, isNotNull);
        final saved = parsed!.session!;
        expect(saved.activeDesktopId, d1.desktopId);
        expect(saved.desktops.map((d) => d.desktopId).toList(), [
          d2.desktopId,
          d1.desktopId,
        ]);

        final savedD2 = saved.desktops[0];
        expect(savedD2.name, 'Second Desk');
        expect(savedD2.splitRatio, closeTo(0.64, 0.001));
        expect(savedD2.navIndex, 3);
        expect(savedD2.leftPane.tabs.map((t) => t.id).toList(), [
          'd2_l1',
          'd2_l2',
        ]);
        expect(savedD2.rightPane.tabs.map((t) => t.id).toList(), ['d2_r1']);
        expect(savedD2.rightPane.tabs.single.snapshot?.ep, 5);
        expect(savedD2.rightPane.tabs.single.snapshot?.page, 99);

        final savedD1 = saved.desktops[1];
        expect(savedD1.name, 'Main Work');
        expect(savedD1.splitRatio, closeTo(0.35, 0.001));
        expect(savedD1.navIndex, 2);
        expect(savedD1.leftPane.tabs.single.snapshot?.pageIndex, 4);
        expect(savedD1.rightPane.tabs.single.snapshot?.page, 18);
      },
    );

    testWidgets(
      'Offstage mounted inactive desktop mutations (tab topology, splitRatio, navIndex) trigger persistence accurately',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        DesktopSessionManager.instance.activateForTest(store: sessionStore);
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final d2 = dm.createDesktop(name: 'Desk Two', activate: true);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await _pumpWithRealIo(tester);

        // Mount d1 as well so d1 becomes an Offstage mounted inactive desktop
        dm.switchDesktop(d1.desktopId);
        await _pumpWithRealIo(tester);
        dm.switchDesktop(d2.desktopId);
        await _pumpWithRealIo(tester);

        expect(d1.hasMounted, isTrue);
        expect(d2.hasMounted, isTrue);

        // Mutate Offstage inactive d1
        d1.updateSplitRatio(0.58);
        d1.updateNavIndex(4);
        d1.leftController.addTab(
          _makeSessionTab(
            id: 'offstage_tab',
            title: 'Offstage Tab',
            desktopId: d1.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );

        // Advance FakeAsync past 200ms debounce, then wait for real disk IO to complete
        await tester.pump(const Duration(milliseconds: 250));
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (DesktopSessionManager.instance.completedSaveCount < 1 &&
              DateTime.now().isBefore(deadline)) {
            await Future.delayed(const Duration(milliseconds: 20));
          }
        });
        await _pumpWithRealIo(tester);

        final parsed = await tester.runAsync(
          () => sessionStore.readCurrentSession(),
        );
        final savedD1 = parsed!.session!.desktops.firstWhere(
          (d) => d.desktopId == d1.desktopId,
        );
        expect(savedD1.splitRatio, closeTo(0.58, 0.001));
        expect(savedD1.navIndex, 4);
        expect(
          savedD1.leftPane.tabs.any((t) => t.id == 'offstage_tab'),
          isTrue,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('2. 3-level debouncing, flushSave(), and atomic write failure safety', () {
    test(
      'short (200ms), cache (300ms), and long (1500ms) debounces + progress dedup + WindowFrame close flush',
      () async {
        DesktopSessionManager.instance.activateForTest(store: sessionStore);
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final tab = _makeSessionTab(
          id: 'debounce_tab',
          title: 'Debounce',
          desktopId: d1.desktopId,
          originPane: 'left',
          progressSnapshot: const TabProgressSnapshot(ep: 1, page: 1),
        );

        // 1. Topology short debounce (200ms)
        d1.leftController.addTab(tab, activate: true);
        await Future.delayed(const Duration(milliseconds: 80));
        expect(DesktopSessionManager.instance.completedSaveCount, 0);
        await Future.delayed(const Duration(milliseconds: 200));
        expect(DesktopSessionManager.instance.completedSaveCount, 1);

        // 2. Cache debounce (300ms)
        tab.listCacheEntryId = 'cache_debounced_1';
        await Future.delayed(const Duration(milliseconds: 120));
        expect(DesktopSessionManager.instance.completedSaveCount, 1);
        await Future.delayed(const Duration(milliseconds: 260));
        expect(DesktopSessionManager.instance.completedSaveCount, 2);

        // 3. Progress equal-value deduplication does NOT schedule a save
        tab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 1);
        await Future.delayed(const Duration(milliseconds: 1600));
        expect(DesktopSessionManager.instance.completedSaveCount, 2);

        // 4. Progress change uses long debounce (1500ms)
        tab.progressSnapshot = const TabProgressSnapshot(ep: 1, page: 15);
        await Future.delayed(const Duration(milliseconds: 400));
        expect(DesktopSessionManager.instance.completedSaveCount, 2);
        await Future.delayed(const Duration(milliseconds: 1250));
        expect(DesktopSessionManager.instance.completedSaveCount, 3);

        // 5. Forced flushSave() cancels pending progress timer and saves immediately
        tab.progressSnapshot = const TabProgressSnapshot(ep: 2, page: 42);
        await DesktopSessionManager.instance.flushSave();
        expect(DesktopSessionManager.instance.completedSaveCount, 4);
        final afterFlush = await sessionStore.readCurrentSession();
        expect(
          afterFlush!.session!.desktops.single.leftPane.tabs.single.snapshot?.page,
          42,
        );
        // Wait past 1500ms to confirm cancelled progress timer does not re-fire
        await Future.delayed(const Duration(milliseconds: 1600));
        expect(DesktopSessionManager.instance.completedSaveCount, 4);

        // 6. WindowFrame close hook waits for multi-desktop flushSave
        tab.progressSnapshot = const TabProgressSnapshot(ep: 3, page: 77);
        int? exitCodeCalled;
        WindowFrame.exitHandler = (code) => exitCodeCalled = code;
        if (WindowFrame.onCloseHandlerForTesting != null) {
          await WindowFrame.onCloseHandlerForTesting!();
        } else {
          await DesktopSessionManager.instance.flushSave();
          WindowFrame.exitHandler(0);
        }
        expect(exitCodeCalled, 0);
        final afterClose = await sessionStore.readCurrentSession();
        expect(
          afterClose!.session!.desktops.single.leftPane.tabs.single.snapshot?.page,
          77,
        );
      },
    );

    test(
      'atomic write failure preserves previous valid current_session.json intact with zero tmp residue',
      () async {
        DesktopSessionManager.instance.activateForTest(store: sessionStore);
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.leftController.addTab(
          _makeSessionTab(
            id: 'safe_tab',
            title: 'Safe V1',
            desktopId: d1.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );
        await DesktopSessionManager.instance.flushSave();
        final originalContent = sessionStore.currentSessionFile.readAsStringSync();

        // Inject rename failure
        sessionStore.testBeforeRenameHook = (target, tmp) async {
          throw const FileSystemException('Simulated rename crash');
        };
        d1.name = 'Updated Unsaved Name';
        await DesktopSessionManager.instance.flushSave();

        expect(
          sessionStore.currentSessionFile.readAsStringSync(),
          originalContent,
        );
        expect(
          sessionsDir.listSync().where((e) => e.path.contains('.tmp_')),
          isEmpty,
        );
      },
    );
  });

  group('3. Pre-launch lazy recovery, zero first-frame flash & hydration rules', () {
    testWidgets(
      'prepareLaunchSession renders active desktop on Frame 1 with zero flash, keeps inactive desktops unmounted and folded right/background tabs unhydrated',
      (tester) async {
        // Seed multi-desktop current_session.json on disk
        final seeded = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_2',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Background Desk',
              splitRatio: 0.38,
              navIndex: 1,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'bg_left_1',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'bg_left_1',
                    intent: const TabIntent(
                      type: 'settings',
                      title: 'Settings',
                    ),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                activeTabId: 'bg_right_1',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'bg_right_1',
                    intent: const TabIntent(
                      type: 'favorites',
                      title: 'Favorites',
                    ),
                    originPane: 'right',
                  ),
                ],
              ),
            ),
            DesktopStateRecord(
              desktopId: 'desktop_2',
              name: 'Active Desk',
              splitRatio: 0.52,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'act_left_1',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'act_left_1',
                    intent: const TabIntent(
                      type: 'settings',
                      title: 'Settings',
                    ),
                    originPane: 'left',
                  ),
                  TabSessionEntry(
                    id: 'act_left_2',
                    intent: const TabIntent(
                      type: 'explore',
                      title: 'Explore',
                    ),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 1,
                activeTabId: 'act_right_2',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'act_right_1',
                    intent: const TabIntent(
                      type: 'favorites',
                      title: 'Favorites',
                    ),
                    originPane: 'right',
                  ),
                  TabSessionEntry(
                    id: 'act_right_2',
                    intent: const TabIntent(
                      type: 'search_page',
                      title: 'Search',
                    ),
                    originPane: 'right',
                  ),
                ],
              ),
            ),
          ],
        );
        await tester.runAsync(() => sessionStore.writeCurrentSession(seeded));

        // 1. Run pre-launch recovery BEFORE pumping MainPage
        final notice = await tester.runAsync(
          () => DesktopSessionManager.instance.prepareLaunchSession(
            store: sessionStore,
          ),
        );
        expect(notice?.source, DesktopLaunchRecoverySource.currentSession);
        expect(DesktopSessionManager.instance.hasHandledLaunch, isTrue);

        // Immediately after prepareLaunchSession(): ALL desktops unmounted & ALL business tabs unhydrated!
        final dm = DesktopManager.instance;
        expect(dm.desktopCount, 2);
        expect(dm.activeDesktopId, 'desktop_2');
        final d1 = dm.findById('desktop_1')!;
        final d2 = dm.findById('desktop_2')!;
        expect(d1.hasMounted, isFalse);
        expect(d2.hasMounted, isFalse);
        expect(d1.leftController.tabs[1].isHydrated, isFalse);
        expect(d1.rightController.tabs[0].isHydrated, isFalse);
        expect(d2.leftController.tabs[1].isHydrated, isFalse);
        expect(d2.leftController.tabs[2].isHydrated, isFalse);
        expect(d2.rightController.tabs[0].isHydrated, isFalse);
        expect(d2.rightController.tabs[1].isHydrated, isFalse);

        // 2. Mount MainPage in wide bothPanes mode -> Frame 1 directly renders active desktop_2!
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        // Check strictly after 1st frame pump (no settle):
        expect(
          find.byKey(const ValueKey('desktop_host_desktop_2')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('desktop_host_desktop_1')),
          findsNothing,
        );
        expect(d2.hasMounted, isTrue);
        expect(d1.hasMounted, isFalse);

        // In bothPanes: only d2's left active tab & right active tab are hydrated
        expect(d2.leftController.tabs[1].isHydrated, isTrue);
        expect(d2.leftController.tabs[2].isHydrated, isFalse);
        expect(d2.rightController.tabs[0].isHydrated, isFalse);
        expect(d2.rightController.tabs[1].isHydrated, isTrue);
        expect(d1.leftController.tabs[1].isHydrated, isFalse);
        expect(d1.rightController.tabs[0].isHydrated, isFalse);

        await _pumpWithRealIo(tester);

        // Runtime switch to d1 mounts d1 & keeps d2 mounted Offstage (Stage 2A behavior)
        dm.switchDesktop('desktop_1');
        await _pumpWithRealIo(tester);
        expect(d1.hasMounted, isTrue);
        expect(d2.hasMounted, isTrue);
        expect(d1.leftController.tabs[1].isHydrated, isTrue);
        expect(d1.rightController.tabs[0].isHydrated, isTrue);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );

    testWidgets(
      'narrow screen & listPaneOnly launch hydrate only left active tab while preserving folded right pane unhydrated',
      (tester) async {
        final seeded = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_1',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Folded Desk',
              splitRatio: 0.48,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'narrow_left',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'narrow_left',
                    intent: const TabIntent(
                      type: 'settings',
                      title: 'Settings',
                    ),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                activeTabId: 'narrow_right',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'narrow_right',
                    intent: const TabIntent(
                      type: 'favorites',
                      title: 'Favorites',
                    ),
                    originPane: 'right',
                  ),
                ],
              ),
            ),
          ],
        );
        await tester.runAsync(() => sessionStore.writeCurrentSession(seeded));
        await tester.runAsync(
          () => DesktopSessionManager.instance.prepareLaunchSession(
            store: sessionStore,
          ),
        );

        // Narrow screen (< changePoint 600)
        tester.view.physicalSize = const Size(500, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'listPaneOnly';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await _pumpWithRealIo(tester);

        final d1 = DesktopManager.instance.activeDesktop;
        // Left active tab hydrated, folded right pane NOT merged and right active tab stays unhydrated
        expect(d1.leftController.tabs.map((t) => t.id), [
          'left_home',
          'narrow_left',
        ]);
        expect(d1.leftController.tabs[1].isHydrated, isTrue);
        expect(d1.rightController.tabs.map((t) => t.id), ['narrow_right']);
        expect(d1.rightController.tabs.single.isHydrated, isFalse);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('4. tabRestoreSessionOnLaunch == false & last_session.json semantics', () {
    test(
      'auto-restore off launches blank desktop while promoting & preserving last_session.json; blank flush does not overwrite; new activity writes only current_session.json until next launch; restoreLastWorkspaceSession restores full multi-desktop set',
      () async {
        final v1 = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_2',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'V1 Desk 1',
              splitRatio: 0.42,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'v1_tab_1',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'v1_tab_1',
                    intent: const TabIntent(type: 'settings', title: 'Settings'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                isHomeActive: false,
                tabs: const [],
              ),
            ),
            DesktopStateRecord(
              desktopId: 'desktop_2',
              name: 'V1 Desk 2',
              splitRatio: 0.55,
              navIndex: 2,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'v1_tab_2',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'v1_tab_2',
                    intent: const TabIntent(type: 'explore', title: 'Explore'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                isHomeActive: false,
                tabs: const [],
              ),
            ),
          ],
        );
        await sessionStore.writeCurrentSession(v1);

        // Launch 1 with auto-restore disabled
        appdata.tabRestoreSessionOnLaunch = false;
        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.blankDefault);
        expect(DesktopManager.instance.desktopCount, 1);
        expect(DesktopManager.instance.activeDesktop.leftController.tabs.length, 1);
        expect(
          DesktopSessionManager.instance.hasRestorableLastWorkspaceSession,
          isTrue,
        );

        // Blank flushSave() must NOT overwrite current_session.json
        final beforeBlankFlush =
            sessionStore.currentSessionFile.readAsStringSync();
        await DesktopSessionManager.instance.flushSave();
        expect(
          sessionStore.currentSessionFile.readAsStringSync(),
          beforeBlankFlush,
        );

        // User creates new business content during session -> writes ONLY current_session.json, NOT last_session.json
        final lastBeforeBusiness =
            sessionStore.lastSessionFile.readAsStringSync();
        final newDesk = DesktopManager.instance.activeDesktop;
        newDesk.name = 'V2 Work';
        newDesk.leftController.addTab(
          _makeSessionTab(
            id: 'v2_tab',
            title: 'V2 Tab',
            desktopId: newDesk.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );
        await DesktopSessionManager.instance.flushSave();

        expect(
          sessionStore.lastSessionFile.readAsStringSync(),
          lastBeforeBusiness,
        );
        final currentV2 = await sessionStore.readCurrentSession();
        expect(currentV2!.session!.desktops.single.name, 'V2 Work');

        // Manually call restoreLastWorkspaceSession() -> restores full v1 multi-desktop set, keeps last_session.json intact
        final manualRes =
            await DesktopSessionManager.instance.restoreLastWorkspaceSession();
        expect(manualRes.success, isTrue);
        expect(DesktopManager.instance.desktopCount, 2);
        expect(DesktopManager.instance.activeDesktopId, 'desktop_2');
        expect(
          DesktopManager.instance.desktops.map((d) => d.name).toList(),
          ['V1 Desk 1', 'V1 Desk 2'],
        );
        expect(sessionStore.lastSessionFile.existsSync(), isTrue);

        // Restore v2 into current_session.json and simulate Launch 2 -> new valid current replaces last_session.json
        await sessionStore.writeCurrentSession(currentV2.session!);
        DesktopManager.instance.resetForTest();
        DesktopSessionManager.instance.resetForTest(store: sessionStore);
        await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        final promotedLast = await sessionStore.readLastSession();
        expect(promotedLast!.session!.desktops.single.name, 'V2 Work');
      },
    );
  });

  group('5. Dual-slot fault fallback, high schemaVersion protection & partial entry skipping', () {
    test(
      'corrupt current_session.json is quarantined and falls back to valid last_session.json without overwriting quarantine',
      () async {
        final validLast = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_1',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Backup Desk',
              splitRatio: 0.45,
              navIndex: 1,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'backup_tab',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'backup_tab',
                    intent: const TabIntent(type: 'settings', title: 'Settings'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                isHomeActive: false,
                tabs: const [],
              ),
            ),
          ],
        );
        await sessionStore.writeLastSession(validLast);
        await sessionStore.currentSessionFile.writeAsString('{broken_json!!!');

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.lastSessionFallback);
        expect(
          notice.issues,
          contains(DesktopLaunchIssueType.currentCorruptQuarantined),
        );
        expect(notice.quarantinedPath, isNotNull);
        expect(File(notice.quarantinedPath!).existsSync(), isTrue);
        expect(
          File(notice.quarantinedPath!).readAsStringSync(),
          '{broken_json!!!',
        );
        expect(sessionStore.currentSessionFile.existsSync(), isFalse);
        expect(DesktopManager.instance.activeDesktop.name, 'Backup Desk');
        expect(
          DesktopManager.instance.activeDesktop.leftController.tabs.any(
            (t) => t.id == 'backup_tab',
          ),
          isTrue,
        );
      },
    );

    test(
      'missing current_session.json with valid last_session.json falls back to last_session and does NOT trigger legacy appdata migration',
      () async {
        final validLast = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_1',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Last Slot Only',
              splitRatio: 0.42,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'last_only_tab',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'last_only_tab',
                    intent: const TabIntent(type: 'explore', title: 'Explore'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                isHomeActive: false,
                tabs: const [],
              ),
            ),
          ],
        );
        await sessionStore.writeLastSession(validLast);

        // Seed legacy appdata too - must NOT be migrated!
        appdata.tabCurrentSession = TabWorkingSession(
          isDualPane: false,
          singlePane: TabPaneSessionData(
            paneName: 'single',
            activeIndex: 1,
            activeTabId: 'legacy_should_not_win',
            isHomeActive: false,
            tabs: [
              TabSessionEntry(
                id: 'legacy_should_not_win',
                intent: const TabIntent(type: 'favorites', title: 'Favorites'),
              ),
            ],
          ),
        ).toJson();

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.lastSessionFallback);
        expect(
          notice.issues,
          contains(DesktopLaunchIssueType.currentMissingFallbackUsed),
        );
        expect(
          DesktopManager.instance.activeDesktop.leftController.tabs.any(
            (t) => t.id == 'last_only_tab',
          ),
          isTrue,
        );
        expect(
          DesktopManager.instance.activeDesktop.leftController.tabs.any(
            (t) => t.id == 'legacy_should_not_win',
          ),
          isFalse,
        );
      },
    );

    test(
      'unsupported higher schemaVersion in current_session.json enables permanent write protection, preserves original file, and falls back to compatible last_session.json',
      () async {
        final compatibleLast = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_1',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Compatible Backup',
              splitRatio: 0.42,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'compat_tab',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'compat_tab',
                    intent: const TabIntent(type: 'settings', title: 'Settings'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                isHomeActive: false,
                tabs: const [],
              ),
            ),
          ],
        );
        await sessionStore.writeLastSession(compatibleLast);

        final futureJson = jsonEncode({
          'schemaVersion': 99,
          'updatedAt': 123456789,
          'activeDesktopId': 'future_1',
          'desktops': [],
        });
        await sessionStore.currentSessionFile.writeAsString(futureJson);

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.lastSessionFallback);
        expect(notice.isCurrentSessionWriteProtected, isTrue);
        expect(notice.unsupportedSchemaVersion, 99);
        expect(
          notice.issues,
          contains(DesktopLaunchIssueType.currentUnsupportedVersionProtected),
        );
        expect(
          DesktopSessionManager.instance.isCurrentSessionWriteProtected,
          isTrue,
        );
        expect(DesktopManager.instance.activeDesktop.name, 'Compatible Backup');

        // Runtime mutations & flushSave() must NOT overwrite higher-version current_session.json
        DesktopManager.instance.createDesktop(name: 'Attempt Overwrite');
        await DesktopSessionManager.instance.flushSave();
        expect(sessionStore.currentSessionFile.readAsStringSync(), futureJson);
      },
    );

    test(
      'partial desktop and tab JSON corruption skips only corrupt items and preserves all valid desktops and tabs',
      () async {
        final partialCorruptJson = jsonEncode({
          'schemaVersion': 1,
          'updatedAt': 1000,
          'activeDesktopId': 'bad_desktop_missing_id',
          'desktops': [
            // Corrupt desktop (missing desktopId)
            {'name': 'Corrupt Desktop'},
            // Valid desktop with 1 corrupt tab + 1 valid tab
            {
              'desktopId': 'desktop_valid',
              'name': 'Survived Desk',
              'splitRatio': 0.5,
              'navIndex': 1,
              'leftPane': {
                'paneName': 'left',
                'activeIndex': 1,
                'activeTabId': 'good_tab',
                'isHomeActive': false,
                'tabs': [
                  {
                    'id': 'bad_tab_no_intent',
                    // missing intent!
                  },
                  {
                    'id': 'good_tab',
                    'intent': {'type': 'settings', 'title': 'Settings'},
                    'originPane': 'left',
                  },
                ],
              },
              'rightPane': {
                'paneName': 'right',
                'activeIndex': 0,
                'isHomeActive': false,
                'tabs': [],
              },
            },
          ],
        });
        await sessionStore.currentSessionFile.writeAsString(partialCorruptJson);

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.currentSession);
        expect(
          notice.issues,
          contains(DesktopLaunchIssueType.partialEntriesSkipped),
        );
        expect(notice.skippedDetails.length, greaterThanOrEqualTo(2));

        expect(DesktopManager.instance.desktopCount, 1);
        expect(DesktopManager.instance.activeDesktopId, 'desktop_valid');
        expect(DesktopManager.instance.activeDesktop.name, 'Survived Desk');
        expect(
          DesktopManager.instance.activeDesktop.leftController.tabs.map((t) => t.id),
          ['left_home', 'good_tab'],
        );
      },
    );
  });

  group('6. Expired cache & unavailable comic source protection', () {
    testWidgets(
      'missing/expired listCacheEntryId and missing ComicSource preserve tab id, intent, snapshot, and sibling tabs without crash',
      (tester) async {
        final seeded = DesktopWorkspaceSession(
          activeDesktopId: 'desktop_1',
          desktops: [
            DesktopStateRecord(
              desktopId: 'desktop_1',
              name: 'Source Resilience',
              splitRatio: 0.45,
              navIndex: 0,
              leftPane: TabPaneSessionData(
                paneName: 'left',
                activeIndex: 1,
                activeTabId: 'missing_src_cat',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'missing_src_cat',
                    intent: const TabIntent(
                      type: 'category',
                      title: 'Missing Source Cat',
                      sourceKey: 'uninstalled_src',
                      params: {
                        'category': 'Action',
                        'categoryKey': 'uninstalled_src',
                        'sourceKey': 'uninstalled_src',
                      },
                    ),
                    snapshot: const TabProgressSnapshot(
                      pageIndex: 3,
                      scrollOffset: 150.0,
                    ),
                    originPane: 'left',
                    listCacheEntryId: 'expired_cache_shard_999',
                    listQueryIdentity: 'q:missing',
                  ),
                  TabSessionEntry(
                    id: 'missing_src_search',
                    intent: const TabIntent(
                      type: 'search',
                      title: 'Search: Lost',
                      sourceKey: 'uninstalled_src',
                      params: {
                        'text': 'Lost',
                        'sourceKey': 'uninstalled_src',
                        'options': <String>[],
                      },
                    ),
                    snapshot: const TabProgressSnapshot(pageIndex: 2),
                    originPane: 'left',
                    listCacheEntryId: 'expired_cache_shard_888',
                  ),
                  TabSessionEntry(
                    id: 'valid_sibling',
                    intent: const TabIntent(type: 'settings', title: 'Settings'),
                    originPane: 'left',
                  ),
                ],
              ),
              rightPane: TabPaneSessionData(
                paneName: 'right',
                activeIndex: 0,
                activeTabId: 'missing_src_reader',
                isHomeActive: false,
                tabs: [
                  TabSessionEntry(
                    id: 'missing_src_reader',
                    intent: const TabIntent(
                      type: 'reader',
                      title: 'Missing Reader',
                      sourceKey: 'uninstalled_src',
                      params: {
                        'cid': 'lost_cid_1',
                        'sourceKey': 'uninstalled_src',
                      },
                    ),
                    snapshot: const TabProgressSnapshot(ep: 4, page: 12),
                    originPane: 'right',
                  ),
                ],
              ),
            ),
          ],
        );
        await tester.runAsync(() => sessionStore.writeCurrentSession(seeded));
        await tester.runAsync(
          () => DesktopSessionManager.instance.prepareLaunchSession(
            store: sessionStore,
          ),
        );

        tester.view.physicalSize = const Size(1200, 800);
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

        final d1 = DesktopManager.instance.activeDesktop;
        expect(d1.leftController.tabs.map((t) => t.id), [
          'left_home',
          'missing_src_cat',
          'missing_src_search',
          'valid_sibling',
        ]);
        expect(d1.leftController.tabs[1].progressSnapshot?.pageIndex, 3);
        expect(d1.leftController.tabs[1].intent?.sourceKey, 'uninstalled_src');
        expect(d1.rightController.tabs.single.id, 'missing_src_reader');
        expect(d1.rightController.tabs.single.progressSnapshot?.ep, 4);
        expect(d1.rightController.tabs.single.progressSnapshot?.page, 12);

        // Also select missing_src_search to ensure its hydration renders safely
        d1.leftController.selectTab(2);
        await _pumpWithRealIo(tester);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('7. Legacy appdata read-only lossless migration & Stage 2B isolation', () {
    test(
      'migrates legacy singlePane-only and dual-pane appdata sessions read-only without mutating appdata fields',
      () async {
        final legacyCurrent = {
          'version': 1,
          'updatedAt': 10000,
          'isDualPane': false,
          'tabletTabMode': 'listPaneOnly',
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 1,
            'activeTabId': 'legacy_single_1',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_single_1',
                'intent': {'type': 'settings', 'title': 'Settings'},
                'snapshot': {'scrollOffset': 88.0},
              },
            ],
          },
        };
        final legacyLast = {
          'version': 1,
          'updatedAt': 9000,
          'isDualPane': true,
          'tabletTabMode': 'bothPanes',
          'leftPane': {
            'paneName': 'left',
            'activeIndex': 1,
            'activeTabId': 'legacy_last_l',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_last_l',
                'intent': {'type': 'explore', 'title': 'Explore'},
                'originPane': 'left',
              },
            ],
          },
          'rightPane': {
            'paneName': 'right',
            'activeIndex': 0,
            'activeTabId': 'legacy_last_r',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_last_r',
                'intent': {'type': 'favorites', 'title': 'Favorites'},
                'originPane': 'right',
              },
            ],
          },
        };
        appdata.tabCurrentSession = legacyCurrent;
        appdata.tabLastSession = legacyLast;

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(
          notice.source,
          DesktopLaunchRecoverySource.migratedLegacySession,
        );

        // Old appdata fields MUST remain untouched
        expect(appdata.tabCurrentSession, equals(legacyCurrent));
        expect(appdata.tabLastSession, equals(legacyLast));

        final d1 = DesktopManager.instance.activeDesktop;
        expect(d1.leftController.tabs.map((t) => t.id), [
          'left_home',
          'legacy_single_1',
        ]);
        expect(
          d1.leftController.tabs[1].progressSnapshot?.scrollOffset,
          88.0,
        );
        expect(d1.rightController.tabs, isEmpty);

        // Subsequent launch must NOT re-trigger migration if current_session.json is deleted while last_session.json exists
        await sessionStore.currentSessionFile.delete();
        DesktopManager.instance.resetForTest();
        DesktopSessionManager.instance.resetForTest(store: sessionStore);

        final notice2 =
            await DesktopSessionManager.instance.prepareLaunchSession(
              store: sessionStore,
            );
        expect(notice2.source, DesktopLaunchRecoverySource.lastSessionFallback);
      },
    );

    test(
      'legacy migration failure writes NO blank file and preserves appdata untouched',
      () async {
        final legacyCurrent = {
          'version': 1,
          'updatedAt': 10000,
          'isDualPane': false,
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 1,
            'activeTabId': 'mig_fail_tab',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'mig_fail_tab',
                'intent': {'type': 'settings', 'title': 'Settings'},
              },
            ],
          },
        };
        appdata.tabCurrentSession = legacyCurrent;
        sessionStore.testForceWriteFailure = true;

        final notice = await DesktopSessionManager.instance.prepareLaunchSession(
          store: sessionStore,
        );
        expect(notice.source, DesktopLaunchRecoverySource.blankDefault);
        expect(
          notice.issues,
          contains(DesktopLaunchIssueType.legacyMigrationFailed),
        );
        expect(sessionStore.currentSessionFile.existsSync(), isFalse);
        expect(sessionStore.lastSessionFile.existsSync(), isFalse);
        expect(appdata.tabCurrentSession, equals(legacyCurrent));
      },
    );

    test(
      'Stage 2B strict validation & clone restore isolation remain intact',
      () async {
        // Strict TabPaneSessionData.fromJson still throws on missing intent
        expect(
          () => TabPaneSessionData.fromJson({
            'paneName': 'left',
            'tabs': [
              {'id': 'broken_2b_entry'},
            ],
          }),
          throwsA(anything),
        );

        // Stage 2B close & clone restore uses desktop_close_snapshots, separate from desktop_sessions
        DesktopSessionManager.instance.activateForTest(store: sessionStore);
        final dm = DesktopManager.instance;
        final dTemp = dm.createDesktop(name: '2B Source');
        dTemp.leftController.addTab(
          _makeSessionTab(
            id: '2b_tab',
            title: '2B Tab',
            desktopId: dTemp.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );
        final closeRes = await dm.closeDesktopWithResult(
          dTemp.desktopId,
          snapshotStore: closeSnapshotStore,
        );
        expect(closeRes.success, isTrue);

        final entries = await closeSnapshotStore.listEntries();
        expect(entries.length, 1);
        final restoreRes1 = await dm.restoreFromCloseSnapshot(
          entries.single,
          snapshotStore: closeSnapshotStore,
        );
        final restoreRes2 = await dm.restoreFromCloseSnapshot(
          entries.single,
          snapshotStore: closeSnapshotStore,
        );
        expect(restoreRes1.success && restoreRes2.success, isTrue);
        expect(
          restoreRes1.desktop!.desktopId,
          isNot(restoreRes2.desktop!.desktopId),
        );
        expect(
          closeSnapDir.listSync().any((f) => f.path.contains('current_session')),
          isFalse,
        );
      },
    );

    testWidgets(
      'prepareLaunchSession catch path prevents MainPage/TabletDualPaneShell/TabSessionManager fallback overwrite and preserves higher-version write protection',
      (tester) async {
        // Seed high-version current_session.json on disk so prepareLaunchSession
        // enters unsupportedHigherVersion protection, then fails inside readLastSession().
        const rawHigherCurrent =
            '{"schemaVersion": 999, "desktops": [], "activeDesktopId": "future_desk"}';
        await tester.runAsync(
          () => sessionStore.currentSessionFile.writeAsString(
            rawHigherCurrent,
            flush: true,
          ),
        );

        final seededLegacyCurrent = {
          'version': 1,
          'isDualPane': true,
          'tabletTabMode': 'bothPanes',
          'leftPane': {
            'paneName': 'left',
            'activeIndex': 0,
            'activeTabId': 'legacy_c_1',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_c_1',
                'intent': {
                  'type': 'settings',
                  'title': 'Legacy Settings Tab',
                  'params': <String, dynamic>{},
                },
                'originPane': 'left',
              },
            ],
          },
          'rightPane': {
            'paneName': 'right',
            'activeIndex': 0,
            'activeTabId': 'legacy_c_2',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_c_2',
                'intent': {
                  'type': 'favorites',
                  'title': 'Legacy Favorites Tab',
                  'params': <String, dynamic>{},
                },
                'originPane': 'right',
              },
            ],
          },
        };
        final seededLegacyLast = {
          'version': 1,
          'isDualPane': false,
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 0,
            'activeTabId': 'legacy_last_1',
            'isHomeActive': false,
            'tabs': [
              {
                'id': 'legacy_last_1',
                'intent': {
                  'type': 'explore',
                  'title': 'Legacy Last Explore',
                  'params': <String, dynamic>{},
                },
              },
            ],
          },
        };
        appdata.tabCurrentSession =
            jsonDecode(jsonEncode(seededLegacyCurrent)) as Map<String, dynamic>;
        appdata.tabLastSession =
            jsonDecode(jsonEncode(seededLegacyLast)) as Map<String, dynamic>;

        final faultyStore = _FaultyLastReadDesktopSessionStore(
          directory: sessionsDir,
        );
        final notice = await tester.runAsync(
          () => DesktopSessionManager.instance.prepareLaunchSession(
            store: faultyStore,
          ),
        );

        expect(notice?.source, DesktopLaunchRecoverySource.blankDefault);
        expect(
          notice?.errorMessage,
          contains('Simulated last_session read failure'),
        );
        expect(notice?.isCurrentSessionWriteProtected, isTrue);

        // Distinct takeover vs success states: failure is NOT masked via hasHandledLaunch.
        final dsm = DesktopSessionManager.instance;
        expect(dsm.hasHandledLaunch, isFalse);
        expect(dsm.hasAttemptedLaunch, isTrue);
        expect(dsm.hasTakenOverLaunch, isTrue);
        expect(dsm.isMultiDesktopSessionActive, isTrue);
        expect(dsm.isWritingProtected, isTrue);
        expect(dsm.isCurrentSessionWriteProtected, isTrue);

        // Lands safely on a single blank default desktop without legacy tabs.
        final dm = DesktopManager.instance;
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop.leftController.tabs.every((t) => t.isHome), isTrue);
        expect(dm.activeDesktop.rightController.tabs, isEmpty);

        // Mount MainPage + TabletDualPaneShell in wide dual-pane mode: neither may
        // trigger TabRouter.tryHandleLaunchSessionAfterControllersReady fallback.
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: MainPage()),
          ),
        );
        await _pumpWithRealIo(tester);

        // Also invoke TabSessionManager.handleLaunchSession directly to verify entry guard.
        await tester.runAsync(
          () => TabSessionManager.instance.handleLaunchSession(
            isDualPane: true,
            tabletTabMode: 'bothPanes',
          ),
        );

        expect(TabSessionManager.instance.hasHandledLaunch, isFalse);
        expect(dm.desktopCount, 1);
        expect(
          dm.activeDesktop.leftController.tabs.any((t) => t.id == 'legacy_c_1'),
          isFalse,
        );
        expect(
          dm.activeDesktop.rightController.tabs.any((t) => t.id == 'legacy_c_2'),
          isFalse,
        );

        // Legacy appdata slots remain completely untouched.
        expect(appdata.tabCurrentSession, equals(seededLegacyCurrent));
        expect(appdata.tabLastSession, equals(seededLegacyLast));

        // Write protection remains enforced even across flushSave() and preserves disk file.
        await tester.runAsync(() => dsm.flushSave());
        expect(dsm.isWritingProtected, isTrue);
        expect(dsm.isCurrentSessionWriteProtected, isTrue);
        expect(
          await tester.runAsync(() => sessionStore.currentSessionFile.readAsString()),
          rawHigherCurrent,
        );

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  });
}
