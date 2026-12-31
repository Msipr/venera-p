import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _w1 = TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  cover: '',
  historyEp: 100,
);
final _w2 = TopicWorkItem(
  workKey: 'eh@2',
  memberKeys: const ['eh@2'],
  title: 'Two',
  cover: '',
  historyEp: 15,
);
final _w3 = TopicWorkItem(
  workKey: 'local@3',
  memberKeys: const ['local@3'],
  title: 'Local',
);
final _album = TopicAlbum(
  id: 'custom:test',
  title: 'Test Topic',
  kind: TopicKind.custom,
  works: [_w1, _w2],
);
final _allAlbum = TopicAlbum(
  id: allFollowedSmartTopicId,
  title: 'All followed',
  kind: TopicKind.smart,
  works: [_w1, _w2],
);

TopicSnapshot _snapshot() => (
  works: [_w1, _w2, _w3],
  autoAlbums: const [],
  smartAlbums: [_allAlbum],
  customAlbums: [_album],
  knownKeys: {'eh@1', 'eh@2', 'local@3'},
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
  final fetched = <String>[];

  TopicFollowConfig config({
    FollowHeroMultiMode mode = FollowHeroMultiMode.artMerged,
    List<String> topics = const ['custom:test'],
    List<String> works = const [],
  }) => TopicFollowConfig(
    followedTopicIds: topics,
    followedWorkKeys: works,
    homeHeroMultiMode: mode,
    enableDailyTimeCheck: false,
    entryCooldownMinutes: 1440,
  );

  Future<void> init({
    TopicFollowConfig? follow,
    bool secondEvent = true,
  }) async {
    dir = Directory.systemTemp.createTempSync('all_followed_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    for (final id in ['1', '2']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id == '1' ? 'One' : 'Two',
        cover: '',
        updateTime: '2026-01-01',
        maxPage: 24,
        chapters: _chapters(1, 100),
        nowMs: 1000,
      );
    }
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      cover: '',
      updateTime: '2026-02-01',
      maxPage: 32,
      chapters: _chapters(1, 103),
      nowMs: 2000,
    );
    if (secondEvent) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Two',
        cover: '',
        updateTime: '2026-02-01',
        maxPage: 30,
        chapters: _chapters(1, 102),
        nowMs: 2100,
      );
    }
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: TopicScopeConfig(
        followConfig: follow ?? config(),
      ).toJson(),
    };
    repo = TopicRepository(settings: settings, onSave: () {});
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
    required TopicFollowConfig follow,
    Size size = const Size(600, 1400),
    double scaler = 1,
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
              topicScope: TopicScopeConfig(followConfig: follow),
              followUpdateStore: store,
              followUpdateScheduler: scheduler(),
              topicRepository: repo,
              readEpisodesLoader: () => const {},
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

  test('scheme A toggle, resolve all, config round-trip', () {
    const base = TopicFollowConfig(followedTopicIds: ['custom:test']);
    expect(base.hasAnyFollowTargets, isTrue);
    expect(
      isWorkCurrentlyFollowed(workKey: 'eh@1', albums: [_album], config: base),
      isTrue,
    );
    final off = toggleSingleWorkFollow(
      workKey: 'eh@1',
      albums: [_album],
      config: base.copyWith(followedWorkKeys: ['eh@1']),
      follow: false,
    );
    expect(off.followedWorkKeys, isNot(contains('eh@1')));
    expect(off.excludedWorkKeysByTopicId['custom:test'], contains('eh@1'));
    expect(
      isWorkCurrentlyFollowed(workKey: 'eh@1', albums: [_album], config: off),
      isFalse,
    );
    // Whitelist route: removed from whitelist instead of excluded.
    const white = TopicFollowConfig(
      followedTopicIds: ['custom:test'],
      includedWorkKeysByTopicId: {
        'custom:test': ['eh@1', 'eh@2'],
      },
    );
    final whiteOff = toggleSingleWorkFollow(
      workKey: 'eh@1',
      albums: [_album],
      config: white,
      follow: false,
    );
    expect(whiteOff.includedWorkKeysByTopicId['custom:test'], ['eh@2']);
    expect(whiteOff.excludedWorkKeysByTopicId, isEmpty);
    // Follow again clears exclusion and adds direct key.
    final on = toggleSingleWorkFollow(
      workKey: 'eh@1',
      albums: [_album],
      config: off,
      follow: true,
    );
    expect(on.followedWorkKeys, contains('eh@1'));
    expect(on.excludedWorkKeysByTopicId['custom:test'] ?? const [], isEmpty);
    // Resolve all: direct + topic, deduped, local excluded.
    final all = resolveAllFollowedWorks(
      allWorks: [_w1, _w2, _w3],
      albums: [_album],
      config: const TopicFollowConfig(
        followedTopicIds: ['custom:test'],
        followedWorkKeys: ['eh@1', 'local@3'],
      ),
    );
    expect(all.map((w) => w.workKey).toSet(), {'eh@1', 'eh@2'});
    // Round-trip + invalid mode fallback + old archive.
    final restored = TopicFollowConfig.fromJson(on.toJson());
    expect(restored.followedWorkKeys, on.followedWorkKeys);
    expect(restored.homeHeroMultiMode, FollowHeroMultiMode.artMerged);
    expect(
      TopicFollowConfig.fromJson({
        'homeHeroMultiMode': 'bogus',
      }).homeHeroMultiMode,
      FollowHeroMultiMode.artMerged,
    );
    expect(const TopicFollowConfig().hasAnyFollowTargets, isFalse);
  });

  test('scheduler and coordinator work with only followedWorkKeys', () async {
    final h = _Harness();
    await h.init(
      follow: h.config(topics: const [], works: const ['eh@1']),
    );
    addTearDown(h.dispose);
    final summary = await h.scheduler().run(
      albums: const [],
      config: h.config(topics: const [], works: const ['eh@1']),
      trigger: FollowCheckTrigger.manual,
      nowMs: 5000,
      ignoreWorkCooldown: true,
    );
    expect(summary.checkedCount, 1);
    expect(h.fetched, ['eh@1']);
    final due = evaluateFollowCheckDue(
      config: h.config(topics: const [], works: const ['eh@1']),
      trigger: FollowCheckTrigger.manual,
      nowMs: 5000,
    );
    expect(due.due, isTrue);
  });

  test('hero multi modes pure: artMerged, byTopic, perComic, single', () async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    List<HeroDisplayData> build(FollowHeroMultiMode mode) =>
        buildFollowHeroTakeoverItems(
          snapshot: _snapshot(),
          scope: TopicScopeConfig(followConfig: h.config(mode: mode)),
          unseenEvents: h.store.listEvents(),
          workSnapshots: h.store.getAllSnapshots(),
          readEpisodesByWorkKey: const {},
        );
    final merged = build(FollowHeroMultiMode.artMerged);
    expect(merged.first.topicAlbumId, allFollowedSmartTopicId);
    expect(merged.first.topicWorkCount, 2);
    expect(merged.first.topicPreviewCovers.length, 2);
    expect(merged.first.followBadgeText, contains('2'));
    final byTopic = build(FollowHeroMultiMode.byTopic);
    expect(byTopic.first.topicAlbumId, 'custom:test');
    expect(byTopic.first.topicWorkCount, 2);
    expect(byTopic.first.followBadgeText, contains('New chapters'));
    expect(byTopic.first.topicStatsSummary, isNot(contains('New chapters')));
    expect(
      byTopic.first.followChangeLines.join(' '),
      isNot(contains('New chapters')),
    );
    final perComic = build(FollowHeroMultiMode.perComic);
    expect(perComic.length, greaterThanOrEqualTo(2));
    expect(perComic.first.topicAlbumId, isNull);
    // Single update in artMerged stays a split single card.
    final h1 = _Harness();
    await h1.init(secondEvent: false);
    addTearDown(h1.dispose);
    final single = buildFollowHeroTakeoverItems(
      snapshot: _snapshot(),
      scope: TopicScopeConfig(followConfig: h1.config()),
      unseenEvents: h1.store.listEvents(),
      workSnapshots: h1.store.getAllSnapshots(),
      readEpisodesByWorkKey: const {},
    );
    expect(single.first.topicAlbumId, isNull);
    expect(single.first.followNewChapters, contains('Ch 101'));
  });

  testWidgets('all-followed manage, remove, prioritize timeline', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(follow: h.config(works: const ['eh@1']));
    addTearDown(h.dispose);
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: h.repo,
          initialSnapshot: _snapshot(),
          initialAlbumId: allFollowedSmartTopicId,
          initialPrioritizeFollowUpdates: true,
          followUpdateStore: h.store,
          followUpdateScheduler: h.scheduler(),
          readEpisodesLoader: () => const {},
          onOpenComic: (_) async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey('topic_album_follow_updates_timeline')),
      findsOneWidget,
    );
    expect(find.textContaining('Ch 101'), findsWidgets);
    expect(
      find.byKey(const ValueKey('topic_all_followed_manage')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic_all_followed_manage')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_all_followed_search')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_all_followed_manage_save')),
    );
    await tester.pumpAndSettle();
    // Quick remove one work (scheme A).
    final remove = find.byKey(const ValueKey('topic_all_followed_remove_eh@1'));
    if (remove.evaluate().isNotEmpty) {
      await tester.ensureVisible(remove.first);
      await tester.tap(remove.first);
      await tester.pump();
      final cfg = h.repo.loadScope().followConfig;
      expect(
        isWorkCurrentlyFollowed(
          workKey: 'eh@1',
          albums: [_album, _allAlbum],
          config: cfg,
        ),
        isFalse,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('home artMerged slanted tap opens timeline; byTopic too', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pumpHome(tester, follow: h.config());
    expect(
      find.byKey(const ValueKey('core_reading_topic_slanted_strip')),
      findsWidgets,
    );
    final allBadge = find.byKey(
      const ValueKey('topics_shelf_follow_badge_auto:smart:all-followed'),
    );
    expect(allBadge, findsOneWidget);
    expect(
      find.descendant(of: allBadge, matching: find.text('2')),
      findsOneWidget,
    );
    expect(h.store.countUnseenEvents(), 2);
    await tester.tapAt(
      tester.getCenter(
        find.byKey(const ValueKey('core_reading_topic_slanted_strip')).first,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_follow_updates_timeline')),
      findsOneWidget,
    );
    // Merged-card tap must not pre-mark events seen.
    expect(h.store.countUnseenEvents(), 2);
    expect(tester.takeException(), isNull);
  });

  test('comic detail has no duplicated follow button', () {
    final src = File(
      'lib/pages/comic_details_page/comic_page.dart',
    ).readAsStringSync();
    expect(
      RegExp(
        r"_followActionButton\(comic, context\.useTextColor\(Colors\.orange\)\),\s*if \(comic\.sourceKey != 'local'\)\s*_followActionButton\(comic, contentColor\)",
      ).hasMatch(src),
      isFalse,
    );
  });

  testWidgets('width matrix zero overflow', (tester) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pumpHome(
          tester,
          follow: h.config(),
          size: Size(width, 1200),
          scaler: scaler,
        );
        expect(tester.takeException(), isNull, reason: '$width x$scaler');
      }
    }
  });

  test('translation keys three sections exactly', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'All followed',
      'Follow',
      'Following',
      'Multi-update hero mode',
      'Individual cards',
      'Art-merged card',
      'Group by topic',
      'Updated in this topic',
      'followed comics updated',
      'Manage followed works',
    ];
    for (final key in keys) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[section] as Map).containsKey(key),
          isTrue,
          reason: '$section $key',
        );
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
