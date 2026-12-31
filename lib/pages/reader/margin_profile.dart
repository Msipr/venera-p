import 'dart:math' as math;
import 'dart:typed_data';

/// Binding side of a logical manga page relative to the physical book spine.
enum MarginBindingSide {
  /// Binding side is unknown or not specified (triggers conservative bleed guard).
  none,

  /// Logical page's left edge sits next to the book spine (left edge exempt from bleed check).
  left,

  /// Logical page's right edge sits next to the book spine (right edge exempt from bleed check).
  right,
}

/// Structured enable/disable reason for [MarginProfile], always evaluated in
/// the following fixed priority order:
/// 1. [invalidInput]
/// 2. [notWhitePaper] / [lowPaperConfidence]
/// 3. [noContentBounds]
/// 4. [bothSidesFlush]
/// 5. [alreadyAligned]
/// 6. [bleedRisk]
/// 7. [paddingTooLarge]
/// 8. [enabled]
enum MarginProfileReason {
  /// RGBA length, image dimensions, or logical column slice [colStart, colEnd) is invalid.
  invalidInput,

  /// Page lacks enough bright, low-chroma white/off-white pixels (e.g. black or colored paper).
  notWhitePaper,

  /// Bright candidate pixels exist, but mode cluster share is too low or RGB spread is too wide.
  lowPaperConfidence,

  /// Content bounds are missing, narrower than [MarginProfileAnalyzer.minContentWidthRatio],
  /// or effective active-gradient rows are below [MarginProfileAnalyzer.minActiveRowRatio].
  noContentBounds,

  /// Both horizontal margins are flush (< [MarginProfileAnalyzer.flushThreshold]).
  bothSidesFlush,

  /// Margin asymmetry falls inside the deadzone (<= [MarginProfileAnalyzer.minAsymmetryRatio]).
  alreadyAligned,

  /// A non-binding margin is flush (< [MarginProfileAnalyzer.flushThreshold]) while the opposite side has margin.
  bleedRisk,

  /// Required horizontal padding exceeds [MarginProfileAnalyzer.maxPaddingRatio].
  paddingTooLarge,

  /// Horizontal margin alignment padding is enabled.
  enabled,
}

/// Immutable horizontal white-paper margin analysis and padding recommendation
/// for a logical page `[colStart, colEnd)` inside an RGBA image buffer.
class MarginProfile {
  const MarginProfile({
    required this.paperColor,
    required this.mL,
    required this.mR,
    required this.padLeft,
    required this.padRight,
    required this.confidence,
    required this.enabled,
    required this.reason,
    required this.paperClusterRatio,
    required this.paperSpread,
    required this.leftEdgeInkRatio,
    required this.rightEdgeInkRatio,
    this.marginPaperColor,
    this.leftBoundForcedByFlatBleed = false,
    this.rightBoundForcedByFlatBleed = false,
  });

  /// Estimated opaque ARGB paper color formatted as `0xFFRRGGBB`.
  final int paperColor;

  /// Estimated left content margin ratio relative to logical page width.
  final double mL;

  /// Estimated right content margin ratio relative to logical page width.
  final double mR;

  /// Recommended normalized horizontal padding to add on the left (`>= 0.0`).
  final double padLeft;

  /// Recommended normalized horizontal padding to add on the right (`>= 0.0`).
  final double padRight;

  /// Overall analysis confidence in `0.0..1.0`.
  final double confidence;

  /// Whether horizontal margin padding should be applied.
  final bool enabled;

  /// Fixed-order diagnostic status explaining why padding is enabled or skipped.
  final MarginProfileReason reason;

  /// Fraction of valid sampled pixels inside `[colStart, colEnd)` belonging to the paper mode cluster.
  final double paperClusterRatio;

  /// Mean normalized RGB spread (`dist / sqrt(3)`) around [paperColor] within the mode cluster.
  final double paperSpread;

  /// Diagnostic fraction of edge-band pixels on the left whose luma differs from paper luma
  /// by more than [MarginProfileAnalyzer.edgeInkLumaDiffThreshold]. Does not affect decisions.
  final double leftEdgeInkRatio;

  /// Diagnostic fraction of edge-band pixels on the right whose luma differs from paper luma
  /// by more than [MarginProfileAnalyzer.edgeInkLumaDiffThreshold]. Does not affect decisions.
  final double rightEdgeInkRatio;

  /// Diagnostic median opaque ARGB paper color (`0xFFRRGGBB`) sampled strictly from the
  /// detected left and right margin bands; `null` when unavailable or returned before step 3.
  final int? marginPaperColor;

  /// Diagnostic flag indicating the left content bound was forced to `0` by flat-dark-bleed detection.
  final bool leftBoundForcedByFlatBleed;

  /// Diagnostic flag indicating the right content bound was forced to `logicWidth - 1` by flat-dark-bleed detection.
  final bool rightBoundForcedByFlatBleed;
}

/// Immutable configuration for [MarginProfileAnalyzer] containing all 29 named thresholds.
class MarginProfileConfig {
  const MarginProfileConfig({
    this.minLogicWidthPixels = MarginProfileAnalyzer.minLogicWidthPixels,
    this.minImageHeightPixels = MarginProfileAnalyzer.minImageHeightPixels,
    this.verticalTrimRatio = MarginProfileAnalyzer.verticalTrimRatio,
    this.maxPaperSampleCols = MarginProfileAnalyzer.maxPaperSampleCols,
    this.maxPaperSampleRows = MarginProfileAnalyzer.maxPaperSampleRows,
    this.minPaperLuma = MarginProfileAnalyzer.minPaperLuma,
    this.maxPaperChroma = MarginProfileAnalyzer.maxPaperChroma,
    this.minWhiteCandidateRatio = MarginProfileAnalyzer.minWhiteCandidateRatio,
    this.paperHistogramBinSize = MarginProfileAnalyzer.paperHistogramBinSize,
    this.paperClusterRadius = MarginProfileAnalyzer.paperClusterRadius,
    this.minPaperClusterRatio = MarginProfileAnalyzer.minPaperClusterRatio,
    this.maxPaperSpread = MarginProfileAnalyzer.maxPaperSpread,
    this.sharpGradThreshold = MarginProfileAnalyzer.sharpGradThreshold,
    this.minColSharpRowRatio = MarginProfileAnalyzer.minColSharpRowRatio,
    this.contentWindowCols = MarginProfileAnalyzer.contentWindowCols,
    this.minActiveColsInWindow = MarginProfileAnalyzer.minActiveColsInWindow,
    this.flatDarkBleedLumaDelta = MarginProfileAnalyzer.flatDarkBleedLumaDelta,
    this.flatDarkBleedRowRatio = MarginProfileAnalyzer.flatDarkBleedRowRatio,
    this.flatBleedLookaheadRatio = MarginProfileAnalyzer.flatBleedLookaheadRatio,
    this.minShadowRampRiseLuma = MarginProfileAnalyzer.minShadowRampRiseLuma,
    this.minContentWidthRatio = MarginProfileAnalyzer.minContentWidthRatio,
    this.minActiveRowRatio = MarginProfileAnalyzer.minActiveRowRatio,
    this.flushThreshold = MarginProfileAnalyzer.flushThreshold,
    this.minAsymmetryRatio = MarginProfileAnalyzer.minAsymmetryRatio,
    this.maxPaddingRatio = MarginProfileAnalyzer.maxPaddingRatio,
    this.edgeBandWidthRatio = MarginProfileAnalyzer.edgeBandWidthRatio,
    this.minEdgeBandWidthCols = MarginProfileAnalyzer.minEdgeBandWidthCols,
    this.edgeInkLumaDiffThreshold = MarginProfileAnalyzer.edgeInkLumaDiffThreshold,
    this.minMarginPaperSamplePixels = MarginProfileAnalyzer.minMarginPaperSamplePixels,
  });

