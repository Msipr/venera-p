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

TopicWorkItem _work(
  String key, {
  String cover = '',
  double? rating,
  TopicReadProgress progress = TopicReadProgress.reading,
  int secs = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover,
  inFavorite: true,
  totalReadSeconds: secs,
  readProgress: progress,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
);

TopicAlbum _album(
  String id,
  List<TopicWorkItem> works, {
  int readSeconds = 0,
}) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: TopicKind.tag,
  works: works,
  favoriteCount: works.length,
  totalReadSeconds: readSeconds,
);

TopicSnapshot _snapshot(List<TopicAlbum> albums) => (
  works: [for (final a in albums) ...a.works],
  autoAlbums: albums,
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: {
    for (final a in albums)
      for (final w in a.works) w.workKey,
  },
  aliasLookup: const {},
  candidates: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('onlySourceKeys isolates due source', () async {
    final dir = await Directory.systemTemp.createTemp('hw_sched');
    addTearDown(() => dir.delete(recursive: true));
    final fetched = <String>[];
    final scheduler = FollowUpdateScheduler(
      store: FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db'),
      retryDelay: Duration.zero,
      fetcher: (source, id) async {
        fetched.add('$source@$id');
        return const FollowFetchedDetails(title: 'T');
      },
    );
    final album = _album('custom:follow', [_work('eh@1'), _work('jm@2')]);
    final summary = await scheduler.run(
      albums: [album],
      config: const TopicFollowConfig(followedTopicIds: ['custom:follow']),
      trigger: FollowCheckTrigger.topicEnter,
      nowMs: 1800000000000,
      onlySourceKeys: const {'eh'},
    );
    expect(fetched, ['eh@1']);
    expect(summary.checkedCount, 1);
    expect(summary.skippedCount, 1);
  });

  test('home shelf weights follow independent json and selection', () {
    const scope = TopicScopeConfig(
      discoverWeights: TopicDiscoverWeights.highRated,
    );
    expect(resolveHomeShelfWeights(scope), TopicDiscoverWeights.highRated);
    final independent = scope.copyWith(
      homeShelfWeights: TopicDiscoverWeights.unreadDiscovery,
    );
    expect(
      resolveHomeShelfWeights(independent),
      TopicDiscoverWeights.unreadDiscovery,
    );
    expect(independent.discoverWeights, TopicDiscoverWeights.highRated);
    expect(
      independent.copyWith(homeShelfWeights: null).homeShelfWeights,
      isNull,
    );
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(independent.toJson())),
    );
    expect(restored.homeShelfWeights, TopicDiscoverWeights.unreadDiscovery);
    expect(TopicScopeConfig.fromJson(const {}).homeShelfWeights, isNull);

    final albums = [
      for (var i = 0; i < 10; i++)
        _album('tag:t$i', [
          for (var j = 0; j < (i == 9 ? 30 : 1); j++)
            _work('src@t$i-$j', rating: i == 9 ? 5 : null),
        ], readSeconds: 3600 * (10 - i)),
    ];
    List<String> ids(TopicDiscoverWeights w, int seed) => selectHomeShelfTopics(
      albums,
      scope: const TopicScopeConfig(),
      seed: seed,
      limit: 10,
      weights: w,
      nowMs: 1800000000000,
    ).map((a) => a.id).toList();
    expect(
      ids(const TopicDiscoverWeights(), 7),
      ids(const TopicDiscoverWeights.defaults(), 7),
    );
    var ratedFirst = 0;
    for (var seed = 0; seed < 60; seed++) {
      if (ids(
            const TopicDiscoverWeights(
              rating: 2,
              readTime: 0,
              workCount: 0,
              favorite: 0,
              inProgress: 0,
              history: 0,
              revisit: 0,
              recency: 0,
            ),
            seed,
          ).first ==
          'tag:t9') {
        ratedFirst++;
      }
    }
    expect(ratedFirst, greaterThan(18));
  });

  testWidgets('weights dialog home target follow toggle persistence', (
    tester,
  ) async {
    final repo = TopicRepository(settings: {});
    tester.view.physicalSize = const Size(1100, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final albums = [
      for (var i = 0; i < 10; i++)
        _album('tag:t$i', [_work('src@t$i')], readSeconds: 3600 * (i + 1)),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) => _snapshot(albums),
          discoverySeedOverride: 7,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_weight_target_home')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_weight_home_follow_discover')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_weight_home_follow_discover')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_weight_preset_unread')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_weight_save')));
    await tester.pumpAndSettle();
    expect(
      repo.loadScope().homeShelfWeights,
      TopicDiscoverWeights.unreadDiscovery,
    );
    expect(repo.loadScope().discoverWeights.isDefault, isTrue);

    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_weight_target_home')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_weight_home_follow_discover')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_weight_save')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().homeShelfWeights, isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  });

  test('hero topic style serialization fallback', () {
    for (final style in HeroTopicCardStyle.values) {
      final cfg = LauncherHomeConfig(heroTopicCardStyle: style);
      expect(
        LauncherHomeConfig.fromJson(
          jsonDecode(jsonEncode(cfg.toJson())),
        ).heroTopicCardStyle,
        style,
      );
    }
    expect(HeroTopicCardStyle.fromString('bogus'), HeroTopicCardStyle.auto);
    expect(
      const LauncherHomeConfig().heroTopicCardStyle,
      HeroTopicCardStyle.auto,
    );
  });

  testWidgets('hero slanted vertical split styles and widths', (tester) async {
    final covers = [
      for (var i = 1; i <= 5; i++)
        (cover: 'https://example.invalid/c$i.jpg', memberKey: 'local@$i'),
    ];
    HeroDisplayData data({int works = 5, bool follow = false}) =>
        HeroDisplayData(
          id: '1',
          sourceKey: 'eh',
          title: 'Follow Work',
          cover: '',
          hasProgress: true,
          topicAlbumId: 'tag:x',
          topicTitle: 'Topic X',
          topicWorkCount: works,
          topicStatsSummary: '$works works',
          topicPreviewCovers: covers,
          followBadgeText: follow ? '+3' : null,
          followChangeLines: follow
              ? const ['Ch 101 · Ch 102 · Ch 103', '24p → 32p']
              : const [],
        );
    Future<void> pump(
      HeroTopicCardStyle style,
      HeroDisplayData d,
      double w,
      double scaler,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(w, 900),
              textScaler: TextScaler.linear(scaler),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: LauncherHomePage.heroTopicCardForTesting(
                  data: d,
                  config: LauncherHomeConfig(
                    heroTopicCardStyle: style,
                    heroHeightTier: HeroHeightTier.large,
                  ),
                  width: w,
                  viewportHeight: 900,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }

    await pump(HeroTopicCardStyle.auto, data(), 600, 1);
    expect(
      find.byKey(const ValueKey('core_reading_topic_slanted_strip')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsNothing,
    );
    await pump(HeroTopicCardStyle.verticalSliceStrip, data(), 600, 1);
    expect(
      find.byKey(const ValueKey('core_reading_topic_vertical_strip')),
      findsOneWidget,
    );
    await pump(HeroTopicCardStyle.auto, data(works: 1, follow: true), 600, 1);
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsOneWidget,
    );
    expect(find.text('Ch 101 · Ch 102 · Ch 103'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsOneWidget,
    );
    for (final style in HeroTopicCardStyle.values) {
      for (final w in [200.0, 360.0, 600.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          await pump(style, data(follow: true), w, scaler);
        }
      }
    }
  });

  test('randomTopic resolve fills preview covers', () {
    final album = _album('tag:x', [
      for (var i = 1; i <= 5; i++)
        _work('eh@$i', cover: 'https://example.invalid/$i.jpg', secs: i * 3600),
    ]);
    final list = LauncherHomePage.resolveHeroListForTesting(
      heroSource: LauncherHeroSource.randomTopic,
      topicSnapshot: _snapshot([album]),
      topicScope: const TopicScopeConfig(hubWeightedCoverSlices: true),
      randomSeed: 3,
    );
    expect(list, isNotEmpty);
    expect(list.first.topicPreviewCovers.length, 5);
    expect(list.first.topicSliceWeights, isNotNull);
  });

  test('translation new keys three zones exactly 3', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Home shelf weights',
      'Follow Discover weights',
      'Customize separately',
      'Discovery',
      'Home shelf',
      'Topic & follow hero style',
      'Split cover & info',
    ];
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = json[zone] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$zone $k');
      }
    }
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
  });
}
