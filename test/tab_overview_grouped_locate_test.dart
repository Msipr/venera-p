import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

const _now = 10000000000;

TabItem _tab(
  String id, {
  String? source,
  String? group,
  int? last,
}) => TabItem(
  id: id,
  title: 'Title $id',
  intent: TabIntent(
    type: 'comic',
    title: 'Title $id',
    sourceKey: source,
  ),
  groupId: group,
  lastActivatedAt: last ?? _now,
);

bool _known(String k) => {'s1', 's2', 's3', 's4', 's5', 'eh', 'nh'}.contains(k);
String? _nameOf(String k) => {
  's1': 'Source 1',
  's2': 'Source 2',
  's3': 'Source 3',
  's4': 'Source 4',
  's5': 'Source 5',
  'eh': 'E-Hentai',
  'nh': 'nHentai',
}[k];

void _setV2(List<UnifiedTabGroup> groups) {
  appdata.settings['tabGroupsV2'] = buildTabGroupsV2FromLegacy(
    oldTabGroups: const [],
    oldPinnedSources: null,
    completedAtMs: 1,
  ).withGroups(groups).toJson();
}

void _setViewMode(String desktopId, String paneName, String mode) {
  final existing = appdata.settings['tabSourceViewPrefs'];
  final scopes = <String, Map<String, String>>{};
  if (existing is Map && existing['scopes'] is Map) {
    for (final e in (existing['scopes'] as Map).entries) {
      if (e.value is Map) {
        scopes['${e.key}'] = {
          for (final p in (e.value as Map).entries) '${p.key}': '${p.value}',
        };
      }
    }
  }
  (scopes[desktopId] ??= {})[paneName] = mode;
  appdata.settings['tabSourceViewPrefs'] = {
    'version': 1,
    'scopes': scopes,
  };
}

void _setCollapsePrefs(
  String desktopId,
  String paneName,
  List<String> collapsedKeys,
) {
  appdata.settings['tabSourceCollapsePrefs'] = {
    'version': 1,
    'scopes': {
      desktopId: {paneName: collapsedKeys},
    },
  };
}

void _setOverlayMemory(String desktopId, String paneName, String? groupId) {
  appdata.settings[tabGroupOverlayPrefsKey] = groupId == null
      ? null
      : {
          'version': 1,
          'scopes': {
            desktopId: {paneName: groupId},
          },
        };
}

UnifiedTabGroup _customGroup(
  String id,
  String name,
  TabGroupPresentationType presentation,
  int sortOrder,
) => UnifiedTabGroup(
  groupId: id,
  originType: TabGroupOriginType.custom,
  presentationType: presentation,
  sortOrder: sortOrder,
  createdAt: 100,
  nameOverride: name,
);

UnifiedTabGroup _pinnedGroup(
  String sourceKey,
  TabGroupPresentationType presentation,
  int sortOrder,
) => UnifiedTabGroup(
  groupId: UnifiedTabGroup.pinnedGroupId(sourceKey),
  originType: TabGroupOriginType.autoSource,
  presentationType: presentation,
  isPinned: true,
  sourceKey: sourceKey,
  sortOrder: sortOrder,
);

TabPaneController _formalDesk(
  List<TabItem> tabs, {
  String desktopId = 'deskLoc',
  String pane = 'left',
  int activeIndex = 0,
}) {
  final c = TabPaneController(
    name: pane,
    desktopId: desktopId,
    initialTabs: tabs,
  );
  c.activeIndex = activeIndex;
  c.isOverviewOpen = true;
  return c;
}

Future<void> _pumpOverview(
  WidgetTester tester,
  TabPaneController c, {
  TabPaneController? c2,
  Size size = const Size(800, 600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  Widget pane(TabPaneController cc) => Expanded(
    child: TabOverviewOverlay(
      key: ValueKey('locate_pane_${cc.desktopId}_${cc.name}'),
      controller: cc,
      nowMsProvider: () => _now,
      isKnownSource: _known,
      sourceNameOf: _nameOf,
      sourceManagerInitialized: true,
    ),
  );

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Row(children: [pane(c), if (c2 != null) pane(c2)])),
    ),
  );
  await tester.pump();
}

Future<void> _pumpLocateFrames(WidgetTester tester, [int count = 12]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump();
  }
}

