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

TopicWorkItem _work(String key, {String? title, List<String>? memberKeys}) =>
    TopicWorkItem(
      workKey: key,
      memberKeys: memberKeys ?? [key],
      title: title ?? 'Work $key',
      cover: '',
      inFavorite: true,
      inHistory: true,
      hasProgress: true,
      totalReadSeconds: 3600,
      lastReadAtMs: _now - _day,
      canonicalTags: const {'campus', 'daily'},
      readProgress: TopicReadProgress.reading,
      revisitCount: 2,
    );

TopicSnapshot _snapshotWithWork(TopicWorkItem w) {
  final custom = [
    TopicAlbum(
      id: 'custom:c0',
      title: 'Topic custom:c0',
      kind: TopicKind.custom,
      works: [w],
      favoriteCount: 1,
      inProgressCount: 1,
      totalReadSeconds: 3600,
      lastActivityMs: _now - _day,
    ),
  ];
  return (
    works: [w],
    autoAlbums: const [],
    smartAlbums: const [],
    customAlbums: custom,
    knownKeys: {w.workKey, ...w.memberKeys},
    aliasLookup: const {},
    candidates: const [],
  );
}

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  late TopicSnapshot snapshot;
  late Map<String, Set<String>> readEpisodes;

  void init({
    required bool withCatchUp,
    required bool withEvent,
    TopicWorkItem? customWork,
    String snapshotWorkId = 'catchup-1',
    Map<String, Set<String>>? readMap,
  }) {
    dir = Directory.systemTemp.createTempSync('follow_catchup_entry_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    final work = customWork ?? _work('eh@catchup-1', title: 'CatchUp Manga');
    snapshot = _snapshotWithWork(work);
    readEpisodes =
        readMap ??
        {
          work.workKey: {'c1', 'c2'},
        };
    if (withCatchUp) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: snapshotWorkId,
        title: work.title ?? work.workKey,
        chapters: _chapters(1, 10),
        nowMs: _now - _day,
      );
      if (withEvent) {
        store.recordObservation(
          sourceKey: 'eh',
          comicId: snapshotWorkId,
          title: work.title ?? work.workKey,
          chapters: _chapters(1, 12),
          nowMs: _now,
        );
      }
    } else if (withEvent) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: snapshotWorkId,
        title: work.title ?? work.workKey,
        chapters: _chapters(1, 3),
        nowMs: _now - _day,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: snapshotWorkId,
        title: work.title ?? work.workKey,
        chapters: _chapters(1, 4),
        nowMs: _now,
      );
      readEpisodes = {
        work.workKey: {'c1', 'c2', 'c3', 'c4'},
      };
    }
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: TopicScopeConfig(
        discoverMode: TopicDiscoverMode.portal,
        followConfig: const TopicFollowConfig(
          followedTopicIds: ['custom:c0'],
          catchUpReminderEnabled: true,
          catchUpMinUnreadChapters: 3,
        ),
      ).toJson(),
    };
    repo = TopicRepository(settings: settings, onSave: () {});
  }

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(480, 800),
    double textScale = 1.0,
    bool initialOpenFollowCenter = false,
    int initialFollowTab = 0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: MaterialApp(
          home: TopicHubPage(
            repository: repo,
            initialSnapshot: snapshot,
            followUpdateStore: store,
            readEpisodesLoader: () => readEpisodes,
            onOpenComic: (_) async {},
            initialOpenFollowCenter: initialOpenFollowCenter,
            initialFollowTab: initialFollowTab,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets(
    'initialFollowTab=1 opens directly on Catch-up tab with catch-up work visible',
    (tester) async {
      final h = _Harness()..init(withCatchUp: true, withEvent: false);
      addTearDown(h.dispose);

      expect(h.store.listEvents(limit: 20), isEmpty);

      await h.pump(
        tester,
        initialOpenFollowCenter: true,
        initialFollowTab: 1,
      );

      final catchUpChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_follow_filter_catchup')),
      );
      expect(catchUpChip.selected, isTrue);
      expect(find.text('CatchUp Manga'), findsOneWidget);
      expect(find.text('No updates yet'.tl), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    },
  );

  testWidgets(
    'Hub follow section View all opens Catch-up tab when events empty and catchUps non-empty',
    (tester) async {
      final h = _Harness()..init(withCatchUp: true, withEvent: false);
      addTearDown(h.dispose);

      await h.pump(tester);

      final viewAll = find.descendant(
        of: find.byKey(const ValueKey('topic_hub_follow_section_wrap')),
        matching: find.byType(TextButton),
      );
      expect(viewAll, findsOneWidget);
      await tester.tap(viewAll);
      await tester.pumpAndSettle();

      final catchUpChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_follow_filter_catchup')),
      );
      expect(catchUpChip.selected, isTrue);
      expect(find.text('CatchUp Manga'), findsOneWidget);
      expect(find.text('No updates yet'.tl), findsNothing);
    },
  );

  testWidgets(
    'empty Updates tab shows quick-jump to Catch-up and switches cleanly',
    (tester) async {
      final h = _Harness()..init(withCatchUp: true, withEvent: false);
      addTearDown(h.dispose);

      await h.pump(
        tester,
        initialOpenFollowCenter: true,
        initialFollowTab: 0,
      );

      // Default unified All view shows CatchUp Manga directly (no blank screen).
      expect(find.text('CatchUp Manga'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('topic_follow_filter_updates')));
      await tester.pumpAndSettle();

      expect(find.text('No updates yet'.tl), findsOneWidget);
      final goCatchUp = find.byKey(
        const ValueKey('topic_follow_empty_go_catchup'),
      );
      expect(goCatchUp, findsOneWidget);

      await tester.tap(goCatchUp);
      await tester.pumpAndSettle();

      final catchUpChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_follow_filter_catchup')),
      );
      expect(catchUpChip.selected, isTrue);
      expect(find.text('CatchUp Manga'), findsOneWidget);
    },
  );

  testWidgets(
    'empty Catch-up tab shows quick-jump to Updates when events exist',
    (tester) async {
      final h = _Harness()..init(withCatchUp: false, withEvent: true);
      addTearDown(h.dispose);

      await h.pump(
        tester,
        initialOpenFollowCenter: true,
        initialFollowTab: 1,
      );

      expect(find.text('No catch-up works'.tl), findsOneWidget);
      final goUpdates = find.byKey(
        const ValueKey('topic_follow_empty_go_updates'),
      );
      expect(goUpdates, findsOneWidget);

      await tester.tap(goUpdates);
      await tester.pumpAndSettle();

      final updatesChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_follow_filter_updates')),
      );
      expect(updatesChip.selected, isTrue);
    },
  );

  testWidgets(
    'secondary memberKey snapshot is found consistently in Follow Center catch-up tab',
    (tester) async {
      final work = _work(
        'local@merged-1',
        title: 'MultiSource CatchUp',
        memberKeys: ['eh@primary', 'eh@secondary'],
      );
      final h = _Harness()
        ..init(
          withCatchUp: true,
          withEvent: false,
          customWork: work,
          snapshotWorkId: 'secondary',
          readMap: {
            'eh@secondary': {'c1', 'c2'},
          },
        );
      addTearDown(h.dispose);

      await h.pump(
        tester,
        initialOpenFollowCenter: true,
        initialFollowTab: 1,
      );

      expect(find.text('MultiSource CatchUp'), findsOneWidget);
      expect(find.text('No catch-up works'.tl), findsNothing);
    },
  );

  for (final size in const [Size(360, 740), Size(768, 900)]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets(
        'no overflow/error/BackdropFilter at ${size.width.toInt()}dp x ${scale}x',
        (tester) async {
          final h = _Harness()..init(withCatchUp: true, withEvent: false);
          addTearDown(h.dispose);

          await h.pump(
            tester,
            size: size,
            textScale: scale,
            initialOpenFollowCenter: true,
            initialFollowTab: 0,
          );

          expect(tester.takeException(), isNull);
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.text('CatchUp Manga'), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey('topic_follow_filter_updates')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('topic_follow_empty_go_catchup')),
            findsOneWidget,
          );
        },
      );
    }
  }
}
