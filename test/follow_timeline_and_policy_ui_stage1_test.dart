import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';

List<FollowChapterEntry> _multiGroupChapters({
  int serialCount = 3,
  int extraCount = 2,
}) => [
  for (var i = 1; i <= serialCount; i++)
    FollowChapterEntry(group: 'Serial', id: 's$i', title: 'S$i'),
  for (var i = 1; i <= extraCount; i++)
    FollowChapterEntry(group: 'Extra', id: 'x$i', title: 'X$i'),
];

void _assertNoDuplicateKeys(WidgetTester tester) {
  final seen = <Key>{};
  for (final element in find.byWidgetPredicate((w) => w.key != null).evaluate()) {
    final key = element.widget.key!;
    if (key is ValueKey<String>) {
      expect(
        seen.add(key),
        isTrue,
        reason: 'Duplicate ValueKey detected: ${key.value}',
      );
    }
  }
}

void main() {
  group('Ignored group timeSignal guard & group status helper', () {
    test('diffFollowWorkSnapshot suppresses timeSignal when only ignored group adds chapters', () {
      final prev = FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-01-01',
        maxPage: 20,
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 1),
        lastCheckAtMs: 1000,
      );

      // Case 1: Only ignored group ("Extra") added a chapter + updateTime changed, maxPage unchanged.
      final ignoredOnly = diffFollowWorkSnapshot(
        previous: prev,
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-02-01',
        maxPage: 20,
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 2),
        ignoredChapterGroups: const {'Extra'},
        nowMs: 2000,
      );
      expect(ignoredOnly.event, isNull);
      expect(ignoredOnly.snapshot.chapters.length, 5);
      expect(ignoredOnly.snapshot.updateTime, '2026-02-01');

      // Case 2: Tracked group ("Serial") also added a chapter -> event fires with chapter + time signals.
      final trackedAdded = diffFollowWorkSnapshot(
        previous: prev,
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-02-01',
        maxPage: 20,
        chapters: _multiGroupChapters(serialCount: 4, extraCount: 2),
        ignoredChapterGroups: const {'Extra'},
        nowMs: 2000,
      );
      expect(trackedAdded.event, isNotNull);
      expect(trackedAdded.event!.hasNewChapters, isTrue);
      expect(trackedAdded.event!.hasTimeChange, isTrue);
      expect(trackedAdded.event!.newChapters.map((e) => e.id), ['s4']);

      // Case 3: Ignored group added a chapter AND maxPage changed -> pageSignal prevents suppression.
      final pageChanged = diffFollowWorkSnapshot(
        previous: prev,
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-02-01',
        maxPage: 30,
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 2),
        ignoredChapterGroups: const {'Extra'},
        nowMs: 2000,
      );
      expect(pageChanged.event, isNotNull);
      expect(pageChanged.event!.hasPageChange, isTrue);
      expect(pageChanged.event!.hasTimeChange, isTrue);

      // Case 4: No chapters added at all + updateTime changed -> NOT suppressed.
      final timeOnly = diffFollowWorkSnapshot(
        previous: prev,
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-02-01',
        maxPage: 20,
        chapters: prev.chapters,
        ignoredChapterGroups: const {'Extra'},
        nowMs: 2000,
      );
      expect(timeOnly.event, isNotNull);
      expect(timeOnly.event!.hasTimeChange, isTrue);

      // Case 5: ALL groups ignored + ignored group added chapter + updateTime changed -> suppressed.
      final allIgnored = diffFollowWorkSnapshot(
        previous: prev,
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        updateTime: '2026-02-01',
        maxPage: 20,
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 2),
        ignoredChapterGroups: const {'Serial', 'Extra'},
        nowMs: 2000,
      );
      expect(allIgnored.event, isNull);
    });

    test('computeFollowChapterGroupStatuses preserves independent counts when caught up or all ignored', () {
      final snap = FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Multi',
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 2),
      );
      // 1-based positional keys: group 1 (Serial) ch 1..3 read; group 2 (Extra) ch 1 read.
      final statuses = computeFollowChapterGroupStatuses(
        snapshot: snap,
        readEpisodeKeys: const {'1-1', '1-2', '1-3', '2-1'},
        ignoredChapterGroups: const {'Serial', 'Extra'},
      );
      expect(statuses.length, 2);
      expect(statuses[0].groupName, 'Serial');
      expect(statuses[0].readChapters, 3);
      expect(statuses[0].totalChapters, 3);
      expect(statuses[0].trailingUnreadCount, 0);
      expect(statuses[0].ignored, isTrue);

      expect(statuses[1].groupName, 'Extra');
      expect(statuses[1].readChapters, 1);
      expect(statuses[1].totalChapters, 2);
      expect(statuses[1].trailingUnreadCount, 1);
      expect(statuses[1].ignored, isTrue);

      // computeFollowCatchUpItem returns null when all groups are ignored,
      // while computeFollowChapterGroupStatuses still returns both groups.
      final item = computeFollowCatchUpItem(
        work: const TopicWorkItem(workKey: 'eh@1', memberKeys: ['eh@1']),
        snapshot: snap,
        readEpisodeKeys: const {'1-1', '1-2', '1-3', '2-1'},
        ignoredChapterGroups: const {'Serial', 'Extra'},
      );
      expect(item, isNull);
    });
  });

  group('Follow center timeline, group chips & followNavCount', () {
    testWidgets('one-tap group chip toggle persists ignore/restore even when caught up', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2c_group_chip_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final settings = <String, dynamic>{};
      final repo = TopicRepository(settings: settings, onSave: () {});
      final wMulti = const TopicWorkItem(
        workKey: 'eh@multi',
        memberKeys: ['eh@multi'],
        title: 'Multi Work',
        lastReadAtMs: 5000,
      );
      final wCatchRecent = const TopicWorkItem(
        workKey: 'eh@recent',
        memberKeys: ['eh@recent'],
        title: 'Recent Catchup',
        lastReadAtMs: 9000,
      );
      final wCatchHugeOld = const TopicWorkItem(
        workKey: 'eh@old',
        memberKeys: ['eh@old'],
        title: 'Old Huge Catchup',
        lastReadAtMs: 1000,
      );
      final wUnseen = const TopicWorkItem(
        workKey: 'eh@unseen',
        memberKeys: ['eh@unseen'],
        title: 'Unseen Work',
        lastReadAtMs: 2000,
      );
      final album = TopicAlbum(
        id: 'custom:a',
        title: 'TopicA',
        kind: TopicKind.custom,
        works: [wMulti, wCatchRecent, wCatchHugeOld, wUnseen],
      );

      // Caught-up multi-group comic: Serial 3/3 read, Extra 0/2 unread.
      store.recordObservation(
        sourceKey: 'eh',
        comicId: 'multi',
        title: 'Multi Work',
        chapters: _multiGroupChapters(serialCount: 3, extraCount: 2),
        nowMs: 3000,
      );
      // Recent catchup: 1 unread, more recent activity (9000) than Old Huge (1000).
      store.recordObservation(
        sourceKey: 'eh',
        comicId: 'recent',
        title: 'Recent Catchup',
        chapters: [
          for (var i = 1; i <= 5; i++)
            FollowChapterEntry(id: 'r$i', title: 'R$i'),
        ],
        nowMs: 4000,
      );
      // Old huge catchup: 9 unread, older activity (1000).
      store.recordObservation(
        sourceKey: 'eh',
        comicId: 'old',
        title: 'Old Huge Catchup',
        chapters: [
          for (var i = 1; i <= 10; i++)
            FollowChapterEntry(id: 'o$i', title: 'O$i'),
        ],
        nowMs: 1500,
      );
      // Unseen event work.
      store.recordObservation(
        sourceKey: 'eh',
        comicId: 'unseen',
        title: 'Unseen Work',
        chapters: [FollowChapterEntry(id: 'u1', title: 'U1')],
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: 'unseen',
        title: 'Unseen Work',
        chapters: [
          FollowChapterEntry(id: 'u1', title: 'U1'),
          FollowChapterEntry(id: 'u2', title: 'U2'),
        ],
        nowMs: 6000,
      );

      repo.saveScope(
        const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:a'],
            enableDailyTimeCheck: false,
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            catchUpReminderEnabled: false,
            homeHeroIncludeCatchUp: false,
            workspaceGroupingMode: TopicHubGroupingMode.none,
          ),
        ),
      );

      final readMap = {
        'eh@multi': {'1-1', '1-2', '1-3'},
        'eh@recent': {'r1', 'r2', 'r3', 'r4'},
        'eh@old': {'o1'},
        'eh@unseen': {'u1', 'u2'},
      };

      tester.view.physicalSize = const Size(430, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            initialSnapshot: (
              works: [wMulti, wCatchRecent, wCatchHugeOld, wUnseen],
              autoAlbums: const [],
              smartAlbums: const [],
              customAlbums: [album],
              knownKeys: {'eh@multi', 'eh@recent', 'eh@old', 'eh@unseen'},
              aliasLookup: const {},
              candidates: const [],
            ),
            repository: repo,
            followUpdateStore: store,
            readEpisodesLoader: () => readMap,
            onOpenComic: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // followNavCount excludes disabled catch-up reminders: only 1 unseen event counted.
      final navChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_nav_follow')),
      );
      expect((navChip.label as Text).data, contains('1'));
      expect((navChip.label as Text).data, isNot(contains('3')));

      await tester.ensureVisible(
        find.byKey(const ValueKey('topic_nav_follow')),
      );
      await tester.tap(find.byKey(const ValueKey('topic_nav_follow')));
      await tester.pumpAndSettle();

      // Natural timeline order: Unseen -> Recent Catchup (activity 9000) -> Old Huge (activity 1500) -> Multi (caught up).
      double yOf(String key) => tester
          .getTopLeft(find.byKey(ValueKey('topic_follow_workspace_work_$key')))
          .dy;
      expect(yOf('eh@unseen'), lessThan(yOf('eh@recent')));
      expect(yOf('eh@recent'), lessThan(yOf('eh@old')));
      expect(yOf('eh@old'), lessThan(yOf('eh@multi')));

      // Caught-up badge visible on caught-up work.
      expect(
        find.byKey(const ValueKey('topic_follow_caught_up_eh@multi')),
        findsOneWidget,
      );

      // Multi-group chips show independent per-group read/total without summing.
      expect(find.text('Serial 3/3'), findsOneWidget);
      expect(find.text('Extra 0/2'), findsOneWidget);

      final extraChip = find.byKey(
        const ValueKey('topic_follow_group_chip_eh@multi_Extra'),
      );
      await tester.ensureVisible(extraChip);
      await tester.pumpAndSettle();
      await tester.tap(extraChip);
      await tester.pumpAndSettle();

      expect(
        repo
            .loadScope()
            .followConfig
            .workRulesByKey['eh@multi']
            ?.ignoredChapterGroups,
        ['Extra'],
      );
      expect(find.byIcon(Icons.notifications_off_outlined), findsWidgets);

      // Tapping again restores tracking cleanly.
      await tester.tap(extraChip);
      await tester.pumpAndSettle();
      expect(
        repo
            .loadScope()
            .followConfig
            .workRulesByKey['eh@multi']
            ?.ignoredChapterGroups,
        isNull,
      );

      // Zero BackdropFilter inside widget tree.
      expect(find.byType(BackdropFilter), findsNothing);
      _assertNoDuplicateKeys(tester);
    });
  });

  group('Streamlined showComicFollowPolicyDialog', () {
    testWidgets('weekly, monthly, interval, reminder presets, chapter groups, advanced & reset', (
      tester,
    ) async {
      Future<void> tapKey(String k) async {
        final f = find.byKey(ValueKey(k));
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      TopicFollowConfig? result;
      var current = const TopicFollowConfig();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const ValueKey('open'),
                onPressed: () async {
                  result = await showComicFollowPolicyDialog(
                    ctx,
                    workKey: 'eh@1',
                    comicTitle: 'Policy Test Comic',
                    config: current,
                    chapterGroups: const ['Serial', 'Tankobon', 'Extra'],
                  );
                  if (result != null) current = result!;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      // 1. Weekly schedule: enable network follow first, then Thu (4) + 08:00.
      await tapKey('open');
      await tapKey('comic_follow_policy_mode_network');
      await tapKey('comic_follow_policy_schedule_weekly');
      await tapKey('comic_follow_policy_weekday_4');
      await tapKey('comic_follow_policy_check_hour');
      await tester.tap(find.text('08:00').last);
      await tester.pumpAndSettle();
      await tapKey('comic_follow_policy_save');

      final weeklyRule = result!.workRulesByKey['eh@1']!;
      expect(weeklyRule.scheduleType, TopicFollowScheduleType.weekly);
      expect(weeklyRule.scheduleWeekdays, [4]);
      expect(weeklyRule.scheduleCheckHour, 8);

      // 2. Monthly schedule: day 31.
      await tapKey('open');
      await tapKey('comic_follow_policy_schedule_monthly');
      await tapKey('comic_follow_policy_month_day_31');
      await tapKey('comic_follow_policy_save');

      final monthlyRule = result!.workRulesByKey['eh@1']!;
      expect(monthlyRule.scheduleType, TopicFollowScheduleType.monthly);
      expect(monthlyRule.scheduleMonthDay, 31);
      expect(monthlyRule.scheduleWeekdays, isNull);

      // 3. Interval schedule: 14d (336h), then custom days = 10 -> 240h.
      await tapKey('open');
      await tapKey('comic_follow_policy_schedule_interval');
      await tapKey('comic_follow_policy_cooldown_336');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.workCooldownHours, 336);

      await tapKey('open');
      final daysField = find.byKey(
        const ValueKey('comic_follow_policy_cooldown_days_input'),
      );
      await tester.ensureVisible(daysField);
      await tester.enterText(daysField, '10');
      await tester.pumpAndSettle();
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.workCooldownHours, 240);

      // 4. Reminder presets: Updates only -> Updates & unread -> Silent.
      await tapKey('open');
      await tapKey('comic_follow_policy_remind_updatesOnly');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.catchUpHeroMode, TopicFollowHeroMode.disabled);

      await tapKey('open');
      await tapKey('comic_follow_policy_remind_updatesAndBacklog');
      await tapKey('comic_follow_policy_save');
      expect(
        result!.workRulesByKey['eh@1']!.catchUpHeroMode,
        TopicFollowHeroMode.badgeOnly,
      );

      // Preserve existing takeover/integrate when clicking Updates & unread.
      current = current.copyWith(
        workRulesByKey: {
          'eh@1': result!.workRulesByKey['eh@1']!.copyWith(
            catchUpHeroMode: TopicFollowHeroMode.takeover,
          ),
        },
      );
      await tapKey('open');
      await tapKey('comic_follow_policy_remind_updatesAndBacklog');
      await tapKey('comic_follow_policy_save');
      expect(
        result!.workRulesByKey['eh@1']!.catchUpHeroMode,
        TopicFollowHeroMode.takeover,
      );

      await tapKey('open');
      await tapKey('comic_follow_policy_remind_silent');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.updateHeroMode, TopicFollowHeroMode.disabled);
      expect(result!.workRulesByKey['eh@1']!.catchUpHeroMode, TopicFollowHeroMode.disabled);

      // 5. Chapter groups checkboxes.
      await tapKey('open');
      await tapKey('comic_follow_policy_group_Extra');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.ignoredChapterGroups, ['Extra']);

      await tapKey('open');
      await tapKey('comic_follow_policy_group_Extra');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.ignoredChapterGroups, isNull);

      // 6. Advanced options expand & save + Reset clears everything.
      await tapKey('open');
      await tapKey('comic_follow_policy_advanced_toggle');
      await tapKey('comic_follow_policy_min_unread_5');
      await tapKey('comic_follow_policy_sig_time_off');
      await tapKey('comic_follow_policy_save');
      expect(result!.workRulesByKey['eh@1']!.catchUpMinUnread, 5);
      expect(result!.workRulesByKey['eh@1']!.detectUpdateTime, isFalse);

      await tapKey('open');
      await tapKey('comic_follow_policy_reset');
      expect(result!.workRulesByKey.containsKey('eh@1'), isFalse);
    });
  });

  group('Multi-breakpoint layout, home bar Material ripple & translation check', () {
    testWidgets('policy dialog, follow center & home follow bar pass 5x2 breakpoint matrix', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2c_matrix_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Very Long Multi-Group Manga Title For Overflow Verification',
        chapters: _multiGroupChapters(serialCount: 4, extraCount: 3),
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Very Long Multi-Group Manga Title For Overflow Verification',
        chapters: _multiGroupChapters(serialCount: 5, extraCount: 3),
        nowMs: 2000,
      );
      final w = const TopicWorkItem(
        workKey: 'eh@1',
        memberKeys: ['eh@1'],
        title: 'Very Long Multi-Group Manga Title For Overflow Verification',
      );
      final album = TopicAlbum(
        id: 'custom:a',
        title: 'Topic',
        kind: TopicKind.custom,
        works: [w],
      );
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:a'],
            enableDailyTimeCheck: false,
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            homeBadgeIndicator: true,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {});

      for (final width in [320.0, 360.0, 390.0, 768.0, 1024.0]) {
        for (final scale in [1.0, 1.3]) {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          // Home follow bar uses Material wrapper for ripple feedback.
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: LauncherHomePage.coreReadingForTesting(
                      config: const LauncherHomeConfig(
                        heroHeightTier: HeroHeightTier.compact,
                        showTopicsShelf: true,
                        followEntryStyle: LauncherFollowEntryStyle.bar,
                        followEntryPersistent: true,
                      ),
                      topicSnapshot: (
                        works: [w],
                        autoAlbums: const [],
                        smartAlbums: const [],
                        customAlbums: [album],
                        knownKeys: {'eh@1'},
                        aliasLookup: const {},
                        candidates: const [],
                      ),
                      topicScope: TopicScopeConfig(
                        followConfig: repo.loadScope().followConfig.copyWith(
                          homeHeroMode: TopicFollowHeroMode.badgeOnly,
                          homeHeroTakeover: false,
                        ),
                      ),
                      topicRepository: repo,
                      followUpdateStore: store,
                      readEpisodesLoader: () => const {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final barFinder = find.byKey(const ValueKey('home_topics_follow_bar'));
          expect(barFinder, findsOneWidget);
          expect(tester.widget(barFinder), isA<Material>());
          expect(find.byKey(const ValueKey('home_topics_follow_badge')), findsOneWidget);
          expect(find.byKey(const ValueKey('home_topics_follow_refresh')), findsOneWidget);
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);

          // Follow center multi-group card.
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: TopicHubPage(
                  initialSnapshot: (
                    works: [w],
                    autoAlbums: const [],
                    smartAlbums: const [],
                    customAlbums: [album],
                    knownKeys: {'eh@1'},
                    aliasLookup: const {},
                    candidates: const [],
                  ),
                  repository: repo,
                  followUpdateStore: store,
                  readEpisodesLoader: () => const {'eh@1': {'1-1'}},
                  initialOpenFollowCenter: true,
                  onOpenComic: (_) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
          _assertNoDuplicateKeys(tester);

          // Policy dialog (weekly + groups + advanced).
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 900),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: Builder(
                    builder: (ctx) => ElevatedButton(
                      key: const ValueKey('open_dlg'),
                      onPressed: () {
                        showComicFollowPolicyDialog(
                          ctx,
                          workKey: 'eh@1',
                          comicTitle: 'Very Long Multi-Group Manga Title',
                          config: const TopicFollowConfig(),
                          chapterGroups: const ['Serial', 'Tankobon', 'Extra'],
                        );
                      },
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.byKey(const ValueKey('open_dlg')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('comic_follow_policy_mode_network')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('comic_follow_policy_schedule_weekly')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
          _assertNoDuplicateKeys(tester);
          await tester.tap(find.byKey(const ValueKey('comic_follow_policy_save')));
          await tester.pumpAndSettle();
        }
      }
    });

    test('new translation keys appear exactly once per locale section', () {
      const keys = [
        'Passive tracking only',
        'Active network check',
        'Check schedule',
        'By interval',
        'Weekly',
        'Monthly',
        'Custom days',
        'Day of month',
        'Check hour',
        'Month end',
        'Mon',
        'Tue',
        'Wed',
        'Thu',
        'Fri',
        'Sat',
        'Sun',
        'Reminder trigger',
        'Updates only',
        'Updates & unread',
        'Silent',
        'Tracked chapter groups',
        'Unchecked groups still save snapshots without triggering unread or update reminders',
        'Advanced options',
        'Caught up',
      ];
      final raw = File('assets/translation.json').readAsStringSync();
      for (final k in keys) {
        final pattern = RegExp('^\\s*"${RegExp.escape(k)}":', multiLine: true);
        final matches = pattern.allMatches(raw).length;
        expect(matches, 3, reason: 'Key "$k" must appear once in each of zh_CN/zh_TW/en_US (got $matches)');
      }
    });
  });
}
