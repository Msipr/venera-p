import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: key,
  canonicalTags: const {'campus'},
  historyEp: 15,
);

List<FollowChapterEntry> _ch(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('three-layer policy inheritance, JSON roundtrip, clamps, legacy', () {
    const config = TopicFollowConfig(
      followedTopicIds: ['t1'],
      intervalHours: 12,
      detectPages: true,
      sourceRulesByKey: {
        'eh': TopicFollowSourceRule(
          detectPages: false,
          dailyCheckHour: 0,
          intervalHours: 6,
          workCooldownMinutes: 15,
        ),
        'jm': TopicFollowSourceRule(enabled: false),
      },
      topicRulesById: {
        't1': TopicFollowTopicRule(
          detectPages: true,
          dailyCheckHour: 23,
          dailyCheckMinute: 30,
          catchUpMinUnreadChapters: 5,
        ),
      },
    );
    final p = resolveEffectiveFollowPolicy(
      config,
      sourceKey: 'eh',
      topicId: 't1',
    );
    expect(p.detectPages, isTrue); // topic > source
    expect(p.dailyCheckHour, 23);
    expect(p.dailyCheckMinute, 30);
    expect(p.intervalHours, 6); // source > global
    expect(p.workCooldownMinutes, 15);
    expect(p.catchUpMinUnreadChapters, 5);
    expect(
      resolveEffectiveFollowPolicy(config, sourceKey: 'jm').enabled,
      isFalse,
    );
    expect(TopicFollowConfig.fromJson(config.toJson()), config);
    // Legacy archive without new keys.
    final legacy = TopicFollowConfig.fromJson({
      'followedTopicIds': ['x'],
      'intervalHours': 9999,
      'entryCooldownMinutes': 0,
      'catchUpMinUnreadChapters': 999,
    });
    expect(legacy.intervalHours, 720);
    expect(legacy.entryCooldownMinutes, 0);
    expect(legacy.catchUpMinUnreadChapters, 200);
    expect(legacy.detectChapters, isTrue);
    expect(legacy.workCooldownMinutes, 60);
    expect(legacy.maxConcurrency, 3);
    expect(legacy.sourceRulesByKey, isEmpty);
    // Rule sentinel clear + clamps.
    const rule = TopicFollowSourceRule(intervalHours: 6, detectPages: false);
    expect(rule.copyWith(intervalHours: null).intervalHours, isNull);
    expect(
      TopicFollowSourceRule.fromJson({'intervalHours': 9999}).intervalHours,
      720,
    );
    expect(
      const TopicFollowTopicRule(
        catchUpMinUnreadChapters: 5,
      ).copyWith(catchUpMinUnreadChapters: null).catchUpMinUnreadChapters,
      isNull,
    );
  });

  test(
    'per-source signal diff: disabled signal updates snapshot, no event',
    () {
      FollowWorkSnapshot snap() => FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '1',
        title: 'One',
        updateTime: '2026-01-01',
        maxPage: 24,
        chapters: _ch(1, 10),
        chapterCount: 10,
        lastCheckAtMs: 1000,
      );
      // Source A: detectPages off -> 24->32 zero event, snapshot updated.
      final a = diffFollowWorkSnapshot(
        previous: snap(),
        sourceKey: 'eh',
        comicId: '1',
        updateTime: '2026-01-01',
        maxPage: 32,
        chapters: _ch(1, 10),
        detectPages: false,
        nowMs: 2000,
      );
      expect(a.event, isNull);
      expect(a.snapshot.maxPage, 32);
      // Source B: chapters off, time on -> time event, no chapter list.
      final b = diffFollowWorkSnapshot(
        previous: snap(),
        sourceKey: 'eh',
        comicId: '1',
        updateTime: '2026-02-01',
        maxPage: 24,
        chapters: _ch(1, 12),
        detectChapters: false,
        nowMs: 2000,
      );
      expect(b.event, isNotNull);
      expect(b.event!.hasTimeChange, isTrue);
      expect(b.event!.hasNewChapters, isFalse);
      expect(b.event!.newChapters, isEmpty);
      expect(b.snapshot.chapterCount, 12);
      // Chapters-only change with chapters off -> no event.
      final c = diffFollowWorkSnapshot(
        previous: snap(),
        sourceKey: 'eh',
        comicId: '1',
        updateTime: '2026-01-01',
        maxPage: 24,
        chapters: _ch(1, 12),
        detectChapters: false,
        nowMs: 2000,
      );
      expect(c.event, isNull);
    },
  );

  test('per-source daily due, disabled skip, custom work cooldown', () async {
    const config = TopicFollowConfig(
      followedTopicIds: ['t1'],
      sourceRulesByKey: {
        'eh': TopicFollowSourceRule(dailyCheckHour: 0, dailyCheckMinute: 0),
        'jm': TopicFollowSourceRule(dailyCheckHour: 12, dailyCheckMinute: 0),
        'xx': TopicFollowSourceRule(enabled: false),
      },
    );
    final at8 = DateTime(2026, 1, 2, 8).millisecondsSinceEpoch;
    final ehDue = evaluatePolicyFollowDue(
      policy: resolveEffectiveFollowPolicy(config, sourceKey: 'eh'),
      config: config,
      trigger: FollowCheckTrigger.topicEnter,
      nowMs: at8,
      lastRunAtMs: at8, // entry cooldown not cooled; daily still due
      lastDailyRunAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
    );
    expect(ehDue.due, isTrue);
    expect(ehDue.triggeredDailyWindow, isTrue);
    final jmDue = evaluatePolicyFollowDue(
      policy: resolveEffectiveFollowPolicy(config, sourceKey: 'jm'),
      config: config,
      trigger: FollowCheckTrigger.timer,
      nowMs: at8,
      lastRunAtMs: at8,
      lastDailyRunAtMs: DateTime(2026, 1, 1, 12).millisecondsSinceEpoch,
    );
    expect(jmDue.due, isFalse);
    expect(
      evaluatePolicyFollowDue(
        policy: resolveEffectiveFollowPolicy(config, sourceKey: 'xx'),
        config: config,
        trigger: FollowCheckTrigger.manual,
        nowMs: at8,
      ).due,
      isFalse,
    );

    // Scheduler: disabled source skipped, cooldown 0 vs 120 exact.
    final dir = Directory.systemTemp.createTempSync('flex_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    final album = TopicAlbum(
      id: 't1',
      title: 'T',
      kind: TopicKind.custom,
      works: [_work('eh@1'), _work('xx@2'), _work('jm@3')],
    );
    var calls = <String>[];
    FollowUpdateScheduler sched() => FollowUpdateScheduler(
      store: store,
      retryDelay: Duration.zero,
      fetcher: (source, id) async {
        calls.add('$source@$id');
        return FollowFetchedDetails(title: id, chapters: _ch(1, 5));
      },
    );
    final cfg2 = config.copyWith(
      sourceRulesByKey: const {
        'eh': TopicFollowSourceRule(workCooldownMinutes: 0),
        'jm': TopicFollowSourceRule(workCooldownMinutes: 120),
        'xx': TopicFollowSourceRule(enabled: false),
      },
    );
    final now = DateTime(2026, 1, 2, 8).millisecondsSinceEpoch;
    var summary = await sched().run(
      albums: [album],
      config: cfg2,
      trigger: FollowCheckTrigger.timer,
      nowMs: now,
    );
    expect(calls..sort(), ['eh@1', 'jm@3']);
    expect(summary.skippedCount, 1); // disabled xx
    calls = [];
    summary = await sched().run(
      albums: [album],
      config: cfg2,
      trigger: FollowCheckTrigger.timer,
      nowMs: now + 60000,
    );
    expect(calls, ['eh@1']); // cooldown 0 rechecks, 120 cools jm
    expect(summary.skippedCount, 2);
  });

  test('scheduler cancel stops in-flight batch', () async {
    final dir = Directory.systemTemp.createTempSync('flex_cancel_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    final album = TopicAlbum(
      id: 't1',
      title: 'T',
      kind: TopicKind.custom,
      works: [_work('eh@1'), _work('eh@2'), _work('eh@3')],
    );
    late FollowUpdateScheduler scheduler;
    scheduler = FollowUpdateScheduler(
      store: store,
      maxConcurrency: 1,
      maxRetries: 0,
      retryDelay: Duration.zero,
      fetcher: (source, id) async {
        scheduler.cancel();
        return FollowFetchedDetails(title: id, chapters: _ch(1, 5));
      },
    );
    final summary = await scheduler.run(
      albums: [album],
      config: const TopicFollowConfig(followedTopicIds: ['t1']),
      trigger: FollowCheckTrigger.manual,
      nowMs: 1000,
    );
    expect(summary.cancelled, isTrue);
    expect(summary.checkedCount, lessThan(3));
  });

  testWidgets(
    'defects: unique exclude keys, manage opens picker, catchup labels',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('flex_ui_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(store.dispose);
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'One',
        chapters: _ch(1, 100),
        nowMs: 1000,
      );
      final album = TopicAlbum(
        id: 'custom:test',
        title: 'Test',
        kind: TopicKind.custom,
        works: [_work('eh@1'), _work('eh@2')],
      );
      final def = CustomTopicDefinition(
        id: 'custom:test',
        title: 'Test',
        mode: CustomTopicMode.rule,
        includeTags: const ['campus'],
      );
      final settings = <String, dynamic>{
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          followConfig: TopicFollowConfig(
            followedTopicIds: ['custom:test'],
            catchUpReminderEnabled: true,
            homeHeroIncludeCatchUp: true,
          ),
        ).toJson(),
        customTopicsPrefsKey: [def.toJson()],
      };
      final repo = TopicRepository(settings: settings, onSave: () {});
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: (
              works: [_work('eh@1'), _work('eh@2')],
              autoAlbums: const [],
              smartAlbums: const [],
              customAlbums: [album],
              knownKeys: {'eh@1', 'eh@2'},
              aliasLookup: const {},
              candidates: const [],
            ),
            initialAlbumId: 'custom:test',
            followUpdateStore: store,
            followUpdateScheduler: FollowUpdateScheduler(
              store: store,
              maxRetries: 0,
              retryDelay: Duration.zero,
              fetcher: (s, id) async =>
                  FollowFetchedDetails(title: id, chapters: _ch(1, 100)),
            ),
            readEpisodesLoader: () => {
              'eh@1': {for (var i = 1; i <= 15; i++) 'c$i'},
            },
            onOpenComic: (key) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Unique exclude keys per work, no duplicate-key exception.
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('topic_work_exclude_from_rule_eh@1')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey('topic_work_exclude_from_rule_eh@2')),
        findsWidgets,
      );
      // Manage on rule topic opens override picker directly.
      await _tap(tester, 'topic_album_manage');
      expect(
        find.byKey(const ValueKey('custom_topic_override_save')),
        findsOneWidget,
      );
      await _tap(tester, 'custom_topic_override_mode_exclude');
      await _tap(tester, 'custom_topic_override_eh@2');
      await _tap(tester, 'custom_topic_override_save');
      expect(repo.loadCustomTopics().single.excludedMemberKeys, ['eh@2']);
      // Catch-up labels: Read chapters / Next chapter (en fallback).
      // Re-remove eh@2 from excluded so it remains a catch-up target.
      await _tap(tester, 'topic_album_manage');
      await _tap(tester, 'custom_topic_override_mode_exclude');
      await _tap(tester, 'custom_topic_override_eh@2');
      await _tap(tester, 'custom_topic_override_save');
      await _tap(tester, 'topic_album_follow_summary_line');
      await _tap(tester, 'topic_album_open_follow_center');
      await _tap(tester, 'topic_follow_filter_catchup');
      expect(find.textContaining('Read chapters 15 / 100'), findsWidgets);
      expect(find.textContaining('Next chapter: Ch 16'), findsWidgets);
    },
  );

  testWidgets('settings free numeric + source rule dialog persists', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('flex_cfg_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    final album = TopicAlbum(
      id: 'custom:test',
      title: 'Test',
      kind: TopicKind.custom,
      works: [_work('eh@1')],
    );
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig(
        followConfig: TopicFollowConfig(followedTopicIds: ['custom:test']),
      ).toJson(),
      customTopicsPrefsKey: const [],
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: (
            works: [_work('eh@1')],
            autoAlbums: const [],
            smartAlbums: const [],
            customAlbums: [album],
            knownKeys: {'eh@1'},
            aliasLookup: const {},
            candidates: const [],
          ),
          followUpdateStore: store,
          followUpdateScheduler: FollowUpdateScheduler(
            store: store,
            maxRetries: 0,
            retryDelay: Duration.zero,
            fetcher: (s, id) async => null,
          ),
          readEpisodesLoader: () => const {},
          onOpenComic: (key) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'topic_follow_center_button');
    await _tap(tester, 'topic_follow_settings_button');
    expect(tester.takeException(), isNull);
    Future<void> enter(String key, String value) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.enterText(finder, value);
      await tester.pumpAndSettle();
    }

    await enter('topic_follow_cfg_interval_input', '7');
    await enter('topic_follow_cfg_work_cooldown_input', '15');
    await _tap(tester, 'topic_follow_source_rule_eh');
    expect(tester.takeException(), isNull);
    await _tap(tester, 'topic_follow_source_detect_chapters');
    await enter('topic_follow_source_daily_hour_input', '23');
    await enter('topic_follow_source_daily_minute_input', '30');
    await _tap(tester, 'topic_follow_source_rule_save');
    await _tap(tester, 'topic_follow_cfg_save');
    final cfg = repo.loadScope().followConfig;
    expect(cfg.intervalHours, 7);
    expect(cfg.workCooldownMinutes, 15);
    final rule = cfg.sourceRulesByKey['eh']!;
    expect(rule.detectChapters, isFalse);
    expect(rule.dailyCheckHour, 23);
    expect(rule.dailyCheckMinute, 30);
  });

  test('translation flex keys in three sections exactly 3 occurrences', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Next chapter',
      'Read chapters',
      'Mark as read',
      'Detect new chapters',
      'Detect page count changes',
      'Detect update time changes',
      'Per-work cooldown (min)',
      'Concurrency',
      'Retries',
      'Request delay (ms)',
      'Per-source rules',
      'Topic follow rule',
      'Enable for this source',
      'Reset to global',
      'New updates in Core Reading',
      'Catch-up reminders in Core Reading',
    ];
    for (final k in keys) {
      for (final loc in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[loc] as Map).containsKey(k), isTrue, reason: '$loc $k');
      }
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
    // zh values for the fixed labels.
    expect((decoded['zh_CN'] as Map)['Next chapter'], '下一话');
    expect((decoded['zh_CN'] as Map)['Read chapters'], '已读');
    expect((decoded['zh_CN'] as Map)['Mark as read'], '标记已看');
  });
}
