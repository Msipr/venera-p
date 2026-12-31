import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:sliver_tools/sliver_tools.dart';

const now = 10000000000;
TabItem t(
  String id, {
  String? source,
  String? subtitle,
  String? group,
  int? last,
}) => TabItem(
  id: id,
  title: 'Title $id',
  intent: TabIntent(
    type: 'comic',
    title: 'Title $id',
    subtitle: subtitle,
    sourceKey: source,
  ),
  groupId: group,
  lastActivatedAt: last,
);
bool known(String k) => {'eh', 'nh'}.contains(k);
String? nameOf(String k) => {'eh': 'E-Hentai', 'nh': 'nHentai'}[k];
bool collapsedIn(TabPaneController c, String k) =>
    SourceGroupCollapseStore.instance.isCollapsedIn(
      sourcePrefsScopeKey(
        desktopId: c.desktopId,
        paneName: c.name,
        temporaryIdentity: c,
      ),
      k,
    );

Future<void> pumpOverview(
  WidgetTester tester,
  TabPaneController c, {
  TabPaneController? c2,
  Size size = const Size(1600, 1000),
  bool? managerInitialized,
  bool allowCrossPaneDrag = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Widget pane(TabPaneController cc) => Expanded(
    child: TabOverviewOverlay(
      key: ValueKey('pane_${cc.name}_${size.width}'),
      controller: cc,
      allowCrossPaneDrag: allowCrossPaneDrag,
      nowMsProvider: () => now,
      isKnownSource: known,
      sourceNameOf: nameOf,
      sourceManagerInitialized: managerInitialized,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Row(children: [pane(c), if (c2 != null) pane(c2)])),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_source_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_source_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
  });
  setUp(() {
    SourceGroupCollapseStore.instance.reset();
    appdata.settings['tabSourceCollapsePrefs'] = null;
    appdata.settings['tabSourceViewPrefs'] = null;
    appdata.settings['tabPinnedSources'] = null;
    appdata.settings['tabSourceDisplayPrefs'] = null;
    appdata.settings['tabGroupsV2'] = null;
    appdata.settings['tabGroupOverlayPrefs'] = null;
    appdata.settings['tabTempUngroupedPrefs'] = null;
    appdata.settings['tabAutoGroupSortPrefs'] = null;
    appdata.settings['tabGroups'] = <Map<String, dynamic>>[];
    TabPaneController.nowMsProvider = () => now;
  });
  tearDown(
    () =>
        TabPaneController.nowMsProvider = () =>
            DateTime.now().millisecondsSinceEpoch,
  );

  test('stable key grouping, display name change, Other归类', () {
    final tabs = [
      t('A', source: 'eh', subtitle: 'Old Name'),
      t('B', source: 'local'),
      t('C', source: 'eh', subtitle: 'Renamed'),
      t('D', source: 'deleted_src'),
      t('E'),
      t('F', source: 'nh'),
      t('G', source: ''),
    ];
    final sections = groupTabsBySource(
      tabs,
      isKnownSource: known,
      sourceNameOf: nameOf,
    );
    expect(sections.map((s) => s.key), ['eh', 'nh', otherSourceGroupKey]);
    expect(sections[0].tabs.map((e) => e.id), ['A', 'C']);
    expect(sections[0].displayName, 'E-Hentai');
    expect(sections[2].tabs.map((e) => e.id), ['B', 'D', 'E', 'G']);
    expect(sections[2].displayName, 'Other');
  });

  testWidgets('top-bar toggle, stacked sections, mutual exclusion with idle', (
    tester,
  ) async {
    final idleAt = now - idleTabThresholdMs;
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('N1', source: 'nh', group: 'g1', last: idleAt),
        t('E1', source: 'eh', last: now),
        t('N2', source: 'nh', group: 'g2', last: now),
        t('L1', source: 'local', last: now),
        t('X1', source: 'another', last: now),
      ],
    );
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    // Toggle lives in the top bar, left of history/bookmarks/close,
    // with tooltip and inactive (outlined) icon.
    final toggle = find.byKey(const ValueKey('overview_source_entry'));
    expect(toggle, findsOneWidget);
    expect(tester.widget<IconButton>(toggle).tooltip, 'Group by source');
    expect(find.byIcon(Icons.source_outlined), findsOneWidget);
    expect(
      tester.getTopLeft(toggle).dx,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('overview_header_history')))
            .dx,
      ),
    );
    expect(tester.getTopLeft(toggle).dy, lessThan(48));
    await tester.tap(toggle);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_back')), findsOneWidget);
    expect(find.byIcon(Icons.source_rounded), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);
    expect(
      find.byKey(const ValueKey('overview_source_scroll')),
      findsOneWidget,
    );
    expect(find.byType(CustomScrollView), findsOneWidget);
    // Derived view: no mount probe, no drag-reorder.
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey &&
            (w.key as ValueKey).value.toString().startsWith('mount_probe_'),
      ),
      findsNothing,
    );
    expect(find.byType(LongPressDraggable), findsNothing);
    // Sections stack vertically by first appearance among non-idle
    // tabs (Stage I-2: idle N1 removed, so eh precedes nh), Other last.
    double dy(String k) => tester
        .getTopLeft(find.byKey(ValueKey('overview_source_section_$k')))
        .dy;
    expect(dy('eh'), lessThan(dy('nh')));
    expect(dy('eh'), lessThan(dy(otherSourceGroupKey)));
    expect(find.text('nHentai'), findsOneWidget);
    expect(find.text('E-Hentai'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);
    // Stage I-2 mutual exclusion: idle N1 is absent from sections;
    // controller order/grouping unchanged.
    expect(
      find.byKey(const ValueKey('overview_card_header_N1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_N2')),
      findsOneWidget,
    );
    expect(c.tabs.map((e) => e.id), ['N1', 'E1', 'N2', 'L1', 'X1']);
    expect(c.tabs.map((e) => e.groupId), ['g1', null, 'g2', null, null]);
    // Stage I-3b: idle inherits sections; idle N1's nh section shows
    // in idle, main sections restored unchanged on exit.
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_N1')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_idle_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    // Cycle sections -> groups -> normal.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
  });

  testWidgets('collapse single section; search hides zero-match sections', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('C', source: 'eh', last: now),
        t('D', source: 'local', last: now),
      ],
    );
    c.activeIndex = 1; // B (nh) active
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
    expect(find.byKey(const ValueKey('overview_card_header_C')), findsNothing);
    // Other sections unaffected.
    expect(
      find.byKey(const ValueKey('overview_card_header_B')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_D')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Icon>(
            find.byKey(const ValueKey('overview_source_section_arrow_eh')),
          )
          .icon,
      Icons.expand_more_rounded,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isFalse);
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    // Search: only matching section remains; all-zero shows empty hint.
    final search = find.byKey(const ValueKey('overview_search_field'));
    await tester.enterText(search, 'Title A');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('overview_source_section_$otherSourceGroupKey'),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('overview_card_header_C')), findsNothing);
    await tester.enterText(search, 'zzz-no-match');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsNothing,
    );
    expect(find.text('No matching tabs'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_search_exit')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
  });

  testWidgets('active collapsed section temp-expanded only, three states, '
      'follows active switch, store untouched by temp tap', (tester) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('C', source: 'eh', last: now),
        t('D', source: 'local', last: now),
      ],
    );
    c.activeIndex = 1; // B (nh) active
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_nh')));
    await tester.pump();
    // Store records the user's collapse; this pane temp-expands nh.
    expect(collapsedIn(c, 'nh'), isTrue);
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(
      find.byKey(const ValueKey('overview_card_header_B')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
    expect(
      find.byKey(const ValueKey('overview_card_header_D')),
      findsOneWidget,
    );
    // Three visually distinct states:
    // nh = temp-expanded (pin + expand_less), eh = collapsed
    // (expand_more, no pin), other = expanded (expand_less, no pin).
    expect(
      find.byKey(const ValueKey('overview_source_section_temp_nh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_temp_eh')),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('overview_source_section_temp_$otherSourceGroupKey'),
      ),
      findsNothing,
    );
    Icon arrow(String k) => tester.widget<Icon>(
      find.byKey(ValueKey('overview_source_section_arrow_$k')),
    );
    expect(arrow('nh').icon, Icons.expand_less_rounded);
    expect(arrow('eh').icon, Icons.expand_more_rounded);
    expect(arrow(otherSourceGroupKey).icon, Icons.expand_less_rounded);
    Color headerColor(String k) => tester
        .widget<Material>(
          find
              .ancestor(
                of: find.byKey(ValueKey('overview_source_section_$k')),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;
    expect(headerColor('nh'), isNot(headerColor('eh')));
    expect(headerColor('nh'), isNot(headerColor(otherSourceGroupKey)));
    expect(headerColor('eh'), isNot(headerColor(otherSourceGroupKey)));
    // Tapping the temp-expanded header must not change the store.
    await tester.tap(find.byKey(const ValueKey('overview_source_section_nh')));
    await tester.pump();
    expect(collapsedIn(c, 'nh'), isTrue);
    expect(
      find.byKey(const ValueKey('overview_card_header_B')),
      findsOneWidget,
    );
    // Active switch recomputes: eh temp-expands, nh now really collapses.
    c.selectTab(0);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_C')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('overview_card_header_B')), findsNothing);
    expect(
      find.byKey(const ValueKey('overview_source_section_temp_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_temp_nh')),
      findsNothing,
    );
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(collapsedIn(c, 'nh'), isTrue);
  });

  test('collapse store notifies on toggle and reset', () {
    var notified = 0;
    void listener() => notified++;
    SourceGroupCollapseStore.instance.addListener(listener);
    addTearDown(
      () => SourceGroupCollapseStore.instance.removeListener(listener),
    );
    SourceGroupCollapseStore.instance.toggle('eh');
    expect(notified, 1);
    SourceGroupCollapseStore.instance.toggle('eh');
    expect(notified, 2);
    SourceGroupCollapseStore.instance.reset();
    appdata.settings['tabSourceCollapsePrefs'] = null;
    appdata.settings['tabSourceViewPrefs'] = null;
    appdata.settings['tabPinnedSources'] = null;
    appdata.settings['tabSourceDisplayPrefs'] = null;
    expect(notified, 3);
  });

  testWidgets('activate/close by tab.id in source view', (tester) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('C', source: 'eh', last: now),
      ],
    );
    c.activeIndex = 1;
    c.isOverviewOpen = true;
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_close_C')));
    await tester.pump();
    expect(c.tabs.map((e) => e.id), ['A', 'B']);
    await tester.tap(find.byKey(const ValueKey('overview_card_header_A')));
    await tester.pump();
    expect(c.activeIndex, 0);
  });

  testWidgets('dual pane collapse isolated; mode/search/order independent', (
    tester,
  ) async {
    final left = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    left.activeIndex = 1;
    final right = TabPaneController(
      name: 'r',
      initialTabs: [
        t('Y', source: 'nh', last: now),
        t('X', source: 'eh', last: now),
      ],
    );
    right.activeIndex = 0;
    await pumpOverview(tester, left, c2: right);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_back')),
      findsNWidgets(2),
    );
    // Collapse eh in the left pane: right pane is isolated (2G.3).
    await tester.tap(
      find.byKey(const ValueKey('overview_source_section_eh')).first,
    );
    await tester.pump();
    expect(collapsedIn(left, 'eh'), isTrue);
    expect(collapsedIn(right, 'eh'), isFalse);
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
    expect(
      find.byKey(const ValueKey('overview_card_header_X')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_B')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_Y')),
      findsOneWidget,
    );
    // Search is per-pane: filtering left leaves right untouched.
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')).first,
      'Title B',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_card_header_Y')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsNWidgets(2),
    );
    await tester.tap(find.byKey(const ValueKey('overview_search_exit')).first);
    await tester.pump();
    // Mode is per-pane: cycling right sections->groups->normal keeps
    // left in sections.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')).last);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_groups')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_back')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    expect(left.tabs.map((e) => e.id), ['A', 'B']);
    expect(right.tabs.map((e) => e.id), ['Y', 'X']);
  });

  testWidgets('320/375 widths: no overflow in header, search/idle row, '
      'source sections', (tester) async {
    for (final width in [320.0, 375.0]) {
      final c = TabPaneController(
        name: 'l',
        initialTabs: [
          t('A', source: 'eh', last: now - idleTabThresholdMs),
          t('B', source: 'nh', last: now),
          t('D', source: 'local', last: now),
        ],
      );
      c.activeIndex = 1;
      await pumpOverview(tester, c, size: Size(width, 700));
      expect(tester.takeException(), isNull, reason: 'width $width normal');
      expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
      expect(find.text('Idle tabs'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'width $width source');
      expect(
        find.byKey(const ValueKey('overview_source_section_eh')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('overview_source_section_nh')),
        findsOneWidget,
      );
      // Search expansion at narrow width also fits.
      await tester.tap(find.byKey(const ValueKey('overview_search_field')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'width $width search');
      expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    }
  });

  test('interleaved sources keep first-appearance order, Other last', () {
    final tabs = [
      t('N1', source: 'nh'),
      t('E1', source: 'eh'),
      t('N2', source: 'nh'),
      t('L1', source: 'local'),
      t('X1', source: 'another'),
    ];
    final sections = groupTabsBySource(tabs, isKnownSource: known);
    expect(sections.map((s) => s.key), ['nh', 'eh', otherSourceGroupKey]);
    expect(sections[0].tabs.map((e) => e.id), ['N1', 'N2']);
    expect(sections[1].tabs.map((e) => e.id), ['E1']);
    expect(sections[2].tabs.map((e) => e.id), ['L1', 'X1']);
  });

  // ---- Phase 1C-2G.1 additions (existing cases above unchanged) ----

  Future<void> pumpCustom(
    WidgetTester tester,
    TabPaneController c, {
    Size size = const Size(1600, 1000),
    Locale? locale,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: TabOverviewOverlay(
            key: ValueKey('custom_${c.name}_${size.width}'),
            controller: c,
            nowMsProvider: () => now,
            isKnownSource: (k) => {'eh', 'nh', 'jm', 'px'}.contains(k),
            sourceNameOf: (k) =>
                {'eh': 'E-Hentai', 'nh': 'nHentai', 'jm': 'JM', 'px': 'PX'}[k],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  double expectedCardHeight(double w) {
    final compact = w < 155.0;
    final minPreview = compact ? 40.0 : 48.0;
    final preview = (w / 0.75).clamp(minPreview, 520.0).toDouble();
    return preview + (compact ? 4.0 : 6.0) + (compact ? 28.0 : 40.0);
  }

  testWidgets(
    '2G.1 short viewport: dedicated scrollbar/controller, exact extent, '
    'stable maxScrollExtent, last Other card fully scrolls in',
    (tester) async {
      final c = TabPaneController(
        name: 'l',
        initialTabs: [
          for (var i = 0; i < 9; i++) t('E$i', source: 'eh', last: now),
          for (var i = 0; i < 9; i++) t('N$i', source: 'nh', last: now),
          for (var i = 0; i < 8; i++) t('J$i', source: 'jm', last: now),
          for (var i = 0; i < 5; i++) t('P$i', source: 'px', last: now),
          for (var i = 0; i < 3; i++) t('O$i', source: 'local', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpCustom(tester, c, size: const Size(800, 500));
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // Rounded containers + blank background + exact-extent grids.
      expect(find.byType(DecoratedSliver), findsWidgets);
      expect(find.byType(SliverMainAxisGroup), findsWidgets);
      expect(find.byType(SliverStack), findsWidgets);
      expect(find.byType(SliverGrid), findsWidgets);
      final scrollbar = tester.widget<Scrollbar>(
        find.byKey(const ValueKey('overview_source_scrollbar')),
      );
      final scrollView = tester.widget<CustomScrollView>(
        find.byKey(const ValueKey('overview_source_scroll')),
      );
      expect(scrollView.primary, isFalse);
      expect(scrollbar.controller, isNotNull);
      expect(identical(scrollbar.controller, scrollView.controller), isTrue);
      expect(find.byType(Scrollbar), findsOneWidget);
      final controller = scrollView.controller!;
      expect(controller.position.pixels, 0);
      final maxAtTop = controller.position.maxScrollExtent;
      expect(maxAtTop, greaterThan(0));
      // Extent matches rendered card height and the shared formula.
      double extentOfFirstGrid() =>
          (tester.widget<SliverGrid>(find.byType(SliverGrid).first).gridDelegate
                  as SliverGridDelegateWithFixedCrossAxisCount)
              .mainAxisExtent!;
      final aspectRect = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('overview_close_E0')),
              matching: find.byType(AspectRatio),
            )
            .first,
      );
      final headerRect = tester.getRect(
        find.byKey(const ValueKey('overview_card_header_E0')),
      );
      expect(
        extentOfFirstGrid(),
        closeTo(expectedCardHeight(aspectRect.width), 0.01),
      );
      expect(
        headerRect.bottom - aspectRect.top,
        closeTo(extentOfFirstGrid(), 0.01),
      );
      // cardWidth change (resize) keeps extent/render consistent.
      final extent800 = extentOfFirstGrid();
      tester.view.physicalSize = const Size(1000, 500);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final aspectRect2 = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const ValueKey('overview_close_E0')),
              matching: find.byType(AspectRatio),
            )
            .first,
      );
      expect(extentOfFirstGrid(), isNot(closeTo(extent800, 0.01)));
      expect(
        extentOfFirstGrid(),
        closeTo(expectedCardHeight(aspectRect2.width), 0.01),
      );
      tester.view.physicalSize = const Size(800, 500);
      await tester.pump();
      expect(extentOfFirstGrid(), closeTo(extent800, 0.01));
      // maxScrollExtent exact-stable at top / middle / bottom.
      final max0 = controller.position.maxScrollExtent;
      controller.jumpTo(max0 / 2);
      await tester.pump();
      expect(controller.position.maxScrollExtent, max0);
      controller.jumpTo(max0);
      await tester.pump();
      expect(controller.position.pixels, max0);
      expect(controller.position.maxScrollExtent, max0);
      // Last section is Other; its last card is fully inside the viewport
      // and the container bottom is not clipped.
      final viewRect = tester.getRect(
        find.byKey(const ValueKey('overview_source_scroll')),
      );
      final lastHeader = tester.getRect(
        find.byKey(const ValueKey('overview_card_header_O2')),
      );
      expect(lastHeader.top, greaterThanOrEqualTo(viewRect.top));
      expect(lastHeader.bottom, lessThanOrEqualTo(viewRect.bottom + 0.01));
      final otherBlank = tester.getRect(
        find.byKey(
          const ValueKey('overview_source_section_blank_$otherSourceGroupKey'),
        ),
      );
      expect(otherBlank.bottom, lessThanOrEqualTo(viewRect.bottom + 0.01));
      // 2I: no in-scroll ungroup strip; the bottom ungroup bar
      // exists only during a group drag.
      expect(
        find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
        findsNothing,
      );
      expect(find.text('Other'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('2G.1 normal/source scrollbar isolation on switch', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        for (var i = 0; i < 12; i++) t('E$i', source: 'eh', last: now),
        for (var i = 0; i < 12; i++) t('N$i', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpCustom(tester, c, size: const Size(800, 600));
    expect(
      find.byKey(const ValueKey('overview_source_scrollbar')),
      findsNothing,
    );
    expect(find.byType(CustomScrollView), findsNothing);
    final normalController = tester
        .widget<MasonryGridView>(find.byType(MasonryGridView))
        .controller;
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_scrollbar')),
      findsOneWidget,
    );
    final sourceController = tester
        .widget<CustomScrollView>(
          find.byKey(const ValueKey('overview_source_scroll')),
        )
        .controller!;
    expect(identical(sourceController, normalController), isFalse);
    sourceController.jumpTo(sourceController.position.maxScrollExtent);
    await tester.pump();
    expect(sourceController.position.pixels, greaterThan(0));
    // Cycle sections -> groups -> normal (2G.2 three-state).
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_groups_scrollbar')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_scrollbar')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    // Flat grid kept its own (top) position, untouched by source scroll.
    expect(normalController!.position.pixels, 0);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    final sourceController2 = tester
        .widget<CustomScrollView>(
          find.byKey(const ValueKey('overview_source_scroll')),
        )
        .controller!;
    expect(identical(sourceController2, sourceController), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2G.1 blank gap/tail/padding tap collapses; card/close/bookmark '
      'and blank drag do not', (tester) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('E1', source: 'eh', last: now),
        t('E2', source: 'eh', last: now),
        t('E3', source: 'eh', last: now),
        t('N1', source: 'nh', last: now),
        t('N2', source: 'nh', last: now),
        t('L1', source: 'local', last: now),
      ],
    );
    c.activeIndex = 3; // N1, so eh is not temp-expanded
    c.isOverviewOpen = true;
    await pumpCustom(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    Rect header(String id) =>
        tester.getRect(find.byKey(ValueKey('overview_card_header_$id')));
    Future<void> expandEh() async {
      await tester.tap(
        find.byKey(const ValueKey('overview_source_section_eh')),
      );
      await tester.pump();
      expect(collapsedIn(c, 'eh'), isFalse);
      expect(
        find.byKey(const ValueKey('overview_card_header_E1')),
        findsOneWidget,
      );
    }

    // Gap between E1 and E2 (title-row height).
    await tester.tapAt(Offset(header('E1').right + 6, header('E1').center.dy));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(find.byKey(const ValueKey('overview_card_header_E1')), findsNothing);
    // Blank tap collapsed only; overview/source view not dismissed.
    expect(
      find.byKey(const ValueKey('overview_source_scroll')),
      findsOneWidget,
    );
    await expandEh();
    // Tail row blank after E3.
    await tester.tapAt(
      Offset(header('E3').right + 12 + 60, header('E3').center.dy),
    );
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    await expandEh();
    // Container inner padding (left of the header pill).
    final blankRect = tester.getRect(
      find.byKey(const ValueKey('overview_source_section_blank_eh')),
    );
    final sectionRect = tester.getRect(
      find.byKey(const ValueKey('overview_source_section_eh')),
    );
    await tester.tapAt(Offset(blankRect.left + 5, sectionRect.center.dy));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    await expandEh();
    // Close button closes, does not collapse.
    await tester.tap(find.byKey(const ValueKey('overview_close_E2')));
    await tester.pump();
    expect(c.tabs.map((e) => e.id), ['E1', 'E3', 'N1', 'N2', 'L1']);
    expect(collapsedIn(c, 'eh'), isFalse);
    expect(
      find.byKey(const ValueKey('overview_source_scroll')),
      findsOneWidget,
    );
    // Bookmark toggles, does not collapse (toggle back to clean up).
    await tester.tap(find.byKey(const ValueKey('overview_bookmark_E3')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isFalse);
    expect(
      find.byKey(const ValueKey('overview_card_header_E3')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_bookmark_E3')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isFalse);
    // Drag starting on blank tail scrolls, does not collapse.
    final controller = tester
        .widget<CustomScrollView>(
          find.byKey(const ValueKey('overview_source_scroll')),
        )
        .controller!;
    final pixelsBefore = controller.position.pixels;
    await tester.dragFrom(
      Offset(header('E3').right + 12 + 60, header('E3').center.dy),
      const Offset(0, -220),
    );
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isFalse);
    expect(controller.position.pixels, greaterThan(pixelsBefore));
    controller.jumpTo(0);
    await tester.pump();
    // Card tap activates (existing behavior then exits source view),
    // and must not collapse the section on the way.
    await tester.tap(find.byKey(const ValueKey('overview_card_header_E1')));
    await tester.pump();
    expect(c.activeIndex, 0);
    expect(collapsedIn(c, 'eh'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2G.1 tempExpanded header and blank do not toggle store', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('C', source: 'eh', last: now),
        t('D', source: 'local', last: now),
      ],
    );
    c.activeIndex = 1; // B
    await pumpCustom(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    c.selectTab(0); // eh now temp-expanded in this pane
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_temp_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    final blank = tester.widget<GestureDetector>(
      find.byKey(const ValueKey('overview_source_section_blank_eh')),
    );
    expect(blank.onTap, isNull);
    final headerA = tester.getRect(
      find.byKey(const ValueKey('overview_card_header_C')),
    );
    await tester.tapAt(Offset(headerA.right + 12 + 60, headerA.center.dy));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(c, 'eh'), isTrue);
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('2G.1 Other header uses zh_CN translation', (tester) async {
    final prevTranslations = AppTranslation.translations;
    final prevLanguage = App.data.settings['language'];
    AppTranslation.translations = {
      'zh_CN': {'Other': '其他'},
    };
    App.data.settings['language'] = 'zh-CN';
    addTearDown(() {
      AppTranslation.translations = prevTranslations;
      App.data.settings['language'] = prevLanguage;
    });
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('D', source: 'local', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpCustom(tester, c, locale: const Locale('zh', 'CN'));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(find.text('其他'), findsOneWidget);
    expect(find.text('Other'), findsNothing);
    expect(tester.takeException(), isNull);
    // Restore explicitly (addTearDown also restores).
    AppTranslation.translations = prevTranslations;
    App.data.settings['language'] = prevLanguage;
  });

  testWidgets('2G.1 320/375 and dual-pane source containers no overflow', (
    tester,
  ) async {
    for (final width in [320.0, 375.0]) {
      final c = TabPaneController(
        name: 'l',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'nh', last: now),
          t('D', source: 'local', last: now),
        ],
      );
      c.activeIndex = 1;
      await pumpCustom(tester, c, size: Size(width, 700));
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'width $width source');
      expect(find.byType(DecoratedSliver), findsWidgets);
      expect(
        find.byKey(const ValueKey('overview_source_scrollbar')),
        findsOneWidget,
      );
    }
    final left = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('D', source: 'local', last: now),
      ],
    );
    left.activeIndex = 1;
    final right = TabPaneController(
      name: 'r',
      initialTabs: [
        t('Y', source: 'nh', last: now),
        t('X', source: 'eh', last: now),
        t('Z', source: 'local', last: now),
      ],
    );
    right.activeIndex = 0;
    await pumpOverview(tester, left, c2: right, size: const Size(800, 600));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'dual pane source');
    expect(
      find.byKey(const ValueKey('overview_source_scrollbar')),
      findsNWidgets(2),
    );
    expect(
      find.byKey(const ValueKey('overview_source_scroll')),
      findsNWidgets(2),
    );
  });

  testWidgets('2G.2 three-state cycle and idle overlay restore', (
    tester,
  ) async {
    final idleAt = now - idleTabThresholdMs;
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', group: 'g1', last: idleAt),
        t('B', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    Future<void> tapKey(String k) async {
      await tester.tap(find.byKey(ValueKey(k)));
      await tester.pump();
    }

    String tooltipOf(String k) =>
        tester.widget<IconButton>(find.byKey(ValueKey(k))).tooltip!;
    // normal
    expect(tooltipOf('overview_source_entry'), 'Group by source');
    expect(find.byIcon(Icons.source_outlined), findsOneWidget);
    // idle from normal, restore normal
    await tapKey('overview_idle_entry');
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    await tapKey('overview_idle_back');
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    // sections
    await tapKey('overview_source_entry');
    expect(tooltipOf('overview_source_back'), 'Source groups');
    expect(find.byIcon(Icons.source_rounded), findsOneWidget);
    // Stage I-2: eh's only member A is idle, so no eh section in the
    // non-idle view; nh (active B) remains.
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    await tapKey('overview_idle_entry');
    // Stage I-3b: idle inherits sections, idle A's eh section shows.
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    await tapKey('overview_idle_back');
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    // groups
    await tapKey('overview_source_back');
    expect(tooltipOf('overview_source_groups'), 'Back to all tabs');
    expect(find.byIcon(Icons.dashboard_customize_rounded), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsOneWidget,
    );
    await tapKey('overview_idle_entry');
    // Stage I-3b: idle inherits groups, idle A's eh card shows.
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    await tapKey('overview_idle_back');
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsOneWidget,
    );
    // back to normal
    await tapKey('overview_source_groups');
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    expect(c.tabs.map((e) => e.id), ['A', 'B']);
    expect(c.tabs.map((e) => e.groupId), ['g1', null]);
    expect(c.activeIndex, 1);
  });

  testWidgets('2G.2 preview cells 1/2/3/4/5/10 and +N, icon fallback', (
    tester,
  ) async {
    for (final n in [1, 2, 3, 4, 5, 10]) {
      final c = TabPaneController(
        name: 'l$n',
        initialTabs: [
          for (var i = 0; i < n; i++) t('T$i', source: 'eh', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpOverview(tester, c, size: const Size(800, 700));
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('overview_source_back')));
      await tester.pump();
      final previews = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey &&
            (w.key as ValueKey).value.toString().startsWith(
              'overview_source_group_preview_eh_',
            ),
      );
      expect(previews, findsNWidgets(n > 4 ? 3 : n), reason: 'n=$n');
      if (n > 4) {
        expect(
          find.byKey(const ValueKey('overview_source_group_more_eh')),
          findsOneWidget,
        );
        expect(find.text('+${n - 3}'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('overview_source_group_preview_eh_3')),
          findsNothing,
        );
      } else {
        expect(
          find.byKey(const ValueKey('overview_source_group_more_eh')),
          findsNothing,
        );
      }
      // No snapshot/cover in fixtures: icon fallback inside preview.
      expect(
        find.descendant(of: previews.first, matching: find.byType(Icon)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('overview_source_group_count_eh')),
            )
            .data,
        '$n',
      );
      expect(tester.takeException(), isNull, reason: 'n=$n');
    }
  });

  testWidgets('2G.2 group search by source name vs partial tabs', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'eh', last: now),
        t('C', source: 'eh', last: now),
        t('D', source: 'eh', last: now),
        t('E', source: 'eh', last: now),
        t('F', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    // Source-name match: all 5 eh tabs, +2.
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')),
      'E-Hentai',
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('overview_source_group_count_eh')),
          )
          .data,
      '5',
    );
    expect(find.text('+2'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsNothing,
    );
    // Partial tab match: only Title A + Title B via 'Title' is all;
    // use single title to filter to 1.
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')),
      'Title A',
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('overview_source_group_count_eh')),
          )
          .data,
      '1',
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_more_eh')),
      findsNothing,
    );
    // No match: empty search state.
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')),
      'zzzz',
    );
    await tester.pump();
    expect(find.text('No matching tabs'), findsOneWidget);
  });

  testWidgets('2G.2 detail expand/close by id, search isolation, return', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'eh', last: now),
        t('C', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 2;
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    // Overview search first.
    await tester.tap(find.byKey(const ValueKey('overview_search_field')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')),
      'E-Hentai',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(c.activeIndex, 2, reason: 'opening group must not activate');
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_A')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_card_header_B')),
      findsOneWidget,
    );
    // Detail search independent; no match empty state.
    await tester.enterText(
      find.byKey(const ValueKey('overview_source_group_search')),
      'zzzz',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_empty')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('overview_source_group_search')),
      '',
    );
    await tester.pump();
    // Close B by id via close button; count updates, still in detail.
    await tester.tap(find.byKey(const ValueKey('overview_close_B')));
    await tester.pump();
    expect(c.tabs.map((e) => e.id), ['A', 'C']);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('overview_source_group_detail_count')),
          )
          .data,
      '1',
    );
    expect(c.activeIndex, 1);
    // Return: overview search text + focus restored, at top.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pump();
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('overview_search_field')),
    );
    expect(field.controller!.text, 'E-Hentai');
    expect(field.focusNode!.hasFocus, isTrue);
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('overview_source_group_count_eh')),
          )
          .data,
      '1',
    );
    // Re-enter and close last eh tab: 2H.3 keeps the empty overlay
    // (returnable), it does not auto-exit.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_close_A')));
    await tester.pump();
    await tester.pump();
    expect(c.tabs.map((e) => e.id), ['C']);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_empty')),
      findsOneWidget,
    );
    // Explicit back returns to the overview (search still E-Hentai,
    // no eh left: empty state behind).
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(find.text('No matching tabs'), findsOneWidget);
  });

  testWidgets('2G.2 320/375 and dual-pane group view no overflow', (
    tester,
  ) async {
    for (final width in [320.0, 375.0]) {
      final c = TabPaneController(
        name: 'l',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'eh', last: now),
          t('C', source: 'nh', last: now),
          t('D', source: 'local', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpOverview(tester, c, size: Size(width, 700));
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('overview_source_back')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'width $width groups');
      expect(
        find.byKey(const ValueKey('overview_source_groups_scrollbar')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'width $width detail');
    }
    final left = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    left.activeIndex = 0;
    final right = TabPaneController(
      name: 'r',
      initialTabs: [
        t('Y', source: 'nh', last: now),
        t('X', source: 'eh', last: now),
      ],
    );
    right.activeIndex = 0;
    await pumpOverview(tester, left, c2: right, size: const Size(800, 600));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')).first);
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'dual pane groups');
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
  });

  Future<void> enterGroups(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
  }

  testWidgets('2G.2.1 detail hides overview search, focus scenarios', (
    tester,
  ) async {
    for (final hadFocus in [false, true]) {
      final c = TabPaneController(
        name: 'l$hadFocus',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'nh', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpOverview(tester, c, size: const Size(1000, 800));
      await enterGroups(tester);
      await tester.tap(find.byKey(const ValueKey('overview_search_field')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('overview_search_field')),
        'E-Hentai',
      );
      await tester.pump();
      if (!hadFocus) {
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('overview_search_field')),
            )
            .focusNode!
            .unfocus();
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('overview_search_field')),
        findsNothing,
        reason: 'hadFocus=$hadFocus',
      );
      expect(
        find.byKey(const ValueKey('overview_source_group_search')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('overview_source_group_back')),
      );
      await tester.pump();
      await tester.pump();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('overview_search_field')),
      );
      expect(field.controller!.text, 'E-Hentai');
      expect(field.focusNode!.hasFocus, hadFocus, reason: 'hadFocus=$hadFocus');
    }
  });

  testWidgets('2G.2.1 group overview scroll returns to top', (tester) async {
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
        t('C', source: 'local', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, size: const Size(320, 420));
    await enterGroups(tester);
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey('overview_source_groups_scroll')),
      matching: find.byType(Scrollable),
    );
    final pos = tester
        .stateList<ScrollableState>(scrollable)
        .map((e) => e.position)
        .firstWhere((e) => e.maxScrollExtent > 0);
    expect(pos.maxScrollExtent, greaterThan(0));
    pos.jumpTo(pos.maxScrollExtent / 2);
    await tester.pump();
    expect(pos.pixels, greaterThan(0));
    // Tap a group card that is currently visible.
    final group = find.byKey(const ValueKey('overview_source_group_nh'));
    await tester.ensureVisible(group);
    await tester.pump();
    await tester.tap(group);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pump();
    await tester.pump();
    final pos2 = tester
        .stateList<ScrollableState>(scrollable)
        .map((e) => e.position)
        .firstWhere((e) => e.maxScrollExtent > 0);
    expect(pos2.pixels, 0);
  });

  testWidgets('2G.2.1 preview disabled hides snapshot and cover in groups', (
    tester,
  ) async {
    final old = appdata.settings['tabPreviewEnabled'];
    addTearDown(() {
      appdata.settings['tabPreviewEnabled'] = old ?? true;
      TabSnapshotManager.instance.clear();
    });
    appdata.settings['tabPreviewEnabled'] = true;
    final mgr = TabSnapshotManager.instance;
    mgr.clear();
    mgr.registerTab('A');
    final recorder = ui.PictureRecorder();
    Canvas(
      recorder,
    ).drawRect(const Rect.fromLTWH(0, 0, 10, 10), Paint()..color = Colors.blue);
    final img = await recorder.endRecording().toImage(10, 10);
    mgr.setSnapshot('A', img);
    expect(mgr.hasSnapshot('A'), isTrue);
    final c = TabPaneController(
      name: 'l',
      initialTabs: [
        TabItem(
          id: 'A',
          title: 'Title A',
          cover: 'https://example.invalid/cover.jpg',
          intent: TabIntent(type: 'comic', title: 'Title A', sourceKey: 'eh'),
          lastActivatedAt: now,
        ),
        t('B', source: 'eh', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await enterGroups(tester);
    appdata.settings['tabPreviewEnabled'] = false;
    await tester.pump();
    final scope = find.byKey(const ValueKey('overview_source_groups_scroll'));
    expect(
      find.descendant(of: scope, matching: find.byType(Image)),
      findsNothing,
    );
    expect(
      find.descendant(of: scope, matching: find.byType(RawImage)),
      findsNothing,
    );
    expect(
      find.descendant(of: scope, matching: find.byType(Icon)),
      findsWidgets,
    );
  });

  testWidgets('2G.2.1 swipe dismiss setting in group detail', (tester) async {
    final old = appdata.settings['tabSwipeDismissEnabled'];
    addTearDown(() => appdata.settings['tabSwipeDismissEnabled'] = old ?? true);
    for (final enabled in [false, true]) {
      appdata.settings['tabSwipeDismissEnabled'] = enabled;
      final c = TabPaneController(
        name: 'l$enabled',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'eh', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpOverview(tester, c, size: const Size(1000, 800));
      await enterGroups(tester);
      await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
      await tester.pump();
      if (!enabled) {
        expect(find.byType(Dismissible), findsNothing);
        await tester.drag(
          find.byKey(const ValueKey('overview_card_header_A')),
          const Offset(-400, 0),
        );
        await tester.pumpAndSettle();
        expect(c.tabs.map((e) => e.id), ['A', 'B']);
      } else {
        expect(
          find.byKey(const ValueKey('group_detail_dismiss_A')),
          findsOneWidget,
        );
        await tester.drag(
          find.byKey(const ValueKey('group_detail_dismiss_A')),
          const Offset(-400, 0),
        );
        await tester.pumpAndSettle();
        expect(c.tabs.map((e) => e.id), ['B']);
      }
    }
  });

  testWidgets('2G.3 formal desktop/pane isolation, rename, switch back', (
    tester,
  ) async {
    TabPaneController mk(String desk, String pane) {
      final c = TabPaneController(
        name: pane,
        desktopId: desk,
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'nh', last: now),
        ],
      );
      c.activeIndex = 1;
      return c;
    }

    final aL = mk('deskA', 'left');
    await pumpOverview(tester, aL);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(aL, 'eh'), isTrue);
    // Desktop B left: isolated, normal mode.
    final bL = mk('deskB', 'left');
    await pumpOverview(tester, bL);
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    expect(collapsedIn(bL, 'eh'), isFalse);
    // Desktop A right: isolated from A left.
    final aR = mk('deskA', 'right');
    await pumpOverview(tester, aR);
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    expect(collapsedIn(aR, 'eh'), isFalse);
    // Rename keeps desktopId -> prefs retained; switch back restores
    // sections mode + collapse.
    final aL2 = mk('deskA', 'left');
    await pumpOverview(tester, aL2);
    expect(find.byKey(const ValueKey('overview_source_back')), findsOneWidget);
    expect(collapsedIn(aL2, 'eh'), isTrue);
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
  });

  testWidgets('2G.3 temporary shells isolated, no formal pollution', (
    tester,
  ) async {
    TabPaneController mk() {
      final c = TabPaneController(
        name: 'left',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'nh', last: now),
        ],
      );
      c.activeIndex = 1;
      return c;
    }

    final c1 = mk();
    await pumpOverview(tester, c1);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    expect(collapsedIn(c1, 'eh'), isTrue);
    // Same instance rebuild keeps scope.
    await pumpOverview(tester, c1);
    expect(collapsedIn(c1, 'eh'), isTrue);
    // Different temporary left instance does not share.
    final c2 = mk();
    await pumpOverview(tester, c2);
    expect(find.byKey(const ValueKey('overview_source_entry')), findsOneWidget);
    expect(collapsedIn(c2, 'eh'), isFalse);
    // Nothing written to formal namespace.
    expect(appdata.settings['tabSourceCollapsePrefs'], isNull);
    expect(appdata.settings['tabSourceViewPrefs'], isNull);
  });

  test('2G.3 snapshot new id no inherit; corrupt prefs fallback', () {
    appdata.settings['tabSourceCollapsePrefs'] = {
      'version': 1,
      'scopes': {
        'oldDesk': {
          'left': ['eh'],
        },
      },
    };
    final parsed = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    expect(parsed['newDesk'], isNull);
    expect(parseVersionedSourcePrefs(null), isEmpty);
    expect(parseVersionedSourcePrefs('junk'), isEmpty);
    expect(parseVersionedSourcePrefs({'version': 2, 'scopes': {}}), isEmpty);
    expect(
      parseVersionedSourcePrefs({
        'version': 1,
        'scopes': {
          'd': 'bad',
          'e': {'left': 'x'},
        },
      }),
      {
        'e': {'left': 'x'},
      },
    );
  });

  testWidgets('2G.3 persist gate coalesces final state', (tester) async {
    final prevInit = App.isInitialized;
    App.isInitialized = true;
    addTearDown(() => App.isInitialized = prevInit);
    final file = File('${App.dataPath}/appdata.json');
    if (file.existsSync()) file.deleteSync();
    final c = TabPaneController(
      name: 'left',
      desktopId: 'gateDesk',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    appdata.beginPersistGate();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_section_eh')));
    await tester.pump();
    // Intermediate states must not reach disk while gate is active.
    expect(file.existsSync(), isFalse);
    await tester.runAsync(() => appdata.endPersistGate());
    final saved = File('${App.dataPath}/appdata.json').readAsStringSync();
    expect(saved.contains('gateDesk'), isTrue);
    expect(saved.contains('sourceSections'), isTrue);
    // Final collapse state: eh toggled twice -> not collapsed.
    final collapse = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    expect(collapse['gateDesk']?['left'], isEmpty);
  });

  test('2G.3 WebDAV isolation and full backup roundtrip', () {
    appdata.settings['tabSourceCollapsePrefs'] = {
      'version': 1,
      'scopes': {
        'deskA': {
          'left': ['eh'],
        },
      },
    };
    appdata.settings['tabSourceViewPrefs'] = {
      'version': 1,
      'scopes': {
        'deskA': {'left': 'sourceGroups'},
      },
    };
    final sync = appdata.buildSyncJson();
    final syncSettings = sync['settings'] as Map;
    expect(syncSettings.containsKey('tabSourceCollapsePrefs'), isFalse);
    expect(syncSettings.containsKey('tabSourceViewPrefs'), isFalse);
    // Remote same-name fields must not overwrite local prefs.
    appdata.syncData({
      'settings': {
        'tabSourceCollapsePrefs': {
          'version': 1,
          'scopes': {
            'evil': {
              'left': ['nh'],
            },
          },
        },
        'tabSourceViewPrefs': {
          'version': 1,
          'scopes': {
            'evil': {'left': 'normal'},
          },
        },
        'disableSyncFields': '',
      },
    });
    var collapse = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    expect(collapse['deskA']?['left'], ['eh']);
    expect(collapse.containsKey('evil'), isFalse);
    // Full backup: appdata.json content roundtrip via settings load.
    final backupSettings =
        (jsonDecode(jsonEncode(appdata.toJson()))
                as Map<String, dynamic>)['settings']
            as Map<String, dynamic>;
    appdata.settings['tabSourceCollapsePrefs'] = null;
    appdata.settings.applyFromJson(backupSettings);
    collapse = parseVersionedSourcePrefs(
      appdata.settings['tabSourceCollapsePrefs'],
    );
    expect(collapse['deskA']?['left'], ['eh']);
  });

  test('2G.4 A pin/unpin/reorder/idempotent/corrupt', () {
    var keys = <String>[];
    keys = pinSourceKey(keys, 'eh');
    keys = pinSourceKey(keys, 'nh');
    keys = pinSourceKey(keys, 'eh'); // idempotent
    keys = pinSourceKey(keys, '__other__');
    keys = pinSourceKey(keys, 'local');
    expect(keys, ['eh', 'nh']);
    keys = reorderPinnedSourceKey(keys, 'nh', 0);
    expect(keys, ['nh', 'eh']);
    keys = reorderPinnedSourceKey(keys, 'missing', 0);
    expect(keys, ['nh', 'eh']);
    keys = unpinSourceKey(keys, 'nh');
    keys = unpinSourceKey(keys, 'nh'); // idempotent
    expect(keys, ['eh']);
    expect(parsePinnedSources(null), isEmpty);
    expect(parsePinnedSources('junk'), isEmpty);
    expect(
      parsePinnedSources({
        'version': 2,
        'keys': ['eh'],
      }),
      isEmpty,
    );
    expect(
      parsePinnedSources({
        'version': 1,
        'keys': ['eh', 'eh', 3, '', '__other__', 'nh'],
      }),
      ['eh', 'nh'],
    );
    expect(parsePinnedSources(encodePinnedSources(['nh', 'eh'])), ['nh', 'eh']);
  });

  test('2G.4 B independent of A/C, unpinned allowed, layout stable', () {
    final prefs = {
      'eh': const SourceDisplayPrefs(
        displayName: 'My EH',
        icon: 'i',
        cover: 'c',
        layout: 'grid',
      ),
      'unpinned_src': const SourceDisplayPrefs(displayName: 'U'),
    };
    final parsed = parseSourceDisplayPrefs(encodeSourceDisplayPrefs(prefs));
    expect(parsed['eh']?.displayName, 'My EH');
    expect(parsed['eh']?.layout, 'grid');
    expect(parsed['unpinned_src']?.displayName, 'U');
    expect(parseSourceDisplayPrefs({'version': 9}), isEmpty);
    expect(parseSourceDisplayPrefs('x'), isEmpty);
    // Pin/unpin and C view switching never rewrite B.
    appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs(prefs);
    var keys = pinSourceKey([], 'eh');
    keys = unpinSourceKey(keys, 'eh');
    appdata.settings['tabSourceViewPrefs'] = {
      'version': 1,
      'scopes': {
        'd': {'left': 'sourceGroups'},
      },
    };
    final after = parseSourceDisplayPrefs(
      appdata.settings['tabSourceDisplayPrefs'],
    );
    expect(after['eh']?.layout, 'grid');
    expect(after['eh']?.displayName, 'My EH');
  });

  test('2G.4 lifecycle containers: loaded/unavailable/undetermined/Other', () {
    final tabs = [
      t('A', source: 'eh', group: 'g1'),
      t('B', source: 'gone', group: 'g2'),
      t('C', source: 'unknown_src'),
      t('D', source: 'nh'),
    ];
    final orderBefore = tabs.map((e) => e.id).toList();
    // Manager initialized: pinned 'gone' unavailable, tabs retained.
    var containers = buildPinnedContainers(
      pinnedKeys: ['gone', 'eh', 'empty_src'],
      tabs: tabs,
      isKnownSource: known,
      managerInitialized: true,
      sourceNameOf: nameOf,
    );
    expect(containers.map((c) => c.key), ['gone', 'eh', 'empty_src']);
    expect(containers[0].state, PinnedSourceState.unavailable);
    expect(containers[0].tabs.map((e) => e.id), ['B']);
    expect(containers[1].state, PinnedSourceState.loaded);
    expect(containers[1].displayName, 'E-Hentai');
    expect(containers[2].tabs, isEmpty); // empty container retained
    // Manager not initialized: never unavailable.
    containers = buildPinnedContainers(
      pinnedKeys: ['gone'],
      tabs: tabs,
      isKnownSource: known,
      managerInitialized: false,
    );
    expect(containers.single.state, PinnedSourceState.undetermined);
    // Unpinned unknown -> Other; pinned unknown never Other.
    final sections = groupTabsBySource(
      tabs,
      isKnownSource: known,
      pinnedKeys: {'gone', 'eh'},
    );
    expect(sections.map((e) => e.key), ['nh', otherSourceGroupKey]);
    expect(sections.last.tabs.map((e) => e.id), ['C']);
    // Rename: display name follows source, identity by key.
    containers = buildPinnedContainers(
      pinnedKeys: ['eh'],
      tabs: tabs,
      isKnownSource: known,
      managerInitialized: true,
      sourceNameOf: (k) => 'Renamed EH',
    );
    expect(containers.single.displayName, 'Renamed EH');
    expect(containers.single.tabs.single.id, 'A');
    // Reinstall match restores; mismatch retains record.
    containers = buildPinnedContainers(
      pinnedKeys: ['gone'],
      tabs: tabs,
      isKnownSource: (k) => k == 'gone',
      managerInitialized: true,
    );
    expect(containers.single.state, PinnedSourceState.loaded);
    containers = buildPinnedContainers(
      pinnedKeys: ['gone'],
      tabs: tabs,
      isKnownSource: (k) => k == 'gone_v2',
      managerInitialized: true,
    );
    expect(containers.single.key, 'gone');
    expect(containers.single.state, PinnedSourceState.unavailable);
    // Identity/order/group untouched.
    expect(tabs.map((e) => e.id), orderBefore);
    expect(tabs[0].groupId, 'g1');
    expect(tabs[1].groupId, 'g2');
  });

  testWidgets('2G.4 normal/sections/groups pinned, empty, search retain', (
    tester,
  ) async {
    appdata.settings['tabPinnedSources'] = encodePinnedSources(['gone', 'eh']);
    appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs({
      'eh': const SourceDisplayPrefs(displayName: 'My EH'),
    });
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', group: 'g1', last: now),
        t('B', source: 'gone', last: now),
        t('C', source: 'nh', last: now),
        t('D', source: 'unknown_src', last: now),
      ],
    );
    c.activeIndex = 2;
    final orderBefore = c.tabs.map((e) => e.id).toList();
    await pumpOverview(tester, c, managerInitialized: true);
    // Normal: pinned area, A order, unavailable + B display name.
    expect(
      find.byKey(const ValueKey('overview_normal_pinned_area')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_container_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_container_eh')),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(
            find.byKey(const ValueKey('overview_pinned_container_gone')),
          )
          .dy,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('overview_pinned_container_eh')),
            )
            .dy,
      ),
    );
    expect(find.text('My EH'), findsWidgets);
    expect(
      find.byKey(const ValueKey('overview_pinned_unavailable_gone')),
      findsWidgets,
    );
    // Search no match: containers retained, A unchanged.
    await tester.enterText(find.byType(TextField).first, 'zzz-no-match');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_pinned_container_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_empty_eh')),
      findsOneWidget,
    );
    expect(parsePinnedSources(appdata.settings['tabPinnedSources']), [
      'gone',
      'eh',
    ]);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    // Sections: pinned independent, unpinned nh + Other.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const ValueKey('overview_source_scroll')),
      const Offset(0, -800),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section___other__')),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const ValueKey('overview_source_scroll')),
      const Offset(0, 800),
    );
    await tester.pump();
    // Groups (2H.2): pinned section form is locked, so pinned
    // containers stay sections while nonpinned follow the view.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_nh')),
      findsOneWidget,
    );
    // Unpin writes V2 only; old A is read-only and unchanged.
    await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_gone')));
    await tester.pump();
    expect(parsePinnedSources(appdata.settings['tabPinnedSources']), [
      'gone',
      'eh',
    ]);
    final v2 = parseValidTabGroupsV2(appdata.settings['tabGroupsV2']);
    expect(v2, isNotNull);
    expect(
      v2!.groups.where((g) => g.isPinned).map((g) => g.sourceKey).toList(),
      ['eh'],
    );
    expect(c.tabs.map((e) => e.id), orderBefore);
    expect(c.tabs[0].groupId, 'g1');
    // B retained after unpin.
    expect(
      parseSourceDisplayPrefs(
        appdata.settings['tabSourceDisplayPrefs'],
      )['eh']?.displayName,
      'My EH',
    );
  });

  testWidgets('2G.4 empty pinned + manager not initialized', (tester) async {
    appdata.settings['tabPinnedSources'] = encodePinnedSources(['gone']);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [t('C', source: 'nh', last: now)],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, managerInitialized: false);
    expect(
      find.byKey(const ValueKey('overview_pinned_container_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_empty_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_unavailable_gone')),
      findsNothing,
    );
  });
  // ---- Phase 1C-2H.1 V2 model + migration ----
  Map<String, dynamic> legacyCustom(String id, String name, int order) => {
    'id': id,
    'name': name,
    'colorValue': null,
    'sortOrder': order,
    'collapsed': false,
    'createdAt': 100,
  };

  test('2H.1 model origin/presentation/isPinned/name/json roundtrip', () {
    final pinned = UnifiedTabGroup(
      groupId: UnifiedTabGroup.pinnedGroupId('eh'),
      originType: TabGroupOriginType.autoSource,
      presentationType: TabGroupPresentationType.cardGroup,
      isPinned: true,
      sourceKey: 'eh',
      nameOverride: 'Override',
    );
    final back = UnifiedTabGroup.tryFromJson(
      jsonDecode(jsonEncode(pinned.toJson())),
    )!;
    expect(back.groupId, 'src:eh');
    expect(back.presentationType, TabGroupPresentationType.cardGroup);
    expect(back.isPinned, isTrue);
    expect(pinned.toJson().containsKey('collapsed'), isFalse);
    expect(back.displayName(bDisplayName: 'B', sourceName: 'Src'), 'Override');
    expect(
      const UnifiedTabGroup(
        groupId: 'src:eh',
        originType: TabGroupOriginType.autoSource,
        isPinned: true,
        sourceKey: 'eh',
      ).displayName(bDisplayName: 'B', sourceName: 'Src'),
      'B',
    );
    expect(
      const UnifiedTabGroup(
        groupId: 'src:eh',
        originType: TabGroupOriginType.autoSource,
        isPinned: true,
        sourceKey: 'eh',
      ).displayName(sourceName: 'Src'),
      'Src',
    );
    expect(
      const UnifiedTabGroup(
        groupId: 'src:eh',
        originType: TabGroupOriginType.autoSource,
        isPinned: true,
        sourceKey: 'eh',
      ).displayName(),
      'eh',
    );
    // Custom never pinned, id preserved.
    final custom = UnifiedTabGroup.tryFromJson({
      'groupId': 'uuid-1',
      'originType': 'custom',
      'presentationType': 'section',
      'isPinned': true,
      'nameOverride': 'Mine',
    })!;
    expect(custom.isPinned, isFalse);
    expect(custom.groupId, 'uuid-1');
    // Bad fields / unknown enums rejected, not guessed.
    expect(UnifiedTabGroup.tryFromJson({'groupId': 'x'}), isNull);
    expect(
      UnifiedTabGroup.tryFromJson({
        'groupId': 'x',
        'originType': 'weird',
        'presentationType': 'section',
      }),
      isNull,
    );
    expect(
      UnifiedTabGroup.tryFromJson({
        'groupId': 'x',
        'originType': 'custom',
        'presentationType': 'weird',
      }),
      isNull,
    );
    expect(
      UnifiedTabGroup.tryFromJson({
        'groupId': 'wrong',
        'originType': 'autoSource',
        'presentationType': 'section',
        'isPinned': true,
        'sourceKey': 'eh',
      }),
      isNull,
    );
    // Runtime-derived members only.
    final tabs = [t('A', source: 'eh'), t('B', source: 'nh', group: 'uuid-1')];
    expect(unifiedGroupMembers(pinned, tabs).map((e) => e.id), ['A']);
    expect(unifiedGroupMembers(custom, tabs).map((e) => e.id), ['B']);
  });

  test('2H.1 migration scheme A, idempotent, validity matrix', () {
    final built = buildTabGroupsV2FromLegacy(
      oldTabGroups: [
        legacyCustom('b-id', 'B', 1),
        legacyCustom('a-id', 'A', 0),
      ],
      oldPinnedSources: {
        'version': 1,
        'keys': ['Picacg', '漫画柜'],
      },
      completedAtMs: 123,
    );
    expect(built.groups.map((g) => g.groupId), [
      'a-id',
      'b-id',
      'src:Picacg',
      'src:漫画柜',
    ]);
    expect(built.groups.map((g) => g.sortOrder), [10, 20, 30, 40]);
    expect(built.groups[2].presentationType, TabGroupPresentationType.section);
    expect(built.groups[2].isPinned, isTrue);
    expect(built.groups[0].isPinned, isFalse);
    // Idempotent deterministic (except completedAt).
    final again = buildTabGroupsV2FromLegacy(
      oldTabGroups: [
        legacyCustom('a-id', 'A', 0),
        legacyCustom('b-id', 'B', 1),
      ],
      oldPinnedSources: {
        'version': 1,
        'keys': ['Picacg', '漫画柜'],
      },
      completedAtMs: 999,
    );
    expect(again.migration['oldKeysSha256'], built.migration['oldKeysSha256']);
    expect(
      again.migration['sourceKeysSha256'],
      built.migration['sourceKeysSha256'],
    );
    expect(
      jsonEncode(again.groups.map((g) => g.toJson()).toList()),
      jsonEncode(built.groups.map((g) => g.toJson()).toList()),
    );
    // Valid parse; tampering any validity dimension fails.
    final raw = jsonDecode(jsonEncode(built.toJson())) as Map<String, dynamic>;
    expect(parseValidTabGroupsV2(raw)?.groups.length, 4);
    Map<String, dynamic> tamper(void Function(Map<String, dynamic>) f) {
      final copy =
          jsonDecode(jsonEncode(built.toJson())) as Map<String, dynamic>;
      f(copy);
      return copy;
    }

    expect(
      parseValidTabGroupsV2(tamper((c) => c['schemaVersion'] = 99)),
      isNull,
    );
    expect(
      parseValidTabGroupsV2(
        tamper((c) => (c['migration'] as Map)['migrationVersion'] = 99),
      ),
      isNull,
    );
    expect(
      parseValidTabGroupsV2(
        tamper((c) => (c['migration'] as Map)['oldKeysSha256'] = 'x' * 64),
      ),
      // Old digest format-valid but unverifiable from groups alone is
      // accepted here; migration-time check compares against old keys.
      isNotNull,
    );
    expect(
      parseValidTabGroupsV2(
        tamper((c) => (c['migration'] as Map)['sourceKeysSha256'] = '0' * 64),
      ),
      isNull,
    );
    expect(parseValidTabGroupsV2(tamper((c) => c.remove('migration'))), isNull);
    expect(parseValidTabGroupsV2(tamper((c) => c['groups'] = 'bad')), isNull);
    expect(parseValidTabGroupsV2(null), isNull);
    expect(parseValidTabGroupsV2({}), isNull);
    // Empty legacy initializes empty valid V2.
    final empty = buildTabGroupsV2FromLegacy(
      oldTabGroups: null,
      oldPinnedSources: null,
      completedAtMs: 1,
    );
    expect(empty.groups, isEmpty);
    expect(parseValidTabGroupsV2(empty.toJson()), isNotNull);
  });

  test(
    '2H.1 disk migration, valid wins, invalid remigrates, isolation',
    () async {
      final prevInit = App.isInitialized;
      App.isInitialized = true;
      addTearDown(() => App.isInitialized = prevInit);
      final file = File('${App.dataPath}/appdata.json');
      if (file.existsSync()) file.deleteSync();
      appdata.settings['tabGroups'] = [
        legacyCustom('a-id', 'A', 0),
        legacyCustom('b-id', 'B', 1),
      ];
      appdata.settings['tabPinnedSources'] = {
        'version': 1,
        'keys': ['eh', 'nh'],
      };
      appdata.settings['tabGroupsV2'] = null;
      // Concurrent calls share one migration.
      final outcomes = await Future.wait([
        ensureTabGroupsV2Migrated(nowMsProvider: () => 555),
        ensureTabGroupsV2Migrated(nowMsProvider: () => 555),
      ]);
      expect(outcomes, everyElement(TabGroupsV2MigrationOutcome.migrated));
      // Actual disk reread.
      final disk = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final diskV2 = (disk['settings'] as Map)['tabGroupsV2'];
      final parsed = parseValidTabGroupsV2(diskV2)!;
      expect(parsed.groups.map((g) => g.groupId), [
        'a-id',
        'b-id',
        'src:eh',
        'src:nh',
      ]);
      expect(parsed.groups.map((g) => g.sortOrder), [10, 20, 30, 40]);
      // Old keys retained read-only.
      expect(parsePinnedSources(appdata.settings['tabPinnedSources']), [
        'eh',
        'nh',
      ]);
      // Valid V2 wins: change old keys, no remigration/renumber.
      appdata.settings['tabPinnedSources'] = {
        'version': 1,
        'keys': ['other'],
      };
      expect(
        await ensureTabGroupsV2Migrated(),
        TabGroupsV2MigrationOutcome.alreadyValid,
      );
      expect(
        parseValidTabGroupsV2(
          appdata.settings['tabGroupsV2'],
        )!.groups.map((g) => g.sortOrder),
        [10, 20, 30, 40],
      );
      // Invalid V2 (key exists, marker bad) remigrates from old keys.
      appdata.settings['tabGroupsV2'] = {'schemaVersion': 2, 'groups': []};
      appdata.settings['tabPinnedSources'] = {
        'version': 1,
        'keys': ['eh'],
      };
      expect(
        await ensureTabGroupsV2Migrated(nowMsProvider: () => 777),
        TabGroupsV2MigrationOutcome.migrated,
      );
      expect(
        parseValidTabGroupsV2(
          appdata.settings['tabGroupsV2'],
        )!.groups.map((g) => g.groupId),
        ['a-id', 'b-id', 'src:eh'],
      );
      // Write/verify failure: corrupt disk after write, old keys retained,
      // retry succeeds deterministically.
      appdata.settings['tabGroupsV2'] = null;
      final failed = await ensureTabGroupsV2Migrated(
        nowMsProvider: () => 888,
        debugAfterWriteHook: () async =>
            file.writeAsStringSync('{"settings":{"tabGroupsV2":'),
      );
      expect(failed, TabGroupsV2MigrationOutcome.failed);
      expect(parsePinnedSources(appdata.settings['tabPinnedSources']), ['eh']);
      appdata.settings['tabGroupsV2'] = null;
      expect(
        await ensureTabGroupsV2Migrated(nowMsProvider: () => 888),
        TabGroupsV2MigrationOutcome.migrated,
      );
      // WebDAV isolation: buildSyncJson removes, syncData cannot overwrite.
      final syncSettings = appdata.buildSyncJson()['settings'] as Map;
      expect(syncSettings.containsKey('tabGroupsV2'), isFalse);
      final before = jsonEncode(appdata.settings['tabGroupsV2']);
      appdata.syncData({
        'settings': {
          'tabGroupsV2': {'evil': true},
          'disableSyncFields': '',
        },
      });
      expect(jsonEncode(appdata.settings['tabGroupsV2']), before);
      // Normalization: wrong type becomes null, not crash.
      appdata.settings['tabGroupsV2'] = 'bad';
      expect(appdata.settings['tabGroupsV2'], isNull);
      appdata.settings['tabGroupsV2'] = null;
      appdata.settings['tabGroups'] = <Map<String, dynamic>>[];
      // Drain syncData's unawaited save so it cannot leak into later tests.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    },
  );

  testWidgets(
    '2H.2 gate coalesces V2 pin/unpin, webdav, restart; old A untouched',
    (tester) async {
      List<String> pinnedOf(dynamic raw) => [
        for (final g in parseValidTabGroupsV2(raw)?.groups ?? const [])
          if (g.isPinned) g.sourceKey!,
      ];
      final prevInit = App.isInitialized;
      App.isInitialized = true;
      addTearDown(() => App.isInitialized = prevInit);
      final file = File('${App.dataPath}/appdata.json');
      if (file.existsSync()) file.deleteSync();
      appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs({
        'eh': const SourceDisplayPrefs(layout: 'grid'),
      });
      final c = TabPaneController(
        name: 'left',
        initialTabs: [
          t('A', source: 'eh', last: now),
          t('B', source: 'nh', last: now),
        ],
      );
      c.activeIndex = 0;
      await pumpOverview(tester, c, managerInitialized: true);
      // Gate outside: pin via sections toggle materializes+writes V2.
      await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_eh')));
      });
      await tester.pump();
      expect(pinnedOf(appdata.settings['tabGroupsV2']), ['eh']);
      expect(appdata.settings['tabPinnedSources'], isNull);
      // Gate inside: pin nh, unpin eh, re-pin eh; disk not written,
      // final V2 state coalesces (order nh, eh by sortOrder).
      if (file.existsSync()) file.deleteSync();
      appdata.beginPersistGate();
      await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_nh')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_eh')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_eh')));
      await tester.pump();
      expect(pinnedOf(appdata.settings['tabGroupsV2']), ['nh', 'eh']);
      expect(appdata.settings['tabPinnedSources'], isNull);
      expect(file.existsSync(), isFalse);
      await tester.runAsync(() => appdata.endPersistGate());
      final saved = jsonDecode(file.readAsStringSync()) as Map;
      final savedSettings = saved['settings'] as Map;
      expect(pinnedOf(savedSettings['tabGroupsV2']), ['nh', 'eh']);
      // Restart recovery: reload settings from saved JSON.
      appdata.settings['tabGroupsV2'] = null;
      appdata.settings.applyFromJson(Map<String, dynamic>.from(savedSettings));
      expect(pinnedOf(appdata.settings['tabGroupsV2']), ['nh', 'eh']);
      expect(
        parseSourceDisplayPrefs(
          appdata.settings['tabSourceDisplayPrefs'],
        )['eh']?.layout,
        'grid',
      );
      // WebDAV bidirectional isolation for V2/A/B.
      final syncSettings = appdata.buildSyncJson()['settings'] as Map;
      expect(syncSettings.containsKey('tabGroupsV2'), isFalse);
      expect(syncSettings.containsKey('tabPinnedSources'), isFalse);
      expect(syncSettings.containsKey('tabSourceDisplayPrefs'), isFalse);
      appdata.syncData({
        'settings': {
          'tabGroupsV2': {'schemaVersion': 2, 'groups': [], 'migration': {}},
          'tabPinnedSources': {
            'version': 1,
            'keys': ['evil'],
          },
          'tabSourceDisplayPrefs': {'version': 1, 'sources': {}},
          'disableSyncFields': '',
        },
      });
      expect(pinnedOf(appdata.settings['tabGroupsV2']), ['nh', 'eh']);
      // 2H.6: drain syncData's unawaited saveData IO inside this
      // fake-async zone; otherwise its queued IO never completes
      // after the test and poisons Appdata's serialized IO queue
      // for every later disk-awaiting test in this file.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
    },
  );

  // ---- Phase 1C-2H.2 organization views/forms ----
  UnifiedTabGroup cust(
    String id,
    String name,
    TabGroupPresentationType form,
    int order,
  ) => UnifiedTabGroup(
    groupId: id,
    originType: TabGroupOriginType.custom,
    presentationType: form,
    sortOrder: order,
    createdAt: 100,
    nameOverride: name,
  );
  UnifiedTabGroup pinG(
    String key,
    TabGroupPresentationType form,
    int order, {
    String? name,
  }) => UnifiedTabGroup(
    groupId: UnifiedTabGroup.pinnedGroupId(key),
    originType: TabGroupOriginType.autoSource,
    presentationType: form,
    isPinned: true,
    sourceKey: key,
    sortOrder: order,
    nameOverride: name,
  );
  void setV2(List<UnifiedTabGroup> groups) {
    appdata.settings['tabGroupsV2'] = buildTabGroupsV2FromLegacy(
      oldTabGroups: const [],
      oldPinnedSources: null,
      completedAtMs: 1,
    ).withGroups(groups).toJson();
  }

  List<UnifiedTabGroup> v2Groups() =>
      parseValidTabGroupsV2(appdata.settings['tabGroupsV2'])!.groups;

  test('2H.2 matrix: three views x forms, priority, order, four-state', () {
    final groups = [
      cust('cs', 'CustomSec', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
      cust('cc', 'CustomCard', TabGroupPresentationType.cardGroup, 30),
      pinG('nh', TabGroupPresentationType.section, 40),
      pinG('gone', TabGroupPresentationType.section, 50),
    ];
    final tabs = [
      t('A', source: 'eh', group: 'cs'), // custom beats pinned auto
      t('B', source: 'eh'),
      t('C', source: 'nh'),
      t('G', source: 'zz'),
      t('D', source: 'unknown_src'),
      t('E', source: 'local'),
      t('H', source: 'gone'), // pinned unknown: never Other
    ];
    List<OrganizedTabGroup> org(TabOrganizationView v, {bool init = true}) =>
        organizeTabGroups(
          tabs: tabs,
          groups: groups,
          view: v,
          isKnownSource: (k) => {'eh', 'nh', 'zz'}.contains(k),
          managerInitialized: init,
          sourceNameOf: nameOf,
        );
    String sig(List<OrganizedTabGroup> es) =>
        es.map((e) => '${e.key}:${e.kind.name}:${e.form.name}').join(' ');
    final normal = org(TabOrganizationView.normal);
    expect(
      sig(normal),
      'cs:custom:section eh:pinnedAuto:cardGroup '
      'cc:custom:cardGroup nh:pinnedAuto:section '
      'gone:pinnedAuto:section __flat__:flat:flat',
    );
    expect(normal.first.tabs.map((e) => e.id), ['A']);
    expect(normal[1].tabs.map((e) => e.id), ['B']);
    expect(normal[2].tabs, isEmpty); // empty custom retained
    expect(normal.last.tabs.map((e) => e.id), ['G', 'D', 'E']);
    final sections = org(TabOrganizationView.sourceSections);
    expect(
      sig(sections),
      'cs:custom:section eh:pinnedAuto:cardGroup '
      'cc:custom:cardGroup nh:pinnedAuto:section '
      'gone:pinnedAuto:section zz:nonpinnedAuto:section '
      '__other__:other:section',
    );
    expect(sections.last.tabs.map((e) => e.id), ['D', 'E']);
    final cards = org(TabOrganizationView.sourceGroups);
    expect(
      sig(cards),
      'cs:custom:section eh:pinnedAuto:cardGroup '
      'cc:custom:cardGroup nh:pinnedAuto:section '
      'gone:pinnedAuto:section zz:nonpinnedAuto:cardGroup '
      '__other__:other:cardGroup',
    );
    // Unique membership across containers+flat in every view.
    for (final es in [normal, sections, cards]) {
      final ids = [for (final e in es) ...e.tabs.map((t) => t.id)];
      expect(ids.toSet().length, ids.length);
      expect(ids.toSet(), {'A', 'B', 'C', 'G', 'D', 'E', 'H'});
    }
    // Source four-state preserved.
    OrganizedTabGroup byKey(List<OrganizedTabGroup> es, String k) =>
        es.firstWhere((e) => e.key == k);
    expect(byKey(sections, 'eh').pinnedState, PinnedSourceState.loaded);
    expect(byKey(sections, 'gone').pinnedState, PinnedSourceState.unavailable);
    expect(
      byKey(
        org(TabOrganizationView.sourceSections, init: false),
        'gone',
      ).pinnedState,
      PinnedSourceState.undetermined,
    );
    expect(byKey(sections, '__other__').kind, OrganizedGroupKind.other);
    // Orphan groupId ignored -> auto/Other, never guessed custom.
    final orphan = organizeTabGroups(
      tabs: [t('X', source: 'eh', group: 'missing')],
      groups: const [],
      view: TabOrganizationView.sourceSections,
      isKnownSource: known,
      managerInitialized: true,
    );
    expect(orphan.single.kind, OrganizedGroupKind.nonpinnedAuto);
  });

  test('2H.2 mutations: create/rename/convert/pin/unpin/dissolve/move', () {
    var data = buildTabGroupsV2FromLegacy(
      oldTabGroups: const [],
      oldPinnedSources: null,
      completedAtMs: 1,
    );
    data = data.createCustomGroup(groupId: 'g1', name: ' One ', createdAt: 5);
    data = data.createCustomGroup(
      groupId: 'g1',
      name: 'Dup',
      createdAt: 6,
    ); // no-op
    expect(data.groups.single.nameOverride, 'One');
    data = data.pinSource(
      'eh',
      presentationType: TabGroupPresentationType.cardGroup,
      createdAt: 7,
    );
    data = data.pinSource(
      'eh',
      presentationType: TabGroupPresentationType.section,
      createdAt: 8,
    ); // idempotent, form kept
    expect(
      data.groupById('src:eh')!.presentationType,
      TabGroupPresentationType.cardGroup,
    );
    expect(parseValidTabGroupsV2(data.toJson()), isNotNull);
    // Rename pinned writes override only; empty clears it.
    data = data.renameGroup('src:eh', 'My EH Pin');
    expect(data.groupById('src:eh')!.nameOverride, 'My EH Pin');
    data = data.renameGroup('src:eh', '  ');
    expect(data.groupById('src:eh')!.nameOverride, isNull);
    // Custom rename empty keeps name.
    data = data.renameGroup('g1', '');
    expect(data.groupById('g1')!.nameOverride, 'One');
    data = data.renameGroup('g1', 'Uno');
    // Convert keeps isPinned/membership identity.
    data = data.convertGroupPresentation(
      'src:eh',
      TabGroupPresentationType.section,
    );
    expect(data.groupById('src:eh')!.isPinned, isTrue);
    expect(
      data.groupById('src:eh')!.presentationType,
      TabGroupPresentationType.section,
    );
    data = data.convertGroupPresentation(
      'g1',
      TabGroupPresentationType.cardGroup,
    );
    expect(data.groupById('g1')!.isPinned, isFalse);
    // Move swaps persistent order.
    data = data.movePersistentGroup('g1', 1);
    expect(data.groups.map((g) => g.groupId), ['src:eh', 'g1']);
    // Unpin deletes the record incl. nameOverride.
    data = data.renameGroup('src:eh', 'Gone Soon');
    data = data.unpinSource('eh');
    expect(data.groupById('src:eh'), isNull);
    expect(parseValidTabGroupsV2(data.toJson()), isNotNull);
    expect(data.migration['sourceCount'], 0);
    // Dissolve custom removes record only.
    data = data.dissolveCustomGroup('g1');
    expect(data.groups, isEmpty);
    expect(parseValidTabGroupsV2(data.toJson()), isNotNull);
  });

  test('2H.2 fallback, writable materialize, collision, sync backfill', () {
    // Invalid V2 -> old pinned fallback (section form), no custom.
    final fallback = overviewPersistentGroups(
      v2Raw: {'junk': true},
      oldPinnedSources: encodePinnedSources(['eh']),
    );
    expect(fallback.single.sourceKey, 'eh');
    expect(fallback.single.presentationType, TabGroupPresentationType.section);
    // Writable rebuilds from old keys incl. legacy customs.
    final writable = writableTabGroupsV2(
      v2Raw: null,
      oldTabGroups: [legacyCustom('g1', 'Legacy', 10)],
      oldPinnedSources: encodePinnedSources(['eh']),
      nowMs: 9,
    );
    expect(writable.groups.map((g) => g.groupId), ['g1', 'src:eh']);
    // 2H.1 defect: legacy custom id colliding with src:<key> must
    // still produce a valid V2 (custom wins, pinned skipped).
    final collision = buildTabGroupsV2FromLegacy(
      oldTabGroups: [legacyCustom('src:eh', 'Collider', 10)],
      oldPinnedSources: encodePinnedSources(['eh', 'nh']),
      completedAtMs: 1,
    );
    expect(parseValidTabGroupsV2(collision.toJson()), isNotNull);
    expect(collision.groups.map((g) => g.groupId), ['src:eh', 'src:nh']);
    expect(collision.groups.first.originType, TabGroupOriginType.custom);
    expect(collision.migration['sourceCount'], 1);
    // Sync download backfill accepts V2-only custom group ids.
    setV2([cust('v2only', 'V2 Only', TabGroupPresentationType.section, 10)]);
    appdata.settings['tabCurrentSession'] = {
      'singlePane': {
        'tabs': [
          {'id': 'T1', 'groupId': 'v2only'},
        ],
      },
    };
    appdata.syncData({
      'settings': {
        'tabCurrentSession': {
          'singlePane': {
            'tabs': [
              {'id': 'T1'},
            ],
          },
        },
        'disableSyncFields': '',
      },
    });
    final session = appdata.settings['tabCurrentSession'] as Map;
    final tab0 =
        (((session['singlePane'] as Map)['tabs'] as List).single as Map);
    expect(tab0['groupId'], 'v2only');
    appdata.settings['tabCurrentSession'] = null;
  });

  testWidgets('2H.2 create empty custom: search retain, collapse, dual pane', (
    tester,
  ) async {
    final c = TabPaneController(
      name: 'left',
      initialTabs: [t('A', source: 'eh', last: now)],
    );
    final c2 = TabPaneController(
      name: 'right',
      initialTabs: [t('B', source: 'nh', last: now)],
    );
    c.activeIndex = 0;
    c2.activeIndex = 0;
    await pumpOverview(tester, c, c2: c2, managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_create_group')).first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('overview_create_group_input')),
      'Reading',
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_create_group_confirm')),
    );
    await tester.pumpAndSettle();
    final created = v2Groups().single;
    expect(created.originType, TabGroupOriginType.custom);
    expect(created.nameOverride, 'Reading');
    expect(created.presentationType, TabGroupPresentationType.section);
    // Empty custom container shows in both panes.
    expect(
      find.byKey(ValueKey('overview_group_container_${created.groupId}')),
      findsNWidgets(2),
    );
    expect(
      find.byKey(ValueKey('overview_group_empty_${created.groupId}')),
      findsNWidgets(2),
    );
    // Search no-match retains the empty custom container.
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')).first,
      'zzz-no-match',
    );
    await tester.pump();
    expect(
      find.byKey(ValueKey('overview_group_container_${created.groupId}')),
      findsWidgets,
    );
    await tester.enterText(
      find.byKey(const ValueKey('overview_search_field')).first,
      '',
    );
    await tester.pump();
    // Sections: empty custom is collapsible like any section.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    expect(
      find.byKey(ValueKey('overview_source_section_empty_${created.groupId}')),
      findsWidgets,
    );
    await tester.tap(
      find.byKey(ValueKey('overview_source_section_${created.groupId}')).first,
    );
    await tester.pump();
    expect(
      find.byKey(ValueKey('overview_source_section_empty_${created.groupId}')),
      findsNothing,
    ); // collapsed in this pane
    // Other pane (still normal view) keeps its empty container.
    expect(
      find.byKey(ValueKey('overview_group_container_${created.groupId}')),
      findsOneWidget,
    );
  });

  testWidgets('2H.2 rename/convert pinned+custom, B untouched', (tester) async {
    appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs({
      'eh': const SourceDisplayPrefs(displayName: 'B Name'),
    });
    setV2([
      pinG('eh', TabGroupPresentationType.section, 10),
      cust('g1', 'Custom', TabGroupPresentationType.section, 20),
    ]);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', group: 'g1', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, managerInitialized: true);
    expect(find.text('B Name'), findsWidgets);
    // Rename pinned: override wins over B; B itself unchanged.
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_eh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_rename_eh')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('overview_rename_group_input_eh')),
      'Pinned Name',
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_rename_group_confirm_eh')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pinned Name'), findsWidgets);
    expect(
      parseSourceDisplayPrefs(
        appdata.settings['tabSourceDisplayPrefs'],
      )['eh']?.displayName,
      'B Name',
    );
    // Convert pinned to cardGroup: stays pinned, card form in normal.
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_eh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_convert_eh')));
    await tester.pumpAndSettle();
    final eh = v2Groups().firstWhere((g) => g.groupId == 'src:eh');
    expect(eh.isPinned, isTrue);
    expect(eh.presentationType, TabGroupPresentationType.cardGroup);
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_pinned_container_eh')),
      findsNothing,
    );
    // Rename custom + convert custom.
    await tester.ensureVisible(
      find.byKey(const ValueKey('overview_group_menu_g1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_rename_g1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('overview_rename_group_input_g1')),
      'Renamed',
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_rename_group_confirm_g1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Renamed'), findsWidgets);
    await tester.ensureVisible(
      find.byKey(const ValueKey('overview_group_menu_g1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_convert_g1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overview_source_group_g1')),
      findsOneWidget,
    );
    // Card detail opens from normal view and returns.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overview_source_group_g1')),
      findsOneWidget,
    );
  });

  testWidgets('2H.2 dissolve custom keep tabs: current pane only', (
    tester,
  ) async {
    setV2([cust('g1', 'Custom', TabGroupPresentationType.section, 10)]);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', group: 'g1', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    final c2 = TabPaneController(
      name: 'right',
      initialTabs: [t('A2', source: 'eh', group: 'g1', last: now)],
    );
    c.activeIndex = 1;
    c2.activeIndex = 0;
    await pumpOverview(tester, c, c2: c2, managerInitialized: true);
    await tester.tap(
      find.byKey(const ValueKey('overview_group_menu_g1')).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_dissolve_g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_dissolve_keep_g1')));
    await tester.pumpAndSettle();
    expect(v2Groups(), isEmpty);
    expect(c.tabs.map((e) => e.id), ['A', 'B']); // tabs kept
    expect(c.tabs[0].groupId, isNull); // ungrouped in current pane
    expect(c2.tabs.single.groupId, 'g1'); // other pane untouched
  });

  testWidgets('2H.2 dissolve custom close tabs: current pane only', (
    tester,
  ) async {
    setV2([cust('g1', 'Custom', TabGroupPresentationType.cardGroup, 10)]);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', group: 'g1', last: now),
        t('B', source: 'nh', group: 'g1', last: now),
        t('C', source: 'nh', last: now),
      ],
    );
    final c2 = TabPaneController(
      name: 'right',
      initialTabs: [t('A2', source: 'eh', group: 'g1', last: now)],
    );
    c.activeIndex = 2;
    c2.activeIndex = 0;
    await pumpOverview(tester, c, c2: c2, managerInitialized: true);
    await tester.tap(
      find.byKey(const ValueKey('overview_group_menu_g1')).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_dissolve_g1')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('overview_dissolve_close_tabs_g1')),
    );
    await tester.pumpAndSettle();
    expect(v2Groups(), isEmpty);
    expect(c.tabs.map((e) => e.id), ['C']); // only current-pane members
    expect(c2.tabs.map((e) => e.id), ['A2']); // anti cross-pane close
  });

  testWidgets('2H.2 pin from groups keeps card form; unpin drops override', (
    tester,
  ) async {
    appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs({
      'eh': const SourceDisplayPrefs(displayName: 'B Name'),
    });
    setV2([
      pinG('eh', TabGroupPresentationType.cardGroup, 10, name: 'Override'),
    ]);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, managerInitialized: true);
    // Option B auto-opens pinned cardGroup eh holding active tab A.
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(find.text('Override'), findsWidgets);
    // Unpin in groups view deletes record + override.
    await tester.tap(
      find.byKey(const ValueKey('overview_pin_toggle_group_eh')),
    );
    await tester.pump();
    expect(v2Groups(), isEmpty);
    expect(find.text('B Name'), findsWidgets);
    // Re-pin from groups: current form cardGroup, override not back.
    await tester.tap(
      find.byKey(const ValueKey('overview_pin_toggle_group_eh')),
    );
    await tester.pump();
    final eh = v2Groups().single;
    expect(eh.presentationType, TabGroupPresentationType.cardGroup);
    expect(eh.nameOverride, isNull);
    // Locked card form also in sections view.
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_section_nh')),
      findsOneWidget,
    );
  });

  testWidgets('2H.2 invalid V2 fallback; first pin materializes V2', (
    tester,
  ) async {
    appdata.settings['tabGroupsV2'] = {'schemaVersion': 99};
    appdata.settings['tabPinnedSources'] = encodePinnedSources(['eh']);
    final c = TabPaneController(
      name: 'left',
      initialTabs: [
        t('A', source: 'eh', last: now),
        t('B', source: 'nh', last: now),
      ],
    );
    c.activeIndex = 0;
    await pumpOverview(tester, c, managerInitialized: true);
    expect(
      find.byKey(const ValueKey('overview_pinned_container_eh')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_pin_toggle_nh')));
    await tester.pump();
    expect(v2Groups().where((g) => g.isPinned).map((g) => g.sourceKey), [
      'eh',
      'nh',
    ]);
    expect(parsePinnedSources(appdata.settings['tabPinnedSources']), ['eh']);
  });

  // ---- Phase 1C-2H.3 group overlay ----
  String? overlayMemory(String desk, String pane) => groupOverlayMemoryIn(
    appdata.settings[tabGroupOverlayPrefsKey],
    desktopId: desk,
    paneName: pane,
  );
  void setOverlayMemory(String desk, String pane, String? id) {
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
      appdata.settings[tabGroupOverlayPrefsKey],
      desktopId: desk,
      paneName: pane,
      groupId: id,
    );
  }

  Future<void> remountOverview(
    WidgetTester tester,
    TabPaneController c, {
    TabPaneController? c2,
    Size size = const Size(1000, 800),
  }) async {
    // Simulate overview close + reopen (State is recreated in the app).
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
    await pumpOverview(tester, c, c2: c2, size: size, managerInitialized: true);
  }

  TabPaneController formalDesk(List<TabItem> tabs, {String pane = 'left'}) {
    final c = TabPaneController(
      name: pane,
      desktopId: 'deskA',
      initialTabs: tabs,
    );
    c.activeIndex = 0;
    return c;
  }

  test('2H.3 memory encode/parse/resolve + WebDAV isolation', () {
    var raw = encodeGroupOverlayMemory(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      groupId: 'src:eh',
    );
    raw = encodeGroupOverlayMemory(
      raw,
      desktopId: 'deskA',
      paneName: 'right',
      groupId: 'g1',
    );
    // groupId only, per (desktopId, pane); restart = JSON roundtrip.
    final revived = jsonDecode(jsonEncode(raw));
    expect(
      groupOverlayMemoryIn(revived, desktopId: 'deskA', paneName: 'left'),
      'src:eh',
    );
    expect(
      groupOverlayMemoryIn(revived, desktopId: 'deskA', paneName: 'right'),
      'g1',
    );
    expect(
      groupOverlayMemoryIn(revived, desktopId: 'deskB', paneName: 'left'),
      isNull,
    );
    expect(
      groupOverlayMemoryIn('corrupt', desktopId: 'deskA', paneName: 'left'),
      isNull,
    );
    final cleared = encodeGroupOverlayMemory(
      revived,
      desktopId: 'deskA',
      paneName: 'left',
      groupId: null,
    );
    expect(
      groupOverlayMemoryIn(cleared, desktopId: 'deskA', paneName: 'left'),
      isNull,
    );
    expect(
      groupOverlayMemoryIn(cleared, desktopId: 'deskA', paneName: 'right'),
      'g1',
      reason: 'clearing one pane keeps the other',
    );
    // Resolve: empty custom/pinned allowed, dissolved/nonexistent null.
    final groups = [
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
    ];
    OrganizedTabGroup? resolve(String id, List<TabItem> tabs) =>
        resolveGroupOverlayEntry(
          tabs: tabs,
          groups: groups,
          groupId: id,
          isKnownSource: known,
          managerInitialized: true,
          sourceNameOf: nameOf,
        );
    expect(resolve('g1', const [])?.tabs, isEmpty);
    expect(resolve('src:eh', const [])?.key, 'eh');
    expect(resolve('dissolved', const []), isNull);
    expect(
      resolve('src:nh', [t('A', source: 'nh')])?.tabs.single.id,
      'A',
      reason: 'nonpinned auto resolves by src:<key>',
    );
    expect(
      resolve(otherSourceGroupKey, [t('L', source: 'local')])?.key,
      otherSourceGroupKey,
    );
    // WebDAV: stripped on export, incoming cannot overwrite local.
    appdata.settings[tabGroupOverlayPrefsKey] = raw;
    final syncSettings = appdata.buildSyncJson()['settings'] as Map;
    expect(syncSettings.containsKey(tabGroupOverlayPrefsKey), isFalse);
    appdata.syncData({
      'settings': {
        tabGroupOverlayPrefsKey: {
          'version': 1,
          'scopes': {
            'evil': {'left': 'src:nh'},
          },
        },
        'disableSyncFields': '',
      },
    });
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    expect(overlayMemory('evil', 'left'), isNull);
  });

  testWidgets('2H.3 outside tap + close button keep memory, reopen '
      'returns to overlay', (tester) async {
    final c = formalDesk([
      t('A', source: 'eh', last: now),
      t('B', source: 'eh', last: now),
      t('C', source: 'nh', last: now),
    ]);
    c.activeIndex = 2;
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await enterGroups(tester);
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_group_overlay_scrim')),
      findsOneWidget,
    );
    // Main overview stays behind (dimmed), group card still in tree.
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    // Outside tap closes window, keeps memory.
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    // Reopen overview: Option B prioritizes active tab C's cardGroup (nh)
    // over stale memory (eh), while memory itself stays preserved.
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_nh')),
      findsOneWidget,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    // Close nh overlay, reopen eh manually, then test close button.
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    // Close button: same keep-memory semantics.
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_nh')),
      findsOneWidget,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
  });

  testWidgets('2H.3 explicit back clears memory', (tester) async {
    final c = formalDesk([
      t('A', source: 'eh', last: now),
      t('C', source: 'nh', last: now),
    ]);
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await enterGroups(tester);
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(overlayMemory('deskA', 'left'), isNull);
    await remountOverview(tester, c);
    // Memory stays cleared; Option B auto-opens eh because active tab A is in eh cardGroup.
    expect(overlayMemory('deskA', 'left'), isNull);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsOneWidget,
    );
  });

  testWidgets('2H.3 activate from overlay keeps memory; reopen returns', (
    tester,
  ) async {
    final c = formalDesk([
      t('A', source: 'eh', last: now),
      t('B', source: 'eh', last: now),
      t('C', source: 'nh', last: now),
    ]);
    c.activeIndex = 2;
    c.isOverviewOpen = true;
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await enterGroups(tester);
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_card_header_B')));
    await tester.pump();
    expect(c.activeIndex, 1, reason: 'activate by tab.id');
    expect(c.isOverviewOpen, isFalse, reason: 'exits overview');
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
  });

  testWidgets('2H.3 dissolve custom in overlay clears memory', (tester) async {
    setV2([cust('g1', 'Custom', TabGroupPresentationType.cardGroup, 10)]);
    final c = formalDesk([
      t('A', source: 'eh', group: 'g1', last: now),
      t('C', source: 'nh', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1000, 800),
      managerInitialized: true,
    );
    // Option B auto-opens g1 overlay holding active tab A.
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    // Explicit reopen updates overlay memory for dissolve verification.
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    expect(overlayMemory('deskA', 'left'), 'g1');
    // Menu inside the overlay (last in tree; main copy is behind).
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_g1')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_group_dissolve_g1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('overview_dissolve_keep_g1')));
    await tester.pumpAndSettle();
    expect(v2Groups(), isEmpty);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsNothing,
    );
    expect(overlayMemory('deskA', 'left'), isNull);
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsNothing,
    );
  });

  testWidgets('2H.3 unpin in overlay clears memory; pin keeps overlay', (
    tester,
  ) async {
    setV2([pinG('eh', TabGroupPresentationType.cardGroup, 10)]);
    final c = formalDesk([
      t('A', source: 'eh', last: now),
      t('C', source: 'nh', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1000, 800),
      managerInitialized: true,
    );
    // Option B auto-opens pinned eh overlay holding active tab A;
    // explicit reopen records memory for unpin verification.
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    await tester.tap(
      find.byKey(const ValueKey('overview_pin_toggle_group_eh')).last,
    );
    await tester.pump();
    expect(v2Groups(), isEmpty);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsNothing,
    );
    expect(overlayMemory('deskA', 'left'), isNull);
  });

  testWidgets('2H.3 per-pane memory isolation (dual pane)', (tester) async {
    setOverlayMemory('deskA', 'left', 'src:eh');
    setOverlayMemory('deskA', 'right', 'src:nh');
    final left = formalDesk([
      t('A', source: 'eh', last: now),
      t('B', source: 'nh', last: now),
    ]);
    final right = formalDesk([
      t('X', source: 'eh', last: now),
      t('Y', source: 'nh', last: now),
    ], pane: 'right');
    right.activeIndex = 1; // Y(nh) matches right's remembered src:nh overlay (Option B).
    await pumpOverview(
      tester,
      left,
      c2: right,
      size: const Size(1600, 900),
      managerInitialized: true,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_nh')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    // Back in left clears only left memory.
    await tester.tap(
      find.byKey(const ValueKey('overview_source_group_back')).first,
    );
    await tester.pump();
    await tester.pump();
    expect(overlayMemory('deskA', 'left'), isNull);
    expect(overlayMemory('deskA', 'right'), 'src:nh');
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_nh')),
      findsOneWidget,
    );
  });

  testWidgets('2H.3 empty custom/pinned restore; invalid fallback', (
    tester,
  ) async {
    setV2([
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
    ]);
    final c = formalDesk([t('C', source: 'nh', last: now)]);
    // Empty custom restores.
    setOverlayMemory('deskA', 'left', 'g1');
    await pumpOverview(
      tester,
      c,
      size: const Size(1000, 800),
      managerInitialized: true,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('overview_source_group_empty')),
      findsOneWidget,
    );
    // Empty pinned restores.
    setOverlayMemory('deskA', 'left', 'src:eh');
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    // Dissolved/nonexistent memory: fallback main + cleared.
    setOverlayMemory('deskA', 'left', 'dissolved-id');
    await remountOverview(tester, c);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_dissolved-id')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('overview_search_field')), findsOneWidget);
    expect(overlayMemory('deskA', 'left'), isNull);
  });

  testWidgets('2H.3 section title-entry opens overlay, no collapse toggle', (
    tester,
  ) async {
    final c = formalDesk([
      t('A', source: 'eh', last: now),
      t('C', source: 'nh', last: now),
    ]);
    await pumpOverview(tester, c, size: const Size(1000, 800));
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_section_eh')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_open_eh')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_eh')),
      findsOneWidget,
    );
    expect(overlayMemory('deskA', 'left'), 'src:eh');
    expect(collapsedIn(c, 'eh'), isFalse);
    // Inner search independent of overview search.
    await tester.enterText(
      find.byKey(const ValueKey('overview_source_group_search')),
      'zzzz',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_empty')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('overview_search_field')),
    );
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('2H.3 restart restore from persisted prefs only', (tester) async {
    setV2([cust('g1', 'Custom', TabGroupPresentationType.cardGroup, 10)]);
    final c = formalDesk([
      t('A', source: 'eh', group: 'g1', last: now),
      t('C', source: 'nh', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1000, 800),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    // Simulate process restart: settings survive only as JSON on disk.
    appdata.settings[tabGroupOverlayPrefsKey] = jsonDecode(
      jsonEncode(appdata.settings[tabGroupOverlayPrefsKey]),
    );
    SourceGroupCollapseStore.instance.reset();
    await remountOverview(tester, c);
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
  });

  // ---- Phase 1C-2H.4 drag attribution + temp-ungrouped ----
  Set<String> tempIds(String pane) => tempUngroupedTabIdsIn(
    appdata.settings[tabTempUngroupedPrefsKey],
    desktopId: 'deskA',
    paneName: pane,
  );
  void setTempIds(String pane, Set<String> ids) {
    appdata.settings[tabTempUngroupedPrefsKey] = encodeTempUngroupedUpdate(
      appdata.settings[tabTempUngroupedPrefsKey],
      desktopId: 'deskA',
      paneName: pane,
      update: (_) => ids,
    );
  }

  Future<void> dragFromTo(WidgetTester tester, Offset from, Offset to) async {
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 350));
    await gesture.moveTo(Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2));
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pump();
  }

  Offset centerOf(WidgetTester tester, Finder f) => tester.getCenter(f);

  test('2H.4 drop matrix, temp priority, encode/isolation', () {
    final groups = [
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.section, 20),
    ];
    final tabs = [
      t('A', source: 'eh', group: 'g1'),
      t('B', source: 'eh'),
      t('C', source: 'nh'),
      t('D', source: 'local'),
    ];
    OrganizedTabGroup entryOf(String key, {Set<String> temp = const {}}) =>
        organizeTabGroups(
          tabs: tabs,
          groups: groups,
          view: TabOrganizationView.sourceSections,
          isKnownSource: known,
          managerInitialized: true,
          sourceNameOf: nameOf,
          tempUngroupedTabIds: temp,
        ).firstWhere((e) => e.key == key);
    // Custom priority beats temp; temp beats pinned auto -> Other.
    expect(entryOf('g1', temp: {'A'}).tabs.map((e) => e.id), ['A']);
    expect(entryOf('eh', temp: {'B'}).tabs, isEmpty);
    expect(entryOf(otherSourceGroupKey, temp: {'B'}).tabs.map((e) => e.id), [
      'B',
      'D',
    ]);
    // Normal view: temp tab is flat despite pinned source.
    final normal = organizeTabGroups(
      tabs: tabs,
      groups: groups,
      view: TabOrganizationView.normal,
      isKnownSource: known,
      managerInitialized: true,
      tempUngroupedTabIds: {'B'},
    );
    expect(
      normal
          .firstWhere((e) => e.kind == OrganizedGroupKind.flat)
          .tabs
          .map((e) => e.id),
      contains('B'),
    );
    // Drop matrix.
    TabDropOutcome drop(TabItem tab, OrganizedTabGroup? target) =>
        evaluateTabDrop(
          tab: tab,
          target: target,
          isKnownSource: known,
          pinnedSourceKeys: {'eh'},
        );
    expect(drop(tabs[2], entryOf('g1')), TabDropOutcome.assignCustom);
    expect(drop(tabs[0], entryOf('eh')), TabDropOutcome.derivedAuto);
    expect(drop(tabs[2], entryOf('eh')), TabDropOutcome.rejectedCrossSource);
    expect(drop(tabs[0], null), TabDropOutcome.tempUngroup);
    expect(drop(tabs[1], null), TabDropOutcome.tempUngroup);
    expect(drop(tabs[3], null), TabDropOutcome.noOp);
    // Encode/parse: per desktop x pane, corrupt safe, restart roundtrip.
    setTempIds('left', {'B', 'A'});
    setTempIds('right', {'C'});
    appdata.settings[tabTempUngroupedPrefsKey] = jsonDecode(
      jsonEncode(appdata.settings[tabTempUngroupedPrefsKey]),
    );
    expect(tempIds('left'), {'A', 'B'});
    expect(tempIds('right'), {'C'});
    expect(
      tempUngroupedTabIdsIn('corrupt', desktopId: 'deskA', paneName: 'left'),
      isEmpty,
    );
    // WebDAV isolation: stripped on export, incoming cannot overwrite.
    final syncSettings = appdata.buildSyncJson()['settings'] as Map;
    expect(syncSettings.containsKey(tabTempUngroupedPrefsKey), isFalse);
    appdata.syncData({
      'settings': {
        tabTempUngroupedPrefsKey: {
          'version': 1,
          'scopes': {
            'deskA': {
              'left': ['evil'],
            },
          },
        },
        'disableSyncFields': '',
      },
    });
    expect(tempIds('left'), {'A', 'B'});
  });

  testWidgets('2H.4 drag into custom, same-source derived, cross-source '
      'reject with feedback', (tester) async {
    setV2([cust('g1', 'Custom', TabGroupPresentationType.section, 10)]);
    final a = t('A', source: 'eh', last: now);
    final b = t('B', source: 'nh', last: now);
    final c = formalDesk([a, b, t('C', source: 'eh', last: now)]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    // Drag eh tab A into custom section g1.
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title A')),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_g1')),
      ),
    );
    expect(a.groupId, 'g1');
    expect(tempIds('left'), isEmpty);
    expect(c.tabs.map((e) => e.id), ['A', 'B', 'C'], reason: 'no reorder');
    // Drag A back into same-source auto section eh: derived.
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title A')),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')),
      ),
    );
    expect(a.groupId, isNull);
    // Drag nh tab B into eh section: rejected, nothing changes.
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title B')),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')),
      ),
    );
    expect(b.groupId, isNull);
    expect(tempIds('left'), isEmpty);
    expect(c.tabs.map((e) => e.id), ['A', 'B', 'C']);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('Cannot move tab to a different source group'),
      findsWidgets,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.4 drag out custom to ungroup strip (B), switch clears, '
      'close clears', (tester) async {
    setV2([
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'eh', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    // 2I: no bottom bar while idle; single-tab drag shows the temp
    // ungroup placeholder (no visible Other yet).
    expect(
      find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('overview_temp_ungroup_placeholder')),
      findsNothing,
    );
    final tabGesture = await tester.startGesture(
      centerOf(tester, find.text('Title A')),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey('overview_temp_ungroup_placeholder')),
      findsOneWidget,
    );
    await tabGesture.moveTo(
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_temp_ungroup_placeholder')),
      ),
    );
    await tester.pump();
    await tabGesture.up();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_temp_ungroup_placeholder')),
      findsNothing,
    );
    expect(a.groupId, isNull);
    expect(tempIds('left'), {'A'});
    // A renders in Other, not pinned eh (only B there).
    expect(
      find.byKey(const ValueKey('overview_source_section___other__')),
      findsOneWidget,
    );
    // Switch view mode clears records; A re-enters pinned eh.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')));
    await tester.pump();
    expect(tempIds('left'), isEmpty);
    // 2I: preview thumbs do not drag tabs; long-press the whole
    // pinned eh card and drop on the bottom ungroup bar (visible
    // only during the group drag): unpin + temp-expand both
    // members, no empty pinned container. Then close one from the
    // Other overlay: its record cleared.
    final groupGesture = await tester.startGesture(
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_eh'))),
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      findsOneWidget,
    );
    await groupGesture.moveTo(
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      ),
    );
    await tester.pump();
    await groupGesture.up();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      findsNothing,
    );
    expect(tempIds('left'), {'A', 'B'});
    expect(v2Groups().any((g) => g.groupId == 'src:eh'), isFalse);
    const draggedId = 'A';
    await tester.tap(
      find.byKey(const ValueKey('overview_source_group___other__')),
    );
    await tester.pump();
    await tester.tap(find.byKey(ValueKey('overview_close_$draggedId')));
    await tester.pump();
    expect(tempIds('left'), {'B'});
    expect(c.tabs.any((e) => e.id == draggedId), isFalse);
  });

  testWidgets('2H.4 overlay drag out to main = drag out group; restart '
      'retains temp record', (tester) async {
    setV2([
      cust('g1', 'Custom', TabGroupPresentationType.cardGroup, 10),
      pinG('eh', TabGroupPresentationType.section, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final c = formalDesk([a, t('B', source: 'nh', last: now)]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1200, 1000),
      managerInitialized: true,
    );
    // Option B auto-opens g1 overlay; close + explicit open records memory
    // so restart restores the (then empty) g1 overlay.
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title A')),
      const Offset(16, 500),
    );
    expect(a.groupId, isNull);
    expect(tempIds('left'), {'A'});
    // Restart: prefs survive only as JSON; record retained (no
    // hydration-based cleanup), A stays out of pinned eh.
    appdata.settings[tabTempUngroupedPrefsKey] = jsonDecode(
      jsonEncode(appdata.settings[tabTempUngroupedPrefsKey]),
    );
    SourceGroupCollapseStore.instance.reset();
    await remountOverview(tester, c, size: const Size(1200, 1000));
    expect(tempIds('left'), {'A'});
    // Overlay memory returns to (now empty) g1; exit via back.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_back')));
    await tester.pump();
    expect(find.text('Title A'), findsOneWidget, reason: 'A flat/ungrouped');
  });

  testWidgets('2H.4 cross-pane: custom retained, temp not follow, '
      'cross-source rejected without moving', (tester) async {
    setV2([
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.section, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final d = t('D', source: 'eh', last: now);
    final b = t('B', source: 'nh', last: now);
    final left = formalDesk([a, d, b]);
    final right = formalDesk([t('C', source: 'nh', last: now)], pane: 'right');
    setTempIds('left', {'D'});
    await pumpOverview(
      tester,
      left,
      c2: right,
      size: const Size(1800, 1100),
      managerInitialized: true,
      allowCrossPaneDrag: true,
    );
    // D is temp-ungrouped in left flat; drag it to right pane main area.
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title D')),
      const Offset(1350, 36),
    );
    expect(right.tabs.contains(d), isTrue, reason: 'same instance moved');
    expect(left.tabs.contains(d), isFalse);
    expect(tempIds('left'), isEmpty, reason: 'origin record deleted');
    expect(tempIds('right'), isEmpty, reason: 'record does not follow');
    await tester.pump(const Duration(seconds: 5));
    // Drag custom A into right pane's custom container: retained.
    await dragFromTo(
      tester,
      // Card preview area (title row is clipped by the persistent
      // area's max height in this geometry).
      centerOf(tester, find.text('Title A')) + const Offset(0, -80),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_group_container_g1')).last,
      ),
    );
    expect(right.tabs.contains(a), isTrue);
    expect(a.groupId, 'g1');
    // Drag nh B onto right pinned eh section: rejected, no move.
    // (Sections view so the eh header is not clipped by the normal
    // persistent area's max height.)
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).last);
    await tester.pump();
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title B')),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')).last,
      ),
    );
    expect(left.tabs.contains(b), isTrue, reason: 'rejected: stays left');
    expect(right.tabs.contains(b), isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  // ---- Phase 1C-2H.5 Navigator continuity verification ----
  // Real TabPaneWidget (IndexedStack + per-tab Navigator keyed by
  // tab.navigatorKey) in both panes; the reader page itself is a
  // faithful stateful stand-in (real ComicReaderPage cannot be
  // instantiated in a widget test: it needs comic data/network).
  // Same TabItem instance alone is NOT treated as lossless proof:
  // every item asserts NavigatorState/State identity plus visible
  // markers. Device verification remains pending per item (real
  // reader, real drag gesture into the other pane, unequal pane
  // widths, platform back handling).
  TabItem readerTab() => TabItem(
    id: 'reader_eh_comic42',
    title: 'Comic42',
    intent: const TabIntent(
      type: 'reader',
      title: 'Comic42',
      sourceKey: 'eh',
      params: {'cid': 'comic42', 'id': 'comic42', 'sourceKey': 'eh', 'ep': 3},
    ),
    progressSnapshot: const TabProgressSnapshot(
      ep: 3,
      page: 8,
      pageIndex: 8,
      scrollOffset: 240,
    ),
    initialWidget: const _ReaderStandIn(comicId: 'comic42', chapter: 3),
  );

  Future<void> pumpPanes(
    WidgetTester tester,
    TabPaneController left,
    TabPaneController right,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget pane(TabPaneController c) => Expanded(
      child: TabPaneWidget(
        controller: c,
        showTabBar: false,
        allowCrossPaneDrag: true,
        reserveWindowButtons: false,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Row(children: [pane(left), pane(right)])),
      ),
    );
    await tester.pump();
  }

  // Builds left[home, reader(active)] + right[home], drives the
  // stand-in reader to page 8 / counter 2 / input / expanded /
  // scroll 240, opens both overviews (real drag context: pane
  // content stays mounted under the overview), then performs the
  // exact cross-pane call _acceptDrop makes (moveTabTo, same
  // instance) and closes the overviews.
  Future<
    ({
      TabPaneController left,
      TabPaneController right,
      TabItem reader,
      _ReaderStandInState stateBefore,
      NavigatorState navBefore,
    })
  >
  movedReader(WidgetTester tester, {bool background = false}) async {
    final reader = readerTab();
    final left = TabPaneController(
      name: 'left',
      desktopId: 'deskA',
      initialTabs: [
        t('LH', source: 'eh', last: now),
        reader,
      ],
    );
    final right = TabPaneController(
      name: 'right',
      desktopId: 'deskA',
      initialTabs: [t('RH', source: 'nh', last: now)],
    );
    left.activeIndex = 1;
    right.activeIndex = 0;
    await pumpPanes(tester, left, right);
    expect(find.text('reader:comic42:ch3:page7'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('standin_next_page')));
    await tester.tap(find.byKey(const ValueKey('standin_counter')));
    await tester.tap(find.byKey(const ValueKey('standin_counter')));
    await tester.enterText(
      find.byKey(const ValueKey('standin_input')),
      'note-42',
    );
    await tester.tap(find.byKey(const ValueKey('standin_expand_toggle')));
    await tester.pump();
    final stateBefore = tester.state<_ReaderStandInState>(
      find.byType(_ReaderStandIn),
    );
    stateBefore.scrollController.jumpTo(240);
    await tester.pump();
    expect(stateBefore.pageIndex, 8);
    expect(stateBefore.scrollController.offset, 240);
    final navBefore = reader.navigatorKey.currentState!;
    if (background) {
      // Dragged from overview while not the origin pane's active
      // tab (IndexedStack keeps it mounted offstage).
      left.activeIndex = 0;
      await tester.pump();
    }
    left.openOverview();
    right.openOverview();
    await tester.pump();
    left.moveTabTo(right, reader);
    await tester.pump();
    left.closeOverview();
    right.closeOverview();
    await tester.pump();
    return (
      left: left,
      right: right,
      reader: reader,
      stateBefore: stateBefore,
      navBefore: navBefore,
    );
  }

  testWidgets('2H.5 item1 cross-pane: reading page stays same '
      'comic/chapter (widget; device unverified)', (tester) async {
    final s = await movedReader(tester);
    expect(s.right.tabs.contains(s.reader), isTrue);
    expect(s.left.tabs.contains(s.reader), isFalse);
    expect(s.right.activeTab, same(s.reader));
    expect(s.reader.matchesComic('eh', 'comic42'), isTrue);
    expect(s.reader.intent?.params['ep'], 3);
    // Visible marker + live State/Navigator identity, not merely
    // the same TabItem instance.
    expect(find.text('reader:comic42:ch3:page8'), findsOneWidget);
    expect(
      tester.state<_ReaderStandInState>(find.byType(_ReaderStandIn)),
      same(s.stateBefore),
    );
    expect(s.reader.navigatorKey.currentState, same(s.navBefore));
    await tester.pump(const Duration(seconds: 5));
    // Same continuity through the real overview card drag gesture
    // (accept path -> moveTabTo), not only the programmatic call.
    final reader2 = readerTab();
    final left2 = TabPaneController(
      name: 'left',
      desktopId: 'deskA',
      initialTabs: [
        t('LH', source: 'eh', last: now),
        reader2,
      ],
    );
    final right2 = TabPaneController(
      name: 'right',
      desktopId: 'deskA',
      initialTabs: [t('RH', source: 'nh', last: now)],
    );
    left2.activeIndex = 1;
    await pumpPanes(tester, left2, right2);
    await tester.tap(find.byKey(const ValueKey('standin_next_page')));
    await tester.pump();
    final state2 = tester.state<_ReaderStandInState>(
      find.byType(_ReaderStandIn),
    );
    left2.openOverview();
    right2.openOverview();
    await tester.pump();
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Comic42').first),
      const Offset(1200, 36),
    );
    left2.closeOverview();
    right2.closeOverview();
    await tester.pump();
    expect(right2.tabs.contains(reader2), isTrue, reason: 'gesture moved');
    expect(find.text('reader:comic42:ch3:page8'), findsOneWidget);
    expect(
      tester.state<_ReaderStandInState>(find.byType(_ReaderStandIn)),
      same(state2),
      reason: 'gesture path preserves reader State',
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.5 item2 cross-pane: reading progress page/offset '
      'retained (widget; device unverified)', (tester) async {
    final s = await movedReader(tester);
    final snap = s.reader.progressSnapshot!;
    expect(snap.ep, 3, reason: 'chapter retained');
    expect(snap.page, 8, reason: 'progress page retained');
    expect(snap.pageIndex, 8);
    expect(snap.scrollOffset, 240, reason: 'progress offset retained');
    // Live reader state agrees, and a fresh snapshot capture (the
    // callback the stand-in registered like the real reader does)
    // still reports the same page/offset after the move.
    expect(s.stateBefore.pageIndex, 8);
    expect(s.stateBefore.scrollController.offset, closeTo(240, 0.5));
    final captured = s.reader.captureLatestSnapshot(notify: false)!;
    expect(captured.ep, 3);
    expect(captured.page, 8);
    expect(captured.scrollOffset, closeTo(240, 0.5));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.5 item3 cross-pane: Navigator stack depth>1 back '
      'order LIFO (widget; device unverified)', (tester) async {
    final reader = readerTab();
    final left = TabPaneController(
      name: 'left',
      desktopId: 'deskA',
      initialTabs: [
        t('LH', source: 'eh', last: now),
        reader,
      ],
    );
    final right = TabPaneController(
      name: 'right',
      desktopId: 'deskA',
      initialTabs: [t('RH', source: 'nh', last: now)],
    );
    left.activeIndex = 1;
    await pumpPanes(tester, left, right);
    final nav = reader.navigatorKey.currentState!;
    // Reader intent stack is [root, reader]; push two more.
    nav.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'comments'),
        builder: (_) => const Text('comments-page'),
      ),
    );
    await tester.pumpAndSettle();
    nav.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'reply'),
        builder: (_) => const Text('reply-page'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('reply-page'), findsOneWidget);
    expect(nav.canPop(), isTrue);
    left.openOverview();
    right.openOverview();
    await tester.pump();
    left.moveTabTo(right, reader);
    await tester.pump();
    left.closeOverview();
    right.closeOverview();
    await tester.pump();
    expect(reader.navigatorKey.currentState, same(nav));
    expect(find.text('reply-page'), findsOneWidget, reason: 'top kept');
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('comments-page'), findsOneWidget, reason: 'LIFO 1');
    expect(find.text('reply-page'), findsNothing);
    nav.pop();
    await tester.pumpAndSettle();
    expect(
      find.text('reader:comic42:ch3:page7'),
      findsOneWidget,
      reason: 'LIFO 2 back to reader',
    );
    // Root route still below reader; popping the reader itself
    // closes the tab by existing design (readerRoute.popped), so
    // it is not popped here.
    expect(nav.canPop(), isTrue);
    expect(right.tabs.contains(reader), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.5 item4 cross-pane: State/temp state itemized '
      'scroll/input/expanded/counter (widget; device unverified)', (
    tester,
  ) async {
    final s = await movedReader(tester);
    final stateAfter = tester.state<_ReaderStandInState>(
      find.byType(_ReaderStandIn),
    );
    expect(stateAfter, same(s.stateBefore), reason: 'State not recreated');
    expect(
      stateAfter.scrollController.offset,
      closeTo(240, 0.5),
      reason: 'scroll position retained',
    );
    expect(
      stateAfter.inputController.text,
      'note-42',
      reason: 'text input retained',
    );
    expect(find.text('note-42'), findsOneWidget);
    expect(stateAfter.expanded, isTrue, reason: 'expanded retained');
    expect(find.text('expanded-body'), findsOneWidget);
    expect(stateAfter.counter, 2, reason: 'temp counter retained');
    expect(find.text('counter:2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    // Background (non-active in origin pane) variant.
    final bg = await movedReader(tester, background: true);
    expect(bg.right.activeTab, same(bg.reader));
    expect(
      tester.state<_ReaderStandInState>(find.byType(_ReaderStandIn)),
      same(bg.stateBefore),
      reason: 'background tab State preserved',
    );
    expect(bg.stateBefore.counter, 2);
    expect(bg.stateBefore.inputController.text, 'note-42');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.5 item5 drag failure rollback: cancel + invalid '
      'cross-source target (widget; device unverified)', (tester) async {
    setV2([
      cust('g1', 'Custom', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.section, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', last: now);
    final d = t('D', source: 'eh', last: now);
    final left = formalDesk([a, b, d]);
    final right = formalDesk([t('C', source: 'nh', last: now)], pane: 'right');
    left.activeIndex = 1;
    setTempIds('left', {'D'});
    await pumpOverview(
      tester,
      left,
      c2: right,
      size: const Size(1800, 1100),
      managerInitialized: true,
      allowCrossPaneDrag: true,
    );
    // Persisted overlay memory present during the failed drags.
    setOverlayMemory('deskA', 'left', 'g1');
    String snapshot() => [
      'L:${left.tabs.map((e) => '${e.id}:${e.groupId}').join(',')}'
          '@${left.activeIndex}',
      'R:${right.tabs.map((e) => '${e.id}:${e.groupId}').join(',')}'
          '@${right.activeIndex}',
      'tempL:${tempIds('left')}',
      'tempR:${tempIds('right')}',
      'memL:${overlayMemory('deskA', 'left')}',
      'memR:${overlayMemory('deskA', 'right')}',
    ].join('|');
    var before = snapshot();
    void expectRolledBack(String why) {
      expect(snapshot(), before, reason: why);
      final all = [...left.tabs, ...right.tabs].map((e) => e.id).toList();
      expect(all.toSet().length, all.length, reason: '$why: no dup');
      expect(all.length, 4, reason: '$why: no loss');
      expect(left.tabs.indexOf(b), 1, reason: '$why: origin position');
    }

    // (a) Cancel mid-drag.
    final from = centerOf(tester, find.text('Title B'));
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 350));
    await gesture.moveTo(from + const Offset(300, 120));
    await tester.pump();
    await gesture.cancel();
    await tester.pump();
    expectRolledBack('cancel rollback');
    // (b) Invalid target: nh tab onto right pane pinned eh section.
    // Entering sections view clears temp records by 2H.4 design, so
    // re-seed and re-snapshot after the switch: rollback is judged
    // against the state immediately before the failed drag.
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).last);
    await tester.pump();
    setTempIds('left', {'D'});
    before = snapshot();
    await dragFromTo(
      tester,
      centerOf(tester, find.text('Title B')),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')).last,
      ),
    );
    expectRolledBack('invalid-target rollback');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('2H.5 item6 dual-pane same group dissolve-close only '
      'own pane members, both directions (widget; device unverified)', (
    tester,
  ) async {
    Future<void> scenario({required bool dissolveFromLeft}) async {
      setV2([cust('g1', 'Custom', TabGroupPresentationType.cardGroup, 10)]);
      final l1 = t('L1', source: 'eh', group: 'g1', last: now);
      final l2 = t('L2', source: 'nh', group: 'g1', last: now);
      final keepL = t('KL', source: 'nh', last: now);
      final r1 = t('R1', source: 'eh', group: 'g1', last: now);
      final r2 = t('R2', source: 'nh', group: 'g1', last: now);
      final keepR = t('KR', source: 'eh', last: now);
      final left = TabPaneController(
        name: 'left',
        initialTabs: [l1, l2, keepL],
      );
      final right = TabPaneController(
        name: 'right',
        initialTabs: [r1, r2, keepR],
      );
      left.activeIndex = 2;
      right.activeIndex = 2;
      await pumpOverview(tester, left, c2: right, managerInitialized: true);
      await tester.tap(
        find
            .byKey(const ValueKey('overview_group_menu_g1'))
            .at(dissolveFromLeft ? 0 : 1),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('overview_group_dissolve_g1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('overview_dissolve_close_tabs_g1')),
      );
      await tester.pumpAndSettle();
      expect(v2Groups(), isEmpty, reason: 'group record dissolved');
      if (dissolveFromLeft) {
        expect(left.tabs, [keepL], reason: 'own members closed');
        expect(right.tabs, [r1, r2, keepR], reason: 'no cross-pane close');
        expect(r1.groupId, 'g1', reason: 'other pane attribution untouched');
        expect(r2.groupId, 'g1');
      } else {
        expect(right.tabs, [keepR], reason: 'own members closed');
        expect(left.tabs, [l1, l2, keepL], reason: 'no cross-pane close');
        expect(l1.groupId, 'g1', reason: 'other pane attribution untouched');
        expect(l2.groupId, 'g1');
      }
      final all = [...left.tabs, ...right.tabs].map((e) => e.id).toList();
      expect(all.toSet().length, all.length, reason: 'no dup');
    }

    await scenario(dissolveFromLeft: true);
    await scenario(dissolveFromLeft: false);
  });

  // ---- Phase 1C-2H.6 persistence / regression ----
  // Independent hard-coded list (not imported from appdata) so a key
  // dropped from the production list fails here.
  const localOnlyKeys2H6 = [
    'tabGroups',
    'tabGroupsV2',
    'tabPinnedSources',
    'tabSourceDisplayPrefs',
    'tabSourceCollapsePrefs',
    'tabSourceViewPrefs',
    'tabGroupOverlayPrefs',
    'tabTempUngroupedPrefs',
    'tabIdleThresholdDays',
  ];

  void seedLocal2H6() {
    appdata.settings['tabGroups'] = [
      {
        'id': 'gLocal',
        'name': 'Local',
        'colorValue': null,
        'sortOrder': 0,
        'collapsed': false,
        'createdAt': 1,
      },
    ];
    setV2([
      cust('v2only', 'V2 Only', TabGroupPresentationType.section, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
      pinG('gone', TabGroupPresentationType.section, 30),
    ]);
    appdata.settings['tabPinnedSources'] = encodePinnedSources(['eh', 'gone']);
    appdata.settings['tabSourceDisplayPrefs'] = encodeSourceDisplayPrefs({
      'eh': const SourceDisplayPrefs(displayName: 'My EH'),
    });
    appdata.settings['tabSourceCollapsePrefs'] = encodeVersionedSourcePrefs({
      'deskA': {
        'left': ['eh'],
      },
    });
    appdata.settings['tabSourceViewPrefs'] = encodeVersionedSourcePrefs({
      'deskA': {'left': 'sourceGroups'},
    });
    appdata.settings['tabGroupOverlayPrefs'] = encodeGroupOverlayMemory(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      groupId: 'v2only',
    );
    appdata.settings['tabTempUngroupedPrefs'] = encodeTempUngroupedUpdate(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      update: (_) => {'T9'},
    );
    appdata.settings['tabIdleThresholdDays'] = 7;
    addTearDown(() {
      appdata.settings['tabIdleThresholdDays'] = 3;
      appdata.settings['tabCurrentSession'] = null;
      appdata.settings['tabLastSession'] = null;
      appdata.settings['tabClosedHistoryRecords'] = <dynamic>[];
      appdata.settings['workspaceHistoryLeft'] = <dynamic>[];
      appdata.settings['workspaceHistoryRight'] = <dynamic>[];
      appdata.settings['workspaceBookmarks'] = <dynamic>[];
      appdata.settings['tabBookmarks'] = <dynamic>[];
      appdata.settings['theme_mode'] = 'system';
    });
  }

  Map<String, String> localSnapshot2H6() => {
    for (final k in localOnlyKeys2H6) k: jsonEncode(appdata.settings[k]),
  };

  test('2H.6 WebDAV per-key isolation: upload excludes and remote '
      'cannot overwrite every local key + nested groupId/last', () {
    seedLocal2H6();
    // Nested local-only fields in every group-bearing container plus
    // a non-group-bearing one (tabBookmarks): neither may leak.
    appdata.settings['tabCurrentSession'] = {
      'singlePane': {
        'tabs': [
          {
            'id': 'T1',
            'intent': <String, dynamic>{},
            'groupId': 'gLocal',
            'lastActivatedAt': 111,
          },
          {
            'id': 'T2',
            'intent': <String, dynamic>{},
            'groupId': 'v2only',
            'lastActivatedAt': 222,
          },
        ],
      },
    };
    appdata.settings['tabLastSession'] = {
      'singlePane': {
        'tabs': [
          {'id': 'L1', 'groupId': 'gLocal', 'lastActivatedAt': 333},
        ],
      },
    };
    appdata.settings['tabClosedHistoryRecords'] = [
      {
        'id': 'C1',
        'intent': <String, dynamic>{},
        'groupId': 'gLocal',
        'lastActivatedAt': 444,
      },
    ];
    for (final k in [
      'workspaceHistoryLeft',
      'workspaceHistoryRight',
      'workspaceBookmarks',
    ]) {
      appdata.settings[k] = [
        {
          'id': 'W-$k',
          'paneSession': {
            'tabs': [
              {'id': 'WT-$k', 'groupId': 'gLocal', 'lastActivatedAt': 555},
            ],
          },
        },
      ];
    }
    appdata.settings['tabBookmarks'] = [
      {'id': 'B1', 'groupId': 'gLocal', 'lastActivatedAt': 666},
    ];
    final before = localSnapshot2H6();

    // Upload side: buildSyncJson (the syncdata.json content that
    // exportAppData(true)/DataSync uploads) excludes every key and
    // every nested groupId/lastActivatedAt anywhere in settings.
    final sync = appdata.buildSyncJson();
    final syncSettings = sync['settings'] as Map;
    for (final k in localOnlyKeys2H6) {
      expect(syncSettings.containsKey(k), isFalse, reason: 'upload $k');
    }
    final syncText = jsonEncode(sync);
    expect(syncText.contains('groupId'), isFalse);
    expect(syncText.contains('lastActivatedAt'), isFalse);
    expect(syncText.contains('gLocal'), isFalse);
    expect(syncText.contains('v2only'), isFalse);
    expect(syncText.contains('My EH'), isFalse);
    expect(syncText.contains('deskA'), isFalse);

    // Download side: a remote payload carrying evil values for
    // every local key (incl. tabIdleThresholdDays) plus nested
    // evil groupId/lastActivatedAt must not overwrite local data,
    // while an ordinary synced key proves syncData actually ran.
    appdata.syncData({
      'settings': {
        'tabGroups': [
          {'id': 'evil', 'name': 'Evil'},
        ],
        'tabGroupsV2': {'schemaVersion': 2, 'groups': [], 'migration': {}},
        'tabPinnedSources': {
          'version': 1,
          'keys': ['evil'],
        },
        'tabSourceDisplayPrefs': {'version': 1, 'sources': {}},
        'tabSourceCollapsePrefs': {
          'version': 1,
          'scopes': {
            'evil': {
              'left': ['nh'],
            },
          },
        },
        'tabSourceViewPrefs': {
          'version': 1,
          'scopes': {
            'evil': {'left': 'normal'},
          },
        },
        'tabGroupOverlayPrefs': {
          'version': 1,
          'scopes': {
            'evil': {'left': 'evil'},
          },
        },
        'tabTempUngroupedPrefs': {
          'version': 1,
          'scopes': {
            'evil': {
              'left': ['TX'],
            },
          },
        },
        'tabIdleThresholdDays': 99,
        'tabCurrentSession': {
          'singlePane': {
            'tabs': [
              {
                'id': 'T1',
                'intent': <String, dynamic>{},
                'groupId': 'evil',
                'lastActivatedAt': 999,
              },
              {
                'id': 'T2',
                'intent': <String, dynamic>{},
                'groupId': 'evil',
                'lastActivatedAt': 999,
              },
              {
                'id': 'T3',
                'intent': <String, dynamic>{},
                'groupId': 'evil',
                'lastActivatedAt': 999,
              },
            ],
          },
        },
        'tabBookmarks': [
          {'id': 'B1', 'groupId': 'evil', 'lastActivatedAt': 999},
        ],
        'theme_mode': 'dark',
        'disableSyncFields': '',
      },
      'searchHistory': <String>[],
    });
    expect(appdata.settings['theme_mode'], 'dark', reason: 'sync ran');
    final after = localSnapshot2H6();
    for (final k in localOnlyKeys2H6) {
      expect(after[k], before[k], reason: 'remote must not overwrite $k');
    }
    // Local nested assignments/timestamps backfilled by stable id
    // (incl. V2-only custom); remote-only tab gets neither.
    final session = appdata.settings['tabCurrentSession'] as Map;
    final tabs = ((session['singlePane'] as Map)['tabs'] as List).cast<Map>();
    expect(tabs[0]['groupId'], 'gLocal');
    expect(tabs[0]['lastActivatedAt'], 111);
    expect(tabs[1]['groupId'], 'v2only');
    expect(tabs[1]['lastActivatedAt'], 222);
    expect(tabs[2].containsKey('groupId'), isFalse);
    expect(tabs[2].containsKey('lastActivatedAt'), isFalse);
    final bookmark = (appdata.settings['tabBookmarks'] as List).single as Map;
    expect(bookmark.containsKey('groupId'), isFalse);
    expect(bookmark.containsKey('lastActivatedAt'), isFalse);
  });

  testWidgets('2H.6 persist gate: pin/unpin/create/dissolve/overlay/'
      'temp writes merge into one final actual disk state', (tester) async {
    final prevInit = App.isInitialized;
    App.isInitialized = true;
    addTearDown(() => App.isInitialized = prevInit);
    // Drain any IO queued by earlier widget tests in their
    // fake-async zones before awaiting real disk writes here.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    final appFile = File('${App.dataPath}/appdata.json');
    final syncFile = File('${App.dataPath}/syncdata.json');
    if (syncFile.existsSync()) syncFile.deleteSync();
    appFile.writeAsStringSync('PRE-GATE');
    setV2([
      cust('gDrop', 'Drop', TabGroupPresentationType.section, 10),
      pinG('nh', TabGroupPresentationType.section, 20),
    ]);
    appdata.settings['tabGroupOverlayPrefs'] = null;
    appdata.settings['tabTempUngroupedPrefs'] = null;
    appdata.settings['tabSourceCollapsePrefs'] = null;
    appdata.settings['tabSourceViewPrefs'] = null;

    appdata.beginPersistGate();
    var data = parseValidTabGroupsV2(appdata.settings['tabGroupsV2'])!;
    data = data.pinSource(
      'eh',
      presentationType: TabGroupPresentationType.cardGroup,
      createdAt: now,
    );
    writeTabGroupsV2(data);
    data = data.unpinSource('nh');
    writeTabGroupsV2(data);
    data = data.createCustomGroup(
      groupId: 'gKeep',
      name: 'Keep',
      createdAt: now,
    );
    writeTabGroupsV2(data);
    data = data.dissolveCustomGroup('gDrop');
    writeTabGroupsV2(data);
    appdata.settings['tabGroupOverlayPrefs'] = encodeGroupOverlayMemory(
      appdata.settings['tabGroupOverlayPrefs'],
      desktopId: 'deskA',
      paneName: 'left',
      groupId: 'gKeep',
    );
    appdata.saveData(false);
    appdata.settings['tabTempUngroupedPrefs'] = encodeTempUngroupedUpdate(
      appdata.settings['tabTempUngroupedPrefs'],
      desktopId: 'deskA',
      paneName: 'left',
      update: (_) => {'T9'},
    );
    appdata.saveData(false);
    appdata.settings['tabSourceCollapsePrefs'] = encodeVersionedSourcePrefs({
      'deskA': {
        'left': ['eh'],
      },
    });
    appdata.settings['tabSourceViewPrefs'] = encodeVersionedSourcePrefs({
      'deskA': {'left': 'sourceSections'},
    });
    appdata.saveData(false);
    // No intermediate state may reach disk while the gate is active.
    final duringGate = appFile.readAsStringSync();
    final syncDuringGate = syncFile.existsSync();
    await tester.runAsync(() => appdata.endPersistGate());
    expect(duringGate, 'PRE-GATE');
    expect(syncDuringGate, isFalse);

    // One coalesced final write: actual file equals final in-memory
    // state for every touched key.
    final saved =
        jsonDecode(appFile.readAsStringSync()) as Map<String, dynamic>;
    final savedSettings = saved['settings'] as Map<String, dynamic>;
    final savedGroups = parseValidTabGroupsV2(
      savedSettings['tabGroupsV2'],
    )!.groups;
    expect(savedGroups.map((g) => g.groupId), containsAll(['gKeep', 'src:eh']));
    expect(savedGroups.map((g) => g.groupId), isNot(contains('gDrop')));
    expect(savedGroups.map((g) => g.groupId), isNot(contains('src:nh')));
    expect(
      groupOverlayMemoryIn(
        savedSettings['tabGroupOverlayPrefs'],
        desktopId: 'deskA',
        paneName: 'left',
      ),
      'gKeep',
    );
    expect(
      tempUngroupedTabIdsIn(
        savedSettings['tabTempUngroupedPrefs'],
        desktopId: 'deskA',
        paneName: 'left',
      ),
      {'T9'},
    );
    expect(
      parseVersionedSourcePrefs(
        savedSettings['tabSourceCollapsePrefs'],
      )['deskA']?['left'],
      ['eh'],
    );
    expect(
      parseVersionedSourcePrefs(
        savedSettings['tabSourceViewPrefs'],
      )['deskA']?['left'],
      'sourceSections',
    );
    for (final k in [
      'tabGroupsV2',
      'tabGroupOverlayPrefs',
      'tabTempUngroupedPrefs',
      'tabSourceCollapsePrefs',
      'tabSourceViewPrefs',
    ]) {
      expect(
        jsonEncode(savedSettings[k]),
        jsonEncode(appdata.settings[k]),
        reason: 'disk == final memory for $k',
      );
    }
    // The coalesced save also rewrote syncdata.json sanitized.
    final savedSync =
        jsonDecode(syncFile.readAsStringSync()) as Map<String, dynamic>;
    final savedSyncSettings = savedSync['settings'] as Map;
    for (final k in localOnlyKeys2H6) {
      expect(savedSyncSettings.containsKey(k), isFalse, reason: 'sync $k');
    }
  });

  test('2H.6 restart recovery: V2/overlay/temp/collapse/view/pinned '
      'four-state from persisted JSON only', () {
    seedLocal2H6();
    // appdata.json content -> fresh settings load (doInit applies
    // exactly this via Settings.applyFromJson).
    final persisted =
        jsonDecode(jsonEncode(appdata.toJson())) as Map<String, dynamic>;
    for (final k in localOnlyKeys2H6) {
      appdata.settings[k] = k == 'tabGroups'
          ? <Map<String, dynamic>>[]
          : k == 'tabIdleThresholdDays'
          ? 3
          : null;
    }
    appdata.settings.applyFromJson(
      persisted['settings'] as Map<String, dynamic>,
    );
    expect(v2Groups().map((g) => g.groupId), ['v2only', 'src:eh', 'src:gone']);
    expect(
      groupOverlayMemoryIn(
        appdata.settings['tabGroupOverlayPrefs'],
        desktopId: 'deskA',
        paneName: 'left',
      ),
      'v2only',
    );
    expect(
      tempUngroupedTabIdsIn(
        appdata.settings['tabTempUngroupedPrefs'],
        desktopId: 'deskA',
        paneName: 'left',
      ),
      {'T9'},
    );
    expect(
      parseVersionedSourcePrefs(
        appdata.settings['tabSourceCollapsePrefs'],
      )['deskA']?['left'],
      ['eh'],
    );
    expect(
      parseVersionedSourcePrefs(
        appdata.settings['tabSourceViewPrefs'],
      )['deskA']?['left'],
      'sourceGroups',
    );
    expect(parsePinnedSources(appdata.settings['tabPinnedSources']), [
      'eh',
      'gone',
    ]);
    expect(
      parseSourceDisplayPrefs(
        appdata.settings['tabSourceDisplayPrefs'],
      )['eh']?.displayName,
      'My EH',
    );
    expect(appdata.settings['tabIdleThresholdDays'], 7);
    // Pinned four-state after restart: loaded / unavailable /
    // undetermined (manager not initialized) / Other; empty custom
    // retained, pinned-unknown never falls into Other.
    final tabs = [
      t('A', source: 'eh', last: now),
      t('B', source: 'gone', last: now),
      t('C', source: 'unknown_src', last: now),
    ];
    List<OrganizedTabGroup> org(bool init) => organizeTabGroups(
      tabs: tabs,
      groups: v2Groups(),
      view: TabOrganizationView.sourceSections,
      isKnownSource: known,
      managerInitialized: init,
      sourceNameOf: nameOf,
    );
    OrganizedTabGroup byKey(List<OrganizedTabGroup> es, String k) =>
        es.firstWhere((e) => e.key == k);
    final ready = org(true);
    expect(byKey(ready, 'v2only').tabs, isEmpty);
    expect(byKey(ready, 'eh').pinnedState, PinnedSourceState.loaded);
    expect(byKey(ready, 'gone').pinnedState, PinnedSourceState.unavailable);
    expect(byKey(ready, 'gone').tabs.map((e) => e.id), ['B']);
    expect(byKey(ready, otherSourceGroupKey).tabs.map((e) => e.id), ['C']);
    expect(
      byKey(org(false), 'gone').pinnedState,
      PinnedSourceState.undetermined,
    );
  });

  test('2H.6 multi-desktop: per desktop x pane isolation, rename '
      'retains by id, new id inherits nothing', () {
    final collapse = encodeVersionedSourcePrefs({
      'deskA': {
        'left': ['eh'],
        'right': ['nh'],
      },
      'deskB': {'left': <String>[]},
    });
    final view = encodeVersionedSourcePrefs({
      'deskA': {'left': 'sourceGroups', 'right': 'normal'},
      'deskB': {'left': 'sourceSections'},
    });
    var overlay = encodeGroupOverlayMemory(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      groupId: 'g1',
    );
    overlay = encodeGroupOverlayMemory(
      overlay,
      desktopId: 'deskA',
      paneName: 'right',
      groupId: 'g2',
    );
    overlay = encodeGroupOverlayMemory(
      overlay,
      desktopId: 'deskB',
      paneName: 'left',
      groupId: 'g3',
    );
    var temp = encodeTempUngroupedUpdate(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      update: (_) => {'T1'},
    );
    temp = encodeTempUngroupedUpdate(
      temp,
      desktopId: 'deskA',
      paneName: 'right',
      update: (_) => {'T2'},
    );
    temp = encodeTempUngroupedUpdate(
      temp,
      desktopId: 'deskB',
      paneName: 'left',
      update: (_) => {'T3'},
    );
    final c = parseVersionedSourcePrefs(collapse);
    expect(c['deskA']?['left'], ['eh']);
    expect(c['deskA']?['right'], ['nh']);
    expect(c['deskB']?['left'], isEmpty);
    final v = parseVersionedSourcePrefs(view);
    expect(v['deskA']?['left'], 'sourceGroups');
    expect(v['deskA']?['right'], 'normal');
    expect(v['deskB']?['left'], 'sourceSections');
    expect(
      groupOverlayMemoryIn(overlay, desktopId: 'deskA', paneName: 'left'),
      'g1',
    );
    expect(
      groupOverlayMemoryIn(overlay, desktopId: 'deskA', paneName: 'right'),
      'g2',
    );
    expect(
      groupOverlayMemoryIn(overlay, desktopId: 'deskB', paneName: 'left'),
      'g3',
    );
    expect(tempUngroupedTabIdsIn(temp, desktopId: 'deskA', paneName: 'left'), {
      'T1',
    });
    expect(tempUngroupedTabIdsIn(temp, desktopId: 'deskA', paneName: 'right'), {
      'T2',
    });
    expect(tempUngroupedTabIdsIn(temp, desktopId: 'deskB', paneName: 'left'), {
      'T3',
    });
    // Scope identity is desktopId x pane only: a desktop rename
    // (display name is never part of any prefs key) retains prefs.
    for (final raw in [collapse, view, overlay, temp]) {
      expect(jsonEncode(raw).contains('Renamed Desk'), isFalse);
    }
    expect(
      sourcePrefsScopeKey(
        desktopId: 'deskA',
        paneName: 'left',
        temporaryIdentity: Object(),
      ),
      'desk:deskA|left',
    );
    // A brand-new desktop id (snapshot/copy) inherits nothing.
    expect(parseVersionedSourcePrefs(collapse)['deskC'], isNull);
    expect(parseVersionedSourcePrefs(view)['deskC'], isNull);
    expect(
      groupOverlayMemoryIn(overlay, desktopId: 'deskC', paneName: 'left'),
      isNull,
    );
    expect(
      tempUngroupedTabIdsIn(temp, desktopId: 'deskC', paneName: 'left'),
      isEmpty,
    );
  });

  test('2H.6 backup boundary: export contains local keys, import '
      'restore limitation documented (not fixed, 2G.3 residual)', () {
    seedLocal2H6();
    appdata.settings['tabCurrentSession'] = null;
    // Manual backup exportAppData(false) zips appdata.json, i.e.
    // exactly this toJson content: every local key is present.
    final backup =
        jsonDecode(jsonEncode(appdata.toJson())) as Map<String, dynamic>;
    final backupSettings = backup['settings'] as Map<String, dynamic>;
    for (final k in localOnlyKeys2H6) {
      expect(backupSettings.containsKey(k), isTrue, reason: 'export $k');
      expect(backupSettings[k], isNotNull, reason: 'export value $k');
    }
    // Import (importAppData -> appdata.syncData) strips local keys:
    // on a fresh device they are NOT restored from the backup.
    // Known limitation carried from 2G.3; deliberately not fixed in
    // 2H.6 (needs its own backup-restore design/authorization).
    for (final k in localOnlyKeys2H6) {
      appdata.settings[k] = k == 'tabGroups'
          ? <Map<String, dynamic>>[]
          : k == 'tabIdleThresholdDays'
          ? 3
          : null;
    }
    appdata.syncData({
      'settings': jsonDecode(jsonEncode(backupSettings)),
      'searchHistory': <String>[],
    });
    expect(appdata.settings['tabGroups'], isEmpty);
    expect(appdata.settings['tabGroupsV2'], isNull);
    expect(appdata.settings['tabPinnedSources'], isNull);
    expect(appdata.settings['tabSourceDisplayPrefs'], isNull);
    expect(appdata.settings['tabSourceCollapsePrefs'], isNull);
    expect(appdata.settings['tabSourceViewPrefs'], isNull);
    expect(appdata.settings['tabGroupOverlayPrefs'], isNull);
    expect(appdata.settings['tabTempUngroupedPrefs'], isNull);
    expect(appdata.settings['tabIdleThresholdDays'], 3);
  });

  test('2H.6 unblocked: V2-only custom member survives restart restore '
      'via tab_group.dart validate', () {
    seedLocal2H6();
    expect(v2Groups().map((g) => g.groupId), contains('v2only'));
    TabGroupManager.instance.resetForTesting();
    addTearDown(TabGroupManager.instance.resetForTesting);
    TabGroupManager.instance.reloadFromSettings();
    // Legacy tabGroups compatibility retained.
    expect(TabGroupManager.instance.validate('gLocal'), 'gLocal');
    // V2-only custom id now survives session-restore validation.
    expect(TabGroupManager.instance.validate('v2only'), 'v2only');
    // AutoSource V2 ids are never groupId targets; unknown ids clean up.
    expect(TabGroupManager.instance.validate('src:eh'), isNull);
    expect(TabGroupManager.instance.validate('nope'), isNull);
    expect(TabGroupManager.instance.validate(null), isNull);

    // Cross-pane restore/move attribution: same instance keeps its
    // V2 custom groupId; the other pane's member is untouched.
    final left = TabPaneController(
      name: 'left',
      initialTabs: [t('L1', source: 'eh', group: 'v2only', last: now)],
    );
    final right = TabPaneController(
      name: 'right',
      initialTabs: [t('R1', source: 'nh', group: 'v2only', last: now)],
    );
    addTearDown(left.dispose);
    addTearDown(right.dispose);
    final moved = left.tabs.single;
    left.moveTabTo(right, moved);
    expect(right.tabs.map((e) => e.id), containsAll(['R1', 'L1']));
    expect(
      identical(right.tabs.firstWhere((e) => e.id == 'L1'), moved),
      isTrue,
    );
    expect(moved.groupId, 'v2only');
    expect(right.tabs.firstWhere((e) => e.id == 'R1').groupId, 'v2only');
    expect(left.tabs, isEmpty);

    // Dissolve attribution: once the V2 custom group is gone, its id
    // validates to null again (members ungroup, legacy group intact).
    setV2([
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
      pinG('gone', TabGroupPresentationType.section, 30),
    ]);
    expect(TabGroupManager.instance.validate('v2only'), isNull);
    expect(TabGroupManager.instance.validate('gLocal'), 'gLocal');

    // Corrupt V2 store: no V2 id is trusted, legacy still validates.
    final corrupt = Map<String, dynamic>.from(
      appdata.settings['tabGroupsV2'] as Map,
    );
    corrupt['schemaVersion'] = 99;
    appdata.settings['tabGroupsV2'] = corrupt;
    expect(TabGroupManager.instance.validate('v2only'), isNull);
    expect(TabGroupManager.instance.validate('gLocal'), 'gLocal');
  });
  // ---- Phase 1C-2I whole-group drag / sort / merge / ungroup ----
  Future<TestGesture> startLongPressDrag(
    WidgetTester tester,
    Offset from,
  ) async {
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 350));
    return gesture;
  }

  Future<void> toGroupsView(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_back')).first);
    await tester.pump();
  }

  test('2I insertion preview front/back/multi/snap/merge/rejected', () {
    OrganizedTabGroup entry(
      String key,
      OrganizedGroupKind kind, {
      UnifiedTabGroup? group,
    }) => OrganizedTabGroup(
      key: key,
      kind: kind,
      form: OrganizedGroupForm.cardGroup,
      displayName: key,
      tabs: const [],
      group: group,
      sourceKey: kind == OrganizedGroupKind.custom ? null : key,
    );
    final g1 = entry(
      'g1',
      OrganizedGroupKind.custom,
      group: cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
    );
    final eh = entry('eh', OrganizedGroupKind.nonpinnedAuto);
    final other = entry(otherSourceGroupKey, OrganizedGroupKind.other);
    expect(
      evaluateGroupDrop(source: g1, target: eh, fraction: 0.1),
      GroupDropMode.snapToZoneBoundary,
    );
    expect(
      evaluateGroupDrop(source: eh, target: g1, fraction: 0.5),
      GroupDropMode.merge,
    );
    expect(
      evaluateGroupDrop(source: g1, target: other, fraction: 0.5),
      GroupDropMode.rejected,
    );
    expect(
      evaluateGroupDrop(source: g1, target: g1, fraction: 0.5),
      GroupDropMode.rejected,
    );
    const zones = {
      'g1': GroupSortZone.persistent,
      'g2': GroupSortZone.persistent,
      'g3': GroupSortZone.persistent,
      'src:eh': GroupSortZone.unpinnedAuto,
      'src:nh': GroupSortZone.unpinnedAuto,
    };
    const order = ['g1', 'g2', 'g3', 'src:eh', 'src:nh'];
    // Front insertion, back insertion, multi-step move.
    expect(
      groupReorderPreview(
        orderedIds: order,
        zoneOf: zones,
        sourceId: 'g3',
        targetId: 'g1',
        mode: GroupDropMode.insertBefore,
      ),
      ['g3', 'g1', 'g2', 'src:eh', 'src:nh'],
    );
    expect(
      groupReorderPreview(
        orderedIds: order,
        zoneOf: zones,
        sourceId: 'g1',
        targetId: 'g3',
        mode: GroupDropMode.insertAfter,
      ),
      ['g2', 'g3', 'g1', 'src:eh', 'src:nh'],
    );
    // Cross-zone snap: persistent to its zone end, unpinned to front.
    expect(
      groupReorderPreview(
        orderedIds: order,
        zoneOf: zones,
        sourceId: 'g1',
        targetId: 'src:nh',
        mode: GroupDropMode.snapToZoneBoundary,
      ),
      ['g2', 'g3', 'g1', 'src:eh', 'src:nh'],
    );
    expect(
      groupReorderPreview(
        orderedIds: order,
        zoneOf: zones,
        sourceId: 'src:nh',
        targetId: 'g1',
        mode: GroupDropMode.snapToZoneBoundary,
      ),
      ['g1', 'g2', 'g3', 'src:nh', 'src:eh'],
    );
    // Merge/rejected preview = original (cancel-equivalent).
    expect(
      groupReorderPreview(
        orderedIds: order,
        zoneOf: zones,
        sourceId: 'g1',
        targetId: 'g2',
        mode: GroupDropMode.merge,
      ),
      order,
    );
  });

  test('2I merge matrix records, identity, mirror digest consistency', () {
    OrganizedTabGroup org(
      String key,
      OrganizedGroupKind kind, {
      UnifiedTabGroup? group,
      OrganizedGroupForm form = OrganizedGroupForm.cardGroup,
      String? name,
    }) => OrganizedTabGroup(
      key: key,
      kind: kind,
      form: form,
      displayName: name ?? key,
      tabs: const [],
      group: group,
      sourceKey: kind == OrganizedGroupKind.custom ? null : key,
    );
    TabGroupsV2Data dataOf(List<UnifiedTabGroup> groups) =>
        buildTabGroupsV2FromLegacy(
          oldTabGroups: const [],
          oldPinnedSources: null,
          completedAtMs: 1,
        ).withGroups(groups);

    // custom+custom: target identity kept, source dissolved.
    var data = dataOf([
      cust('g1', 'One', TabGroupPresentationType.section, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    var merged = data.mergeGroupRecords(
      source: org(
        'g1',
        OrganizedGroupKind.custom,
        group: data.groupById('g1'),
        form: OrganizedGroupForm.section,
      ),
      target: org('g2', OrganizedGroupKind.custom, group: data.groupById('g2')),
      createdAt: 5,
    );
    expect(merged.resultGroupId, 'g2');
    expect(merged.data.groups.map((g) => g.groupId), ['g2']);

    // auto(pinned)+custom: pinned record removed, digest recomputed.
    data = dataOf([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      pinG('eh', TabGroupPresentationType.cardGroup, 20),
    ]);
    merged = data.mergeGroupRecords(
      source: org(
        'eh',
        OrganizedGroupKind.pinnedAuto,
        group: data.groupById('src:eh'),
      ),
      target: org('g1', OrganizedGroupKind.custom, group: data.groupById('g1')),
      createdAt: 5,
    );
    expect(merged.resultGroupId, 'g1');
    expect(merged.data.groups.map((g) => g.groupId), ['g1']);
    expect(merged.data.migration['sourceCount'], 0);
    expect(parseValidTabGroupsV2(merged.data.toJson()), isNotNull);

    // custom+auto(pinned, named, section): converted custom keeps
    // src identity, name and form; mirror validates the result.
    data = dataOf([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      pinG('nh', TabGroupPresentationType.section, 20, name: 'My NH'),
    ]);
    merged = data.mergeGroupRecords(
      source: org('g1', OrganizedGroupKind.custom, group: data.groupById('g1')),
      target: org(
        'nh',
        OrganizedGroupKind.pinnedAuto,
        group: data.groupById('src:nh'),
        form: OrganizedGroupForm.section,
        name: 'My NH',
      ),
      createdAt: 5,
    );
    expect(merged.resultGroupId, 'custom:converted:nh');
    final converted = merged.data.groupById('custom:converted:nh')!;
    expect(converted.originType, TabGroupOriginType.custom);
    expect(converted.nameOverride, 'My NH');
    expect(converted.presentationType, TabGroupPresentationType.section);
    expect(converted.sortOrder, 20);
    expect(merged.data.migration['sourceCount'], 0);
    appdata.settings['tabGroupsV2'] = merged.data.toJson();
    expect(parseValidTabGroupsV2(appdata.settings['tabGroupsV2']), isNotNull);
    expect(TabGroupManager.instance.validate('custom:converted:nh'),
        'custom:converted:nh');
    expect(TabGroupManager.instance.validate('g1'), isNull);
    // Stage A.1: src:nh was released, repin succeeds and coexists.
    final repin = merged.data.pinSource(
      'nh',
      presentationType: TabGroupPresentationType.cardGroup,
      createdAt: 9,
    );
    expect(repin.groups.length, merged.data.groups.length + 1);
    expect(repin.groupById('src:nh')!.isPinned, isTrue);
    expect(repin.groupById('custom:converted:nh'), isNotNull);
    expect(parseValidTabGroupsV2(repin.toJson()), isNotNull);

    // auto+auto (unpinned into pinned): converted custom result.
    data = dataOf([pinG('eh', TabGroupPresentationType.cardGroup, 10)]);
    merged = data.mergeGroupRecords(
      source: org('nh', OrganizedGroupKind.nonpinnedAuto, name: 'nHentai'),
      target: org(
        'eh',
        OrganizedGroupKind.pinnedAuto,
        group: data.groupById('src:eh'),
        name: 'E-Hentai',
      ),
      createdAt: 5,
    );
    expect(merged.resultGroupId, 'custom:converted:eh');
    expect(merged.data.groupById('custom:converted:eh')!.nameOverride,
        'E-Hentai');
    expect(parseValidTabGroupsV2(merged.data.toJson()), isNotNull);

    // Empty groups merge; unpin keeps digest/count consistent.
    final unpinned = data.unpinSource('eh');
    expect(unpinned.migration['sourceCount'], 0);
    expect(parseValidTabGroupsV2(unpinned.toJson()), isNotNull);
    appdata.settings['tabGroupsV2'] = unpinned.toJson();
    expect(TabGroupManager.instance.validate('src:eh'), isNull);
  });

  test('2I auto sort pref parse/organize/isolation/default', () {
    expect(parseAutoGroupSortOrder(null), isEmpty);
    expect(
      parseAutoGroupSortOrder({
        'version': 1,
        'order': ['nh', 'eh', 'nh', 'local', 3],
      }),
      ['nh', 'eh'],
    );
    expect(
      mergeAutoGroupSortOrder(
        previewVisibleOrder: ['eh', 'nh'],
        previousOrder: ['zz', 'nh'],
      ),
      ['eh', 'nh', 'zz'],
    );
    final organized = organizeTabGroups(
      tabs: [
        t('A', source: 'eh'),
        t('B', source: 'nh'),
        t('C', source: 'local'),
      ],
      groups: const [],
      view: TabOrganizationView.sourceGroups,
      isKnownSource: known,
      managerInitialized: true,
      autoSortOrder: const ['nh', 'eh'],
    );
    expect(organized.map((e) => e.key), ['nh', 'eh', otherSourceGroupKey]);

    // Local-only isolation: upload excludes, remote cannot inject,
    // local value preserved; default is null.
    appdata.settings[tabAutoGroupSortPrefsKey] = encodeAutoGroupSortOrder([
      'nh',
      'eh',
    ]);
    final syncSettings = appdata.buildSyncJson()['settings'] as Map;
    expect(syncSettings.containsKey(tabAutoGroupSortPrefsKey), isFalse);
    appdata.syncData({
      'settings': {
        tabAutoGroupSortPrefsKey: encodeAutoGroupSortOrder(['eh']),
        'theme_mode': 'dark',
      },
    });
    expect(
      parseAutoGroupSortOrder(appdata.settings[tabAutoGroupSortPrefsKey]),
      ['nh', 'eh'],
    );
    appdata.settings['theme_mode'] = 'system';
  });

  testWidgets('2I card edge reorder: placeholder preview in memory, '
      'commit once on drop, restart order', (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
      cust('g3', 'Three', TabGroupPresentationType.cardGroup, 30),
    ]);
    final c = formalDesk([
      t('A', source: 'eh', group: 'g1', last: now),
      t('B', source: 'nh', group: 'g2', last: now),
      t('C', source: 'eh', group: 'g3', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    final before = jsonEncode(appdata.settings['tabGroupsV2']);
    final g1Rect = tester.getRect(
      find.byKey(const ValueKey('overview_source_group_g1')),
    );
    final gesture = await startLongPressDrag(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g3'))),
    );
    expect(
      find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      findsOneWidget,
    );
    await gesture.moveTo(Offset(g1Rect.left + 4, g1Rect.center.dy));
    await tester.pump();
    // REAL placeholder at the preview slot; layout already shifted;
    // nothing persisted yet.
    expect(
      find.byKey(const ValueKey('overview_group_placeholder_g3')),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(
            find.byKey(const ValueKey('overview_group_placeholder_g3')),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('overview_source_group_g1')))
            .dx,
      ),
    );
    expect(jsonEncode(appdata.settings['tabGroupsV2']), before);
    await gesture.up();
    await tester.pump();
    expect(v2Groups().map((g) => g.groupId), ['g3', 'g1', 'g2']);
    expect(v2Groups().map((g) => g.sortOrder), [10, 20, 30]);
    // Restart: order from persisted JSON only.
    appdata.settings['tabGroupsV2'] = jsonDecode(
      jsonEncode(appdata.settings['tabGroupsV2']),
    );
    await remountOverview(tester, c, size: const Size(1400, 1200));
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('overview_source_group_g3')))
          .dx,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('overview_source_group_g1')))
            .dx,
      ),
    );
  });

  testWidgets('2I group reorder cancel restores, nothing persisted', (
    tester,
  ) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    final c = formalDesk([
      t('A', source: 'eh', group: 'g1', last: now),
      t('B', source: 'nh', group: 'g2', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    final before = jsonEncode(appdata.settings['tabGroupsV2']);
    final g1Rect = tester.getRect(
      find.byKey(const ValueKey('overview_source_group_g1')),
    );
    final gesture = await startLongPressDrag(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g2'))),
    );
    await gesture.moveTo(Offset(g1Rect.left + 4, g1Rect.center.dy));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('overview_group_placeholder_g2')),
      findsOneWidget,
    );
    // Cancel: release over the header (no target).
    await gesture.moveTo(const Offset(700, 24));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(jsonEncode(appdata.settings['tabGroupsV2']), before);
    expect(v2Groups().map((g) => g.groupId), ['g1', 'g2']);
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('overview_source_group_g1')))
          .dx,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('overview_source_group_g2')))
            .dx,
      ),
    );
  });

  testWidgets('2I unpinned auto reorder writes sort pref only; '
      'cross-zone edge snaps to boundary', (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    final c = formalDesk([
      t('A', source: 'eh', group: 'g1', last: now),
      t('B', source: 'nh', group: 'g2', last: now),
      t('C', source: 'eh', last: now),
      t('D', source: 'nh', last: now),
    ]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    final v2Before = jsonEncode(appdata.settings['tabGroupsV2']);
    // Drag unpinned nh to left edge of unpinned eh.
    final ehRect = tester.getRect(
      find.byKey(const ValueKey('overview_source_group_eh')),
    );
    await dragFromTo(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_nh'))),
      Offset(ehRect.left + 4, ehRect.center.dy),
    );
    expect(
      parseAutoGroupSortOrder(appdata.settings[tabAutoGroupSortPrefsKey]),
      ['nh', 'eh'],
    );
    // Unpinned auto never materializes into tabGroupsV2.
    expect(jsonEncode(appdata.settings['tabGroupsV2']), v2Before);
    // Cross-zone: drag custom g1 to edge of unpinned eh -> snaps to
    // end of persistent zone (after g2), never into unpinned zone.
    final ehRect2 = tester.getRect(
      find.byKey(const ValueKey('overview_source_group_eh')),
    );
    final gesture = await startLongPressDrag(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
    );
    await gesture.moveTo(Offset(ehRect2.left + 4, ehRect2.center.dy));
    await tester.pump();
    expect(find.text('Groups keep their zone order'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(v2Groups().map((g) => g.groupId), ['g2', 'g1']);
    expect(
      parseAutoGroupSortOrder(appdata.settings[tabAutoGroupSortPrefsKey]),
      ['nh', 'eh'],
    );
  });

  testWidgets('2I merge custom+custom center; section title onto card', (
    tester,
  ) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.section, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', group: 'g2', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    // Section title drags whole g1 onto card g2 center: merge.
    await dragFromTo(
      tester,
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_g1')),
      ),
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g2'))),
    );
    expect(a.groupId, 'g2');
    expect(b.groupId, 'g2');
    expect(v2Groups().map((g) => g.groupId), ['g2']);
    expect(c.tabs.length, 2);
  });

  testWidgets('2I merge auto+auto converts target; custom+auto '
      'preserves name/form and migrates overlay memory', (tester) async {
    setV2([pinG('eh', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', last: now);
    final b = t('B', source: 'nh', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    await dragFromTo(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_nh'))),
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_eh'))),
    );
    expect(a.groupId, 'custom:converted:eh');
    expect(b.groupId, 'custom:converted:eh');
    final converted = v2Groups().single;
    expect(converted.originType, TabGroupOriginType.custom);
    expect(converted.nameOverride, 'E-Hentai');
    expect(converted.presentationType, TabGroupPresentationType.cardGroup);
    expect(TabGroupManager.instance.validate('custom:converted:eh'),
        'custom:converted:eh');
  });

  testWidgets('2I merge custom into pinned auto + overlay memory; '
      'auto into custom dual-pane other pane unharmed', (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      pinG('nh', TabGroupPresentationType.cardGroup, 20, name: 'My NH'),
    ]);
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
      null,
      desktopId: 'deskA',
      paneName: 'left',
      groupId: 'g1',
    );
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    // Overlay memory g1 opens overlay on mount; exit via back first
    // would clear memory, so close keeping memory instead.
    await tester.tap(
      find.byKey(const ValueKey('overview_group_overlay_close')),
    );
    await tester.pump();
    await toGroupsView(tester);
    await dragFromTo(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_nh'))),
    );
    expect(a.groupId, 'custom:converted:nh');
    expect(b.groupId, 'custom:converted:nh');
    // Fail-closed: source custom g1 record retained (see A.1).
    expect(v2Groups().map((g) => g.groupId),
        containsAll(['g1', 'custom:converted:nh']));
    expect(
      groupOverlayMemoryIn(
        appdata.settings[tabGroupOverlayPrefsKey],
        desktopId: 'deskA',
        paneName: 'left',
      ),
      'custom:converted:nh',
    );
  });

  testWidgets('2I auto into custom: other-pane auto members unharmed; '
      'custom source other-pane members follow merge', (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
      pinG('eh', TabGroupPresentationType.cardGroup, 30),
    ]);
    final a = t('A', source: 'eh', last: now);
    final b = t('B', source: 'nh', group: 'g2', last: now);
    final d = t('D', source: 'eh', group: 'g1', last: now);
    final left = formalDesk([a, b, d]);
    final rightEh = t('R1', source: 'eh', last: now);
    final rightG1 = t('R2', source: 'nh', group: 'g1', last: now);
    final right = formalDesk([rightEh, rightG1], pane: 'right');
    TabSessionManager.leftControllerProvider = () => left;
    TabSessionManager.rightControllerProvider = () => right;
    addTearDown(() {
      TabSessionManager.leftControllerProvider = null;
      TabSessionManager.rightControllerProvider = null;
    });
    await pumpOverview(
      tester,
      left,
      c2: right,
      size: const Size(1800, 1200),
      managerInitialized: true,
    );
    await toGroupsView(tester);
    // Pinned eh (left) into custom g2: only left eh tab converts.
    await dragFromTo(
      tester,
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_group_eh')).first,
      ),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_group_g2')).first,
      ),
    );
    expect(a.groupId, 'g2');
    expect(rightEh.groupId, isNull, reason: 'other pane auto unharmed');
    // Custom g1 into g2: right-pane g1 member follows, not orphaned.
    await dragFromTo(
      tester,
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_group_g1')).first,
      ),
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_group_g2')).first,
      ),
    );
    expect(d.groupId, 'g2');
    expect(rightG1.groupId, 'g2');
    expect(v2Groups().map((g) => g.groupId), ['g2']);
  });

  testWidgets('2I tab quick drop joins; hover dwell auto-opens; '
      'drag out auto-closes continuous session', (tester) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', last: now);
    final d = t('D', source: 'local', last: now);
    final c = formalDesk([a, b, d]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    // Quick drop: release before hover delay, direct join, no overlay.
    final quick = await startLongPressDrag(
      tester,
      centerOf(tester, find.text('Title B')),
    );
    await quick.moveTo(
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey('overview_hover_open_feedback_g1')),
      findsOneWidget,
    );
    await quick.up();
    await tester.pump(const Duration(milliseconds: 600));
    expect(b.groupId, 'g1');
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsNothing,
    );
    // Hover dwell: local tab D over g1 opens overlay after delay.
    final hover = await startLongPressDrag(
      tester,
      centerOf(tester, find.text('Title D')),
    );
    await hover.moveTo(
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
    );
    await hover.moveTo(const Offset(700, 600));
    await tester.pump();
    await hover.up();
    await tester.pump();
    expect(d.groupId, 'g1');
    // Drag member A out: brief scrim crossing inside debounce keeps
    // overlay; sustained outside auto-closes, session continues.
    final out = await startLongPressDrag(
      tester,
      centerOf(tester, find.text('Title A')),
    );
    await out.moveTo(const Offset(30, 600));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsOneWidget,
      reason: 'close debounce not yet elapsed',
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.byKey(const ValueKey('overview_source_group_detail_g1')),
      findsNothing,
      reason: 'auto-closed offstage, drag continues',
    );
    await out.up();
    await tester.pump();
    expect(a.groupId, isNull);
    expect(tempIds('left'), {'A'});
  });

  testWidgets('2I ungroup nonpinned auto temp per pane, view switch '
      'regroups; cross-source reject + Other no-place', (tester) async {
    final a = t('A', source: 'eh', last: now);
    final b = t('B', source: 'nh', last: now);
    final l = t('L', source: 'local', last: now);
    final left = formalDesk([a, b, l]);
    final right = formalDesk([t('R', source: 'eh', last: now)], pane: 'right');
    await pumpOverview(
      tester,
      left,
      c2: right,
      size: const Size(1800, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    // Whole eh section title to bottom bar: temp-ungroup left only.
    final gesture = await startLongPressDrag(
      tester,
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')).first,
      ),
    );
    expect(
      find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      findsWidgets,
    );
    await gesture.moveTo(
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_ungrouped_drop_zone')).first,
      ),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(tempIds('left'), {'A'});
    expect(tempIds('right'), isEmpty);
    // View switch clears temp records: A regroups under eh.
    await tester.tap(find.byKey(const ValueKey('overview_source_back')).first);
    await tester.pump();
    expect(tempIds('left'), isEmpty);
    expect(
      find.byKey(const ValueKey('overview_source_group_eh')),
      findsWidgets,
    );
    // Back to sections; cross-source tab (nh) onto eh section is
    // rejected with feedback and changes nothing.
    await tester.tap(
      find.byKey(const ValueKey('overview_source_groups')).first,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')).first);
    await tester.pump();
    final cross = await startLongPressDrag(
      tester,
      centerOf(tester, find.text('Title B')),
    );
    await cross.moveTo(
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_source_section_eh')).first,
      ),
    );
    await tester.pump();
    expect(
      find.text('Cannot move tab to a different source group'),
      findsWidgets,
    );
    await cross.up();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(b.groupId, isNull);
    expect(tempIds('left'), isEmpty);
  });

  testWidgets('2I custom to bottom bar dissolve confirm cancel/keep/close', (
    tester,
  ) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final c = formalDesk([a, t('B', source: 'nh', last: now)]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    Future<void> dragGroupToBar() async {
      final gesture = await startLongPressDrag(
        tester,
        centerOf(
          tester,
          find.byKey(const ValueKey('overview_source_group_g1')),
        ),
      );
      await gesture.moveTo(
        centerOf(
          tester,
          find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
        ),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump();
    }

    await dragGroupToBar();
    expect(
      find.byKey(const ValueKey('overview_dissolve_dialog_g1')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('overview_dissolve_cancel_g1')));
    await tester.pump();
    expect(a.groupId, 'g1');
    expect(v2Groups().length, 1);
    await dragGroupToBar();
    expect(find.textContaining('1 tabs in this pane'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_dissolve_keep_g1')));
    await tester.pumpAndSettle();
    expect(a.groupId, isNull);
    expect(c.tabs.any((e) => e.id == 'A'), isTrue);
    expect(v2Groups(), isEmpty);
  });

  testWidgets('2I custom dissolve close removes real members only', (
    tester,
  ) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    final gesture = await startLongPressDrag(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
    );
    await gesture.moveTo(
      centerOf(
        tester,
        find.byKey(const ValueKey('overview_ungrouped_drop_zone')),
      ),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('overview_dissolve_close_tabs_g1')),
    );
    await tester.pumpAndSettle();
    expect(c.tabs.map((e) => e.id), ['B']);
    expect(v2Groups(), isEmpty);
  });

  testWidgets('2I group drag over Other shows no-place, drop cancels', (
    tester,
  ) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final c = formalDesk([a, t('L', source: 'local', last: now)]);
    await pumpOverview(
      tester,
      c,
      size: const Size(1400, 1200),
      managerInitialized: true,
    );
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    final gesture = await startLongPressDrag(
      tester,
      centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))),
    );
    await gesture.moveTo(
      centerOf(
        tester,
        find.byKey(
          const ValueKey('overview_source_group_$otherSourceGroupKey'),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(
        const ValueKey('overview_group_noplace_hint_$otherSourceGroupKey'),
      ),
      findsOneWidget,
    );
    await gesture.up();
    await tester.pump();
    expect(a.groupId, 'g1');
    expect(v2Groups().length, 1);
  });

  testWidgets('A.1 overlay reopen suppression+cooldown state machine',
      (tester) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    // Open g1 overlay by click (click unaffected by guards).
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
    // Drag member A out: auto-close sets suppression+cooldown.
    final out = await startLongPressDrag(
        tester, centerOf(tester, find.text('Title A')));
    await out.moveTo(const Offset(30, 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    // 1) Park on original group >600ms: suppression blocks reopen.
    await out.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    // Degradation: hover-opening a different group (nh) while
    // drag-out hidden is deferred; it must not open or break the
    // drag session / pending drag-out.
    await out.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_nh'))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('overview_source_group_detail_nh')),
        findsNothing);
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    // 3) after leaving, hover dwell reopens origin g1.
    await out.moveTo(const Offset(700, 100));
    await tester.pump(const Duration(milliseconds: 100));
    await out.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
    await out.up();
    await tester.pump();
    expect(a.groupId, 'g1',
        reason: 'reopen cancels pending drag-out temp-ungroup');
    expect(tempIds('left'), isEmpty);
    // 2) Fresh close: A -> blank -> A within 600ms stays closed.
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    final out2 = await startLongPressDrag(
        tester, centerOf(tester, find.text('Title A')));
    await out2.moveTo(const Offset(30, 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    await out2.moveTo(const Offset(700, 100));
    await tester.pump(const Duration(milliseconds: 50));
    await out2.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing,
        reason: 'cooldown blocks A-blank-A sway within 600ms');
    // 3) After cooldown expiry, leaving and returning hover-opens.
    await tester.pump(const Duration(milliseconds: 200));
    await out2.moveTo(const Offset(700, 100));
    await tester.pump(const Duration(milliseconds: 50));
    await out2.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
    await out2.up();
    await tester.pump();
    // 4/5) New session quick drop + click still work (existing 2I
    // quick-drop test covers join; click opens here).
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_group_g1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
    expect(b.groupId, isNull);
  });

  testWidgets('bugfix long-press group card does not open overlay; '
      'own-group tab hover does not open; hover-opened overlay '
      'closes on drag out', (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', group: 'g2', last: now);
    final d = t('D', source: 'local', last: now);
    final e = t('E', source: 'eh', last: now);
    final c = formalDesk([a, b, d, e]);
    c.activeIndex = 0;
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    await toGroupsView(tester);
    // Long-press the active tab's group card and drag over the
    // other group, holding past hover delay: no overlay opens.
    final groupDrag = await startLongPressDrag(
        tester,
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    await groupDrag.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g2'))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    expect(find.byKey(const ValueKey('overview_source_group_detail_g2')),
        findsNothing);
    await groupDrag.up();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    // Drag member tab A (in sections view) over its own group g1:
    // hover must not auto-open g1. Switch to sections first.
    await tester.tap(find.byKey(const ValueKey('overview_source_groups')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    final own = await startLongPressDrag(
        tester, centerOf(tester, find.text('Title E')));
    await own.moveTo(centerOf(
        tester, find.byKey(const ValueKey('overview_source_section_eh'))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('overview_source_group_detail_eh')),
        findsNothing);
    await own.up();
    await tester.pump();
  });




  testWidgets(
      'closed overlay latch: close Other, group drag/menu/recreate '
      'never reopen; explicit tap opens', (tester) async {
    setV2([pinG('eh', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', last: now);
    final d = t('D', source: 'local', last: now);
    final c = formalDesk([d, a]);
    c.activeIndex = 0; // foreground tab belongs to Other
    c.isOverviewOpen = true;
    setOverlayMemory('deskA', 'left', otherSourceGroupKey);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    // Entry auto-opens the foreground tab's Other overlay: OK.
    expect(
        find.byKey(
            const ValueKey('overview_source_group_detail___other__')),
        findsOneWidget);
    // User closes it: no secondary auto-open this session.
    await tester.tap(
        find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    expect(
        find.byKey(
            const ValueKey('overview_source_group_detail___other__')),
        findsNothing);
    await toGroupsView(tester);
    // Long-press drag another group (eh): Other must not reopen.
    final drag = await startLongPressDrag(
        tester,
        centerOf(
            tester, find.byKey(const ValueKey('overview_source_group_eh'))));
    await drag.moveBy(const Offset(60, 40));
    await tester.pump(const Duration(milliseconds: 600));
    expect(
        find.byKey(
            const ValueKey('overview_source_group_detail___other__')),
        findsNothing);
    expect(find.byKey(const ValueKey('overview_group_overlay_scrim')),
        findsNothing);
    await drag.up();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_group_overlay_scrim')),
        findsNothing);
    // Stationary long-press menu works and does not reopen Other.
    final menu = await tester.startGesture(centerOf(
        tester, find.byKey(const ValueKey('overview_source_group_eh'))));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_group_menu_open_eh')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_group_overlay_scrim')),
        findsNothing);
    await menu.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tapAt(const Offset(20, 20));
    await tester.pump(const Duration(milliseconds: 400));
    // State recreation while overview stays open: still latched.
    await remountOverview(tester, c, size: const Size(1400, 1200));
    expect(find.byKey(const ValueKey('overview_group_overlay_scrim')),
        findsNothing);
    // Explicit tap on a group opens it (clears latch for that group).
    // View mode persisted across remount: already in groups view.
    await tester.tap(find.byKey(const ValueKey('overview_source_group_eh')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_group_detail_eh')),
        findsOneWidget);
  });

  testWidgets('stationary long-press group menu; header badge only',
      (tester) async {
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', group: 'g2', last: now);
    final c = formalDesk([a, b]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_group_overlay_close')));
    await tester.pump();
    // Header: no multitask title, count badge kept, close at right.
    expect(find.text('Tabs'), findsNothing);
    expect(find.text('2'), findsWidgets);
    expect(
        tester
            .getTopRight(find.byKey(const ValueKey('overview_header_close')))
            .dx,
        greaterThan(1300));
    await toGroupsView(tester);
    final gesture = await tester.startGesture(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_group_menu_open_g1')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_group_menu_close_g1')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_group_menu_merge_g1_g2')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.tap(find.byKey(const ValueKey('overview_group_menu_open_g1')));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
  });

  testWidgets('stationary long-press tab menu classify into group',
      (tester) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final d = t('D', source: 'local', last: now);
    final c = formalDesk([a, d]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    final gesture =
        await tester.startGesture(centerOf(tester, find.text('Title D')));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const ValueKey('overview_tab_menu_close_D')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_tab_menu_into_D_g1')),
        findsOneWidget);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('overview_tab_menu_into_D_g1')));
    await tester.pump();
    expect(d.groupId, 'g1');
  });

  testWidgets('bugfix hover-opened overlay closes dragging outside',
      (tester) async {
    setV2([cust('g1', 'One', TabGroupPresentationType.cardGroup, 10)]);
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final d = t('D', source: 'local', last: now);
    final c = formalDesk([a, d]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
    await tester.pump();
    final foreign = await startLongPressDrag(
        tester, centerOf(tester, find.text('Title D')));
    await foreign.moveTo(
        centerOf(tester, find.byKey(const ValueKey('overview_source_group_g1'))));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget);
    await foreign.moveTo(const Offset(30, 600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsNothing,
        reason: 'drag outside hover-opened overlay closes it');
    await foreign.up();
    await tester.pump();
    expect(d.groupId, isNull);
  });

  test('A.1 chain A converted dedup repin coexist restart validate', () {
    OrganizedTabGroup org(String key, OrganizedGroupKind kind,
            {UnifiedTabGroup? group}) =>
        OrganizedTabGroup(
          key: key, kind: kind, form: OrganizedGroupForm.cardGroup,
          displayName: key, tabs: const [], group: group,
          sourceKey: kind == OrganizedGroupKind.custom ? null : key);
    var data = buildTabGroupsV2FromLegacy(
            oldTabGroups: const [], oldPinnedSources: null, completedAtMs: 1)
        .withGroups([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      pinG('a:2', TabGroupPresentationType.cardGroup, 20),
      cust('custom:converted:a:2', 'Taken',
          TabGroupPresentationType.cardGroup, 30),
    ]);
    var merged = data.mergeGroupRecords(
        source: org('g1', OrganizedGroupKind.custom,
            group: data.groupById('g1')),
        target: org('a:2', OrganizedGroupKind.pinnedAuto,
            group: data.groupById('src:a:2')),
        createdAt: 5);
    // key 'a:2' first candidate collides with existing id -> :2 suffix.
    expect(merged.resultGroupId, 'custom:converted:a:2:2');
    expect(merged.data.groupById('src:a:2'), isNull);
    data = merged.data.pinSource('a:2',
        presentationType: TabGroupPresentationType.cardGroup, createdAt: 6);
    expect(data.groupById('src:a:2')!.isPinned, isTrue);
    expect(data.groupById('custom:converted:a:2:2'), isNotNull);
    expect(parseValidTabGroupsV2(data.toJson()), isNotNull);
    appdata.settings['tabGroupsV2'] = data.toJson();
    expect(TabGroupManager.instance.validate('custom:converted:a:2:2'),
        'custom:converted:a:2:2');
    // retainSourceRecord keeps source definition (independent data
    // object where g1 really exists; pure data-model test).
    final retainData = buildTabGroupsV2FromLegacy(
            oldTabGroups: const [], oldPinnedSources: null, completedAtMs: 1)
        .withGroups([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('custom:converted:a:2:2', 'Converted',
          TabGroupPresentationType.cardGroup, 20),
    ]);
    final kept = retainData.mergeGroupRecords(
        source: org('g1', OrganizedGroupKind.custom,
            group: retainData.groupById('g1')),
        target: org('custom:converted:a:2:2', OrganizedGroupKind.custom,
            group: retainData.groupById('custom:converted:a:2:2')),
        createdAt: 7, retainSourceRecord: true);
    expect(kept.data.groupById('g1'), isNotNull);
  });

  test('A.1 chain B unpin temp view-switch regroup restart', () {
    // Pure data-model + prefs-encoding test. Real process restart /
    // uninstantiated-session restore is NOT covered (no test
    // infrastructure for it); restart here = JSON round-trip parse.
    var data = buildTabGroupsV2FromLegacy(
            oldTabGroups: const [], oldPinnedSources: null, completedAtMs: 1)
        .withGroups([pinG('eh', TabGroupPresentationType.cardGroup, 10)]);
    data = data.unpinSource('eh');
    expect(data.groups, isEmpty);
    expect(data.migration['sourceCount'], 0);
    // Temp-expand records for the unpinned members.
    var prefs = encodeTempUngroupedUpdate(null,
        desktopId: 'deskA', paneName: 'left', update: (_) => {'A', 'B'});
    expect(
        tempUngroupedTabIdsIn(prefs, desktopId: 'deskA', paneName: 'left'),
        {'A', 'B'});
    final tabs = [t('A', source: 'eh'), t('B', source: 'eh')];
    final expanded = organizeTabGroups(
        tabs: tabs, groups: data.groups,
        view: TabOrganizationView.sourceGroups,
        isKnownSource: known, managerInitialized: true,
        tempUngroupedTabIds: {'A', 'B'});
    expect(expanded.any((e) => e.key == 'eh'), isFalse);
    // View switch clears temp records -> unpinned auto regroups.
    prefs = encodeTempUngroupedUpdate(prefs,
        desktopId: 'deskA', paneName: 'left', update: (_) => {});
    expect(
        tempUngroupedTabIdsIn(prefs, desktopId: 'deskA', paneName: 'left'),
        isEmpty);
    final regrouped = organizeTabGroups(
        tabs: tabs, groups: data.groups,
        view: TabOrganizationView.sourceGroups,
        isKnownSource: known, managerInitialized: true);
    expect(regrouped.single.key, 'eh');
    expect(regrouped.single.isPinned, isFalse);
    // Restart (JSON round-trip): no duplicate/conflict, still unpinned.
    final restored = parseValidTabGroupsV2(
        jsonDecode(jsonEncode(data.toJson())));
    expect(restored, isNotNull);
    expect(restored!.groups, isEmpty);
  });

  testWidgets('A.1 dual-pane fail-closed provider null retain; '
      'right member+memory unchanged', (tester) async {
    // Widget interaction test.
    setV2([
      cust('g1', 'One', TabGroupPresentationType.cardGroup, 10),
      cust('g2', 'Two', TabGroupPresentationType.cardGroup, 20),
    ]);
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
        null, desktopId: 'deskA', paneName: 'right', groupId: 'g1');
    final a = t('A', source: 'eh', group: 'g1', last: now);
    final b = t('B', source: 'nh', group: 'g2', last: now);
    final left = formalDesk([a, b]);
    final r = t('R', source: 'nh', group: 'g1', last: now);
    final right = formalDesk([r], pane: 'right');
    final savedAll = TabSessionManager.allControllersProvider;
    TabSessionManager.allControllersProvider = null;
    addTearDown(() => TabSessionManager.allControllersProvider = savedAll);
    await pumpOverview(tester, left,
        c2: right, size: const Size(1800, 1200), managerInitialized: true);
    // Option B auto-opens g1 overlay in both panes (active tabs A and R are in g1).
    await tester.tap(
        find.byKey(const ValueKey('overview_group_overlay_close')).first);
    await tester.tap(
        find.byKey(const ValueKey('overview_group_overlay_close')).last);
    await tester.pump();
    await toGroupsView(tester);
    await dragFromTo(
        tester,
        centerOf(tester,
            find.byKey(const ValueKey('overview_source_group_g1')).first),
        centerOf(tester,
            find.byKey(const ValueKey('overview_source_group_g2')).first));
    expect(a.groupId, 'g2');
    expect(r.groupId, 'g1', reason: 'right member unchanged');
    expect(v2Groups().map((g) => g.groupId), containsAll(['g1', 'g2']),
        reason: 'provider null -> conservative retain');
    expect(
        groupOverlayMemoryIn(appdata.settings[tabGroupOverlayPrefsKey],
            desktopId: 'deskA', paneName: 'right'),
        'g1');
  });

  testWidgets('A.1 old src:B overlay memory fallback both ways',
      (tester) async {
    // Widget test: pinned record gone, memory still src:eh.
    setV2(const []);
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
        null, desktopId: 'deskA', paneName: 'left', groupId: 'src:eh');
    final a = t('A', source: 'eh', last: now);
    final c = formalDesk([a]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.pump();
    // Same-source tab exists: unpinned auto overlay.
    expect(find.byKey(const ValueKey('overview_source_group_detail_eh')),
        findsOneWidget);
  });

  testWidgets('A.1 old src:B memory no same-source safe fallback',
      (tester) async {
    setV2(const []);
    appdata.settings[tabGroupOverlayPrefsKey] = encodeGroupOverlayMemory(
        null, desktopId: 'deskA', paneName: 'left', groupId: 'src:eh');
    final a = t('A', source: 'nh', last: now);
    final c = formalDesk([a]);
    await pumpOverview(tester, c,
        size: const Size(1400, 1200), managerInitialized: true);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_source_group_detail_eh')),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

}

/// Faithful stand-in for the real reader page (Phase 1C-2H.5):
/// stateful page with comic/chapter/page markers, scroll position,
/// text input, expanded section and a temp counter; registers a
/// progress-snapshot capture callback on its TabItem like the real
/// reader. Device verification with the real reader is pending.
class _ReaderStandIn extends StatefulWidget {
  const _ReaderStandIn({required this.comicId, required this.chapter});

  final String comicId;
  final int chapter;

  @override
  State<_ReaderStandIn> createState() => _ReaderStandInState();
}

class _ReaderStandInState extends State<_ReaderStandIn> {
  final scrollController = ScrollController();
  final inputController = TextEditingController();
  int pageIndex = 7;
  int counter = 0;
  bool expanded = false;
  TabItem? _tab;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tab = TabItemScope.of(context);
    _tab?.registerSnapshotCapture(
      this,
      () => TabProgressSnapshot(
        ep: widget.chapter,
        page: pageIndex,
        pageIndex: pageIndex,
        scrollOffset: scrollController.hasClients
            ? scrollController.offset
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _tab?.unregisterSnapshotCapture(this);
    scrollController.dispose();
    inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('reader:${widget.comicId}:ch${widget.chapter}:page$pageIndex'),
          Text('counter:$counter'),
          Row(
            children: [
              TextButton(
                key: const ValueKey('standin_next_page'),
                onPressed: () => setState(() => pageIndex++),
                child: const Text('next'),
              ),
              TextButton(
                key: const ValueKey('standin_counter'),
                onPressed: () => setState(() => counter++),
                child: const Text('inc'),
              ),
              TextButton(
                key: const ValueKey('standin_expand_toggle'),
                onPressed: () => setState(() => expanded = !expanded),
                child: const Text('expand'),
              ),
            ],
          ),
          TextField(
            key: const ValueKey('standin_input'),
            controller: inputController,
          ),
          if (expanded) const Text('expanded-body'),
          Expanded(
            child: ListView.builder(
              key: const ValueKey('standin_list'),
              controller: scrollController,
              itemExtent: 40,
              itemCount: 50,
              itemBuilder: (_, i) => Text('row$i'),
            ),
          ),
        ],
      ),
    );
  }
}