void _expectFullyInsideVertical(
  Rect item,
  Rect viewport, {
  String? reason,
}) {
  expect(
    item.top,
    greaterThanOrEqualTo(viewport.top - 1.0),
    reason: reason ?? 'item top ${item.top} above viewport top ${viewport.top}',
  );
  expect(
    item.bottom,
    lessThanOrEqualTo(viewport.bottom + 1.0),
    reason:
        reason ??
        'item bottom ${item.bottom} below viewport bottom ${viewport.bottom}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_grouped_locate_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_grouped_locate_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
  });

  setUp(() {
    SourceGroupCollapseStore.instance.reset();
    appdata.settings['tabSourceCollapsePrefs'] = null;
    appdata.settings['tabSourceViewPrefs'] = null;
    appdata.settings['tabPinnedSources'] = null;
    appdata.settings['tabGroupsV2'] = null;
    appdata.settings[tabGroupOverlayPrefsKey] = null;
    appdata.settings[tabAutoGroupSortPrefsKey] = null;
    appdata.settings['tabCardSize'] = 'adaptive';
    appdata.settings['tabIdleThresholdDays'] = 7;
    appdata.settings['tabSwipeDismissEnabled'] = true;
  });

  group('normal mode with persistent groups', () {
    testWidgets('active tab deep in flatTabs jumps normalGrid into view', (
      tester,
    ) async {
      _setV2([_customGroup('g1', 'Pinned', TabGroupPresentationType.section, 1)]);
      final tabs = <TabItem>[
        _tab('G0', source: 'eh', group: 'g1'),
        for (var i = 0; i < 28; i++) _tab('F$i', source: 'nh'),
      ];
      final c = _formalDesk(tabs, activeIndex: 25); // F24
      await _pumpOverview(tester, c, size: const Size(600, 800));
      await _pumpLocateFrames(tester, 20);

      final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      final gridController = grid.controller!;
      expect(gridController.position.pixels, greaterThan(0));

      final pinnedScroll = tester.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('overview_pinned_scroll')),
      );
      expect(pinnedScroll.controller!.position.pixels, 0);

      final viewportRect = tester.getRect(find.byType(MasonryGridView));
      final cardRect = tester.getRect(
        find.byKey(const ValueKey('overview_card_header_F24')),
      );
      _expectFullyInsideVertical(cardRect, viewportRect);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'active tab inside persistent group scrolls persistent area, not normalGrid',
      (tester) async {
        _setV2([
          _customGroup('g1', 'G1', TabGroupPresentationType.section, 1),
          _customGroup('g2', 'G2', TabGroupPresentationType.section, 2),
          _customGroup('g3', 'G3', TabGroupPresentationType.section, 3),
        ]);
        final tabs = <TabItem>[
          _tab('A0', source: 'eh', group: 'g1'),
          _tab('B0', source: 'eh', group: 'g2'),
          _tab('C0', source: 'eh', group: 'g3'),
          for (var i = 0; i < 20; i++) _tab('F$i', source: 'nh'),
        ];
        final c = _formalDesk(tabs, activeIndex: 2); // C0 in g3
        await _pumpOverview(tester, c, size: const Size(500, 700));
        await _pumpLocateFrames(tester, 12);

        final grid = tester.widget<MasonryGridView>(
          find.byType(MasonryGridView),
        );
        expect(grid.controller!.position.pixels, 0);

        final pinnedFinder = find.byKey(
          const ValueKey('overview_pinned_scroll'),
        );
        final pinnedScroll = tester.widget<SingleChildScrollView>(pinnedFinder);
        expect(pinnedScroll.controller!.position.pixels, greaterThan(0));

        final pinnedRect = tester.getRect(pinnedFinder);
        final cardRect = tester.getRect(
          find.byKey(const ValueKey('overview_card_header_C0')),
        );
        _expectFullyInsideVertical(cardRect, pinnedRect);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'active tab inside bottom persistent cardGroup auto-opens overlay on first frame, jumps to active tab, and locates card on close',
      (tester) async {
        _setV2([
          for (var i = 0; i < 8; i++)
            _customGroup(
              'cg$i',
              'CardGroup $i',
              TabGroupPresentationType.cardGroup,
              i,
            ),
        ]);
        final tabs = <TabItem>[
          for (var i = 0; i < 7; i++)
            _tab('C$i', source: 'eh', group: 'cg$i'),
          for (var i = 0; i < 26; i++)
            _tab('C7_$i', source: 'eh', group: 'cg7'),
          for (var i = 0; i < 16; i++) _tab('F$i', source: 'nh'),
        ];
        final activeIndex = tabs.indexWhere((t) => t.id == 'C7_24');
        final c = _formalDesk(tabs, activeIndex: activeIndex);
        await _pumpOverview(tester, c, size: const Size(500, 750));

        // First frame: overlay for cg7 is already open (zero-flicker Option B).
        expect(
          find.byKey(const ValueKey('overview_source_group_detail_cg7')),
          findsOneWidget,
        );

        await _pumpLocateFrames(tester, 12);

        final detailScrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        final detailGrid = tester.widget<GridView>(detailScrollFinder);
        expect(detailGrid.controller!.position.pixels, greaterThan(0));
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_C7_24'))),
          tester.getRect(detailScrollFinder),
        );

        final grid = tester.widget<MasonryGridView>(
          find.byType(MasonryGridView),
        );
        expect(grid.controller!.position.pixels, 0);

        // Close overlay -> underlying persistent area locates cg7 card; normalGrid stays at 0.
        await tester.tap(
          find.byKey(const ValueKey('overview_group_overlay_close')),
        );
        await tester.pump();
        await _pumpLocateFrames(tester, 12);

        expect(
          find.byKey(const ValueKey('overview_source_group_detail_cg7')),
          findsNothing,
        );
        expect(grid.controller!.position.pixels, 0);

        final pinnedFinder = find.byKey(
          const ValueKey('overview_pinned_scroll'),
        );
        final pinnedScroll = tester.widget<SingleChildScrollView>(pinnedFinder);
        expect(pinnedScroll.controller!.position.pixels, greaterThan(0));

        final pinnedRect = tester.getRect(pinnedFinder);
        final targetGroupRect = tester.getRect(
          find.byKey(const ValueKey('overview_source_group_cg7')),
        );
        _expectFullyInsideVertical(targetGroupRect, pinnedRect);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('sourceSections mode', () {
    testWidgets(
      'active tab in far collapsed section (tempExpanded) jumps into view without mutating collapse store',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceSections');
        _setCollapsePrefs('deskLoc', 'left', ['s4']);
        final tabs = <TabItem>[
          for (var i = 0; i < 6; i++) _tab('S1_$i', source: 's1'),
          for (var i = 0; i < 6; i++) _tab('S2_$i', source: 's2'),
          for (var i = 0; i < 6; i++) _tab('S3_$i', source: 's3'),
          for (var i = 0; i < 6; i++) _tab('S4_$i', source: 's4'),
          for (var i = 0; i < 4; i++) _tab('S5_$i', source: 's5'),
        ];
        final activeIndex = tabs.indexWhere((t) => t.id == 'S4_4');
        final c = _formalDesk(tabs, activeIndex: activeIndex);
        await _pumpOverview(tester, c, size: const Size(600, 750));
        await _pumpLocateFrames(tester, 15);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_scroll'),
        );
        final scrollView = tester.widget<CustomScrollView>(scrollFinder);
        expect(scrollView.controller!.position.pixels, greaterThan(0));

        final viewportRect = tester.getRect(scrollFinder);
        final cardRect = tester.getRect(
          find.byKey(const ValueKey('overview_card_header_S4_4')),
        );
        _expectFullyInsideVertical(cardRect, viewportRect);

        // tempExpanded must remain derived only and never overwrite collapse store.
        final scope = sourcePrefsScopeKey(
          desktopId: c.desktopId,
          paneName: c.name,
          temporaryIdentity: c,
        );
        expect(
          SourceGroupCollapseStore.instance.isCollapsedIn(scope, 's4'),
          isTrue,
        );
        expect(
          find.byKey(const ValueKey('overview_source_section_temp_s4')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('active tab in first visible section stays at offset 0', (
      tester,
    ) async {
      _setViewMode('deskLoc', 'left', 'sourceSections');
      final tabs = <TabItem>[
        for (var i = 0; i < 6; i++) _tab('S1_$i', source: 's1'),
        for (var i = 0; i < 6; i++) _tab('S2_$i', source: 's2'),
        for (var i = 0; i < 6; i++) _tab('S3_$i', source: 's3'),
      ];
      final c = _formalDesk(tabs, activeIndex: 0);
      await _pumpOverview(tester, c, size: const Size(800, 600));
      await _pumpLocateFrames(tester, 10);

      final scrollView = tester.widget<CustomScrollView>(
        find.byKey(const ValueKey('overview_source_scroll')),
      );
      expect(scrollView.controller!.position.pixels, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'active tab inside below-fold cardGroup auto-opens overlay, jumps to active tab, and locates card on close',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceSections');
        // Persistent groups always sort before non-persistent sections; place
        // 3 persistent sections above the pinned cardGroup so s4 sits below fold.
        _setV2([
          _pinnedGroup('s1', TabGroupPresentationType.section, 10),
          _pinnedGroup('s2', TabGroupPresentationType.section, 20),
          _pinnedGroup('s3', TabGroupPresentationType.section, 30),
          _pinnedGroup('s4', TabGroupPresentationType.cardGroup, 40),
        ]);
        final tabs = <TabItem>[
          for (var i = 0; i < 6; i++) _tab('S1_$i', source: 's1'),
          for (var i = 0; i < 6; i++) _tab('S2_$i', source: 's2'),
          for (var i = 0; i < 6; i++) _tab('S3_$i', source: 's3'),
          for (var i = 0; i < 26; i++) _tab('S4_$i', source: 's4'),
        ];
        final activeIndex = tabs.indexWhere((t) => t.id == 'S4_24');
        final c = _formalDesk(tabs, activeIndex: activeIndex);
        await _pumpOverview(tester, c, size: const Size(600, 600));

        expect(
          find.byKey(const ValueKey('overview_source_group_detail_s4')),
          findsOneWidget,
        );
        await _pumpLocateFrames(tester, 12);

        final detailScrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        final detailGrid = tester.widget<GridView>(detailScrollFinder);
        expect(detailGrid.controller!.position.pixels, greaterThan(0));
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_S4_24'))),
          tester.getRect(detailScrollFinder),
        );

        await tester.tap(
          find.byKey(const ValueKey('overview_group_overlay_close')),
        );
        await tester.pump();
        await _pumpLocateFrames(tester, 15);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_scroll'),
        );
        final scrollView = tester.widget<CustomScrollView>(scrollFinder);
        expect(scrollView.controller!.position.pixels, greaterThan(0));

        final viewportRect = tester.getRect(scrollFinder);
        final groupCardRect = tester.getRect(
          find.byKey(const ValueKey('overview_source_group_s4')),
        );
        _expectFullyInsideVertical(groupCardRect, viewportRect);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('sourceGroups mode', () {
    testWidgets(
      'active tab in last group card auto-opens overlay and locates card on close',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceGroups');
        final groups = [
          for (var i = 0; i < 16; i++)
            _customGroup(
              'cg$i',
              'Group $i',
              TabGroupPresentationType.cardGroup,
              i,
            ),
        ];
        _setV2(groups);
        final tabs = [
          for (var i = 0; i < 16; i++) _tab('T$i', source: 'eh', group: 'cg$i'),
        ];
        final c = _formalDesk(tabs, activeIndex: 15); // cg15
        await _pumpOverview(tester, c, size: const Size(500, 500));
        expect(
          find.byKey(const ValueKey('overview_source_group_detail_cg15')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('overview_group_overlay_close')),
        );
        await tester.pump();
        await _pumpLocateFrames(tester, 15);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_groups_scroll'),
        );
        final scrollView = tester.widget<CustomScrollView>(scrollFinder);
        expect(scrollView.controller!.position.pixels, greaterThan(0));

        final viewportRect = tester.getRect(scrollFinder);
        final groupCardRect = tester.getRect(
          find.byKey(const ValueKey('overview_source_group_cg15')),
        );
        _expectFullyInsideVertical(groupCardRect, viewportRect);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'source cardGroup auto-opens overlay and jumps to trailing active tab',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceGroups');
        final tabs = [
          for (var i = 0; i < 26; i++) _tab('EH_$i', source: 'eh'),
          _tab('NH_0', source: 'nh'),
        ];
        final c = _formalDesk(tabs, activeIndex: 25); // EH_25
        await _pumpOverview(tester, c, size: const Size(600, 600));
        expect(
          find.byKey(const ValueKey('overview_source_group_detail_eh')),
          findsOneWidget,
        );
        await _pumpLocateFrames(tester, 12);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        expect(
          tester.widget<GridView>(scrollFinder).controller!.position.pixels,
          greaterThan(0),
        );
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_EH_25'))),
          tester.getRect(scrollFinder),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'custom cardGroup auto-opens overlay and jumps to trailing active tab',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceGroups');
        _setV2([
          _customGroup('cust1', 'Custom 1', TabGroupPresentationType.cardGroup, 1),
        ]);
        final tabs = [
          for (var i = 0; i < 26; i++)
            _tab('C_$i', source: 'eh', group: 'cust1'),
          _tab('NH_0', source: 'nh'),
        ];
        final c = _formalDesk(tabs, activeIndex: 25); // C_25
        await _pumpOverview(tester, c, size: const Size(600, 600));
        expect(
          find.byKey(const ValueKey('overview_source_group_detail_cust1')),
          findsOneWidget,
        );
        await _pumpLocateFrames(tester, 12);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        expect(
          tester.widget<GridView>(scrollFinder).controller!.position.pixels,
          greaterThan(0),
        );
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_C_25'))),
          tester.getRect(scrollFinder),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'other cardGroup auto-opens overlay and jumps to trailing active tab',
      (tester) async {
        _setViewMode('deskLoc', 'left', 'sourceGroups');
        final tabs = [
          _tab('EH_0', source: 'eh'),
          for (var i = 0; i < 26; i++) _tab('O_$i', source: 'local'),
        ];
        final c = _formalDesk(tabs, activeIndex: 26); // O_25 in __other__
        await _pumpOverview(tester, c, size: const Size(600, 600));
        expect(
          find.byKey(const ValueKey('overview_source_group_detail___other__')),
          findsOneWidget,
        );
        await _pumpLocateFrames(tester, 12);

        final scrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        expect(
          tester.widget<GridView>(scrollFinder).controller!.position.pixels,
          greaterThan(0),
        );
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_O_25'))),
          tester.getRect(scrollFinder),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'manual switch from normal to sourceGroups never auto-opens overlay and locates card',
      (tester) async {
        final tabs = [
          for (var i = 0; i < 2; i++) _tab('S1_$i', source: 's1'),
          for (var i = 0; i < 2; i++) _tab('S2_$i', source: 's2'),
          for (var i = 0; i < 2; i++) _tab('S3_$i', source: 's3'),
          for (var i = 0; i < 2; i++) _tab('S4_$i', source: 's4'),
          for (var i = 0; i < 2; i++) _tab('S5_$i', source: 's5'),
          for (var i = 0; i < 2; i++) _tab('EH_$i', source: 'eh'),
          for (var i = 0; i < 2; i++) _tab('NH_$i', source: 'nh'),
          for (var i = 0; i < 2; i++) _tab('O_$i', source: 'local'),
        ];
        final c = _formalDesk(tabs, activeIndex: tabs.length - 1); // O_1 in __other__
        await _pumpOverview(tester, c, size: const Size(450, 420));
        await _pumpLocateFrames(tester, 10);

        // normal -> sourceSections -> sourceGroups
        await tester.tap(find.byKey(const ValueKey('overview_source_entry')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('overview_source_back')));
        await tester.pump();
        await _pumpLocateFrames(tester, 15);

        expect(
          find.byKey(const ValueKey('overview_group_overlay_scrim')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('overview_source_group_detail___other__')),
          findsNothing,
        );
        final scrollFinder = find.byKey(
          const ValueKey('overview_source_groups_scroll'),
        );
        expect(
          tester.widget<CustomScrollView>(scrollFinder).controller!.position.pixels,
          greaterThan(0),
        );
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_source_group___other__'))),
          tester.getRect(scrollFinder),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('stale overlay memory vs active tab', () {
    testWidgets(
      'stale memory group A with active tab in flatTabs stays in main view and locates flatTabs',
      (tester) async {
        _setV2([_customGroup('gA', 'Group A', TabGroupPresentationType.cardGroup, 1)]);
        final tabs = <TabItem>[
          _tab('A0', source: 'eh', group: 'gA'),
          for (var i = 0; i < 28; i++) _tab('F$i', source: 'nh'),
        ];
        final c = _formalDesk(tabs, activeIndex: 25); // F24 in flatTabs
        _setOverlayMemory('deskLoc', 'left', 'gA');
        await _pumpOverview(tester, c, size: const Size(600, 800));
        await _pumpLocateFrames(tester, 20);

        expect(
          find.byKey(const ValueKey('overview_source_group_detail_gA')),
          findsNothing,
        );
        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        expect(grid.controller!.position.pixels, greaterThan(0));
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_F24'))),
          tester.getRect(find.byType(MasonryGridView)),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'stale memory group A with active tab in cardGroup B opens B and jumps to active tab',
      (tester) async {
        _setV2([
          _customGroup('gA', 'Group A', TabGroupPresentationType.cardGroup, 1),
          _customGroup('gB', 'Group B', TabGroupPresentationType.cardGroup, 2),
        ]);
        final tabs = <TabItem>[
          _tab('A0', source: 'eh', group: 'gA'),
          for (var i = 0; i < 26; i++) _tab('B$i', source: 'nh', group: 'gB'),
        ];
        final activeIndex = tabs.indexWhere((t) => t.id == 'B24');
        final c = _formalDesk(tabs, activeIndex: activeIndex);
        _setOverlayMemory('deskLoc', 'left', 'gA');
        await _pumpOverview(tester, c, size: const Size(600, 600));

        expect(
          find.byKey(const ValueKey('overview_source_group_detail_gA')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('overview_source_group_detail_gB')),
          findsOneWidget,
        );
        await _pumpLocateFrames(tester, 12);

        final detailScrollFinder = find.byKey(
          const ValueKey('overview_source_group_detail_scroll'),
        );
        expect(
          tester.widget<GridView>(detailScrollFinder).controller!.position.pixels,
          greaterThan(0),
        );
        _expectFullyInsideVertical(
          tester.getRect(find.byKey(const ValueKey('overview_card_header_B24'))),
          tester.getRect(detailScrollFinder),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('group overlay detail', () {
    testWidgets('opening overlay auto-opens and jumps to active tab near end of 25+ tabs', (
      tester,
    ) async {
      _setV2([_customGroup('g1', 'Big', TabGroupPresentationType.cardGroup, 1)]);
      final tabs = [
        for (var i = 0; i < 28; i++) _tab('B$i', source: 'eh', group: 'g1'),
      ];
      final c = _formalDesk(tabs, activeIndex: 25); // B25
      await _pumpOverview(tester, c, size: const Size(600, 600));
      expect(
        find.byKey(const ValueKey('overview_source_group_detail_g1')),
        findsOneWidget,
      );
      await _pumpLocateFrames(tester, 12);

      final scrollFinder = find.byKey(
        const ValueKey('overview_source_group_detail_scroll'),
      );
      final gridView = tester.widget<GridView>(scrollFinder);
      expect(gridView.controller!.position.pixels, greaterThan(0));

      final viewportRect = tester.getRect(scrollFinder);
      final cardRect = tester.getRect(
        find.byKey(const ValueKey('overview_card_header_B25')),
      );
      _expectFullyInsideVertical(cardRect, viewportRect);
      expect(tester.takeException(), isNull);
    });

    testWidgets('overlay keeps offset 0 when active tab is on first screen', (
      tester,
    ) async {
      _setV2([_customGroup('g1', 'Big', TabGroupPresentationType.cardGroup, 1)]);
      final tabs = [
        for (var i = 0; i < 28; i++) _tab('B$i', source: 'eh', group: 'g1'),
      ];
      final c = _formalDesk(tabs, activeIndex: 0); // B0
      _setOverlayMemory('deskLoc', 'left', 'g1');
      await _pumpOverview(tester, c, size: const Size(800, 700));
      await _pumpLocateFrames(tester, 10);

      final gridView = tester.widget<GridView>(
        find.byKey(const ValueKey('overview_source_group_detail_scroll')),
      );
      expect(gridView.controller!.position.pixels, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('boundary guards', () {
    testWidgets('typing in search cancels locate and never seizes scrolling', (
      tester,
    ) async {
      _setViewMode('deskLoc', 'left', 'sourceSections');
      final tabs = <TabItem>[
        for (var i = 0; i < 6; i++) _tab('S1_$i', source: 's1'),
        for (var i = 0; i < 6; i++) _tab('S2_$i', source: 's2'),
        for (var i = 0; i < 6; i++) _tab('S3_$i', source: 's3'),
        for (var i = 0; i < 6; i++) _tab('S4_$i', source: 's4'),
      ];
      final c = _formalDesk(tabs, activeIndex: 0);
      await _pumpOverview(tester, c, size: const Size(600, 500));
      await _pumpLocateFrames(tester, 6);

      await tester.enterText(
        find.byKey(const ValueKey('overview_search_field')),
        'S',
      );
      await tester.pump();
      // Switching active tab while search is active must not jump scroll.
      c.selectTab(tabs.length - 1);
      await _pumpLocateFrames(tester, 10);

      final scrollView = tester.widget<CustomScrollView>(
        find.byKey(const ValueKey('overview_source_scroll')),
      );
      expect(scrollView.controller!.position.pixels, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('user wheel scroll cancels calibration and holds position', (
      tester,
    ) async {
      _setViewMode('deskLoc', 'left', 'sourceSections');
      final tabs = <TabItem>[
        for (var i = 0; i < 6; i++) _tab('S1_$i', source: 's1'),
        for (var i = 0; i < 6; i++) _tab('S2_$i', source: 's2'),
        for (var i = 0; i < 6; i++) _tab('S3_$i', source: 's3'),
        for (var i = 0; i < 6; i++) _tab('S4_$i', source: 's4'),
      ];
      final c = _formalDesk(tabs, activeIndex: 22);
      await _pumpOverview(tester, c, size: const Size(600, 500));

      final scrollFinder = find.byKey(const ValueKey('overview_source_scroll'));
      final center = tester.getCenter(scrollFinder);
      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, 80)),
      );
      await tester.pump();
      final scrollView = tester.widget<CustomScrollView>(scrollFinder);
      final pixelsAfterUser = scrollView.controller!.position.pixels;

      await _pumpLocateFrames(tester, 12);
      expect(scrollView.controller!.position.pixels, pixelsAfterUser);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dual panes locate independently without interference', (
      tester,
    ) async {
      _setViewMode('deskLoc', 'left', 'sourceSections');
      _setViewMode('deskLoc', 'right', 'sourceGroups');
      _setV2([
        for (var i = 0; i < 14; i++)
          _customGroup('rg$i', 'RG $i', TabGroupPresentationType.cardGroup, i),
      ]);

      final leftTabs = <TabItem>[
        _tab('LT0', source: 'eh', group: 'rg0'),
        for (var i = 0; i < 6; i++) _tab('LS1_$i', source: 's1'),
        for (var i = 0; i < 6; i++) _tab('LS2_$i', source: 's2'),
      ];
      final rightTabs = <TabItem>[
        for (var i = 0; i < 14; i++)
          _tab('RT$i', source: 'eh', group: 'rg$i'),
      ];
      final left = _formalDesk(
        leftTabs,
        pane: 'left',
        activeIndex: 0, // rg0 at top of left (already visible -> offset 0)
      );
      final right = _formalDesk(
        rightTabs,
        pane: 'right',
        activeIndex: 13, // rg13 at bottom of right (jumps into view)
      );

      await _pumpOverview(tester, left, c2: right, size: const Size(1100, 550));
      expect(
        find.byKey(const ValueKey('overview_source_group_detail_rg0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('overview_source_group_detail_rg13')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('locate_pane_deskLoc_left')),
          matching: find.byKey(const ValueKey('overview_group_overlay_close')),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('locate_pane_deskLoc_right')),
          matching: find.byKey(const ValueKey('overview_group_overlay_close')),
        ),
      );
      await tester.pump();
      await _pumpLocateFrames(tester, 15);

      final leftScroll = tester.widget<CustomScrollView>(
        find.byKey(const ValueKey('overview_source_scroll')),
      );
      final rightScroll = tester.widget<CustomScrollView>(
        find.byKey(const ValueKey('overview_source_groups_scroll')),
      );
      expect(leftScroll.controller!.position.pixels, 0);
      expect(rightScroll.controller!.position.pixels, greaterThan(0));

      final rightVp = tester.getRect(
        find.byKey(const ValueKey('overview_source_groups_scroll')),
      );
      final rightTarget = tester.getRect(
        find.byKey(const ValueKey('overview_source_group_rg13')),
      );
      _expectFullyInsideVertical(rightTarget, rightVp);
      expect(tester.takeException(), isNull);
    });
  });
}
