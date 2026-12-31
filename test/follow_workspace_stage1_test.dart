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

TopicWorkItem _w(String key, String title, {int secs = 0}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  totalReadSeconds: secs,
);

final _w1 = _w('eh@1', 'One', secs: 3600);
final _w2 = _w('eh@2', 'Two', secs: 7200);
final _w3 = _w('jm@3', 'Three');
final _w4 = _w('eh@4', 'Four');
final _works = [_w1, _w2, _w3, _w4];
final _albumA = TopicAlbum(
  id: 'custom:test',
  title: 'Test Topic',
  kind: TopicKind.custom,
  works: [_w1, _w2, _w4],
);
final _albumB = TopicAlbum(
  id: 'auto:smart:x',
  title: 'Smart X',
  kind: TopicKind.smart,
  works: [_w3],
);

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  final opened = <String>[];

  Future<void> init(TopicFollowConfig follow) async {
    dir = Directory.systemTemp.createTempSync('follow_ws_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      chapters: _chapters(1, 100),
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      chapters: _chapters(1, 103),
      nowMs: 2000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Two',
      chapters: _chapters(1, 100),
      nowMs: 1000,
    );
    repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: follow,
        ).toJson(),
      },
    );
  }

  TopicSnapshot snapshot() => (
    works: _works,
    autoAlbums: const [],
    smartAlbums: [_albumB],
    customAlbums: [_albumA],
    knownKeys: {'eh@1', 'eh@2', 'jm@3', 'eh@4'},
    aliasLookup: const {},
    candidates: const [],
  );

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(800, 1400),
    double scaler = 1,
    String? initialAlbumId,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scaler)),
          child: child!,
        ),
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot(),
          initialAlbumId: initialAlbumId,
          followUpdateStore: store,
          followUpdateScheduler: FollowUpdateScheduler(
            store: store,
            maxRetries: 0,
            retryDelay: Duration.zero,
            fetcher: (source, id) async =>
                FollowFetchedDetails(title: id, chapters: _chapters(1, 100)),
          ),
          readEpisodesLoader: () => {
            'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
          },
          onOpenComic: (key) async => opened.add(key),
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

