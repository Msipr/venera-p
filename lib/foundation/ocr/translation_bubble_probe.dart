import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:venera/foundation/ocr/ocr_models.dart';

const double translationBubbleProbeMappingTolerance = 1e-6;

enum TranslationBubbleProbeStatus {
  ready,
  rejected,
  invalidGeometry,
  mappingFailed,
  conflict,
  capacityInsufficient,
  fallback,
  notReady,
}

enum TranslationBubbleProbeReason {
  none,
  invalidDimensions,
  invalidPixelData,
  invalidCropRect,
  invalidTargetMapping,
  invalidOcrBounds,
  ocrBoundsOutsideCrop,
  coordinateOutsideImage,
  coordinateOutsideCrop,
  invalidPixelCoordinate,
  probeNotImplemented,
}

class TranslationBubbleProbePixelData {
  TranslationBubbleProbePixelData({
    required this.width,
    required this.height,
    required Uint8List rgbaBytes,
  }) : _rgbaBytes = Uint8List.fromList(rgbaBytes);

  final int width;
  final int height;
  final Uint8List _rgbaBytes;

  int get byteLength => _rgbaBytes.length;

  bool get isValid =>
      width > 0 && height > 0 && _rgbaBytes.length == width * height * 4;

  Uint8List copyRgbaBytes() => Uint8List.fromList(_rgbaBytes);

  TranslationBubbleRgbaPixel? pixelAt(int x, int y) {
    if (!isValid || x < 0 || y < 0 || x >= width || y >= height) return null;
    final offset = (y * width + x) * 4;
    return TranslationBubbleRgbaPixel(
      red: _rgbaBytes[offset],
      green: _rgbaBytes[offset + 1],
      blue: _rgbaBytes[offset + 2],
      alpha: _rgbaBytes[offset + 3],
    );
  }
}

class TranslationBubbleRgbaPixel {
  const TranslationBubbleRgbaPixel({
    required this.red,
    required this.green,
    required this.blue,
    required this.alpha,
  });

  final int red;
  final int green;
  final int blue;
  final int alpha;
}

class TranslationBubbleProbeInput {
  TranslationBubbleProbeInput({
    required this.pixels,
    required this.originalWidth,
    required this.originalHeight,
    required this.ocrBounds,
    required this.destRect,
    this.cropRect,
    List<OcrBounds> clusterBounds = const <OcrBounds>[],
    this.devicePixelRatio = 1,
  }) : clusterBounds = List<OcrBounds>.unmodifiable(clusterBounds);

  /// A copied RGBA8888 raster, before any crop is applied.
  final TranslationBubbleProbePixelData pixels;

  /// Full source image dimensions. OCR bounds and [cropRect] are normalized
  /// against this image, regardless of the sampled raster's resolution.
  final int originalWidth;
  final int originalHeight;

  /// OCR and cluster bounds use full-page normalized coordinates in [0, 1].
  final OcrBounds ocrBounds;
  final List<OcrBounds> clusterBounds;

  /// Normalized full-page crop. Null denotes the whole page.
  final Rect? cropRect;

  /// Actual destination in Flutter logical pixels, after BoxFit/alignment.
  final Rect destRect;

  /// Validated as render metadata; destination coordinates remain logical
  /// pixels and are not multiplied by the device pixel ratio.
  final double devicePixelRatio;
}

class TranslationBubbleProbeDiagnostic {
  const TranslationBubbleProbeDiagnostic({
    required this.status,
    required this.reason,
    this.confidence = 0,
  });

  final TranslationBubbleProbeStatus status;
  final TranslationBubbleProbeReason reason;
  final double confidence;
}

class TranslationBubbleProbeResult {
  const TranslationBubbleProbeResult({required this.diagnostic, this.mapping});

  final TranslationBubbleProbeDiagnostic diagnostic;
  final TranslationBubbleProbeMapping? mapping;

  bool get isReady =>
      diagnostic.status == TranslationBubbleProbeStatus.ready &&
      mapping != null;
}

class TranslationBubbleProbeBoundsMapping {
  const TranslationBubbleProbeBoundsMapping({
    required this.sampleEdges,
    required this.cropLocal,
    required this.destination,
  });

  /// Continuous sample-raster edge coordinates, not rounded pixel indexes.
  final Rect sampleEdges;
  final Rect cropLocal;

  /// Stage 3d-4c destination coordinates in Flutter logical pixels.
  final Rect destination;
}

class TranslationBubbleProbeMapping {
  TranslationBubbleProbeMapping._({
    required TranslationBubbleProbeInput input,
    required this.cropRect,
  }) : _input = input;

  final TranslationBubbleProbeInput _input;
  final Rect cropRect;

  int get sampleWidth => _input.pixels.width;
  int get sampleHeight => _input.pixels.height;
  Rect get destRect => _input.destRect;

  static TranslationBubbleProbeResult validate(
    TranslationBubbleProbeInput input,
  ) {
    TranslationBubbleProbeResult failed(
      TranslationBubbleProbeStatus status,
      TranslationBubbleProbeReason reason,
    ) => TranslationBubbleProbeResult(
      diagnostic: TranslationBubbleProbeDiagnostic(
        status: status,
        reason: reason,
      ),
    );

    if (input.originalWidth <= 0 ||
        input.originalHeight <= 0 ||
        input.pixels.width <= 0 ||
        input.pixels.height <= 0) {
      return failed(
        TranslationBubbleProbeStatus.invalidGeometry,
        TranslationBubbleProbeReason.invalidDimensions,
      );
    }
    if (!input.pixels.isValid) {
      return failed(
        TranslationBubbleProbeStatus.rejected,
        TranslationBubbleProbeReason.invalidPixelData,
      );
    }

    final crop = input.cropRect ?? const Rect.fromLTWH(0, 0, 1, 1);
    if (!_isNormalizedRect(crop)) {
      return failed(
        TranslationBubbleProbeStatus.invalidGeometry,
        TranslationBubbleProbeReason.invalidCropRect,
      );
    }
    if (!_isFiniteRect(input.destRect) ||
        input.destRect.width <= 0 ||
        input.destRect.height <= 0 ||
        !input.devicePixelRatio.isFinite ||
        input.devicePixelRatio <= 0) {
      return failed(
        TranslationBubbleProbeStatus.mappingFailed,
        TranslationBubbleProbeReason.invalidTargetMapping,
      );
    }

    final bounds = <OcrBounds>[input.ocrBounds, ...input.clusterBounds];
    if (bounds.any((value) => !value.isValid)) {
      return failed(
        TranslationBubbleProbeStatus.mappingFailed,
        TranslationBubbleProbeReason.invalidOcrBounds,
      );
    }
    if (bounds.any((value) => !_boundsInsideRect(value, crop))) {
      return failed(
        TranslationBubbleProbeStatus.mappingFailed,
        TranslationBubbleProbeReason.ocrBoundsOutsideCrop,
      );
    }

    return TranslationBubbleProbeResult(
      diagnostic: const TranslationBubbleProbeDiagnostic(
        status: TranslationBubbleProbeStatus.ready,
        reason: TranslationBubbleProbeReason.none,
      ),
      mapping: TranslationBubbleProbeMapping._(input: input, cropRect: crop),
    );
  }

  /// Maps continuous sample-raster edge coordinates through the normalized
  /// page and crop. Coordinates on the right/bottom edge are valid boundaries.
  Offset? sampleEdgeToCropLocal(Offset sampleEdge) {
    if (!_isFiniteOffset(sampleEdge) ||
        sampleEdge.dx < 0 ||
        sampleEdge.dx > sampleWidth ||
        sampleEdge.dy < 0 ||
        sampleEdge.dy > sampleHeight) {
      return null;
    }
    final pageX = sampleEdge.dx / sampleWidth;
    final pageY = sampleEdge.dy / sampleHeight;
    if (!_contains(cropRect, Offset(pageX, pageY))) return null;
    return Offset(
      (pageX - cropRect.left) / cropRect.width,
      (pageY - cropRect.top) / cropRect.height,
    );
  }

  Offset? cropLocalToSampleEdge(Offset cropLocal) {
    if (!_isUnitOffset(cropLocal)) return null;
    return Offset(
      (cropRect.left + cropLocal.dx * cropRect.width) * sampleWidth,
      (cropRect.top + cropLocal.dy * cropRect.height) * sampleHeight,
    );
  }

  Offset? cropLocalToDestination(Offset cropLocal) {
    if (!_isUnitOffset(cropLocal)) return null;
    return Offset(
      destRect.left + cropLocal.dx * destRect.width,
      destRect.top + cropLocal.dy * destRect.height,
    );
  }

  Offset? destinationToCropLocal(Offset destination) {
    if (!_isFiniteOffset(destination) ||
        destination.dx < destRect.left ||
        destination.dx > destRect.right ||
        destination.dy < destRect.top ||
        destination.dy > destRect.bottom) {
      return null;
    }
    return Offset(
      (destination.dx - destRect.left) / destRect.width,
      (destination.dy - destRect.top) / destRect.height,
    );
  }

  /// Quantizes a crop-local point to the containing sample pixel using floor.
  /// Crop-edge results are constrained to pixels whose centers are within the
  /// crop, so a rounded index cannot refer to a pixel outside the crop.
  Offset? cropLocalToSamplePixelIndex(Offset cropLocal) {
    if (!_isUnitOffset(cropLocal)) return null;
    final minX = (cropRect.left * sampleWidth - 0.5).ceil();
    final maxX = (cropRect.right * sampleWidth - 0.5).floor();
    final minY = (cropRect.top * sampleHeight - 0.5).ceil();
    final maxY = (cropRect.bottom * sampleHeight - 0.5).floor();
    if (minX > maxX || minY > maxY) return null;

    final edge = cropLocalToSampleEdge(cropLocal)!;
    final x = (edge.dx.floor()).clamp(minX, maxX);
    final y = (edge.dy.floor()).clamp(minY, maxY);
    return Offset(x.toDouble(), y.toDouble());
  }

  TranslationBubbleProbeBoundsMapping? mapOcrBounds(OcrBounds bounds) {
    if (!bounds.isValid || !_boundsInsideRect(bounds, cropRect)) return null;
    final local = Rect.fromLTRB(
      (bounds.left - cropRect.left) / cropRect.width,
      (bounds.top - cropRect.top) / cropRect.height,
      (bounds.right - cropRect.left) / cropRect.width,
      (bounds.bottom - cropRect.top) / cropRect.height,
    );
    final sample = Rect.fromLTRB(
      bounds.left * sampleWidth,
      bounds.top * sampleHeight,
      bounds.right * sampleWidth,
      bounds.bottom * sampleHeight,
    );
    final destination = Rect.fromLTRB(
      destRect.left + local.left * destRect.width,
      destRect.top + local.top * destRect.height,
      destRect.left + local.right * destRect.width,
      destRect.top + local.bottom * destRect.height,
    );
    return TranslationBubbleProbeBoundsMapping(
      sampleEdges: sample,
      cropLocal: local,
      destination: destination,
    );
  }

