import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, String title) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  cover: '',
  inFavorite: true,
  hasProgress: true,
  totalReadSeconds: 3600,
  maxSourceTier: 3,
);

TopicSnapshot _snapshot({int albums = 10}) {
  final list = [
    TopicAlbum(
      id: 'custom:test',
      title: 'Test Topic',
      kind: TopicKind.custom,
      works: [_work('eh@1', 'One'), _work('eh@2', 'Two')],
      favoriteCount: 2,
      totalReadSeconds: 3600,
      isPinned: true,
    ),
    for (var a = 0; a < albums - 1; a++)
      TopicAlbum(
        id: 'auto:tag:t$a',
        title: 'Topic $a',
        kind: TopicKind.tag,
        works: [for (var i = 0; i < 3; i++) _work('src$a@$i', 'Work $a-$i')],
        favoriteCount: 1,
        totalReadSeconds: 1800,
      ),
  ];
  return (
    works: [for (final a in list) ...a.works],
    autoAlbums: list.skip(1).toList(),
    smartAlbums: const <TopicAlbum>[],
    customAlbums: [list.first],
    knownKeys: {for (final a in list) for (final w in a.works) w.workKey},
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  Future<void> pump(
    WidgetTester tester, {
    required TopicsShelfStyle style,
    double width = 360,
    double scaler = 1,
    int albums = 10,
    FollowUpdateStore? store,
    TopicScopeConfig? scope,
  }) async {
    tester.view.physicalSize = Size(width, 1400);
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
              config: LauncherHomeConfig(
                showHeroCard: false,
                topicsShelfStyle: style,
              ),
              topicSnapshot: _snapshot(albums: albums),
              topicScope: scope,
              followUpdateStore: store,
              readEpisodesLoader: () => const {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  int cardCount(WidgetTester tester) => find
      .byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('topics_shelf_') &&
            !(w.key! as ValueKey<String>).value.contains('list') &&
            !(w.key! as ValueKey<String>).value.contains('compact') &&
            !(w.key! as ValueKey<String>).value.contains('shuffle') &&
            !(w.key! as ValueKey<String>).value.contains('badge'),
      )
      .evaluate()
      .length;

  test('6 styles roundtrip, default + old values + fallback', () {
    expect(TopicsShelfStyle.values.length, 6);
    expect(
      const LauncherHomeConfig().topicsShelfStyle,
      TopicsShelfStyle.compactGrid,
    );
    for (final s in TopicsShelfStyle.values) {
      expect(TopicsShelfStyle.fromString(s.toValue()), s);
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(
          jsonEncode(
            const LauncherHomeConfig()
                .copyWith(topicsShelfStyle: s)
                .toJson(),
          ),
        ),
      );
      expect(restored.topicsShelfStyle, s);
    }
    for (final old in ['classic', 'slanted', 'verticalSlice', 'immersive']) {
      expect(TopicsShelfStyle.fromString(old).name, old);
    }
    expect(TopicsShelfStyle.fromString(null), TopicsShelfStyle.compactGrid);
    expect(TopicsShelfStyle.fromString('nope'), TopicsShelfStyle.compactGrid);
    expect(TopicsShelfStyle.fromString(42), TopicsShelfStyle.compactGrid);
  });

  testWidgets('compactGrid columns + 2-row cap', (tester) async {
    await pump(tester, style: TopicsShelfStyle.compactGrid, width: 360);
    expect(find.byKey(const ValueKey('topics_shelf_compact_grid')), findsOneWidget);
    expect(cardCount(tester), 4);
    final cards = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('topics_shelf_') &&
          !(w.key! as ValueKey<String>).value.contains('list') &&
          !(w.key! as ValueKey<String>).value.contains('compact') &&
          !(w.key! as ValueKey<String>).value.contains('shuffle'),
    );
    final tops = [
      for (final e in cards.evaluate())
        tester.getTopLeft(find.byWidget(e.widget)).dy,
    ]..sort();
    expect(tops[0], tops[1]); // two same row
    expect(tester.takeException(), isNull);

    await pump(tester, style: TopicsShelfStyle.compactGrid, width: 720);
    expect(cardCount(tester), 6);
    await pump(tester, style: TopicsShelfStyle.compactGrid, width: 1100);
    expect(cardCount(tester), 8);
    await pump(
      tester,
      style: TopicsShelfStyle.compactGrid,
      width: 360,
      albums: 2,
    );
    expect(cardCount(tester), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compactStrip density + drag', (tester) async {
    await pump(tester, style: TopicsShelfStyle.compactStrip, width: 360);
    final first = find.byKey(const ValueKey('topics_shelf_custom:test'));
    expect(first, findsOneWidget);
    expect(tester.getSize(first).width, lessThanOrEqualTo(170));
    // At least 2 cards fully/partially built & visible in viewport width.
    expect(cardCount(tester), greaterThanOrEqualTo(2));
    final before = tester.getTopLeft(first).dx;
    await tester.drag(
      find.byKey(const ValueKey('topics_shelf_list')),
      const Offset(-160, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dx, lessThan(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('badge + tap opens hub in both compact styles', (tester) async {
    final dir = Directory.systemTemp.createTempSync('shelf_compact_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    addTearDown(store.dispose);
    for (final id in ['1', '2']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id,
        cover: '',
        updateTime: '2026-01-01',
        maxPage: 24,
        chapters: const [FollowChapterEntry(id: 'c1', title: 'Ch 1')],
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id,
        cover: '',
        updateTime: '2026-02-01',
        maxPage: 30,
        chapters: const [
          FollowChapterEntry(id: 'c1', title: 'Ch 1'),
          FollowChapterEntry(id: 'c2', title: 'Ch 2'),
        ],
        nowMs: 2000,
      );
    }
    const scope = TopicScopeConfig(
      pinnedTopicIds: ['custom:test'],
      followConfig: TopicFollowConfig(followedTopicIds: ['custom:test']),
    );
    for (final style in [
      TopicsShelfStyle.compactGrid,
      TopicsShelfStyle.compactStrip,
    ]) {
      await pump(tester, style: style, store: store, scope: scope);
      expect(
        find.byKey(const ValueKey('topics_shelf_follow_badge_custom:test')),
        findsOneWidget,
        reason: '$style',
      );
      await tester.tap(
        find.byKey(const ValueKey('topics_shelf_custom:test')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TopicHubPage), findsOneWidget, reason: '$style');
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact matrix zero overflow, no blur', (tester) async {
    for (final style in [
      TopicsShelfStyle.compactGrid,
      TopicsShelfStyle.compactStrip,
    ]) {
      for (final width in [200.0, 360.0, 600.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          await pump(tester, style: style, width: width, scaler: scaler);
          expect(
            find.byKey(const ValueKey('topics_shelf_list')),
            findsOneWidget,
            reason: '$style $width $scaler',
          );
          expect(find.byType(BackdropFilter), findsNothing);
          expect(
            tester.takeException(),
            isNull,
            reason: '$style $width $scaler',
          );
        }
      }
    }
  });

  test('translation keys 3 zones exactly', () {
    final raw = File('assets/translation.json').readAsStringSync();
    for (final k in ['Compact grid', 'Compact strip']) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
  });
}
