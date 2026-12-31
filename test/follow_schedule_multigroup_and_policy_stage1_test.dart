import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  setUpAll(() => AppTranslation.translations = {});

  group('TopicFollowWorkRule flexible schedule & ignoredChapterGroups', () {
    test('JSON roundtrip, clamps, dedupe/sort, and legacy compat', () {
      const rule = TopicFollowWorkRule(
        workCooldownHours: 336,
        scheduleType: TopicFollowScheduleType.weekly,
        scheduleWeekdays: [5, 4, 4, 0, 8],
        scheduleMonthDay: 31,
        scheduleCheckHour: 8,
        ignoredChapterGroups: [' 番外篇 ', '番外篇', '', '单行本'],
      );
      final roundtrip = TopicFollowWorkRule.fromJson(rule.toJson());
      expect(roundtrip.workCooldownHours, 336);
      expect(roundtrip.scheduleType, TopicFollowScheduleType.weekly);
      expect(roundtrip.scheduleWeekdays, [4, 5]);
      expect(roundtrip.scheduleMonthDay, 31);
      expect(roundtrip.scheduleCheckHour, 8);
      expect(roundtrip.ignoredChapterGroups, ['番外篇', '单行本']);
      expect(roundtrip, rule);
      expect(roundtrip.hashCode, rule.hashCode);

      // Extended upper bound: 8760h (365d).
      expect(
        TopicFollowWorkRule.fromJson({'workCooldownHours': 99999})
            .workCooldownHours,
        8760,
      );
      expect(
        const TopicFollowWorkRule().copyWith(workCooldownHours: 720)
            .workCooldownHours,
        720,
      );

      // Legacy JSON without new fields deserializes cleanly.
      final legacy = TopicFollowWorkRule.fromJson({'workCooldownHours': 24});
      expect(legacy.scheduleType, isNull);
      expect(legacy.scheduleWeekdays, isNull);
      expect(legacy.scheduleMonthDay, isNull);
      expect(legacy.scheduleCheckHour, isNull);
      expect(legacy.ignoredChapterGroups, isNull);
      expect(legacy.isEmpty, isFalse);

      // Empty schedule fields keep isEmpty == true.
      expect(
        const TopicFollowWorkRule(
          scheduleWeekdays: [],
          ignoredChapterGroups: [],
        ).isEmpty,
        isTrue,
      );
    });

    test('setWorkIgnoredChapterGroup consolidates aliases and restores', () {
      const base = TopicFollowConfig(
        workRulesByKey: {
          'alias:g1': TopicFollowWorkRule(
            workCooldownHours: 168,
            ignoredChapterGroups: ['单行本'],
          ),
        },
      );
      final ignored = setWorkIgnoredChapterGroup(
        base,
        workKey: 'jm@100',
        groupName: '番外篇',
        ignored: true,
        aliases: const ['alias:g1', 'eh@200'],
      );
      expect(ignored.workRulesByKey.containsKey('alias:g1'), isFalse);
      expect(
        resolveIgnoredChapterGroups(
          ignored,
          workKey: 'eh@200',
          aliases: const ['jm@100'],
        ),
        {'单行本', '番外篇'},
      );
      expect(ignored.workRulesByKey['jm@100']?.workCooldownHours, 168);

      final restored = setWorkIgnoredChapterGroup(
        ignored,
        workKey: 'jm@100',
        groupName: '番外篇',
        ignored: false,
        aliases: const ['alias:g1', 'eh@200'],
      );
      expect(
        resolveIgnoredChapterGroups(restored, workKey: 'jm@100'),
        {'单行本'},
      );
    });
  });

  group('Flexible schedule due evaluation & scheduler >7d cooldown', () {
    test('interval cooldown >7d (14d / 30d) is no longer clamped to 7d', () async {
      final dir = Directory.systemTemp.createTempSync('follow_sched_14d_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      try {
        final t0 = DateTime(2026, 1, 1, 10, 0).millisecondsSinceEpoch;
        store.recordObservation(
          sourceKey: 'jm',
          comicId: '14d',
          title: 'Biweekly',
          chapters: const [FollowChapterEntry(id: '1', title: 'Ch 1')],
          nowMs: t0,
        );
        store.recordObservation(
          sourceKey: 'jm',
          comicId: '30d',
          title: 'MonthlyInterval',
          chapters: const [FollowChapterEntry(id: '1', title: 'Ch 1')],
          nowMs: t0,
        );

        var calls = <String>[];
        final scheduler = FollowUpdateScheduler(
          store: store,
          maxRetries: 0,
          retryDelay: Duration.zero,
          fetcher: (s, id) async {
            calls.add('$s@$id');
            return const FollowFetchedDetails(
              title: 'T',
              chapters: [FollowChapterEntry(id: '1', title: 'Ch 1')],
            );
          },
        );
        final config = const TopicFollowConfig(
          followedWorkKeys: ['jm@14d', 'jm@30d'],
          workRulesByKey: {
            'jm@14d': TopicFollowWorkRule(workCooldownHours: 336), // 14d
            'jm@30d': TopicFollowWorkRule(workCooldownHours: 720), // 30d
          },
        );

        // Day 10: neither should run (old 7d clamp would have run both!).
        calls = [];
        await scheduler.run(
          albums: const [],
          config: config,
          trigger: FollowCheckTrigger.timer,
          nowMs: DateTime(2026, 1, 11, 10, 0).millisecondsSinceEpoch,
        );
        expect(calls, isEmpty);

        // Day 14: only 14d runs.
        calls = [];
        await scheduler.run(
          albums: const [],
          config: config,
          trigger: FollowCheckTrigger.timer,
          nowMs: DateTime(2026, 1, 15, 10, 0).millisecondsSinceEpoch,
        );
        expect(calls, ['jm@14d']);

        // Day 30: 30d now runs (and 14d also hits day 16 after day 15 -> runs).
        calls = [];
        await scheduler.run(
          albums: const [],
          config: config,
          trigger: FollowCheckTrigger.timer,
          nowMs: DateTime(2026, 1, 31, 10, 0).millisecondsSinceEpoch,
        );
        expect(calls.toSet(), {'jm@14d', 'jm@30d'});
      } finally {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });

    test('weekly schedule anti-miss across Thursday 08:00 and multi-weekday', () {
      const policyThu = EffectiveFollowPolicy(
        scheduleType: TopicFollowScheduleType.weekly,
        scheduleWeekdays: [DateTime.thursday],
        scheduleCheckHour: 8,
      );
      // 2026-03-04 is Wednesday; 2026-03-05 is Thursday.
      final wedChecked = DateTime(2026, 3, 4, 20, 0).millisecondsSinceEpoch;
      expect(
        isFollowWorkScheduleDue(
          policy: policyThu,
          lastCheckAtMs: wedChecked,
          nowMs: DateTime(2026, 3, 5, 7, 59).millisecondsSinceEpoch,
        ),
        isFalse,
      );
      expect(
        isFollowWorkScheduleDue(
          policy: policyThu,
          lastCheckAtMs: wedChecked,
          nowMs: DateTime(2026, 3, 5, 8, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );
      // Missed Thursday completely -> Friday still catches up.
      expect(
        isFollowWorkScheduleDue(
          policy: policyThu,
          lastCheckAtMs: wedChecked,
          nowMs: DateTime(2026, 3, 6, 12, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );
      // Checked on Friday -> Saturday does not repeat.
      final friChecked = DateTime(2026, 3, 6, 12, 0).millisecondsSinceEpoch;
      expect(
        isFollowWorkScheduleDue(
          policy: policyThu,
          lastCheckAtMs: friChecked,
          nowMs: DateTime(2026, 3, 7, 12, 0).millisecondsSinceEpoch,
        ),
        isFalse,
      );

      // Multi-weekday [Thu, Fri].
      const policyThuFri = EffectiveFollowPolicy(
        scheduleType: TopicFollowScheduleType.weekly,
        scheduleWeekdays: [DateTime.thursday, DateTime.friday],
        scheduleCheckHour: 8,
      );
      final thuChecked = DateTime(2026, 3, 5, 9, 0).millisecondsSinceEpoch;
      expect(
        isFollowWorkScheduleDue(
          policy: policyThuFri,
          lastCheckAtMs: thuChecked,
          nowMs: DateTime(2026, 3, 6, 7, 59).millisecondsSinceEpoch,
        ),
        isFalse,
      );
      expect(
        isFollowWorkScheduleDue(
          policy: policyThuFri,
          lastCheckAtMs: thuChecked,
          nowMs: DateTime(2026, 3, 6, 8, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );
    });

    test('monthly schedule clamps day 31 for non-leap Feb 28 and leap Feb 29', () {
      const policy = EffectiveFollowPolicy(
        scheduleType: TopicFollowScheduleType.monthly,
        scheduleMonthDay: 31,
        scheduleCheckHour: 9,
      );
      // Non-leap 2025: Feb has 28 days.
      final jan31 = DateTime(2025, 1, 31, 10, 0).millisecondsSinceEpoch;
      expect(
        isFollowWorkScheduleDue(
          policy: policy,
          lastCheckAtMs: jan31,
          nowMs: DateTime(2025, 2, 28, 8, 59).millisecondsSinceEpoch,
        ),
        isFalse,
      );
      expect(
        isFollowWorkScheduleDue(
          policy: policy,
          lastCheckAtMs: jan31,
          nowMs: DateTime(2025, 2, 28, 9, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );
      // Cross-month catch-up on March 1 if missed Feb 28.
      expect(
        isFollowWorkScheduleDue(
          policy: policy,
          lastCheckAtMs: jan31,
          nowMs: DateTime(2025, 3, 1, 10, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );

      // Leap 2024: Feb has 29 days.
      final jan31Leap = DateTime(2024, 1, 31, 10, 0).millisecondsSinceEpoch;
      expect(
        isFollowWorkScheduleDue(
          policy: policy,
          lastCheckAtMs: jan31Leap,
          nowMs: DateTime(2024, 2, 28, 12, 0).millisecondsSinceEpoch,
        ),
        isFalse,
      );
      expect(
        isFollowWorkScheduleDue(
          policy: policy,
          lastCheckAtMs: jan31Leap,
          nowMs: DateTime(2024, 2, 29, 9, 0).millisecondsSinceEpoch,
        ),
        isTrue,
      );
    });
  });

  group('Multi-group independent stats, trailing unread & ignored groups', () {
    test('Imperfect Villainess: skipped middle trial ch never jumps back', () {
      final chapters = [
        for (var i = 1; i <= 61; i++)
          FollowChapterEntry(
            group: '单话',
            id: 'c$i',
            title: i == 51 ? '第51话试看30p' : '第$i话',
          ),
      ];
      final snap = FollowWorkSnapshot(
        sourceKey: 'jm',
        comicId: 'villain',
        title: '虽然我是不完美恶女',
        chapters: chapters,
      );
      const work = TopicWorkItem(
        workKey: 'jm@villain',
        memberKeys: ['jm@villain'],
        title: '虽然我是不完美恶女',
      );
      // Read 1..50 and 52..58 (skipping 51), with 59..61 unread -> trailing=3, next=第59话.
      final readUpTo58 = {
        for (var i = 1; i <= 58; i++)
          if (i != 51) '1-$i',
      };
      final item58 = computeFollowCatchUpItem(
        work: work,
        snapshot: snap,
        readEpisodeKeys: readUpTo58,
      );
      expect(item58, isNotNull);
      expect(item58!.activeGroupName, '单话');
      expect(item58.unreadChapters, 3);
      expect(item58.nextUnreadChapterTitle, '第59话');
      expect(item58.groupStatuses.single.trailingUnreadCount, 3);
      expect(item58.groupStatuses.single.maxReadIndex, 57);

      // Read through final chapter 61 (still skipping 51) -> trailing=0, null!
      final readUpTo61 = {
        for (var i = 1; i <= 61; i++)
          if (i != 51) '1-$i',
      };
      final item61 = computeFollowCatchUpItem(
        work: work,
        snapshot: snap,
        readEpisodeKeys: readUpTo61,
      );
      expect(item61, isNull);
    });

    test('Yakuza Maid: never sums across groups; ignoring extra preserves 2-x', () {
      final chapters = [
        for (var i = 1; i <= 4; i++)
          FollowChapterEntry(group: '番外篇', id: 'ex$i', title: '番外$i'),
        for (var i = 1; i <= 20; i++)
          FollowChapterEntry(group: '单话', id: 'm$i', title: '第$i话'),
      ];
      final snap = FollowWorkSnapshot(
        sourceKey: 'jm',
        comicId: 'maid',
        title: '极道女仆君',
        chapters: chapters,
      );
      const work = TopicWorkItem(
        workKey: 'jm@maid',
        memberKeys: ['jm@maid'],
        title: '极道女仆君',
      );
      final readKeys = {
        '1-1', // 1 of 4 in 番外篇
        for (var i = 1; i <= 20; i++) '2-$i', // 20 of 20 in 单话
      };

      // Without ignoring: locks single primary group 番外篇 (NOT 21/24!).
      final item = computeFollowCatchUpItem(
        work: work,
        snapshot: snap,
        readEpisodeKeys: readKeys,
      );
      expect(item, isNotNull);
      expect(item!.activeGroupName, '番外篇');
      expect(item.readChapters, 1);
      expect(item.totalChapters, 4);
      expect(item.unreadChapters, 3);
      expect(item.nextUnreadChapterTitle, '番外2');
      expect(item.latestChapterTitle, '番外4');

      // Ignore 番外篇 -> 2-x keys still map to 单话 (20/20 caught up -> null).
      final cfg = setWorkIgnoredChapterGroup(
        const TopicFollowConfig(),
        workKey: 'jm@maid',
        groupName: '番外篇',
        ignored: true,
      );
      final ignored = resolveIgnoredChapterGroups(cfg, workKey: 'jm@maid');
      expect(ignored, {'番外篇'});
      final afterIgnore = computeFollowCatchUpItem(
        work: work,
        snapshot: snap,
        readEpisodeKeys: readKeys,
        ignoredChapterGroups: ignored,
      );
      expect(afterIgnore, isNull);
    });

    test('ignored group suppresses fu_event while keeping full fu_work snapshot', () {
      final dir = Directory.systemTemp.createTempSync('follow_ignore_ev_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      try {
        final baseChapters = [
          for (var i = 1; i <= 4; i++)
            FollowChapterEntry(group: '番外篇', id: 'ex$i', title: '番外$i'),
          for (var i = 1; i <= 20; i++)
            FollowChapterEntry(group: '单话', id: 'm$i', title: '第$i话'),
        ];
        // First baseline: no event.
        final r0 = store.recordObservation(
          sourceKey: 'jm',
          comicId: 'maid',
          title: '极道女仆君',
          chapters: baseChapters,
          ignoredChapterGroups: const {'番外篇'},
          nowMs: 1000,
        );
        expect(r0.event, isNull);

        // New chapter in ignored group 番外篇 -> NO event, snapshot stores 25.
        final withExtra = [
          ...baseChapters,
          const FollowChapterEntry(group: '番外篇', id: 'ex5', title: '番外5'),
        ];
        final r1 = store.recordObservation(
          sourceKey: 'jm',
          comicId: 'maid',
          title: '极道女仆君',
          chapters: withExtra,
          ignoredChapterGroups: const {'番外篇'},
          nowMs: 2000,
        );
        expect(r1.event, isNull);
        expect(store.countUnseenEvents(), 0);
        expect(store.getWorkSnapshot('jm', 'maid')?.chapterCount, 25);

        // New chapter in unignored group 单话 -> emits unseen event (seen=false).
        final withMain = [
          ...withExtra,
          const FollowChapterEntry(group: '单话', id: 'm21', title: '第21话'),
        ];
        final r2 = store.recordObservation(
          sourceKey: 'jm',
          comicId: 'maid',
          title: '极道女仆君',
          chapters: withMain,
          ignoredChapterGroups: const {'番外篇'},
          nowMs: 3000,
        );
        expect(r2.event, isNotNull);
        expect(r2.event!.seen, isFalse);
        expect(r2.event!.hasNewChapters, isTrue);
        expect(r2.event!.newChapters.map((e) => e.title), ['第21话']);
        expect(store.countUnseenEvents(), 1);
        expect(store.getWorkSnapshot('jm', 'maid')?.chapterCount, 26);
      } finally {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    });
  });

  group('Default snapshot-update-only reminders & legacy JSON compat', () {
    test('defaults off, empty JSON off, legacy explicit true preserved', () {
      const defaults = TopicFollowConfig();
      expect(defaults.catchUpReminderEnabled, isFalse);
      expect(defaults.homeHeroIncludeCatchUp, isFalse);
      expect(defaults.effectiveCatchUpHeroMode, TopicFollowHeroMode.disabled);
      expect(const EffectiveFollowPolicy().catchUpReminderEnabled, isFalse);

      final emptyJson = TopicFollowConfig.fromJson(const <String, dynamic>{});
      expect(emptyJson.catchUpReminderEnabled, isFalse);
      expect(emptyJson.homeHeroIncludeCatchUp, isFalse);
      expect(emptyJson.effectiveCatchUpHeroMode, TopicFollowHeroMode.disabled);

      final legacyJson = TopicFollowConfig.fromJson(const {
        'catchUpReminderEnabled': true,
        'homeHeroIncludeCatchUp': true,
      });
      expect(legacyJson.catchUpReminderEnabled, isTrue);
      expect(legacyJson.homeHeroIncludeCatchUp, isTrue);
      expect(legacyJson.effectiveCatchUpHeroMode, TopicFollowHeroMode.takeover);
    });

    testWidgets('home stays idle on backlog alone, lights on override or event', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('follow_default_off_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      const w = TopicWorkItem(
        workKey: 'eh@2',
        memberKeys: ['eh@2'],
        title: 'Two',
        historyEp: 15,
      );
      const album = TopicAlbum(
        id: 'custom:test',
        title: 'Test Topic',
        kind: TopicKind.custom,
        works: [w],
      );
      TopicSnapshot snap() => (
        works: const [w],
        autoAlbums: const [],
        smartAlbums: const [],
        customAlbums: const [album],
        knownKeys: const {'eh@2'},
        aliasLookup: const {},
        candidates: const [],
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Two',
        chapters: [
          for (var i = 1; i <= 50; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
        ],
        nowMs: 1000,
      );

      final now = DateTime.now().millisecondsSinceEpoch;
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:test'],
            enableDailyTimeCheck: false,
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            homeBadgeIndicator: true,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {})
        ..saveFollowLastRunAtMs(now);

      Future<void> pump() async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: LauncherHomePage.coreReadingForTesting(
                  config: const LauncherHomeConfig(
                    heroHeightTier: HeroHeightTier.compact,
                    showTopicsShelf: true,
                  ),
                  topicSnapshot: snap(),
                  topicRepository: repo,
                  followUpdateStore: store,
                  readEpisodesLoader: () => const {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // 1) Default config: unread backlog alone -> idle (no Catch-up badge or dot).
      await pump();
      expect(
        find.byKey(const ValueKey('home_topics_follow_badge_dot')),
        findsNothing,
      );
      expect(find.textContaining('Catch-up'), findsNothing);

      // 2) Per-work override enables catch-up -> home surfaces Catch-up 1.
      repo.saveScope(
        const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:test'],
            enableDailyTimeCheck: false,
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            homeBadgeIndicator: true,
            workRulesByKey: {
              'eh@2': TopicFollowWorkRule(
                catchUpHeroMode: TopicFollowHeroMode.badgeOnly,
              ),
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Catch-up 1'), findsOneWidget);

      // 3) Reset override, then emit new snapshot update -> unseen dot lights up.
      repo.saveScope(
        const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:test'],
            enableDailyTimeCheck: false,
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            homeBadgeIndicator: true,
          ),
        ),
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Two',
        chapters: [
          for (var i = 1; i <= 51; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
        ],
        nowMs: 2000,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home_topics_follow_badge_dot')),
        findsOneWidget,
      );
    });
  });
}