  bool cropLocalRoundTrips(Offset point) {
    final sample = cropLocalToSampleEdge(point);
    final local = sample == null ? null : sampleEdgeToCropLocal(sample);
    final destination = cropLocalToDestination(point);
    final destinationLocal = destination == null
        ? null
        : destinationToCropLocal(destination);
    return local != null &&
        destinationLocal != null &&
        _offsetsWithinTolerance(point, local) &&
        _offsetsWithinTolerance(point, destinationLocal);
  }

  TranslationBubbleRgbaPixel? samplePixelAt(Offset pixelIndex) {
    if (!_isFiniteOffset(pixelIndex) ||
        pixelIndex.dx != pixelIndex.dx.truncateToDouble() ||
        pixelIndex.dy != pixelIndex.dy.truncateToDouble() ||
        !_pixelCenterInsideCrop(pixelIndex.dx.toInt(), pixelIndex.dy.toInt())) {
      return null;
    }
    return _input.pixels.pixelAt(pixelIndex.dx.toInt(), pixelIndex.dy.toInt());
  }

  bool _pixelCenterInsideCrop(int x, int y) {
    if (x < 0 || y < 0 || x >= sampleWidth || y >= sampleHeight) return false;
    final center = Offset((x + 0.5) / sampleWidth, (y + 0.5) / sampleHeight);
    return center.dx >= cropRect.left &&
        center.dx <= cropRect.right &&
        center.dy >= cropRect.top &&
        center.dy <= cropRect.bottom;
  }
}

TranslationBubbleProbeResult probeTranslationBubble(
  TranslationBubbleProbeInput input,
) {
  final validation = TranslationBubbleProbeMapping.validate(input);
  if (!validation.isReady) return validation;
  return TranslationBubbleProbeResult(
    diagnostic: const TranslationBubbleProbeDiagnostic(
      status: TranslationBubbleProbeStatus.notReady,
      reason: TranslationBubbleProbeReason.probeNotImplemented,
      confidence: 0,
    ),
    mapping: validation.mapping,
  );
}

bool _isFiniteRect(Rect rect) =>
    rect.left.isFinite &&
    rect.top.isFinite &&
    rect.right.isFinite &&
    rect.bottom.isFinite;

bool _isNormalizedRect(Rect rect) =>
    _isFiniteRect(rect) &&
    rect.left >= 0 &&
    rect.top >= 0 &&
    rect.right <= 1 &&
    rect.bottom <= 1 &&
    rect.width > 0 &&
    rect.height > 0;

bool _isFiniteOffset(Offset point) => point.dx.isFinite && point.dy.isFinite;

bool _isUnitOffset(Offset point) =>
    _isFiniteOffset(point) &&
    point.dx >= 0 &&
    point.dx <= 1 &&
    point.dy >= 0 &&
    point.dy <= 1;

bool _contains(Rect rect, Offset point) =>
    point.dx >= rect.left &&
    point.dx <= rect.right &&
    point.dy >= rect.top &&
    point.dy <= rect.bottom;

bool _boundsInsideRect(OcrBounds bounds, Rect rect) =>
    bounds.left >= rect.left &&
    bounds.top >= rect.top &&
    bounds.right <= rect.right &&
    bounds.bottom <= rect.bottom;

bool _offsetsWithinTolerance(Offset a, Offset b) =>
    (a.dx - b.dx).abs() <= translationBubbleProbeMappingTolerance &&
    (a.dy - b.dy).abs() <= translationBubbleProbeMappingTolerance;

enum ExpandLimitStatus { expanded, noExpansion }

enum DirectionStopReason {
  imageBoundary,
  otherOcrBlocked,
  maxLimit,
  imageEdge,
  notEvaluated,
}

enum ExpandLimitReason {
  ok,
  backgroundUnstable,
  pixelsUnavailable,
  coordMappingFailed,
  insufficientBoundaryEvidence,
  hitMaxRatio,
  blockedByOtherOcr,
  noRoom,
  invalidConfiguration,
}

enum SeedPolicy { auto, alwaysContainOcr }

enum ExpandLimitBackgroundBranch { notEvaluated, normal, bright, rejected }

enum ExpandLimitBackgroundFailureStage {
  none,
  noPixels,
  normalModeShare,
  normalSurrounding,
  brightShare,
  noBrightPixels,
  brightMode,
  brightSpatialSupport,
  brightSurrounding,
}

enum ExpandLimitSafetyFailureReason {
  hardObstacle,
  nonBackgroundRatio,
  noAddedArea,
}

class ExpandLimitSurroundingProbe {
  const ExpandLimitSurroundingProbe({
    required this.index,
    required this.gridX,
    required this.gridY,
    required this.sampled,
    required this.valid,
    this.medianGray,
  });

  final int index;
  final int gridX;
  final int gridY;
  final bool sampled;
  final bool valid;
  final double? medianGray;
}

class ExpandLimitSurroundingSamples {
  ExpandLimitSurroundingSamples({
    required this.valid,
    required this.sampled,
    required List<ExpandLimitSurroundingProbe> probes,
  }) : probes = List<ExpandLimitSurroundingProbe>.unmodifiable(probes);

  final int valid;
  final int sampled;
  final List<ExpandLimitSurroundingProbe> probes;
}

enum ExpandLimitVerticalCorridorSide { upper, lower }

class ExpandLimitCorridorProbe {
  const ExpandLimitCorridorProbe({
    required this.side,
    required this.index,
    required this.gridX,
    required this.gridY,
    required this.sampled,
    required this.valid,
    required this.independent,
    required this.gridLeft,
    required this.gridTop,
    required this.gridRightExclusive,
    required this.gridBottomExclusive,
    this.centerMean,
    this.medianGray,
  });

  final ExpandLimitVerticalCorridorSide side;
  final int index;
  final int gridX;
  final int gridY;
  final bool sampled;
  final bool valid;
  final bool independent;
  final int gridLeft;
  final int gridTop;
  final int gridRightExclusive;
  final int gridBottomExclusive;
  final double? centerMean;
  final double? medianGray;
}

class ExpandLimitCorridorCounts {
  const ExpandLimitCorridorCounts({
    required this.valid,
    required this.sampled,
    required this.independentValid,
    required this.independentSampled,
  });

  final int valid;
  final int sampled;
  final int independentValid;
  final int independentSampled;
}

class ExpandLimitGridMapping {
  const ExpandLimitGridMapping({
    required this.leftPx,
    required this.topPx,
    required this.widthPx,
    required this.heightPx,
    required this.columns,
    required this.rows,
    required this.cellWidthPx,
    required this.cellHeightPx,
  });

  final int leftPx;
  final int topPx;
  final int widthPx;
  final int heightPx;
  final int columns;
  final int rows;
  final double cellWidthPx;
  final double cellHeightPx;
}

class ExpandLimitVerticalCorridorDiagnostics {
  ExpandLimitVerticalCorridorDiagnostics({
    required this.seedPixelRect,
    required this.seedGridLeft,
    required this.seedGridTop,
    required this.seedGridRight,
    required this.seedGridBottom,
    required this.grid,
    required this.uniqueProbeCount,
    required this.sampled,
    required this.coveredGridCellCount,
    required this.upper,
    required this.lower,
    required this.combined,
    required List<ExpandLimitCorridorProbe> probes,
    required this.passed,
  }) : probes = List<ExpandLimitCorridorProbe>.unmodifiable(probes);

  final Rect seedPixelRect;
  final int seedGridLeft;
  final int seedGridTop;
  final int seedGridRight;
  final int seedGridBottom;
  final ExpandLimitGridMapping grid;
  final int uniqueProbeCount;
  final int sampled;
  final int coveredGridCellCount;
  final ExpandLimitCorridorCounts upper;
  final ExpandLimitCorridorCounts lower;
  final ExpandLimitCorridorCounts combined;
  final List<ExpandLimitCorridorProbe> probes;
  final bool passed;
}

class ExpandLimitBackgroundDiagnostics {
  const ExpandLimitBackgroundDiagnostics({
    required this.branch,
    required this.failureStage,
    required this.pixelCount,
    required this.nearModeShare,
    required this.brightPixelShare,
    required this.normalSurrounding,
    required this.brightSurrounding,
    this.backgroundGray,
    this.brightBackgroundGray,
  });

  final ExpandLimitBackgroundBranch branch;
  final ExpandLimitBackgroundFailureStage failureStage;
  final int pixelCount;
  final double? nearModeShare;
  final double? brightPixelShare;
  final double? backgroundGray;
  final double? brightBackgroundGray;
  final ExpandLimitSurroundingSamples? normalSurrounding;
  final ExpandLimitSurroundingSamples? brightSurrounding;

  int? get valid => (brightSurrounding ?? normalSurrounding)?.valid;
  int? get sampled => (brightSurrounding ?? normalSurrounding)?.sampled;
}

class ExpandLimitDirectionDiagnostics {
  const ExpandLimitDirectionDiagnostics({
    required this.scannedCells,
    required this.nonBackgroundCells,
    required this.hardObstacleCells,
    this.firstHardObstacle,
  });

  final int scannedCells;
  final int nonBackgroundCells;
  final int hardObstacleCells;
  final ExpandLimitHardObstacleContext? firstHardObstacle;
}

class ExpandLimitHardObstacleContext {
  const ExpandLimitHardObstacleContext({
    required this.source,
    required this.gridX,
    required this.gridY,
    required this.minimumGray,
    required this.backgroundGray,
    required this.contrast,
    required this.threshold,
    this.direction,
  });

  final String source;
  final String? direction;
  final int gridX;
  final int gridY;
  final double minimumGray;
  final double backgroundGray;
  final double contrast;
  final int threshold;
}

class ExpandLimitSafetyFailureContext {
  const ExpandLimitSafetyFailureContext({
    required this.reason,
    required this.nonBackgroundAreaRatio,
    required this.hardObstacleCellCount,
    this.hardObstacle,
  });

  final ExpandLimitSafetyFailureReason reason;
  final double nonBackgroundAreaRatio;
  final int hardObstacleCellCount;
  final ExpandLimitHardObstacleContext? hardObstacle;
}

class ExpandLimitCandidateResult {
  ExpandLimitCandidateResult({
    required this.seedRectNorm,
    required this.candidateRectNorm,
    required this.status,
    required this.reason,
    required this.areaRatio,
    required Map<String, DirectionStopReason> directionStops,
    required Map<String, ExpandLimitDirectionDiagnostics> directionDiagnostics,
    required this.backgroundDiagnostics,
    this.verticalCorridorDiagnostics,
    required this.newAreaSafeFailed,
    required this.newAreaSafetyRetractions,
    required List<ExpandLimitSafetyFailureContext> safetyFailures,
  }) : directionStops = Map<String, DirectionStopReason>.unmodifiable(
         directionStops,
       ),
       directionDiagnostics =
           Map<String, ExpandLimitDirectionDiagnostics>.unmodifiable(
             directionDiagnostics,
           ),
       safetyFailures = List<ExpandLimitSafetyFailureContext>.unmodifiable(
         safetyFailures,
       );

  final Rect seedRectNorm;

