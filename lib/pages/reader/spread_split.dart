part of 'reader.dart';

enum SpreadSplitStrategy {
  original(0),
  fixedRatio(1),
  verticalAnchor(2),
  smart(3);

  final int value;

  const SpreadSplitStrategy(this.value);

  static SpreadSplitStrategy fromValue(dynamic raw) {
    if (raw is int) {
      for (final strategy in values) {
        if (strategy.value == raw) return strategy;
      }
    } else if (raw is num) {
      final intVal = raw.toInt();
      for (final strategy in values) {
        if (strategy.value == intVal) return strategy;
      }
    }
    return original;
  }
}

enum SpreadSplitOrder {
  auto(0),
  rightToLeft(1),
  leftToRight(2);

  final int value;

  const SpreadSplitOrder(this.value);

  static SpreadSplitOrder fromValue(dynamic raw) {
    if (raw is int) {
      for (final order in values) {
        if (order.value == raw) return order;
      }
    } else if (raw is num) {
      final intVal = raw.toInt();
      for (final order in values) {
        if (order.value == intVal) return order;
      }
    }
    return auto;
  }
}

/// Resolves whether a split spread should be ordered right-to-left (right half
/// first, left half second) for the given [mode] and [order].
///
/// Vertical modes (`galleryTopToBottom` / `continuousTopToBottom`) default to
/// right-to-left when [order] is [SpreadSplitOrder.auto].
bool resolveSpreadSplitRightToLeft(
  ReaderMode mode,
  SpreadSplitOrder order,
) {
  switch (order) {
    case SpreadSplitOrder.rightToLeft:
      return true;
    case SpreadSplitOrder.leftToRight:
      return false;
    case SpreadSplitOrder.auto:
      switch (mode) {
        case ReaderMode.galleryRightToLeft:
        case ReaderMode.continuousRightToLeft:
        case ReaderMode.galleryTopToBottom:
        case ReaderMode.continuousTopToBottom:
          return true;
        case ReaderMode.galleryLeftToRight:
        case ReaderMode.continuousLeftToRight:
          return false;
      }
  }
}

enum SpreadSplitDecisionKind { keepOriginal, split }

class SpreadSplitDecision {
  final SpreadSplitDecisionKind kind;
  final double? leftEndX;
  final double? rightStartX;
  final double? confidence;
  final String? hitSignal;
  final SpreadPixelAnalysisDiagnostics? diagnostics;

  const SpreadSplitDecision._({
    required this.kind,
    this.leftEndX,
    this.rightStartX,
    this.confidence,
    this.hitSignal,
    this.diagnostics,
  });

  const SpreadSplitDecision.keepOriginal({
    this.confidence,
    this.hitSignal,
    this.diagnostics,
  })  : kind = SpreadSplitDecisionKind.keepOriginal,
        leftEndX = null,
        rightStartX = null;

  factory SpreadSplitDecision.split(
    double splitX, {
    double? confidence,
    String? hitSignal,
    SpreadPixelAnalysisDiagnostics? diagnostics,
  }) {
    if (!isValidSplitX(splitX)) {
      throw ArgumentError.value(
        splitX,
        'splitX',
        'splitX must be finite and strictly within (0.0, 1.0)',
      );
    }
    return SpreadSplitDecision._(
      kind: SpreadSplitDecisionKind.split,
      leftEndX: splitX,
      rightStartX: splitX,
      confidence: confidence,
      hitSignal: hitSignal,
      diagnostics: diagnostics,
    );
  }

  factory SpreadSplitDecision.splitRange({
    required double leftEndX,
    required double rightStartX,
    double? confidence,
    String? hitSignal,
    SpreadPixelAnalysisDiagnostics? diagnostics,
  }) {
    if (!isValidSplitX(leftEndX)) {
      throw ArgumentError.value(
        leftEndX,
        'leftEndX',
        'leftEndX must be finite and strictly within (0.0, 1.0)',
      );
    }
    if (!isValidSplitX(rightStartX)) {
      throw ArgumentError.value(
        rightStartX,
        'rightStartX',
        'rightStartX must be finite and strictly within (0.0, 1.0)',
      );
    }
    return SpreadSplitDecision._(
      kind: SpreadSplitDecisionKind.split,
      leftEndX: leftEndX,
      rightStartX: rightStartX,
      confidence: confidence,
      hitSignal: hitSignal,
      diagnostics: diagnostics,
    );
  }

  factory SpreadSplitDecision.fromPixelAnalysis(
    SpreadPixelAnalysisResult result,
  ) {
    final diag = result.diagnostics;
    if (!result.shouldSplit ||
        !isValidSplitX(result.leftEndX) ||
        !isValidSplitX(result.rightStartX)) {
      return SpreadSplitDecision.keepOriginal(
        confidence: diag.confidence,
        hitSignal: diag.primarySignal.wireName,
        diagnostics: diag,
      );
    }
    return SpreadSplitDecision.splitRange(
      leftEndX: result.leftEndX!,
      rightStartX: result.rightStartX!,
      confidence: diag.confidence,
      hitSignal: diag.primarySignal.wireName,
      diagnostics: diag,
    );
  }

  double? get splitX {
    final l = leftEndX;
    final r = rightStartX;
    if (l == null || r == null) return null;
    if (l == r) return l;
    return (l + r) * 0.5;
  }

  static bool isValidSplitX(double? splitX) {
    return splitX != null &&
        splitX.isFinite &&
        splitX > 0.0 &&
        splitX < 1.0;
  }

  bool get isValid {
    if (kind == SpreadSplitDecisionKind.keepOriginal) {
      return leftEndX == null && rightStartX == null;
    }
    return isValidSplitX(leftEndX) && isValidSplitX(rightStartX);
  }

