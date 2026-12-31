import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets(
    'dual-screen live sync: external saveScope exits empty state & shows synthesized cold-start work',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('follow_sync_11_2a_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
      addTearDown(store.dispose);
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '999',
        title: 'Cold Start Comic',
        cover: '',
        chapters: [
          for (var i = 1; i <= 5; i++)
            FollowChapterEntry(id: 'c$i', title: 'Ep $i'),
        ],
        nowMs: 1000,
      );

      final repo = TopicRepository(settings: {});
      final TopicSnapshot emptySnap = (
        works: const <TopicWorkItem>[],
        autoAlbums: const <TopicAlbum>[],
        smartAlbums: const <TopicAlbum>[],
        customAlbums: const <TopicAlbum>[],
        knownKeys: const <String>{},
        aliasLookup: const <String, String>{},
        candidates: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: emptySnap,
            followUpdateStore: store,
            readEpisodesLoader: () => {
              'eh@999': {'1', '2'},
            },
          ),
        ),
      );
      await tester.pump();
      final followNav = find.byKey(const ValueKey('topic_nav_follow'));
      await tester.ensureVisible(followNav);
      await tester.pump();
      await tester.tap(followNav);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('topic_follow_workspace_empty')),
        findsOneWidget,
      );

      // Simulate right-hand detail page following eh@999 externally.
      final beforeRev = repo.scopeRevision.value;
      repo.saveScope(
        const TopicScopeConfig(
          followConfig: TopicFollowConfig(followedWorkKeys: ['eh@999']),
        ),
      );
      expect(repo.scopeRevision.value, beforeRev + 1);
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('topic_follow_workspace_empty')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('topic_follow_open_all_topic')),
        findsOneWidget,
      );
      expect(find.textContaining('1'), findsWidgets);

      // Unified All view: synthesized cold-start work is listed.
      final allFilter = find.byKey(const ValueKey('topic_follow_filter_all'));
      await tester.ensureVisible(allFilter);
      await tester.pump();
      await tester.tap(allFilter);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('topic_follow_workspace_work_eh@999')),
        findsOneWidget,
      );
      expect(find.text('Cold Start Comic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'synthesizeFollowedWorksFromSnapshots excludes local and deduplicates',
    () {
      const existing = [
        TopicWorkItem(
          workKey: 'alias:1',
          memberKeys: ['eh@1', 'jm@2'],
          title: 'Existing',
        ),
      ];
      final snaps = {
        'eh@1': FollowWorkSnapshot(
          sourceKey: 'eh',
          comicId: '1',
          title: 'Dup',
        ),
        'local@3': FollowWorkSnapshot(
          sourceKey: 'local',
          comicId: '3',
          title: 'Local',
        ),
        'jm@99': FollowWorkSnapshot(
          sourceKey: 'jm',
          comicId: '99',
          title: 'New Follow',
          cover: 'https://example.com/c.jpg',
          chapterCount: 12,
        ),
      };
      final out = synthesizeFollowedWorksFromSnapshots(
        existingWorks: existing,
        config: const TopicFollowConfig(
          followedWorkKeys: ['eh@1', 'local@3', 'jm@99', 'jm@99', 'eh@missing'],
        ),
        snapshotsByWorkKey: snaps,
      );
      expect(out.length, 1);
      expect(out.single.workKey, 'jm@99');
      expect(out.single.memberKeys, ['jm@99']);
      expect(out.single.title, 'New Follow');
      expect(out.single.cover, 'https://example.com/c.jpg');
      expect(out.single.chapterCount, 12);
    },
  );

  test(
    'multi-group catch-up isolates active group and matches reader 1-based keys',
    () {
      final chapters = <FollowChapterEntry>[
        for (var i = 1; i <= 10; i++)
          FollowChapterEntry(group: '连载', id: 's$i', title: '第$i话'),
        for (var i = 1; i <= 5; i++)
          FollowChapterEntry(group: '单行本', id: 'v$i', title: '第$i卷'),
        for (var i = 1; i <= 2; i++)
          FollowChapterEntry(group: '番外', id: 'e$i', title: '番外$i'),
      ];
      final snap = FollowWorkSnapshot(
        sourceKey: 'jm',
        comicId: '42',
        title: 'Grouped Manga',
        chapters: chapters,
      );
      const work = TopicWorkItem(
        workKey: 'jm@42',
        memberKeys: ['jm@42'],
        title: 'Grouped Manga',
      );
      final readKeys = {for (var i = 1; i <= 8; i++) '1-$i'};

      final item = computeFollowCatchUpItem(
        work: work,
        snapshot: snap,
        readEpisodeKeys: readKeys,
      );
      expect(item, isNotNull);
      expect(item!.activeGroupName, '连载');
      expect(item.totalChapters, 10);
      expect(item.readChapters, 8);
      expect(item.unreadChapters, 2);
      expect(item.nextUnreadChapterTitle, '第9话');
      expect(item.latestChapterTitle, '第10话');
      expect(item.groupStatuses.length, 3);
      expect(item.groupStatuses[0].groupName, '连载');
      expect(item.groupStatuses[0].hasReadProgress, isTrue);
      expect(item.groupStatuses[0].unreadChapters, 2);
      expect(item.groupStatuses[1].groupName, '单行本');
      expect(item.groupStatuses[1].hasReadProgress, isFalse);
      expect(item.groupStatuses[1].unreadChapters, 5);
      expect(item.groupStatuses[2].groupName, '番外');
      expect(item.groupStatuses[2].hasReadProgress, isFalse);
      expect(item.groupStatuses[2].unreadChapters, 2);
    },
  );

  test(
    'buildFollowWorkChangeSummary aggregates grouped updates, page change and progress',
    () {
      const work = TopicWorkItem(
        workKey: 'eh@7',
        memberKeys: ['eh@7'],
        title: 'Oneshot & Extra',
        historyEp: 1,
        historyPage: 12,
        historyMaxPage: 24,
      );
      final snap = FollowWorkSnapshot(
        sourceKey: 'eh',
        comicId: '7',
        title: 'Oneshot & Extra',
        maxPage: 32,
        chapters: const [
          FollowChapterEntry(group: '单行本', id: 'v1', title: '第一卷'),
          FollowChapterEntry(group: '番外', id: 'e1', title: '番外一'),
        ],
      );
      const event = FollowUpdateEvent(
        sourceKey: 'eh',
        comicId: '7',
        title: 'Oneshot & Extra',
        detectedAtMs: 2000,
        seen: false,
        hasNewChapters: true,
        hasPageChange: true,
        hasTimeChange: true,
        oldMaxPage: 24,
        newMaxPage: 32,
        oldUpdateTime: '2026-01-01',
        newUpdateTime: '2026-01-10',
        newChapters: [
          FollowChapterEntry(group: '单行本', id: 'v1', title: '第一卷'),
          FollowChapterEntry(group: '番外', id: 'e1', title: '番外一'),
        ],
      );
      final summary = buildFollowWorkChangeSummary(
        work: work,
        snapshot: snap,
        latestEvent: event,
        isLocalOnly: true,
        lastReadGroupName: '单行本',
      );
      expect(summary.isLocalOnly, isTrue);
      expect(summary.hasAnySnapshotChange, isTrue);
      expect(summary.unseenNewChapterCount, 2);
      expect(summary.newChaptersByGroup.keys.toList(), ['单行本', '番外']);
      expect(summary.newChaptersByGroup['单行本']!.single.title, '第一卷');
      expect(summary.newChaptersByGroup['番外']!.single.title, '番外一');
      expect(summary.pageChange, (oldMaxPage: 24, newMaxPage: 32));
      expect(summary.updateTimeChange, (
        oldTime: '2026-01-01',
        newTime: '2026-01-10',
      ));
      expect(summary.lastProgress, isNotNull);
      expect(summary.lastProgress!.ep, 1);
      expect(summary.lastProgress!.page, 12);
      expect(summary.lastProgress!.maxPage, 24);
      expect(summary.lastProgress!.groupName, '单行本');
      expect(summary.lastProgress!.chapterTitle, '第一卷');
    },
  );
}
