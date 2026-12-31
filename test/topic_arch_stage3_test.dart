import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {String cover = ''}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover,
  inFavorite: true,
  maxSourceTier: 3,
);

TopicAlbum _album(
  String id, {
  List<TopicWorkItem>? works,
  int secs = 0,
  int fav = 0,
}) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: TopicKind.tag,
  works: works ?? [_work('src@$id')],
  favoriteCount: fav,
  totalReadSeconds: secs,
);

TopicSnapshot _shelfSnapshot() {
  final albums = [for (var i = 0; i < 12; i++) _album('t$i')];
  return (
    works: [for (final a in albums) ...a.works],
    autoAlbums: albums,
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const [],
    knownKeys: {for (final a in albums) ...a.works.first.memberKeys},
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('scope new fields roundtrip, old json defaults, no seed persisted', () {
    const scope = TopicScopeConfig(
      refreshHomeShelfOnEnter: false,
      pinnedSourceKeys: ['eh', 'unknown-src'],
      pinnedCoverByAlbumId: {'auto:tag:校园': 'eh@1'},
    );
    final json = scope.toJson();
    expect(json.containsKey('seed'), isFalse);
    expect(json.containsKey('topicShelfSeed'), isFalse);
    final restored = TopicScopeConfig.fromJson(jsonDecode(jsonEncode(json)));
    expect(restored.refreshHomeShelfOnEnter, isFalse);
    expect(restored.pinnedSourceKeys, ['eh', 'unknown-src']);
    expect(restored.pinnedCoverByAlbumId, {'auto:tag:校园': 'eh@1'});

    final legacy = TopicScopeConfig.fromJson({'minItemsPerTopic': 3});
    expect(legacy.refreshHomeShelfOnEnter, isTrue);
    expect(legacy.pinnedSourceKeys, isEmpty);
    expect(legacy.pinnedCoverByAlbumId, isEmpty);
    expect(
      const TopicScopeConfig()
          .copyWith(refreshHomeShelfOnEnter: false)
          .refreshHomeShelfOnEnter,
      isFalse,
    );
  });

  test('selectHomeShelfTopics pinned order, seed sampling, source weight', () {
    final albums = [for (var i = 0; i < 20; i++) _album('a$i')];
    const scope = TopicScopeConfig(pinnedTopicIds: ['a7', 'a3', 'a7', 'nope']);
    final picked = selectHomeShelfTopics(albums, scope: scope, seed: 5);
    expect(picked.length, 10);
    expect(picked.take(2).map((a) => a.id), ['a7', 'a3']);
    expect(picked.map((a) => a.id).toSet().length, 10);
    // Deterministic for the same seed; varies across seeds.
    expect(
      selectHomeShelfTopics(albums, scope: scope, seed: 5).map((a) => a.id),
      picked.map((a) => a.id),
    );
    final orders = {
      for (var seed = 1; seed <= 6; seed++)
        selectHomeShelfTopics(
          albums,
          scope: const TopicScopeConfig(),
          seed: seed,
        ).map((a) => a.id).join(','),
    };
    expect(orders.length, greaterThan(1));

    // Pinned source doubles weight: paired over many seeds the
    // same album wins strictly more often with the pin than without.
    final pool = [
      _album('fav', works: [_work('pinned@1')]),
      for (var i = 0; i < 19; i++) _album('b$i'),
    ];
    var withPin = 0;
    var withoutPin = 0;
    for (var seed = 0; seed < 200; seed++) {
      if (selectHomeShelfTopics(
            pool,
            scope: const TopicScopeConfig(pinnedSourceKeys: ['pinned']),
            seed: seed,
            limit: 1,
          ).first.id ==
          'fav') {
        withPin++;
      }
      if (selectHomeShelfTopics(
            pool,
            scope: const TopicScopeConfig(),
            seed: seed,
            limit: 1,
          ).first.id ==
          'fav') {
        withoutPin++;
      }
    }
    expect(withPin, greaterThan(withoutPin));
  });

  test('preview covers seed rotation, pinned lock, preferred, dedup', () {
    final album = _album(
      'x',
      works: [for (var i = 0; i < 6; i++) _work('s@$i', cover: 'cover$i')],
    );
    final firsts = {
      for (var seed = 1; seed <= 8; seed++)
        topicAlbumPreviewCovers([album], max: 2, seed: seed)['x']!.first.cover,
    };
    expect(firsts.length, greaterThan(1));
    // seed == null keeps original deterministic order.
    expect(topicAlbumPreviewCovers([album], max: 2)['x']!.map((e) => e.cover), [
      'cover0',
      'cover1',
    ]);
    // Pinned cover locks first across seeds, even if reserved.
    for (var seed = 1; seed <= 5; seed++) {
      final covers = topicAlbumPreviewCovers(
        [album],
        max: 2,
        seed: seed,
        reservedCovers: {'cover3'},
        pinnedCoverByAlbumId: const {'x': 's@3'},
      )['x']!;
      expect(covers.first.cover, 'cover3');
      expect(covers.first.memberKey, 's@3');
      expect(covers.length, 2);
    }
    // Preferred source cover comes before ordinary candidates.
    final mixed = _album(
      'y',
      works: [
        _work('other@1', cover: 'other-cover'),
        _work('pref@2', cover: 'pref-cover'),
        _work('other@3', cover: 'other-cover-2'),
      ],
    );
    expect(
      topicAlbumPreviewCovers(
        [mixed],
        max: 2,
        preferredSourceKeys: {'pref'},
      )['y']!.first.cover,
      'pref-cover',
    );
    // Cross-card dedup + hero avoidance under seed rotation.
    final twin = _album(
      'z',
      works: [for (var i = 0; i < 6; i++) _work('t@$i', cover: 'cover$i')],
    );
    final map = topicAlbumPreviewCovers(
      [album, twin],
      max: 2,
      seed: 3,
      reservedCovers: {'cover0'},
    );
    final all = [...map['x']!, ...map['z']!].map((e) => e.cover).toList();
    expect(all.toSet().length, all.length);
    expect(all, isNot(contains('cover0')));
  });

  testWidgets('shelf shuffle in place reorders shown topics', (tester) async {
    tester.view.physicalSize = const Size(3000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<String> order() {
      final cards = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('topics_shelf_t'),
      );
      final entries = <({double dx, String id})>[];
      for (final element in cards.evaluate()) {
        final key = (element.widget.key! as ValueKey<String>).value;
        entries.add((
          dx: tester.getTopLeft(find.byKey(ValueKey(key))).dx,
          id: key.substring('topics_shelf_'.length),
        ));
      }
      entries.sort((a, b) => a.dx.compareTo(b.dx));
      return [for (final e in entries) e.id];
    }

    Future<void> pump(bool ticker, TopicScopeConfig scope) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: ticker,
            child: Scaffold(
              body: SingleChildScrollView(
                child: LauncherHomePage.coreReadingForTesting(
                  config: const LauncherHomeConfig(
                    showHeroCard: false,
                    showTopicsShelf: true,
                    topicsShelfStyle: TopicsShelfStyle.classic,
                  ),
                  topicSnapshot: _shelfSnapshot(),
                  topicShelfSeed: 11,
                  topicScope: scope,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pump(true, const TopicScopeConfig());
    final before = order();
    expect(before.length, 10);
    await tester.tap(find.byKey(const ValueKey('topics_shelf_shuffle')));
    await tester.pump();
    expect(order(), isNot(before));

    // Enter refresh on: invisible -> visible reshuffles.
    await pump(true, const TopicScopeConfig());
    final entered0 = order();
    await pump(false, const TopicScopeConfig());
    await pump(true, const TopicScopeConfig());
    expect(order(), isNot(entered0));

    // Enter refresh off: order stays.
    const off = TopicScopeConfig(refreshHomeShelfOnEnter: false);
    await pump(true, off);
    final off0 = order();
    await pump(false, off);
    await pump(true, off);
    expect(order(), off0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('album page pin cover writes and clears pinnedCoverByAlbumId', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{};
    final repo = TopicRepository(settings: settings, onSave: () {});
    final album = _album('auto:tag:校园', works: [_work('eh@1'), _work('eh@2')]);
    final snapshot = (
      works: album.works,
      autoAlbums: [album],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: const <TopicAlbum>[],
      knownKeys: {'eh@1', 'eh@2'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: snapshot,
          initialAlbumId: album.id,
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pin = find.byKey(const ValueKey('topic_pin_cover_eh@2'));
    // T-1: pin hidden in normal browsing; long-press menu is the fallback.
    expect(pin, findsNothing);
    await tester.longPress(find.byKey(const ValueKey('topic_work_eh@2')));
    await tester.pumpAndSettle();
    expect(find.text('Set as topic cover'), findsOneWidget);
    await tester.tap(find.text('Set as topic cover'));
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedCoverByAlbumId, {album.id: 'eh@2'});
    // Edit mode reveals the pin badge; toggling it clears then re-pins.
    await tester.tap(
      find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
    );
    await tester.pumpAndSettle();
    expect(pin, findsOneWidget);
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedCoverByAlbumId, isEmpty);
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedCoverByAlbumId, {album.id: 'eh@2'});
    await tester.tap(pin);
    await tester.pumpAndSettle();
    expect(repo.loadScope().pinnedCoverByAlbumId, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test('translation new keys in three sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Refresh home topics on enter',
      'Shuffle topics',
      'Set as topic cover',
      'Topic cover set',
      'Topic cover cleared',
      'Pinned sources',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$section $key');
      }
    }
    for (final key in keys.take(5)) {
      expect(
        '"$key":'.allMatches(raw).length,
        3,
        reason: 'exactly one per section: $key',
      );
    }
  });
}