  /// Default configuration matching all [MarginProfileAnalyzer] static constants.
  static const MarginProfileConfig defaults = MarginProfileConfig();

  final int minLogicWidthPixels;
  final int minImageHeightPixels;
  final double verticalTrimRatio;
  final int maxPaperSampleCols;
  final int maxPaperSampleRows;
  final double minPaperLuma;
  final int maxPaperChroma;
  final double minWhiteCandidateRatio;
  final int paperHistogramBinSize;
  final double paperClusterRadius;
  final double minPaperClusterRatio;
  final double maxPaperSpread;
  final double sharpGradThreshold;
  final double minColSharpRowRatio;
  final int contentWindowCols;
  final int minActiveColsInWindow;
  final double flatDarkBleedLumaDelta;
  final double flatDarkBleedRowRatio;
  final double flatBleedLookaheadRatio;
  final double minShadowRampRiseLuma;
  final double minContentWidthRatio;
  final double minActiveRowRatio;
  final double flushThreshold;
  final double minAsymmetryRatio;
  final double maxPaddingRatio;
  final double edgeBandWidthRatio;
  final int minEdgeBandWidthCols;
  final double edgeInkLumaDiffThreshold;
  final int minMarginPaperSamplePixels;

  MarginProfileConfig copyWith({
    int? minLogicWidthPixels,
    int? minImageHeightPixels,
    double? verticalTrimRatio,
    int? maxPaperSampleCols,
    int? maxPaperSampleRows,
    double? minPaperLuma,
    int? maxPaperChroma,
    double? minWhiteCandidateRatio,
    int? paperHistogramBinSize,
    double? paperClusterRadius,
    double? minPaperClusterRatio,
    double? maxPaperSpread,
    double? sharpGradThreshold,
    double? minColSharpRowRatio,
    int? contentWindowCols,
    int? minActiveColsInWindow,
    double? flatDarkBleedLumaDelta,
    double? flatDarkBleedRowRatio,
    double? flatBleedLookaheadRatio,
    double? minShadowRampRiseLuma,
    double? minContentWidthRatio,
    double? minActiveRowRatio,
    double? flushThreshold,
    double? minAsymmetryRatio,
    double? maxPaddingRatio,
    double? edgeBandWidthRatio,
    int? minEdgeBandWidthCols,
    double? edgeInkLumaDiffThreshold,
    int? minMarginPaperSamplePixels,
  }) {
    return MarginProfileConfig(
      minLogicWidthPixels: minLogicWidthPixels ?? this.minLogicWidthPixels,
      minImageHeightPixels: minImageHeightPixels ?? this.minImageHeightPixels,
      verticalTrimRatio: verticalTrimRatio ?? this.verticalTrimRatio,
      maxPaperSampleCols: maxPaperSampleCols ?? this.maxPaperSampleCols,
      maxPaperSampleRows: maxPaperSampleRows ?? this.maxPaperSampleRows,
      minPaperLuma: minPaperLuma ?? this.minPaperLuma,
      maxPaperChroma: maxPaperChroma ?? this.maxPaperChroma,
      minWhiteCandidateRatio: minWhiteCandidateRatio ?? this.minWhiteCandidateRatio,
      paperHistogramBinSize: paperHistogramBinSize ?? this.paperHistogramBinSize,
      paperClusterRadius: paperClusterRadius ?? this.paperClusterRadius,
      minPaperClusterRatio: minPaperClusterRatio ?? this.minPaperClusterRatio,
      maxPaperSpread: maxPaperSpread ?? this.maxPaperSpread,
      sharpGradThreshold: sharpGradThreshold ?? this.sharpGradThreshold,
      minColSharpRowRatio: minColSharpRowRatio ?? this.minColSharpRowRatio,
      contentWindowCols: contentWindowCols ?? this.contentWindowCols,
      minActiveColsInWindow: minActiveColsInWindow ?? this.minActiveColsInWindow,
      flatDarkBleedLumaDelta: flatDarkBleedLumaDelta ?? this.flatDarkBleedLumaDelta,
      flatDarkBleedRowRatio: flatDarkBleedRowRatio ?? this.flatDarkBleedRowRatio,
      flatBleedLookaheadRatio: flatBleedLookaheadRatio ?? this.flatBleedLookaheadRatio,
      minShadowRampRiseLuma: minShadowRampRiseLuma ?? this.minShadowRampRiseLuma,
      minContentWidthRatio: minContentWidthRatio ?? this.minContentWidthRatio,
      minActiveRowRatio: minActiveRowRatio ?? this.minActiveRowRatio,
      flushThreshold: flushThreshold ?? this.flushThreshold,
      minAsymmetryRatio: minAsymmetryRatio ?? this.minAsymmetryRatio,
      maxPaddingRatio: maxPaddingRatio ?? this.maxPaddingRatio,
      edgeBandWidthRatio: edgeBandWidthRatio ?? this.edgeBandWidthRatio,
      minEdgeBandWidthCols: minEdgeBandWidthCols ?? this.minEdgeBandWidthCols,
      edgeInkLumaDiffThreshold: edgeInkLumaDiffThreshold ?? this.edgeInkLumaDiffThreshold,
      minMarginPaperSamplePixels: minMarginPaperSamplePixels ?? this.minMarginPaperSamplePixels,
    );
  }

