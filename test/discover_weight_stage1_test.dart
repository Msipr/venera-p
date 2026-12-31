import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;

TopicAlbum _album(
  String id, {
  int works = 4,
  int readSeconds = 0,
  double? rating,
  TopicReadProgress progress = TopicReadProgress.reading,
}) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: TopicKind.tag,
  works: [
    for (var i = 0; i < works; i++)
      TopicWorkItem(
        workKey: 'src@$id-$i',
        memberKeys: ['src@$id-$i'],
        title: 'Work $id $i',
        
        inFavorite: true,
        readProgress: progress,
        ratedCount: rating == null ? 0 : 1,
        userRating: rating,
      ),
  ],
  favoriteCount: works,
  totalReadSeconds: readSeconds,
);

TopicSnapshot _snapshot() {
  final albums = [
    for (var i = 0; i < 10; i++) _album('tag:t$i', readSeconds: 3600 * (i + 1)),
  ];
  return (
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('weights defaults presets clamp json scope envelope', () {
    const d = TopicDiscoverWeights.defaults();
    expect(d.isDefault, isTrue);
    expect(d.rating, 0);
    expect(d.unreadExplore, 0);
    expect(d.randomnessStrength, isNull);
    expect(TopicDiscoverWeights.highRated.rating, 1.8);
    expect(TopicDiscoverWeights.highRated.revisit, 1.2);
    expect(TopicDiscoverWeights.unreadDiscovery.unreadExplore, 1.8);
    expect(TopicDiscoverWeights.unreadDiscovery.randomnessStrength, 0.55);
    expect(TopicDiscoverWeights.recentFocus.recency, 2.0);
    expect(TopicDiscoverWeights.recentFocus.inProgress, 1.6);

    final clamped = TopicDiscoverWeights.fromJson({
      'readTime': 99,
      'recency': -1,
      'favorite': double.nan,
      'rating': double.infinity,
      'unreadExplore': 'x',
      'randomnessStrength': 7,
    });
    expect(clamped.readTime, 2.0);
    expect(clamped.recency, 0.0);
    expect(clamped.favorite, 1.0);
    expect(clamped.rating, 0.0);
    expect(clamped.unreadExplore, 0.0);
    expect(clamped.randomnessStrength, 1.0);
    expect(
      clamped.copyWith(randomnessStrength: null).randomnessStrength,
      isNull,
    );
    expect(clamped.copyWith(readTime: 99).readTime, 2.0);

    const scope = TopicScopeConfig(
      discoverWeights: TopicDiscoverWeights.unreadDiscovery,
    );
    final restored = TopicScopeConfig.fromJson(scope.toJson());
    expect(restored.discoverWeights, TopicDiscoverWeights.unreadDiscovery);
    expect(
      TopicScopeConfig.fromJson(const {}).discoverWeights.isDefault,
      isTrue,
    );
    expect(
      TopicScopeConfig.fromJson(const {
        'discoverWeights': 'bogus',
      }).discoverWeights.isDefault,
      isTrue,
    );
    final envelope = exportTopicsEnvelopeJson(
      topics: const [],
      aliases: const [],
      scope: scope,
    );
    final imported = importTopicsEnvelopeJson(envelope, knownComicKeys: {});
    expect(imported.scope!.discoverWeights.unreadExplore, 1.8);
  });

  test('default equivalence deterministic factor lift zero fallback', () {
    final albums = [
      for (var i = 0; i < 12; i++)
        _album(
          'tag:t$i',
          readSeconds: 1800 * (i + 1),
          rating: i.isEven ? 4 : null,
        ),
    ];
    const scope = TopicScopeConfig();
    List<String> ids(TopicDiscoverWeights? w, int seed) =>
        selectDiscoveryTopics(
          albums,
          scope: scope,
          seed: seed,
          nowMs: _now,
          weights: w ?? const TopicDiscoverWeights(),
        ).map((a) => a.id).toList();
    expect(ids(null, 7), ids(const TopicDiscoverWeights.defaults(), 7));
    expect(ids(null, 7), ids(null, 7));

    // Rating-only: high-rated album beats huge-read unrated in
    // most batches (first place frequency).
    final rated = _album('tag:rated', works: 4, rating: 5);
    final huge = _album('tag:huge', works: 4, readSeconds: 3600 * 500);
    var ratedFirst = 0;
    for (var seed = 0; seed < 60; seed++) {
      final out = selectDiscoveryTopics(
        [rated, huge],
        scope: scope,
        seed: seed,
        nowMs: _now,
        weights: const TopicDiscoverWeights(
          readTime: 0,
          recency: 0,
          favorite: 0,
          workCount: 0,
          inProgress: 0,
          history: 0,
          revisit: 0,
          rating: 2,
        ),
      );
      if (out.first.id == 'tag:rated') ratedFirst++;
    }
    expect(ratedFirst, greaterThan(40));

    final unread = _album('tag:unread', progress: TopicReadProgress.unread);
    final finished = _album(
      'tag:finished',
      progress: TopicReadProgress.finished,
      readSeconds: 3600 * 100,
    );
    var unreadFirst = 0;
    for (var seed = 0; seed < 60; seed++) {
      final out = selectDiscoveryTopics(
        [unread, finished],
        scope: scope,
        seed: seed,
        nowMs: _now,
        weights: const TopicDiscoverWeights(
          readTime: 0,
          recency: 0,
          favorite: 0,
          workCount: 0,
          inProgress: 0,
          history: 0,
          revisit: 0,
          unreadExplore: 2,
        ),
      );
      if (out.first.id == 'tag:unread') unreadFirst++;
    }
    expect(unreadFirst, greaterThan(40));

    final zero = selectDiscoveryTopics(
      albums,
      scope: scope,
      seed: 3,
      nowMs: _now,
      sampleLimit: 20,
      weights: const TopicDiscoverWeights(
        readTime: 0,
        recency: 0,
        favorite: 0,
        workCount: 0,
        inProgress: 0,
        history: 0,
        revisit: 0,
        randomnessStrength: 1.0,
      ),
    );
    expect(zero.length, albums.length);
    expect(zero.map((a) => a.id).toSet().length, albums.length);
  });

  testWidgets('weights dialog preset save reset narrow', (tester) async {
    var saves = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    tester.view.physicalSize = const Size(1100, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) => _snapshot(),
          discoverySeedOverride: 7,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_weight_preset_unread')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic_weight_preset_unread')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_weight_save')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().discoverWeights.unreadExplore, 1.8);

    // Reopen, save unchanged: 0 writes.
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_weight_save')));
    await tester.pumpAndSettle();
    expect(saves, 1);

    // Reset + save restores defaults.
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_weight_reset')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_weight_reset')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_weight_save')));
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(repo.loadScope().discoverWeights.isDefault, isTrue);

    // Narrow + 1.3x slider drag no overflow (same tree resized).
    tester.view.physicalSize = const Size(360, 640);
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_weights_button')),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('topic_weight_slider_readTime')),
      const Offset(40, 0),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  });

  test('translation new keys three zones exactly 3', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Discovery weights',
      'Read time weight',
      'Favorites weight',
      'Rating weight',
      'Unread exploration',
      'Revisit weight',
      'Work count weight',
      'In-progress weight',
      'Randomness intensity',
      'Unread discovery',
      'Recent focus',
      'Reset weights',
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
