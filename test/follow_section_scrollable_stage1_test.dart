import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;
const _day = 86400000;

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int? lastRead,
  int? added,
  double? rating,
  int comments = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '',
  inFavorite: true,
  inHistory: lastRead != null,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: progress == TopicReadProgress.unread ? 0 : 3600,
  lastReadAtMs: lastRead,
  addedAtMs: added,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: 2,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
  lastCommentedAtMs: comments > 0 ? _now - _day : null,
);

TopicAlbum _album(String id, TopicKind kind, int seed) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: kind,
  works: [
    _work('eh@$seed-a', lastRead: _now - _day, rating: 4.5, comments: 2),
    _work('eh@$seed-b', lastRead: _now - 60 * _day, rating: 5, comments: 1),
    _work(
      'eh@$seed-c',
      progress: TopicReadProgress.unread,
      added: _now - 2 * _day,
    ),
    _work('eh@$seed-d', lastRead: _now - 3 * _day),
  ],
  favoriteCount: 3,
  inProgressCount: 2,
  totalReadSeconds: 7200 + seed * 100,
  lastActivityMs: _now - _day,
);

TopicSnapshot _richSnapshot() {
  final custom = [
    for (var i = 0; i < 4; i++) _album('custom:c$i', TopicKind.custom, i),
  ];
  final tag = [
    for (var i = 0; i < 6; i++) _album('tag:t$i', TopicKind.tag, 10 + i),
  ];
  final author = [
    for (var i = 0; i < 4; i++)
      _album('auto:author:a$i', TopicKind.author, 20 + i),
  ];
  final smart = [
    _album('auto:smart:progress-reading', TopicKind.smart, 30),
    _album('auto:smart:recent-7d', TopicKind.smart, 31),
    _album('auto:smart:frequent', TopicKind.smart, 32),
    _album('auto:smart:high-rated', TopicKind.smart, 33),
    _album('auto:smart:recent-commented', TopicKind.smart, 34),
    _album('auto:smart:most-commented', TopicKind.smart, 35),
    _album('auto:smart:progress-finished', TopicKind.smart, 36),
    _album('auto:smart:progress-unread', TopicKind.smart, 37),
    _album('auto:smart:month-2026-11', TopicKind.smart, 38),
    _album('auto:smart:month-2026-10', TopicKind.smart, 39),
    _album('auto:smart:month-2026-09', TopicKind.smart, 40),
    _album('auto:smart:month-2026-08', TopicKind.smart, 41),
  ];
  final works = <String, TopicWorkItem>{};
  for (final a in [...custom, ...tag, ...author, ...smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...tag, ...author],
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicSnapshot _emptySnapshot() => (
  works: const [],
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: const [],
  knownKeys: const {},
  aliasLookup: const {},
  candidates: const [],
);

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;

  Future<void> init({
    bool withFollowTarget = true,
    bool withEvent = true,
    TopicDiscoverMode discoverMode = TopicDiscoverMode.portal,
    TopicSmartViewMode smartViewMode = TopicSmartViewMode.workbench,
  }) async {
    dir = Directory.systemTemp.createTempSync('follow_scroll_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    if (withEvent) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '0-a',
        title: 'Work eh@0-a',
        chapters: _chapters(1, 10),
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '0-a',
        title: 'Work eh@0-a',
        chapters: _chapters(1, 12),
        nowMs: 2000,
      );
    }
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: TopicScopeConfig(
        discoverMode: discoverMode,
        smartViewMode: smartViewMode,
        followConfig: TopicFollowConfig(
          followedTopicIds: withFollowTarget
              ? const ['custom:c0']
              : const [],
        ),
      ).toJson(),
    };
    repo = TopicRepository(settings: settings, onSave: () {});
  }

  Future<void> pump(
    WidgetTester tester, {
    required TopicSnapshot snapshot,
    Size size = const Size(480, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot,
          followUpdateStore: store,
          readEpisodesLoader: () => const {},
          onOpenComic: (_) async {},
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

Future<void> _tapChip(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _expectFollowScrollsAway(
  WidgetTester tester, {
  required Finder scrollable,
  required String modeLabel,
}) async {
  final wrapFinder = find.byKey(const ValueKey('topic_hub_follow_section_wrap'));
  final listFinder = find.byKey(const ValueKey('topic_hub_follow_section'));
  expect(wrapFinder, findsOneWidget, reason: '$modeLabel wrap initial');
  expect(listFinder, findsOneWidget, reason: '$modeLabel list initial');
  final initialTop = tester.getTopLeft(wrapFinder).dy;

  await tester.drag(scrollable.first, const Offset(0, -500));
  await tester.pumpAndSettle();

  if (wrapFinder.evaluate().isNotEmpty) {
    final afterTop = tester.getTopLeft(wrapFinder).dy;
    expect(
      afterTop,
      lessThan(initialTop - 100),
      reason: '$modeLabel follow section did not scroll up with content',
    );
  }
  expect(tester.takeException(), isNull, reason: '$modeLabel threw exception');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('follow section scrolls away in all Discover modes', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(discoverMode: TopicDiscoverMode.portal);
    addTearDown(h.dispose);
    await h.pump(tester, snapshot: _richSnapshot());

    for (final (chipKey, scrollableFinder, label) in [
      (
        'topic_discover_portal_toggle',
        find.byKey(const ValueKey('topic_discover_portal')),
        'discover.portal',
      ),
      (
        'topic_discover_mode_smart',
        find.byKey(const ValueKey('topic_discover_smart')),
        'discover.smart',
      ),
      (
        'topic_discover_mode_magazine',
        find.byKey(const ValueKey('topic_discover_magazine')),
        'discover.magazine',
      ),
      (
        'topic_discover_mode_gallery',
        find.byKey(const ValueKey('topic_discover_gallery')),
        'discover.gallery',
      ),
      (
        'topic_discover_mode_tracks',
        find.byKey(const ValueKey('topic_discover_tracks')),
        'discover.tracks',
      ),
      (
        'topic_discover_list_toggle',
        find.byType(ListView).first,
        'discover.list',
      ),
    ]) {
      await _tapChip(tester, chipKey);
      // Scrollable finder for list mode must be the vertical body ListView.
      final target = label == 'discover.list'
          ? find.byWidgetPredicate(
              (w) => w is ListView && w.scrollDirection == Axis.vertical,
            )
          : scrollableFinder;
      await _expectFollowScrollsAway(
        tester,
        scrollable: target,
        modeLabel: label,
      );
      // Reset scroll position back to top before switching modes isn't strictly
      // needed since each mode mounts its own ListView, except for consistency.
    }
  });

  testWidgets('follow section scrolls away in all Smart modes', (tester) async {
    final h = _Harness();
    await h.init(smartViewMode: TopicSmartViewMode.workbench);
    addTearDown(h.dispose);
    await h.pump(tester, snapshot: _richSnapshot());
    await _tapChip(tester, 'topic_nav_smart');

    for (final (chipKey, scrollableFinder, label) in [
      (
        'topic_smart_mode_workbench',
        find.byKey(const ValueKey('topic_smart_workbench')),
        'smart.workbench',
      ),
      (
        'topic_smart_mode_dashboard',
        find.byKey(const ValueKey('topic_smart_dashboard')),
        'smart.dashboard',
      ),
      (
        'topic_smart_mode_timeline',
        find.byKey(const ValueKey('topic_smart_timeline')),
        'smart.timeline',
      ),
      (
        'topic_smart_mode_list',
        find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.vertical,
        ),
        'smart.list',
      ),
    ]) {
      await _tapChip(tester, chipKey);
      await _expectFollowScrollsAway(
        tester,
        scrollable: scrollableFinder,
        modeLabel: label,
      );
    }
  });

  testWidgets('no follow target or no unseen events emits no header', (
    tester,
  ) async {
    final h1 = _Harness();
    await h1.init(withFollowTarget: false, withEvent: true);
    addTearDown(h1.dispose);
    await h1.pump(tester, snapshot: _richSnapshot());
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section_wrap')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    final h2 = _Harness();
    await h2.init(withFollowTarget: true, withEvent: false);
    addTearDown(h2.dispose);
    await h2.pump(tester, snapshot: _richSnapshot());
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section_wrap')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Discover and Smart states keep follow section scrollable', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(
      withFollowTarget: true,
      withEvent: true,
      discoverMode: TopicDiscoverMode.list,
      smartViewMode: TopicSmartViewMode.workbench,
    );
    addTearDown(h.dispose);
    await h.pump(tester, snapshot: _emptySnapshot());

    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('topic_hub_empty')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _tapChip(tester, 'topic_nav_smart');
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('topic_hub_empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
