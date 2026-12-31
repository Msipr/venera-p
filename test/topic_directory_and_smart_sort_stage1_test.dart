import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const int _dayMs = 86400000;
final int _nowMs = DateTime(2026, 12, 29, 12).millisecondsSinceEpoch;

TopicWorkItem _work(
  String key, {
  int readSeconds = 0,
  bool favorite = false,
  bool finished = false,
  bool reading = false,
  int? lastReadAtMs,
  int? addedAtMs,
  String cover = '',
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover,
  author: 'Author $key',
  inFavorite: favorite,
  inHistory: readSeconds > 0 || finished || reading,
  readProgress: finished
      ? TopicReadProgress.finished
      : reading
      ? TopicReadProgress.reading
      : TopicReadProgress.unread,
  totalReadSeconds: readSeconds,
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.tag,
  List<TopicWorkItem>? works,
  int? totalReadSeconds,
  bool isPinned = false,
  int? lastActivityMs,
}) {
  final list =
      works ??
      [
        _work(
          'srcA@${id}_0',
          readSeconds: 600,
          lastReadAtMs: _nowMs - 2 * _dayMs,
        ),
      ];
  return TopicAlbum(
    id: id,
    title: title,
    kind: kind,
    works: list,
    favoriteCount: list.where((w) => w.inFavorite).length,
    totalReadSeconds:
        totalReadSeconds ??
        list.fold<int>(0, (sum, w) => sum + w.totalReadSeconds),
    isPinned: isPinned,
    lastActivityMs: lastActivityMs,
  );
}

TopicSnapshot _buildHubSnapshot() {
  final tags = <TopicAlbum>[
    // Large topics / active reading / backlog diversity
    for (var i = 0; i < 22; i++)
      _album(
        i < 12 ? 'auto:tag:srcA:female:tag$i' : 'auto:tag:srcB:genre:tag$i',
        'Tag $i',
        kind: TopicKind.tag,
        works: [
          for (var j = 0; j < (i < 3 ? 6 : (i < 10 ? 3 : 1)); j++)
            _work(
              '${i < 12 ? 'srcA' : 'srcB'}@t${i}_$j',
              readSeconds: i < 5
                  ? 2400
                  : i < 12
                  ? 300
                  : 0,
              reading: i < 4 && j < 2,
              favorite: j.isEven,
              lastReadAtMs: i < 8
                  ? _nowMs - (i + 1) * _dayMs
                  : i < 14
                  ? _nowMs - 20 * _dayMs
                  : _nowMs - 60 * _dayMs,
              addedAtMs: i < 6
                  ? _nowMs - (i + 1) * _dayMs
                  : i < 12
                  ? _nowMs - 15 * _dayMs
                  : i < 18
                  ? _nowMs - 45 * _dayMs
                  : null,
            ),
        ],
      ),
  ];
  final authors = <TopicAlbum>[
    for (var i = 0; i < 22; i++)
      _album(
        'auto:author:auth$i',
        'Author $i',
        kind: TopicKind.author,
        isPinned: i == 0,
        works: [
          for (var j = 0; j < (i < 2 ? 20 : (i < 8 ? 5 : (i < 16 ? 2 : 1))); j++)
            _work(
              'srcA@a${i}_$j',
              readSeconds: i < 6 ? 1200 : 0,
              reading: i < 3 && j == 0,
              lastReadAtMs: i < 10 ? _nowMs - 3 * _dayMs : null,
              addedAtMs: i < 10 ? _nowMs - 5 * _dayMs : null,
            ),
        ],
      ),
  ];
  final custom = <TopicAlbum>[
    for (var i = 0; i < 3; i++)
      _album(
        'custom:c$i',
        'Custom $i',
        kind: TopicKind.custom,
        works: [
          _work(
            'srcA@c${i}_0',
            readSeconds: 1800 * (3 - i),
            reading: i == 0,
            lastReadAtMs: _nowMs - (i + 1) * _dayMs,
            addedAtMs: _nowMs - (i + 1) * _dayMs,
          ),
        ],
      ),
  ];
  return (
    works: [for (final a in [...tags, ...authors, ...custom]) ...a.works],
    autoAlbums: [...tags, ...authors],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: custom,
    knownKeys: const <String>{},
    aliasLookup: const <String, String>{},
    candidates: const <TopicCandidateComic>[],
  );
}

