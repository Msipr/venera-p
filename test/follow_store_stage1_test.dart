import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

TopicWorkItem work(
  String key, {
  Set<String> tags = const {},
  int? historyEp,
  int? chapterCount,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'T-$key',
  cover: 'c-$key',
  canonicalTags: tags,
  historyEp: historyEp,
  chapterCount: chapterCount,
);

TopicAlbum album(String id, List<TopicWorkItem> works) => TopicAlbum(
  id: id,
  title: id,
  kind: TopicKind.custom,
  works: works,
  favoriteCount: 0,
  inProgressCount: 0,
  totalReadSeconds: 0,
);

List<FollowChapterEntry> chapters(int n, {int from = 1}) => [
  for (var i = from; i < from + n; i++)
    FollowChapterEntry(id: '$i', title: 'Ch $i'),
];

void main() {
  group('engine', () {
    test('positiveMs damaged json does not throw', () {
      final def = CustomTopicDefinition.fromJson({
        'id': 'custom:x',
        'title': 'X',
        'mode': 'rule',
        'historyFromMs': '2026-01-01',
        'historyToMs': true,
      });
      expect(def, isNotNull);
      expect(def!.historyFromMs, isNull);
      expect(def.historyToMs, isNull);
    });

    test('extra/excluded member keys in rule mode + envelope', () {
      final works = [
        work('eh@1', tags: {'campus'}),
        work('eh@2'),
        work('eh@3', tags: {'campus'}),
      ];
      final def = CustomTopicDefinition(
        id: 'custom:r',
        title: 'R',
        mode: CustomTopicMode.rule,
        includeTags: const ['campus'],
        extraMemberKeys: const ['eh@2'],
        excludedMemberKeys: const ['eh@3'],
      );
      final out = evaluateCustomTopic(def, works);
      expect(out.works.map((w) => w.workKey), ['eh@1', 'eh@2']);

      final onlyExtra = evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'custom:e',
          title: 'E',
          mode: CustomTopicMode.rule,
          extraMemberKeys: ['eh@2'],
        ),
        works,
      );
      expect(onlyExtra.works.map((w) => w.workKey), ['eh@2']);

      final json = exportTopicsEnvelopeJson(topics: [def], exportedAtMs: 1);
      expect(jsonDecode(json)['version'], 1);
      final back = importTopicsEnvelopeJson(json).topics.single;
      expect(back.extraMemberKeys, ['eh@2']);
      expect(back.excludedMemberKeys, ['eh@3']);
      final legacy = CustomTopicDefinition.fromJson({
        'id': 'custom:l',
        'title': 'L',
        'mode': 'rule',
      })!;
      expect(legacy.extraMemberKeys, isEmpty);
      expect(legacy.excludedMemberKeys, isEmpty);
    });

    test('follow config defaults, clamps, resolve whitelist/blacklist', () {
      const config = TopicFollowConfig();
      expect(config.catchUpReminderEnabled, isFalse);
      expect(config.homeHeroIncludeCatchUp, isFalse);
      expect(config.homeHeroTakeover, isTrue);
      expect(config.homeBadgeIndicator, isTrue);
      expect(config.dailyCheckHour, 0);
      expect(config.dailyCheckMinute, 0);
      final clamped = TopicFollowConfig.fromJson({
        'intervalHours': 9999,
        'dailyCheckHour': 99,
        'dailyCheckMinute': -5,
        'entryCooldownMinutes': 1,
        'catchUpMinUnreadChapters': 0,
        'followedTopicIds': [' a ', 'a', ''],
      });
      expect(clamped.intervalHours, 720);
      expect(clamped.dailyCheckHour, 23);
      expect(clamped.dailyCheckMinute, 0);
      expect(clamped.entryCooldownMinutes, 1);
      expect(clamped.catchUpMinUnreadChapters, 1);
      expect(clamped.followedTopicIds, ['a']);
      expect(TopicFollowConfig.fromJson(config.toJson()), config);
      final scope = TopicScopeConfig.fromJson(
        const TopicScopeConfig(
          followConfig: TopicFollowConfig(followedTopicIds: ['t1']),
        ).toJson(),
      );
      expect(scope.followConfig.followedTopicIds, ['t1']);
      expect(const TopicScopeConfig().followConfig.followedTopicIds, isEmpty);

      final a = album('t1', [work('eh@1'), work('eh@2'), work('eh@3')]);
      final filtered = resolveFollowedWorksForAlbum(
        a,
        const TopicFollowConfig(
          includedWorkKeysByTopicId: {
            't1': ['eh@1', 'eh@2'],
          },
          excludedWorkKeysByTopicId: {
            't1': ['eh@2'],
          },
        ),
      );
      expect(filtered.map((w) => w.workKey), ['eh@1']);
    });
  });

  group('diff and catch-up', () {
    test('first baseline, chapter/page/time signals, no repeat', () {
      final base = diffFollowWorkSnapshot(
        previous: null,
        sourceKey: 'eh',
        comicId: '1',
        maxPage: 24,
        chapters: chapters(2),
        updateTime: '2026-01-01 10:00',
        nowMs: 1000,
      );
      expect(base.event, isNull);

      final grown = diffFollowWorkSnapshot(
        previous: base.snapshot,
        sourceKey: 'eh',
        comicId: '1',
        maxPage: 32,
        chapters: chapters(3),
        updateTime: '2026-01-02 10:00',
        nowMs: 2000,
      );
      expect(grown.event, isNotNull);
      expect(grown.event!.hasNewChapters, isTrue);
      expect(grown.event!.hasPageChange, isTrue);
      expect(grown.event!.hasTimeChange, isTrue);
      expect(grown.event!.newChapters.map((c) => c.title), ['Ch 3']);
      expect(grown.event!.oldMaxPage, 24);
      expect(grown.event!.newMaxPage, 32);

      final again = diffFollowWorkSnapshot(
        previous: grown.snapshot,
        sourceKey: 'eh',
        comicId: '1',
        maxPage: 32,
        chapters: chapters(3),
        updateTime: '2026-01-02 10:00',
        nowMs: 3000,
      );
      expect(again.event, isNull);

      final unknown = diffFollowWorkSnapshot(
        previous: grown.snapshot,
        sourceKey: 'eh',
        comicId: '1',
        chaptersKnown: false,
        nowMs: 4000,
      );
      expect(unknown.event, isNull);
      expect(unknown.snapshot.chapters.length, 3);
      expect(unknown.snapshot.chapterCount, 3);

      final pageNull = diffFollowWorkSnapshot(
        previous: base.snapshot,
        sourceKey: 'eh',
        comicId: '1',
        maxPage: 0,
        chapters: chapters(2),
        updateTime: '2026-01-01 10:00',
        nowMs: 5000,
      );
      expect(pageNull.event, isNull);
    });

    test('extract flat/grouped incl empty group', () {
      expect(
        extractFollowChapters(
          const ComicChapters({'1': 'A', '2': 'B'}),
        ).map((c) => c.key),
        ['1', '2'],
      );
      final grouped = extractFollowChapters(
        const ComicChapters.grouped({
          'main': {'1': 'A'},
          'empty': {},
          'extra': {'1': 'X'},
        }),
      );
      expect(grouped.map((c) => c.key), ['main::1', 'extra::1']);
      expect(extractFollowChapters(null), isEmpty);
      expect(extractFollowChapters(const ComicChapters.grouped({})), isEmpty);
    });

    test('catch-up 100 read 15 -> 85, all read -> null, fallback', () {
      final snap = FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '1',
        chapters: chapters(100),
      );
      final item = computeFollowCatchUpItem(
        work: work('eh@1'),
        snapshot: snap,
        readEpisodeKeys: {for (var i = 1; i <= 15; i++) '$i'},
      );
      expect(item!.unreadChapters, 85);
      expect(item.nextUnreadChapterTitle, 'Ch 16');
      expect(item.latestChapterTitle, 'Ch 100');
      expect(
        computeFollowCatchUpItem(
          work: work('eh@1'),
          snapshot: snap,
          readEpisodeKeys: {for (var i = 1; i <= 100; i++) '$i'},
        ),
        isNull,
      );
      final fallback = computeFollowCatchUpItem(
        work: work('eh@1', historyEp: 3),
        snapshot: const FollowWorkSnapshot(
          sourceKey: 'eh',
          comicId: '1',
          chapterCount: 10,
        ),
      );
      expect(fallback!.unreadChapters, 7);
    });
  });

  group('store sqlite', () {
    test('missing db queries do not create file; write/seen/revision', () {
      final dir = Directory.systemTemp.createTempSync('follow_store_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/follow_update_snapshot.db';
      final store = FollowUpdateStore.forTesting(dbPath: path);
      expect(store.getWorkSnapshot('eh', '1'), isNull);
      expect(store.getAllSnapshots(), isEmpty);
      expect(store.listEvents(), isEmpty);
      expect(store.countUnseenEvents(), 0);
      expect(File(path).existsSync(), isFalse);

      final rev0 = store.revision.value;
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        chapters: chapters(2),
        nowMs: 1000,
      );
      expect(File(path).existsSync(), isTrue);
      final grown = store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        chapters: chapters(3),
        nowMs: 2000,
      );
      expect(grown.event!.id, isNotNull);
      expect(store.countUnseenEvents(), 1);
      expect(
        store.listEvents(unseenOnly: true).single.newChapters.single.title,
        'Ch 3',
      );
      expect(store.getWorkSnapshot('eh', '1')!.chapterCount, 3);
      expect(store.revision.value, greaterThan(rev0));

      store.markEventSeen(grown.event!.id!);
      expect(store.countUnseenEvents(), 0);
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        chapters: chapters(4),
        nowMs: 3000,
      );
      expect(store.countUnseenEvents(), 1);
      store.markWorkEventsSeen('eh', '1');
      expect(store.countUnseenEvents(), 0);
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        chapters: chapters(5),
        nowMs: 4000,
      );
      store.markAllEventsSeen();
      expect(store.countUnseenEvents(), 0);
      store.deleteWorkSnapshot('eh', '1');
      expect(store.getWorkSnapshot('eh', '1'), isNull);
      store.dispose();
    });
  });

  group('scheduler', () {
    test('daily window due once per day', () {
      const config = TopicFollowConfig(followedTopicIds: ['t1']);
      final day1 = DateTime(2026, 1, 2, 0, 5).millisecondsSinceEpoch;
      final due = evaluateFollowCheckDue(
        config: config,
        trigger: FollowCheckTrigger.homeEnter,
        nowMs: day1,
      );
      expect(due.due, isTrue);
      expect(due.triggeredDailyWindow, isTrue);
      final again = evaluateFollowCheckDue(
        config: config,
        trigger: FollowCheckTrigger.homeEnter,
        nowMs: DateTime(2026, 1, 2, 0, 10).millisecondsSinceEpoch,
        lastRunAtMs: day1,
        lastDailyRunAtMs: day1,
      );
      expect(again.due, isFalse);
      final nextDay = evaluateFollowCheckDue(
        config: config,
        trigger: FollowCheckTrigger.topicEnter,
        nowMs: DateTime(2026, 1, 3, 0, 1).millisecondsSinceEpoch,
        lastRunAtMs: day1,
        lastDailyRunAtMs: day1,
      );
      expect(nextDay.due, isTrue);
      expect(nextDay.triggeredDailyWindow, isTrue);
      expect(
        evaluateFollowCheckDue(
          config: const TopicFollowConfig(),
          trigger: FollowCheckTrigger.manual,
          nowMs: day1,
        ).due,
        isFalse,
      );
      final manual = evaluateFollowCheckDue(
        config: config,
        trigger: FollowCheckTrigger.manual,
        nowMs: day1,
        lastRunAtMs: day1,
        lastDailyRunAtMs: day1,
      );
      expect(manual.due, isTrue);
      expect(manual.ignoreWorkCooldown, isTrue);
    });

    test(
      'dedupe across topics, retry, failure, manual force, cancel',
      () async {
        final dir = Directory.systemTemp.createTempSync('follow_sched_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final store = FollowUpdateStore.forTesting(
          dbPath: '${dir.path}/follow_update_snapshot.db',
        );
        var calls = 0;
        final scheduler = FollowUpdateScheduler(
          store: store,
          retryDelay: Duration.zero,
          fetcher: (source, id) async {
            calls++;
            if (id == 'flaky' && calls < 3) return null;
            if (id == 'bad') return null;
            return FollowFetchedDetails(chapters: chapters(2));
          },
        );
        const config = TopicFollowConfig(followedTopicIds: ['t1', 't2']);
        final albums = [
          album('t1', [work('eh@1'), work('local@9')]),
          album('t2', [work('eh@1')]),
        ];
        final summary = await scheduler.run(
          albums: albums,
          config: config,
          trigger: FollowCheckTrigger.timer,
          nowMs: 100000,
        );
        expect(calls, 1);
        expect(summary.checkedCount, 1);
        expect(summary.skippedCount, 1);

        // Cooldown skip, then manual force.
        final cooled = await scheduler.run(
          albums: albums,
          config: config,
          trigger: FollowCheckTrigger.timer,
          nowMs: 101000,
        );
        expect(cooled.checkedCount, 0);
        final forced = await scheduler.run(
          albums: albums,
          config: config,
          trigger: FollowCheckTrigger.manual,
          nowMs: 102000,
        );
        expect(forced.checkedCount, 1);

        // Retry success + total failure writes no snapshot.
        calls = 0;
        final retrySummary = await scheduler.run(
          albums: [
            album('t1', [work('eh@flaky'), work('eh@bad')]),
          ],
          config: const TopicFollowConfig(followedTopicIds: ['t1']),
          trigger: FollowCheckTrigger.manual,
          nowMs: 200000,
        );
        expect(retrySummary.checkedCount, 1);
        expect(retrySummary.failedCount, 1);
        expect(store.getWorkSnapshot('eh', 'bad'), isNull);
        expect(store.getWorkSnapshot('eh', 'flaky'), isNotNull);

        // Cancel mid-run.
        final slow = FollowUpdateScheduler(
          store: store,
          retryDelay: Duration.zero,
          maxConcurrency: 1,
          fetcher: (source, id) async {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return FollowFetchedDetails(chapters: chapters(1));
          },
        );
        final future = slow.run(
          albums: [
            album('t1', [for (var i = 0; i < 5; i++) work('eh@c$i')]),
          ],
          config: const TopicFollowConfig(followedTopicIds: ['t1']),
          trigger: FollowCheckTrigger.manual,
          nowMs: 300000,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        slow.cancel();
        final cancelled = await future;
        expect(cancelled.cancelled, isTrue);
        expect(cancelled.checkedCount, lessThan(5));
        store.dispose();
      },
    );
  });
}
