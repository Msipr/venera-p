import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late TabPaneController left;
  late TabPaneController right;
  late TabGroup group;

  TabItem makeTab(String id, {String? groupId}) => TabItem(
    id: id,
    title: id,
    intent: TabIntent(type: 'search', title: id),
    groupId: groupId,
  );

  Future<Map<String, dynamic>> readDisk() async {
    final file = File('${tempDir.path}/appdata.json');
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('tab_group_tx_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });

  setUp(() async {
    appdata.debugWriteTempFileHook = null;
    appdata.debugRenameTempFileHook = null;
    TabGroupManager.instance.resetForTesting();
    TabClosedHistoryManager.instance.resetForTesting();
    WorkspaceHistoryManager.instance.resetForTest(clearPersisted: true);
    WorkspaceBookmarkManager.instance.resetForTest(clearPersisted: true);
    appdata.settings['tabGroups'] = <Map<String, dynamic>>[];
    appdata.settings['tabClosedHistoryRecords'] = <Map<String, dynamic>>[];
    appdata.settings['tabCurrentSession'] = null;
    appdata.settings['tabLastSession'] = null;
    TabSessionManager.instance.resetForTest(
      isWritingProtected: false,
    );
    left = TabPaneController(name: 'left');
    right = TabPaneController(name: 'right');
    TabSessionManager.singleControllerProvider = null;
    TabSessionManager.leftControllerProvider = () => left;
    TabSessionManager.rightControllerProvider = () => right;
    TabSessionManager.isDualPaneProvider = () => true;
    TabSessionManager.tabletTabModeProvider = () => 'bothPanes';
    TabSessionManager.allControllersProvider = null;
    TabSessionManager.onGroupDeletedDesktopCompensation = null;
    group = await TabGroupManager.instance.createGroup('G1');
    left.addTab(makeTab('t1', groupId: group.id), notify: false);
    left.addTab(makeTab('t2'), notify: false);
    right.addTab(makeTab('t3', groupId: group.id), notify: false);
    TabClosedHistoryManager.instance.init();
    TabClosedHistoryManager.instance.recordClosedTab(
      makeTab('t9', groupId: group.id),
      paneName: 'left',
    );
    final pane = TabSessionManager.instance.dumpPaneSession(left)!;
    WorkspaceHistoryManager.instance.recordPaneSession(
      paneSide: 'left',
      paneSession: pane,
    );
    WorkspaceBookmarkManager.instance.savePaneSession(
      paneSide: 'left',
      paneSession: pane,
      name: 'bm',
    );
    appdata.settings['tabLastSession'] = {
      'version': 1,
      'isDualPane': true,
      'leftPane': pane.toJson(),
    };
    await appdata.saveData(false);
  });

  tearDown(() {
    left.dispose();
    right.dispose();
  });

  test('delete clears all references in one atomic disk state', () async {
    final warnings = await TabSessionManager.instance.deleteTabGroup(group.id);
    expect(warnings, isEmpty);
    expect(TabGroupManager.instance.byId(group.id), isNull);
    expect(left.tabs[0].groupId, isNull);
    expect(right.tabs[0].groupId, isNull);
    expect(
      TabClosedHistoryManager.instance.records.single.groupId,
      isNull,
    );
    final disk = await readDisk();
    final settings = disk['settings'] as Map<String, dynamic>;
    expect(settings['tabGroups'], isEmpty);
    expect(jsonEncode(settings).contains(group.id), isFalse);
    // Workspace records rebuilt without the group.
    expect(
      WorkspaceHistoryManager.instance.leftRecords.single.paneSession.tabs
          .every((t) => t.groupId == null),
      isTrue,
    );
    expect(
      WorkspaceBookmarkManager.instance.bookmarks.single.paneSession.tabs
          .every((t) => t.groupId == null),
      isTrue,
    );
  });

  test('temp write failure rolls back memory and disk', () async {
    var calls = 0;
    appdata.debugWriteTempFileHook = (file, content) async {
      calls++;
      if (calls == 1) throw const FileSystemException('injected');
      await file.writeAsString(content);
    };
    await expectLater(
      TabSessionManager.instance.deleteTabGroup(group.id),
      throwsA(isA<FileSystemException>()),
    );
    expect(TabGroupManager.instance.byId(group.id), isNotNull);
    expect(left.tabs[0].groupId, group.id);
    expect(right.tabs[0].groupId, group.id);
    final disk = await readDisk();
    expect(jsonEncode(disk).contains(group.id), isTrue);
  });

  test('rename failure rolls back', () async {
    var calls = 0;
    appdata.debugRenameTempFileHook = (file, target) async {
      calls++;
      if (calls == 1) throw const FileSystemException('injected rename');
      await file.rename(target);
    };
    await expectLater(
      TabSessionManager.instance.deleteTabGroup(group.id),
      throwsA(isA<FileSystemException>()),
    );
    expect(TabGroupManager.instance.byId(group.id), isNotNull);
    expect(left.tabs[0].groupId, group.id);
  });

  test('rollback write failure keeps recovered memory, old disk state',
      () async {
    appdata.debugWriteTempFileHook = (file, content) async {
      throw const FileSystemException('always fails');
    };
    await expectLater(
      TabSessionManager.instance.deleteTabGroup(group.id),
      throwsA(isA<FileSystemException>()),
    );
    expect(TabGroupManager.instance.byId(group.id), isNotNull);
    expect(left.tabs[0].groupId, group.id);
    final disk = await readDisk();
    expect(jsonEncode(disk).contains(group.id), isTrue);
  });

  test('tabs opened/closed during IO wait are preserved', () async {
    appdata.debugWriteTempFileHook = (file, content) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await file.writeAsString(content);
    };
    final future = TabSessionManager.instance.deleteTabGroup(group.id);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    left.addTab(makeTab('t_new'), notify: false);
    final externalSave = TabSessionManager.instance.flushSave();
    await future;
    await externalSave;
    expect(left.tabs.any((t) => t.id == 't_new'), isTrue);
    expect(left.tabs[0].groupId, isNull);
    final disk = await readDisk();
    expect(jsonEncode(disk).contains('t_new'), isTrue);
    expect(jsonEncode(disk).contains(group.id), isFalse);
  });

  test('replaceTab inherits group; dangling group validates to null',
      () async {
    left.replaceTab('t1', makeTab('t1b'), notify: false);
    expect(left.tabs[0].groupId, group.id);
    expect(TabGroupManager.instance.validate('missing-group'), isNull);
    expect(TabGroupManager.instance.validate(group.id), group.id);
  });

  test('desktop compensation failure warns but keeps tabs', () async {
    TabSessionManager.onGroupDeletedDesktopCompensation = (id) async {
      throw StateError('desktop write failed');
    };
    final warnings = await TabSessionManager.instance.deleteTabGroup(group.id);
    expect(warnings, isNotEmpty);
    expect(left.tabs.length, 2);
    expect(right.tabs.length, 1);
    expect(left.tabs[0].groupId, isNull);
  });

  test('assignTabGroup validates and persists via session dump', () async {
    await TabSessionManager.instance.assignTabGroup(left, 't2', group.id);
    expect(left.tabs[1].groupId, group.id);
    final pane = TabSessionManager.instance.dumpPaneSession(left)!;
    expect(pane.tabs[1].groupId, group.id);
    await TabSessionManager.instance.assignTabGroup(left, 't2', 'nope');
    expect(left.tabs[1].groupId, isNull);
  });

  test('fallback open chain preserves validated groupId', () async {
    final single = TabPaneController(name: 'single');
    addTearDown(single.dispose);
    TabRouter.singlePaneController = single;
    addTearDown(TabRouter.clearControllerOverrides);
    appdata.settings['tabsEnabled'] = true;
    appdata.settings['listResultOpenMode'] = 'newTab';
    TabRouter.openSearch(
      text: 'kw',
      sourceKey: 'src',
      isRestored: true,
      groupId: group.id,
    );
    expect(single.tabs.single.groupId, group.id);
    TabRouter.openSearch(
      text: 'kw2',
      sourceKey: 'src',
      isRestored: true,
      groupId: 'missing-group',
    );
    expect(single.tabs.last.groupId, isNull);
    // Existing-tab restore reassigns a valid group, never clears on
    // ordinary opens without a groupId argument.
    TabRouter.openSearch(text: 'kw', sourceKey: 'src');
    expect(single.tabs.first.groupId, group.id);
  });
}
