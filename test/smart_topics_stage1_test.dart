import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicSourceEntry _entry({
  String key = 'a@1',
  bool inHistory = true,
  bool hasProgress = true,
  int secs = 60,
  int? cc,
  int? ep,
  int? page,
  int? maxPage,
  int? group,
  Set<String> readEpisode = const {},
}) {
  final i = key.indexOf('@');
  return TopicSourceEntry(
    sourceKey: key.substring(0, i),
    comicId: key.substring(i + 1),
    inHistory: inHistory,
    hasProgress: hasProgress,
    totalReadSeconds: secs,
    meta: cc == null
        ? null
        : ComicMetaRecord(
            sourceKey: key.substring(0, i),
            comicId: key.substring(i + 1),
            chapterCount: cc,
            sourceTier: kTierDetail,
          ),
    historyEp: ep,
    historyPage: page,
    historyMaxPage: maxPage,
    historyGroup: group,
    historyReadEpisode: readEpisode,
  );
}

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int last = 0,
  int secs = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  inHistory: progress != TopicReadProgress.unread,
  hasProgress: progress != TopicReadProgress.unread,
  totalReadSeconds: secs,
  lastReadAtMs: last,
  readProgress: progress,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('progress matrix', () {
    test('unread/single finished/mid/last/grouped/cc-null', () {
      expect(
        resolveEntryReadProgress(
          _entry(inHistory: false, hasProgress: false, secs: 0),
        ),
        TopicReadProgress.unread,
      );
      expect(
        resolveEntryReadProgress(_entry(cc: 1, ep: 1, page: 10, maxPage: 10)),
        TopicReadProgress.finished,
      );
      expect(
        resolveEntryReadProgress(_entry(cc: 5, ep: 2, page: 10, maxPage: 10)),
        TopicReadProgress.reading,
      );
      expect(
        resolveEntryReadProgress(_entry(cc: 5, ep: 5, page: 10, maxPage: 10)),
        TopicReadProgress.finished,
      );
      expect(
        resolveEntryReadProgress(
          _entry(
            cc: 3,
            ep: 1,
            page: 10,
            maxPage: 10,
            group: 2,
            readEpisode: {'1-1', '1-2', '2-1', 'bad', '0-1'},
          ),
        ),
        TopicReadProgress.finished,
      );
      // cc null never finished even at last page of last known ep.
      expect(
        resolveEntryReadProgress(_entry(ep: 99, page: 10, maxPage: 10)),
        TopicReadProgress.reading,
      );
    });

    test('alias aggregate finished > reading > unread', () {
      final works = buildTopicWorks(
        [
          _entry(key: 'a@1', cc: 1, ep: 1, page: 5, maxPage: 5),
          _entry(key: 'b@1', cc: 9, ep: 1, page: 1, maxPage: 5),
        ],
        scope: const TopicScopeConfig(),
        aliasLookup: const {'a@1': 'work1', 'b@1': 'work1'},
      );
      expect(works.single.readProgress, TopicReadProgress.finished);
    });
  });

  group('buildSmartTopics', () {
    test('progress/time/month order, excluded, empty omitted', () {
      final works = [
        _work('a@old', last: 100, secs: 999),
        _work('a@new', last: 200, secs: 1),
        _work('a@unread', progress: TopicReadProgress.unread),
        _work('a@done', progress: TopicReadProgress.finished, last: 150),
      ];
      final stats = {
        'a@old': const TopicWorkTimeStats(
          last7dLastReadAtMs: 100,
          lastWeekLastReadAtMs: 100,
          monthLastReadAtMs: {'2026-08': 100, '2026-09': 100},
        ),
        'a@new': const TopicWorkTimeStats(
          last7dLastReadAtMs: 200,
          monthLastReadAtMs: {'2026-09': 200},
        ),
      };
      final albums = buildSmartTopics(
        works,
        scope: const TopicScopeConfig(),
        timeStatsByWorkKey: stats,
      );
      final byId = {for (final a in albums) a.id: a};
      expect(byId.keys, [
        'auto:smart:progress-reading',
        'auto:smart:progress-unread',
        'auto:smart:progress-finished',
        'auto:smart:recent-7d',
        'auto:smart:last-week',
        'auto:smart:month-2026-09',
        'auto:smart:month-2026-08',
      ]);
      // Time order preserved, not _workSort (old has more seconds).
      expect(byId['auto:smart:progress-reading']!.works.map((w) => w.workKey), [
        'a@new',
        'a@old',
      ]);
      expect(byId['auto:smart:month-2026-09']!.works.map((w) => w.workKey), [
        'a@new',
        'a@old',
      ]);
      expect(byId['auto:smart:month-2026-08']!.works.map((w) => w.workKey), [
        'a@old',
      ]);
      final excluded = buildSmartTopics(
        works,
        scope: const TopicScopeConfig(
          excludedAlbumIds: ['auto:smart:recent-7d'],
        ),
        timeStatsByWorkKey: stats,
      );
      expect(
        excluded.map((a) => a.id),
        isNot(contains('auto:smart:recent-7d')),
      );
    });
  });

  group('hub + hero', () {
    TopicSnapshot snapshot() {
      final smart = TopicAlbum(
        id: 'auto:smart:progress-reading',
        title: 'In progress',
        kind: TopicKind.smart,
        works: [_work('a@1', last: 10, secs: 60)],
      );
      return (
        works: smart.works,
        autoAlbums: const [],
        smartAlbums: [smart],
        customAlbums: const [],
        knownKeys: {'a@1'},
        aliasLookup: const {},
        candidates: const [],
      );
    }

    testWidgets('smart nav, localized title, no convert, discover/search', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: TopicRepository(settings: <String, dynamic>{}),
            initialSnapshot: snapshot(),
          ),
        ),
      );
      await tester.pump();
      // Discover includes smart.
      expect(find.text('In progress'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('topic_nav_smart')));
      await tester.pump();
      // SmartTopics-4: default workbench hero, then classic list
      // keeps the canonical album key and no convert button.
      expect(
        find.byKey(const ValueKey('topic_smart_workbench')),
        findsOneWidget,
      );
      expect(find.text('In progress'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('topic_smart_mode_list')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('topic_album_auto:smart:progress-reading')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_convert_auto:smart:progress-reading')),
        findsNothing,
      );
      // Search finds smart by localized title.
      await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('topic_search_field')),
        'In progress',
      );
      await tester.pump();
      expect(
        find.byKey(
          const ValueKey('topic_search_album_auto:smart:progress-reading'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    test('patch preserves readProgress', () {
      final w = _work(
        'a@1',
        progress: TopicReadProgress.finished,
      ).copyTitleForTest();
      final patched = patchTopicWorkFromMeta(w, {
        'a@1': const ComicMetaRecord(
          sourceKey: 'a',
          comicId: '1',
          title: 'Real',
          cover: 'c.jpg',
        ),
      });
      expect(patched.readProgress, TopicReadProgress.finished);
    });

    test('hero locked smart topic hits, no silent fallback', () {
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomTopic,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomTopic,
          heroRandomTopicId: 'auto:smart:progress-reading',
          heroCarouselCount: 10,
        ),
        randomSeed: 7,
        topicSnapshot: snapshot(),
      );
      expect(list.map((e) => e.title), ['Work a@1']);
      expect(list.single.groupName, 'In progress');
    });
  });

  test('translation new keys in three zones, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[zone] as Map<String, dynamic>;
      for (final key in [
        'Unread',
        'Last 7 days',
        'Last week',
        'Smart topics',
        'Read in',
        'Finished',
        'In progress',
      ]) {
        expect(map.containsKey(key), isTrue, reason: '$zone $key');
        expect('"$key":'.allMatches(raw).length, greaterThanOrEqualTo(1));
      }
    }
    // Duplicate keys would collapse in jsonDecode; count raw per zone
    // for a new key: exactly 3 occurrences total.
    expect('"Smart topics":'.allMatches(raw).length, 3);
    expect('"Unread":'.allMatches(raw).length, 3);
  });
}

extension on TopicWorkItem {
  TopicWorkItem copyTitleForTest() => TopicWorkItem(
    workKey: workKey,
    memberKeys: memberKeys,
    title: 'https://example.com/x',
    cover: '',
    inHistory: inHistory,
    hasProgress: hasProgress,
    totalReadSeconds: totalReadSeconds,
    lastReadAtMs: lastReadAtMs,
    readProgress: readProgress,
  );
}
