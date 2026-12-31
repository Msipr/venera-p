import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;
const _day = 86400000;

TopicWorkItem _work(String key, {int i = 0}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'A Very Long Work Title For Render Audit $key',
  cover: '$key.jpg',
  author: 'Long Author Name',
  inFavorite: true,
  inHistory: true,
  hasProgress: true,
  totalReadSeconds: 3600 + i * 600,
  lastReadAtMs: _now - _day - i * 1000,
  canonicalTags: const {'campus', 'daily'},
  readProgress: TopicReadProgress.reading,
  revisitCount: 2,
  historyEp: 5,
  chapterCount: 12,
  commentCount: 2,
  ratedCount: 1,
  userRating: 4.5,
  lastCommentedAtMs: _now - _day,
  lastCommentExcerpt: 'nice',
);

TopicAlbum _album(String id, String title, TopicKind kind, int seed) =>
    TopicAlbum(
      id: id,
      title: title,
      kind: kind,
      works: [for (var i = 0; i < 6; i++) _work('local@$seed-$i', i: i)],
      favoriteCount: 6,
      inProgressCount: 6,
      totalReadSeconds: 21600,
      lastActivityMs: _now - _day,
    );

List<TopicAlbum> _smart() => [
  _album('auto:smart:progress-reading', 'In progress', TopicKind.smart, 30),
  _album('auto:smart:progress-finished', 'Finished', TopicKind.smart, 31),
  _album('auto:smart:progress-unread', 'Unread', TopicKind.smart, 32),
  _album('auto:smart:recent-7d', 'Last 7 days', TopicKind.smart, 33),
  _album('auto:smart:last-week', 'Last week', TopicKind.smart, 34),
  _album('auto:smart:frequent', 'Frequently revisited', TopicKind.smart, 35),
  _album('auto:smart:high-rated', 'High rated', TopicKind.smart, 36),
  _album(
    'auto:smart:recent-commented',
    'Recently commented',
    TopicKind.smart,
    37,
  ),
  _album('auto:smart:most-commented', 'Most commented', TopicKind.smart, 38),
  _album('auto:smart:month-2027-01', '2027-01', TopicKind.smart, 39),
];

TopicSnapshot _snapshot() {
  final custom = [
    _album('custom:c0', 'Custom Zero Long Topic Title', TopicKind.custom, 0),
    _album('custom:orphan', 'Custom Orphan', TopicKind.custom, 1),
    for (var i = 2; i < 5; i++)
      _album('custom:c$i', 'Custom $i', TopicKind.custom, i),
  ];
  final tag = [
    for (var i = 0; i < 5; i++)
      _album('tag:t$i', 'Tag Topic $i Long', TopicKind.tag, 10 + i),
  ];
  final author = [
    for (var i = 0; i < 4; i++)
      _album('auto:author:a$i', 'Author $i', TopicKind.author, 20 + i),
  ];
  final smart = _smart();
  final works = <String, TopicWorkItem>{};
  for (final a in [...custom, ...tag, ...author, ...smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...tag, ...author],
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicSnapshot _quickOnlySnapshot() {
  final smart = [
    _album('auto:smart:progress-unread', 'Unread', TopicKind.smart, 32),
    _album('auto:smart:high-rated', 'High rated', TopicKind.smart, 36),
  ];
  final works = <String, TopicWorkItem>{};
  for (final a in smart) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: const [],
    smartAlbums: smart,
    customAlbums: const [],
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicRepository _repo(TopicScopeConfig scope) {
  final repo = TopicRepository(
    settings: {topicScopeConfigPrefsKey: scope.toJson()},
    onSave: () {},
  );
  repo.saveCustomTopics(const [
    CustomTopicDefinition(
      id: 'custom:c0',
      title: 'Custom Zero Long Topic Title',
      mode: CustomTopicMode.rule,
      includeTags: ['campus'],
    ),
  ]);
  return repo;
}

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  double width = 1100,
  double height = 1600,
  double scaler = 1.0,
  String? navKey,
  TopicSnapshot? snapshot,
  double? paneWidth,
}) async {
  tester.view.physicalSize = const Size(1500, 1600);
  tester.view.devicePixelRatio = 1;
  // Reset any pushed album route from a previous pump.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: Builder(
        builder: (context) {
          final page = TopicHubPage(
            key: UniqueKey(),
            repository: repo,
            initialSnapshot: snapshot ?? _snapshot(),
            onOpenComic: (_) {},
            discoverySeedOverride: 424242,
            daily7dOverride: const [
              (dateLabel: '2027-01-09', seconds: 600, workCount: 1),
              (dateLabel: '2027-01-10', seconds: 1200, workCount: 2),
              (dateLabel: '2027-01-11', seconds: 0, workCount: 0),
              (dateLabel: '2027-01-12', seconds: 3600, workCount: 3),
              (dateLabel: '2027-01-13', seconds: 1800, workCount: 2),
              (dateLabel: '2027-01-14', seconds: 900, workCount: 1),
              (dateLabel: '2027-01-15', seconds: 5400, workCount: 4),
            ],
            smartPeriodSecondsOverride: const {
              'auto:smart:recent-7d': 13500,
              'auto:smart:last-week': 7200,
              'auto:smart:month-2027-01': 36000,
            },
          );
          if (paneWidth == null) return page;
          return Center(
            child: SizedBox(width: paneWidth, height: 1200, child: page),
          );
        },
      ),
    ),
  );
  await tester.pump();
  if (navKey != null) {
    await tester.ensureVisible(find.byKey(ValueKey(navKey)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(navKey)));
    await tester.pump();
  }
  tester.view.physicalSize = Size(width, height);
  await tester.pump();
}

