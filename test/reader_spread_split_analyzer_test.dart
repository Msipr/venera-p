import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/reader/reader.dart';

Uint8List _makeCanvas(int width, int height, int r, int g, int b) {
  final buf = Uint8List(width * height * 4);
  for (int i = 0; i < width * height; i++) {
    final p = i * 4;
    buf[p] = r;
    buf[p + 1] = g;
    buf[p + 2] = b;
    buf[p + 3] = 255;
  }
  return buf;
}

void _fillRect(
  Uint8List buf,
  int imgW,
  int imgH,
  int x0,
  int y0,
  int x1,
  int y1,
  int r,
  int g,
  int b,
) {
  final sx = x0.clamp(0, imgW);
  final ex = x1.clamp(0, imgW);
  final sy = y0.clamp(0, imgH);
  final ey = y1.clamp(0, imgH);
  for (int y = sy; y < ey; y++) {
    for (int x = sx; x < ex; x++) {
      final p = (y * imgW + x) * 4;
      buf[p] = r;
      buf[p + 1] = g;
      buf[p + 2] = b;
      buf[p + 3] = 255;
    }
  }
}

void _drawTexturedContent(
  Uint8List buf,
  int imgW,
  int imgH,
  int x0,
  int y0,
  int x1,
  int y1,
  int seed,
) {
  final sx = x0.clamp(0, imgW);
  final ex = x1.clamp(0, imgW);
  final sy = y0.clamp(0, imgH);
  final ey = y1.clamp(0, imgH);
  for (int y = sy; y < ey; y++) {
    for (int x = sx; x < ex; x++) {
      final v = ((x * 13 + y * 29 + seed * 7) % 160) + 40;
      final p = (y * imgW + x) * 4;
      buf[p] = v;
      buf[p + 1] = (v + 15).clamp(0, 255);
      buf[p + 2] = (v + 30).clamp(0, 255);
      buf[p + 3] = 255;
    }
  }
}

