import 'dart:convert';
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
  int totalReadSeconds = 1200,
  int? lastReadAtMs,
  int? addedAtMs,
  int historyEp = 3,
  int historyPage = 5,
  int? historyMaxPage,
  int chapterCount = 12,
  bool inFavorite = false,
  double? userRating,
  int commentCount = 0,
  String? lastCommentExcerpt,
  int? lastCommentedAtMs,
  String author = 'Alice',
  Set<String> tags = const {'campus', 'daily'},
}) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i Title',
  cover: 'cover$i.jpg',
  author: author,
  inFavorite: inFavorite,
  inHistory: progress != TopicReadProgress.unread || totalReadSeconds > 0,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: totalReadSeconds,
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
  canonicalTags: tags,
  readProgress: progress,
  historyEp: historyEp,
  historyPage: historyPage,
  historyMaxPage: historyMaxPage,
  chapterCount: chapterCount,
  userRating: userRating,
  ratedCount: userRating == null ? 0 : 1,
  commentCount: commentCount,
  lastCommentExcerpt: lastCommentExcerpt,
  lastCommentedAtMs: lastCommentedAtMs,
);

TopicAlbum _album(String id, TopicKind kind, List<TopicWorkItem> works) =>
    TopicAlbum(
      id: id,
      title: id == 'auto:smart:progress-reading' ? 'Reading' : id,
      kind: kind,
      works: works,
      favoriteCount: works.where((w) => w.inFavorite).length,
      inProgressCount: works.where(isTopicWorkInProgress).length,
      totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
    );

TopicSnapshot _snapshot(List<TopicAlbum> albums) => (
  works: [for (final a in albums) ...a.works],
  autoAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.author || a.kind == TopicKind.tag) a,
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

