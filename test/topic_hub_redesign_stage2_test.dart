import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicAlbum _album(
  String id, {
  int secs = 0,
  int favs = 0,
  String source = 's',
  bool pinned = false,
}) => TopicAlbum(
  id: id,
  title: id,
  kind: TopicKind.tag,
  works: [
    TopicWorkItem(
      workKey: '$source@$id',
      memberKeys: ['$source@$id'],
      title: 'Work $id',
      inFavorite: favs > 0,
      inHistory: secs > 0,
      hasProgress: secs > 0,
      totalReadSeconds: secs,
      lastReadAtMs: 1000000,
    ),
  ],
  favoriteCount: favs,
  inProgressCount: secs > 0 ? 1 : 0,
  totalReadSeconds: secs,
  lastActivityMs: 1000000,
  isPinned: pinned,
);

TopicSourceEntry _entry(String source, String id, String parent, String tag) =>
    TopicSourceEntry(
      sourceKey: source,
      comicId: id,
      inFavorite: true,
      title: 'Title $source$id',
      meta: ComicMetaRecord(
        sourceKey: source,
        comicId: id,
        title: 'Title $source$id',
        tags: {
          parent: [tag],
        },
        sourceTier: kTierDetail,
      ).normalized(nowMs: 1000),
    );

void main() {
  test(
    'discovery pinned untruncated, seed varies, source weight, no persist',
    () {
      final albums = [
        for (var i = 0; i < 20; i++) _album('a$i', secs: i * 60, favs: i % 3),
      ];
      const scope = TopicScopeConfig(pinnedTopicIds: ['a3', 'a1', 'a7']);
      final picked = selectDiscoveryTopics(
        albums,
        scope: scope,
        seed: 42,
        sampleLimit: 2,
        nowMs: 1000000,
      );
      expect(picked.take(3).map((a) => a.id), ['a3', 'a1', 'a7']);
      expect(picked.length, 5);
      final orders = {
        for (var seed = 0; seed < 8; seed++)
          selectDiscoveryTopics(
            albums,
            scope: const TopicScopeConfig(),
            seed: seed,
            sampleLimit: 6,
            nowMs: 1000000,
          ).map((a) => a.id).join(','),
      };
      expect(orders.length, greaterThan(1));
      expect(scope.toJson().keys, isNot(contains('discoverySeed')));

      final pool = [
        _album('target', source: 'pref'),
        for (var i = 0; i < 9; i++) _album('f$i'),
      ];
      int hits(TopicScopeConfig s) => [
        for (var seed = 0; seed < 40; seed++)
          if (selectDiscoveryTopics(
                pool,
                scope: s,
                seed: seed,
                sampleLimit: 1,
                nowMs: 1000000,
              ).single.id ==
              'target')
            seed,
      ].length;
      expect(
        hits(const TopicScopeConfig(pinnedSourceKeys: ['pref'])),
        greaterThan(hits(const TopicScopeConfig())),
      );
    },
  );

  test('source-parent groups isolate sources; low threshold parent group', () {
    final entries = [
      _entry('a', '1', 'female', 'funny'),
      _entry('b', '1', 'female', 'funny'),
      _entry('b', '2', '女性', '校园'),
    ];
    const scope = TopicScopeConfig(minItemsPerTopic: 5);
    final works = buildTopicWorks(entries, scope: scope);
    final albums = buildAutoTopics(works, scope: scope);
    // Below auto threshold: no auto albums, but selectors still exist.
    expect(albums, isEmpty);
    final selectors = buildWorkParentSelectors(entries, scope: scope);
    expect(
      selectors['a@1'],
      contains(const TopicParentSelector(sourceKey: 'a', parent: 'female')),
    );
    const def = CustomTopicDefinition(
      id: 'custom:parents',
      title: '女性 + 类型',
      mode: CustomTopicMode.rule,
      parentSelectors: [
        TopicParentSelector(sourceKey: 'a', parent: 'female'),
        TopicParentSelector(sourceKey: 'b', parent: '女性'),
      ],
    );
    final matched = evaluateCustomTopic(
      def,
      works,
      scope: scope,
      workParentSelectors: selectors,
    );
    expect(matched.works.map((w) => w.workKey).toSet(), {'a@1', 'b@2'});

    const scope1 = TopicScopeConfig(minItemsPerTopic: 1);
    final works1 = buildTopicWorks(entries, scope: scope1);
    final groups = buildTopicSourceParentGroups(
      entries,
      autoAlbums: buildAutoTopics(works1, scope: scope1),
      scope: scope1,
    );
    final female = groups.where((g) => g.parent == 'female').toList();
    expect(female.map((g) => g.sourceKey).toSet(), {'a', 'b'});
    expect(female.every((g) => g.albums.single.id == 'auto:tag:funny'), isTrue);
  });

  test('scope/custom parent selector JSON, import, old fallback', () {
    const scope = TopicScopeConfig(
      hubHiddenSourceKeys: ['eh'],
      hubHiddenParentSelectors: [
        TopicParentSelector(sourceKey: 'a', parent: 'female'),
      ],
    );
    final restored = TopicScopeConfig.fromJson(scope.toJson());
    expect(restored.hubHiddenSourceKeys, ['eh']);
    expect(restored.hubHiddenParentSelectors, scope.hubHiddenParentSelectors);
    expect(TopicScopeConfig.fromJson(const {}).hubHiddenSourceKeys, isEmpty);

    const def = CustomTopicDefinition(
      id: 'custom:p',
      title: 'P',
      mode: CustomTopicMode.rule,
      parentSelectors: [TopicParentSelector(sourceKey: 'b', parent: '女性')],
    );
    expect(
      CustomTopicDefinition.fromJson(def.toJson())!.parentSelectors,
      def.parentSelectors,
    );
    final imported = importTopicsEnvelopeJson(
      exportTopicsEnvelopeJson(topics: [def]),
    );
    expect(imported.topics.single.parentSelectors, def.parentSelectors);
    expect(
      CustomTopicDefinition.fromJson(const {
        'id': 'x',
        'title': 'X',
      })!.parentSelectors,
      isEmpty,
    );
  });

  testWidgets(
    'discover shuffle, tag source-parent filter, editor parent group',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final works = [
        const TopicWorkItem(
          workKey: 'a@1',
          memberKeys: ['a@1'],
          title: 'Alpha',
          inFavorite: true,
          canonicalTags: {'校园'},
        ),
        const TopicWorkItem(
          workKey: 'b@1',
          memberKeys: ['b@1'],
          title: 'Beta',
          inFavorite: true,
          canonicalTags: {'冒险'},
        ),
      ];
      final campus = TopicAlbum(
        id: 'auto:tag:校园',
        title: '校园',
        kind: TopicKind.tag,
        works: [works.first],
      );
      final adventure = TopicAlbum(
        id: 'auto:tag:冒险',
        title: '冒险',
        kind: TopicKind.tag,
        works: [works.last],
      );
      final settings = <String, dynamic>{};
      final repo = TopicRepository(settings: settings, onSave: () {});
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: (
              works: works,
              autoAlbums: [campus, adventure],
              smartAlbums: const <TopicAlbum>[],
              customAlbums: const [],
              knownKeys: {'a@1', 'b@1'},
              aliasLookup: const {},
              candidates: const [],
            ),
            sourceParentGroupsOverride: [
              (sourceKey: 'a', parent: '女性', albums: [campus]),
              (sourceKey: 'b', parent: '类型', albums: [adventure]),
            ],
            availableParentSelectorsOverride: const [
              (
                selector: TopicParentSelector(sourceKey: 'a', parent: '女性'),
                workCount: 1,
              ),
              (
                selector: TopicParentSelector(sourceKey: 'b', parent: '类型'),
                workCount: 1,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic_discovery_shuffle')), findsOne);
      await tester.tap(find.byKey(const ValueKey('topic_discovery_shuffle')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('topic_nav_tag')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic_hub_filter_sheet_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_source_a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_parent_a_女性')));
      await tester.pumpAndSettle();
      Navigator.of(
        tester.element(find.byKey(const ValueKey('topic_source_a'))),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsOne);
      expect(
        find.byKey(const ValueKey('topic_album_auto:tag:冒险')),
        findsNothing,
      );

      // Card-style switch does not reset view/filter or reshuffle.
      await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_style_compact')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsOne);
      expect(
        find.byKey(const ValueKey('topic_album_auto:tag:冒险')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('topic_new_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_topic_parent_a_女性')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('custom_topic_parent_b_类型')));
      await tester.pumpAndSettle();
      final titleField = tester.widget<TextField>(
        find.byKey(const ValueKey('custom_topic_title')),
      );
      expect(titleField.controller!.text, '女性 + 类型');
      await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
      await tester.pumpAndSettle();
      final saved = repo.loadCustomTopics().single;
      expect(saved.parentSelectors.length, 2);
      expect(saved.title, '女性 + 类型');
    },
  );

  test('translation new keys three sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Discover',
      'All sources',
      'All parents',
      'No parent',
      'Shuffle',
      'Parent categories (cross-source)',
      'Hidden browse sources / parents',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$section $key');
      }
    }
    for (final key in keys) {
      expect(
        RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length,
        3,
        reason: key,
      );
    }
  });
}