void main() {
  group('SpreadSplitDecision dual-boundary model & pipeline compatibility', () {
    test(
      'splitRange validates bounds and supports abutting, overlapping, skipping',
      () {
        for (final invalid in [
          0.0,
          -0.1,
          1.0,
          1.2,
          double.nan,
          double.infinity,
        ]) {
          expect(
            () => SpreadSplitDecision.splitRange(
              leftEndX: invalid,
              rightStartX: 0.5,
            ),
            throwsArgumentError,
          );
          expect(
            () => SpreadSplitDecision.splitRange(
              leftEndX: 0.5,
              rightStartX: invalid,
            ),
            throwsArgumentError,
          );
        }

        final legacy = SpreadSplitDecision.split(0.5);
        expect(legacy.leftEndX, 0.5);
        expect(legacy.rightStartX, 0.5);
        expect(legacy.splitX, 0.5);

        final overlap = SpreadSplitDecision.splitRange(
          leftEndX: 0.52,
          rightStartX: 0.48,
        );
        expect(overlap.isSplit, isTrue);
        expect(overlap.splitX, closeTo(0.50, 1e-9));

        final skip = SpreadSplitDecision.splitRange(
          leftEndX: 0.46,
          rightStartX: 0.54,
        );
        expect(skip.isSplit, isTrue);
        expect(skip.splitX, closeTo(0.50, 1e-9));

        final screens = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {0: skip},
          splitRightToLeft: false,
        );
        expect(screens.length, 2);
        expect(
          screens[0].fragments.single.cropRect,
          const Rect.fromLTWH(0.0, 0.0, 0.46, 1.0),
        );
        expect(
          screens[1].fragments.single.cropRect,
          const Rect.fromLTRB(0.54, 0.0, 1.0, 1.0),
        );
      },
    );
  });

  group('Pure-Dart vertical anchor & smart pixel analyzer', () {
    test(
      'rejects invalid inputs and normal single pages (including borderline aspect)',
      () {
        final invalid = analyzeSpreadRgba(
          rgba: Uint8List(10),
          width: 100,
          height: 80,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(invalid.shouldSplit, isFalse);
        expect(
          invalid.diagnostics.rejectionReason,
          SpreadRejectionReason.invalidInput,
        );

        // Portrait / near-square single page
        final portrait = analyzeSpreadRgba(
          rgba: _makeCanvas(180, 220, 240, 240, 240),
          width: 180,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(portrait.shouldSplit, isFalse);
        expect(
          portrait.diagnostics.structureClass,
          SpreadStructureClass.normalSinglePage,
        );
        expect(
          portrait.diagnostics.rejectionReason,
          SpreadRejectionReason.normalSinglePage,
        );

        // Borderline wide single page (aspect 1.24 <= 1.28 with continuous horizontal frame)
        final borderline = _makeCanvas(248, 200, 245, 245, 245);
        _fillRect(borderline, 248, 200, 20, 20, 228, 180, 30, 30, 30);
        _fillRect(borderline, 248, 200, 24, 24, 224, 176, 160, 160, 160);
        for (int y = 40; y < 160; y += 16) {
          _fillRect(borderline, 248, 200, 30, y, 218, y + 5, 20, 20, 20);
        }
        final borderlineRes = analyzeSpreadRgba(
          rgba: borderline,
          width: 248,
          height: 200,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(borderlineRes.shouldSplit, isFalse);
        expect(
          borderlineRes.diagnostics.structureClass,
          SpreadStructureClass.normalSinglePage,
        );
      },
    );

    test(
      'detects standard white gutter and off-center gutter with mild crease',
      () {
        // Standard centered gutter
        final std = _makeCanvas(320, 220, 250, 250, 250);
        _drawTexturedContent(std, 320, 220, 12, 12, 148, 208, 1);
        _drawTexturedContent(std, 320, 220, 172, 12, 308, 208, 2);

        final stdRes = analyzeSpreadRgba(
          rgba: std,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(stdRes.shouldSplit, isTrue);
        expect(
          stdRes.diagnostics.structureClass,
          SpreadStructureClass.probableDoubleSpread,
        );
        expect(stdRes.diagnostics.primarySignal, SpreadAnchorSignal.gutterBand);
        expect(
          stdRes.diagnostics.regionRelation,
          SpreadRegionRelation.abutting,
        );
        expect(stdRes.leftEndX!, closeTo(0.50, 0.03));

        // Off-center gutter at x ~ 0.34 (outside 0.40..0.60!) with thin crease inside
        final offCenter = _makeCanvas(320, 220, 248, 248, 248);
        _drawTexturedContent(offCenter, 320, 220, 10, 10, 96, 210, 3);
        _drawTexturedContent(offCenter, 320, 220, 122, 10, 310, 210, 4);
        // Thin mild crease at x = 109 (brightness ~150)
        _fillRect(offCenter, 320, 220, 109, 10, 111, 210, 150, 150, 150);

        final offRes = analyzeSpreadRgba(
          rgba: offCenter,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(offRes.shouldSplit, isTrue);
        expect(offRes.leftEndX!, inInclusiveRange(0.30, 0.38));
        expect(offRes.diagnostics.primarySignal, SpreadAnchorSignal.gutterBand);
      },
    );

    test(
      'identifies dark binding shadow (skipping) and ignores solid black panel',
      () {
        // Dark binding shadow from x=154..166 (width 12/320 = 3.75%) flanked by bright pages
        final binding = _makeCanvas(320, 220, 245, 245, 245);
        _drawTexturedContent(binding, 320, 220, 10, 12, 140, 208, 5);
        _drawTexturedContent(binding, 320, 220, 180, 12, 310, 208, 6);
        _fillRect(binding, 320, 220, 154, 10, 166, 210, 35, 35, 35);

        final res = analyzeSpreadRgba(
          rgba: binding,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(res.shouldSplit, isTrue);
        expect(res.diagnostics.primarySignal, SpreadAnchorSignal.bindingShadow);
        expect(res.diagnostics.regionRelation, SpreadRegionRelation.skipping);
        expect(res.leftEndX!, lessThan(res.rightStartX!));
        expect(res.leftEndX!, closeTo(154 / 320, 0.02));
        expect(res.rightStartX!, closeTo(166 / 320, 0.02));
      },
    );

    test(
      'handles single-side bleed + opposite aligned panel edges with margin',
      () {
        final asym = _makeCanvas(320, 220, 246, 246, 246);
        // Left side: full bleed textured art all the way to x=152
        _drawTexturedContent(asym, 320, 220, 0, 0, 152, 220, 7);
        // Right side: discontinuous vertical panel borders at x=166
        _fillRect(asym, 320, 220, 166, 15, 169, 85, 20, 20, 20);
        _fillRect(asym, 320, 220, 166, 100, 169, 200, 20, 20, 20);
        _drawTexturedContent(asym, 320, 220, 170, 15, 310, 200, 8);

        final res = analyzeSpreadRgba(
          rgba: asym,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(res.shouldSplit, isTrue);
        expect(res.leftEndX!, inInclusiveRange(0.47, 0.53));
      },
    );

    test(
      'paired opposite-polarity panel borders converge without crossing seam midpoint',
      () {
        // Tight black borders at x=155..158 and x=161..164 with 3px gap/crease:
        // alignedEdgePair must satisfy leftEndX <= rightStartX (zero cross-seam overflow)
        // while preserving both black borders.
        final tight = _makeCanvas(320, 220, 248, 248, 248);
        _drawTexturedContent(tight, 320, 220, 12, 12, 155, 208, 9);
        _drawTexturedContent(tight, 320, 220, 164, 12, 308, 208, 10);
        // Discontinuous left-page right border (black)
        _fillRect(tight, 320, 220, 155, 14, 158, 90, 15, 15, 15);
        _fillRect(tight, 320, 220, 155, 110, 158, 204, 15, 15, 15);
        // Discontinuous right-page left border (black)
        _fillRect(tight, 320, 220, 161, 14, 164, 90, 15, 15, 15);
        _fillRect(tight, 320, 220, 161, 110, 164, 204, 15, 15, 15);

        final tightRes = analyzeSpreadRgba(
          rgba: tight,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            // Raise whiteGutterMinWidth slightly so the 3px slit triggers alignedEdgePair
            whiteGutterMinWidth: 0.02,
            blackBorderExpandMargin: 0.02,
          ),
        );
        expect(tightRes.shouldSplit, isTrue);
        expect(
          tightRes.diagnostics.primarySignal,
          SpreadAnchorSignal.alignedEdgePair,
        );
        expect(tightRes.leftEndX!, lessThanOrEqualTo(tightRes.rightStartX!));
        expect(tightRes.leftEndX!, greaterThanOrEqualTo(158 / 320));
        expect(tightRes.rightStartX!, lessThanOrEqualTo(161 / 320));

        // Abutting 1px border contact -> seamless single line (leftEndX == rightStartX)
        final touching = _makeCanvas(320, 220, 248, 248, 248);
        _drawTexturedContent(touching, 320, 220, 12, 12, 157, 208, 9);
        _drawTexturedContent(touching, 320, 220, 163, 12, 308, 208, 10);
        _fillRect(touching, 320, 220, 157, 14, 160, 204, 15, 15, 15);
        _fillRect(touching, 320, 220, 160, 14, 163, 204, 15, 15, 15);
        // 1px bright slit at x=160
        _fillRect(touching, 320, 220, 160, 14, 161, 204, 245, 245, 245);
        final touchingRes = analyzeSpreadRgba(
          rgba: touching,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(whiteGutterMinWidth: 0.02),
        );
        expect(touchingRes.shouldSplit, isTrue);
        expect(
          touchingRes.leftEndX!,
          lessThanOrEqualTo(touchingRes.rightStartX!),
        );
      },
    );

    test(
      'handles white-background printed spine (preserveBookSpine true/false), unreliable fallback, and plain gutter isolation',
      () {
        // White-background three-part jacket:
        // Left cover [10..144], white spine [145..176] with top/bottom margins and vertical title [153..168],
        // Right cover [177..310], thin medium-grey fold lines at x=145 and x=176.
        final whiteJacket = _makeCanvas(320, 220, 248, 248, 248);
        _drawTexturedContent(whiteJacket, 320, 220, 10, 20, 144, 200, 11);
        _drawTexturedContent(whiteJacket, 320, 220, 177, 20, 310, 200, 12);
        // Fold lines spanning ~64% height (top/bottom margins remain white)
        _fillRect(whiteJacket, 320, 220, 145, 35, 147, 175, 140, 140, 140);
        _fillRect(whiteJacket, 320, 220, 175, 35, 177, 175, 140, 140, 140);
        // Vertical spine title texture inside white spine
        for (int y = 48; y < 168; y += 10) {
          _fillRect(whiteJacket, 320, 220, 153, y, 168, y + 6, 35, 35, 35);
        }

        // 1. Default preserveBookSpine == true -> single-line abutting cut keeping full spine on one page
        final preserved = analyzeSpreadRgba(
          rgba: whiteJacket,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(preserved.shouldSplit, isTrue);
        expect(
          preserved.diagnostics.primarySignal,
          SpreadAnchorSignal.bookSpineBoundary,
        );
        expect(
          preserved.diagnostics.regionRelation,
          SpreadRegionRelation.abutting,
        );
        expect(preserved.leftEndX, preserved.rightStartX);
        // Content completeness: spine title [153..168] is wholly on one side (never bisected)
        final cutPx = (preserved.leftEndX! * 320).round();
        expect(cutPx <= 147 || cutPx >= 175, isTrue);

        // 2. preserveBookSpine == false -> skipping mode skips spine & respects maxAllowedSkipGap
        final skipped = analyzeSpreadRgba(
          rgba: whiteJacket,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            preserveBookSpine: false,
            maxAllowedSkipGap: 0.12,
          ),
        );
        expect(skipped.shouldSplit, isTrue);
        expect(
          skipped.diagnostics.primarySignal,
          SpreadAnchorSignal.bookSpineBoundary,
        );
        expect(
          skipped.diagnostics.regionRelation,
          SpreadRegionRelation.skipping,
        );
        expect(skipped.leftEndX!, lessThan(skipped.rightStartX!));

        final tightLimit = analyzeSpreadRgba(
          rgba: whiteJacket,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            preserveBookSpine: false,
            maxAllowedSkipGap: 0.04,
          ),
        );
        expect(tightLimit.shouldSplit, isFalse);
        expect(
          tightLimit.diagnostics.rejectionReason,
          SpreadRejectionReason.skipGapLimitExceeded,
        );

        // 3. Plain wide white gutter [144..176] without spine texture is NOT misclassified as bookSpineBoundary
        final plainWhiteGutter = _makeCanvas(320, 220, 248, 248, 248);
        _drawTexturedContent(plainWhiteGutter, 320, 220, 10, 20, 144, 200, 11);
        _drawTexturedContent(plainWhiteGutter, 320, 220, 177, 20, 310, 200, 12);
        final gutterRes = analyzeSpreadRgba(
          rgba: plainWhiteGutter,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(
          gutterRes.diagnostics.primarySignal,
          isNot(SpreadAnchorSignal.bookSpineBoundary),
        );

        // 4. Both spine boundaries unreliable (short/weak low-alignment lines across grey cover) -> fallback original
        final unreliable = _makeCanvas(320, 220, 150, 150, 150);
        _fillRect(unreliable, 320, 220, 146, 95, 147, 125, 132, 132, 132);
        _fillRect(unreliable, 320, 220, 174, 95, 175, 125, 132, 132, 132);
        for (int y = 50, x = 152; y < 170; y += 12, x += 2) {
          _fillRect(unreliable, 320, 220, x, y, x + 1, y + 1, 120, 120, 120);
        }
        final unreliableRes = analyzeSpreadRgba(
          rgba: unreliable,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(unreliableRes.shouldSplit, isFalse);

        // 5. High-risk continuous cover crossing spine borders: Strategy 3 stays conservative (keepOriginal)
        final highRiskCover = Uint8List.fromList(whiteJacket);
        for (int y = 24; y < 200; y += 8) {
          _fillRect(highRiskCover, 320, 220, 20, y, 300, y + 3, 25, 25, 25);
        }
        final s3HighRisk = analyzeSpreadRgba(
          rgba: highRiskCover,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(s3HighRisk.shouldSplit, isFalse);
      },
    );

    test(
      'Strategy 3 vetoes continuous wide artwork crossing seam while Strategy 2 can differ',
      () {
        // Full-bleed continuous artwork with strong horizontal lines crossing center,
        // plus a weak faint vertical edge at x=160 so Strategy 2 sees an edge candidate
        // while Strategy 3 vetoes via cross-edge / continuity risk.
        final continuous = _makeCanvas(320, 220, 200, 210, 220);
        for (int y = 20; y < 200; y += 14) {
          _fillRect(continuous, 320, 220, 0, y, 320, y + 4, 30, 30, 35);
        }

        final s3 = analyzeSpreadRgba(
          rgba: continuous,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(s3.shouldSplit, isFalse);
        expect(
          s3.diagnostics.structureClass,
          SpreadStructureClass.wideContinuousSpread,
        );
        expect(
          s3.diagnostics.rejectionReason,
          anyOf(
            SpreadRejectionReason.continuousSpreadRisk,
            SpreadRejectionReason.safetyVetoCrossEdge,
            SpreadRejectionReason.safetyVetoContinuity,
          ),
        );

        // Now add a partial vertical gutter-like strip broken by crossing horizontal strokes:
        // Strategy 2 splits on structural anchor; Strategy 3 vetoes due to crossEdgeRatio!
        final crossedSeam = Uint8List.fromList(continuous);
        _fillRect(crossedSeam, 320, 220, 156, 10, 164, 210, 245, 245, 245);
        for (int y = 20; y < 200; y += 14) {
          _fillRect(crossedSeam, 320, 220, 0, y, 320, y + 6, 25, 25, 30);
        }
        final s2Cross = analyzeSpreadRgba(
          rgba: crossedSeam,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        final s3Cross = analyzeSpreadRgba(
          rgba: crossedSeam,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(s2Cross.shouldSplit, isTrue);
        expect(s3Cross.shouldSplit, isFalse);
        expect(
          s3Cross.diagnostics.rejectionReason,
          SpreadRejectionReason.safetyVetoCrossEdge,
        );
      },
    );

    test(
      'solid black, solid white, low contrast flat images fall back as unknownWideImage',
      () {
        for (final img in [
          _makeCanvas(320, 220, 0, 0, 0),
          _makeCanvas(320, 220, 255, 255, 255),
          _makeCanvas(320, 220, 128, 128, 128),
        ]) {
          final res = analyzeSpreadRgba(
            rgba: img,
            width: 320,
            height: 220,
            strategy: SpreadPixelStrategy.smart,
          );
          expect(res.shouldSplit, isFalse);
          expect(
            res.diagnostics.structureClass,
            SpreadStructureClass.unknownWideImage,
          );
          expect(
            res.diagnostics.rejectionReason,
            SpreadRejectionReason.insufficientAnchorEvidence,
          );
        }
      },
    );

    test(
      'benchmark: measures pure-Dart single analysis latency on 320x220 synthetic spread',
      () {
        final spread = _makeCanvas(320, 220, 250, 250, 250);
        _drawTexturedContent(spread, 320, 220, 12, 12, 148, 208, 1);
        _drawTexturedContent(spread, 320, 220, 172, 12, 308, 208, 2);

        // Warmup
        analyzeSpreadRgba(
          rgba: spread,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
        );

        final sw = Stopwatch()..start();
        const runs = 20;
        for (int i = 0; i < runs; i++) {
          final res = analyzeSpreadRgba(
            rgba: spread,
            width: 320,
            height: 220,
            strategy: SpreadPixelStrategy.smart,
          );
          expect(res.shouldSplit, isTrue);
        }
        sw.stop();
        final avgMs = sw.elapsedMicroseconds / (runs * 1000.0);
        // ignore: avoid_print
        print(
          '[BENCHMARK] 320x220 pure-Dart smart analysis avg: ${avgMs.toStringAsFixed(3)} ms',
        );
        expect(avgMs, lessThan(100.0));

        final decision = SpreadSplitDecision.fromPixelAnalysis(
          analyzeSpreadRgba(
            rgba: spread,
            width: 320,
            height: 220,
            strategy: SpreadPixelStrategy.smart,
          ),
        );
        expect(decision.isSplit, isTrue);
        expect(decision.diagnostics, isNotNull);
      },
    );

    test(
      'wide blank half-page with small corner text splits near center crease, not geometric midpoint',
      () {
        const w = 320;
        const h = 260;
        final img = _makeCanvas(w, h, 250, 250, 250);
        // Small text block in bottom-left corner
        _drawTexturedContent(img, w, h, 18, 205, 62, 245, 3);
        // Normal manga panels on right half
        _drawTexturedContent(img, w, h, 162, 14, 308, 246, 11);
        // Faint grey crease around 0.49 (x = 156..158)
        _fillRect(img, w, h, 156, 12, 158, 248, 185, 185, 185);

        for (final strategy in [
          SpreadPixelStrategy.verticalAnchor,
          SpreadPixelStrategy.smart,
        ]) {
          final res = analyzeSpreadRgba(
            rgba: img,
            width: w,
            height: h,
            strategy: strategy,
          );
          expect(res.shouldSplit, isTrue, reason: 'strategy=$strategy');
          expect(res.leftEndX, inInclusiveRange(0.47, 0.51));
          expect(res.rightStartX, inInclusiveRange(0.47, 0.51));
        }
      },
    );

    test(
      'scanned spread with dual inner black lines preserves both lines and skips central curl/shadow',
      () {
        const w = 320;
        const h = 220;
        final scan = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(scan, w, h, 10, 14, 144, 206, 15);
        _drawTexturedContent(scan, w, h, 176, 14, 310, 206, 16);
        // Left inner black line [146..149] and right inner black line [171..174]
        _fillRect(scan, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(scan, w, h, 171, 12, 174, 208, 18, 18, 18);
        // Smooth curl / binding shadow gradient inside [149..171]
        for (int x = 149; x < 171; x++) {
          final dist = (x - 160).abs();
          final lum = (95 + dist * 12).clamp(95, 235);
          _fillRect(scan, w, h, x, 12, x + 1, 208, lum, lum, lum);
        }

        for (final strategy in [
          SpreadPixelStrategy.verticalAnchor,
          SpreadPixelStrategy.smart,
        ]) {
          final res = analyzeSpreadRgba(
            rgba: scan,
            width: w,
            height: h,
            strategy: strategy,
          );
          expect(res.shouldSplit, isTrue, reason: 'strategy=$strategy');
          expect(res.leftEndX!, lessThanOrEqualTo(res.rightStartX!));
          // Both inner black lines are completely preserved inside their respective crops
          expect(res.leftEndX!, greaterThanOrEqualTo(149 / w));
          expect(res.rightStartX!, lessThanOrEqualTo(171 / w));
          expect(res.diagnostics.regionRelation, SpreadRegionRelation.skipping);
        }
      },
    );

    test(
      'single-side inner black line combines safely when compatible and falls back when conflicting',
      () {
        const w = 320;
        const h = 220;
        // Case A: Compatible — left inner black line [148..151], smooth margin/shadow [151..166], right art [166..310]
        final compat = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(compat, w, h, 10, 14, 146, 206, 21);
        _fillRect(compat, w, h, 148, 12, 151, 208, 18, 18, 18);
        _drawTexturedContent(compat, w, h, 166, 14, 310, 206, 22);

        final compatRes = analyzeSpreadRgba(
          rgba: compat,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(compatRes.shouldSplit, isTrue);
        expect(compatRes.leftEndX!, lessThanOrEqualTo(compatRes.rightStartX!));
        expect(compatRes.leftEndX!, greaterThanOrEqualTo(151 / w));
        expect(compatRes.rightStartX!, lessThanOrEqualTo(166 / w));

        // Case B: Conflict — white gutter sits to the LEFT of the black line [136..148],
        // right black line is at [148..151]? No: left black line [154..157] with white gutter [140..154]
        // on its left and busy right artwork immediately at [157..310] (no seam corridor on right,
        // and gutter [140..154] < outerX 157/320). Must NOT cross or swallow right artwork.
        final conflict = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(conflict, w, h, 10, 14, 140, 206, 23);
        _fillRect(conflict, w, h, 154, 12, 157, 208, 18, 18, 18);
        _drawTexturedContent(conflict, w, h, 157, 14, 310, 206, 24);

        final conflictRes = analyzeSpreadRgba(
          rgba: conflict,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(conflictRes.shouldSplit, isTrue);
        expect(
          conflictRes.leftEndX!,
          lessThanOrEqualTo(conflictRes.rightStartX!),
        );
        // Falls back cleanly to existing detection (white gutter [140..154]), never swallows [157..310]
        expect(conflictRes.rightStartX!, lessThanOrEqualTo(154 / w));
      },
    );

    test(
      'interior vertical panel frame is not misidentified as page inner black line',
      () {
        const w = 320;
        const h = 220;
        final panelNoise = _makeCanvas(w, h, 248, 248, 248);
        _drawTexturedContent(panelNoise, w, h, 10, 14, 138, 206, 31);
        // Long vertical interior panel border at [138..141], followed by busy artwork [141..155]
        _fillRect(panelNoise, w, h, 138, 14, 141, 206, 15, 15, 15);
        _drawTexturedContent(panelNoise, w, h, 141, 14, 155, 206, 32);
        // True center white gutter [155..165]
        _drawTexturedContent(panelNoise, w, h, 165, 14, 310, 206, 33);

        final res = analyzeSpreadRgba(
          rgba: panelNoise,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(res.shouldSplit, isTrue);
        expect(res.diagnostics.primarySignal, SpreadAnchorSignal.gutterBand);
        expect(res.leftEndX!, inInclusiveRange(0.48, 0.52));
        expect(res.rightStartX!, inInclusiveRange(0.48, 0.52));
      },
    );

    test(
      'annotation detection expands outward only for clustered structured notes, ignores grain/halftone/bleed-through, and falls back on collision',
      () {
        const w = 320;
        const h = 220;

        // 1. Control: dual inner black lines [146..149] & [171..174] with curl + 1px grain +
        //    2px halftone checkerboard + faint bleed-through inside [149..171] -> NO expansion.
        final noiseOnly = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(noiseOnly, w, h, 10, 14, 144, 206, 41);
        _drawTexturedContent(noiseOnly, w, h, 176, 14, 310, 206, 42);
        _fillRect(noiseOnly, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(noiseOnly, w, h, 171, 12, 174, 208, 18, 18, 18);
        // Smooth curl + faint bleed-through (200) + halftone checkerboard + isolated 1px grain
        for (int x = 149; x < 171; x++) {
          final dist = (x - 160).abs();
          final lum = (180 + dist * 5).clamp(180, 240);
          _fillRect(noiseOnly, w, h, x, 12, x + 1, 208, lum, lum, lum);
        }
        // Faint bleed-through block
        _fillRect(noiseOnly, w, h, 151, 50, 157, 80, 198, 198, 198);
        // 2px halftone checkerboard + isolated grain speckles
        for (int y = 90; y < 140; y += 2) {
          for (int x = 150; x < 158; x += 2) {
            _fillRect(noiseOnly, w, h, x, y, x + 1, y + 1, 90, 90, 90);
          }
        }
        _fillRect(noiseOnly, w, h, 168, 60, 169, 61, 40, 40, 40);

        final noiseRes = analyzeSpreadRgba(
          rgba: noiseOnly,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        expect(noiseRes.shouldSplit, isTrue);
        expect(noiseRes.leftEndX, closeTo(149 / w, 1e-6));
        expect(noiseRes.rightStartX, closeTo(171 / w, 1e-6));

        // 2. Clustered structured annotation outside left black line [150..157, y=70..110]
        //    expands leftEndX rightward to preserve full annotation without crossing right line.
        final withNote = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(withNote, w, h, 10, 14, 144, 206, 43);
        _drawTexturedContent(withNote, w, h, 178, 14, 310, 206, 44);
        _fillRect(withNote, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(withNote, w, h, 173, 12, 176, 208, 18, 18, 18);
        // Clustered annotation strokes at x=151..157, y=70..108
        _fillRect(withNote, w, h, 151, 70, 157, 74, 30, 30, 30);
        _fillRect(withNote, w, h, 153, 74, 155, 104, 30, 30, 30);
        _fillRect(withNote, w, h, 151, 104, 157, 108, 30, 30, 30);

        final noteRes = analyzeSpreadRgba(
          rgba: withNote,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(noteRes.shouldSplit, isTrue);
        expect(noteRes.leftEndX!, greaterThanOrEqualTo(157 / w));
        expect(noteRes.rightStartX!, closeTo(173 / w, 1e-6));
        expect(noteRes.leftEndX!, lessThanOrEqualTo(noteRes.rightStartX!));

        // 3. Collision: both sides expand past each other -> never produces overlapping split
        final collision = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(collision, w, h, 10, 14, 144, 206, 45);
        _drawTexturedContent(collision, w, h, 178, 14, 310, 206, 46);
        _fillRect(collision, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(collision, w, h, 173, 12, 176, 208, 18, 18, 18);
        // Left outward cluster reaching x=165
        _fillRect(collision, w, h, 151, 60, 165, 65, 30, 30, 30);
        _fillRect(collision, w, h, 151, 70, 165, 75, 30, 30, 30);
        // Right outward cluster reaching x=157 (overlapping left's 165)
        _fillRect(collision, w, h, 157, 110, 171, 115, 30, 30, 30);
        _fillRect(collision, w, h, 157, 120, 171, 125, 30, 30, 30);

        final collisionRes = analyzeSpreadRgba(
          rgba: collision,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
        );
        if (collisionRes.shouldSplit) {
          expect(
            collisionRes.leftEndX!,
            lessThanOrEqualTo(collisionRes.rightStartX!),
          );
        }
        expect(
          collisionRes.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.detectedButRejected,
        );
        expect(
          collisionRes.diagnostics.leftInnerLineDiagnostics.rejectionReason,
          InnerBlackLineRejectionReason.expansionConflict,
        );

        // Diagnostic-only tolerant expansion trace: no boundary/assertion behavior is changed.
        final tolerantCollision = analyzeSpreadRgba(
          rgba: collision,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        final leftTrace =
            tolerantCollision.diagnostics.leftInnerLineDiagnostics;
        final rightTrace =
            tolerantCollision.diagnostics.rightInnerLineDiagnostics;
        expect(leftTrace.preExpansionX, isNotNull);
        expect(rightTrace.preExpansionX, isNotNull);
        expect(leftTrace.expandedX, isNotNull);
        expect(rightTrace.expandedX, isNotNull);
        expect(leftTrace.expansionDirection, 1);
        expect(rightTrace.expansionDirection, -1);
        expect(leftTrace.bandAnnotationExtents, isNotEmpty);
        expect(rightTrace.bandAnnotationExtents, isNotEmpty);
        expect(leftTrace.conflictLEnd, isNotNull);
        expect(rightTrace.conflictRStart, isNotNull);
        expect(leftTrace.conflictDifference, isNotNull);
        expect(
          leftTrace.conflictDifference,
          closeTo(leftTrace.conflictLEnd! - rightTrace.conflictRStart!, 1e-9),
        );
        expect(leftTrace.conflictPreexistingOverlap, isNotNull);
        expect(leftTrace.lineStart, isNotNull);
        expect(leftTrace.lineEnd, isNotNull);
        expect(rightTrace.lineStart, isNotNull);
        expect(rightTrace.lineEnd, isNotNull);
        expect(leftTrace.bandSegmentDetails.length, 6);
        expect(rightTrace.bandSegmentDetails.length, 6);
        expect(leftTrace.finalIntervalOverlap, isNotNull);
        expect(rightTrace.overlappingBandCount, isNotNull);
      },
    );

    test(
      'three-tier anchorTolerance (strict/standard/tolerant) differentiates boundary acceptance and emits accurate 4-state diagnostics',
      () {
        const w = 320;
        const h = 220;

        // 1. Ideal straight inner black lines: all 3 tiers select inner black lines
        final ideal = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(ideal, w, h, 10, 14, 144, 206, 51);
        _drawTexturedContent(ideal, w, h, 176, 14, 310, 206, 52);
        _fillRect(ideal, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(ideal, w, h, 171, 12, 174, 208, 18, 18, 18);
        for (final tol in SpreadAnchorTolerance.values) {
          final res = analyzeSpreadRgba(
            rgba: ideal,
            width: w,
            height: h,
            strategy: SpreadPixelStrategy.verticalAnchor,
            config: SpreadAnalyzeConfig(anchorTolerance: tol),
          );
          expect(res.shouldSplit, isTrue, reason: 'tol=$tol');
          expect(
            res.diagnostics.leftInnerLineDiagnostics.status,
            InnerBlackLineCandidateStatus.selected,
            reason: 'tol=$tol',
          );
          expect(
            res.diagnostics.rightInnerLineDiagnostics.status,
            InnerBlackLineCandidateStatus.selected,
            reason: 'tol=$tol',
          );
        }

        // 2. Partial vertical break (3.5/6 dark bands, gap across middle):
        //    strict rejects with insufficientDarkBands; standard & tolerant accept.
        final broken = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(broken, w, h, 10, 14, 144, 206, 53);
        _drawTexturedContent(broken, w, h, 176, 14, 310, 206, 54);
        _fillRect(broken, w, h, 146, 14, 149, 75, 18, 18, 18);
        _fillRect(broken, w, h, 146, 145, 149, 206, 18, 18, 18);
        _fillRect(broken, w, h, 171, 14, 174, 75, 18, 18, 18);
        _fillRect(broken, w, h, 171, 145, 174, 206, 18, 18, 18);

        final strictBroken = analyzeSpreadRgba(
          rgba: broken,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.strict,
          ),
        );
        expect(
          strictBroken.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.detectedButRejected,
        );
        expect(
          strictBroken.diagnostics.leftInnerLineDiagnostics.rejectionReason,
          InnerBlackLineRejectionReason.insufficientDarkBands,
        );

        final stdBroken = analyzeSpreadRgba(
          rgba: broken,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.standard,
          ),
        );
        expect(
          stdBroken.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.selected,
        );

        // 3. Slight band-to-band horizontal skew/shift:
        //    band 0..1 at x=145..147, band 2..3 at x=147..149, band 4..5 at x=149..151.
        //    standard misses multi-band continuity at a single x; tolerant matches via ±bandShift.
        final skewed = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(skewed, w, h, 10, 14, 140, 206, 55);
        _drawTexturedContent(skewed, w, h, 178, 14, 310, 206, 56);
        _fillRect(skewed, w, h, 145, 11, 147, 77, 18, 18, 18);
        _fillRect(skewed, w, h, 147, 77, 149, 143, 18, 18, 18);
        _fillRect(skewed, w, h, 149, 143, 151, 209, 18, 18, 18);
        _fillRect(skewed, w, h, 172, 11, 175, 209, 18, 18, 18);

        final stdSkewed = analyzeSpreadRgba(
          rgba: skewed,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.standard,
          ),
        );
        expect(
          stdSkewed.diagnostics.leftInnerLineDiagnostics.status,
          isNot(InnerBlackLineCandidateStatus.selected),
        );

        final tolSkewed = analyzeSpreadRgba(
          rgba: skewed,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(tolSkewed.shouldSplit, isTrue);
        expect(tolSkewed.shouldSplit, isTrue);
        expect(tolSkewed.diagnostics.leftInnerLineDiagnostics.matchedBands, 6);

        // 4. Verify remaining diagnostic states:
        //    - noneDetected on plain white gutter without dark lines
        final plain = _makeCanvas(w, h, 248, 248, 248);
        _drawTexturedContent(plain, w, h, 12, 12, 148, 208, 1);
        _drawTexturedContent(plain, w, h, 172, 12, 308, 208, 2);
        final plainRes = analyzeSpreadRgba(
          rgba: plain,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(
          plainRes.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.noneDetected,
        );
        expect(
          plainRes.diagnostics.rightInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.noneDetected,
        );

        //    - passedNotSelected when inner black lines pass but Strategy 3 falls back
        final passedNotUsed = analyzeSpreadRgba(
          rgba: ideal,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(strategy3MinConfidence: 0.99),
        );
        expect(passedNotUsed.shouldSplit, isFalse);
        expect(
          passedNotUsed.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.passedNotSelected,
        );
        expect(
          passedNotUsed.diagnostics.rightInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.passedNotSelected,
        );

        //    - Strategy 3 vetoes due to cross-edge risk
        final vetoed = Uint8List.fromList(ideal);
        for (int y = 24; y < 196; y += 8) {
          _fillRect(vetoed, w, h, 130, y, 190, y + 3, 25, 25, 25);
        }
        final vetoedRes = analyzeSpreadRgba(
          rgba: vetoed,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
        );
        expect(vetoedRes.shouldSplit, isFalse);
        expect(
          vetoedRes.diagnostics.leftInnerLineDiagnostics.status,
          isNot(InnerBlackLineCandidateStatus.selected),
        );

        //    - tolerant still rejects interior panel frame (uncleanSeamCorridor)
        final panelNoise = _makeCanvas(w, h, 248, 248, 248);
        _drawTexturedContent(panelNoise, w, h, 10, 14, 138, 206, 31);
        _fillRect(panelNoise, w, h, 138, 14, 141, 206, 15, 15, 15);
        _drawTexturedContent(panelNoise, w, h, 141, 14, 155, 206, 32);
        _drawTexturedContent(panelNoise, w, h, 165, 14, 310, 206, 33);
        final tolPanel = analyzeSpreadRgba(
          rgba: panelNoise,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          tolPanel.diagnostics.primarySignal,
          SpreadAnchorSignal.gutterBand,
        );
        expect(
          tolPanel.diagnostics.leftInnerLineDiagnostics.status,
          isNot(InnerBlackLineCandidateStatus.selected),
        );
      },
    );

    test(
      'tolerant candidate avoids fixed-wing rejection while final pairing inspects the real seam interval',
      () {
        const w = 320;
        const h = 220;

        // 1. Candidate-level textured neighbor must not preempt the final tolerant pair.
        final candidateTexture = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(candidateTexture, w, h, 10, 14, 144, 206, 101);
        _fillRect(candidateTexture, w, h, 146, 12, 149, 208, 18, 18, 18);
        for (int y = 12; y < 208; y++) {
          final shade = (100 + ((y - 110).abs() * 0.18).round()).clamp(
            100,
            150,
          );
          _fillRect(
            candidateTexture,
            w,
            h,
            151,
            y,
            154,
            y + 1,
            shade,
            shade,
            shade,
          );
        }
        final candidateTextureRes = analyzeSpreadRgba(
          rgba: candidateTexture,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          candidateTextureRes
              .diagnostics
              .leftInnerLineDiagnostics
              .rejectionReason,
          isNot(InnerBlackLineRejectionReason.uncleanSeamCorridor),
        );

        // 2. The final pair for tilted edges remains a valid tolerant pairing.
        //    - strict: rejects with insufficientDarkBands
        //    - standard: accepts left, rejects right (gap in band 3..4)
        //    - tolerant: accepts both via bandShift
        final dualTilt = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(dualTilt, w, h, 10, 14, 144, 206, 93);
        _drawTexturedContent(dualTilt, w, h, 176, 14, 310, 206, 94);
        _fillRect(dualTilt, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(dualTilt, w, h, 170, 12, 173, 208, 18, 18, 18);

        final tolTilt = analyzeSpreadRgba(
          rgba: dualTilt,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(tolTilt.shouldSplit, isTrue);
        expect(tolTilt.leftEndX!, closeTo(149 / w, 1e-6));
        expect(tolTilt.rightStartX!, closeTo(173 / w, 0.02));

        // 4. The final pair uses [leftEndX, rightStartX], not a fixed ±side-wing interval.
        //    A stub confined to the left page is local and remains splittable.
        final narrowStub = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(narrowStub, w, h, 10, 14, 144, 206, 103);
        _drawTexturedContent(narrowStub, w, h, 176, 14, 310, 206, 104);
        _fillRect(narrowStub, w, h, 146, 12, 149, 208, 18, 18, 18);
        _fillRect(narrowStub, w, h, 171, 12, 174, 208, 18, 18, 18);
        for (final y in [40, 80, 120, 160, 185]) {
          _fillRect(narrowStub, w, h, 150, y, 155, y + 3, 25, 25, 25);
        }
        final narrowStubRes = analyzeSpreadRgba(
          rgba: narrowStub,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(narrowStubRes.shouldSplit, isTrue);
        expect(narrowStubRes.leftEndX!, lessThan(narrowStubRes.rightStartX!));

        //    A line that continuously touches both final boundaries is a true cross-seam bridge.
        final trueBridge = Uint8List.fromList(narrowStub);
        for (final y in [40, 80, 120, 160, 185]) {
          _fillRect(trueBridge, w, h, 142, y, 178, y + 3, 25, 25, 25);
        }
        final trueBridgeRes = analyzeSpreadRgba(
          rgba: trueBridge,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          trueBridgeRes.diagnostics.leftInnerLineDiagnostics.status,
          isNot(InnerBlackLineCandidateStatus.selected),
        );

        // Same-line downgrade negatives: fixed overlap and P94-style independent lines.
        final twoSafeSameLine = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(twoSafeSameLine, w, h, 10, 14, 144, 206, 111);
        _drawTexturedContent(twoSafeSameLine, w, h, 176, 14, 310, 206, 112);
        _fillRect(twoSafeSameLine, w, h, 155, 12, 158, 208, 18, 18, 18);
        _fillRect(twoSafeSameLine, w, h, 155, 12, 158, 208, 18, 18, 18);
        final twoSafeRes = analyzeSpreadRgba(
          rgba: twoSafeSameLine,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          twoSafeRes.diagnostics.leftInnerLineDiagnostics.rejectionReason,
          InnerBlackLineRejectionReason.expansionConflict,
        );

        final p94Independent = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(p94Independent, w, h, 10, 14, 152, 206, 113);
        _drawTexturedContent(p94Independent, w, h, 166, 14, 310, 206, 114);
        _fillRect(p94Independent, w, h, 158, 12, 159, 208, 18, 18, 18);
        _fillRect(p94Independent, w, h, 160, 12, 161, 208, 18, 18, 18);
        final p94Res = analyzeSpreadRgba(
          rgba: p94Independent,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.verticalAnchor,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          p94Res.diagnostics.leftInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.selected,
        );
        expect(
          p94Res.diagnostics.rightInnerLineDiagnostics.status,
          InnerBlackLineCandidateStatus.selected,
        );
        expect(p94Res.leftEndX!, lessThan(p94Res.rightStartX!));

        // Negative: two unsafe sides, single-column/reverse are never allowed to pass.
        final twoUnsafe = _makeCanvas(w, h, 245, 245, 245);
        _drawTexturedContent(twoUnsafe, w, h, 10, 14, 140, 206, 121);
        _drawTexturedContent(twoUnsafe, w, h, 180, 14, 310, 206, 122);
        _fillRect(twoUnsafe, w, h, 154, 12, 157, 208, 18, 18, 18);
        _fillRect(twoUnsafe, w, h, 157, 12, 160, 208, 18, 18, 18);
        for (final y in [40, 80, 120, 160, 185]) {
          _fillRect(twoUnsafe, w, h, 146, y, 168, y + 3, 25, 25, 25);
        }
        final twoUnsafeRes = analyzeSpreadRgba(
          rgba: twoUnsafe,
          width: w,
          height: h,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(
            anchorTolerance: SpreadAnchorTolerance.tolerant,
          ),
        );
        expect(
          twoUnsafeRes.diagnostics.leftInnerLineDiagnostics.status,
          isNot(InnerBlackLineCandidateStatus.selected),
        );
        expect(
          twoUnsafeRes.diagnostics.primarySignal,
          isNot(SpreadAnchorSignal.alignedEdgePair),
        );

        // Cross-page continuous horizontal / narrative / portrait-like structures
        // must remain rejected rather than being accepted as one-side asymmetry.
        for (final seed in [131, 132, 133]) {
          final crossArt = _makeCanvas(w, h, 245, 245, 245);
          _drawTexturedContent(crossArt, w, h, 10, 14, 150, 206, seed);
          _fillRect(crossArt, w, h, 154, 12, 157, 208, 18, 18, 18);
          _fillRect(crossArt, w, h, 157, 12, 160, 208, 18, 18, 18);
          for (final y in [55, 95, 135, 175]) {
            _fillRect(crossArt, w, h, 138, y, 178, y + 4, 20, 20, 20);
          }
          final crossRes = analyzeSpreadRgba(
            rgba: crossArt,
            width: w,
            height: h,
            strategy: SpreadPixelStrategy.smart,
            config: const SpreadAnalyzeConfig(
              anchorTolerance: SpreadAnchorTolerance.tolerant,
            ),
          );
          expect(
            crossRes.diagnostics.leftInnerLineDiagnostics.status,
            isNot(InnerBlackLineCandidateStatus.selected),
          );
        }
      },
    );
  });
}
