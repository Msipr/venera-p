import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {String cover = ''}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover,
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.author,
  int workCount = 3,
  int readSeconds = 0,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: [for (var i = 0; i < workCount; i++) _work('$id@$i')],
  totalReadSeconds: readSeconds,
);

TopicSnapshot _snapshot(List<TopicAlbum> authorAlbums) => (
  works: [for (final a in authorAlbums) ...a.works],
  autoAlbums: authorAlbums,
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: {
    for (final a in authorAlbums)
      for (final w in a.works) w.workKey,
  },
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  required double width,
  double height = 1200,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: snapshot,
      ),
    ),
  );
  await tester.pumpAndSettle();
  // Author tab: key 'topic_nav_author'.
  final nav = find.byKey(const ValueKey('topic_nav_author'));
  await tester.ensureVisible(nav);
  await tester.tap(nav);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('buildTopicHubFlatRows honors columnsForSection with backward compat', () {
    final rtMedium = TopicHubGroupSection(
      id: 'rt:medium',
      kind: TopicHubGroupSectionKind.manualBucket,
      sectionStyleId: 'group:standard',
      albums: [
        for (var i = 0; i < 4; i++)
          _album('author:m$i', 'M$i', readSeconds: 2000),
      ],
    );
    final wcSmall = TopicHubGroupSection(
      id: 'wc:small',
      kind: TopicHubGroupSectionKind.manualBucket,
      sectionStyleId: 'group:standard',
      albums: [
        for (var i = 0; i < 3; i++)
          _album('author:s$i', 'S$i', workCount: 2),
      ],
    );
    final wcSingle = TopicHubGroupSection(
      id: 'wc:single',
      kind: TopicHubGroupSectionKind.manualBucket,
      sectionStyleId: 'group:standard',
      albums: [_album('author:one', 'One', workCount: 1)],
    );
    final plan = TopicHubGroupingPlan(
      mode: TopicHubGroupingMode.byReadTime,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: 8,
      zeroReadRatio: 0.5,
      sections: [rtMedium, wcSmall, wcSingle],
    );

    // Without columnsForSection: falls back to columnsForKind (=1).
    final legacyRows = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 1,
    );
    final legacyMedium = legacyRows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'rt:medium')
        .toList();
    expect(legacyMedium.length, 4);

    // With columnsForSection: rt:medium splits by 2 cols, wc:small/single stay 1 col.
    final rows = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 1,
      columnsForSection: (s) =>
          (s.id == 'wc:small' || s.id == 'wc:single') ? 1 : 2,
    );
    final mediumBatches = rows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'rt:medium')
        .toList();
    expect(mediumBatches.length, 2);
    expect(mediumBatches.first.albums.length, 2);

    final smallBatches = rows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'wc:small')
        .toList();
    expect(smallBatches.length, 3);
    expect(smallBatches.every((r) => r.albums.length == 1), isTrue);

    final singleBatches = rows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'wc:single')
        .toList();
    expect(singleBatches.length, 1);
  });

  testWidgets('manualBucket rt:medium uses multi-col grid and reacts to hubCardSize', (
    tester,
  ) async {
    final albums = [
      _album('author:med', 'Mid Author', workCount: 3, readSeconds: 3600),
      _album('author:light', 'Light Author', workCount: 3, readSeconds: 120),
    ];
    final snap = _snapshot(albums);

    for (final style in [
      TopicHubCardStyle.immersiveGrid,
      TopicHubCardStyle.grid,
    ]) {
      // 420dp split pane: single rt:medium card must NOT stretch to full ~396dp width.
      final repoLarge = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.byReadTime,
            hubCardStyle: style,
            hubCardSize: TopicHubCardSize.large,
          ).toJson(),
        },
      );
      await _pumpHub(tester, repo: repoLarge, snapshot: snap, width: 420);
      final cardFinder = find.byKey(const ValueKey('topic_album_author:med'));
      expect(cardFinder, findsOneWidget, reason: 'style=$style');
      final widthLarge420 = tester.getSize(cardFinder).width;
      expect(
        widthLarge420,
        lessThan(220.0),
        reason: '420dp $style large must not be single full-width card',
      );

      // Compact size shrinks card width further (more columns) on 420dp.
      final repoCompact = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.byReadTime,
            hubCardStyle: style,
            hubCardSize: TopicHubCardSize.compact,
          ).toJson(),
        },
      );
      await _pumpHub(tester, repo: repoCompact, snapshot: snap, width: 420);
      final widthCompact420 = tester.getSize(cardFinder).width;
      expect(
        widthCompact420,
        lessThan(widthLarge420),
        reason: '420dp $style compact must be narrower than large',
      );

      // 1024dp wide screen: large vs compact must differ noticeably.
      await _pumpHub(tester, repo: repoLarge, snapshot: snap, width: 1024);
      final widthLarge1024 = tester.getSize(cardFinder).width;
      expect(
        widthLarge1024,
        lessThan(300.0),
        reason: '1024dp $style large must not stay 2-col ~494dp',
      );
      await _pumpHub(tester, repo: repoCompact, snapshot: snap, width: 1024);
      final widthCompact1024 = tester.getSize(cardFinder).width;
      expect(
        widthCompact1024,
        lessThan(widthLarge1024),
        reason: '1024dp $style compact must be narrower than large',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('byWorkCount wc:small and wc:single stay compact without overflow', (
    tester,
  ) async {
    final albums = [
      _album('author:large', 'Large Author', workCount: 22),
      _album('author:small', 'Small Author', workCount: 3),
      _album('author:single', 'Single Author', workCount: 1),
    ];
    final snap = _snapshot(albums);
    for (final width in [420.0, 1024.0]) {
      final repo = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: const TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.byWorkCount,
            hubCardStyle: TopicHubCardStyle.immersiveGrid,
            hubCardSize: TopicHubCardSize.standard,
          ).toJson(),
        },
      );
      await _pumpHub(tester, repo: repo, snapshot: snap, width: width);
      expect(find.byKey(const ValueKey('topic_album_author:small')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_album_author:single')), findsOneWidget);
      final smallW = tester
          .getSize(find.byKey(const ValueKey('topic_album_author:small')))
          .width;
      final largeW = tester
          .getSize(find.byKey(const ValueKey('topic_album_author:large')))
          .width;
      if (width == 420.0) {
        expect(largeW, lessThan(220.0));
        expect(smallW, closeTo(width - 24, 1.0));
      } else {
        expect(largeW, lessThan(250.0));
        expect(smallW, closeTo((width - 24 - 12) / 2, 1.0));
      }
      expect(tester.takeException(), isNull, reason: 'width=$width');
    }
  });
}