  /// Returns a sanitized copy with non-finite floats replaced by defaults and
  /// all fields clamped to physically valid ranges.
  MarginProfileConfig sanitized() {
    final int sContentWindowCols = _clampMinInt(contentWindowCols, 1);
    return MarginProfileConfig(
      minLogicWidthPixels: _clampMinInt(minLogicWidthPixels, 1),
      minImageHeightPixels: _clampMinInt(minImageHeightPixels, 1),
      verticalTrimRatio: _clampDouble(
        verticalTrimRatio,
        MarginProfileAnalyzer.verticalTrimRatio,
        0.0,
        0.45,
      ),
      maxPaperSampleCols: _clampMinInt(maxPaperSampleCols, 1),
      maxPaperSampleRows: _clampMinInt(maxPaperSampleRows, 1),
      minPaperLuma: _clampDouble(
        minPaperLuma,
        MarginProfileAnalyzer.minPaperLuma,
        0.0,
        255.0,
      ),
      maxPaperChroma: _clampInt(maxPaperChroma, 0, 255),
      minWhiteCandidateRatio: _clampDouble(
        minWhiteCandidateRatio,
        MarginProfileAnalyzer.minWhiteCandidateRatio,
        0.0,
        1.0,
      ),
      paperHistogramBinSize: _clampInt(paperHistogramBinSize, 1, 256),
      paperClusterRadius: _clampDouble(
        paperClusterRadius,
        MarginProfileAnalyzer.paperClusterRadius,
        0.0,
        255.0,
      ),
      minPaperClusterRatio: _clampDouble(
        minPaperClusterRatio,
        MarginProfileAnalyzer.minPaperClusterRatio,
        0.0,
        1.0,
      ),
      maxPaperSpread: _clampDouble(
        maxPaperSpread,
        MarginProfileAnalyzer.maxPaperSpread,
        0.0,
        255.0,
      ),
      sharpGradThreshold: _clampDouble(
        sharpGradThreshold,
        MarginProfileAnalyzer.sharpGradThreshold,
        0.0,
        255.0,
      ),
      minColSharpRowRatio: _clampDouble(
        minColSharpRowRatio,
        MarginProfileAnalyzer.minColSharpRowRatio,
        0.0,
        1.0,
      ),
      contentWindowCols: sContentWindowCols,
      minActiveColsInWindow: _clampInt(minActiveColsInWindow, 1, sContentWindowCols),
      flatDarkBleedLumaDelta: _clampDouble(
        flatDarkBleedLumaDelta,
        MarginProfileAnalyzer.flatDarkBleedLumaDelta,
        0.0,
        255.0,
      ),
      flatDarkBleedRowRatio: _clampDouble(
        flatDarkBleedRowRatio,
        MarginProfileAnalyzer.flatDarkBleedRowRatio,
        0.0,
        1.0,
      ),
      flatBleedLookaheadRatio: _clampDouble(
        flatBleedLookaheadRatio,
        MarginProfileAnalyzer.flatBleedLookaheadRatio,
        0.0,
        1.0,
      ),
      minShadowRampRiseLuma: _clampDouble(
        minShadowRampRiseLuma,
        MarginProfileAnalyzer.minShadowRampRiseLuma,
        0.0,
        255.0,
      ),
      minContentWidthRatio: _clampDouble(
        minContentWidthRatio,
        MarginProfileAnalyzer.minContentWidthRatio,
        0.0,
        1.0,
      ),
      minActiveRowRatio: _clampDouble(
        minActiveRowRatio,
        MarginProfileAnalyzer.minActiveRowRatio,
        0.0,
        1.0,
      ),
      flushThreshold: _clampDouble(
        flushThreshold,
        MarginProfileAnalyzer.flushThreshold,
        0.0,
        1.0,
      ),
      minAsymmetryRatio: _clampDouble(
        minAsymmetryRatio,
        MarginProfileAnalyzer.minAsymmetryRatio,
        0.0,
        1.0,
      ),
      maxPaddingRatio: _clampDouble(
        maxPaddingRatio,
        MarginProfileAnalyzer.maxPaddingRatio,
        0.0,
        1.0,
      ),
      edgeBandWidthRatio: _clampDouble(
        edgeBandWidthRatio,
        MarginProfileAnalyzer.edgeBandWidthRatio,
        0.0,
        1.0,
      ),
      minEdgeBandWidthCols: _clampMinInt(minEdgeBandWidthCols, 1),
      edgeInkLumaDiffThreshold: _clampDouble(
        edgeInkLumaDiffThreshold,
        MarginProfileAnalyzer.edgeInkLumaDiffThreshold,
        0.0,
        255.0,
      ),
      minMarginPaperSamplePixels: _clampMinInt(minMarginPaperSamplePixels, 1),
    );
  }

  /// Stable deterministic cache key built from all 29 sanitized fields.
  String get fingerprint {
    final MarginProfileConfig s = sanitized();
    return <String>[
      '${s.minLogicWidthPixels}',
      '${s.minImageHeightPixels}',
      _fmtDouble(s.verticalTrimRatio),
      '${s.maxPaperSampleCols}',
      '${s.maxPaperSampleRows}',
      _fmtDouble(s.minPaperLuma),
      '${s.maxPaperChroma}',
      _fmtDouble(s.minWhiteCandidateRatio),
      '${s.paperHistogramBinSize}',
      _fmtDouble(s.paperClusterRadius),
      _fmtDouble(s.minPaperClusterRatio),
      _fmtDouble(s.maxPaperSpread),
      _fmtDouble(s.sharpGradThreshold),
      _fmtDouble(s.minColSharpRowRatio),
      '${s.contentWindowCols}',
      '${s.minActiveColsInWindow}',
      _fmtDouble(s.flatDarkBleedLumaDelta),
      _fmtDouble(s.flatDarkBleedRowRatio),
      _fmtDouble(s.flatBleedLookaheadRatio),
      _fmtDouble(s.minShadowRampRiseLuma),
      _fmtDouble(s.minContentWidthRatio),
      _fmtDouble(s.minActiveRowRatio),
      _fmtDouble(s.flushThreshold),
      _fmtDouble(s.minAsymmetryRatio),
      _fmtDouble(s.maxPaddingRatio),
      _fmtDouble(s.edgeBandWidthRatio),
      '${s.minEdgeBandWidthCols}',
      _fmtDouble(s.edgeInkLumaDiffThreshold),
      '${s.minMarginPaperSamplePixels}',
    ].join('|');
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is MarginProfileConfig &&
        other.minLogicWidthPixels == minLogicWidthPixels &&
        other.minImageHeightPixels == minImageHeightPixels &&
        other.verticalTrimRatio == verticalTrimRatio &&
        other.maxPaperSampleCols == maxPaperSampleCols &&
        other.maxPaperSampleRows == maxPaperSampleRows &&
        other.minPaperLuma == minPaperLuma &&
        other.maxPaperChroma == maxPaperChroma &&
        other.minWhiteCandidateRatio == minWhiteCandidateRatio &&
        other.paperHistogramBinSize == paperHistogramBinSize &&
        other.paperClusterRadius == paperClusterRadius &&
        other.minPaperClusterRatio == minPaperClusterRatio &&
        other.maxPaperSpread == maxPaperSpread &&
        other.sharpGradThreshold == sharpGradThreshold &&
        other.minColSharpRowRatio == minColSharpRowRatio &&
        other.contentWindowCols == contentWindowCols &&
        other.minActiveColsInWindow == minActiveColsInWindow &&
        other.flatDarkBleedLumaDelta == flatDarkBleedLumaDelta &&
        other.flatDarkBleedRowRatio == flatDarkBleedRowRatio &&
        other.flatBleedLookaheadRatio == flatBleedLookaheadRatio &&
        other.minShadowRampRiseLuma == minShadowRampRiseLuma &&
        other.minContentWidthRatio == minContentWidthRatio &&
        other.minActiveRowRatio == minActiveRowRatio &&
        other.flushThreshold == flushThreshold &&
        other.minAsymmetryRatio == minAsymmetryRatio &&
        other.maxPaddingRatio == maxPaddingRatio &&
        other.edgeBandWidthRatio == edgeBandWidthRatio &&
        other.minEdgeBandWidthCols == minEdgeBandWidthCols &&
        other.edgeInkLumaDiffThreshold == edgeInkLumaDiffThreshold &&
        other.minMarginPaperSamplePixels == minMarginPaperSamplePixels;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        minLogicWidthPixels,
        minImageHeightPixels,
        verticalTrimRatio,
        maxPaperSampleCols,
        maxPaperSampleRows,
        minPaperLuma,
        maxPaperChroma,
        minWhiteCandidateRatio,
        paperHistogramBinSize,
        paperClusterRadius,
        minPaperClusterRatio,
        maxPaperSpread,
        sharpGradThreshold,
        minColSharpRowRatio,
        contentWindowCols,
        minActiveColsInWindow,
        flatDarkBleedLumaDelta,
        flatDarkBleedRowRatio,
        flatBleedLookaheadRatio,
        minShadowRampRiseLuma,
        minContentWidthRatio,
        minActiveRowRatio,
        flushThreshold,
        minAsymmetryRatio,
        maxPaddingRatio,
        edgeBandWidthRatio,
        minEdgeBandWidthCols,
        edgeInkLumaDiffThreshold,
        minMarginPaperSamplePixels,
      ]);

  static double _clampDouble(double v, double fallback, double min, double max) {
    if (!v.isFinite) {
      return fallback;
    }
    final double clamped = v.clamp(min, max).toDouble();
    return clamped == 0.0 ? 0.0 : clamped;
  }

  static int _clampInt(int v, int min, int max) =>
      v < min ? min : (v > max ? max : v);

  static int _clampMinInt(int v, int min) => v < min ? min : v;

  static String _fmtDouble(double v) => (v == 0.0 ? 0.0 : v).toString();
}