Future<void> _pumpDetail(
  WidgetTester tester, {
  required TopicRepository repo,
  required List<TopicAlbum> albums,
  required String albumId,
  double width = 360,
  double height = 900,
  double scaler = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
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
        initialSnapshot: _snapshot(albums),
        initialAlbumId: albumId,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

TopicRepository _makeRepo([TopicScopeConfig scope = const TopicScopeConfig()]) {
  final settings = <String, dynamic>{
    topicScopeConfigPrefsKey: scope.toJson(),
  };
  return TopicRepository(settings: settings, onSave: () {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Map<String, String>> rawTranslations;

  setUpAll(() {
    final raw =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    rawTranslations = {
      for (final e in raw.entries)
        e.key: (e.value as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, v.toString()),
        ),
    };
    AppTranslation.translations = {
      'zh_CN': rawTranslations['zh_CN']!,
      'zh_TW': rawTranslations['zh_TW']!,
      'en_US': rawTranslations['en_US']!,
    };
  });

  final nowMs = DateTime.now().millisecondsSinceEpoch;
  final dayMs = 86400000;

  testWidgets('360dp reading smart topic hides banner/stats and first card <= 160dp', (
    tester,
  ) async {
    final works = [
      for (var i = 0; i < 105; i++)
        _work(
          i,
          progress: i < 20
              ? TopicReadProgress.reading
              : TopicReadProgress.reading,
          totalReadSeconds: i < 20 ? 1800 : 60,
          historyEp: i < 20 ? 4 : 1,
          historyPage: i < 20 ? 10 : 1,
          lastReadAtMs: i < 20 ? nowMs - i * 3600000 : nowMs - 45 * dayMs,
        ),
    ];
    final album = _album('auto:smart:progress-reading', TopicKind.smart, works);
    final repo = _makeRepo();

    await _pumpDetail(
      tester,
      repo: repo,
      albums: [album],
      albumId: album.id,
      width: 360,
      height: 1000,
    );

    expect(find.byKey(const ValueKey('topic_album_header_banner')), findsNothing);
    expect(find.byKey(const ValueKey('topic_album_stats_panel')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_album_compact_summary_bar')),
      findsOneWidget,
    );
    expect(find.textContaining('105'), findsWidgets);

    final bodyRect = tester.getRect(find.byType(Scaffold).first);
    final appBarRect = tester.getRect(find.byType(AppBar).first);
    final bodyTop = appBarRect.bottom;
    expect(bodyRect.width, 360);

    final firstCard = find.byKey(const ValueKey('topic_work_local@0'));
    expect(firstCard, findsOneWidget);
    final cardTop = tester.getTopLeft(firstCard).dy;
    final offsetFromBodyTop = cardTop - bodyTop;
    expect(
      offsetFromBodyTop,
      lessThanOrEqualTo(160),
      reason: 'First card top ($cardTop) - body top ($bodyTop) = $offsetFromBodyTop',
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('5 perspectives default, filter, persist, and do not reset style', (
    tester,
  ) async {
    final works = [
      _work(1, progress: TopicReadProgress.reading, totalReadSeconds: 1800, lastReadAtMs: nowMs - dayMs),
      _work(2, progress: TopicReadProgress.reading, totalReadSeconds: 900, lastReadAtMs: nowMs - 45 * dayMs, userRating: 4.5),
      _work(3, progress: TopicReadProgress.reading, totalReadSeconds: 60, historyEp: 1, historyPage: 1, lastReadAtMs: nowMs - 2 * dayMs, addedAtMs: nowMs - dayMs),
      _work(4, progress: TopicReadProgress.unread, totalReadSeconds: 0, lastReadAtMs: null, addedAtMs: nowMs),
      _work(5, progress: TopicReadProgress.finished, totalReadSeconds: 3600, lastReadAtMs: nowMs - 10 * dayMs),
    ];
    final album = _album('custom:p', TopicKind.custom, works);
    final initialScope = const TopicScopeConfig().copyWith(
      albumViewById: {
        album.id: const TopicAlbumViewOverride(style: TopicHubCardStyle.grid),
      },
    );
    final repo = _makeRepo(initialScope);

    await _pumpDetail(tester, repo: repo, albums: [album], albumId: album.id);

    // Has active reading work -> defaults to continueReading (only work 1)
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@4')), findsNothing);

    // Switch to highlights (1, 2, 5)
    await tester.tap(find.byKey(const ValueKey('topic_album_perspective_highlights')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@2')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@5')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@3')), findsNothing);
    expect(find.byKey(const ValueKey('topic_work_local@4')), findsNothing);

    // Switch to backlog (3, 4)
    final backlogChip = find.byKey(const ValueKey('topic_album_perspective_backlog'));
    await tester.ensureVisible(backlogChip);
    await tester.pumpAndSettle();
    await tester.tap(backlogChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@3')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@4')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsNothing);

    // Switch to recall (2)
    final recallChip = find.byKey(const ValueKey('topic_album_perspective_recall'));
    await tester.ensureVisible(recallChip);
    await tester.pumpAndSettle();
    await tester.tap(recallChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@2')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsNothing);

    // Switch to all (1..5)
    final allChip = find.byKey(const ValueKey('topic_album_perspective_all'));
    await tester.ensureVisible(allChip);
    await tester.pumpAndSettle();
    await tester.tap(allChip);
    await tester.pumpAndSettle();
    for (var i = 1; i <= 5; i++) {
      expect(find.byKey(ValueKey('topic_work_local@$i')), findsOneWidget);
    }

    final saved = repo.loadScope().albumViewById[album.id]!;
    expect(saved.perspective, TopicAlbumPerspective.all);
    expect(saved.style, TopicHubCardStyle.grid);

    // No active reading works -> defaults to all
    final noReadingAlbum = _album('custom:none', TopicKind.custom, [works[3], works[4]]);
    final repo2 = _makeRepo();
    await _pumpDetail(tester, repo: repo2, albums: [noReadingAlbum], albumId: noReadingAlbum.id);
    expect(find.byKey(const ValueKey('topic_work_local@4')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@5')), findsOneWidget);
  });

  testWidgets('compact summary bar across 4 categories, metric tap, expand & detailed stats', (
    tester,
  ) async {
    final baseWorks = [
      _work(
        1,
        progress: TopicReadProgress.reading,
        totalReadSeconds: 1800,
        lastReadAtMs: nowMs - dayMs,
        commentCount: 2,
        lastCommentExcerpt: 'Great chapter!',
        lastCommentedAtMs: nowMs - 1000,
        userRating: 4.5,
        inFavorite: true,
        author: 'Bob',
      ),
      _work(
        2,
        progress: TopicReadProgress.reading,
        totalReadSeconds: 900,
        lastReadAtMs: nowMs - 40 * dayMs,
        author: 'Bob',
      ),
      _work(
        3,
        progress: TopicReadProgress.unread,
        totalReadSeconds: 0,
        author: 'Carol',
      ),
    ];

    // 1. Reading smart
    final readingAlbum = _album('auto:smart:progress-reading', TopicKind.smart, baseWorks);
    final repo = _makeRepo();
    await _pumpDetail(tester, repo: repo, albums: [readingAlbum], albumId: readingAlbum.id);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_active_reading')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_dormant')), findsOneWidget);

    // Tap dormant metric -> switches to recall perspective
    final dormantMetric = find.byKey(const ValueKey('topic_album_summary_metric_dormant'));
    await tester.ensureVisible(dormantMetric);
    await tester.pumpAndSettle();
    await tester.tap(dormantMetric);
    await tester.pumpAndSettle();
    expect(repo.loadScope().albumViewById[readingAlbum.id]?.perspective, TopicAlbumPerspective.recall);
    expect(find.byKey(const ValueKey('topic_work_local@2')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsNothing);

    // Expand summary -> shows comment excerpt, comments button, full stats, detailed stats toggle
    await tester.tap(find.byKey(const ValueKey('topic_album_summary_toggle')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Great chapter!'), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_open_comments_subpage')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_open_stats_subpage')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_toggle_detailed_stats')), findsOneWidget);

    // Toggle detailed stats -> reveals full _statsPanel
    await tester.tap(find.byKey(const ValueKey('topic_album_toggle_detailed_stats')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_stats_panel')), findsOneWidget);

    // 2. Author
    final authorAlbum = _album('auto:author:Bob', TopicKind.author, baseWorks);
    await _pumpDetail(tester, repo: _makeRepo(), albums: [authorAlbum], albumId: authorAlbum.id);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_works')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_started')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_read_time')), findsOneWidget);

    // 3. Tag
    final tagAlbum = _album('auto:tag:campus', TopicKind.tag, baseWorks);
    await _pumpDetail(tester, repo: _makeRepo(), albums: [tagAlbum], albumId: tagAlbum.id);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_to_read')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_favorites')), findsOneWidget);

    // 4. Custom
    final customAlbum = _album('custom:c', TopicKind.custom, baseWorks);
    await _pumpDetail(tester, repo: _makeRepo(), albums: [customAlbum], albumId: customAlbum.id);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_works')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_album_summary_metric_active_reading')), findsOneWidget);
  });

  testWidgets('filter & organize sheet persists sort, groupBy and filters', (
    tester,
  ) async {
    final works = [
      _work(1, progress: TopicReadProgress.reading, inFavorite: true, lastReadAtMs: nowMs - dayMs),
      _work(2, progress: TopicReadProgress.reading, inFavorite: false, lastReadAtMs: nowMs - 2 * dayMs),
    ];
    final album = _album('custom:sheet', TopicKind.custom, works);
    final repo = _makeRepo();
    await _pumpDetail(tester, repo: repo, albums: [album], albumId: album.id);

    await tester.tap(find.byKey(const ValueKey('topic_album_filter_sheet_button')));
    await tester.pumpAndSettle();

    // Secondary filter: favorited
    await tester.tap(find.byKey(const ValueKey('topic_album_filter_favorited')));
    await tester.pumpAndSettle();

    // Change groupBy to readingDepth
    await tester.tap(find.byKey(const ValueKey('topic_album_group_by')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('By reading depth').last);
    await tester.pumpAndSettle();

    // Change sort to title
    await tester.tap(find.byKey(const ValueKey('topic_album_sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title').last);
    await tester.pumpAndSettle();

    final saved = repo.loadScope().albumViewById[album.id]!;
    expect(saved.groupBy, TopicAlbumGroupBy.readingDepth);
    expect(saved.sort, TopicAlbumSort.title);

    // Dismiss sheet and verify filter applied
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_favorited')))).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@2')), findsNothing);
  });

  testWidgets('80 mixed-depth works auto-group in all view, fallback expand, and paginate 60', (
    tester,
  ) async {
    // Case A: has reading works -> only depth:reading expanded by default
    final worksA = [
      for (var i = 0; i < 65; i++)
        _work(i, progress: TopicReadProgress.reading, totalReadSeconds: 1800, lastReadAtMs: nowMs - i * 60000),
      for (var i = 65; i < 75; i++)
        _work(i, progress: TopicReadProgress.reading, totalReadSeconds: 900, lastReadAtMs: nowMs - 45 * dayMs),
      for (var i = 75; i < 80; i++)
        _work(i, progress: TopicReadProgress.unread, totalReadSeconds: 0),
    ];
    final albumA = _album('custom:bigA', TopicKind.custom, worksA);
    final repoA = _makeRepo();
    await _pumpDetail(tester, repo: repoA, albums: [albumA], albumId: albumA.id, width: 768, height: 1400);

    await tester.tap(find.byKey(const ValueKey('topic_album_perspective_all')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('topic_group_header_readingDepth_depth:reading')), findsOneWidget);
    // Dormant is collapsed so work 65 should not be visible
    expect(find.byKey(const ValueKey('topic_work_local@65')), findsNothing);

    // Scroll to load more button inside the 65-item reading group
    final loadMore = find.byKey(const ValueKey('topic_album_load_more'));
    await tester.scrollUntilVisible(
      loadMore,
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(loadMore, findsOneWidget);
    await tester.tap(loadMore);
    await tester.pumpAndSettle();
    // After loading more, the last reading work (local@64) and collapsed dormant header become reachable
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('topic_work_local@64')),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byKey(const ValueKey('topic_work_local@64')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('topic_group_header_readingDepth_depth:dormant')),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byKey(const ValueKey('topic_group_header_readingDepth_depth:dormant')), findsOneWidget);

    // Case B: no reading works -> first non-empty group (depth:dormant) is expanded
    final worksB = [
      for (var i = 0; i < 40; i++)
        _work(i, progress: TopicReadProgress.reading, totalReadSeconds: 900, lastReadAtMs: nowMs - 45 * dayMs),
      for (var i = 40; i < 80; i++)
        _work(i, progress: TopicReadProgress.unread, totalReadSeconds: 0),
    ];
    final albumB = _album('custom:bigB', TopicKind.custom, worksB);
    await _pumpDetail(tester, repo: _makeRepo(), albums: [albumB], albumId: albumB.id, width: 768, height: 1400);
    expect(find.byKey(const ValueKey('topic_group_header_readingDepth_depth:dormant')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_work_local@0')), findsOneWidget);
  });

  testWidgets('responsive matrix 360/420/768/1024 x 1.0/1.3 zero overflow and no BackdropFilter', (
    tester,
  ) async {
    final works = [
      for (var i = 0; i < 12; i++)
        _work(
          i,
          progress: i.isEven ? TopicReadProgress.reading : TopicReadProgress.unread,
          totalReadSeconds: i.isEven ? 1800 : 0,
          lastReadAtMs: i.isEven ? nowMs - dayMs : null,
          commentCount: i == 0 ? 1 : 0,
          lastCommentExcerpt: i == 0 ? 'Nice!' : null,
        ),
    ];
    final album = _album('auto:smart:progress-reading', TopicKind.smart, works);
    for (final width in [360.0, 420.0, 768.0, 1024.0]) {
      for (final scaler in [1.0, 1.3]) {
        await _pumpDetail(
          tester,
          repo: _makeRepo(),
          albums: [album],
          albumId: album.id,
          width: width,
          height: 900,
          scaler: scaler,
        );
        expect(tester.takeException(), isNull, reason: 'width=$width scaler=$scaler');
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
      }
    }
  });

  test('15 new translation keys exist exactly once in all 3 locales', () {
    const newKeys = [
      'By reading depth',
      'Highlights',
      'Backlog',
      'Recall',
      'Active reading',
      'Skimmed',
      'Started',
      'To read',
      'Filter & organize',
      'Detailed stats',
      'Load more',
      'Follow perspective default',
      'Reset topic defaults',
      'Updates available',
      'View updates',
    ];
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in newKeys) {
      final count = RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length;
      expect(count, 3, reason: 'Expected 3 occurrences (one per locale) for "$key", got $count');
      for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
        expect(rawTranslations[locale]!.containsKey(key), isTrue, reason: 'Missing "$key" in $locale');
      }
    }
  });
}
