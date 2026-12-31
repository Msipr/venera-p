import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicSourceEntry _entry(
  String id, {
  String source = 's',
  Map<String, List<String>> tags = const {},
  List<String> plainTags = const [],
  List<String> favoriteTags = const [],
}) => TopicSourceEntry(
  sourceKey: source,
  comicId: id,
  inFavorite: true,
  title: 'Title $id',
  favoriteTags: favoriteTags,
  meta: ComicMetaRecord(
    sourceKey: source,
    comicId: id,
    title: 'Title $id',
    tags: tags,
    plainTags: plainTags,
    sourceTier: kTierDetail,
  ).normalized(nowMs: 1000),
);

TopicSnapshot _snapshot() {
  final works = [
    const TopicWorkItem(
      workKey: 's@1',
      memberKeys: ['s@1'],
      title: '[校园] Alpha',
      author: '田中',
      inFavorite: true,
      canonicalTags: {'校园', '搞笑'},
    ),
    const TopicWorkItem(
      workKey: 's@2',
      memberKeys: ['s@2'],
      title: 'Beta',
      author: '田中',
      inFavorite: true,
      canonicalTags: {'校园'},
    ),
    const TopicWorkItem(
      workKey: 's@3',
      memberKeys: ['s@3'],
      title: 'Singleton Needle',
      author: '佐藤',
      inFavorite: true,
      canonicalTags: {'孤例标签'},
    ),
  ];
  return (
    works: works,
    autoAlbums: buildAutoTopics(
      works,
      scope: const TopicScopeConfig(minItemsPerTopic: 2, minItemsPerAuthor: 1),
    ),
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const [],
    knownKeys: {'s@1', 's@2', 's@3'},
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  test('parent extraction aligns explicit dimension and keeps raw parents', () {
    final meta = ComicMetaRecord(
      sourceKey: 'eh',
      comicId: '1',
      tags: const {
        'female': ['funny'],
        'male': ['funny'],
        '年代': ['2022年'],
        '作者': ['田中'],
      },
      sourceTier: kTierDetail,
    ).normalized(nowMs: 1000);
    final pairs = extractMetaTagParentsForDimension(
      meta,
      dimension: 'all',
      dimensions: const {'female': '女性'},
    );
    expect(pairs, contains((parent: '女性', tag: 'funny')));
    expect(pairs, contains((parent: 'male', tag: 'funny')));
    expect(pairs.any((p) => p.tag == '2022年' || p.tag == '田中'), isFalse);

    final flat = ComicMetaRecord(
      sourceKey: 's',
      comicId: '2',
      plainTags: const ['genre:校园', '搞笑', '更新至第85话'],
    );
    expect(
      extractMetaTagParentsForDimension(flat, dimension: 'all'),
      containsAll([(parent: 'genre', tag: '校园'), (parent: '', tag: '搞笑')]),
    );
  });

  test('parent groups are many-to-many, deduplicated and sorted', () {
    final entries = [
      _entry(
        '1',
        source: 'a',
        tags: const {
          'female': ['funny'],
          'male': ['funny'],
          '年代': ['2022年'],
        },
      ),
      _entry(
        '2',
        source: 'b',
        tags: const {
          '女性向': ['搞笑'],
          'genre': ['校园'],
        },
      ),
      _entry(
        '3',
        source: 'b',
        tags: const {
          'genre': ['校园'],
        },
      ),
    ];
    const scope = TopicScopeConfig(minItemsPerTopic: 1);
    const dimensions = {
      'a': {'female': '女性'},
      'b': {'女性向': '女性'},
    };
    const lookup = {'funny': '欢乐', '搞笑': '欢乐'};
    final works = buildTopicWorks(
      entries,
      scope: scope,
      dimensionsBySource: dimensions,
      tagLookup: lookup,
    );
    final albums = buildAutoTopics(works, scope: scope);
    final groups = buildTopicParentGroups(
      entries,
      autoAlbums: albums,
      scope: scope,
      dimensionsBySource: dimensions,
      tagLookup: lookup,
    );
    final byParent = {for (final g in groups) g.parent: g.albums};
    expect(byParent.keys, containsAll(['女性', 'male', 'genre']));
    expect(byParent.keys, isNot(contains('年代')));
    expect(byParent['女性']!.map((a) => a.id), ['auto:tag:欢乐']);
    expect(byParent['male']!.map((a) => a.id), ['auto:tag:欢乐']);
    expect(byParent['genre']!.map((a) => a.id), ['auto:tag:校园']);
    // One album each: alphabetical by parent name.
    expect(groups.map((g) => g.parent).toList(), ['genre', 'male', '女性']);
  });

  testWidgets('chip nav discover first, source-parent filter in tag view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final snapshot = _snapshot();
    final campus = snapshot.autoAlbums.firstWhere((a) => a.id == 'auto:tag:校园');
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: snapshot,
          sourceParentGroupsOverride: [
            (sourceKey: 's', parent: 'genre', albums: [campus]),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Discover is the default first view; fixed views keep exact labels.
    expect(find.byKey(const ValueKey('topic_nav_discover')), findsOne);
    expect(find.text('Custom topics'), findsOne);
    expect(find.text('Tag topics'), findsOne);
    expect(find.text('Author topics'), findsOne);
    expect(find.byType(TabBar), findsNothing);
    await tester.tap(find.byKey(const ValueKey('topic_nav_tag')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_hub_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_source_s')), findsOne);
    await tester.tap(find.byKey(const ValueKey('topic_source_s')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_parent_s_genre')));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byKey(const ValueKey('topic_source_s'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsOne);
    expect(find.byKey(const ValueKey('topic_hide_auto:tag:校园')), findsOne);
  });

  testWidgets('search matches topics and singleton works, opens work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: {}, onSave: () {}),
          initialSnapshot: _snapshot(),
          onOpenComic: (key) => opened = key,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      'Needle',
    );
    await tester.pumpAndSettle();
    expect(find.text('Matching works'), findsOne);
    expect(find.byKey(const ValueKey('topic_search_work_s@3')), findsOne);
    await tester.tap(find.byKey(const ValueKey('topic_search_work_s@3')));
    await tester.pumpAndSettle();
    expect(opened, 's@3');

    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      '校园',
    );
    await tester.pumpAndSettle();
    expect(find.text('Matching topics'), findsOne);
    expect(
      find.byKey(const ValueKey('topic_search_album_auto:tag:校园')),
      findsOne,
    );
    expect(find.byKey(const ValueKey('topic_search_work_s@1')), findsOne);
  });

  test('translation new keys in three sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Custom topics',
      'Tag topics',
      'Author topics',
      'Matching topics',
      'Matching works',
      'Search topics and works',
      'No matching topics or works',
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
