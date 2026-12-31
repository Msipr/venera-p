import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

TabItem _makeSnapshotTestTab({
  required String id,
  required String title,
  String type = 'category',
  String? desktopId,
  String? originPane,
  TabProgressSnapshot? progressSnapshot,
  String? listCacheEntryId,
  String? listQueryIdentity,
  bool isHydrated = true,
}) {
  return TabItem(
    id: id,
    title: title,
    desktopId: desktopId,
    originPane: originPane,
    progressSnapshot: progressSnapshot,
    listCacheEntryId: listCacheEntryId,
    listQueryIdentity: listQueryIdentity,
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
        if (listCacheEntryId != null) 'listCacheEntryId': listCacheEntryId,
      },
    ),
    initialWidget: Text('Tab:$title'),
  );
}

ComicSource _createMockSource() {
  return ComicSource(
    'Desktop Snapshot Test Source',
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory snapshotDir;
  late DesktopCloseSnapshotStore snapshotStore;
  late TabListCacheStore listCacheStore;
  late ComicSource mockSource;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('desktop_close_snap_test_');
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
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    appdata.settings['tabletDualPaneRatio'] = 0.42;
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

  group('Safe close snapshot persistence & pre-close guard', () {
    test(
      'closeDesktopWithResult writes unique atomic snapshot under App.dataPath and excludes cache/appdata, creating blank replacement on last close only after success',
      () async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.name = 'Main Work';
        d1.updateSplitRatio(0.35);

        final sharedEntry = ListCacheEntry(
          cacheEntryId: 'cache_snap_keep',
          queryIdentity: 'q:snap',
          queryDescriptor: QueryDescriptor(
            pageType: 'category',
            sourceKey: 'dm_test_source',
            category: 'Cached Tab',
          ),
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: const [1],
            nextPageToLoad: null,
            hasMore: false,
          ),
          pagesData: const {},
        );
        await listCacheStore.write(sharedEntry);

        final left1 = _makeSnapshotTestTab(
          id: 'left_t1',
          title: 'Left One',
          desktopId: d1.desktopId,
          originPane: 'left',
          progressSnapshot: const TabProgressSnapshot(
            scrollOffset: 320.0,
            page: 3,
          ),
          listCacheEntryId: 'cache_snap_keep',
          listQueryIdentity: 'qid_snap_keep',
        );
        final left2 = _makeSnapshotTestTab(
          id: 'left_t2',
          title: 'Left Two',
          desktopId: d1.desktopId,
          originPane: 'left',
        );
        final right1 = _makeSnapshotTestTab(
          id: 'right_t1',
          title: 'Right One',
          desktopId: d1.desktopId,
          originPane: 'right',
          progressSnapshot: const TabProgressSnapshot(
            scrollOffset: 640.0,
            ep: 2,
          ),
        );

        d1.leftController.addTab(left1, activate: true);
        d1.leftController.addTab(left2, activate: false);
        d1.rightController.addTab(right1, activate: true);

        // Close using default App.dataPath store first to verify App.dataPath path isolation.
        DesktopCloseSnapshotStore.resetInstanceForTest();
        final result = await dm.closeDesktopWithResult(d1.desktopId);
        expect(result.success, isTrue);
        expect(result.status, DesktopCloseStatus.closed);
        expect(result.snapshot, isNotNull);

        final snap = result.snapshot!;
        expect(snap.schemaVersion, DesktopCloseSnapshot.currentSchemaVersion);
        expect(snap.sourceDesktopId, d1.desktopId);
        expect(snap.name, 'Main Work');
        expect(snap.splitRatio, closeTo(0.35, 0.001));
        expect(snap.leftPane.tabs.map((e) => e.id).toList(), [
          'left_t1',
          'left_t2',
        ]);
        expect(snap.leftPane.activeTabId, 'left_t1');
        expect(snap.leftPane.tabs.first.snapshot?.scrollOffset, 320.0);
        expect(snap.leftPane.tabs.first.listCacheEntryId, isNull);
        expect(snap.leftPane.tabs.first.listQueryIdentity, 'qid_snap_keep');
        expect(snap.rightPane.tabs.map((e) => e.id).toList(), ['right_t1']);
        expect(snap.rightPane.activeTabId, 'right_t1');

        final defaultDir = Directory('${App.dataPath}/desktop_close_snapshots');
        expect(defaultDir.existsSync(), isTrue);
        final files = defaultDir.listSync().whereType<File>().toList();
        expect(
          files.any((f) => f.path.endsWith('${snap.snapshotId}.json')),
          isTrue,
        );
        expect(
          files.where((f) => f.path.contains('.tmp_')),
          isEmpty,
        );
        // Must not write close snapshots into App.cachePath or appdata.tabCurrentSession
        expect(
          Directory('${App.cachePath}/desktop_close_snapshots').existsSync(),
          isFalse,
        );
        expect(appdata.tabCurrentSession, isNull);

        // Last desktop close created a fresh blank desktop AFTER snapshot succeeded
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop.desktopId, isNot(d1.desktopId));
        expect(dm.activeDesktop.rightController.tabs, isEmpty);
        expect(await listCacheStore.read('cache_snap_keep'), isNotNull);
      },
    );

    test(
      'failure during write or rename aborts close with zero mutation, no leftover tmp file, and no blank replacement on last desktop',
      () async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        d1.name = 'Primary';
        d1.updateSplitRatio(0.55);
        d1.leftController.addTab(
          _makeSnapshotTestTab(
            id: 'p_tab',
            title: 'Primary Tab',
            desktopId: d1.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );

        final d2 = dm.createDesktop(name: 'Secondary', activate: true);
        d2.leftController.addTab(
          _makeSnapshotTestTab(
            id: 's_tab',
            title: 'Secondary Tab',
            desktopId: d2.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );

        // 1. Force write failure on secondary desktop
        snapshotStore.testForceWriteFailure = true;
        final failSecondary = await dm.closeDesktopWithResult(d2.desktopId);
        expect(failSecondary.success, isFalse);
        expect(failSecondary.status, DesktopCloseStatus.snapshotFailed);
        expect(d2.isClosed, isFalse);
        expect(dm.desktopCount, 2);
        expect(dm.activeDesktopId, d2.desktopId);
        expect(d2.leftController.tabs.map((t) => t.id), [
          'left_home',
          's_tab',
        ]);
        expect(snapshotDir.listSync(), isEmpty);
        snapshotStore.testForceWriteFailure = false;

        // 2. Throw during rename hook on the LAST remaining desktop
        final d2Ok = await dm.closeDesktopWithResult(d2.desktopId);
        expect(d2Ok.success, isTrue);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, same(d1));

        snapshotStore.testBeforeRenameHook = (target, tmp) async {
          throw const FileSystemException('Simulated rename IO error');
        };
        final failLast = await dm.closeDesktopWithResult(d1.desktopId);
        expect(failLast.success, isFalse);
        expect(failLast.status, DesktopCloseStatus.snapshotFailed);
        expect(d1.isClosed, isFalse);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, same(d1));
        expect(d1.splitRatio, closeTo(0.55, 0.001));
        expect(d1.leftController.tabs.map((t) => t.id), [
          'left_home',
          'p_tab',
        ]);
        // Must clean tmp files on failure
        expect(
          snapshotDir.listSync().where((e) => e.path.contains('.tmp_')),
          isEmpty,
        );
      },
    );

    test(
      'per-desktop concurrency guard blocks re-entrant closeDesktop while snapshot write is in flight',
      () async {
        final dm = DesktopManager.instance;
        final d1 = dm.activeDesktop;
        final d2 = dm.createDesktop(name: 'Concurrent Target', activate: true);
        d2.leftController.addTab(
          _makeSnapshotTestTab(
            id: 'conc_tab',
            title: 'Conc Tab',
            desktopId: d2.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );

        final enteredHook = Completer<void>();
        final releaseHook = Completer<void>();
        var hookCalls = 0;

        snapshotStore.testBeforeWriteTmpHook = (target, tmp, content) async {
          hookCalls++;
          if (!enteredHook.isCompleted) enteredHook.complete();
          await releaseHook.future;
        };

        final firstFuture = dm.closeDesktopWithResult(d2.desktopId);
        await enteredHook.future;
        expect(dm.isClosingDesktop(d2.desktopId), isTrue);

        // Second concurrent close of the same desktop must be rejected immediately
        final secondResult = await dm.closeDesktopWithResult(d2.desktopId);
        expect(secondResult.success, isFalse);
        expect(secondResult.status, DesktopCloseStatus.alreadyClosing);
        expect(hookCalls, 1);

        releaseHook.complete();
        final firstResult = await firstFuture;
        expect(firstResult.success, isTrue);
        expect(firstResult.status, DesktopCloseStatus.closed);
        expect(dm.isClosingDesktop(d2.desktopId), isFalse);
        expect(dm.desktopCount, 1);
        expect(dm.activeDesktop, same(d1));

        final entries = await snapshotStore.listEntries();
        expect(entries.length, 1);
      },
    );
  });

  group('Validation, corruption isolation & idempotent restore', () {
    test(
      'listEntries isolates corrupt JSON & unsupported schemaVersion without deleting them; restoreFromCloseSnapshot fails cleanly',
      () async {
        final dm = DesktopManager.instance;
        final dTemp = dm.createDesktop(name: 'Good Desktop');
        dTemp.leftController.addTab(
          _makeSnapshotTestTab(
            id: 'good_tab',
            title: 'Good',
            desktopId: dTemp.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );
        final goodClose = await dm.closeDesktopWithResult(dTemp.desktopId);
        expect(goodClose.success, isTrue);

        final corruptFile = File('${snapshotDir.path}/corrupt_one.json');
        await corruptFile.writeAsString('{not valid json!!!');

        final futureVerFile = File('${snapshotDir.path}/future_v99.json');
        await futureVerFile.writeAsString(
          jsonEncode({
            'schemaVersion': 99,
            'snapshotId': 'future_v99',
            'closedAt': DateTime.now().millisecondsSinceEpoch,
            'sourceDesktopId': 'desktop_99',
            'name': 'Future',
            'splitRatio': 0.5,
            'leftPane': {'tabs': []},
            'rightPane': {'tabs': []},
          }),
        );

        final entries = await snapshotStore.listEntries();
        expect(entries.length, 3);

        final validEntry = entries.singleWhere((e) => e.isValid);
        expect(validEntry.snapshot!.name, 'Good Desktop');

        final corruptEntry = entries.singleWhere(
          (e) => e.snapshotId == 'corrupt_one',
        );
        expect(corruptEntry.isValid, isFalse);
        expect(corruptEntry.issue, DesktopCloseSnapshotIssue.corruptData);

        final futureEntry = entries.singleWhere(
          (e) => e.snapshotId == 'future_v99',
        );
        expect(futureEntry.isValid, isFalse);
        expect(
          futureEntry.issue,
          DesktopCloseSnapshotIssue.unsupportedVersion,
        );

        final beforeCount = dm.desktopCount;
        final beforeActive = dm.activeDesktopId;

        final resCorrupt = await dm.restoreFromCloseSnapshot(corruptEntry);
        expect(resCorrupt.success, isFalse);
        expect(resCorrupt.status, DesktopRestoreStatus.corruptSnapshot);
        expect(dm.desktopCount, beforeCount);
        expect(dm.activeDesktopId, beforeActive);
        expect(corruptFile.existsSync(), isTrue);

        final resFuture = await dm.restoreFromCloseSnapshot(futureEntry);
        expect(resFuture.success, isFalse);
        expect(resFuture.status, DesktopRestoreStatus.unsupportedVersion);
        expect(dm.desktopCount, beforeCount);
        expect(dm.activeDesktopId, beforeActive);
        expect(futureVerFile.existsSync(), isTrue);
      },
    );

    test(
      'restoreFromCloseSnapshot mints new runtime IDs & keys while preserving logical IDs/intent/progress/listCache, keeps folded right pane & background non-hydrated, and supports idempotent repeat restore',
      () async {
        final dm = DesktopManager.instance;
        final orig = dm.createDesktop(name: 'Reading Workspace', activate: true);
        orig.updateSplitRatio(0.61);

        final l1 = _makeSnapshotTestTab(
          id: 'cat_1',
          title: 'Category 1',
          desktopId: orig.desktopId,
          originPane: 'left',
          progressSnapshot: const TabProgressSnapshot(
            scrollOffset: 480.0,
            page: 5,
          ),
          listCacheEntryId: 'list_cache_abc',
          listQueryIdentity: 'list_qid_abc',
        );
        final l2 = _makeSnapshotTestTab(
          id: 'cat_2',
          title: 'Category 2',
          desktopId: orig.desktopId,
          originPane: 'left',
          progressSnapshot: const TabProgressSnapshot(scrollOffset: 120.0),
        );
        final r1 = _makeSnapshotTestTab(
          id: 'comic_1',
          title: 'Comic One',
          type: 'comic',
          desktopId: orig.desktopId,
          originPane: 'right',
          progressSnapshot: const TabProgressSnapshot(
            scrollOffset: 90.0,
            ep: 4,
          ),
        );
        final r2 = _makeSnapshotTestTab(
          id: 'comic_2',
          title: 'Comic Two',
          type: 'comic',
          desktopId: orig.desktopId,
          originPane: 'right',
        );

        orig.leftController.addTab(l1, activate: true);
        orig.leftController.addTab(l2, activate: false);
        orig.rightController.addTab(r1, activate: false);
        orig.rightController.addTab(r2, activate: true);

        final closeRes = await dm.closeDesktopWithResult(orig.desktopId);
        expect(closeRes.success, isTrue);

        // Simulate narrow/single-pane setting before restore -> folded right pane must remain intact.
        TabSessionManager.isDualPaneProvider = () => false;

        final entries = await snapshotStore.listEntries();
        expect(entries.length, 1);
        final entry = entries.single;

        final restore1 = await dm.restoreFromCloseSnapshot(entry);
        expect(restore1.success, isTrue);
        expect(restore1.status, DesktopRestoreStatus.restored);
        final dA = restore1.desktop!;

        // Auto-activated + brand-new runtime desktopId & keys
        expect(dm.activeDesktop, same(dA));
        expect(dA.desktopId, isNot(orig.desktopId));
        expect(dA.name, 'Reading Workspace');
        expect(dA.splitRatio, closeTo(0.61, 0.001));
        expect(dA.shellNavigatorKey, isNot(same(orig.shellNavigatorKey)));

        // Logical IDs, order, active tab, progressSnapshot & listQueryIdentity preserved; listCacheEntryId omitted
        expect(dA.leftController.tabs.map((t) => t.id).toList(), [
          'left_home',
          'cat_1',
          'cat_2',
        ]);
        expect(dA.leftController.activeTab?.id, 'cat_1');
        expect(dA.leftController.activeTab?.isHydrated, isTrue);
        expect(dA.leftController.tabs[2].isHydrated, isFalse);
        expect(dA.leftController.tabs[1].progressSnapshot?.scrollOffset, 480.0);
        expect(dA.leftController.tabs[1].progressSnapshot?.page, 5);
        expect(dA.leftController.tabs[1].listCacheEntryId, isNull);
        expect(dA.leftController.tabs[1].listQueryIdentity, 'list_qid_abc');
        expect(dA.leftController.tabs[1].desktopId, dA.desktopId);
        expect(dA.leftController.tabs[1].originPane, 'left');

        // Right pane retained folded without auto-merge or loss; folded right tabs stay deferred until dual-pane is active
        expect(dA.rightController.tabs.map((t) => t.id).toList(), [
          'comic_1',
          'comic_2',
        ]);
        expect(dA.rightController.activeTab?.id, 'comic_2');
        expect(dA.rightController.tabs[0].isHydrated, isFalse);
        expect(dA.rightController.tabs[0].progressSnapshot?.ep, 4);
        expect(dA.rightController.tabs[1].isHydrated, isFalse);
        expect(dA.rightController.tabs[0].desktopId, dA.desktopId);
        expect(dA.rightController.tabs[0].originPane, 'right');

        // Snapshot file still exists on disk; restoring same snapshot a second time creates independent desktop B
        // Switching back to dual-pane before second restore hydrates only B's active right tab
        TabSessionManager.isDualPaneProvider = () => true;
        expect(File(entry.filePath).existsSync(), isTrue);
        final restore2 = await dm.restoreFromCloseSnapshot(entry);
        TabRouter.ensureSessionProvidersInitialized();
        expect(restore2.success, isTrue);
        final dB = restore2.desktop!;
        expect(dB.rightController.tabs[0].isHydrated, isFalse);
        expect(dB.rightController.tabs[1].isHydrated, isTrue);
        expect(dm.activeDesktop, same(dB));
        expect(dB.desktopId, isNot(dA.desktopId));
        expect(dB.leftController, isNot(same(dA.leftController)));
        expect(dB.rightController, isNot(same(dA.rightController)));
        expect(
          dB.leftController.tabs[1].navigatorKey,
          isNot(same(dA.leftController.tabs[1].navigatorKey)),
        );

        // Mutating dB does not affect dA
        dB.leftController.selectTab(2);
        dB.rightController.closeTab(0);
        dB.name = 'Renamed Copy B';
        expect(dA.leftController.activeTab?.id, 'cat_1');
        expect(dA.rightController.tabs.map((t) => t.id).toList(), [
          'comic_1',
          'comic_2',
        ]);
        expect(dA.name, 'Reading Workspace');
      },
    );

    test(
      'deleteEntry deletes only the selected snapshot file and preserves other snapshots and TabListCacheStore',
      () async {
        final dm = DesktopManager.instance;
        final cached = ListCacheEntry(
          cacheEntryId: 'keep_cache_on_delete',
          queryIdentity: 'q:keep',
          queryDescriptor: QueryDescriptor(
            pageType: 'category',
            sourceKey: 'dm_test_source',
            category: 'Keep',
          ),
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: const [1],
            nextPageToLoad: null,
            hasMore: false,
          ),
          pagesData: const {},
        );
        await listCacheStore.write(cached);

        final d1 = dm.createDesktop(name: 'Snap One');
        d1.leftController.addTab(
          _makeSnapshotTestTab(
            id: 't1',
            title: 'One',
            desktopId: d1.desktopId,
            originPane: 'left',
            listCacheEntryId: 'keep_cache_on_delete',
          ),
          activate: true,
        );
        final d2 = dm.createDesktop(name: 'Snap Two');
        d2.leftController.addTab(
          _makeSnapshotTestTab(
            id: 't2',
            title: 'Two',
            desktopId: d2.desktopId,
            originPane: 'left',
          ),
          activate: true,
        );

        final res1 = await dm.closeDesktopWithResult(d1.desktopId);
        final res2 = await dm.closeDesktopWithResult(d2.desktopId);
        expect(res1.success && res2.success, isTrue);

        var entries = await snapshotStore.listEntries();
        expect(entries.length, 2);

        final entryOne = entries.singleWhere(
          (e) => e.snapshotId == res1.snapshot!.snapshotId,
        );
        await snapshotStore.deleteEntry(entryOne);

        expect(File(entryOne.filePath).existsSync(), isFalse);
        entries = await snapshotStore.listEntries();
        expect(entries.length, 1);
        expect(entries.single.snapshotId, res2.snapshot!.snapshotId);
        expect(await listCacheStore.read('keep_cache_on_delete'), isNotNull);
      },
    );
  });
}
