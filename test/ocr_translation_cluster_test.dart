import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';

TranslationRegion _region(
  String id,
  int rawIndex,
  double left,
  double top,
  double right,
  double bottom,
  String text,
) => TranslationRegion(
  regionId: id,
  rawIndex: rawIndex,
  sourceLineIndices: const [],
  originalText: text,
  translatedText: text,
  bounds: OcrBounds(left: left, top: top, right: right, bottom: bottom),
  quad: const [],
  status: 'translated',
);

void main() {
  test(
    'clusters nearby horizontal lines in reading order with merged text',
    () {
      final clusters = clusterTranslationRegions([
        _region('second', 3, 0.12, 0.25, 0.52, 0.31, 'world'),
        _region('first', 3, 0.10, 0.15, 0.50, 0.21, 'Hello'),
      ]);

      expect(clusters, hasLength(1));
      final cluster = clusters.single;
      expect(cluster.clusterId, 'cluster_3_first+second');
      expect(cluster.orientation, TranslationTextOrientation.horizontal);
      expect(cluster.regionIds, ['first', 'second']);
      expect(cluster.mergedText, 'Hello world');
      expect(cluster.mergedBounds.left, 0.10);
      expect(cluster.mergedBounds.bottom, 0.31);
    },
  );

  test(
    'detects individual vertical regions and reads columns right to left',
    () {
      final clusters = clusterTranslationRegions([
        _region('left', 0, 0.30, 0.12, 0.38, 0.45, '乙'),
        _region('right', 0, 0.42, 0.10, 0.50, 0.43, '甲'),
      ]);

      expect(clusters, hasLength(1));
      final cluster = clusters.single;
      expect(cluster.orientation, TranslationTextOrientation.vertical);
      expect(cluster.regionIds, ['right', 'left']);
      expect(cluster.mergedText, '甲乙');
      expect(cluster.mergedBounds.left, 0.30);
      expect(cluster.mergedBounds.right, 0.50);
    },
  );

  test('keeps pages and orientations separate and can force horizontal', () {
    final regions = [
      _region('vertical', 0, 0.10, 0.10, 0.16, 0.40, '直'),
      _region('horizontal', 0, 0.10, 0.44, 0.50, 0.50, '横'),
      _region('other_page', 1, 0.10, 0.10, 0.50, 0.16, '页'),
    ];

    final automatic = clusterTranslationRegions(regions);
    expect(automatic, hasLength(3));
    expect(
      automatic
          .where((cluster) => cluster.regionIds.single == 'vertical')
          .single
          .orientation,
      TranslationTextOrientation.vertical,
    );

    final forced = clusterTranslationRegions(regions, forceHorizontal: true);
    expect(
      forced
          .where((cluster) => cluster.regionIds.single == 'vertical')
          .single
          .orientation,
      TranslationTextOrientation.horizontal,
    );

    final pageAspectAdjusted = clusterTranslationRegions([
      _region('ratio', 0, 0.10, 0.10, 0.20, 0.30, '比例'),
    ], pageAspectRatio: 2.0);
    expect(
      pageAspectAdjusted.single.orientation,
      TranslationTextOrientation.horizontal,
    );
  });

  test('does not merge disproportionate or overlarge horizontal clusters', () {
    final clusters = clusterTranslationRegions([
      _region('small', 0, 0.10, 0.10, 0.50, 0.14, 'small'),
      _region('large', 0, 0.10, 0.16, 0.50, 0.28, 'large'),
      _region('far', 0, 0.10, 0.60, 0.50, 0.66, 'far'),
    ]);

    expect(clusters, hasLength(3));
    expect(clusters.map((cluster) => cluster.mergedText), [
      'small',
      'large',
      'far',
    ]);
  });

  test(
    'allows centered short lines and preserves standalone oversized region',
    () {
      final centered = clusterTranslationRegions([
        _region('wide', 0, 0.10, 0.10, 0.70, 0.16, 'Alpha'),
        _region('short', 0, 0.33, 0.20, 0.47, 0.26, 'Beta'),
      ]);
      expect(centered, hasLength(1));
      expect(centered.single.mergedText, 'Alpha Beta');

      final oversized = clusterTranslationRegions([
        _region('oversized', 0, 0.10, 0.10, 0.50, 0.80, 'one'),
        _region('next', 0, 0.10, 0.82, 0.50, 0.88, 'two'),
      ], forceHorizontal: true);
      expect(oversized, hasLength(2));
      expect(oversized.first.regionIds, ['oversized']);
    },
  );

  test('filters zero-sized and reversed bounds before clustering', () {
    final clusters = clusterTranslationRegions([
      _region('valid', 0, 0.10, 0.10, 0.40, 0.16, 'valid'),
      _region('zero_width', 0, 0.10, 0.20, 0.10, 0.26, 'zero width'),
      _region('zero_height', 0, 0.10, 0.30, 0.40, 0.30, 'zero height'),
      _region('reversed_width', 0, 0.40, 0.40, 0.10, 0.46, 'reversed'),
      _region('reversed_height', 0, 0.10, 0.56, 0.40, 0.50, 'reversed'),
    ]);

    expect(clusters, hasLength(1));
    expect(clusters.single.regionIds, ['valid']);
  });

  test('pair input order does not affect cluster id or member order', () {
    final first = _region('first', 0, 0.10, 0.10, 0.50, 0.16, 'First');
    final second = _region('second', 0, 0.10, 0.18, 0.50, 0.24, 'Second');

    final forward = clusterTranslationRegions([first, second]).single;
    final reversed = clusterTranslationRegions([second, first]).single;

    expect(reversed.clusterId, forward.clusterId);
    expect(reversed.regionIds, forward.regionIds);
    expect(reversed.mergedText, forward.mergedText);
  });

  test('stops horizontal merging when the union width exceeds max span', () {
    final clusters = clusterTranslationRegions([
      _region('a', 0, 0.10, 0.10, 0.50, 0.16, 'a'),
      _region('b', 0, 0.10, 0.18, 0.50, 0.24, 'b'),
      _region('c', 0, 0.20, 0.26, 0.60, 0.32, 'c'),
    ], maxMergedSpan: 0.45);

    expect(clusters.map((cluster) => cluster.regionIds), [
      ['a', 'b'],
      ['c'],
    ]);
  });

  test('stops vertical merging when the union height exceeds max span', () {
    final clusters = clusterTranslationRegions([
      _region('a', 0, 0.50, 0.10, 0.56, 0.35, '甲'),
      _region('b', 0, 0.42, 0.20, 0.48, 0.45, '乙'),
      _region('c', 0, 0.33, 0.30, 0.39, 0.55, '丙'),
    ], maxMergedSpan: 0.36);

    expect(clusters.map((cluster) => cluster.regionIds), [
      ['a', 'b'],
      ['c'],
    ]);
  });

  test(
    'orders vertical clusters right to left and mixed orientations stably',
    () {
      final clusters = clusterTranslationRegions([
        _region('left', 0, 0.52, 0.10, 0.58, 0.40, '左'),
        _region('horizontal', 0, 0.10, 0.05, 0.40, 0.11, '横'),
        _region('right', 0, 0.72, 0.12, 0.78, 0.42, '右'),
      ]);

      expect(clusters.map((cluster) => cluster.regionIds), [
        ['horizontal'],
        ['right'],
        ['left'],
      ]);
    },
  );

  test(
    'keeps interleaved side-by-side bubbles separate after input shuffle',
    () {
      final clusters = clusterTranslationRegions([
        _region('a2', 0, 0.10, 0.18, 0.30, 0.24, 'A2'),
        _region('b1', 0, 0.60, 0.13, 0.80, 0.19, 'B1'),
        _region('a1', 0, 0.10, 0.10, 0.30, 0.16, 'A1'),
        _region('b2', 0, 0.60, 0.21, 0.80, 0.27, 'B2'),
      ]);

      expect(clusters.map((cluster) => cluster.regionIds), [
        ['a1', 'a2'],
        ['b1', 'b2'],
      ]);
    },
  );
}
