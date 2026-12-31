import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_system.dart';

TabItem tab(String id, {int? last}) => TabItem(
      id: id,
      title: id,
      intent: TabIntent(type: 'search', title: id),
      lastActivatedAt: last,
    );

Map<String, dynamic> entry(String id, Object? last) => {
      'id': id,
      'intent': {'type': 'search', 'title': id},
      if (last != null) 'lastActivatedAt': last,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var now = 1000;
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('last_activated_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });
  setUp(() {
    now = 1000;
    TabPaneController.nowMsProvider = () => now;
    appdata.settings['disableSyncFields'] = '';
  });
  tearDown(() {
    TabPaneController.nowMsProvider =
        () => DateTime.now().millisecondsSinceEpoch;
  });

  test('strict parse: only genuine positive int', () {
    for (final v in [null, 0, -1, 1.5, 1000.0, '1000', true]) {
      expect(parseLastActivatedAt(v), isNull, reason: '$v');
      expect(
          TabSessionEntry.fromJson(entry('t', v)).lastActivatedAt, isNull);
    }
    expect(parseLastActivatedAt(42), 42);
    expect(TabSessionEntry.fromJson(entry('t', null)).lastActivatedAt, isNull);
    final e = TabSessionEntry.fromJson(entry('t', 42));
    expect(e.toJson()['lastActivatedAt'], 42);
  });

  test('real activation, background add, switch, repeat select', () {
    final c = TabPaneController(name: 'left');
    final a = tab('a'), b = tab('b', last: 10);
    c.addTab(a);
    expect(a.lastActivatedAt, 1000);
    now = 2000;
    c.addTab(b, activate: false);
    expect(b.lastActivatedAt, 10);
    now = 3000;
    c.selectTab(1);
    expect(b.lastActivatedAt, 3000);
    now = 4000;
    c.selectTab(1); // repeat: no refresh
    expect(b.lastActivatedAt, 3000);
  });

  test('close current auto-activates and refreshes; home skipped', () {
    final c = TabPaneController(name: 'left');
    final home = TabItem(id: 'left_home', title: 'Home');
    final a = tab('a', last: 10), b = tab('b', last: 20);
    c.tabs.addAll([home, a, b]);
    c.activeIndex = 2;
    now = 5000;
    c.closeTab(2, recordClosedHistory: false);
    expect(a.lastActivatedAt, 5000);
    now = 6000;
    c.selectTab(0);
    expect(home.lastActivatedAt, isNull);
  });

  test('restore/initial tabs and preload do not refresh', () {
    final a = tab('a', last: 10);
    final c = TabPaneController(name: 'left', initialTabs: [a]);
    expect(a.lastActivatedAt, 10);
    final b = tab('b', last: 20);
    c.addTab(b, activate: false);
    b.isHydrated = true; // preload/hydration alone
    expect(b.lastActivatedAt, 20);
    // Session entry round-trip preserves without refreshing.
    final e = TabSessionEntry.fromJson(entry('a', 10));
    expect(e.lastActivatedAt, 10);
  });

  test('dual pane activation independent; moveTabTo user vs internal', () {
    final left = TabPaneController(name: 'left');
    final right = TabPaneController(name: 'right');
    final a = tab('a'), b = tab('b', last: 10);
    left.addTab(a);
    right.addTab(tab('c'));
    right.addTab(b, activate: false);
    now = 2000;
    right.selectTab(1);
    expect(b.lastActivatedAt, 2000);
    expect(a.lastActivatedAt, 1000);
    now = 3000;
    right.moveTabTo(left, b, activate: false); // internal
    expect(b.lastActivatedAt, 2000);
    now = 4000;
    left.moveTabTo(right, b, activate: true); // user migration+activate
    expect(b.lastActivatedAt, 4000);
  });

  test('only switching tab persists via 200ms debounce to disk JSON',
      () async {
    final c = TabPaneController(name: 'single');
    final a = tab('a'), b = tab('b', last: 10);
    c.tabs.addAll([a, b]);
    c.activeIndex = 0;
    final mgr = TabSessionManager.instance;
    mgr.resetForTest(isWritingProtected: false);
    TabSessionManager.singleControllerProvider = () => c;
    TabSessionManager.leftControllerProvider = () => null;
    TabSessionManager.rightControllerProvider = () => null;
    TabSessionManager.isDualPaneProvider = () => false;
    addTearDown(() {
      TabSessionManager.singleControllerProvider = null;
      TabSessionManager.leftControllerProvider = null;
      TabSessionManager.rightControllerProvider = null;
      TabSessionManager.isDualPaneProvider = null;
      mgr.resetForTest();
    });
    now = 7777;
    c.selectTab(1);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final raw = await File('${tempDir.path}/appdata.json').readAsString();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final session =
        (decoded['settings'] as Map)['tabCurrentSession'] as Map;
    final tabs = ((session['singlePane'] as Map)['tabs'] as List);
    final bJson = tabs.firstWhere((t) => t['id'] == 'b') as Map;
    expect(bJson['lastActivatedAt'], 7777);
    expect(
        TabSessionEntry.fromJson(Map<String, dynamic>.from(bJson))
            .lastActivatedAt,
        7777);
  });

  test('sync upload strips all levels; download protects local per container',
      () async {
    appdata.settings['tabCurrentSession'] = {
      'singlePane': {
        'tabs': [entry('t1', 111), entry('t2', null)]
      }
    };
    appdata.settings['tabLastSession'] = {
      'singlePane': {
        'tabs': [entry('t1', 222)]
      }
    };
    appdata.settings['tabClosedHistoryRecords'] = [entry('r1', 333)];
    appdata.settings['workspaceHistoryLeft'] = [
      {'id': 'w1', 'tabs': [entry('t1', 444)]}
    ];
    appdata.settings['workspaceBookmarks'] = [
      {'id': 'bm1', 'tabs': [entry('t1', 555)]}
    ];
    final sync = appdata.buildSyncJson();
    expect(jsonEncode(sync).contains('lastActivatedAt'), isFalse);
    expect(jsonEncode(appdata.toJson()).contains('lastActivatedAt'), isTrue);

    Map<String, dynamic> remote() => {
          'settings': {
            'tabCurrentSession': {
              'singlePane': {
                'tabs': [entry('t1', 999), entry('t2', 999), entry('new', 999)]
              }
            },
            'tabLastSession': {
              'singlePane': {
                'tabs': [entry('t1', 999)]
              }
            },
            'tabClosedHistoryRecords': [entry('r1', 999)],
            'workspaceHistoryLeft': [
              {'id': 'w1', 'tabs': [entry('t1', 999)]}
            ],
            'workspaceBookmarks': [
              {'id': 'bm1', 'tabs': [entry('t1', 999)]}
            ],
          },
          'searchHistory': <String>[],
        };
    appdata.syncData(remote());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    List tabsOf(String key) =>
        (((appdata.settings[key] as Map)['singlePane'] as Map)['tabs']
            as List);
    expect(tabsOf('tabCurrentSession')[0]['lastActivatedAt'], 111);
    expect((tabsOf('tabCurrentSession')[1] as Map)
        .containsKey('lastActivatedAt'), isFalse); // local null not filled
    expect((tabsOf('tabCurrentSession')[2] as Map)
        .containsKey('lastActivatedAt'), isFalse); // remote new stays null
    expect(tabsOf('tabLastSession')[0]['lastActivatedAt'], 222);
    expect((appdata.settings['tabClosedHistoryRecords'] as List)[0]
        ['lastActivatedAt'], 333);
    expect(((appdata.settings['workspaceHistoryLeft'] as List)[0]['tabs']
        as List)[0]['lastActivatedAt'], 444);
    expect(((appdata.settings['workspaceBookmarks'] as List)[0]['tabs']
        as List)[0]['lastActivatedAt'], 555);
    // Repeat sync does not change local times.
    appdata.syncData(remote());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(tabsOf('tabCurrentSession')[0]['lastActivatedAt'], 111);
  });

  Map<String, dynamic> pane(String name, List tabs) => {
        'paneName': name,
        'activeIndex': 0,
        'isHomeActive': false,
        'tabs': tabs,
      };
  Map<String, dynamic> wsRecord(String id, String side, List tabs) => {
        'version': 1,
        'id': id,
        'paneSide': side,
        'paneSession': pane(side, tabs),
        'savedAt': 1,
        'trigger': 'auto',
        'fingerprint': 'fp-$id',
      };

  test('scope: same tab id in left/right pane keeps separate times',
      () async {
    appdata.settings['tabCurrentSession'] = {
      'version': 1,
      'isDualPane': true,
      'leftPane': pane('left', [entry('dup', 111)]),
      'rightPane': pane('right', [entry('dup', 222)]),
    };
    appdata.syncData({
      'settings': {
        'tabCurrentSession': {
          'version': 1,
          'isDualPane': true,
          'leftPane': pane('left', [entry('dup', 999)]),
          'rightPane': pane('right', [entry('dup', 999), entry('new', 999)]),
        },
      },
      'searchHistory': <String>[],
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final s = appdata.settings['tabCurrentSession'] as Map;
    expect(((s['leftPane'] as Map)['tabs'] as List)[0]['lastActivatedAt'],
        111);
    expect(((s['rightPane'] as Map)['tabs'] as List)[0]['lastActivatedAt'],
        222);
    expect((((s['rightPane'] as Map)['tabs'] as List)[1] as Map)
        .containsKey('lastActivatedAt'), isFalse);
  });

  test('scope: same tab id in different workspace records/historyRight',
      () async {
    appdata.settings['workspaceHistoryLeft'] = [
      wsRecord('w1', 'left', [entry('dup', 111)]),
      wsRecord('w2', 'left', [entry('dup', 222)]),
    ];
    appdata.settings['workspaceHistoryRight'] = [
      wsRecord('w3', 'right', [entry('dup', 333)]),
    ];
    appdata.settings['workspaceBookmarks'] = [
      {
        ...wsRecord('bm1', 'left', [entry('dup', 444)]),
        'name': 'bm',
        'createdAt': 1,
        'updatedAt': 1,
      },
      {
        ...wsRecord('bm2', 'left', [entry('dup', null)]),
        'name': 'bm2',
        'createdAt': 1,
        'updatedAt': 1,
      },
    ];
    Map<String, dynamic> remote() => {
          'settings': {
            'workspaceHistoryLeft': [
              wsRecord('w1', 'left', [entry('dup', 999)]),
              wsRecord('w2', 'left', [entry('dup', 999)]),
            ],
            'workspaceHistoryRight': [
              wsRecord('w3', 'right', [entry('dup', 999)]),
            ],
            'workspaceBookmarks': [
              wsRecord('bm1', 'left', [entry('dup', 999)]),
              wsRecord('bm2', 'left', [entry('dup', 999)]),
            ],
          },
          'searchHistory': <String>[],
        };
    appdata.syncData(remote());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    int at(String key, int i) =>
        ((((appdata.settings[key] as List)[i] as Map)['paneSession']
                as Map)['tabs'] as List)[0]['lastActivatedAt'] as int;
    expect(at('workspaceHistoryLeft', 0), 111);
    expect(at('workspaceHistoryLeft', 1), 222);
    expect(at('workspaceHistoryRight', 0), 333);
    expect(at('workspaceBookmarks', 0), 444);
    final bm2 = ((((appdata.settings['workspaceBookmarks'] as List)[1]
            as Map)['paneSession'] as Map)['tabs'] as List)[0] as Map;
    expect(bm2.containsKey('lastActivatedAt'), isFalse); // local null
    appdata.syncData(remote()); // idempotent
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(at('workspaceHistoryLeft', 1), 222);
  });

  test('scope: id and stray tabId never cross-match', () async {
    // Real structures have no tabId field; defensive boundary test.
    appdata.settings['tabClosedHistoryRecords'] = [
      {...entry('x', 111), 'tabId': 'y'},
      entry('y', 222),
    ];
    appdata.syncData({
      'settings': {
        'tabClosedHistoryRecords': [
          {...entry('x', 999), 'tabId': 'y'},
          entry('y', 999),
          {'tabId': 'x', 'intent': {'type': 'search', 'title': 'z'},
           'lastActivatedAt': 999},
        ],
      },
      'searchHistory': <String>[],
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final list = appdata.settings['tabClosedHistoryRecords'] as List;
    expect(list[0]['lastActivatedAt'], 111);
    expect(list[1]['lastActivatedAt'], 222);
    expect((list[2] as Map).containsKey('lastActivatedAt'), isFalse);
  });

  test('real TabClosedRecord.toJson round-trips through sync', () async {
    final record = TabClosedRecord(
      id: 'closed-1',
      intent: TabIntent(type: 'search', title: 'q'),
      targetPane: 'left',
      lastActivatedAt: 4242,
    );
    final json = record.toJson();
    expect(json['intent'], isA<Map>()); // intent at top level
    appdata.settings['tabClosedHistoryRecords'] = [
      jsonDecode(jsonEncode(json))
    ];
    expect(jsonEncode(appdata.buildSyncJson()).contains('lastActivatedAt'),
        isFalse);
    appdata.syncData({
      'settings': {
        'tabClosedHistoryRecords': [
          {...jsonDecode(jsonEncode(record.toJson())) as Map<String, dynamic>, 'lastActivatedAt': 999},
        ],
      },
      'searchHistory': <String>[],
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final restored = TabClosedRecord.fromJson(Map<String, dynamic>.from(
        (appdata.settings['tabClosedHistoryRecords'] as List)[0] as Map));
    expect(restored.lastActivatedAt, 4242);
  });

  test('disableSyncFields key is not rewritten by backfill', () async {
    appdata.settings['disableSyncFields'] = 'tabCurrentSession';
    appdata.settings['tabCurrentSession'] = {
      'version': 1,
      'isDualPane': true,
      'leftPane': pane('left', [entry('dup', 111)]),
      'rightPane': pane('right', [entry('dup', 222)]),
    };
    final before = jsonEncode(appdata.settings['tabCurrentSession']);
    appdata.syncData({
      'settings': {
        'tabCurrentSession': {
          'version': 1,
          'isDualPane': true,
          'leftPane': pane('left', [entry('dup', 999)]),
          'rightPane': pane('right', [entry('dup', 999)]),
        },
      },
      'searchHistory': <String>[],
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(jsonEncode(appdata.settings['tabCurrentSession']), before);
    appdata.settings['disableSyncFields'] = '';
  });
}
