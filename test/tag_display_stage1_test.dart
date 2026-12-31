import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _dict = {'schoolgirl uniform': '水手服', 'campus': '校园'};

TopicWorkItem _work(
  String key, {
  Set<String> tags = const {'schoolgirl uniform', 'campus'},
  bool favorite = false,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  author: 'Alice',
  inFavorite: favorite,
  favoriteGroups: favorite ? const ['network:eh:0'] : const [],
  canonicalTags: tags,
);

TopicAlbum _album(String id, String title, TopicKind kind) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: [_work('s@1'), _work('s@2')],
  favoriteCount: 0,
  totalReadSeconds: 3600,
);

TopicSnapshot _snapshot() {
  final tag = _album(
    'auto:tag:schoolgirl uniform',
    'schoolgirl uniform',
    TopicKind.tag,
  );
  final author = _album('auto:author:campus', 'campus', TopicKind.author);
  final custom = _album('custom:campus', 'campus', TopicKind.custom);
  return (
    works: tag.works,
    autoAlbums: [tag, author],
    smartAlbums: const [],
    customAlbums: [custom],
    knownKeys: {'s@1', 's@2'},
    aliasLookup: const {},
    candidates: const [],
  );
}

Future<TopicRepository> _pump(
  WidgetTester tester, {
  TopicScopeConfig? scope,
  TopicSnapshot? snapshot,
  String? initialAlbumId,
}) async {
  tester.view.physicalSize = const Size(1100, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = TopicRepository(
    settings: {if (scope != null) topicScopeConfigPrefsKey: scope.toJson()},
    onSave: () {},
  );
  await tester.pumpWidget(
    MaterialApp(
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: snapshot ?? _snapshot(),
        initialAlbumId: initialAlbumId,
        tagTranslationOverrides: _dict,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config default/roundtrip and pure display translation', () {
    expect(const TopicScopeConfig().showTranslatedTags, isTrue);
    expect(TopicScopeConfig.fromJson({}).showTranslatedTags, isTrue);
    const off = TopicScopeConfig(showTranslatedTags: false);
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(off.toJson())),
    );
    expect(restored.showTranslatedTags, isFalse);
    expect(off.copyWith(showTranslatedTags: true).showTranslatedTags, isTrue);

    String tr(String raw, {bool enabled = true, Map<String, String>? d}) =>
        translateTopicTagForDisplay(
          raw,
          enabled: enabled,
          dictionary: d ?? _dict,
        );
    expect(tr('schoolgirl uniform'), '水手服');
    expect(tr('Campus'), '校园');
    expect(tr('SomeAuthor'), 'SomeAuthor');
    expect(tr('female:campus'), 'female:campus');
    expect(tr('campus', enabled: false), 'campus');
    expect(tr('campus', d: const {}), 'campus');
    expect(translateTopicTagForDisplay('campus', enabled: true), 'campus');
  });

  test('kind-scoped display only: tag yes, author/custom no', () {
    final tag = _album(
      'auto:tag:schoolgirl uniform',
      'schoolgirl uniform',
      TopicKind.tag,
    );
    final author = _album('auto:author:campus', 'campus', TopicKind.author);
    final custom = _album('custom:campus', 'campus', TopicKind.custom);
    expect(
      localizedTopicAlbumTitle(tag, translateTag: true, tagDictionary: _dict),
      '水手服',
    );
    expect(
      localizedTopicAlbumTitle(
        author,
        translateTag: true,
        tagDictionary: _dict,
      ),
      'campus',
    );
    expect(
      localizedTopicAlbumTitle(
        custom,
        translateTag: true,
        tagDictionary: _dict,
      ),
      'campus',
    );
    expect(tag.id, 'auto:tag:schoolgirl uniform');
    expect(tag.works.first.canonicalTags, {'schoolgirl uniform', 'campus'});
    final subtitle = formatTopicAlbumSubtitle(
      tag,
      translateTag: true,
      tagDictionary: _dict,
    );
    expect(subtitle, contains('校园'));
    expect(subtitle, isNot(contains('campus')));
  });

  testWidgets('hub shows translated tag, scope toggle restores raw', (
    tester,
  ) async {
    final repo = await _pump(tester);
    await tester.tap(find.text('Tag topics'));
    await tester.pumpAndSettle();
    expect(find.text('水手服'), findsWidgets);
    expect(find.text('schoolgirl uniform'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('topic_scope_button')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(
      const ValueKey('topic_scope_show_translated_tags'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_scope_save')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().showTranslatedTags, isFalse);
    expect(find.text('schoolgirl uniform'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail title and stats topTags translated', (tester) async {
    await _pump(
      tester,
      scope: const TopicScopeConfig(
        albumShowStatsPanel: true,
        albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
      ),
      initialAlbumId: 'auto:tag:schoolgirl uniform',
    );
    expect(find.text('水手服'), findsWidgets);
    expect(find.text('校园'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bidirectional search by translation and raw tag', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
    await tester.pumpAndSettle();
    for (final q in ['水手服', 'schoolgirl uniform']) {
      await tester.enterText(
        find.byKey(const ValueKey('topic_search_field')),
        q,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('topic_search_album_auto:tag:schoolgirl uniform'),
        ),
        findsOneWidget,
        reason: q,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('editor chip shows translation, saved rule stays raw', (
    tester,
  ) async {
    final repo = await _pump(tester);
    final direct = find.byKey(const ValueKey('topic_new_button'));
    if (direct.evaluate().isNotEmpty) {
      await tester.tap(direct);
    } else {
      await tester.tap(find.byKey(const ValueKey('topic_import_export_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_new_button')));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('custom_topic_tags')));
    await tester.enterText(
      find.byKey(const ValueKey('custom_topic_tags')),
      'schoolgirl uniform',
    );
    await tester.pumpAndSettle();
    // Suggestion chip carries translated (raw) display.
    expect(find.textContaining('水手服 (schoolgirl uniform)'), findsWidgets);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('水手服 (schoolgirl uniform)'), findsWidgets);
    final preview = tester
        .widget<Text>(find.byKey(const ValueKey('custom_topic_preview_count')))
        .data!;
    expect(preview, 'Matching works: 2');
    await tester.ensureVisible(find.byKey(const ValueKey('custom_topic_save')));
    await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
    await tester.pumpAndSettle();
    expect(repo.loadCustomTopics().single.includeTags, ['schoolgirl uniform']);
    expect(tester.takeException(), isNull);
  });

  test('network favorite entry hits favorited filter', () {
    final works = buildTopicWorks([
      const TopicSourceEntry(
        sourceKey: 'eh',
        comicId: '1',
        inFavorite: true,
        favoriteGroups: ['network:eh:0'],
        favoriteTags: ['campus'],
        title: 'Net fav',
      ),
      const TopicSourceEntry(
        sourceKey: 'eh',
        comicId: '2',
        inHistory: true,
        favoriteTags: ['campus'],
        title: 'History only',
      ),
    ], scope: const TopicScopeConfig());
    final fav = filterTopicAlbumWorks(works, TopicAlbumWorkFilter.favorited);
    expect(fav.length, 1);
    expect(fav.single.inFavorite, isTrue);
    expect(fav.single.favoriteGroups, contains('network:eh:0'));
  });

  testWidgets('favorited empty state shows snapshot hint + badge path', (
    tester,
  ) async {
    final album = TopicAlbum(
      id: 'auto:tag:campus',
      title: 'campus',
      kind: TopicKind.tag,
      works: [_work('s@9')],
    );
    await _pump(
      tester,
      snapshot: (
        works: album.works,
        autoAlbums: [album],
        smartAlbums: const [],
        customAlbums: const [],
        knownKeys: {'s@9'},
        aliasLookup: const {},
        candidates: const [],
      ),
      initialAlbumId: 'auto:tag:campus',
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_favorited')),
    );
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byKey(const ValueKey('topic_album_filter_favorited'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_fav_snapshot_hint')),
      findsOneWidget,
    );
    expect(
      find.text('Network favorites only include pages you have opened'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('network favorite work shows Favorited badge in detail', (
    tester,
  ) async {
    final album = TopicAlbum(
      id: 'auto:tag:campus',
      title: 'campus',
      kind: TopicKind.tag,
      works: [_work('s@9', favorite: true)],
      favoriteCount: 1,
    );
    await _pump(
      tester,
      snapshot: (
        works: album.works,
        autoAlbums: [album],
        smartAlbums: const [],
        customAlbums: const [],
        knownKeys: {'s@9'},
        aliasLookup: const {},
        candidates: const [],
      ),
      initialAlbumId: 'auto:tag:campus',
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_favorited')),
    );
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byKey(const ValueKey('topic_album_filter_favorited'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.text('Favorited'), findsWidgets);
    expect(
      find.byKey(const ValueKey('topic_album_fav_snapshot_hint')),
      findsNothing,
    );
  });

  testWidgets('search translation does not match author title', (tester) async {
    TopicAlbum album(String id, TopicKind kind) => TopicAlbum(
      id: id,
      title: 'campus',
      kind: kind,
      works: [
        _work('s@1', tags: const {'other'}),
      ],
    );
    final tag = album('auto:tag:campus', TopicKind.tag);
    final author = album('auto:author:campus', TopicKind.author);
    await _pump(
      tester,
      snapshot: (
        works: tag.works,
        autoAlbums: [tag, author],
        smartAlbums: const [],
        customAlbums: const [],
        knownKeys: {'s@1'},
        aliasLookup: const {},
        candidates: const [],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      '校园',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_search_album_auto:tag:campus')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_search_album_auto:author:campus')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  test('built-in dictionary cache identical and first table wins', () {
    final first = {'campus': '校园', 'a': '甲'};
    final second = {'campus': '不应胜出', 'b': '乙'};
    final merged1 = mergeBuiltInTagTablesForDisplay([first, second]);
    final merged2 = mergeBuiltInTagTablesForDisplay([first, second]);
    expect(identical(merged1, merged2), isTrue);
    expect(merged1['campus'], '校园');
    expect(merged1['b'], '乙');
    // Length change refreshes the cache.
    first['c'] = '丙';
    final merged3 = mergeBuiltInTagTablesForDisplay([first, second]);
    expect(identical(merged1, merged3), isFalse);
    expect(merged3['c'], '丙');
  });

  test('translation keys once per section', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Show translated tags',
      'Translate built-in source tags for display only',
      'Network favorites only include pages you have opened',
      'Enable network favorite snapshots in topic scope',
    ]) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[section] as Map).containsKey(key),
          isTrue,
          reason: '$section $key',
        );
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