  /// Null when this candidate did not safely expand beyond its seed.
  final Rect? candidateRectNorm;
  final ExpandLimitStatus status;
  final ExpandLimitReason reason;
  final double areaRatio;
  final Map<String, DirectionStopReason> directionStops;
  final Map<String, ExpandLimitDirectionDiagnostics> directionDiagnostics;
  final ExpandLimitBackgroundDiagnostics? backgroundDiagnostics;
  final ExpandLimitVerticalCorridorDiagnostics? verticalCorridorDiagnostics;
  final bool newAreaSafeFailed;
  final int newAreaSafetyRetractions;
  final List<ExpandLimitSafetyFailureContext> safetyFailures;

  ExpandLimitResult toLegacyResult() => ExpandLimitResult(
    limitRectNorm: candidateRectNorm ?? seedRectNorm,
    status: status,
    reason: reason,
    areaRatio: areaRatio,
    directionStops: directionStops,
  );
}

class VerticalExpandLimitCandidate {
  VerticalExpandLimitCandidate({
    required this.seedRectNorm,
    required List<double> widthRatios,
    required this.result,
  }) : widthRatios = List<double>.unmodifiable(widthRatios);

  final Rect seedRectNorm;
  final List<double> widthRatios;
  final ExpandLimitCandidateResult result;

  double get widthRatio => widthRatios.first;
  bool get deduplicated => widthRatios.length > 1;
}

class TranslationClusterExpandCandidates {
  TranslationClusterExpandCandidates({
    required this.horizontal,
    required List<VerticalExpandLimitCandidate> vertical,
  }) : vertical = List<VerticalExpandLimitCandidate>.unmodifiable(vertical);

  final ExpandLimitCandidateResult horizontal;
  final List<VerticalExpandLimitCandidate> vertical;
}

/// A decoded, full-resolution RGBA8888 page.
class PixelBuffer {
  const PixelBuffer({
    required this.width,
    required this.height,
    required this.rawRgba,
  });

  final int width;
  final int height;
  final Uint8List rawRgba;

  bool get isValid =>
      width > 0 &&
      height > 0 &&
      width <= 0x7fffffff ~/ height ~/ 4 &&
      rawRgba.length == width * height * 4;
}

/// Tuning values for boundary evidence and image sampling.
///
/// Coordinates are page-normalized; `Px` dimensions are source pixels, while
/// `safetyInsetPx` is measured in cells of the internal sampling grid.
class ExpandLimitConfig {
  const ExpandLimitConfig({
    this.maxExpandRatio = 3.0,
    this.minBackgroundShare = 0.55,
    this.stripInkTolerance = 0.02,
    this.bgTolerance = 18,
    this.maxAreaRatio = 12.0,
    this.safetyInsetPx = 2,
    this.maxNewAreaNonBgRatio = 0.04,
    this.maxGridSide = 256,
    this.backgroundHistogramBinWidth = 4,
    this.backgroundStabilityTolerance = 18,
    this.minBrightBackgroundShare = 0.45,
    this.minBackgroundModePurity = 0.8,
    this.minBrightBackgroundSurroundingShare = 0.875,
    this.minBrightBackgroundPatchShare = 0.04,
    this.brightBackgroundPatchPurity = 0.75,
    this.darkTextPatchShare = 0.35,
    this.brightBackgroundPatchSide = 8,
    this.brightBackgroundMinGray = 192,
    this.darkTextMaxGray = 96,
    this.hardObstacleContrast = 64,
    this.hardObstacleStripShare = 0.2,
    this.otherOcrSafetyMarginPx = 2,
    this.horizontalSeedPolicy = SeedPolicy.alwaysContainOcr,
    this.verticalSeedPolicy = SeedPolicy.auto,
    this.verticalSeedWidthRatios = const <double>[0.70, 0.50, 0.35],
    this.minVerticalSeedWidthImageRatio = 0.01,
    this.minVerticalSeedWidthFallbackPx = 2,
    this.enableVerticalCorridorBackgroundFallback = true,
  });

  /// Max outward multiples of OCR width/height, in (0, 3].
  final double maxExpandRatio;

  /// Minimum near-mode share of OCR pixels, in [0.55, 1].
  final double minBackgroundShare;

  /// Maximum non-background fraction of each scan strip, in [0, 0.1].
  final double stripInkTolerance;

  /// Background grayscale tolerance (8-bit levels), in [4, 64].
  final int bgTolerance;

  /// Maximum expanded/original area ratio, in [1, 64].
  final double maxAreaRatio;

  /// Boundary inset in sampling-grid cells, in [2, 16].
  final int safetyInsetPx;

  /// Maximum non-background fraction of the full added area, in [0, 0.2].
  final double maxNewAreaNonBgRatio;

  /// Sampling-grid maximum side in cells, in [64, 512].
  final int maxGridSide;

  /// OCR histogram bin width in grayscale levels, in [1, 16].
  final int backgroundHistogramBinWidth;

  /// Maximum mode-to-surrounding grayscale difference, in [4, 48].
  final int backgroundStabilityTolerance;

  /// Minimum OCR-pixel share that must be bright before dark pixels can be ink.
  final double minBrightBackgroundShare;

  /// Minimum same-bin purity after excluding high-contrast dark pixels.
  final double minBackgroundModePurity;

  /// Minimum independent surrounding probes matching a bright background.
  final double minBrightBackgroundSurroundingShare;

  /// Minimum share of local patches dominated by bright background pixels.
  final double minBrightBackgroundPatchShare;

  /// Bright-pixel share required for a patch to count as background support.
  final double brightBackgroundPatchPurity;

  /// Dark-pixel share required for a patch to count as a text-stroke patch.
  final double darkTextPatchShare;

  /// Number of rows and columns used to assess local pixel distribution.
  final int brightBackgroundPatchSide;

  /// Minimum grayscale value for a bright-background candidate, in [160, 240].
  final int brightBackgroundMinGray;

  /// Maximum grayscale value of pixels eligible for dark-ink exclusion.
  final int darkTextMaxGray;

  /// Min-pooled hard-obstacle contrast in grayscale levels, in [32, 128].
  final int hardObstacleContrast;

  /// Hard-obstacle grid-cell fraction that stops a strip, in (0, 1].
  final double hardObstacleStripShare;

  /// Other-OCR avoidance padding in source pixels, in [0, 64].
  final double otherOcrSafetyMarginPx;

  /// H keeps the complete OCR bounds by default. `auto` remains non-narrowing
  /// for H in this stage; the automatic strip geometry is defined for V.
  final SeedPolicy horizontalSeedPolicy;

  /// Automatically creates narrow V seeds only for pixel-wide OCR bounds.
  final SeedPolicy verticalSeedPolicy;

  /// Ordered V seed widths as fractions of the cluster's source-pixel width.
  final List<double> verticalSeedWidthRatios;

  /// Viewport-independent lower bound as a fraction of the full image width.
  final double minVerticalSeedWidthImageRatio;

  /// Small source-pixel floor used when the image-relative floor rounds down.
  final int minVerticalSeedWidthFallbackPx;

  /// Allows a V seed to recheck only its upper and lower background corridors.
  final bool enableVerticalCorridorBackgroundFallback;

  bool get isValid =>
      maxExpandRatio.isFinite &&
      maxExpandRatio > 0 &&
      maxExpandRatio <= 3 &&
      minBackgroundShare.isFinite &&
      minBackgroundShare >= 0.55 &&
      minBackgroundShare <= 1 &&
      stripInkTolerance.isFinite &&
      stripInkTolerance >= 0 &&
      stripInkTolerance <= 0.1 &&
      bgTolerance >= 4 &&
      bgTolerance <= 64 &&
      maxAreaRatio.isFinite &&
      maxAreaRatio >= 1 &&
      maxAreaRatio <= 64 &&
      safetyInsetPx >= 2 &&
      safetyInsetPx <= 16 &&
      maxNewAreaNonBgRatio.isFinite &&
      maxNewAreaNonBgRatio >= 0 &&
      maxNewAreaNonBgRatio <= 0.2 &&
      maxGridSide >= 64 &&
      maxGridSide <= 512 &&
      backgroundHistogramBinWidth >= 1 &&
      backgroundHistogramBinWidth <= 16 &&
      backgroundStabilityTolerance >= 4 &&
      backgroundStabilityTolerance <= 48 &&
      minBrightBackgroundShare.isFinite &&
      minBrightBackgroundShare >= 0.35 &&
      minBrightBackgroundShare <= 0.75 &&
      minBackgroundModePurity.isFinite &&
      minBackgroundModePurity >= 0.75 &&
      minBackgroundModePurity <= 1 &&
      minBrightBackgroundSurroundingShare.isFinite &&
      minBrightBackgroundSurroundingShare >= 0.75 &&
      minBrightBackgroundSurroundingShare <= 1 &&
      minBrightBackgroundPatchShare.isFinite &&
      minBrightBackgroundPatchShare >= 0.02 &&
      minBrightBackgroundPatchShare <= 0.25 &&
      brightBackgroundPatchPurity.isFinite &&
      brightBackgroundPatchPurity >= 0.65 &&
      brightBackgroundPatchPurity <= 0.95 &&
      darkTextPatchShare.isFinite &&
      darkTextPatchShare >= 0.2 &&
      darkTextPatchShare <= 0.75 &&
      brightBackgroundPatchSide >= 4 &&
      brightBackgroundPatchSide <= 16 &&
      brightBackgroundMinGray >= 160 &&
      brightBackgroundMinGray <= 240 &&
      darkTextMaxGray >= 16 &&
      darkTextMaxGray <= 128 &&
      darkTextMaxGray + 32 <= brightBackgroundMinGray &&
      hardObstacleContrast >= 32 &&
      hardObstacleContrast <= 128 &&
      hardObstacleStripShare.isFinite &&
      hardObstacleStripShare > 0 &&
      hardObstacleStripShare <= 1 &&
      verticalSeedWidthRatios.length == 3 &&
      verticalSeedWidthRatios.every(
        (ratio) => ratio.isFinite && ratio > 0 && ratio <= 1,
      ) &&
      verticalSeedWidthRatios.toSet().length == 3 &&
      minVerticalSeedWidthImageRatio.isFinite &&
      minVerticalSeedWidthImageRatio > 0 &&
      minVerticalSeedWidthImageRatio <= 0.1 &&
      minVerticalSeedWidthFallbackPx >= 1 &&
      minVerticalSeedWidthFallbackPx <= 64 &&
      otherOcrSafetyMarginPx.isFinite &&
      otherOcrSafetyMarginPx >= 0 &&
      otherOcrSafetyMarginPx <= 64;
}

class ExpandLimitResult {
  ExpandLimitResult({
    required this.limitRectNorm,
    required this.status,
    required this.reason,
    required this.areaRatio,
    required Map<String, DirectionStopReason> directionStops,
  }) : directionStops = Map<String, DirectionStopReason>.unmodifiable(
         directionStops,
       );

  final Rect limitRectNorm;
  final ExpandLimitStatus status;
  final ExpandLimitReason reason;
  final double areaRatio;
  final Map<String, DirectionStopReason> directionStops;
}

