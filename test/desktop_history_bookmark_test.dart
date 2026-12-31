import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/desktop_workspace_records.dart';
import 'package:venera/foundation/tab_system.dart';

TabItem _tab(String id, String title) => TabItem(
  id: id,
  title: title,
  icon: Icons.book,
  intent: TabIntent(type: 'comic', title: title, params: {'id': id}),
  isHydrated: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late DesktopCloseSnapshotStore store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('desktop_hb_');
    App.dataPath = dir.path;
    appdata.settings['tabletDualPaneRatio'] = 0.5;
    store = DesktopCloseSnapshotStore(directory: dir);
    DesktopCloseSnapshotStore.setInstanceForTest(store);
    DesktopManager.instance.resetForTest();
    TabSessionManager.tabFactory =
        (
          intent, {
          tabId,
          snapshot,
          originPane,
          listCacheEntryId,
          listQueryIdentity,
          hydrateImmediately = false,
          isRestored = false,
        }) => _tab(tabId ?? intent.title, intent.title);
  });
  tearDown(() async {
    DesktopManager.instance.resetForTest();
    DesktopCloseSnapshotStore.resetInstanceForTest();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test(
    'bookmark full desktop, rename, repeat restore, original unchanged',
    () async {
      final dm = DesktopManager.instance;
      final d = dm.activeDesktop;
      d.leftController.addTab(_tab('l1', 'Left1'));
      d.rightController.addTab(_tab('r1', 'Right1'));
      final snap = await dm.bookmarkDesktop(d.desktopId, snapshotStore: store);
      expect(snap.isBookmark, isTrue);
      expect(snap.scope, 'desktop');
      expect(snap.totalBusinessTabCount, greaterThanOrEqualTo(2));
      var entries = await store.listEntries(kind: DesktopSnapshotKind.bookmark);
      expect(entries.length, 1);
      await store.renameBookmark(entries.single, 'My Desk');
      entries = await store.listEntries(kind: DesktopSnapshotKind.bookmark);
      expect(entries.single.snapshot!.name, 'My Desk');
      final before = dm.desktopCount;
      final r1 = await dm.restoreFromCloseSnapshot(
        entries.single,
        snapshotStore: store,
      );
      final r2 = await dm.restoreFromCloseSnapshot(
        entries.single,
        snapshotStore: store,
      );
      expect(r1.success && r2.success, isTrue);
      expect(dm.desktopCount, before + 2);
      expect(r1.desktop!.rightController.tabs.map((t) => t.id), contains('r1'));
      final after = await store.listEntries(kind: DesktopSnapshotKind.bookmark);
      expect(after.single.snapshot!.name, 'My Desk');
    },
  );

  test('history dedupe and cap, bookmark not pruned', () async {
    final dm = DesktopManager.instance;
    final d = dm.activeDesktop;
    d.leftController.addTab(_tab('l1', 'Left1'));
    for (var i = 0; i < 3; i++) {
      await store.saveSnapshot(DesktopCloseSnapshot.captureFromDesktop(d));
    }
    var history = await store.listEntries(kind: DesktopSnapshotKind.history);
    expect(history.length, 1);
    await dm.bookmarkDesktop(d.desktopId, snapshotStore: store);
    for (var i = 0; i < 35; i++) {
      final snap = DesktopCloseSnapshot.captureFromDesktop(
        d,
        name: 'H$i',
        closedAt: 1000 + i,
      );
      await store.saveSnapshot(snap);
    }
    history = await store.listEntries(kind: DesktopSnapshotKind.history);
    expect(
      history.length,
      lessThanOrEqualTo(DesktopCloseSnapshotStore.maxHistoryRecords),
    );
    expect(
      (await store.listEntries(kind: DesktopSnapshotKind.bookmark)).length,
      1,
    );
  });

  test('cross-desktop tab move preserves tab, unified scope', () async {
    final dm = DesktopManager.instance;
    final d1 = dm.activeDesktop;
    final tab = _tab('x1', 'X');
    d1.leftController.addTab(tab);
    final d2 = dm.createDesktop();
    final ok = dm.moveTabAcrossDesktops(
      sourceDesktopId: d1.desktopId,
      sourcePane: 'left',
      tabId: 'x1',
      targetDesktopId: d2.desktopId,
      targetPane: 'right',
    );
    expect(ok, isTrue);
    expect(d2.rightController.tabs.single, same(tab));
    expect(tab.desktopId, d2.desktopId);
    await dm.bookmarkDesktop(d2.desktopId, snapshotStore: store);
    final records = unifiedWorkspaceRecords(await store.listEntries());
    expect(
      records.any(
        (r) =>
            r.scope == WorkspaceRecordScope.desktop &&
            r.kind == WorkspaceRecordKind.bookmark,
      ),
      isTrue,
    );
  });

  test('replace current saves safety history first', () async {
    final dm = DesktopManager.instance;
    final d = dm.activeDesktop;
    d.leftController.addTab(_tab('l1', 'Left1'));
    await dm.bookmarkDesktop(d.desktopId, snapshotStore: store);
    final entry = (await store.listEntries(
      kind: DesktopSnapshotKind.bookmark,
    )).single;
    final count = dm.desktopCount;
    final res = await dm.restoreFromCloseSnapshot(
      entry,
      snapshotStore: store,
      replaceCurrent: true,
    );
    expect(res.success, isTrue);
    expect(dm.desktopCount, count);
    expect(
      (await store.listEntries(kind: DesktopSnapshotKind.history)).length,
      greaterThanOrEqualTo(1),
    );
  });
}
