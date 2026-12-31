import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_alias_dialog.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicWorkItem _work(
  String key,
  String title, {
  bool fav = false,
  int secs = 0,
  String? author,
  Set<String> tags = const {},
  String? cover,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  author: author,
  cover: cover,
  inFavorite: fav,
  hasProgress: secs > 0,
  totalReadSeconds: secs,
  maxSourceTier: 3,
  canonicalTags: tags,
);

TopicSnapshot _snapshot() {
  final works = [
    _work(
      'srcA@1',
      'Campus Story',
      fav: true,
      secs: 3600,
      author: 'Tanaka',
      tags: {'校园'},
    ),
    _work('srcB@2', 'Campus Two', secs: 600, author: 'Tanaka', tags: {'校园'}),
  ];
  const scope = TopicScopeConfig();
  return (
    works: works,
    autoAlbums: buildAutoTopics(works, scope: scope),
    smartAlbums: const <TopicAlbum>[],
    customAlbums: [
      evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.rule,
          includeTags: ['校园'],
        ),
        works,
        scope: scope,
      ),
    ],
    knownKeys: {'srcA@1', 'srcB@2'},
    aliasLookup: const {},
    candidates: const [
      TopicCandidateComic(
        key: 'srcA@1',
        title: 'Campus Story',
        author: 'Tanaka',
        sourceKey: 'srcA',
        tags: ['校园'],
      ),
      TopicCandidateComic(
        key: 'srcB@2',
        title: 'Campus Two',
        author: 'Tanaka',
        sourceKey: 'srcB',
        tags: ['校园'],
      ),
      TopicCandidateComic(
        key: 'srcC@3',
        title: 'Other Tale',
        author: 'Sato',
        sourceKey: 'srcC',
        tags: ['冒险'],
      ),
    ],
  );
}

