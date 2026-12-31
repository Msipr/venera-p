import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

void main() {
  const day = 86400000;
  final nowMs = DateTime(2026, 6, 15, 12, 0).millisecondsSinceEpoch;

  TopicWorkItem work(
    String key, {
    String? title,
    String? author,
    bool inFavorite = false,
    bool inHistory = false,
    bool hasProgress = false,
    int totalReadSeconds = 0,
    int? lastReadAtMs,
    int? addedAtMs,
    TopicReadProgress readProgress = TopicReadProgress.unread,
    int? historyEp,
    int? historyPage,
    int? historyMaxPage,
    double? userRating,
    int commentCount = 0,
  }) => TopicWorkItem(
    workKey: key,
    memberKeys: [key],
    title: title ?? key,
    author: author,
    inFavorite: inFavorite,
    inHistory: inHistory,
    hasProgress: hasProgress,
    totalReadSeconds: totalReadSeconds,
    lastReadAtMs: lastReadAtMs,
    addedAtMs: addedAtMs,
    readProgress: readProgress,
    historyEp: historyEp,
    historyPage: historyPage,
    historyMaxPage: historyMaxPage,
    userRating: userRating,
    commentCount: commentCount,
  );

  List<TopicWorkItem> buildFixture() => [
    // reading (recent deep reads)
    work(
      'eh@r_old',
      title: 'Reading Old',
      author: 'Alice',
      inFavorite: true,
      inHistory: true,
      hasProgress: true,
      totalReadSeconds: 900,
      lastReadAtMs: nowMs - 5 * day,
      addedAtMs: nowMs - 10 * day,
      readProgress: TopicReadProgress.reading,
      historyEp: 3,
      commentCount: 2,
    ),
    work(
      'eh@r_new',
      title: 'Reading New',
      author: 'Alice',
      inHistory: true,
      hasProgress: true,
      totalReadSeconds: 300,
      lastReadAtMs: nowMs - 1 * day,
      addedAtMs: nowMs - 2 * day,
      readProgress: TopicReadProgress.reading,
      historyEp: 2,
      userRating: 4.0,
    ),
    // dormant (>= 30 days)
    work(
      'eh@d_rated_low',
      title: 'Dormant Low',
      author: 'Bob',
      inHistory: true,
      totalReadSeconds: 1200,
      lastReadAtMs: nowMs - 40 * day,
      readProgress: TopicReadProgress.reading,
      userRating: 3.0,
    ),
    work(
      'eh@d_rated_high',
      title: 'Dormant High',
      author: 'Bob',
      inFavorite: true,
      inHistory: true,
      totalReadSeconds: 400,
      lastReadAtMs: nowMs - 60 * day,
      readProgress: TopicReadProgress.reading,
      userRating: 5.0,
    ),
    work(
      'eh@d_unrated',
      title: 'Dormant Unrated',
      author: 'Carol',
      inHistory: true,
      totalReadSeconds: 2000,
      lastReadAtMs: nowMs - 50 * day,
      readProgress: TopicReadProgress.reading,
      commentCount: 1,
    ),
    // skimmed
    work(
      'eh@s_mid',
      title: 'Skimmed Mid',
      author: 'Alice',
      inHistory: true,
      totalReadSeconds: 40,
      lastReadAtMs: nowMs - 2 * day,
      addedAtMs: nowMs - 7 * day,
      readProgress: TopicReadProgress.reading,
      historyEp: 1,
      historyPage: 1,
    ),
    // finished
    work(
      'eh@f_done',
      title: 'Finished One',
      author: 'Dave',
      inFavorite: true,
      inHistory: true,
      hasProgress: true,
      totalReadSeconds: 3600,
      lastReadAtMs: nowMs - 15 * day,
      readProgress: TopicReadProgress.finished,
      userRating: 4.5,
      commentCount: 3,
    ),
    // unread
    work(
      'eh@u_new',
      title: 'Unread New',
      inFavorite: true,
      addedAtMs: nowMs - 1 * day,
    ),
    work('eh@u_no_added', title: 'Unread No Added', inFavorite: true),
  ];

  group('Phase 14-2a perspective defaults & override persistence', () {
    test('resolveDefaultTopicAlbumPerspective chooses continueReading iff reading exists', () {
      final fixture = buildFixture();
      expect(
        resolveDefaultTopicAlbumPerspective(fixture, nowMs),
        TopicAlbumPerspective.continueReading,
      );
      final noReading = fixture
          .where((w) => topicWorkDepth(w, nowMs) != TopicWorkDepth.reading)
          .toList();
      expect(
        resolveDefaultTopicAlbumPerspective(noReading, nowMs),
        TopicAlbumPerspective.all,
      );
      expect(
        resolveDefaultTopicAlbumPerspective(const [], nowMs),
        TopicAlbumPerspective.all,
      );
    });

    test('TopicAlbumPerspective tryParse / toValue handles valid and invalid values', () {
      for (final p in TopicAlbumPerspective.values) {
        expect(TopicAlbumPerspective.tryParse(p.toValue()), p);
      }
      expect(TopicAlbumPerspective.tryParse(null), isNull);
      expect(TopicAlbumPerspective.tryParse('unknown'), isNull);
      expect(TopicAlbumPerspective.tryParse(123), isNull);
    });

    test('TopicAlbumViewOverride persists perspective cleanly without isEmpty false-positive', () {
      const onlyPerspective = TopicAlbumViewOverride(
        perspective: TopicAlbumPerspective.backlog,
      );
      expect(onlyPerspective.isEmpty, isFalse);

      final json = onlyPerspective.toJson();
      expect(json['perspective'], 'backlog');

      final parsed = TopicAlbumViewOverride.fromJson(json);
      expect(parsed, isNotNull);
      expect(parsed!.perspective, TopicAlbumPerspective.backlog);
      expect(parsed, onlyPerspective);
      expect(parsed.hashCode, onlyPerspective.hashCode);

      final cleared = onlyPerspective.copyWith(perspective: null);
      expect(cleared.perspective, isNull);
      expect(cleared.isEmpty, isTrue);

      final legacy = TopicAlbumViewOverride.fromJson({'sort': 'title'});
      expect(legacy, isNotNull);
      expect(legacy!.perspective, isNull);
      expect(legacy.toJson().containsKey('perspective'), isFalse);

      final withInvalid = TopicAlbumViewOverride.fromJson({
        'perspective': 'invalid_mode',
      });
      expect(withInvalid, isNull);
    });
  });

  group('Phase 14-2a applyTopicAlbumPerspective', () {
    test('filters and sorts all 5 perspectives as specified', () {
      final works = buildFixture();

      expect(
        applyTopicAlbumPerspective(
          works,
          perspective: TopicAlbumPerspective.continueReading,
          nowMs: nowMs,
        ).map((w) => w.workKey).toList(),
        ['eh@r_new', 'eh@r_old'],
      );

      expect(
        applyTopicAlbumPerspective(
          works,
          perspective: TopicAlbumPerspective.highlights,
          nowMs: nowMs,
        ).map((w) => w.workKey).toList(),
        [
          'eh@f_done',
          'eh@d_unrated',
          'eh@d_rated_low',
          'eh@r_old',
          'eh@d_rated_high',
          'eh@r_new',
        ],
      );

      expect(
        applyTopicAlbumPerspective(
          works,
          perspective: TopicAlbumPerspective.backlog,
          nowMs: nowMs,
        ).map((w) => w.workKey).toList(),
        ['eh@u_new', 'eh@s_mid', 'eh@u_no_added'],
      );

      expect(
        applyTopicAlbumPerspective(
          works,
          perspective: TopicAlbumPerspective.recall,
          nowMs: nowMs,
        ).map((w) => w.workKey).toList(),
        ['eh@d_rated_high', 'eh@d_rated_low', 'eh@d_unrated'],
      );

      final all = applyTopicAlbumPerspective(
        works,
        perspective: TopicAlbumPerspective.all,
        nowMs: nowMs,
      );
      expect(all.length, works.length);
      expect(all.first.workKey, 'eh@r_new');
      expect(all.last.workKey, 'eh@u_no_added');

      // sortOverride delegates to sortTopicAlbumWorks after filtering
      final override = applyTopicAlbumPerspective(
        works,
        perspective: TopicAlbumPerspective.highlights,
        nowMs: nowMs,
        sortOverride: TopicAlbumSort.title,
      );
      expect(override.length, 6);
      expect(override.first.workKey, 'eh@d_rated_high');
      expect(override.last.workKey, 'eh@r_old');
    });
  });

  group('Phase 14-2a readingDepth grouping', () {
    test('groups in fixed 5-layer order, omits empty layers, preserves relative order', () {
      final works = buildFixture();
      final groups = groupTopicAlbumWorks(
        works,
        TopicAlbumGroupBy.readingDepth,
        nowMs: nowMs,
      );
      expect(groups.map((g) => g.id).toList(), [
        'depth:reading',
        'depth:dormant',
        'depth:skimmed',
        'depth:finished',
        'depth:unread',
      ]);
      // Relative order inside reading preserved (r_old before r_new)
      expect(
        groups.first.works.map((w) => w.workKey).toList(),
        ['eh@r_old', 'eh@r_new'],
      );
      final flattened = [for (final g in groups) ...g.works];
      expect(flattened.length, works.length);
      expect(flattened.map((w) => w.workKey).toSet().length, works.length);

      // Empty layers omitted
      final onlyUnreadAndReading = [works.first, works.last];
      final partial = groupTopicAlbumWorks(
        onlyUnreadAndReading,
        TopicAlbumGroupBy.readingDepth,
        nowMs: nowMs,
      );
      expect(partial.map((g) => g.id).toList(), [
        'depth:reading',
        'depth:unread',
      ]);

      expect(defaultCollapsedReadingDepthGroupIds(59), isEmpty);
      expect(defaultCollapsedReadingDepthGroupIds(60), {
        'depth:skimmed',
        'depth:dormant',
        'depth:finished',
        'depth:unread',
      });
    });
  });

  group('Phase 14-2a buildTopicAlbumCompactSummary', () {
    test('produces exact metrics for readingSmart, author, tag and custom albums', () {
      final works = buildFixture();
      final expectedDepth = countTopicWorkDepths(works, nowMs);

      final readingSmart = TopicAlbum(
        id: 'auto:smart:progress-reading',
        title: 'In progress',
        kind: TopicKind.smart,
        works: works,
      );
      final rs = buildTopicAlbumCompactSummary(readingSmart, nowMs: nowMs);
      expect(rs.category, TopicAlbumSummaryCategory.readingSmart);
      expect(rs.depthCounts.total, expectedDepth.total);
      expect(rs.collapsedMetrics.map((m) => m.id).toList(), [
        'active_reading',
        'recent_7d',
        'dormant',
      ]);
      expect(rs.collapsedMetrics[0].labelKey, 'Active reading');
      expect(rs.collapsedMetrics[0].count, expectedDepth.reading);
      expect(
        rs.collapsedMetrics[0].targetPerspective,
        TopicAlbumPerspective.continueReading,
      );
      expect(rs.collapsedMetrics[1].count, 3); // r_old (5d), r_new (1d), s_mid (2d)
      expect(rs.collapsedMetrics[2].count, expectedDepth.dormant);
      expect(
        rs.collapsedMetrics[2].targetPerspective,
        TopicAlbumPerspective.recall,
      );
      expect(rs.expandedMetrics.map((m) => m.id).toList(), [
        'skimmed',
        'finished',
        'comments',
      ]);
      expect(rs.totalCommentCount, 6);

      final authorAlbum = TopicAlbum(
        id: 'auto:author:alice',
        title: 'Alice',
        kind: TopicKind.author,
        works: works,
      );
      final au = buildTopicAlbumCompactSummary(authorAlbum, nowMs: nowMs);
      expect(au.category, TopicAlbumSummaryCategory.author);
      expect(au.collapsedMetrics.map((m) => m.id).toList(), [
        'works',
        'started',
        'read_time',
      ]);
      expect(au.collapsedMetrics[1].count, works.length - expectedDepth.unread);
      expect(au.expandedMetrics.map((m) => m.id).toList(), [
        'avg_rating',
        'favorites',
        'longest_work',
      ]);
      expect(au.expandedMetrics[0].doubleValue, closeTo(4.125, 1e-6));
      expect(au.expandedMetrics[2].textValue, 'Finished One');

      final tagAlbum = TopicAlbum(
        id: 'auto:tag:action',
        title: 'action',
        kind: TopicKind.tag,
        works: works,
      );
      final tg = buildTopicAlbumCompactSummary(tagAlbum, nowMs: nowMs);
      expect(tg.category, TopicAlbumSummaryCategory.tag);
      expect(tg.collapsedMetrics.map((m) => m.id).toList(), [
        'works',
        'to_read',
        'favorites',
      ]);
      expect(
        tg.collapsedMetrics[1].count,
        expectedDepth.unread + expectedDepth.skimmed,
      );
      expect(
        tg.collapsedMetrics[1].targetPerspective,
        TopicAlbumPerspective.backlog,
      );
      expect(tg.expandedMetrics.map((m) => m.id).toList(), [
        'recent_30d',
        'top_authors',
      ]);
      expect(tg.expandedMetrics[0].count, 4); // r_old, r_new, s_mid, f_done
      expect(tg.expandedMetrics[1].textValue, 'Alice / Bob');

      // Custom album with finished > 0
      final customWithFinished = TopicAlbum(
        id: 'custom:1',
        title: 'Custom',
        kind: TopicKind.custom,
        works: works,
      );
      final cu1 = buildTopicAlbumCompactSummary(customWithFinished, nowMs: nowMs);
      expect(cu1.category, TopicAlbumSummaryCategory.custom);
      expect(cu1.collapsedMetrics.map((m) => m.id).toList(), [
        'works',
        'finished_ratio',
        'last_activity',
      ]);
      expect(cu1.collapsedMetrics[1].doubleValue, closeTo(1 / 9, 1e-6));

      // Custom album with finished == 0 falls back to active_reading + targetPerspective
      final noFinished = works
          .where((w) => w.readProgress != TopicReadProgress.finished)
          .toList();
      final customNoFinished = TopicAlbum(
        id: 'custom:2',
        title: 'Custom No Fin',
        kind: TopicKind.custom,
        works: noFinished,
      );
      final cu2 = buildTopicAlbumCompactSummary(customNoFinished, nowMs: nowMs);
      expect(cu2.collapsedMetrics.map((m) => m.id).toList(), [
        'works',
        'active_reading',
        'last_activity',
      ]);
      expect(
        cu2.collapsedMetrics[1].targetPerspective,
        TopicAlbumPerspective.continueReading,
      );
      expect(cu2.expandedMetrics.map((m) => m.id).toList(), [
        'unread',
        'skimmed',
        'comments',
      ]);

      // Other smart albums fall back to custom category
      final otherSmart = TopicAlbum(
        id: 'auto:smart:high-rated',
        title: 'High rated',
        kind: TopicKind.smart,
        works: [work('eh@only_unread')],
      );
      final os = buildTopicAlbumCompactSummary(otherSmart, nowMs: nowMs);
      expect(os.category, TopicAlbumSummaryCategory.custom);
      expect(os.collapsedMetrics.map((m) => m.id).toList(), [
        'works',
        'active_reading',
      ]); // last_activity omitted when no valid timestamp
    });
  });
}
