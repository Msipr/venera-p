import 'dart:convert';
import 'dart:io';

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
  bool isPinned = false,
  bool withCovers = true,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: [
    for (var i = 0; i < workCount; i++)
      _work('$id@$i', cover: withCovers ? 'cover_${id}_$i' : ''),
  ],
  totalReadSeconds: readSeconds,
  isPinned: isPinned,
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

List<TopicAlbum> _mixedAlbums() => [
  // rt:medium (1800..10799s): 2 large (4 works) + 3 small (1 work)
  _album('author:med_l1', 'Med Large One', workCount: 4, readSeconds: 5000),
  _album('author:med_l2', 'Med Large Two', workCount: 4, readSeconds: 4800),
  _album('author:med_s1', 'Med Small One', workCount: 1, readSeconds: 4200),
  _album('author:med_s2', 'Med Small Two', workCount: 1, readSeconds: 3600),
  _album('author:med_s3', 'Med Small Three', workCount: 1, readSeconds: 3000),
  // rt:light (1..1799s): 3 small (2 works each, below rt:light >= 6 threshold)
  _album('author:light_s1', 'Light Small One', workCount: 2, readSeconds: 900),
  _album('author:light_s2', 'Light Small Two', workCount: 2, readSeconds: 600),
  _album('author:light_s3', 'Light Small Three', workCount: 2, readSeconds: 300),
];

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  required double width,
  double height = 1600,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: snapshot,
      ),
    ),
  );
  await tester.pumpAndSettle();
  final nav = find.byKey(const ValueKey('topic_nav_author'));
  await tester.ensureVisible(nav);
  await tester.tap(nav);
  await tester.pumpAndSettle();
}

