import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

const now = 10000000000;
const day = 24 * 60 * 60 * 1000;
TabItem t(String id, {int? last, String? group}) => TabItem(
      id: id,
      title: 'Title $id',
      intent: TabIntent(type: 'search', title: 'Title $id'),
      lastActivatedAt: last,
      groupId: group,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  setUpAll(() async {
    AppTranslation.translations = {};
    tempDir = await Directory.systemTemp.createTemp('idle_threshold_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });
  setUp(() {
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['tabIdleThresholdDays'] = 3;
  });

  test('write normalization stores clamped/default value', () {
    expect(appdata.settings.tabIdleThresholdDays, 3);
    appdata.settings['tabIdleThresholdDays'] = 1;
    expect(appdata.settings.toJson()['tabIdleThresholdDays'], 1);
    appdata.settings['tabIdleThresholdDays'] = 365;
    expect(appdata.settings.toJson()['tabIdleThresholdDays'], 365);
    appdata.settings['tabIdleThresholdDays'] = 400;
    expect(appdata.settings.tabIdleThresholdDays, 365);
    expect(appdata.settings.toJson()['tabIdleThresholdDays'], 365);
    for (final bad in [null, 0, -1, 1.5, 3.0, '3', true]) {
      appdata.settings['tabIdleThresholdDays'] = 7;
      appdata.settings['tabIdleThresholdDays'] = bad;
      expect(appdata.settings.tabIdleThresholdDays, 3, reason: '$bad');
      expect(appdata.settings.toJson()['tabIdleThresholdDays'], 3);
    }
    // getter defense via existing test access
    appdata.settings.setRawForTesting('tabIdleThresholdDays', 'bad');
    expect(appdata.settings.tabIdleThresholdDays, 3);
    expect(appdata.settings['tabIdleThresholdDays'], 3);
  });

  test('old json load normalization via applyFromJson', () {
    for (final (raw, expected) in [
      (400, 365),
      (0, 3),
      ('bad', 3),
      (1.5, 3),
      (7, 7),
    ]) {
      appdata.settings.applyFromJson({'tabIdleThresholdDays': raw});
      expect(appdata.settings.tabIdleThresholdDays, expected);
      expect(appdata.settings.toJson()['tabIdleThresholdDays'], expected);
    }
    appdata.settings['tabIdleThresholdDays'] = 7;
    appdata.settings.applyFromJson({'tabIdleThresholdDays': null});
    expect(appdata.settings.toJson()['tabIdleThresholdDays'], 3);
    appdata.settings.applyFromJson({});
    expect(appdata.settings.tabIdleThresholdDays, 3);
  });

  test('sync isolation three layers', () async {
    appdata.settings['tabIdleThresholdDays'] = 7;
    final sync = appdata.buildSyncJson();
    expect((sync['settings'] as Map).containsKey('tabIdleThresholdDays'),
        isFalse);
    expect(appdata.settings.tabIdleThresholdDays, 7);
    for (final remote in [
      {'settings': {'tabIdleThresholdDays': 99, 'disableSyncFields': ''}},
      {'settings': {'tabIdleThresholdDays': null, 'disableSyncFields': ''}},
      {'settings': {'disableSyncFields': ''}},
    ]) {
      appdata.syncData(remote);
      expect(appdata.settings.tabIdleThresholdDays, 7);
    }
    await appdata.saveData(false);
    final local = jsonDecode(
        await File('${tempDir.path}/appdata.json').readAsString());
    expect(local['settings']['tabIdleThresholdDays'], 7);
    final syncFile = jsonDecode(
        await File('${tempDir.path}/syncdata.json').readAsString());
    expect((syncFile['settings'] as Map)
        .containsKey('tabIdleThresholdDays'), isFalse);
    appdata.settings.applyFromJson(
        Map<String, dynamic>.from(local['settings'] as Map));
    expect(appdata.settings.tabIdleThresholdDays, 7);
  });

  test('pure threshold boundaries', () {
    for (final days in [1, 7]) {
      final ms = idleThresholdMsForDays(days);
      expect(isIdleTab(t('a', last: now - ms + 1),
          nowMs: now, thresholdMs: ms), isFalse);
      expect(isIdleTab(t('a', last: now - ms), nowMs: now, thresholdMs: ms),
          isTrue);
    }
    expect(isIdleTab(t('left_home', last: 1), nowMs: now), isFalse);
    expect(isIdleTab(t('a'), nowMs: now), isFalse);
    expect(idleThresholdMsForDays(0), day);
    expect(idleThresholdMsForDays(999), 365 * day);
  });

  testWidgets('open overview recalculates live', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = TabPaneController(name: 'l', initialTabs: [
      t('A', last: now - 2 * day, group: 'g1'),
      t('B', last: now - 5 * day),
      t('C', last: now),
    ]);
    c.activeIndex = 2;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: TabOverviewOverlay(controller: c, nowMsProvider: () => now)),
    ));
    await tester.pump();
    // 3d: only B idle; badge + subtitle on the resident idle card
    expect(find.text('Not opened for over 3 days'), findsOneWidget);
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '1');
    appdata.settings['tabIdleThresholdDays'] = 1;
    await tester.pump();
    expect(find.text('Not opened for over 1 days'), findsOneWidget);
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '2');
    // enter idle view: 2 cards
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_A')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_card_header_B')),
        findsOneWidget);
    appdata.settings['tabIdleThresholdDays'] = 3;
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
    expect(find.byKey(const ValueKey('overview_card_header_B')),
        findsOneWidget);
    appdata.settings['tabIdleThresholdDays'] = 7;
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_empty')), findsOneWidget);
    expect(find.textContaining('Idle tab threshold (days): 7'),
        findsOneWidget);
    appdata.settings['tabIdleThresholdDays'] = 1;
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_A')),
        findsOneWidget);
    expect(c.tabs.map((e) => e.id), ['A', 'B', 'C']);
    expect(c.tabs[0].groupId, 'g1');
    expect(c.tabs[0].lastActivatedAt, now - 2 * day);
  });

  testWidgets('resident entry badge updates when threshold lowered',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Stage I-1: active tab is exempt; A must not be the active tab.
    final c = TabPaneController(
        name: 'l',
        initialTabs: [t('A', last: now - 2 * day), t('B', last: now)]);
    c.activeIndex = 1;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: TabOverviewOverlay(controller: c, nowMsProvider: () => now)),
    ));
    await tester.pump();
    // Entry is resident even at 0 idle.
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '0');
    appdata.settings['tabIdleThresholdDays'] = 1;
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
    expect(find.text('Not opened for over 1 days'), findsOneWidget);
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '1');
  });
  testWidgets('threshold dialog valid input saves to disk', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: TabIdleThresholdSettingTile()),
    ));
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tab_idle_threshold_tile')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('tab_idle_threshold_input')), '14');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(appdata.settings.tabIdleThresholdDays, 14);
    expect(find.text('14'), findsOneWidget);
    // Let the dialog-triggered saveData() IO land: interleave pumps
    // (flush fake-zone callbacks) with real-async file reads.
    var saved = false;
    for (var i = 0; i < 50 && !saved; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final f = File('${tempDir.path}/appdata.json');
        if (await f.exists()) {
          try {
            final j = jsonDecode(await f.readAsString());
            saved = j['settings']?['tabIdleThresholdDays'] == 14;
          } on FormatException {
            // still being written
          }
        }
      });
    }
    expect(saved, isTrue);
    await tester.runAsync(() async {
      final sync = await File('${tempDir.path}/syncdata.json').readAsString();
      expect(sync.contains('tabIdleThresholdDays'), isFalse);
    });
  });

  testWidgets('threshold dialog rejects invalid input', (tester) async {
    for (final bad in ['0x10', '+3', '0', '400', '1.5', 'abc', '']) {
      appdata.settings['tabIdleThresholdDays'] = 3;
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: TabIdleThresholdSettingTile()),
      ));
      await tester.tap(find.byKey(const ValueKey('tab_idle_threshold_tile')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('tab_idle_threshold_input')), bad);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget, reason: bad);
      expect(
          find.byKey(const ValueKey('tab_idle_threshold_input')),
          findsOneWidget);
      expect(find.textContaining('1 to 365'), findsOneWidget, reason: bad);
      expect(appdata.settings.tabIdleThresholdDays, 3, reason: bad);
      expect(appdata.settings.toJson()['tabIdleThresholdDays'], 3);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('threshold dialog cancel keeps value', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: TabIdleThresholdSettingTile()),
    ));
    await tester.tap(find.byKey(const ValueKey('tab_idle_threshold_tile')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('tab_idle_threshold_input')), '14');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(appdata.settings.tabIdleThresholdDays, 3);
  });

}