/// Pure-Dart white-paper horizontal margin analyzer for manga pages (MVP Stage A).
abstract final class MarginProfileAnalyzer {
  // ---------------------------------------------------------------------------
  // Named thresholds & band widths (Stage A specification)
  // ---------------------------------------------------------------------------

  /// Minimum logical page width in pixels required for horizontal gradient and band sampling.
  static const int minLogicWidthPixels = 16;

  /// Minimum image height in pixels required after vertical edge trimming.
  static const int minImageHeightPixels = 16;

  /// Top and bottom vertical margin ratio ignored during content, active-row, and edge-ink scans
  /// so headers, footers, and scan trims do not distort horizontal margin detection.
  static const double verticalTrimRatio = 0.03;

  /// Target upper bound on grid-sampled columns during paper color estimation (stride=1 below this).
  static const int maxPaperSampleCols = 160;

  /// Target upper bound on grid-sampled rows during paper color estimation (stride=1 below this).
  static const int maxPaperSampleRows = 200;

  /// Minimum Rec.601 luma (`0..255`) for a pixel to qualify as white/off-white paper candidate.
  static const double minPaperLuma = 200.0;

  /// Maximum RGB channel span (`max(r,g,b) - min(r,g,b)`) for low-chroma paper candidates.
  static const int maxPaperChroma = 32;

  /// Minimum fraction of sampled logical-page pixels that must pass bright/low-chroma criteria;
  /// below this threshold the page is classified as [MarginProfileReason.notWhitePaper].
  static const double minWhiteCandidateRatio = 0.15;

  /// Luma histogram bin width (`0..255`) used to locate the dominant white-paper brightness peak.
  static const int paperHistogramBinSize = 4;

  /// Maximum luma distance from the histogram mode peak included in the median paper cluster.
  static const double paperClusterRadius = 12.0;

  /// Minimum fraction of total sampled pixels that must fall inside the dominant paper mode cluster.
  static const double minPaperClusterRatio = 0.22;

  /// Maximum allowed cluster RGB spread (`mean(sqrt(dR^2 + dG^2 + dB^2) / sqrt(3))`).
  static const double maxPaperSpread = 6.0;

  /// Minimum `centralSpan2` local horizontal luma jump (`|L(x+1) - L(x-1)|`) to count as a sharp edge.
  /// Chosen well above smooth binding shadows (`<= ~15/step`) and below text/frame strokes.
  static const double sharpGradThreshold = 36.0;

  /// Minimum fraction of effective rows in a column that must have a sharp gradient
  /// to mark that column active, suppressing isolated margin dust/specks.
  static const double minColSharpRowRatio = 0.04;

  /// Sliding column stability window width used when scanning inward from page edges.
  static const int contentWindowCols = 5;

  /// Minimum number of active columns required within [contentWindowCols] (`1px` thin isolated
  /// line illuminates at most 2 cols in `centralSpan2`, whereas `2px+` borders hit >= 3 cols).
  static const int minActiveColsInWindow = 3;

  /// Luma deficit relative to paper luma considered dark ink when checking flat outer bleed blocks.
  static const double flatDarkBleedLumaDelta = 80.0;

  /// Minimum fraction of effective rows in the outermost column that must be dark ink
  /// to evaluate flat dark bleed protection.
  static const double flatDarkBleedRowRatio = 0.25;

  /// Lookahead ratio of logical width used to distinguish flat dark bleed from a smooth inward spine shadow ramp.
  static const double flatBleedLookaheadRatio = 0.06;

  /// Minimum inward luma brightening required over the lookahead span to treat dark edge pixels
  /// as a smooth binding shadow ramp rather than a solid flat bleed block.
  static const double minShadowRampRiseLuma = 25.0;

  /// Minimum normalized content width relative to logical page width (`noContentBounds` guard).
  static const double minContentWidthRatio = 0.25;

  /// Minimum fraction of effective rows containing at least one sharp gradient pixel
  /// (`noContentBounds` near-blank guard; full-height vertically bleeding pages easily exceed this).
  static const double minActiveRowRatio = 0.20;

  /// Normalized margin threshold below which an edge is considered flush against the page boundary.
  static const double flushThreshold = 0.01;

  /// Deadzone ratio: when `|mL - mR| <= minAsymmetryRatio`, margins are already balanced.
  static const double minAsymmetryRatio = 0.015;

  /// Maximum horizontal padding allowed relative to logical page width.
  static const double maxPaddingRatio = 0.15;

  /// Diagnostic outer edge band width relative to logical page width.
  static const double edgeBandWidthRatio = 0.015;

  /// Minimum pixel width of the diagnostic outer edge bands.
  static const int minEdgeBandWidthCols = 2;

  /// Minimum luma difference from [MarginProfile.paperColor] within outer edge bands
  /// counted toward [MarginProfile.leftEdgeInkRatio] and [MarginProfile.rightEdgeInkRatio].
  static const double edgeInkLumaDiffThreshold = 28.0;

  /// Minimum qualified bright/low-chroma pixels inside left+right margin bands required
  /// to compute diagnostic [MarginProfile.marginPaperColor].
  static const int minMarginPaperSamplePixels = 24;