Future<void> _flushImageTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 5));
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppTranslation.translations = {};
  });

  testWidgets('default off preserves existing grouped grid layout and column width', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    final repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.byReadTime,
          hubCardStyle: TopicHubCardStyle.grid,
          hubCardSize: TopicHubCardSize.standard,
          mixedSizeGridInGrouping: false,
        ).toJson(),
      },
    );
    await _pumpHub(tester, repo: repo, snapshot: snap, width: 420);
    final medLarge = find.byKey(const ValueKey('topic_album_author:med_l1'));
    final medSmall = find.byKey(const ValueKey('topic_album_author:med_s1'));
    expect(medLarge, findsOneWidget);
    expect(medSmall, findsOneWidget);
    // When disabled, large and small share equal grid columns/widths.
    expect(
      tester.getSize(medLarge).width,
      closeTo(tester.getSize(medSmall).width, 1.0),
    );
    // On 420dp standard grid, existing _albumColumns resolves to 3 cols = 124dp.
    expect(tester.getSize(medLarge).width, closeTo(124.0, 2.0));
    await _flushImageTimers(tester);
  });

  testWidgets('enabled mixed grid renders 2-col multi-cover large and 3-col single-cover small on 420dp', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    final repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.byReadTime,
          hubCardStyle: TopicHubCardStyle.grid,
          hubCardSize: TopicHubCardSize.standard,
          mixedSizeGridInGrouping: true,
        ).toJson(),
      },
    );
    await _pumpHub(tester, repo: repo, snapshot: snap, width: 420);

    final medLarge = find.byKey(const ValueKey('topic_album_author:med_l1'));
    final medSmall = find.byKey(const ValueKey('topic_album_author:med_s1'));
    final lightSmall = find.byKey(const ValueKey('topic_album_author:light_s1'));
    expect(medLarge, findsOneWidget);
    expect(medSmall, findsOneWidget);
    expect(lightSmall, findsOneWidget);

    final largeW = tester.getSize(medLarge).width;
    final smallW = tester.getSize(medSmall).width;
    final lightW = tester.getSize(lightSmall).width;

    // 420dp: 2-col large (~192dp), 3-col small (~125.3dp).
    expect(largeW, inInclusiveRange(180.0, 205.0));
    expect(smallW, closeTo((420.0 - 24.0 - 20.0) / 3, 2.0));
    expect(smallW, lessThan(largeW));
    // rt:light 2-work album automatically routes to 3-col small tier.
    expect(lightW, closeTo(smallW, 1.5));

    // Large card retains multi-cover (2x2 mosaic GridView); small card renders single cover only.
    expect(
      find.descendant(
        of: medLarge,
        matching: find.byType(GridView),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: medSmall,
        matching: find.byType(GridView),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: lightSmall,
        matching: find.byType(GridView),
      ),
      findsNothing,
    );
    // Small row sits strictly below the large row (vertical wrapping, no horizontal scroll).
    expect(
      tester.getTopLeft(medSmall).dy,
      greaterThan(tester.getTopLeft(medLarge).dy),
    );
    expect(tester.takeException(), isNull);
    await _flushImageTimers(tester);
  });

  testWidgets('1024dp wide screen scales both large and small card widths across hubCardSize', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    final largeWidths = <double>[];
    final smallWidths = <double>[];
    for (final size in [
      TopicHubCardSize.compact,
      TopicHubCardSize.standard,
      TopicHubCardSize.large,
    ]) {
      final repo = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.byReadTime,
            hubCardStyle: TopicHubCardStyle.grid,
            hubCardSize: size,
            mixedSizeGridInGrouping: true,
          ).toJson(),
        },
      );
      await _pumpHub(tester, repo: repo, snapshot: snap, width: 1024);
      largeWidths.add(
        tester
            .getSize(find.byKey(const ValueKey('topic_album_author:med_l1')))
            .width,
      );
      smallWidths.add(
        tester
            .getSize(find.byKey(const ValueKey('topic_album_author:med_s1')))
            .width,
      );
      expect(tester.takeException(), isNull, reason: 'size=$size');
    }
    expect(largeWidths[0], lessThan(largeWidths[1]));
    expect(largeWidths[1], lessThan(largeWidths[2]));
    expect(smallWidths[0], lessThan(smallWidths[1]));
    expect(smallWidths[1], lessThan(smallWidths[2]));
    await _flushImageTimers(tester);
  });

  testWidgets('non-grid styles ignore mixedSizeGridInGrouping and keep uniform columns', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    for (final style in [
      TopicHubCardStyle.detailedList,
      TopicHubCardStyle.magazineSlanted,
    ]) {
      final repo = TopicRepository(
        settings: {
          topicScopeConfigPrefsKey: TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.byReadTime,
            hubCardStyle: style,
            hubCardSize: TopicHubCardSize.standard,
            mixedSizeGridInGrouping: true,
          ).toJson(),
        },
      );
      await _pumpHub(tester, repo: repo, snapshot: snap, width: 420);
      final largeW = tester
          .getSize(find.byKey(const ValueKey('topic_album_author:med_l1')))
          .width;
      final smallW = tester
          .getSize(find.byKey(const ValueKey('topic_album_author:med_s1')))
          .width;
      expect(largeW, closeTo(396.0, 2.0), reason: 'style=$style');
      expect(smallW, closeTo(396.0, 2.0), reason: 'style=$style');
      expect(tester.takeException(), isNull, reason: 'style=$style');
    }
    await _flushImageTimers(tester);
  });

  testWidgets('layout dialog and group tune dialog switches both persist mixedSizeGridInGrouping', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    final repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: const TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.byReadTime,
          hubCardStyle: TopicHubCardStyle.grid,
          hubCardSize: TopicHubCardSize.standard,
          mixedSizeGridInGrouping: false,
        ).toJson(),
      },
    );
    await _pumpHub(tester, repo: repo, snapshot: snap, width: 420);

    // Toggle ON from layout dialog.
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    final layoutSwitch = find.byKey(
      const ValueKey('topic_layout_mixed_size_grid_switch'),
    );
    expect(layoutSwitch, findsOneWidget);
    await tester.ensureVisible(layoutSwitch);
    await tester.tap(layoutSwitch);
    await tester.pumpAndSettle();
    // Dismiss dialog to trigger close-once save.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(repo.loadScope().mixedSizeGridInGrouping, isTrue);

    // Toggle OFF from group tune dialog.
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_button')));
    await tester.pumpAndSettle();
    final tuneSwitch = find.byKey(
      const ValueKey('topic_group_mixed_size_grid_switch'),
    );
    expect(tuneSwitch, findsOneWidget);
    await tester.ensureVisible(tuneSwitch);
    await tester.tap(tuneSwitch);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_apply')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().mixedSizeGridInGrouping, isFalse);
    await _flushImageTimers(tester);
  });

  testWidgets('narrow width and large text scale stress matrix has zero overflow or ErrorWidget', (
    tester,
  ) async {
    final snap = _snapshot(_mixedAlbums());
    for (final style in [
      TopicHubCardStyle.grid,
      TopicHubCardStyle.immersiveGrid,
    ]) {
      for (final width in [320.0, 360.0, 420.0, 768.0, 1024.0]) {
        for (final scale in [1.0, 1.3]) {
          final repo = TopicRepository(
            settings: {
              topicScopeConfigPrefsKey: TopicScopeConfig(
                hubGroupingMode: TopicHubGroupingMode.byReadTime,
                hubCardStyle: style,
                hubCardSize: TopicHubCardSize.standard,
                mixedSizeGridInGrouping: true,
              ).toJson(),
            },
          );
          await _pumpHub(
            tester,
            repo: repo,
            snapshot: snap,
            width: width,
            textScale: scale,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'style=$style width=$width scale=$scale',
          );
          expect(
            find.byType(ErrorWidget),
            findsNothing,
            reason: 'style=$style width=$width scale=$scale',
          );
        }
      }
    }
    await _flushImageTimers(tester);
  });

  test('new translation keys appear exactly once in each of the 3 zones', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Mixed size grid in grouping',
      'Applies to grouped grid and immersive grid views',
    ];
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(k), isTrue, reason: '$zone $k');
      }
    }
  });
}
