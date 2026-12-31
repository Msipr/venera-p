import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicSourceEntry _entry({
  required String title,
  String? metaTitle,
  String id = '123',
}) => TopicSourceEntry(
  sourceKey: 'ex',
  comicId: id,
  inFavorite: true,
  title: title,
  meta: ComicMetaRecord(
    sourceKey: 'ex',
    comicId: id,
    title: metaTitle,
    tags: const {
      'female': ['校园', '搞笑'],
    },
    sourceTier: kTierDetail,
  ).normalized(nowMs: 1000),
);

TopicAlbum _album(String id, List<TopicWorkItem> works) =>
    TopicAlbum(id: id, title: id, kind: TopicKind.tag, works: works);

TopicWorkItem _work(String id, String cover) => TopicWorkItem(
  workKey: 's@$id',
  memberKeys: ['s@$id'],
  title: 'Work $id',
  cover: cover,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('placeholder title matrix', () {
    expect(isPlaceholderComicTitle(null), isTrue);
    expect(isPlaceholderComicTitle('  '), isTrue);
    expect(isPlaceholderComicTitle('123', comicId: '123'), isTrue);
    expect(
      isPlaceholderComicTitle('ex@123', comicId: '123', sourceKey: 'ex'),
      isTrue,
    );
    expect(isPlaceholderComicTitle('http://x.test/g/1'), isTrue);
    expect(isPlaceholderComicTitle('HTTPS://x.test/g/1'), isTrue);
    expect(
      isPlaceholderComicTitle('Real Title', comicId: '123', sourceKey: 'ex'),
      isFalse,
    );
  });

  test('topic aggregate replaces placeholder but preserves renamed title', () {
    final repaired = buildTopicWorks([
      _entry(title: 'https://exhentai.org/g/123/', metaTitle: '真实书名'),
    ], scope: const TopicScopeConfig());
    expect(repaired.single.title, '真实书名');

    final renamed = buildTopicWorks([
      _entry(title: '我的改名', metaTitle: '真实书名'),
    ], scope: const TopicScopeConfig());
    expect(renamed.single.title, '我的改名');
  });

  testWidgets('hero and recent use meta title when placement off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    History hist(String id, String title) => History.fromMap({
      'type': ComicType.local.value,
      'time': 1700000000000,
      'title': title,
      'subtitle': '',
      'cover': '',
      'ep': 1,
      'page': 1,
      'id': id,
      'readEpisode': <String>[],
      'max_page': 10,
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 600,
              child: LauncherHomePage.coreReadingForTesting(
                config: const LauncherHomeConfig(
                  showTopicsShelf: false,
                  heroMetaPlacement: HeroMetaPlacement.off,
                ),
                lastHistory: hist('1', 'https://exhentai.org/g/1/'),
                recentHistories: [hist('2', '2')],
                metaByKey: const {
                  'local@1': ComicMetaRecord(
                    sourceKey: 'local',
                    comicId: '1',
                    title: 'Hero Real',
                  ),
                  'local@2': ComicMetaRecord(
                    sourceKey: 'local',
                    comicId: '2',
                    title: 'Recent Real',
                  ),
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Hero Real'), findsWidgets);
    expect(find.text('Recent Real'), findsWidgets);
    expect(find.textContaining('exhentai'), findsNothing);
  });

  test('preview covers greedy deep scan, reserved and fallback', () {
    final shared = [
      _work('1', 'a'),
      _work('2', 'b'),
      _work('3', 'c'),
      _work('4', 'd'),
    ];
    final first = _album('first', shared);
    final secondWorks = [...shared, _work('5', 'e'), _work('6', 'f')];
    final second = _album('second', secondWorks);
    final before = second.works.map((w) => w.workKey).toList();
    final map = topicAlbumPreviewCovers([first, second]);
    expect(map['first']!.map((e) => e.cover), ['a', 'b', 'c', 'd']);
    expect(map['second']!.map((e) => e.cover), ['e', 'f', 'a', 'b']);
    expect(second.works.map((w) => w.workKey), before);

    final reserved = topicAlbumPreviewCovers(
      [second],
      max: 2,
      reservedCovers: {'a', 'b'},
    );
    expect(reserved['second']!.map((e) => e.cover), ['c', 'd']);

    final fallback = topicAlbumPreviewCovers([
      _album('x', [_work('1', 'a'), _work('2', 'b')]),
      _album('y', [_work('1', 'a'), _work('2', 'b')]),
    ]);
    expect(fallback['y']!.map((e) => e.cover), ['a', 'b']);
    expect(
      topicAlbumPreviewCovers([_album('empty', const [])])['empty'],
      isEmpty,
    );
  });

  test('tagMatchAll serialization, old default and AND evaluation', () {
    const old = CustomTopicDefinition(
      id: 'old',
      title: 'Old',
      mode: CustomTopicMode.rule,
      includeTags: ['校园', '搞笑'],
    );
    expect(old.tagMatchAll, isFalse);
    expect(
      CustomTopicDefinition.fromJson({
        'id': 'old',
        'title': 'Old',
        'mode': 'rule',
        'includeTags': ['校园'],
      })!.tagMatchAll,
      isFalse,
    );
    final andDef = old.copyWith(tagMatchAll: true);
    final restored = CustomTopicDefinition.fromJson(
      jsonDecode(jsonEncode(andDef.toJson())),
    )!;
    expect(restored.tagMatchAll, isTrue);
    final imported = importTopicsEnvelopeJson(
      exportTopicsEnvelopeJson(topics: [andDef]),
    );
    expect(imported.topics.single.tagMatchAll, isTrue);

    final works = [
      const TopicWorkItem(
        workKey: 's@1',
        memberKeys: ['s@1'],
        canonicalTags: {'校园', '搞笑'},
      ),
      const TopicWorkItem(
        workKey: 's@2',
        memberKeys: ['s@2'],
        canonicalTags: {'校园'},
      ),
    ];
    expect(evaluateCustomTopic(old, works).works, hasLength(2));
    expect(evaluateCustomTopic(andDef, works).works.single.workKey, 's@1');
  });

  testWidgets('picker auto title updates, manual edit wins, merge AND', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    final works = [
      const TopicWorkItem(
        workKey: 's@1',
        memberKeys: ['s@1'],
        title: 'One',
        canonicalTags: {'校园'},
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: (
            works: works,
            autoAlbums: const [],
            smartAlbums: const <TopicAlbum>[],
            customAlbums: const [],
            knownKeys: {'s@1'},
            aliasLookup: const {},
            candidates: const [],
          ),
          tagLibraryOverride: const [
            TopicTagLibraryEntry(canonicalName: '校园', workCount: 3),
            TopicTagLibraryEntry(canonicalName: '搞笑', workCount: 2),
            TopicTagLibraryEntry(canonicalName: '日常', workCount: 1),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_tag_library_button')));
    await tester.pumpAndSettle();

    String titleText() => tester
        .widget<TextField>(find.byKey(const ValueKey('tag_library_title')))
        .controller!
        .text;

    await tester.tap(find.byKey(const ValueKey('tag_library_校园')));
    await tester.pumpAndSettle();
    expect(titleText(), '校园');
    await tester.tap(find.byKey(const ValueKey('tag_library_搞笑')));
    await tester.pumpAndSettle();
    expect(titleText(), '校园 + 搞笑');
    await tester.tap(find.byKey(const ValueKey('tag_library_日常')));
    await tester.pumpAndSettle();
    expect(titleText(), '校园 + 搞笑 + 日常');

    await tester.enterText(
      find.byKey(const ValueKey('tag_library_title')),
      '手动标题',
    );
    await tester.tap(find.byKey(const ValueKey('tag_library_日常')));
    await tester.pumpAndSettle();
    expect(titleText(), '手动标题');

    await tester.tap(find.byKey(const ValueKey('tag_library_create_merge')));
    await tester.pumpAndSettle();
    final topic = repo.loadCustomTopics().single;
    expect(topic.title, '手动标题');
    expect(topic.includeTags, ['校园', '搞笑']);
    expect(topic.tagMatchAll, isTrue);
  });

  test('translation keys present once per section', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Match all (AND)',
      'Match any (OR)',
      'Match all selected tags (AND)',
    ]) {
      for (final section in decoded.values) {
        expect((section as Map).containsKey(key), isTrue);
      }
      expect(RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length, 3);
    }
  });
}
