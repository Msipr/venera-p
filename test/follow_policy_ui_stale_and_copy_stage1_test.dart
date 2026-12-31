import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _FollowCenterHarness {
  late Directory dir;
  late FollowUpdateStore store;
  late Map<String, dynamic> settings;
  late TopicRepository repo;
  late List<TopicWorkItem> works;
  late List<TopicAlbum> customAlbums;
  late FollowUpdateScheduler scheduler;

  void init({
    TopicFollowConfig? followConfig,
    TopicHubCardStyle workStyle = TopicHubCardStyle.detailedList,
  }) {
    dir = Directory.systemTemp.createTempSync('follow_policy_16_2d_2_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final oldMs = nowMs - 20 * 86400000;

    // eh@stale1: 20 days idle, 2 read / 10 total, all events marked seen -> stale!
    store.recordObservation(
      sourceKey: 'eh',
      comicId: 'stale1',
      title: 'Dusty Classic',
      chapters: _chapters(1, 10),
      nowMs: oldMs,
    );
    store.markWorkEventsSeen('eh', 'stale1');

    // eh@local2: passive tracking only, no snapshot.
    works = [
      TopicWorkItem(
        workKey: 'eh@stale1',
        memberKeys: const ['eh@stale1'],
        title: 'Dusty Classic',
        chapterCount: 10,
        historyEp: 2,
        lastReadAtMs: oldMs,
      ),
      const TopicWorkItem(
        workKey: 'eh@local2',
        memberKeys: ['eh@local2'],
        title: 'Local Diary',
        chapterCount: 12,
      ),
    ];

    customAlbums = [
      TopicAlbum(
        id: 'custom:t1',
        title: 'Reading List',
        kind: TopicKind.custom,
        works: works,
      ),
    ];

    final cfg = (followConfig ??
            const TopicFollowConfig(
              followedTopicIds: ['custom:t1'],
              networkCheckDisabledWorkKeys: ['eh@local2'],
              enableDailyTimeCheck: false,
              checkOnTopicEnter: false,
            ))
        .copyWith(workspaceWorkStyle: workStyle);

    settings = {
      topicScopeConfigPrefsKey: TopicScopeConfig(followConfig: cfg).toJson(),
      customTopicsPrefsKey: const [],
    };
    repo = TopicRepository(settings: settings, onSave: () {});
    scheduler = FollowUpdateScheduler(
      store: store,
      retryDelay: Duration.zero,
      fetcher: (source, id) async => null,
    );
    store.publishNavBadgeState(
      const FollowNavBadgeSnapshot(
        unseenUpdates: 0,
        staleCount: 1,
        catchUpCount: 1,
      ),
    );
  }

  TopicSnapshot get snapshot => (
    works: works,
    autoAlbums: const <TopicAlbum>[],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: customAlbums,
    knownKeys: {for (final w in works) w.workKey},
    aliasLookup: const <String, String>{},
    candidates: const [],
  );

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: TopicHubPage(
            repository: repo,
            initialSnapshot: snapshot,
            followUpdateStore: store,
            followUpdateScheduler: scheduler,
            readEpisodesLoader: () => {
              'eh@stale1': const {'c1', 'c2'},
            },
            onOpenComic: (key, {title, cover}) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

Future<void> _tapVisible(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('Global follow settings dialog stale & nav badge controls', () {
    testWidgets('edits stale reminder and nav badge flags and persists', (
      tester,
    ) async {
      TopicFollowConfig? saved;
      const initial = TopicFollowConfig(
        staleReminderEnabled: true,
        staleReminderDays: 14,
        homeBadgeIndicator: true,
        navBadgeOnlyOutsideHome: true,
        navBadgeIncludeStale: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                key: const ValueKey('open_cfg'),
                onPressed: () async {
                  saved = await showTopicFollowSettingsDialog(
                    context,
                    initial: initial,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open_cfg')));
      await tester.pumpAndSettle();

      // Verify stale controls visible when enabled.
      expect(
        find.byKey(const ValueKey('topic_follow_cfg_stale_switch')),
        findsOneWidget,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('topic_follow_cfg_stale_days_7')),
      );
      await tester.tap(
        find.byKey(const ValueKey('topic_follow_cfg_stale_days_7')),
      );
      await tester.pumpAndSettle();

      // Custom days input: invalid/empty ignored without crash, then 21.
      final staleInput = find.byKey(
        const ValueKey('topic_follow_cfg_stale_days_input'),
      );
      await tester.ensureVisible(staleInput);
      await tester.enterText(staleInput, '');
      await tester.pumpAndSettle();
      await tester.enterText(staleInput, 'abc');
      await tester.pumpAndSettle();
      await tester.enterText(staleInput, '21');
      await tester.pumpAndSettle();

      // Toggle nav badge sub-options off.
      await _tapVisible(tester, 'topic_follow_cfg_nav_badge_outside_home');
      await _tapVisible(tester, 'topic_follow_cfg_nav_badge_include_stale');

      // Hiding home badge hides sub-options, re-enabling shows them again.
      await _tapVisible(tester, 'topic_follow_cfg_home_badge');
      expect(
        find.byKey(const ValueKey('topic_follow_cfg_nav_badge_outside_home')),
        findsNothing,
      );
      await _tapVisible(tester, 'topic_follow_cfg_home_badge');
      expect(
        find.byKey(const ValueKey('topic_follow_cfg_nav_badge_outside_home')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('topic_follow_cfg_save')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.staleReminderEnabled, true);
      expect(saved!.staleReminderDays, 21);
      expect(saved!.navBadgeOnlyOutsideHome, false);
      expect(saved!.navBadgeIncludeStale, false);

      // Reopen and turn stale switch off.
      TopicFollowConfig? savedOff;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                key: const ValueKey('open_cfg2'),
                onPressed: () async {
                  savedOff = await showTopicFollowSettingsDialog(
                    context,
                    initial: saved!,
                  );
                },
                child: const Text('open2'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open_cfg2')));
      await tester.pumpAndSettle();
      await _tapVisible(tester, 'topic_follow_cfg_stale_switch');
      expect(
        find.byKey(const ValueKey('topic_follow_cfg_stale_days_3')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('topic_follow_cfg_save')));
      await tester.pumpAndSettle();
      expect(savedOff, isNotNull);
      expect(savedOff!.staleReminderEnabled, false);
      expect(savedOff!.staleReminderDays, 21);
    });
  });

  group('Per-work policy dialog inherited echo, stale override & snooze', () {
    testWidgets(
      'echoes inherited effective policy, saves stale overrides & snooze, resets all',
      (tester) async {
        final futureSnooze =
            DateTime.now().millisecondsSinceEpoch + 10 * 86400000;
        const baseConfig = TopicFollowConfig(
          followedTopicIds: ['custom:t1'],
          followedWorkKeys: ['eh@1'],
          homeHeroMode: TopicFollowHeroMode.integrate,
          catchUpHeroMode: TopicFollowHeroMode.disabled,
          staleReminderEnabled: true,
          staleReminderDays: 14,
          workRulesByKey: {
            'eh@1': TopicFollowWorkRule(
              staleReminderEnabled: false,
              staleReminderDays: 3,
            ),
          },
        );
        const albums = [
          TopicAlbum(
            id: 'custom:t1',
            title: 'Fav',
            kind: TopicKind.custom,
            works: [
              TopicWorkItem(
                workKey: 'eh@1',
                memberKeys: ['eh@1'],
                title: 'Hero Work',
              ),
            ],
          ),
        ];

        TopicFollowConfig? updated;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  key: const ValueKey('open_policy'),
                  onPressed: () async {
                    updated = await showComicFollowPolicyDialog(
                      context,
                      workKey: 'eh@1',
                      comicTitle: 'Hero Work',
                      config: baseConfig,
                      albums: albums,
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_policy')));
        await tester.pumpAndSettle();

        // Inherited summary ignores eh@1's own override and shows global 14d & Updates only.
        final summary = tester.widget<Text>(
          find.byKey(const ValueKey('comic_follow_policy_inherited_summary')),
        );
        expect(summary.data, contains('Updates only'));
        expect(summary.data, contains('14d'));

        // Because eh@1 overrides stale to false, days/snooze hidden until switched on.
        expect(
          find.byKey(const ValueKey('comic_follow_policy_stale_days_30')),
          findsNothing,
        );
        await _tapVisible(tester, 'comic_follow_policy_stale_on');
        await _tapVisible(tester, 'comic_follow_policy_stale_days_30');
        final customInput = find.byKey(
          const ValueKey('comic_follow_policy_stale_days_input'),
        );
        await tester.ensureVisible(customInput);
        await tester.enterText(customInput, '10');
        await tester.pumpAndSettle();

        // Snooze 7 days -> shows clear button.
        await _tapVisible(tester, 'comic_follow_policy_snooze_7');
        expect(
          find.byKey(const ValueKey('comic_follow_policy_snooze_clear')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('comic_follow_policy_save')));
        await tester.pumpAndSettle();

        expect(updated, isNotNull);
        final savedRule = updated!.workRulesByKey['eh@1'];
        expect(savedRule, isNotNull);
        expect(savedRule!.staleReminderEnabled, true);
        expect(savedRule.staleReminderDays, 10);
        expect(savedRule.staleSnoozeUntilMs, isNotNull);
        expect(
          savedRule.staleSnoozeUntilMs!,
          greaterThan(DateTime.now().millisecondsSinceEpoch),
        );

        // Reopen with active snooze, clear snooze, save, then reopen & reset.
        final withSnooze = updated!.copyWith(
          workRulesByKey: {
            'eh@1': savedRule.copyWith(staleSnoozeUntilMs: futureSnooze),
          },
        );
        TopicFollowConfig? cleared;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  key: const ValueKey('open_policy2'),
                  onPressed: () async {
                    cleared = await showComicFollowPolicyDialog(
                      context,
                      workKey: 'eh@1',
                      comicTitle: 'Hero Work',
                      config: withSnooze,
                      albums: albums,
                    );
                  },
                  child: const Text('open2'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_policy2')));
        await tester.pumpAndSettle();
        await _tapVisible(tester, 'comic_follow_policy_snooze_clear');
        expect(
          find.byKey(const ValueKey('comic_follow_policy_snooze_7')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('comic_follow_policy_save')));
        await tester.pumpAndSettle();
        expect(cleared!.workRulesByKey['eh@1']?.staleSnoozeUntilMs, isNull);

        // Reset clears all 3 stale fields.
        TopicFollowConfig? resetCfg;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  key: const ValueKey('open_policy3'),
                  onPressed: () async {
                    resetCfg = await showComicFollowPolicyDialog(
                      context,
                      workKey: 'eh@1',
                      comicTitle: 'Hero Work',
                      config: withSnooze,
                      albums: albums,
                    );
                  },
                  child: const Text('open3'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_policy3')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comic_follow_policy_reset')));
        await tester.pumpAndSettle();
        expect(resetCfg!.workRulesByKey['eh@1'], isNull);
      },
    );

    testWidgets(
      'inherited summary reflects topic catch-up override and disabled global stale',
      (tester) async {
        const cfg = TopicFollowConfig(
          followedTopicIds: ['custom:t1'],
          followedWorkKeys: ['eh@1'],
          homeHeroMode: TopicFollowHeroMode.integrate,
          catchUpHeroMode: TopicFollowHeroMode.integrate,
          staleReminderEnabled: false,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  key: const ValueKey('open_p'),
                  onPressed: () => showComicFollowPolicyDialog(
                    context,
                    workKey: 'eh@1',
                    comicTitle: 'Work 1',
                    config: cfg,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open_p')));
        await tester.pumpAndSettle();
        final summary = tester.widget<Text>(
          find.byKey(const ValueKey('comic_follow_policy_inherited_summary')),
        );
        expect(summary.data, contains('Updates & unread'));
        expect(summary.data, contains('Off'));
      },
    );
  });

  group('Follow center stale badge, menu quick snooze & copy unification', () {
    testWidgets(
      'renders stale badge, snoozes and resumes via menu with live navBadgeState updates',
      (tester) async {
        final h = _FollowCenterHarness()..init();
        addTearDown(h.dispose);
        await h.pump(tester);
        await _tapVisible(tester, 'topic_nav_follow');

        final badge = find.byKey(
          const ValueKey('topic_follow_stale_badge_eh@stale1'),
        );
        expect(badge, findsOneWidget);

        // Unified copy present, legacy copy absent.
        expect(find.textContaining('Active network check'), findsWidgets);
        expect(find.textContaining('Passive tracking only'), findsWidgets);
        expect(find.textContaining('Cloud check'), findsNothing);
        expect(find.textContaining('Local catch-up only'), findsNothing);

        // Open menu and snooze 7 days.
        await _tapVisible(tester, 'topic_follow_work_menu_eh@stale1');
        expect(
          find.byKey(const ValueKey('topic_follow_menu_snooze_7')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_follow_menu_snooze_30')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('topic_follow_menu_snooze_7')),
        );
        await tester.pumpAndSettle();

        final snoozedCfg = h.repo.loadScope().followConfig;
        final snoozeMs =
            snoozedCfg.workRulesByKey['eh@stale1']?.staleSnoozeUntilMs;
        expect(snoozeMs, isNotNull);
        expect(snoozeMs!, greaterThan(DateTime.now().millisecondsSinceEpoch));
        expect(badge, findsNothing);
        expect(h.store.navBadgeState.value.staleCount, 0);

        // Re-open menu and resume idle reminder.
        await _tapVisible(tester, 'topic_follow_work_menu_eh@stale1');
        await tester.tap(
          find.byKey(const ValueKey('topic_follow_menu_snooze_clear')),
        );
        await tester.pumpAndSettle();

        final resumedCfg = h.repo.loadScope().followConfig;
        expect(
          resumedCfg.workRulesByKey['eh@stale1']?.staleSnoozeUntilMs,
          isNull,
        );
        expect(badge, findsOneWidget);
        expect(h.store.navBadgeState.value.staleCount, 1);
      },
    );

    testWidgets('renders stale badge in compactList style too', (tester) async {
      final h = _FollowCenterHarness()
        ..init(workStyle: TopicHubCardStyle.compactList);
      addTearDown(h.dispose);
      await h.pump(tester);
      await _tapVisible(tester, 'topic_nav_follow');

      expect(
        find.byKey(const ValueKey('topic_follow_stale_badge_eh@stale1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    for (final size in const [
      Size(320, 740),
      Size(360, 780),
      Size(390, 844),
      Size(768, 1024),
    ]) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets(
          'zero overflow at ${size.width.toInt()}dp x ${scale}x',
          (tester) async {
            final h = _FollowCenterHarness()..init();
            addTearDown(h.dispose);
            await h.pump(tester, size: size, textScale: scale);
            await _tapVisible(tester, 'topic_nav_follow');
            expect(tester.takeException(), isNull);
            expect(find.byType(ErrorWidget), findsNothing);
            expect(find.textContaining('Cloud check'), findsNothing);
            expect(find.textContaining('Local catch-up only'), findsNothing);
          },
        );
      }
    }
  });

  group('Static guards: BackdropFilter & translation keys', () {
    test('zero BackdropFilter in edited production files and 3x translation keys', () {
      for (final path in [
        'lib/pages/topic_hub_page.dart',
        'lib/pages/comic_details_page/comic_page.dart',
      ]) {
        expect(
          File(path).readAsStringSync().contains('BackdropFilter'),
          isFalse,
          reason: path,
        );
      }

      final raw = File('assets/translation.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      const requiredKeys = [
        'Idle reminder days',
        'Show nav badge only outside Home',
        'Include idle reminders in nav badge',
        'Current inherited',
        'Snooze 7 days',
        'Snooze 30 days',
        'Snoozed until',
        'Resume idle reminder',
        'Snooze idle reminder (7d)',
        'Snooze idle reminder (30d)',
      ];
      for (final key in requiredKeys) {
        for (final locale in ['zh_CN', 'zh_TW', 'en_US']) {
          final map = decoded[locale] as Map<String, dynamic>;
          expect(map.containsKey(key), isTrue, reason: 'missing $key in $locale');
        }
        final count = RegExp('"${RegExp.escape(key)}"\\s*:')
            .allMatches(raw)
            .length;
        expect(count, 3, reason: 'expected 3 occurrences for $key');
      }
    });
  });
}
