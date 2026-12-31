import 'dart:math' as math;
import 'dart:typed_data';

/// Strategy mode for the pure-Dart pixel spread analyzer (Stage 2+).
enum SpreadPixelStrategy { verticalAnchor, smart }

/// Tolerance preset for inner page-edge black line anchor detection.
enum SpreadAnchorTolerance { strict, standard, tolerant }

/// Three-state result used only by the tolerant same-line downgrade path.
enum _TolerantDowngradeState { safe, unsafe, notEvaluated }

/// Detection outcome status for a single side's inner black line candidate.
enum InnerBlackLineCandidateStatus {
  noneDetected,
  detectedButRejected,
  passedNotSelected,
  selected,
}

/// Concrete rejection reason when an inner black line candidate is rejected.
enum InnerBlackLineRejectionReason {
  none,
  widthExceeded,
  edgePolarityMismatch,
  highHorizontalCrossing,
  uncleanSeamCorridor,
  insufficientDarkBands,
  excessiveBandDispersion,
  lowCandidateScore,
  expansionConflict,
  uncleanCombinedSeam,
  partnerIncompatible,
}

/// Structured per-side diagnostics from the actual inner black line detector.
class InnerBlackLineSideDiagnostics {
  final InnerBlackLineCandidateStatus status;
  final InnerBlackLineRejectionReason rejectionReason;
  final double? candidateX;
  final double? expandedX;
  final double? preExpansionX;
  final int? expansionStartCol;
  final int? expansionEndCol;
  final int? expansionCols;
  final int? expansionDirection;
  final List<String> bandAnnotationExtents;
  final int? mergedFromBandIndex;
  final double? conflictLEnd;
  final double? conflictRStart;
  final double? conflictDifference;
  final bool? conflictPreexistingOverlap;
  final int? lineStart;
  final int? lineEnd;
  final List<String> bandSegmentDetails;
  final bool? finalIntervalOverlap;
  final int? overlappingBandCount;
  final double? score;
  final List<int?> bandOffsets;
  final int matchedBands;
  final int totalBands;

  const InnerBlackLineSideDiagnostics({
    this.status = InnerBlackLineCandidateStatus.noneDetected,
    this.rejectionReason = InnerBlackLineRejectionReason.none,
    this.candidateX,
    this.expandedX,
    this.preExpansionX,
    this.expansionStartCol,
    this.expansionEndCol,
    this.expansionCols,
    this.expansionDirection,
    this.bandAnnotationExtents = const [],
    this.mergedFromBandIndex,
    this.conflictLEnd,
    this.conflictRStart,
    this.conflictDifference,
    this.conflictPreexistingOverlap,
    this.lineStart,
    this.lineEnd,
    this.bandSegmentDetails = const [],
    this.finalIntervalOverlap,
    this.overlappingBandCount,
    this.score,
    this.bandOffsets = const [],
    this.matchedBands = 0,
    this.totalBands = 0,
  });

  InnerBlackLineSideDiagnostics copyWith({
    InnerBlackLineCandidateStatus? status,
    InnerBlackLineRejectionReason? rejectionReason,
    double? conflictLEnd,
    double? conflictRStart,
    double? conflictDifference,
    bool? conflictPreexistingOverlap,
    int? lineStart,
    int? lineEnd,
    List<String>? bandSegmentDetails,
    bool? finalIntervalOverlap,
    int? overlappingBandCount,
  }) {
    return InnerBlackLineSideDiagnostics(
      status: status ?? this.status,
      rejectionReason: rejectionReason ?? this.rejectionReason,
      candidateX: candidateX,
      expandedX: expandedX,
      preExpansionX: preExpansionX,
      expansionStartCol: expansionStartCol,
      expansionEndCol: expansionEndCol,
      expansionCols: expansionCols,
      expansionDirection: expansionDirection,
      bandAnnotationExtents: bandAnnotationExtents,
      mergedFromBandIndex: mergedFromBandIndex,
      conflictLEnd: conflictLEnd ?? this.conflictLEnd,
      conflictRStart: conflictRStart ?? this.conflictRStart,
      conflictDifference: conflictDifference ?? this.conflictDifference,
      conflictPreexistingOverlap:
          conflictPreexistingOverlap ?? this.conflictPreexistingOverlap,
      lineStart: lineStart ?? this.lineStart,
      lineEnd: lineEnd ?? this.lineEnd,
      bandSegmentDetails: bandSegmentDetails ?? this.bandSegmentDetails,
      finalIntervalOverlap: finalIntervalOverlap ?? this.finalIntervalOverlap,
      overlappingBandCount: overlappingBandCount ?? this.overlappingBandCount,
      score: score,
      bandOffsets: bandOffsets,
      matchedBands: matchedBands,
      totalBands: totalBands,
    );
  }
}

/// Heuristic structural classification of a page based on aspect ratio and
/// low-resolution pixel cues.
enum SpreadStructureClass {
  normalSinglePage,
  probableDoubleSpread,
  wideContinuousSpread,
  unknownWideImage,
}

/// Spatial relationship between the left page's right edge ([leftEndX]) and the
/// right page's left edge ([rightStartX]).
enum SpreadRegionRelation { none, abutting, overlapping, skipping }

/// Primary anchor signal supporting a split candidate.
enum SpreadAnchorSignal {
  none('none'),
  gutterBand('gutter_band'),
  bindingShadow('binding_shadow'),
  alignedEdgePair('aligned_edge_pair'),
  singleEdgeWithMargin('single_edge_with_margin'),
  bookSpineBoundary('book_spine_boundary');

  final String wireName;
  const SpreadAnchorSignal(this.wireName);
}

/// Explicit reason why a split candidate was rejected or fell back to original.
enum SpreadRejectionReason {
  none,
  normalSinglePage,
  continuousSpreadRisk,
  unknownWideImage,
  insufficientAnchorEvidence,
  invalidBoundaryPair,
  overlapLimitExceeded,
  skipGapLimitExceeded,
  safetyVetoCrossEdge,
  safetyVetoContinuity,
  lowConfidenceFallback,
  invalidInput,
}

/// Immutable configuration centralizing all heuristic and safety thresholds.
class SpreadAnalyzeConfig {
  final double minAspectRatio;
  final double strongSinglePageAspectMax;
  final double candidateSearchMinX;
  final double candidateSearchMaxX;
  final double centerPriorStart;
  final double centerPriorEnd;
  final double centerPriorWeight;
  final int numVerticalBands;
  final double verticalTrimTop;
  final double verticalTrimBottom;

  final double whiteGutterBrightnessMin;
  final double whiteGutterStdMax;
  final double whiteGutterMinWidth;
  final double whiteGutterNormalMaxWidth;

  final double darkBindingBrightnessMax;
  final double darkBindingStdMax;
  final double darkBindingMinWidth;
  final double darkBindingMaxWidth;

  final double edgeGradientThreshold;
  final double edgeAlignmentToleranceRatio;
  final double minAlignedBandsRatio;

  final double blackBorderExpandMargin;
  final double maxAllowedOverlap;
  final double maxAllowedSkipGap;
  final bool preserveBookSpine;
  final SpreadAnchorTolerance anchorTolerance;

  final double strategy2MinConfidence;
  final double strategy3MinConfidence;
  final double strategy3MaxContinuityRisk;
  final double strategy3MaxCrossEdgeRatio;
  final double strategy3MaxForegroundRatio;

  const SpreadAnalyzeConfig({
    this.minAspectRatio = 1.20,
    this.strongSinglePageAspectMax = 1.28,
    this.candidateSearchMinX = 0.22,
    this.candidateSearchMaxX = 0.78,
    this.centerPriorStart = 0.44,
    this.centerPriorEnd = 0.56,
    this.centerPriorWeight = 0.14,
    this.numVerticalBands = 6,
    this.verticalTrimTop = 0.05,
    this.verticalTrimBottom = 0.95,
    this.whiteGutterBrightnessMin = 205.0,
    this.whiteGutterStdMax = 18.0,
    this.whiteGutterMinWidth = 0.008,
    this.whiteGutterNormalMaxWidth = 0.06,
    this.darkBindingBrightnessMax = 92.0,
    this.darkBindingStdMax = 24.0,
    this.darkBindingMinWidth = 0.008,
    this.darkBindingMaxWidth = 0.06,
    this.edgeGradientThreshold = 26.0,
    this.edgeAlignmentToleranceRatio = 0.015,
    this.minAlignedBandsRatio = 0.50,
    this.blackBorderExpandMargin = 0.006,
    this.maxAllowedOverlap = 0.025,
    this.maxAllowedSkipGap = 0.09,
    this.preserveBookSpine = true,
    this.anchorTolerance = SpreadAnchorTolerance.standard,
    this.strategy2MinConfidence = 0.42,
    this.strategy3MinConfidence = 0.55,
    this.strategy3MaxContinuityRisk = 0.52,
    this.strategy3MaxCrossEdgeRatio = 0.38,
    this.strategy3MaxForegroundRatio = 0.58,
  });
}

/// Structured diagnostics emitted alongside every pixel analysis result.
class SpreadPixelAnalysisDiagnostics {
  final SpreadStructureClass structureClass;
  final double? candidateLeftEndX;
  final double? candidateRightStartX;
  final SpreadRegionRelation regionRelation;
  final double confidence;
  final double spreadContinuityRisk;
  final double safetyScore;
  final SpreadAnchorSignal primarySignal;
  final SpreadAnchorSignal? leftBoundarySignal;
  final SpreadAnchorSignal? rightBoundarySignal;
  final SpreadRejectionReason rejectionReason;
  final double crossEdgeRatio;
  final double centerForegroundRatio;
  final double continuityCorrelation;
  final InnerBlackLineSideDiagnostics leftInnerLineDiagnostics;
  final InnerBlackLineSideDiagnostics rightInnerLineDiagnostics;

  const SpreadPixelAnalysisDiagnostics({
    required this.structureClass,
    this.candidateLeftEndX,
    this.candidateRightStartX,
    required this.regionRelation,
    required this.confidence,
    required this.spreadContinuityRisk,
    required this.safetyScore,
    required this.primarySignal,
    this.leftBoundarySignal,
    this.rightBoundarySignal,
    required this.rejectionReason,
    this.crossEdgeRatio = 0.0,
    this.centerForegroundRatio = 0.0,
    this.continuityCorrelation = 0.0,
    this.leftInnerLineDiagnostics = const InnerBlackLineSideDiagnostics(),
    this.rightInnerLineDiagnostics = const InnerBlackLineSideDiagnostics(),
  });

  @override
  String toString() =>
      'SpreadPixelAnalysisDiagnostics(class: $structureClass, rel: $regionRelation, '
      'cand: ($candidateLeftEndX, $candidateRightStartX), conf: ${confidence.toStringAsFixed(2)}, '
      'risk: ${spreadContinuityRisk.toStringAsFixed(2)}, signal: ${primarySignal.wireName}, '
      'reason: $rejectionReason)';
}

/// Pure-Dart result of pixel-level spread analysis.
class SpreadPixelAnalysisResult {
  final bool shouldSplit;
  final double? leftEndX;
  final double? rightStartX;
  final SpreadPixelAnalysisDiagnostics diagnostics;

  const SpreadPixelAnalysisResult._({
    required this.shouldSplit,
    this.leftEndX,
    this.rightStartX,
    required this.diagnostics,
  });

  const SpreadPixelAnalysisResult.keepOriginal({
    required SpreadPixelAnalysisDiagnostics diagnostics,
  }) : this._(
         shouldSplit: false,
         leftEndX: null,
         rightStartX: null,
         diagnostics: diagnostics,
       );

  const SpreadPixelAnalysisResult.split({
    required double leftEndX,
    required double rightStartX,
    required SpreadPixelAnalysisDiagnostics diagnostics,
  }) : this._(
         shouldSplit: true,
         leftEndX: leftEndX,
         rightStartX: rightStartX,
         diagnostics: diagnostics,
       );
}

class _BoundaryCandidate {
  final double leftEndX;
  final double rightStartX;
  final double anchorScore;
  final SpreadAnchorSignal primarySignal;
  final SpreadAnchorSignal leftSignal;
  final SpreadAnchorSignal rightSignal;
  final bool isStructuralSpineOrShadow;
  final bool usesLeftInnerLine;
  final bool usesRightInnerLine;

  const _BoundaryCandidate({
    required this.leftEndX,
    required this.rightStartX,
    required this.anchorScore,
    required this.primarySignal,
    required this.leftSignal,
    required this.rightSignal,
    this.isStructuralSpineOrShadow = false,
    this.usesLeftInnerLine = false,
    this.usesRightInnerLine = false,
  });
}

class _ColumnStats {
  final Float64List mean;
  final Float64List std;
  final Float64List fallEdge;
  final Float64List riseEdge;
  final Float64List horizCross;
  final Float64List vertGrad;
  final List<Float64List> bandMean;
  final List<Float64List> bandStd;
  final List<Float64List> bandFall;
  final List<Float64List> bandRise;

  const _ColumnStats({
    required this.mean,
    required this.std,
    required this.fallEdge,
    required this.riseEdge,
    required this.horizCross,
    required this.vertGrad,
    required this.bandMean,
    required this.bandStd,
    required this.bandFall,
    required this.bandRise,
  });
}

SpreadRegionRelation _classifyRelation(double leftEndX, double rightStartX) {
  const eps = 1e-4;
  if ((leftEndX - rightStartX).abs() <= eps) {
    return SpreadRegionRelation.abutting;
  }
  if (leftEndX > rightStartX) {
    return SpreadRegionRelation.overlapping;
  }
  return SpreadRegionRelation.skipping;
}

