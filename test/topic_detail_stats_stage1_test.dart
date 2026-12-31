import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _now = DateTime(2026, 12, 29, 12).millisecondsSinceEpoch;
const _day = 86400000;

TopicWorkItem _rich(int i) => TopicWorkItem(
  workKey: 'eh@$i',
  memberKeys: ['eh@$i'],
  title: 'A Very Long English Comic Title Number $i That Keeps Going And Going',
  cover: '',
  author: 'Alice',
  inFavorite: i.isEven,
  inHistory: true,
  hasProgress: true,
  totalReadSeconds: 3600 * (6 - i),
  lastReadAtMs: _now - i * _day,
  canonicalTags: const {'japanese', 'comedy', 'romance'},
  readProgress: TopicReadProgress.reading,
  addedAtMs: _now - 2 * _day,
  historyEp: 10 + i,
  chapterCount: 40,
  commentCount: i,
  ratedCount: 1,
  userRating: 4.5,
);

TopicWorkItem _unread(int i) => TopicWorkItem(
  workKey: '${i.isEven ? 'eh' : 'nh'}@$i',
  memberKeys: ['${i.isEven ? 'eh' : 'nh'}@$i'],
  title: 'Unread Work $i',
  cover: '',
  inFavorite: i < 2,
  canonicalTags: {
    'japanese',
    if (i < 4) 'comedy',
    if (i >= 2) 'romance',
    if (i == 5) 'school',
  },
  addedAtMs: _now - (i + 1) * _day,
);

TopicAlbum _album(List<TopicWorkItem> works) => TopicAlbum(
  id: 'auto:tag:japanese',
  title: 'Japanese',
  kind: TopicKind.tag,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
);

TopicSnapshot _snapshot(TopicAlbum album) => (
  works: album.works,
  autoAlbums: [album],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

TopicRepository _repo(TopicScopeConfig scope, {void Function()? onSave}) =>
    TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: onSave,
    );

TopicScopeConfig _scope({
  TopicAlbumStatsStyle style = TopicAlbumStatsStyle.auto,
  TopicAlbumStatsPerspective perspective = TopicAlbumStatsPerspective.auto,
  TopicAlbumGroupBy groupBy = TopicAlbumGroupBy.none,
  bool asSubtopics = false,
  TopicHubCardStyle subgroupStyle = TopicHubCardStyle.auto,
}) => TopicScopeConfig(
  albumAutoAdaptByTopic: false,
  albumShowStatsPanel: true,
  albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
  albumStatsStyle: style,
  albumStatsPerspective: perspective,
  albumWorkGroupBy: groupBy,
  albumGroupAsSubtopics: asSubtopics,
  albumSubgroupCardStyle: subgroupStyle,
);

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 360,
  double scaler = 1,
}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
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
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: _snapshot(album),
        initialAlbumId: album.id,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
}