  /// Analyzes horizontal paper margins for `[colStart, colEnd)` in [rgba] (`width` x `height`).
  ///
  /// Fixed evaluation order:
  /// 1. `invalidInput`
  /// 2. `notWhitePaper` / `lowPaperConfidence`
  /// 3. `noContentBounds`
  /// 4. `bothSidesFlush`
  /// 5. `alreadyAligned`
  /// 6. `bleedRisk`
  /// 7. `paddingTooLarge`
  /// 8. `enabled`
  static MarginProfile analyze({
    required Uint8List rgba,
    required int width,
    required int height,
    required int colStart,
    required int colEnd,
    MarginBindingSide bindingSide = MarginBindingSide.none,
    MarginProfileConfig config = MarginProfileConfig.defaults,
  }) {
    final MarginProfileConfig cfg = config.sanitized();

    // -------------------------------------------------------------------------
    // 1. invalidInput
    // -------------------------------------------------------------------------
    if (!_isValidInput(
      rgba: rgba,
      width: width,
      height: height,
      colStart: colStart,
      colEnd: colEnd,
      cfg: cfg,
    )) {
      return _disabled(
        reason: MarginProfileReason.invalidInput,
        paperColor: 0xFFFFFFFF,
      );
    }

    final int logicWidth = colEnd - colStart;
    final int yStart = math.max(0, (height * cfg.verticalTrimRatio).floor());
    final int yEnd = math.min(height, height - (height * cfg.verticalTrimRatio).floor());
    if (yEnd <= yStart) {
      return _disabled(
        reason: MarginProfileReason.invalidInput,
        paperColor: 0xFFFFFFFF,
      );
    }
    final int effectiveHeight = yEnd - yStart;

    // -------------------------------------------------------------------------
    // 2. Paper color estimation & notWhitePaper / lowPaperConfidence
    // -------------------------------------------------------------------------
    final _PaperEstimate paper = _estimatePaperColor(
      rgba: rgba,
      width: width,
      height: height,
      colStart: colStart,
      colEnd: colEnd,
      cfg: cfg,
    );

    if (!paper.hasWhiteCandidates) {
      return _disabled(
        reason: MarginProfileReason.notWhitePaper,
        paperColor: paper.paperColor,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
      );
    }

    final double paperLuma = _lumaOfRgb(
      (paper.paperColor >> 16) & 0xFF,
      (paper.paperColor >> 8) & 0xFF,
      paper.paperColor & 0xFF,
    );

    // Precompute diagnostic edge ink ratios cleanly from the valid paper estimate.
    final int bandWidth = math.min(
      logicWidth,
      math.max(cfg.minEdgeBandWidthCols, (logicWidth * cfg.edgeBandWidthRatio).round()),
    );
    final double leftEdgeInkRatio = _computeEdgeBandInkRatio(
      rgba: rgba,
      imageWidth: width,
      bandStart: colStart,
      bandEnd: colStart + bandWidth,
      yStart: yStart,
      yEnd: yEnd,
      paperLuma: paperLuma,
      cfg: cfg,
    );
    final double rightEdgeInkRatio = _computeEdgeBandInkRatio(
      rgba: rgba,
      imageWidth: width,
      bandStart: colEnd - bandWidth,
      bandEnd: colEnd,
      yStart: yStart,
      yEnd: yEnd,
      paperLuma: paperLuma,
      cfg: cfg,
    );

    if (!paper.hasHighConfidence) {
      final double lowConf = cfg.minPaperClusterRatio <= 1e-6
          ? 0.0
          : ((paper.clusterRatio / cfg.minPaperClusterRatio) * 0.4).clamp(0.0, 0.4);
      return _disabled(
        reason: MarginProfileReason.lowPaperConfidence,
        paperColor: paper.paperColor,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: lowConf,
      );
    }

    // -------------------------------------------------------------------------
    // 3. Content bounds estimation & noContentBounds
    // -------------------------------------------------------------------------
    final _ContentBoundsResult bounds = _estimateContentBounds(
      rgba: rgba,
      imageWidth: width,
      colStart: colStart,
      colEnd: colEnd,
      yStart: yStart,
      yEnd: yEnd,
      effectiveHeight: effectiveHeight,
      paperLuma: paperLuma,
      cfg: cfg,
    );

    if (!bounds.found ||
        bounds.contentWidthRatio < cfg.minContentWidthRatio ||
        bounds.activeRowRatio < cfg.minActiveRowRatio) {
      return _disabled(
        reason: MarginProfileReason.noContentBounds,
        paperColor: paper.paperColor,
        mL: bounds.found ? bounds.mL : 0.0,
        mR: bounds.found ? bounds.mR : 0.0,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: 0.0,
      );
    }

    final int? marginPaperColor = _computeMarginPaperColor(
      rgba: rgba,
      imageWidth: width,
      colStart: colStart,
      colEnd: colEnd,
      yStart: yStart,
      yEnd: yEnd,
      leftLocalCol: bounds.leftLocalCol!,
      rightLocalCol: bounds.rightLocalCol!,
      cfg: cfg,
    );
    final bool leftForced = bounds.leftBoundForcedByFlatBleed;
    final bool rightForced = bounds.rightBoundForcedByFlatBleed;

    final double mL = bounds.mL;
    final double mR = bounds.mR;
    final double baseConfidence = _computeConfidence(
      paperClusterRatio: paper.clusterRatio,
      paperSpread: paper.spread,
      activeRowRatio: bounds.activeRowRatio,
      contentWidthRatio: bounds.contentWidthRatio,
      cfg: cfg,
    );

    // -------------------------------------------------------------------------
    // 4. bothSidesFlush
    // -------------------------------------------------------------------------
    final bool leftFlush = mL < cfg.flushThreshold;
    final bool rightFlush = mR < cfg.flushThreshold;
    if (leftFlush && rightFlush) {
      return _disabled(
        reason: MarginProfileReason.bothSidesFlush,
        paperColor: paper.paperColor,
        mL: mL,
        mR: mR,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: baseConfidence,
        marginPaperColor: marginPaperColor,
        leftBoundForcedByFlatBleed: leftForced,
        rightBoundForcedByFlatBleed: rightForced,
      );
    }

    // -------------------------------------------------------------------------
    // 5. alreadyAligned
    // -------------------------------------------------------------------------
    if ((mL - mR).abs() <= cfg.minAsymmetryRatio) {
      return _disabled(
        reason: MarginProfileReason.alreadyAligned,
        paperColor: paper.paperColor,
        mL: mL,
        mR: mR,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: baseConfidence,
        marginPaperColor: marginPaperColor,
        leftBoundForcedByFlatBleed: leftForced,
        rightBoundForcedByFlatBleed: rightForced,
      );
    }

    // -------------------------------------------------------------------------
    // 6. bleedRisk (strictly determined by flushThreshold & bindingSide)
    // -------------------------------------------------------------------------
    final bool leftBleedRisk = leftFlush && bindingSide != MarginBindingSide.left;
    final bool rightBleedRisk = rightFlush && bindingSide != MarginBindingSide.right;
    if (leftBleedRisk || rightBleedRisk) {
      return _disabled(
        reason: MarginProfileReason.bleedRisk,
        paperColor: paper.paperColor,
        mL: mL,
        mR: mR,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: baseConfidence,
        marginPaperColor: marginPaperColor,
        leftBoundForcedByFlatBleed: leftForced,
        rightBoundForcedByFlatBleed: rightForced,
      );
    }

    // -------------------------------------------------------------------------
    // 7. paddingTooLarge
    // -------------------------------------------------------------------------
    final double targetMargin = math.max(mL, mR);
    final double rawPadLeft = math.max(0.0, targetMargin - mL);
    final double rawPadRight = math.max(0.0, targetMargin - mR);
    final double requiredPadding = math.max(rawPadLeft, rawPadRight);

    if (requiredPadding > cfg.maxPaddingRatio + 1e-9) {
      return _disabled(
        reason: MarginProfileReason.paddingTooLarge,
        paperColor: paper.paperColor,
        mL: mL,
        mR: mR,
        paperClusterRatio: paper.clusterRatio,
        paperSpread: paper.spread,
        leftEdgeInkRatio: leftEdgeInkRatio,
        rightEdgeInkRatio: rightEdgeInkRatio,
        confidence: baseConfidence,
        marginPaperColor: marginPaperColor,
        leftBoundForcedByFlatBleed: leftForced,
        rightBoundForcedByFlatBleed: rightForced,
      );
    }

    // -------------------------------------------------------------------------
    // 8. enabled
    // -------------------------------------------------------------------------
    return MarginProfile(
      paperColor: paper.paperColor,
      mL: mL,
      mR: mR,
      padLeft: rawPadLeft,
      padRight: rawPadRight,
      confidence: baseConfidence,
      enabled: true,
      reason: MarginProfileReason.enabled,
      paperClusterRatio: paper.clusterRatio,
      paperSpread: paper.spread,
      leftEdgeInkRatio: leftEdgeInkRatio,
      rightEdgeInkRatio: rightEdgeInkRatio,
      marginPaperColor: marginPaperColor,
      leftBoundForcedByFlatBleed: leftForced,
      rightBoundForcedByFlatBleed: rightForced,
    );
  }