TopicFollowConfig _singleConfig() => const TopicFollowConfig(
  followedWorkKeys: ['eh@2'],
  enableDailyTimeCheck: false,
  checkOnTopicEnter: false,
  catchUpReminderEnabled: true,
);

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('unified candidates include direct single work, deduped', () {
    final candidates = resolveFollowedCatchUpCandidates(
      works: _works,
      albums: [_albumA, _albumB],
      config: _singleConfig(),
    );
    expect(candidates.map((c) => c.work.workKey), ['eh@2']);
    expect(candidates.single.policyTopicId, allFollowedSmartTopicId);
    expect(candidates.single.album.id, allFollowedSmartTopicId);

    final both = resolveFollowedCatchUpCandidates(
      works: _works,
      albums: [_albumA, _albumB],
      config: const TopicFollowConfig(
        followedTopicIds: ['custom:test'],
        followedWorkKeys: ['eh@2', 'jm@3', 'local@9'],
      ),
    );
    expect(both.map((c) => c.work.workKey), ['eh@1', 'eh@2', 'eh@4', 'jm@3']);
    expect(both.last.policyTopicId, allFollowedSmartTopicId);
  });

  test('follow filter/sort/group/hub-sort pure functions', () {
    const status = TopicFollowRuntimeStatus(
      followedWorkKeys: {'eh@1', 'eh@2'},
      unseenWorkKeys: {'eh@1'},
      catchUpUnreadByWorkKey: {'eh@2': 85},
      followedTopicIds: {'custom:test'},
      unseenCountByAlbumId: {'custom:test': 1},
      catchUpCountByAlbumId: {'auto:smart:x': 2},
    );
    expect(
      filterTopicAlbumWorks(
        _works,
        TopicAlbumWorkFilter.followed,
        followStatus: status,
      ).map((w) => w.workKey),
      ['eh@1', 'eh@2'],
    );
    expect(
      filterTopicAlbumWorks(
        _works,
        TopicAlbumWorkFilter.hasUpdates,
        followStatus: status,
      ).map((w) => w.workKey),
      ['eh@1'],
    );
    expect(
      filterTopicAlbumWorks(
        _works,
        TopicAlbumWorkFilter.catchUp,
        followStatus: status,
      ).map((w) => w.workKey),
      ['eh@2'],
    );
    expect(
      sortTopicAlbumWorks(
        [_w4, _w2, _w1],
        TopicAlbumSort.followStatus,
        followStatus: status,
      ).map((w) => w.workKey),
      ['eh@1', 'eh@2', 'eh@4'],
    );
    final groups = groupTopicAlbumWorks(
      _works,
      TopicAlbumGroupBy.followStatus,
      nowMs: 0,
      followStatus: status,
    );
    expect(groups.map((g) => g.id), [
      'follow:updated',
      'follow:catch_up',
      'follow:unfollowed',
    ]);
    final flat = [for (final g in groups) ...g.works];
    expect(flat.length, _works.length);
    expect(flat.map((w) => w.workKey).toSet().length, _works.length);
    // Empty status: everything unfollowed, exact-once.
    final empty = groupTopicAlbumWorks(
      _works,
      TopicAlbumGroupBy.followStatus,
      nowMs: 0,
    );
    expect(empty.single.id, 'follow:unfollowed');
    expect(
      sortTopicHubAlbums(
        [_albumB, _albumA],
        TopicHubAlbumSort.followUpdates,
        nowMs: 0,
        followStatus: status,
      ).map((a) => a.id),
      ['custom:test', 'auto:smart:x'],
    );
  });

  testWidgets('single-work follow: workspace catch-up not empty', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(_singleConfig());
    addTearDown(h.dispose);
    await h.pump(tester);
    // Discover follow section visible for direct-only follow.
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsOneWidget,
    );
    await _tap(tester, 'topic_nav_follow');
    expect(
      find.byKey(const ValueKey('topic_follow_workspace')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_open_all_topic')),
      findsOneWidget,
    );
    await _tap(tester, 'topic_follow_filter_catchup');
    expect(find.text('No catch-up works'), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@2')),
      findsOneWidget,
    );
    expect(find.textContaining('85'), findsWidgets);
    // All followed filter + menu unfollow.
    await _tap(tester, 'topic_follow_filter_all');
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@2')),
      findsOneWidget,
    );
    await _tap(tester, 'topic_follow_work_menu_eh@2');
    await _tap(tester, 'topic_follow_menu_unfollow');
    expect(h.repo.loadScope().followConfig.followedWorkKeys, isEmpty);
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_empty')),
      findsOneWidget,
    );
  });

  testWidgets('all-followed card opens album; center catch-up single', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(_singleConfig());
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_nav_follow');
    await _tap(tester, 'topic_follow_open_all_topic');
    expect(find.text('All followed'), findsWidgets);
    expect(find.text('Two'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Single entry: back on hub follow center tab; no duplicate top button.
    expect(
      find.byKey(const ValueKey('topic_follow_center_button')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_workspace')),
      findsOneWidget,
    );
    await _tap(tester, 'topic_follow_filter_catchup');
    expect(find.text('No catch-up works'), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_work_eh@2')),
      findsOneWidget,
    );
  });

  testWidgets('detail follow filter chips + group by follow status', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(
      const TopicFollowConfig(
        followedTopicIds: ['custom:test'],
        includedWorkKeysByTopicId: {
          'custom:test': ['eh@1', 'eh@2'],
        },
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
        catchUpReminderEnabled: true,
      ),
    );
    addTearDown(h.dispose);
    await h.pump(tester, initialAlbumId: 'custom:test');
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_hasUpdates');
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_hasUpdates')))).pop();
    await tester.pumpAndSettle();
    expect(find.text('One'), findsWidgets);
    expect(find.text('Four'), findsNothing);
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_catchUp');
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_catchUp')))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Two'), findsWidgets);
    // Four is neither followed nor catching up (One may still
    // appear in the follow rail above the work grid).
    expect(find.text('Four'), findsNothing);
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_followed');
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_followed')))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Four'), findsNothing);
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_all');
    // Group by follow status via dropdown.
    await _tap(tester, 'topic_album_group_by');
    await tester.tap(find.text('By follow status').last);
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_group_by')))).pop();
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey('topic_group_header_followStatus_follow:updated'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey('topic_group_header_followStatus_follow:catch_up'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        const ValueKey('topic_group_header_followStatus_follow:unfollowed'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('workspace + detail width matrix, no blur', (tester) async {
    final h = _Harness();
    await h.init(_singleConfig());
    addTearDown(h.dispose);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pump(tester, size: Size(width, 1000), scaler: scaler);
        if (width < 260) {
          await _tap(tester, 'topic_nav_expand');
          await _tap(tester, 'topic_nav_sheet_follow');
        } else {
          await _tap(tester, 'topic_nav_follow');
        }
        expect(
          find.byKey(const ValueKey('topic_follow_workspace')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull, reason: '$width x$scaler');
        await tester.pumpWidget(const SizedBox());
        await h.pump(
          tester,
          size: Size(width, 1000),
          scaler: scaler,
          initialAlbumId: 'custom:test',
        );
        await _tap(tester, 'topic_album_filter_sheet_button');
        expect(
          find.byKey(const ValueKey('topic_album_filter_followed')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(
          tester.takeException(),
          isNull,
          reason: 'detail $width x$scaler',
        );
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  test('translation keys exist in all three zones exactly 3x', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Followed comics',
      'Followed',
      'Has updates',
      'By follow status',
      'Follow status',
      'Follow updates first',
      'Not followed',
      'No followed comics yet',
      'Follow a topic or a comic to see updates here',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue, reason: key);
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