  bool get isSplit =>
      kind == SpreadSplitDecisionKind.split &&
      isValidSplitX(leftEndX) &&
      isValidSplitX(rightStartX);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpreadSplitDecision &&
          kind == other.kind &&
          leftEndX == other.leftEndX &&
          rightStartX == other.rightStartX &&
          confidence == other.confidence &&
          hitSignal == other.hitSignal &&
          diagnostics == other.diagnostics;

  @override
  int get hashCode =>
      Object.hash(kind, leftEndX, rightStartX, confidence, hitSignal, diagnostics);

  @override
  String toString() =>
      'SpreadSplitDecision(kind: $kind, leftEndX: $leftEndX, rightStartX: $rightStartX, '
      'confidence: $confidence, hitSignal: $hitSignal)';
}

enum SpreadPageOverrideMode { forceOriginal, customSplit }

class SpreadPageOverride {
  final SpreadPageOverrideMode mode;
  final double? customSplitX;

  const SpreadPageOverride._({
    required this.mode,
    this.customSplitX,
  });

  const SpreadPageOverride.forceOriginal()
      : mode = SpreadPageOverrideMode.forceOriginal,
        customSplitX = null;

  factory SpreadPageOverride.customSplit(double splitX) {
    if (!SpreadSplitDecision.isValidSplitX(splitX)) {
      throw ArgumentError.value(
        splitX,
        'splitX',
        'customSplitX must be finite and strictly within (0.0, 1.0)',
      );
    }
    return SpreadPageOverride._(
      mode: SpreadPageOverrideMode.customSplit,
      customSplitX: splitX,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpreadPageOverride &&
          mode == other.mode &&
          customSplitX == other.customSplitX;

  @override
  int get hashCode => Object.hash(mode, customSplitX);
}

const double kDefaultSpreadAspectRatioThreshold = 1.2;
const double kMinSpreadSplitRatio = 0.2;
const double kMaxSpreadSplitRatio = 0.8;

/// Pure synchronous spread-split evaluator for Strategy 0 (original) and
/// Strategy 1 (fixedRatio), with orthogonal [manualOverride] support.
///
/// Strategy 2/3 currently fall back to `keepOriginal` when no [manualOverride]
/// is present; their pixel-level analyzers will be plugged in during Phase 2.
SpreadSplitDecision evaluateSpreadSplitSync({
  required double width,
  required double height,
  required SpreadSplitStrategy strategy,
  double aspectRatioThreshold = kDefaultSpreadAspectRatioThreshold,
  double offset = 0.0,
  SpreadPageOverride? manualOverride,
}) {
  // Strategy 0 is an absolute off switch regardless of manualOverride.
  if (strategy == SpreadSplitStrategy.original) {
    return const SpreadSplitDecision.keepOriginal(
      hitSignal: 'strategy_original',
    );
  }

  if (manualOverride != null) {
    switch (manualOverride.mode) {
      case SpreadPageOverrideMode.forceOriginal:
        return const SpreadSplitDecision.keepOriginal(
          confidence: 1.0,
          hitSignal: 'manual_original',
        );
      case SpreadPageOverrideMode.customSplit:
        final customX = manualOverride.customSplitX;
        if (SpreadSplitDecision.isValidSplitX(customX)) {
          return SpreadSplitDecision.split(
            customX!,
            confidence: 1.0,
            hitSignal: 'manual_split',
          );
        }
        return const SpreadSplitDecision.keepOriginal(
          hitSignal: 'manual_invalid',
        );
    }
  }

  if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
    return const SpreadSplitDecision.keepOriginal(
      hitSignal: 'invalid_size',
    );
  }

  final effectiveThreshold =
      (aspectRatioThreshold.isFinite && aspectRatioThreshold > 0)
          ? aspectRatioThreshold
          : kDefaultSpreadAspectRatioThreshold;
  if (width / height < effectiveThreshold) {
    return const SpreadSplitDecision.keepOriginal(
      hitSignal: 'below_aspect_threshold',
    );
  }

  if (strategy == SpreadSplitStrategy.fixedRatio) {
    final safeOffset = offset.isFinite ? offset : 0.0;
    final splitX =
        (0.5 + safeOffset).clamp(kMinSpreadSplitRatio, kMaxSpreadSplitRatio);
    return SpreadSplitDecision.split(
      splitX,
      confidence: 1.0,
      hitSignal: 'fixed_ratio',
    );
  }

  // Phase 2 placeholder for verticalAnchor / smart strategies.
  return const SpreadSplitDecision.keepOriginal(
    hitSignal: 'analyzer_unimplemented',
  );
}

class SpreadAnalyzeInput {
  final String imageKey;
  final double width;
  final double height;
  final SpreadSplitStrategy strategy;
  final double aspectRatioThreshold;
  final double offset;
  final SpreadPageOverride? manualOverride;
  final Future<Uint8List?> Function()? readCacheBytes;

  const SpreadAnalyzeInput({
    required this.imageKey,
    required this.width,
    required this.height,
    required this.strategy,
    this.aspectRatioThreshold = kDefaultSpreadAspectRatioThreshold,
    this.offset = 0.0,
    this.manualOverride,
    this.readCacheBytes,
  });
}

abstract interface class SpreadSplitAnalyzer {
  Future<SpreadSplitDecision> analyze(SpreadAnalyzeInput input);
}

class SpreadRgbaSample {
  final Uint8List rgba;
  final int width;
  final int height;

  const SpreadRgbaSample({
    required this.rgba,
    required this.width,
    required this.height,
  });

  int get byteLength => rgba.lengthInBytes;
}

class SpreadPixelAnalysisRequest {
  final Uint8List rgba;
  final int width;
  final int height;
  final SpreadPixelStrategy strategy;
  final SpreadAnalyzeConfig config;