const List<String> _expandDirections = <String>[
  'left',
  'right',
  'top',
  'bottom',
];

const List<String> _verticalExpandDirections = <String>['top', 'bottom'];

ExpandLimitResult computeExpandLimit({
  required PixelBuffer pixels,
  required Rect clusterBoundsNorm,
  required List<Rect> otherOcrBoundsNorm,
  ExpandLimitConfig config = const ExpandLimitConfig(),
}) => _computeExpandLimitCandidate(
  pixels: pixels,
  clusterBoundsNorm: clusterBoundsNorm,
  seedRectNorm: clusterBoundsNorm,
  otherOcrBoundsNorm: otherOcrBoundsNorm,
  config: config,
  directions: _expandDirections,
).toLegacyResult();

/// Computes the legacy H result and narrow V candidates on one shared H grid.
TranslationClusterExpandCandidates computeExpandLimitCandidates({
  required PixelBuffer pixels,
  required Rect clusterBoundsNorm,
  required List<Rect> otherOcrBoundsNorm,
  ExpandLimitConfig config = const ExpandLimitConfig(),
  String? diagPageId,
}) {
  final seeds = config.isValid
      ? _verticalSeedSpecs(clusterBoundsNorm, pixels, config)
      : const <_VerticalSeedSpec>[];
  if (!config.isValid ||
      !pixels.isValid ||
      !_isNormalizedRect(clusterBoundsNorm) ||
      otherOcrBoundsNorm.any((rect) => !_isNormalizedRect(rect))) {
    final reason = !config.isValid
        ? ExpandLimitReason.invalidConfiguration
        : !pixels.isValid
        ? ExpandLimitReason.pixelsUnavailable
        : ExpandLimitReason.coordMappingFailed;
    final horizontal = _emptyCandidate(
      clusterBoundsNorm,
      reason,
      _expandDirections,
    );
    return TranslationClusterExpandCandidates(
      horizontal: horizontal,
      vertical: [
        for (final seed in seeds)
          VerticalExpandLimitCandidate(
            seedRectNorm: seed.rect,
            widthRatios: seed.ratios,
            result: _emptyCandidate(
              seed.rect,
              reason,
              _verticalExpandDirections,
            ),
          ),
      ],
    );
  }

  try {
    final grid = _ExpandGrid.build(pixels, clusterBoundsNorm, config);
    if (grid == null) {
      final horizontal = _emptyCandidate(
        clusterBoundsNorm,
        ExpandLimitReason.coordMappingFailed,
        _expandDirections,
      );
      return TranslationClusterExpandCandidates(
        horizontal: horizontal,
        vertical: [
          for (final seed in seeds)
            VerticalExpandLimitCandidate(
              seedRectNorm: seed.rect,
              widthRatios: seed.ratios,
              result: _emptyCandidate(
                seed.rect,
                ExpandLimitReason.coordMappingFailed,
                _verticalExpandDirections,
              ),
            ),
        ],
      );
    }
    final background = grid.sampleBackground(clusterBoundsNorm, config);
    final otherRects = _inflateOtherOcrRects(
      otherOcrBoundsNorm,
      pixels,
      config,
    );
    final horizontalSeed = switch (config.horizontalSeedPolicy) {
      SeedPolicy.alwaysContainOcr || SeedPolicy.auto => clusterBoundsNorm,
    };
    final horizontal = _computeCandidateOnGrid(
      grid: grid,
      seedRectNorm: horizontalSeed,
      otherRects: otherRects,
      background: background,
      config: config,
      directions: _expandDirections,
    );
    final diagResult = TranslationClusterExpandCandidates(
      horizontal: horizontal,
      vertical: [
        for (final seed in seeds)
          VerticalExpandLimitCandidate(
            seedRectNorm: seed.rect,
            widthRatios: seed.ratios,
            result: _computeVerticalCandidateOnGrid(
              grid: grid,
              clusterBoundsNorm: clusterBoundsNorm,
              seedRectNorm: seed.rect,
              otherRects: otherRects,
              background: background,
              config: config,
            ),
          ),
      ],
    );
    if (kVeneraOcrDiag) {
      int scanned(ExpandLimitCandidateResult r) => r.directionDiagnostics.values
          .fold<int>(0, (sum, d) => sum + d.scannedCells);
      final vertical = diagResult.vertical;
      OcrPerfDiag.recordEvent('probe_cluster', {
        'pageDiagId': diagPageId ?? 'na',
        'cluster': ocrDiagShortHash(clusterBoundsNorm.toString()),
        'roiWidthPx': grid.widthPx,
        'roiHeightPx': grid.heightPx,
        'roiPixels': grid.widthPx * grid.heightPx,
        'gridCols': grid.columns,
        'gridRows': grid.rows,
        'seedCount': 1 + vertical.length,
        'directionScannedCells':
            scanned(horizontal) +
            vertical.fold<int>(0, (sum, v) => sum + scanned(v.result)),
        'corridorChecked': vertical.any(
          (v) => v.result.verticalCorridorDiagnostics != null,
        ),
        'corridorPassed': vertical.any(
          (v) => v.result.verticalCorridorDiagnostics?.passed == true,
        ),
        'safetyRetractions':
            horizontal.newAreaSafetyRetractions +
            vertical.fold<int>(
              0,
              (sum, v) => sum + v.result.newAreaSafetyRetractions,
            ),
        'hStatus': horizontal.status.name,
        'hReason': horizontal.reason.name,
        'hAreaRatio': horizontal.areaRatio.toStringAsFixed(3),
        'vStatus': vertical.map((v) => v.result.status.name).join(','),
        'vReason': vertical.map((v) => v.result.reason.name).join(','),
        'vAreaRatio': vertical
            .map((v) => v.result.areaRatio.toStringAsFixed(3))
            .join(','),
      });
    }
    return diagResult;
  } catch (_) {
    final horizontal = _emptyCandidate(
      clusterBoundsNorm,
      ExpandLimitReason.coordMappingFailed,
      _expandDirections,
    );
    return TranslationClusterExpandCandidates(
      horizontal: horizontal,
      vertical: [
        for (final seed in seeds)
          VerticalExpandLimitCandidate(
            seedRectNorm: seed.rect,
            widthRatios: seed.ratios,
            result: _emptyCandidate(
              seed.rect,
              ExpandLimitReason.coordMappingFailed,
              _verticalExpandDirections,
            ),
          ),
      ],
    );
  }
}

/// Computes a V candidate with the same cluster-anchored background analysis.
///
/// [shareClusterGrid] is false only for resolution-comparison diagnostics;
/// production sampling shares the cluster grid across H and all V candidates.
ExpandLimitCandidateResult computeExpandLimitForSeed({
  required PixelBuffer pixels,
  required Rect clusterBoundsNorm,
  required Rect seedRectNorm,
  required List<Rect> otherOcrBoundsNorm,
  ExpandLimitConfig config = const ExpandLimitConfig(),
  bool shareClusterGrid = true,
}) {
  final fallbackReason = !config.isValid
      ? ExpandLimitReason.invalidConfiguration
      : !pixels.isValid
      ? ExpandLimitReason.pixelsUnavailable
      : !_isNormalizedRect(clusterBoundsNorm) ||
            !_isNormalizedRect(seedRectNorm) ||
            !_containsRect(clusterBoundsNorm, seedRectNorm) ||
            otherOcrBoundsNorm.any((rect) => !_isNormalizedRect(rect))
      ? ExpandLimitReason.coordMappingFailed
      : null;
  if (fallbackReason != null) {
    return _emptyCandidate(
      seedRectNorm,
      fallbackReason,
      _verticalExpandDirections,
    );
  }
  try {
    final clusterGrid = _ExpandGrid.build(pixels, clusterBoundsNorm, config);
    if (clusterGrid == null) {
      return _emptyCandidate(
        seedRectNorm,
        ExpandLimitReason.coordMappingFailed,
        _verticalExpandDirections,
      );
    }
    final background = clusterGrid.sampleBackground(clusterBoundsNorm, config);
    final scanGrid = shareClusterGrid
        ? clusterGrid
        : _ExpandGrid.build(pixels, seedRectNorm, config);
    if (scanGrid == null) {
      return _emptyCandidate(
        seedRectNorm,
        ExpandLimitReason.coordMappingFailed,
        _verticalExpandDirections,
        backgroundDiagnostics: background.diagnostics,
      );
    }
    return _computeVerticalCandidateOnGrid(
      grid: scanGrid,
      clusterBoundsNorm: clusterBoundsNorm,
      seedRectNorm: seedRectNorm,
      otherRects: _inflateOtherOcrRects(otherOcrBoundsNorm, pixels, config),
      background: background,
      config: config,
    );
  } catch (_) {
    return _emptyCandidate(
      seedRectNorm,
      ExpandLimitReason.coordMappingFailed,
      _verticalExpandDirections,
    );
  }
}

ExpandLimitCandidateResult _computeExpandLimitCandidate({
  required PixelBuffer pixels,
  required Rect clusterBoundsNorm,
  required Rect seedRectNorm,
  required List<Rect> otherOcrBoundsNorm,
  required ExpandLimitConfig config,
  required List<String> directions,
}) {
  final fallbackReason = !config.isValid
      ? ExpandLimitReason.invalidConfiguration
      : !pixels.isValid
      ? ExpandLimitReason.pixelsUnavailable
      : !_isNormalizedRect(clusterBoundsNorm) ||
            !_isNormalizedRect(seedRectNorm) ||
            !_containsRect(clusterBoundsNorm, seedRectNorm) ||
            otherOcrBoundsNorm.any((rect) => !_isNormalizedRect(rect))
      ? ExpandLimitReason.coordMappingFailed
      : null;
  if (fallbackReason != null) {
    return _emptyCandidate(seedRectNorm, fallbackReason, directions);
  }

  try {
    final grid = _ExpandGrid.build(pixels, clusterBoundsNorm, config);
    if (grid == null) {
      return _emptyCandidate(
        seedRectNorm,
        ExpandLimitReason.coordMappingFailed,
        directions,
      );
    }
    final background = grid.sampleBackground(clusterBoundsNorm, config);
    return _computeCandidateOnGrid(
      grid: grid,
      seedRectNorm: seedRectNorm,
      otherRects: _inflateOtherOcrRects(otherOcrBoundsNorm, pixels, config),
      background: background,
      config: config,
      directions: directions,
    );
  } catch (_) {
    return _emptyCandidate(
      seedRectNorm,
      ExpandLimitReason.coordMappingFailed,
      directions,
    );
  }
}