void _clean(WidgetTester tester, {String? reason}) {
  expect(tester.takeException(), isNull, reason: reason);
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

  test('stats style/perspective json, fallback, resolve default', () {
    for (final s in TopicAlbumStatsStyle.values) {
      final c = TopicScopeConfig(albumStatsStyle: s);
      expect(TopicScopeConfig.fromJson(c.toJson()).albumStatsStyle, s);
    }
    for (final p in TopicAlbumStatsPerspective.values) {
      final c = TopicScopeConfig(albumStatsPerspective: p);
      expect(TopicScopeConfig.fromJson(c.toJson()).albumStatsPerspective, p);
      final o = TopicAlbumViewOverride(statsPerspective: p);
      expect(TopicAlbumViewOverride.fromJson(o.toJson())?.statsPerspective, p);
    }
    final bad = TopicScopeConfig.fromJson({
      'albumStatsStyle': 'nope',
      'albumStatsPerspective': 'nope',
      'albumViewById': {
        'custom:a': {'statsPerspective': 'nope', 'statsStyle': 'visualRanking'},
      },
    });
    expect(bad.albumStatsStyle, TopicAlbumStatsStyle.auto);
    expect(bad.albumStatsPerspective, TopicAlbumStatsPerspective.auto);
    expect(bad.albumViewById['custom:a']?.statsPerspective, isNull);
    expect(
      bad.albumViewById['custom:a']?.statsStyle,
      TopicAlbumStatsStyle.visualRanking,
    );
    final resolved = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(albumAutoAdaptByTopic: false),
      _album([_rich(0)]),
    );
    expect(resolved.statsStyle, TopicAlbumStatsStyle.textSummary);
    expect(resolved.statsPerspective, TopicAlbumStatsPerspective.auto);
  });

  test('adaptive stats perspective, overlap tags, added coverage', () {
    final rich = buildTopicAlbumAdaptiveStats(
      _album([for (var i = 0; i < 6; i++) _rich(i)]),
      nowMs: _now,
    );
    expect(rich.hasReadingSignals, isTrue);
    expect(
      rich.resolveEffectivePerspective(TopicAlbumStatsPerspective.auto),
      TopicAlbumStatsPerspective.works,
    );
    expect(
      rich.resolveEffectivePerspective(TopicAlbumStatsPerspective.tags),
      TopicAlbumStatsPerspective.tags,
    );

    final unreadAlbum = _album([for (var i = 0; i < 6; i++) _unread(i)]);
    final unread = buildTopicAlbumAdaptiveStats(unreadAlbum, nowMs: _now);
    expect(unread.hasReadingSignals, isFalse);
    expect(
      unread.resolveEffectivePerspective(TopicAlbumStatsPerspective.auto),
      TopicAlbumStatsPerspective.tags,
    );
    // Parent tag stripped; comedy+romance overlap on works 2,3.
    expect(unread.tagDistribution.map((t) => t.tag), [
      'comedy',
      'romance',
      'school',
    ]);
    expect(unread.tagDistribution.first.count, 4);
    expect(unread.tagDistribution.first.ratio, closeTo(4 / 6, 0.001));
    expect(unread.onlySelfTagCount, 0);
    expect(unread.sourceDistribution.length, 2);
    expect(unread.addedTimeCoverage, 1);
    expect(
      unread.addedTimeDistribution.map((b) => b.bucketId),
      contains('added:7d'),
    );

    final sparse = buildTopicAlbumAdaptiveStats(
      _album([
        _unread(0).copyWith(addedAtMs: null),
        _unread(1).copyWith(addedAtMs: null),
        _unread(2).copyWith(addedAtMs: null),
        _unread(3),
      ]),
      nowMs: _now,
    );
    expect(sparse.addedTimeCoverage, 0.25);
    final below = buildTopicAlbumAdaptiveStats(
      _album([
        for (var i = 0; i < 5; i++)
          _unread(i).copyWith(addedAtMs: i == 0 ? _now : null),
      ]),
      nowMs: _now,
    );
    expect(below.addedTimeCoverage, lessThan(0.25));
  });

  testWidgets('default text, visual/perspective switch write discipline', (
    tester,
  ) async {
    var saves = 0;
    final album = _album([for (var i = 0; i < 6; i++) _rich(i)]);
    await _pump(
      tester,
      repo: _repo(_scope(), onSave: () => saves++),
      album: album,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_text')),
      findsOneWidget,
    );
    expect(
      find.textContaining('A Very Long English Comic Title'),
      findsWidgets,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_text_work_eh@0')),
      findsOneWidget,
    );
    _clean(tester);

    // Same mode: zero writes.
    await tester.tap(find.byKey(const ValueKey('topic_album_stats_mode_text')));
    await tester.pumpAndSettle();
    expect(saves, 0);

    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_mode_visual')),
    );
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      find.byKey(const ValueKey('topic_album_stats_visual')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_visual_work_eh@0')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_scope_menu')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_scope_tags')),
    );
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(
      find.byKey(const ValueKey('topic_album_stats_overlap_note')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_visual_tag_tag:comedy')),
      findsOneWidget,
    );

    // Same perspective again: zero writes.
    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_scope_menu')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_scope_tags')),
    );
    await tester.pumpAndSettle();
    expect(saves, 2);
    await _drain(tester);
    _clean(tester);
  });

  testWidgets('unread adaptive tags and tag row opens subgroup', (
    tester,
  ) async {
    final album = _album([for (var i = 0; i < 6; i++) _unread(i)]);
    await _pump(tester, repo: _repo(_scope(asSubtopics: true)), album: album);
    expect(
      find.byKey(const ValueKey('topic_album_stats_text')),
      findsOneWidget,
    );
    expect(find.textContaining('In progress 0'), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_album_stats_overlap_note')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_tag_tag:comedy')),
      findsOneWidget,
    );
    expect(find.textContaining('Added:'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('topic_album_stats_tag_tag:comedy')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Japanese · comedy'), findsWidgets);
    await _drain(tester);
    _clean(tester);
  });

  testWidgets('list subgroup tune button does not overlap chevron', (
    tester,
  ) async {
    final album = _album([for (var i = 0; i < 6; i++) _unread(i)]);
    await _pump(
      tester,
      repo: _repo(
        _scope(
          groupBy: TopicAlbumGroupBy.tag,
          asSubtopics: true,
          subgroupStyle: TopicHubCardStyle.compactList,
        ),
      ),
      album: album,
    );
    final card = find.byKey(const ValueKey('topic_subgroup_card_tag:comedy'));
    expect(card, findsOneWidget);
    final btn = find.byKey(
      const ValueKey('topic_subgroup_card_style_btn_tag:comedy'),
    );
    expect(btn, findsOneWidget);
    final chevron = find.descendant(
      of: card,
      matching: find.byIcon(Icons.chevron_right),
    );
    expect(chevron, findsOneWidget);
    expect(tester.getRect(btn).overlaps(tester.getRect(chevron)), isFalse);
    _clean(tester);
  });

  testWidgets('text/visual x works/tags width matrix', (tester) async {
    for (final style in [
      TopicAlbumStatsStyle.textSummary,
      TopicAlbumStatsStyle.visualRanking,
    ]) {
      for (final perspective in [
        TopicAlbumStatsPerspective.works,
        TopicAlbumStatsPerspective.tags,
      ]) {
        for (final width in [200.0, 360.0, 600.0, 1100.0]) {
          for (final scaler in [1.0, 1.3]) {
            final album = _album([for (var i = 0; i < 6; i++) _rich(i)]);
            await _pump(
              tester,
              repo: _repo(_scope(style: style, perspective: perspective)),
              album: album,
              width: width,
              scaler: scaler,
            );
            _clean(tester, reason: '$style $perspective $width $scaler');
          }
        }
      }
    }
  });

  testWidgets('stats ranking rows right-align without 50/50 split', (
    tester,
  ) async {
    final rich = _album([for (var i = 0; i < 6; i++) _rich(i)]);
    await _pump(tester, repo: _repo(_scope()), album: rich, width: 360);
    final workRow = find.byKey(
      const ValueKey('topic_album_stats_text_work_eh@0'),
    );
    expect(workRow, findsOneWidget);
    final rowRect = tester.getRect(workRow);
    final workTexts = find.descendant(of: workRow, matching: find.byType(Text));
    expect(workTexts, findsWidgets);
    final rects = [
      for (var i = 0; i < workTexts.evaluate().length; i++)
        tester.getRect(workTexts.at(i)),
    ];
    final titleRect = rects.first;
    final durationRect = rects.last;
    expect(rowRect.right - durationRect.right, lessThanOrEqualTo(4));
    expect(titleRect.width, greaterThan(rowRect.width * 0.55));
    _clean(tester);

    final unread = _album([for (var i = 0; i < 6; i++) _unread(i)]);
    await _pump(tester, repo: _repo(_scope()), album: unread, width: 360);
    final tagRow = find.byKey(
      const ValueKey('topic_album_stats_tag_tag:comedy'),
    );
    expect(tagRow, findsOneWidget);
    final tagRowRect = tester.getRect(tagRow);
    final tagTexts = find.descendant(of: tagRow, matching: find.byType(Text));
    final tagRects = [
      for (var i = 0; i < tagTexts.evaluate().length; i++)
        tester.getRect(tagTexts.at(i)),
    ];
    expect(tagRowRect.right - tagRects.last.right, lessThanOrEqualTo(4));
    _clean(tester);
  });

  test('translation keys exactly three sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'Text summary',
      'Visual cards',
      'Stats perspective',
      'By comic',
      'By tag & attribute',
      'Multi-tag counts may overlap',
      'Text',
      'Visual',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