  static bool _isValidInput({
    required Uint8List rgba,
    required int width,
    required int height,
    required int colStart,
    required int colEnd,
    required MarginProfileConfig cfg,
  }) {
    if (width <= 0 || height < cfg.minImageHeightPixels) {
      return false;
    }
    if (width > (1 << 29) ~/ height) {
      return false;
    }
    if (rgba.length != width * height * 4) {
      return false;
    }
    if (colStart < 0 || colEnd > width || colStart >= colEnd) {
      return false;
    }
    if ((colEnd - colStart) < cfg.minLogicWidthPixels) {
      return false;
    }
    return true;
  }

  static MarginProfile _disabled({
    required MarginProfileReason reason,
    required int paperColor,
    double mL = 0.0,
    double mR = 0.0,
    double confidence = 0.0,
    double paperClusterRatio = 0.0,
    double paperSpread = 0.0,
    double leftEdgeInkRatio = 0.0,
    double rightEdgeInkRatio = 0.0,
    int? marginPaperColor,
    bool leftBoundForcedByFlatBleed = false,
    bool rightBoundForcedByFlatBleed = false,
  }) {
    return MarginProfile(
      paperColor: paperColor,
      mL: mL,
      mR: mR,
      padLeft: 0.0,
      padRight: 0.0,
      confidence: confidence.isFinite ? confidence.clamp(0.0, 1.0) : 0.0,
      enabled: false,
      reason: reason,
      paperClusterRatio: paperClusterRatio,
      paperSpread: paperSpread,
      leftEdgeInkRatio: leftEdgeInkRatio,
      rightEdgeInkRatio: rightEdgeInkRatio,
      marginPaperColor: marginPaperColor,
      leftBoundForcedByFlatBleed: leftBoundForcedByFlatBleed,
      rightBoundForcedByFlatBleed: rightBoundForcedByFlatBleed,
    );
  }

  static _PaperEstimate _estimatePaperColor({
    required Uint8List rgba,
    required int width,
    required int height,
    required int colStart,
    required int colEnd,
    required MarginProfileConfig cfg,
  }) {
    final int logicWidth = colEnd - colStart;
    final int stepX = math.max(1, logicWidth ~/ cfg.maxPaperSampleCols);
    final int stepY = math.max(1, height ~/ cfg.maxPaperSampleRows);

    final int numBins = (256 + cfg.paperHistogramBinSize - 1) ~/ cfg.paperHistogramBinSize;
    final Int32List lumaHist = Int32List(numBins);

    final List<int> allR = <int>[];
    final List<int> allG = <int>[];
    final List<int> allB = <int>[];

    final List<int> candR = <int>[];
    final List<int> candG = <int>[];
    final List<int> candB = <int>[];
    final List<double> candLuma = <double>[];

    int totalSamples = 0;

    for (int y = 0; y < height; y += stepY) {
      final int rowBase = y * width;
      for (int x = colStart; x < colEnd; x += stepX) {
        final int offset = (rowBase + x) * 4;
        final int r = rgba[offset];
        final int g = rgba[offset + 1];
        final int b = rgba[offset + 2];

        totalSamples++;
        allR.add(r);
        allG.add(g);
        allB.add(b);

        final double luma = _lumaOfRgb(r, g, b);
        final int maxC = math.max(r, math.max(g, b));
        final int minC = math.min(r, math.min(g, b));
        final int chroma = maxC - minC;

        if (luma >= cfg.minPaperLuma && chroma <= cfg.maxPaperChroma) {
          candR.add(r);
          candG.add(g);
          candB.add(b);
          candLuma.add(luma);

          final int bin = math.min(
            numBins - 1,
            math.max(0, luma.floor() ~/ cfg.paperHistogramBinSize),
          );
          lumaHist[bin]++;
        }
      }
    }

    if (totalSamples == 0) {
      return const _PaperEstimate(
        paperColor: 0xFFFFFFFF,
        clusterRatio: 0.0,
        spread: 0.0,
        hasWhiteCandidates: false,
        hasHighConfidence: false,
      );
    }

    final double whiteCandidateRatio = candLuma.length / totalSamples;
    if (candLuma.isEmpty || whiteCandidateRatio < cfg.minWhiteCandidateRatio) {
      // Diagnostic color from median of all samples when white-paper candidates are missing.
      final int fallbackR = _medianInt(allR);
      final int fallbackG = _medianInt(allG);
      final int fallbackB = _medianInt(allB);
      return _PaperEstimate(
        paperColor: _packArgb(fallbackR, fallbackG, fallbackB),
        clusterRatio: whiteCandidateRatio,
        spread: 0.0,
        hasWhiteCandidates: false,
        hasHighConfidence: false,
      );
    }

    // Locate histogram mode peak; break ties toward brighter paper bin.
    int modeBin = 0;
    int modeCount = -1;
    for (int bin = 0; bin < numBins; bin++) {
      if (lumaHist[bin] >= modeCount) {
        modeCount = lumaHist[bin];
        modeBin = bin;
      }
    }
    final double modeLuma = math.min(
      255.0,
      modeBin * cfg.paperHistogramBinSize + (cfg.paperHistogramBinSize * 0.5),
    );

    final List<int> clusterR = <int>[];
    final List<int> clusterG = <int>[];
    final List<int> clusterB = <int>[];
    for (int i = 0; i < candLuma.length; i++) {
      if ((candLuma[i] - modeLuma).abs() <= cfg.paperClusterRadius) {
        clusterR.add(candR[i]);
        clusterG.add(candG[i]);
        clusterB.add(candB[i]);
      }
    }

    if (clusterR.isEmpty) {
      return _PaperEstimate(
        paperColor: _packArgb(_medianInt(candR), _medianInt(candG), _medianInt(candB)),
        clusterRatio: 0.0,
        spread: 255.0,
        hasWhiteCandidates: true,
        hasHighConfidence: false,
      );
    }

    final int paperR = _medianInt(clusterR);
    final int paperG = _medianInt(clusterG);
    final int paperB = _medianInt(clusterB);
    final int paperColor = _packArgb(paperR, paperG, paperB);

    final double clusterRatio = clusterR.length / totalSamples;
    double spreadSum = 0.0;
    const double invSqrt3 = 0.5773502691896258;
    for (int i = 0; i < clusterR.length; i++) {
      final double dr = (clusterR[i] - paperR).toDouble();
      final double dg = (clusterG[i] - paperG).toDouble();
      final double db = (clusterB[i] - paperB).toDouble();
      spreadSum += math.sqrt(dr * dr + dg * dg + db * db) * invSqrt3;
    }
    final double spread = spreadSum / clusterR.length;

    final bool highConfidence =
        clusterRatio >= cfg.minPaperClusterRatio && spread <= cfg.maxPaperSpread;

    return _PaperEstimate(
      paperColor: paperColor,
      clusterRatio: clusterRatio,
      spread: spread,
      hasWhiteCandidates: true,
      hasHighConfidence: highConfidence,
    );
  }

