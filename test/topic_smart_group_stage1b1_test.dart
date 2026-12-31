import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

const now = 1700000000000;
const day = 86400000;

TopicAlbum album(
  String id, {
  int works = 1,
  int seconds = 0,
  int favorites = 0,
  int inProgress = 0,
  bool pinned = false,
  TopicKind kind = TopicKind.tag,
  String source = 'src',
  int? lastActivityMs,
  int? workLastReadMs,
  double? rating,
  int comments = 0,
  String? title,
}) => TopicAlbum(
  id: id,
  title: title ?? id,
  kind: kind,
  works: [
    for (var i = 0; i < works; i++)
      TopicWorkItem(
        workKey: '$source@$id-$i',
        memberKeys: ['$source@$id-$i'],
        totalReadSeconds: works == 0 ? 0 : seconds ~/ works,
        lastReadAtMs: workLastReadMs,
        userRating: rating,
        commentCount: comments,
        inFavorite: favorites > 0,
      ),
  ],
  favoriteCount: favorites,
  inProgressCount: inProgress,
  totalReadSeconds: seconds,
  lastActivityMs: lastActivityMs,
  isPinned: pinned,
);

void expectExactOnce(TopicHubGroupingPlan plan, List<TopicAlbum> input) {
  final ids = [for (final s in plan.sections) ...s.albums.map((a) => a.id)];
  expect(ids.length, input.length);
  expect(ids.toSet().length, ids.length);
  expect(ids.toSet(), input.map((a) => a.id).toSet());
  expect(plan.totalInputAlbums, input.length);
}

TopicHubGroupSection? section(TopicHubGroupingPlan p, String id) {
  for (final s in p.sections) {
    if (s.id == id) return s;
  }
  return null;
}

