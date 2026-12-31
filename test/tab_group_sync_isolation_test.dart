import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_session.dart';
import 'package:venera/foundation/desktop_state_record.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late TabGroup group;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('tab_group_sync_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });

  setUp(() async {
    TabGroupManager.instance.resetForTesting();
    appdata.settings['tabGroups'] = <Map<String, dynamic>>[];
    appdata.settings['disableSyncFields'] = '';
    group = await TabGroupManager.instance.createGroup('LocalOnly');
    appdata.settings['tabCurrentSession'] = {
      'version': 1,
      'isDualPane': false,
      'singlePane': {
        'paneName': 'single',
        'activeIndex': 0,
        'isHomeActive': false,
        'tabs': [
          {
            'id': 't1',
            'intent': {'type': 'search', 'title': 't1'},
            'groupId': group.id,
          },
        ],
      },
    };
    appdata.settings['tabClosedHistoryRecords'] = [
      {
        'id': 'r1',
        'intent': {'type': 'search', 'title': 'r1'},
        'targetPane': 'left',
        'groupId': group.id,
      },
    ];
  });

  test('buildSyncJson strips groups; local json retains them', () {
    final sync = appdata.buildSyncJson();
    expect(jsonEncode(sync).contains(group.id), isFalse);
    expect((sync['settings'] as Map).containsKey('tabGroups'), isFalse);
    expect(jsonEncode(appdata.toJson()).contains(group.id), isTrue);
  });

  test('saveData with empty disableSyncFields writes sanitized syncdata',
      () async {
    await appdata.saveData(false);
    final syncFile = File('${tempDir.path}/syncdata.json');
    final localFile = File('${tempDir.path}/appdata.json');
    expect(await syncFile.exists(), isTrue);
    expect((await syncFile.readAsString()).contains(group.id), isFalse);
    expect((await localFile.readAsString()).contains(group.id), isTrue);
  });

  test('download protects local groups and backfills by tab id', () async {
    final remote = {
      'settings': {
        'tabGroups': [
          {'id': 'remote-group', 'name': 'Remote'},
        ],
        'tabCurrentSession': {
          'version': 1,
          'isDualPane': false,
          'singlePane': {
            'paneName': 'single',
            'activeIndex': 0,
            'isHomeActive': false,
            'tabs': [
              {
                'id': 't1',
                'intent': {'type': 'search', 'title': 't1-remote'},
                'groupId': 'remote-group',
              },
              {
                'id': 't2',
                'intent': {'type': 'search', 'title': 't2'},
                'groupId': 'remote-group',
              },
            ],
          },
        },
      },
      'searchHistory': <String>[],
    };
    appdata.syncData(remote);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // Local definition untouched; remote group never injected.
    expect(TabGroupManager.instance.byId(group.id), isNotNull);
    final settings = appdata.settings;
    expect(jsonEncode(settings['tabGroups']).contains('remote-group'),
        isFalse);
    final session = settings['tabCurrentSession'] as Map;
    final tabs = ((session['singlePane'] as Map)['tabs'] as List);
    expect((tabs[0] as Map)['groupId'], group.id); // backfilled
    expect((tabs[1] as Map).containsKey('groupId'), isFalse); // stripped
  });

  test('entry and closed record JSON round-trip; old JSON is null', () {
    final entry = TabSessionEntry(
      id: 't1',
      intent: const TabIntent(type: 'search', title: 't1'),
      groupId: group.id,
    );
    expect(TabSessionEntry.fromJson(entry.toJson()).groupId, group.id);
    final old = TabSessionEntry.fromJson({
      'id': 't1',
      'intent': {'type': 'search', 'title': 't1'},
    });
    expect(old.groupId, isNull);
    final record = TabClosedRecord(
      intent: const TabIntent(type: 'search', title: 'r'),
      groupId: group.id,
    );
    expect(TabClosedRecord.fromJson(record.toJson()).groupId, group.id);
  });

  test('desktop store write failure keeps prior session parseable', () async {
    final store = DesktopSessionStore(
      directory: Directory('${tempDir.path}/desktop_sessions'),
    );
    final session = DesktopWorkspaceSession(
      activeDesktopId: 'd1',
      desktops: [
        DesktopStateRecord(
          desktopId: 'd1',
          name: 'Desktop 1',
          splitRatio: 0.5,
          leftPane: TabPaneSessionData(
            paneName: 'left',
            activeIndex: 0,
            isHomeActive: false,
            tabs: [
              TabSessionEntry(
                id: 't1',
                intent: const TabIntent(type: 'search', title: 't1'),
                groupId: group.id,
              ),
            ],
          ),
          rightPane: TabPaneSessionData(
            paneName: 'right',
            activeIndex: 0,
            isHomeActive: true,
            tabs: const [],
          ),
        ),
      ],
    );
    await store.writeCurrentSession(session);
    store.testForceCurrentWriteFailure = true;
    await expectLater(
      store.writeCurrentSession(session.withoutGroup(group.id)),
      throwsA(isA<FileSystemException>()),
    );
    final parsed = await store.readCurrentSession();
    expect(parsed?.session, isNotNull);
    final tab = parsed!.session!.desktops.single.leftPane.tabs.single;
    expect(tab.id, 't1');
    // Dangling group after deletion validates to null; tab is preserved.
    await TabGroupManager.instance.runGroupOperation(() async {
      TabGroupManager.instance.removeDefinitionInternal(group.id);
    });
    expect(TabGroupManager.instance.validate(tab.groupId), isNull);
  });
}