ExpandLimitCandidateResult _computeCandidateOnGrid({
  required _ExpandGrid grid,
  required Rect seedRectNorm,
  required List<Rect> otherRects,
  required _BackgroundSamplingResult background,
  required ExpandLimitConfig config,
  required List<String> directions,
  ExpandLimitVerticalCorridorDiagnostics? verticalCorridorDiagnostics,
}) {
  final stops = <String, DirectionStopReason>{
    for (final direction in _expandDirections)
      direction: DirectionStopReason.notEvaluated,
  };
  final directionDiagnostics = <String, ExpandLimitDirectionDiagnostics>{};
  ExpandLimitCandidateResult fallback(ExpandLimitReason reason) =>
      ExpandLimitCandidateResult(
        seedRectNorm: seedRectNorm,
        candidateRectNorm: null,
        status: ExpandLimitStatus.noExpansion,
        reason: reason,
        areaRatio: 1,
        directionStops: stops,
        directionDiagnostics: directionDiagnostics,
        backgroundDiagnostics: background.diagnostics,
        verticalCorridorDiagnostics: verticalCorridorDiagnostics,
        newAreaSafeFailed: false,
        newAreaSafetyRetractions: 0,
        safetyFailures: const <ExpandLimitSafetyFailureContext>[],
      );

  if (background.gray == null) {
    return fallback(ExpandLimitReason.backgroundUnstable);
  }

  final boundary = <String, double>{
    'left': seedRectNorm.left,
    'right': seedRectNorm.right,
    'top': seedRectNorm.top,
    'bottom': seedRectNorm.bottom,
  };
  for (final direction in directions) {
    final scan = grid.scanDirection(
      direction: direction,
      bounds: seedRectNorm,
      otherRects: otherRects,
      background: background.gray!,
      config: config,
    );
    stops[direction] = scan.stop;
    directionDiagnostics[direction] = ExpandLimitDirectionDiagnostics(
      scannedCells: scan.scannedCells,
      nonBackgroundCells: scan.nonBackgroundCells,
      hardObstacleCells: scan.hardObstacleCells,
      firstHardObstacle: scan.firstHardObstacle,
    );
    if (scan.stop == DirectionStopReason.imageBoundary) {
      boundary[direction] = _clampExpandedEdge(
        direction,
        scan.safeEdge,
        seedRectNorm,
      );
    }
  }

  var candidate = _rectFromEdges(boundary);
  if (!_containsRect(candidate, seedRectNorm)) {
    return fallback(ExpandLimitReason.coordMappingFailed);
  }
  double areaRatio() => _areaRatio(candidate, seedRectNorm);
  bool hasExpandedEdge() => directions.any(
    (direction) => _edgeIsExpanded(direction, boundary, seedRectNorm),
  );

  while (areaRatio() > config.maxAreaRatio) {
    final expandable = directions
        .where(
          (direction) =>
              stops[direction] == DirectionStopReason.imageBoundary &&
              _edgeIsExpanded(direction, boundary, seedRectNorm),
        )
        .toList();
    if (expandable.isEmpty) break;
    expandable.sort((a, b) {
      final aSpan = _edgeSpan(a, boundary, seedRectNorm);
      final bSpan = _edgeSpan(b, boundary, seedRectNorm);
      return bSpan.compareTo(aSpan);
    });
    final direction = expandable.first;
    boundary[direction] = _edgeValue(direction, seedRectNorm);
    stops[direction] = DirectionStopReason.maxLimit;
    candidate = _rectFromEdges(boundary);
  }

  if (!hasExpandedEdge()) {
    return fallback(_dominantNoExpansionReason(stops));
  }

  var newAreaSafeFailed = false;
  var safetyRetractions = 0;
  final safetyFailures = <ExpandLimitSafetyFailureContext>[];
  var safety = _newAreaSafety(
    grid,
    candidate,
    seedRectNorm,
    background.gray!,
    config,
  );
  while (!safety.safe) {
    newAreaSafeFailed = true;
    safetyFailures.add(safety.failure!);
    final retractable = directions
        .where(
          (direction) =>
              stops[direction] == DirectionStopReason.imageBoundary &&
              _edgeIsExpanded(direction, boundary, seedRectNorm),
        )
        .toList();
    if (retractable.isEmpty) {
      return ExpandLimitCandidateResult(
        seedRectNorm: seedRectNorm,
        candidateRectNorm: null,
        status: ExpandLimitStatus.noExpansion,
        reason: _dominantNoExpansionReason(stops, forceNoRoom: true),
        areaRatio: 1,
        directionStops: stops,
        directionDiagnostics: directionDiagnostics,
        backgroundDiagnostics: background.diagnostics,
        verticalCorridorDiagnostics: verticalCorridorDiagnostics,
        newAreaSafeFailed: newAreaSafeFailed,
        newAreaSafetyRetractions: safetyRetractions,
        safetyFailures: safetyFailures,
      );
    }
    retractable.sort((a, b) {
      final aSpan = _edgeSpan(a, boundary, seedRectNorm);
      final bSpan = _edgeSpan(b, boundary, seedRectNorm);
      return bSpan.compareTo(aSpan);
    });
    final direction = retractable.first;
    boundary[direction] = _moveEdgeOneGridCellTowardOriginal(
      direction,
      boundary[direction]!,
      seedRectNorm,
      grid,
    );
    candidate = _rectFromEdges(boundary);
    safetyRetractions++;
    safety = _newAreaSafety(
      grid,
      candidate,
      seedRectNorm,
      background.gray!,
      config,
    );
  }

  if (!hasExpandedEdge()) {
    return ExpandLimitCandidateResult(
      seedRectNorm: seedRectNorm,
      candidateRectNorm: null,
      status: ExpandLimitStatus.noExpansion,
      reason: _dominantNoExpansionReason(stops, forceNoRoom: true),
      areaRatio: 1,
      directionStops: stops,
      directionDiagnostics: directionDiagnostics,
      backgroundDiagnostics: background.diagnostics,
      verticalCorridorDiagnostics: verticalCorridorDiagnostics,
      newAreaSafeFailed: newAreaSafeFailed,
      newAreaSafetyRetractions: safetyRetractions,
      safetyFailures: safetyFailures,
    );
  }

  return ExpandLimitCandidateResult(
    seedRectNorm: seedRectNorm,
    candidateRectNorm: candidate,
    status: ExpandLimitStatus.expanded,
    reason: ExpandLimitReason.ok,
    areaRatio: areaRatio(),
    directionStops: stops,
    directionDiagnostics: directionDiagnostics,
    backgroundDiagnostics: background.diagnostics,
    verticalCorridorDiagnostics: verticalCorridorDiagnostics,
    newAreaSafeFailed: newAreaSafeFailed,
    newAreaSafetyRetractions: safetyRetractions,
    safetyFailures: safetyFailures,
  );
}

ExpandLimitCandidateResult _computeVerticalCandidateOnGrid({
  required _ExpandGrid grid,
  required Rect clusterBoundsNorm,
  required Rect seedRectNorm,
  required List<Rect> otherRects,
  required _BackgroundSamplingResult background,
  required ExpandLimitConfig config,
}) {
  final brightBackground = background.diagnostics.brightBackgroundGray;
  final shouldCheckCorridor =
      config.enableVerticalCorridorBackgroundFallback &&
      seedRectNorm.width < clusterBoundsNorm.width &&
      background.diagnostics.failureStage ==
          ExpandLimitBackgroundFailureStage.brightSurrounding &&
      brightBackground != null;
  final corridor = shouldCheckCorridor
      ? grid.sampleVerticalCorridor(seedRectNorm, brightBackground, config)
      : null;
  final verticalBackground = corridor?.passed == true
      ? _BackgroundSamplingResult(
          gray: brightBackground,
          diagnostics: background.diagnostics,
        )
      : background;
  return _computeCandidateOnGrid(
    grid: grid,
    seedRectNorm: seedRectNorm,
    otherRects: otherRects,
    background: verticalBackground,
    config: config,
    directions: _verticalExpandDirections,
    verticalCorridorDiagnostics: corridor,
  );
}

ExpandLimitCandidateResult _emptyCandidate(
  Rect seed,
  ExpandLimitReason reason,
  List<String> directions, {
  ExpandLimitBackgroundDiagnostics? backgroundDiagnostics,
}) {
  final directionStops = <String, DirectionStopReason>{
    for (final direction in directions)
      direction: DirectionStopReason.notEvaluated,
  };
  for (final direction in _expandDirections) {
    directionStops.putIfAbsent(
      direction,
      () => DirectionStopReason.notEvaluated,
    );
  }
  return ExpandLimitCandidateResult(
    seedRectNorm: seed,
    candidateRectNorm: null,
    status: ExpandLimitStatus.noExpansion,
    reason: reason,
    areaRatio: 1,
    directionStops: directionStops,
    directionDiagnostics: const <String, ExpandLimitDirectionDiagnostics>{},
    backgroundDiagnostics: backgroundDiagnostics,
    newAreaSafeFailed: false,
    newAreaSafetyRetractions: 0,
    safetyFailures: const <ExpandLimitSafetyFailureContext>[],
  );
}

List<Rect> _inflateOtherOcrRects(
  List<Rect> rects,
  PixelBuffer pixels,
  ExpandLimitConfig config,
) => rects
    .map(
      (rect) => _inflateNormalizedRect(
        rect,
        config.otherOcrSafetyMarginPx / pixels.width,
        config.otherOcrSafetyMarginPx / pixels.height,
      ),
    )
    .toList(growable: false);

class _VerticalSeedSpec {
  _VerticalSeedSpec(this.rect, List<double> ratios)
    : ratios = List<double>.from(ratios);

  final Rect rect;
  final List<double> ratios;
}

List<_VerticalSeedSpec> _verticalSeedSpecs(
  Rect clusterBounds,
  PixelBuffer pixels,
  ExpandLimitConfig config,
) {
  if (!pixels.isValid || !_isNormalizedRect(clusterBounds)) {
    return const <_VerticalSeedSpec>[];
  }
  final widthPx = clusterBounds.width * pixels.width;
  final heightPx = clusterBounds.height * pixels.height;
  if (config.verticalSeedPolicy == SeedPolicy.alwaysContainOcr ||
      widthPx <= heightPx) {
    if (config.verticalSeedPolicy == SeedPolicy.alwaysContainOcr) {
      return <_VerticalSeedSpec>[
        _VerticalSeedSpec(clusterBounds, const <double>[1]),
      ];
    }
    return const <_VerticalSeedSpec>[];
  }

  final minimumWidthPx = math.max(
    config.minVerticalSeedWidthFallbackPx,
    (pixels.width * config.minVerticalSeedWidthImageRatio).round(),
  );
  final unique = <String, _VerticalSeedSpec>{};
  for (final ratio in config.verticalSeedWidthRatios) {
    final desiredWidth = math.min(
      widthPx,
      math.max((widthPx * ratio).roundToDouble(), minimumWidthPx.toDouble()),
    );
    final leftPx = clusterBounds.left * pixels.width;
    final rightPx = clusterBounds.right * pixels.width;
    final centerX = (leftPx + rightPx) / 2;
    final seedLeft = (centerX - desiredWidth / 2)
        .clamp(leftPx, math.max(leftPx, rightPx - desiredWidth))
        .toDouble();
    final seed = Rect.fromLTRB(
      seedLeft / pixels.width,
      clusterBounds.top,
      (seedLeft + desiredWidth) / pixels.width,
      clusterBounds.bottom,
    );
    final key = [
      (seed.left * pixels.width).round(),
      (seed.top * pixels.height).round(),
      (seed.right * pixels.width).round(),
      (seed.bottom * pixels.height).round(),
    ].join(':');
    final existing = unique[key];
    if (existing == null) {
      unique[key] = _VerticalSeedSpec(seed, <double>[ratio]);
    } else {
      existing.ratios.add(ratio);
    }
  }
  return unique.values.toList(growable: false);
}

