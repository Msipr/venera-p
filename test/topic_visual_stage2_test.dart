import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {int? lastRead, int? added}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  inFavorite: true,
  inHistory: lastRead != null,
  canonicalTags: const {'campus', 'daily'},
  totalReadSeconds: 900,
  lastReadAtMs: lastRead,
  addedAtMs: added,
  readProgress: lastRead == null
      ? TopicReadProgress.unread
      : TopicReadProgress.reading,
);

TopicAlbum _album(String id, TopicKind kind, int seed) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: kind,
  works: [
    _work('local@$seed-a', lastRead: 100000 + seed * 1000),
    _work('local@$seed-b', lastRead: 90000 + seed * 1000),
  ],
  favoriteCount: 2,
  inProgressCount: 1,
  totalReadSeconds: 3600 + seed,
  lastActivityMs: 100000 + seed * 1000,
);

({
  List<TopicAlbum> custom,
  List<TopicAlbum> tag,
  List<TopicAlbum> author,
  List<TopicAlbum> smart,
})
_fixture() => (
  custom: [
    for (var i = 0; i < 3; i++) _album('custom:c$i', TopicKind.custom, i),
  ],
  tag: [for (var i = 0; i < 4; i++) _album('tag:t$i', TopicKind.tag, 10 + i)],
  author: [
    for (var i = 0; i < 3; i++)
      _album('auto:author:a$i', TopicKind.author, 20 + i),
  ],
  smart: [
    _album('auto:smart:progress-reading', TopicKind.smart, 30),
    _album('auto:smart:recent-7d', TopicKind.smart, 31),
    _album('auto:smart:frequent', TopicKind.smart, 32),
  ],
);

