import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;
const _day = 86400000;

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int secs = 3600,
  double? rating,
  int comments = 0,
  int? commentedAt,
  String? excerpt,
  int revisits = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  inFavorite: true,
  inHistory: progress != TopicReadProgress.unread,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: secs,
  lastReadAtMs: _now - _day,
  canonicalTags: const {'campus'},
  readProgress: progress,
  revisitCount: revisits,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
  lastCommentedAtMs: commentedAt,
  lastCommentExcerpt: excerpt,
);

List<TopicWorkItem> _works() => [
  _work(
    'a@1',
    rating: 5,
    comments: 3,
    commentedAt: _now - _day,
    excerpt: '治愈的好故事',
    revisits: 4,
  ),
  _work(
    'a@2',
    rating: 4,
    comments: 2,
    commentedAt: _now - 2 * _day,
    excerpt: '旧评论',
    revisits: 3,
  ),
  _work('a@3', progress: TopicReadProgress.finished, rating: 3),
  _work('a@4', progress: TopicReadProgress.finished, rating: 2),
  _work('a@5', progress: TopicReadProgress.unread, secs: 0, rating: 1),
  _work(
    'a@6',
    rating: 4.5,
    comments: 1,
    commentedAt: _now - 3 * _day,
    excerpt: '不错',
  ),
  for (var i = 7; i <= 12; i++) _work('a@$i', secs: 600 * i),
];

TopicAlbum _album(String id, String title, List<TopicWorkItem> works) =>
    TopicAlbum(
      id: id,
      title: title,
      kind: TopicKind.smart,
      works: works,
      favoriteCount: works.length,
      inProgressCount: works
          .where((w) => w.readProgress == TopicReadProgress.reading)
          .length,
      totalReadSeconds: works.fold(0, (s, w) => s + w.totalReadSeconds),
      lastActivityMs: _now - _day,
    );

List<TopicAlbum> _smartAlbums(List<TopicWorkItem> works) => [
  _album('auto:smart:progress-reading', 'In progress', works.take(8).toList()),
  _album('auto:smart:progress-unread', 'Unread', [works[4]]),
  _album('auto:smart:progress-finished', 'Finished', works.sublist(2, 4)),
  _album('auto:smart:recent-7d', 'Last 7 days', works.take(6).toList()),
  _album('auto:smart:last-week', 'Last week', works.take(5).toList()),
  _album('auto:smart:frequent', 'Frequently revisited', works.take(2).toList()),
  _album('auto:smart:high-rated', 'High rated', [works[0], works[5], works[1]]),
  _album('auto:smart:recent-commented', 'Recently commented', [
    works[0],
    works[1],
    works[5],
  ]),
  _album('auto:smart:most-commented', 'Most commented', [works[0], works[1]]),
  _album('auto:smart:month-2027-01', '2027-01', works.take(7).toList()),
  _album('auto:smart:month-2026-12', '2026-12', works.take(4).toList()),
];

TopicSnapshot _snapshot() {
  final works = _works();
  return (
    works: works,
    autoAlbums: const [],
    smartAlbums: _smartAlbums(works),
    customAlbums: const [],
    knownKeys: {for (final w in works) w.workKey},
    aliasLookup: const {},
    candidates: const [],
  );
}