/// Pure-Dart pixel analysis entry point for Strategy 2 (vertical anchor) and
/// Strategy 3 (smart spread split).
///
/// Requires [rgba] in tightly packed RGBA8888 layout (`width * height * 4`
/// bytes minimum). Never touches Flutter or `dart:ui`, and is safe to run in a
/// background `Isolate`.
SpreadPixelAnalysisResult analyzeSpreadRgba({
  required Uint8List rgba,
  required int width,
  required int height,
  required SpreadPixelStrategy strategy,
  SpreadAnalyzeConfig config = const SpreadAnalyzeConfig(),
}) {
  if (width < 16 || height < 16 || rgba.length < width * height * 4) {
    return const SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.unknownWideImage,
        regionRelation: SpreadRegionRelation.none,
        confidence: 0.0,
        spreadContinuityRisk: 0.0,
        safetyScore: 1.0,
        primarySignal: SpreadAnchorSignal.none,
        rejectionReason: SpreadRejectionReason.invalidInput,
      ),
    );
  }

  final aspect = width / height;
  if (aspect < config.minAspectRatio) {
    return const SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.normalSinglePage,
        regionRelation: SpreadRegionRelation.none,
        confidence: 0.0,
        spreadContinuityRisk: 0.0,
        safetyScore: 1.0,
        primarySignal: SpreadAnchorSignal.none,
        rejectionReason: SpreadRejectionReason.normalSinglePage,
      ),
    );
  }

  final luma = _computeLuminance(rgba, width, height);
  final stats = _computeColumnStats(luma, width, height, config);

  final xMin = (width * config.candidateSearchMinX).round().clamp(2, width - 3);
  final xMax = (width * config.candidateSearchMaxX).round().clamp(
    xMin + 1,
    width - 3,
  );

  final candidates = <_BoundaryCandidate>[];
  _collectGutterCandidates(stats, width, xMin, xMax, config, candidates);
  _collectBindingShadowCandidates(stats, width, xMin, xMax, config, candidates);
  _collectBookSpineCandidates(stats, width, xMin, xMax, config, candidates);
  _collectAlignedEdgePairCandidates(
    stats,
    width,
    xMin,
    xMax,
    config,
    candidates,
  );
  _collectSingleEdgeWithMarginCandidates(
    stats,
    width,
    xMin,
    xMax,
    config,
    candidates,
  );
  final innerDiag = _collectInnerBlackLineCandidates(
    luma,
    stats,
    width,
    height,
    xMin,
    xMax,
    config,
    candidates,
  );
  final leftInnerRaw = innerDiag.left;
  final rightInnerRaw = innerDiag.right;

  InnerBlackLineSideDiagnostics finalizeInnerDiag(
    InnerBlackLineSideDiagnostics raw, {
    required bool usedInSelectedSplit,
  }) {
    if (usedInSelectedSplit &&
        raw.status == InnerBlackLineCandidateStatus.passedNotSelected) {
      return raw.copyWith(status: InnerBlackLineCandidateStatus.selected);
    }
    return raw;
  }

  if (candidates.isEmpty) {
    // Check if image is a continuous wide artwork (cross-edge energy in center)
    // vs flat/low-evidence image.
    final centerRisk = _evaluateContinuityMetrics(
      rgba: rgba,
      luma: luma,
      stats: stats,
      width: width,
      height: height,
      leftEndX: 0.5,
      rightStartX: 0.5,
      config: config,
    );
    final isBorderlineSingle = aspect <= config.strongSinglePageAspectMax;
    final isContinuousWide =
        !isBorderlineSingle &&
        (centerRisk.crossEdgeRatio >= config.strategy3MaxCrossEdgeRatio ||
            centerRisk.continuityRisk >= config.strategy3MaxContinuityRisk);
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: isBorderlineSingle
            ? SpreadStructureClass.normalSinglePage
            : (isContinuousWide
                  ? SpreadStructureClass.wideContinuousSpread
                  : SpreadStructureClass.unknownWideImage),
        regionRelation: SpreadRegionRelation.none,
        confidence: 0.0,
        spreadContinuityRisk: centerRisk.continuityRisk,
        safetyScore: 1.0 - centerRisk.continuityRisk,
        primarySignal: SpreadAnchorSignal.none,
        rejectionReason: isBorderlineSingle
            ? SpreadRejectionReason.normalSinglePage
            : (isContinuousWide
                  ? SpreadRejectionReason.continuousSpreadRisk
                  : SpreadRejectionReason.insufficientAnchorEvidence),
        crossEdgeRatio: centerRisk.crossEdgeRatio,
        centerForegroundRatio: centerRisk.foregroundRatio,
        continuityCorrelation: centerRisk.correlation,
        leftInnerLineDiagnostics: leftInnerRaw,
        rightInnerLineDiagnostics: rightInnerRaw,
      ),
    );
  }

  // Pick candidate with highest combined score (anchorScore + soft center prior).
  _BoundaryCandidate best = candidates.first;
  double bestTotalScore = -1.0;
  for (final cand in candidates) {
    final midX = (cand.leftEndX + cand.rightStartX) * 0.5;
    final prior = _computeCenterPrior(midX, config);
    final total = cand.anchorScore + config.centerPriorWeight * prior;
    if (total > bestTotalScore) {
      bestTotalScore = total;
      best = cand;
    }
  }

  final leftEndX = best.leftEndX;
  final rightStartX = best.rightStartX;
  final relation = _classifyRelation(leftEndX, rightStartX);
  final metrics = _evaluateContinuityMetrics(
    rgba: rgba,
    luma: luma,
    stats: stats,
    width: width,
    height: height,
    leftEndX: leftEndX,
    rightStartX: rightStartX,
    config: config,
  );
  final safetyScore = (1.0 - metrics.continuityRisk).clamp(0.0, 1.0);
  final confidence = best.anchorScore.clamp(0.0, 1.0);

  final leftDiagKeep = leftInnerRaw;
  final rightDiagKeep = rightInnerRaw;

  // Geometric validity check.
  if (!leftEndX.isFinite ||
      !rightStartX.isFinite ||
      leftEndX <= 0.0 ||
      leftEndX >= 1.0 ||
      rightStartX <= 0.0 ||
      rightStartX >= 1.0) {
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.unknownWideImage,
        candidateLeftEndX: leftEndX,
        candidateRightStartX: rightStartX,
        regionRelation: SpreadRegionRelation.none,
        confidence: confidence,
        spreadContinuityRisk: metrics.continuityRisk,
        safetyScore: safetyScore,
        primarySignal: best.primarySignal,
        leftBoundarySignal: best.leftSignal,
        rightBoundarySignal: best.rightSignal,
        rejectionReason: SpreadRejectionReason.invalidBoundaryPair,
        crossEdgeRatio: metrics.crossEdgeRatio,
        centerForegroundRatio: metrics.foregroundRatio,
        continuityCorrelation: metrics.correlation,
        leftInnerLineDiagnostics: leftDiagKeep,
        rightInnerLineDiagnostics: rightDiagKeep,
      ),
    );
  }

  // Overlap / skip gap limit enforcement.
  if (leftEndX > rightStartX &&
      (leftEndX - rightStartX) > config.maxAllowedOverlap) {
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.unknownWideImage,
        candidateLeftEndX: leftEndX,
        candidateRightStartX: rightStartX,
        regionRelation: relation,
        confidence: confidence,
        spreadContinuityRisk: metrics.continuityRisk,
        safetyScore: safetyScore,
        primarySignal: best.primarySignal,
        leftBoundarySignal: best.leftSignal,
        rightBoundarySignal: best.rightSignal,
        rejectionReason: SpreadRejectionReason.overlapLimitExceeded,
        crossEdgeRatio: metrics.crossEdgeRatio,
        centerForegroundRatio: metrics.foregroundRatio,
        continuityCorrelation: metrics.correlation,
        leftInnerLineDiagnostics: leftDiagKeep,
        rightInnerLineDiagnostics: rightDiagKeep,
      ),
    );
  }

  if (rightStartX > leftEndX &&
      (rightStartX - leftEndX) > config.maxAllowedSkipGap) {
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.unknownWideImage,
        candidateLeftEndX: leftEndX,
        candidateRightStartX: rightStartX,
        regionRelation: relation,
        confidence: confidence,
        spreadContinuityRisk: metrics.continuityRisk,
        safetyScore: safetyScore,
        primarySignal: best.primarySignal,
        leftBoundarySignal: best.leftSignal,
        rightBoundarySignal: best.rightSignal,
        rejectionReason: SpreadRejectionReason.skipGapLimitExceeded,
        crossEdgeRatio: metrics.crossEdgeRatio,
        centerForegroundRatio: metrics.foregroundRatio,
        continuityCorrelation: metrics.correlation,
        leftInnerLineDiagnostics: leftDiagKeep,
        rightInnerLineDiagnostics: rightDiagKeep,
      ),
    );
  }

  // Classify structure using both anchor evidence and continuity risk.
  final bool isBorderlineNormalSingle =
      aspect <= config.strongSinglePageAspectMax &&
      confidence < 0.65 &&
      metrics.crossEdgeRatio > 0.25;
  final bool highContinuityRisk =
      !best.isStructuralSpineOrShadow &&
      (metrics.crossEdgeRatio > config.strategy3MaxCrossEdgeRatio ||
          metrics.continuityRisk > config.strategy3MaxContinuityRisk);

  final SpreadStructureClass structureClass;
  if (isBorderlineNormalSingle) {
    structureClass = SpreadStructureClass.normalSinglePage;
  } else if (highContinuityRisk) {
    structureClass = SpreadStructureClass.wideContinuousSpread;
  } else if (confidence >= config.strategy2MinConfidence) {
    structureClass = SpreadStructureClass.probableDoubleSpread;
  } else {
    structureClass = SpreadStructureClass.unknownWideImage;
  }

  if (structureClass == SpreadStructureClass.normalSinglePage) {
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: structureClass,
        candidateLeftEndX: leftEndX,
        candidateRightStartX: rightStartX,
        regionRelation: relation,
        confidence: confidence,
        spreadContinuityRisk: metrics.continuityRisk,
        safetyScore: safetyScore,
        primarySignal: best.primarySignal,
        leftBoundarySignal: best.leftSignal,
        rightBoundarySignal: best.rightSignal,
        rejectionReason: SpreadRejectionReason.normalSinglePage,
        crossEdgeRatio: metrics.crossEdgeRatio,
        centerForegroundRatio: metrics.foregroundRatio,
        continuityCorrelation: metrics.correlation,
        leftInnerLineDiagnostics: leftDiagKeep,
        rightInnerLineDiagnostics: rightDiagKeep,
      ),
    );
  }

  if (confidence < config.strategy2MinConfidence ||
      structureClass == SpreadStructureClass.unknownWideImage) {
    return SpreadPixelAnalysisResult.keepOriginal(
      diagnostics: SpreadPixelAnalysisDiagnostics(
        structureClass: SpreadStructureClass.unknownWideImage,
        candidateLeftEndX: leftEndX,
        candidateRightStartX: rightStartX,
        regionRelation: relation,
        confidence: confidence,
        spreadContinuityRisk: metrics.continuityRisk,
        safetyScore: safetyScore,
        primarySignal: best.primarySignal,
        leftBoundarySignal: best.leftSignal,
        rightBoundarySignal: best.rightSignal,
        rejectionReason: SpreadRejectionReason.insufficientAnchorEvidence,
        crossEdgeRatio: metrics.crossEdgeRatio,
        centerForegroundRatio: metrics.foregroundRatio,
        continuityCorrelation: metrics.correlation,
        leftInnerLineDiagnostics: leftDiagKeep,
        rightInnerLineDiagnostics: rightDiagKeep,
      ),
    );
  }

  // Strategy 3 applies conservative cross-page safety & continuity vetoes.
  if (strategy == SpreadPixelStrategy.smart) {
    if (metrics.crossEdgeRatio > config.strategy3MaxCrossEdgeRatio) {
      return SpreadPixelAnalysisResult.keepOriginal(
        diagnostics: SpreadPixelAnalysisDiagnostics(
          structureClass: SpreadStructureClass.wideContinuousSpread,
          candidateLeftEndX: leftEndX,
          candidateRightStartX: rightStartX,
          regionRelation: relation,
          confidence: confidence,
          spreadContinuityRisk: metrics.continuityRisk,
          safetyScore: safetyScore,
          primarySignal: best.primarySignal,
          leftBoundarySignal: best.leftSignal,
          rightBoundarySignal: best.rightSignal,
          rejectionReason: SpreadRejectionReason.safetyVetoCrossEdge,
          crossEdgeRatio: metrics.crossEdgeRatio,
          centerForegroundRatio: metrics.foregroundRatio,
          continuityCorrelation: metrics.correlation,
          leftInnerLineDiagnostics: leftDiagKeep,
          rightInnerLineDiagnostics: rightDiagKeep,
        ),
      );
    }
    if (structureClass == SpreadStructureClass.wideContinuousSpread ||
        metrics.continuityRisk > config.strategy3MaxContinuityRisk) {
      return SpreadPixelAnalysisResult.keepOriginal(
        diagnostics: SpreadPixelAnalysisDiagnostics(
          structureClass: SpreadStructureClass.wideContinuousSpread,
          candidateLeftEndX: leftEndX,
          candidateRightStartX: rightStartX,
          regionRelation: relation,
          confidence: confidence,
          spreadContinuityRisk: metrics.continuityRisk,
          safetyScore: safetyScore,
          primarySignal: best.primarySignal,
          leftBoundarySignal: best.leftSignal,
          rightBoundarySignal: best.rightSignal,
          rejectionReason: SpreadRejectionReason.safetyVetoContinuity,
          crossEdgeRatio: metrics.crossEdgeRatio,
          centerForegroundRatio: metrics.foregroundRatio,
          continuityCorrelation: metrics.correlation,
          leftInnerLineDiagnostics: leftDiagKeep,
          rightInnerLineDiagnostics: rightDiagKeep,
        ),
      );
    }
    if (confidence < config.strategy3MinConfidence) {
      return SpreadPixelAnalysisResult.keepOriginal(
        diagnostics: SpreadPixelAnalysisDiagnostics(
          structureClass: structureClass,
          candidateLeftEndX: leftEndX,
          candidateRightStartX: rightStartX,
          regionRelation: relation,
          confidence: confidence,
          spreadContinuityRisk: metrics.continuityRisk,
          safetyScore: safetyScore,
          primarySignal: best.primarySignal,
          leftBoundarySignal: best.leftSignal,
          rightBoundarySignal: best.rightSignal,
          rejectionReason: SpreadRejectionReason.lowConfidenceFallback,
          crossEdgeRatio: metrics.crossEdgeRatio,
          centerForegroundRatio: metrics.foregroundRatio,
          continuityCorrelation: metrics.correlation,
          leftInnerLineDiagnostics: leftDiagKeep,
          rightInnerLineDiagnostics: rightDiagKeep,
        ),
      );
    }
  }

  return SpreadPixelAnalysisResult.split(
    leftEndX: leftEndX,
    rightStartX: rightStartX,
    diagnostics: SpreadPixelAnalysisDiagnostics(
      structureClass: structureClass,
      candidateLeftEndX: leftEndX,
      candidateRightStartX: rightStartX,
      regionRelation: relation,
      confidence: confidence,
      spreadContinuityRisk: metrics.continuityRisk,
      safetyScore: safetyScore,
      primarySignal: best.primarySignal,
      leftBoundarySignal: best.leftSignal,
      rightBoundarySignal: best.rightSignal,
      rejectionReason: SpreadRejectionReason.none,
      crossEdgeRatio: metrics.crossEdgeRatio,
      centerForegroundRatio: metrics.foregroundRatio,
      continuityCorrelation: metrics.correlation,
      leftInnerLineDiagnostics: finalizeInnerDiag(
        leftInnerRaw,
        usedInSelectedSplit: best.usesLeftInnerLine,
      ),
      rightInnerLineDiagnostics: finalizeInnerDiag(
        rightInnerRaw,
        usedInSelectedSplit: best.usesRightInnerLine,
      ),
    ),
  );
}

