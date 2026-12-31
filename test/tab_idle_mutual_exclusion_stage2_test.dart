import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_bar_position.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

const now = 10000000000;
int idleAt() => now - idleTabThresholdMs;

TabItem t(String id, {int? last, String? group, String? source}) => TabItem(
  id: id,
  title: 'Title $id',
  intent: TabIntent(type: 'search', title: 'Title $id', sourceKey: source),
  lastActivatedAt: last,
  groupId: group,
);

void setV2(List<UnifiedTabGroup> groups) {
  appdata.settings['tabGroupsV2'] = buildTabGroupsV2FromLegacy(
    oldTabGroups: const [],
    oldPinnedSources: null,
    completedAtMs: 1,
  ).withGroups(groups).toJson();
}

UnifiedTabGroup cust(String id, String name, TabGroupPresentationType form) =>
    UnifiedTabGroup(
      groupId: id,
      originType: TabGroupOriginType.custom,
      presentationType: form,
      nameOverride: name,
    );

UnifiedTabGroup pin(String key, TabGroupPresentationType form) =>
    UnifiedTabGroup(
      groupId: UnifiedTabGroup.pinnedGroupId(key),
      originType: TabGroupOriginType.autoSource,
      presentationType: form,
      isPinned: true,
      sourceKey: key,
    );

