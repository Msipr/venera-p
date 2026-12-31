import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';

List<FollowChapterEntry> _chapters(int count) => [
  for (var i = 1; i <= count; i++)
    FollowChapterEntry(id: '$i', title: 'Ch $i'),
];

TopicWorkItem _work(String key, String title, {List<String>? memberKeys}) =>
    TopicWorkItem(
      workKey: key,
      memberKeys: memberKeys ?? [key],
      title: title,
      cover: '',
    );

void main() {
  test('TopicFollowWorkRule clamps, serializes, cleans empty, resolves 4 levels', () {
    const empty = TopicFollowWorkRule();
    expect(empty.isEmpty, isTrue);
    expect(empty.toJson(), isEmpty);

    final rule = const TopicFollowWorkRule().copyWith(
      detectChapters: false,
      detectPages: true,
      detectUpdateTime: false,
      workCooldownHours: 9999,
      catchUpMinUnread: 0,
      updateHeroMode: TopicFollowHeroMode.integrate,
      catchUpHeroMode: TopicFollowHeroMode.disabled,
    );
    expect(rule.workCooldownHours, 8760);
    expect(rule.catchUpMinUnread, 1);

    final roundtrip = TopicFollowWorkRule.fromJson(rule.toJson());
    expect(roundtrip, rule);
    expect(
      TopicFollowWorkRule.fromJson({'updateHeroMode': 'unknown_future'}).updateHeroMode,
      isNull,
    );
    expect(roundtrip.copyWith(updateHeroMode: null).updateHeroMode, isNull);

    final config = TopicFollowConfig(
      detectChapters: true,
      detectPages: true,
      detectUpdateTime: true,
      workCooldownMinutes: 60,
      catchUpReminderEnabled: true,
      catchUpMinUnreadChapters: 10,
      sourceRulesByKey: const {
        'eh': TopicFollowSourceRule(
          detectChapters: true,
          detectPages: false,
          workCooldownMinutes: 120,
        ),
      },
      topicRulesById: const {
        'custom:t': TopicFollowTopicRule(
          detectChapters: false,
          detectPages: true,
          catchUpMinUnreadChapters: 8,
        ),
      },
      workRulesByKey: {
        '': rule,
        'eh@empty': const TopicFollowWorkRule(),
        'eh@alias': const TopicFollowWorkRule(
          detectChapters: true,
          detectPages: false,
          detectUpdateTime: false,
          workCooldownHours: 6,
          catchUpMinUnread: 3,
          updateHeroMode: TopicFollowHeroMode.takeover,
          catchUpHeroMode: TopicFollowHeroMode.disabled,
        ),
      },
    );

    final json = config.toJson();
    final cfg2 = TopicFollowConfig.fromJson(json);
    expect(cfg2.workRulesByKey.keys, ['eh@alias']);
    expect(TopicFollowConfig.fromJson(cfg2.toJson()), cfg2);

    // Work override beats topic, source, and global (even when resolved via alias).
    final policyWork = resolveEffectiveFollowPolicy(
      cfg2,
      sourceKey: 'eh',
      topicId: 'custom:t',
      workKey: 'eh@primary',
      aliases: const ['eh@alias'],
    );
    expect(policyWork.detectChapters, isTrue);
    expect(policyWork.detectPages, isFalse);
    expect(policyWork.detectUpdateTime, isFalse);
    expect(policyWork.workCooldownMinutes, 360);
    expect(policyWork.catchUpMinUnreadChapters, 3);
    expect(policyWork.catchUpReminderEnabled, isFalse);

    // Without work override: topic > source > global.
    final policyTopic = resolveEffectiveFollowPolicy(
      cfg2,
      sourceKey: 'eh',
      topicId: 'custom:t',
      workKey: 'eh@other',
    );
    expect(policyTopic.detectChapters, isFalse);
    expect(policyTopic.detectPages, isTrue);
    expect(policyTopic.workCooldownMinutes, 120);
    expect(policyTopic.catchUpMinUnreadChapters, 8);
    expect(policyTopic.catchUpReminderEnabled, isTrue);

    // Empty workRulesByKey omitted from JSON.
    expect(
      const TopicFollowConfig().toJson().containsKey('workRulesByKey'),
      isFalse,
    );
  });

  test('Scheduler enforces per-work cooldown and detectPages override', () async {
    final dir = Directory.systemTemp.createTempSync('follow_per_work_sched_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);

    const baseMs = 10000000;
    // Seed both works with baseline snapshot checked at baseMs.
    for (final id in ['1', '2']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: 'W$id',
        maxPage: 20,
        chapters: _chapters(1),
        chaptersKnown: true,
        nowMs: baseMs,
      );
    }

    final fetchedIds = <String>[];
    final scheduler = FollowUpdateScheduler(
      store: store,
      maxRetries: 0,
      retryDelay: Duration.zero,
      fetcher: (source, id) async {
        fetchedIds.add('$source@$id');
        return FollowFetchedDetails(
          title: 'W$id',
          maxPage: 30,
          chapters: _chapters(1),
          chaptersKnown: true,
        );
      },
    );

    final config = TopicFollowConfig(
      followedWorkKeys: const ['eh@1', 'eh@2'],
      workCooldownMinutes: 60, // global 1h
      detectPages: true,
      workRulesByKey: const {
        'eh@1': TopicFollowWorkRule(
          workCooldownHours: 6, // blocks check after 2h
        ),
        'eh@2': TopicFollowWorkRule(
          detectPages: false, // page change ignored
        ),
      },
    );

    await scheduler.run(
      albums: const [],
      config: config,
      trigger: FollowCheckTrigger.timer,
      nowMs: baseMs + const Duration(hours: 2).inMilliseconds,
    );
    expect(fetchedIds, ['eh@2']);
    expect(store.listEvents(limit: 20), isEmpty);

    // After 7h, eh@1 cooldown expires and page change DOES emit event.
    fetchedIds.clear();
    await scheduler.run(
      albums: const [],
      config: config,
      trigger: FollowCheckTrigger.timer,
      nowMs: baseMs + const Duration(hours: 7).inMilliseconds,
    );
    expect(fetchedIds, contains('eh@1'));
    final evs = store.listEvents(limit: 20);
    expect(evs.where((e) => e.workKey == 'eh@1').length, 1);
    expect(evs.where((e) => e.workKey == 'eh@2'), isEmpty);
  });

  test('buildFollowHeroTakeoverItems honors per-work hero modes and minUnread', () {
    final w1 = _work('eh@1', 'Alpha');
    final w2 = _work('eh@2', 'Beta');
    final album = TopicAlbum(
      id: 'custom:a',
      title: 'TopicA',
      kind: TopicKind.custom,
      works: [w1, w2],
    );
    final snapshot = (
      works: [w1, w2],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: {'eh@1', 'eh@2'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final snaps = [
      FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Alpha',
        chapters: _chapters(10),
        chapterCount: 10,
      ),
      FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Beta',
        chapters: _chapters(10),
        chapterCount: 10,
      ),
    ];
    final read = {
      'eh@1': {'1', '2', '3', '4'}, // 6 unread
      'eh@2': {'1', '2', '3', '4'}, // 6 unread
    };

    // Case 1: global badgeOnly + disabled, eh@1 forces update=takeover, eh@2 normal.
    final updateScope = TopicScopeConfig(
      followConfig: const TopicFollowConfig(
        followedTopicIds: ['custom:a'],
        homeHeroMode: TopicFollowHeroMode.badgeOnly,
        homeHeroTakeover: false,
        catchUpHeroMode: TopicFollowHeroMode.disabled,
        homeHeroMultiMode: FollowHeroMultiMode.perComic,
        workRulesByKey: {
          'eh@1': TopicFollowWorkRule(
            updateHeroMode: TopicFollowHeroMode.takeover,
            catchUpHeroMode: TopicFollowHeroMode.integrate,
          ),
        },
      ),
    );
    final updateItems = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: updateScope,
      unseenEvents: const [
        FollowUpdateEvent(
          id: 1,
          sourceKey: 'eh',
          comicId: '1',
          title: 'Alpha',
          detectedAtMs: 5000,
          newChapterCount: 1,
          hasNewChapters: true,
          newChapters: [
            FollowChapterEntry(id: '10', title: 'Ch 10'),
          ],
        ),
        FollowUpdateEvent(
          id: 2,
          sourceKey: 'eh',
          comicId: '2',
          title: 'Beta',
          detectedAtMs: 6000,
          newChapterCount: 1,
          hasNewChapters: true,
          newChapters: [
            FollowChapterEntry(id: '10', title: 'Ch 10'),
          ],
        ),
      ],
      workSnapshots: snaps,
      readEpisodesByWorkKey: read,
      filterByEligibility: false,
    );
    expect(updateItems.map((e) => '${e.sourceKey}@${e.id}'), ['eh@1']);
    expect(updateItems.single.followEffectiveMode, TopicFollowHeroMode.takeover);

    // Case 2: global badgeOnly + disabled, no unseen events -> eh@1 catch-up enters as integrate.
    final catchUpItems = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: updateScope,
      unseenEvents: const [],
      workSnapshots: snaps,
      readEpisodesByWorkKey: read,
      filterByEligibility: false,
    );
    expect(catchUpItems.map((e) => '${e.sourceKey}@${e.id}'), ['eh@1']);
    expect(catchUpItems.single.isCatchUpReminder, isTrue);
    expect(
      catchUpItems.single.followEffectiveMode,
      TopicFollowHeroMode.integrate,
    );

    // Case 3: global takeover, eh@1 overrides catchUp=disabled -> only eh@2 enters.
    final disableOneScope = TopicScopeConfig(
      followConfig: const TopicFollowConfig(
        followedTopicIds: ['custom:a'],
        homeHeroMode: TopicFollowHeroMode.takeover,
        catchUpHeroMode: TopicFollowHeroMode.takeover,
        workRulesByKey: {
          'eh@1': TopicFollowWorkRule(
            catchUpHeroMode: TopicFollowHeroMode.disabled,
          ),
        },
      ),
    );
    final filtered = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: disableOneScope,
      unseenEvents: const [],
      workSnapshots: snaps,
      readEpisodesByWorkKey: read,
      filterByEligibility: false,
    );
    expect(filtered.map((e) => '${e.sourceKey}@${e.id}'), ['eh@2']);

    // Case 4: global catchUpMinUnread=10, eh@1 overrides minUnread=5 (both 6 unread) -> only eh@1 enters.
    final minUnreadScope = TopicScopeConfig(
      followConfig: const TopicFollowConfig(
        followedTopicIds: ['custom:a'],
        homeHeroMode: TopicFollowHeroMode.takeover,
        catchUpHeroMode: TopicFollowHeroMode.takeover,
        catchUpMinUnreadChapters: 10,
        workRulesByKey: {
          'eh@1': TopicFollowWorkRule(catchUpMinUnread: 5),
        },
      ),
    );
    final minUnreadItems = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: minUnreadScope,
      unseenEvents: const [],
      workSnapshots: snaps,
      readEpisodesByWorkKey: read,
      filterByEligibility: false,
    );
    expect(minUnreadItems.map((e) => '${e.sourceKey}@${e.id}'), ['eh@1']);
  });

  testWidgets('showComicFollowPolicyDialog saves, resets, and handles narrow matrix', (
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
              key: const ValueKey('open_dialog'),
              onPressed: () async {
                result = await showComicFollowPolicyDialog(
                  ctx,
                  workKey: 'eh@1',
                  comicTitle: 'Sample Comic',
                  config: current,
                );
                if (result != null) current = result!;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tapKey('open_dialog');
    await tapKey('comic_follow_policy_mode_network');
    await tapKey('comic_follow_policy_cooldown_6');
    await tapKey('comic_follow_policy_mode_localOnly');
    await tapKey('comic_follow_policy_advanced_toggle');
    await tapKey('comic_follow_policy_update_mode_integrate');
    await tapKey('comic_follow_policy_catchup_mode_disabled');
    await tapKey('comic_follow_policy_min_unread_5');
    await tapKey('comic_follow_policy_sig_pages_off');
    await tapKey('comic_follow_policy_save');

    expect(result, isNotNull);
    expect(result!.followedWorkKeys, contains('eh@1'));
    expect(result!.networkCheckDisabledWorkKeys, contains('eh@1'));
    final saved = result!.workRulesByKey['eh@1'];
    expect(saved, isNotNull);
    expect(saved!.updateHeroMode, TopicFollowHeroMode.integrate);
    expect(saved.catchUpHeroMode, TopicFollowHeroMode.disabled);
    expect(saved.catchUpMinUnread, 5);
    expect(saved.detectPages, isFalse);
    expect(saved.workCooldownHours, 6);

    // Reset clears work override cleanly.
    await tapKey('open_dialog');
    await tapKey('comic_follow_policy_reset');
    expect(result!.workRulesByKey.containsKey('eh@1'), isFalse);

    // Width x textScale matrix: zero overflow, zero ErrorWidget.
    for (final width in [320.0, 360.0, 600.0]) {
      for (final scale in [1.0, 1.3]) {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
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
                    key: const ValueKey('open_matrix'),
                    onPressed: () {
                      showComicFollowPolicyDialog(
                        ctx,
                        workKey: 'eh@1',
                        comicTitle: 'Very Long Sample Comic Title For Narrow Screen Check',
                        config: current,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tapKey('open_matrix');
        expect(tester.takeException(), isNull, reason: 'w=$width s=$scale');
        expect(find.byType(ErrorWidget), findsNothing);
        await tapKey('comic_follow_policy_save');
      }
    }
  });

  test('Phase 11-3 translation keys exist once in all 3 sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final keys = [
      'Follow strategy',
      'Comic follow strategy',
      'Follow mode',
      'Network follow',
      'New update reminder',
      'Inherit global',
      'Integrate into core reading',
      'Min unread chapters override',
      'Detection signals override',
      'Detect chapters',
      'Detect pages',
      'Detect update time',
      'Cooldown override',
      'Reset overrides',
      'Ch.',
    ];
    for (final k in keys) {
      var hits = 0;
      for (final sec in ['zh_CN', 'zh_TW', 'en_US']) {
        final m = json[sec] as Map<String, dynamic>;
        if (m.containsKey(k)) hits++;
      }
      expect(hits, 3, reason: 'key=$k');
    }
  });

  testWidgets('P1-1: home catchUp badge handles disabled+override and badgeOnly accurately', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('auditfix1_p1_');
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(() {
      store.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    for (final id in ['1', '2']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: 'Work $id',
        chapters: _chapters(10),
        chaptersKnown: true,
        nowMs: 1000,
      );
    }
    final w1 = _work('eh@1', 'Work 1');
    final w2 = _work('eh@2', 'Work 2');
    final album = TopicAlbum(
      id: 'custom:a',
      title: 'TopicA',
      kind: TopicKind.custom,
      works: [w1, w2],
    );
    final snapshot = (
      works: [w1, w2],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: {'eh@1', 'eh@2'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['custom:a'],
          homeBadgeIndicator: true,
          homeHeroMode: TopicFollowHeroMode.disabled,
          catchUpHeroMode: TopicFollowHeroMode.disabled,
          catchUpMinUnreadChapters: 1,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(
              catchUpHeroMode: TopicFollowHeroMode.takeover,
            ),
          },
        ),
      ).toJson(),
    };
    final repo = TopicRepository(settings: settings);
    final read = {
      'eh@1': {'1', '2', '3'},
      'eh@2': {'1', '2', '3'},
    };

    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LauncherHomePage.coreReadingForTesting(
              config: const LauncherHomeConfig(showTopicsShelf: true),
              topicSnapshot: snapshot,
              topicRepository: repo,
              followUpdateStore: store,
              readEpisodesLoader: () => read,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Case A: global disabled + only eh@1 overrides takeover -> strictly 1 (not 2).
    expect(find.textContaining('Catch-up 1'), findsOneWidget);

    // Case B & P2-1: external saveScope with badgeOnly on eh@2 live-updates badge to 2!
    repo.saveScope(
      const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['custom:a'],
          homeBadgeIndicator: true,
          homeHeroMode: TopicFollowHeroMode.disabled,
          catchUpHeroMode: TopicFollowHeroMode.disabled,
          catchUpMinUnreadChapters: 1,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(
              catchUpHeroMode: TopicFollowHeroMode.takeover,
            ),
            'eh@2': TopicFollowWorkRule(
              catchUpHeroMode: TopicFollowHeroMode.badgeOnly,
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Catch-up 2'), findsOneWidget);

    // Case C: global takeover + eh@1 badgeOnly + eh@2 disabled -> strictly 1.
    repo.saveScope(
      const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['custom:a'],
          homeBadgeIndicator: true,
          homeHeroMode: TopicFollowHeroMode.disabled,
          catchUpHeroMode: TopicFollowHeroMode.takeover,
          catchUpMinUnreadChapters: 1,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(
              catchUpHeroMode: TopicFollowHeroMode.badgeOnly,
            ),
            'eh@2': TopicFollowWorkRule(
              catchUpHeroMode: TopicFollowHeroMode.disabled,
            ),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Catch-up 1'), findsOneWidget);
  });

  test('P2-3: scheduler resolves per-work rule stored under secondary alias', () async {
    final dir = Directory.systemTemp.createTempSync('auditfix1_p2_3_');
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(() {
      store.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    const baseMs = 5000000;
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'MergedWork',
      maxPage: 20,
      chapters: _chapters(1),
      chaptersKnown: true,
      nowMs: baseMs,
    );
    final fetched = <String>[];
    final scheduler = FollowUpdateScheduler(
      store: store,
      maxRetries: 0,
      retryDelay: Duration.zero,
      fetcher: (source, id) async {
        fetched.add('$source@$id');
        return FollowFetchedDetails(
          title: 'MergedWork',
          maxPage: 35,
          chapters: _chapters(1),
          chaptersKnown: true,
        );
      },
    );
    final merged = TopicWorkItem(
      workKey: 'alias:m1',
      memberKeys: const ['eh@1', 'jm@2'],
      title: 'MergedWork',
    );
    final album = TopicAlbum(
      id: 'custom:a',
      title: 'TopicA',
      kind: TopicKind.custom,
      works: [merged],
    );
    // Rule stored on secondary member jm@2: cooldown 6h + detectPages false.
    final config = const TopicFollowConfig(
      followedTopicIds: ['custom:a'],
      workCooldownMinutes: 60,
      detectPages: true,
      workRulesByKey: {
        'jm@2': TopicFollowWorkRule(
          workCooldownHours: 6,
          detectPages: false,
        ),
      },
    );
    // At +2h, secondary alias cooldown blocks fetching eh@1.
    await scheduler.run(
      albums: [album],
      config: config,
      trigger: FollowCheckTrigger.timer,
      nowMs: baseMs + const Duration(hours: 2).inMilliseconds,
    );
    expect(fetched, isEmpty);

    // At +7h, fetches eh@1 but ignores page change due to jm@2 detectPages=false.
    await scheduler.run(
      albums: [album],
      config: config,
      trigger: FollowCheckTrigger.timer,
      nowMs: baseMs + const Duration(hours: 7).inMilliseconds,
    );
    expect(fetched, ['eh@1']);
    expect(store.listEvents(limit: 10), isEmpty);
  });

  testWidgets('P3-1: mode=off in policy dialog leaves no orphan work rule', (
    tester,
  ) async {
    TopicFollowConfig? result;
    final initial = const TopicFollowConfig(
      followedWorkKeys: ['eh@1'],
      workRulesByKey: {
        'eh@1': TopicFollowWorkRule(catchUpMinUnread: 3),
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const ValueKey('open_off'),
              onPressed: () async {
                result = await showComicFollowPolicyDialog(
                  ctx,
                  workKey: 'eh@1',
                  comicTitle: 'Sample',
                  config: initial,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open_off')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('comic_follow_policy_mode_off')),
    );
    await tester.tap(find.byKey(const ValueKey('comic_follow_policy_mode_off')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('comic_follow_policy_min_unread_5')),
    );
    await tester.tap(
      find.byKey(const ValueKey('comic_follow_policy_min_unread_5')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('comic_follow_policy_save')),
    );
    await tester.tap(find.byKey(const ValueKey('comic_follow_policy_save')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.followedWorkKeys, isNot(contains('eh@1')));
    expect(result!.workRulesByKey.containsKey('eh@1'), isFalse);
  });

  testWidgets('P2-5 & P3-2: workspace respects same-length rule edit & excluded topic works', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('auditfix1_p2_5_');
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(() {
      store.dispose();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    // Record unseen update on eh@2 (which will be excluded from custom:a)
    // and baseline snapshot on eh@1 (which has 5 unread chapters).
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'Included',
      chapters: _chapters(10),
      chaptersKnown: true,
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Excluded',
      chapters: _chapters(2),
      chaptersKnown: true,
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Excluded',
      chapters: _chapters(3),
      chaptersKnown: true,
      nowMs: 2000,
    );
    final w1 = _work('eh@1', 'Included');
    final w2 = _work('eh@2', 'Excluded');
    final album = TopicAlbum(
      id: 'custom:a',
      title: 'TopicA',
      kind: TopicKind.custom,
      works: [w1, w2],
    );
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['custom:a'],
          excludedWorkKeysByTopicId: {
            'custom:a': ['eh@2'],
          },
          catchUpMinUnreadChapters: 10,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(catchUpMinUnread: 10),
          },
        ),
      ).toJson(),
    };
    final repo = TopicRepository(settings: settings);
    final snapshot = (
      works: [w1, w2],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: {'eh@1', 'eh@2'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    tester.view.physicalSize = const Size(600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          followUpdateStore: store,
          initialSnapshot: snapshot,
          readEpisodesLoader: () => {
            'eh@1': {'1', '2', '3', '4', '5'}, // 5 unread
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Open follow workspace tab -> topics tab.
    Future<void> tapKey(String k) async {
      final f = find.byKey(ValueKey(k));
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tapKey('topic_nav_follow');
    // Excluded eh@2 unseen event must NOT appear in TopicA chip preview/count.
    final cardFinder = find.byKey(
      const ValueKey('topic_follow_topic_chip_custom:a'),
    );
    expect(cardFinder, findsOneWidget);
    expect(
      find.descendant(of: cardFinder, matching: find.textContaining('Excluded')),
      findsNothing,
    );
    expect(
      find.descendant(of: cardFinder, matching: find.textContaining('1 new')),
      findsNothing,
    );
    // Same-length in-place value edit: catchUpMinUnread 10 -> 3 (both map len 1).
    repo.saveScope(
      const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['custom:a'],
          excludedWorkKeysByTopicId: {
            'custom:a': ['eh@2'],
          },
          catchUpMinUnreadChapters: 10,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(catchUpMinUnread: 3),
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapKey('topic_follow_filter_catchup');
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@1')),
      findsOneWidget,
    );
  });

  test('P2-7: buildFollowWorkChangeSummary avoids wrong flat title on multi-group', () {
    final multiSnap = FollowWorkSnapshot(
      sourceKey: 'eh',
      comicId: '1',
      title: 'Multi',
      chapters: const [
        FollowChapterEntry(group: 'Tankobon', id: 'v1', title: 'Vol 1'),
        FollowChapterEntry(group: 'Tankobon', id: 'v2', title: 'Vol 2'),
        FollowChapterEntry(group: 'Serial', id: 's1', title: 'Ch 1'),
      ],
      chapterCount: 3,
    );
    final work = TopicWorkItem(
      workKey: 'eh@1',
      memberKeys: const ['eh@1'],
      title: 'Multi',
      historyEp: 1,
    );
    final summary = buildFollowWorkChangeSummary(
      work: work,
      snapshot: multiSnap,
      catchUp: null,
      lastReadGroupName: null,
    );
    expect(summary.lastProgress, isNotNull);
    expect(summary.lastProgress!.ep, 1);
    expect(summary.lastProgress!.chapterTitle, isNull);

    // Single-group snapshot still resolves chapter title safely.
    final singleSnap = FollowWorkSnapshot(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Single',
      chapters: const [
        FollowChapterEntry(group: '', id: 'c1', title: 'Ep 1'),
        FollowChapterEntry(group: '', id: 'c2', title: 'Ep 2'),
      ],
      chapterCount: 2,
    );
    final singleSummary = buildFollowWorkChangeSummary(
      work: work,
      snapshot: singleSnap,
      catchUp: null,
    );
    expect(singleSummary.lastProgress?.chapterTitle, 'Ep 1');
  });
}
