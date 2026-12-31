import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  int i, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int? lastReadAtMs,
}) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i With A Long Title',
  cover: 'cover$i.jpg',
  author: 'Alice',
  inFavorite: i.isEven,
  inHistory: true,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: progress == TopicReadProgress.unread ? 0 : 3600 + i * 60,
  lastReadAtMs:
      lastReadAtMs ??
      DateTime.now().subtract(Duration(days: i % 10)).millisecondsSinceEpoch,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: i % 3,
  historyEp: 5,
  chapterCount: 12,
  commentCount: i % 2,
  ratedCount: 1,
  userRating: 4.5,
);

TopicAlbum _album(String id, TopicKind kind, List<TopicWorkItem> works) =>
    TopicAlbum(
      id: id,
      title: id,
      kind: kind,
      works: works,
      favoriteCount: works.where((w) => w.inFavorite).length,
      inProgressCount: works.where((w) => w.hasProgress).length,
      totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
    );

List<TopicWorkItem> _works(int n) => [
  for (var i = 0; i < n; i++)
    _work(
      i,
      progress: switch (i % 3) {
        0 => TopicReadProgress.reading,
        1 => TopicReadProgress.finished,
        _ => TopicReadProgress.unread,
      },
    ),
];

TopicSnapshot _snapshot(List<TopicAlbum> albums) => (
  works: [for (final a in albums) ...a.works],
  autoAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.tag || a.kind == TopicKind.author) a,
  ],
  smartAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.smart) a,
  ],
  customAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.custom) a,
  ],
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

TopicRepository _repo(TopicScopeConfig scope, {void Function()? onSave}) =>
    TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: onSave ?? () {},
    );