Float64List _computeLuminance(Uint8List rgba, int width, int height) {
  final total = width * height;
  final luma = Float64List(total);
  for (int i = 0; i < total; i++) {
    final p = i * 4;
    luma[i] = 0.299 * rgba[p] + 0.587 * rgba[p + 1] + 0.114 * rgba[p + 2];
  }
  return luma;
}

_ColumnStats _computeColumnStats(
  Float64List luma,
  int width,
  int height,
  SpreadAnalyzeConfig config,
) {
  final yStart = (height * config.verticalTrimTop).floor().clamp(1, height - 2);
  final yEnd = (height * config.verticalTrimBottom).ceil().clamp(
    yStart + 1,
    height - 1,
  );
  final rows = yEnd - yStart;
  final bands = config.numVerticalBands.clamp(2, 12);

  final mean = Float64List(width);
  final std = Float64List(width);
  final fallEdge = Float64List(width);
  final riseEdge = Float64List(width);
  final horizCross = Float64List(width);
  final vertGrad = Float64List(width);

  final bandMean = List.generate(bands, (_) => Float64List(width));
  final bandStd = List.generate(bands, (_) => Float64List(width));
  final bandFall = List.generate(bands, (_) => Float64List(width));
  final bandRise = List.generate(bands, (_) => Float64List(width));

  final bandCounts = Int32List(bands);
  for (int y = yStart; y < yEnd; y++) {
    final b = ((y - yStart) * bands ~/ rows).clamp(0, bands - 1);
    bandCounts[b]++;
  }

  for (int x = 1; x < width - 1; x++) {
    double sum = 0.0;
    double sumSq = 0.0;
    int fallCount = 0;
    int riseCount = 0;
    int crossCount = 0;
    double vGradSum = 0.0;

    final bSum = Float64List(bands);
    final bSumSq = Float64List(bands);
    final bFall = Int32List(bands);
    final bRise = Int32List(bands);

    for (int y = yStart; y < yEnd; y++) {
      final rowOffset = y * width;
      final val = luma[rowOffset + x];
      final leftVal = luma[rowOffset + x - 1];
      final rightVal = luma[rowOffset + x + 1];
      final upVal = luma[(y - 1) * width + x];
      final downVal = luma[(y + 1) * width + x];

      sum += val;
      sumSq += val * val;

      final hDiff = rightVal - leftVal;
      final vDiff = (downVal - upVal).abs();
      vGradSum += vDiff;

      final b = ((y - yStart) * bands ~/ rows).clamp(0, bands - 1);
      bSum[b] += val;
      bSumSq[b] += val * val;

      if (hDiff <= -config.edgeGradientThreshold) {
        fallCount++;
        bFall[b]++;
      } else if (hDiff >= config.edgeGradientThreshold) {
        riseCount++;
        bRise[b]++;
      }

      // Horizontal/diagonal line or stroke crossing smoothly across x:
      // low horizontal discontinuity across [x-2..x+2] while vertical contrast
      // exists within a ±2px window around y.
      final yUp2 = math.max(0, y - 2);
      final yDn2 = math.min(height - 1, y + 2);
      final localV = math.max(
        (downVal - upVal).abs(),
        (luma[yDn2 * width + x] - luma[yUp2 * width + x]).abs(),
      );
      final leftV =
          (luma[(y + 1) * width + x - 1] - luma[(y - 1) * width + x - 1]).abs();
      final rightV =
          (luma[(y + 1) * width + x + 1] - luma[(y - 1) * width + x + 1]).abs();
      if ((localV > config.edgeGradientThreshold * 0.7 ||
              (leftV > config.edgeGradientThreshold * 0.6 &&
                  rightV > config.edgeGradientThreshold * 0.6)) &&
          (rightVal - leftVal).abs() < config.edgeGradientThreshold * 0.85) {
        crossCount++;
      }
    }

    final m = sum / rows;
    mean[x] = m;
    std[x] = math.sqrt(math.max(0.0, sumSq / rows - m * m));
    fallEdge[x] = fallCount / rows;
    riseEdge[x] = riseCount / rows;
    horizCross[x] = crossCount / rows;
    vertGrad[x] = vGradSum / rows;

    for (int b = 0; b < bands; b++) {
      final cnt = bandCounts[b];
      if (cnt > 0) {
        final bm = bSum[b] / cnt;
        bandMean[b][x] = bm;
        bandStd[b][x] = math.sqrt(math.max(0.0, bSumSq[b] / cnt - bm * bm));
        bandFall[b][x] = bFall[b] / cnt;
        bandRise[b][x] = bRise[b] / cnt;
      }
    }
  }

  return _ColumnStats(
    mean: mean,
    std: std,
    fallEdge: fallEdge,
    riseEdge: riseEdge,
    horizCross: horizCross,
    vertGrad: vertGrad,
    bandMean: bandMean,
    bandStd: bandStd,
    bandFall: bandFall,
    bandRise: bandRise,
  );
}

double _computeCenterPrior(double midX, SpreadAnalyzeConfig config) {
  if (midX >= config.centerPriorStart && midX <= config.centerPriorEnd) {
    return 1.0;
  }
  final dist = midX < config.centerPriorStart
      ? config.centerPriorStart - midX
      : midX - config.centerPriorEnd;
  return (1.0 - dist * 2.5).clamp(0.0, 1.0);
}

void _collectGutterCandidates(
  _ColumnStats stats,
  int width,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final bands = stats.bandMean.length;
  final isBrightCol = List<bool>.filled(width, false);

  for (int x = xMin; x <= xMax; x++) {
    int brightBands = 0;
    for (int b = 0; b < bands; b++) {
      if (stats.bandMean[b][x] >= config.whiteGutterBrightnessMin &&
          stats.bandStd[b][x] <= config.whiteGutterStdMax * 1.25) {
        brightBands++;
      }
    }
    if (brightBands / bands >= 0.70 ||
        (stats.mean[x] >= config.whiteGutterBrightnessMin &&
            stats.std[x] <= config.whiteGutterStdMax)) {
      isBrightCol[x] = true;
    }
  }

  // Merge small crease gaps (<= 3 px) inside a white gutter if brightness stays light/medium.
  final merged = List<bool>.from(isBrightCol);
  for (int x = xMin + 1; x <= xMax - 1; x++) {
    if (!merged[x] && merged[x - 1]) {
      for (int gap = 1; gap <= 3 && x + gap <= xMax; gap++) {
        if (isBrightCol[x + gap]) {
          bool creaseMild = true;
          for (int k = 0; k < gap; k++) {
            if (stats.mean[x + k] < 95.0) {
              creaseMild = false;
              break;
            }
          }
          if (creaseMild) {
            for (int k = 0; k < gap; k++) {
              merged[x + k] = true;
            }
          }
          break;
        }
      }
    }
  }

  final minCols = math.max(2, (width * config.whiteGutterMinWidth).round());
  int x = xMin;
  while (x <= xMax) {
    if (!merged[x]) {
      x++;
      continue;
    }
    final start = x;
    while (x <= xMax && merged[x]) {
      x++;
    }
    final end = x - 1;
    final runLen = end - start + 1;
    if (runLen < minCols) continue;

    // Require non-flat context on at least one outer side (avoid pure-white image).
    final leftCtx = _hasNearbyContent(
      stats,
      start - 1,
      -1,
      math.max(6, (width * 0.12).round()),
      1,
    );
    final rightCtx = _hasNearbyContent(
      stats,
      end + 1,
      1,
      math.max(6, (width * 0.12).round()),
      width - 2,
    );
    if (!leftCtx && !rightCtx) continue;

    double avgStd = 0.0;
    for (int k = start; k <= end; k++) {
      avgStd += stats.std[k];
    }
    avgStd /= runLen;

    final relWidth = runLen / width;
    final double cutX;
    if (relWidth <= config.whiteGutterNormalMaxWidth) {
      cutX = ((start + end + 1) * 0.5) / width;
    } else {
      // Ultra-wide blank/margin region: avoid geometric midpoint. Prefer a subtle
      // crease near 0.50 inside [start, end], or clamp 0.50 inside the safe interior.
      final cStart = math.max(
        start + 1,
        (width * config.centerPriorStart).floor(),
      );
      final cEnd = math.min(end - 1, (width * config.centerPriorEnd).ceil());
      int? creaseCol;
      if (cStart <= cEnd) {
        double maxMean = 0.0;
        for (int k = start; k <= end; k++) {
          if (stats.mean[k] > maxMean) maxMean = stats.mean[k];
        }
        double bestCreaseScore = 0.0;
        for (int k = cStart; k <= cEnd; k++) {
          final darkDrop = maxMean - stats.mean[k];
          final isMergedCrease = !isBrightCol[k];
          if (isMergedCrease || darkDrop >= 6.0) {
            final centerDist = ((k + 0.5) / width - 0.5).abs();
            final creaseScore =
                (isMergedCrease ? 2.0 : 0.0) +
                (darkDrop / 25.0) -
                centerDist * 2.0;
            if (creaseScore > bestCreaseScore) {
              bestCreaseScore = creaseScore;
              creaseCol = k;
            }
          }
        }
      }

      if (creaseCol != null) {
        cutX = (creaseCol + 0.5) / width;
      } else {
        final marginCols = math.max(2, (width * 0.008).round());
        int safeStart = leftCtx ? start + marginCols : start;
        int safeEnd = rightCtx ? end - marginCols : end;
        if (safeStart > safeEnd) {
          safeStart = start;
          safeEnd = end;
        }
        final centerCol = (width * 0.5).round().clamp(safeStart, safeEnd);
        cutX = (centerCol + 0.5) / width;
      }
    }

    final widthBonus = (relWidth / 0.03).clamp(0.4, 1.0);
    final uniformityBonus = (1.0 - avgStd / (config.whiteGutterStdMax * 2.0))
        .clamp(0.3, 1.0);
    final ctxBonus = (leftCtx && rightCtx) ? 1.0 : 0.72;
    final score =
        (0.48 + 0.25 * widthBonus + 0.17 * uniformityBonus) * ctxBonus;

    out.add(
      _BoundaryCandidate(
        leftEndX: cutX,
        rightStartX: cutX,
        anchorScore: score.clamp(0.0, 0.96),
        primarySignal: SpreadAnchorSignal.gutterBand,
        leftSignal: SpreadAnchorSignal.gutterBand,
        rightSignal: SpreadAnchorSignal.gutterBand,
      ),
    );
  }
}

bool _hasNearbyContent(
  _ColumnStats stats,
  int startX,
  int step,
  int maxDist,
  int bound,
) {
  for (int i = 0; i < maxDist; i++) {
    final x = startX + i * step;
    if ((step < 0 && x < bound) || (step > 0 && x > bound)) break;
    if (stats.std[x] > 18.0 || stats.mean[x] < 185.0) {
      return true;
    }
  }
  return false;
}

void _collectBindingShadowCandidates(
  _ColumnStats stats,
  int width,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final minCols = math.max(2, (width * config.darkBindingMinWidth).round());
  int x = xMin;
  while (x <= xMax) {
    final isDarkUniform =
        stats.mean[x] <= config.darkBindingBrightnessMax &&
        stats.std[x] <= config.darkBindingStdMax;
    if (!isDarkUniform) {
      x++;
      continue;
    }
    final start = x;
    while (x <= xMax &&
        stats.mean[x] <= config.darkBindingBrightnessMax &&
        stats.std[x] <= config.darkBindingStdMax) {
      x++;
    }
    final end = x - 1;
    final runLen = end - start + 1;
    if (runLen < minCols) continue;

    // Must be flanked by brighter regions on both sides so solid black panels
    // or dark artwork don't falsely register as a binding shadow.
    final flankSpan = math.max(3, (width * 0.03).round());
    final leftFlank = _maxMeanInRange(
      stats,
      math.max(1, start - flankSpan),
      start - 1,
    );
    final rightFlank = _maxMeanInRange(
      stats,
      end + 1,
      math.min(width - 2, end + flankSpan),
    );
    double bandMeanAvg = 0.0;
    for (int k = start; k <= end; k++) {
      bandMeanAvg += stats.mean[k];
    }
    bandMeanAvg /= runLen;

    if (leftFlank < bandMeanAvg + 35.0 || rightFlank < bandMeanAvg + 35.0) {
      continue;
    }

    final relWidth = runLen / width;
    if (relWidth > 0.22) continue;

    final leftEndX = start / width;
    final rightStartX = (end + 1) / width;
    final score = relWidth <= config.darkBindingMaxWidth ? 0.91 : 0.74;

    out.add(
      _BoundaryCandidate(
        leftEndX: leftEndX,
        rightStartX: rightStartX,
        anchorScore: score,
        primarySignal: SpreadAnchorSignal.bindingShadow,
        leftSignal: SpreadAnchorSignal.bindingShadow,
        rightSignal: SpreadAnchorSignal.bindingShadow,
        isStructuralSpineOrShadow: true,
      ),
    );
  }
}

double _maxMeanInRange(_ColumnStats stats, int from, int to) {
  if (to < from) return 0.0;
  double best = 0.0;
  for (int x = from; x <= to; x++) {
    if (stats.mean[x] > best) best = stats.mean[x];
  }
  return best;
}