Future<void> _longPressSheet(
  WidgetTester tester,
  Finder finder, {
  Offset? offset,
}) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  if (offset == null) {
    await tester.longPress(finder.first);
  } else {
    await tester.longPressAt(tester.getTopLeft(finder.first) + offset);
  }
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey('topic_album_action_sheet')),
    findsOneWidget,
  );
}

void _expectActions({
  required bool convert,
  required bool edit,
  required bool delete,
}) {
  expect(find.byKey(const ValueKey('topic_action_open')), findsOneWidget);
  expect(find.byKey(const ValueKey('topic_action_pin')), findsOneWidget);
  expect(find.byKey(const ValueKey('topic_action_hide')), findsOneWidget);
  expect(
    find.byKey(const ValueKey('topic_action_convert')),
    convert ? findsOneWidget : findsNothing,
  );
  expect(
    find.byKey(const ValueKey('topic_action_edit')),
    edit ? findsOneWidget : findsNothing,
  );
  expect(
    find.byKey(const ValueKey('topic_action_delete')),
    delete ? findsOneWidget : findsNothing,
  );
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tapAt(const Offset(10, 10));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('long-press anchors open menu without changing pin', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    // Portal hero + pinned strip.
    var repo = _repo(
      const TopicScopeConfig(pinnedTopicIds: ['custom:c0', 'tag:t0']),
    );
    await _pump(tester, repo: repo);
    final hero = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('topic_portal_hero_'),
    );
    expect(hero, findsWidgets);
    await _longPressSheet(tester, hero);
    expect(repo.loadScope().pinnedTopicIds, ['custom:c0', 'tag:t0']);
    await _closeSheet(tester);
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_portal_pinned_custom:c0')),
    );
    expect(repo.loadScope().pinnedTopicIds, ['custom:c0', 'tag:t0']);
    _expectActions(convert: false, edit: true, delete: true);
    await _closeSheet(tester);

    // Album-card branches: banner, visual, grid/list fallback.
    for (final style in [
      TopicHubCardStyle.bannerStrip,
      TopicHubCardStyle.magazineSlanted,
      TopicHubCardStyle.grid,
      TopicHubCardStyle.detailedList,
      TopicHubCardStyle.compactList,
    ]) {
      repo = _repo(
        TopicScopeConfig(
          discoverMode: TopicDiscoverMode.list,
          hubCardStyle: style,
        ),
      );
      await _pump(tester, repo: repo, navKey: 'topic_nav_custom');
      await _longPressSheet(
        tester,
        find.byKey(const ValueKey('topic_album_custom:c0')),
        // bannerStrip long-press lives on its header row.
        offset: style == TopicHubCardStyle.bannerStrip
            ? const Offset(60, 24)
            : null,
      );
      expect(repo.loadScope().pinnedTopicIds, isEmpty, reason: style.name);
      await _closeSheet(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu gating per kind and actions take effect', (tester) async {
    addTearDown(tester.view.reset);
    // Custom with definition: edit; orphan custom: no edit.
    var repo = _repo(const TopicScopeConfig());
    await _pump(tester, repo: repo, navKey: 'topic_nav_custom');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:c0')),
    );
    _expectActions(convert: false, edit: true, delete: true);
    await tester.tap(find.byKey(const ValueKey('topic_action_pin')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedTopicIds, contains('custom:c0'));

    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:orphan')),
    );
    _expectActions(convert: false, edit: false, delete: true);
    await _closeSheet(tester);

    // Tag: convert, no edit/delete; convert takes effect.
    repo = _repo(const TopicScopeConfig());
    await _pump(tester, repo: repo, navKey: 'topic_nav_tag');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_tag:t0')),
    );
    _expectActions(convert: true, edit: false, delete: false);
    await tester.tap(find.byKey(const ValueKey('topic_action_convert')));
    await tester.pumpAndSettle();
    expect(
      repo.loadCustomTopics().map((t) => t.id),
      contains('custom:from:tag:t0'),
    );
    expect(repo.loadScope().excludedAlbumIds, contains('tag:t0'));

    // Author: convert present.
    repo = _repo(const TopicScopeConfig());
    await _pump(tester, repo: repo, navKey: 'topic_nav_author');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_auto:author:a0')),
    );
    _expectActions(convert: true, edit: false, delete: false);
    await tester.tap(find.byKey(const ValueKey('topic_action_hide')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().excludedAlbumIds, contains('auto:author:a0'));

    // Smart: only open/pin/hide.
    repo = _repo(
      const TopicScopeConfig(smartViewMode: TopicSmartViewMode.list),
    );
    await _pump(tester, repo: repo, navKey: 'topic_nav_smart');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_auto:smart:progress-reading')),
    );
    _expectActions(convert: false, edit: false, delete: false);
    await _closeSheet(tester);

    // Delete custom via menu.
    repo = _repo(const TopicScopeConfig());
    await _pump(tester, repo: repo, navKey: 'topic_nav_custom');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:c0')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_action_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_delete_confirm')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard dimensions and timeline quick access entries', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var repo = _repo(
      const TopicScopeConfig(smartViewMode: TopicSmartViewMode.dashboard),
    );
    await _pump(tester, repo: repo, width: 200, navKey: 'topic_nav_smart');
    expect(tester.takeException(), isNull);
    await _pump(tester, repo: repo, width: 1100, navKey: 'topic_nav_smart');
    final rating = find.byKey(
      const ValueKey('topic_smart_rating_distribution'),
    );
    final dimensions = find.byKey(
      const ValueKey('topic_smart_dashboard_dimensions'),
    );
    await tester.ensureVisible(dimensions);
    await tester.pumpAndSettle();
    expect(dimensions, findsOneWidget);
    expect(
      tester.getTopLeft(dimensions).dy,
      greaterThan(tester.getTopLeft(rating).dy),
    );
    final month = find.byKey(
      const ValueKey('topic_smart_month_auto:smart:month-2027-01'),
    );
    await tester.ensureVisible(month);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: month, matching: find.byType(TopicCoverThumb)),
      findsWidgets,
    );
    final dimCard = find.byKey(
      const ValueKey('topic_album_smart4-dash-dim_auto:smart:high-rated'),
    );
    await tester.ensureVisible(dimCard);
    await tester.pumpAndSettle();
    await tester.tap(dimCard);
    await tester.pumpAndSettle();
    expect(find.text('High rated'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();

    repo = _repo(
      const TopicScopeConfig(smartViewMode: TopicSmartViewMode.timeline),
    );
    await _pump(tester, repo: repo, width: 360, navKey: 'topic_nav_smart');
    expect(
      find.byKey(const ValueKey('topic_smart_timeline_quick')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_smart_timeline_quick_track')),
      findsOneWidget,
    );
    final keys = <String>[];
    for (final w in tester.allWidgets) {
      final k = w.key;
      if (k is ValueKey<String>) keys.add(k.value);
    }
    final counts = <String, int>{};
    for (final k in keys) {
      counts[k] = (counts[k] ?? 0) + 1;
    }
    expect([
      for (final e in counts.entries)
        if (e.value > 1) e.key,
    ], isEmpty);
    final quick = find.byKey(
      const ValueKey('topic_smart_timeline_quick_auto:smart:high-rated'),
    );
    await tester.ensureVisible(quick);
    await tester.pumpAndSettle();
    await tester.tap(quick);
    await tester.pumpAndSettle();
    expect(find.text('High rated'), findsWidgets);

    // RenderAudit-1 ERROR regressions: 1.3x flex overflows in the
    // KPI cards (workbench/dashboard) and timeline quick cards.
    for (final mode in [
      TopicSmartViewMode.workbench,
      TopicSmartViewMode.dashboard,
      TopicSmartViewMode.timeline,
    ]) {
      repo = _repo(TopicScopeConfig(smartViewMode: mode));
      await _pump(
        tester,
        repo: repo,
        width: 360,
        scaler: 1.3,
        navKey: 'topic_nav_smart',
      );
      expect(tester.takeException(), isNull, reason: mode.name);
    }
  });

  testWidgets('microfix sheet scroll, timeline quick, pane covers', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    // P2-1: short pane + 1.3x, custom menu scrolls to Delete.
    var repo = _repo(const TopicScopeConfig());
    await _pump(
      tester,
      repo: repo,
      width: 400,
      height: 320,
      scaler: 1.3,
      navKey: 'topic_nav_custom',
    );
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:c0')),
    );
    expect(tester.takeException(), isNull);
    final delete = find.byKey(const ValueKey('topic_action_delete'));
    await tester.ensureVisible(delete);
    await tester.pumpAndSettle();
    expect(delete, findsOneWidget);
    expect(tester.takeException(), isNull);
    await _closeSheet(tester);

    // P3-6.1: Open pushes album page; Edit opens custom editor.
    repo = _repo(const TopicScopeConfig());
    await _pump(tester, repo: repo, navKey: 'topic_nav_custom');
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:c0')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_action_open')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_layout_menu')),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _longPressSheet(
      tester,
      find.byKey(const ValueKey('topic_album_custom:c0')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_action_edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('custom_topic_save')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // P2-2: no time track, quick access still reachable.
    repo = _repo(
      const TopicScopeConfig(smartViewMode: TopicSmartViewMode.timeline),
    );
    await _pump(
      tester,
      repo: repo,
      width: 720,
      navKey: 'topic_nav_smart',
      snapshot: _quickOnlySnapshot(),
    );
    expect(find.byKey(const ValueKey('topic_hub_empty')), findsNothing);
    expect(find.byKey(const ValueKey('topic_smart_timeline')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic_smart_timeline_quick')),
      findsOneWidget,
    );
    final quick = find.byKey(
      const ValueKey('topic_smart_timeline_quick_auto:smart:high-rated'),
    );
    await tester.ensureVisible(quick);
    await tester.pumpAndSettle();
    await tester.tap(quick);
    await tester.pumpAndSettle();
    expect(find.text('High rated'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // P2-4: wide screen, narrow pane -> 1 cover on timeline node.
    repo = _repo(
      const TopicScopeConfig(smartViewMode: TopicSmartViewMode.timeline),
    );
    await _pump(
      tester,
      repo: repo,
      width: 1100,
      navKey: 'topic_nav_smart',
      paneWidth: 300,
    );
    final node = find.byKey(
      const ValueKey('topic_smart_timeline_node_auto:smart:recent-7d'),
    );
    await tester.scrollUntilVisible(
      node,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_smart_timeline')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: node, matching: find.byType(TopicCoverThumb)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('translation new keys exactly three regions', () {
    final text = File('assets/translation.json').readAsStringSync();
    for (final key in ['By dimension', 'Quick access']) {
      expect('"$key":'.allMatches(text).length, 3, reason: key);
    }
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    for (final region in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[region] as Map<String, dynamic>;
      expect(map.containsKey('By dimension'), isTrue, reason: region);
      expect(map.containsKey('Quick access'), isTrue, reason: region);
    }
  });
}
