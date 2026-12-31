import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  int seconds = 0,
  int? lastReadAtMs,
  TopicReadProgress progress = TopicReadProgress.unread,
  double? rating,
  int comments = 0,
  bool favorite = false,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  inFavorite: favorite,
  totalReadSeconds: seconds,
  lastReadAtMs: lastReadAtMs,
  readProgress: progress,
  userRating: rating,
  commentCount: comments,
  canonicalTags: const {'campus'},
);

TopicAlbum _album(List<TopicWorkItem> works) => TopicAlbum(
  id: 'custom:weighted',
  title: 'Weighted Topic',
  kind: TopicKind.custom,
  works: works,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config default false, json round trip, missing key false', () {
    const off = TopicScopeConfig();
    expect(off.hubWeightedCoverSlices, isFalse);
    final on = off.copyWith(hubWeightedCoverSlices: true);
    expect(
      TopicScopeConfig.fromJson(on.toJson()).hubWeightedCoverSlices,
      isTrue,
    );
    expect(TopicScopeConfig.fromJson(const {}).hubWeightedCoverSlices, isFalse);
    expect(
      TopicScopeConfig.fromJson(const {
        'hubWeightedCoverSlices': 'yes',
      }).hubWeightedCoverSlices,
      isFalse,
    );
  });

  test('compute weights disabled/uniform null, active enlarged clamped', () {
    final now = DateTime(2026, 12, 28).millisecondsSinceEpoch;
    final covers = [
      (cover: 'a.jpg', memberKey: 'local@a'),
      (cover: 'b.jpg', memberKey: 'local@b'),
      (cover: 'c.jpg', memberKey: 'local@c'),
    ];
    final active = _album([
      _work(
        'local@a',
        seconds: 36000,
        lastReadAtMs: now,
        progress: TopicReadProgress.reading,
        rating: 5,
        comments: 3,
        favorite: true,
      ),
      _work('local@b', seconds: 30),
      _work('local@c'),
    ]);
    expect(
      computeTopicCoverSliceWeights(active, covers, enabled: false, nowMs: now),
      isNull,
    );
    final weights = computeTopicCoverSliceWeights(
      active,
      covers,
      enabled: true,
      nowMs: now,
    )!;
    expect(weights.length, 3);
    expect(weights[0], greaterThan(weights[1]));
    expect(weights[0], greaterThan(weights[2]));
    expect(weights.every((w) => w >= 1.0 && w <= 2.2), isTrue);
    final uniform = _album([
      _work('local@a'),
      _work('local@b'),
      _work('local@c'),
    ]);
    expect(
      computeTopicCoverSliceWeights(uniform, covers, enabled: true, nowMs: now),
      isNull,
    );
    expect(
      computeTopicCoverSliceWeights(
        active,
        covers.take(1).toList(),
        enabled: true,
        nowMs: now,
      ),
      isNull,
    );
  });

  test('slanted null pixel-identical and extreme weights invariants', () {
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final count in [2, 3, 4, 8]) {
        final a = resolveSlantedCoverLayout(
          width: width,
          height: 180,
          availableCount: count,
          maxSlicesOverride: count,
        );
        final b = resolveSlantedCoverLayout(
          width: width,
          height: 180,
          availableCount: count,
          maxSlicesOverride: count,
          sliceWeights: null,
        );
        expect(b.slantPx, a.slantPx);
        for (var i = 0; i < a.slices.length; i++) {
          expect(b.slices[i].left, a.slices[i].left);
          expect(b.slices[i].bboxWidth, a.slices[i].bboxWidth);
          expect(b.slices[i].baseWidth, a.slices[i].baseWidth);
        }
      }
    }
    for (final weights in [
      [1000.0, 0.001, 0.001, 0.001],
      [double.nan, -5.0, 3.0, 1.0],
      [3.0, 1.0, 1.0, 1.0],
    ]) {
      final l = resolveSlantedCoverLayout(
        width: 1100,
        height: 220,
        availableCount: 4,
        sliceWeights: weights,
      );
      final minBase = l.slices.map((s) => s.baseWidth).reduce(math.min);
      expect(l.slices.every((s) => s.bboxWidth > 0), isTrue);
      expect(minBase, greaterThanOrEqualTo(math.min(40.0, 1100 / 4) - 1e-6));
      expect(l.slantPx, lessThanOrEqualTo(minBase * 0.42 + 1e-6));
      var sum = 0.0;
      for (final s in l.slices) {
        sum += s.baseWidth;
      }
      expect(sum, closeTo(1100, 1e-6));
    }
    final reasonable = resolveSlantedCoverLayout(
      width: 1100,
      height: 220,
      availableCount: 4,
      sliceWeights: const [3.0, 1.0, 1.0, 1.0],
    );
    expect(
      reasonable.slices[0].baseWidth,
      greaterThan(reasonable.slices[1].baseWidth),
    );
    expect(
      reasonable.slices[0].baseWidth / reasonable.slices[1].baseWidth,
      lessThanOrEqualTo(3.0),
    );
  });

  test('vertical null identical and extreme weights exact total', () {
    final a = resolveVerticalSliceLayout(
      width: 600,
      height: 180,
      availableCount: 6,
    );
    final b = resolveVerticalSliceLayout(
      width: 600,
      height: 180,
      availableCount: 6,
      sliceWeights: null,
    );
    for (var i = 0; i < a.cells.length; i++) {
      expect(b.cells[i].rect, a.cells[i].rect);
    }
    for (final weights in [
      [1000.0, 0.001, 0.001, 0.001],
      [double.nan, -5.0, 3.0, 1.0],
      [3.0, 1.0, 1.0, 1.0],
    ]) {
      final l = resolveVerticalSliceLayout(
        width: 600,
        height: 180,
        availableCount: 4,
        sliceWeights: weights,
      );
      var total = 0.0;
      for (var i = 0; i < l.cells.length; i++) {
        expect(l.cells[i].rect.width, greaterThanOrEqualTo(40.0 - 1e-9));
        total += l.cells[i].rect.width;
        if (i > 0) {
          expect(
            l.cells[i].rect.left,
            closeTo(l.cells[i - 1].rect.right + l.gap, 1e-9),
          );
        }
      }
      expect(total, closeTo(600 - 3 * l.gap, 1e-9));
      expect(l.cells.last.rect.right, closeTo(600, 1e-9));
    }
    final reasonable = resolveVerticalSliceLayout(
      width: 600,
      height: 180,
      availableCount: 4,
      sliceWeights: const [3.0, 1.0, 1.0, 1.0],
    );
    expect(
      reasonable.cells[0].rect.width,
      greaterThan(reasonable.cells[1].rect.width),
    );
  });

  testWidgets('scope switch persists; styles render matrix no overflow', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final now = DateTime.now().millisecondsSinceEpoch;
    final album = _album([
      _work(
        'local@a',
        seconds: 36000,
        lastReadAtMs: now,
        progress: TopicReadProgress.reading,
        favorite: true,
      ),
      _work('local@b', seconds: 30),
      _work('local@c'),
      _work('local@d'),
    ]);
    TopicSnapshot snapshot() => (
      works: album.works,
      autoAlbums: const [],
      smartAlbums: const [],
      customAlbums: [album],
      knownKeys: {for (final w in album.works) w.workKey},
      aliasLookup: const {},
      candidates: const [],
    );
    Future<void> pump(TopicRepository repo, double width, double scaler) async {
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
            snapshotLoader: (_) => snapshot(),
          ),
        ),
      );
      await tester.pump();
    }

    final repo = TopicRepository(settings: {}, onSave: () {});
    await pump(repo, 600, 1.0);
    await tester.tap(find.byKey(const ValueKey('topic_scope_button')).first);
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('topic_scope_weighted_slices'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_scope_save')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().hubWeightedCoverSlices, isTrue);
    expect(tester.takeException(), isNull);

    for (final style in [
      TopicHubCardStyle.magazineSlanted,
      TopicHubCardStyle.verticalSliceStrip,
    ]) {
      for (final width in [200.0, 360.0, 600.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          final r = TopicRepository(settings: {}, onSave: () {});
          r.saveScope(
            TopicScopeConfig(hubCardStyle: style, hubWeightedCoverSlices: true),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await pump(r, width, scaler);
          expect(
            find.byKey(const ValueKey('topic_album_custom:weighted')),
            findsOneWidget,
            reason: '$style $width $scaler',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '$style $width $scaler',
          );
        }
      }
    }
    await tester.pump(const Duration(seconds: 6));
  });

  test('translation weighted keys three sections exactly three times', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Weighted cover slices',
      'Enlarge active works in slanted and vertical strips',
    ]) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[section] as Map).containsKey(key), isTrue);
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
