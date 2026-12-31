import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {String? cover, Set<String>? tags}) =>
    TopicWorkItem(
      workKey: key,
      memberKeys: [key],
      title: 'Work $key With A Long Title',
      cover: cover ?? '',
      inFavorite: true,
      canonicalTags: tags ?? const {'campus', 'daily'},
      totalReadSeconds: 600,
    );

TopicAlbum _album({bool emptyCover = false}) => TopicAlbum(
  id: 'custom:visual',
  title: '视觉专题 Visual Topic With Long CJK Title 视觉专题视觉专题',
  kind: TopicKind.custom,
  works: [
    for (var i = 0; i < 4; i++)
      _work('local@$i', cover: emptyCover ? '' : 'c$i.jpg'),
  ],
  favoriteCount: 4,
  inProgressCount: 1,
  totalReadSeconds: 3600,
  lastActivityMs: DateTime(2026, 9, 12).millisecondsSinceEpoch,
);

TopicSnapshot _snapshot(TopicAlbum album) => (
  works: album.works,
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: [album],
  knownKeys: {for (final w in album.works) w.workKey},
  aliasLookup: const {},
  candidates: const [],
);

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 360,
  double scaler = 1.0,
}) async {
  tester.view.physicalSize = Size(width, 1400);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        snapshotLoader: (_) => _snapshot(album),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('slanted geometry matrix degrade/overscan/no duplication', () {
    for (final width in [200.0, 360.0, 720.0, 1100.0]) {
      for (final count in [0, 1, 2, 3, 4, 8]) {
        final l = resolveSlantedCoverLayout(
          width: width,
          height: 164,
          availableCount: count,
        );
        final cap = width < 260
            ? 1
            : width < 520
            ? 2
            : width < 860
            ? 3
            : 4;
        expect(l.sliceCount, count.clamp(0, cap), reason: '$width $count');
        expect(l.slices.length, l.sliceCount);
        if (width < 260 || count <= 1) {
          expect(l.effectiveAngleDeg, 0, reason: '$width $count');
          expect(l.slantPx, 0);
        } else {
          expect(l.effectiveAngleDeg, inInclusiveRange(10, 11));
          expect(l.slantPx, greaterThan(0));
        }
        for (final s in l.slices) {
          expect(s.bboxWidth, greaterThanOrEqualTo(s.baseWidth - 3.01));
          expect(s.pathPoints.length, 4);
        }
      }
    }
    final three = resolveSlantedCoverLayout(
      width: 720,
      height: 164,
      availableCount: 3,
    );
    expect(three.slices[1].baseWidth, greaterThan(three.slices[0].baseWidth));
    expect(three.slices[0].baseWidth, closeTo(216, 0.01));
    expect(three.slices[1].baseWidth, closeTo(288, 0.01));
  });

  test('384 decode bucket only above 224', () {
    expect(bucketTopicCoverDecodeWidth(48, 2), 128);
    expect(bucketTopicCoverDecodeWidth(100, 2), 256);
    expect(bucketTopicCoverDecodeWidth(224, 2), 448);
    expect(bucketTopicCoverDecodeWidth(280, 1), 384);
    expect(bucketTopicCoverDecodeWidth(360, 1), 384);
    expect(bucketTopicCoverDecodeWidth(360, 2), 768);
  });

  test('hubAutoStyleByGroup default/json/4-layer resolution', () {
    const off = TopicScopeConfig();
    expect(off.hubAutoStyleByGroup, isFalse);
    expect(
      resolveTopicHubLayout(off, navGroupKey: 'nav:tag').style,
      TopicHubCardStyle.detailedList,
    );
    final on = off.copyWith(hubAutoStyleByGroup: true);
    final round = TopicScopeConfig.fromJson(on.toJson());
    expect(round.hubAutoStyleByGroup, isTrue);
    expect(TopicScopeConfig.fromJson(const {}).hubAutoStyleByGroup, isFalse);
    final author = resolveTopicHubLayout(on, navGroupKey: 'nav:author');
    expect(author.style, TopicHubCardStyle.compactList);
    expect(author.isAuto, isTrue);
    expect(author.isOverridden, isFalse);
    expect(author.activeGroupKey, isNull);
    expect(
      resolveTopicHubLayout(on, navGroupKey: 'nav:smart').style,
      TopicHubCardStyle.timeline,
    );
    expect(
      resolveTopicHubLayout(on, navGroupKey: 'nav:tag').style,
      TopicHubCardStyle.immersiveGrid,
    );
    final overridden = on.copyWith(
      hubLayoutByGroup: const {
        'nav:tag': TopicHubLayoutOverride(
          style: TopicHubCardStyle.grid,
          size: TopicHubCardSize.large,
        ),
        'parent:all:女性': TopicHubLayoutOverride(
          style: TopicHubCardStyle.bannerStrip,
          size: TopicHubCardSize.compact,
        ),
      },
    );
    final nav = resolveTopicHubLayout(overridden, navGroupKey: 'nav:tag');
    expect(nav.style, TopicHubCardStyle.grid);
    expect(nav.isAuto, isFalse);
    final parent = resolveTopicHubLayout(
      overridden,
      navGroupKey: 'nav:tag',
      parentGroupKey: 'parent:all:女性',
    );
    expect(parent.style, TopicHubCardStyle.bannerStrip);
    expect(parent.isOverridden, isTrue);
  });

  test('real aggregate subtitle from co-occurring tags', () {
    final album = TopicAlbum(
      id: 'tag:campus',
      title: 'campus',
      kind: TopicKind.tag,
      works: [
        _work('a@1', tags: const {'campus', 'daily', 'youth'}),
        _work('a@2', tags: const {'campus', 'daily'}),
      ],
      totalReadSeconds: 3600,
    );
    final sub = formatTopicAlbumSubtitle(album);
    expect(sub, contains('daily'));
    expect(sub, isNot(contains('campus ·')));
  });

  testWidgets('new styles sizes differ, matrix no overflow, keys visible', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const styles = [
      TopicHubCardStyle.magazineSlanted,
      TopicHubCardStyle.immersiveGrid,
      TopicHubCardStyle.timeline,
    ];
    for (final style in styles) {
      final heights = <double>[];
      for (final size in TopicHubCardSize.values) {
        final repo = TopicRepository(settings: {}, onSave: () {});
        repo.saveScope(
          TopicScopeConfig(hubCardStyle: style, hubCardSize: size),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await _pump(tester, repo: repo, album: _album(), width: 720);
        final card = find.byKey(const ValueKey('topic_album_custom:visual'));
        expect(card, findsOneWidget, reason: '$style $size');
        heights.add(tester.getSize(card).height);
        expect(
          find.byKey(const ValueKey('topic_pin_custom:visual')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_edit_custom:visual')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: '$style $size');
      }
      expect(
        heights.toSet().length,
        greaterThan(1),
        reason: '$style sizes must differ: $heights',
      );
    }
    for (final width in [200.0, 360.0, 720.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        for (final style in styles) {
          for (final size in TopicHubCardSize.values) {
            final repo = TopicRepository(settings: {}, onSave: () {});
            repo.saveScope(
              TopicScopeConfig(hubCardStyle: style, hubCardSize: size),
            );
            await tester.pumpWidget(const SizedBox.shrink());
            await _pump(
              tester,
              repo: repo,
              album: _album(emptyCover: true),
              width: width,
              scaler: scaler,
            );
            expect(
              find.byKey(const ValueKey('topic_album_custom:visual')),
              findsOneWidget,
              reason: '$width $scaler $style $size',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$width $scaler $style $size',
            );
          }
        }
      }
    }
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('auto-style switch in dialog saves once on close', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    await _pump(tester, repo: repo, album: _album());
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(
      const ValueKey('topic_layout_auto_style_by_group'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump();
    expect(saves, 0);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().hubAutoStyleByGroup, isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  test('translation visual keys three sections no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Magazine slanted',
      'Immersive grid',
      'Timeline',
      'Auto layout by section',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
        expect('"$k":'.allMatches(raw).length, 3, reason: k);
      }
    }
    final hub = File('lib/pages/topic_hub_page.dart').readAsStringSync();
    expect(hub.contains('BackdropFilter'), isFalse);
  });

  testWidgets('micro: magazine columns, single split, dedupe, timeline strip', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    // 1100 large magazine: 2 columns, card not 1076 wide.
    var repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(
        hubCardStyle: TopicHubCardStyle.magazineSlanted,
        hubCardSize: TopicHubCardSize.large,
      ),
    );
    await _pump(tester, repo: repo, album: _album(), width: 1100);
    final card = find.byKey(const ValueKey('topic_album_custom:visual'));
    expect(card, findsOneWidget);
    final w = tester.getSize(card).width;
    expect(w, lessThan(600));
    expect(w, greaterThan(400));
    // Bottom bar no longer repeats full stats.
    expect(find.text(formatTopicAlbumStats(_album())), findsNothing);
    expect(tester.takeException(), isNull);

    // Single-cover wide card uses editorial split.
    final single = TopicAlbum(
      id: 'custom:visual',
      title: '单本专题',
      kind: TopicKind.custom,
      works: [_work('local@0', cover: 'c0.jpg')],
      favoriteCount: 1,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, repo: repo, album: single, width: 1100);
    expect(
      find.byKey(const ValueKey('topic_editorial_single_cover')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // Immersive bottom bar dedupe.
    repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(
        hubCardStyle: TopicHubCardStyle.immersiveGrid,
        hubCardSize: TopicHubCardSize.standard,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, repo: repo, album: _album(), width: 360);
    expect(find.text(formatTopicAlbumStats(_album())), findsNothing);
    expect(tester.takeException(), isNull);

    // Timeline wide multi-cover strip.
    repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(
        hubCardStyle: TopicHubCardStyle.timeline,
        hubCardSize: TopicHubCardSize.standard,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, repo: repo, album: _album(), width: 1100);
    expect(
      find.byKey(const ValueKey('topic_timeline_cover_strip')),
      findsOneWidget,
    );
    expect(find.byType(TopicCoverThumb).evaluate().length, greaterThan(1));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
  });
}
