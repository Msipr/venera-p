import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';

class _Scene {
  _Scene(this.width, this.height, {int background = 255})
    : bytes = Uint8List(width * height * 4) {
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        set(x, y, background);
      }
    }
  }

  final int width;
  final int height;
  final Uint8List bytes;

  void set(int x, int y, int value) {
    if (x < 0 || y < 0 || x >= width || y >= height) return;
    final offset = (y * width + x) * 4;
    bytes[offset] = value;
    bytes[offset + 1] = value;
    bytes[offset + 2] = value;
    bytes[offset + 3] = 255;
  }

  void fillRect(Rect rect, int value) {
    for (var y = rect.top.floor(); y < rect.bottom.ceil(); y++) {
      for (var x = rect.left.floor(); x < rect.right.ceil(); x++) {
        set(x, y, value);
      }
    }
  }

  void rectangle(Rect rect, int value, {int thickness = 1}) {
    final left = rect.left.round();
    final top = rect.top.round();
    final right = rect.right.round();
    final bottom = rect.bottom.round();
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        if (x - left < thickness ||
            right - x < thickness ||
            y - top < thickness ||
            bottom - y < thickness) {
          set(x, y, value);
        }
      }
    }
  }

  void ellipse(Rect rect, int value, {double thickness = 1}) {
    final cx = rect.center.dx;
    final cy = rect.center.dy;
    final rx = rect.width / 2;
    final ry = rect.height / 2;
    for (var y = rect.top.floor(); y <= rect.bottom.ceil(); y++) {
      for (var x = rect.left.floor(); x <= rect.right.ceil(); x++) {
        final distance = math.sqrt(
          math.pow((x - cx) / rx, 2) + math.pow((y - cy) / ry, 2),
        );
        if ((distance - 1).abs() <= thickness / math.min(rx, ry)) {
          set(x, y, value);
        }
      }
    }
  }

  void roundedOutline(Rect rect, double radius) {
    final cx = rect.center.dx;
    final cy = rect.center.dy;
    final halfWidth = rect.width / 2;
    final halfHeight = rect.height / 2;
    for (var y = rect.top.floor() - 2; y <= rect.bottom.ceil() + 2; y++) {
      for (var x = rect.left.floor() - 2; x <= rect.right.ceil() + 2; x++) {
        final qx = (x - cx).abs() - (halfWidth - radius);
        final qy = (y - cy).abs() - (halfHeight - radius);
        final distance =
            math.sqrt(
              math.pow(math.max(qx, 0), 2) + math.pow(math.max(qy, 0), 2),
            ) +
            math.min(math.max(qx, qy), 0) -
            radius;
        if (distance.abs() <= 2.5) set(x, y, 190);
        if (distance.abs() <= 1) set(x, y, 0);
      }
    }
  }

  PixelBuffer get pixels =>
      PixelBuffer(width: width, height: height, rawRgba: bytes);

  Rect norm(Rect rect) => Rect.fromLTRB(
    rect.left / width,
    rect.top / height,
    rect.right / width,
    rect.bottom / height,
  );
}

(_Scene, Rect) _brightSurroundingFixture({
  bool lowerBarrier = false,
  bool mixedBrightModes = false,
}) {
  final scene = _Scene(480, 360);
  scene.ellipse(const Rect.fromLTRB(70, 50, 410, 310), 0, thickness: 2);
  const ocr = Rect.fromLTRB(74, 155, 406, 205);
  if (mixedBrightModes) {
    scene.fillRect(const Rect.fromLTRB(74, 155, 240, 205), 230);
  } else {
    scene.fillRect(const Rect.fromLTRB(74, 158, 225, 202), 0);
    scene.fillRect(const Rect.fromLTRB(225, 158, 250, 198), 0);
  }
  if (lowerBarrier) {
    scene.fillRect(const Rect.fromLTRB(74, 207, 406, 214), 0);
  }
  return (scene, ocr);
}

void _expectContains(Rect outer, Rect inner) {
  expect(outer.left, lessThanOrEqualTo(inner.left));
  expect(outer.top, lessThanOrEqualTo(inner.top));
  expect(outer.right, greaterThanOrEqualTo(inner.right));
  expect(outer.bottom, greaterThanOrEqualTo(inner.bottom));
}

ExpandLimitResult _probe(
  _Scene scene,
  Rect ocr, {
  List<Rect> otherOcr = const <Rect>[],
  ExpandLimitConfig config = const ExpandLimitConfig(),
}) => computeExpandLimit(
  pixels: scene.pixels,
  clusterBoundsNorm: scene.norm(ocr),
  otherOcrBoundsNorm: otherOcr.map(scene.norm).toList(),
  config: config,
);

