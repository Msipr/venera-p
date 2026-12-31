import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/reader/margin_profile.dart';

Uint8List _createRgbaPage(
  int width,
  int height, {
  int r = 255,
  int g = 255,
  int b = 255,
  int a = 255,
}) {
  final Uint8List rgba = Uint8List(width * height * 4);
  for (int i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = a;
  }
  return rgba;
}

void _setPixel(
  Uint8List rgba,
  int width,
  int height,
  int x,
  int y,
  int r,
  int g,
  int b, [
  int a = 255,
]) {
  if (x < 0 || x >= width || y < 0 || y >= height) {
    return;
  }
  final int offset = (y * width + x) * 4;
  rgba[offset] = r;
  rgba[offset + 1] = g;
  rgba[offset + 2] = b;
  rgba[offset + 3] = a;
}

void _fillRect(
  Uint8List rgba,
  int width,
  int height,
  int x0,
  int y0,
  int x1,
  int y1, {
  int r = 20,
  int g = 20,
  int b = 20,
}) {
  final int startX = x0 < 0 ? 0 : x0;
  final int endX = x1 > width ? width : x1;
  final int startY = y0 < 0 ? 0 : y0;
  final int endY = y1 > height ? height : y1;
  for (int y = startY; y < endY; y++) {
    for (int x = startX; x < endX; x++) {
      _setPixel(rgba, width, height, x, y, r, g, b);
    }
  }
}

/// Draws a framed manga panel covering `[left, right]` horizontally and `[top, bottom]` vertically,
/// including crisp horizontal/vertical strokes inside so active gradient columns and active rows
/// resemble real comic ink content rather than an empty rectangle.
void _drawFramedComicContent(
  Uint8List rgba,
  int width,
  int height, {
  required int left,
  required int right,
  required int top,
  required int bottom,
  int stroke = 3,
}) {
  // Outer rectangular box (inclusive bounds [left..right], [top..bottom]).
  _fillRect(rgba, width, height, left, top, right + 1, top + stroke);
  _fillRect(rgba, width, height, left, bottom - stroke + 1, right + 1, bottom + 1);
  _fillRect(rgba, width, height, left, top, left + stroke, bottom + 1);
  _fillRect(rgba, width, height, right - stroke + 1, top, right + 1, bottom + 1);

  // Inner speed-lines / dialogue stroke blocks spaced vertically across panel height.
  final int innerLeft = left + stroke + 6;
  final int innerRight = right - stroke - 6;
  if (innerRight > innerLeft) {
    for (int y = top + stroke + 6; y < bottom - stroke - 4; y += 12) {
      for (int x = innerLeft; x <= innerRight; x += 9) {
        _fillRect(rgba, width, height, x, y, x + 4, y + 6, r: 30, g: 30, b: 30);
      }
    }
  }
}

void _drawSmoothHorizontalShadowRamp(
  Uint8List rgba,
  int width,
  int height, {
  required int xStart,
  required int xEndExclusive,
  required int startLuma,
  required int endLuma,
}) {
  final int span = xEndExclusive - xStart;
  if (span <= 0) {
    return;
  }
  for (int y = 0; y < height; y++) {
    for (int x = xStart; x < xEndExclusive; x++) {
      final double t = span == 1 ? 1.0 : (x - xStart) / (span - 1);
      final int v = (startLuma + (endLuma - startLuma) * t).round().clamp(0, 255);
      _setPixel(rgba, width, height, x, y, v, v, v);
    }
  }
}

