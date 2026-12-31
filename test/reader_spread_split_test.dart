import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/reader/reader.dart';

void main() {
  group('SpreadSplitDecision & SpreadPageOverride validation', () {
    test('keepOriginal always has null splitX and valid state', () {
      const decision = SpreadSplitDecision.keepOriginal(
        confidence: 0.9,
        hitSignal: 'test',
      );
      expect(decision.kind, SpreadSplitDecisionKind.keepOriginal);
      expect(decision.splitX, isNull);
      expect(decision.isValid, isTrue);
      expect(decision.isSplit, isFalse);
    });

    test('split rejects invalid splitX values in constructor', () {
      for (final invalid in [
        0.0,
        -0.1,
        1.0,
        1.2,
        double.nan,
        double.infinity,
      ]) {
        expect(
          () => SpreadSplitDecision.split(invalid),
          throwsArgumentError,
          reason: 'splitX=$invalid should throw ArgumentError',
        );
        expect(
          () => SpreadPageOverride.customSplit(invalid),
          throwsArgumentError,
          reason: 'customSplitX=$invalid should throw ArgumentError',
        );
      }

      final valid = SpreadSplitDecision.split(0.5);
      expect(valid.isValid, isTrue);
      expect(valid.isSplit, isTrue);
      expect(valid.splitX, 0.5);
    });
  });

  group('Strategy 0 & Strategy 1 pure evaluation', () {
    test(
      'Strategy 0 unconditionally keeps original even with manualOverride',
      () {
        final withoutOverride = evaluateSpreadSplitSync(
          width: 2400,
          height: 1200,
          strategy: SpreadSplitStrategy.original,
        );
        expect(withoutOverride.kind, SpreadSplitDecisionKind.keepOriginal);

        final withOverride = evaluateSpreadSplitSync(
          width: 2400,
          height: 1200,
          strategy: SpreadSplitStrategy.original,
          manualOverride: SpreadPageOverride.customSplit(0.45),
        );
        expect(withOverride.kind, SpreadSplitDecisionKind.keepOriginal);
      },
    );

    test(
      'Strategy 1 handles portrait, threshold, wide, invalid sizes, offset & clamp',
      () {
        // Portrait
        expect(
          evaluateSpreadSplitSync(
            width: 1000,
            height: 1500,
            strategy: SpreadSplitStrategy.fixedRatio,
          ).kind,
          SpreadSplitDecisionKind.keepOriginal,
        );

        // Just below threshold (1.199 < 1.2)
        expect(
          evaluateSpreadSplitSync(
            width: 1199,
            height: 1000,
            strategy: SpreadSplitStrategy.fixedRatio,
          ).kind,
          SpreadSplitDecisionKind.keepOriginal,
        );

        // At threshold (1.2 >= 1.2)
        final atThreshold = evaluateSpreadSplitSync(
          width: 1200,
          height: 1000,
          strategy: SpreadSplitStrategy.fixedRatio,
        );
        expect(atThreshold.isSplit, isTrue);
        expect(atThreshold.splitX, 0.5);

        // Wide spread with positive & negative offsets and clamping [0.2, 0.8]
        expect(
          evaluateSpreadSplitSync(
            width: 2000,
            height: 1400,
            strategy: SpreadSplitStrategy.fixedRatio,
            offset: 0.05,
          ).splitX,
          closeTo(0.55, 1e-9),
        );
        expect(
          evaluateSpreadSplitSync(
            width: 2000,
            height: 1400,
            strategy: SpreadSplitStrategy.fixedRatio,
            offset: -0.05,
          ).splitX,
          closeTo(0.45, 1e-9),
        );
        expect(
          evaluateSpreadSplitSync(
            width: 2000,
            height: 1400,
            strategy: SpreadSplitStrategy.fixedRatio,
            offset: 0.45,
          ).splitX,
          kMaxSpreadSplitRatio,
        );
        expect(
          evaluateSpreadSplitSync(
            width: 2000,
            height: 1400,
            strategy: SpreadSplitStrategy.fixedRatio,
            offset: -0.45,
          ).splitX,
          kMinSpreadSplitRatio,
        );

        // Invalid sizes
        for (final (w, h) in [
          (0.0, 1000.0),
          (1000.0, 0.0),
          (-2000.0, 1000.0),
          (double.nan, 1000.0),
          (2000.0, double.infinity),
        ]) {
          expect(
            evaluateSpreadSplitSync(
              width: w,
              height: h,
              strategy: SpreadSplitStrategy.fixedRatio,
            ).kind,
            SpreadSplitDecisionKind.keepOriginal,
          );
        }
      },
    );

    test('manualOverride takes precedence in Strategy 1/2/3', () {
      final forceOriginal = evaluateSpreadSplitSync(
        width: 2400,
        height: 1400,
        strategy: SpreadSplitStrategy.fixedRatio,
        manualOverride: const SpreadPageOverride.forceOriginal(),
      );
      expect(forceOriginal.kind, SpreadSplitDecisionKind.keepOriginal);
      expect(forceOriginal.hitSignal, 'manual_original');

      final customSplit = evaluateSpreadSplitSync(
        width: 1000,
        height: 1500, // even portrait can be manually split
        strategy: SpreadSplitStrategy.fixedRatio,
        manualOverride: SpreadPageOverride.customSplit(0.42),
      );
      expect(customSplit.isSplit, isTrue);
      expect(customSplit.splitX, 0.42);
      expect(customSplit.hitSignal, 'manual_split');

      // Strategy 2/3 without override falls back to keepOriginal in Stage 1A
      expect(
        evaluateSpreadSplitSync(
          width: 2400,
          height: 1400,
          strategy: SpreadSplitStrategy.verticalAnchor,
        ).kind,
        SpreadSplitDecisionKind.keepOriginal,
      );
      expect(
        evaluateSpreadSplitSync(
          width: 2400,
          height: 1400,
          strategy: SpreadSplitStrategy.smart,
        ).kind,
        SpreadSplitDecisionKind.keepOriginal,
      );

      // Manual overrides in Strategy 2/3
      for (final strategy in [
        SpreadSplitStrategy.verticalAnchor,
        SpreadSplitStrategy.smart,
      ]) {
        final manualOriginal = evaluateSpreadSplitSync(
          width: 2400,
          height: 1400,
          strategy: strategy,
          manualOverride: const SpreadPageOverride.forceOriginal(),
        );
        expect(manualOriginal.kind, SpreadSplitDecisionKind.keepOriginal);
        expect(manualOriginal.hitSignal, 'manual_original');

        final manualSplit = evaluateSpreadSplitSync(
          width: 1000,
          height: 1500,
          strategy: strategy,
          manualOverride: SpreadPageOverride.customSplit(0.47),
        );
        expect(manualSplit.isSplit, isTrue);
        expect(manualSplit.splitX, 0.47);
        expect(manualSplit.hitSignal, 'manual_split');
      }
    });
  });

  group('Split reading order resolution', () {
    test('resolves LTR, RTL, and vertical modes with auto & manual order', () {
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.galleryLeftToRight,
          SpreadSplitOrder.auto,
        ),
        isFalse,
      );
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.continuousLeftToRight,
          SpreadSplitOrder.auto,
        ),
        isFalse,
      );
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.galleryRightToLeft,
          SpreadSplitOrder.auto,
        ),
        isTrue,
      );
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.continuousRightToLeft,
          SpreadSplitOrder.auto,
        ),
        isTrue,
      );
      // Vertical modes default to RTL
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.galleryTopToBottom,
          SpreadSplitOrder.auto,
        ),
        isTrue,
      );
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.continuousTopToBottom,
          SpreadSplitOrder.auto,
        ),
        isTrue,
      );

      // Manual overrides
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.continuousTopToBottom,
          SpreadSplitOrder.leftToRight,
        ),
        isFalse,
      );
      expect(
        resolveSpreadSplitRightToLeft(
          ReaderMode.galleryLeftToRight,
          SpreadSplitOrder.rightToLeft,
        ),
        isTrue,
      );
    });
  });

  group('DisplayScreen & computeVisibleScreensPipeline spread split', () {
    test('DisplayScreen.fromFragments validates fragments and cropRects', () {
      expect(() => DisplayScreen.fromFragments([]), throwsArgumentError);
      expect(
        () => DisplayScreen.fromFragments([
          const DisplayScreenFragment(rawImageIndex: -1),
        ]),
        throwsArgumentError,
      );
      expect(
        () => DisplayScreen.fromFragments([
          const DisplayScreenFragment(rawImageIndex: 0, subPageIndex: -1),
        ]),
        throwsArgumentError,
      );
      for (final invalidRect in [
        Rect.zero,
        const Rect.fromLTWH(-0.1, 0, 0.5, 1),
        const Rect.fromLTWH(0.6, 0, 0.5, 1),
        const Rect.fromLTWH(0, 0, -0.5, 1),
        const Rect.fromLTWH(double.nan, 0, 0.5, 1),
      ]) {
        expect(
          () => DisplayScreen.fromFragments([
            DisplayScreenFragment(rawImageIndex: 0, cropRect: invalidRect),
          ]),
          throwsArgumentError,
          reason: 'cropRect=$invalidRect should throw ArgumentError',
        );
      }
    });

    test(
      'const DisplayScreen preserves legacy compatibility and fragments',
      () {
        const legacy = DisplayScreen([2, 3]);
        expect(legacy.rawImageIndices, [2, 3]);
        expect(legacy.hasCrop, isFalse);
        expect(legacy.fragments, [
          const DisplayScreenFragment(
            rawImageIndex: 2,
            cropRect: null,
            subPageIndex: 0,
          ),
          const DisplayScreenFragment(
            rawImageIndex: 3,
            cropRect: null,
            subPageIndex: 0,
          ),
        ]);
      },
    );

    test(
      'pipeline expands mixed unsplit and split pages in LTR and RTL order',
      () {
        final decisions = <int, SpreadSplitDecision>{
          1: SpreadSplitDecision.split(0.48),
        };

        final ltrScreens = computeVisibleScreensPipeline(
          totalImages: 3,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: decisions,
          splitRightToLeft: false,
        );

        expect(ltrScreens.length, 4);
        expect(ltrScreens[0].rawImageIndices, [0]);
        expect(ltrScreens[0].hasCrop, isFalse);

        expect(ltrScreens[1].rawImageIndices, [1]);
        expect(ltrScreens[1].hasCrop, isTrue);
        expect(ltrScreens[1].fragments.single.subPageIndex, 0);
        expect(
          ltrScreens[1].fragments.single.cropRect,
          const Rect.fromLTWH(0.0, 0.0, 0.48, 1.0),
        );

        expect(ltrScreens[2].rawImageIndices, [1]);
        expect(ltrScreens[2].hasCrop, isTrue);
        expect(ltrScreens[2].fragments.single.subPageIndex, 1);
        expect(
          ltrScreens[2].fragments.single.cropRect!.left,
          closeTo(0.48, 1e-9),
        );
        expect(
          ltrScreens[2].fragments.single.cropRect!.width,
          closeTo(0.52, 1e-9),
        );

        expect(ltrScreens[3].rawImageIndices, [2]);
        expect(ltrScreens[3].hasCrop, isFalse);

        // RTL order: right half first (subPageIndex 0), left half second (subPageIndex 1)
        final rtlScreens = computeVisibleScreensPipeline(
          totalImages: 3,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: decisions,
          splitRightToLeft: true,
        );

        expect(rtlScreens.length, 4);
        expect(rtlScreens[1].fragments.single.subPageIndex, 0);
        expect(
          rtlScreens[1].fragments.single.cropRect!.left,
          closeTo(0.48, 1e-9),
        );
        expect(rtlScreens[2].fragments.single.subPageIndex, 1);
        expect(
          rtlScreens[2].fragments.single.cropRect,
          const Rect.fromLTWH(0.0, 0.0, 0.48, 1.0),
        );
      },
    );

    test(
      'inner inset applies only to split decisions across gap and equal-boundary geometries',
      () {
        final p97 = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {
            0: SpreadSplitDecision.splitRange(
              leftEndX: 0.494,
              rightStartX: 0.519,
            ),
          },
          leftInset: 0.05,
          rightInset: 0.05,
        );
        // P97 is two split screens; verify both independent inset rectangles.

        // P97 is two split screens; verify both independent inset rectangles.
        expect(p97.length, 2);
        expect(p97[0].fragments.single.cropRect!.right, closeTo(0.444, 1e-9));
        expect(p97[1].fragments.single.cropRect!.left, closeTo(0.569, 1e-9));
        expect(p97[0].fragments.single.cropRect!.width, greaterThan(0));
        expect(p97[1].fragments.single.cropRect!.width, greaterThan(0));

        for (final pair in const [(0.480, 0.480), (0.466, 0.466)]) {
          final equal = computeVisibleScreensPipeline(
            totalImages: 1,
            skipFront: 0,
            skipEnd: 0,
            tempShowAllPages: false,
            isContinuous: false,
            imagesPerPage: 1,
            showSingleImageOnFirstPage: false,
            combinationFilterMode: 'strict',
            splitDecisions: {
              0: SpreadSplitDecision.splitRange(
                leftEndX: pair.$1,
                rightStartX: pair.$2,
              ),
            },
            leftInset: 0.02,
            rightInset: 0.02,
          );
          expect(equal.length, 2);
          expect(
            equal[0].fragments.single.cropRect!.right,
            closeTo(pair.$1 - 0.02, 1e-9),
          );
          expect(
            equal[1].fragments.single.cropRect!.left,
            closeTo(pair.$2 + 0.02, 1e-9),
          );
          expect(
            equal[0].fragments.single.cropRect!.right,
            lessThan(equal[1].fragments.single.cropRect!.left),
          );
        }

        final smallGap = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {
            0: SpreadSplitDecision.splitRange(
              leftEndX: 0.497,
              rightStartX: 0.500,
            ),
            1: SpreadSplitDecision.keepOriginal(),
          },
          leftInset: 0.05,
          rightInset: 0.05,
        );
        expect(smallGap.length, 2);
        expect(smallGap[0].fragments.single.cropRect!.right, 0.447);
        expect(smallGap[1].fragments.single.cropRect!.left, 0.550);

        final keep = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {0: SpreadSplitDecision.keepOriginal()},
          leftInset: 0.05,
          rightInset: 0.05,
        );
        expect(keep.length, 1);
        expect(keep.single.hasCrop, isFalse);
      },
    );

    test('inset pipeline settings do not alter analysis decision state', () {
      final decisions = {
        0: SpreadSplitDecision.splitRange(leftEndX: 0.48, rightStartX: 0.52),
      };
      final noInset = computeVisibleScreensPipeline(
        totalImages: 1,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: decisions,
        leftInset: 0,
        rightInset: 0,
      );
      final inset = computeVisibleScreensPipeline(
        totalImages: 1,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: decisions,
        leftInset: 0.02,
        rightInset: 0.02,
      );
      expect(noInset.length, 2);
      expect(inset.length, 2);
      expect(decisions[0]!.leftEndX, 0.48);
      expect(decisions[0]!.rightStartX, 0.52);
      expect(inset[0].fragments.single.cropRect!.right, closeTo(0.46, 1e-9));
      expect(inset[1].fragments.single.cropRect!.left, closeTo(0.54, 1e-9));
    });

    test(
      'right-side inset all-or-nothing fallback and visible page count remain stable',
      () {
        final rightInvalid = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {
            0: SpreadSplitDecision.splitRange(
              leftEndX: 0.97,
              rightStartX: 0.98,
            ),
          },
          leftInset: 0.01,
          rightInset: 0.05,
        );
        expect(rightInvalid.length, 2);
        expect(
          rightInvalid[0].fragments.single.cropRect!.width,
          closeTo(0.97, 1e-9),
        );
        expect(
          rightInvalid[1].fragments.single.cropRect!.left,
          closeTo(0.98, 1e-9),
        );

        final noInset = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {
            0: SpreadSplitDecision.splitRange(
              leftEndX: 0.97,
              rightStartX: 0.98,
            ),
          },
          leftInset: 0,
          rightInset: 0,
        );
        expect(noInset.length, 2);
        expect(noInset.length, rightInvalid.length);
      },
    );

    test(
      'fallbackAnchor signals and keepOriginal use the same split/inset pipeline',
      () {
        for (final signal in const [
          SpreadAnchorSignal.alignedEdgePair,
          SpreadAnchorSignal.gutterBand,
          SpreadAnchorSignal.bindingShadow,
          SpreadAnchorSignal.bookSpineBoundary,
          SpreadAnchorSignal.singleEdgeWithMargin,
        ]) {
          final result = SpreadPixelAnalysisResult.split(
            leftEndX: 0.491,
            rightStartX: 0.493,
            diagnostics: SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.skipping,
              confidence: 0.9,
              spreadContinuityRisk: 0.1,
              safetyScore: 0.9,
              primarySignal: signal,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
          final decision = SpreadSplitDecision.fromPixelAnalysis(result);
          expect(decision.isSplit, isTrue, reason: signal.wireName);
          final screens = computeVisibleScreensPipeline(
            totalImages: 1,
            skipFront: 0,
            skipEnd: 0,
            tempShowAllPages: false,
            isContinuous: false,
            imagesPerPage: 1,
            showSingleImageOnFirstPage: false,
            combinationFilterMode: 'strict',
            splitDecisions: {0: decision},
            leftInset: 0.01,
            rightInset: 0.015,
          );
          expect(screens.length, 2, reason: signal.wireName);
          expect(
            screens[0].fragments.single.cropRect!.right,
            closeTo(0.481, 1e-9),
          );
          expect(
            screens[1].fragments.single.cropRect!.left,
            closeTo(0.508, 1e-9),
          );
        }

        final keepDecision = SpreadSplitDecision.keepOriginal(
          confidence: 1.0,
          hitSignal: 'manual_original',
        );
        final keepScreens = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {0: keepDecision},
          leftInset: 0.05,
          rightInset: 0.05,
        );
        expect(keepScreens.length, 1);
        expect(keepScreens.single.hasCrop, isFalse);
      },
    );

    test('P95 geometry and RTL/LTR physical crop equality', () {
      final decision = SpreadSplitDecision.splitRange(
        leftEndX: 0.491406,
        rightStartX: 0.492969,
      );
      final ltr = computeVisibleScreensPipeline(
        totalImages: 1,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: {0: decision},
        splitRightToLeft: false,
        leftInset: 0.01,
        rightInset: 0.015,
      );
      final rtl = computeVisibleScreensPipeline(
        totalImages: 1,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: {0: decision},
        splitRightToLeft: true,
        leftInset: 0.01,
        rightInset: 0.015,
      );
      expect(ltr.length, 2);
      expect(rtl.length, 2);
      expect(
        ltr[0].fragments.single.cropRect,
        rtl[1].fragments.single.cropRect,
      );
      expect(
        ltr[1].fragments.single.cropRect,
        rtl[0].fragments.single.cropRect,
      );
      expect(ltr[0].fragments.single.cropRect!.right, closeTo(0.481406, 1e-9));
      expect(ltr[1].fragments.single.cropRect!.left, closeTo(0.507969, 1e-9));
    });

    test('customSplitX plus inset uses the same split pipeline', () {
      final custom = evaluateSpreadSplitSync(
        width: 320,
        height: 220,
        strategy: SpreadSplitStrategy.fixedRatio,
        offset: 0.0,
        manualOverride: SpreadPageOverride.customSplit(0.47),
      );
      expect(custom.isSplit, isTrue);
      final screens = computeVisibleScreensPipeline(
        totalImages: 1,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: {0: custom},
        leftInset: 0.02,
        rightInset: 0.03,
      );
      expect(screens.length, 2);
      expect(screens[0].fragments.single.cropRect!.right, closeTo(0.45, 1e-9));
      expect(screens[1].fragments.single.cropRect!.left, closeTo(0.50, 1e-9));
    });

    test(
      'inner inset all-or-nothing fallback rejects non-positive or out-of-range rectangles',
      () {
        final invalid = computeVisibleScreensPipeline(
          totalImages: 1,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: {
            0: SpreadSplitDecision.splitRange(
              leftEndX: 0.01,
              rightStartX: 0.02,
            ),
          },
          leftInset: 0.05,
          rightInset: 0.05,
        );
        expect(invalid.length, 2);
        expect(
          invalid[0].fragments.single.cropRect!.width,
          closeTo(0.01, 1e-9),
        );
        expect(invalid[1].fragments.single.cropRect!.left, closeTo(0.02, 1e-9));
      },
    );

    test(
      'filtered pages are not split and imagesPerPage > 1 ignores splitDecisions',
      () {
        final decisions = <int, SpreadSplitDecision>{
          0: SpreadSplitDecision.split(0.5),
          1: SpreadSplitDecision.split(0.5),
        };

        // skipFront = 1 filters raw index 0 before split
        final filtered = computeVisibleScreensPipeline(
          totalImages: 3,
          skipFront: 1,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: true,
          imagesPerPage: 1,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: decisions,
        );
        expect(filtered.map((s) => s.rawImageIndices).toList(), [
          [1],
          [1],
          [2],
        ]);

        // imagesPerPage = 2 (gallery) ignores splitDecisions
        final multiPage = computeVisibleScreensPipeline(
          totalImages: 4,
          skipFront: 0,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 2,
          showSingleImageOnFirstPage: false,
          combinationFilterMode: 'strict',
          splitDecisions: decisions,
        );
        expect(multiPage.length, 2);
        expect(multiPage[0].rawImageIndices, [0, 1]);
        expect(multiPage[0].hasCrop, isFalse);
        expect(multiPage[1].rawImageIndices, [2, 3]);
      },
    );

    test('computeRelocationScreenIndex distinguishes subPageIndex 0 and 1', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 3,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        combinationFilterMode: 'strict',
        splitDecisions: {1: SpreadSplitDecision.split(0.5)},
      );

      // Screen 1 -> [0], Screen 2 -> [1] sub 0, Screen 3 -> [1] sub 1, Screen 4 -> [2]
      expect(
        computeRelocationScreenIndex(screens, [1], targetSubPageIndex: 0),
        2,
      );
      expect(
        computeRelocationScreenIndex(screens, [1], targetSubPageIndex: 1),
        3,
      );
      // Fallback when targetSubPageIndex is omitted or not present
      expect(computeRelocationScreenIndex(screens, [1]), 2);
      expect(
        computeRelocationScreenIndex(screens, [0], targetSubPageIndex: 1),
        1,
      );
    });
  });

  group('Appdata spread split settings defaults & read/write', () {
    test('default values and comic/global reader setting overrides', () {
      expect(appdata.settings['spreadSplitStrategy'], 0);
      expect(appdata.settings['spreadSplitOrder'], 0);
      expect(appdata.settings['spreadSplitOffset'], 0.0);
      expect(appdata.settings['spreadSplitLeftInset'], 0.0);
      expect(appdata.settings['spreadSplitRightInset'], 0.0);
      expect(appdata.settings['spreadSplitAspectRatioThreshold'], 1.2);

      const cid = 'test_comic_spread';
      const source = 'test_source_spread';
      addTearDown(
        () => appdata.settings.resetComicReaderSettings('$cid@$source'),
      );

      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitStrategy'),
        0,
      );

      appdata.settings.setEnabledComicSpecificSettings(cid, source, true);
      appdata.settings.setReaderSetting(cid, source, 'spreadSplitStrategy', 1);
      appdata.settings.setReaderSetting(
        cid,
        source,
        'spreadSplitOffset',
        -0.05,
      );
      appdata.settings.setReaderSetting(
        cid,
        source,
        'spreadSplitLeftInset',
        0.025,
      );
      appdata.settings.setReaderSetting(
        cid,
        source,
        'spreadSplitRightInset',
        0.0125,
      );

      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitStrategy'),
        1,
      );
      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitOffset'),
        -0.05,
      );
      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitLeftInset'),
        0.025,
      );
      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitRightInset'),
        0.0125,
      );
      expect(
        appdata.settings.getReaderSetting(cid, source, 'spreadSplitOrder'),
        0,
      );
    });
  });
}
