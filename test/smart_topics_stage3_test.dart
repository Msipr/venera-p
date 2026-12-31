import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _w(
  String key, {
  double? rating,
  int comments = 0,
  int? commented,
  int secs = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  userRating: rating,
  ratedCount: rating == null ? 0 : 1,
  commentCount: comments,
  lastCommentedAtMs: commented,
  totalReadSeconds: secs,
);

class _CountingRepo extends TopicRepository {
  _CountingRepo(this.snapshot)
    : super(settings: <String, dynamic>{}, onSave: () {});
  TopicSnapshot snapshot;
  int loads = 0;
  @override
  TopicSnapshot loadTopicSnapshot({TopicScopeConfig? scopeOverride}) {
    loads++;
    return snapshot;
  }
}

TopicSnapshot _snap(List<TopicAlbum> smart) => (
  works: [for (final a in smart) ...a.works],
  autoAlbums: const <TopicAlbum>[],
  smartAlbums: smart,
  customAlbums: const <TopicAlbum>[],
  knownKeys: <String>{},
  aliasLookup: const <String, String>{},
  candidates: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('timeline readonly aggregate: moment rating, replies, clamp, missing', () {
    final dir = Directory.systemTemp.createTempSync('smart3_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/reading_timeline.db';
    expect(readReviewSignalsFromTimelineDb(path), isEmpty);
    expect(File(path).existsSync(), isFalse);

    final db = sqlite3.open(path);
    db.execute('''create table reading_entries (
      entry_id text primary key, record_type text, created_at int,
      updated_at int, content text, rating int, source_key text,
      comic_id text, comic_title_snapshot text, comic_cover_snapshot text)''');
    db.execute('''create table reading_replies (
      reply_id text primary key, entry_id text, parent_reply_id text,
      content text, is_deleted int, created_at int, updated_at int)''');
    void entry(
      String id,
      String type,
      int updated,
      int? rating,
      String? sk,
      String? cid, [
      String? title,
      String? cover,
    ]) => db.execute(
      'insert into reading_entries values (?,?,?,?,?,?,?,?,?,?)',
      [id, type, updated, updated, 'x', rating, sk, cid, title, cover],
    );
    const now = 1000000000000;
    entry('e1', 'moment', now - 3000, 5, 'a', '1', 'Title A', 'coverA');
    entry('e2', 'moment', now - 2000, 5, 'a', '1');
    entry('e3', 'review', now - 1000, 2, 'b', '1', 'Title B', 'coverB');
    entry('e4', 'moment', now + 999999999, null, 'a', '2');
    entry('e5', 'moment', now, 5, null, null);
    entry('e6', 'moment', now, 5, 'Unknown:9', '1');
    db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
      'r1',
      'e1',
      null,
      'hi',
      0,
      now - 500,
      now - 500,
    ]);
    db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
      'r2',
      'e1',
      null,
      '',
      1,
      now,
      now,
    ]);
    db.dispose();

    final signals = readReviewSignalsFromTimelineDb(path, nowMs: now);
    expect(signals.keys, containsAll(['a@1', 'b@1', 'a@2']));
    expect(signals.length, 3);
    expect(signals['a@1']!.commentCount, 3); // 2 entries + 1 live reply
    expect(signals['a@1']!.ratedCount, 2);
    expect(signals['a@1']!.ratingSum, 10);
    expect(signals['a@1']!.lastCommentedAtMs, now - 500);
    expect(signals['a@1']!.titleSnapshot, 'Title A');
    expect(signals['a@2']!.lastCommentedAtMs, now + 60000);

    // Alias merge is weighted by rated entries, not member averages.
    final merged = readReviewSignalsFromTimelineDb(
      path,
      nowMs: now,
      aliasLookup: const {'a@1': 'work', 'b@1': 'work'},
    );
    expect(merged['work']!.commentCount, 4);
    expect(merged['work']!.userRating, 4.0); // (5+5+2)/3

    // Missing replies table still returns entry aggregates.
    final path2 = '${dir.path}/only_entries.db';
    final db2 = sqlite3.open(path2);
    db2.execute('''create table reading_entries (
      entry_id text primary key, record_type text, created_at int,
      updated_at int, content text, rating int, source_key text,
      comic_id text, comic_title_snapshot text, comic_cover_snapshot text)''');
    db2.execute(
      "insert into reading_entries values ('x','moment',1,2,'c',4,'s','9','T','C')",
    );
    db2.dispose();
    expect(readReviewSignalsFromTimelineDb(path2)['s@9']!.userRating, 4.0);
  });

  test('review-only participation, weighted merge, scope json', () {
    const entries = [
      TopicSourceEntry(
        sourceKey: 'a',
        comicId: '1',
        title: 'Snap A',
        cover: 'coverA',
        hasReview: true,
        commentCount: 3,
        ratedCount: 2,
        ratingSum: 10,
        lastCommentedAtMs: 100,
      ),
      TopicSourceEntry(
        sourceKey: 'b',
        comicId: '1',
        hasReview: true,
        commentCount: 1,
        ratedCount: 1,
        ratingSum: 2,
        lastCommentedAtMs: 200,
      ),
    ];
    final works = buildTopicWorks(
      entries,
      scope: const TopicScopeConfig(),
      aliasLookup: const {'a@1': 'work', 'b@1': 'work'},
    );
    expect(works.single.commentCount, 4);
    expect(works.single.userRating, 4.0);
    expect(works.single.lastCommentedAtMs, 200);
    expect(works.single.title, 'Snap A');
    expect(
      buildTopicWorks(
        entries,
        scope: const TopicScopeConfig(includeReviewed: false),
      ),
      isEmpty,
    );
    expect(TopicScopeConfig.fromJson(const {}).includeReviewed, isTrue);
    expect(
      TopicScopeConfig.fromJson(
        const TopicScopeConfig(includeReviewed: false).toJson(),
      ).includeReviewed,
      isFalse,
    );
  });

  test('three smart albums order thresholds excluded empty', () {
    final works = [
      _w('a@1', rating: 4.5, comments: 2, commented: 100),
      _w('a@2', rating: 4.0, comments: 5, commented: 300),
      _w('a@3', rating: 3.9, comments: 1, commented: 400),
      _w('a@4', comments: 3, commented: 200),
    ];
    final albums = buildSmartTopics(works, scope: const TopicScopeConfig());
    final ids = [for (final a in albums) a.id];
    expect(ids, contains('auto:smart:high-rated'));
    expect(
      albums
          .singleWhere((a) => a.id == 'auto:smart:high-rated')
          .works
          .map((w) => w.workKey),
      ['a@1', 'a@2'],
    );
    expect(
      albums
          .singleWhere((a) => a.id == 'auto:smart:recent-commented')
          .works
          .map((w) => w.workKey),
      ['a@3', 'a@2', 'a@4', 'a@1'],
    );
    expect(
      albums
          .singleWhere((a) => a.id == 'auto:smart:most-commented')
          .works
          .map((w) => w.workKey),
      ['a@2', 'a@4', 'a@1'],
    );
    // frequent (absent here) precedes review albums; months follow.
    expect(
      ids.indexOf('auto:smart:high-rated'),
      lessThan(ids.indexOf('auto:smart:recent-commented')),
    );
    final excluded = buildSmartTopics(
      works,
      scope: const TopicScopeConfig(
        excludedAlbumIds: ['auto:smart:high-rated'],
      ),
    );
    expect(excluded.map((a) => a.id), isNot(contains('auto:smart:high-rated')));
    expect(
      buildSmartTopics([_w('x@1')], scope: const TopicScopeConfig()),
      isNot(contains(predicate<TopicAlbum>((a) => a.id.contains('commented')))),
    );
  });

  test('custom rules minRating hasComments json guard AND', () {
    final works = [
      _w('a@1', rating: 4.5, comments: 2),
      _w('a@2', rating: 3.0, comments: 0),
      _w('a@3', comments: 1),
    ];
    const def = CustomTopicDefinition(
      id: 'custom:r',
      title: 'R',
      mode: CustomTopicMode.rule,
      minRating: 4.0,
      hasComments: true,
    );
    expect(evaluateCustomTopic(def, works).works.map((w) => w.workKey), [
      'a@1',
    ]);
    final round = CustomTopicDefinition.fromJson(def.toJson())!;
    expect(round.minRating, 4.0);
    expect(round.hasComments, isTrue);
    expect(
      CustomTopicDefinition.fromJson(
        const CustomTopicDefinition(
          id: 'custom:n',
          title: 'N',
          mode: CustomTopicMode.rule,
          hasComments: false,
        ).toJson(),
      )!.hasComments,
      isFalse,
    );
    // Only minRating configured: not an empty rule.
    expect(
      evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'custom:o',
          title: 'O',
          mode: CustomTopicMode.rule,
          minRating: 4.0,
        ),
        works,
      ).works.length,
      1,
    );
    expect(def.copyWith(clearMinRating: true).minRating, isNull);
    expect(def.copyWith(clearHasComments: true).hasComments, isNull);
    expect(
      const CustomTopicDefinition(
        id: 'custom:z',
        title: 'Z',
        minRating: 0,
      ).copyWith().minRating,
      isNull,
    );
  });

  test('sorts adapt badge meta', () {
    final works = [
      _w('a@1', rating: 4.0, comments: 1, commented: 100),
      _w('a@2', rating: 5.0, comments: 3, commented: 300),
      _w('a@3'),
    ];
    expect(
      sortTopicAlbumWorks(works, TopicAlbumSort.rating).map((w) => w.workKey),
      ['a@2', 'a@1', 'a@3'],
    );
    expect(
      sortTopicAlbumWorks(
        works,
        TopicAlbumSort.recentCommented,
      ).map((w) => w.workKey),
      ['a@2', 'a@1', 'a@3'],
    );
    expect(
      sortTopicAlbumWorks(
        works,
        TopicAlbumSort.commentCount,
      ).map((w) => w.workKey),
      ['a@2', 'a@1', 'a@3'],
    );
    const scope = TopicScopeConfig(albumAutoAdaptByTopic: true);
    TopicAlbum album(String id) =>
        TopicAlbum(id: id, title: id, kind: TopicKind.smart, works: works);
    expect(
      resolveAlbumWorkViewDefaults(scope, album('auto:smart:high-rated')).sort,
      TopicAlbumSort.rating,
    );
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        album('auto:smart:recent-commented'),
      ).style,
      TopicHubCardStyle.timeline,
    );
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        album('auto:smart:most-commented'),
      ).sort,
      TopicAlbumSort.commentCount,
    );
    expect(
      formatTopicWorkCoverBadge(
        _w('a@9', rating: 4.5),
        album: album('auto:smart:high-rated'),
      ),
      '★4.5',
    );
    expect(
      formatTopicWorkCoverBadge(
        _w('a@9', rating: 4.0),
        album: album('auto:smart:high-rated'),
      ),
      '★4',
    );
    expect(
      formatTopicWorkCoverBadge(
        _w('a@9', comments: 3),
        album: album('auto:smart:most-commented'),
      ),
      '3 comments',
    );
    final lines = buildTopicWorkMetaLines(
      _w('a@9', rating: 4.5, comments: 2, commented: 1700000000000),
      album: album('auto:smart:high-rated'),
      mode: TopicWorkMetaMode.autoByTopic,
      size: TopicHubCardSize.large,
    ).join(' ');
    expect(lines, contains('★4.5'));
    expect(lines, contains('2 comments'));
    final all = buildTopicWorkMetaLines(
      _w('a@9', rating: 4.5, comments: 2),
      album: album('auto:tag:x'),
      mode: TopicWorkMetaMode.showAll,
      size: TopicHubCardSize.large,
    ).join(' ');
    expect(all, contains('★4.5'));
  });

  testWidgets('editor persists minRating and hasComments', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final works = [_w('a@1', rating: 5, comments: 2)];
    final repo = TopicRepository(settings: <String, dynamic>{}, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: (
            works: works,
            autoAlbums: const [],
            smartAlbums: const [],
            customAlbums: const [],
            knownKeys: {'a@1'},
            aliasLookup: const {},
            candidates: const [],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_new_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_rule_min_rating_4')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_rule_min_rating_4')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_rule_has_comments_yes')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_rule_has_comments_yes')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('custom_topic_save')));
    await tester.tap(find.byKey(const ValueKey('custom_topic_save')));
    await tester.pumpAndSettle();
    final saved = repo.loadCustomTopics().single;
    expect(saved.minRating, 4.0);
    expect(saved.hasComments, isTrue);
  });

  testWidgets('album matrix zero overflow no backdrop', (tester) async {
    final works = [
      for (var i = 1; i <= 6; i++)
        _w(
          'a@$i',
          rating: 3 + i / 2,
          comments: i,
          commented: 1700000000000 + i,
        ),
    ];
    final album = TopicAlbum(
      id: 'auto:smart:high-rated',
      title: 'High rated',
      kind: TopicKind.smart,
      works: works,
    );
    for (final width in [200.0, 360.0, 1100.0]) {
      for (final scale in [1.0, 1.3]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: TopicHubPage(
              repository: TopicRepository(
                settings: <String, dynamic>{},
                onSave: () {},
              ),
              initialSnapshot: (
                works: works,
                autoAlbums: const [],
                smartAlbums: [album],
                customAlbums: const [],
                knownKeys: {for (final w in works) w.workKey},
                aliasLookup: const {},
                candidates: const [],
              ),
              initialAlbumId: album.id,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$width x$scale');
        expect(find.byType(BackdropFilter), findsNothing);
      }
    }
    addTearDown(tester.view.reset);
  });

  test('translation new keys exactly three sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'High rated',
      'Recently commented',
      'Most commented',
      'Rating',
      'Comment count',
      'Include reviewed',
      'comments',
      'Minimum rating',
      'Has comments',
      'With comments',
      'Without comments',
      'Any',
    ]) {
      expect(
        decoded.values.where((s) => (s as Map).containsKey(key)).length,
        3,
        reason: key,
      );
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });

  test('pure rating not comment, reply counts, trimmed keys', () {
    final dir = Directory.systemTemp.createTempSync('smart3fix_');
    addTearDown(() => dir.deleteSync(recursive: true));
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
    const now = 1000000000000;
    void ins(
      String id,
      String content,
      int? rating,
      String sk,
      String cid,
      int upd,
    ) => db.execute(
      'insert into reading_entries values (?,?,?,?,?,?,?,?,?,?)',
      [id, 'moment', upd, upd, content, rating, sk, cid, 'T', 'C'],
    );
    ins('p1', '', 5, 'local', '1', now - 1000);
    ins('p2', '   ', 5, ' a ', ' 2 ', now - 900);
    ins('p3', '', null, 'a', '3', now - 800);
    db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
      'r1',
      'p3',
      null,
      'hi',
      0,
      now - 100,
      now - 100,
    ]);
    db.dispose();
    final signals = readReviewSignalsFromTimelineDb(path, nowMs: now);
    expect(signals.keys, containsAll(['local@1', 'a@2', 'a@3']));
    expect(signals['local@1']!.commentCount, 0);
    expect(signals['local@1']!.ratedCount, 1);
    expect(signals['local@1']!.userRating, 5.0);
    expect(signals['local@1']!.lastCommentedAtMs, isNull);
    expect(signals['a@2']!.commentCount, 0);
    expect(signals['a@2']!.lastCommentedAtMs, isNull);
    expect(signals['a@3']!.commentCount, 1);
    expect(signals['a@3']!.lastCommentedAtMs, now - 100);
  });

  test('recent-commented badge compact date', () {
    final album = TopicAlbum(
      id: 'auto:smart:recent-commented',
      title: 'x',
      kind: TopicKind.smart,
      works: const [],
    );
    final now = DateTime(2026, 12, 27).millisecondsSinceEpoch;
    final thisYear = DateTime(2026, 1, 5).millisecondsSinceEpoch;
    final lastYear = DateTime(2025, 1, 5).millisecondsSinceEpoch;
    expect(
      formatTopicWorkCoverBadge(
        _w('a@1', commented: lastYear),
        album: album,
        compact: true,
        nowMs: now,
      ),
      '01-05',
    );
    expect(
      formatTopicWorkCoverBadge(
        _w('a@1', commented: thisYear),
        album: album,
        nowMs: now,
      ),
      '01-05',
    );
    expect(
      formatTopicWorkCoverBadge(
        _w('a@1', commented: lastYear),
        album: album,
        nowMs: now,
      ),
      '25-01-05',
    );
  });

  testWidgets('timeline listener refresh once each, vanish and recover', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final work = _w('a@1', rating: 5, comments: 1);
    final album = TopicAlbum(
      id: 'auto:smart:high-rated',
      title: 'High rated',
      kind: TopicKind.smart,
      works: [work],
    );
    final repo = _CountingRepo(_snap([album]));
    var hubLoads = 0;
    final notifier = ChangeNotifier();
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          timelineListenable: notifier,
          snapshotLoader: (_) {
            hubLoads++;
            return _snap([album]);
          },
          initialAlbumId: album.id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Work a@1'), findsWidgets);
    final hubBefore = hubLoads;
    final repoBefore = repo.loads;
    notifier.notifyListeners();
    await tester.pumpAndSettle();
    expect(hubLoads - hubBefore, 1);
    expect(repo.loads - repoBefore, 1);
    repo.snapshot = _snap(const []);
    notifier.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('No topics yet'), findsOneWidget);
    expect(find.text('Work a@1'), findsNothing);
    repo.snapshot = _snap([album]);
    notifier.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Work a@1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default timeline listenable mount unmount safe', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: TopicRepository(
            settings: <String, dynamic>{},
            onSave: () {},
          ),
          initialSnapshot: _snap(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