void _collectBookSpineCandidates(
  _ColumnStats stats,
  int width,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final bands = stats.bandMean.length;
  final spineMinW = math.max(6, (width * 0.045).round());
  final spineMaxW = math.max(spineMinW + 2, (width * 0.16).round());

  // Geometric edge detection across vertical bands (supports top/bottom margins
  // without requiring 75% continuous full-column contrast), requiring a clean
  // dominant polarity so busy interior artwork columns do not act as spine edges.
  final edgeStrength = Float64List(width);
  final edgeBandRatio = Float64List(width);
  for (int x = xMin; x <= xMax; x++) {
    int fallBands = 0;
    int riseBands = 0;
    for (int b = 0; b < bands; b++) {
      if (stats.bandFall[b][x] >= 0.30) fallBands++;
      if (stats.bandRise[b][x] >= 0.30) riseBands++;
    }
    final fallRatio = fallBands / bands;
    final riseRatio = riseBands / bands;
    final bool useFall = stats.fallEdge[x] >= stats.riseEdge[x];
    final ratio = useFall ? fallRatio : riseRatio;
    final peak = useFall ? stats.fallEdge[x] : stats.riseEdge[x];
    final opposite = useFall ? stats.riseEdge[x] : stats.fallEdge[x];
    final meanStep = (stats.mean[x + 1] - stats.mean[x - 1]).abs();
    if (ratio >= config.minAlignedBandsRatio &&
        peak >= 0.42 &&
        opposite <= peak * 0.45 &&
        meanStep >= 16.0 &&
        stats.horizCross[x] <= 0.35) {
      edgeBandRatio[x] = ratio;
      edgeStrength[x] = peak;
    }
  }

  double boundaryReliability(int x, {required bool isLeftBoundary}) {
    if (edgeStrength[x] <= 0.0) return 0.0;
    final ratioScore = edgeBandRatio[x].clamp(0.0, 1.0);
    final strengthScore = (edgeStrength[x] / 0.85).clamp(0.0, 1.0);
    final crossPenalty = (1.0 - stats.horizCross[x] * 1.5).clamp(0.0, 1.0);
    // Check outer side contrast/cleanliness near the boundary.
    final outerX = isLeftBoundary
        ? math.max(1, x - 2)
        : math.min(width - 2, x + 2);
    final outerDiff = (stats.mean[outerX] - stats.mean[x]).abs() / 90.0;
    final outerContrast = outerDiff.clamp(0.2, 1.0);
    return (0.35 * ratioScore +
            0.35 * strengthScore +
            0.15 * crossPenalty +
            0.15 * outerContrast)
        .clamp(0.0, 1.0);
  }

  for (int l = xMin; l <= xMax - spineMinW; l++) {
    if (edgeStrength[l] <= 0.0) continue;
    for (int r = l + spineMinW; r <= math.min(xMax, l + spineMaxW); r++) {
      if (edgeStrength[r] <= 0.0) continue;

      final innerLen = r - l - 1;
      if (innerLen < 4) continue;

      double innerMean = 0.0;
      double innerStd = 0.0;
      double innerCross = 0.0;
      double innerVGrad = 0.0;
      int brightRun = 0;
      int maxBrightRun = 0;
      int darkUniformCols = 0;
      int texturedCols = 0;
      int centerTexturedCols = 0;
      int texturedBandsTotal = 0;
      final cStart = l + 1 + (innerLen * 0.2).floor();
      final cEnd = r - 1 - (innerLen * 0.2).floor();

      for (int k = l + 1; k < r; k++) {
        innerMean += stats.mean[k];
        innerStd += stats.std[k];
        innerCross += stats.horizCross[k];
        innerVGrad += stats.vertGrad[k];
        final isBrightUniform =
            stats.mean[k] >= config.whiteGutterBrightnessMin &&
            stats.std[k] <= config.whiteGutterStdMax;
        if (isBrightUniform) {
          brightRun++;
          if (brightRun > maxBrightRun) maxBrightRun = brightRun;
        } else {
          brightRun = 0;
        }
        if (stats.mean[k] <= config.darkBindingBrightnessMax &&
            stats.std[k] <= config.darkBindingStdMax) {
          darkUniformCols++;
        }

        int colTexturedBands = 0;
        for (int b = 0; b < bands; b++) {
          if (stats.bandStd[b][k] >= 10.0 ||
              (stats.bandMean[b][k] <= 210.0 && stats.std[k] >= 8.0)) {
            colTexturedBands++;
            texturedBandsTotal++;
          }
        }
        if (stats.std[k] >= 12.0 ||
            stats.vertGrad[k] >= 8.0 ||
            colTexturedBands >= 2) {
          texturedCols++;
          if (k >= cStart && k <= cEnd) {
            centerTexturedCols++;
          }
        }
      }

      innerMean /= innerLen;
      innerStd /= innerLen;
      innerCross /= innerLen;
      innerVGrad /= innerLen;

      // Reject uniform dark binding shadows, smooth curl gradients, busy interior
      // comic artwork, and plain white gutters without genuine printed spine texture.
      if (darkUniformCols / innerLen >= 0.50 ||
          innerCross > 0.32 ||
          innerVGrad > 24.0 ||
          (innerMean <= config.darkBindingBrightnessMax &&
              innerStd <= config.darkBindingStdMax)) {
        continue;
      }
      final minTexturedCols = math.max(2, (innerLen * 0.20).round());
      final maxAllowedInnerBrightRun = math.max(8, (width * 0.032).round());
      if (texturedCols < minTexturedCols ||
          centerTexturedCols < 1 ||
          texturedBandsTotal < 3) {
        continue;
      }
      if (maxBrightRun > maxAllowedInnerBrightRun ||
          maxBrightRun >= innerLen ||
          (innerMean >= config.whiteGutterBrightnessMin &&
              innerStd < 10.0 &&
              texturedCols < 3)) {
        continue;
      }

      final leftRel = boundaryReliability(l, isLeftBoundary: true);
      final rightRel = boundaryReliability(r, isLeftBoundary: false);
      final maxRel = math.max(leftRel, rightRel);
      if (maxRel < 0.45) {
        continue;
      }

      final double leftEndX;
      final double rightStartX;
      if (config.preserveBookSpine) {
        // Assign the entire book spine to one page cleanly by cutting along the
        // more reliable outer spine boundary (never bisecting spine text).
        final double cutX;
        if ((leftRel - rightRel).abs() <= 0.04) {
          final lDist = (l / width - 0.5).abs();
          final rDist = ((r + 1) / width - 0.5).abs();
          cutX = (lDist <= rDist ? l / width : (r + 1) / width).clamp(
            0.01,
            0.99,
          );
        } else if (leftRel > rightRel) {
          cutX = (l / width).clamp(0.01, 0.99);
        } else {
          cutX = ((r + 1) / width).clamp(0.01, 0.99);
        }
        leftEndX = cutX;
        rightStartX = cutX;
      } else {
        leftEndX = (l / width).clamp(0.01, 0.99);
        rightStartX = ((r + 1) / width).clamp(0.01, 0.99);
      }

      final textureBonus = (texturedCols / innerLen).clamp(0.0, 1.0);
      final score = 0.85 + 0.07 * maxRel + 0.03 * textureBonus;
      out.add(
        _BoundaryCandidate(
          leftEndX: leftEndX,
          rightStartX: rightStartX,
          anchorScore: score.clamp(0.0, 0.95),
          primarySignal: SpreadAnchorSignal.bookSpineBoundary,
          leftSignal: SpreadAnchorSignal.bookSpineBoundary,
          rightSignal: SpreadAnchorSignal.bookSpineBoundary,
          isStructuralSpineOrShadow: true,
        ),
      );
    }
  }
}

void _collectAlignedEdgePairCandidates(
  _ColumnStats stats,
  int width,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final bands = stats.bandMean.length;
  final fallPeaks = <int, double>{};
  final risePeaks = <int, double>{};

  for (int x = xMin; x <= xMax; x++) {
    int fallBands = 0;
    int riseBands = 0;
    for (int b = 0; b < bands; b++) {
      if (stats.bandFall[b][x] >= 0.35) fallBands++;
      if (stats.bandRise[b][x] >= 0.35) riseBands++;
    }
    if (fallBands / bands >= config.minAlignedBandsRatio &&
        stats.fallEdge[x] >= 0.35) {
      fallPeaks[x] = stats.fallEdge[x];
    }
    if (riseBands / bands >= config.minAlignedBandsRatio &&
        stats.riseEdge[x] >= 0.35) {
      risePeaks[x] = stats.riseEdge[x];
    }
  }

  final maxPairSpan = math.max(4, (width * 0.05).round());
  for (final lEntry in risePeaks.entries) {
    final l = lEntry.key;
    for (final rEntry in fallPeaks.entries) {
      final r = rEntry.key;
      if (r < l || (r - l) > maxPairSpan) continue;
      // Left page's dark border ends at l (rise into gap), right page's dark
      // border starts at r (fall from gap). Never cross the midpoint (l + r) / 2
      // or intrude into the opposite page; keep leftEndX <= rightStartX.
      final double leftEndX;
      final double rightStartX;
      if (r - l <= 1) {
        final cut = (((l + r + 1) * 0.5) / width).clamp(0.01, 0.99);
        leftEndX = cut;
        rightStartX = cut;
      } else {
        final leftEdge = ((l + 1) / width).clamp(0.01, 0.99);
        final rightEdge = (r / width).clamp(0.01, 0.99);
        final midX = ((leftEdge + rightEdge) * 0.5).clamp(0.01, 0.99);
        final gapRatio = math.max(0.0, rightEdge - leftEdge);
        final expand = math.min(
          config.blackBorderExpandMargin,
          gapRatio * 0.25,
        );
        leftEndX = math.min(midX, (leftEdge + expand).clamp(0.01, 0.99));
        rightStartX = math.max(midX, (rightEdge - expand).clamp(0.01, 0.99));
      }
      final strength = math.min(lEntry.value, rEntry.value);
      out.add(
        _BoundaryCandidate(
          leftEndX: leftEndX,
          rightStartX: rightStartX,
          anchorScore: (0.64 + 0.25 * strength).clamp(0.0, 0.90),
          primarySignal: SpreadAnchorSignal.alignedEdgePair,
          leftSignal: SpreadAnchorSignal.alignedEdgePair,
          rightSignal: SpreadAnchorSignal.alignedEdgePair,
        ),
      );
    }
  }
}

void _collectSingleEdgeWithMarginCandidates(
  _ColumnStats stats,
  int width,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final bands = stats.bandMean.length;
  final marginWindow = math.max(3, (width * 0.025).round());

  for (int x = xMin; x <= xMax; x++) {
    int alignedBands = 0;
    for (int b = 0; b < bands; b++) {
      if (stats.bandFall[b][x] >= 0.35 || stats.bandRise[b][x] >= 0.35) {
        alignedBands++;
      }
    }
    if (alignedBands / bands < config.minAlignedBandsRatio) continue;
    final edgeStr = math.max(stats.fallEdge[x], stats.riseEdge[x]);
    if (edgeStr < 0.35) continue;

    // Require an adjacent low-texture bright/dark margin corridor on one side
    // so an interior panel line surrounded by busy artwork on both sides doesn't trigger.
    bool hasLowTextureCorridor(int start, int end) {
      if (start < 1 || end >= width - 1 || end < start) return false;
      double avgStd = 0.0;
      for (int k = start; k <= end; k++) {
        avgStd += stats.std[k];
      }
      avgStd /= (end - start + 1);
      return avgStd <= config.whiteGutterStdMax * 1.1;
    }

    final leftCorridor = hasLowTextureCorridor(x - marginWindow, x - 1);
    final rightCorridor = hasLowTextureCorridor(x + 1, x + marginWindow);
    if (!leftCorridor && !rightCorridor) continue;

    final cutX = x / width;
    out.add(
      _BoundaryCandidate(
        leftEndX: cutX,
        rightStartX: cutX,
        anchorScore: (0.48 + 0.22 * edgeStr).clamp(0.0, 0.72),
        primarySignal: SpreadAnchorSignal.singleEdgeWithMargin,
        leftSignal: SpreadAnchorSignal.singleEdgeWithMargin,
        rightSignal: SpreadAnchorSignal.singleEdgeWithMargin,
      ),
    );
  }
}

class _InnerToleranceProfile {
  final double minDarkBandsRatio;
  final double darkBandMeanMax;
  final double darkBandStdMax;
  final double minEdgeRatio;
  final double fallbackEdgeRatio;
  final double maxLineCross;
  final double maxSeamVGrad;
  final double maxSeamCross;
  final double seamStdLimit;
  final double seamStdHardCap;
  final double minLineScore;
  final double leftMinX;
  final double leftMaxX;
  final double rightMinX;
  final double rightMaxX;
  final int maxBandShiftCols;

  const _InnerToleranceProfile({
    required this.minDarkBandsRatio,
    required this.darkBandMeanMax,
    required this.darkBandStdMax,
    required this.minEdgeRatio,
    required this.fallbackEdgeRatio,
    required this.maxLineCross,
    required this.maxSeamVGrad,
    required this.maxSeamCross,
    required this.seamStdLimit,
    required this.seamStdHardCap,
    required this.minLineScore,
    required this.leftMinX,
    required this.leftMaxX,
    required this.rightMinX,
    required this.rightMaxX,
    required this.maxBandShiftCols,
  });

  factory _InnerToleranceProfile.from(
    SpreadAnchorTolerance tolerance,
    int width,
  ) {
    switch (tolerance) {
      case SpreadAnchorTolerance.strict:
        return const _InnerToleranceProfile(
          minDarkBandsRatio: 0.80,
          darkBandMeanMax: 95.0,
          darkBandStdMax: 42.0,
          minEdgeRatio: 0.55,
          fallbackEdgeRatio: 0.65,
          maxLineCross: 0.18,
          maxSeamVGrad: 12.0,
          maxSeamCross: 0.25,
          seamStdLimit: 20.0,
          seamStdHardCap: 36.0,
          minLineScore: 0.72,
          leftMinX: 0.40,
          leftMaxX: 0.52,
          rightMinX: 0.48,
          rightMaxX: 0.60,
          maxBandShiftCols: 0,
        );
      case SpreadAnchorTolerance.standard:
        return const _InnerToleranceProfile(
          minDarkBandsRatio: 0.50,
          darkBandMeanMax: 115.0,
          darkBandStdMax: 36.0,
          minEdgeRatio: 0.35,
          fallbackEdgeRatio: 0.45,
          maxLineCross: 0.30,
          maxSeamVGrad: 16.0,
          maxSeamCross: 0.35,
          seamStdLimit: 26.0,
          seamStdHardCap: 52.0,
          minLineScore: 0.58,
          leftMinX: 0.34,
          leftMaxX: 0.53,
          rightMinX: 0.47,
          rightMaxX: 0.66,
          maxBandShiftCols: 0,
        );
      case SpreadAnchorTolerance.tolerant:
        return _InnerToleranceProfile(
          minDarkBandsRatio: 0.40,
          darkBandMeanMax: 135.0,
          darkBandStdMax: 45.0,
          minEdgeRatio: 0.25,
          fallbackEdgeRatio: 0.35,
          maxLineCross: 0.38,
          maxSeamVGrad: 18.0,
          maxSeamCross: 0.38,
          seamStdLimit: 30.0,
          seamStdHardCap: 56.0,
          minLineScore: 0.50,
          leftMinX: 0.30,
          leftMaxX: 0.55,
          rightMinX: 0.45,
          rightMaxX: 0.70,
          maxBandShiftCols: math.max(1, (width * 0.008).round()),
        );
    }
  }
}