  const SpreadPixelAnalysisRequest({
    required this.rgba,
    required this.width,
    required this.height,
    required this.strategy,
    this.config = const SpreadAnalyzeConfig(),
  });
}

typedef SpreadRgbaExtractor = Future<SpreadRgbaSample?> Function(
  ImageInfo info, {
  int maxWidth,
});

typedef SpreadPixelAnalyzerRunner = Future<SpreadPixelAnalysisResult> Function(
  SpreadPixelAnalysisRequest request,
);

/// Top-level pure entry point executed inside a background [Isolate].
///
/// Captures no UI, widget, or controller instances.
SpreadPixelAnalysisResult _executeSpreadPixelAnalysis(
  SpreadPixelAnalysisRequest req,
) {
  return analyzeSpreadRgba(
    rgba: req.rgba,
    width: req.width,
    height: req.height,
    strategy: req.strategy,
    config: req.config,
  );
}

/// Runs pure-Dart pixel analysis on [req] in a background [Isolate].
Future<SpreadPixelAnalysisResult> runSpreadPixelAnalysisInIsolate(
  SpreadPixelAnalysisRequest req,
) {
  return Isolate.run(() => _executeSpreadPixelAnalysis(req));
}

/// Path A low-resolution RGBA extractor.
///
/// Takes complete ownership of [info] and guarantees disposal across all paths
/// (early short-circuit, GPU picture rasterization, `toByteData` readback, or
/// exceptions).
Future<SpreadRgbaSample?> extractLowResRgbaFromImageInfo(
  ImageInfo info, {
  int maxWidth = 320,
}) async {
  assert(maxWidth >= 16);
  var infoDisposed = false;
  void disposeInfoOnce() {
    if (!infoDisposed) {
      infoDisposed = true;
      info.dispose();
    }
  }

  try {
    final srcImage = info.image;
    final srcW = srcImage.width;
    final srcH = srcImage.height;
    if (srcW < 16 || srcH < 16) {
      return null;
    }

    final targetW = srcW > maxWidth ? maxWidth : srcW;
    final targetH = ((srcH * targetW) / srcW).round();
    if (targetW < 16 || targetH < 16) {
      return null;
    }

    ui.Picture? picture;
    final ui.Image smallImage;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
      canvas.drawImageRect(
        srcImage,
        ui.Rect.fromLTWH(0, 0, srcW.toDouble(), srcH.toDouble()),
        ui.Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
        paint,
      );
      picture = recorder.endRecording();
      smallImage = await picture.toImage(targetW, targetH);
    } finally {
      picture?.dispose();
      disposeInfoOnce();
    }

    try {
      final byteData = await smallImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) {
        return null;
      }
      final bytes = Uint8List.fromList(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );
      return SpreadRgbaSample(
        rgba: bytes,
        width: targetW,
        height: targetH,
      );
    } finally {
      smallImage.dispose();
    }
  } finally {
    disposeInfoOnce();
  }
}

bool _spreadAnalyzeConfigsEqual(SpreadAnalyzeConfig a, SpreadAnalyzeConfig b) {
  if (identical(a, b)) return true;
  return a.minAspectRatio == b.minAspectRatio &&
      a.strongSinglePageAspectMax == b.strongSinglePageAspectMax &&
      a.candidateSearchMinX == b.candidateSearchMinX &&
      a.candidateSearchMaxX == b.candidateSearchMaxX &&
      a.centerPriorStart == b.centerPriorStart &&
      a.centerPriorEnd == b.centerPriorEnd &&
      a.centerPriorWeight == b.centerPriorWeight &&
      a.numVerticalBands == b.numVerticalBands &&
      a.verticalTrimTop == b.verticalTrimTop &&
      a.verticalTrimBottom == b.verticalTrimBottom &&
      a.whiteGutterBrightnessMin == b.whiteGutterBrightnessMin &&
      a.whiteGutterStdMax == b.whiteGutterStdMax &&
      a.whiteGutterMinWidth == b.whiteGutterMinWidth &&
      a.whiteGutterNormalMaxWidth == b.whiteGutterNormalMaxWidth &&
      a.darkBindingBrightnessMax == b.darkBindingBrightnessMax &&
      a.darkBindingStdMax == b.darkBindingStdMax &&
      a.darkBindingMinWidth == b.darkBindingMinWidth &&
      a.darkBindingMaxWidth == b.darkBindingMaxWidth &&
      a.edgeGradientThreshold == b.edgeGradientThreshold &&
      a.edgeAlignmentToleranceRatio == b.edgeAlignmentToleranceRatio &&
      a.minAlignedBandsRatio == b.minAlignedBandsRatio &&
      a.blackBorderExpandMargin == b.blackBorderExpandMargin &&
      a.maxAllowedOverlap == b.maxAllowedOverlap &&
      a.maxAllowedSkipGap == b.maxAllowedSkipGap &&
      a.preserveBookSpine == b.preserveBookSpine &&
      a.anchorTolerance == b.anchorTolerance &&
      a.strategy2MinConfidence == b.strategy2MinConfidence &&
      a.strategy3MinConfidence == b.strategy3MinConfidence &&
      a.strategy3MaxContinuityRisk == b.strategy3MaxContinuityRisk &&
      a.strategy3MaxCrossEdgeRatio == b.strategy3MaxCrossEdgeRatio &&
      a.strategy3MaxForegroundRatio == b.strategy3MaxForegroundRatio;
}

class _InFlightSizeProbe {
  _InFlightSizeProbe({
    required this.rawIndex,
    required this.chapterToken,
    required this.analysisConfigVersion,
    required this.pixelStrategy,
    required this.analyzeConfig,
    required this.holdsAnalysisSlot,
    required this.stream,
  });

