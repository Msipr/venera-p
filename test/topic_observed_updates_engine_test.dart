import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

const int _dayMs = 86400000;
const int _nowMs = 1767096000000; // 2025-12-30T12:00:00Z

TopicWorkItem _work(
  String key, {
  List<String>? memberKeys,
  String? title,
  bool inFavorite = false,
  bool hasProgress = false,
  int totalReadSeconds = 0,
  int? lastReadAtMs,
  TopicReadProgress readProgress = TopicReadProgress.unread,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: memberKeys ?? [key],
  title: title ?? 'Title $key',
  inFavorite: inFavorite,
  hasProgress: hasProgress,
  totalReadSeconds: totalReadSeconds,
  lastReadAtMs: lastReadAtMs,
  readProgress: readProgress,
);

TopicAlbum _album(
  String id,
  List<TopicWorkItem> works, {
  bool isPinned = false,
  int? lastActivityMs,
}) => TopicAlbum(
  id: id,
  title: id,
  kind: TopicKind.custom,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  inProgressCount: 0,
  totalReadSeconds: works.fold(0, (s, w) => s + w.totalReadSeconds),
  isPinned: isPinned,
  lastActivityMs: lastActivityMs,
);

List<FollowChapterEntry> _chapters(int count, {int from = 1}) => [
  for (var i = from; i < from + count; i++)
    FollowChapterEntry(id: '$i', title: 'Ch $i'),
];

void main() {
  group('FollowUpdateStore.loadObservedUpdateIndex', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('observed_updates_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('missing database file returns empty index without creating file', () {
      final dbPath = '${tempDir.path}/missing.db';
      final store = FollowUpdateStore.forTesting(dbPath: dbPath);
      addTearDown(store.dispose);

      final index = store.loadObservedUpdateIndex();
      expect(index.byKey, isEmpty);
      expect(File(dbPath).existsSync(), isFalse);
    });

    test(
      'merges snapshots and latest event per work (active unseen + passive seen + capped titles)',
      () {
        final dbPath = '${tempDir.path}/fu.db';
        final store = FollowUpdateStore.forTesting(dbPath: dbPath);
        addTearDown(store.dispose);

        // Baseline + two events for active work (written in non-monotonic timestamp order).
        store.recordObservation(
          sourceKey: 'eh',
          comicId: 'active',
          title: 'Active',
          chapters: _chapters(10),
          nowMs: _nowMs - 20 * _dayMs,
        );
        // Newer event recorded first (higher detected_at).
        store.recordObservation(
          sourceKey: 'eh',
          comicId: 'active',
          title: 'Active',
          chapters: _chapters(17),
          markEventSeenImmediately: false,
          nowMs: _nowMs - 1 * _dayMs,
        );
        // Older event recorded second with a real chapter increase (higher id, lower detected_at) — must NOT beat newer detected_at.
        store.recordObservation(
          sourceKey: 'eh',
          comicId: 'active',
          title: 'Active',
          chapters: _chapters(19),
          markEventSeenImmediately: true,
          nowMs: _nowMs - 5 * _dayMs,
        );

        // Passive work (seen immediately).
        store.recordObservation(
          sourceKey: 'jm',
          comicId: 'passive',
          title: 'Passive',
          chapters: _chapters(5),
          maxPage: 20,
          nowMs: _nowMs - 10 * _dayMs,
        );
        store.recordObservation(
          sourceKey: 'jm',
          comicId: 'passive',
          title: 'Passive',
          chapters: _chapters(7),
          maxPage: 24,
          markEventSeenImmediately: true,
          nowMs: _nowMs - 2 * _dayMs,
        );

        // Snapshot-only work (no diff event).
        store.recordObservation(
          sourceKey: 'pic',
          comicId: 'snap_only',
          title: 'Snap Only',
          chapters: _chapters(3),
          nowMs: _nowMs - 3 * _dayMs,
        );

        final index = store.loadObservedUpdateIndex();
        expect(index.byKey.length, 3);

        final activeDiff = index.byKey['eh@active']!;
        expect(activeDiff.hasObservedDiff, isTrue);
        expect(activeDiff.unseen, isTrue);
        expect(activeDiff.hasNewChapters, isTrue);
        expect(activeDiff.latestEventAtMs, _nowMs - 1 * _dayMs);
        expect(activeDiff.lastCheckAtMs, _nowMs - 5 * _dayMs);
        expect(activeDiff.addedChapterCount, 7);
        expect(activeDiff.newChapterTitles.length, 5);
        expect(activeDiff.newChapterTitles, [
          'Ch 11',
          'Ch 12',
          'Ch 13',
          'Ch 14',
          'Ch 15',
        ]);

        final passiveDiff = index.byKey['jm@passive']!;
        expect(passiveDiff.hasObservedDiff, isTrue);
        expect(passiveDiff.unseen, isFalse);
        expect(passiveDiff.hasNewChapters, isTrue);
        expect(passiveDiff.hasPageChange, isTrue);
        expect(passiveDiff.latestEventAtMs, _nowMs - 2 * _dayMs);
        expect(passiveDiff.chapterCount, 7);
        expect(passiveDiff.addedChapterCount, 2);
        expect(passiveDiff.newChapterTitles, ['Ch 6', 'Ch 7']);

        final snapOnly = index.byKey['pic@snap_only']!;
        expect(snapOnly.hasObservedDiff, isFalse);
        expect(snapOnly.latestEventAtMs, 0);
        expect(snapOnly.lastCheckAtMs, _nowMs - 3 * _dayMs);
        expect(snapOnly.chapterCount, 3);
      },
    );
  });

  group('Hub sorting and grouping by observed updates', () {
    test('alias lookup picks latestEventAtMs then lastCheckAtMs', () {
      const idx = TopicObservedUpdateIndex(
        byKey: {
          'srcA@1': TopicObservedWorkDiff(
            workKey: 'srcA@1',
            latestEventAtMs: _nowMs - 10 * _dayMs,
            lastCheckAtMs: _nowMs - 1 * _dayMs,
            hasNewChapters: true,
            addedChapterCount: 1,
          ),
          'srcB@1': TopicObservedWorkDiff(
            workKey: 'srcB@1',
            latestEventAtMs: _nowMs - 2 * _dayMs,
            lastCheckAtMs: _nowMs - 2 * _dayMs,
            hasNewChapters: true,
            addedChapterCount: 3,
          ),
        },
      );
      final aliased = _work('srcA@1', memberKeys: ['srcA@1', 'srcB@1']);
      final hit = idx.lookupWork(aliased);
      expect(hit?.workKey, 'srcB@1');
      expect(hit?.addedChapterCount, 3);
    });

    test(
      'recentObservedUpdates sort and byObservedUpdates grouping are exact-once and alias-aware',
      () {
        final wUnseen = _work('eh@unseen');
        final wAlias = _work('srcA@7d', memberKeys: ['srcA@7d', 'srcB@7d']);
        final w30d = _work('eh@30d');
        final wEarlier = _work('eh@earlier');
        final wNone = _work('eh@none');
        final wPinned = _work('eh@pinned');

        const idx = TopicObservedUpdateIndex(
          byKey: {
            'eh@unseen': TopicObservedWorkDiff(
              workKey: 'eh@unseen',
              latestEventAtMs: _nowMs - 20 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 1,
              unseen: true,
            ),
            'srcB@7d': TopicObservedWorkDiff(
              workKey: 'srcB@7d',
              latestEventAtMs: _nowMs - 3 * _dayMs,
              hasPageChange: true,
              addedChapterCount: 0,
              unseen: false,
            ),
            'eh@30d': TopicObservedWorkDiff(
              workKey: 'eh@30d',
              latestEventAtMs: _nowMs - 15 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 2,
              unseen: false,
            ),
            'eh@earlier': TopicObservedWorkDiff(
              workKey: 'eh@earlier',
              latestEventAtMs: _nowMs - 45 * _dayMs,
              hasTimeChange: true,
              unseen: false,
            ),
          },
        );

        final aPinned = _album('a_pinned', [wPinned], isPinned: true);
        final aUnseen = _album('a_unseen', [wUnseen]);
        final a7d = _album('a_7d', [wAlias]);
        final a30d = _album('a_30d', [w30d]);
        final aEarlier = _album('a_earlier', [wEarlier]);
        final aNone = _album('a_none', [wNone]);
        final all = [aNone, aEarlier, a30d, a7d, aUnseen, aPinned];

        final sorted = sortTopicHubAlbums(
          all,
          TopicHubAlbumSort.recentObservedUpdates,
          nowMs: _nowMs,
          observedUpdates: idx,
        );
        expect(sorted.map((a) => a.id).toList(), [
          'a_pinned',
          'a_unseen',
          'a_7d',
          'a_30d',
          'a_earlier',
          'a_none',
        ]);

        final plan = buildTopicHubGroupingPlan(
          albums: all,
          totalTabAlbumCount: all.length,
          mode: TopicHubGroupingMode.byObservedUpdates,
          nowMs: _nowMs,
          observedUpdates: idx,
        );
        expect(plan.sections.map((s) => s.id).toList(), [
          'obs:unseen',
          'obs:7d',
          'obs:30d',
          'obs:earlier',
          'obs:none',
        ]);
        final flatIds = [
          for (final s in plan.sections)
            for (final a in s.albums) a.id,
        ];
        expect(flatIds.toSet().length, all.length);
        expect(flatIds.length, all.length);

        final dirBuckets = buildTopicHubDirectoryBuckets(
          sorted,
          sort: TopicHubAlbumSort.recentObservedUpdates,
          nowMs: _nowMs,
          observedUpdates: idx,
        );
        expect(dirBuckets.map((b) => b.id).toList(), [
          'obs:unseen',
          'obs:7d',
          'obs:30d',
          'obs:earlier',
          'obs:none',
        ]);
        final dirIds = [
          for (final b in dirBuckets)
            for (final a in b.albums) a.id,
        ];
        expect(dirIds.toSet(), all.map((a) => a.id).toSet());
        expect(dirIds.length, all.length);
      },
    );
  });

  group('Topic detail work sorting and grouping by observed updates', () {
    test('sortTopicAlbumWorks and groupTopicAlbumWorks handle all buckets', () {
      final wUnseen = _work('eh@1');
      final w7dBig = _work('eh@2');
      final w7dSmall = _work('eh@3');
      final w30d = _work('eh@4');
      final wEarlier = _work('eh@5');
      final wSnapChecked = _work('eh@6', lastReadAtMs: _nowMs - 50 * _dayMs);
      final wNoSnap = _work('eh@7');

      const idx = TopicObservedUpdateIndex(
        byKey: {
          'eh@1': TopicObservedWorkDiff(
            workKey: 'eh@1',
            latestEventAtMs: _nowMs - 25 * _dayMs,
            hasNewChapters: true,
            addedChapterCount: 1,
            unseen: true,
          ),
          'eh@2': TopicObservedWorkDiff(
            workKey: 'eh@2',
            latestEventAtMs: _nowMs - 2 * _dayMs,
            hasNewChapters: true,
            addedChapterCount: 4,
          ),
          'eh@3': TopicObservedWorkDiff(
            workKey: 'eh@3',
            latestEventAtMs: _nowMs - 2 * _dayMs,
            hasNewChapters: true,
            addedChapterCount: 1,
          ),
          'eh@4': TopicObservedWorkDiff(
            workKey: 'eh@4',
            latestEventAtMs: _nowMs - 14 * _dayMs,
            hasPageChange: true,
          ),
          'eh@5': TopicObservedWorkDiff(
            workKey: 'eh@5',
            latestEventAtMs: _nowMs - 60 * _dayMs,
            hasTimeChange: true,
          ),
          'eh@6': TopicObservedWorkDiff(
            workKey: 'eh@6',
            lastCheckAtMs: _nowMs - 1 * _dayMs,
          ),
        },
      );

      final works = [
        wNoSnap,
        wSnapChecked,
        wEarlier,
        w30d,
        w7dSmall,
        w7dBig,
        wUnseen,
      ];
      final sorted = sortTopicAlbumWorks(
        works,
        TopicAlbumSort.recentObservedUpdates,
        nowMs: _nowMs,
        observedUpdates: idx,
      );
      expect(sorted.map((w) => w.workKey).toList(), [
        'eh@1',
        'eh@2',
        'eh@3',
        'eh@4',
        'eh@5',
        'eh@6',
        'eh@7',
      ]);

      final groups = groupTopicAlbumWorks(
        works,
        TopicAlbumGroupBy.observedUpdates,
        nowMs: _nowMs,
        observedUpdates: idx,
      );
      expect(groups.map((g) => g.id).toList(), [
        'obs:unseen',
        'obs:7d',
        'obs:30d',
        'obs:earlier',
        'obs:none',
      ]);
      final flatKeys = [
        for (final g in groups)
          for (final w in g.works) w.workKey,
      ];
      expect(flatKeys.toSet().length, works.length);
      expect(flatKeys.length, works.length);
    });
  });

  group('resolveRecentObservedWorkUpdates (passive re-discovery)', () {
    test(
      'distinguishes followed unseen vs passive discovery, filters window, sorts and caps',
      () {
        final wFollowedUnseen = _work('eh@followed_unseen');
        final wPassiveReadChapters = _work(
          'eh@passive_read',
          inFavorite: false,
          hasProgress: true,
          readProgress: TopicReadProgress.finished,
          lastReadAtMs: _nowMs - 40 * _dayMs,
        );
        final wPassiveUnreadChapters = _work('eh@passive_unread');
        final wPassivePageOnly = _work(
          'eh@passive_page',
          totalReadSeconds: 1200,
        );
        final wTopicFollowed = _work(
          'srcA@topic_follow',
          memberKeys: ['srcA@topic_follow', 'srcB@topic_follow'],
        );
        final wOld = _work('eh@old');
        final wNoDiff = _work('eh@no_diff');

        const idx = TopicObservedUpdateIndex(
          byKey: {
            'eh@followed_unseen': TopicObservedWorkDiff(
              workKey: 'eh@followed_unseen',
              latestEventAtMs: _nowMs - 10 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 1,
              newChapterTitles: ['Ep 9'],
              unseen: true,
            ),
            'eh@passive_read': TopicObservedWorkDiff(
              workKey: 'eh@passive_read',
              latestEventAtMs: _nowMs - 3 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 2,
              newChapterTitles: ['Ep 11', 'Ep 12'],
              unseen: false,
            ),
            'eh@passive_unread': TopicObservedWorkDiff(
              workKey: 'eh@passive_unread',
              latestEventAtMs: _nowMs - 3 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 2,
              newChapterTitles: ['Ep 5', 'Ep 6'],
              unseen: false,
            ),
            'eh@passive_page': TopicObservedWorkDiff(
              workKey: 'eh@passive_page',
              latestEventAtMs: _nowMs - 1 * _dayMs,
              hasPageChange: true,
              unseen: false,
            ),
            'srcB@topic_follow': TopicObservedWorkDiff(
              workKey: 'srcB@topic_follow',
              latestEventAtMs: _nowMs - 5 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 3,
              unseen: true,
            ),
            'eh@old': TopicObservedWorkDiff(
              workKey: 'eh@old',
              latestEventAtMs: _nowMs - 45 * _dayMs,
              hasNewChapters: true,
              addedChapterCount: 1,
              unseen: false,
            ),
            'eh@no_diff': TopicObservedWorkDiff(
              workKey: 'eh@no_diff',
              lastCheckAtMs: _nowMs - 1 * _dayMs,
            ),
          },
        );

        final album = _album('auto:tag:fav', [wTopicFollowed]);
        const followCfg = TopicFollowConfig(
          followedWorkKeys: ['eh@followed_unseen'],
          followedTopicIds: ['auto:tag:fav'],
        );

        final allWorks = [
          wNoDiff,
          wOld,
          wPassivePageOnly,
          wPassiveUnreadChapters,
          wPassiveReadChapters,
          wTopicFollowed,
          wFollowedUnseen,
        ];

        final resolved = resolveRecentObservedWorkUpdates(
          works: allWorks,
          observedUpdates: idx,
          followConfig: followCfg,
          albums: [album],
          nowMs: _nowMs,
          withinDays: 30,
          limit: 24,
        );

        expect(resolved.map((e) => e.work.workKey).toList(), [
          'srcA@topic_follow',
          'eh@followed_unseen',
          'eh@passive_read',
          'eh@passive_unread',
          'eh@passive_page',
        ]);

        final passiveRead = resolved[2];
        expect(passiveRead.isFollowed, isFalse);
        expect(passiveRead.isPassiveDiscovery, isTrue);
        expect(passiveRead.isUnseen, isFalse);
        expect(passiveRead.addedChapterCount, 2);
        expect(passiveRead.newChapterTitles, ['Ep 11', 'Ep 12']);

        final followedTopicItem = resolved[0];
        expect(followedTopicItem.isFollowed, isTrue);
        expect(followedTopicItem.isPassiveDiscovery, isFalse);
        expect(followedTopicItem.isUnseen, isTrue);

        final capped = resolveRecentObservedWorkUpdates(
          works: allWorks,
          observedUpdates: idx,
          followConfig: followCfg,
          albums: [album],
          nowMs: _nowMs,
          withinDays: 0,
          limit: 3,
        );
        expect(capped.length, 3);
      },
    );
  });
}
