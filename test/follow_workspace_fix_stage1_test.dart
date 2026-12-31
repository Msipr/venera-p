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

TopicWorkItem _w(
  String key,
  String title, {
  List<String>? members,
  int secs = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: members ?? [key],
  title: title,
  totalReadSeconds: secs,
);

final _one = _w('eh@1', 'One', secs: 3600);
final _two = _w('eh@2', 'Two', secs: 7200);
final _four = _w('eh@4', 'Four');
final _alias = _w('eh@9', 'AliasWork', members: ['eh@9', 'eh@1']);
final _albumA = TopicAlbum(
  id: 'custom:a',
  title: 'AlphaTopic',
  kind: TopicKind.custom,
  works: [_one],
);
final _albumB = TopicAlbum(
  id: 'custom:b',
  title: 'BetaTopic',
  kind: TopicKind.custom,
  works: [_one, _four, _two],
);
final _works = [_one, _two, _four];

List<FollowChapterEntry> _chapters(int to) => [
  for (var i = 1; i <= to; i++) FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  int loaderCalls = 0;
  List<TopicWorkItem> works = _works;
  List<TopicAlbum> custom = [_albumA, _albumB];
  List<TopicAlbum> smart = const [];

  Future<void> init(
    TopicFollowConfig follow, {
    List<String> excluded = const [],
  }) async {
    dir = Directory.systemTemp.createTempSync('follow_ws_fix_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    for (final id in ['1', '2', '4']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id == '1' ? 'One' : (id == '2' ? 'Two' : 'Four'),
        chapters: _chapters(100),
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id == '1' ? 'One' : (id == '2' ? 'Two' : 'Four'),
        chapters: _chapters(103),
        nowMs: 2000,
      );
    }
    repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: TopicScopeConfig(
          followConfig: follow,
          excludedAlbumIds: excluded,
        ).toJson(),
      },
    );
  }

  TopicSnapshot snapshot() => (
    works: works,
    autoAlbums: const [],
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: {for (final w in works) w.workKey},
    aliasLookup: const {},
    candidates: const [],
  );

  Future<void> pump(
    WidgetTester tester, {
    String? initialAlbumId,
    Size size = const Size(800, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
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
                FollowFetchedDetails(title: id, chapters: _chapters(100)),
          ),
          readEpisodesLoader: () {
            loaderCalls++;
            return {
              'eh@1': {for (var i = 1; i <= 15; i++) 'c$i'},
              'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
            };
          },
          onOpenComic: (key) async {},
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

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

const _topicConfig = TopicFollowConfig(
  followedTopicIds: ['custom:a'],
  enableDailyTimeCheck: false,
  checkOnTopicEnter: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('P3-8 followUpdates keeps pinned first', () {
    final pinned = TopicAlbum(
      id: 'custom:pinned',
      title: 'Pinned',
      kind: TopicKind.custom,
      works: [_four],
      isPinned: true,
    );
    final sorted = sortTopicHubAlbums(
      [_albumA, pinned],
      TopicHubAlbumSort.followUpdates,
      nowMs: 0,
      followStatus: const TopicFollowRuntimeStatus(
        unseenCountByAlbumId: {'custom:a': 5},
      ),
    );
    expect(sorted.first.id, 'custom:pinned');
  });

  testWidgets('P2-10/P2-11 cross-topic status, residual unseen excluded', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(_topicConfig);
    addTearDown(h.dispose);
    await h.pump(tester, initialAlbumId: 'custom:b');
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
    expect(find.text('One'), findsWidgets);
    expect(find.text('Four'), findsNothing);
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_followed');
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_followed')))).pop();
    await tester.pumpAndSettle();
    expect(find.text('One'), findsWidgets);
    expect(find.text('Two'), findsNothing);
  });

  testWidgets('P2-9 followUpdates re-sorts after mark seen', (tester) async {
    final h = _Harness();
    h.custom = [
      _albumA,
      TopicAlbum(
        id: 'custom:b',
        title: 'BetaTopic',
        kind: TopicKind.custom,
        works: [_four, _two, _w('jm@3', 'Three')],
      ),
    ];
    await h.init(
      const TopicFollowConfig(
        followedTopicIds: ['custom:a', 'custom:b'],
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
    );
    addTearDown(h.dispose);
    h.store.markWorkEventsSeen('eh', '2');
    h.store.markWorkEventsSeen('eh', '4');
    await h.pump(tester, size: const Size(360, 1200));
    await _tap(tester, 'topic_nav_custom');
    await _tap(tester, 'topic_hub_album_sort');
    await _tap(tester, 'topic_hub_sort_followUpdates');
    double dy(String t) => tester.getTopLeft(find.text(t).first).dy;
    expect(dy('AlphaTopic'), lessThan(dy('BetaTopic')));
    h.store.markAllEventsSeen();
    await tester.pumpAndSettle();
    // Beta has more works and wins once unseen counts clear.
    expect(dy('BetaTopic'), lessThan(dy('AlphaTopic')));
  });

  testWidgets('P2-12 all-followed card realtime + excluded hides', (
    tester,
  ) async {
    final h = _Harness();
    h.smart = [
      TopicAlbum(
        id: allFollowedSmartTopicId,
        title: 'All followed',
        kind: TopicKind.smart,
        works: [_four],
      ),
    ];
    await h.init(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@2'],
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
    );
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_nav_follow');
    final openAllBtn = find.byKey(const ValueKey('topic_follow_open_all_topic'));
    expect(openAllBtn, findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('topic_follow_filter_all')),
        matching: find.textContaining('(1)'),
      ),
      findsOneWidget,
    );
    await _tap(tester, 'topic_follow_filter_all');
    await _tap(tester, 'topic_follow_work_menu_eh@2');
    await _tap(tester, 'topic_follow_menu_unfollow');
    expect(openAllBtn, findsNothing);
  });

  testWidgets('P2-12 excluded all-followed hides card', (tester) async {
    final h = _Harness();
    await h.init(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@2'],
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
      excluded: [allFollowedSmartTopicId],
    );
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_nav_follow');
    expect(
      find.byKey(const ValueKey('topic_follow_open_all_topic')),
      findsNothing,
    );
  });

  testWidgets('P3-10 alias update shown and unfollow removes all aliases', (
    tester,
  ) async {
    final h = _Harness();
    h.works = [_alias, _two, _four];
    h.custom = [
      TopicAlbum(
        id: 'custom:a',
        title: 'AlphaTopic',
        kind: TopicKind.custom,
        works: [_alias],
      ),
    ];
    await h.init(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@9', 'eh@1'],
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
    );
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_nav_follow');
    await _tap(tester, 'topic_follow_filter_all');
    expect(find.text('AliasWork'), findsOneWidget);
    expect(find.textContaining('Has updates'), findsWidgets);
    await _tap(tester, 'topic_follow_work_menu_eh@9');
    await _tap(tester, 'topic_follow_menu_unfollow');
    expect(find.text('AliasWork'), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_follow_workspace_empty')),
      findsOneWidget,
    );
  });

  testWidgets('P2-13/P3-7/P3-11 no loader, no layout, matching empty', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(
      const TopicFollowConfig(
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
    );
    addTearDown(h.dispose);
    await h.pump(tester, initialAlbumId: 'custom:b');
    expect(h.loaderCalls, 0);
    await _tap(tester, 'topic_album_filter_sheet_button');
    await _tap(tester, 'topic_album_filter_followed');
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_filter_followed')))).pop();
    await tester.pumpAndSettle();
    expect(find.text('No matching works'), findsOneWidget);
    expect(find.text('No topics yet'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, 'topic_nav_follow');
    expect(find.byKey(const ValueKey('topic_layout_menu')), findsNothing);
  });

  testWidgets('P2-13 workspace single catch-up compute per frame', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(
      const TopicFollowConfig(
        followedWorkKeys: ['eh@2'],
        enableDailyTimeCheck: false,
        checkOnTopicEnter: false,
      ),
    );
    addTearDown(h.dispose);
    await h.pump(tester);
    h.loaderCalls = 0;
    await _tap(tester, 'topic_nav_follow');
    await _tap(tester, 'topic_follow_filter_all');
    expect(h.loaderCalls, lessThanOrEqualTo(1));
  });

  test('translation key three sections', () {
    final text = File('assets/translation.json').readAsStringSync();
    expect('"No matching works":'.allMatches(text).length, 3);
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    expect(decoded.length, greaterThanOrEqualTo(3));
  });
}