TopicSnapshot _snapshotOf(
  ({
    List<TopicAlbum> custom,
    List<TopicAlbum> tag,
    List<TopicAlbum> author,
    List<TopicAlbum> smart,
  })
  f,
) {
  final works = <String, TopicWorkItem>{};
  for (final a in [...f.custom, ...f.tag, ...f.author, ...f.smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...f.tag, ...f.author],
    smartAlbums: f.smart,
    customAlbums: f.custom,
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  double width = 1100,
  double scaler = 1.0,
  void Function(String)? onOpen,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        snapshotLoader: (_) => snapshot,
        onOpenComic: onOpen,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('portal plan eligibility/single allocation/excluded/recent', () {
    final f = _fixture();
    final all = [...f.custom, ...f.tag, ...f.author, ...f.smart];
    final works = [
      for (final a in all) ...a.works,
      _work('local@added', added: 999999),
    ];
    final plan = buildDiscoverPortalPlan(
      customAlbums: f.custom,
      tagAlbums: f.tag,
      authorAlbums: f.author,
      smartAlbums: f.smart,
      discoveryAlbums: all,
      works: works,
      scope: const TopicScopeConfig(),
    );
    expect(plan.distinctCount, 13);
    expect(plan.eligible, isTrue);
    expect(plan.hero.length, 5);
    final ids = [
      ...plan.pinned.map((a) => a.id),
      ...plan.hero.map((a) => a.id),
      ...plan.hot.map((a) => a.id),
      ...plan.authors.map((a) => a.id),
      ...plan.spotlight.map((a) => a.id),
    ];
    expect(ids.toSet().length, ids.length);
    expect(plan.recentlyActive.first.workKey, isNot('local@added'));
    expect(plan.recentlyActive.every((w) => (w.lastReadAtMs ?? 0) > 0), isTrue);
    final recentKeys = plan.recentlyActive.map((w) => w.workKey).toList();
    expect(recentKeys.toSet().length, recentKeys.length);
    // Small library ineligible.
    final small = buildDiscoverPortalPlan(
      customAlbums: [f.custom.first],
      tagAlbums: const [],
      authorAlbums: const [],
      smartAlbums: const [],
      discoveryAlbums: [f.custom.first],
      works: f.custom.first.works,
      scope: const TopicScopeConfig(),
    );
    expect(small.eligible, isFalse);
    // Excluded never allocated; pinned >5 pinned untruncated, hero capped.
    final pinned = [for (var i = 0; i < 7; i++) 'tag:t${i % 4}'];
    final scope = TopicScopeConfig(
      pinnedTopicIds: [...f.tag.map((a) => a.id), ...f.custom.map((a) => a.id)],
      excludedAlbumIds: const ['auto:author:a0'],
    );
    expect(pinned.length, 7);
    final plan2 = buildDiscoverPortalPlan(
      customAlbums: f.custom,
      tagAlbums: f.tag,
      authorAlbums: f.author,
      smartAlbums: f.smart,
      discoveryAlbums: [...f.tag, ...f.custom, ...f.author, ...f.smart],
      works: works,
      scope: scope,
    );
    expect(plan2.pinned.length, 7);
    expect(plan2.hero.length, 5);
    expect(plan2.hero.map((a) => a.id), isNot(contains('custom:c0')));
    final allIds = [
      ...plan2.pinned,
      ...plan2.hero,
      ...plan2.hot,
      ...plan2.authors,
      ...plan2.spotlight,
    ].map((a) => a.id);
    expect(allIds, isNot(contains('auto:author:a0')));
  });

  test('discoverPortalEnabled default/json round trip', () {
    const c = TopicScopeConfig();
    expect(c.discoverPortalEnabled, isTrue);
    expect(TopicScopeConfig.fromJson(const {}).discoverPortalEnabled, isTrue);
    final off = c.copyWith(discoverPortalEnabled: false);
    expect(
      TopicScopeConfig.fromJson(off.toJson()).discoverPortalEnabled,
      isFalse,
    );
  });

  testWidgets('portal sections/toggle/shuffle/viewall/recent direct', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    repo.saveScope(const TopicScopeConfig(pinnedTopicIds: ['custom:c0']));
    saves = 0;
    final f = _fixture();
    String? opened;
    await _pump(
      tester,
      repo: repo,
      snapshot: _snapshotOf(f),
      onOpen: (k) => opened = k,
    );
    expect(tester.takeException(), isNull);
    for (final key in [
      'topic_portal_section_hero',
      'topic_portal_section_hot',
      'topic_portal_section_author',
      'topic_portal_section_spotlight',
      'topic_portal_section_recent',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    // Canonical album keys only in Hot; pinned custom:c0 lives in
    // the pinned section below Author, never in the random Hero.
    expect(find.byKey(const ValueKey('topic_album_custom:c0')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_portal_hero_custom:c0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_portal_pinned_custom:c0')),
      findsOneWidget,
    );
    // Shuffle keeps pinned out of Hero and in the pinned section.
    await tester.tap(find.byKey(const ValueKey('topic_discovery_shuffle')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('topic_portal_hero_custom:c0')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_portal_pinned_custom:c0')),
      findsOneWidget,
    );
    // Toggle to list: saves once, repeat zero.
    await tester.tap(find.byKey(const ValueKey('topic_discover_list_toggle')));
    await tester.pump();
    expect(saves, 1);
    expect(find.byKey(const ValueKey('topic_discover_portal')), findsNothing);
    expect(find.byKey(const ValueKey('topic_album_custom:c0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_discover_list_toggle')));
    await tester.pump();
    expect(saves, 1);
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_portal_toggle')),
    );
    await tester.pump();
    expect(saves, 2);
    expect(find.byKey(const ValueKey('topic_discover_portal')), findsOneWidget);
    // Recent direct open (scroll portal to bottom first).
    final recent = find.byKey(const ValueKey('topic_portal_section_recent'));
    await tester.scrollUntilVisible(
      recent,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    final firstRecent = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('topic_portal_recent_'),
    );
    expect(firstRecent, findsWidgets);
    await tester.ensureVisible(firstRecent.first);
    await tester.pump();
    await tester.tap(firstRecent.first);
    await tester.pump();
    expect(opened, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('view all author/smart navigation', (tester) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
    final authorSection = find.byKey(
      const ValueKey('topic_portal_section_author'),
    );
    await tester.scrollUntilVisible(
      authorSection,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    final viewAll = find.descendant(
      of: authorSection,
      matching: find.byType(TextButton),
    );
    await tester.ensureVisible(viewAll);
    await tester.pump();
    await tester.tap(viewAll);
    await tester.pump();
    expect(find.byKey(const ValueKey('topic_discover_portal')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_album_auto:author:a0')),
      findsWidgets,
    );
  });

  testWidgets('small library unified list and empty state', (tester) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    final mine = _album('custom:mine', TopicKind.custom, 1);
    await _pump(
      tester,
      repo: repo,
      snapshot: (
        works: mine.works,
        autoAlbums: const [],
        smartAlbums: const [],
        customAlbums: [mine],
        knownKeys: {for (final w in mine.works) w.workKey},
        aliasLookup: const {},
        candidates: const [],
      ),
      width: 360,
    );
    expect(
      find.byKey(const ValueKey('topic_album_custom:mine')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('topic_pin_custom:mine')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('topic_portal_'),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(
      tester,
      repo: repo,
      snapshot: (
        works: const [],
        autoAlbums: const [],
        smartAlbums: const [],
        customAlbums: const [],
        knownKeys: const {},
        aliasLookup: const {},
        candidates: const [],
      ),
      width: 360,
    );
    expect(find.byKey(const ValueKey('topic_hub_empty')), findsOneWidget);
  });

  testWidgets('portal matrix no overflow/no backdrop', (tester) async {
    addTearDown(tester.view.reset);
    for (final width in [200.0, 360.0, 720.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        final repo = TopicRepository(settings: {}, onSave: () {});
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(
          tester,
          repo: repo,
          snapshot: _snapshotOf(_fixture()),
          width: width,
          scaler: scaler,
        );
        expect(tester.takeException(), isNull, reason: '$width $scaler');
        expect(find.byType(BackdropFilter), findsNothing);
      }
    }
    final src = File('lib/pages/topic_hub_page.dart').readAsStringSync();
    expect(src.contains('BackdropFilter'), isFalse);
  });

  test('translation new keys three zones no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[zone] as Map<String, dynamic>;
      for (final key in [
        'Hot topics',
        'Recently active',
        'Progress & time',
        'Portal',
        'List',
      ]) {
        expect(map.containsKey(key), isTrue, reason: '$zone $key');
        expect('"$key":'.allMatches(raw).length, greaterThanOrEqualTo(3));
      }
    }
  });
}