void main() {
  test('config defaults, round trip, fallback, resolve', () {
    expect(
      const TopicScopeConfig().hubGroupingMode,
      TopicHubGroupingMode.smart,
    );
    for (final m in TopicHubGroupingMode.values) {
      final c = TopicScopeConfig(hubGroupingMode: m);
      expect(TopicScopeConfig.fromJson(c.toJson()).hubGroupingMode, m);
    }
    expect(
      TopicScopeConfig.fromJson({}).hubGroupingMode,
      TopicHubGroupingMode.smart,
    );
    expect(
      TopicScopeConfig.fromJson({'hubGroupingMode': 'bogus'}).hubGroupingMode,
      TopicHubGroupingMode.smart,
    );
    final c = TopicScopeConfig.fromJson({
      'hubGroupingMode': 'none',
      'hubGroupingModeByNav': {
        'nav:tag': 'sourceAndCategory',
        '': 'none',
        'nav:author': 'bogus',
      },
    });
    expect(c.hubGroupingModeByNav, {
      'nav:tag': TopicHubGroupingMode.sourceAndCategory,
    });
    expect(
      resolveTopicHubGroupingMode(c, 'nav:tag'),
      TopicHubGroupingMode.sourceAndCategory,
    );
    expect(
      resolveTopicHubGroupingMode(c, 'nav:author'),
      TopicHubGroupingMode.none,
    );
    final copied = c.copyWith(
      hubGroupingModeByNav: {
        ' nav:custom ': TopicHubGroupingMode.smart,
        ' ': TopicHubGroupingMode.none,
      },
    );
    expect(copied.hubGroupingModeByNav, {
      'nav:custom': TopicHubGroupingMode.smart,
    });
    expect(
      TopicScopeConfig.fromJson(copied.toJson()).hubGroupingModeByNav,
      copied.hubGroupingModeByNav,
    );
  });

  test('primary source modal, tie alphabetical, empty', () {
    final a = TopicAlbum(
      id: 'x',
      title: 'x',
      kind: TopicKind.tag,
      works: [
        TopicWorkItem(workKey: 'b@1', memberKeys: ['b@1', 'a@1', 'bad', '@2']),
        TopicWorkItem(workKey: 'b@2', memberKeys: ['b@2', 'a@2']),
      ],
    );
    expect(primarySourceKeyForTopicAlbum(a), 'a');
    expect(primarySourceKeyForTopicAlbum(album('y', works: 0)), '');
  });

  test('exact once across modes and dedupe', () {
    final input = [
      for (var i = 0; i < 25; i++)
        album(
          'a$i',
          works: 1 + i % 12,
          seconds: i * 1000,
          favorites: i % 3,
          source: 's${i % 3}',
        ),
    ];
    for (final mode in TopicHubGroupingMode.values) {
      final plan = buildTopicHubGroupingPlan(
        albums: [...input, input.first],
        totalTabAlbumCount: 25,
        mode: mode,
        nowMs: now,
        parentLabelByAlbumId: {for (final a in input) a.id: 'p${a.id.length}'},
      );
      expectExactOnce(plan, input);
    }
    final empty = buildTopicHubGroupingPlan(
      albums: const [],
      totalTabAlbumCount: 0,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(empty.sections, isEmpty);
    expect(empty.activated, isFalse);
  });

  test('threshold uses total tab count, deterministic', () {
    final input = [
      for (var i = 0; i < 5; i++) album('a$i', works: 5, seconds: 100),
    ];
    final small = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 19,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(small.strategy, TopicHubGroupingStrategy.flat);
    expect(small.activated, isFalse);
    expect(
      small.sections.single.albums.map((a) => a.id),
      input.map((a) => a.id),
    );
    final filtered = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(filtered.activated, isTrue);
    final again = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(
      [for (final s in again.sections) ...s.albums.map((a) => a.id)],
      [for (final s in filtered.sections) ...s.albums.map((a) => a.id)],
    );
  });

  test('featured cap overflow to standard; pinned/custom never long tail', () {
    final big = [
      for (var i = 0; i < 12; i++)
        album('big$i', works: 10, seconds: 20000 - i * 100),
    ];
    final plan = buildTopicHubGroupingPlan(
      albums: big,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(section(plan, 'tier:featured')!.albums.length, 6);
    expect(section(plan, 'tier:standard')!.albums.length, 6);
    expectExactOnce(plan, big);

    final input = [
      album('pin', pinned: true),
      album('custom', kind: TopicKind.custom),
      for (var i = 0; i < 23; i++) album('tail$i', works: 5, seconds: 100),
    ];
    final p2 = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    final tailIds =
        section(p2, 'tier:long_tail')?.albums.map((a) => a.id) ??
        const <String>[];
    expect(tailIds, isNot(contains('pin')));
    expect(tailIds, isNot(contains('custom')));
    expectExactOnce(p2, input);
  });

  test('recent boundary uses injected now and clamps future', () {
    TopicHubGroupingPlan one(int ms) => buildTopicHubGroupingPlan(
      albums: [album('a', workLastReadMs: ms)],
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(section(one(now - 29 * day), 'tier:compact'), isNotNull);
    expect(section(one(now - 31 * day), 'tier:long_tail'), isNotNull);
    expect(section(one(now + 5 * day), 'tier:compact'), isNotNull);
  });

  test('network zero-read multi-source adapts to source/category', () {
    final input = [
      for (var i = 0; i < 25; i++)
        album('n$i', favorites: 1, source: i.isEven ? 'eh' : 'nh'),
    ];
    final plan = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
      parentLabelByAlbumId: {for (final a in input) a.id: 'genre'},
    );
    expect(plan.strategy, TopicHubGroupingStrategy.sourceAndCategory);
    expect(plan.zeroReadRatio, 1);
    expect(plan.sections.length, 2);
    expectExactOnce(plan, input);
  });

  test('single-source zero-read collection does not flood compact', () {
    final input = [for (var i = 0; i < 25; i++) album('n$i', favorites: 1)];
    final plan = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 25,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expect(plan.strategy, TopicHubGroupingStrategy.collectionAdaptive);
    expect(section(plan, 'tier:compact'), isNull);
    expect(section(plan, 'tier:long_tail')!.albums.length, 25);
    expect(section(plan, 'tier:long_tail')!.defaultCollapsed, isTrue);
    expectExactOnce(plan, input);
  });

  test('source mode ordering and flat rows', () {
    final input = [
      album('b', source: 's2', seconds: 10),
      album('a', source: 's1', seconds: 20),
      album('c', source: 's1', seconds: 30, pinned: true),
    ];
    final plan = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 3,
      mode: TopicHubGroupingMode.sourceAndCategory,
      nowMs: now,
      parentLabelByAlbumId: const {'a': 'g', 'b': 'g', 'c': 'g'},
    );
    expect(plan.sections.first.sourceKey, 's1');
    expect(plan.sections.first.albums.map((a) => a.id), ['c', 'a']);
    final rows = buildTopicHubFlatRows(plan, columnsForKind: (_) => 2);
    expect(rows.whereType<TopicHubSectionHeaderRow>().length, 2);
    expect(rows.whereType<TopicHubAlbumBatchRow>().length, 2);

    final flat = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 3,
      mode: TopicHubGroupingMode.none,
      nowMs: now,
    );
    final flatRows = buildTopicHubFlatRows(flat, columnsForKind: (_) => 2);
    expect(flatRows.whereType<TopicHubSectionHeaderRow>(), isEmpty);
    expect(flatRows.whereType<TopicHubAlbumBatchRow>().length, 2);
  });

  test('1000 albums, 600 long tail flat projection', () {
    final input = [
      for (var i = 0; i < 400; i++) album('std$i', works: 5, seconds: 100),
      for (var i = 0; i < 600; i++) album('tail$i'),
    ];
    final plan = buildTopicHubGroupingPlan(
      albums: input,
      totalTabAlbumCount: 1000,
      mode: TopicHubGroupingMode.smart,
      nowMs: now,
    );
    expectExactOnce(plan, input);
    expect(section(plan, 'tier:long_tail')!.albums.length, 600);

    final collapsed = buildTopicHubFlatRows(plan, columnsForKind: (_) => 2);
    final tailHeaders = collapsed
        .whereType<TopicHubSectionHeaderRow>()
        .where((r) => r.section.id == 'tier:long_tail')
        .toList();
    expect(tailHeaders.single.collapsed, isTrue);
    expect(collapsed.whereType<TopicHubChipBatchRow>(), isEmpty);

    final expanded = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      expandedSectionIds: {'tier:long_tail'},
    );
    expect(expanded.whereType<TopicHubChipBatchRow>().length, 6);
    final more = expanded.whereType<TopicHubShowMoreRow>().single;
    expect(more.visibleCount, 24);
    expect(more.totalCount, 600);
    expect(more.remaining, 576);

    final full = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      expandedSectionIds: {'tier:long_tail'},
      longTailVisibleLimit: 600,
    );
    expect(
      full.whereType<TopicHubChipBatchRow>().fold<int>(
        0,
        (s, r) => s + r.albums.length,
      ),
      600,
    );
    expect(full.whereType<TopicHubShowMoreRow>(), isEmpty);
  });
}