  final int rawIndex;
  final int chapterToken;
  final int analysisConfigVersion;
  final SpreadPixelStrategy? pixelStrategy;
  final SpreadAnalyzeConfig analyzeConfig;
  bool holdsAnalysisSlot;
  final ImageStream stream;
  late final ImageStreamListener listener;
  bool listenerAttached = false;
  bool completed = false;
}

class SpreadSplitController {
  SpreadSplitController({
    required this.imageProviderBuilder,
    required this.onDecisionsUpdated,
    this.maxConcurrentProbes = 2,
    this.maxConcurrentAnalyses = 1,
    this.maxRgbaCacheBytes = 4 * 1024 * 1024,
    this.lookBehindCount = 1,
    this.lookAheadCount = 3,
    this.imageConfiguration = ImageConfiguration.empty,
    SpreadRgbaExtractor? rgbaExtractor,
    SpreadPixelAnalyzerRunner? pixelAnalyzerRunner,
    SpreadAnalyzeConfig analyzeConfig = const SpreadAnalyzeConfig(),
  })  : assert(maxConcurrentProbes >= 1),
        assert(maxConcurrentAnalyses >= 1),
        assert(maxRgbaCacheBytes >= 0),
        _rgbaExtractor = rgbaExtractor ?? extractLowResRgbaFromImageInfo,
        _pixelAnalyzerRunner =
            pixelAnalyzerRunner ?? runSpreadPixelAnalysisInIsolate,
        _analyzeConfig = analyzeConfig;

  final ImageProvider? Function(int rawIndex) imageProviderBuilder;
  final void Function(int chapterToken, int configRevision) onDecisionsUpdated;
  final int maxConcurrentProbes;
  final int maxConcurrentAnalyses;
  final int maxRgbaCacheBytes;
  final int lookBehindCount;
  final int lookAheadCount;
  final ImageConfiguration imageConfiguration;
  final SpreadRgbaExtractor _rgbaExtractor;
  final SpreadPixelAnalyzerRunner _pixelAnalyzerRunner;
  SpreadAnalyzeConfig _analyzeConfig;

  int _chapterToken = 0;
  int get chapterToken => _chapterToken;

  int _configRevision = 0;
  int get configRevision => _configRevision;

  int _analysisConfigVersion = 0;
  int get analysisConfigVersion => _analysisConfigVersion;

  SpreadSplitStrategy _strategy = SpreadSplitStrategy.original;
  SpreadSplitStrategy get strategy => _strategy;

  SpreadSplitOrder _order = SpreadSplitOrder.auto;
  SpreadSplitOrder get order => _order;

  double _offset = 0.0;
  double get offset => _offset;

  double _aspectRatioThreshold = kDefaultSpreadAspectRatioThreshold;
  double get aspectRatioThreshold => _aspectRatioThreshold;

  bool _layoutSupported = true;
  bool get layoutSupported => _layoutSupported;

  bool _splitRightToLeft = false;
  bool get splitRightToLeft => _splitRightToLeft;

  int _totalImages = 0;
  int _windowCenterRawIndex = 0;

  final Map<int, Size> _imageSizes = {};
  final Map<int, SpreadRgbaSample> _rgbaCache = {};
  int _rgbaCacheBytes = 0;
  final Map<(int, SpreadPixelStrategy), SpreadSplitDecision> _pixelDecisionCache = {};
  final Map<int, SpreadSplitDecision> _splitDecisions = {};
  final Set<int> _failedProbeIndices = {};
  final Set<int> _failedAnalysisIndices = {};
  final Map<int, _InFlightSizeProbe> _inFlightProbes = {};
  final Map<int, int> _inFlightAnalyses = {};
  int _globalInFlightAnalysisCount = 0;
  final List<int> _pendingProbeQueue = [];

  final Map<(int, String), MarginProfile> _marginProfiles = {};
  bool _marginAlignEnabled = true;

  bool get marginAlignEnabled => _marginAlignEnabled;

  MarginProfile? getMarginProfile(int rawIndex, Rect? cropRect) {
    if (!_marginAlignEnabled) return null;
    final left = cropRect?.left ?? 0.0;
    final right = cropRect?.right ?? 1.0;
    return _marginProfiles[(rawIndex, '${left.toStringAsFixed(8)},${right.toStringAsFixed(8)}')];
  }

  bool _disposed = false;
  bool _pumping = false;
  bool _needsDecisionNotify = false;

  bool get isDisposed => _disposed;

  bool get isActive =>
      !_disposed &&
      _strategy != SpreadSplitStrategy.original &&
      _layoutSupported;

  Map<int, Size> get imageSizes => Map.unmodifiable(_imageSizes);
  Size? getCachedImageSize(int rawIndex) => _imageSizes[rawIndex];

  int get rgbaCacheBytes => _rgbaCacheBytes;
  int get rgbaCacheCount => _rgbaCache.length;
  SpreadRgbaSample? getCachedRgbaSample(int rawIndex) => _rgbaCache[rawIndex];

  int get pixelDecisionCacheCount => _pixelDecisionCache.length;
  int get globalInFlightAnalysisCount => _globalInFlightAnalysisCount;
  int get inFlightAnalysisCount => _inFlightAnalyses.length;
  Set<int> get failedAnalysisIndices => Set.unmodifiable(_failedAnalysisIndices);

  Map<int, SpreadSplitDecision> get splitDecisions =>
      Map.unmodifiable(_splitDecisions);

  Set<int> get failedProbeIndices => Set.unmodifiable(_failedProbeIndices);
  int get inFlightProbeCount => _inFlightProbes.length;

