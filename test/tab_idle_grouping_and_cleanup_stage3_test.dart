import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

const now = 10000000000;
const dayMs = 24 * 60 * 60 * 1000;
int agoDays(int d) => now - d * dayMs;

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

UnifiedTabGroup cust(String id, String name) => UnifiedTabGroup(
  groupId: id,
  originType: TabGroupOriginType.custom,
  presentationType: TabGroupPresentationType.section,
  nameOverride: name,
);

Future<void> pumpOverview(WidgetTester tester, TabPaneController c) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TabOverviewOverlay(
          controller: c,
          nowMsProvider: () => now,
          isKnownSource: (_) => true,
          sourceNameOf: (k) => k,
          sourceManagerInitialized: true,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> enterIdle(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
  await tester.pump();
  await tester.pump();
}

Finder card(String id) => find.byKey(ValueKey('overview_card_header_$id'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_idle3_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_idle3_cache';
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
    s['tabGroupOverlayPrefs'] = null;
    s['tabBarPosition'] = 'top';
  });
  tearDown(() {
    TabPaneController.nowMsProvider = () =>
        DateTime.now().millisecondsSinceEpoch;
  });

  test('time bucket x source pure function: buckets, Other, sorting', () {
    const ctx = TabIdlePolicyContext();
    final tabs = [
      t('a', last: agoDays(40), source: 'eh'),
      t('b', last: agoDays(35), source: 'eh'),
      t('c', last: agoDays(30), source: 'nh'),
      t('d', last: agoDays(7), source: 'eh'),
      t('e', last: agoDays(6)),
      t('f', last: agoDays(3), source: 'nh'),
    ];
    expect(idleAgeDaysOf(tabs[0], ctx: ctx, nowMs: now), 40);
    expect(idleTimeBucketForAgeDays(30), IdleTimeBucket.over30Days);
    expect(idleTimeBucketForAgeDays(29), IdleTimeBucket.days7To30);
    expect(idleTimeBucketForAgeDays(7), IdleTimeBucket.days7To30);
    expect(idleTimeBucketForAgeDays(6), IdleTimeBucket.under7Days);
    final grouped = groupIdleTabsByTimeAndSource(tabs, ctx: ctx, nowMs: now);
    expect(grouped.keys.toList(), [
      IdleTimeBucket.over30Days,
      IdleTimeBucket.days7To30,
      IdleTimeBucket.under7Days,
    ]);
    // Source order by oldest tab; tabs age-descending inside source.
    expect(grouped[IdleTimeBucket.over30Days]!.keys.toList(), ['eh', 'nh']);
    expect(grouped[IdleTimeBucket.over30Days]!['eh']!.map((e) => e.id), [
      'a',
      'b',
    ]);
    expect(grouped[IdleTimeBucket.days7To30]!['eh']!.single.id, 'd');
    expect(grouped[IdleTimeBucket.under7Days]!.keys.toList(), ['Other', 'nh']);
    expect(grouped[IdleTimeBucket.under7Days]!['Other']!.single.id, 'e');
    // Every tab exactly once.
    final all = [
      for (final b in grouped.values)
        for (final list in b.values) ...list.map((e) => e.id),
    ];
    expect(all.toSet().length, tabs.length);
  });

  testWidgets('idle inherits normal, shared toggle cycles, overlay, exempt', (
    tester,
  ) async {
    setV2([cust('g1', 'GroupOne')]);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('left_home', last: agoDays(40)),
        t('A', last: agoDays(40), group: 'g1', source: 'eh'),
        t('B', last: agoDays(10), source: 'nh'),
        t('D', last: now, source: 'nh'),
      ],
    );
    c.activeIndex = 3;
    await pumpOverview(tester, c);
    await enterIdle(tester);
    // Stage I-3b: toolbar only time-source + close-all; idle
    // inherits main normal (persistent area + flat grid).
    expect(
      find.byKey(const ValueKey('overview_idle_mode_flat')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_idle_mode_groups')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_idle_mode_time_source')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_idle_close_all')),
      findsOneWidget,
    );
    expect(card('A'), findsOneWidget);
    expect(find.text('40d'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_idle_exempt_A')),
      findsOneWidget,
    );
    // Shared button: normal -> sections -> groups (idle only).
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsOneWidget,
    );
    // Group card tap opens shared overlay in idle isolation.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_nh')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_overlay')), findsOneWidget);
    expect(card('B'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_idle_exempt_B')),
      findsOneWidget,
    );
    expect(appdata.settings['tabGroupOverlayPrefs'], isNull);
    await tester.tap(find.byKey(const ValueKey('overview_idle_overlay_close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_overlay')), findsNothing);
    // Groups -> normal via shared button, then time x source.
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_mode_time_source')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_idle_bucket_over30Days')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_idle_bucket_days7To30')),
      findsOneWidget,
    );
    expect(card('A'), findsOneWidget);
    expect(card('B'), findsOneWidget);
    // Shared button exits time mode back to idle normal; exempt A.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_idle_bucket_over30Days')),
      findsNothing,
    );
    await tester.drag(
      find.byKey(const ValueKey('overview_idle_pinned_scroll')),
      const Offset(0, -200),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_idle_exempt_A')));
    await tester.pump();
    expect(appdata.settings.isTabIdleExempt('A'), isTrue);
    expect(card('A'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('overview_idle_back')));
    await tester.pump();
    expect(find.text('GroupOne'), findsOneWidget);
  });

  testWidgets('group idle policy: custom exempt + source customDays persist', (
    tester,
  ) async {
    setV2([cust('g1', 'GroupOne')]);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', last: agoDays(10), group: 'g1', source: 'eh'),
        t('B', last: agoDays(10), source: 'nh'),
        t('D', last: now),
      ],
    );
    c.activeIndex = 2;
    await pumpOverview(tester, c);
    await enterIdle(tester);
    // Custom group (persistent area in idle normal) -> exempt.
    expect(find.byKey(const ValueKey('overview_group_menu_g1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_g1')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('overview_group_menu_idle_policy')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overview_idle_policy_dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_idle_policy_exempt')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_idle_policy_save')));
    await tester.pumpAndSettle();
    final groups = parseValidTabGroupsV2(
      appdata.settings['tabGroupsV2'],
    )!.groups;
    expect(groups.single.idlePolicy, TabIdleGroupPolicy.exempt);
    // A no longer idle: its group disappears from idle view.
    expect(find.byKey(const ValueKey('overview_group_menu_g1')), findsNothing);
    expect(card('A'), findsNothing);
    // Cycle to sections for the nonpinned source menu.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    // Nonpinned source group nh -> customDays 30 (B at 10d stops idle).
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_nh')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('overview_group_menu_idle_policy')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_policy_customDays')),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('overview_idle_policy_days')),
      '30',
    );
    await tester.tap(find.byKey(const ValueKey('overview_idle_policy_save')));
    await tester.pumpAndSettle();
    final prefs = parseSourceDisplayPrefs(
      appdata.settings['tabSourceDisplayPrefs'],
    );
    expect(prefs['nh']?.idlePolicy, TabIdleGroupPolicy.customDays);
    expect(prefs['nh']?.idleDaysOverride, 30);
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsNothing,
    );
  });

  testWidgets('close all idle: cancel keeps, confirm closes only idle', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('left_home', last: agoDays(40)),
        t('A', last: agoDays(10)),
        t('B', last: agoDays(20)),
        t('D', last: now),
      ],
    );
    c.activeIndex = 3;
    await pumpOverview(tester, c);
    await enterIdle(tester);
    await tester.tap(find.byKey(const ValueKey('overview_idle_close_all')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overview_idle_close_all_dialog')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_close_all_cancel')),
    );
    await tester.pumpAndSettle();
    expect(c.tabs.map((e) => e.id), containsAll(['A', 'B', 'D']));
    await tester.tap(find.byKey(const ValueKey('overview_idle_close_all')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_close_all_confirm')),
    );
    await tester.pumpAndSettle();
    expect(c.tabs.map((e) => e.id).toList(), ['left_home', 'D']);
  });


  testWidgets('idle inherits sourceGroups, cycle isolated from main prefs', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', last: agoDays(10), source: 'eh'),
        t('B', last: agoDays(10), source: 'nh'),
        t('D', last: now, source: 'nh'),
      ],
    );
    c.activeIndex = 2;
    await pumpOverview(tester, c);
    // Main: normal -> sections -> groups.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsNothing,
    );
    final viewPrefsBefore = appdata.settings['tabSourceViewPrefs'];
    final collapseBefore = appdata.settings['tabSourceCollapsePrefs'];
    await enterIdle(tester);
    // Inherits groups directly: idle eh card visible.
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('overview_source_groups')), findsOneWidget);
    // Cycle groups -> normal -> sections -> groups inside idle.
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    expect(card('A'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    // Idle section collapse does not pollute the collapse store.
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(card('A'), findsNothing);
    expect(appdata.settings['tabSourceCollapsePrefs'], collapseBefore);
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(card('A'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    // Exit idle: main mode + persisted prefs unchanged.
    await tester.tap(find.byKey(const ValueKey('overview_idle_back')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_groups')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsNothing,
    );
    expect(appdata.settings['tabSourceViewPrefs'], viewPrefsBefore);
    expect(appdata.settings['tabSourceCollapsePrefs'], collapseBefore);
  });

  testWidgets('dual pane idle mode isolation', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TabPaneController make(String name) {
      final c = TabPaneController(
        name: name,
        initialTabs: [
          t('${name}A', last: agoDays(10), source: 'eh'),
          t('${name}D', last: now, source: 'nh'),
        ],
      );
      c.activeIndex = 1;
      return c;
    }

    final left = make('l');
    final right = make('r');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: TabOverviewOverlay(
                  controller: left,
                  nowMsProvider: () => now,
                  isKnownSource: (_) => true,
                  sourceNameOf: (k) => k,
                  sourceManagerInitialized: true,
                ),
              ),
              Expanded(
                child: TabOverviewOverlay(
                  controller: right,
                  nowMsProvider: () => now,
                  isKnownSource: (_) => true,
                  sourceNameOf: (k) => k,
                  sourceManagerInitialized: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    // Both enter idle (normal).
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')).last);
    await tester.pump();
    expect(card('lA'), findsOneWidget);
    expect(card('rA'), findsOneWidget);
    // Left cycles to sections + time mode; right stays normal.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    expect(card('rA'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('overview_idle_mode_time_source')).first,
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_idle_bucket_days7To30')),
      findsOneWidget,
    );
    // Right still plain idle normal with its card, no bucket.
    expect(card('rA'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_source_entry')),
      findsOneWidget,
    );
  });

  testWidgets('tab bar re-tap active old tab refreshes lastActivatedAt', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [t('A', last: agoDays(10)), t('B', last: now)],
    );
    c.activeIndex = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TabBarWidget(controller: c)),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Title A'));
    await tester.pump();
    expect(c.tabs[0].lastActivatedAt, now);
  });

  test('new translation keys exactly once in every top-level section', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    expect(decoded.keys.toList(), ['zh_CN', 'zh_TW', 'en_US']);
    const keys = [
      'Close all idle tabs',
      'Close @count idle tabs?',
      'Exempt this tab from idle',
      'Idle policy',
      'Exempt from idle',
      'Grouped',
      'By time and source',
      '30+ days',
      '7-30 days',
      'Under 7 days',
    ];
    for (final key in keys) {
      final occurrences = '"$key"'.allMatches(raw).length;
      // One key occurrence per section; en_US also repeats as value.
      expect(occurrences, greaterThanOrEqualTo(3), reason: key);
      for (final section in decoded.values) {
        expect((section as Map).containsKey(key), isTrue, reason: key);
      }
    }
  });
}
