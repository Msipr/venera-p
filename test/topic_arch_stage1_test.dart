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
      title: 'One',
      author: '田中',
      inFavorite: true,
      canonicalTags: {'校园', '搞笑'},
    ),
    const TopicWorkItem(
      workKey: 's@2',
      memberKeys: ['s@2'],
      title: 'Two',
      author: '田中',
      inFavorite: true,
      canonicalTags: {'校园'},
    ),
  ];
  return (
    works: works,
    autoAlbums: buildAutoTopics(
      works,
      scope: const TopicScopeConfig(minItemsPerTopic: 1),
    ),
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const [],
    knownKeys: {'s@1', 's@2'},
    aliasLookup: const {},
    candidates: const [
      TopicCandidateComic(key: 's@1', title: 'One', sourceKey: 's'),
      TopicCandidateComic(key: 's@2', title: 'Two', sourceKey: 's'),
    ],
  );
}

void main() {
  test('manga-site non-content parents and flat chapter values filtered', () {
    final entry = _entry(
      '1',
      tags: const {
        '年代': ['2022年'],
        '状态': ['连载中'],
        '更新时间': ['2026-12-26'],
        '语言': ['中文'],
        '话数': ['85'],
        '类型': ['魔幻'],
        '作者': ['躯咲マドロミ'],
      },
      favoriteTags: const [
        '更新至第85话',
        '更新至第59.1话机翻',
        '更新至第66.2话',
        '第12章',
        '2026-12-26',
        '2022年',
        '120页',
        '校园',
      ],
    );
    final works = buildTopicWorks(
      [entry],
      scope: const TopicScopeConfig(minItemsPerTopic: 1),
      customTagsByKey: const {
        's@1': ['更新至第85话', '2022年'],
      },
    );
    expect(works.single.author, '躯咲マドロミ');
    expect(works.single.canonicalTags, containsAll(['魔幻', '校园']));
    // User custom tags are never flat-filtered.
    expect(works.single.canonicalTags, containsAll(['更新至第85话', '2022年']));
    expect(
      works.single.canonicalTags,
      isNot(containsAll(['连载中', '中文', '85', '120页'])),
    );
    expect(isNonContentTagNamespace(' update_time '), isTrue);
    expect(isNonContentTagNamespace('Latest-Chapter'), isTrue);
    expect(isNonContentFlatTagValue('59.1话'), isTrue);
    expect(isNonContentFlatTagValue('校园'), isFalse);

    // Explicit user dimension opt-in beats the denylist.
    final optedIn = extractMetaTagsForDimension(
      entry.meta!,
      dimension: '年代维度',
      dimensions: const {'年代': '年代维度'},
    );
    expect(optedIn, {'2022年'});
    expect(
      extractMetaTagsForDimension(
        entry.meta!,
        dimension: 'all',
        dimensions: const {'年代': '年代维度'},
      ),
      contains('2022年'),
    );
  });

  test('governance serialization and aggregation thresholds', () {
    const scope = TopicScopeConfig(
      minItemsPerTopic: 3,
      minItemsPerAuthor: 1,
      minItemsByParent: {'校园': 2, '搞笑': 4},
      disabledParents: ['噪声'],
      excludedAlbumIds: ['auto:tag:隐藏'],
      sourceOverrides: {
        'eh': TopicSourceOverride(enabled: false),
        'unknown-source': TopicSourceOverride(minItemsOverride: 9),
      },
    );
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(scope.toJson())),
    );
    expect(restored.minItemsPerAuthor, 1);
    expect(restored.minItemsByParent, {'校园': 2, '搞笑': 4});
    expect(restored.disabledParents, ['噪声']);
    expect(restored.excludedAlbumIds, ['auto:tag:隐藏']);
    expect(restored.sourceOverrides['eh']?.enabled, isFalse);
    expect(restored.sourceOverrides['unknown-source']?.minItemsOverride, 9);
    expect(TopicScopeConfig.fromJson({}).minItemsPerAuthor, isNull);
    expect(scope.copyWith(minItemsPerAuthor: null).minItemsPerAuthor, isNull);
    expect(topicSourceDisplayName('eh', const {'eh': 'E-Hentai'}), 'E-Hentai');
    expect(topicSourceDisplayName('gone', const {}), 'gone');

    final works = [
      for (var i = 1; i <= 3; i++)
        TopicWorkItem(
          workKey: 's@$i',
          memberKeys: ['s@$i'],
          author: i == 1 ? '单本作者' : '其他作者$i',
          canonicalTags: {'校园', '搞笑', '噪声', '隐藏'},
        ),
    ];
    final albums = buildAutoTopics(works, scope: scope);
    expect(albums.map((a) => a.id), contains('auto:tag:校园'));
    expect(albums.map((a) => a.id), isNot(contains('auto:tag:搞笑')));
    expect(albums.map((a) => a.id), isNot(contains('auto:tag:噪声')));
    expect(albums.map((a) => a.id), isNot(contains('auto:tag:隐藏')));
    expect(
      albums.where((a) => a.kind == TopicKind.author).map((a) => a.title),
      contains('单本作者'),
    );
    // Disabled parent still matches a custom rule.
    expect(
      evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'r',
          title: 'R',
          mode: CustomTopicMode.rule,
          includeTags: ['噪声'],
        ),
        works,
      ).workCount,
      3,
    );
  });

  test('source override disables auto/rule pool but curated bypasses', () {
    final entries = [
      _entry(
        '1',
        source: 'eh',
        tags: const {
          'female': ['校园'],
        },
      ),
      _entry(
        '2',
        source: 'eh',
        tags: const {
          'female': ['校园'],
        },
      ),
      _entry(
        '3',
        source: 's',
        tags: const {
          'female': ['校园'],
        },
      ),
    ];
    const scope = TopicScopeConfig(
      minItemsPerTopic: 1,
      sourceOverrides: {'eh': TopicSourceOverride(enabled: false)},
    );
    final works = buildTopicWorks(entries, scope: scope);
    expect(works.map((w) => w.workKey), ['s@3']);
    final curated = buildTopicWorks(
      entries,
      scope: scope,
      curatedMemberKeys: const {'eh@1'},
    );
    expect(curated.map((w) => w.workKey), containsAll(['eh@1', 's@3']));

    // Single-source min override raises only that tag threshold.
    const raised = TopicScopeConfig(
      minItemsPerTopic: 2,
      sourceOverrides: {'eh': TopicSourceOverride(minItemsOverride: 3)},
    );
    final ehWorks = buildTopicWorks(entries.take(2), scope: raised);
    expect(buildAutoTopics(ehWorks, scope: raised), isEmpty);
    final mixedWorks = buildTopicWorks(entries, scope: raised);
    expect(
      buildAutoTopics(mixedWorks, scope: raised).map((a) => a.id),
      contains('auto:tag:校园'),
    );
  });

  testWidgets('hide then restore from scope dialog', (tester) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(repository: repo, initialSnapshot: _snapshot()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag topics'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsOne);
    await tester.tap(find.byKey(const ValueKey('topic_hide_auto:tag:校园')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsNothing);
    expect(repo.loadScope().excludedAlbumIds, ['auto:tag:校园']);

    await tester.tap(find.byKey(const ValueKey('topic_scope_button')));
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('topic_hidden_chip_auto:tag:校园'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(chip, findsOne);
    await tester.tap(
      find.descendant(of: chip, matching: find.byType(Icon)).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_scope_save')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().excludedAlbumIds, isEmpty);
    expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsOne);
  });

  testWidgets('convert auto topic transfers pin and hides original', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig(
        pinnedTopicIds: ['auto:tag:校园'],
      ).toJson(),
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(repository: repo, initialSnapshot: _snapshot()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag topics'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_convert_auto:tag:校园')));
    await tester.pumpAndSettle();
    final topics = repo.loadCustomTopics();
    expect(topics, hasLength(1));
    expect(topics.single.id, 'custom:from:auto:tag:校园');
    expect(topics.single.includeTags, ['校园']);
    expect(repo.loadScope().pinnedTopicIds, ['custom:from:auto:tag:校园']);
    expect(repo.loadScope().excludedAlbumIds, ['auto:tag:校园']);
    expect(find.byKey(const ValueKey('topic_album_auto:tag:校园')), findsNothing);
  });

  testWidgets('same tag set AND/OR merge ids do not collide', (tester) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: _snapshot(),
          tagLibraryOverride: const [
            TopicTagLibraryEntry(canonicalName: '校园', workCount: 2),
            TopicTagLibraryEntry(canonicalName: '搞笑', workCount: 1),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_tag_library_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_校园')));
    await tester.tap(find.byKey(const ValueKey('tag_library_搞笑')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_create_merge')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_校园')));
    await tester.tap(find.byKey(const ValueKey('tag_library_搞笑')));
    await tester.tap(find.text('Match any (OR)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_create_merge')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics().map((t) => t.id).toSet(), {
      'custom:taglib-merge:and:校园|搞笑',
      'custom:taglib-merge:or:校园|搞笑',
    });
  });

  test('translation new keys in three sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Hide this topic',
      'Convert to custom topic',
      'Converted to custom topic',
      'Author minimum works',
      'Hidden topics',
      'Source overrides',
      'Participate in automatic topics',
      'Minimum works override (optional)',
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
