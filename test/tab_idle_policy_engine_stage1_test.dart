import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

const now = 10000000000;
const day = 24 * 60 * 60 * 1000;

TabItem t(
  String id, {
  int? last,
  String? group,
  String? source,
}) => TabItem(
  id: id,
  title: 'Title $id',
  intent: TabIntent(type: 'search', title: 'Title $id', sourceKey: source),
  lastActivatedAt: last,
  groupId: group,
);

Future<void> pumpOverview(
  WidgetTester tester,
  TabPaneController c, {
  TabPaneController? c2,
  required int Function() nowMs,
}) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            Expanded(
              child: TabOverviewOverlay(controller: c, nowMsProvider: nowMs),
            ),
            if (c2 != null)
              Expanded(
                child: TabOverviewOverlay(controller: c2, nowMsProvider: nowMs),
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    AppTranslation.translations = {};
    tempDir = await Directory.systemTemp.createTemp('idle_policy_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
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
    s['disableSyncFields'] = '';
  });
  tearDown(() {
    TabPaneController.nowMsProvider =
        () => DateTime.now().millisecondsSinceEpoch;
  });

  group('engine priority', () {
    test('disabled, right_home, active, per-tab exempt', () {
      final old = now - 30 * day;
      expect(
        resolveTabIdleThresholdDays(
          t('a', last: old),
          ctx: const TabIdlePolicyContext(enabled: false),
        ),
        isNull,
      );
      expect(
        isTabIdleWithPolicy(
          t('a', last: old),
          ctx: const TabIdlePolicyContext(enabled: false),
          nowMs: now,
        ),
        isFalse,
      );
      expect(
        resolveTabIdleThresholdDays(
          t('right_home', last: old),
          ctx: const TabIdlePolicyContext(),
        ),
        isNull,
      );
      // Each pane exempts only its own active tab.
      const left = TabIdlePolicyContext(activeTabId: 'a');
      const right = TabIdlePolicyContext(activeTabId: 'x');
      expect(resolveTabIdleThresholdDays(t('a', last: old), ctx: left), isNull);
      expect(resolveTabIdleThresholdDays(t('a', last: old), ctx: right), 3);
      expect(
        resolveTabIdleThresholdDays(
          t('b', last: old),
          ctx: const TabIdlePolicyContext(exemptTabIds: {'b'}),
        ),
        isNull,
      );
    });

    test('custom/auto group switches and policy overrides', () {
      final custom = UnifiedTabGroup(
        groupId: 'g1',
        originType: TabGroupOriginType.custom,
        idlePolicy: TabIdleGroupPolicy.customDays,
        idleDaysOverride: 7,
      );
      final pinned = UnifiedTabGroup(
        groupId: 'src:eh',
        originType: TabGroupOriginType.autoSource,
        isPinned: true,
        sourceKey: 'eh',
        idlePolicy: TabIdleGroupPolicy.exempt,
      );
      final ctx = TabIdlePolicyContext(groups: [custom, pinned]);
      expect(
        resolveTabIdleThresholdDays(t('a', group: 'g1'), ctx: ctx),
        7,
      );
      expect(
        resolveTabIdleThresholdDays(
          t('a', group: 'g1'),
          ctx: TabIdlePolicyContext(
            groups: [custom],
            applyToCustomGroups: false,
          ),
        ),
        isNull,
      );
      expect(
        resolveTabIdleThresholdDays(t('b', source: 'eh'), ctx: ctx),
        isNull,
      );
      expect(
        resolveTabIdleThresholdDays(
          t('b', source: 'jm'),
          ctx: const TabIdlePolicyContext(
            applyToAutoGroups: false,
            displayPrefs: {
              'jm': SourceDisplayPrefs(
                idlePolicy: TabIdleGroupPolicy.customDays,
                idleDaysOverride: 1,
              ),
            },
          ),
        ),
        isNull,
      );
      // Display prefs customDays when auto applies.
      expect(
        resolveTabIdleThresholdDays(
          t('b', source: 'jm'),
          ctx: const TabIdlePolicyContext(
            displayPrefs: {
              'jm': SourceDisplayPrefs(
                idlePolicy: TabIdleGroupPolicy.customDays,
                idleDaysOverride: 1,
              ),
            },
          ),
        ),
        1,
      );
      // customDays without valid override falls back to default.
      expect(
        resolveTabIdleThresholdDays(
          t('a', group: 'g2'),
          ctx: TabIdlePolicyContext(
            groups: [
              UnifiedTabGroup(
                groupId: 'g2',
                originType: TabGroupOriginType.custom,
                idlePolicy: TabIdleGroupPolicy.customDays,
                idleDaysOverride: 999,
              ),
            ],
          ),
        ),
        3,
      );
    });

    test('group model json round-trip, invalid, old V2 compat', () {
      final g = UnifiedTabGroup(
        groupId: 'g1',
        originType: TabGroupOriginType.custom,
        sortOrder: 10,
        idlePolicy: TabIdleGroupPolicy.customDays,
        idleDaysOverride: 14,
      );
      final back = UnifiedTabGroup.tryFromJson(g.toJson());
      expect(back, g);
      expect(back.hashCode, g.hashCode);
      expect(
        g.copyWith(idlePolicy: TabIdleGroupPolicy.exempt).idlePolicy,
        TabIdleGroupPolicy.exempt,
      );
      expect(g.copyWith(clearIdlePolicy: true).idlePolicy, isNull);
      final bad = UnifiedTabGroup.tryFromJson({
        ...g.toJson(),
        'idlePolicy': 'bogus',
        'idleDaysOverride': 0,
      });
      expect(bad!.idlePolicy, isNull);
      expect(bad.idleDaysOverride, isNull);

      final prefs = SourceDisplayPrefs(
        displayName: 'EH',
        idlePolicy: TabIdleGroupPolicy.exempt,
        idleDaysOverride: 5,
      );
      expect(SourceDisplayPrefs.fromJson(prefs.toJson()), prefs);
      expect(prefs.copyWith(clearIdleDaysOverride: true).idleDaysOverride,
          isNull);

      // Old V2 JSON (no idle keys) still validates; digest inputs for
      // groups without idle policy are byte-identical to before.
      final built = buildTabGroupsV2FromLegacy(
        oldTabGroups: [
          {'id': 'g1', 'name': 'G', 'sortOrder': 1, 'createdAt': 2},
        ],
        oldPinnedSources: {
          'version': 1,
          'keys': ['eh'],
        },
        completedAtMs: 123,
      );
      final parsed = parseValidTabGroupsV2(built.toJson());
      expect(parsed, isNotNull);
      expect(parsed!.groups.every((e) => e.idlePolicy == null), isTrue);
      expect(
        built.groups.first.toJson().containsKey('idlePolicy'),
        isFalse,
      );
    });

    test('null baseline eligibility', () {
      const ctx = TabIdlePolicyContext(
        nullBaselineByTabId: {'a': now - 3 * day, 'b': now},
      );
      expect(isTabIdleWithPolicy(t('a'), ctx: ctx, nowMs: now), isTrue);
      expect(isTabIdleWithPolicy(t('b'), ctx: ctx, nowMs: now), isFalse);
      expect(
        untimestampedEligibleTabsOf([t('a'), t('b'), t('c', last: now)],
                ctx: ctx, nowMs: now)
            .map((e) => e.id),
        ['b'],
      );
    });
  });

  group('appdata keys + sync isolation', () {
    test('defaults, normalization, helpers, applyFromJson fallback', () {
      final s = appdata.settings;
      expect(s.tabIdleEnabled, isTrue);
      s['tabIdleEnabled'] = 'bad';
      expect(s.tabIdleEnabled, isTrue);
      s['tabIdleExemptTabIds'] = [' a ', 'a', '', 3, 'b'];
      expect(s.tabIdleExemptTabIds, ['a', 'b']);
      s.setTabIdleExempt('c', true);
      s.setTabIdleExempt('a', false);
      expect(s.tabIdleExemptTabIds, ['b', 'c']);
      s['tabIdleNullBaselinePrefs'] = {
        'desk:d|left': {'a': 100, 'b': 0, 'c': -1, 'd': 'x'},
        'bad': 3,
      };
      expect(s.tabIdleNullBaselineForScope('desk:d|left'), {'a': 100});
      s.setTabIdleNullBaselineForScope('desk:d|left', {});
      expect(s.tabIdleNullBaselinePrefs, isEmpty);

      s['tabIdleEnabled'] = false;
      s.applyFromJson({});
      expect(s.tabIdleEnabled, isTrue);
      s.applyFromJson({'tabIdleEnabled': false, 'tabIdleExemptTabIds': null});
      expect(s.tabIdleEnabled, isFalse);
      expect(s.tabIdleExemptTabIds, isEmpty);
    });

    test('all 6 keys local-only in sync out/in and disk json', () {
      final s = appdata.settings;
      const keys = [
        'tabIdleEnabled',
        'tabBarHideIdleTabs',
        'tabIdleApplyToAutoGroups',
        'tabIdleApplyToCustomGroups',
        'tabIdleExemptTabIds',
        'tabIdleNullBaselinePrefs',
      ];
      s['tabIdleEnabled'] = false;
      s['tabIdleExemptTabIds'] = ['secret-tab'];
      s['tabIdleNullBaselinePrefs'] = {
        'scope': {'secret-tab': 42},
      };
      for (final k in keys) {
        expect(Appdata.isLocalOnlySetting(k), isTrue, reason: k);
      }
      final sync = appdata.buildSyncJson();
      final syncSettings = sync['settings'] as Map<String, dynamic>;
      for (final k in keys) {
        expect(syncSettings.containsKey(k), isFalse, reason: k);
      }
      expect(jsonEncode(sync).contains('secret-tab'), isFalse);
      // Disk/local json keeps them.
      expect(s.toJson()['tabIdleExemptTabIds'], ['secret-tab']);
      // Inbound: remote values never overwrite local.
      appdata.syncData({
        'settings': {
          'tabIdleEnabled': true,
          'tabIdleExemptTabIds': ['remote'],
          'disableSyncFields': '',
        },
      });
      expect(s.tabIdleEnabled, isFalse);
      expect(s.tabIdleExemptTabIds, ['secret-tab']);
    });
  });

  group('A+B overview', () {
    testWidgets('A registers baseline, ages into idle', (tester) async {
      var clock = now;
      final tabs = [t('act', last: now), t('old')];
      final c = TabPaneController(name: 'left', initialTabs: tabs);
      c.activeIndex = 0;
      await pumpOverview(tester, c, nowMs: () => clock);
      final prefs = appdata.settings.tabIdleNullBaselinePrefs;
      expect(prefs.values.expand((m) => m.keys), contains('old'));
      expect(
        prefs.values.expand((m) => m.values),
        contains(now),
      );
      expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
      // Not idle yet: badge 0.
      clock = now + 3 * day;
      c.markTabsChangedExternally();
      await tester.pump();
      await tester.pump();
      final badge = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('overview_idle_badge')),
          matching: find.byType(Text),
        ),
      );
      expect(badge.data, '1');
    });

    testWidgets('B marks only this pane; other pane untouched',
        (tester) async {
      final leftTabs = [t('lact', last: now), t('lold')];
      final rightTabs = [t('ract', last: now), t('rold')];
      final left = TabPaneController(name: 'left', initialTabs: leftTabs);
      final right = TabPaneController(name: 'right', initialTabs: rightTabs);
      await pumpOverview(tester, left, c2: right, nowMs: () => now);
      final buttons =
          find.byKey(const ValueKey('overview_idle_mark_untimestamped'));
      expect(buttons, findsNWidgets(2));
      await tester.tap(buttons.first);
      await tester.pump();
      await tester.pump();
      expect(leftTabs[1].lastActivatedAt, now - 3 * day);
      expect(rightTabs[1].lastActivatedAt, isNull);
      // Left button gone, right remains.
      expect(buttons, findsOneWidget);
      // Left idle badge now 1.
      final badges = find.byKey(const ValueKey('overview_idle_badge'));
      final firstBadge = tester.widget<Text>(
        find.descendant(of: badges.first, matching: find.byType(Text)),
      );
      expect(firstBadge.data, '1');
    });

    testWidgets('disabled hides entry and exits idle view', (tester) async {
      final tabs = [t('act', last: now), t('idle', last: now - 9 * day)];
      final c = TabPaneController(name: 'left', initialTabs: tabs);
      await pumpOverview(tester, c, nowMs: () => now);
      await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
      await tester.pump();
      expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
      appdata.settings['tabIdleEnabled'] = false;
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('overview_idle_back')), findsNothing);
      expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    });

    testWidgets('same-index card click refreshes lastActivatedAt',
        (tester) async {
      final tabs = [t('act', last: now - 9 * day), t('b', last: now)];
      final c = TabPaneController(name: 'left', initialTabs: tabs);
      c.activeIndex = 0;
      c.isOverviewOpen = true;
      await pumpOverview(tester, c, nowMs: () => now);
      await tester.tap(find.byKey(const ValueKey('overview_card_header_act')));
      await tester.pump();
      expect(tabs[0].lastActivatedAt, now);
    });
  });

  testWidgets('settings switches persist', (tester) async {
    appdata.settings['tabHistoryEnabled'] = true;
    appdata.settings['tabsEnabled'] = true;
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AppearanceSettings())),
    );
    await tester.pump();
    final enabled = find.byKey(const ValueKey('settings_tab_idle_enabled'));
    await tester.scrollUntilVisible(enabled, 300);
    await tester.pump();
    expect(enabled, findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings_tab_bar_hide_idle')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_tab_idle_apply_auto_groups')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings_tab_idle_apply_custom_groups')),
      findsOneWidget,
    );
    await tester.tap(enabled);
    await tester.pump();
    expect(appdata.settings.tabIdleEnabled, isFalse);
    // Sub-switches hidden while disabled; threshold tile disabled.
    expect(
      find.byKey(const ValueKey('settings_tab_bar_hide_idle')),
      findsNothing,
    );
    final tile = tester.widget<ListTile>(
      find.byKey(const ValueKey('tab_idle_threshold_tile')),
    );
    expect(tile.enabled, isFalse);
  });

  test('translation keys exactly once per top-level section', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final d = jsonDecode(raw) as Map<String, dynamic>;
    expect(d.keys, containsAll(['zh_CN', 'zh_TW', 'en_US']));
    const keys = [
      'Not opened for over @days days',
      'Enable idle tabs',
      'Hide idle tabs in tab bar',
      'Apply idle rules to auto source groups',
      'Apply idle rules to custom groups',
      'Mark @count untimestamped tabs as idle',
    ];
    for (final section in d.entries) {
      final map = section.value as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '${section.key} $k');
        expect(
          '"$k":'.allMatches(raw).length,
          d.length,
          reason: k,
        );
      }
    }
  });
}
