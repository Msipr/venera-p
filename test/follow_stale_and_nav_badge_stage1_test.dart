import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart'
    show NaviObserver, NaviPane, PaneItemEntry;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/main_page.dart' show computeMainNavFollowBadges;
import 'package:venera/pages/topic_hub_page.dart';

const _dayMs = 86400000;

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

FollowWorkSnapshot _snap(String id, int total, {int lastCheck = 0, int? lastEvent}) =>
    FollowWorkSnapshot(
      sourceKey: 'eh',
      comicId: id,
      title: 'Work $id',
      chapters: _chapters(1, total),
      lastCheckAtMs: lastCheck,
      lastEventAtMs: lastEvent,
    );

void main() {
  group('Stale config & work rule JSON round-trip', () {
    test('TopicFollowConfig & TopicFollowWorkRule defaults, clamps, legacy compat', () {
      const defaults = TopicFollowConfig();
      expect(defaults.staleReminderEnabled, true);
      expect(defaults.staleReminderDays, 14);
      expect(defaults.navBadgeIncludeStale, true);
      expect(defaults.navBadgeOnlyOutsideHome, true);

      final custom = defaults.copyWith(
        staleReminderEnabled: false,
        staleReminderDays: 999,
        navBadgeIncludeStale: false,
        navBadgeOnlyOutsideHome: false,
      );
      expect(custom.staleReminderDays, 365);
      final roundtrip = TopicFollowConfig.fromJson(custom.toJson());
      expect(roundtrip, custom);

      final legacy = TopicFollowConfig.fromJson({'followedTopicIds': ['t1']});
      expect(legacy.staleReminderEnabled, true);
      expect(legacy.staleReminderDays, 14);
      expect(legacy.navBadgeIncludeStale, true);
      expect(legacy.navBadgeOnlyOutsideHome, true);

      const emptyRule = TopicFollowWorkRule();
      expect(emptyRule.isEmpty, true);
      final rule = emptyRule.copyWith(
        staleReminderEnabled: false,
        staleReminderDays: 0,
        staleSnoozeUntilMs: 123456789,
      );
      expect(rule.isEmpty, false);
      expect(rule.staleReminderDays, 1);
      expect(TopicFollowWorkRule.fromJson(rule.toJson()), rule);

      final snoozed = setWorkStaleSnooze(
        defaults,
        workKey: 'eh@1',
        snoozeUntilMs: 999999,
        aliases: const ['local@1'],
      );
      expect(
        resolveEffectiveFollowPolicy(
          snoozed,
          sourceKey: 'eh',
          workKey: 'eh@1',
          aliases: const ['local@1'],
        ).staleSnoozeUntilMs,
        999999,
      );
      final cleared = setWorkStaleSnooze(
        snoozed,
        workKey: 'eh@1',
        snoozeUntilMs: null,
        aliases: const ['local@1'],
      );
      expect(cleared.workRulesByKey, isEmpty);

      final batch = snoozeAllStaleWorks(
        defaults,
        targets: const [
          (workKey: 'eh@1', aliases: <String>[]),
          (workKey: 'eh@2', aliases: <String>[]),
        ],
        snoozeUntilMs: 888888,
      );
      expect(batch.workRulesByKey['eh@1']?.staleSnoozeUntilMs, 888888);
      expect(batch.workRulesByKey['eh@2']?.staleSnoozeUntilMs, 888888);
    });
  });

  group('computeFollowStaleItem pure rules', () {
    final now = 100 * _dayMs;

    test('triggers when idle >= staleDays with unread chapters', () {
      final item = computeFollowStaleItem(
        work: const TopicWorkItem(
          workKey: 'eh@1',
          memberKeys: ['eh@1'],
          title: 'Alpha',
          lastReadAtMs: 80 * _dayMs,
        ),
        snapshot: _snap('1', 10),
        readEpisodeKeys: const {'c1', 'c2', 'c3'},
        staleDays: 14,
        nowMs: now,
      );
      expect(item, isNotNull);
      expect(item!.idleDays, 20);
      expect(item.unreadChapters, 7);
    });

    test('does not trigger when within threshold, caught up, ignored, snoozed, or no ref time', () {
      // Within threshold.
      expect(
        computeFollowStaleItem(
          work: const TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
            lastReadAtMs: 90 * _dayMs,
          ),
          snapshot: _snap('1', 10),
          readEpisodeKeys: const {'c1'},
          staleDays: 14,
          nowMs: now,
        ),
        isNull,
      );
      // Caught up.
      expect(
        computeFollowStaleItem(
          work: const TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
            lastReadAtMs: 10 * _dayMs,
          ),
          snapshot: _snap('1', 3),
          readEpisodeKeys: const {'c1', 'c2', 'c3'},
          staleDays: 14,
          nowMs: now,
        ),
        isNull,
      );
      // Snoozed.
      expect(
        computeFollowStaleItem(
          work: const TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
            lastReadAtMs: 10 * _dayMs,
          ),
          snapshot: _snap('1', 10),
          readEpisodeKeys: const {'c1'},
          staleDays: 14,
          snoozeUntilMs: now + 1000,
          nowMs: now,
        ),
        isNull,
      );
      // All tracked groups ignored.
      expect(
        computeFollowStaleItem(
          work: const TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
            lastReadAtMs: 10 * _dayMs,
          ),
          snapshot: FollowWorkSnapshot(
            sourceKey: 'eh',
            comicId: '1',
            chapters: const [
              FollowChapterEntry(id: 'c1', title: 'Ch 1', group: 'Extra'),
            ],
          ),
          ignoredChapterGroups: const {'Extra'},
          staleDays: 14,
          nowMs: now,
        ),
        isNull,
      );
      // No reference timestamp anywhere.
      expect(
        computeFollowStaleItem(
          work: const TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
          ),
          snapshot: _snap('1', 10),
          staleDays: 14,
          nowMs: now,
        ),
        isNull,
      );
    });

    test('falls back to addedAtMs -> lastEventAtMs -> lastCheckAtMs when lastReadAtMs is null', () {
      final byAdded = computeFollowStaleItem(
        work: const TopicWorkItem(
          workKey: 'eh@1',
          memberKeys: ['eh@1'],
          addedAtMs: 80 * _dayMs,
        ),
        snapshot: _snap('1', 5, lastEvent: 95 * _dayMs, lastCheck: 99 * _dayMs),
        staleDays: 14,
        nowMs: now,
      );
      expect(byAdded?.referenceAtMs, 80 * _dayMs);

      final byEvent = computeFollowStaleItem(
        work: const TopicWorkItem(workKey: 'eh@1', memberKeys: ['eh@1']),
        snapshot: _snap('1', 5, lastEvent: 70 * _dayMs, lastCheck: 99 * _dayMs),
        staleDays: 14,
        nowMs: now,
      );
      expect(byEvent?.referenceAtMs, 70 * _dayMs);

      final byCheck = computeFollowStaleItem(
        work: const TopicWorkItem(workKey: 'eh@1', memberKeys: ['eh@1']),
        snapshot: _snap('1', 5, lastCheck: 60 * _dayMs),
        staleDays: 14,
        nowMs: now,
      );
      expect(byCheck?.referenceAtMs, 60 * _dayMs);
    });
  });

  group('computeMainNavFollowBadges & NaviPane hard/soft badges', () {
    test('respects navBadgeOnlyOutsideHome and navBadgeIncludeStale', () {
      const cfg = TopicFollowConfig(
        followedTopicIds: ['t1'],
        homeBadgeIndicator: true,
        navBadgeIncludeStale: true,
        navBadgeOnlyOutsideHome: true,
      );
      expect(
        computeMainNavFollowBadges(
          config: cfg,
          unseenEventsCount: 2,
          staleCount: 3,
          isOnHomeRoot: true,
        ),
        (hard: 0, soft: 0),
      );
      expect(
        computeMainNavFollowBadges(
          config: cfg,
          unseenEventsCount: 2,
          staleCount: 3,
          isOnHomeRoot: false,
        ),
        (hard: 2, soft: 0),
      );
      expect(
        computeMainNavFollowBadges(
          config: cfg,
          unseenEventsCount: 0,
          staleCount: 3,
          isOnHomeRoot: false,
        ),
        (hard: 0, soft: 3),
      );
      expect(
        computeMainNavFollowBadges(
          config: cfg.copyWith(navBadgeOnlyOutsideHome: false),
          unseenEventsCount: 0,
          staleCount: 4,
          isOnHomeRoot: true,
        ),
        (hard: 0, soft: 4),
      );
    });

    testWidgets('NaviPane renders soft badge separately and hard badge takes precedence', (
      tester,
    ) async {
      final prevPos = appdata.settings['navPosition'];
      final prevBehavior = appdata.settings['navBehavior'];
      addTearDown(() {
        appdata.settings['navPosition'] = prevPos;
        appdata.settings['navBehavior'] = prevBehavior;
      });
      appdata.settings['navPosition'] = 'original';
      appdata.settings['navBehavior'] = 'auto';

      Future<void> pumpNav(int hard, int soft) async {
        await tester.pumpWidget(
          MaterialApp(
            home: NaviPane(
              paneItems: [
                PaneItemEntry(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                  badgeCount: hard,
                  softBadgeCount: soft,
                ),
                PaneItemEntry(
                  label: 'Explore',
                  icon: Icons.explore_outlined,
                  activeIcon: Icons.explore,
                ),
              ],
              paneActions: const [],
              pageBuilder: (_) => const SizedBox.expand(),
              observer: NaviObserver(),
              navigatorKey: GlobalKey<NavigatorState>(),
              navPosition: 'original',
              navBehavior: 'auto',
            ),
          ),
        );
        await tester.pump();
      }

      await pumpNav(0, 2);
      expect(find.byKey(const ValueKey('main_nav_follow_badge')), findsNothing);
      expect(
        find.byKey(const ValueKey('main_nav_follow_soft_badge')),
        findsOneWidget,
      );
      expect(find.text('2'), findsOneWidget);

      await pumpNav(5, 2);
      expect(
        find.byKey(const ValueKey('main_nav_follow_badge')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('main_nav_follow_soft_badge')),
        findsNothing,
      );
      expect(find.text('5'), findsOneWidget);
    });
  });

  group('LauncherHomePage single-item direct display & ack vs multi-item', () {
    Future<void> pumpBar(
      WidgetTester tester, {
      required FollowUpdateStore store,
      required TopicRepository repo,
      required List<TopicWorkItem> works,
      Size size = const Size(390, 844),
      double scaler = 1.0,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final album = TopicAlbum(
        id: 'custom:t',
        title: 'Test',
        kind: TopicKind.custom,
        works: works,
      );
      final TopicSnapshot snapshot = (
        works: works,
        autoAlbums: const <TopicAlbum>[],
        smartAlbums: const <TopicAlbum>[],
        customAlbums: [album],
        knownKeys: {for (final w in works) w.workKey},
        aliasLookup: const <String, String>{},
        candidates: const [],
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scaler)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: LauncherHomePage.coreReadingForTesting(
                config: const LauncherHomeConfig(
                  heroHeightTier: HeroHeightTier.compact,
                  followEntryStyle: LauncherFollowEntryStyle.bar,
                  followEntryPersistent: true,
                ),
                topicSnapshot: snapshot,
                topicScope: repo.loadScope(),
                topicRepository: repo,
                followUpdateStore: store,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('single stale item shows title and single ack snoozes & clears nav state', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2d1_single_stale_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'SoloStale',
        chapters: _chapters(1, 10),
        nowMs: now - 20 * _dayMs,
      );
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: const TopicFollowConfig(
            followedTopicIds: ['custom:t'],
            checkOnHomeEnter: false,
            enableDailyTimeCheck: false,
            homeHeroMode: TopicFollowHeroMode.disabled,
            catchUpReminderEnabled: false,
            homeHeroIncludeCatchUp: false,
            staleReminderEnabled: true,
            staleReminderDays: 14,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {});
      await pumpBar(
        tester,
        store: store,
        repo: repo,
        works: [
          TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: const ['eh@1'],
            title: 'SoloStale',
            lastReadAtMs: now - 20 * _dayMs,
          ),
        ],
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home_topics_follow_bar')),
          matching: find.textContaining('SoloStale'),
        ),
        findsOneWidget,
      );
      expect(store.navBadgeState.value.staleCount, 1);
      expect(
        find.byKey(const ValueKey('home_topics_follow_single_ack')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('home_topics_follow_single_ack')),
      );
      await tester.pump();
      expect(store.navBadgeState.value.staleCount, 0);
      expect(
        repo.loadScope().followConfig.workRulesByKey['eh@1']?.staleSnoozeUntilMs,
        greaterThan(now),
      );
    });

    testWidgets('single unseen update shows title and single ack marks seen', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2d1_single_unseen_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'SoloNew',
        chapters: _chapters(1, 5),
        nowMs: now - 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'SoloNew',
        chapters: _chapters(1, 6),
        nowMs: now,
      );
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: const TopicFollowConfig(
            followedTopicIds: ['custom:t'],
            checkOnHomeEnter: false,
            enableDailyTimeCheck: false,
            catchUpReminderEnabled: false,
            homeHeroIncludeCatchUp: false,
            staleReminderEnabled: false,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {});
      await pumpBar(
        tester,
        store: store,
        repo: repo,
        works: const [
          TopicWorkItem(
            workKey: 'eh@1',
            memberKeys: ['eh@1'],
            title: 'SoloNew',
          ),
        ],
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home_topics_follow_bar')),
          matching: find.textContaining('SoloNew'),
        ),
        findsOneWidget,
      );
      expect(store.navBadgeState.value.unseenUpdates, 1);
      await tester.tap(
        find.byKey(const ValueKey('home_topics_follow_single_ack')),
      );
      await tester.pump();
      expect(store.countUnseenEvents(), 0);
      expect(store.navBadgeState.value.unseenUpdates, 0);
    });

    testWidgets('markWorkEventsSeen clears navBadgeState unseenUpdates immediately', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2d1b_red_clear_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'RedWork',
        chapters: _chapters(1, 5),
        nowMs: now - 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'RedWork',
        chapters: _chapters(1, 6),
        nowMs: now,
      );
      store.publishNavBadgeState(
        const FollowNavBadgeSnapshot(unseenUpdates: 1),
      );
      expect(store.navBadgeState.value.unseenUpdates, 1);

      store.markWorkEventsSeen('eh', '1');
      expect(store.countUnseenEvents(), 0);
      expect(store.navBadgeState.value.unseenUpdates, 0);
      expect(
        computeMainNavFollowBadges(
          config: const TopicFollowConfig(
            followedTopicIds: ['custom:t'],
            homeBadgeIndicator: true,
          ),
          unseenEventsCount: store.navBadgeState.value.unseenUpdates,
          staleCount: store.navBadgeState.value.staleCount,
          isOnHomeRoot: false,
        ),
        (hard: 0, soft: 0),
      );
    });

    testWidgets('opening one stale work in follow center decrements nav soft badge immediately', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2d1b_soft_dec_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in ['1', '2']) {
        store.recordObservation(
          sourceKey: 'eh',
          comicId: id,
          title: 'StaleCenter $id',
          chapters: _chapters(1, 10),
          nowMs: now - 30 * _dayMs,
        );
      }
      final works = [
        for (final id in ['1', '2'])
          TopicWorkItem(
            workKey: 'eh@$id',
            memberKeys: ['eh@$id'],
            title: 'StaleCenter $id',
            lastReadAtMs: now - 30 * _dayMs,
          ),
      ];
      final album = TopicAlbum(
        id: 'custom:t',
        title: 'Test',
        kind: TopicKind.custom,
        works: works,
      );
      final TopicSnapshot snapshot = (
        works: works,
        autoAlbums: const <TopicAlbum>[],
        smartAlbums: const <TopicAlbum>[],
        customAlbums: [album],
        knownKeys: {for (final w in works) w.workKey},
        aliasLookup: const <String, String>{},
        candidates: const [],
      );
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: const TopicFollowConfig(
            followedTopicIds: ['custom:t'],
            checkOnHomeEnter: false,
            checkOnTopicEnter: false,
            enableDailyTimeCheck: false,
            staleReminderEnabled: true,
            staleReminderDays: 14,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {});
      store.publishNavBadgeState(const FollowNavBadgeSnapshot(staleCount: 2));

      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      String? openedKey;
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: snapshot,
            followUpdateStore: store,
            initialOpenFollowCenter: true,
            onOpenComic: (key) async {
              openedKey = key;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('StaleCenter 1').first);
      await tester.pumpAndSettle();

      expect(openedKey, 'eh@1');
      expect(store.navBadgeState.value.staleCount, 1);
    });

    testWidgets('multiple stale items hide single ack and stay zero-overflow across widths', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('p16_2d1_multi_stale_');
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(() {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final id in ['1', '2']) {
        store.recordObservation(
          sourceKey: 'eh',
          comicId: id,
          title: 'Multi $id',
          chapters: _chapters(1, 10),
          nowMs: now - 30 * _dayMs,
        );
      }
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: const TopicFollowConfig(
            followedTopicIds: ['custom:t'],
            checkOnHomeEnter: false,
            enableDailyTimeCheck: false,
            homeHeroMode: TopicFollowHeroMode.disabled,
            catchUpReminderEnabled: false,
            homeHeroIncludeCatchUp: false,
            staleReminderEnabled: true,
            staleReminderDays: 14,
          ),
        ).toJson(),
      };
      final repo = TopicRepository(settings: settings, onSave: () {});
      final works = [
        for (final id in ['1', '2'])
          TopicWorkItem(
            workKey: 'eh@$id',
            memberKeys: ['eh@$id'],
            title: 'Multi $id',
            lastReadAtMs: now - 30 * _dayMs,
          ),
      ];
      for (final size in const [
        Size(320, 740),
        Size(360, 800),
        Size(390, 844),
        Size(768, 1024),
      ]) {
        for (final scaler in const [1.0, 1.3]) {
          await pumpBar(
            tester,
            store: store,
            repo: repo,
            works: works,
            size: size,
            scaler: scaler,
          );
          expect(
            find.byKey(const ValueKey('home_topics_follow_single_ack')),
            findsNothing,
          );
          expect(store.navBadgeState.value.staleCount, 2);
          expect(tester.takeException(), isNull);
        }
      }
    });
  });

  testWidgets(
    'cold-start NaviObserver didPush with parent theme rebuild throws zero FlutterError',
    (tester) async {
      final errors = <FlutterErrorDetails>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final themeSeed = ValueNotifier<Color>(Colors.blue);
      addTearDown(themeSeed.dispose);

      await tester.pumpWidget(
        ValueListenableBuilder<Color>(
          valueListenable: themeSeed,
          builder: (context, seed, _) => MaterialApp(
            theme: ThemeData(colorSchemeSeed: seed),
            home: const _ColdStartObserverHost(),
          ),
        ),
      );

      // Simulate dynamic_color pushing an updated theme right after first build.
      themeSeed.value = Colors.teal;
      await tester.pumpAndSettle();

      expect(
        errors.where(
          (e) =>
              e.exceptionAsString().contains('setState() or markNeedsBuild() called during build') ||
              e.exceptionAsString().contains('_elements.contains(element)'),
        ),
        isEmpty,
        reason: errors.map((e) => e.exceptionAsString()).join('\n---\n'),
      );
      expect(tester.takeException(), isNull);

      final mainPageSrc = File('lib/pages/main_page.dart').readAsStringSync();
      expect(mainPageSrc.contains('_observer.addListener(_scheduleFollowRebuild)'), true);
      expect(mainPageSrc.contains('_observer.removeListener(_scheduleFollowRebuild)'), true);
      expect(mainPageSrc.contains('_activeTabObserver?.addListener(_scheduleFollowRebuild)'), true);
      expect(mainPageSrc.contains('_activeTabObserver?.removeListener(_scheduleFollowRebuild)'), true);
      expect(mainPageSrc.contains('_observer.addListener(_onFollowRevision)'), false);
      expect(mainPageSrc.contains('_activeTabObserver?.addListener(_onFollowRevision)'), false);
      expect(mainPageSrc.contains('SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle'), true);
    },
  );

  test('new translation keys appear exactly once per locale and zero BackdropFilter', () {
    final json = jsonDecode(File('assets/translation.json').readAsStringSync())
        as Map<String, dynamic>;
    for (final key in ['Idle reminder', 'd unread', 'Dismiss reminder']) {
      for (final locale in ['zh_CN', 'zh_TW', 'en_US']) {
        final section = json[locale] as Map<String, dynamic>;
        expect(section.containsKey(key), true, reason: '$locale missing $key');
      }
    }
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in ['Idle reminder', 'd unread', 'Dismiss reminder']) {
      expect(
        RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length,
        3,
        reason: '$key should appear exactly once in each of the 3 locales',
      );
    }
    for (final path in [
      'lib/foundation/topic/topic_engine.dart',
      'lib/foundation/topic/follow_update_store.dart',
      'lib/components/navigation_bar.dart',
      'lib/pages/main_page.dart',
      'lib/pages/launcher_home_page.dart',
      'lib/pages/topic_hub_page.dart',
    ]) {
      expect(
        File(path).readAsStringSync().contains('BackdropFilter'),
        false,
        reason: '$path must not contain BackdropFilter',
      );
    }
  });
}

class _ColdStartObserverHost extends StatefulWidget {
  const _ColdStartObserverHost();

  @override
  State<_ColdStartObserverHost> createState() => _ColdStartObserverHostState();
}

class _ColdStartObserverHostState extends State<_ColdStartObserverHost> {
  final NaviObserver _observer = NaviObserver();
  bool _followRebuildScheduled = false;

  void _scheduleFollowRebuild() {
    if (!mounted || _followRebuildScheduled) return;
    _followRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followRebuildScheduled = false;
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    _observer.addListener(_scheduleFollowRebuild);
  }

  @override
  void dispose() {
    _observer.removeListener(_scheduleFollowRebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Navigator(
        observers: [_observer],
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => const SizedBox.expand(),
        ),
      ),
    );
  }
}