Future<void> _pumpAlbum(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 800,
  double scaler = 1,
  void Function(String)? onOpen,
  bool fast = false,
}) async {
  tester.view.physicalSize = Size(width, fast ? 900 : 1600);
  tester.view.devicePixelRatio = 1;
  if (fast) {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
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
        initialSnapshot: _snapshot([album]),
        initialAlbumId: album.id,
        onOpenComic: (key) => onOpen?.call(key),
      ),
    ),
  );
  if (fast) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  } else {
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('header/stats enums json, unknown fallback, auto mapping', () {
    for (final h in TopicAlbumHeaderStyle.values) {
      final c = TopicScopeConfig(albumHeaderStyle: h);
      expect(TopicScopeConfig.fromJson(c.toJson()).albumHeaderStyle, h);
    }
    for (final s in TopicAlbumStatsStyle.values) {
      final c = TopicScopeConfig(albumStatsStyle: s);
      expect(TopicScopeConfig.fromJson(c.toJson()).albumStatsStyle, s);
    }
    final bad = TopicScopeConfig.fromJson({
      'albumHeaderStyle': 'nope',
      'albumStatsStyle': 'nope',
      'albumViewById': {
        'custom:a': {'headerStyle': 'nope', 'statsStyle': 'kpiGrid'},
      },
    });
    expect(bad.albumHeaderStyle, TopicAlbumHeaderStyle.auto);
    expect(bad.albumStatsStyle, TopicAlbumStatsStyle.auto);
    expect(bad.albumViewById['custom:a']?.headerStyle, isNull);
    expect(
      bad.albumViewById['custom:a']?.statsStyle,
      TopicAlbumStatsStyle.kpiGrid,
    );

    TopicAlbum album(String id, TopicKind kind, [int n = 3]) =>
        _album(id, kind, _works(n));
    const scope = TopicScopeConfig();
    final cases = <(TopicAlbum, TopicAlbumHeaderStyle, TopicAlbumStatsStyle)>[
      (
        album('auto:smart:recent-7d', TopicKind.smart),
        TopicAlbumHeaderStyle.wideHero,
        TopicAlbumStatsStyle.timelineChart,
      ),
      (
        album('auto:smart:month-2026-12', TopicKind.smart),
        TopicAlbumHeaderStyle.wideHero,
        TopicAlbumStatsStyle.timelineChart,
      ),
      (
        album('auto:smart:frequent', TopicKind.smart),
        TopicAlbumHeaderStyle.wideHero,
        TopicAlbumStatsStyle.timelineChart,
      ),
      (
        album('auto:smart:progress-reading', TopicKind.smart),
        TopicAlbumHeaderStyle.slanted,
        TopicAlbumStatsStyle.progressCards,
      ),
      (
        album('auto:smart:high-rated', TopicKind.smart),
        TopicAlbumHeaderStyle.wideHero,
        TopicAlbumStatsStyle.kpiGrid,
      ),
      (
        album('auto:author:alice', TopicKind.author),
        TopicAlbumHeaderStyle.splitFullCover,
        TopicAlbumStatsStyle.kpiGrid,
      ),
      (
        album('custom:big', TopicKind.custom, 20),
        TopicAlbumHeaderStyle.coverTrack,
        TopicAlbumStatsStyle.progressCards,
      ),
      (
        album('tag:big', TopicKind.tag, 20),
        TopicAlbumHeaderStyle.slanted,
        TopicAlbumStatsStyle.textSummary,
      ),
      (
        album('custom:small', TopicKind.custom),
        TopicAlbumHeaderStyle.slanted,
        TopicAlbumStatsStyle.textSummary,
      ),
    ];
    for (final (a, h, s) in cases) {
      final r = resolveAlbumWorkViewDefaults(scope, a);
      expect(r.headerStyle, h, reason: a.id);
      expect(r.statsStyle, s, reason: a.id);
    }
    // Phase 14-2b: smart categories default to compact summary strip.
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        album('auto:smart:recent-7d', TopicKind.smart),
      ).showStatsPanel,
      isFalse,
    );
    // Small custom stays global (isAuto false).
    final small = resolveAlbumWorkViewDefaults(
      scope,
      album('custom:small', TopicKind.custom),
    );
    expect(small.isAuto, isFalse);
    // Auto-adapt off: global auto falls back historic.
    final off = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(albumAutoAdaptByTopic: false),
      album('auto:author:alice', TopicKind.author),
    );
    expect(off.headerStyle, TopicAlbumHeaderStyle.slanted);
    expect(off.statsStyle, TopicAlbumStatsStyle.textSummary);
    expect(off.isAuto, isFalse);
    // Explicit per-album auto opts into mapping even when off.
    final optIn = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(
        albumAutoAdaptByTopic: false,
        albumViewById: {
          'auto:author:alice': TopicAlbumViewOverride(
            headerStyle: TopicAlbumHeaderStyle.auto,
          ),
        },
      ),
      album('auto:author:alice', TopicKind.author),
    );
    expect(optIn.headerStyle, TopicAlbumHeaderStyle.splitFullCover);
    // Concrete override/global win, never auto out.
    final concrete = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(
        albumHeaderStyle: TopicAlbumHeaderStyle.coverTrack,
        albumStatsStyle: TopicAlbumStatsStyle.kpiGrid,
      ),
      album('custom:small', TopicKind.custom),
    );
    expect(concrete.headerStyle, TopicAlbumHeaderStyle.coverTrack);
    expect(concrete.statsStyle, TopicAlbumStatsStyle.kpiGrid);
  });

  test('last-read histogram buckets, clamp, exclusion', () {
    final now = DateTime(2026, 12, 27, 15);
    int ms(DateTime d) => d.millisecondsSinceEpoch;
    final works = [
      _work(0, lastReadAtMs: ms(DateTime(2026, 12, 27, 9))),
      _work(1, lastReadAtMs: ms(DateTime(2026, 12, 27, 1))),
      _work(2, lastReadAtMs: ms(DateTime(2026, 12, 26, 23))),
      _work(3, lastReadAtMs: ms(DateTime(2026, 12, 14, 12))),
      _work(4, lastReadAtMs: ms(DateTime(2026, 12, 13, 12))),
      _work(5, lastReadAtMs: ms(DateTime(2027, 1, 5))),
      _work(6, lastReadAtMs: 0),
      TopicWorkItem(workKey: 'local@x', memberKeys: const ['local@x']),
    ];
    final h = buildTopicAlbumLastReadHistogram(
      works,
      nowMs: now.millisecondsSinceEpoch,
      days: 14,
    );
    expect(h.buckets.length, 14);
    expect(h.buckets.first.dateLabel, '12-14');
    expect(h.buckets.first.count, 1);
    expect(h.buckets.last.dateLabel, '12-27');
    // Two today + future clamped to today.
    expect(h.buckets.last.count, 3);
    expect(h.maxCount, 3);
    expect(h.recentEvents.length, 5);
    expect(h.recentEvents.first.workKey, 'local@5');
    final empty = buildTopicAlbumLastReadHistogram(
      const [],
      nowMs: now.millisecondsSinceEpoch,
      days: 7,
    );
    expect(empty.maxCount, 0);
    expect(empty.recentEvents, isEmpty);
  });

  testWidgets('header x stats matrix zero overflow', (tester) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:matrix', TopicKind.custom, _works(6));
    for (final header in [
      TopicAlbumHeaderStyle.slanted,
      TopicAlbumHeaderStyle.splitFullCover,
      TopicAlbumHeaderStyle.coverTrack,
      TopicAlbumHeaderStyle.wideHero,
    ]) {
      for (final stats in [
        TopicAlbumStatsStyle.compactBar,
        TopicAlbumStatsStyle.kpiGrid,
        TopicAlbumStatsStyle.timelineChart,
        TopicAlbumStatsStyle.progressCards,
        TopicAlbumStatsStyle.textSummary,
        TopicAlbumStatsStyle.visualRanking,
      ]) {
        for (final width in [200.0, 360.0, 720.0, 1100.0]) {
          for (final scaler in [1.0, 1.3]) {
            final repo = _repo(
              TopicScopeConfig(
                albumShowHeaderBanner: true,
                albumShowStatsPanel: true,
                albumHeaderStyle: header,
                albumStatsStyle: stats,
                albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
              ),
            );
            await _pumpAlbum(
              tester,
              repo: repo,
              album: album,
              width: width,
              scaler: scaler,
              fast: true,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$header $stats $width $scaler',
            );
            expect(
              find.byKey(const ValueKey('topic_album_header_banner')),
              findsOneWidget,
              reason: '$header $width',
            );
            expect(
              find.byKey(const ValueKey('topic_album_stats_panel')),
              findsOneWidget,
              reason: '$stats $width',
            );
          }
        }
      }
    }
  });

  testWidgets('progress cards link grouping, cover track opens', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:prog', TopicKind.custom, [
      for (var i = 0; i < 9; i++)
        TopicWorkItem(
          workKey: 'local@$i',
          memberKeys: ['local@$i'],
          title: 'Work $i',
          cover: 'cover$i.jpg',
          inHistory: i % 3 != 2,
          hasProgress: i % 3 == 0,
          totalReadSeconds: i % 3 == 2 ? 0 : 3600,
          lastReadAtMs: DateTime.now().millisecondsSinceEpoch,
          readProgress: switch (i % 3) {
            0 => TopicReadProgress.reading,
            1 => TopicReadProgress.finished,
            _ => TopicReadProgress.unread,
          },
        ),
    ]);
    final repo = _repo(
      const TopicScopeConfig(
        albumShowStatsPanel: true,
        albumStatsStyle: TopicAlbumStatsStyle.progressCards,
        albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
      ),
    );
    await _pumpAlbum(tester, repo: repo, album: album, width: 1100);
    final readingCard = find.byKey(
      const ValueKey('topic_album_progress_card_reading'),
    );
    expect(readingCard, findsOneWidget);
    await tester.ensureVisible(readingCard);
    await tester.tap(readingCard);
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey('topic_group_header_progress_progress:reading'),
      ),
      findsOneWidget,
    );
    // Finished/unread groups collapsed: their works hidden.
    expect(find.byKey(const ValueKey('topic_work_local@0')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsNothing);
    expect(find.byKey(const ValueKey('topic_work_local@2')), findsNothing);
    await tester.ensureVisible(readingCard);
    await tester.tap(readingCard);
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey('topic_group_header_progress_progress:reading'),
      ),
      findsNothing,
    );

    String? opened;
    final trackRepo = _repo(
      const TopicScopeConfig(
        albumShowHeaderBanner: true,
        albumHeaderStyle: TopicAlbumHeaderStyle.coverTrack,
      ),
    );
    await _pumpAlbum(
      tester,
      repo: trackRepo,
      album: album,
      width: 720,
      onOpen: (k) => opened = k,
    );
    final cover = find.byKey(
      const ValueKey('topic_album_header_track_work_local@0'),
    );
    expect(cover, findsOneWidget);
    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(opened, 'local@0');
  });

  testWidgets('dialog style source live, reset, save once', (tester) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final album = _album('auto:author:alice', TopicKind.author, _works(6));
    final repo = _repo(const TopicScopeConfig(), onSave: () => saves++);
    await _pumpAlbum(tester, repo: repo, album: album, width: 1100);
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    expect(find.text('Auto-adapted for this topic'), findsOneWidget);
    final slanted = find.byKey(
      const ValueKey('topic_work_header_style_slanted'),
    );
    await tester.ensureVisible(slanted);
    await tester.tap(slanted);
    await tester.pumpAndSettle();
    expect(find.text('Overridden for this topic'), findsOneWidget);
    expect(saves, 0);
    final reset = find.byKey(const ValueKey('topic_work_override_reset'));
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.text('Auto-adapted for this topic'), findsOneWidget);
    final track = find.byKey(
      const ValueKey('topic_work_header_style_coverTrack'),
    );
    await tester.ensureVisible(track);
    await tester.tap(track);
    await tester.pumpAndSettle();
    expect(find.text('Overridden for this topic'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      repo.loadScope().albumViewById[album.id]?.headerStyle,
      TopicAlbumHeaderStyle.coverTrack,
    );
    expect(repo.loadScope().albumHeaderStyle, TopicAlbumHeaderStyle.auto);
  });

  testWidgets('discover smart/tracks large no overflow, hot works unit', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final albums = <TopicAlbum>[
      for (var i = 0; i < 4; i++)
        _album('custom:c$i', TopicKind.custom, _works(4)),
      for (var i = 0; i < 4; i++) _album('tag:t$i', TopicKind.tag, _works(4)),
      for (var i = 0; i < 3; i++)
        _album('auto:author:a$i', TopicKind.author, _works(4)),
      _album('auto:smart:progress-reading', TopicKind.smart, _works(4)),
      _album('auto:smart:recent-7d', TopicKind.smart, _works(4)),
      _album('auto:smart:frequent', TopicKind.smart, _works(4)),
    ];
    for (final mode in [TopicDiscoverMode.smart, TopicDiscoverMode.tracks]) {
      tester.view.physicalSize = const Size(1100, 1600);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            key: UniqueKey(),
            repository: _repo(
              TopicScopeConfig(
                discoverMode: mode,
                hubCardSize: TopicHubCardSize.large,
              ),
            ),
            snapshotLoader: (_) => _snapshot(albums),
            discoverySeedOverride: 7,
            onOpenComic: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$mode');
    }
    // Hot showcase subtitle carries the works unit.
    tester.view.physicalSize = const Size(1100, 1600);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          key: UniqueKey(),
          repository: _repo(const TopicScopeConfig()),
          snapshotLoader: (_) => _snapshot(albums),
          discoverySeedOverride: 7,
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final viewAll = find.byKey(const ValueKey('topic_portal_hot_view_all'));
    expect(viewAll, findsOneWidget);
    await tester.ensureVisible(viewAll);
    await tester.tap(viewAll);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_hot_showcase_page')),
      findsOneWidget,
    );
    expect(find.textContaining('works'), findsWidgets);
  });

  testWidgets('microfix narrow breakpoints and kpi label', (tester) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:micro', TopicKind.custom, _works(9));
    TopicRepository repoFor(TopicAlbumStatsStyle s) => _repo(
      TopicScopeConfig(
        albumShowStatsPanel: true,
        albumStatsStyle: s,
        albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
      ),
    );
    double dy(String id) => tester
        .getTopLeft(find.byKey(ValueKey('topic_album_progress_card_$id')))
        .dy;
    // 360: progress cards stack vertically.
    await _pumpAlbum(
      tester,
      repo: repoFor(TopicAlbumStatsStyle.progressCards),
      album: album,
      width: 360,
    );
    expect(dy('reading') < dy('finished'), isTrue);
    expect(dy('finished') < dy('unread'), isTrue);
    // 720: three columns, same top.
    await _pumpAlbum(
      tester,
      repo: repoFor(TopicAlbumStatsStyle.progressCards),
      album: album,
      width: 720,
    );
    expect(dy('reading'), dy('finished'));
    expect(dy('finished'), dy('unread'));
    // Timeline buckets: 7 at 360, 14 at 1100 (bucket labels are 8px).
    int bucketLabels() => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('topic_album_stats_timeline')),
            matching: find.byType(Text),
          ),
        )
        .where(
          (t) =>
              t.style?.fontSize == 8 &&
              RegExp(r'^\d{2}-\d{2}$').hasMatch(t.data ?? ''),
        )
        .length;
    await _pumpAlbum(
      tester,
      repo: repoFor(TopicAlbumStatsStyle.timelineChart),
      album: album,
      width: 360,
    );
    expect(bucketLabels(), 7);
    await _pumpAlbum(
      tester,
      repo: repoFor(TopicAlbumStatsStyle.timelineChart),
      album: album,
      width: 1100,
    );
    expect(bucketLabels(), 14);
    // KPI total-duration card is labelled Reading time, not Most read.
    await _pumpAlbum(
      tester,
      repo: repoFor(TopicAlbumStatsStyle.kpiGrid),
      album: album,
      width: 1100,
    );
    expect(find.text('Reading time'), findsOneWidget);
    expect(find.text('Most read'), findsNothing);
  });

  test('translation new keys exactly three zones', () {
    final text = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'Header style',
      'Stats style',
      'Split full cover',
      'Cover track',
      'Wide hero',
      'Compact bar',
      'KPI grid',
      'Activity timeline',
      'Progress cards',
      'Recent activity by last-read day',
      'Enable banner above to display',
      'Enable stats above to display',
    ]) {
      expect('"$key":'.allMatches(text).length, 3, reason: key);
    }
  });
}
