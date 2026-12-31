import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {int? lastRead}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  inFavorite: true,
  inHistory: lastRead != null,
  canonicalTags: const {'campus', 'daily'},
  totalReadSeconds: 900,
  lastReadAtMs: lastRead,
  readProgress: lastRead == null
      ? TopicReadProgress.unread
      : TopicReadProgress.reading,
);

TopicAlbum _album(
  String id,
  TopicKind kind,
  int seed, {
  int works = 6,
  int seconds = 3600,
}) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: kind,
  works: [
    for (var i = 0; i < works; i++)
      _work('local@$seed-$i', lastRead: 100000 + seed * 1000 + i),
  ],
  favoriteCount: 2,
  inProgressCount: 1,
  totalReadSeconds: seconds + seed,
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
  List<({String sourceKey, String parent, List<TopicAlbum> albums})>?
  sourceGroups,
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
        onOpenComic: (_) {},
        discoverySeedOverride: 424242,
        sourceParentGroupsOverride: sourceGroups,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('pinned single allocation below author, hero capped by config', () {
    final f = _fixture();
    final all = [...f.custom, ...f.tag, ...f.author, ...f.smart];
    final scope = TopicScopeConfig(
      pinnedTopicIds: const ['tag:t2', 'custom:c1', 'auto:author:a0'],
      discoverHeroCount: 3,
    );
    final plan = buildDiscoverPortalPlan(
      customAlbums: f.custom,
      tagAlbums: f.tag,
      authorAlbums: f.author,
      smartAlbums: f.smart,
      discoveryAlbums: all,
      works: [for (final a in all) ...a.works],
      scope: scope,
    );
    expect(plan.pinned.map((a) => a.id), [
      'tag:t2',
      'custom:c1',
      'auto:author:a0',
    ]);
    expect(plan.hero.length, 3);
    final sections = [
      plan.pinned,
      plan.hero,
      plan.hot,
      plan.authors,
      plan.spotlight,
    ];
    for (var i = 0; i < sections.length; i++) {
      for (var j = i + 1; j < sections.length; j++) {
        expect(
          sections[i]
              .map((a) => a.id)
              .toSet()
              .intersection(sections[j].map((a) => a.id).toSet()),
          isEmpty,
        );
      }
    }
    expect(topicCoverSupplyMax(TopicHubCardStyle.bannerStrip), 8);
    expect(topicCoverSupplyMax(TopicHubCardStyle.verticalSliceStrip), 6);
    expect(topicCoverSupplyMax(TopicHubCardStyle.asymmetricMosaic), 5);
    expect(topicCoverSupplyMax(TopicHubCardStyle.magazineSlanted), 4);
    expect(
      sanitizeAlbumWorkCardStyle(TopicHubCardStyle.verticalSliceStrip),
      TopicHubCardStyle.grid,
    );
    expect(
      sanitizeAlbumWorkCardStyle(TopicHubCardStyle.asymmetricMosaic),
      TopicHubCardStyle.grid,
    );
  });

  test('randomness weights, hero count clamp and json round trip', () {
    final heavy = _album('tag:heavy', TopicKind.tag, 1, seconds: 1000000000000);
    final light = _album('tag:light', TopicKind.tag, 2, seconds: 0);
    int heavyFirst(TopicDiscoverRandomness r) {
      var count = 0;
      for (var seed = 0; seed < 200; seed++) {
        final out = selectDiscoveryTopics(
          [heavy, light],
          scope: TopicScopeConfig(discoverRandomness: r),
          seed: seed,
          nowMs: 200000,
        );
        if (out.first.id == heavy.id) count++;
      }
      return count;
    }

    final balanced = heavyFirst(TopicDiscoverRandomness.balanced);
    final explore = heavyFirst(TopicDiscoverRandomness.explore);
    final pure = heavyFirst(TopicDiscoverRandomness.pureRandom);
    expect(balanced, greaterThan(explore));
    expect(explore, greaterThan(pure));
    expect(pure, inInclusiveRange(60, 140));
    // Pure random ignores pinned-source x2.
    List<String> ids(TopicScopeConfig scope) => selectDiscoveryTopics(
      [heavy, light],
      scope: scope,
      seed: 7,
      nowMs: 200000,
    ).map((a) => a.id).toList();
    expect(
      ids(
        const TopicScopeConfig(
          discoverRandomness: TopicDiscoverRandomness.pureRandom,
          pinnedSourceKeys: ['local'],
        ),
      ),
      ids(
        const TopicScopeConfig(
          discoverRandomness: TopicDiscoverRandomness.pureRandom,
        ),
      ),
    );
    const c = TopicScopeConfig();
    expect(c.discoverRandomness, TopicDiscoverRandomness.balanced);
    expect(c.discoverHeroCount, 5);
    expect(c.copyWith(discoverHeroCount: 99).discoverHeroCount, 8);
    expect(c.copyWith(discoverHeroCount: 1).discoverHeroCount, 3);
    final round = TopicScopeConfig.fromJson(
      c
          .copyWith(
            discoverRandomness: TopicDiscoverRandomness.explore,
            discoverHeroCount: 8,
          )
          .toJson(),
    );
    expect(round.discoverRandomness, TopicDiscoverRandomness.explore);
    expect(round.discoverHeroCount, 8);
    expect(TopicScopeConfig.fromJson(const {}).discoverHeroCount, 5);
    expect(
      TopicScopeConfig.fromJson(const {
        'discoverHeroCount': 99,
      }).discoverHeroCount,
      8,
    );
  });

  test('vertical slice and mosaic geometry, decode anti-blur', () {
    for (final (w, expected) in [
      (176.0, 4),
      (336.0, 6),
      (696.0, 6),
      (1076.0, 6),
    ]) {
      final layout = resolveVerticalSliceLayout(
        width: w,
        height: 172,
        availableCount: 8,
      );
      expect(layout.sliceCount, expected, reason: '$w');
      for (final cell in layout.cells) {
        expect(cell.decodeWidth, greaterThanOrEqualTo(0.75 * 172));
        expect(cell.rect.right, lessThanOrEqualTo(w + 0.001));
      }
    }
    expect(
      resolveVerticalSliceLayout(
        width: 336,
        height: 172,
        availableCount: 0,
      ).sliceCount,
      0,
    );
    expect(
      resolveVerticalSliceLayout(
        width: 336,
        height: 172,
        availableCount: 2,
      ).sliceCount,
      2,
    );
    for (final (count, cells) in [
      (0, 0),
      (1, 1),
      (2, 2),
      (3, 3),
      (4, 4),
      (5, 5),
      (8, 5),
    ]) {
      final layout = resolveAsymmetricMosaicLayout(
        width: 532,
        height: 172,
        availableCount: count,
      );
      expect(layout.cellCount, cells, reason: '$count');
      expect(layout.cells.length, cells);
      for (final cell in layout.cells) {
        expect(cell.decodeWidth, greaterThanOrEqualTo(0.75 * cell.rect.height));
        expect(cell.rect.right, lessThanOrEqualTo(532.001));
        expect(cell.rect.bottom, lessThanOrEqualTo(172.001));
      }
      if (count >= 2) {
        expect(layout.leftWidth, closeTo(0.55 * 527, 0.001));
      }
    }
  });

  testWidgets('portal pinned below author, cover preview, long-press menu unpin', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(pinnedTopicIds: ['custom:c0', 'tag:t0']),
    );
    await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
    final author = find.byKey(const ValueKey('topic_portal_section_author'));
    final pinned = find.byKey(const ValueKey('topic_portal_section_pinned'));
    final spotlight = find.byKey(
      const ValueKey('topic_portal_section_spotlight'),
    );
    expect(author, findsOneWidget);
    expect(pinned, findsOneWidget);
    expect(spotlight, findsOneWidget);
    expect(
      tester.getTopLeft(author).dy,
      lessThan(tester.getTopLeft(pinned).dy),
    );
    expect(
      tester.getTopLeft(pinned).dy,
      lessThan(tester.getTopLeft(spotlight).dy),
    );
    expect(
      find.byKey(const ValueKey('topic_portal_hero_custom:c0')),
      findsNothing,
    );
    final pinnedCard = find.byKey(
      const ValueKey('topic_portal_pinned_custom:c0'),
    );
    expect(
      find.descendant(of: pinnedCard, matching: find.byType(TopicCoverThumb)),
      findsOneWidget,
    );
    await tester.ensureVisible(pinnedCard);
    await tester.pumpAndSettle();
    await tester.longPress(pinnedCard);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_action_sheet')),
      findsOneWidget,
    );
    expect(repo.loadScope().pinnedTopicIds, ['custom:c0', 'tag:t0']);
    await tester.tap(find.byKey(const ValueKey('topic_action_pin')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedTopicIds, ['tag:t0']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new styles sizes, matrix, keys and hero follow', (tester) async {
    addTearDown(tester.view.reset);
    for (final style in [
      TopicHubCardStyle.verticalSliceStrip,
      TopicHubCardStyle.asymmetricMosaic,
    ]) {
      final heights = <double>[];
      for (final size in TopicHubCardSize.values) {
        final repo = TopicRepository(settings: {}, onSave: () {});
        repo.saveScope(
          TopicScopeConfig(
            discoverPortalEnabled: false,
            hubCardStyle: style,
            hubCardSize: size,
          ),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
        final card = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('topic_album_'),
        );
        expect(card, findsWidgets);
        heights.add(tester.getSize(card.first).height);
        expect(
          find.byType(
            style == TopicHubCardStyle.verticalSliceStrip
                ? TopicVerticalSliceStrip
                : TopicAsymmetricMosaic,
          ),
          findsWidgets,
        );
      }
      expect(heights[0], lessThan(heights[1]), reason: '$style $heights');
      expect(heights[1], lessThan(heights[2]), reason: '$style $heights');
      for (final width in [200.0, 360.0, 720.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          final repo = TopicRepository(settings: {}, onSave: () {});
          repo.saveScope(
            TopicScopeConfig(discoverPortalEnabled: false, hubCardStyle: style),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await _pump(
            tester,
            repo: repo,
            snapshot: _snapshotOf(_fixture()),
            width: width,
            scaler: scaler,
          );
          expect(tester.takeException(), isNull, reason: '$style $width');
          expect(find.byType(BackdropFilter), findsNothing);
          expect(
            find.byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('topic_pin_'),
            ),
            findsWidgets,
          );
        }
      }
      // Portal hero follows the active visual style.
      final repo = TopicRepository(settings: {}, onSave: () {});
      repo.saveScope(TopicScopeConfig(hubCardStyle: style));
      await tester.pumpWidget(const SizedBox.shrink());
      await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
      expect(
        find.byType(
          style == TopicHubCardStyle.verticalSliceStrip
              ? TopicVerticalSliceStrip
              : TopicAsymmetricMosaic,
        ),
        findsWidgets,
      );
    }
  });

  testWidgets('scope dialog randomness and hero count save', (tester) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
    await tester.tap(find.byKey(const ValueKey('topic_scope_button')));
    await tester.pumpAndSettle();
    final pure = find.byKey(
      const ValueKey('topic_discover_randomness_pureRandom'),
    );
    await tester.ensureVisible(pure);
    await tester.pumpAndSettle();
    await tester.tap(pure);
    await tester.pump();
    final eight = find.byKey(const ValueKey('topic_discover_hero_count_8'));
    await tester.ensureVisible(eight);
    await tester.pumpAndSettle();
    await tester.tap(eight);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_scope_save')));
    await tester.pumpAndSettle();
    expect(
      repo.loadScope().discoverRandomness,
      TopicDiscoverRandomness.pureRandom,
    );
    expect(repo.loadScope().discoverHeroCount, 8);
  });

  testWidgets('chip sheets expand and selected parent moves front', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final f = _fixture();
    final groups =
        <({String sourceKey, String parent, List<TopicAlbum> albums})>[
          for (var i = 0; i < 8; i++)
            (
              sourceKey: i.isEven ? 'srcA' : 'srcB',
              parent: 'parent$i',
              albums: [f.tag[i % f.tag.length]],
            ),
        ];
    final repo = TopicRepository(settings: {}, onSave: () {});
    await _pump(
      tester,
      repo: repo,
      snapshot: _snapshotOf(f),
      width: 360,
      sourceGroups: groups,
    );
    // Nav sheet -> Tag.
    await tester.tap(find.byKey(const ValueKey('topic_nav_expand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_nav_sheet_tag')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_nav_sheet_tag')));
    await tester.pumpAndSettle();
    final filterBtn = find.byKey(
      const ValueKey('topic_hub_filter_sheet_button'),
    );
    await tester.ensureVisible(filterBtn);
    await tester.pumpAndSettle();
    await tester.tap(filterBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_source_expand')), findsOneWidget);
    // Source sheet -> srcB.
    await tester.tap(find.byKey(const ValueKey('topic_source_expand')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_source_sheet_srcB')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_source_srcB')), findsOneWidget);
    // Parent sheet -> a later parent, then it sits right after All.
    await tester.tap(find.byKey(const ValueKey('topic_parent_expand')));
    await tester.pumpAndSettle();
    final sheetParent = find.byKey(
      const ValueKey('topic_parent_sheet_srcB_parent7'),
    );
    expect(sheetParent, findsOneWidget);
    await tester.tap(sheetParent);
    await tester.pumpAndSettle();
    final all = find.byKey(const ValueKey('topic_parent_all'));
    final selected = find.byKey(const ValueKey('topic_parent_srcB_parent7'));
    expect(selected, findsOneWidget);
    expect(tester.getTopLeft(all).dx, lessThan(tester.getTopLeft(selected).dx));
    expect(tester.getTopLeft(selected).dx, lessThan(220));
    expect(tester.takeException(), isNull);
  });

  test('translation new keys exactly three zones, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Discover randomness',
      'Discover hero count',
      'Pure random',
      'Vertical slices',
      'Asymmetric mosaic',
      'Applies to Discover portal and list',
      'Expand',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue);
      }
    }
  });
}
