import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int secs = 3600,
  double? rating,
  int comments = 0,
  String? excerpt,
  Set<String> tags = const {'campus', 'daily'},
  int? lastRead,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  author: 'Alice',
  inFavorite: true,
  inHistory: progress != TopicReadProgress.unread,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: secs,
  lastReadAtMs: lastRead ?? 1800000000000,
  canonicalTags: tags,
  readProgress: progress,
  revisitCount: 2,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
  lastCommentedAtMs: comments > 0 ? 1800000000000 : null,
  lastCommentExcerpt: excerpt,
);

List<TopicWorkItem> _works() => [
  _work('a@1', secs: 7000, rating: 5, comments: 2, excerpt: 'alpha comment'),
  _work('a@2', secs: 3600, rating: 4.4, comments: 1, excerpt: 'beta note'),
  _work(
    'b@3',
    progress: TopicReadProgress.finished,
    secs: 1800,
    rating: 3,
    tags: const {'campus', 'school'},
  ),
  _work(
    'b@4',
    progress: TopicReadProgress.unread,
    secs: 0,
    rating: 1.4,
    tags: const {'daily'},
  ),
  for (var i = 5; i <= 12; i++)
    _work('a@$i', secs: 600 * i, lastRead: 1800000000000 - i * 1000),
];

TopicAlbum _album() => TopicAlbum(
  id: 'tag:campus',
  title: 'campus',
  kind: TopicKind.tag,
  works: _works(),
  favoriteCount: 12,
  inProgressCount: 10,
  totalReadSeconds: 50000,
  lastActivityMs: 1800000000000,
);