  SpreadPixelStrategy? get _currentPixelStrategy {
    switch (_strategy) {
      case SpreadSplitStrategy.verticalAnchor:
        return SpreadPixelStrategy.verticalAnchor;
      case SpreadSplitStrategy.smart:
        return SpreadPixelStrategy.smart;
      case SpreadSplitStrategy.original:
      case SpreadSplitStrategy.fixedRatio:
        return null;
    }
  }

  double get _effectiveAspectRatioThreshold =>
      (_aspectRatioThreshold.isFinite && _aspectRatioThreshold > 0)
          ? _aspectRatioThreshold
          : kDefaultSpreadAspectRatioThreshold;

  SpreadAnalyzeConfig _effectiveAnalyzeConfig() {
    final minAspect = _effectiveAspectRatioThreshold;
    if (_analyzeConfig.minAspectRatio == minAspect) {
      return _analyzeConfig;
    }
    return SpreadAnalyzeConfig(
      minAspectRatio: minAspect,
      strongSinglePageAspectMax: _analyzeConfig.strongSinglePageAspectMax,
      candidateSearchMinX: _analyzeConfig.candidateSearchMinX,
      candidateSearchMaxX: _analyzeConfig.candidateSearchMaxX,
      centerPriorStart: _analyzeConfig.centerPriorStart,
      centerPriorEnd: _analyzeConfig.centerPriorEnd,
      centerPriorWeight: _analyzeConfig.centerPriorWeight,
      numVerticalBands: _analyzeConfig.numVerticalBands,
      verticalTrimTop: _analyzeConfig.verticalTrimTop,
      verticalTrimBottom: _analyzeConfig.verticalTrimBottom,
      whiteGutterBrightnessMin: _analyzeConfig.whiteGutterBrightnessMin,
      whiteGutterStdMax: _analyzeConfig.whiteGutterStdMax,
      whiteGutterMinWidth: _analyzeConfig.whiteGutterMinWidth,
      whiteGutterNormalMaxWidth: _analyzeConfig.whiteGutterNormalMaxWidth,
      darkBindingBrightnessMax: _analyzeConfig.darkBindingBrightnessMax,
      darkBindingStdMax: _analyzeConfig.darkBindingStdMax,
      darkBindingMinWidth: _analyzeConfig.darkBindingMinWidth,
      darkBindingMaxWidth: _analyzeConfig.darkBindingMaxWidth,
      edgeGradientThreshold: _analyzeConfig.edgeGradientThreshold,
      edgeAlignmentToleranceRatio: _analyzeConfig.edgeAlignmentToleranceRatio,
      minAlignedBandsRatio: _analyzeConfig.minAlignedBandsRatio,
      blackBorderExpandMargin: _analyzeConfig.blackBorderExpandMargin,
      maxAllowedOverlap: _analyzeConfig.maxAllowedOverlap,
      maxAllowedSkipGap: _analyzeConfig.maxAllowedSkipGap,
      preserveBookSpine: _analyzeConfig.preserveBookSpine,
      anchorTolerance: _analyzeConfig.anchorTolerance,
      strategy2MinConfidence: _analyzeConfig.strategy2MinConfidence,
      strategy3MinConfidence: _analyzeConfig.strategy3MinConfidence,
      strategy3MaxContinuityRisk: _analyzeConfig.strategy3MaxContinuityRisk,
      strategy3MaxCrossEdgeRatio: _analyzeConfig.strategy3MaxCrossEdgeRatio,
      strategy3MaxForegroundRatio: _analyzeConfig.strategy3MaxForegroundRatio,
    );
  }

  bool _isSizeWideEnough(Size size) {
    return size.width.isFinite &&
        size.height.isFinite &&
        size.width > 0 &&
        size.height > 0 &&
        (size.width / size.height) >= _effectiveAspectRatioThreshold;
  }

  SpreadRgbaSample? _touchRgbaCache(int rawIndex) {
    final sample = _rgbaCache.remove(rawIndex);
    if (sample != null) {
      _rgbaCache[rawIndex] = sample;
    }
    return sample;
  }

  void _putRgbaCache(int rawIndex, SpreadRgbaSample sample) {
    final existing = _rgbaCache.remove(rawIndex);
    if (existing != null) {
      _rgbaCacheBytes -= existing.byteLength;
    }
    if (maxRgbaCacheBytes <= 0 || sample.byteLength > maxRgbaCacheBytes) {
      return;
    }
    while (_rgbaCache.isNotEmpty &&
        _rgbaCacheBytes + sample.byteLength > maxRgbaCacheBytes) {
      final oldestKey = _rgbaCache.keys.first;
      final removed = _rgbaCache.remove(oldestKey)!;
      _rgbaCacheBytes -= removed.byteLength;
    }
    _rgbaCache[rawIndex] = sample;
    _rgbaCacheBytes += sample.byteLength;
  }

  void _clearRgbaCache() {
    _rgbaCache.clear();
    _rgbaCacheBytes = 0;
  }