  static _ContentBoundsResult _estimateContentBounds({
    required Uint8List rgba,
    required int imageWidth,
    required int colStart,
    required int colEnd,
    required int yStart,
    required int yEnd,
    required int effectiveHeight,
    required double paperLuma,
    required MarginProfileConfig cfg,
  }) {
    final int logicWidth = colEnd - colStart;
    final Int32List colSharpCounts = Int32List(logicWidth);
    final Float64List colMeanLuma = Float64List(logicWidth);
    final Int32List colDarkCounts = Int32List(logicWidth);
    int activeRows = 0;

    final Float64List rowLuma = Float64List(logicWidth);
    for (int y = yStart; y < yEnd; y++) {
      final int rowBase = y * imageWidth;
      for (int i = 0; i < logicWidth; i++) {
        final int offset = (rowBase + colStart + i) * 4;
        final double luma = _lumaOfRgb(
          rgba[offset],
          rgba[offset + 1],
          rgba[offset + 2],
        );
        rowLuma[i] = luma;
        colMeanLuma[i] += luma;
        if (paperLuma - luma >= cfg.flatDarkBleedLumaDelta) {
          colDarkCounts[i]++;
        }
      }

      bool rowHasSharp = false;
      for (int i = 0; i < logicWidth; i++) {
        final int prevIdx = i > 0 ? i - 1 : 0;
        final int nextIdx = i + 1 < logicWidth ? i + 1 : logicWidth - 1;
        final double spanGrad = (rowLuma[nextIdx] - rowLuma[prevIdx]).abs();
        if (spanGrad >= cfg.sharpGradThreshold) {
          colSharpCounts[i]++;
          rowHasSharp = true;
        }
      }
      if (rowHasSharp) {
        activeRows++;
      }
    }

    for (int i = 0; i < logicWidth; i++) {
      colMeanLuma[i] /= effectiveHeight;
    }

    final double activeRowRatio = activeRows / effectiveHeight;
    final List<bool> isActiveCol = List<bool>.generate(
      logicWidth,
      (i) => (colSharpCounts[i] / effectiveHeight) >= cfg.minColSharpRowRatio,
      growable: false,
    );

    final int windowLen = math.min(logicWidth, cfg.contentWindowCols);
    final int requiredActive = math.min(windowLen, cfg.minActiveColsInWindow);

    int? leftLocalCol;
    for (int i = 0; i <= logicWidth - windowLen; i++) {
      if (!isActiveCol[i]) {
        continue;
      }
      int activeInWin = 0;
      for (int j = 0; j < windowLen; j++) {
        if (isActiveCol[i + j]) {
          activeInWin++;
        }
      }
      if (activeInWin >= requiredActive) {
        leftLocalCol = i;
        break;
      }
    }

    int? rightLocalCol;
    for (int i = logicWidth - 1; i >= windowLen - 1; i--) {
      if (!isActiveCol[i]) {
        continue;
      }
      int activeInWin = 0;
      for (int j = 0; j < windowLen; j++) {
        if (isActiveCol[i - j]) {
          activeInWin++;
        }
      }
      if (activeInWin >= requiredActive) {
        rightLocalCol = i;
        break;
      }
    }

    // Refine outer boundary by 1px when centralSpan2 triggered on the clear paper column
    // immediately outside a crisp dark border or illustration stroke.
    if (leftLocalCol != null && leftLocalCol + 1 < logicWidth) {
      if (_isPureLookaheadTrigger(
        rgba: rgba,
        imageWidth: imageWidth,
        yStart: yStart,
        yEnd: yEnd,
        effectiveHeight: effectiveHeight,
        outerColX: colStart + leftLocalCol,
        boundaryColX: colStart + leftLocalCol + 1,
        prevColX: leftLocalCol > 0 ? colStart + leftLocalCol - 1 : colStart,
        cfg: cfg,
      )) {
        leftLocalCol = leftLocalCol + 1;
      }
    }

    if (rightLocalCol != null && rightLocalCol - 1 >= 0) {
      if (_isPureLookaheadTrigger(
        rgba: rgba,
        imageWidth: imageWidth,
        yStart: yStart,
        yEnd: yEnd,
        effectiveHeight: effectiveHeight,
        outerColX: colStart + rightLocalCol,
        boundaryColX: colStart + rightLocalCol - 1,
        prevColX: rightLocalCol + 1 < logicWidth ? colStart + rightLocalCol + 1 : colEnd - 1,
        cfg: cfg,
      )) {
        rightLocalCol = rightLocalCol - 1;
      }
    }

    // Handle solid flat dark bleed regions touching outer edges that lack internal gradients
    // (while leaving smooth inward-brightening grayscale binding shadows untouched).
    final int lookaheadCols = math.min(
      logicWidth ~/ 2,
      math.max(4, (logicWidth * cfg.flatBleedLookaheadRatio).round()),
    );
    bool leftForced = false;
    if (leftLocalCol != 0 &&
        _isFlatDarkOuterBleed(
          colDarkCounts: colDarkCounts,
          colMeanLuma: colMeanLuma,
          isActiveCol: isActiveCol,
          effectiveHeight: effectiveHeight,
          edgeIndex: 0,
          inwardStep: 1,
          lookaheadCols: lookaheadCols,
          cfg: cfg,
        )) {
      leftLocalCol = 0;
      leftForced = true;
    }
    bool rightForced = false;
    if (rightLocalCol != logicWidth - 1 &&
        _isFlatDarkOuterBleed(
          colDarkCounts: colDarkCounts,
          colMeanLuma: colMeanLuma,
          isActiveCol: isActiveCol,
          effectiveHeight: effectiveHeight,
          edgeIndex: logicWidth - 1,
          inwardStep: -1,
          lookaheadCols: lookaheadCols,
          cfg: cfg,
        )) {
      rightLocalCol = logicWidth - 1;
      rightForced = true;
    }

    if (leftLocalCol == null || rightLocalCol == null || leftLocalCol >= rightLocalCol) {
      return _ContentBoundsResult(
        found: false,
        mL: 0.0,
        mR: 0.0,
        contentWidthRatio: 0.0,
        activeRowRatio: activeRowRatio,
      );
    }

    final double mL = leftLocalCol / logicWidth;
    final double mR = (logicWidth - 1 - rightLocalCol) / logicWidth;
    final double contentWidthRatio = (rightLocalCol - leftLocalCol + 1) / logicWidth;

    return _ContentBoundsResult(
      found: true,
      mL: mL,
      mR: mR,
      contentWidthRatio: contentWidthRatio,
      activeRowRatio: activeRowRatio,
      leftLocalCol: leftLocalCol,
      rightLocalCol: rightLocalCol,
      leftBoundForcedByFlatBleed: leftForced,
      rightBoundForcedByFlatBleed: rightForced,
    );
  }

  /// Checks whether [outerColX] only became sharp because `centralSpan2` looked across to
  /// [boundaryColX] while the outer transition `[prevColX -> outerColX]` was smooth/paper.
  static bool _isPureLookaheadTrigger({
    required Uint8List rgba,
    required int imageWidth,
    required int yStart,
    required int yEnd,
    required int effectiveHeight,
    required int outerColX,
    required int boundaryColX,
    required int prevColX,
    required MarginProfileConfig cfg,
  }) {
    if (outerColX == prevColX) {
      return false;
    }
    int outerStepSharp = 0;
    int inwardStepSharp = 0;
    for (int y = yStart; y < yEnd; y++) {
      final int rowBase = y * imageWidth;
      final int pOff = (rowBase + prevColX) * 4;
      final int oOff = (rowBase + outerColX) * 4;
      final int bOff = (rowBase + boundaryColX) * 4;

      final double pL = _lumaOfRgb(rgba[pOff], rgba[pOff + 1], rgba[pOff + 2]);
      final double oL = _lumaOfRgb(rgba[oOff], rgba[oOff + 1], rgba[oOff + 2]);
      final double bL = _lumaOfRgb(rgba[bOff], rgba[bOff + 1], rgba[bOff + 2]);

      if ((oL - pL).abs() >= cfg.sharpGradThreshold * 0.5) {
        outerStepSharp++;
      }
      if ((bL - oL).abs() >= cfg.sharpGradThreshold) {
        inwardStepSharp++;
      }
    }
    return (outerStepSharp / effectiveHeight) < cfg.minColSharpRowRatio &&
        (inwardStepSharp / effectiveHeight) >= cfg.minColSharpRowRatio;
  }

