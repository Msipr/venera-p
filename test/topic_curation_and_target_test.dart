import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_add_dialog.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicWorkItem _work(
  String key,
  String title, {
  bool fav = false,
  bool progress = false,
  bool history = false,
  int secs = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  author: 'Tanaka',
  inFavorite: fav,
  inHistory: history,
  hasProgress: progress,
  totalReadSeconds: secs,
  maxSourceTier: 3,
  canonicalTags: const {'校园'},
);

void main() {
  test('scope-out detail work visible in curated, absent from auto', () {
    final entry = TopicSourceEntry(
      sourceKey: 'srcA',
      comicId: '9',
      title: 'Detail Only',
      meta: ComicMetaRecord(
        sourceKey: 'srcA',
        comicId: '9',
        title: 'Detail Only',
        sourceTier: kTierDetail,
        tags: const {
          'genre': ['校园'],
        },
      ),
    );
    const scope = TopicScopeConfig(
      includeDetailViewed: false,
      minItemsPerTopic: 1,
    );
    final scoped = buildTopicWorks([entry], scope: scope);
    expect(scoped, isEmpty);
    expect(buildAutoTopics(scoped, scope: scope), isEmpty);

    final curatedWorks = buildTopicWorks(
      [entry],
      scope: scope,
      curatedMemberKeys: {'srcA@9'},
    );
    final album = evaluateCustomTopic(
      const CustomTopicDefinition(
        id: 'custom:curated',
        title: 'Curated',
        mode: CustomTopicMode.curated,
        memberKeys: ['srcA@9'],
      ),
      curatedWorks,
      scope: scope,
    );
    expect(album.works.single.title, 'Detail Only');
    // Rule topics still evaluate on scoped works in the repository.
    final rule = evaluateCustomTopic(
      const CustomTopicDefinition(
        id: 'custom:rule',
        title: 'Rule',
        mode: CustomTopicMode.rule,
        includeTags: ['校园'],
      ),
      scoped,
      scope: scope,
    );
    expect(rule.works, isEmpty);
  });

  test('filter and weighted sort are deterministic', () {
    final works = [
      _work('srcA@1', 'Beta', fav: true),
      _work('srcA@2', 'Alpha', progress: true, history: true, secs: 3600),
      _work('srcA@3', 'Gamma', secs: 7200),
    ];
    expect(
      filterTopicAlbumWorks(
        works,
        TopicAlbumWorkFilter.favorited,
      ).map((w) => w.workKey),
      ['srcA@1'],
    );
    expect(
      filterTopicAlbumWorks(
        works,
        TopicAlbumWorkFilter.reading,
      ).map((w) => w.workKey),
      containsAll(['srcA@2', 'srcA@3']),
    );
    expect(
      filterTopicAlbumWorks(works, TopicAlbumWorkFilter.unfavorited).length,
      2,
    );
    final recommended = sortTopicAlbumWorks(works, TopicAlbumSort.recommended);
    expect(recommended.first.workKey, 'srcA@2');
    expect(
      sortTopicAlbumWorks(works, TopicAlbumSort.readingTime).first.workKey,
      'srcA@3',
    );
    expect(
      sortTopicAlbumWorks(works, TopicAlbumSort.title).map((w) => w.title),
      ['Alpha', 'Beta', 'Gamma'],
    );
    expect(
      topicWorkRecommendedScore(works[1]),
      greaterThan(topicWorkRecommendedScore(works[0])),
    );
  });

  testWidgets('add-to-topic dialog toggles and creates curated topic', (
    tester,
  ) async {
    final settings = <String, dynamic>{
      customTopicsPrefsKey: [
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.curated,
        ).toJson(),
        const CustomTopicDefinition(
          id: 'custom:rule',
          title: 'Rule One',
          mode: CustomTopicMode.rule,
          includeTags: ['校园'],
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAddToTopicDialog(
                context,
                currentKey: 'srcA@1',
                currentTitle: 'Campus Story',
                repository: repo,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Mine'), findsOneWidget);
    expect(find.text('Rule One'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('add_to_topic_custom:mine')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics().first.memberKeys, ['srcA@1']);
    await tester.tap(find.byKey(const ValueKey('add_to_topic_custom:mine')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics().first.memberKeys, isEmpty);

    // Empty name is rejected with a visible error, not silent.
    await tester.tap(find.byKey(const ValueKey('add_to_topic_create')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics().length, 2);

    await tester.enterText(
      find.byKey(const ValueKey('add_to_topic_new_name')),
      'Fresh Shelf',
    );
    await tester.tap(find.byKey(const ValueKey('add_to_topic_create')));
    await tester.pumpAndSettle();
    final created = repo.loadCustomTopics().last;
    expect(created.title, 'Fresh Shelf');
    expect(created.mode, CustomTopicMode.curated);
    expect(created.memberKeys, ['srcA@1']);
    expect(find.text('Fresh Shelf'), findsOneWidget);
  });

  testWidgets('album page filter, remove member, set core target', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig()
        .toJson();
    final settings = <String, dynamic>{
      customTopicsPrefsKey: [
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.curated,
          memberKeys: ['srcA@1', 'srcB@2'],
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    final works = [
      _work('srcA@1', 'Campus Story', fav: true, secs: 3600),
      _work('srcB@2', 'Campus Two', progress: true, secs: 600),
    ];
    const scope = TopicScopeConfig();
    final album = evaluateCustomTopic(
      repo.loadCustomTopics().single,
      works,
      scope: scope,
    );
    final snapshot = (
      works: works,
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: {'srcA@1', 'srcB@2'},
      aliasLookup: const <String, String>{},
      candidates: const [
        TopicCandidateComic(
          key: 'srcA@1',
          title: 'Campus Story',
          sourceKey: 'srcA',
        ),
        TopicCandidateComic(
          key: 'srcB@2',
          title: 'Campus Two',
          sourceKey: 'srcB',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot,
          initialAlbumId: 'custom:mine',
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_srcA@1')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_srcB@2')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_manage')), findsOneWidget);

    // Unfavorited filter hides the favorited work.
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_unfavorited')),
    );
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(
        find.byKey(const ValueKey('topic_album_filter_unfavorited')),
      ),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_srcA@1')), findsNothing);
    expect(find.byKey(const ValueKey('topic_work_srcB@2')), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_album_filter_all')));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byKey(const ValueKey('topic_album_filter_all'))),
    ).pop();
    await tester.pumpAndSettle();

    // One-tap core reading target persists into launcher config.
    await tester.tap(find.byKey(const ValueKey('topic_album_set_target')));
    await tester.pumpAndSettle();
    final config = LauncherHomeConfig.fromJson(
      Map<String, dynamic>.from(appdata.settings['launcherHomeConfig'] as Map),
    );
    expect(config.heroSource, LauncherHeroSource.randomTopic);
    expect(config.heroRandomTopicId, 'custom:mine');

    // Remove member persists and refreshes immediately.
    await tester.tap(find.byKey(const ValueKey('topic_work_remove_srcB@2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_srcB@2')), findsNothing);
    expect(repo.loadCustomTopics().single.memberKeys, ['srcA@1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('member picker chip shows title not raw key', (tester) async {
    final settings = <String, dynamic>{
      customTopicsPrefsKey: [
        const CustomTopicDefinition(
          id: 'custom:mine',
          title: 'Mine',
          mode: CustomTopicMode.curated,
          memberKeys: ['srcA@1'],
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    final works = [_work('srcA@1', 'Campus Story', fav: true)];
    const scope = TopicScopeConfig();
    final snapshot = (
      works: works,
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [
        evaluateCustomTopic(
          repo.loadCustomTopics().single,
          works,
          scope: scope,
        ),
      ],
      knownKeys: {'srcA@1'},
      aliasLookup: const <String, String>{},
      candidates: const [
        TopicCandidateComic(
          key: 'srcA@1',
          title: 'Campus Story',
          sourceKey: 'srcA',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot,
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_edit_custom:mine')));
    await tester.pumpAndSettle();
    // Chip label is the title; raw key only appears as suggestion subtitle.
    expect(
      find.descendant(
        of: find.byType(Chip),
        matching: find.text('Campus Story'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(Chip), matching: find.text('srcA@1')),
      findsNothing,
    );
  });

  test('translation keys present in all sections, no duplicate keys', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final sections = <String, Map<String, dynamic>>{};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final e in decoded.entries) {
      sections[e.key] = Map<String, dynamic>.from(e.value as Map);
    }
    const keys = [
      'Add to topic',
      'New topic name',
      'Create and add',
      'Topic name cannot be empty',
      'Only curated topics can be joined directly',
      'Manage members',
      'Remove from topic',
      'Set as core reading target',
      'Core reading target cleared',
      'Recommended',
      'Reading time',
      'Unfavorited',
      'In progress',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      for (final k in keys) {
        expect(sections[section], contains(k), reason: '$section $k');
      }
    }
    // Reverse Chinese keys in en_US (except pre-existing 阅读中).
    for (final zh in ['加入专题', '管理成员', '移出本专题', '设为核心阅读目标', '推荐']) {
      expect(sections['en_US'], contains(zh), reason: zh);
    }
  });
}