List<({String sourceKey, String parent, List<TopicAlbum> albums})>
_makeSourceGroups(TopicSnapshot snapshot) {
  final tagAlbums = snapshot.autoAlbums.where((a) => a.kind == TopicKind.tag);
  return [
    (
      sourceKey: 'srcA',
      parent: 'female',
      albums: tagAlbums.where((a) => a.id.startsWith('auto:tag:srcA:')).toList(),
    ),
    (
      sourceKey: 'srcB',
      parent: 'genre',
      albums: tagAlbums.where((a) => a.id.startsWith('auto:tag:srcB:')).toList(),
    ),
  ];
}

TopicRepository _makeRepo([TopicScopeConfig scope = const TopicScopeConfig()]) {
  return TopicRepository(
    settings: <String, dynamic>{topicScopeConfigPrefsKey: scope.toJson()},
    onSave: () {},
  );
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  TopicSnapshot? snapshot,
  double width = 390,
  double height = 900,
  double scaler = 1.0,
  String navKey = 'topic_nav_tag',
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  final snap = snapshot ?? _buildHubSnapshot();
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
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
        initialSnapshot: snap,
        sourceParentGroupsOverride: _makeSourceGroups(snap),
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  final nav = find.byKey(ValueKey(navKey));
  if (nav.evaluate().isNotEmpty) {
    await tester.ensureVisible(nav);
    await tester.pumpAndSettle();
    await tester.tap(nav);
    await tester.pumpAndSettle();
  }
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

  group('Phase 14-3c smart sorts & persistence', () {
    test('primary and secondary sort lists partition all enum values', () {
      final combined = [
        ...kPrimaryTopicHubAlbumSorts,
        ...kSecondaryTopicHubAlbumSorts,
      ];
      expect(kPrimaryTopicHubAlbumSorts.length, 4);
      expect(combined.toSet().length, TopicHubAlbumSort.values.length);
      expect(combined.toSet(), TopicHubAlbumSort.values.toSet());
    });

    test('activeReading ranks by reading depth count, ignoring skimmed & dormant', () {
      final manyReading = _album(
        'many_reading',
        'Many Reading',
        works: [
          _work('r1', reading: true, readSeconds: 600, lastReadAtMs: _nowMs - _dayMs),
          _work('r2', reading: true, readSeconds: 600, lastReadAtMs: _nowMs - 2 * _dayMs),
          _work('r3', reading: true, readSeconds: 600, lastReadAtMs: _nowMs - 3 * _dayMs),
        ],
      );
      final skimmedAndDormant = _album(
        'skimmed_dormant',
        'Skimmed & Dormant',
        works: [
          // Skimmed (<= 180s, not marked reading)
          _work('s1', readSeconds: 60, lastReadAtMs: _nowMs - _dayMs),
          _work('s2', readSeconds: 120, lastReadAtMs: _nowMs - _dayMs),
          // Dormant/shelved (last read > 30 days ago, > 180s)
          _work('d1', readSeconds: 900, lastReadAtMs: _nowMs - 90 * _dayMs),
          _work('d2', readSeconds: 900, lastReadAtMs: _nowMs - 90 * _dayMs),
        ],
      );
      final oneReading = _album(
        'one_reading',
        'One Reading',
        works: [
          _work('o1', reading: true, readSeconds: 600, lastReadAtMs: _nowMs - _dayMs),
        ],
      );
      final pinned = _album(
        'pinned_zero',
        'Pinned Zero',
        isPinned: true,
        works: [_work('p1')],
      );

      final sorted = sortTopicHubAlbums(
        [skimmedAndDormant, oneReading, manyReading, pinned],
        TopicHubAlbumSort.activeReading,
        nowMs: _nowMs,
      );
      expect(
        sorted.map((a) => a.id).toList(),
        ['pinned_zero', 'many_reading', 'one_reading', 'skimmed_dormant'],
      );
    });

    test('backlogVolume puts 6-work unread/skimmed album ahead of 1-work 0s snippet', () {
      final bigBacklog = _album(
        'big_backlog',
        'Big Backlog',
        works: [
          for (var i = 0; i < 6; i++)
            _work('b$i', readSeconds: i.isEven ? 0 : 90),
        ],
      );
      final tinySnippet = _album(
        'tiny_snippet',
        'Tiny Snippet',
        works: [_work('t0', readSeconds: 0)],
      );
      final cleared = _album(
        'cleared',
        'Cleared',
        works: [
          _work('c0', finished: true, readSeconds: 1200, lastReadAtMs: _nowMs - _dayMs),
        ],
      );

      final sorted = sortTopicHubAlbums(
        [cleared, tinySnippet, bigBacklog],
        TopicHubAlbumSort.backlogVolume,
        nowMs: _nowMs,
      );
      expect(
        sorted.map((a) => a.id).toList(),
        ['big_backlog', 'tiny_snippet', 'cleared'],
      );
    });

    test('avgReadTime applies Bayesian smoothing (workCount + 2)', () {
      // 5 works / 3000s -> smoothed = 3000 / 7 = 428.57s (avgReadSeconds = 428)
      final fiveWorks = _album(
        'five_works',
        'Five Works',
        works: [for (var i = 0; i < 5; i++) _work('f$i', readSeconds: 600)],
        totalReadSeconds: 3000,
      );
      // 1 work / 900s -> smoothed = 900 / 3 = 300s
      final singleOutlier = _album(
        'single_outlier',
        'Single Outlier',
        works: [_work('s0', readSeconds: 900)],
        totalReadSeconds: 900,
      );

      final metricsFive = summarizeTopicAlbumDirectoryMetrics(fiveWorks, _nowMs);
      final metricsSingle = summarizeTopicAlbumDirectoryMetrics(
        singleOutlier,
        _nowMs,
      );
      expect(metricsFive.avgReadSeconds, 428);
      expect(metricsSingle.avgReadSeconds, 300);

      final sorted = sortTopicHubAlbums(
        [singleOutlier, fiveWorks],
        TopicHubAlbumSort.avgReadTime,
        nowMs: _nowMs,
      );
      expect(sorted.map((a) => a.id).toList(), ['five_works', 'single_outlier']);
    });

    test('recentlyAdded sorts by max positive addedAtMs desc and puts missing last', () {
      final newest = _album(
        'newest',
        'Newest',
        works: [
          _work('n1', addedAtMs: _nowMs - 2 * _dayMs),
          _work('n2', addedAtMs: _nowMs - 40 * _dayMs),
        ],
      );
      final older = _album(
        'older',
        'Older',
        works: [_work('o1', addedAtMs: _nowMs - 15 * _dayMs)],
      );
      final missing = _album(
        'missing',
        'Missing',
        works: [_work('m1', addedAtMs: null)],
      );
      final zeroTs = _album(
        'zero_ts',
        'Zero',
        works: [_work('z1', addedAtMs: 0)],
      );

      final sorted = sortTopicHubAlbums(
        [missing, older, zeroTs, newest],
        TopicHubAlbumSort.recentlyAdded,
        nowMs: _nowMs,
      );
      expect(sorted.map((a) => a.id).take(2).toList(), ['newest', 'older']);
      expect(sorted.map((a) => a.id).skip(2).toSet(), {'missing', 'zero_ts'});
    });

    test('hubAlbumSortByNav JSON roundtrips all 4 new sorts', () {
      const cfg = TopicScopeConfig(
        hubAlbumSortByNav: {
          'nav:custom': TopicHubAlbumSort.activeReading,
          'nav:tag': TopicHubAlbumSort.backlogVolume,
          'nav:author': TopicHubAlbumSort.avgReadTime,
          'nav:smart': TopicHubAlbumSort.recentlyAdded,
        },
      );
      final decoded = TopicScopeConfig.fromJson(cfg.toJson());
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:custom'),
        TopicHubAlbumSort.activeReading,
      );
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:tag'),
        TopicHubAlbumSort.backlogVolume,
      );
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:author'),
        TopicHubAlbumSort.avgReadTime,
      );
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:smart'),
        TopicHubAlbumSort.recentlyAdded,
      );
    });
  });

  group('Phase 14-3c directory bucket index', () {
    void verifyInvariant(
      List<TopicAlbum> input,
      List<TopicHubDirectoryBucket> buckets,
    ) {
      final flattened = [for (final b in buckets) ...b.albums];
      expect(buckets.every((b) => b.albums.isNotEmpty), isTrue);
      expect(flattened.length, input.length);
      expect(
        flattened.map((a) => a.id).toSet(),
        input.map((a) => a.id).toSet(),
      );
      var expectedStart = 0;
      for (final b in buckets) {
        expect(b.startIndex, expectedStart);
        expectedStart += b.albums.length;
      }
    }

    test('all 5 sort categories produce expected non-empty buckets with zero drop/dup', () {
      final albums = [
        _album(
          'active_large_recent',
          'A',
          works: [
            for (var i = 0; i < 20; i++)
              _work(
                'a$i',
                reading: i < 2,
                readSeconds: 600,
                lastReadAtMs: _nowMs - 2 * _dayMs,
                addedAtMs: _nowMs - 2 * _dayMs,
              ),
          ],
          totalReadSeconds: 12000,
        ),
        _album(
          'backlog_high_med_30d',
          'B',
          works: [
            for (var i = 0; i < 6; i++)
              _work(
                'b$i',
                readSeconds: i == 0 ? 2000 : 0,
                lastReadAtMs: i == 0 ? _nowMs - 15 * _dayMs : null,
                addedAtMs: _nowMs - 15 * _dayMs,
              ),
          ],
          totalReadSeconds: 2000,
        ),
        _album(
          'backlog_low_light_earlier',
          'C',
          works: [
            _work(
              'c0',
              readSeconds: 120,
              lastReadAtMs: _nowMs - 60 * _dayMs,
              addedAtMs: _nowMs - 60 * _dayMs,
            ),
            _work(
              'c1',
              readSeconds: 120,
              lastReadAtMs: _nowMs - 60 * _dayMs,
              addedAtMs: _nowMs - 60 * _dayMs,
            ),
          ],
          totalReadSeconds: 240,
        ),
        _album(
          'clear_single_unknown',
          'D',
          works: [
            _work('d0', finished: true, readSeconds: 0, lastReadAtMs: null, addedAtMs: null),
          ],
          totalReadSeconds: 0,
        ),
      ];

      // 1. activeReading
      final activeSorted = sortTopicHubAlbums(
        albums,
        TopicHubAlbumSort.activeReading,
        nowMs: _nowMs,
      );
      final activeBuckets = buildTopicHubDirectoryBuckets(
        activeSorted,
        sort: TopicHubAlbumSort.activeReading,
        nowMs: _nowMs,
      );
      verifyInvariant(activeSorted, activeBuckets);
      expect(activeBuckets.map((b) => b.id).toList(), [
        'dir:active',
        'dir:other',
      ]);

      // 2. backlogVolume / leastRead
      final backlogSorted = sortTopicHubAlbums(
        albums,
        TopicHubAlbumSort.backlogVolume,
        nowMs: _nowMs,
      );
      final backlogBuckets = buildTopicHubDirectoryBuckets(
        backlogSorted,
        sort: TopicHubAlbumSort.backlogVolume,
        nowMs: _nowMs,
      );
      verifyInvariant(backlogSorted, backlogBuckets);
      expect(backlogBuckets.map((b) => b.id).toList(), [
        'dir:backlog_high',
        'dir:backlog_low',
        'dir:backlog_clear',
      ]);

      // 3. readingTime / avgReadTime
      final rtSorted = sortTopicHubAlbums(
        albums,
        TopicHubAlbumSort.avgReadTime,
        nowMs: _nowMs,
      );
      final rtBuckets = buildTopicHubDirectoryBuckets(
        rtSorted,
        sort: TopicHubAlbumSort.avgReadTime,
        nowMs: _nowMs,
      );
      verifyInvariant(rtSorted, rtBuckets);
      expect(rtBuckets.map((b) => b.id).toList(), [
        'dir:rt_long',
        'dir:rt_medium',
        'dir:rt_light',
        'dir:rt_unread',
      ]);

      // 4. recentlyAdded
      final addedSorted = sortTopicHubAlbums(
        albums,
        TopicHubAlbumSort.recentlyAdded,
        nowMs: _nowMs,
      );
      final addedBuckets = buildTopicHubDirectoryBuckets(
        addedSorted,
        sort: TopicHubAlbumSort.recentlyAdded,
        nowMs: _nowMs,
      );
      verifyInvariant(addedSorted, addedBuckets);
      expect(addedBuckets.map((b) => b.id).toList(), [
        'dir:time_7d',
        'dir:time_30d',
        'dir:time_earlier',
        'dir:time_unknown',
      ]);

      // 5. recommended / workCount
      final wcSorted = sortTopicHubAlbums(
        albums,
        TopicHubAlbumSort.workCount,
        nowMs: _nowMs,
      );
      final wcBuckets = buildTopicHubDirectoryBuckets(
        wcSorted,
        sort: TopicHubAlbumSort.workCount,
        nowMs: _nowMs,
      );
      verifyInvariant(wcSorted, wcBuckets);
      expect(wcBuckets.map((b) => b.id).toList(), [
        'dir:vol_large',
        'dir:vol_medium',
        'dir:vol_small',
        'dir:vol_single',
      ]);
    });
  });

  group('Phase 14-3c inline drawer & directory UI', () {
    testWidgets('inline arrow drawer starts collapsed, expands primary/secondary sorts, persists, and collapses on tab switch', (
      tester,
    ) async {
      final repo = _makeRepo();
      await _pumpHub(tester, repo: repo, width: 390, navKey: 'topic_nav_tag');

      expect(
        find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_hub_expanded_controls')),
        findsNothing,
      );

      // Expand inline drawer.
      await tester.tap(
        find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_hub_expanded_controls')),
        findsOneWidget,
      );
      for (final sort in kPrimaryTopicHubAlbumSorts) {
        expect(
          find.byKey(ValueKey('topic_hub_quick_sort_${sort.name}')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey('topic_hub_quick_sort_avgReadTime')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('topic_hub_inline_group_smart')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_hub_inline_source_all')),
        findsOneWidget,
      );

      // Expand "More sorts" and pick avgReadTime.
      final moreToggle = find.byKey(
        const ValueKey('topic_hub_more_sorts_toggle'),
      );
      await tester.ensureVisible(moreToggle);
      await tester.pumpAndSettle();
      await tester.tap(moreToggle);
      await tester.pumpAndSettle();
      final avgChip = find.byKey(
        const ValueKey('topic_hub_quick_sort_avgReadTime'),
      );
      expect(avgChip, findsOneWidget);
      await tester.ensureVisible(avgChip);
      await tester.pumpAndSettle();
      await tester.tap(avgChip);
      await tester.pumpAndSettle();
      expect(
        repo.loadScope().hubAlbumSortByNav['nav:tag'],
        TopicHubAlbumSort.avgReadTime,
      );

      // Inline source chip filters tag list cleanly.
      final srcChip = find.byKey(const ValueKey('topic_hub_inline_source_srcA'));
      await tester.ensureVisible(srcChip);
      await tester.pumpAndSettle();
      await tester.tap(srcChip);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic_hub_inline_source_all')),
      );
      await tester.pumpAndSettle();

      // Switching nav tab auto-collapses drawer.
      final authorNav = find.byKey(const ValueKey('topic_nav_author'));
      await tester.ensureVisible(authorNav);
      await tester.pumpAndSettle();
      await tester.tap(authorNav);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_hub_expanded_controls')),
        findsNothing,
      );

      // Verify sort popup menu also exposes all 11 sorts.
      await tester.tap(find.byKey(const ValueKey('topic_hub_album_sort')));
      await tester.pumpAndSettle();
      for (final sort in TopicHubAlbumSort.values) {
        expect(
          find.byKey(ValueKey('topic_hub_sort_${sort.name}')),
          findsOneWidget,
        );
      }
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('directory preset renders index bar, collapsible sections, navigates to detail, and switches back', (
      tester,
    ) async {
      final repo = _makeRepo();
      await _pumpHub(tester, repo: repo, width: 420, height: 1000, navKey: 'topic_nav_tag');

      // Initially classic grouped view.
      expect(find.byKey(const ValueKey('topic_hub_directory_view')), findsNothing);
      expect(find.byKey(const ValueKey('topic_grouped_list')), findsOneWidget);

      // Switch to Directory preset.
      await tester.tap(find.byKey(const ValueKey('topic_hub_preset_button')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('topic_preset_opt_directory')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('topic_hub_directory_view')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_directory_index_bar')),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Toggle a section collapsed then expanded.
      final sectionFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'topic_directory_section_',
            ),
      );
      expect(sectionFinder, findsWidgets);
      await tester.tap(sectionFinder.first);
      await tester.pumpAndSettle();
      await tester.tap(sectionFinder.first);
      await tester.pumpAndSettle();

      // Tap an index chip (scrolls to the target bucket).
      final indexChipFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'topic_directory_index_',
            ),
      );
      expect(indexChipFinder, findsWidgets);
      await tester.ensureVisible(indexChipFinder.last);
      await tester.pumpAndSettle();
      await tester.tap(indexChipFinder.last);
      await tester.pumpAndSettle();

      // Jump back to the first bucket and tap a visible directory row -> opens topic detail.
      await tester.ensureVisible(indexChipFinder.first);
      await tester.pumpAndSettle();
      await tester.tap(indexChipFinder.first);
      await tester.pumpAndSettle();
      final rowFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('topic_album_'),
      );
      expect(rowFinder, findsWidgets);
      await tester.ensureVisible(rowFinder.first);
      await tester.pumpAndSettle();
      await tester.tap(rowFinder.first);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_album_compact_summary_bar')),
        findsOneWidget,
      );

      // Return and switch back to classic preset -> restores grouped list.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_hub_preset_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_preset_opt_classic')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_hub_directory_view')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('topic_grouped_list')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('320/360/420/768/1024dp x 1.0/1.3x matrix with drawer expanded & directory view has zero overflow', (
      tester,
    ) async {
      final dirScope = const TopicScopeConfig(
        hubVisualPreset: TopicHubVisualPreset.directory,
        hubAlbumSortByNav: {'nav:tag': TopicHubAlbumSort.activeReading},
      );
      for (final width in [320.0, 360.0, 420.0, 768.0, 1024.0]) {
        for (final scaler in [1.0, 1.3]) {
          final repo = _makeRepo(dirScope);
          await _pumpHub(
            tester,
            repo: repo,
            width: width,
            height: 900,
            scaler: scaler,
            navKey: 'topic_nav_tag',
          );
          await tester.tap(
            find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
          );
          await tester.pumpAndSettle();
          final moreToggle = find.byKey(
            const ValueKey('topic_hub_more_sorts_toggle'),
          );
          await tester.ensureVisible(moreToggle);
          await tester.pumpAndSettle();
          await tester.tap(moreToggle);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'width=$width scaler=$scaler',
          );
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(
            find.byKey(const ValueKey('topic_hub_directory_view')),
            findsOneWidget,
          );
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('Phase 14-3c translation keys', () {
    test('new keys exist once per locale and Recently added is not duplicated', () {
      const addedKeys = [
        'Active reading first',
        'Backlog volume',
        'Average read time',
        'More sorts',
        'Other topics',
        'Large backlog',
        'Small backlog',
        'Backlog cleared',
        'Avg',
      ];
      final raw = File('assets/translation.json').readAsStringSync();
      for (final key in [...addedKeys, 'Recently added']) {
        final count = RegExp(
          '"${RegExp.escape(key)}"\\s*:',
        ).allMatches(raw).length;
        expect(count, 3, reason: 'Expected 3 occurrences for "$key", got $count');
        for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
          expect(
            rawTranslations[locale]!.containsKey(key),
            isTrue,
            reason: 'Missing "$key" in $locale',
          );
        }
      }
    });
  });
}