void main() {
  test('onlineBindingKeys converts numeric local type to sourceKey', () {
    final store = LocalComicDetailsStore();
    store.load({
      '0@local1': {
        'binding': OnlineBinding(
          sourceKey: 'srcA',
          sourceComicId: '1',
          boundAt: DateTime(2026),
        ).toJson(),
      },
      '${ComicType.fromKey('srcB').value}@9': {
        'binding': OnlineBinding(
          sourceKey: 'srcB',
          sourceComicId: '2',
          boundAt: DateTime(2026),
        ).toJson(),
      },
      'bad-key': {
        'binding': OnlineBinding(
          sourceKey: 'srcA',
          sourceComicId: '1',
          boundAt: DateTime(2026),
        ).toJson(),
      },
      '0@nobind': {'snapshot': null, 'binding': null},
    });
    final keys = store.onlineBindingKeys;
    expect(keys['local@local1'], 'srcA@1');
    // srcB is not a registered source in tests, so its numeric type
    // resolves to Unknown:* and is filtered; only local survives.
    expect(keys.length, 1);
  });

  test('search candidates prefix-first and substring', () {
    const pool = [
      TopicCandidateComic(
        key: 's@1',
        title: 'Campus Story',
        author: 'Tanaka',
        sourceKey: 's',
      ),
      TopicCandidateComic(
        key: 's@2',
        title: 'My Campus',
        author: 'Sato',
        sourceKey: 's',
      ),
      TopicCandidateComic(
        key: 's@3',
        title: 'Other',
        author: 'Campus Fan',
        sourceKey: 's',
      ),
    ];
    final result = searchCandidateComics('campus', pool);
    expect(result.map((c) => c.key), ['s@1', 's@3', 's@2']);
    expect(
      searchCandidateComics(
        'campus',
        pool,
        excludeKeys: {'s@1'},
      ).map((c) => c.key),
      ['s@3', 's@2'],
    );
    expect(searchTagOrAuthorCandidates('校', ['校园', '学校', '冒险']), ['校园', '学校']);
    expect(searchTagOrAuthorCandidates('园', ['校园', '庭园', '冒险']), ['庭园', '校园']);
  });

  testWidgets('hub empty state', (tester) async {
    final settings = <String, dynamic>{};
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: settings),
          initialSnapshot: (
            works: const [],
            autoAlbums: const [],
            smartAlbums: const <TopicAlbum>[],
            customAlbums: const [],
            knownKeys: const {},
            aliasLookup: const {},
            candidates: const [],
          ),
        ),
      ),
    );
    expect(find.text('Topics'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_hub_empty')), findsOneWidget);
  });

  testWidgets('hub cards, pin, scope persist, new rule topic, import', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{
      'customTopicsPrefs': [
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.rule,
          includeTags: ['校园'],
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(repository: repo, initialSnapshot: _snapshot()),
      ),
    );
    expect(find.text('Mine'), findsOneWidget);

    // Pin persists into scope prefs.
    await tester.tap(find.byKey(const ValueKey('topic_pin_custom:mine')));
    await tester.pump();
    expect(repo.loadScope().pinnedTopicIds, contains('custom:mine'));

    // Scope dialog: turn list pass-by on and save.
    await tester.tap(find.byKey(const ValueKey('topic_scope_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_scope_list')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_scope_save')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().includeListPassBy, isTrue);

    // New rule topic with suggestion chip.
    await tester.tap(find.byKey(const ValueKey('topic_new_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('custom_topic_title')),
      'School Days',
    );
    await tester.enterText(
      find.byKey(const ValueKey('custom_topic_tags')),
      '校',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, '校园').first);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
    await tester.pumpAndSettle();
    final topics = repo.loadCustomTopics();
    expect(topics.any((t) => t.title == 'School Days'), isTrue);
    expect(topics.firstWhere((t) => t.title == 'School Days').includeTags, [
      '校园',
    ]);

    // Import via text: anti-hallucination stats then confirm merge.
    await tester.tap(find.byKey(const ValueKey('topic_import_export_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import from text'));
    await tester.pumpAndSettle();
    final envelope = exportTopicsEnvelopeJson(
      topics: [
        const CustomTopicDefinition(
          id: 'custom:imported',
          title: 'Imported',
          mode: CustomTopicMode.curated,
          memberKeys: ['srcA@1', 'fake@999'],
        ),
      ],
    );
    await tester.enterText(
      find.byKey(const ValueKey('topic_import_text_field')),
      envelope,
    );
    await tester.tap(find.byKey(const ValueKey('topic_import_text_button')));
    await tester.pumpAndSettle();
    final stats = tester.widget<Text>(
      find.byKey(const ValueKey('topic_import_stats')),
    );
    expect(stats.data, contains('Valid members: 1'));
    expect(stats.data, contains('Dropped unknown members: 1'));
    await tester.tap(find.byKey(const ValueKey('topic_import_confirm')));
    await tester.pumpAndSettle();
    final imported = repo.loadCustomTopics().firstWhere(
      (t) => t.id == 'custom:imported',
    );
    expect(imported.memberKeys, ['srcA@1']);
  });

  testWidgets('alias dialog bind, rename, unbind persist', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{};
    final repo = TopicRepository(settings: settings);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CrossSourceAliasDialog(
            currentKey: 'srcA@1',
            currentTitle: 'Campus Story',
            repository: repo,
            candidates: _snapshot().candidates,
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('alias_search_field')),
      'campus',
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('alias_candidate_srcB@2')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('alias_candidate_srcB@2')));
    await tester.pump();
    expect(
      repo.loadAliasGroups().single.members,
      containsAll(['srcA@1', 'srcB@2']),
    );

    await tester.enterText(
      find.byKey(const ValueKey('alias_canonical_title')),
      'Campus Series',
    );
    await tester.tap(find.byKey(const ValueKey('alias_rename_button')));
    await tester.pump();
    expect(repo.loadAliasGroups().single.canonicalTitle, 'Campus Series');

    await tester.tap(find.byKey(const ValueKey('alias_unbind_srcB@2')));
    await tester.pump();
    expect(repo.loadAliasGroups(), isEmpty);
  });

  testWidgets('alias jump closes dialog before callback', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: <String, dynamic>{});
    repo.saveAliasGroups([
      ComicAliasGroup(
        id: 'alias:srcA@1',
        canonicalTitle: 'Campus Story',
        members: ['srcA@1', 'srcB@2'],
      ),
    ]);
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showCrossSourceAliasDialog(
                context,
                currentKey: 'srcA@1',
                currentTitle: 'Campus Story',
                repository: repo,
                candidates: _snapshot().candidates,
                onOpenComic: (key) => opened = key,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(CrossSourceAliasDialog), findsOneWidget);
    await tester.tap(find.text('Campus Two'));
    await tester.pumpAndSettle();
    expect(find.byType(CrossSourceAliasDialog), findsNothing);
    expect(opened, 'srcB@2');
  });

  testWidgets('custom topic delete removes UI and persisted', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{
      'customTopicsPrefs': [
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.rule,
          includeTags: ['校园'],
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (scope) {
            final base = _snapshot();
            return (
              works: base.works,
              autoAlbums: base.autoAlbums,
              smartAlbums: const <TopicAlbum>[],
              customAlbums: [
                for (final def in repo.loadCustomTopics())
                  evaluateCustomTopic(def, base.works, scope: scope),
              ],
              knownKeys: base.knownKeys,
              aliasLookup: base.aliasLookup,
              candidates: base.candidates,
            );
          },
        ),
      ),
    );
    expect(find.text('Mine'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_delete_custom:mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_delete_confirm')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics(), isEmpty);
    expect(find.text('Mine'), findsNothing);
  });

  testWidgets('album long title dual badges no overflow narrow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final works = [
      _work(
        'srcA@1',
        'A Very Long Campus Story Title That Wraps Across Two Lines Fully',
        fav: true,
        secs: 3600,
        author: 'Tanaka With A Long Author Name',
        tags: {'校园'},
      ),
    ];
    final snapshot = (
      works: works,
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [
        evaluateCustomTopic(
          const CustomTopicDefinition(
            id: 'custom:mine',
            title: 'Mine',
            mode: CustomTopicMode.rule,
            includeTags: ['校园'],
          ),
          works,
        ),
      ],
      knownKeys: {'srcA@1'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: <String, dynamic>{}),
          initialSnapshot: snapshot,
        ),
      ),
    );
    await tester.tap(find.text('Mine'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Very Long Campus'), findsOneWidget);
  });

  test('translation new keys four sections, valid, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Topics',
      'Pin',
      'Unpin',
      'Cross-source alias',
      'Custom topics',
      'Tag topics',
      'Author topics',
      'Topic scope',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
      }
    }
    // Reverse Chinese keys exist in en_US.
    final en = decoded['en_US'] as Map<String, dynamic>;
    expect(en['专题'], 'Topics');
    expect(en['跨源同本别名'], 'Cross-source alias');
    // No duplicate keys per section (raw scan of quoted keys at indent 4).
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final start = raw.indexOf('"$section"');
      final end = raw.indexOf('\n  }', start);
      final body = raw.substring(start, end);
      final found = RegExp(
        r'^    "((?:[^"\\]|\\.)*)":',
        multiLine: true,
      ).allMatches(body).map((m) => m.group(1)).toList();
      expect(found.toSet().length, found.length, reason: section);
    }
  });
  test('unique covers dedup trim + stats hide zero', () {
    final album = TopicAlbum(
      id: 'x',
      title: 'X',
      kind: TopicKind.tag,
      works: [
        _work('s@1', 'A', cover: ' c1 '),
        _work('s@2', 'B', cover: 'c1'),
        _work('s@3', 'C', cover: 'c2'),
        _work('s@4', 'D', cover: ' '),
        _work('s@5', 'E', cover: 'c3'),
        _work('s@6', 'F', cover: 'c4'),
        _work('s@7', 'G', cover: 'c5'),
      ],
    );
    expect(topicAlbumUniqueCovers(album).map((e) => e.cover), [
      'c1',
      'c2',
      'c3',
      'c4',
    ]);
    expect(formatTopicAlbumStats(album), '7 works');
    final full = TopicAlbum(
      id: 'y',
      title: 'Y',
      kind: TopicKind.tag,
      works: album.works,
      favoriteCount: 2,
      totalReadSeconds: 3600,
    );
    expect(formatTopicAlbumStats(full), contains('2 Favorites'));
    expect(formatTopicAlbumStats(full), isNot(contains('0 Favorites')));
  });
  for (final size in [const Size(360, 640), const Size(1000, 800)]) {
    testWidgets('hub grid preview buttons zero overflow $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: TopicRepository(settings: <String, dynamic>{}),
            initialSnapshot: _snapshot(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(TopicAlbumCoverPreview), findsWidgets);
      expect(
        find.byKey(const ValueKey('topic_pin_custom:mine')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_edit_custom:mine')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_delete_custom:mine')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('detail 360 long title badges cover portrait', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final works = [
      _work(
        'srcA@1',
        'A Very Long Campus Story Title That Wraps Across Two Lines Fully',
        fav: true,
        secs: 3600,
        author: 'Tanaka With A Long Author Name',
        tags: {'校园'},
        cover: '',
      ),
    ];
    final snapshot = (
      works: works,
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [
        evaluateCustomTopic(
          const CustomTopicDefinition(
            id: 'custom:mine',
            title: 'Mine',
            mode: CustomTopicMode.rule,
            includeTags: ['校园'],
          ),
          works,
        ),
      ],
      knownKeys: {'srcA@1'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(settings: <String, dynamic>{}),
          initialSnapshot: snapshot,
        ),
      ),
    );
    await tester.tap(find.text('Mine'));
    await tester.pumpAndSettle();
    final cover = find.byType(TopicCoverThumb).last;
    final sz = tester.getSize(cover);
    expect(sz.height, greaterThan(sz.width));
    expect(tester.takeException(), isNull);
  });
}