ExpandLimitReason _dominantNoExpansionReason(
  Map<String, DirectionStopReason> stops, {
  bool forceNoRoom = false,
}) {
  if (forceNoRoom) return ExpandLimitReason.noRoom;
  if (stops.values.contains(DirectionStopReason.imageBoundary)) {
    return ExpandLimitReason.noRoom;
  }
  if (stops.values.contains(DirectionStopReason.maxLimit)) {
    return ExpandLimitReason.hitMaxRatio;
  }
  if (stops.values.contains(DirectionStopReason.otherOcrBlocked)) {
    return ExpandLimitReason.blockedByOtherOcr;
  }
  if (stops.values.contains(DirectionStopReason.imageEdge)) {
    return ExpandLimitReason.noRoom;
  }
  return ExpandLimitReason.insufficientBoundaryEvidence;
}

class _AreaSafetyResult {
  const _AreaSafetyResult({required this.safe, this.failure});

  final bool safe;
  final ExpandLimitSafetyFailureContext? failure;
}

_AreaSafetyResult _newAreaSafety(
  _ExpandGrid grid,
  Rect candidate,
  Rect original,
  double background,
  ExpandLimitConfig config,
) {
  var totalArea = 0.0;
  var nonBackgroundArea = 0.0;
  var hardObstacleCells = 0;
  ExpandLimitHardObstacleContext? firstHardObstacle;
  for (var y = 0; y < grid.rows; y++) {
    for (var x = 0; x < grid.columns; x++) {
      final cell = grid.cellRectNorm(x, y);
      final area = math.max(
        0.0,
        _intersectionArea(candidate, cell) - _intersectionArea(original, cell),
      );
      if (area <= 0) continue;
      totalArea += area;
      if ((grid.mean[y][x] - background).abs() > config.bgTolerance) {
        nonBackgroundArea += area;
      }
      final minimum = grid.minimum[y][x];
      final contrast = (minimum - background).abs();
      if (contrast >= config.hardObstacleContrast) {
        hardObstacleCells++;
        firstHardObstacle ??= ExpandLimitHardObstacleContext(
          source: 'newAreaSafety',
          gridX: x,
          gridY: y,
          minimumGray: minimum,
          backgroundGray: background,
          contrast: contrast,
          threshold: config.hardObstacleContrast,
        );
      }
    }
  }
  final nonBackgroundRatio = totalArea > 0
      ? nonBackgroundArea / totalArea
      : double.infinity;
  if (hardObstacleCells > 0) {
    return _AreaSafetyResult(
      safe: false,
      failure: ExpandLimitSafetyFailureContext(
        reason: ExpandLimitSafetyFailureReason.hardObstacle,
        nonBackgroundAreaRatio: nonBackgroundRatio,
        hardObstacleCellCount: hardObstacleCells,
        hardObstacle: firstHardObstacle,
      ),
    );
  }
  if (totalArea <= 0) {
    return const _AreaSafetyResult(
      safe: false,
      failure: ExpandLimitSafetyFailureContext(
        reason: ExpandLimitSafetyFailureReason.noAddedArea,
        nonBackgroundAreaRatio: double.infinity,
        hardObstacleCellCount: 0,
      ),
    );
  }
  if (nonBackgroundRatio > config.maxNewAreaNonBgRatio) {
    return _AreaSafetyResult(
      safe: false,
      failure: ExpandLimitSafetyFailureContext(
        reason: ExpandLimitSafetyFailureReason.nonBackgroundRatio,
        nonBackgroundAreaRatio: nonBackgroundRatio,
        hardObstacleCellCount: 0,
      ),
    );
  }
  return const _AreaSafetyResult(safe: true);
}

double _intersectionArea(Rect a, Rect b) {
  final width = math.max(
    0.0,
    math.min(a.right, b.right) - math.max(a.left, b.left),
  );
  final height = math.max(
    0.0,
    math.min(a.bottom, b.bottom) - math.max(a.top, b.top),
  );
  return width * height;
}

Rect _inflateNormalizedRect(Rect rect, double dx, double dy) => Rect.fromLTRB(
  math.max(0.0, rect.left - dx),
  math.max(0.0, rect.top - dy),
  math.min(1.0, rect.right + dx),
  math.min(1.0, rect.bottom + dy),
);

Rect _rectFromEdges(Map<String, double> edges) => Rect.fromLTRB(
  edges['left']!,
  edges['top']!,
  edges['right']!,
  edges['bottom']!,
);

bool _containsRect(Rect outer, Rect inner) =>
    outer.left <= inner.left &&
    outer.top <= inner.top &&
    outer.right >= inner.right &&
    outer.bottom >= inner.bottom;

double _areaRatio(Rect candidate, Rect original) =>
    candidate.width * candidate.height / (original.width * original.height);

bool _edgeIsExpanded(
  String direction,
  Map<String, double> edges,
  Rect original,
) => _edgeValue(direction, edges) != _edgeValue(direction, original);

double _clampExpandedEdge(String direction, double edge, Rect original) {
  switch (direction) {
    case 'left':
      return math.min(original.left, edge);
    case 'right':
      return math.max(original.right, edge);
    case 'top':
      return math.min(original.top, edge);
    default:
      return math.max(original.bottom, edge);
  }
}

double _edgeValue(String direction, Object edges) {
  if (edges is Rect) {
    switch (direction) {
      case 'left':
        return edges.left;
      case 'right':
        return edges.right;
      case 'top':
        return edges.top;
      default:
        return edges.bottom;
    }
  }
  final map = edges as Map<String, double>;
  return map[direction]!;
}

double _edgeSpan(String direction, Map<String, double> edges, Rect original) =>
    (_edgeValue(direction, edges) - _edgeValue(direction, original)).abs();

double _moveEdgeOneGridCellTowardOriginal(
  String direction,
  double current,
  Rect original,
  _ExpandGrid grid,
) {
  final deltaX = grid.cellWidthPx / grid.imageWidth;
  final deltaY = grid.cellHeightPx / grid.imageHeight;
  switch (direction) {
    case 'left':
      return math.min(original.left, current + deltaX);
    case 'right':
      return math.max(original.right, current - deltaX);
    case 'top':
      return math.min(original.top, current + deltaY);
    default:
      return math.max(original.bottom, current - deltaY);
  }
}

class _DirectionScan {
  const _DirectionScan({
    required this.stop,
    required this.safeEdge,
    required this.scannedCells,
    required this.nonBackgroundCells,
    required this.hardObstacleCells,
    this.firstHardObstacle,
  });

  final DirectionStopReason stop;
  final double safeEdge;
  final int scannedCells;
  final int nonBackgroundCells;
  final int hardObstacleCells;
  final ExpandLimitHardObstacleContext? firstHardObstacle;
}

class _BackgroundSamplingResult {
  const _BackgroundSamplingResult({
    required this.gray,
    required this.diagnostics,
  });

  final double? gray;
  final ExpandLimitBackgroundDiagnostics diagnostics;
}

class _ExpandGrid {
  _ExpandGrid({
    required this.pixels,
    required this.imageWidth,
    required this.imageHeight,
    required this.leftPx,
    required this.topPx,
    required this.widthPx,
    required this.heightPx,
    required this.columns,
    required this.rows,
    required this.mean,
    required this.minimum,
  });

  final PixelBuffer pixels;
  final int imageWidth;
  final int imageHeight;
  final int leftPx;
  final int topPx;
  final int widthPx;
  final int heightPx;
  final int columns;
  final int rows;
  final List<List<double>> mean;
  final List<List<double>> minimum;

  double get cellWidthPx => widthPx / columns;
  double get cellHeightPx => heightPx / rows;