TopicSnapshot _snapshot(List<TopicAlbum> albums) {
  final works = <String, TopicWorkItem>{};
  for (final a in albums) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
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
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

List<TopicCommentRecord> _records(TopicAlbum album) => const [
  TopicCommentRecord(
    workKey: 'a@1',
    memberKey: 'a@1',
    workTitle: 'Work a@1',
    workCover: 'a@1.jpg',
    content: 'alpha comment',
    createdAtMs: 1800000003000,
    userRating: 5,
  ),
  TopicCommentRecord(
    workKey: 'a@1',
    memberKey: 'a@1',
    workTitle: 'Work a@1',
    workCover: 'a@1.jpg',
    content: 'alpha reply',
    createdAtMs: 1800000002000,
    isReply: true,
  ),
  TopicCommentRecord(
    workKey: 'a@2',
    memberKey: 'a@2',
    workTitle: 'Work a@2',
    workCover: 'a@2.jpg',
    content: 'beta note',
    createdAtMs: 1800000001000,
    userRating: 4,
  ),
];

Future<void> _pump(
  WidgetTester tester, {
  required TopicSnapshot snapshot,
  String? initialAlbumId,
  double width = 800,
  double scale = 1,
  void Function(String)? onOpen,
  TopicScopeConfig scope = const TopicScopeConfig(
    albumShowStatsPanel: true,
    albumShowHeaderBanner: false,
  ),
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1;
  final repo = TopicRepository(
    settings: {topicScopeConfigPrefsKey: scope.toJson()},
    onSave: () {},
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: TopicHubPage(
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: snapshot,
        initialAlbumId: initialAlbumId,
        onOpenComic: onOpen,
        topicCommentsLoader: _records,
        tagTranslationOverrides: const {'daily': '日常', 'school': '学校'},
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('full stats distributions, top, co-tags, empty', () {
    final stats = buildTopicAlbumFullStats(_album());
    expect(stats.readingCount, 10);
    expect(stats.finishedCount, 1);
    expect(stats.unreadCount, 1);
    expect(stats.ratingHistogram, {1: 1, 2: 0, 3: 1, 4: 1, 5: 1});
    expect(stats.ratedWorksCount, 4);
    expect(stats.avgRating, closeTo(3.45, 0.001));
    expect(stats.sourceDistribution.first.sourceKey, 'a');
    expect(stats.sourceDistribution.first.count, 10);
    expect(stats.topReadWorks.length, 10);
    expect(stats.topReadWorks.first.workKey, 'a@12');
    expect(stats.coOccurringTags.map((e) => e.tag), isNot(contains('campus')));
    expect(stats.coOccurringTags.first.tag, 'daily');
    expect(stats.commentedWorks.map((w) => w.workKey), ['a@1', 'a@2']);
    final empty = buildTopicAlbumFullStats(
      const TopicAlbum(
        id: 'custom:empty',
        title: 'empty',
        kind: TopicKind.custom,
        works: [],
      ),
    );
    expect(empty.base.total, 0);
    expect(empty.avgRating, isNull);
    expect(empty.topReadWorks, isEmpty);
  });

  test('sqlite comments readonly, deleted/other excluded, no create', () {
    final dir = Directory.systemTemp.createTempSync('subpages_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final missing = '${dir.path}/missing.db';
    expect(
      readTopicCommentsFromTimelineDb(missing, memberKeys: {'a@1'}),
      isEmpty,
    );
    expect(File(missing).existsSync(), isFalse);
    final path = '${dir.path}/reading_timeline.db';
    final db = sqlite3.open(path);
    db.execute(
      'create table reading_entries (entry_id text primary key, '
      'record_type text, created_at int, updated_at int, content text, '
      'rating int, source_key text, comic_id text, '
      'comic_title_snapshot text, comic_cover_snapshot text)',
    );
    db.execute(
      'create table reading_replies (reply_id text primary key, '
      'entry_id text, parent_reply_id text, content text, '
      'is_deleted int, created_at int, updated_at int)',
    );
    void ins(
      String id,
      String content,
      int? rating,
      String sk,
      String cid,
      int at,
    ) => db.execute(
      'insert into reading_entries values (?,?,?,?,?,?,?,?,?,?)',
      [id, 'moment', at, at, content, rating, sk, cid, 'Snap $cid', 'snap.jpg'],
    );
    ins('e1', 'first comment', 5, 'a', '1', 1000);
    ins('e2', 'other work', null, 'z', '9', 4000);
    ins('e3', 'second comment', 4, 'a', '2', 2000);
    ins('e4', '', 5, 'a', '1', 5000);
    db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
      'r1',
      'e1',
      null,
      'kept reply',
      0,
      3000,
      3000,
    ]);
    db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
      'r2',
      'e1',
      null,
      '',
      1,
      6000,
      6000,
    ]);
    db.dispose();
    final records = readTopicCommentsFromTimelineDb(
      path,
      memberKeys: {'a@1', 'a@2'},
      workByKey: {for (final w in _works()) w.workKey: w},
    );
    expect(records.map((r) => r.content), [
      'kept reply',
      'second comment',
      'first comment',
    ]);
    expect(records.first.isReply, isTrue);
    expect(records.last.userRating, 5);
    expect(records.last.workTitle, 'Work a@1');
    // Alias member resolves into the album work.
    final aliased = readTopicCommentsFromTimelineDb(
      path,
      memberKeys: {'a@1'},
      aliasLookup: {'z@9': 'a@1'},
    );
    expect(aliased.map((r) => r.content), contains('other work'));
  });

  testWidgets('album comments expand, subpage search/filter, stats', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    String? opened;
    await _pump(
      tester,
      snapshot: _snapshot([_album()]),
      initialAlbumId: 'tag:campus',
      onOpen: (k) => opened = k,
    );
    // Phase 14-2b: comments card is collapsed into the compact summary bar.
    expect(
      find.byKey(const ValueKey('topic_album_comments_card')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('topic_album_summary_toggle')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_album_open_comments_subpage')),
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_album_open_comments_subpage')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_comments_subpage')),
      findsOneWidget,
    );
    expect(find.text('alpha comment'), findsOneWidget);
    await tester.tap(find.text('alpha comment'));
    await tester.pump();
    expect(opened, 'a@1');
    await tester.enterText(
      find.byKey(const ValueKey('topic_comments_search')),
      'beta',
    );
    await tester.pump();
    expect(find.text('beta note'), findsOneWidget);
    expect(find.text('alpha comment'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('topic_comments_search')),
      '',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_comments_filter_a@2')));
    await tester.pump();
    expect(find.text('beta note'), findsOneWidget);
    expect(find.text('alpha reply'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_album_open_stats_subpage')),
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_album_open_stats_subpage')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_stats_subpage')), findsOneWidget);
    expect(find.text('Progress breakdown'), findsOneWidget);
    // Progress bar spans full width (not halved by the count label).
    final progressBar = find.byType(LinearProgressIndicator).first;
    expect(tester.getSize(progressBar).width, greaterThan(240));
    expect(find.textContaining('日常'), findsWidgets);
    final top = find.byKey(const ValueKey('topic_stats_top_a@12'));
    await tester.scrollUntilVisible(
      top,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(top);
    await tester.pump();
    expect(opened, 'a@12');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('smart comments and portal recent view-all subpages', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final works = _works();
    TopicAlbum smart(String id, List<TopicWorkItem> ws) => TopicAlbum(
      id: id,
      title: id,
      kind: TopicKind.smart,
      works: ws,
      favoriteCount: ws.length,
      inProgressCount: ws.length,
      totalReadSeconds: 10000,
      lastActivityMs: 1800000000000,
    );
    final albums = <TopicAlbum>[
      _album(),
      for (var i = 0; i < 3; i++)
        TopicAlbum(
          id: 'custom:c$i',
          title: 'Custom $i',
          kind: TopicKind.custom,
          works: works.sublist(i * 2, i * 2 + 2),
          favoriteCount: 2,
          inProgressCount: 2,
          totalReadSeconds: 5000 + i,
          lastActivityMs: 1800000000000 - i,
        ),
      for (var i = 0; i < 3; i++)
        TopicAlbum(
          id: 'auto:author:a$i',
          title: 'Author $i',
          kind: TopicKind.author,
          works: works.sublist(i * 2 + 1, i * 2 + 3),
          favoriteCount: 2,
          inProgressCount: 2,
          totalReadSeconds: 4000 + i,
          lastActivityMs: 1800000000000 - i,
        ),
      smart('auto:smart:progress-reading', works.take(8).toList()),
      smart('auto:smart:recent-7d', works.take(6).toList()),
      smart('auto:smart:frequent', works.take(2).toList()),
      smart('auto:smart:recent-commented', works.take(2).toList()),
      smart('auto:smart:month-2027-01', works.take(7).toList()),
    ];
    String? opened;
    // Portal-eligible fixture: distinct works per album.
    TopicAlbum portalAlbum(String id, TopicKind kind, int seed) => TopicAlbum(
      id: id,
      title: 'Topic $id',
      kind: kind,
      works: [
        _work('local@$seed-a', lastRead: 1800000000000 - seed * 1000),
        _work('local@$seed-b', lastRead: 1799999000000 - seed * 1000),
      ],
      favoriteCount: 2,
      inProgressCount: 2,
      totalReadSeconds: 3600 + seed,
      lastActivityMs: 1800000000000 - seed * 1000,
    );
    final portalAlbums = <TopicAlbum>[
      for (var i = 0; i < 3; i++)
        portalAlbum('custom:c$i', TopicKind.custom, i),
      for (var i = 0; i < 4; i++) portalAlbum('tag:t$i', TopicKind.tag, 10 + i),
      for (var i = 0; i < 3; i++)
        portalAlbum('auto:author:a$i', TopicKind.author, 20 + i),
      portalAlbum('auto:smart:progress-reading', TopicKind.smart, 30),
      portalAlbum('auto:smart:recent-7d', TopicKind.smart, 31),
      portalAlbum('auto:smart:frequent', TopicKind.smart, 32),
    ];
    await _pump(
      tester,
      snapshot: _snapshot(portalAlbums),
      width: 1100,
      onOpen: (k) => opened = k,
      scope: const TopicScopeConfig(),
    );
    // Portal recent view-all (existing hot view-all untouched).
    expect(
      find.byKey(const ValueKey('topic_portal_hot_view_all')),
      findsWidgets,
    );
    final recentAll = find.byKey(
      const ValueKey('topic_portal_view_all_recent'),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('topic_portal_section_recent')),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    await tester.tap(recentAll);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_section_subpage')), findsOneWidget);
    final firstWork = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('topic_section_work_'),
    );
    expect(firstWork, findsWidgets);
    await tester.tap(firstWork.first);
    await tester.pump();
    expect(opened, isNotNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _pump(
      tester,
      snapshot: _snapshot(albums),
      width: 1100,
      onOpen: (k) => opened = k,
      scope: const TopicScopeConfig(),
    );
    // Smart workbench comments view-all.
    await tester.tap(find.byKey(const ValueKey('topic_nav_smart')));
    await tester.pump();
    final commentsAll = find.byKey(
      const ValueKey('topic_smart_comments_view_all'),
    );
    await tester.scrollUntilVisible(
      commentsAll,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(commentsAll);
    await tester.pump();
    await tester.tap(commentsAll);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_comments_subpage')),
      findsOneWidget,
    );
    expect(find.text('alpha comment'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('subpages narrow matrix no overflow', (tester) async {
    addTearDown(tester.view.reset);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scale in [1.0, 1.3]) {
        await _pump(
          tester,
          snapshot: _snapshot([_album()]),
          initialAlbumId: 'tag:campus',
          width: width,
          scale: scale,
        );
        expect(tester.takeException(), isNull, reason: 'album $width $scale');
        await tester.tap(
          find.byKey(const ValueKey('topic_album_overflow_menu')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic_album_open_stats_subpage_menu')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic_stats_subpage')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: 'stats $width $scale');
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('topic_album_overflow_menu')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('View all comments'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic_comments_subpage')),
          findsOneWidget,
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'comments $width $scale',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
      }
    }
  });

  test('translation keys three zones exactly three', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Topic comments',
      'Full statistics',
      'Expand comments',
      'Collapse comments',
      'View all comments',
      'No comments in this topic yet',
      'Progress breakdown',
      'Top read works',
      'Co-occurring tags',
      'Search comments',
      'Reply',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[zone] as Map).containsKey(key),
          isTrue,
          reason: '$zone $key',
        );
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
