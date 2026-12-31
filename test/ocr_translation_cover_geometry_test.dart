import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/pages/reader/reader.dart';

TranslationBubbleBoundaryInput _boundary(
  List<Offset> points, {
  TranslationBubbleBoundarySource source =
      TranslationBubbleBoundarySource.testConstructed,
  TranslationBubbleCoordinateSpace space =
      TranslationBubbleCoordinateSpace.destination,
  double confidence = 0.99,
  TranslationBubbleBoundaryState state = TranslationBubbleBoundaryState.trusted,
  bool allowAutomaticCoverage = true,
  List<List<Offset>> unavailable = const <List<Offset>>[],
  bool mappingValid = true,
}) {
  return TranslationBubbleBoundaryInput(
    polygon: points,
    coordinateSpace: space,
    source: source,
    confidence: confidence,
    state: state,
    allowAutomaticCoverage: allowAutomaticCoverage,
    unavailableRegions: unavailable,
    mappingValid: mappingValid,
  );
}

TranslationRegion _region(String text) => TranslationRegion(
  regionId: 'region',
  rawIndex: 0,
  sourceLineIndices: const <int>[],
  originalText: 'original',
  translatedText: text,
  bounds: const OcrBounds(left: 0.4, top: 0.4, right: 0.6, bottom: 0.6),
  quad: const <List<double>>[],
  status: 'translated',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const page = Rect.fromLTWH(0, 0, 200, 200);
  const rectangle = <Offset>[
    Offset(20, 20),
    Offset(180, 20),
    Offset(180, 180),
    Offset(20, 180),
  ];

  test(
    'generates nested cover tiers with provably internal safe rectangles',
    () {
      final plan = planTranslationCoverGeometry(
        boundary: _boundary(rectangle),
        destRect: page,
        cropRect: null,
        safetyPadding: 8,
      );

      expect(plan.inputValid, isTrue);
      expect(plan.eligibleForAutomaticCoverage, isFalse);
      expect(plan.large, isNotNull);
      expect(plan.small, isNotNull);
      expect(plan.compact, isNotNull);
      expect(
        plan.small!.safeRects.first.width,
        lessThan(plan.large!.safeRects.first.width),
      );
      expect(
        plan.compact!.safeRects.single.width,
        lessThan(plan.small!.safeRects.first.width),
      );
      for (final candidate in [plan.large!, plan.small!, plan.compact!]) {
        for (final rect in candidate.safeRects) {
          expect(_rectCornersInside(rect, candidate.polygon), isTrue);
        }
      }
    },
  );

  test(
    'handles curved and concave contours while preserving unavailable gaps',
    () {
      final ellipse = <Offset>[
        for (var i = 0; i < 16; i++)
          Offset(
            100 + 75 * math.cos(i * math.pi / 8),
            100 + 55 * math.sin(i * math.pi / 8),
          ),
      ];
      final ellipsePlan = planTranslationCoverGeometry(
        boundary: _boundary(ellipse),
        destRect: page,
        cropRect: null,
        safetyPadding: 2,
      );
      expect(ellipsePlan.large?.safeRects, isNotEmpty);

      const concave = <Offset>[
        Offset(20, 20),
        Offset(180, 20),
        Offset(180, 180),
        Offset(120, 180),
        Offset(120, 80),
        Offset(80, 80),
        Offset(80, 180),
        Offset(20, 180),
      ];
      const unavailable = <Offset>[
        Offset(30, 30),
        Offset(50, 30),
        Offset(50, 50),
        Offset(30, 50),
      ];
      final concavePlan = planTranslationCoverGeometry(
        boundary: _boundary(concave, unavailable: [unavailable]),
        destRect: page,
        cropRect: null,
        safetyPadding: 1,
      );

      expect(concavePlan.large?.safeRects, isNotEmpty);
      expect(concavePlan.large!.safeRects.length, greaterThan(1));
      final verticalPlan = planTranslationCoverGeometry(
        boundary: _boundary(concave, unavailable: [unavailable]),
        destRect: page,
        cropRect: null,
        safetyPadding: 1,
        readingOrder: TranslationCoverReadingOrder.verticalRtl,
      );
      final verticalRects = verticalPlan.large!.safeRects;
      final expectedVerticalOrder = verticalRects.toList()
        ..sort((a, b) {
          final rightOrder = b.right.compareTo(a.right);
          if (rightOrder != 0) return rightOrder;
          final topOrder = a.top.compareTo(b.top);
          return topOrder != 0 ? topOrder : b.left.compareTo(a.left);
        });
      expect(verticalRects, expectedVerticalOrder);
      for (final rect in concavePlan.large!.safeRects) {
        expect(rect.overlaps(const Rect.fromLTRB(30, 30, 50, 50)), isFalse);
        expect(_rectCornersInside(rect, concave), isTrue);
      }
    },
  );

  test(
    'rejects self intersections, invalid coordinates, and failed mapping',
    () {
      const bowTie = <Offset>[
        Offset(20, 20),
        Offset(180, 180),
        Offset(180, 20),
        Offset(20, 180),
      ];
      for (final boundary in [
        _boundary(bowTie),
        _boundary(const <Offset>[
          Offset(20, 20),
          Offset(double.nan, 40),
          Offset(180, 180),
        ]),
        _boundary(rectangle, mappingValid: false),
      ]) {
        final plan = planTranslationCoverGeometry(
          boundary: boundary,
          destRect: page,
          cropRect: null,
        );
        expect(plan.eligibleForAutomaticCoverage, isFalse);
        expect(plan.large, isNull);
        expect(plan.failureReason, isNotNull);
      }
    },
  );

  test('normalized page mapping and exhausted safety inset are reported', () {
    final normalized = planTranslationCoverGeometry(
      boundary: _boundary(const <Offset>[
        Offset(0.1, 0.1),
        Offset(0.9, 0.1),
        Offset(0.9, 0.9),
        Offset(0.1, 0.9),
      ], space: TranslationBubbleCoordinateSpace.normalizedPage),
      destRect: page,
      cropRect: null,
    );
    expect(normalized.large!.polygon, contains(const Offset(20, 20)));
    expect(normalized.large!.polygon, contains(const Offset(180, 180)));

    final insetFailure = planTranslationCoverGeometry(
      boundary: _boundary(const <Offset>[
        Offset(98, 98),
        Offset(102, 98),
        Offset(102, 102),
        Offset(98, 102),
      ]),
      destRect: page,
      cropRect: null,
      safetyPadding: 10,
    );
    expect(insetFailure.inputValid, isTrue);
    expect(insetFailure.large, isNull);
    expect(insetFailure.failureReason, 'noProvablySafeRectangle');
  });

  test(
    'test and low-confidence boundaries cannot enter automatic coverage',
    () {
      final testInput = planTranslationCoverGeometry(
        boundary: _boundary(rectangle),
        destRect: page,
        cropRect: null,
      );
      final lowConfidence = planTranslationCoverGeometry(
        boundary: _boundary(
          rectangle,
          source: TranslationBubbleBoundarySource.imageProbe,
          confidence: 0.2,
        ),
        destRect: page,
        cropRect: null,
      );
      final allowedProbe = planTranslationCoverGeometry(
        boundary: _boundary(
          rectangle,
          source: TranslationBubbleBoundarySource.imageProbe,
        ),
        destRect: page,
        cropRect: null,
      );

      expect(testInput.large, isNotNull);
      expect(testInput.eligibleForAutomaticCoverage, isFalse);
      expect(lowConfidence.inputValid, isFalse);
      expect(allowedProbe.eligibleForAutomaticCoverage, isTrue);
    },
  );

  test(
    'automatic planner selects a fitting cover without changing erasures',
    () {
      final region = _region('Hi');
      final cluster = clusterTranslationRegions([region]).single;
      final input = _boundary(
        rectangle,
        source: TranslationBubbleBoundarySource.imageProbe,
      );
      final baseline = computeTranslationClusterLayouts(
        regions: [region],
        destRect: page,
        cropRect: null,
        forceHorizontal: true,
      );
      final planned = computeTranslationClusterLayouts(
        regions: [region],
        destRect: page,
        cropRect: null,
        forceHorizontal: true,
        bubbleBoundaryInputs: {cluster.clusterId: input},
      );

      expect(
        planned.erasureRects.map((item) => item.rect).toList(),
        baseline.erasureRects.map((item) => item.rect).toList(),
      );
      expect(
        planned.textBoxes.single.rect,
        isNot(baseline.textBoxes.single.rect),
      );
      expect(planned.diagnostics.single.selectedCoverCandidate, isNotNull);
      expect(planned.diagnostics.single.fellBackToOcrLayout, isFalse);
      expect(
        planned.diagnostics.single.coverGeometry?.source,
        TranslationBubbleBoundarySource.imageProbe,
      );
    },
  );

  test('cover planning leaves erasure painting pixel-identical', () async {
    final region = _region('Hi');
    final cluster = clusterTranslationRegions([region]).single;
    const style = TranslationRegionStyle(
      backgroundColor: Colors.white,
      textColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      strokeColor: Colors.transparent,
    );

    Future<Uint8List> render({
      Map<String, TranslationBubbleBoundaryInput> boundaries =
          const <String, TranslationBubbleBoundaryInput>{},
    }) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(const Color(0xFF335577), BlendMode.src);
      TranslationOverlayPainter(
        regions: [region],
        naturalSize: const Size(200, 200),
        outputSize: page.size,
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: false,
        regionStyles: const <String, TranslationRegionStyle>{'region': style},
        forceHorizontal: true,
        enableTextStroke: false,
        bubbleBoundaryInputs: boundaries,
      ).paint(canvas, page.size);
      final image = await recorder.endRecording().toImage(200, 200);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    }

    final baseline = await render();
    final withCover = await render(
      boundaries: {
        cluster.clusterId: _boundary(
          rectangle,
          source: TranslationBubbleBoundarySource.imageProbe,
        ),
      },
    );
    expect(withCover, baseline);
  });

  test(
    'untrusted or unavailable boundaries preserve OCR layout and forced direction',
    () {
      final region = _region('long translated text');
      final cluster = clusterTranslationRegions([region]).single;
      final baseline = computeTranslationClusterLayouts(
        regions: [region],
        destRect: page,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );
      final bowTie = _boundary(const <Offset>[
        Offset(20, 20),
        Offset(180, 180),
        Offset(180, 20),
        Offset(20, 180),
      ], source: TranslationBubbleBoundarySource.imageProbe);
      final cases =
          <
            ({
              String name,
              TranslationBubbleBoundaryInput? boundary,
              String failure,
            })
          >[
            (
              name: 'missing boundary',
              boundary: null,
              failure: 'bubbleBoundaryEvidenceUnavailable',
            ),
            (
              name: 'test-only boundary',
              boundary: _boundary(rectangle),
              failure: 'automaticCoverageNotAllowed',
            ),
            (
              name: 'low-confidence boundary',
              boundary: _boundary(
                rectangle,
                source: TranslationBubbleBoundarySource.imageProbe,
                confidence: 0.74,
              ),
              failure: 'boundaryNotTrusted',
            ),
            (
              name: 'invalid polygon',
              boundary: bowTie,
              failure: 'invalidOrSelfIntersectingPolygon',
            ),
            (
              name: 'failed coordinate mapping',
              boundary: _boundary(
                rectangle,
                source: TranslationBubbleBoundarySource.imageProbe,
                mappingValid: false,
              ),
              failure: 'coordinateMappingFailed',
            ),
          ];

      for (final scenario in cases) {
        final result = computeTranslationClusterLayouts(
          regions: [region],
          destRect: page,
          cropRect: null,
          textOrientationMode: TranslationTextOrientationMode.vertical,
          bubbleBoundaryInputs: scenario.boundary == null
              ? const <String, TranslationBubbleBoundaryInput>{}
              : {cluster.clusterId: scenario.boundary!},
        );
        final diagnostic = result.diagnostics.single;

        expect(
          result.textBoxes.single.orientation,
          TranslationTextOrientation.vertical,
          reason: scenario.name,
        );
        expect(result.textBoxes.single.rect, baseline.textBoxes.single.rect);
        expect(diagnostic.fellBackToOcrLayout, isTrue, reason: scenario.name);
        expect(diagnostic.selectedCoverCandidate, isNull);
        expect(diagnostic.recoveryFailureReason, scenario.failure);
        expect(
          result.erasureRects.map((item) => item.rect).toList(),
          baseline.erasureRects.map((item) => item.rect).toList(),
        );
      }
    },
  );

  test('spatial limits do not bypass the imageProbe confidence gate', () {
    final region = _region('Hi');
    final cluster = clusterTranslationRegions([region]).single;
    final input = _boundary(
      rectangle,
      source: TranslationBubbleBoundarySource.imageProbe,
      confidence: 0.74,
    );
    final result = computeTranslationClusterLayouts(
      regions: [region],
      destRect: page,
      cropRect: null,
      forceHorizontal: true,
      bubbleBoundaryInputs: {cluster.clusterId: input},
      spatialLimitsNorm: {
        cluster.clusterId: const Rect.fromLTRB(0.1, 0.1, 0.9, 0.9),
      },
    );
    final diagnostic = result.diagnostics.single;
    expect(diagnostic.coverGeometry?.eligibleForAutomaticCoverage, isFalse);
    expect(diagnostic.coverGeometry?.failureReason, 'boundaryNotTrusted');
    expect(diagnostic.selectedSpatialLimitCandidate, isNotNull);
    expect(diagnostic.selectedCoverCandidate, isNull);
  });

  test(
    'conflicting cover falls back without changing forced vertical layout or erasures',
    () {
      final first = _region('Hi');
      final second = _region('Other').copyWith(
        regionId: 'neighbor',
        bounds: const OcrBounds(left: 0.6, top: 0.4, right: 0.7, bottom: 0.6),
      );
      final cluster = clusterTranslationRegions([first]).single;
      final baseline = computeTranslationClusterLayouts(
        regions: [first, second],
        destRect: page,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
      );
      final result = computeTranslationClusterLayouts(
        regions: [first, second],
        destRect: page,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        bubbleBoundaryInputs: {
          cluster.clusterId: _boundary(
            rectangle,
            source: TranslationBubbleBoundarySource.imageProbe,
          ),
        },
      );
      final diagnostic = result.diagnostics.firstWhere(
        (item) => item.clusterId == cluster.clusterId,
      );

      final box = result.textBoxes.firstWhere(
        (item) => item.clusterId == cluster.clusterId,
      );
      expect(diagnostic.fellBackToOcrLayout, isTrue);
      expect(
        diagnostic.recoveryStatus,
        TranslationBubbleRecoveryStatus.conflict,
      );
      expect(diagnostic.coverSelectionReason, contains('candidateConflict'));
      expect(box.orientation, TranslationTextOrientation.vertical);
      expect(
        result.erasureRects.map((item) => item.rect).toList(),
        baseline.erasureRects.map((item) => item.rect).toList(),
      );
    },
  );

  test(
    'forced vertical remains vertical and oversized translated text overflows',
    () {
      final region = _region('這是一段無法放進小型氣泡的超長文字' * 8);
      final cluster = clusterTranslationRegions([region]).single;
      final tiny = _boundary(const <Offset>[
        Offset(90, 90),
        Offset(110, 90),
        Offset(110, 110),
        Offset(90, 110),
      ], source: TranslationBubbleBoundarySource.imageProbe);
      final result = computeTranslationClusterLayouts(
        regions: [region],
        destRect: page,
        cropRect: null,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        bubbleBoundaryInputs: {cluster.clusterId: tiny},
        minFontSize: 10,
        maxFontSize: 10,
        coverSafetyPadding: 1,
      );

      expect(
        result.textBoxes.single.orientation,
        TranslationTextOrientation.vertical,
      );
      expect(result.textBoxes.single.overflowed, isTrue);
      expect(result.overflowClusterIds, contains(cluster.clusterId));
      expect(result.diagnostics.single.fellBackToOcrLayout, isTrue);
      expect(
        result.diagnostics.single.coverSelectionReason,
        contains('allCoverCandidatesOverflow'),
      );
    },
  );
}

bool _rectCornersInside(Rect rect, List<Offset> polygon) {
  return <Offset>[
    Offset(rect.left, rect.top),
    Offset(rect.right, rect.top),
    Offset(rect.right, rect.bottom),
    Offset(rect.left, rect.bottom),
  ].every((point) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final a = polygon[i];
      final b = polygon[j];
      final cross =
          (point.dx - a.dx) * (b.dy - a.dy) - (point.dy - a.dy) * (b.dx - a.dx);
      if (cross.abs() < 1e-8 &&
          point.dx >= math.min(a.dx, b.dx) - 1e-8 &&
          point.dx <= math.max(a.dx, b.dx) + 1e-8 &&
          point.dy >= math.min(a.dy, b.dy) - 1e-8 &&
          point.dy <= math.max(a.dy, b.dy) + 1e-8) {
        return true;
      }
      if ((a.dy > point.dy) != (b.dy > point.dy) &&
          point.dx < (b.dx - a.dx) * (point.dy - a.dy) / (b.dy - a.dy) + a.dx) {
        inside = !inside;
      }
    }
    return inside;
  });
}