  void configure({
    required SpreadSplitStrategy strategy,
    required SpreadSplitOrder order,
    required double offset,
    required double aspectRatioThreshold,
    required bool layoutSupported,
    bool? splitRightToLeft,
    SpreadAnalyzeConfig? analyzeConfig,
    bool notify = true,
  }) {
    if (_disposed) return;

    final nextRtl = splitRightToLeft ?? _splitRightToLeft;
    final nextAnalyzeConfig = analyzeConfig ?? _analyzeConfig;
    final analyzeConfigChanged =
        !_spreadAnalyzeConfigsEqual(_analyzeConfig, nextAnalyzeConfig);
    final analysisParamsChanged =
        _aspectRatioThreshold != aspectRatioThreshold || analyzeConfigChanged;
    final configChanged = _strategy != strategy ||
        _order != order ||
        _offset != offset ||
        _splitRightToLeft != nextRtl ||
        analysisParamsChanged;
    final layoutChanged = _layoutSupported != layoutSupported;
    if (!configChanged && !layoutChanged) {
      return;
    }

    if (configChanged) {
      _configRevision++;
    }
    if (analysisParamsChanged) {
      _analysisConfigVersion++;
      _pixelDecisionCache.clear();
      _failedAnalysisIndices.clear();
    }

    _strategy = strategy;
    _order = order;
    _offset = offset;
    _aspectRatioThreshold = aspectRatioThreshold;
    _layoutSupported = layoutSupported;
    _splitRightToLeft = nextRtl;
    _analyzeConfig = nextAnalyzeConfig;

    if (!isActive) {
      _cancelAllProbes();
      _pendingProbeQueue.clear();
      final hadDecisions = _splitDecisions.isNotEmpty;
      _splitDecisions.clear();
      if (notify && (hadDecisions || configChanged || layoutChanged)) {
        onDecisionsUpdated(_chapterToken, _configRevision);
      }
      return;
    }

    _recomputeDecisionsFromCachedSizes();
    if (!notify) {
      return;
    }
    onDecisionsUpdated(_chapterToken, _configRevision);
    if (_totalImages > 0) {
      _rebuildProbeQueue();
      _pumpProbes();
    }
  }

  void onChapterChanged({int totalImages = 0}) {
    if (_disposed) return;
    _chapterToken++;
    _cancelAllProbes();
    _pendingProbeQueue.clear();
    _inFlightAnalyses.clear();
    _imageSizes.clear();
    _clearRgbaCache();
    _pixelDecisionCache.clear();
    _splitDecisions.clear();
    _failedProbeIndices.clear();
    _failedAnalysisIndices.clear();
    _totalImages = totalImages;
    _windowCenterRawIndex = 0;
  }

  void updateWindow({
    required int centerRawIndex,
    required int totalImages,
  }) {
    if (_disposed) return;
    _totalImages = totalImages;
    _windowCenterRawIndex = centerRawIndex;
    if (!isActive || totalImages <= 0) {
      return;
    }
    _rebuildProbeQueue();
    _pumpProbes();
  }

  void _recomputeDecisionsFromCachedSizes() {
    _splitDecisions.clear();
    if (!isActive) return;
    final pixelStrategy = _currentPixelStrategy;
    if (pixelStrategy == null) {
      _imageSizes.forEach((rawIndex, size) {
        final decision = evaluateSpreadSplitSync(
          width: size.width,
          height: size.height,
          strategy: _strategy,
          aspectRatioThreshold: _aspectRatioThreshold,
          offset: _offset,
        );
        if (decision.isSplit) {
          _splitDecisions[rawIndex] = decision;
        }
      });
      return;
    }

    _pixelDecisionCache.forEach((key, decision) {
      if (key.$2 != pixelStrategy) return;
      final cachedSize = _imageSizes[key.$1];
      if (cachedSize != null && !_isSizeWideEnough(cachedSize)) {
        return;
      }
      if (decision.isSplit) {
        _splitDecisions[key.$1] = decision;
      }
    });
  }

  bool _needsWorkForCurrentStrategy(int idx) {
    if (_inFlightProbes.containsKey(idx) || _inFlightAnalyses.containsKey(idx)) {
      return false;
    }
    if (_failedProbeIndices.contains(idx)) {
      return false;
    }
    final pixelStrategy = _currentPixelStrategy;
    if (pixelStrategy == null) {
      return !_imageSizes.containsKey(idx);
    }
    if (_failedAnalysisIndices.contains(idx)) {
      return false;
    }
    if (_pixelDecisionCache.containsKey((idx, pixelStrategy))) {
      return false;
    }
    final knownSize = _imageSizes[idx];
    if (knownSize != null && !_isSizeWideEnough(knownSize)) {
      return false;
    }
    return true;
  }

  void _rebuildProbeQueue() {
    _pendingProbeQueue.clear();
    if (!isActive || _totalImages <= 0) return;
    final safeCenter = _windowCenterRawIndex.clamp(0, _totalImages - 1);
    final start = math.max(0, safeCenter - lookBehindCount);
    final end = math.min(_totalImages - 1, safeCenter + lookAheadCount);

    void enqueueIfNeeded(int idx) {
      if (idx < start || idx > end) return;
      if (!_needsWorkForCurrentStrategy(idx) || _pendingProbeQueue.contains(idx)) {
        return;
      }
      _pendingProbeQueue.add(idx);
    }

    enqueueIfNeeded(safeCenter);
    for (int offset = 1;
        offset <= math.max(lookAheadCount, lookBehindCount);
        offset++) {
      enqueueIfNeeded(safeCenter + offset);
      enqueueIfNeeded(safeCenter - offset);
    }
  }

  void _pumpProbes() {
    if (_pumping || _disposed || !isActive) return;
    _pumping = true;
    try {
      while (!_disposed && isActive && _pendingProbeQueue.isNotEmpty) {
        final pixelStrategy = _currentPixelStrategy;
        if (pixelStrategy != null &&
            _globalInFlightAnalysisCount >= maxConcurrentAnalyses) {
          break;
        }
        final nextIdx = _pendingProbeQueue.first;
        final cachedSample =
            pixelStrategy != null ? _touchRgbaCache(nextIdx) : null;
        if (pixelStrategy == null || cachedSample == null) {
          if (_inFlightProbes.length >= maxConcurrentProbes) {
            break;
          }
        }

        final rawIndex = _pendingProbeQueue.removeAt(0);
        if (!_needsWorkForCurrentStrategy(rawIndex)) {
          continue;
        }
        if (pixelStrategy != null && cachedSample != null) {
          _startCachedRgbaAnalysis(rawIndex, cachedSample, pixelStrategy);
        } else {
          _startProbe(rawIndex);
        }
      }
    } finally {
      _pumping = false;
    }
    if (_needsDecisionNotify && !_disposed) {
      _needsDecisionNotify = false;
      onDecisionsUpdated(_chapterToken, _configRevision);
    }
  }