class _BandEdgeSegment {
  final int band;
  final int startCol;
  final int endCol;
  final int outerEdgeCol;
  final int widthCols;
  final double edgeStrength;

  const _BandEdgeSegment({
    required this.band,
    required this.startCol,
    required this.endCol,
    required this.outerEdgeCol,
    required this.widthCols,
    required this.edgeStrength,
  });
}

class _InnerBlackLineCandidate {
  final int lineStart;
  final int lineEnd;
  final double outerX;
  final double score;
  final List<int?> bandOffsets;
  final List<int?>? bandOuterCols;
  final List<_BandEdgeSegment?> bandSegments;
  final List<String> bandSegmentDetails;
  final int matchedBands;
  final int totalBands;

  const _InnerBlackLineCandidate({
    required this.lineStart,
    required this.lineEnd,
    required this.outerX,
    required this.score,
    required this.bandOffsets,
    this.bandOuterCols,
    this.bandSegments = const [],
    this.bandSegmentDetails = const [],
    required this.matchedBands,
    required this.totalBands,
  });
}

class _InnerLineProbeResult {
  final _InnerBlackLineCandidate? accepted;
  final InnerBlackLineSideDiagnostics diagnostics;

  const _InnerLineProbeResult({this.accepted, required this.diagnostics});
}

_InnerLineProbeResult _findInnerBlackLine(
  _ColumnStats stats,
  int width,
  int searchStart,
  int searchEnd,
  _InnerToleranceProfile profile, {
  required bool isLeftPage,
}) {
  final bands = stats.bandMean.length;
  if (searchEnd <= searchStart) {
    return _InnerLineProbeResult(
      diagnostics: InnerBlackLineSideDiagnostics(totalBands: bands),
    );
  }
  final maxLineW = math.max(4, (width * 0.018).round());
  final seamSpan = math.max(4, (width * 0.025).round());

  List<int?> matchBandOffsetsForCol(int x) {
    final offsets = List<int?>.filled(bands, null);
    for (int b = 0; b < bands; b++) {
      int? bestDx;
      double bestMean = double.infinity;
      for (int absDx = 0; absDx <= profile.maxBandShiftCols; absDx++) {
        final dxs = absDx == 0 ? const [0] : [-absDx, absDx];
        for (final dx in dxs) {
          final cx = x + dx;
          if (cx < 1 || cx >= width - 1) continue;
          final bm = stats.bandMean[b][cx];
          final bs = stats.bandStd[b][cx];
          if (bm <= profile.darkBandMeanMax &&
              (bs <= profile.darkBandStdMax || bm <= 75.0)) {
            if (bm < bestMean) {
              bestMean = bm;
              bestDx = dx;
            }
          }
        }
      }
      offsets[b] = bestDx;
    }
    return offsets;
  }

  int countMatched(List<int?> offsets) {
    int c = 0;
    for (final o in offsets) {
      if (o != null) c++;
    }
    return c;
  }

  bool isSeedDarkCol(int x) {
    int directCount = 0;
    for (int b = 0; b < bands; b++) {
      final bm = stats.bandMean[b][x];
      final bs = stats.bandStd[b][x];
      if (bm <= profile.darkBandMeanMax &&
          (bs <= profile.darkBandStdMax || bm <= 75.0)) {
        directCount++;
      }
    }
    if (directCount == 0) return false;
    final matched = countMatched(matchBandOffsetsForCol(x));
    return matched >= math.min(bands, math.max(2, (bands * 0.33).ceil()));
  }

  _InnerBlackLineCandidate? best;
  InnerBlackLineSideDiagnostics? bestRejected;
  int bestRejectPriority = -1;

  void recordRejection({
    required InnerBlackLineRejectionReason reason,
    required int priority,
    required double candidateX,
    required List<int?> bandOffsets,
    required int matchedBands,
    double? score,
  }) {
    if (priority > bestRejectPriority) {
      bestRejectPriority = priority;
      bestRejected = InnerBlackLineSideDiagnostics(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: reason,
        candidateX: candidateX,
        score: score,
        bandOffsets: List<int?>.unmodifiable(bandOffsets),
        matchedBands: matchedBands,
        totalBands: bands,
      );
    }
  }

  int x = searchStart;
  while (x <= searchEnd) {
    if (!isSeedDarkCol(x)) {
      x++;
      continue;
    }
    final s = x;
    while (x <= searchEnd && isSeedDarkCol(x)) {
      x++;
    }
    final e = x - 1;
    final lineLen = e - s + 1;
    final anchorCol = profile.maxBandShiftCols > 0
        ? ((s + e) ~/ 2)
        : (isLeftPage ? s : e);
    final offsets = matchBandOffsetsForCol(anchorCol);
    final matchedBands = countMatched(offsets);
    final outerX = (isLeftPage ? (e + 1) / width : s / width).clamp(0.01, 0.99);

    if (matchedBands / bands < profile.minDarkBandsRatio) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.insufficientDarkBands,
        priority: 1,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    if (lineLen > maxLineW) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.widthExceeded,
        priority: 2,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    // Verify vertical edge polarity at the line boundaries (including shifted
    // bands when tolerant mode is active).
    double maxEdge = 0.0;
    double shiftedFallSum = 0.0;
    double shiftedRiseSum = 0.0;
    int shiftedCount = 0;
    for (int b = 0; b < bands; b++) {
      final dx = offsets[b];
      if (dx == null) continue;
      shiftedCount++;
      final bs = (s + dx).clamp(1, width - 2);
      final be = (e + dx).clamp(1, width - 2);
      final bf = math.max(
        stats.bandFall[b][bs],
        bs > 1 ? stats.bandFall[b][bs - 1] : 0.0,
      );
      final br = math.max(
        stats.bandRise[b][be],
        be + 1 < width - 1 ? stats.bandRise[b][be + 1] : 0.0,
      );
      shiftedFallSum += bf;
      shiftedRiseSum += br;
    }
    final shiftedFall = shiftedCount > 0 ? shiftedFallSum / bands : 0.0;
    final shiftedRise = shiftedCount > 0 ? shiftedRiseSum / bands : 0.0;

    final entryFall = math.max(
      shiftedFall,
      math.max(stats.fallEdge[s], s > 1 ? stats.fallEdge[s - 1] : 0.0),
    );
    final exitRise = math.max(
      shiftedRise,
      math.max(
        stats.riseEdge[e],
        e + 1 < width - 1 ? stats.riseEdge[e + 1] : 0.0,
      ),
    );
    maxEdge = math.max(entryFall, exitRise);

    final bool polarityOk = isLeftPage
        ? (exitRise >= profile.minEdgeRatio ||
              entryFall >= profile.fallbackEdgeRatio)
        : (entryFall >= profile.minEdgeRatio ||
              exitRise >= profile.fallbackEdgeRatio);
    if (!polarityOk) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.edgePolarityMismatch,
        priority: 3,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    // Line itself must not be crossed by dense horizontal artwork strokes.
    double lineCross = 0.0;
    for (int k = s; k <= e; k++) {
      lineCross += stats.horizCross[k];
    }
    lineCross /= lineLen;
    if (lineCross > profile.maxLineCross) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.highHorizontalCrossing,
        priority: 4,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    // Multi-dimensional guard against interior panel borders: the seam-facing
    // side must be a clean margin / binding shadow / curl gradient, NOT busy art.
    final int seamStart = isLeftPage ? e + 1 : math.max(1, s - seamSpan);
    final int seamEnd = isLeftPage ? math.min(width - 2, e + seamSpan) : s - 1;
    if (seamEnd < seamStart) {
      continue;
    }
    double seamStd = 0.0;
    double seamVGrad = 0.0;
    double seamMaxCross = 0.0;
    for (int k = seamStart; k <= seamEnd; k++) {
      seamStd += stats.std[k];
      seamVGrad += stats.vertGrad[k];
      if (stats.horizCross[k] > seamMaxCross) {
        seamMaxCross = stats.horizCross[k];
      }
    }
    final seamLen = seamEnd - seamStart + 1;
    seamStd /= seamLen;
    seamVGrad /= seamLen;
    if (seamVGrad > profile.maxSeamVGrad ||
        seamMaxCross > profile.maxSeamCross ||
        (seamStd > profile.seamStdLimit && seamVGrad > 8.0) ||
        seamStd > profile.seamStdHardCap) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.uncleanSeamCorridor,
        priority: 5,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    final darkRatio = (matchedBands / bands).clamp(0.0, 1.0);
    final edgeNorm = (maxEdge / 0.85).clamp(0.0, 1.0);
    final seamClean = (1.0 - seamVGrad / 20.0).clamp(0.0, 1.0);
    final centerProx = (1.0 - (outerX - 0.5).abs() * 3.0).clamp(0.0, 1.0);

    final score =
        0.35 * darkRatio +
        0.35 * edgeNorm +
        0.15 * seamClean +
        0.15 * centerProx;
    if (score < profile.minLineScore) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.lowCandidateScore,
        priority: 6,
        candidateX: outerX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
        score: score,
      );
      continue;
    }

    if (best == null || score > best.score) {
      best = _InnerBlackLineCandidate(
        lineStart: s,
        lineEnd: e,
        outerX: outerX,
        score: score,
        bandOffsets: List<int?>.unmodifiable(offsets),
        matchedBands: matchedBands,
        totalBands: bands,
      );
    }
  }

  if (best != null) {
    return _InnerLineProbeResult(
      accepted: best,
      diagnostics: InnerBlackLineSideDiagnostics(
        status: InnerBlackLineCandidateStatus.passedNotSelected,
        rejectionReason: InnerBlackLineRejectionReason.none,
        candidateX: best.outerX,
        score: best.score,
        bandOffsets: best.bandOffsets,
        matchedBands: best.matchedBands,
        totalBands: best.totalBands,
      ),
    );
  }
  return _InnerLineProbeResult(
    diagnostics:
        bestRejected ??
        InnerBlackLineSideDiagnostics(
          status: InnerBlackLineCandidateStatus.noneDetected,
          totalBands: bands,
        ),
  );
}

bool _isSmoothSeamRegion(_ColumnStats stats, int startCol, int endCol) {
  if (endCol < startCol) return true;
  double avgStd = 0.0;
  double maxStd = 0.0;
  double avgVGrad = 0.0;
  double maxCross = 0.0;
  for (int k = startCol; k <= endCol; k++) {
    avgStd += stats.std[k];
    if (stats.std[k] > maxStd) maxStd = stats.std[k];
    avgVGrad += stats.vertGrad[k];
    if (stats.horizCross[k] > maxCross) maxCross = stats.horizCross[k];
  }
  final len = endCol - startCol + 1;
  avgStd /= len;
  avgVGrad /= len;
  return avgVGrad <= 16.0 &&
      maxCross <= 0.35 &&
      (avgStd <= 26.0 || avgVGrad <= 8.0) &&
      maxStd <= 54.0;
}