TranslationClusterExpandCandidates _probeCandidates(
  _Scene scene,
  Rect ocr, {
  List<Rect> otherOcr = const <Rect>[],
  ExpandLimitConfig config = const ExpandLimitConfig(),
}) => computeExpandLimitCandidates(
  pixels: scene.pixels,
  clusterBoundsNorm: scene.norm(ocr),
  otherOcrBoundsNorm: otherOcr.map(scene.norm).toList(),
  config: config,
);

void main() {
  group('translation bubble expansion limit', () {
    test('ellipse verifies the whole rectangle including its corners', () {
      final scene = _Scene(480, 360);
      scene.ellipse(const Rect.fromLTRB(90, 55, 390, 305), 0, thickness: 2);
      final ocr = const Rect.fromLTRB(205, 145, 275, 215);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.expanded);
      expect(
        result.directionStops.values,
        contains(DirectionStopReason.imageBoundary),
      );
      expect(result.limitRectNorm.left * scene.width, greaterThan(90));
      expect(result.limitRectNorm.right * scene.width, lessThan(390));
      expect(result.limitRectNorm.top * scene.height, greaterThan(55));
      expect(result.limitRectNorm.bottom * scene.height, lessThan(305));
    });

    test('min-pooling retains a one-pixel outline after grid reduction', () {
      final scene = _Scene(1800, 1300);
      scene.rectangle(const Rect.fromLTRB(420, 250, 1380, 1050), 0);
      final ocr = const Rect.fromLTRB(700, 520, 1100, 780);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.expanded);
      expect(
        result.directionStops.values,
        everyElement(DirectionStopReason.imageBoundary),
      );
      expect(result.limitRectNorm.left * scene.width, greaterThan(420));
      expect(result.limitRectNorm.right * scene.width, lessThan(1380));
      expect(result.limitRectNorm.top * scene.height, greaterThan(250));
      expect(result.limitRectNorm.bottom * scene.height, lessThan(1050));
    });

    test('rounded anti-aliased outline remains safely inside the border', () {
      final scene = _Scene(500, 360);
      const box = Rect.fromLTRB(70, 50, 430, 310);
      scene.roundedOutline(box, 35);
      final ocr = const Rect.fromLTRB(190, 135, 310, 225);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.expanded);
      expect(result.limitRectNorm.left * scene.width, greaterThan(box.left));
      expect(result.limitRectNorm.right * scene.width, lessThan(box.right));
      expect(result.limitRectNorm.top * scene.height, greaterThan(box.top));
      expect(result.limitRectNorm.bottom * scene.height, lessThan(box.bottom));
    });

    test('a nearby panel rule is treated as a hard image boundary', () {
      final scene = _Scene(420, 300);
      scene.rectangle(const Rect.fromLTRB(60, 45, 360, 255), 0, thickness: 2);
      for (var y = 0; y < scene.height; y++) {
        scene.set(370, y, 0);
      }
      final ocr = const Rect.fromLTRB(175, 125, 245, 175);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.expanded);
      expect(result.limitRectNorm.right * scene.width, lessThan(370));
    });

    test('open direction remains fixed while confirmed sides may expand', () {
      final scene = _Scene(480, 360);
      const bubble = Rect.fromLTRB(70, 55, 410, 305);
      scene.rectangle(bubble, 0, thickness: 2);
      for (var y = 140; y <= 220; y++) {
        for (var x = 68; x <= 73; x++) {
          scene.set(x, y, 255);
        }
      }
      final ocr = const Rect.fromLTRB(210, 145, 275, 215);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(
        result.directionStops['left'],
        isNot(DirectionStopReason.imageBoundary),
      );
      expect(result.limitRectNorm.left, scene.norm(ocr).left);
      expect(result.status, ExpandLimitStatus.expanded);

      final corners = _Scene(300, 240);
      for (var x = 20; x < 280; x++) {
        corners.set(x, 55, 0);
        corners.set(x, 185, 0);
      }
      corners.set(107, 70, 0);
      const smallOcr = Rect.fromLTRB(105, 95, 195, 145);
      final cornerResult = _probe(corners, smallOcr);
      _expectContains(cornerResult.limitRectNorm, corners.norm(smallOcr));
      expect(
        cornerResult.directionStops['top'],
        DirectionStopReason.imageBoundary,
      );
      expect(
        cornerResult.directionStops['bottom'],
        DirectionStopReason.imageBoundary,
      );
      expect(cornerResult.limitRectNorm.top * corners.height, greaterThan(70));
      expect(
        cornerResult.limitRectNorm.bottom,
        greaterThan(corners.norm(smallOcr).bottom),
      );
      for (final side in ['left', 'right']) {
        expect(
          cornerResult.directionStops[side],
          isNot(DirectionStopReason.imageBoundary),
        );
        expect(
          _rectEdge(cornerResult.limitRectNorm, side),
          _rectEdge(corners.norm(smallOcr), side),
        );
      }
    });

    test('other OCR blocks space but is not boundary evidence', () {
      final scene = _Scene(440, 320);
      scene.rectangle(const Rect.fromLTRB(55, 40, 385, 280), 0, thickness: 2);
      final ocr = const Rect.fromLTRB(150, 125, 220, 185);
      final neighbor = const Rect.fromLTRB(240, 132, 275, 178);
      final result = _probe(scene, ocr, otherOcr: [neighbor]);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.expanded);
      expect(
        result.directionStops['right'],
        DirectionStopReason.otherOcrBlocked,
      );
      expect(result.limitRectNorm.right, scene.norm(ocr).right);
    });

    test('adjacent bubbles retain their separating outline', () {
      final scene = _Scene(500, 320);
      const leftBubble = Rect.fromLTRB(25, 35, 240, 285);
      const rightBubble = Rect.fromLTRB(260, 35, 475, 285);
      scene.rectangle(leftBubble, 0, thickness: 2);
      scene.rectangle(rightBubble, 0, thickness: 2);
      for (var y = 0; y < scene.height; y++) {
        scene.set(250, y, 0);
        scene.set(251, y, 0);
      }
      const leftOcr = Rect.fromLTRB(95, 125, 165, 190);
      const rightOcr = Rect.fromLTRB(335, 125, 405, 190);
      final leftResult = _probe(scene, leftOcr, otherOcr: [rightOcr]);
      final rightResult = _probe(scene, rightOcr, otherOcr: [leftOcr]);

      expect(leftResult.status, ExpandLimitStatus.expanded);
      expect(rightResult.status, ExpandLimitStatus.expanded);
      _expectContains(leftResult.limitRectNorm, scene.norm(leftOcr));
      _expectContains(rightResult.limitRectNorm, scene.norm(rightOcr));
      expect(leftResult.limitRectNorm.right * scene.width, lessThan(240));
      expect(rightResult.limitRectNorm.left * scene.width, greaterThan(260));
      expect(
        leftResult.directionStops['right'],
        DirectionStopReason.imageBoundary,
      );
      expect(
        rightResult.directionStops['left'],
        DirectionStopReason.imageBoundary,
      );
    });

    test('halftone inside the OCR bounds is rejected as unstable', () {
      final scene = _Scene(300, 240);
      const ocr = Rect.fromLTRB(120, 90, 180, 150);
      for (var y = 90; y < 150; y++) {
        for (var x = 120; x < 180; x++) {
          if ((x + y).isEven) scene.set(x, y, 0);
        }
      }
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.noExpansion);
      expect(result.reason, ExpandLimitReason.backgroundUnstable);
      expect(result.limitRectNorm, scene.norm(ocr));
    });

    test('dark page with light lettering does not infer a bubble boundary', () {
      final scene = _Scene(320, 240, background: 0);
      const ocr = Rect.fromLTRB(130, 95, 190, 145);
      for (var y = 105; y < 135; y++) {
        for (var x = 145; x < 175; x++) {
          scene.set(x, y, 255);
        }
      }
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.noExpansion);
      expect(result.limitRectNorm, scene.norm(ocr));
    });

    test('white bubble accepts dense bold dark lettering as ink', () {
      final scene = _Scene(520, 380);
      scene.rectangle(const Rect.fromLTRB(60, 40, 460, 340), 0, thickness: 2);
      const ocr = Rect.fromLTRB(185, 135, 315, 225);
      for (final left in <double>[188, 230, 272]) {
        scene.fillRect(Rect.fromLTRB(left, 138, left + 10, 222), 0);
        scene.fillRect(Rect.fromLTRB(left + 30, 138, left + 40, 222), 0);
        scene.fillRect(Rect.fromLTRB(left, 172, left + 40, 182), 0);
      }
      final result = _probe(scene, ocr);

      expect(result.status, ExpandLimitStatus.expanded);
      expect(result.reason, ExpandLimitReason.ok);
      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.limitRectNorm.top * scene.height, greaterThan(40));
    });

    test(
      'black page with white lettering and bright nearby marks stays unstable',
      () {
        final scene = _Scene(400, 280, background: 0);
        const ocr = Rect.fromLTRB(130, 95, 270, 185);
        for (final left in <double>[130, 178, 226]) {
          scene.fillRect(Rect.fromLTRB(left, 95, left + 10, 185), 255);
          scene.fillRect(Rect.fromLTRB(left + 32, 95, left + 42, 185), 255);
          scene.fillRect(Rect.fromLTRB(left, 135, left + 42, 145), 255);
        }
        for (final (x, y) in [
          (200, 93),
          (128, 138),
          (271, 138),
          (128, 93),
          (271, 93),
          (128, 186),
        ]) {
          scene.fillRect(
            Rect.fromLTRB(
              (x - 6).toDouble(),
              (y - 6).toDouble(),
              (x + 6).toDouble(),
              (y + 6).toDouble(),
            ),
            255,
          );
        }
        final result = _probe(scene, ocr);

        expect(result.status, ExpandLimitStatus.noExpansion);
        expect(result.reason, ExpandLimitReason.backgroundUnstable);
        expect(result.limitRectNorm, scene.norm(ocr));
      },
    );

    test('halftone, gradient, and shadow backgrounds stay unstable', () {
      const ocr = Rect.fromLTRB(120, 90, 180, 150);
      final scenes = <_Scene>[
        _Scene(300, 240)..rectangle(const Rect.fromLTRB(40, 30, 260, 210), 0),
        _Scene(300, 240)..rectangle(const Rect.fromLTRB(40, 30, 260, 210), 0),
        _Scene(300, 240)..rectangle(const Rect.fromLTRB(40, 30, 260, 210), 0),
      ];
      final halftone = scenes[0];
      final gradient = scenes[1];
      final shadow = scenes[2];
      for (var y = 90; y < 150; y++) {
        for (var x = 120; x < 180; x++) {
          halftone.set(x, y, (x + y).isEven ? 0 : 255);
          gradient.set(x, y, 160 + (x - 120) * 95 ~/ 60);
          shadow.set(x, y, x < 148 ? 80 + (x - 120) * 3 : 255);
        }
      }
      for (final scene in scenes) {
        for (final left in <double>[125, 145, 165]) {
          scene.fillRect(Rect.fromLTRB(left, 112, left + 5, 138), 0);
          scene.fillRect(Rect.fromLTRB(left - 4, 122, left + 9, 127), 0);
        }
      }

      for (final scene in scenes) {
        final result = _probe(scene, ocr);
        expect(result.status, ExpandLimitStatus.noExpansion);
        expect(result.reason, ExpandLimitReason.backgroundUnstable);
        expect(result.limitRectNorm, scene.norm(ocr));
      }
    });

    test('invalid release configuration falls back before probing pixels', () {
      final scene = _Scene(180, 140);
      scene.rectangle(const Rect.fromLTRB(30, 20, 150, 120), 0);
      const ocr = Rect.fromLTRB(70, 50, 110, 90);
      final bounds = scene.norm(ocr);
      final configs = [
        const ExpandLimitConfig(maxExpandRatio: double.nan),
        const ExpandLimitConfig(
          brightBackgroundMinGray: 159,
          darkTextMaxGray: 128,
        ),
      ];

      for (final config in configs) {
        expect(config.isValid, isFalse);
        final result = _probe(scene, ocr, config: config);
        expect(result.limitRectNorm, bounds);
        expect(result.status, ExpandLimitStatus.noExpansion);
        expect(result.reason, ExpandLimitReason.invalidConfiguration);
        expect(
          result.directionStops.values,
          everyElement(DirectionStopReason.notEvaluated),
        );
      }
    });

    test('unbounded white page does not expand without edge evidence', () {
      final scene = _Scene(360, 260);
      const ocr = Rect.fromLTRB(145, 100, 215, 160);
      final result = _probe(scene, ocr);

      _expectContains(result.limitRectNorm, scene.norm(ocr));
      expect(result.status, ExpandLimitStatus.noExpansion);
      expect(result.reason, ExpandLimitReason.noRoom);
      expect(result.limitRectNorm, scene.norm(ocr));
    });

    test(
      'missing pixels, malformed dimensions, invalid bounds and config fall back',
      () {
        final scene = _Scene(180, 140);
        const ocr = Rect.fromLTRB(70, 50, 110, 90);
        final bounds = scene.norm(ocr);
        final missing = computeExpandLimit(
          pixels: PixelBuffer(width: 0, height: 0, rawRgba: Uint8List(0)),
          clusterBoundsNorm: bounds,
          otherOcrBoundsNorm: const [],
        );
        final malformed = computeExpandLimit(
          pixels: PixelBuffer(width: 180, height: 140, rawRgba: Uint8List(3)),
          clusterBoundsNorm: bounds,
          otherOcrBoundsNorm: const [],
        );
        final illegalBounds = computeExpandLimit(
          pixels: scene.pixels,
          clusterBoundsNorm: const Rect.fromLTRB(-0.1, 0.2, 0.5, 0.6),
          otherOcrBoundsNorm: const [],
        );
        final invalidConfig = computeExpandLimit(
          pixels: scene.pixels,
          clusterBoundsNorm: bounds,
          otherOcrBoundsNorm: const [],
          config: const ExpandLimitConfig(stripInkTolerance: 0.3),
        );
        for (final result in [missing, malformed, invalidConfig]) {
          _expectContains(result.limitRectNorm, bounds);
          expect(result.status, ExpandLimitStatus.noExpansion);
          expect(result.limitRectNorm, bounds);
        }
        expect(
          illegalBounds.limitRectNorm,
          const Rect.fromLTRB(-0.1, 0.2, 0.5, 0.6),
        );
        expect(illegalBounds.status, ExpandLimitStatus.noExpansion);
        expect(missing.reason, ExpandLimitReason.pixelsUnavailable);
        expect(malformed.reason, ExpandLimitReason.pixelsUnavailable);
        expect(invalidConfig.reason, ExpandLimitReason.invalidConfiguration);
        expect(illegalBounds.reason, ExpandLimitReason.coordMappingFailed);
      },
    );

    test('pixel-space V seeds stay centered and fit inside an ellipse', () {
      final scene = _Scene(480, 700);
      const bubble = Rect.fromLTRB(110, 90, 370, 610);
      scene.ellipse(bubble, 0, thickness: 2);
      const ocr = Rect.fromLTRB(139, 315, 341, 385);
      const config = ExpandLimitConfig();
      final candidates = _probeCandidates(scene, ocr, config: config);

      expect(candidates.vertical, hasLength(3));
      final horizontalBackground = candidates.horizontal.backgroundDiagnostics!;
      expect(horizontalBackground.branch, ExpandLimitBackgroundBranch.normal);
      expect(horizontalBackground.valid, 8);
      expect(horizontalBackground.sampled, 8);
      expect(horizontalBackground.normalSurrounding!.probes, hasLength(8));
      final horizontal = candidates.horizontal.toLegacyResult();
      final horizontalHeight = horizontal.limitRectNorm.height * scene.height;
      final expectedRatios = [0.70, 0.50, 0.35];
      for (var i = 0; i < candidates.vertical.length; i++) {
        final vertical = candidates.vertical[i];
        expect(
          vertical.result.backgroundDiagnostics,
          same(horizontalBackground),
        );
        final seed = vertical.seedRectNorm;
        final seedWidth = seed.width * scene.width;
        final seedHeight = seed.height * scene.height;
        expect(seedWidth, closeTo(ocr.width * expectedRatios[i], 1));
        expect(seedHeight, closeTo(ocr.height, 1e-6));
        expect(seed.center.dx, closeTo(scene.norm(ocr).center.dx, 1e-6));
        expect(
          vertical.result.directionStops['left'],
          DirectionStopReason.notEvaluated,
        );
        expect(
          vertical.result.directionStops['right'],
          DirectionStopReason.notEvaluated,
        );

        final expanded = vertical.result.candidateRectNorm;
        if (expanded == null) continue;
        expect(expanded.left, seed.left);
        expect(expanded.right, seed.right);
        _expectContains(expanded, seed);
        final expandedPixels = Rect.fromLTRB(
          expanded.left * scene.width,
          expanded.top * scene.height,
          expanded.right * scene.width,
          expanded.bottom * scene.height,
        );
        for (final corner in [
          Offset(expandedPixels.left, expandedPixels.top),
          Offset(expandedPixels.right, expandedPixels.top),
          Offset(expandedPixels.left, expandedPixels.bottom),
          Offset(expandedPixels.right, expandedPixels.bottom),
        ]) {
          final dx = (corner.dx - bubble.center.dx) / (bubble.width / 2);
          final dy = (corner.dy - bubble.center.dy) / (bubble.height / 2);
          expect(dx * dx + dy * dy, lessThan(1));
        }
      }
      final widestVerticalHeight =
          candidates.vertical.first.result.candidateRectNorm!.height *
          scene.height;
      expect(widestVerticalHeight, greaterThan(horizontalHeight * 1.15));
    });

    test('V failure keeps a null expansion instead of returning its seed', () {
      final scene = _Scene(420, 300);
      const ocr = Rect.fromLTRB(135, 125, 285, 165);
      final candidates = _probeCandidates(scene, ocr);

      expect(candidates.vertical, isNotEmpty);
      for (final candidate in candidates.vertical) {
        expect(candidate.result.status, ExpandLimitStatus.noExpansion);
        expect(candidate.result.candidateRectNorm, isNull);
        expect(candidate.result.reason, isNot(ExpandLimitReason.ok));
        expect(candidate.seedRectNorm.width, lessThan(scene.norm(ocr).width));
      }
    });

    test(
      'V corridor fallback recovers only vertical candidates and stops inside the ellipse',
      () {
        final (scene, ocr) = _brightSurroundingFixture();
        const enabled = ExpandLimitConfig();
        const disabled = ExpandLimitConfig(
          enableVerticalCorridorBackgroundFallback: false,
        );
        final baseline = _probeCandidates(scene, ocr, config: disabled);
        final recovered = _probeCandidates(scene, ocr, config: enabled);

        expect(
          baseline.horizontal.reason,
          ExpandLimitReason.backgroundUnstable,
        );
        final baselineBackground = baseline.horizontal.backgroundDiagnostics!;
        expect(
          baselineBackground.failureStage,
          ExpandLimitBackgroundFailureStage.brightSurrounding,
        );
        expect(
          baselineBackground.brightSurrounding!.valid /
              baselineBackground.brightSurrounding!.sampled,
          lessThan(enabled.minBrightBackgroundSurroundingShare),
        );
        expect(recovered.horizontal.reason, baseline.horizontal.reason);
        expect(
          recovered.horizontal.directionStops,
          baseline.horizontal.directionStops,
        );
        expect(
          recovered.horizontal.candidateRectNorm,
          baseline.horizontal.candidateRectNorm,
        );
        expect(baseline.vertical, hasLength(3));
        expect(recovered.vertical, hasLength(3));

        for (var index = 0; index < recovered.vertical.length; index++) {
          final before = baseline.vertical[index].result;
          final after = recovered.vertical[index].result;
          final corridor = after.verticalCorridorDiagnostics!;
          expect(before.reason, ExpandLimitReason.backgroundUnstable);
          expect(corridor.passed, isTrue);
          expect(corridor.upper.valid, greaterThanOrEqualTo(1));
          expect(corridor.lower.valid, greaterThanOrEqualTo(1));
          expect(corridor.combined.sampled, greaterThanOrEqualTo(4));
          expect(
            corridor.combined.valid / corridor.combined.sampled,
            greaterThanOrEqualTo(enabled.minBrightBackgroundSurroundingShare),
          );
          expect(
            after.candidateRectNorm,
            isNotNull,
            reason:
                'V${baseline.vertical[index].widthRatios} reason=${after.reason} '
                'stops=${after.directionStops} safeFailed=${after.newAreaSafeFailed} '
                'retractions=${after.newAreaSafetyRetractions}',
          );
          expect(
            after.directionStops['top'],
            DirectionStopReason.imageBoundary,
          );
          expect(
            after.directionStops['bottom'],
            DirectionStopReason.imageBoundary,
          );
          expect(
            after.directionStops['left'],
            DirectionStopReason.notEvaluated,
          );
          expect(
            after.directionStops['right'],
            DirectionStopReason.notEvaluated,
          );
          expect(
            after.candidateRectNorm!.left,
            baseline.vertical[index].seedRectNorm.left,
          );
          expect(
            after.candidateRectNorm!.right,
            baseline.vertical[index].seedRectNorm.right,
          );
          expect(after.candidateRectNorm!.top * scene.height, greaterThan(50));
          expect(after.candidateRectNorm!.bottom * scene.height, lessThan(310));
          final expanded = after.candidateRectNorm!;
          for (final corner in [
            Offset(expanded.left * scene.width, expanded.top * scene.height),
            Offset(expanded.right * scene.width, expanded.top * scene.height),
            Offset(expanded.left * scene.width, expanded.bottom * scene.height),
            Offset(
              expanded.right * scene.width,
              expanded.bottom * scene.height,
            ),
          ]) {
            final dx = (corner.dx - 240) / 170;
            final dy = (corner.dy - 180) / 130;
            expect(dx * dx + dy * dy, lessThan(1));
          }
        }
      },
    );

    test('V corridor deduplicates narrow seed probes and reports coverage', () {
      final (scene, ocr) = _brightSurroundingFixture();
      const config = ExpandLimitConfig(
        verticalSeedWidthRatios: <double>[0.003, 0.006, 0.009],
        minVerticalSeedWidthImageRatio: 0.001,
        minVerticalSeedWidthFallbackPx: 1,
      );
      final candidates = _probeCandidates(scene, ocr, config: config);
      final narrowest = candidates.vertical.first.result;
      final corridor = narrowest.verticalCorridorDiagnostics!;
      final covered = <(int, int)>{};

      expect(corridor.uniqueProbeCount, lessThan(8));
      expect(
        corridor.probes.map((probe) => (probe.gridX, probe.gridY)).toSet(),
        hasLength(corridor.uniqueProbeCount),
      );
      expect(corridor.sampled, lessThanOrEqualTo(corridor.uniqueProbeCount));
      expect(
        corridor.combined.independentSampled,
        lessThanOrEqualTo(corridor.sampled),
      );
      for (final probe in corridor.probes) {
        for (var y = probe.gridTop; y < probe.gridBottomExclusive; y++) {
          for (var x = probe.gridLeft; x < probe.gridRightExclusive; x++) {
            covered.add((x, y));
          }
        }
      }
      expect(corridor.coveredGridCellCount, covered.length);
      expect(corridor.passed, isFalse);
      expect(narrowest.candidateRectNorm, isNull);
    });

    test('V corridor rejects when its lower side has no valid evidence', () {
      final (scene, ocr) = _brightSurroundingFixture(lowerBarrier: true);
      final candidates = _probeCandidates(scene, ocr);
      final result = candidates.vertical.first.result;
      final corridor = result.verticalCorridorDiagnostics!;

      expect(corridor.upper.valid, greaterThan(0));
      expect(corridor.lower.sampled, greaterThan(0));
      expect(corridor.lower.valid, 0);
      expect(corridor.passed, isFalse);
      expect(result.reason, ExpandLimitReason.backgroundUnstable);
      expect(result.candidateRectNorm, isNull);
      expect(result.directionStops['top'], DirectionStopReason.notEvaluated);
      expect(result.directionStops['bottom'], DirectionStopReason.notEvaluated);
    });

    test('V corridor does not bypass bright-mode rejection', () {
      final (scene, ocr) = _brightSurroundingFixture(mixedBrightModes: true);
      const config = ExpandLimitConfig(minBackgroundModePurity: 1.0);
      final candidates = _probeCandidates(scene, ocr, config: config);

      expect(
        candidates.horizontal.backgroundDiagnostics!.failureStage,
        ExpandLimitBackgroundFailureStage.brightMode,
      );
      for (final candidate in candidates.vertical) {
        expect(
          candidate.result.backgroundDiagnostics!.failureStage,
          ExpandLimitBackgroundFailureStage.brightMode,
        );
        expect(candidate.result.verticalCorridorDiagnostics, isNull);
        expect(candidate.result.candidateRectNorm, isNull);
      }
    });

    test('disabled V corridor fallback preserves the D1 candidate results', () {
      final (scene, ocr) = _brightSurroundingFixture();
      final candidates = _probeCandidates(
        scene,
        ocr,
        config: const ExpandLimitConfig(
          enableVerticalCorridorBackgroundFallback: false,
        ),
      );

      expect(
        candidates.horizontal.reason,
        ExpandLimitReason.backgroundUnstable,
      );
      for (final candidate in candidates.vertical) {
        expect(candidate.result.reason, ExpandLimitReason.backgroundUnstable);
        expect(candidate.result.candidateRectNorm, isNull);
        expect(candidate.result.verticalCorridorDiagnostics, isNull);
        expect(candidate.result.newAreaSafeFailed, isFalse);
        expect(candidate.result.newAreaSafetyRetractions, 0);
      }
    });

    test(
      'shared and independent grids agree on a high-contrast curved border',
      () {
        final scene = _Scene(1600, 1000);
        const ocr = Rect.fromLTRB(680, 450, 920, 490);
        for (var x = 660; x <= 940; x++) {
          final offset = (x - 800) / 140;
          final y = 390 + (offset * offset * 8).round();
          scene.set(x, y, 0);
        }
        final cluster = scene.norm(ocr);
        final seed = Rect.fromLTRB(
          cluster.center.dx - cluster.width * 0.35 / 2,
          cluster.top,
          cluster.center.dx + cluster.width * 0.35 / 2,
          cluster.bottom,
        );
        final shared = computeExpandLimitForSeed(
          pixels: scene.pixels,
          clusterBoundsNorm: cluster,
          seedRectNorm: seed,
          otherOcrBoundsNorm: const [],
        );
        final independent = computeExpandLimitForSeed(
          pixels: scene.pixels,
          clusterBoundsNorm: cluster,
          seedRectNorm: seed,
          otherOcrBoundsNorm: const [],
          shareClusterGrid: false,
        );

        expect(shared.candidateRectNorm, isNotNull);
        expect(independent.candidateRectNorm, isNotNull);
        expect(shared.directionStops['top'], DirectionStopReason.imageBoundary);
        expect(
          independent.directionStops['top'],
          DirectionStopReason.imageBoundary,
        );
        expect(
          shared.directionDiagnostics['top']!.hardObstacleCells,
          greaterThan(0),
        );
        expect(
          independent.directionDiagnostics['top']!.hardObstacleCells,
          greaterThan(0),
        );
        expect(shared.newAreaSafeFailed, independent.newAreaSafeFailed);
        expect(
          (shared.candidateRectNorm!.top - independent.candidateRectNorm!.top)
                  .abs() *
              scene.height,
          lessThan(20),
        );
      },
    );

    test(
      'new-area safety records isolated hard cells and retracts V bounds',
      () {
        final scene = _Scene(2000, 1000);
        const ocr = Rect.fromLTRB(850, 470, 1150, 530);
        for (var x = 940; x <= 1060; x++) {
          scene.set(x, 400, 0);
        }
        scene.set(1000, 445, 0);
        final cluster = scene.norm(ocr);
        final seed = Rect.fromLTRB(
          cluster.center.dx - cluster.width * 0.35 / 2,
          cluster.top,
          cluster.center.dx + cluster.width * 0.35 / 2,
          cluster.bottom,
        );
        final result = computeExpandLimitForSeed(
          pixels: scene.pixels,
          clusterBoundsNorm: cluster,
          seedRectNorm: seed,
          otherOcrBoundsNorm: const [],
        );

        expect(result.candidateRectNorm, isNotNull);
        expect(result.directionStops['top'], DirectionStopReason.imageBoundary);
        expect(
          result.directionDiagnostics['top']!.hardObstacleCells,
          greaterThan(0),
        );
        expect(result.newAreaSafeFailed, isTrue);
        expect(result.newAreaSafetyRetractions, greaterThan(0));
        expect(
          result.safetyFailures,
          contains(
            isA<ExpandLimitSafetyFailureContext>().having(
              (failure) => failure.reason,
              'reason',
              ExpandLimitSafetyFailureReason.hardObstacle,
            ),
          ),
        );
      },
    );

    test('fine low-contrast border exposes shared-grid mean dilution', () {
      final scene = _Scene(1600, 1000);
      const ocr = Rect.fromLTRB(680, 450, 920, 490);
      for (var x = 660; x <= 940; x++) {
        final offset = (x - 800) / 140;
        final y = 390 + (offset * offset * 8).round();
        scene.set(x, y, 205);
      }
      final cluster = scene.norm(ocr);
      final seed = Rect.fromLTRB(
        cluster.center.dx - cluster.width * 0.35 / 2,
        cluster.top,
        cluster.center.dx + cluster.width * 0.35 / 2,
        cluster.bottom,
      );
      final shared = computeExpandLimitForSeed(
        pixels: scene.pixels,
        clusterBoundsNorm: cluster,
        seedRectNorm: seed,
        otherOcrBoundsNorm: const [],
      );
      final independent = computeExpandLimitForSeed(
        pixels: scene.pixels,
        clusterBoundsNorm: cluster,
        seedRectNorm: seed,
        otherOcrBoundsNorm: const [],
        shareClusterGrid: false,
      );

      expect(
        205,
        greaterThan(255 - const ExpandLimitConfig().hardObstacleContrast),
      );
      expect(205, lessThan(255 - const ExpandLimitConfig().bgTolerance));
      expect(shared.candidateRectNorm, isNull);
      expect(independent.candidateRectNorm, isNotNull);
      expect(shared.newAreaSafeFailed, isFalse);
      expect(independent.newAreaSafeFailed, isFalse);
      expect(shared.directionStops['top'], DirectionStopReason.maxLimit);
      expect(
        independent.directionStops['top'],
        DirectionStopReason.imageBoundary,
      );
      expect(
        independent.candidateRectNorm!.top * scene.height,
        greaterThan(390),
      );
    });

    test('alwaysContainOcr retains the legacy H result and full V seed', () {
      final scene = _Scene(480, 360);
      scene.rectangle(const Rect.fromLTRB(70, 55, 410, 305), 0, thickness: 2);
      const ocr = Rect.fromLTRB(190, 145, 300, 205);
      const config = ExpandLimitConfig(
        verticalSeedPolicy: SeedPolicy.alwaysContainOcr,
      );
      final expected = _probe(scene, ocr, config: config);
      final candidates = _probeCandidates(scene, ocr, config: config);

      expect(
        candidates.horizontal.toLegacyResult().limitRectNorm,
        expected.limitRectNorm,
      );
      expect(
        candidates.horizontal.toLegacyResult().directionStops,
        expected.directionStops,
      );
      expect(candidates.vertical, hasLength(1));
      expect(candidates.vertical.single.seedRectNorm, scene.norm(ocr));
    });
  });
}

double _rectEdge(Rect rect, String direction) => switch (direction) {
  'left' => rect.left,
  'right' => rect.right,
  'top' => rect.top,
  _ => rect.bottom,
};