const _daily = <TopicDailyReading>[
  (dateLabel: '2027-01-09', seconds: 600, workCount: 1),
  (dateLabel: '2027-01-10', seconds: 1200, workCount: 2),
  (dateLabel: '2027-01-11', seconds: 0, workCount: 0),
  (dateLabel: '2027-01-12', seconds: 3600, workCount: 3),
  (dateLabel: '2027-01-13', seconds: 1800, workCount: 2),
  (dateLabel: '2027-01-14', seconds: 900, workCount: 1),
  (dateLabel: '2027-01-15', seconds: 5400, workCount: 4),
];
const _period = <String, int>{
  'auto:smart:recent-7d': 13500,
  'auto:smart:last-week': 7200,
  'auto:smart:month-2027-01': 36000,
  'auto:smart:month-2026-12': 28800,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test(
    'excerpt readonly: reply wins, empty skipped, emoji truncate, alias',
    () {
      final dir = Directory.systemTemp.createTempSync('smart4_');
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
      ins('e1', '  主记录\n评论  ', 5, 'a', '1', _now - 3000);
      ins('e2', '', 5, 'a', '2', _now - 2000);
      ins('e3', '   ', 4, 'b', '1', _now - 1000);
      ins('e4', List.filled(100, '😀').join(), null, 'a', '3', _now - 500);
      ins('e5', '别名旧评', null, 'b', '9', _now - 4000);
      db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
        'r1',
        'e1',
        null,
        '回复  最新   摘录',
        0,
        _now - 100,
        _now - 100,
      ]);
      db.execute('insert into reading_replies values (?,?,?,?,?,?,?)', [
        'r2',
        'e1',
        null,
        '已删回复',
        1,
        _now,
        _now,
      ]);
      db.dispose();
      final signals = readReviewSignalsFromTimelineDb(path, nowMs: _now);
      expect(signals['a@1']!.lastCommentExcerpt, '回复 最新 摘录');
      expect(signals['a@2']!.lastCommentExcerpt, isNull);
      expect(signals['b@1']!.lastCommentExcerpt, isNull);
      final emoji = signals['a@3']!.lastCommentExcerpt!;
      expect(emoji.runes.length, 80);
      expect(emoji.endsWith('…'), isTrue);
      final merged = readReviewSignalsFromTimelineDb(
        path,
        nowMs: _now,
        aliasLookup: const {'a@1': 'work', 'b@9': 'work'},
      );
      expect(merged['work']!.lastCommentExcerpt, '回复 最新 摘录');
      // Cross-alias buildTopicWorks keeps newest excerpt member.
      final works = buildTopicWorks(
        const [
          TopicSourceEntry(
            sourceKey: 'a',
            comicId: '1',
            hasReview: true,
            commentCount: 1,
            lastCommentedAtMs: 200,
            lastCommentExcerpt: 'new',
          ),
          TopicSourceEntry(
            sourceKey: 'b',
            comicId: '9',
            hasReview: true,
            commentCount: 1,
            lastCommentedAtMs: 100,
            lastCommentExcerpt: 'old',
          ),
        ],
        scope: const TopicScopeConfig(),
        aliasLookup: const {'a@1': 'work', 'b@9': 'work'},
      );
      expect(works.single.lastCommentExcerpt, 'new');
      expect(
        works.single.copyWith(lastCommentExcerpt: null).lastCommentExcerpt,
        isNull,
      );
    },
  );

  test('smart view mode json and workbench plan deterministic', () {
    expect(
      const TopicScopeConfig().smartViewMode,
      TopicSmartViewMode.workbench,
    );
    for (final mode in TopicSmartViewMode.values) {
      final scope = TopicScopeConfig(smartViewMode: mode);
      expect(TopicScopeConfig.fromJson(scope.toJson()).smartViewMode, mode);
      expect(scope.copyWith().smartViewMode, mode);
    }
    expect(
      TopicScopeConfig.fromJson({'smartViewMode': 'nope'}).smartViewMode,
      TopicSmartViewMode.workbench,
    );
    expect(
      TopicScopeConfig.fromJson({}).smartViewMode,
      TopicSmartViewMode.workbench,
    );
    final works = _works();
    final plan = buildSmartWorkbenchPlan(
      smartAlbums: _smartAlbums(works),
      works: works,
      periodSecondsByAlbumId: _period,
      daily7d: _daily,
    );
    final again = buildSmartWorkbenchPlan(
      smartAlbums: _smartAlbums(works),
      works: works,
      periodSecondsByAlbumId: _period,
      daily7d: _daily,
    );
    expect(plan.heroAlbum!.id, 'auto:smart:progress-reading');
    expect(plan.inProgressCount, 9);
    expect(plan.finishedCount, 2);
    expect(plan.recent7dSeconds, 13500);
    expect(plan.daily7d.length, 7);
    expect(plan.picks.map((a) => a.id), [
      'auto:smart:high-rated',
      'auto:smart:frequent',
      'auto:smart:most-commented',
    ]);
    expect(plan.timeTrack.map((n) => n.album.id), [
      'auto:smart:recent-7d',
      'auto:smart:last-week',
      'auto:smart:month-2027-01',
      'auto:smart:month-2026-12',
    ]);
    expect(plan.timeTrack.first.periodSeconds, 13500);
    expect(plan.latestCommentWork!.workKey, 'a@1');
    expect(plan.latestCommentWork!.lastCommentExcerpt, '治愈的好故事');
    expect(again.picks.map((a) => a.id), plan.picks.map((a) => a.id));
    final empty = buildSmartWorkbenchPlan(
      smartAlbums: const [],
      works: const [],
    );
    expect(empty.heroAlbum, isNull);
    expect(empty.recent7dSeconds, isNull);
    expect(empty.picks, isEmpty);
    expect(empty.commentedWorks, isEmpty);
  });

  Future<void> pumpHub(
    WidgetTester tester, {
    required TopicSmartViewMode mode,
    required double width,
    required double scale,
    required void Function() onSave,
    Map<String, dynamic>? settings,
    TopicHubCardSize cardSize = TopicHubCardSize.standard,
  }) async {
    tester.view.physicalSize = const Size(1500, 1600);
    tester.view.devicePixelRatio = 1.0;
    final repo = TopicRepository(
      settings:
          settings ??
          <String, dynamic>{
            topicScopeConfigPrefsKey: TopicScopeConfig(
              smartViewMode: mode,
              hubCardSize: cardSize,
            ).toJson(),
          },
      onSave: onSave,
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: TopicHubPage(
          key: UniqueKey(),
          repository: repo,
          initialSnapshot: _snapshot(),
          daily7dOverride: _daily,
          smartPeriodSecondsOverride: _period,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_nav_smart')));
    await tester.pump();
    tester.view.physicalSize = Size(width, 1600);
    await tester.pump();
  }

  testWidgets('four modes matrix no overflow duplicate keys', (tester) async {
    addTearDown(tester.view.reset);
    for (final mode in TopicSmartViewMode.values) {
      for (final width in [200.0, 360.0, 720.0, 1100.0]) {
        for (final scale in [1.0, 1.3]) {
          var saves = 0;
          await pumpHub(
            tester,
            mode: mode,
            width: width,
            scale: scale,
            onSave: () => saves++,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '${mode.name} $width $scale',
          );
          expect(find.byType(BackdropFilter), findsNothing);
          final keyFinder = switch (mode) {
            TopicSmartViewMode.workbench => 'topic_smart_workbench',
            TopicSmartViewMode.dashboard => 'topic_smart_dashboard',
            TopicSmartViewMode.timeline => 'topic_smart_timeline',
            TopicSmartViewMode.list =>
              'topic_album_auto:smart:progress-reading',
          };
          expect(
            find.byKey(ValueKey(keyFinder)),
            findsOneWidget,
            reason: '${mode.name} $width $scale',
          );
          final keys = <String>[];
          for (final w in tester.allWidgets) {
            final k = w.key;
            if (k is ValueKey<String>) keys.add(k.value);
          }
          final counts = <String, int>{};
          for (final k in keys) {
            counts[k] = (counts[k] ?? 0) + 1;
          }
          final duplicates = [
            for (final e in counts.entries)
              if (e.value > 1) e.key,
          ];
          expect(
            duplicates,
            isEmpty,
            reason: '${mode.name} $width $scale $duplicates',
          );
          expect(saves, 0);
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    }
  });

  testWidgets(
    'mode switch saves once, sheet, cards open, search ignores excerpt',
    (tester) async {
      addTearDown(tester.view.reset);
      var saves = 0;
      final settings = <String, dynamic>{};
      await pumpHub(
        tester,
        mode: TopicSmartViewMode.workbench,
        width: 360,
        scale: 1.0,
        onSave: () => saves++,
        settings: settings,
      );
      expect(find.byKey(const ValueKey('topic_smart_hero')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('topic_smart_kpi_recent')),
        findsOneWidget,
      );
      // Same mode: 0 saves. New mode via sheet: exactly 1.
      await tester.tap(find.byKey(const ValueKey('topic_smart_mode_expand')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic_smart_mode_sheet_workbench')),
      );
      await tester.pumpAndSettle();
      expect(saves, 0);
      await tester.tap(find.byKey(const ValueKey('topic_smart_mode_expand')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic_smart_mode_sheet_dashboard')),
      );
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(
        find.byKey(const ValueKey('topic_smart_dashboard')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_smart_daily_chart')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_smart_rating_distribution')),
        findsOneWidget,
      );
      // Back to workbench and open a KPI album.
      await tester.tap(
        find.byKey(const ValueKey('topic_smart_mode_workbench')),
      );
      await tester.pumpAndSettle();
      expect(saves, 2);
      await tester.ensureVisible(
        find.byKey(const ValueKey('topic_smart_kpi_reading')),
      );
      await tester.tap(find.byKey(const ValueKey('topic_smart_kpi_reading')));
      await tester.pumpAndSettle();
      expect(find.text('In progress'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Excerpt text must not be a search field.
      await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('topic_search_field')),
        '治愈的好故事',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('topic_search_empty')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'microfix KPI title width, picks equal height, large track scroll',
    (tester) async {
      addTearDown(tester.view.reset);
      // 360px: Last 7 days title must render at full readable width
      // inside its KPI card (was squeezed to ~16px and invisible).
      await pumpHub(
        tester,
        mode: TopicSmartViewMode.workbench,
        width: 360,
        scale: 1.0,
        onSave: () {},
      );
      final recentCard = find.byKey(const ValueKey('topic_smart_kpi_recent'));
      await tester.ensureVisible(recentCard);
      await tester.pump();
      final title = find.descendant(
        of: recentCard,
        matching: find.text('Last 7 days'),
      );
      expect(title, findsOneWidget);
      expect(tester.getSize(title).width, greaterThanOrEqualTo(70));
      expect(
        find.descendant(
          of: recentCard,
          matching: find.byKey(const ValueKey('topic_smart_daily_mini')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      // 1100px: the three smart-pick cards share one height.
      await pumpHub(
        tester,
        mode: TopicSmartViewMode.workbench,
        width: 1100,
        scale: 1.0,
        onSave: () {},
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('topic_smart_picks')),
      );
      await tester.pump();
      final heights = [
        for (final id in [
          'auto:smart:high-rated',
          'auto:smart:frequent',
          'auto:smart:most-commented',
        ])
          tester
              .getSize(find.byKey(ValueKey('topic_album_smart4-pick_$id')))
              .height,
      ];
      expect(heights.length, 3);
      for (final h in heights) {
        expect((h - heights.first).abs(), lessThanOrEqualTo(1.0));
      }
      expect(tester.takeException(), isNull);
      // 360px + large card size: horizontal picks track scrolls to
      // the end with no overflow.
      await pumpHub(
        tester,
        mode: TopicSmartViewMode.workbench,
        width: 360,
        scale: 1.0,
        onSave: () {},
        cardSize: TopicHubCardSize.large,
      );
      final picks = find.byKey(const ValueKey('topic_smart_picks'));
      await tester.ensureVisible(picks);
      await tester.pump();
      final track = find.descendant(of: picks, matching: find.byType(ListView));
      expect(track, findsOneWidget);
      await tester.drag(track, const Offset(-1200, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    },
  );

  test('translation new keys three zones no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Workbench',
      'Dashboard',
      'Smart picks',
      'Time track',
      'My comments',
      'Last 7 days daily',
      'Rating distribution',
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