/// Unified corridor safety check exclusively for [SpreadAnchorTolerance.tolerant].
///
/// Distinguishes smooth curl/shadow grayscale shading gradients (even with mild
/// vertical illumination variation) from structurally continuous cross-page
/// content (including sparse low-avg-gradient horizontal lines bridging left/right).
bool _evaluateTolerantCorridorSafety({
  required Float64List luma,
  required _ColumnStats stats,
  required int width,
  required int height,
  required int startCol,
  required int endCol,
  required SpreadAnalyzeConfig config,
  required bool requireCleanBothFlanks,
  bool? candidateIsLeftPage,
  List<({int startRow, int endRow, int startCol, int endCol})>? bandCorridors,
}) {
  final yTrimStart = (height * config.verticalTrimTop).floor().clamp(
    2,
    height - 3,
  );
  final yTrimEnd = (height * config.verticalTrimBottom).ceil().clamp(
    yTrimStart + 1,
    height - 2,
  );
  final trimmedRows = yTrimEnd - yTrimStart;
  if (trimmedRows < 8) {
    return true;
  }

  final List<({int startRow, int endRow, int startCol, int endCol})> slices;
  if (bandCorridors != null && bandCorridors.isNotEmpty) {
    slices = bandCorridors;
  } else {
    if (endCol < startCol) {
      return true;
    }
    final sCol = startCol.clamp(1, width - 2);
    final eCol = endCol.clamp(sCol, width - 2);
    slices = [
      (startRow: yTrimStart, endRow: yTrimEnd, startCol: sCol, endCol: eCol),
    ];
  }

  bool isRowFlankActive(
    int y,
    int flankX,
    double thresholdGrad,
    double thresholdBar,
  ) {
    final rowOff = y * width;
    final upOff = (y - 1) * width;
    final dnOff = (y + 1) * width;
    if ((luma[dnOff + flankX] - luma[upOff + flankX]).abs() >= thresholdGrad) {
      return true;
    }
    final yUp = math.max(0, y - 4);
    final yDn = math.min(height - 1, y + 4);
    final bg = 0.5 * (luma[yUp * width + flankX] + luma[yDn * width + flankX]);
    return (bg - luma[rowOff + flankX]) >= thresholdBar &&
        luma[rowOff + flankX] <= 165.0;
  }

  int totalPixels = 0;
  int totalRows = 0;
  double sumVGrad = 0.0;
  double sumLuma = 0.0;
  double sumLumaSq = 0.0;
  int crossPixels = 0;
  int sharpVertPixels = 0;
  int bridgedRows = 0;
  int unsafeSliceCount = 0;
  int minSliceCols = width;

  for (final slice in slices) {
    final sCol = slice.startCol.clamp(1, width - 2);
    final eCol = slice.endCol.clamp(sCol, width - 2);
    if (eCol < sCol) continue;
    final sRow = slice.startRow.clamp(2, height - 3);
    final eRow = slice.endRow.clamp(sRow, height - 2);
    if (eRow <= sRow) continue;

    final corrCols = eCol - sCol + 1;
    final sliceRows = eRow - sRow;
    final slicePixels = sliceRows * corrCols;
    if (corrCols < minSliceCols) minSliceCols = corrCols;

    final leftFlankX = requireCleanBothFlanks
        ? math.max(1, sCol)
        : math.max(1, sCol - 2);
    final rightFlankX = requireCleanBothFlanks
        ? math.min(width - 2, eCol)
        : math.min(width - 2, eCol + 2);
    final seamOuterFlankX = candidateIsLeftPage == true
        ? math.min(width - 2, eCol + 1)
        : math.max(1, sCol - 1);

    double sliceSum = 0.0;
    double sliceSumSq = 0.0;
    double sliceVGrad = 0.0;
    int sliceCross = 0;
    int sliceSharpVert = 0;
    int sliceBridged = 0;

    for (int y = sRow; y < eRow; y++) {
      final rowOff = y * width;
      final upOff = (y - 1) * width;
      final dnOff = (y + 1) * width;
      int rowActive = 0;

      for (int x = sCol; x <= eCol; x++) {
        final val = luma[rowOff + x];
        final upVal = luma[upOff + x];
        final dnVal = luma[dnOff + x];
        final vDiff = (dnVal - upVal).abs();
        final hDiff = (luma[rowOff + x + 1] - luma[rowOff + x - 1]).abs();

        sliceSum += val;
        sliceSumSq += val * val;
        sliceVGrad += vDiff;

        if (vDiff >= 22.0) {
          sliceSharpVert++;
          rowActive++;
          if (hDiff < config.edgeGradientThreshold * 0.85) {
            sliceCross++;
          }
        } else {
          final yUp = math.max(0, y - 4);
          final yDn = math.min(height - 1, y + 4);
          final bg = 0.5 * (luma[yUp * width + x] + luma[yDn * width + x]);
          if ((bg - val) >= 28.0 && val <= 165.0) {
            rowActive++;
          }
        }
      }

      if (rowActive >= math.max(2, (corrCols * 0.70).round())) {
        if (requireCleanBothFlanks) {
          // Combination level: must genuinely bridge from left flank across
          // corridor to right flank; single-side local edge stubs do not count.
          if (isRowFlankActive(y, leftFlankX, 18.0, 24.0) &&
              isRowFlankActive(y, rightFlankX, 18.0, 24.0)) {
            sliceBridged++;
          }
        } else {
          // Candidate level: horizontal bar must continue into the seam-facing
          // outer flank, not merely sit on the candidate border side.
          if (isRowFlankActive(y, seamOuterFlankX, 18.0, 24.0)) {
            sliceBridged++;
          }
        }
      }
    }

    final sMean = sliceSum / slicePixels;
    final sStd = math.sqrt(
      math.max(0.0, sliceSumSq / slicePixels - sMean * sMean),
    );
    final sAvgVGrad = sliceVGrad / slicePixels;
    final sCrossRatio = sliceCross / slicePixels;
    final sSharpRatio = sliceSharpVert / slicePixels;
    if (sAvgVGrad > 20.0 ||
        sCrossRatio > 0.40 ||
        (sSharpRatio > 0.22 && sStd > 30.0)) {
      unsafeSliceCount++;
    }

    totalPixels += slicePixels;
    totalRows += sliceRows;
    sumLuma += sliceSum;
    sumLumaSq += sliceSumSq;
    sumVGrad += sliceVGrad;
    crossPixels += sliceCross;
    sharpVertPixels += sliceSharpVert;
    bridgedRows += sliceBridged;
  }

  if (totalPixels == 0 || totalRows == 0) {
    return true;
  }

  final avgMean = sumLuma / totalPixels;
  final avgStd = math.sqrt(
    math.max(0.0, sumLumaSq / totalPixels - avgMean * avgMean),
  );
  final avgVGrad = sumVGrad / totalPixels;
  final crossRatio = crossPixels / totalPixels;
  final sharpVertRatio = sharpVertPixels / totalPixels;
  final bridgedRowRatio = bridgedRows / totalRows;

  // At combination level, broad local texture is not itself a seam verdict;
  // the final two-flank bridge check below is the cross-page structural gate.
  if (!requireCleanBothFlanks && (avgVGrad > 18.0 || crossRatio > 0.38)) {
    return false;
  }
  if (slices.length > 1 && unsafeSliceCount > (slices.length * 0.40).floor()) {
    return false;
  }

  // Sparse/low-gradient continuous horizontal strokes bridging across corridor.
  final minBridgeCols = requireCleanBothFlanks ? 2 : 4;
  if (minSliceCols >= minBridgeCols &&
      bridgedRows >= 4 &&
      bridgedRowRatio >= 0.03) {
    return false;
  }

  // Distinguish smooth grayscale curl/shadow gradients from structured content.
  if (sharpVertRatio > 0.16 && avgStd > 26.0) {
    return false;
  }
  if (avgStd > 56.0 && sharpVertRatio > 0.08) {
    return false;
  }
  return true;
}

_TolerantDowngradeState _evaluateTolerantDowngradeCorridor({
  required Float64List luma,
  required _ColumnStats stats,
  required int width,
  required int height,
  required int startCol,
  required int endCol,
  required SpreadAnalyzeConfig config,
  required bool requireCleanBothFlanks,
  bool? candidateIsLeftPage,
}) {
  if (startCol > endCol) return _TolerantDowngradeState.notEvaluated;
  // A single-column interval cannot establish the horizontal bridge evidence
  // that the tolerant combination-level corridor safety requires.
  if (startCol == endCol) return _TolerantDowngradeState.notEvaluated;
  final yTrimStart = (height * config.verticalTrimTop).floor().clamp(
    2,
    height - 3,
  );
  final yTrimEnd = (height * config.verticalTrimBottom).ceil().clamp(
    yTrimStart + 1,
    height - 2,
  );
  if (yTrimEnd - yTrimStart < 8) {
    return _TolerantDowngradeState.notEvaluated;
  }
  final isSafe = _evaluateTolerantCorridorSafety(
    luma: luma,
    stats: stats,
    width: width,
    height: height,
    startCol: startCol,
    endCol: endCol,
    config: config,
    requireCleanBothFlanks: requireCleanBothFlanks,
    candidateIsLeftPage: candidateIsLeftPage,
  );
  return isSafe ? _TolerantDowngradeState.safe : _TolerantDowngradeState.unsafe;
}

_InnerLineProbeResult _findTolerantInnerBlackLine({
  required Float64List luma,
  required _ColumnStats stats,
  required int width,
  required int height,
  required int searchStart,
  required int searchEnd,
  required _InnerToleranceProfile profile,
  required SpreadAnalyzeConfig config,
  required bool isLeftPage,
}) {
  final bands = stats.bandMean.length;
  if (searchEnd <= searchStart) {
    return _InnerLineProbeResult(
      diagnostics: InnerBlackLineSideDiagnostics(totalBands: bands),
    );
  }
  final maxLineW = math.max(4, (width * 0.018).round());

  // 1. Independently extract per-band local black border segments honoring side polarity.
  final bandSegments = List<List<_BandEdgeSegment>>.generate(bands, (_) => []);
  int rejectedPolarityRuns = 0;
  int rejectedWidthRuns = 0;
  int rejectedCrossRuns = 0;
  double? firstRejectedX;

  for (int b = 0; b < bands; b++) {
    int x = searchStart;
    while (x <= searchEnd) {
      final bm = stats.bandMean[b][x];
      final bs = stats.bandStd[b][x];
      final isDark =
          bm <= profile.darkBandMeanMax &&
          (bs <= profile.darkBandStdMax || bm <= 80.0);
      if (!isDark) {
        x++;
        continue;
      }
      final s = x;
      while (x <= searchEnd) {
        final bm2 = stats.bandMean[b][x];
        final bs2 = stats.bandStd[b][x];
        if (!(bm2 <= profile.darkBandMeanMax &&
            (bs2 <= profile.darkBandStdMax || bm2 <= 80.0))) {
          break;
        }
        x++;
      }
      final e = x - 1;
      final segW = e - s + 1;
      final segOuter = isLeftPage ? e + 1 : s;
      if (segW > maxLineW) {
        rejectedWidthRuns++;
        firstRejectedX ??= (segOuter / width).clamp(0.01, 0.99);
        continue;
      }

      final entryFall = math.max(
        stats.bandFall[b][s],
        s > 1 ? stats.bandFall[b][s - 1] : 0.0,
      );
      final exitRise = math.max(
        stats.bandRise[b][e],
        e + 1 < width - 1 ? stats.bandRise[b][e + 1] : 0.0,
      );
      final bool polarityOk = isLeftPage
          ? (exitRise >= profile.minEdgeRatio ||
                entryFall >= profile.fallbackEdgeRatio)
          : (entryFall >= profile.minEdgeRatio ||
                exitRise >= profile.fallbackEdgeRatio);
      if (!polarityOk) {
        rejectedPolarityRuns++;
        firstRejectedX ??= (segOuter / width).clamp(0.01, 0.99);
        continue;
      }

      double avgCross = 0.0;
      for (int k = s; k <= e; k++) {
        avgCross += stats.horizCross[k];
      }
      avgCross /= segW;
      if (avgCross > profile.maxLineCross * 1.15) {
        rejectedCrossRuns++;
        firstRejectedX ??= (segOuter / width).clamp(0.01, 0.99);
        continue;
      }

      bandSegments[b].add(
        _BandEdgeSegment(
          band: b,
          startCol: s,
          endCol: e,
          outerEdgeCol: segOuter,
          widthCols: segW,
          edgeStrength: math.max(entryFall, exitRise),
        ),
      );
    }
  }

  // Gather candidate anchor seeds from all extracted segments' outer edges.
  final seedOuters = <int>{};
  for (final list in bandSegments) {
    for (final seg in list) {
      seedOuters.add(seg.outerEdgeCol);
    }
  }

  if (seedOuters.isEmpty) {
    if (rejectedWidthRuns > 0 ||
        rejectedPolarityRuns > 0 ||
        rejectedCrossRuns > 0) {
      final InnerBlackLineRejectionReason r;
      if (rejectedWidthRuns >= rejectedPolarityRuns &&
          rejectedWidthRuns >= rejectedCrossRuns) {
        r = InnerBlackLineRejectionReason.widthExceeded;
      } else if (rejectedPolarityRuns >= rejectedCrossRuns) {
        r = InnerBlackLineRejectionReason.edgePolarityMismatch;
      } else {
        r = InnerBlackLineRejectionReason.highHorizontalCrossing;
      }
      return _InnerLineProbeResult(
        diagnostics: InnerBlackLineSideDiagnostics(
          status: InnerBlackLineCandidateStatus.detectedButRejected,
          rejectionReason: r,
          candidateX: firstRejectedX,
          totalBands: bands,
        ),
      );
    }
    return _InnerLineProbeResult(
      diagnostics: InnerBlackLineSideDiagnostics(
        status: InnerBlackLineCandidateStatus.noneDetected,
        totalBands: bands,
      ),
    );
  }

  // 2. Group positionally nearby segments into composite line candidates, check
  //    horizontal dispersion & unified corridor safety, and compute weighted rep.
  final clusterSearchRadius = math.max(5, (width * 0.045).round());
  final maxDispersionSpanCols = math.max(5, (width * 0.020).round());
  final maxDispersionMadCols = math.max(2.0, width * 0.0075);

  _InnerBlackLineCandidate? best;
  InnerBlackLineSideDiagnostics? bestRejected;
  int bestRejectPriority = -1;

  void recordRejection({
    required InnerBlackLineRejectionReason reason,
    required int priority,
    required double candidateX,
    required List<int?> bandOffsets,
    required int matchedBands,
    double? score,
  }) {
    if (priority > bestRejectPriority) {
      bestRejectPriority = priority;
      bestRejected = InnerBlackLineSideDiagnostics(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: reason,
        candidateX: candidateX,
        score: score,
        bandOffsets: List<int?>.unmodifiable(bandOffsets),
        matchedBands: matchedBands,
        totalBands: bands,
      );
    }
  }

  for (final seedOuter in seedOuters) {
    final chosen = List<_BandEdgeSegment?>.filled(bands, null);
    int matchedBands = 0;
    double weightSum = 0.0;
    double weightedOuterSum = 0.0;
    int minOuter = width;
    int maxOuter = 0;
    int minStart = width;
    int maxEnd = 0;

    for (int b = 0; b < bands; b++) {
      _BandEdgeSegment? bestSeg;
      int bestDist = clusterSearchRadius + 1;
      for (final seg in bandSegments[b]) {
        final dist = (seg.outerEdgeCol - seedOuter).abs();
        if (dist <= clusterSearchRadius &&
            (dist < bestDist ||
                (dist == bestDist &&
                    bestSeg != null &&
                    seg.edgeStrength > bestSeg.edgeStrength))) {
          bestDist = dist;
          bestSeg = seg;
        }
      }
      if (bestSeg != null) {
        chosen[b] = bestSeg;
        matchedBands++;
        final w = bestSeg.edgeStrength.clamp(0.1, 1.0);
        weightSum += w;
        weightedOuterSum += bestSeg.outerEdgeCol * w;
        if (bestSeg.outerEdgeCol < minOuter) minOuter = bestSeg.outerEdgeCol;
        if (bestSeg.outerEdgeCol > maxOuter) maxOuter = bestSeg.outerEdgeCol;
        if (bestSeg.startCol < minStart) minStart = bestSeg.startCol;
        if (bestSeg.endCol > maxEnd) maxEnd = bestSeg.endCol;
      }
    }

    final weightedRepCol = weightSum > 0
        ? (weightedOuterSum / weightSum).round()
        : seedOuter;
    final repOuterX = (weightedRepCol / width).clamp(0.01, 0.99);
    final offsets = List<int?>.generate(
      bands,
      (b) =>
          chosen[b] != null ? (chosen[b]!.outerEdgeCol - weightedRepCol) : null,
    );

    if (matchedBands / bands < profile.minDarkBandsRatio) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.insufficientDarkBands,
        priority: 1,
        candidateX: repOuterX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    // Check horizontal dispersion across matched segments; reject excessive skew/curve.
    final span = maxOuter - minOuter;
    double madSum = 0.0;
    for (int b = 0; b < bands; b++) {
      final seg = chosen[b];
      if (seg != null) {
        madSum +=
            (seg.outerEdgeCol - weightedRepCol).abs() *
            seg.edgeStrength.clamp(0.1, 1.0);
      }
    }
    final madCols = weightSum > 0 ? (madSum / weightSum) : 0.0;
    if (span > maxDispersionSpanCols || madCols > maxDispersionMadCols) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.excessiveBandDispersion,
        priority: 4,
        candidateX: repOuterX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
      );
      continue;
    }

    // Candidate-level: retain line/segment validation only. Cross-seam bridge
    // validation belongs to the final pair combination, not this single-side probe.
    // Count contiguous band runs (continuity bonus) & weighted edge strength.
    int maxContigBands = 0;
    int curContig = 0;
    double edgeSum = 0.0;
    for (int b = 0; b < bands; b++) {
      final seg = chosen[b];
      if (seg != null) {
        curContig++;
        if (curContig > maxContigBands) maxContigBands = curContig;
        edgeSum += seg.edgeStrength;
      } else {
        curContig = 0;
      }
    }
    final bandRatio = (matchedBands / bands).clamp(0.0, 1.0);
    final avgEdge = matchedBands > 0 ? (edgeSum / matchedBands) : 0.0;
    final edgeNorm = (avgEdge / 0.85).clamp(0.0, 1.0);
    final contigNorm = (maxContigBands / bands).clamp(0.0, 1.0);
    final consistency = (1.0 - (madCols / math.max(1.0, maxDispersionMadCols)))
        .clamp(0.0, 1.0);
    final centerProx = (1.0 - (repOuterX - 0.5).abs() * 2.5).clamp(0.0, 1.0);

    final score =
        0.30 * bandRatio +
        0.30 * edgeNorm +
        0.15 * contigNorm +
        0.15 * consistency +
        0.10 * centerProx;

    if (score < profile.minLineScore) {
      recordRejection(
        reason: InnerBlackLineRejectionReason.lowCandidateScore,
        priority: 6,
        candidateX: repOuterX,
        bandOffsets: offsets,
        matchedBands: matchedBands,
        score: score,
      );
      continue;
    }

    final bandOuters = List<int?>.unmodifiable(
      List<int?>.generate(bands, (b) => chosen[b]?.outerEdgeCol),
    );
    final bandSegmentDetails = List<String>.unmodifiable(
      List<String>.generate(bands, (b) {
        final seg = chosen[b];
        if (seg == null) return 'b=$b:-';
        return 'b=$b:[${seg.startCol},${seg.endCol}]/outer=${seg.outerEdgeCol}/strength=${seg.edgeStrength.toStringAsFixed(3)}';
      }),
    );
    if (best == null || score > best.score) {
      best = _InnerBlackLineCandidate(
        lineStart: isLeftPage ? minStart : weightedRepCol,
        lineEnd: isLeftPage ? (weightedRepCol - 1) : maxEnd,
        outerX: repOuterX,
        score: score,
        bandOffsets: List<int?>.unmodifiable(offsets),
        bandOuterCols: bandOuters,
        bandSegments: chosen,
        bandSegmentDetails: bandSegmentDetails,
        matchedBands: matchedBands,
        totalBands: bands,
      );
    }
  }

  if (best != null) {
    return _InnerLineProbeResult(
      accepted: best,
      diagnostics: InnerBlackLineSideDiagnostics(
        status: InnerBlackLineCandidateStatus.passedNotSelected,
        rejectionReason: InnerBlackLineRejectionReason.none,
        candidateX: best.outerX,
        lineStart: best.lineStart,
        lineEnd: best.lineEnd,
        bandSegmentDetails: best.bandSegmentDetails,
        score: best.score,
        bandOffsets: best.bandOffsets,
        matchedBands: best.matchedBands,
        totalBands: best.totalBands,
      ),
    );
  }
  return _InnerLineProbeResult(
    diagnostics:
        bestRejected ??
        InnerBlackLineSideDiagnostics(
          status: InnerBlackLineCandidateStatus.noneDetected,
          totalBands: bands,
        ),
  );
}

