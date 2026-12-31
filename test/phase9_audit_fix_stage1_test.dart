import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _dict = {
  'japanese': '日本漫画',
  'comedy': '搞笑',
  'romance': '爱情',
  'school': '校园',
};

TopicWorkItem _w(
  int i, {
  Set<String> tags = const {'japanese', 'comedy'},
  int seconds = 0,
  bool fav = false,
}) => TopicWorkItem(
  workKey: 'eh@$i',
  memberKeys: ['eh@$i'],
  title: 'Work $i',
  cover: '',
  author: 'Alice',
  inFavorite: fav,
  hasProgress: seconds > 0,
  totalReadSeconds: seconds,
  canonicalTags: tags,
  readProgress: seconds > 0
      ? TopicReadProgress.reading
      : TopicReadProgress.unread,
);

TopicAlbum _album(
  String id,
  String title,
  List<TopicWorkItem> works, {
  TopicKind kind = TopicKind.tag,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
);

TopicAlbum _parent() => _album('auto:tag:japanese', 'Japanese', [
  _w(1, tags: {'japanese', 'comedy', 'romance'}, seconds: 600),
  _w(2, tags: {'japanese', 'comedy'}, seconds: 600),
  _w(3, tags: {'japanese', 'romance'}),
  _w(4, tags: {'japanese', 'school'}),
  _w(5, tags: {'japanese'}),
  _w(6, tags: {'japanese', 'school', 'romance'}),
  _w(7, tags: {'japanese', 'school'}),
]);

TopicSnapshot _snap(List<TopicAlbum> albums, [List<TopicWorkItem>? works]) => (
  works: works ?? [for (final a in albums) ...a.works],
  autoAlbums: albums,
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

class _MutableRepo extends TopicRepository {
  _MutableRepo(TopicScopeConfig scope, this.snapshot)
    : super(settings: {topicScopeConfigPrefsKey: scope.toJson()});
  TopicSnapshot snapshot;
  @override
  TopicSnapshot loadTopicSnapshot({TopicScopeConfig? scopeOverride}) =>
      snapshot;
}

TopicRepository _repo(TopicScopeConfig scope) =>
    TopicRepository(settings: {topicScopeConfigPrefsKey: scope.toJson()});

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  String? albumId,
  Listenable? timeline,
  double width = 360,
}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: TopicHubPage(
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: snapshot,
        initialAlbumId: albumId,
        onOpenComic: (_) {},
        tagTranslationOverrides: _dict,
        timelineListenable: timeline,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void _clean(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final blur =
      'Backdrop'
      'Filter';
  expect(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == blur),
    findsNothing,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('P2-6 canonicalId + P3-9 capStyleMap', () {
    final groups = groupTopicAlbumWorks(
      _parent().works,
      TopicAlbumGroupBy.tag,
      nowMs: 0,
      parentAlbum: _parent(),
      tagDictionary: _dict,
      translateTags: true,
    );
    final comedy = groups.firstWhere((g) => g.id == 'tag:搞笑');
    expect(comedy.canonicalId, 'tag:comedy');
    final untranslated = groupTopicAlbumWorks(
      _parent().works,
      TopicAlbumGroupBy.tag,
      nowMs: 0,
      parentAlbum: _parent(),
      tagDictionary: _dict,
      translateTags: false,
    );
    expect(
      untranslated.firstWhere((g) => g.id == 'tag:comedy').canonicalId,
      'tag:comedy',
    );
    final big = {for (var i = 0; i < 250; i++) 'k$i': TopicHubCardStyle.grid};
    expect(capStyleMap(big).length, 200);
    expect(capStyleMap(big).keys.first, 'k50');
    final scope = TopicScopeConfig(
      albumSubgroupCardStyleByKey: big,
      albumInlineGroupWorkStyleByKey: big,
    ).copyWith();
    expect(scope.albumSubgroupCardStyleByKey.length, 200);
    expect(scope.albumInlineGroupWorkStyleByKey.length, 200);
    final restored = TopicScopeConfig.fromJson({
      'albumSubgroupCardStyleByKey': {
        for (var i = 0; i < 250; i++) 'k$i': 'grid',
      },
    });
    expect(restored.albumSubgroupCardStyleByKey.length, 200);
    expect((scope.toJson()['albumSubgroupCardStyleByKey'] as Map).length, 200);
  });

  testWidgets('P2-1 flat and inactive-smart hub sort takes effect', (
    tester,
  ) async {
    final albums = [
      _album('auto:tag:a', 'Alpha', [_w(1, seconds: 10000)]),
      _album('auto:tag:b', 'Beta', [for (var i = 0; i < 5; i++) _w(10 + i)]),
      _album('auto:tag:c', 'Gamma', [
        for (var i = 0; i < 3; i++) _w(20 + i, seconds: 2000),
      ]),
    ];
    double dy(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('topic_album_$id'))).dy;
    for (final mode in [
      TopicHubGroupingMode.none,
      TopicHubGroupingMode.smart,
    ]) {
      await _pump(
        tester,
        repo: _repo(TopicScopeConfig(hubGroupingMode: mode)),
        snapshot: _snap(albums),
      );
      await _tapKey(tester, 'topic_nav_tag');
      await _tapKey(tester, 'topic_hub_album_sort');
      await _tapKey(tester, 'topic_hub_sort_workCount');
      expect(dy('auto:tag:b') < dy('auto:tag:c'), isTrue, reason: '$mode');
      expect(dy('auto:tag:c') < dy('auto:tag:a'), isTrue, reason: '$mode');
      await _tapKey(tester, 'topic_hub_album_sort');
      await _tapKey(tester, 'topic_hub_sort_readingTime');
      expect(dy('auto:tag:a') < dy('auto:tag:c'), isTrue, reason: '$mode');
      _clean(tester);
    }
  });

  testWidgets('P2-2 subgroup page refreshes member works', (tester) async {
    final parent = _parent();
    final repo = _MutableRepo(
      const TopicScopeConfig(
        albumAutoAdaptByTopic: false,
        albumWorkGroupBy: TopicAlbumGroupBy.tag,
        albumGroupAsSubtopics: true,
        albumTagGroupMultiAssign: true,
      ),
      _snap([parent]),
    );
    final timeline = ValueNotifier<int>(0);
    await _pump(
      tester,
      repo: repo,
      snapshot: _snap([parent]),
      albumId: parent.id,
      timeline: timeline,
    );
    await _tapKey(tester, 'topic_subgroup_card_tag:搞笑');
    expect(find.textContaining('搞笑'), findsWidgets);
    // Mutate repository works, then trigger a refresh.
    final updated = [
      for (final w in parent.works)
        w.workKey == 'eh@1'
            ? _w(1, tags: w.canonicalTags, seconds: 7200, fav: true)
            : w,
    ];
    repo.snapshot = _snap([parent], updated);
    timeline.value++;
    await tester.pumpAndSettle();
    expect(find.textContaining('2 小时'), findsWidgets);
    _clean(tester);
  });

  testWidgets('P2-3/P3-5 stats perspective visibility and empty hints', (
    tester,
  ) async {
    final unread = _album('auto:tag:japanese', 'Japanese', [_w(1), _w(2)]);
    for (final style in [
      TopicAlbumStatsStyle.kpiGrid,
      TopicAlbumStatsStyle.compactBar,
    ]) {
      await _pump(
        tester,
        repo: _repo(
          TopicScopeConfig(
            albumAutoAdaptByTopic: false,
            albumShowStatsPanel: true,
            albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
            albumStatsStyle: style,
          ),
        ),
        snapshot: _snap([unread]),
        albumId: unread.id,
      );
      expect(
        find.byKey(const ValueKey('topic_album_stats_scope_menu')),
        findsNothing,
        reason: '$style',
      );
    }
    await _pump(
      tester,
      repo: _repo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumShowStatsPanel: true,
          albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
          albumStatsStyle: TopicAlbumStatsStyle.textSummary,
          albumStatsPerspective: TopicAlbumStatsPerspective.works,
        ),
      ),
      snapshot: _snap([unread]),
      albumId: unread.id,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_scope_menu')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_empty_hint')),
      findsOneWidget,
    );
    final noTags = _album('auto:tag:japanese', 'Japanese', [
      _w(1, tags: {'japanese'}),
    ]);
    await _pump(
      tester,
      repo: _repo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumShowStatsPanel: true,
          albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
          albumStatsStyle: TopicAlbumStatsStyle.visualRanking,
          albumStatsPerspective: TopicAlbumStatsPerspective.tags,
        ),
      ),
      snapshot: _snap([noTags]),
      albumId: noTags.id,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_empty_hint')),
      findsOneWidget,
    );
    _clean(tester);
  });

  testWidgets('P2-4 count-1 stats tag row opens subgroup', (tester) async {
    final album = _album('auto:tag:japanese', 'Japanese', [
      _w(1, tags: {'japanese', 'comedy'}),
      _w(2, tags: {'japanese', 'comedy'}),
      _w(3, tags: {'japanese', 'school'}),
    ]);
    await _pump(
      tester,
      repo: _repo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumShowStatsPanel: true,
          albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
          albumStatsStyle: TopicAlbumStatsStyle.textSummary,
          albumStatsPerspective: TopicAlbumStatsPerspective.tags,
          albumWorkGroupBy: TopicAlbumGroupBy.tag,
          albumGroupAsSubtopics: false,
        ),
      ),
      snapshot: _snap([album]),
      albumId: album.id,
    );
    await _tapKey(tester, 'topic_album_stats_tag_tag:校园');
    expect(find.textContaining('校园'), findsWidgets);
    expect(find.text('Work 3'), findsWidgets);
    _clean(tester);
  });

  testWidgets('P2-5/P2-6 style survives translation toggle and stale scope', (
    tester,
  ) async {
    final parent = _parent();
    final repo = _MutableRepo(
      const TopicScopeConfig(
        albumAutoAdaptByTopic: false,
        albumWorkGroupBy: TopicAlbumGroupBy.tag,
        albumGroupAsSubtopics: true,
        albumTagGroupMultiAssign: true,
      ),
      _snap([parent]),
    );
    await _pump(
      tester,
      repo: repo,
      snapshot: _snap([parent]),
      albumId: parent.id,
    );
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:搞笑');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_verticalSliceStrip');
    final key = topicAlbumSubgroupStyleKey(
      parent.id,
      TopicAlbumGroupBy.tag,
      'tag:comedy',
    );
    expect(
      repo.loadScope().albumSubgroupCardStyleByKey[key],
      TopicHubCardStyle.verticalSliceStrip,
    );
    // External write (other pane), then a stats-style save from
    // this page must not clobber it.
    repo.saveScope(
      repo.loadScope().copyWith(
        albumSubgroupStyleTrigger: TopicSubgroupStyleTrigger.longPressOnly,
      ),
    );
    await _tapKey(tester, 'topic_subgroup_card_tag:搞笑');
    // Back to parent; scope reloaded on return.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      repo.loadScope().albumSubgroupCardStyleByKey[key],
      TopicHubCardStyle.verticalSliceStrip,
    );
    expect(
      repo.loadScope().albumSubgroupStyleTrigger,
      TopicSubgroupStyleTrigger.longPressOnly,
    );
    _clean(tester);
  });

  testWidgets('P3-1 merged member long-press, P3-2/3/4 layout hints', (
    tester,
  ) async {
    // P3-1: merged small-topic member long-press opens actions.
    TopicAlbum author(String id, int n, int secs) => _album(
      id,
      'Topic $id',
      [for (var i = 0; i < n; i++) _w(id.hashCode + i, seconds: secs)],
      kind: TopicKind.author,
    );
    final many = [
      for (var i = 0; i < 6; i++) author('feat$i', 10, 2000),
      author('big25', 25, 0),
      for (var i = 0; i < 5; i++) author('std$i', 5, 1000),
      for (var i = 0; i < 4; i++) author('small$i', 2, 1800),
      for (var i = 0; i < 10; i++) author('tail$i', 1, 0),
    ];
    await _pump(
      tester,
      repo: _repo(const TopicScopeConfig()),
      snapshot: _snap(many),
    );
    await _tapKey(tester, 'topic_nav_author');
    final member = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('topic_merged_member_');
    });
    for (var i = 0; i < 30 && member.evaluate().isEmpty; i++) {
      await tester.drag(
        find.byKey(const ValueKey('topic_grouped_list')),
        const Offset(0, -700),
      );
      await tester.pumpAndSettle();
    }
    expect(member, findsWidgets);
    await tester.ensureVisible(member.first);
    await tester.pumpAndSettle();
    await tester.longPress(member.first);
    await tester.pumpAndSettle();
    expect(find.text('Pin'), findsWidgets);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // P3-4 geometry: bannerStrip subgroup title vs tune button.
    final parent = _parent();
    await _pump(
      tester,
      repo: _repo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkGroupBy: TopicAlbumGroupBy.tag,
          albumGroupAsSubtopics: true,
          albumTagGroupMultiAssign: true,
          albumSubgroupCardStyle: TopicHubCardStyle.bannerStrip,
        ),
      ),
      snapshot: _snap([parent]),
      albumId: parent.id,
    );
    final btn = find.byKey(
      const ValueKey('topic_subgroup_card_style_btn_tag:搞笑'),
    );
    expect(btn, findsOneWidget);
    final card = find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑'));
    expect(tester.getRect(btn).right <= tester.getRect(card).right, isTrue);
    _clean(tester);
  });

  test('translation keys three sections', () {
    final text = File('assets/translation.json').readAsStringSync();
    for (final k in [
      'No reading history in this topic yet',
      'No subtags or extra attributes yet',
      'Only applies to Grid and Overlay poster styles',
    ]) {
      expect('"$k":'.allMatches(text).length, 3, reason: k);
    }
  });
}
