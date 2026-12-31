import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work({int ep = 82}) => TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  historyEp: ep,
  chapterCount: 100,
);
TopicSnapshot _snap(TopicWorkItem w) => (
  works: [w],
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: const [],
  knownKeys: {'eh@1'},
  aliasLookup: const {},
  candidates: const [],
);
History _hist(String id, String cover) => History.fromMap({
  'type': 'eh'.hashCode,
  'time': 1000,
  'title': 'H$id',
  'subtitle': '',
  'cover': cover,
  'ep': 1,
  'page': 1,
  'id': id,
  'readEpisode': <String>[],
  'max_page': 20,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config dual channel, disabled, clamps, legacy, network list', () {
    const base = TopicFollowConfig();
    expect(base.effectiveCatchUpHeroMode, TopicFollowHeroMode.disabled);
    expect(
      const TopicFollowConfig(
        catchUpReminderEnabled: true,
        homeHeroIncludeCatchUp: true,
      ).effectiveCatchUpHeroMode,
      TopicFollowHeroMode.takeover,
    );
    expect(
      const TopicFollowConfig(
        homeHeroIncludeCatchUp: false,
      ).effectiveCatchUpHeroMode,
      TopicFollowHeroMode.disabled,
    );
    expect(
      const TopicFollowConfig(
        catchUpReminderEnabled: false,
      ).effectiveCatchUpHeroMode,
      TopicFollowHeroMode.disabled,
    );
    final c = base.copyWith(
      homeHeroMode: TopicFollowHeroMode.disabled,
      catchUpHeroMode: TopicFollowHeroMode.integrate,
      catchUpReminderFrequency: TopicFollowCatchUpFrequency.random,
      catchUpReminderPeriodDays: 999,
      catchUpReminderMaxPerPeriod: 0,
      catchUpRandomChancePercent: 1,
      networkCheckDisabledWorkKeys: const ['eh@1', 'eh@1', ' '],
    );
    expect(c.homeHeroTakeover, isFalse);
    expect(c.catchUpReminderPeriodDays, 60);
    expect(c.catchUpReminderMaxPerPeriod, 1);
    expect(c.catchUpRandomChancePercent, 5);
    expect(c.networkCheckDisabledWorkKeys, ['eh@1']);
    expect(TopicFollowConfig.fromJson(c.toJson()), c);
    expect(
      TopicFollowConfig.fromJson(const {}).catchUpReminderFrequency,
      TopicFollowCatchUpFrequency.perPeriod,
    );
    final local = toggleWorkNetworkCheckDisabled(
      workKey: 'eh@9',
      config: base,
      disabled: true,
    );
    expect(local.followedWorkKeys, contains('eh@9'));
    expect(isWorkNetworkCheckDisabled(_work(), c), isTrue);
    final unfollowed = toggleSingleWorkFollow(
      workKey: 'eh@1',
      albums: const [],
      config: c.copyWith(followedWorkKeys: const ['eh@1']),
      follow: false,
    );
    expect(unfollowed.networkCheckDisabledWorkKeys, isEmpty);
  });

  test('catch-up fingerprint ignores unread; period cooldown no rebound', () {
    final dir = Directory.systemTemp.createTempSync('catchup_split_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    const config = TopicFollowConfig(
      followedWorkKeys: ['eh@1'],
      homeHeroIncludeUpdates: false,
      catchUpHeroMode: TopicFollowHeroMode.takeover,
    );
    List<HeroDisplayData> build(int ep, int now) =>
        buildFollowHeroTakeoverItems(
          snapshot: _snap(_work(ep: ep)),
          scope: const TopicScopeConfig(followConfig: config),
          unseenEvents: const [],
          workSnapshots: const [],
          readEpisodesByWorkKey: const {},
          nowMs: now,
          reminderStore: store,
        );
    final first = build(82, 100000);
    expect(first, hasLength(1));
    expect(first.single.isCatchUpReminder, isTrue);
    expect(first.single.followTargetKey, 'catchup:work:eh@1');
    expect(first.single.followUpdateFingerprint, 'catchup|100|');
    store.recordCatchUpReminderShown(
      targetKey: first.single.followTargetKey!,
      fingerprint: first.single.followUpdateFingerprint!,
      nowMs: 100000,
      periodDays: 1,
    );
    store.recordCatchUpReminderInteraction(
      targetKey: first.single.followTargetKey!,
      fingerprint: first.single.followUpdateFingerprint!,
      nowMs: 100000,
      periodDays: 1,
    );
    // Read one chapter (18 -> 17 unread): still cooling down.
    expect(build(83, 100000 + 3600000), isEmpty);
    // Next period: eligible again.
    expect(build(83, 100000 + 86400000 + 1), hasLength(1));
  });

  test('random stable per visit seed and capped by period', () {
    final dir = Directory.systemTemp.createTempSync('catchup_random_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    const config = TopicFollowConfig(
      catchUpReminderFrequency: TopicFollowCatchUpFrequency.random,
      catchUpRandomChancePercent: 100,
    );
    for (var i = 0; i < 5; i++) {
      expect(
        store.isCatchUpReminderEligible(
          targetKey: 'catchup:work:eh@1',
          fingerprint: 'catchup|100|',
          config: config,
          nowMs: 5000,
          visitSeed: 42,
        ),
        isTrue,
      );
    }
    store.recordCatchUpReminderShown(
      targetKey: 'catchup:work:eh@1',
      fingerprint: 'catchup|100|',
      nowMs: 5000,
      periodDays: 1,
    );
    expect(
      store.isCatchUpReminderEligible(
        targetKey: 'catchup:work:eh@1',
        fingerprint: 'catchup|100|',
        config: config,
        nowMs: 6000,
        visitSeed: 42,
      ),
      isFalse,
    );
    expect(
      store.isCatchUpReminderEligible(
        targetKey: 'catchup:work:eh@1',
        fingerprint: 'catchup|100|',
        config: config,
        nowMs: 6000,
        ignoreCooldownThisVisit: true,
        visitSeed: 42,
      ),
      isTrue,
    );
    expect(
      store.isCatchUpReminderEligible(
        targetKey: 'catchup:work:eh@1',
        fingerprint: 'catchup|100|',
        config: config,
        nowMs: 6000,
        ignoreCooldownThisVisit: true,
        ackedThisVisit: true,
        visitSeed: 42,
      ),
      isFalse,
    );
  });

  test('mixed channels isolated: update disabled, catch-up integrate', () {
    final w = _work();
    final event = FollowUpdateEvent(
      id: 1,
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      cover: '',
      newChapters: const [FollowChapterEntry(id: 'c101', title: 'Ch 101')],
      detectedAtMs: 2000,
    );
    List<HeroDisplayData> build(TopicFollowConfig c) =>
        buildFollowHeroTakeoverItems(
          snapshot: _snap(w),
          scope: TopicScopeConfig(followConfig: c),
          unseenEvents: [event],
          workSnapshots: const [],
          readEpisodesByWorkKey: const {},
          filterByEligibility: false,
        );
    final a = build(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@1'],
        homeHeroMode: TopicFollowHeroMode.disabled,
        catchUpHeroMode: TopicFollowHeroMode.integrate,
      ),
    );
    expect(a, hasLength(1));
    expect(a.single.isCatchUpReminder, isTrue);
    expect(a.single.followEffectiveMode, TopicFollowHeroMode.integrate);
    final b = build(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@1'],
        homeHeroMode: TopicFollowHeroMode.takeover,
        catchUpHeroMode: TopicFollowHeroMode.disabled,
      ),
    );
    expect(b, hasLength(1));
    expect(b.single.isCatchUpReminder, isFalse);
  });

  test(
    'network-disabled work: scheduler fetcher zero, catch-up remains',
    () async {
      final dir = Directory.systemTemp.createTempSync('catchup_local_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(store.dispose);
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'One',
        cover: '',
        chapters: [
          for (var i = 1; i <= 100; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
        ],
        nowMs: 1000,
      );
      var fetches = 0;
      final scheduler = FollowUpdateScheduler(
        store: store,
        maxRetries: 0,
        retryDelay: Duration.zero,
        fetcher: (s, id) async {
          fetches++;
          return const FollowFetchedDetails(title: 'One');
        },
      );
      const config = TopicFollowConfig(
        followedWorkKeys: ['eh@1'],
        networkCheckDisabledWorkKeys: ['eh@1'],
      );
      final summary = await scheduler.run(
        albums: const [],
        config: config,
        trigger: FollowCheckTrigger.manual,
        nowMs: 999999,
      );
      expect(fetches, 0);
      expect(summary.checkedCount, 0);
      final candidates = resolveFollowedCatchUpCandidates(
        works: [_work()],
        albums: const [],
        config: config,
      );
      expect(candidates, hasLength(1));
      expect(
        computeFollowCatchUpItem(
          work: _work(),
          snapshot: store.getWorkSnapshot('eh', '1'),
          readEpisodeKeys: {for (var i = 1; i <= 82; i++) 'c$i'},
        )?.unreadChapters,
        18,
      );
    },
  );

  testWidgets('settings dialog dual channel persists draft', (tester) async {
    TopicFollowConfig? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showTopicFollowSettingsDialog(
                  context,
                  initial: const TopicFollowConfig(
                    catchUpReminderEnabled: true,
                    homeHeroIncludeCatchUp: true,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final catchMode = find.byKey(
      const ValueKey('topic_follow_catchup_mode_integrate'),
    );
    await tester.ensureVisible(catchMode);
    await tester.tap(catchMode);
    await tester.pump();
    final freq = find.byKey(const ValueKey('topic_follow_catchup_freq_random'));
    await tester.ensureVisible(freq);
    await tester.tap(freq);
    await tester.pump();
    final chance = find.byKey(const ValueKey('topic_follow_catchup_chance_50'));
    await tester.ensureVisible(chance);
    await tester.tap(chance);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_follow_cfg_save')));
    await tester.pumpAndSettle();
    expect(result?.effectiveCatchUpHeroMode, TopicFollowHeroMode.integrate);
    expect(
      result?.catchUpReminderFrequency,
      TopicFollowCatchUpFrequency.random,
    );
    expect(result?.catchUpRandomChancePercent, 50);
  });

  testWidgets('home catch-up click exits to multi-cover; width matrix', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('catchup_home_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cover = '${dir.path}/cover.png';
    File(cover).writeAsBytesSync(
      Uint8List.fromList(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        ),
      ),
    );
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveFollowLastRunAtMs(DateTime.now().millisecondsSinceEpoch);
    const follow = TopicFollowConfig(
      followedWorkKeys: ['eh@1'],
      homeHeroIncludeUpdates: false,
      catchUpHeroMode: TopicFollowHeroMode.takeover,
      entryCooldownMinutes: 1440,
    );
    Future<void> pump(Size size, double scaler) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final histories = [
        _hist('1', cover),
        _hist('2', cover),
        _hist('3', cover),
      ];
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
                config: LauncherHomeConfig(
                  heroSource: LauncherHeroSource.randomHistory,
                  heroCarouselAuto: true,
                  heroCarouselIntervalSec: 5,
                  heroCarouselCount: 5,
                  heroKenBurns: true,
                  heroMultiCover: true,
                  heroMultiCoverCount: 2,
                  heroHeightTier: HeroHeightTier.large,
                ),
                lastHistory: histories.first,
                recentHistories: histories,
                allHistories: histories,
                randomSeed: 7,
                topicSnapshot: _snap(_work()),
                topicScope: const TopicScopeConfig(followConfig: follow),
                followUpdateStore: store,
                followUpdateScheduler: FollowUpdateScheduler(
                  store: store,
                  maxRetries: 0,
                  retryDelay: Duration.zero,
                  fetcher: (s, id) async => null,
                ),
                topicRepository: repo,
                readEpisodesLoader: () => const {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    await pump(const Size(600, 1400), 1);
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    await tester.tap(
      find.byKey(const ValueKey('core_reading_split_info_card')).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final band = find.byType(MultiCoverKenBurns);
    expect(band, findsOneWidget);
    expect(tester.widget<MultiCoverKenBurns>(band).enabled, isTrue);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await pump(Size(width, 1200), scaler);
        expect(tester.takeException(), isNull, reason: '$width x$scaler');
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 20));
  });

  test('translation keys three regions exactly', () {
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'Update reminders',
      'Catch-up reminders',
      'Per-period limit',
      'Random appearance',
      'Period (days)',
      'Maximum per period',
      'Appearance chance',
      'Local catch-up only',
      'Only local catch-up (no network check)',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });

  test('polish: cross-period shown/ack counts reset together', () {
    final dir = Directory.systemTemp.createTempSync('catchup_polish_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    const config = TopicFollowConfig(
      catchUpReminderPeriodDays: 1,
      catchUpReminderMaxPerPeriod: 2,
    );
    const t0 = 1000000;
    bool eligible(int now) => store.isCatchUpReminderEligible(
      targetKey: 'catchup:work:eh@1',
      fingerprint: 'catchup|100|',
      config: config,
      nowMs: now,
    );
    for (var i = 0; i < 2; i++) {
      store.recordCatchUpReminderShown(
        targetKey: 'catchup:work:eh@1',
        fingerprint: 'catchup|100|',
        nowMs: t0,
        periodDays: 1,
      );
      store.recordCatchUpReminderInteraction(
        targetKey: 'catchup:work:eh@1',
        fingerprint: 'catchup|100|',
        nowMs: t0,
        periodDays: 1,
      );
    }
    expect(eligible(t0), isFalse);
    // Period 2: first shown must clear stale ack count.
    final t1 = t0 + 86400000 + 1;
    store.recordCatchUpReminderShown(
      targetKey: 'catchup:work:eh@1',
      fingerprint: 'catchup|100|',
      nowMs: t1,
      periodDays: 1,
    );
    expect(
      store.getCatchUpReminderState('catchup:work:eh@1')?.periodAckCount,
      0,
    );
    expect(eligible(t1), isTrue);
    // Period 3: first ack must clear stale shown count.
    final t2 = t1 + 86400000 + 1;
    store.recordCatchUpReminderInteraction(
      targetKey: 'catchup:work:eh@1',
      fingerprint: 'catchup|100|',
      nowMs: t2,
      periodDays: 1,
    );
    expect(
      store.getCatchUpReminderState('catchup:work:eh@1')?.periodShownCount,
      0,
    );
    expect(eligible(t2), isTrue);
  });

  testWidgets('polish: legacy switches stay in sync with modes', (
    tester,
  ) async {
    const base = TopicFollowConfig();
    expect(
      base
          .copyWith(homeHeroMode: TopicFollowHeroMode.disabled)
          .copyWith(homeHeroTakeover: true)
          .effectiveHeroMode,
      TopicFollowHeroMode.takeover,
    );
    final off = base
        .copyWith(catchUpHeroMode: TopicFollowHeroMode.takeover)
        .copyWith(homeHeroIncludeCatchUp: false);
    expect(off.effectiveCatchUpHeroMode, TopicFollowHeroMode.badgeOnly);
    expect(
      off.copyWith(homeHeroIncludeCatchUp: true).effectiveCatchUpHeroMode,
      TopicFollowHeroMode.takeover,
    );
    // Dialog: from Off, flipping legacy catch-up switch selects a mode.
    TopicFollowConfig? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showTopicFollowSettingsDialog(
                  context,
                  initial: const TopicFollowConfig(
                    catchUpReminderEnabled: false,
                    homeHeroIncludeCatchUp: false,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final legacy = find.byKey(const ValueKey('topic_follow_cfg_hero_catchup'));
    await tester.ensureVisible(legacy);
    await tester.tap(legacy);
    await tester.pump();
    final chip = find.byKey(
      const ValueKey('topic_follow_catchup_mode_takeover'),
    );
    await tester.ensureVisible(chip);
    expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('topic_follow_cfg_save')));
    await tester.pumpAndSettle();
    expect(result?.catchUpReminderEnabled, isTrue);
    expect(result?.effectiveCatchUpHeroMode, TopicFollowHeroMode.takeover);
  });

  testWidgets('audit P2-1 catch-up tap keeps unseen update event', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('audit_p21_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final cover = '${dir.path}/cover.png';
    File(cover).writeAsBytesSync(
      Uint8List.fromList(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        ),
      ),
    );
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    List<FollowChapterEntry> chapters(int n) => [
      for (var i = 1; i <= n; i++)
        FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
    ];
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      cover: cover,
      chapters: chapters(100),
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      cover: cover,
      chapters: chapters(101),
      nowMs: 2000,
    );
    expect(store.countUnseenEvents(), greaterThan(0));
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveFollowLastRunAtMs(DateTime.now().millisecondsSinceEpoch);
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final histories = [_hist('1', cover), _hist('2', cover), _hist('3', cover)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LauncherHomePage.coreReadingForTesting(
              config: LauncherHomeConfig(
                heroSource: LauncherHeroSource.randomHistory,
                heroCarouselAuto: true,
                heroCarouselIntervalSec: 5,
                heroCarouselCount: 5,
                heroKenBurns: true,
                heroMultiCover: true,
                heroMultiCoverCount: 2,
                heroHeightTier: HeroHeightTier.large,
              ),
              lastHistory: histories.first,
              recentHistories: histories,
              allHistories: histories,
              randomSeed: 7,
              topicSnapshot: _snap(_work()),
              topicScope: const TopicScopeConfig(
                followConfig: TopicFollowConfig(
                  followedWorkKeys: ['eh@1'],
                  homeHeroMode: TopicFollowHeroMode.disabled,
                  catchUpHeroMode: TopicFollowHeroMode.takeover,
                  entryCooldownMinutes: 1440,
                ),
              ),
              followUpdateStore: store,
              followUpdateScheduler: FollowUpdateScheduler(
                store: store,
                maxRetries: 0,
                retryDelay: Duration.zero,
                fetcher: (s, id) async => null,
              ),
              topicRepository: repo,
              readEpisodesLoader: () => const {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    await tester.tap(
      find.byKey(const ValueKey('core_reading_split_info_card')).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(store.listEvents().first.seen, isFalse);
    expect(store.countUnseenEvents(), greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('audit P2-2 legacy catch-up materialized before update Off', (
    tester,
  ) async {
    TopicFollowConfig? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showTopicFollowSettingsDialog(
                  context,
                  initial: const TopicFollowConfig(
                    catchUpReminderEnabled: true,
                    homeHeroIncludeCatchUp: true,
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final off = find.byKey(const ValueKey('topic_follow_hero_mode_disabled'));
    await tester.ensureVisible(off);
    await tester.tap(off);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_follow_cfg_save')));
    await tester.pumpAndSettle();
    expect(result?.effectiveHeroMode, TopicFollowHeroMode.disabled);
    expect(result?.catchUpHeroMode, TopicFollowHeroMode.takeover);
    expect(result?.effectiveCatchUpHeroMode, TopicFollowHeroMode.takeover);
  });

  test('audit P2-3 multi-alias local-only scheduler fetcher zero', () async {
    final dir = Directory.systemTemp.createTempSync('audit_p23_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    var fetches = 0;
    final scheduler = FollowUpdateScheduler(
      store: store,
      maxRetries: 0,
      retryDelay: Duration.zero,
      fetcher: (s, id) async {
        fetches++;
        return const FollowFetchedDetails(title: 'One');
      },
    );
    final work = TopicWorkItem(
      workKey: 'eh@1',
      memberKeys: const ['eh@1', 'jm@9'],
      title: 'One',
      chapterCount: 100,
    );
    final album = TopicAlbum(
      id: 'a1',
      title: 'A',
      kind: TopicKind.custom,
      works: [work],
    );
    // Only eh@1 disabled in config; expansion via album must block jm@9.
    const config = TopicFollowConfig(
      followedWorkKeys: ['jm@9'],
      networkCheckDisabledWorkKeys: ['eh@1'],
    );
    final summary = await scheduler.run(
      albums: [album],
      config: config,
      trigger: FollowCheckTrigger.manual,
      nowMs: 999999,
    );
    expect(fetches, 0);
    expect(summary.checkedCount, 0);
    final toggled = toggleWorkNetworkCheckDisabled(
      workKey: 'eh@1',
      config: const TopicFollowConfig(followedWorkKeys: ['jm@9']),
      disabled: true,
      aliases: const ['jm@9'],
    );
    expect(toggled.networkCheckDisabledWorkKeys, containsAll(['eh@1', 'jm@9']));
    final summary2 = await scheduler.run(
      albums: const [],
      config: toggled,
      trigger: FollowCheckTrigger.manual,
      nowMs: 999999,
    );
    expect(fetches, 0);
    expect(summary2.checkedCount, 0);
  });
}