Future<void> pumpOverview(WidgetTester tester, TabPaneController c) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TabOverviewOverlay(controller: c, nowMsProvider: () => now),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Finder card(String id) => find.byKey(ValueKey('overview_card_header_$id'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_idle2_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_idle2_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });
  setUp(() {
    TabPaneController.nowMsProvider = () => now;
    final s = appdata.settings;
    s['tabIdleEnabled'] = true;
    s['tabBarHideIdleTabs'] = true;
    s['tabIdleApplyToAutoGroups'] = true;
    s['tabIdleApplyToCustomGroups'] = true;
    s['tabIdleThresholdDays'] = 3;
    s['tabIdleExemptTabIds'] = <String>[];
    s['tabIdleNullBaselinePrefs'] = <String, dynamic>{};
    s['tabGroupsV2'] = null;
    s['tabPinnedSources'] = null;
    s['tabSourceDisplayPrefs'] = null;
    s['tabBarPosition'] = 'top';
  });
  tearDown(() {
    TabPaneController.nowMsProvider = () =>
        DateTime.now().millisecondsSinceEpoch;
    appdata.settings['tabBarPosition'] = 'top';
  });

  testWidgets('normal/sections/groups/overlay strictly exclude idle', (
    tester,
  ) async {
    setV2([cust('g1', 'GroupOne', TabGroupPresentationType.cardGroup)]);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('left_home', last: idleAt()),
        t('A', last: idleAt(), group: 'g1', source: 'eh'),
        t('B', last: now, group: 'g1', source: 'eh'),
        t('C', last: idleAt(), source: 'nh'),
        t('D', last: now, source: 'nh'),
      ],
    );
    c.activeIndex = 4;
    await pumpOverview(tester, c);
    // normal: idle A/C gone, home/active/group member B visible.
    expect(card('A'), findsNothing);
    expect(card('C'), findsNothing);
    // B lives inside the cardGroup: group card shown, member not flat.
    expect(
      find.byKey(const ValueKey('overview_source_group_g1')),
      findsOneWidget,
    );
    expect(card('D'), findsOneWidget);
    // sections
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(card('A'), findsNothing);
    expect(card('C'), findsNothing);
    expect(card('D'), findsOneWidget);
    // groups: open eh group overlay, idle member absent inside.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(card('A'), findsNothing);
    expect(card('C'), findsNothing);
    final groupCard = find.byKey(
      const ValueKey('overview_source_group_g1'),
    );
    expect(groupCard, findsOneWidget);
    await tester.tap(groupCard);
    await tester.pump();
    await tester.pump();
    expect(card('A'), findsNothing);
    expect(card('B'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    // Idle view contains exactly the idle set.
    final idleEntry = find.byKey(const ValueKey('overview_idle_entry'));
    expect(idleEntry, findsOneWidget);
    await tester.tap(idleEntry);
    await tester.pump();
    // Stage I-3b: idle inherits main groups mode; cycle to normal
    // inside idle (shared button) to see flat idle cards.
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    // A is inside the idle cardGroup; C is flat. Open idle overlay.
    expect(
      find.byKey(const ValueKey('overview_source_group_g1')),
      findsOneWidget,
    );
    expect(card('C'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    expect(card('A'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_overlay_close')),
    );
    await tester.pump();
    expect(card('B'), findsNothing);
    expect(card('D'), findsNothing);
  });

  testWidgets('all-idle custom/pinned hidden, true empty kept, recovery', (
    tester,
  ) async {
    setV2([
      cust('gIdle', 'IdleGroup', TabGroupPresentationType.section),
      cust('gEmpty', 'EmptyGroup', TabGroupPresentationType.section),
      pin('eh', TabGroupPresentationType.section),
    ]);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', last: idleAt(), group: 'gIdle'),
        t('E', last: idleAt(), source: 'eh'),
        t('B', last: now),
      ],
    );
    c.activeIndex = 2;
    c.isOverviewOpen = true;
    await pumpOverview(tester, c);
    expect(find.text('IdleGroup'), findsNothing);
    expect(find.text('EmptyGroup'), findsOneWidget);
    expect(card('A'), findsNothing);
    expect(card('E'), findsNothing);
    expect(card('B'), findsOneWidget);
    // Recover A from idle view: returns to its group in normal view.
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    expect(card('A'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('overview_idle_pinned_scroll')),
      const Offset(0, -200),
    );
    await tester.pump();
    await tester.tap(card('A'));
    await tester.pump();
    await tester.pump();
    expect(c.activeTab?.id, 'A');
    expect(c.tabs.first.groupId, 'gIdle');
    expect(find.text('IdleGroup'), findsOneWidget);
    expect(card('A'), findsOneWidget);
  });

  Future<TabPaneController> pumpBar(
    WidgetTester tester,
    String position,
  ) async {
    appdata.settings['tabBarPosition'] = position;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = TabPaneController(
      name: 'p',
      initialTabs: [
        t('left_home', last: idleAt()),
        t('idle1', last: idleAt()),
        t('mid', last: now),
        t('idle2', last: idleAt()),
        t('last', last: now),
      ],
    );
    c.activeIndex = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: TabBarWidget(
              controller: c,
              position: parseTabBarPosition(position),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return c;
  }

  for (final pos in ['top', 'left']) {
    testWidgets('tab bar $pos hides idle, id-mapped click/close', (
      tester,
    ) async {
      final c = await pumpBar(tester, pos);
      expect(find.text('Title left_home'), findsOneWidget);
      expect(find.text('Title idle1'), findsNothing);
      expect(find.text('Title idle2'), findsNothing);
      expect(find.text('Title mid'), findsOneWidget);
      expect(find.text('Title last'), findsOneWidget);
      // Click visible last (real index 4, visible index 2).
      await tester.tap(find.text('Title last'));
      await tester.pump();
      expect(c.activeTab?.id, 'last');
      expect(c.activeIndex, 4);
      // Close mid via its close icon (real index 2).
      final closeIcons = find.byIcon(Icons.close);
      // visible order: home, mid, last -> mid is second close icon.
      await tester.tap(closeIcons.at(1));
      await tester.pump();
      expect(c.tabs.map((e) => e.id), [
        'left_home',
        'idle1',
        'idle2',
        'last',
      ]);
      // Switch off hiding: all return.
      appdata.settings['tabBarHideIdleTabs'] = false;
      await tester.pump();
      expect(find.text('Title idle1'), findsOneWidget);
      expect(find.text('Title idle2'), findsOneWidget);
      // Master off also shows all even if hide flag on.
      appdata.settings['tabBarHideIdleTabs'] = true;
      appdata.settings['tabIdleEnabled'] = false;
      await tester.pump();
      expect(find.text('Title idle1'), findsOneWidget);
    });
  }

  testWidgets('many idle: active cardGroup auto overlay still opens', (
    tester,
  ) async {
    setV2([cust('g1', 'GroupOne', TabGroupPresentationType.cardGroup)]);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        for (var i = 0; i < 30; i++) t('idle$i', last: idleAt()),
        t('A', last: idleAt(), group: 'g1'),
        t('B', last: now, group: 'g1'),
      ],
    );
    c.activeIndex = c.tabs.length - 1;
    await pumpOverview(tester, c);
    await tester.pump();
    // Auto-opened overlay shows active B, not idle A/idleN.
    expect(card('B'), findsOneWidget);
    expect(card('A'), findsNothing);
    expect(card('idle0'), findsNothing);
  });

  test('selectTab same-index refreshActivation notifies', () {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [t('A', last: idleAt()), t('B', last: now)],
    );
    c.activeIndex = 0;
    var notified = 0;
    c.addListener(() => notified++);
    c.selectTab(0);
    expect(c.tabs[0].lastActivatedAt, idleAt());
    c.selectTab(0, refreshActivation: true);
    expect(c.tabs[0].lastActivatedAt, now);
    expect(notified, greaterThan(0));
  });
}