  static bool _isFlatDarkOuterBleed({
    required Int32List colDarkCounts,
    required Float64List colMeanLuma,
    required List<bool> isActiveCol,
    required int effectiveHeight,
    required int edgeIndex,
    required int inwardStep,
    required int lookaheadCols,
    required MarginProfileConfig cfg,
  }) {
    if ((colDarkCounts[edgeIndex] / effectiveHeight) < cfg.flatDarkBleedRowRatio) {
      return false;
    }
    final double edgeLuma = colMeanLuma[edgeIndex];
    double maxLumaBeforeSharp = edgeLuma;
    int nonSharpSteps = 0;
    for (int step = 0; step < lookaheadCols; step++) {
      final int idx = edgeIndex + inwardStep * step;
      if (isActiveCol[idx]) {
        break;
      }
      nonSharpSteps++;
      if (colMeanLuma[idx] > maxLumaBeforeSharp) {
        maxLumaBeforeSharp = colMeanLuma[idx];
      }
    }
    // A sharp dark edge starting within the first couple of columns (e.g., 2px frame border
    // flush at the page edge) or a dark region failing to brighten smoothly inward is treated
    // as content bleed rather than a smooth spine binding shadow.
    if (nonSharpSteps < 3) {
      return true;
    }
    return (maxLumaBeforeSharp - edgeLuma) < cfg.minShadowRampRiseLuma;
  }

  static int? _computeMarginPaperColor({
    required Uint8List rgba,
    required int imageWidth,
    required int colStart,
    required int colEnd,
    required int yStart,
    required int yEnd,
    required int leftLocalCol,
    required int rightLocalCol,
    required MarginProfileConfig cfg,
  }) {
    final int logicWidth = colEnd - colStart;
    final int leftCols = leftLocalCol;
    final int rightCols = logicWidth - 1 - rightLocalCol;
    if (leftCols + rightCols < 2) {
      return null;
    }

    final int leftBandEnd = colStart + leftLocalCol;
    final int rightBandStart = colStart + rightLocalCol + 1;

    final List<int> marginR = <int>[];
    final List<int> marginG = <int>[];
    final List<int> marginB = <int>[];

    for (int y = yStart; y < yEnd; y++) {
      final int rowBase = y * imageWidth;
      for (int x = colStart; x < leftBandEnd; x++) {
        final int offset = (rowBase + x) * 4;
        final int r = rgba[offset];
        final int g = rgba[offset + 1];
        final int b = rgba[offset + 2];
        final double luma = _lumaOfRgb(r, g, b);
        final int chroma = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
        if (luma >= cfg.minPaperLuma && chroma <= cfg.maxPaperChroma) {
          marginR.add(r);
          marginG.add(g);
          marginB.add(b);
        }
      }
      for (int x = rightBandStart; x < colEnd; x++) {
        final int offset = (rowBase + x) * 4;
        final int r = rgba[offset];
        final int g = rgba[offset + 1];
        final int b = rgba[offset + 2];
        final double luma = _lumaOfRgb(r, g, b);
        final int chroma = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
        if (luma >= cfg.minPaperLuma && chroma <= cfg.maxPaperChroma) {
          marginR.add(r);
          marginG.add(g);
          marginB.add(b);
        }
      }
    }

    if (marginR.length < cfg.minMarginPaperSamplePixels) {
      return null;
    }
    return _packArgb(_medianInt(marginR), _medianInt(marginG), _medianInt(marginB));
  }

  static double _computeEdgeBandInkRatio({
    required Uint8List rgba,
    required int imageWidth,
    required int bandStart,
    required int bandEnd,
    required int yStart,
    required int yEnd,
    required double paperLuma,
    required MarginProfileConfig cfg,
  }) {
    int total = 0;
    int inkCount = 0;
    for (int y = yStart; y < yEnd; y++) {
      final int rowBase = y * imageWidth;
      for (int x = bandStart; x < bandEnd; x++) {
        final int offset = (rowBase + x) * 4;
        final double luma = _lumaOfRgb(rgba[offset], rgba[offset + 1], rgba[offset + 2]);
        total++;
        if ((luma - paperLuma).abs() > cfg.edgeInkLumaDiffThreshold) {
          inkCount++;
        }
      }
    }
    if (total == 0) {
      return 0.0;
    }
    return inkCount / total;
  }

  static double _computeConfidence({
    required double paperClusterRatio,
    required double paperSpread,
    required double activeRowRatio,
    required double contentWidthRatio,
    required MarginProfileConfig cfg,
  }) {
    final double clusterScore = cfg.minPaperClusterRatio >= 0.60
        ? (paperClusterRatio >= cfg.minPaperClusterRatio ? 1.0 : 0.35)
        : ((paperClusterRatio - cfg.minPaperClusterRatio) /
                math.max(0.05, 0.60 - cfg.minPaperClusterRatio))
            .clamp(0.35, 1.0);
    final double spreadScore = cfg.maxPaperSpread <= 1e-6
        ? (paperSpread <= 1e-6 ? 1.0 : 0.4)
        : (1.0 - (paperSpread / (cfg.maxPaperSpread * 1.25))).clamp(0.4, 1.0);
    final double rowScore = (activeRowRatio / 0.50).clamp(0.4, 1.0);
    final double widthScore = (contentWidthRatio / 0.65).clamp(0.4, 1.0);
    return (0.40 * clusterScore + 0.25 * spreadScore + 0.20 * rowScore + 0.15 * widthScore)
        .clamp(0.0, 1.0);
  }

  static double _lumaOfRgb(int r, int g, int b) =>
      (299 * r + 587 * g + 114 * b) / 1000.0;

  static int _packArgb(int r, int g, int b) =>
      0xFF000000 | ((r & 0xFF) << 16) | ((g & 0xFF) << 8) | (b & 0xFF);

  static int _medianInt(List<int> values) {
    if (values.isEmpty) {
      return 0;
    }
    final List<int> sorted = List<int>.from(values)..sort();
    return sorted[sorted.length ~/ 2];
  }
}

class _PaperEstimate {
  const _PaperEstimate({
    required this.paperColor,
    required this.clusterRatio,
    required this.spread,
    required this.hasWhiteCandidates,
    required this.hasHighConfidence,
  });

  final int paperColor;
  final double clusterRatio;
  final double spread;
  final bool hasWhiteCandidates;
  final bool hasHighConfidence;
}

class _ContentBoundsResult {
  const _ContentBoundsResult({
    required this.found,
    required this.mL,
    required this.mR,
    required this.contentWidthRatio,
    required this.activeRowRatio,
    this.leftLocalCol,
    this.rightLocalCol,
    this.leftBoundForcedByFlatBleed = false,
    this.rightBoundForcedByFlatBleed = false,
  });

  final bool found;
  final double mL;
  final double mR;
  final double contentWidthRatio;
  final double activeRowRatio;
  final int? leftLocalCol;
  final int? rightLocalCol;
  final bool leftBoundForcedByFlatBleed;
  final bool rightBoundForcedByFlatBleed;
}
