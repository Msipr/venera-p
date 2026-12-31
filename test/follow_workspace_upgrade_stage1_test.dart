import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('TopicFollowConfig Phase 11-2B fields roundtrip & legacy defaults', () {
    const legacyJson = {'followedTopicIds': <String>[]};
    final legacy = TopicFollowConfig.fromJson(legacyJson);
    expect(legacy.workspaceWorkStyle, TopicHubCardStyle.auto);
    expect(legacy.workspaceTopicStyle, TopicHubCardStyle.auto);
    expect(legacy.workspaceGroupingMode, TopicHubGroupingMode.smart);
    expect(legacy.workspaceShowSnapshotDiff, isTrue);
    expect(legacy.workspaceShowLastProgress, isTrue);

    final invalid = TopicFollowConfig.fromJson({
      'workspaceWorkStyle': 'overlayPoster',
      'workspaceTopicStyle': 'timeline',
      'workspaceGroupingMode': 'byReadTime',
      'workspaceShowSnapshotDiff': false,
      'workspaceShowLastProgress': false,
    });
    expect(invalid.workspaceWorkStyle, TopicHubCardStyle.auto);
    expect(invalid.workspaceTopicStyle, TopicHubCardStyle.auto);
    expect(invalid.workspaceGroupingMode, TopicHubGroupingMode.smart);
    expect(invalid.workspaceShowSnapshotDiff, isFalse);
    expect(invalid.workspaceShowLastProgress, isFalse);

    final custom = const TopicFollowConfig().copyWith(
      workspaceWorkStyle: TopicHubCardStyle.grid,
      workspaceTopicStyle: TopicHubCardStyle.magazineSlanted,
      workspaceGroupingMode: TopicHubGroupingMode.none,
      workspaceShowSnapshotDiff: false,
      workspaceShowLastProgress: true,
    );
    final decoded = TopicFollowConfig.fromJson(custom.toJson());
    expect(decoded, custom);
    expect(decoded.hashCode, custom.hashCode);
    expect(decoded.workspaceWorkStyle, TopicHubCardStyle.grid);
    expect(decoded.workspaceTopicStyle, TopicHubCardStyle.magazineSlanted);
    expect(decoded.workspaceGroupingMode, TopicHubGroupingMode.none);
    expect(decoded.workspaceShowSnapshotDiff, isFalse);
    expect(decoded.workspaceShowLastProgress, isTrue);
  });

  group('Phase 11-2B workspace UI', () {
    late Directory dir;
    late FollowUpdateStore store;
    late TopicRepository repo;
    late List<TopicWorkItem> works;
    late List<TopicAlbum> customAlbums;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('follow_ws_11_2b_');
      store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');

      // Work 1: grouped chapters (连载 active with 2 behind, 单行本 5, 番外 2) + new extra/tankobon event.
      final g1 = <FollowChapterEntry>[
        for (var i = 1; i <= 10; i++)
          FollowChapterEntry(group: '连载', id: 's$i', title: '第$i话'),
        for (var i = 1; i <= 4; i++)
          FollowChapterEntry(group: '单行本', id: 'v$i', title: '第$i卷'),
        const FollowChapterEntry(group: '番外', id: 'e1', title: '番外1'),
      ];
      final g2 = <FollowChapterEntry>[
        ...g1,
        const FollowChapterEntry(group: '单行本', id: 'v5', title: '第5卷'),
        const FollowChapterEntry(group: '番外', id: 'e2', title: '番外2'),
      ];
      store.recordObservation(
        sourceKey: 'jm',
        comicId: '1',
        title: 'Grouped Series',
        chapters: g1,
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'jm',
        comicId: '1',
        title: 'Grouped Series',
        chapters: g2,
        nowMs: 2000,
      );

      // Work 2: single-work page change 24p -> 32p (+8p).
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Oneshot Updated',
        maxPage: 24,
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Oneshot Updated',
        maxPage: 32,
        nowMs: 3000,
      );

      // Work 3: catch-up only (no unseen event).
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '3',
        title: 'CatchUp Only',
        chapters: [
          for (var i = 1; i <= 6; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
        ],
        nowMs: 1000,
      );

      // Work 4: cold-start synthesized work present only in FollowUpdateStore.
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '99',
        title: 'Snapshot Only Follow',
        chapters: [
          for (var i = 1; i <= 4; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ep $i'),
        ],
        nowMs: 1000,
      );

      works = const [
        TopicWorkItem(
          workKey: 'jm@1',
          memberKeys: ['jm@1'],
          title: 'Grouped Series',
          historyEp: 8,
          historyPage: 14,
          historyMaxPage: 24,
        ),
        TopicWorkItem(
          workKey: 'eh@2',
          memberKeys: ['eh@2'],
          title: 'Oneshot Updated',
          historyEp: 1,
          historyPage: 20,
          historyMaxPage: 24,
        ),
        TopicWorkItem(
          workKey: 'eh@3',
          memberKeys: ['eh@3'],
          title: 'CatchUp Only',
          historyEp: 2,
        ),
      ];
      customAlbums = [
        TopicAlbum(
          id: 'custom:t1',
          title: 'Followed Alpha',
          kind: TopicKind.custom,
          works: [works[0]],
        ),
        TopicAlbum(
          id: 'custom:t2',
          title: 'Unfollowed Beta',
          kind: TopicKind.custom,
          works: [works[1]],
        ),
        TopicAlbum(
          id: 'custom:t3',
          title: 'Unfollowed Gamma',
          kind: TopicKind.custom,
          works: [works[2]],
        ),
      ];
      repo = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: const TopicScopeConfig(
            followConfig: TopicFollowConfig(
              followedTopicIds: ['custom:t1'],
              followedWorkKeys: ['jm@1', 'eh@2', 'eh@3', 'eh@99'],
              enableDailyTimeCheck: false,
              checkOnTopicEnter: false,
            ),
          ).toJson(),
        },
      );
    });

    tearDown(() {
      store.dispose();
      dir.deleteSync(recursive: true);
    });

    Widget app({Size size = const Size(800, 1400), double scale = 1.0}) {
      return MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: (
            works: works,
            autoAlbums: const [],
            smartAlbums: const [],
            customAlbums: customAlbums,
            knownKeys: const {'jm@1', 'eh@2', 'eh@3'},
            aliasLookup: const {},
            candidates: const [],
          ),
          followUpdateStore: store,
          readEpisodesLoader: () => {
            'jm@1': {for (var i = 1; i <= 8; i++) '1-$i'},
            'eh@3': {'1', '2'},
            'eh@99': {'1'},
          },
        ),
      );
    }

    testWidgets(
      'diff & progress visible by default, toggles hide them cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        // Top nav Follow count includes snapshot-synthesized eh@99 catch-up.
        expect(find.textContaining('Follow'), findsWidgets);

        await _tap(tester, 'topic_nav_follow');
        // Updates tab (default timeline) shows grouped chapters, page delta, progress.
        expect(find.textContaining('单行本'), findsWidgets);
        expect(find.textContaining('番外'), findsWidgets);
        expect(find.textContaining('24p → 32p (+8p)'), findsWidgets);
        expect(find.textContaining('14/24p'), findsWidgets);

        // Open Layout & display sheet and toggle off diff & progress.
        await _tap(tester, 'topic_follow_workspace_layout_btn');
        await _tap(tester, 'topic_follow_ws_toggle_diff');
        await _tap(tester, 'topic_follow_ws_toggle_progress');
        Navigator.of(tester.element(find.byType(SwitchListTile).first)).pop();
        await tester.pumpAndSettle();

        expect(find.textContaining('24p → 32p (+8p)'), findsNothing);
        expect(find.textContaining('14/24p'), findsNothing);
        expect(repo.loadScope().followConfig.workspaceShowSnapshotDiff, isFalse);
        expect(repo.loadScope().followConfig.workspaceShowLastProgress, isFalse);
      },
    );

    testWidgets(
      'all 4 work layouts + smart grouping buckets render cleanly without dupes',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        await _tap(tester, 'topic_nav_follow');
        await _tap(tester, 'topic_follow_filter_all');

        // Default smart grouping (With updates & Catch-up buckets).
        expect(find.text('With updates'), findsOneWidget);
        expect(find.textContaining('Catch-up'), findsWidgets);
        expect(
          find.byKey(const ValueKey('topic_follow_workspace_work_jm@1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_follow_workspace_work_eh@99')),
          findsOneWidget,
        );

        for (final style in [
          TopicHubCardStyle.detailedList,
          TopicHubCardStyle.compactList,
          TopicHubCardStyle.timeline,
          TopicHubCardStyle.grid,
        ]) {
          await _tap(tester, 'topic_follow_workspace_layout_btn');
          await _tap(tester, 'topic_follow_ws_work_style_${style.name}');
          Navigator.of(
            tester.element(find.byType(SwitchListTile).first),
          ).pop();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'style=$style');
        }
      },
    );

    testWidgets(
      'followed topics tab shows bookshelf only; manage sheet toggles any topic',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        await _tap(tester, 'topic_nav_follow');

        // Topics strip displays ONLY Followed Alpha (not Beta/Gamma).
        final strip = find.byKey(const ValueKey('topic_follow_topics_strip'));
        expect(
          find.descendant(
            of: strip,
            matching: find.textContaining('Followed Alpha'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: strip,
            matching: find.textContaining('Unfollowed Beta'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: strip,
            matching: find.textContaining('Unfollowed Gamma'),
          ),
          findsNothing,
        );

        // Open Manage followed topics sheet and toggle Beta on.
        await _tap(tester, 'topic_follow_topics_manage_btn');
        await _tap(tester, 'topic_follow_topic_toggle_custom:t2');
        expect(
          repo.loadScope().followConfig.followedTopicIds,
          contains('custom:t2'),
        );
        Navigator.of(tester.element(find.byType(TextField).first)).pop();
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: strip,
            matching: find.textContaining('Unfollowed Beta'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'width x textScale matrix: zero overflow, zero ErrorWidget, zero blur',
      (tester) async {
        addTearDown(tester.view.reset);
        for (final w in [320.0, 360.0, 600.0, 900.0]) {
          for (final scale in [1.0, 1.3]) {
            tester.view.physicalSize = Size(w, 1000);
            tester.view.devicePixelRatio = 1.0;
            await tester.pumpWidget(app(size: Size(w, 1000), scale: scale));
            await tester.pumpAndSettle();
            await _tap(tester, 'topic_nav_follow');
            expect(tester.takeException(), isNull, reason: 'w=$w s=$scale');
            expect(find.byType(ErrorWidget), findsNothing);
            expect(
              find.byWidgetPredicate(
                (widget) => widget.runtimeType.toString().contains('Backdrop'),
              ),
              findsNothing,
            );
            await _tap(tester, 'topic_follow_filter_updates');
            expect(tester.takeException(), isNull, reason: 'updates w=$w s=$scale');
            await _tap(tester, 'topic_follow_filter_catchup');
            expect(tester.takeException(), isNull, reason: 'catchup w=$w s=$scale');
            await _tap(tester, 'topic_follow_filter_all');
            expect(tester.takeException(), isNull, reason: 'all w=$w s=$scale');
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
          }
        }
      },
    );
  });

  test('new translation keys exist once in each of 3 sections', () {
    final text = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    const keys = [
      'Layout & display',
      'Work layout',
      'Followed topic layout',
      'Grouping',
      'Show snapshot diff',
      'Show last read progress',
      'With updates',
      'Still following',
      'Manage followed topics',
      'No followed topics yet',
      'Follow a topic to see it here',
      'Search topics',
      'Last',
      'new',
      'behind',
      'vols',
      'Updates topics',
      'Catch-up topics',
      'Regular followed topics',
    ];
    for (final k in keys) {
      expect('"$k":'.allMatches(text).length, 3, reason: k);
      for (final section in const ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[section] as Map).containsKey(k), isTrue);
      }
    }
  });
}
