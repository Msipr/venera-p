import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String id, {
  int secs = 0,
  int? ep,
  int? page,
  int? chapters,
}) => TopicWorkItem(
  workKey: 'local@$id',
  memberKeys: ['local@$id'],
  title: 'Work $id',
  cover: '',
  inFavorite: true,
  inHistory: secs > 0,
  hasProgress: secs > 0,
  totalReadSeconds: secs,
  canonicalTags: const {'campus'},
  readProgress: secs > 0 ? TopicReadProgress.reading : TopicReadProgress.unread,
  historyEp: ep,
  historyPage: page,
  chapterCount: chapters,
);

TopicSnapshot _snapshot({int works = 5}) {
  final album = TopicAlbum(
    id: 'auto:tag:schoolgirl uniform',
    title: 'schoolgirl uniform',
    kind: TopicKind.tag,
    works: [
      _work('w1', secs: 25, ep: 1, page: 1, chapters: 12),
      _work('w2', secs: 1800, ep: 5, page: 8, chapters: 12),
      for (var i = 3; i <= works; i++) _work('w$i'),
    ].take(works).toList(),
    favoriteCount: works,
    totalReadSeconds: 1825,
  );
  return (
    works: album.works,
    autoAlbums: [album],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: {for (final w in album.works) w.workKey},
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicSnapshot _snapshotWithOrphanShallow() {
  final base = _snapshot();
  final orphan = _work('w9', secs: 25, ep: 1, page: 1, chapters: 12);
  return (
    works: [...base.works, orphan],
    autoAlbums: base.autoAlbums,
    smartAlbums: base.smartAlbums,
    customAlbums: base.customAlbums,
    knownKeys: {...base.knownKeys, orphan.workKey},
    aliasLookup: base.aliasLookup,
    candidates: base.candidates,
  );
}

TopicSnapshot _snapshotSingleDeep() {
  final work = _work('w2', secs: 1800, ep: 5, page: 8, chapters: 12);
  final album = TopicAlbum(
    id: 'auto:tag:schoolgirl uniform',
    title: 'schoolgirl uniform',
    kind: TopicKind.tag,
    works: [work],
    favoriteCount: 1,
    totalReadSeconds: 1800,
  );
  return (
    works: [work],
    autoAlbums: [album],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: {work.workKey},
    aliasLookup: const {},
    candidates: const [],
  );
}

History _hist(String id, {int ep = 1, int page = 1}) => History.fromMap({
  'type': ComicType.local.value,
  'time': 1700000000000,
  'title': 'Work $id',
  'subtitle': '',
  'cover': '',
  'ep': ep,
  'page': page,
  'id': id,
  'readEpisode': <String>[],
  'max_page': 10,
});

const _dict = {'schoolgirl uniform': '水手服', 'campus': '校园'};

Widget _region({
  required LauncherHomeConfig config,
  TopicSnapshot? snapshot,
  History? last,
  List<History> recent = const [],
  List<History> allHistories = const [],
  double width = 600,
  double height = 1200,
  double scaler = 1.0,
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(
      size: Size(width, height),
      textScaler: TextScaler.linear(scaler),
    ),
    child: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: width,
          child: LauncherHomePage.coreReadingForTesting(
            config: config,
            lastHistory: last,
            recentHistories: recent,
            allHistories: allHistories,
            topicSnapshot: snapshot,
            topicScope: const TopicScopeConfig(),
            tagTranslationOverrides: _dict,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('height tiers: serialization, fallback, viewport floor', () {
    for (final tier in HeroHeightTier.values) {
      expect(HeroHeightTier.fromString(tier.name), tier);
      final cfg = LauncherHomeConfig(heroHeightTier: tier);
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(jsonEncode(cfg.toJson())),
      );
      expect(restored.heroHeightTier, tier);
    }
    expect(const LauncherHomeConfig().heroShowTopicActionCapsule, isFalse);
    expect(
      LauncherHomeConfig.fromJson(const {}).heroShowTopicActionCapsule,
      isFalse,
    );
    expect(
      LauncherHomeConfig.fromJson(
        jsonDecode(
          jsonEncode(
            const LauncherHomeConfig(heroShowTopicActionCapsule: true).toJson(),
          ),
        ),
      ).heroShowTopicActionCapsule,
      isTrue,
    );
    expect(HeroHeightTier.fromString('huge'), HeroHeightTier.standard);
    expect(HeroHeightTier.fromString(null), HeroHeightTier.standard);
    // Legacy formulas unchanged without viewportHeight.
    expect(coreReadingHeroCoverHeight(360), 225);
    expect(
      coreReadingHeroCoverHeight(360, tier: HeroHeightTier.tall),
      (360 / 1.15).clamp(320.0, 560.0),
    );
    expect(
      coreReadingHeroCoverHeight(360, tier: HeroHeightTier.large),
      (360 / 1.15).clamp(320.0, 560.0),
    );
    // Compact smaller than standard.
    expect(
      coreReadingHeroCoverHeight(600, tier: HeroHeightTier.compact),
      lessThan(coreReadingHeroCoverHeight(600)),
    );
    // Large viewport floor: iPad split / phone / desktop.
    final split = coreReadingHeroCoverHeight(
      360,
      tier: HeroHeightTier.large,
      viewportHeight: 1000,
    );
    expect(split, greaterThanOrEqualTo(480));
    expect(split, closeTo(540, 0.01));
    expect(
      coreReadingHeroCoverHeight(
        360,
        tier: HeroHeightTier.large,
        viewportHeight: 800,
      ),
      closeTo(432, 0.01),
    );
    expect(
      coreReadingHeroCoverHeight(
        1100,
        tier: HeroHeightTier.large,
        viewportHeight: 900,
      ),
      closeTo(560, 0.01),
    );
    // Short viewport ceiling protects against eating the screen.
    expect(
      coreReadingHeroCoverHeight(
        360,
        tier: HeroHeightTier.large,
        viewportHeight: 420,
      ),
      lessThanOrEqualTo(320),
    );
    // Standard ignores viewportHeight (legacy rendering).
    expect(
      coreReadingHeroCoverHeight(360, viewportHeight: 1000),
      coreReadingHeroCoverHeight(360),
    );
  });

  test('randomTopic resolve carries translated topic identity', () {
    final list = LauncherHomePage.resolveHeroListForTesting(
      heroSource: LauncherHeroSource.randomTopic,
      config: const LauncherHomeConfig(
        heroSource: LauncherHeroSource.randomTopic,
        heroRandomTopicId: 'auto:tag:schoolgirl uniform',
        heroCarouselCount: 5,
      ),
      randomSeed: 3,
      topicSnapshot: _snapshot(),
      topicScope: const TopicScopeConfig(),
      tagTranslationOverrides: _dict,
    );
    expect(list, isNotEmpty);
    expect(list.first.topicAlbumId, 'auto:tag:schoolgirl uniform');
    expect(list.first.topicTitle, '水手服');
    expect(list.first.topicWorkCount, 5);
    expect(list.first.topicStatsSummary, contains('5 works'));
    expect(list.first.topicStatsSummary, contains('校园'));
  });

  testWidgets('scheme A: multi-work topic hides read button, tap opens topic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomTopic,
          heroRandomTopicId: 'auto:tag:schoolgirl uniform',
          heroCarouselCount: 5,
          showTopicsShelf: false,
        ),
        snapshot: _snapshot(),
        // Sampled deep work carries 80% single-work progress
        // (page 8/10); multi-work topic card must not show it.
        allHistories: [_hist('w2', ep: 5, page: 8)],
      ),
    );
    await tester.pump();
    expect(find.text('水手服'), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // Default: capsule hidden too, stats keep full row width.
    expect(
      find.byKey(const ValueKey('core_reading_topic_capsule')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsNothing,
    );
    expect(find.textContaining('5 works'), findsWidgets);
    await tester.tap(find.text('水手服').first);
    await tester.pumpAndSettle();
    expect(find.byType(TopicHubPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('single-work topic and non-topic keep read button', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomTopic,
          heroRandomTopicId: 'auto:tag:schoolgirl uniform',
          heroCarouselCount: 5,
          showTopicsShelf: false,
        ),
        snapshot: _snapshotSingleDeep(),
        allHistories: [_hist('w2', ep: 5, page: 8)],
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsOneWidget,
    );
    // Single-work topic keeps deep progress bar.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.lastRead,
          showTopicsShelf: false,
        ),
        snapshot: _snapshot(),
        last: _hist('w2', ep: 5, page: 8),
      ),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsOneWidget,
    );
    // Non-topic lastRead keeps deep progress bar.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shelf translated title + recent topic chip + shallow denoise', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.favoriteRecommend,
          showTopicsShelf: true,
        ),
        snapshot: _snapshot(),
        last: _hist('w1'),
        recent: [_hist('w2', ep: 5, page: 8)],
        width: 900,
        height: 1400,
      ),
    );
    await tester.pump();
    // Shelf shows translated tag title.
    final shelfCard = find.byKey(
      const ValueKey('topics_shelf_auto:tag:schoolgirl uniform'),
    );
    expect(shelfCard, findsOneWidget);
    expect(
      find.descendant(of: shelfCard, matching: find.text('水手服')),
      findsOneWidget,
    );
    // Recent chips for both works.
    final shallowChip = find.byKey(
      const ValueKey('recent_reading_topic_local@w1'),
    );
    final deepChip = find.byKey(
      const ValueKey('recent_reading_topic_local@w2'),
    );
    expect(shallowChip, findsOneWidget);
    expect(deepChip, findsOneWidget);
    // Shallow: no Ch. 1 / percent meta; deep keeps Ch. 5.
    expect(find.textContaining('Ch. 1'), findsNothing);
    expect(find.textContaining('Ch. 5'), findsOneWidget);
    // Only the deep card keeps its progress bar in Recent shelf.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(deepChip);
    await tester.pumpAndSettle();
    expect(find.byType(TopicHubPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capsule opt-in shows topic capsule, tap opens topic', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomTopic,
          heroRandomTopicId: 'auto:tag:schoolgirl uniform',
          heroCarouselCount: 5,
          showTopicsShelf: false,
          heroShowTopicActionCapsule: true,
        ),
        snapshot: _snapshot(),
        allHistories: [_hist('w2', ep: 5, page: 8)],
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(
      find.byKey(const ValueKey('core_reading_topic_capsule')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('core_reading_topic_capsule')));
    await tester.pumpAndSettle();
    expect(find.byType(TopicHubPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('orphan shallow work in snapshot.works denoised in recent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _region(
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.favoriteRecommend,
          showTopicsShelf: true,
        ),
        snapshot: _snapshotWithOrphanShallow(),
        last: _hist('w2', ep: 5, page: 8),
        recent: [_hist('w9')],
        width: 900,
        height: 1400,
      ),
    );
    await tester.pump();
    // Orphan has no topic chip but still denoised.
    expect(
      find.byKey(const ValueKey('recent_reading_topic_local@w9')),
      findsNothing,
    );
    expect(find.textContaining('Ch. 1'), findsNothing);
    expect(find.textContaining('Ch. 5'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large tier + shelf + recent zero overflow across widths', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          _region(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.randomTopic,
              heroRandomTopicId: 'auto:tag:schoolgirl uniform',
              heroCarouselCount: 5,
              heroHeightTier: HeroHeightTier.large,
              showTopicsShelf: true,
            ),
            snapshot: _snapshot(),
            last: _hist('w1'),
            recent: [_hist('w2', ep: 5, page: 8)],
            width: width,
            height: 1000,
            scaler: scaler,
          ),
        );
        await tester.pump();
        expect(
          tester.takeException(),
          isNull,
          reason: 'width $width scaler $scaler',
        );
      }
    }
  });

  test('translation View topic in all zones exactly 3 times', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      expect((decoded[zone] as Map).containsKey('View topic'), isTrue);
    }
    expect('"View topic":'.allMatches(raw).length, 3);
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      expect(
        (decoded[zone] as Map).containsKey('Show topic button on Core Reading'),
        isTrue,
      );
    }
    expect('"Show topic button on Core Reading":'.allMatches(raw).length, 3);
  });
}
