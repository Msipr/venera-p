import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicSourceEntry _entry(String id, Map<String, List<String>> tags) =>
    TopicSourceEntry(
      sourceKey: 's',
      comicId: id,
      inFavorite: true,
      title: 'Title $id',
      meta: ComicMetaRecord(
        sourceKey: 's',
        comicId: id,
        title: 'Title $id',
        tags: tags,
        sourceTier: kTierDetail,
      ).normalized(nowMs: 1000),
    );

const _lookup = {'funny': '欢乐', '搞笑': '欢乐'};
const _groups = [
  (canonicalName: '欢乐', members: ['funny', '搞笑']),
  (canonicalName: '空父标签', members: ['nothing']),
];

TopicSnapshot _snapshot() {
  final works = [
    const TopicWorkItem(
      workKey: 's@1',
      memberKeys: ['s@1'],
      title: 'One',
      inFavorite: true,
      canonicalTags: {'欢乐'},
    ),
  ];
  return (
    works: works,
    autoAlbums: const [],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const [],
    knownKeys: {'s@1'},
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  test('parent count dedupes aliases, member counts stay exact', () {
    final library = buildTopicTagLibrary(
      [
        _entry('1', {
          'female': ['funny', '搞笑'],
        }),
        _entry('2', {
          'female': ['Funny'],
        }),
      ],
      scope: const TopicScopeConfig(),
      tagLookup: _lookup,
      mappedGroups: _groups,
    );
    final happy = library.firstWhere((e) => e.canonicalName == '欢乐');
    expect(happy.workCount, 2);
    expect(happy.isMappedParent, isTrue);
    expect(happy.memberCounts, {'funny': 2, '搞笑': 1});
    // Single work carrying both aliases counts once for the parent.
    final single = buildTopicTagLibrary(
      [
        _entry('1', {
          'female': ['funny', '搞笑'],
        }),
      ],
      scope: const TopicScopeConfig(),
      tagLookup: _lookup,
      mappedGroups: _groups,
    ).firstWhere((e) => e.canonicalName == '欢乐');
    expect(single.workCount, 1);
    expect(single.memberCounts, {'funny': 1, '搞笑': 1});
  });

  test('zero-work mapped parents retained, sort count then mapped', () {
    final library = buildTopicTagLibrary(
      [
        _entry('1', {
          'female': ['funny', '校园'],
        }),
      ],
      scope: const TopicScopeConfig(),
      tagLookup: _lookup,
      mappedGroups: _groups,
    );
    expect(library.map((e) => e.canonicalName).toList(), ['欢乐', '校园', '空父标签']);
    expect(library.last.workCount, 0);
    expect(
      buildTopicAuthorCounts(const [
        TopicWorkItem(workKey: 's@1', memberKeys: ['s@1'], author: '田中'),
        TopicWorkItem(workKey: 's@2', memberKeys: ['s@2'], author: '田中'),
        TopicWorkItem(workKey: 's@3', memberKeys: ['s@3'], author: '佐藤'),
      ]),
      {'田中': 2, '佐藤': 1},
    );
  });

  testWidgets('picker search alias, batch and merge create parent topics', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{};
    final repo = TopicRepository(settings: settings, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: _snapshot(),
          tagLibraryOverride: const [
            TopicTagLibraryEntry(
              canonicalName: '欢乐',
              workCount: 5,
              isMappedParent: true,
              memberAliases: ['funny', '搞笑'],
              memberCounts: {'funny': 2, '搞笑': 3},
            ),
            TopicTagLibraryEntry(canonicalName: '校园', workCount: 3),
          ],
          tagLookupOverride: _lookup,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_tag_library_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tag_library_search')),
      'funny',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tag_library_欢乐')), findsOneWidget);
    expect(find.textContaining('funny (2)'), findsOneWidget);
    expect(find.textContaining('5'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('tag_library_欢乐')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_create_each')));
    await tester.pumpAndSettle();
    var topics = repo.loadCustomTopics();
    expect(topics, hasLength(1));
    expect(topics.single.includeTags, ['欢乐']);
    expect(topics.single.mode, CustomTopicMode.rule);
    // Repeat batch creation does not duplicate.
    await tester.tap(find.byKey(const ValueKey('tag_library_欢乐')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_create_each')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics(), hasLength(1));
    // Merge with another parent stores canonical parents only.
    await tester.enterText(
      find.byKey(const ValueKey('tag_library_search')),
      '',
    );
    await tester.pumpAndSettle();
    // 欢乐 remains selected after the duplicate-create attempt.
    await tester.tap(find.byKey(const ValueKey('tag_library_校园')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag_library_create_merge')));
    await tester.pumpAndSettle();
    topics = repo.loadCustomTopics();
    expect(topics, hasLength(2));
    expect(topics.last.includeTags, ['欢乐', '校园']);
  });

  testWidgets('scope dimension dropdown excludes author', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          dimension: 'author',
        ).toJson(),
      },
      onSave: () {},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(repository: repo, initialSnapshot: _snapshot()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_scope_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_scope_dimension')));
    await tester.pumpAndSettle();
    expect(find.text('author'), findsNothing);
    expect(find.textContaining('All content tags'), findsWidgets);
  });

  test('translation new keys present in all sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Create from tag library',
      'Search tags',
      'Mapped parents',
      'With comics',
      'Merge into one topic',
      'Create each separately',
      'Already exists',
      'Created topics',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
        expect('"$k":'.allMatches(raw).length, 3, reason: k);
      }
    }
  });
}
