import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart'
    show NaviObserver, NaviPane, PaneItemEntry;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/utils/translations.dart';

final _w1 = TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  historyEp: 100,
);
final _w2 = TopicWorkItem(
  workKey: 'eh@2',
  memberKeys: const ['eh@2'],
  title: 'Two',
  historyEp: 15,
);
final _w3 = TopicWorkItem(
  workKey: 'jm@3',
  memberKeys: const ['jm@3'],
  title: 'Three',
);
final _album = TopicAlbum(
  id: 'custom:test',
  title: 'Test Topic',
  kind: TopicKind.custom,
  works: [_w1, _w2, _w3],
);

TopicSnapshot _snapshot() => (
  works: [_w1, _w2, _w3],
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: [_album],
  knownKeys: {'eh@1', 'eh@2', 'jm@3'},
  aliasLookup: const {},
  candidates: const [],
);

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  late Map<String, dynamic> settings;
  var saves = 0;
  final fetched = <String>[];

  TopicFollowConfig config({
    bool takeover = true,
    bool includeUpdates = true,
    bool badge = true,
    List<String> followed = const ['custom:test'],
  }) => TopicFollowConfig(
    followedTopicIds: followed,
    homeHeroTakeover: takeover,
    homeHeroIncludeUpdates: includeUpdates,
    catchUpReminderEnabled: true,
    homeHeroIncludeCatchUp: true,
    homeBadgeIndicator: badge,
    // Keep home-enter auto-check from firing in widget tests:
    // daily off + long entry cooldown with a fresh last-run.
    enableDailyTimeCheck: false,
    entryCooldownMinutes: 1440,
  );

  Future<void> init({TopicFollowConfig? follow}) async {
    dir = Directory.systemTemp.createTempSync('follow_home_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      updateTime: '2026-01-01',
      maxPage: 24,
      chapters: _chapters(1, 100),
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      updateTime: '2026-02-01',
      maxPage: 32,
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
    settings = {
      topicScopeConfigPrefsKey: TopicScopeConfig(
        followConfig: follow ?? config(),
      ).toJson(),
    };
    repo = TopicRepository(settings: settings, onSave: () => saves++);
    repo.saveFollowLastRunAtMs(DateTime.now().millisecondsSinceEpoch);
  }

  FollowUpdateScheduler scheduler() => FollowUpdateScheduler(
    store: store,
    maxRetries: 0,
    retryDelay: Duration.zero,
    fetcher: (source, id) async {
      fetched.add('$source@$id');
      return FollowFetchedDetails(title: 'T$id', chapters: _chapters(1, 103));
    },
  );

  Future<void> pumpHome(
    WidgetTester tester, {
    Size size = const Size(600, 1400),
    double scaler = 1,
    TopicFollowConfig? follow,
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
        home: Scaffold(
          body: SingleChildScrollView(
            child: LauncherHomePage.coreReadingForTesting(
              config: const LauncherHomeConfig(
                heroHeightTier: HeroHeightTier.large,
              ),
              topicSnapshot: _snapshot(),
              topicScope: TopicScopeConfig(followConfig: follow ?? config()),
              followUpdateStore: store,
              followUpdateScheduler: scheduler(),
              topicRepository: repo,
              readEpisodesLoader: () => {
                'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
                'eh@1': {for (var i = 1; i <= 100; i++) 'c$i'},
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('coordinator daily catch-up isolates due source, no repeat', () async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    final coordinator = TopicFollowCoordinator();
    final config = TopicFollowConfig(
      followedTopicIds: const ['custom:test'],
      enableDailyTimeCheck: true,
      dailyCheckHour: 0,
      dailyCheckMinute: 0,
      entryCooldownMinutes: 30,
      sourceRulesByKey: const {
        'jm': TopicFollowSourceRule(dailyCheckHour: 12, dailyCheckMinute: 0),
      },
    );
    final scope = TopicScopeConfig(followConfig: config);
    final now = DateTime(2026, 1, 2, 0, 5).millisecondsSinceEpoch;
    h.repo.saveFollowLastRunAtMs(now - 10 * 60000);
    final summary = await coordinator.triggerIfDue(
      trigger: FollowCheckTrigger.homeEnter,
      albums: [_album],
      scope: scope,
      repository: h.repo,
      store: h.store,
      scheduler: h.scheduler(),
      nowMs: now,
    );
    expect(summary, isNotNull);
    expect(h.fetched.toSet(), {'eh@1', 'eh@2'});
    expect(h.repo.loadFollowLastDailyRunAtMs(), now);
    // 00:10 re-enter: daily done + entry cooldown -> null, no fetch.
    final again = await coordinator.triggerIfDue(
      trigger: FollowCheckTrigger.homeEnter,
      albums: [_album],
      scope: scope,
      repository: h.repo,
      store: h.store,
      scheduler: h.scheduler(),
      nowMs: DateTime(2026, 1, 2, 0, 10).millisecondsSinceEpoch,
    );
    expect(again, isNull);
    expect(h.fetched.length, 2);
    // No followed topics: null, zero writes.
    final savesBefore = h.saves;
    final none = await coordinator.triggerIfDue(
      trigger: FollowCheckTrigger.homeEnter,
      albums: [_album],
      scope: const TopicScopeConfig(),
      repository: h.repo,
      store: h.store,
      scheduler: h.scheduler(),
      nowMs: now,
    );
    expect(none, isNull);
    expect(h.saves, savesBefore);
  });

  testWidgets('hero takeover updates, catch-up fallback, off, mark seen', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pumpHome(tester);
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    expect(find.textContaining('+3 New chapters'), findsWidgets);
    expect(find.textContaining('Ch 101'), findsWidgets);
    expect(find.textContaining('24p → 32p'), findsWidgets);
    // Shelf badges.
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topics_shelf_follow_badge_custom:test')),
      findsOneWidget,
    );
    // Clicking the takeover card marks its events seen.
    expect(h.store.countUnseenEvents(), 1);
    await tester.tap(
      find.byKey(const ValueKey('core_reading_split_info_card')).first,
    );
    await tester.pump();
    expect(h.store.countUnseenEvents(), 0);

    // Updates off -> catch-up card (85 unread, next Ch 16).
    await tester.pumpWidget(const SizedBox());
    await h.pumpHome(tester, follow: h.config(includeUpdates: false));
    expect(find.textContaining('85'), findsWidgets);
    expect(find.textContaining('Ch 16'), findsWidgets);

    // Takeover off -> no follow card.
    await tester.pumpWidget(const SizedBox());
    await h.pumpHome(tester, follow: h.config(takeover: false));
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsNothing,
    );
    expect(find.textContaining('+3 New chapters'), findsNothing);
  });

  testWidgets('shelf badge opens follow center; badge off hides', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pumpHome(tester);
    final badge = find.byKey(const ValueKey('home_topics_follow_badge'));
    await tester.ensureVisible(badge);
    await tester.pump();
    await tester.tap(badge);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_follow_workspace')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_center_subpage')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    await h.pumpHome(tester, follow: h.config(badge: false));
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topics_shelf_follow_badge_custom:test')),
      findsNothing,
    );
  });

  test('main nav badge count pure function', () {
    expect(
      computeMainNavFollowBadgeCount(
        config: const TopicFollowConfig(followedTopicIds: ['a']),
        unseenEventsCount: 3,
      ),
      3,
    );
    expect(
      computeMainNavFollowBadgeCount(
        config: const TopicFollowConfig(
          followedTopicIds: ['a'],
          homeBadgeIndicator: false,
        ),
        unseenEventsCount: 3,
      ),
      0,
    );
    expect(
      computeMainNavFollowBadgeCount(
        config: const TopicFollowConfig(),
        unseenEventsCount: 3,
      ),
      0,
    );
    expect(
      computeMainNavFollowBadgeCount(
        config: const TopicFollowConfig(followedWorkKeys: ['eh@1']),
        unseenEventsCount: 3,
      ),
      3,
    );
  });

  testWidgets('takeover home widths zero overflow', (tester) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    for (final w in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pumpHome(tester, size: Size(w, 1400), scaler: scaler);
        expect(tester.takeException(), isNull, reason: 'w=$w s=$scaler');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  test('translation new keys exactly 3 zones', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Page count updated',
      'Update time changed',
      'updates',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue);
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
    final src = File('lib/pages/launcher_home_page.dart').readAsStringSync();
    expect(
      src.contains(
        'Backdrop'
        'Filter',
      ),
      isFalse,
    );
  });
  testWidgets('NaviPane badge wraps icon in all forms, zero hides', (
    tester,
  ) async {
    final prevPosition = appdata.settings['navPosition'];
    final prevBehavior = appdata.settings['navBehavior'];
    addTearDown(() {
      appdata.settings['navPosition'] = prevPosition;
      appdata.settings['navBehavior'] = prevBehavior;
    });
    Future<void> pumpNav(
      String position,
      String behavior,
      Size size,
      int badge,
    ) async {
      appdata.settings['navPosition'] = position;
      appdata.settings['navBehavior'] = behavior;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: NaviPane(
            paneItems: [
              PaneItemEntry(
                label: 'Home',
                icon: Icons.home_outlined,
                activeIcon: Icons.home,
                badgeCount: badge,
              ),
              PaneItemEntry(
                label: 'Explore',
                icon: Icons.explore_outlined,
                activeIcon: Icons.explore,
              ),
            ],
            paneActions: const [],
            pageBuilder: (_) => const SizedBox.expand(),
            observer: NaviObserver(),
            navigatorKey: GlobalKey<NavigatorState>(),
            navPosition: position,
            navBehavior: behavior,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }

    // Default badgeCount is 0.
    expect(
      PaneItemEntry(
        label: 'x',
        icon: Icons.home,
        activeIcon: Icons.home,
      ).badgeCount,
      0,
    );
    // Bottom icon-only + labeled, side compact + labeled, right side.
    for (final (position, behavior, size) in [
      ('original', 'auto', const Size(360, 800)),
      ('original', 'labeled', const Size(360, 800)),
      ('left', 'compact', const Size(900, 800)),
      ('left', 'labeled', const Size(900, 800)),
      ('right', 'labeled', const Size(900, 800)),
    ]) {
      await pumpNav(position, behavior, size, 3);
      expect(
        find.byKey(const ValueKey('main_nav_follow_badge')),
        findsOneWidget,
        reason: '$position/$behavior',
      );
      expect(find.text('3'), findsOneWidget, reason: '$position/$behavior');
      expect(tester.takeException(), isNull, reason: '$position/$behavior');
      await tester.pumpWidget(const SizedBox());
    }
    await pumpNav('original', 'auto', const Size(360, 800), 0);
    expect(find.byKey(const ValueKey('main_nav_follow_badge')), findsNothing);
  });

  test('takeover group/tags/author/chapters/progress pure', () {
    final work = TopicWorkItem(
      workKey: 'local@1',
      memberKeys: const ['local@1'],
      title: 'One',
      author: 'Author A',
      canonicalTags: const {'Action', 'action', 'Drama', 'Comedy'},
      historyEp: 100,
      historyPage: 80,
      historyMaxPage: 100,
    );
    final album = TopicAlbum(
      id: 'auto:smart:progress-reading',
      title: 'In progress',
      kind: TopicKind.smart,
      works: [work],
    );
    final snapshot = (
      works: [work],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: [album],
      customAlbums: const <TopicAlbum>[],
      knownKeys: {'local@1'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final history = History.fromMap({
      'type': 0,
      'time': 1000,
      'title': 'One',
      'subtitle': '',
      'cover': '',
      'ep': 100,
      'page': 80,
      'id': '1',
      'readEpisode': <String>[],
      'max_page': 100,
    });
    final items = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: const TopicScopeConfig(
        followConfig: TopicFollowConfig(
          followedTopicIds: ['auto:smart:progress-reading'],
        ),
      ),
      unseenEvents: [
        FollowUpdateEvent(
          sourceKey: 'local',
          comicId: '1',
          title: 'One',
          newChapters: _chapters(101, 103),
          oldMaxPage: 24,
          newMaxPage: 32,
          oldUpdateTime: '2026-01-01',
          newUpdateTime: '2026-02-01',
          detectedAtMs: 2000,
          hasNewChapters: true,
          hasPageChange: true,
          hasTimeChange: true,
        ),
      ],
      workSnapshots: const [],
      readEpisodesByWorkKey: const {},
      allHistories: [history],
      tagDictionary: const {'action': '动作', 'drama': '剧情'},
    );
    expect(items.length, 1);
    final item = items.single;
    // Localized smart-album group name (translations empty in
    // this suite, so .tl falls back to the source string).
    expect(item.groupName, 'In progress');
    expect(item.author, 'Author A');
    // Translated, de-duplicated after translation, capped at 6.
    expect(item.tags, ['动作', '剧情', 'Comedy']);
    expect(item.followNewChapters, ['Ch 101', 'Ch 102', 'Ch 103']);
    // changeLines: page/time only, no chapter titles.
    expect(item.followChangeLines, ['24p → 32p', '2026-01-01 → 2026-02-01']);
    expect(item.progressValue, closeTo(0.8, 0.001));
    expect(item.progressText, '80%');
    expect(item.hasProgress, isTrue);
  });

  test('selectHomeShelfTopics pinnedIds first then album.isPinned', () {
    TopicAlbum album(String id, {bool pinned = false}) => TopicAlbum(
      id: id,
      title: id,
      kind: TopicKind.custom,
      works: const [],
      isPinned: pinned,
    );
    final albums = [
      album('a'),
      album('b', pinned: true),
      album('c'),
      album('d', pinned: true),
      album('e'),
    ];
    final picked = selectHomeShelfTopics(
      albums,
      scope: const TopicScopeConfig(pinnedTopicIds: ['e', 'b']),
      seed: 7,
      limit: 3,
    );
    expect(picked.map((a) => a.id), ['e', 'b', 'd']);
  });

  testWidgets('split layouts 360x1000 large and 360x800 standard 225', (
    tester,
  ) async {
    final history = History.fromMap({
      'type': 0,
      'time': 1000,
      'title': 'One',
      'subtitle': '',
      'cover': '',
      'ep': 100,
      'page': 80,
      'id': '1',
      'readEpisode': <String>[],
      'max_page': 100,
    });
    final data = HeroDisplayData(
      id: '1',
      sourceKey: 'local',
      title: 'One',
      cover: '',
      hasProgress: true,
      historyItem: history,
      groupName: 'Test Topic',
      author: 'Author A',
      tags: const ['动作', '剧情', 'Comedy'],
      followBadgeText: '+3 New chapters',
      followChangeLines: const ['24p → 32p', '2026-01-01 → 2026-02-01'],
      followNewChapters: const ['Ch 101', 'Ch 102', 'Ch 103'],
      progressText: '80%',
    );
    Future<void> pumpCard(Size size, HeroHeightTier tier, double scaler) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scaler),
            ),
            child: Scaffold(
              body: LauncherHomePage.heroTopicCardForTesting(
                data: data,
                config: LauncherHomeConfig(heroHeightTier: tier),
                width: size.width,
                viewportHeight: size.height,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$size $tier x$scaler');
    }

    for (final scaler in [1.0, 1.3]) {
      // Large: 360x1000 -> hero height 540, tags visible.
      await pumpCard(const Size(360, 1000), HeroHeightTier.large, scaler);
      final largeCard = tester.getSize(
        find.byKey(const ValueKey('core_reading_split_info_card')),
      );
      // 540 hero height minus the 1px card border (AspectRatio
      // inside the border: 358 / (360/540) = 537).
      expect(largeCard.height, closeTo(537, 0.1));
      expect(
        find.byKey(const ValueKey('core_reading_split_tags')),
        findsOneWidget,
      );
      expect(find.text('动作'), findsOneWidget);
      expect(find.textContaining('Test Topic'), findsOneWidget);
      expect(find.text('Ch 101'), findsOneWidget);
      expect(find.text('Ch 103'), findsOneWidget);
      expect(find.text('24p → 32p'), findsOneWidget);
      expect(find.text('2026-01-01 → 2026-02-01'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('core_reading_follow_progress')),
        findsOneWidget,
      );
      expect(find.text('80%'), findsOneWidget);
      // Dynamic cover width: 360 * 32% (height >= 420) = 115.2.
      final coverSize = tester.getSize(
        find.byKey(const ValueKey('core_reading_split_cover')),
      );
      expect(coverSize.width, greaterThanOrEqualTo(145));
      expect(coverSize.width / coverSize.height, greaterThanOrEqualTo(0.58));
      expect(coverSize.width / coverSize.height, lessThanOrEqualTo(0.85));
      // Read button spans the bottom block width.
      final buttonSize = tester.getSize(
        find.byKey(const ValueKey('core_reading_read_button')),
      );
      expect(buttonSize.width, closeTo(358 - 28, 0.1));
      await tester.pumpWidget(const SizedBox());

      // Standard: 360x800 -> hero height 225, compact, no tags.
      await pumpCard(const Size(360, 800), HeroHeightTier.standard, scaler);
      final stdCard = tester.getSize(
        find.byKey(const ValueKey('core_reading_split_info_card')),
      );
      expect(stdCard.height, closeTo(223.75, 0.1));
      expect(
        find.byKey(const ValueKey('core_reading_split_tags')),
        findsNothing,
      );
      expect(find.text('Ch 101'), findsOneWidget);
      expect(find.text('Ch 102'), findsOneWidget);
      // Chapter chips capped by compact height: third is +1.
      expect(find.text('Ch 103'), findsNothing);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('24p → 32p'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('core_reading_read_button')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });
}