  void _startCachedRgbaAnalysis(
    int rawIndex,
    SpreadRgbaSample sample,
    SpreadPixelStrategy pixelStrategy,
  ) {
    final capturedToken = _chapterToken;
    final capturedVersion = _analysisConfigVersion;
    final capturedConfig = _effectiveAnalyzeConfig();
    _globalInFlightAnalysisCount++;
    _inFlightAnalyses[rawIndex] = capturedVersion;
    unawaited(
      _executeAnalysisPipeline(
        rawIndex: rawIndex,
        capturedChapterToken: capturedToken,
        capturedAnalysisConfigVersion: capturedVersion,
        capturedPixelStrategy: pixelStrategy,
        capturedConfig: capturedConfig,
        cachedSample: sample,
      ),
    );
  }

  void _startProbe(int rawIndex) {
    final provider = imageProviderBuilder(rawIndex);
    if (provider == null) {
      _failedProbeIndices.add(rawIndex);
      return;
    }

    final capturedToken = _chapterToken;
    final capturedVersion = _analysisConfigVersion;
    final pixelStrategy = _currentPixelStrategy;
    final capturedConfig = _effectiveAnalyzeConfig();
    final needsAnalysisSlot = pixelStrategy != null;
    if (needsAnalysisSlot) {
      _globalInFlightAnalysisCount++;
      _inFlightAnalyses[rawIndex] = capturedVersion;
    }

    final ImageStream stream = provider.resolve(imageConfiguration);
    final probe = _InFlightSizeProbe(
      rawIndex: rawIndex,
      chapterToken: capturedToken,
      analysisConfigVersion: capturedVersion,
      pixelStrategy: pixelStrategy,
      analyzeConfig: capturedConfig,
      holdsAnalysisSlot: needsAnalysisSlot,
      stream: stream,
    );
    _inFlightProbes[rawIndex] = probe;

    void releaseProbeSlotIfHeld() {
      if (probe.holdsAnalysisSlot) {
        probe.holdsAnalysisSlot = false;
        _globalInFlightAnalysisCount =
            math.max(0, _globalInFlightAnalysisCount - 1);
      }
      if (!_disposed &&
          probe.chapterToken == _chapterToken &&
          _inFlightAnalyses[rawIndex] == probe.analysisConfigVersion) {
        _inFlightAnalyses.remove(rawIndex);
      }
    }

    void detachListener() {
      if (probe.listenerAttached) {
        probe.listenerAttached = false;
        probe.stream.removeListener(probe.listener);
      }
    }

    probe.listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        if (probe.completed) {
          info.dispose();
          return;
        }
        probe.completed = true;
        detachListener();
        if (_disposed || probe.chapterToken != _chapterToken) {
          info.dispose();
          releaseProbeSlotIfHeld();
          if (!_disposed && isActive && !_pumping) {
            _pumpProbes();
          }
          return;
        }

        _inFlightProbes.remove(rawIndex);
        _imageSizes[rawIndex] = size;

        final activePixelStrategy = _currentPixelStrategy;
        final canRunPixelAnalysis = isActive &&
            activePixelStrategy != null &&
            probe.analysisConfigVersion == _analysisConfigVersion &&
            _isSizeWideEnough(size) &&
            !_pixelDecisionCache.containsKey((rawIndex, activePixelStrategy));

        if (canRunPixelAnalysis) {
          if (!probe.holdsAnalysisSlot) {
            // Strategy could have changed from fixedRatio while stream was resolving.
            if (_globalInFlightAnalysisCount >= maxConcurrentAnalyses) {
              info.dispose();
              if (!_pendingProbeQueue.contains(rawIndex)) {
                _pendingProbeQueue.insert(0, rawIndex);
              }
              return;
            }
            _globalInFlightAnalysisCount++;
          } else {
            probe.holdsAnalysisSlot = false;
          }
          _inFlightAnalyses[rawIndex] = _analysisConfigVersion;
          unawaited(
            _executeAnalysisPipeline(
              rawIndex: rawIndex,
              capturedChapterToken: _chapterToken,
              capturedAnalysisConfigVersion: _analysisConfigVersion,
              capturedPixelStrategy: activePixelStrategy,
              capturedConfig: _effectiveAnalyzeConfig(),
              imageInfo: info,
            ),
          );
          return;
        }

        // Portrait, Strategy 0/1, disabled layout, or cached decision -> zero GPU readback.
        info.dispose();
        releaseProbeSlotIfHeld();

        if (!isActive || activePixelStrategy != null) {
          if (isActive && probe.analysisConfigVersion != _analysisConfigVersion) {
            if (!_pumping) {
              _rebuildProbeQueue();
              _pumpProbes();
            } else if (_needsWorkForCurrentStrategy(rawIndex) &&
                !_pendingProbeQueue.contains(rawIndex)) {
              _pendingProbeQueue.add(rawIndex);
            }
          } else if (!synchronousCall && !_pumping) {
            _pumpProbes();
          }
          return;
        }

        final prevDecision = _splitDecisions[rawIndex];
        final nextDecision = evaluateSpreadSplitSync(
          width: size.width,
          height: size.height,
          strategy: _strategy,
          aspectRatioThreshold: _aspectRatioThreshold,
          offset: _offset,
        );
        final changed = nextDecision.isSplit
            ? prevDecision != nextDecision
            : prevDecision != null;
        if (nextDecision.isSplit) {
          _splitDecisions[rawIndex] = nextDecision;
        } else {
          _splitDecisions.remove(rawIndex);
        }

        if (synchronousCall) {
          if (changed) {
            _needsDecisionNotify = true;
          }
        } else {
          if (changed) {
            onDecisionsUpdated(_chapterToken, _configRevision);
          }
          _pumpProbes();
        }
      },
      onError: (Object error, StackTrace? stackTrace) {
        if (probe.completed) {
          return;
        }
        probe.completed = true;
        detachListener();
        releaseProbeSlotIfHeld();
        if (_disposed || probe.chapterToken != _chapterToken) {
          if (!_disposed && isActive && !_pumping) {
            _pumpProbes();
          }
          return;
        }
        _inFlightProbes.remove(rawIndex);
        _failedProbeIndices.add(rawIndex);
        if (!_pumping) {
          _pumpProbes();
        }
      },
    );

    probe.listenerAttached = true;
    stream.addListener(probe.listener);
    if (probe.completed) {
      detachListener();
    }
  }

  Future<void> _executeAnalysisPipeline({
    required int rawIndex,
    required int capturedChapterToken,
    required int capturedAnalysisConfigVersion,
    required SpreadPixelStrategy capturedPixelStrategy,
    required SpreadAnalyzeConfig capturedConfig,
    ImageInfo? imageInfo,
    SpreadRgbaSample? cachedSample,
  }) async {
    try {
      SpreadRgbaSample? sample = cachedSample;
      if (sample == null && imageInfo != null) {
        sample = await _rgbaExtractor(imageInfo, maxWidth: 320);
        if (sample == null) {
          if (!_disposed &&
              capturedChapterToken == _chapterToken &&
              capturedAnalysisConfigVersion == _analysisConfigVersion) {
            _failedAnalysisIndices.add(rawIndex);
          }
          return;
        }
        if (_disposed || capturedChapterToken != _chapterToken) {
          return;
        }
        _putRgbaCache(rawIndex, sample);
      }

      if (sample == null) {
        if (!_disposed &&
            capturedChapterToken == _chapterToken &&
            capturedAnalysisConfigVersion == _analysisConfigVersion) {
          _failedAnalysisIndices.add(rawIndex);
        }
        return;
      }

      if (_disposed ||
          capturedChapterToken != _chapterToken ||
          capturedAnalysisConfigVersion != _analysisConfigVersion) {
        return;
      }

      final request = SpreadPixelAnalysisRequest(
        rgba: sample.rgba,
        width: sample.width,
        height: sample.height,
        strategy: capturedPixelStrategy,
        config: capturedConfig,
      );
      final result = await _pixelAnalyzerRunner(request);

      if (_disposed ||
          capturedChapterToken != _chapterToken ||
          capturedAnalysisConfigVersion != _analysisConfigVersion) {
        return;
      }

      final decision = SpreadSplitDecision.fromPixelAnalysis(result);
      _pixelDecisionCache[(rawIndex, capturedPixelStrategy)] = decision;

      if (isActive && _currentPixelStrategy == capturedPixelStrategy) {
        final prevDecision = _splitDecisions[rawIndex];
        final changed = decision.isSplit
            ? prevDecision != decision
            : prevDecision != null;
        if (decision.isSplit) {
          _splitDecisions[rawIndex] = decision;
        } else {
          _splitDecisions.remove(rawIndex);
        }
        if (changed) {
          onDecisionsUpdated(_chapterToken, _configRevision);
        }
      }
    } catch (_) {
      if (!_disposed &&
          capturedChapterToken == _chapterToken &&
          capturedAnalysisConfigVersion == _analysisConfigVersion) {
        _failedAnalysisIndices.add(rawIndex);
        if (isActive &&
            _currentPixelStrategy == capturedPixelStrategy &&
            _splitDecisions.remove(rawIndex) != null) {
          onDecisionsUpdated(_chapterToken, _configRevision);
        }
      }
    } finally {
      _globalInFlightAnalysisCount =
          math.max(0, _globalInFlightAnalysisCount - 1);
      if (capturedChapterToken == _chapterToken &&
          _inFlightAnalyses[rawIndex] == capturedAnalysisConfigVersion) {
        _inFlightAnalyses.remove(rawIndex);
      }
      if (!_disposed && isActive && !_pumping) {
        if (capturedChapterToken == _chapterToken &&
            (capturedAnalysisConfigVersion != _analysisConfigVersion ||
                _currentPixelStrategy != capturedPixelStrategy)) {
          _rebuildProbeQueue();
        }
        _pumpProbes();
      }
    }
  }

  void _cancelAllProbes() {
    if (_inFlightProbes.isEmpty) return;
    final probes = _inFlightProbes.values.toList(growable: false);
    _inFlightProbes.clear();
    for (final probe in probes) {
      probe.completed = true;
      if (probe.holdsAnalysisSlot) {
        probe.holdsAnalysisSlot = false;
        _globalInFlightAnalysisCount =
            math.max(0, _globalInFlightAnalysisCount - 1);
        if (!_disposed &&
            probe.chapterToken == _chapterToken &&
            _inFlightAnalyses[probe.rawIndex] == probe.analysisConfigVersion) {
          _inFlightAnalyses.remove(probe.rawIndex);
        }
      }
      if (probe.listenerAttached) {
        probe.listenerAttached = false;
        probe.stream.removeListener(probe.listener);
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _chapterToken++;
    _cancelAllProbes();
    _pendingProbeQueue.clear();
    _inFlightAnalyses.clear();
    _imageSizes.clear();
    _clearRgbaCache();
    _pixelDecisionCache.clear();
    _splitDecisions.clear();
    _failedProbeIndices.clear();
    _failedAnalysisIndices.clear();
  }
}