int? _detectMarginAnnotationExtent({
  required Float64List luma,
  required int width,
  required int height,
  required int lineEdgeCol,
  required SpreadAnalyzeConfig config,
  required bool isLeftPage,
}) {
  final yStart = (height * config.verticalTrimTop).floor().clamp(8, height - 9);
  final yEnd = (height * config.verticalTrimBottom).ceil().clamp(
    yStart + 1,
    height - 8,
  );
  final rows = yEnd - yStart;
  if (rows < 16) return null;

  final maxExpandCols = math.max(8, (width * 0.08).round());
  final maxGapCols = math.max(5, (width * 0.025).round());
  final step = isLeftPage ? 1 : -1;

  bool isRawInkPixel(int x, int y) {
    if (x < 1 || x >= width - 1 || y < 8 || y >= height - 8) return false;
    final val = luma[y * width + x];
    if (val > 175.0) return false;
    // Estimate local vertical paper/shadow background so smooth curl/shadow
    // gradients do not falsely trigger.
    double bg = val;
    for (final dy in const [-7, -5, 5, 7]) {
      final sample = luma[(y + dy) * width + x];
      if (sample > bg) bg = sample;
    }
    return (bg - val) >= 32.0;
  }

  final activeCols = <int>[];
  int? lastActiveCol;
  int totalStructuralPixels = 0;

  for (int d = 0; d < maxExpandCols; d++) {
    final x = lineEdgeCol + d * step;
    if (x <= 1 || x >= width - 2) break;
    final refCol = lastActiveCol ?? (lineEdgeCol - step);
    if ((x - refCol).abs() > maxGapCols) break;

    int colStructCount = 0;
    int minY = yEnd;
    int maxY = yStart;
    for (int y = yStart; y < yEnd; y++) {
      if (!isRawInkPixel(x, y)) continue;
      // Require 4-connected structural neighbor support to reject 1px scan grain
      // and periodic 2px halftone/screentone dot grids.
      int neighbors4 = 0;
      if (isRawInkPixel(x - 1, y)) neighbors4++;
      if (isRawInkPixel(x + 1, y)) neighbors4++;
      if (isRawInkPixel(x, y - 1)) neighbors4++;
      if (isRawInkPixel(x, y + 1)) neighbors4++;
      if (neighbors4 >= 1) {
        colStructCount++;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }

    // Require compact local vertical clustering (exclude full-height creases/shadows).
    if (colStructCount >= 3 && (maxY - minY + 1) <= (rows * 0.55).round()) {
      activeCols.add(x);
      lastActiveCol = x;
      totalStructuralPixels += colStructCount;
    }
  }

  if (activeCols.length < 2 || totalStructuralPixels < 8) {
    return null;
  }
  final outerCol = activeCols.last;
  return isLeftPage
      ? math.min(width - 2, outerCol + 2)
      : math.max(1, outerCol - 1);
}

({InnerBlackLineSideDiagnostics left, InnerBlackLineSideDiagnostics right})
_collectInnerBlackLineCandidates(
  Float64List luma,
  _ColumnStats stats,
  int width,
  int height,
  int xMin,
  int xMax,
  SpreadAnalyzeConfig config,
  List<_BoundaryCandidate> out,
) {
  final profile = _InnerToleranceProfile.from(config.anchorTolerance, width);
  final isTolerant = config.anchorTolerance == SpreadAnchorTolerance.tolerant;
  final leftStart = math.max(xMin, (width * profile.leftMinX).round());
  final leftEnd = math.min(xMax, (width * profile.leftMaxX).round());
  final rightStart = math.max(xMin, (width * profile.rightMinX).round());
  final rightEnd = math.min(xMax, (width * profile.rightMaxX).round());

  final leftProbe = isTolerant
      ? _findTolerantInnerBlackLine(
          luma: luma,
          stats: stats,
          width: width,
          height: height,
          searchStart: leftStart,
          searchEnd: leftEnd,
          profile: profile,
          config: config,
          isLeftPage: true,
        )
      : _findInnerBlackLine(
          stats,
          width,
          leftStart,
          leftEnd,
          profile,
          isLeftPage: true,
        );
  final rightProbe = isTolerant
      ? _findTolerantInnerBlackLine(
          luma: luma,
          stats: stats,
          width: width,
          height: height,
          searchStart: rightStart,
          searchEnd: rightEnd,
          profile: profile,
          config: config,
          isLeftPage: false,
        )
      : _findInnerBlackLine(
          stats,
          width,
          rightStart,
          rightEnd,
          profile,
          isLeftPage: false,
        );

  final leftLine = leftProbe.accepted;
  final rightLine = rightProbe.accepted;
  var leftDiag = leftProbe.diagnostics;
  var rightDiag = rightProbe.diagnostics;

  var leftBandAnnotationExtents = <String>[];
  var rightBandAnnotationExtents = <String>[];
  int? leftMergedFromBandIndex;
  int? rightMergedFromBandIndex;
  int? leftExpansionStartCol;
  int? leftExpansionEndCol;
  int? leftExpansionCols;
  int? leftExpansionDirection;
  int? rightExpansionStartCol;
  int? rightExpansionEndCol;
  int? rightExpansionCols;
  int? rightExpansionDirection;

  int? resolveAnnotationExtent(
    _InnerBlackLineCandidate line, {
    required bool isLeft,
  }) {
    if (!isTolerant || line.bandOuterCols == null) {
      return _detectMarginAnnotationExtent(
        luma: luma,
        width: width,
        height: height,
        lineEdgeCol: isLeft ? line.lineEnd + 1 : line.lineStart - 1,
        config: config,
        isLeftPage: isLeft,
      );
    }
    // Diagnostic-only per-band tracing. The existing merge and clamping rules
    // are preserved exactly; no candidate or threshold behavior is changed.
    final testedStarts = <int>{};
    int? bestExt;
    int? mergedBand;
    int? firstStart;
    final bandExtents = <String>[];
    for (int band = 0; band < line.bandOuterCols!.length; band++) {
      final col = line.bandOuterCols![band];
      if (col == null) {
        bandExtents.add('b=$band:-');
        continue;
      }
      final edgeStart = isLeft ? col : col - 1;
      if (!testedStarts.add(edgeStart)) {
        bandExtents.add('b=$band:skipCol=$edgeStart');
        continue;
      }
      final ext = _detectMarginAnnotationExtent(
        luma: luma,
        width: width,
        height: height,
        lineEdgeCol: edgeStart,
        config: config,
        isLeftPage: isLeft,
      );
      if (ext != null) {
        bandExtents.add('b=$band:ext=$edgeStart->$ext');
        if (bestExt == null || (isLeft ? ext > bestExt : ext < bestExt)) {
          bestExt = ext;
          mergedBand = band;
        }
      } else {
        bandExtents.add('b=$band:none=$edgeStart');
      }
      firstStart ??= edgeStart;
    }
    if (isLeft) {
      leftBandAnnotationExtents = bandExtents;
      leftMergedFromBandIndex = mergedBand;
      leftExpansionStartCol = firstStart;
      leftExpansionEndCol = bestExt;
      leftExpansionCols = bestExt == null || firstStart == null
          ? 0
          : (bestExt - firstStart).abs();
      leftExpansionDirection = 1;
    } else {
      rightBandAnnotationExtents = bandExtents;
      rightMergedFromBandIndex = mergedBand;
      rightExpansionStartCol = firstStart;
      rightExpansionEndCol = bestExt;
      rightExpansionCols = bestExt == null || firstStart == null
          ? 0
          : (firstStart - bestExt).abs();
      rightExpansionDirection = -1;
    }
    return bestExt;
  }

  // Outward annotation expansion on reliable inner black lines.
  double? expandedLeftEndX;
  if (leftLine != null) {
    final extCol = resolveAnnotationExtent(leftLine, isLeft: true);
    expandedLeftEndX = extCol != null
        ? (extCol / width).clamp(leftLine.outerX, 0.99)
        : leftLine.outerX;
    leftDiag = InnerBlackLineSideDiagnostics(
      status: leftDiag.status,
      rejectionReason: leftDiag.rejectionReason,
      candidateX: leftDiag.candidateX,
      lineStart: leftLine.lineStart,
      lineEnd: leftLine.lineEnd,
      bandSegmentDetails: leftLine.bandSegmentDetails,
      expandedX: expandedLeftEndX,
      preExpansionX: leftLine.outerX,
      expansionStartCol: leftExpansionStartCol,
      expansionEndCol: leftExpansionEndCol,
      expansionCols: leftExpansionCols,
      expansionDirection: leftExpansionDirection,
      bandAnnotationExtents: leftBandAnnotationExtents,
      mergedFromBandIndex: leftMergedFromBandIndex,
      score: leftDiag.score,
      bandOffsets: leftDiag.bandOffsets,
      matchedBands: leftDiag.matchedBands,
      totalBands: leftDiag.totalBands,
    );
  }

  double? expandedRightStartX;
  if (rightLine != null) {
    final extCol = resolveAnnotationExtent(rightLine, isLeft: false);
    expandedRightStartX = extCol != null
        ? (extCol / width).clamp(0.01, rightLine.outerX)
        : rightLine.outerX;
    rightDiag = InnerBlackLineSideDiagnostics(
      status: rightDiag.status,
      rejectionReason: rightDiag.rejectionReason,
      candidateX: rightDiag.candidateX,
      lineStart: rightLine.lineStart,
      lineEnd: rightLine.lineEnd,
      bandSegmentDetails: rightLine.bandSegmentDetails,
      expandedX: expandedRightStartX,
      preExpansionX: rightLine.outerX,
      expansionStartCol: rightExpansionStartCol,
      expansionEndCol: rightExpansionEndCol,
      expansionCols: rightExpansionCols,
      expansionDirection: rightExpansionDirection,
      bandAnnotationExtents: rightBandAnnotationExtents,
      mergedFromBandIndex: rightMergedFromBandIndex,
      score: rightDiag.score,
      bandOffsets: rightDiag.bandOffsets,
      matchedBands: rightDiag.matchedBands,
      totalBands: rightDiag.totalBands,
    );
  }

  bool isCorridorSafe(int startCol, int endCol) {
    if (!isTolerant) {
      return _isSmoothSeamRegion(stats, startCol, endCol);
    }
    return _evaluateTolerantCorridorSafety(
      luma: luma,
      stats: stats,
      width: width,
      height: height,
      startCol: startCol,
      endCol: endCol,
      config: config,
      requireCleanBothFlanks: true,
    );
  }

  // Case 1: Both sides have reliable inner black lines.
  if (leftLine != null && rightLine != null) {
    final finalIntervalOverlap = leftLine.lineEnd >= rightLine.lineStart;
    int overlappingBandCount = 0;
    final bandCount =
        leftLine.bandSegments.length < rightLine.bandSegments.length
        ? leftLine.bandSegments.length
        : rightLine.bandSegments.length;
    for (int band = 0; band < bandCount; band++) {
      final leftSegment = leftLine.bandSegments[band];
      final rightSegment = rightLine.bandSegments[band];
      if (leftSegment == null || rightSegment == null) continue;
      if (leftSegment.startCol <= rightSegment.endCol &&
          rightSegment.startCol <= leftSegment.endCol) {
        overlappingBandCount++;
      }
    }
    final lEnd = expandedLeftEndX!;
    final rStart = expandedRightStartX!;

    if (lEnd > rStart) {
      // Tolerant-only, narrow same-line downgrade.  The original conflict is
      // always retained unless every fixed overlap, side-asymmetry, and
      // combination-level safety condition is satisfied.
      if (isTolerant) {
        final leftValidBands = leftLine.bandSegments
            .where((segment) => segment != null)
            .length;
        final rightValidBands = rightLine.bandSegments
            .where((segment) => segment != null)
            .length;
        final bothFinalIntervalsIntersect =
            leftLine.lineEnd >= rightLine.lineStart &&
            leftLine.lineStart <= rightLine.lineEnd;
        final sameLineReconfirmed =
            bothFinalIntervalsIntersect &&
            overlappingBandCount >= 3 &&
            overlappingBandCount * 2 >
                math.min(leftValidBands, rightValidBands);

        if (sameLineReconfirmed) {
          final seamSpan = math.max(4, (width * 0.025).round());
          final leftOuterStart = math.max(1, leftLine.lineStart - seamSpan);
          final leftOuterEnd = math.max(leftOuterStart, leftLine.lineStart - 1);
          final rightOuterStart = math.min(width - 2, rightLine.lineEnd + 1);
          final rightOuterEnd = math.min(
            width - 2,
            rightLine.lineEnd + seamSpan,
          );

          final leftSide = _evaluateTolerantDowngradeCorridor(
            luma: luma,
            stats: stats,
            width: width,
            height: height,
            startCol: leftOuterStart,
            endCol: leftOuterEnd,
            config: config,
            requireCleanBothFlanks: false,
            candidateIsLeftPage: false,
          );
          final rightSide = _evaluateTolerantDowngradeCorridor(
            luma: luma,
            stats: stats,
            width: width,
            height: height,
            startCol: rightOuterStart,
            endCol: rightOuterEnd,
            config: config,
            requireCleanBothFlanks: false,
            candidateIsLeftPage: true,
          );

          if ((leftSide == _TolerantDowngradeState.unsafe &&
                  rightSide == _TolerantDowngradeState.safe) ||
              (leftSide == _TolerantDowngradeState.safe &&
                  rightSide == _TolerantDowngradeState.unsafe)) {
            if (leftSide == _TolerantDowngradeState.unsafe &&
                rightSide == _TolerantDowngradeState.safe) {
              // Left outer corridor is unsafe while the right outer corridor is safe:
              // retain leftLine and use the existing left-only Case 2 partner rules.
              final lCol = (lEnd * width).round();
              _BoundaryCandidate? bestPartner;
              double bestPartnerScore = -1.0;
              for (final c in out) {
                if (c.primarySignal == SpreadAnchorSignal.bookSpineBoundary) {
                  continue;
                }
                if (c.rightStartX < lEnd) continue;
                if ((c.rightStartX - lEnd) > config.maxAllowedSkipGap) {
                  continue;
                }
                final rightCol = (c.rightStartX * width).floor() - 1;
                if (rightCol < lCol) continue;
                final comboState = _evaluateTolerantDowngradeCorridor(
                  luma: luma,
                  stats: stats,
                  width: width,
                  height: height,
                  startCol: lCol,
                  endCol: rightCol,
                  config: config,
                  requireCleanBothFlanks: true,
                );
                if (comboState != _TolerantDowngradeState.safe) continue;
                if (c.anchorScore > bestPartnerScore) {
                  bestPartnerScore = c.anchorScore;
                  bestPartner = c;
                }
              }
              if (bestPartner != null) {
                out.add(
                  _BoundaryCandidate(
                    leftEndX: lEnd,
                    rightStartX: bestPartner.rightStartX,
                    anchorScore:
                        (0.82 +
                                0.12 *
                                    math.min(leftLine.score, bestPartnerScore))
                            .clamp(0.0, 0.94),
                    primarySignal: SpreadAnchorSignal.alignedEdgePair,
                    leftSignal: SpreadAnchorSignal.alignedEdgePair,
                    rightSignal: bestPartner.rightSignal,
                    usesLeftInnerLine: true,
                  ),
                );
                return (left: leftDiag, right: rightDiag);
              }
            } else {
              // Right outer corridor is unsafe while the left outer corridor is safe:
              // retain rightLine and use the existing right-only Case 2 partner rules.
              final rCol = (rStart * width).round() - 1;
              _BoundaryCandidate? bestPartner;
              double bestPartnerScore = -1.0;
              for (final c in out) {
                if (c.primarySignal == SpreadAnchorSignal.bookSpineBoundary) {
                  continue;
                }
                if (c.leftEndX > rStart) continue;
                if ((rStart - c.leftEndX) > config.maxAllowedSkipGap) {
                  continue;
                }
                final leftCol = (c.leftEndX * width).ceil();
                if (rCol < leftCol) continue;
                final comboState = _evaluateTolerantDowngradeCorridor(
                  luma: luma,
                  stats: stats,
                  width: width,
                  height: height,
                  startCol: leftCol,
                  endCol: rCol,
                  config: config,
                  requireCleanBothFlanks: true,
                );
                if (comboState != _TolerantDowngradeState.safe) continue;
                if (c.anchorScore > bestPartnerScore) {
                  bestPartnerScore = c.anchorScore;
                  bestPartner = c;
                }
              }
              if (bestPartner != null) {
                out.add(
                  _BoundaryCandidate(
                    leftEndX: bestPartner.leftEndX,
                    rightStartX: rStart,
                    anchorScore:
                        (0.82 +
                                0.12 *
                                    math.min(rightLine.score, bestPartnerScore))
                            .clamp(0.0, 0.94),
                    primarySignal: SpreadAnchorSignal.alignedEdgePair,
                    leftSignal: bestPartner.leftSignal,
                    rightSignal: SpreadAnchorSignal.alignedEdgePair,
                    usesRightInnerLine: true,
                  ),
                );
                return (left: leftDiag, right: rightDiag);
              }
            }
          }
        }
      }

      // Expansion caused a left/right boundary conflict: do NOT force overlap
      // or bisect colliding annotations; fall back to existing candidates.
      return (
        left: leftDiag.copyWith(
          status: InnerBlackLineCandidateStatus.detectedButRejected,
          rejectionReason: InnerBlackLineRejectionReason.expansionConflict,
          conflictLEnd: lEnd,
          conflictRStart: rStart,
          conflictDifference: lEnd - rStart,
          conflictPreexistingOverlap: leftLine.outerX > rightLine.outerX,
          finalIntervalOverlap: finalIntervalOverlap,
          overlappingBandCount: overlappingBandCount,
        ),
        right: rightDiag.copyWith(
          status: InnerBlackLineCandidateStatus.detectedButRejected,
          rejectionReason: InnerBlackLineRejectionReason.expansionConflict,
          conflictLEnd: lEnd,
          conflictRStart: rStart,
          conflictDifference: lEnd - rStart,
          conflictPreexistingOverlap: leftLine.outerX > rightLine.outerX,
          finalIntervalOverlap: finalIntervalOverlap,
          overlappingBandCount: overlappingBandCount,
        ),
      );
    }
    final lCol = (lEnd * width).round();
    final rCol = (rStart * width).round() - 1;
    if (isCorridorSafe(lCol, rCol)) {
      final combinedScore =
          (0.86 + 0.10 * math.min(leftLine.score, rightLine.score)).clamp(
            0.0,
            0.96,
          );
      out.add(
        _BoundaryCandidate(
          leftEndX: lEnd,
          rightStartX: rStart,
          anchorScore: combinedScore,
          primarySignal: SpreadAnchorSignal.alignedEdgePair,
          leftSignal: SpreadAnchorSignal.alignedEdgePair,
          rightSignal: SpreadAnchorSignal.alignedEdgePair,
          usesLeftInnerLine: true,
          usesRightInnerLine: true,
        ),
      );
      return (
        left: leftDiag.copyWith(
          finalIntervalOverlap: finalIntervalOverlap,
          overlappingBandCount: overlappingBandCount,
        ),
        right: rightDiag.copyWith(
          finalIntervalOverlap: finalIntervalOverlap,
          overlappingBandCount: overlappingBandCount,
        ),
      );
    }
    return (
      left: leftDiag.copyWith(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: InnerBlackLineRejectionReason.uncleanCombinedSeam,
      ),
      right: rightDiag.copyWith(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: InnerBlackLineRejectionReason.uncleanCombinedSeam,
      ),
    );
  }

  // Case 2: Only one side has a reliable inner black line. Validate compatibility
  // with existing non-spine candidates; never cross boundaries, cut the black line,
  // or swallow opposite-side artwork as binding shadow.
  if (leftLine != null && rightLine == null) {
    final lEnd = expandedLeftEndX!;
    final lCol = (lEnd * width).round();
    _BoundaryCandidate? bestPartner;
    double bestPartnerScore = -1.0;
    for (final c in out) {
      if (c.primarySignal == SpreadAnchorSignal.bookSpineBoundary) continue;
      if (c.rightStartX < lEnd) continue;
      if ((c.rightStartX - lEnd) > config.maxAllowedSkipGap) {
        continue;
      }
      final rightCol = (c.rightStartX * width).floor() - 1;
      if (!isCorridorSafe(lCol, rightCol)) {
        continue;
      }
      if (c.anchorScore > bestPartnerScore) {
        bestPartnerScore = c.anchorScore;
        bestPartner = c;
      }
    }
    if (bestPartner != null) {
      final score = (0.82 + 0.12 * math.min(leftLine.score, bestPartnerScore))
          .clamp(0.0, 0.94);
      out.add(
        _BoundaryCandidate(
          leftEndX: lEnd,
          rightStartX: bestPartner.rightStartX,
          anchorScore: score,
          primarySignal: SpreadAnchorSignal.alignedEdgePair,
          leftSignal: SpreadAnchorSignal.alignedEdgePair,
          rightSignal: bestPartner.rightSignal,
          usesLeftInnerLine: true,
        ),
      );
      return (left: leftDiag, right: rightDiag);
    }
    return (
      left: leftDiag.copyWith(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: InnerBlackLineRejectionReason.partnerIncompatible,
      ),
      right: rightDiag,
    );
  }

  if (rightLine != null && leftLine == null) {
    final rStart = expandedRightStartX!;
    final rCol = (rStart * width).round() - 1;
    _BoundaryCandidate? bestPartner;
    double bestPartnerScore = -1.0;
    for (final c in out) {
      if (c.primarySignal == SpreadAnchorSignal.bookSpineBoundary) continue;
      if (c.leftEndX > rStart) continue;
      if ((rStart - c.leftEndX) > config.maxAllowedSkipGap) {
        continue;
      }
      final leftCol = (c.leftEndX * width).ceil();
      if (!isCorridorSafe(leftCol, rCol)) {
        continue;
      }
      if (c.anchorScore > bestPartnerScore) {
        bestPartnerScore = c.anchorScore;
        bestPartner = c;
      }
    }
    if (bestPartner != null) {
      final score = (0.82 + 0.12 * math.min(rightLine.score, bestPartnerScore))
          .clamp(0.0, 0.94);
      out.add(
        _BoundaryCandidate(
          leftEndX: bestPartner.leftEndX,
          rightStartX: rStart,
          anchorScore: score,
          primarySignal: SpreadAnchorSignal.alignedEdgePair,
          leftSignal: bestPartner.leftSignal,
          rightSignal: SpreadAnchorSignal.alignedEdgePair,
          usesRightInnerLine: true,
        ),
      );
      return (left: leftDiag, right: rightDiag);
    }
    return (
      left: leftDiag,
      right: rightDiag.copyWith(
        status: InnerBlackLineCandidateStatus.detectedButRejected,
        rejectionReason: InnerBlackLineRejectionReason.partnerIncompatible,
      ),
    );
  }

  return (left: leftDiag, right: rightDiag);
}

({
  double continuityRisk,
  double crossEdgeRatio,
  double foregroundRatio,
  double correlation,
})
_evaluateContinuityMetrics({
  required Uint8List rgba,
  required Float64List luma,
  required _ColumnStats stats,
  required int width,
  required int height,
  required double leftEndX,
  required double rightStartX,
  required SpreadAnalyzeConfig config,
}) {
  final yStart = (height * config.verticalTrimTop).floor().clamp(1, height - 2);
  final yEnd = (height * config.verticalTrimBottom).ceil().clamp(
    yStart + 1,
    height - 1,
  );
  final rows = yEnd - yStart;

  final midX = (((leftEndX + rightStartX) * 0.5) * width).round().clamp(
    3,
    width - 4,
  );
  final win = math.max(2, (width * 0.018).round());
  final cStart = math.max(2, midX - win);
  final cEnd = math.min(width - 3, midX + win);

  double maxCross = 0.0;
  double fgSum = 0.0;
  int fgCols = 0;

  for (int x = cStart; x <= cEnd; x++) {
    if (stats.horizCross[x] > maxCross) {
      maxCross = stats.horizCross[x];
    }
    final isGutter =
        stats.mean[x] >= config.whiteGutterBrightnessMin &&
        stats.std[x] <= config.whiteGutterStdMax;
    final isBinding =
        stats.mean[x] <= config.darkBindingBrightnessMax &&
        stats.std[x] <= config.darkBindingStdMax;
    if (!isGutter && !isBinding) {
      fgSum += (stats.std[x] / 40.0).clamp(0.0, 1.0);
    }
    fgCols++;
  }
  final foregroundRatio = fgCols > 0 ? (fgSum / fgCols).clamp(0.0, 1.0) : 0.0;

  // Compare RGB & luminance continuity just outside left & right of the seam.
  final sampleDelta = math.max(2, (width * 0.015).round());
  final xL = math.max(0, (leftEndX * width).round() - sampleDelta);
  final xR = math.min(width - 1, (rightStartX * width).round() + sampleDelta);

  double rgbDiffSum = 0.0;
  int activeRows = 0;
  for (int y = yStart; y < yEnd; y++) {
    final pL = (y * width + xL) * 4;
    final pR = (y * width + xR) * 4;
    final dR = (rgba[pL] - rgba[pR]).abs();
    final dG = (rgba[pL + 1] - rgba[pR + 1]).abs();
    final dB = (rgba[pL + 2] - rgba[pR + 2]).abs();
    rgbDiffSum += (dR + dG + dB) / (3.0 * 255.0);
    if (luma[y * width + xL] < 220.0 || luma[y * width + xR] < 220.0) {
      activeRows++;
    }
  }
  final avgRgbDiff = rgbDiffSum / rows;
  final rawCorr = (1.0 - avgRgbDiff * 2.5).clamp(0.0, 1.0);
  // Only count color correlation as continuity if there is actual foreground activity.
  final activeRatio = activeRows / rows;
  final correlation = rawCorr * activeRatio;

  final continuityRisk =
      (0.55 * maxCross + 0.30 * foregroundRatio + 0.15 * correlation).clamp(
        0.0,
        1.0,
      );

  return (
    continuityRisk: continuityRisk,
    crossEdgeRatio: maxCross.clamp(0.0, 1.0),
    foregroundRatio: foregroundRatio,
    correlation: correlation,
  );
}