  static _ExpandGrid? build(
    PixelBuffer pixels,
    Rect bounds,
    ExpandLimitConfig config,
  ) {
    final left =
        (bounds.left * pixels.width -
                bounds.width * pixels.width * config.maxExpandRatio)
            .floor()
            .clamp(0, pixels.width - 1);
    final right =
        (bounds.right * pixels.width +
                bounds.width * pixels.width * config.maxExpandRatio)
            .ceil()
            .clamp(left + 1, pixels.width);
    final top =
        (bounds.top * pixels.height -
                bounds.height * pixels.height * config.maxExpandRatio)
            .floor()
            .clamp(0, pixels.height - 1);
    final bottom =
        (bounds.bottom * pixels.height +
                bounds.height * pixels.height * config.maxExpandRatio)
            .ceil()
            .clamp(top + 1, pixels.height);
    final width = right - left;
    final height = bottom - top;
    if (width <= 0 || height <= 0) return null;

    final scale = math.max(1.0, math.max(width, height) / config.maxGridSide);
    final columns = math.max(1, (width / scale).ceil());
    final rows = math.max(1, (height / scale).ceil());
    final means = List<List<double>>.generate(
      rows,
      (_) => List<double>.filled(columns, 255),
    );
    final minima = List<List<double>>.generate(
      rows,
      (_) => List<double>.filled(columns, 255),
    );
    for (var gy = 0; gy < rows; gy++) {
      final y0 = top + (gy * height ~/ rows);
      final y1 = top + ((gy + 1) * height ~/ rows);
      for (var gx = 0; gx < columns; gx++) {
        final x0 = left + (gx * width ~/ columns);
        final x1 = left + ((gx + 1) * width ~/ columns);
        var sum = 0.0;
        var count = 0;
        var minValue = 255.0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            final value = _grayAt(pixels, x, y);
            sum += value;
            count++;
            if (value < minValue) minValue = value;
          }
        }
        if (count == 0) return null;
        means[gy][gx] = sum / count;
        minima[gy][gx] = minValue;
      }
    }
    return _ExpandGrid(
      pixels: pixels,
      imageWidth: pixels.width,
      imageHeight: pixels.height,
      leftPx: left,
      topPx: top,
      widthPx: width,
      heightPx: height,
      columns: columns,
      rows: rows,
      mean: means,
      minimum: minima,
    );
  }

  _BackgroundSamplingResult sampleBackground(
    Rect bounds,
    ExpandLimitConfig config,
  ) {
    final bins = List<int>.filled(
      256 ~/ config.backgroundHistogramBinWidth + 1,
      0,
    );
    var samples = 0;
    var brightSamples = 0;
    final x0 = (bounds.left * imageWidth).floor().clamp(0, imageWidth - 1);
    final x1 = (bounds.right * imageWidth).ceil().clamp(x0 + 1, imageWidth);
    final y0 = (bounds.top * imageHeight).floor().clamp(0, imageHeight - 1);
    final y1 = (bounds.bottom * imageHeight).ceil().clamp(y0 + 1, imageHeight);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final gray = _grayAt(pixels, x, y).round();
        bins[gray ~/ config.backgroundHistogramBinWidth]++;
        if (gray >= config.brightBackgroundMinGray) brightSamples++;
        samples++;
      }
    }
    if (samples == 0) {
      return _BackgroundSamplingResult(
        gray: null,
        diagnostics: const ExpandLimitBackgroundDiagnostics(
          branch: ExpandLimitBackgroundBranch.rejected,
          failureStage: ExpandLimitBackgroundFailureStage.noPixels,
          pixelCount: 0,
          nearModeShare: null,
          brightPixelShare: null,
          normalSurrounding: null,
          brightSurrounding: null,
        ),
      );
    }
    var modeIndex = 0;
    for (var i = 1; i < bins.length; i++) {
      if (bins[i] > bins[modeIndex]) modeIndex = i;
    }
    final background = math.min(
      255.0,
      modeIndex * config.backgroundHistogramBinWidth +
          (config.backgroundHistogramBinWidth - 1) / 2,
    );
    var nearMode = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        if ((_grayAt(pixels, x, y) - background).abs() <= config.bgTolerance) {
          nearMode++;
        }
      }
    }
    final nearModeShare = nearMode / samples;
    final normalSurrounding = _sampleSurrounding(bounds, background, config);
    final normalSurroundingStable = normalSurrounding.valid >= 6;
    if (nearModeShare >= config.minBackgroundShare && normalSurroundingStable) {
      return _BackgroundSamplingResult(
        gray: background,
        diagnostics: ExpandLimitBackgroundDiagnostics(
          branch: ExpandLimitBackgroundBranch.normal,
          failureStage: ExpandLimitBackgroundFailureStage.none,
          pixelCount: samples,
          nearModeShare: nearModeShare,
          brightPixelShare: brightSamples / samples,
          backgroundGray: background,
          normalSurrounding: normalSurrounding,
          brightSurrounding: null,
        ),
      );
    }

    final brightPixelShare = brightSamples / samples;
    if (brightPixelShare < config.minBrightBackgroundShare) {
      return _BackgroundSamplingResult(
        gray: null,
        diagnostics: ExpandLimitBackgroundDiagnostics(
          branch: ExpandLimitBackgroundBranch.rejected,
          failureStage: nearModeShare < config.minBackgroundShare
              ? ExpandLimitBackgroundFailureStage.brightShare
              : ExpandLimitBackgroundFailureStage.normalSurrounding,
          pixelCount: samples,
          nearModeShare: nearModeShare,
          brightPixelShare: brightPixelShare,
          backgroundGray: background,
          normalSurrounding: normalSurrounding,
          brightSurrounding: null,
        ),
      );
    }

    final remainingBins = List<int>.filled(bins.length, 0);
    var remainingSamples = 0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        final gray = _grayAt(pixels, x, y).round();
        if (gray <= config.darkTextMaxGray) continue;
        remainingBins[gray ~/ config.backgroundHistogramBinWidth]++;
        remainingSamples++;
      }
    }
    if (remainingSamples == 0) {
      return _BackgroundSamplingResult(
        gray: null,
        diagnostics: ExpandLimitBackgroundDiagnostics(
          branch: ExpandLimitBackgroundBranch.rejected,
          failureStage: ExpandLimitBackgroundFailureStage.noBrightPixels,
          pixelCount: samples,
          nearModeShare: nearModeShare,
          brightPixelShare: brightPixelShare,
          backgroundGray: background,
          normalSurrounding: normalSurrounding,
          brightSurrounding: null,
        ),
      );
    }
    var remainingModeIndex = 0;
    for (var i = 1; i < remainingBins.length; i++) {
      if (remainingBins[i] > remainingBins[remainingModeIndex]) {
        remainingModeIndex = i;
      }
    }
    final remainingBackground = math.min(
      255.0,
      remainingModeIndex * config.backgroundHistogramBinWidth +
          (config.backgroundHistogramBinWidth - 1) / 2,
    );
    final modePurity = remainingBins[remainingModeIndex] / remainingSamples;
    final modeFailure =
        remainingBackground < config.brightBackgroundMinGray ||
        modePurity < config.minBackgroundModePurity;
    final hasSpatialSupport =
        !modeFailure && _hasBrightBackgroundSpatialSupport(bounds, config);
    final brightSurrounding = _sampleSurrounding(
      bounds,
      remainingBackground,
      config,
    );
    final brightSurroundingStable =
        brightSurrounding.sampled > 0 &&
        brightSurrounding.valid / brightSurrounding.sampled >=
            config.minBrightBackgroundSurroundingShare;
    final failureStage = modeFailure
        ? ExpandLimitBackgroundFailureStage.brightMode
        : !hasSpatialSupport
        ? ExpandLimitBackgroundFailureStage.brightSpatialSupport
        : !brightSurroundingStable
        ? ExpandLimitBackgroundFailureStage.brightSurrounding
        : ExpandLimitBackgroundFailureStage.none;
    if (failureStage != ExpandLimitBackgroundFailureStage.none) {
      return _BackgroundSamplingResult(
        gray: null,
        diagnostics: ExpandLimitBackgroundDiagnostics(
          branch: ExpandLimitBackgroundBranch.rejected,
          failureStage: failureStage,
          pixelCount: samples,
          nearModeShare: nearModeShare,
          brightPixelShare: brightPixelShare,
          backgroundGray: background,
          brightBackgroundGray: remainingBackground,
          normalSurrounding: normalSurrounding,
          brightSurrounding: brightSurrounding,
        ),
      );
    }
    return _BackgroundSamplingResult(
      gray: remainingBackground,
      diagnostics: ExpandLimitBackgroundDiagnostics(
        branch: ExpandLimitBackgroundBranch.bright,
        failureStage: ExpandLimitBackgroundFailureStage.none,
        pixelCount: samples,
        nearModeShare: nearModeShare,
        brightPixelShare: brightPixelShare,
        backgroundGray: background,
        brightBackgroundGray: remainingBackground,
        normalSurrounding: normalSurrounding,
        brightSurrounding: brightSurrounding,
      ),
    );
  }

  bool _hasBrightBackgroundSpatialSupport(
    Rect bounds,
    ExpandLimitConfig config,
  ) {
    final patchSide = config.brightBackgroundPatchSide;
    final x0 = (bounds.left * imageWidth).floor().clamp(0, imageWidth - 1);
    final x1 = (bounds.right * imageWidth).ceil().clamp(x0 + 1, imageWidth);
    final y0 = (bounds.top * imageHeight).floor().clamp(0, imageHeight - 1);
    final y1 = (bounds.bottom * imageHeight).ceil().clamp(y0 + 1, imageHeight);
    var brightPatches = 0;
    var darkPatches = 0;
    for (var patchY = 0; patchY < patchSide; patchY++) {
      final patchTop = y0 + (patchY * (y1 - y0) ~/ patchSide);
      final patchBottom = y0 + ((patchY + 1) * (y1 - y0) ~/ patchSide);
      for (var patchX = 0; patchX < patchSide; patchX++) {
        final patchLeft = x0 + (patchX * (x1 - x0) ~/ patchSide);
        final patchRight = x0 + ((patchX + 1) * (x1 - x0) ~/ patchSide);
        var bright = 0;
        var dark = 0;
        var count = 0;
        for (var y = patchTop; y < patchBottom; y++) {
          for (var x = patchLeft; x < patchRight; x++) {
            final gray = _grayAt(pixels, x, y).round();
            if (gray >= config.brightBackgroundMinGray) bright++;
            if (gray <= config.darkTextMaxGray) dark++;
            count++;
          }
        }
        if (count == 0) continue;
        if (bright / count >= config.brightBackgroundPatchPurity) {
          brightPatches++;
        }
        if (dark / count >= config.darkTextPatchShare) darkPatches++;
      }
    }
    return brightPatches / (patchSide * patchSide) >=
            config.minBrightBackgroundPatchShare &&
        darkPatches > 0;
  }

  ExpandLimitSurroundingSamples _sampleSurrounding(
    Rect bounds,
    double background,
    ExpandLimitConfig config,
  ) {
    final l = _gridX(bounds.left);
    final r = _gridX(bounds.right);
    final t = _gridY(bounds.top);
    final b = _gridY(bounds.bottom);
    final cx = (l + r) ~/ 2;
    final cy = (t + b) ~/ 2;
    final probes = <(int, int)>[
      (cx, t - 2),
      (cx, b + 1),
      (l - 2, cy),
      (r + 1, cy),
      (l - 2, t - 2),
      (r + 1, t - 2),
      (l - 2, b + 1),
      (r + 1, b + 1),
    ];
    var valid = 0;
    var sampled = 0;
    final results = <ExpandLimitSurroundingProbe>[];
    for (var index = 0; index < probes.length; index++) {
      final (x, y) = probes[index];
      final values = <double>[];
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final px = x + dx;
          final py = y + dy;
          if (px >= 0 && px < columns && py >= 0 && py < rows) {
            values.add(mean[py][px]);
          }
        }
      }
      if (values.isEmpty) {
        results.add(
          ExpandLimitSurroundingProbe(
            index: index,
            gridX: x,
            gridY: y,
            sampled: false,
            valid: false,
          ),
        );
        continue;
      }
      sampled++;
      values.sort();
      final median = values[values.length ~/ 2];
      final isValid =
          (median - background).abs() <= config.backgroundStabilityTolerance;
      if (isValid) {
        valid++;
      }
      results.add(
        ExpandLimitSurroundingProbe(
          index: index,
          gridX: x,
          gridY: y,
          sampled: true,
          valid: isValid,
          medianGray: median,
        ),
      );
    }
    return ExpandLimitSurroundingSamples(
      valid: valid,
      sampled: sampled,
      probes: results,
    );
  }

  ExpandLimitVerticalCorridorDiagnostics sampleVerticalCorridor(
    Rect seed,
    double background,
    ExpandLimitConfig config,
  ) {
    final seedLeft = _gridX(seed.left);
    final seedRight = _gridX(seed.right);
    final seedTop = _gridY(seed.top);
    final seedBottom = _gridY(seed.bottom);
    final points = <(ExpandLimitVerticalCorridorSide, int, int)>[];
    for (var index = 0; index < 4; index++) {
      final interpolated = seedLeft + (seedRight - seedLeft) * index / 3;
      final rounded = interpolated.round();
      final gx = rounded < 0
          ? 0
          : rounded >= columns
          ? columns - 1
          : rounded;
      points.add((ExpandLimitVerticalCorridorSide.upper, gx, seedTop - 2));
    }
    for (var index = 0; index < 4; index++) {
      final interpolated = seedLeft + (seedRight - seedLeft) * index / 3;
      final rounded = interpolated.round();
      final gx = rounded < 0
          ? 0
          : rounded >= columns
          ? columns - 1
          : rounded;
      points.add((ExpandLimitVerticalCorridorSide.lower, gx, seedBottom + 1));
    }

    final seen = <(int, int)>{};
    final coveredCells = <(int, int)>{};
    final independentCells = <(int, int)>{};
    final probes = <ExpandLimitCorridorProbe>[];
    var upperValid = 0;
    var upperSampled = 0;
    var upperIndependentValid = 0;
    var upperIndependentSampled = 0;
    var lowerValid = 0;
    var lowerSampled = 0;
    var lowerIndependentValid = 0;
    var lowerIndependentSampled = 0;
    for (final (side, gx, gy) in points) {
      if (!seen.add((gx, gy))) continue;
      final left = gx - 1 < 0 ? 0 : gx - 1;
      final top = gy - 1 < 0 ? 0 : gy - 1;
      final right = gx + 2 > columns ? columns : gx + 2;
      final bottom = gy + 2 > rows ? rows : gy + 2;
      final values = <double>[];
      final neighborhoodCells = <(int, int)>[];
      for (var y = top; y < bottom; y++) {
        for (var x = left; x < right; x++) {
          values.add(mean[y][x]);
          neighborhoodCells.add((x, y));
          coveredCells.add((x, y));
        }
      }
      final inGrid = gx >= 0 && gx < columns && gy >= 0 && gy < rows;
      final sampled = values.isNotEmpty;
      final centerMean = inGrid ? mean[gy][gx] : null;
      double? median;
      var valid = false;
      if (sampled) {
        values.sort();
        median = values[values.length ~/ 2];
        valid =
            (median - background).abs() <= config.backgroundStabilityTolerance;
      }
      final independent =
          sampled &&
          neighborhoodCells.every((cell) => !independentCells.contains(cell));
      if (independent) independentCells.addAll(neighborhoodCells);
      if (side == ExpandLimitVerticalCorridorSide.upper) {
        if (sampled) upperSampled++;
        if (valid) upperValid++;
        if (independent) upperIndependentSampled++;
        if (independent && valid) upperIndependentValid++;
      } else {
        if (sampled) lowerSampled++;
        if (valid) lowerValid++;
        if (independent) lowerIndependentSampled++;
        if (independent && valid) lowerIndependentValid++;
      }
      probes.add(
        ExpandLimitCorridorProbe(
          side: side,
          index: probes.length,
          gridX: gx,
          gridY: gy,
          sampled: sampled,
          valid: valid,
          independent: independent,
          gridLeft: left,
          gridTop: top,
          gridRightExclusive: right,
          gridBottomExclusive: bottom,
          centerMean: centerMean,
          medianGray: median,
        ),
      );
    }
    final upper = ExpandLimitCorridorCounts(
      valid: upperValid,
      sampled: upperSampled,
      independentValid: upperIndependentValid,
      independentSampled: upperIndependentSampled,
    );
    final lower = ExpandLimitCorridorCounts(
      valid: lowerValid,
      sampled: lowerSampled,
      independentValid: lowerIndependentValid,
      independentSampled: lowerIndependentSampled,
    );
    final combined = ExpandLimitCorridorCounts(
      valid: upperValid + lowerValid,
      sampled: upperSampled + lowerSampled,
      independentValid: upperIndependentValid + lowerIndependentValid,
      independentSampled: upperIndependentSampled + lowerIndependentSampled,
    );
    final passed =
        combined.sampled >= 4 &&
        upper.sampled >= 1 &&
        upper.valid >= 1 &&
        lower.sampled >= 1 &&
        lower.valid >= 1 &&
        combined.valid / combined.sampled >=
            config.minBrightBackgroundSurroundingShare &&
        combined.independentSampled >= 4 &&
        upper.independentValid >= 1 &&
        lower.independentValid >= 1 &&
        combined.independentValid / combined.independentSampled >=
            config.minBrightBackgroundSurroundingShare;
    return ExpandLimitVerticalCorridorDiagnostics(
      seedPixelRect: Rect.fromLTRB(
        seed.left * imageWidth,
        seed.top * imageHeight,
        seed.right * imageWidth,
        seed.bottom * imageHeight,
      ),
      seedGridLeft: seedLeft,
      seedGridTop: seedTop,
      seedGridRight: seedRight,
      seedGridBottom: seedBottom,
      grid: ExpandLimitGridMapping(
        leftPx: leftPx,
        topPx: topPx,
        widthPx: widthPx,
        heightPx: heightPx,
        columns: columns,
        rows: rows,
        cellWidthPx: cellWidthPx,
        cellHeightPx: cellHeightPx,
      ),
      uniqueProbeCount: seen.length,
      sampled: combined.sampled,
      coveredGridCellCount: coveredCells.length,
      upper: upper,
      lower: lower,
      combined: combined,
      probes: probes,
      passed: passed,
    );
  }

  _DirectionScan scanDirection({
    required String direction,
    required Rect bounds,
    required List<Rect> otherRects,
    required double background,
    required ExpandLimitConfig config,
  }) {
    final x0 = _gridX(bounds.left);
    final x1 = _gridX(bounds.right);
    final y0 = _gridY(bounds.top);
    final y1 = _gridY(bounds.bottom);
    final isHorizontal = direction == 'left' || direction == 'right';
    final start = isHorizontal
        ? (direction == 'left' ? x0 - 1 : x1)
        : (direction == 'top' ? y0 - 1 : y1);
    final step = direction == 'left' || direction == 'top' ? -1 : 1;
    var scannedCells = 0;
    var nonBackgroundCells = 0;
    var hardObstacleCells = 0;
    ExpandLimitHardObstacleContext? firstHardObstacle;
    _DirectionScan result(DirectionStopReason stop, double safeEdge) =>
        _DirectionScan(
          stop: stop,
          safeEdge: safeEdge,
          scannedCells: scannedCells,
          nonBackgroundCells: nonBackgroundCells,
          hardObstacleCells: hardObstacleCells,
          firstHardObstacle: firstHardObstacle,
        );
    var index = start;
    while (index >= 0 && index < (isHorizontal ? columns : rows)) {
      final candidateEdge = _normEdgeForCell(direction, index, step);
      final proposed = _rectForOneDirection(bounds, direction, candidateEdge);
      if (otherRects.any((rect) => rect.overlaps(proposed))) {
        return result(
          DirectionStopReason.otherOcrBlocked,
          _edgeValue(direction, bounds),
        );
      }

      final distance = _distanceFromBounds(direction, bounds, candidateEdge);
      final limit = (direction == 'left' || direction == 'right')
          ? bounds.width * config.maxExpandRatio
          : bounds.height * config.maxExpandRatio;
      if (distance > limit) {
        return result(
          DirectionStopReason.maxLimit,
          _edgeValue(direction, bounds),
        );
      }

      final cells = <(int, int)>[];
      if (direction == 'left' || direction == 'right') {
        for (var y = y0; y < y1; y++) {
          if (index >= 0 && index < columns) cells.add((index, y));
        }
      } else {
        for (var x = x0; x < x1; x++) {
          if (index >= 0 && index < rows) cells.add((x, index));
        }
      }
      if (cells.isEmpty) {
        return result(
          _roiTouchesImageEdge(direction)
              ? DirectionStopReason.imageEdge
              : DirectionStopReason.maxLimit,
          _edgeValue(direction, bounds),
        );
      }
      var nonBackground = 0;
      var hard = 0;
      for (final (x, y) in cells) {
        scannedCells++;
        if ((mean[y][x] - background).abs() > config.bgTolerance) {
          nonBackground++;
          nonBackgroundCells++;
        }
        final minimumGray = minimum[y][x];
        final contrast = (minimumGray - background).abs();
        if (contrast >= config.hardObstacleContrast) {
          hard++;
          hardObstacleCells++;
          firstHardObstacle ??= ExpandLimitHardObstacleContext(
            source: 'directionScan',
            direction: direction,
            gridX: x,
            gridY: y,
            minimumGray: minimumGray,
            backgroundGray: background,
            contrast: contrast,
            threshold: config.hardObstacleContrast,
          );
        }
      }
      if (nonBackground / cells.length > config.stripInkTolerance ||
          hard / cells.length >= config.hardObstacleStripShare) {
        final safe = _insetBoundaryEdge(
          direction,
          _normEdgeForCell(direction, index, step),
          config.safetyInsetPx,
        );
        return result(DirectionStopReason.imageBoundary, safe);
      }
      index += step;
    }
    final atImageEdge = _roiTouchesImageEdge(direction);
    return result(
      atImageEdge
          ? DirectionStopReason.imageEdge
          : DirectionStopReason.maxLimit,
      _edgeValue(direction, bounds),
    );
  }

  Rect cellRectNorm(int x, int y) =>
      Rect.fromLTRB(_normX(x), _normY(y), _normX(x + 1), _normY(y + 1));

  int _gridX(double normX) =>
      (((normX * imageWidth - leftPx) / widthPx) * columns).round().clamp(
        0,
        columns,
      );

  int _gridY(double normY) =>
      (((normY * imageHeight - topPx) / heightPx) * rows).round().clamp(
        0,
        rows,
      );

  double _normX(int gx) => (leftPx + gx * widthPx / columns) / imageWidth;
  double _normY(int gy) => (topPx + gy * heightPx / rows) / imageHeight;

  double _normEdgeForCell(String direction, int index, int step) {
    if (direction == 'left') return _normX(index + 1);
    if (direction == 'right') return _normX(index);
    if (direction == 'top') return _normY(index + 1);
    return _normY(index);
  }

  double _insetBoundaryEdge(String direction, double edge, int inset) {
    if (direction == 'left') return edge + inset * cellWidthPx / imageWidth;
    if (direction == 'right') return edge - inset * cellWidthPx / imageWidth;
    if (direction == 'top') return edge + inset * cellHeightPx / imageHeight;
    return edge - inset * cellHeightPx / imageHeight;
  }

  double _distanceFromBounds(String direction, Rect bounds, double edge) {
    if (direction == 'left') return bounds.left - edge;
    if (direction == 'right') return edge - bounds.right;
    if (direction == 'top') return bounds.top - edge;
    return edge - bounds.bottom;
  }

  Rect _rectForOneDirection(Rect original, String direction, double edge) {
    switch (direction) {
      case 'left':
        return Rect.fromLTRB(
          edge,
          original.top,
          original.right,
          original.bottom,
        );
      case 'right':
        return Rect.fromLTRB(
          original.left,
          original.top,
          edge,
          original.bottom,
        );
      case 'top':
        return Rect.fromLTRB(
          original.left,
          edge,
          original.right,
          original.bottom,
        );
      default:
        return Rect.fromLTRB(original.left, original.top, original.right, edge);
    }
  }

  bool _roiTouchesImageEdge(String direction) {
    if (direction == 'left') return leftPx == 0;
    if (direction == 'right') return leftPx + widthPx >= imageWidth;
    if (direction == 'top') return topPx == 0;
    return topPx + heightPx >= imageHeight;
  }
}

double _grayAt(PixelBuffer pixels, int x, int y) {
  final offset = (y * pixels.width + x) * 4;
  final red = pixels.rawRgba[offset];
  final green = pixels.rawRgba[offset + 1];
  final blue = pixels.rawRgba[offset + 2];
  final alpha = pixels.rawRgba[offset + 3] / 255;
  return (0.299 * red + 0.587 * green + 0.114 * blue) * alpha +
      255 * (1 - alpha);
}
