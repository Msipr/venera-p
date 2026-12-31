import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late Map<String, dynamic> settings;
  late TopicRepository repo;
  late List<TopicWorkItem> works;
  late List<TopicAlbum> customAlbums;
  late FollowUpdateScheduler scheduler;
  final List<String> openedComics = [];

  void init({
    TopicFollowConfig? followConfig,
    bool withUncheckedCloud = true,
  }) {
    dir = Directory.systemTemp.createTempSync('follow_unified_15_2b_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');

    // eh@1: has unseen update event (Ch 11, 12 + page delta) & lastReadAtMs.
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'Alpha Comic',
      maxPage: 20,
      chapters: _chapters(1, 10),
      nowMs: DateTime(2026, 12, 29, 10, 0).millisecondsSinceEpoch,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'Alpha Comic',
      maxPage: 28,
      chapters: _chapters(1, 12),
      nowMs: DateTime(2026, 12, 30, 9, 30).millisecondsSinceEpoch,
    );

    // eh@2: catch-up work, checked snapshot, no unseen event.
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Beta Comic',
      chapters: _chapters(1, 40),
      nowMs: DateTime(2026, 12, 30, 8, 15).millisecondsSinceEpoch,
    );
    store.markWorkEventsSeen('eh', '2');

    // eh@3: local-only catch-up work, NO snapshot (must not say Never checked).
    // eh@4: cloud work, NO snapshot (must say Never checked).
    works = [
      TopicWorkItem(
        workKey: 'eh@1',
        memberKeys: const ['eh@1'],
        title: 'Alpha Comic',
        chapterCount: 12,
        historyEp: 10,
        lastReadAtMs: DateTime(2026, 12, 30, 7, 45).millisecondsSinceEpoch,
      ),
      TopicWorkItem(
        workKey: 'eh@2',
        memberKeys: const ['eh@2'],
        title: 'Beta Comic',
        chapterCount: 40,
        historyEp: 12,
        lastReadAtMs: DateTime(2026, 12, 29, 21, 10).millisecondsSinceEpoch,
      ),
      const TopicWorkItem(
        workKey: 'eh@3',
        memberKeys: ['eh@3'],
        title: 'Gamma Local',
        chapterCount: 20,
      ),
      if (withUncheckedCloud)
        const TopicWorkItem(
          workKey: 'eh@4',
          memberKeys: ['eh@4'],
          title: 'Delta Unchecked',
          chapterCount: 15,
        ),
    ];

    customAlbums = [
      TopicAlbum(
        id: 'custom:t1',
        title: 'Action Topic',
        kind: TopicKind.custom,
        works: [works[0], works[1]],
      ),
    ];

    final cfg =
        followConfig ??
        TopicFollowConfig(
          followedTopicIds: const ['custom:t1'],
          followedWorkKeys: [
            'eh@3',
            if (withUncheckedCloud) 'eh@4',
          ],
          networkCheckDisabledWorkKeys: const ['eh@3'],
          enableDailyTimeCheck: false,
          checkOnTopicEnter: false,
        );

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
    Size size = const Size(420, 900),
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
              'eh@2': {for (var i = 1; i <= 12; i++) 'c$i'},
            },
            onOpenComic: (key, {title, cover}) async {
              openedComics.add(key);
            },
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

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets(
    'unified single-page layout removes old 4 tabs and bare cloud/bell buttons',
    (tester) async {
      final h = _Harness()..init();
      addTearDown(h.dispose);
      await h.pump(tester);
      await _tapKey(tester, 'topic_nav_follow');

      // Toolbar keys all present.
      for (final k in [
        'topic_follow_workspace',
        'topic_follow_check_now',
        'topic_follow_mark_all_seen',
        'topic_follow_batch_mode_toggle',
        'topic_follow_open_all_topic',
        'topic_follow_workspace_layout_btn',
        'topic_follow_settings_button',
        'topic_follow_topics_strip',
        'topic_follow_topics_manage_btn',
        'topic_follow_filter_bar',
        'topic_follow_filter_all',
        'topic_follow_filter_updates',
        'topic_follow_filter_catchup',
        'topic_follow_filter_cloud',
        'topic_follow_filter_local',
      ]) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }

      // Old 4 split tabs and bare cloud/bell buttons are completely gone.
      for (final legacy in [
        'topic_follow_tab_updates',
        'topic_follow_tab_catchup',
        'topic_follow_tab_topics',
        'topic_follow_workspace_tab_works',
        'topic_follow_workspace_all_followed_card',
        'topic_follow_workspace_local_only_eh@1',
        'topic_follow_workspace_unfollow_eh@1',
      ]) {
        expect(find.byKey(ValueKey(legacy)), findsNothing, reason: legacy);
      }

      // Card metadata: Last read, Last checked, mode pills.
      expect(find.textContaining('Last read'), findsWidgets);
      expect(find.textContaining('Last checked'), findsWidgets);
      expect(find.text('Active network check'), findsWidgets);
      expect(find.textContaining('20p → 28p (+8p)'), findsOneWidget);
      expect(find.textContaining('Read chapters 12 / 40'), findsOneWidget);
      // Scroll to eh@3 (local-only, no snapshot) and verify mode pill + no Never checked.
      final eh3 = find.byKey(const ValueKey('topic_follow_workspace_work_eh@3'));
      await tester.scrollUntilVisible(
        eh3,
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('topic_follow_workspace_works_list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: eh3,
          matching: find.text('Passive tracking only'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: eh3, matching: find.textContaining('Never checked')),
        findsNothing,
      );
      // Scroll to eh@4 (unchecked cloud work) and verify Never checked.
      final eh4 = find.byKey(const ValueKey('topic_follow_workspace_work_eh@4'));
      await tester.scrollUntilVisible(
        eh4,
        200,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('topic_follow_workspace_works_list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: eh4, matching: find.textContaining('Never checked')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'menu opens via overflow button, long-press, and secondary click; actions persist',
    (tester) async {
      final h = _Harness()..init();
      addTearDown(h.dispose);
      await h.pump(tester);
      await _tapKey(tester, 'topic_nav_follow');

      // 1) Open via ⋮ button and toggle eh@1 to local-only.
      await _tapKey(tester, 'topic_follow_work_menu_eh@1');
      expect(find.byKey(const ValueKey('topic_follow_menu_open')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('topic_follow_menu_mark_seen')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_follow_menu_policy')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_follow_menu_toggle_mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_follow_menu_unfollow')),
        findsOneWidget,
      );
      await _tapKey(tester, 'topic_follow_menu_toggle_mode');
      expect(
        h.repo.loadScope().followConfig.networkCheckDisabledWorkKeys,
        contains('eh@1'),
      );

      // 2) Open via long press and mark unseen event seen.
      final card1 = find.byKey(const ValueKey('topic_follow_workspace_work_eh@1'));
      await tester.longPress(card1);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'topic_follow_menu_mark_seen');
      expect(h.store.countUnseenEvents(), 0);

      // 3) Open via desktop secondary click (right-click) and open policy dialog.
      final card2 = find.byKey(const ValueKey('topic_follow_workspace_work_eh@2'));
      await tester.ensureVisible(card2);
      await tester.pumpAndSettle();
      await tester.tap(card2, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'topic_follow_menu_policy');
      expect(find.byKey(const ValueKey('comic_follow_policy_save')), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      // 4) Unfollow eh@4 via menu.
      await _tapKey(tester, 'topic_follow_work_menu_eh@4');
      await _tapKey(tester, 'topic_follow_menu_unfollow');
      expect(
        h.repo.loadScope().followConfig.followedWorkKeys,
        isNot(contains('eh@4')),
      );
      expect(
        find.byKey(const ValueKey('topic_follow_workspace_work_eh@4')),
        findsNothing,
      );
    },
  );

  testWidgets('batch management mode updates mode, seen state, and unfollows', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tapKey(tester, 'topic_nav_follow');

    await _tapKey(tester, 'topic_follow_batch_mode_toggle');
    expect(find.byKey(const ValueKey('topic_follow_batch_bar')), findsOneWidget);

    // Select eh@1 and eh@2 -> switch to local-only.
    await _tapKey(tester, 'topic_follow_batch_check_eh@1');
    await _tapKey(tester, 'topic_follow_batch_check_eh@2');
    await _tapKey(tester, 'topic_follow_batch_local_only');
    final afterLocal = h.repo.loadScope().followConfig;
    expect(afterLocal.networkCheckDisabledWorkKeys, containsAll(['eh@1', 'eh@2']));

    // Select eh@1 and eh@2 -> switch back to cloud check.
    await _tapKey(tester, 'topic_follow_batch_check_eh@1');
    await _tapKey(tester, 'topic_follow_batch_check_eh@2');
    await _tapKey(tester, 'topic_follow_batch_enable_cloud');
    final afterCloud = h.repo.loadScope().followConfig;
    expect(
      afterCloud.networkCheckDisabledWorkKeys,
      isNot(anyOf(contains('eh@1'), contains('eh@2'))),
    );

    // Select all -> batch mark seen.
    await _tapKey(tester, 'topic_follow_batch_select_all');
    await _tapKey(tester, 'topic_follow_batch_mark_seen');
    expect(h.store.countUnseenEvents(), 0);

    // Select eh@3 and eh@4 -> batch unfollow.
    await _tapKey(tester, 'topic_follow_batch_check_eh@3');
    await _tapKey(tester, 'topic_follow_batch_check_eh@4');
    await _tapKey(tester, 'topic_follow_batch_unfollow');
    expect(
      h.repo.loadScope().followConfig.followedWorkKeys,
      isNot(anyOf(contains('eh@3'), contains('eh@4'))),
    );
    expect(
      h.repo.loadScope().followConfig.networkCheckDisabledWorkKeys,
      isEmpty,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@3')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@4')),
      findsNothing,
    );

    // Exit batch mode.
    await _tapKey(tester, 'topic_follow_batch_mode_toggle');
    expect(find.byKey(const ValueKey('topic_follow_batch_bar')), findsNothing);
  });

  testWidgets(
    'open-all-topic button opens All followed; topic chip long-press/right-click menu works',
    (tester) async {
      final h = _Harness()..init();
      addTearDown(h.dispose);
      await h.pump(tester);
      await _tapKey(tester, 'topic_nav_follow');

      // Open in topic view navigates to auto:smart:all-followed.
      await _tapKey(tester, 'topic_follow_open_all_topic');
      expect(find.text('All followed'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Long-press topic chip opens menu -> policy dialog.
      final chip = find.byKey(const ValueKey('topic_follow_topic_chip_custom:t1'));
      expect(chip, findsOneWidget);
      await tester.longPress(chip);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_follow_topic_menu_policy')),
        findsOneWidget,
      );
      await _tapKey(tester, 'topic_follow_topic_menu_policy');
      expect(
        find.byKey(const ValueKey('topic_rule_cfg_save')),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      // Right-click topic chip opens menu -> unfollow removes custom:t1.
      await tester.tap(chip, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await _tapKey(tester, 'topic_follow_topic_menu_unfollow');
      expect(h.repo.loadScope().followConfig.followedTopicIds, isEmpty);
      expect(chip, findsNothing);
    },
  );

  testWidgets(
    'width x textScale matrix (normal + batch): zero overflow, error, blur, duplicate keys',
    (tester) async {
      final h = _Harness()..init();
      addTearDown(h.dispose);
      for (final width in [320.0, 360.0, 420.0, 768.0, 1024.0]) {
        for (final scale in [1.0, 1.3]) {
          await h.pump(tester, size: Size(width, 960), textScale: scale);
          await _tapKey(tester, 'topic_nav_follow');
          expect(
            tester.takeException(),
            isNull,
            reason: 'normal $width x $scale',
          );
          expect(find.byType(ErrorWidget), findsNothing);
          expect(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString().contains('Backdrop'),
            ),
            findsNothing,
          );
          // Enter batch mode and verify zero overflow too.
          await _tapKey(tester, 'topic_follow_batch_mode_toggle');
          expect(
            tester.takeException(),
            isNull,
            reason: 'batch $width x $scale',
          );
          expect(find.byType(ErrorWidget), findsNothing);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
        }
      }
    },
  );

  test('new translation keys exist exactly once in zh_CN, zh_TW, en_US', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Batch manage',
      'Open in topic view',
      'Last checked',
      'Never checked',
      'Switch to local catch-up',
      'Enable cloud check',
      'Mark as seen',
      'Clear selection',
      'Show all followed',
    ];
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
      for (final section in const ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[section] as Map).containsKey(k), isTrue, reason: '$section:$k');
      }
    }
  });
}