void main() {
  group('MarginProfileAnalyzer Stage A synthetic tests', () {
    test('1. pure white page with clearly asymmetric margins enables right padding', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h, r: 255, g: 255, b: 255);
      // Left margin = 36 cols (0.15), right margin = 239 - 227 = 12 cols (0.05).
      _drawFramedComicContent(rgba, w, h, left: 36, right: 227, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, closeTo(0.15, 0.005));
      expect(profile.mR, closeTo(0.05, 0.005));
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, closeTo(0.10, 0.005));
      expect(profile.mL + profile.padLeft, closeTo(profile.mR + profile.padRight, 1e-6));
      expect(profile.confidence, inInclusiveRange(0.5, 1.0));
    });

    test('2. off-white paper (245, 243, 238) estimates 0xFFF5F3EE and pads smaller side', () {
      const int w = 250;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h, r: 245, g: 243, b: 238);
      // Left margin = 10 cols (0.04), right margin = 249 - 214 = 35 cols (0.14).
      _drawFramedComicContent(rgba, w, h, left: 10, right: 214, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFF5F3EE);
      expect(profile.mL, closeTo(0.04, 0.005));
      expect(profile.mR, closeTo(0.14, 0.005));
      expect(profile.padLeft, closeTo(0.10, 0.005));
      expect(profile.padRight, 0.0);
    });

    test('3. nearly balanced margins within deadzone returns alreadyAligned', () {
      const int w = 200;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Left margin = 16 cols (0.08), right margin = 199 - 181 = 18 cols (0.09). Diff = 0.01 <= 0.015.
      _drawFramedComicContent(rgba, w, h, left: 16, right: 181, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.alreadyAligned);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
    });

    test('4. binding side without paper margin and outer white margin pads binding side safely', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Content flush on left binding edge (col 0), right margin = 239 - 215 = 24 cols (0.10).
      _drawFramedComicContent(rgba, w, h, left: 0, right: 215, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.left,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, lessThan(MarginProfileAnalyzer.flushThreshold));
      expect(profile.mR, closeTo(0.10, 0.005));
      expect(profile.padLeft, closeTo(0.10, 0.005));
      expect(profile.padRight, 0.0);
    });

    test('5. non-binding side bleed flush to edge returns bleedRisk conservatively', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Binding is left (margin = 24 cols = 0.10), right non-binding side bleeds to edge (239).
      _drawFramedComicContent(rgba, w, h, left: 24, right: 239, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.left,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.bleedRisk);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
      expect(profile.rightEdgeInkRatio, greaterThan(0.5));
    });

    test('6. bindingSide none with one side flush and opposite clear margin returns bleedRisk', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      _drawFramedComicContent(rgba, w, h, left: 0, right: 215, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.none,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.bleedRisk);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
    });

    test('7. wide smooth grayscale binding shadow does not trigger false content start', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Smooth shadow ramp from luma 120 -> 255 over cols 0..35 (15% of width),
      // clean paper 36..47, framed comic content 48..215 (mL=0.20, mR=0.10).
      _drawSmoothHorizontalShadowRamp(
        rgba,
        w,
        h,
        xStart: 0,
        xEndExclusive: 36,
        startLuma: 120,
        endLuma: 255,
      );
      _drawFramedComicContent(rgba, w, h, left: 48, right: 215, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.left,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, closeTo(0.20, 0.008));
      expect(profile.mR, closeTo(0.10, 0.008));
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, closeTo(0.10, 0.01));
    });

    test('8. vertical panel border directly inside binding shadow pins content bound on border', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Smooth shadow on left [0..29] ramping 115 -> 240, immediately touching crisp frame at col 30.
      // Content spans [30..227]: mL = 30/240 = 0.125, mR = 12/240 = 0.05 -> padRight ~ 0.075.
      _drawSmoothHorizontalShadowRamp(
        rgba,
        w,
        h,
        xStart: 0,
        xEndExclusive: 30,
        startLuma: 115,
        endLuma: 240,
      );
      _drawFramedComicContent(rgba, w, h, left: 30, right: 227, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.left,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, closeTo(0.125, 0.008));
      expect(profile.mR, closeTo(0.05, 0.008));
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, closeTo(0.075, 0.01));
    });

    test('9. full-bleed page flush on both sides returns bothSidesFlush', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      _drawFramedComicContent(rgba, w, h, left: 0, right: w - 1, top: 0, bottom: h - 1);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.bothSidesFlush);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
    });

    test('10. required padding exceeding 15% cap returns paddingTooLarge', () {
      const int w = 250;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Left margin = 10 cols (0.04), right margin = 249 - 189 = 60 cols (0.24). Diff = 0.20 > 0.15.
      _drawFramedComicContent(rgba, w, h, left: 10, right: 189, top: 20, bottom: 279);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.paddingTooLarge);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, closeTo(0.04, 0.005));
      expect(profile.mR, closeTo(0.24, 0.005));
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
    });

    test('11. black background page and colored page return notWhitePaper (and noisy spread lowPaperConfidence)', () {
      const int w = 200;
      const int h = 240;

      // (a) Black background page with minor light dialog text (< 15% white pixels).
      final Uint8List blackPage = _createRgbaPage(w, h, r: 18, g: 18, b: 18);
      _fillRect(blackPage, w, h, 70, 100, 130, 118, r: 240, g: 240, b: 240);
      final MarginProfile blackProfile = MarginProfileAnalyzer.analyze(
        rgba: blackPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(blackProfile.enabled, isFalse);
      expect(blackProfile.reason, MarginProfileReason.notWhitePaper);
      expect(blackProfile.paperColor, 0xFF121212);
      expect(blackProfile.padLeft, 0.0);
      expect(blackProfile.padRight, 0.0);

      // (b) Saturated blue / pastel colored artwork page (high chroma).
      final Uint8List colorPage = _createRgbaPage(w, h, r: 120, g: 185, b: 240);
      _drawFramedComicContent(colorPage, w, h, left: 20, right: 179, top: 20, bottom: 219);
      final MarginProfile colorProfile = MarginProfileAnalyzer.analyze(
        rgba: colorPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(colorProfile.enabled, isFalse);
      expect(colorProfile.reason, MarginProfileReason.notWhitePaper);
      expect(colorProfile.paperColor, 0xFF78B9F0);
      expect(colorProfile.padLeft, 0.0);
      expect(colorProfile.padRight, 0.0);

      // (c1) Mixed neutral gray + sparse distributed bright regions (low cluster ratio < 0.22).
      final Uint8List scatteredPage = _createRgbaPage(w, h, r: 150, g: 150, b: 150);
      for (int y = 0; y < h; y++) {
        // Every 4th row (~25% >= minWhiteCandidateRatio 0.15) cycles across 202..255 evenly.
        if (y % 4 == 0) {
          final int v = 202 + ((y ~/ 4) * 5) % 54;
          for (int x = 0; x < w; x++) {
            _setPixel(scatteredPage, w, h, x, y, v, v, v);
          }
        }
      }
      final MarginProfile lowClusterProfile = MarginProfileAnalyzer.analyze(
        rgba: scatteredPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(lowClusterProfile.enabled, isFalse);
      expect(lowClusterProfile.reason, MarginProfileReason.lowPaperConfidence);
      expect(lowClusterProfile.paperColor & 0xFF000000, 0xFF000000);
      expect(lowClusterProfile.paperClusterRatio, lessThan(MarginProfileAnalyzer.minPaperClusterRatio));
      expect(lowClusterProfile.padLeft, 0.0);
      expect(lowClusterProfile.padRight, 0.0);

      // (c2) High RGB spread inside bright low-chroma cluster (> maxPaperSpread).
      final Uint8List highSpreadPage = _createRgbaPage(w, h);
      for (int y = 0; y < h; y++) {
        final int mod = y % 3;
        final int r = mod == 0 ? 252 : (mod == 1 ? 222 : 226);
        final int g = mod == 0 ? 230 : (mod == 1 ? 248 : 228);
        final int b = mod == 0 ? 228 : (mod == 1 ? 224 : 254);
        for (int x = 0; x < w; x++) {
          _setPixel(highSpreadPage, w, h, x, y, r, g, b);
        }
      }
      final MarginProfile highSpreadProfile = MarginProfileAnalyzer.analyze(
        rgba: highSpreadPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(highSpreadProfile.enabled, isFalse);
      expect(highSpreadProfile.reason, MarginProfileReason.lowPaperConfidence);
      expect(highSpreadProfile.paperColor & 0xFF000000, 0xFF000000);
      expect(highSpreadProfile.paperSpread, greaterThan(MarginProfileAnalyzer.maxPaperSpread));
      expect(highSpreadProfile.padLeft, 0.0);
      expect(highSpreadProfile.padRight, 0.0);
    });

    test('12. near-blank page with wide sparse bottom caption returns noContentBounds', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Wide caption near bottom spanning 70% horizontally (x=36..203) but only ~6.4% of effective rows.
      _drawFramedComicContent(rgba, w, h, left: 36, right: 203, top: 260, bottom: 278);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isFalse);
      expect(profile.reason, MarginProfileReason.noContentBounds);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, 0.0);
    });

    test('13a. full-height vertically bleeding panel with asymmetric white margins pads normally', () {
      const int w = 250;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // Touches top (y=0) and bottom (y=299) completely, while mL = 30/250 = 0.12 and mR = 10/250 = 0.04.
      _drawFramedComicContent(rgba, w, h, left: 30, right: 239, top: 0, bottom: h - 1);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      expect(profile.enabled, isTrue);
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.paperColor, 0xFFFFFFFF);
      expect(profile.mL, closeTo(0.12, 0.005));
      expect(profile.mR, closeTo(0.04, 0.005));
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, closeTo(0.08, 0.008));
    });

    test('13b. grayish paper (220, 218, 214) with huge pure-white speech bubbles measures mode bias', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h, r: 220, g: 218, b: 214);
      // Grayish scan paper margins & box outline [24..227], while huge pure-white (255,255,255)
      // speech bubbles fill most of the interior (>= 50% of total pixels).
      _fillRect(rgba, w, h, 24, 15, 228, 285, r: 25, g: 25, b: 25);
      _fillRect(rgba, w, h, 28, 19, 224, 281, r: 255, g: 255, b: 255);
      // Small black lettering inside bubbles so horizontal sharpness stays strong inside panels.
      for (int y = 40; y < 260; y += 22) {
        _fillRect(rgba, w, h, 90, y, 160, y + 6, r: 20, g: 20, b: 20);
      }

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );

      final int estR = (profile.paperColor >> 16) & 0xFF;
      final int estG = (profile.paperColor >> 8) & 0xFF;
      final int estB = profile.paperColor & 0xFF;
      final int biasR = estR - 220;
      final int biasG = estG - 218;
      final int biasB = estB - 214;

      // Record observed bias explicitly in test output and verify pull toward pure white.
      // ignore: avoid_print
      print(
        '[Test 13b] actual paper=0xFFDCDBD6 (220,218,214), '
        'estimated=0x${profile.paperColor.toRadixString(16).toUpperCase()} ($estR,$estG,$estB), '
        'bias=($biasR,$biasG,$biasB), clusterRatio=${profile.paperClusterRatio.toStringAsFixed(3)}',
      );

      // Note: paperColor bias here is a known limitation of whole-page mode histogram
      // estimation when large pure-white speech bubbles dominate, not desired behavior.
      expect(
        math.max(biasR.abs(), math.max(biasG.abs(), biasB.abs())),
        greaterThanOrEqualTo(20),
      );
      expect(profile.marginPaperColor, isNotNull);
      final int marginR = (profile.marginPaperColor! >> 16) & 0xFF;
      final int marginG = (profile.marginPaperColor! >> 8) & 0xFF;
      final int marginB = profile.marginPaperColor! & 0xFF;
      expect((marginR - 220).abs(), lessThanOrEqualTo(6));
      expect((marginG - 218).abs(), lessThanOrEqualTo(6));
      expect((marginB - 214).abs(), lessThanOrEqualTo(6));
      expect(profile.reason, MarginProfileReason.enabled);
      expect(profile.enabled, isTrue);
      expect(profile.padLeft, 0.0);
      expect(profile.padRight, closeTo(0.05, 0.008));
    });

    test('13c. invalid inputs (empty bytes, mismatched length, bad range, zero dims) return invalidInput', () {
      final List<MarginProfile> badProfiles = <MarginProfile>[
        MarginProfileAnalyzer.analyze(
          rgba: Uint8List(0),
          width: 200,
          height: 200,
          colStart: 0,
          colEnd: 200,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: Uint8List(100),
          width: 200,
          height: 200,
          colStart: 0,
          colEnd: 200,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: Uint8List(0),
          width: 0,
          height: 200,
          colStart: 0,
          colEnd: 0,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: Uint8List(200 * 4),
          width: 200,
          height: 0,
          colStart: 0,
          colEnd: 200,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: _createRgbaPage(200, 200),
          width: 200,
          height: 200,
          colStart: -1,
          colEnd: 200,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: _createRgbaPage(200, 200),
          width: 200,
          height: 200,
          colStart: 0,
          colEnd: 201,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: _createRgbaPage(200, 200),
          width: 200,
          height: 200,
          colStart: 120,
          colEnd: 120,
        ),
        MarginProfileAnalyzer.analyze(
          rgba: _createRgbaPage(200, 200),
          width: 200,
          height: 200,
          colStart: 100,
          colEnd: 110, // logicWidth = 10 < minLogicWidthPixels (16)
        ),
      ];

      for (final MarginProfile p in badProfiles) {
        expect(p.enabled, isFalse);
        expect(p.reason, MarginProfileReason.invalidInput);
        expect(p.paperColor, 0xFFFFFFFF);
        expect(p.padLeft, 0.0);
        expect(p.padRight, 0.0);
      }
    });

    test('extra: sub-range [colStart, colEnd) and isolated 1px scratch robustness', () {
      // Spread width = 480: left logical half [0, 240) is white off-center page;
      // right logical half [240, 480) is solid dark blue and must not pollute left analysis.
      const int totalW = 480;
      const int h = 300;
      final Uint8List spread = _createRgbaPage(totalW, h, r: 255, g: 255, b: 255);
      _fillRect(spread, totalW, h, 240, 0, 480, h, r: 20, g: 40, b: 140);

      // Isolated 1px thin scan scratch at col 5 must not pull content edge away from col 36.
      _fillRect(spread, totalW, h, 5, 10, 6, 280, r: 0, g: 0, b: 0);
      _drawFramedComicContent(spread, totalW, h, left: 36, right: 227, top: 20, bottom: 279);

      final MarginProfile leftHalf = MarginProfileAnalyzer.analyze(
        rgba: spread,
        width: totalW,
        height: h,
        colStart: 0,
        colEnd: 240,
      );

      expect(leftHalf.enabled, isTrue);
      expect(leftHalf.reason, MarginProfileReason.enabled);
      expect(leftHalf.paperColor, 0xFFFFFFFF);
      expect(leftHalf.mL, closeTo(0.15, 0.008));
      expect(leftHalf.mR, closeTo(0.05, 0.008));
      expect(leftHalf.padRight, closeTo(0.10, 0.008));
    });
  });

  group('MarginProfileConfig and Stage A.1 diagnostics', () {
    test('a. explicit MarginProfileConfig.defaults matches omitted config field-by-field', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h, r: 245, g: 243, b: 238);
      _drawFramedComicContent(rgba, w, h, left: 36, right: 227, top: 20, bottom: 279);

      final MarginProfile implicit = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      final MarginProfile explicit = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        config: MarginProfileConfig.defaults,
      );

      expect(explicit.paperColor, implicit.paperColor);
      expect(explicit.mL, implicit.mL);
      expect(explicit.mR, implicit.mR);
      expect(explicit.padLeft, implicit.padLeft);
      expect(explicit.padRight, implicit.padRight);
      expect(explicit.confidence, implicit.confidence);
      expect(explicit.enabled, implicit.enabled);
      expect(explicit.reason, implicit.reason);
      expect(explicit.paperClusterRatio, implicit.paperClusterRatio);
      expect(explicit.paperSpread, implicit.paperSpread);
      expect(explicit.leftEdgeInkRatio, implicit.leftEdgeInkRatio);
      expect(explicit.rightEdgeInkRatio, implicit.rightEdgeInkRatio);
      expect(explicit.marginPaperColor, implicit.marginPaperColor);
      expect(explicit.leftBoundForcedByFlatBleed, implicit.leftBoundForcedByFlatBleed);
      expect(explicit.rightBoundForcedByFlatBleed, implicit.rightBoundForcedByFlatBleed);
    });

    test('b. increasing minAsymmetryRatio turns enabled page into alreadyAligned', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // mL = 0.15, mR = 0.05 -> diff = 0.10.
      _drawFramedComicContent(rgba, w, h, left: 36, right: 227, top: 20, bottom: 279);

      final MarginProfile defaultRes = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(defaultRes.enabled, isTrue);
      expect(defaultRes.reason, MarginProfileReason.enabled);

      final MarginProfile wideDeadzoneRes = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        config: MarginProfileConfig.defaults.copyWith(minAsymmetryRatio: 0.12),
      );
      expect(wideDeadzoneRes.enabled, isFalse);
      expect(wideDeadzoneRes.reason, MarginProfileReason.alreadyAligned);
      expect(wideDeadzoneRes.padLeft, 0.0);
      expect(wideDeadzoneRes.padRight, 0.0);
    });

    test('c. decreasing maxPaddingRatio turns enabled page into paddingTooLarge', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      // mL = 0.15, mR = 0.05 -> needed padding = 0.10.
      _drawFramedComicContent(rgba, w, h, left: 36, right: 227, top: 20, bottom: 279);

      final MarginProfile defaultRes = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(defaultRes.enabled, isTrue);

      final MarginProfile tightCapRes = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        config: MarginProfileConfig.defaults.copyWith(maxPaddingRatio: 0.08),
      );
      expect(tightCapRes.enabled, isFalse);
      expect(tightCapRes.reason, MarginProfileReason.paddingTooLarge);
      expect(tightCapRes.padLeft, 0.0);
      expect(tightCapRes.padRight, 0.0);
    });

    test('d. sanitized() handles extreme invalid configs without throwing or non-finite confidence', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h);
      _drawFramedComicContent(rgba, w, h, left: 36, right: 227, top: 20, bottom: 279);

      final List<MarginProfileConfig> extremeConfigs = <MarginProfileConfig>[
        const MarginProfileConfig(
          minLogicWidthPixels: -10,
          minImageHeightPixels: 0,
          verticalTrimRatio: 0.8,
          maxPaperSampleCols: -5,
          maxPaperSampleRows: 0,
          minPaperLuma: -20.0,
          maxPaperChroma: 999,
          minWhiteCandidateRatio: 1.5,
          paperHistogramBinSize: 0,
          paperClusterRadius: 500.0,
          minPaperClusterRatio: -0.2,
          maxPaperSpread: -5.0,
          sharpGradThreshold: double.nan,
          minColSharpRowRatio: double.infinity,
          contentWindowCols: 3,
          minActiveColsInWindow: 10,
          flatDarkBleedLumaDelta: double.negativeInfinity,
          flatDarkBleedRowRatio: 2.0,
          flatBleedLookaheadRatio: -1.0,
          minShadowRampRiseLuma: double.nan,
          minContentWidthRatio: -0.5,
          minActiveRowRatio: 1.2,
          flushThreshold: -0.1,
          minAsymmetryRatio: double.infinity,
          maxPaddingRatio: 3.0,
          edgeBandWidthRatio: -0.2,
          minEdgeBandWidthCols: 0,
          edgeInkLumaDiffThreshold: 999.0,
          minMarginPaperSamplePixels: -1,
        ),
        MarginProfileConfig.defaults.copyWith(
          minPaperClusterRatio: 0.0,
          maxPaperSpread: 0.0,
        ),
        MarginProfileConfig.defaults.copyWith(
          minPaperClusterRatio: 0.8,
          maxPaperSpread: 0.0,
        ),
      ];

      for (final MarginProfileConfig raw in extremeConfigs) {
        final MarginProfileConfig s = raw.sanitized();
        expect(s.verticalTrimRatio, inInclusiveRange(0.0, 0.45));
        expect(s.minActiveColsInWindow, lessThanOrEqualTo(s.contentWindowCols));
        expect(s.minLogicWidthPixels, greaterThanOrEqualTo(1));
        expect(s.paperHistogramBinSize, inInclusiveRange(1, 256));

        final MarginProfile p = MarginProfileAnalyzer.analyze(
          rgba: rgba,
          width: w,
          height: h,
          colStart: 0,
          colEnd: w,
          config: raw,
        );
        expect(p.confidence.isFinite, isTrue);
        expect(p.confidence, inInclusiveRange(0.0, 1.0));
      }
    });

    test('e. fingerprint distinguishes different configs and matches sanitized equivalents', () {
      const MarginProfileConfig a = MarginProfileConfig.defaults;
      final MarginProfileConfig b = a.copyWith(minAsymmetryRatio: 0.025);
      final MarginProfileConfig c = a.copyWith(minAsymmetryRatio: 0.015);
      final MarginProfileConfig equivalentInvalid = a.copyWith(
        verticalTrimRatio: 0.9,
        minPaperLuma: double.nan,
        flushThreshold: -0.0,
      );
      final MarginProfileConfig equivalentClamped = a.copyWith(
        verticalTrimRatio: 0.45,
        minPaperLuma: MarginProfileAnalyzer.minPaperLuma,
        flushThreshold: 0.0,
      );

      expect(a.fingerprint, isNot(b.fingerprint));
      expect(a.fingerprint, c.fingerprint);
      expect(equivalentInvalid.fingerprint, equivalentClamped.fingerprint);
    });

    test('f. marginPaperColor returns null when margins < 2 cols or noContentBounds, and matches clear margins', () {
      const int w = 240;
      const int h = 300;

      // 1) Both sides flush -> total margin < 2 cols -> marginPaperColor == null.
      final Uint8List flushPage = _createRgbaPage(w, h);
      _drawFramedComicContent(flushPage, w, h, left: 0, right: w - 1, top: 0, bottom: h - 1);
      final MarginProfile flushProfile = MarginProfileAnalyzer.analyze(
        rgba: flushPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(flushProfile.reason, MarginProfileReason.bothSidesFlush);
      expect(flushProfile.marginPaperColor, isNull);

      // 2) Near-blank page -> noContentBounds -> marginPaperColor == null.
      final Uint8List nearBlankPage = _createRgbaPage(w, h);
      _drawFramedComicContent(nearBlankPage, w, h, left: 36, right: 203, top: 260, bottom: 278);
      final MarginProfile nearBlankProfile = MarginProfileAnalyzer.analyze(
        rgba: nearBlankPage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(nearBlankProfile.reason, MarginProfileReason.noContentBounds);
      expect(nearBlankProfile.marginPaperColor, isNull);

      // 3) Clear off-white margins -> accurate marginPaperColor.
      final Uint8List offWhitePage = _createRgbaPage(w, h, r: 245, g: 243, b: 238);
      _drawFramedComicContent(offWhitePage, w, h, left: 30, right: 225, top: 20, bottom: 279);
      final MarginProfile offWhiteProfile = MarginProfileAnalyzer.analyze(
        rgba: offWhitePage,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
      );
      expect(offWhiteProfile.reason, MarginProfileReason.enabled);
      expect(offWhiteProfile.marginPaperColor, 0xFFF5F3EE);
    });

    test('g. binding-side 1px black scan edge sets leftBoundForcedByFlatBleed diagnostic', () {
      const int w = 240;
      const int h = 300;
      final Uint8List rgba = _createRgbaPage(w, h, r: 255, g: 255, b: 255);
      // ~10% margins on both sides (24 cols), plus a 1px full-height black scan edge at col 0.
      _drawFramedComicContent(rgba, w, h, left: 24, right: 215, top: 20, bottom: 279);
      _fillRect(rgba, w, h, 0, 0, 1, h, r: 0, g: 0, b: 0);

      final MarginProfile profile = MarginProfileAnalyzer.analyze(
        rgba: rgba,
        width: w,
        height: h,
        colStart: 0,
        colEnd: w,
        bindingSide: MarginBindingSide.left,
      );

      // 该用例用于记录已知风险（装订侧 1 px 扫描黑边可能导致 mL 被误判为 0 并错误补边），
      // 其行为在阶段 C 用真实样本评估后可能调整，因此不固化 enabled 的结果。
      expect(profile.leftBoundForcedByFlatBleed, isTrue);
      expect(profile.rightBoundForcedByFlatBleed, isFalse);
    });
  });
}
