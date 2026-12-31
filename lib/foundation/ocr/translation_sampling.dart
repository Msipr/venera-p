import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';

const String translationSamplingAlgorithmVersion = 'v4';

class TranslationDecodedPage {
  const TranslationDecodedPage({
    required this.width,
    required this.height,
    required this.rgba,
  });
  final int width;
  final int height;
  final Uint8List rgba;
}

typedef TranslationBytesLoader =
    Future<Uint8List> Function({
      required String imageKey,
      required String? sourceKey,
      required String cid,
      required String eid,
    });
typedef RawPageBytesLoader = TranslationBytesLoader;
typedef TranslationRgbaDecoder =
    Future<TranslationDecodedPage?> Function(Uint8List bytes);
typedef RgbaPageDecoder = TranslationRgbaDecoder;
typedef TranslationStyleEstimator =
    Map<String, TranslationRegionStyle> Function({
      required Uint8List rgbaBytes,
      required int imageWidth,
      required int imageHeight,
      required List<TranslationRegion> regions,
    });
typedef PageTranslationStyleEstimator = TranslationStyleEstimator;

class TranslationPageSamplingResult {
  TranslationPageSamplingResult({
    required Map<String, TranslationRegionStyle> styles,
    required Map<String, ExpandLimitResult> expandLimits,
    Map<String, TranslationClusterExpandCandidates> expandLimitCandidates =
        const <String, TranslationClusterExpandCandidates>{},
    required this.imageWidth,
    required this.imageHeight,
  }) : styles = Map<String, TranslationRegionStyle>.unmodifiable(styles),
       expandLimits = Map<String, ExpandLimitResult>.unmodifiable(expandLimits),
       expandLimitCandidates =
           Map<String, TranslationClusterExpandCandidates>.unmodifiable(
             expandLimitCandidates,
           );

  final Map<String, TranslationRegionStyle> styles;

  /// H-only compatibility view retained for existing layout consumers.
  final Map<String, ExpandLimitResult> expandLimits;
  final Map<String, TranslationClusterExpandCandidates> expandLimitCandidates;
  final int imageWidth;
  final int imageHeight;

  bool isExpandedLimit(String clusterId) =>
      expandLimits[clusterId]?.status == ExpandLimitStatus.expanded;
}

class _PageSamplingCacheEntry {
  const _PageSamplingCacheEntry({
    required this.lookupKey,
    required this.result,
  });

  final String lookupKey;
  final TranslationPageSamplingResult result;
}

class _InFlightEntry {
  const _InFlightEntry(this.future, {this.diagKeyBuildUs});
  final Future<TranslationPageSamplingResult?> future;
  final int? diagKeyBuildUs;
}

class TranslationSamplingService {
  TranslationSamplingService({
    TranslationBytesLoader? loader,
    RawPageBytesLoader? bytesLoader,
    TranslationRgbaDecoder? decoder,
    RgbaPageDecoder? rgbaDecoder,
    TranslationStyleEstimator? estimator,
    PageTranslationStyleEstimator? styleEstimator,
    int maxCacheEntries = 24,
    int? maxCacheSize,
  }) : _loader = loader ?? bytesLoader ?? _defaultLoader,
       _decoder = decoder ?? rgbaDecoder ?? _defaultDecoder,
       _estimator = estimator ?? styleEstimator ?? _defaultEstimator,
       _maxCacheEntries = (maxCacheSize ?? maxCacheEntries)
           .clamp(1, 1024)
           .toInt();

  final TranslationBytesLoader _loader;
  final TranslationRgbaDecoder _decoder;
  final TranslationStyleEstimator _estimator;
  final int _maxCacheEntries;
  final LinkedHashMap<String, _PageSamplingCacheEntry> _cache = LinkedHashMap();
  final Map<String, String> _cacheKeyByLookupKey = {};
  final Map<String, _InFlightEntry> _inFlight = {};
  int _generation = 0;

  /// Read-only view of actual cache keys, for diagnostics tests only.
  @visibleForTesting
  List<String> get debugCacheKeys => List<String>.unmodifiable(_cache.keys);

  static Future<Uint8List> _defaultLoader({
    required String imageKey,
    required String? sourceKey,
    required String cid,
    required String eid,
  }) => loadReaderRawPageBytes(
    imageKey: imageKey,
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
  );

  static Future<TranslationDecodedPage?> _defaultDecoder(Uint8List bytes) =>
      _defaultDecodeWithDiag(bytes, null);

  /// Default decode; when [diag] is non-null (diag build, per-task local
  /// object) sub-timings are written into it. No shared static state.
  static Future<TranslationDecodedPage?> _defaultDecodeWithDiag(
    Uint8List bytes,
    _SamplingDiagLocal? diag,
  ) async {
    final diagSw = diag != null ? (Stopwatch()..start()) : null;
    final codec = await ui.instantiateImageCodec(bytes);
    ui.FrameInfo? frame;
    try {
      frame = await codec.getNextFrame();
      if (diag != null) {
        diag.decodeUs = diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (diag != null) {
        diag.pixelExtractUs = diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      if (data == null) return null;
      final rgba = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final copied = Uint8List.fromList(rgba);
      if (diag != null) diag.rgbaCopyUs = diagSw!.elapsedMicroseconds;
      return TranslationDecodedPage(
        width: frame.image.width,
        height: frame.image.height,
        rgba: copied,
      );
    } finally {
      try {
        frame?.image.dispose();
      } finally {
        codec.dispose();
      }
    }
  }

  static Map<String, TranslationRegionStyle> _defaultEstimator({
    required Uint8List rgbaBytes,
    required int imageWidth,
    required int imageHeight,
    required List<TranslationRegion> regions,
  }) => estimatePageTranslationStylesFromRgba(
    rgbaBytes: rgbaBytes,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    regions: regions,
    isImageAlreadyCropped: false,
  );

  void clear() {
    _generation++;
    _cache.clear();
    _cacheKeyByLookupKey.clear();
    _inFlight.clear();
  }

  @visibleForTesting
  int get cacheEntryCount => _cache.length;
  @visibleForTesting
  int get inFlightEntryCount => _inFlight.length;

  Future<Map<String, TranslationRegionStyle>?> sample({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required List<TranslationRegion> regions,
    int? expectedWidth,
    int? expectedHeight,
  }) async {
    final result = await _samplePage(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      rawIndex: rawIndex,
      imageKey: imageKey,
      regions: regions,
      obstacleRegions: regions,
      expectedWidth: expectedWidth,
      expectedHeight: expectedHeight,
      config: const ExpandLimitConfig(),
      includeExpandLimits: false,
      forceHorizontal: false,
    );
    if (result == null || result.styles.isEmpty) return null;
    return result.styles;
  }

  Future<TranslationPageSamplingResult?> samplePageWithExpandLimits({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> obstacleRegions,
    ExpandLimitConfig config = const ExpandLimitConfig(),
    int? expectedWidth,
    int? expectedHeight,
    bool forceHorizontal = false,
  }) => _samplePage(
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    rawIndex: rawIndex,
    imageKey: imageKey,
    regions: regions,
    obstacleRegions: obstacleRegions,
    expectedWidth: expectedWidth,
    expectedHeight: expectedHeight,
    config: config,
    includeExpandLimits: true,
    forceHorizontal: forceHorizontal,
  );

  Future<TranslationPageSamplingResult?> _samplePage({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> obstacleRegions,
    required int? expectedWidth,
    required int? expectedHeight,
    required ExpandLimitConfig config,
    required bool includeExpandLimits,
    required bool forceHorizontal,
  }) {
    final validRegions = List<TranslationRegion>.unmodifiable(
      regions.where((r) => (r.displayText ?? '').trim().isNotEmpty),
    );
    if (validRegions.isEmpty) {
      return Future.value(null);
    }
    final validObstacleRegions = includeExpandLimits
        ? List<TranslationRegion>.unmodifiable(obstacleRegions)
        : validRegions;
    final effectiveWidth = (expectedWidth != null && expectedWidth > 0)
        ? expectedWidth
        : null;
    final effectiveHeight = (expectedHeight != null && expectedHeight > 0)
        ? expectedHeight
        : null;
    final diagKeySw = kVeneraOcrDiag ? (Stopwatch()..start()) : null;
    final requestKey = _buildRequestKey(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      rawIndex: rawIndex,
      imageKey: imageKey,
      requestedWidth: expectedWidth,
      requestedHeight: expectedHeight,
      effectiveWidth: effectiveWidth,
      effectiveHeight: effectiveHeight,
      regions: validRegions,
      obstacleRegions: validObstacleRegions,
      config: config,
      includeExpandLimits: includeExpandLimits,
      forceHorizontal: forceHorizontal,
    );

    final diagRequestKeyUs = diagKeySw?.elapsedMicroseconds;
    final existing = _inFlight[requestKey];
    if (existing != null) {
      if (kVeneraOcrDiag) {
        OcrPerfDiag.recordEvent('sampling', {
          'pageDiagId': ocrDiagPageId(
            rawIndex: rawIndex,
            fingerprintSource: imageKey,
            ocrWidth: expectedWidth,
            ocrHeight: expectedHeight,
          ),
          'inFlightHit': true,
          'cacheHit': false,
        });
      }
      return existing.future;
    }

    final taskGeneration = _generation;
    final completer = Completer<TranslationPageSamplingResult?>();
    final entry = _InFlightEntry(completer.future, diagKeyBuildUs: diagRequestKeyUs);
    _inFlight[requestKey] = entry;
    unawaited(
      _runTask(
        requestKey,
        taskGeneration,
        entry,
        sourceKey,
        cid,
        eid,
        rawIndex,
        imageKey,
        validRegions,
        validObstacleRegions,
        expectedWidth,
        expectedHeight,
        effectiveWidth,
        effectiveHeight,
        config,
        includeExpandLimits,
        forceHorizontal,
      ).then(completer.complete, onError: (_, __) => completer.complete(null)),
    );
    return entry.future;
  }

  Future<Map<String, TranslationRegionStyle>?> sampleStyles({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required List<TranslationRegion> regions,
    int? expectedWidth,
    int? expectedHeight,
  }) => sample(
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    rawIndex: rawIndex,
    imageKey: imageKey,
    regions: regions,
    expectedWidth: expectedWidth,
    expectedHeight: expectedHeight,
  );

  Future<TranslationPageSamplingResult?> _runTask(
    String requestKey,
    int taskGeneration,
    _InFlightEntry entry,
    String? sourceKey,
    String cid,
    String eid,
    int rawIndex,
    String imageKey,
    List<TranslationRegion> regions,
    List<TranslationRegion> obstacleRegions,
    int? requestedWidth,
    int? requestedHeight,
    int? effectiveWidth,
    int? effectiveHeight,
    ExpandLimitConfig config,
    bool includeExpandLimits,
    bool forceHorizontal,
  ) async {
    final diagSw = kVeneraOcrDiag ? (Stopwatch()..start()) : null;
    // Per-task local diag state; never shared between concurrent tasks.
    // requestedWidth/Height here are the expectedWidth/Height passed by
    // _samplePage (same values used for the inFlightHit record), so both
    // sampling records derive an identical pageDiagId.
    final diagLocal = kVeneraOcrDiag ? _SamplingDiagLocal() : null;
    final diagPageId = kVeneraOcrDiag
        ? ocrDiagPageId(
            rawIndex: rawIndex,
            fingerprintSource: imageKey,
            ocrWidth: requestedWidth,
            ocrHeight: requestedHeight,
          )
        : null;
    int? diagLoaderUs;
    int? diagBytes;
    int? diagShaUs;
    var diagCacheHit = false;
    int? diagDecoderTotalUs;
    int? diagEstimatorUs;
    int? diagExpandUs;
    int? diagClusterCount;
    int? diagRgbaBytes;
    var diagKeyBuildUs = entry.diagKeyBuildUs ?? 0;
    try {
      final bytes = await _loader(
        imageKey: imageKey,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
      );
      if (kVeneraOcrDiag) {
        diagLoaderUs = diagSw!.elapsedMicroseconds;
        diagBytes = bytes.length;
        diagSw.reset();
      }
      if (taskGeneration != _generation) return null;
      final contentDigest = sha256.convert(bytes).toString();
      if (kVeneraOcrDiag) {
        diagShaUs = diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      final lookupKey = _buildLookupKey(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndex: rawIndex,
        imageKey: imageKey,
        requestedWidth: requestedWidth,
        requestedHeight: requestedHeight,
        effectiveWidth: effectiveWidth,
        effectiveHeight: effectiveHeight,
        regions: regions,
        obstacleRegions: obstacleRegions,
        contentDigest: contentDigest,
        config: config,
        includeExpandLimits: includeExpandLimits,
        forceHorizontal: forceHorizontal,
      );
      if (kVeneraOcrDiag) {
        diagKeyBuildUs += diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      final cachedKey = _cacheKeyByLookupKey[lookupKey];
      final cached = cachedKey == null ? null : _cache[cachedKey];
      if (cached != null &&
          (effectiveWidth == null ||
              cached.result.imageWidth == effectiveWidth) &&
          (effectiveHeight == null ||
              cached.result.imageHeight == effectiveHeight)) {
        _cache.remove(cachedKey);
        _cache[cachedKey!] = cached;
        diagCacheHit = true;
        return cached.result;
      }
      if (cachedKey != null) _cacheKeyByLookupKey.remove(lookupKey);

      if (kVeneraOcrDiag) diagSw!.reset();
      final decoded = identical(_decoder, _defaultDecoder)
          ? await _defaultDecodeWithDiag(bytes, diagLocal)
          : await _decoder(bytes);
      if (kVeneraOcrDiag) {
        diagDecoderTotalUs = diagSw!.elapsedMicroseconds;
        diagRgbaBytes = decoded?.rgba.length;
        diagSw.reset();
      }
      if (taskGeneration != _generation) return null;
      if (decoded == null ||
          decoded.width <= 0 ||
          decoded.height <= 0 ||
          (effectiveWidth != null && decoded.width != effectiveWidth) ||
          (effectiveHeight != null && decoded.height != effectiveHeight)) {
        return null;
      }
      final styles = _estimator(
        rgbaBytes: decoded.rgba,
        imageWidth: decoded.width,
        imageHeight: decoded.height,
        regions: regions,
      );
      if (kVeneraOcrDiag) {
        diagEstimatorUs = diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      final hasInvalidExpectedDimensions =
          (requestedWidth != null && requestedWidth <= 0) ||
          (requestedHeight != null && requestedHeight <= 0);
      final computedLimits =
          includeExpandLimits && !hasInvalidExpectedDimensions
          ? _computeExpandLimits(
              rgbaBytes: decoded.rgba,
              imageWidth: decoded.width,
              imageHeight: decoded.height,
              regions: obstacleRegions,
              config: config,
              forceHorizontal: forceHorizontal,
              diagPageId: diagPageId,
            )
          : const _ComputedExpandLimits.empty();
      if (kVeneraOcrDiag) {
        diagExpandUs = diagSw!.elapsedMicroseconds;
        diagClusterCount = computedLimits.candidates.length;
        diagSw.reset();
      }
      final expandLimits = computedLimits.horizontal;
      if (styles.isEmpty && expandLimits.isEmpty) return null;

      final result = TranslationPageSamplingResult(
        styles: styles,
        expandLimits: expandLimits,
        expandLimitCandidates: computedLimits.candidates,
        imageWidth: decoded.width,
        imageHeight: decoded.height,
      );
      final cacheKey = _buildCacheKey(
        diagLocal: diagLocal,
        lookupKey: lookupKey,
        imageWidth: decoded.width,
        imageHeight: decoded.height,
        regions: regions,
        obstacleRegions: obstacleRegions,
        requestedWidth: requestedWidth,
        requestedHeight: requestedHeight,
        contentDigest: contentDigest,
        config: config,
        includeExpandLimits: includeExpandLimits,
        forceHorizontal: forceHorizontal,
      );
      if (kVeneraOcrDiag) {
        diagKeyBuildUs += diagSw!.elapsedMicroseconds;
        diagSw.reset();
      }
      if (taskGeneration == _generation) {
        _cache[cacheKey] = _PageSamplingCacheEntry(
          lookupKey: lookupKey,
          result: result,
        );
        _cacheKeyByLookupKey[lookupKey] = cacheKey;
        while (_cache.length > _maxCacheEntries) {
          final oldestKey = _cache.keys.first;
          final oldest = _cache.remove(oldestKey)!;
          if (_cacheKeyByLookupKey[oldest.lookupKey] == oldestKey) {
            _cacheKeyByLookupKey.remove(oldest.lookupKey);
          }
        }
      }
      return result;
    } catch (_) {
      return null;
    } finally {
      if (kVeneraOcrDiag) {
        final isDefaultDecoder = identical(_decoder, _defaultDecoder);
        OcrPerfDiag.recordEvent('sampling', {
          'pageDiagId': diagPageId,
          'loaderUs': diagLoaderUs,
          'bytes': diagBytes,
          'shaUs': diagShaUs,
          'cacheHit': diagCacheHit,
          'inFlightHit': false,
          'decodeUs': isDefaultDecoder ? diagLocal?.decodeUs : 'na',
          'pixelExtractUs': isDefaultDecoder ? diagLocal?.pixelExtractUs : 'na',
          'rgbaCopyUs': isDefaultDecoder ? diagLocal?.rgbaCopyUs : 'na',
          'decoderTotalUs': diagDecoderTotalUs,
          'rgbaBytes': diagRgbaBytes,
          'estimatorUs': diagEstimatorUs,
          'expandUs': diagExpandUs,
          'clusterCount': diagClusterCount,
          'keyBuildUs': diagKeyBuildUs,
          'keyClusterCount': diagLocal?.keyClusterCount,
        });
      }
      if (identical(_inFlight[requestKey], entry)) _inFlight.remove(requestKey);
    }
  }

  _ComputedExpandLimits _computeExpandLimits({
    required Uint8List rgbaBytes,
    required int imageWidth,
    required int imageHeight,
    required List<TranslationRegion> regions,
    required ExpandLimitConfig config,
    required bool forceHorizontal,
    String? diagPageId,
  }) {
    final pixels = PixelBuffer(
      width: imageWidth,
      height: imageHeight,
      rawRgba: rgbaBytes,
    );
    if (!pixels.isValid) return const _ComputedExpandLimits.empty();

    final clusters = clusterTranslationRegionsForPage(
      regions,
      pageAspectRatio: imageWidth / imageHeight,
      forceHorizontal: forceHorizontal,
    )..sort((a, b) => a.clusterId.compareTo(b.clusterId));
    final clusterRects = <String, ui.Rect>{
      for (final cluster in clusters)
        cluster.clusterId: ui.Rect.fromLTRB(
          cluster.mergedBounds.left,
          cluster.mergedBounds.top,
          cluster.mergedBounds.right,
          cluster.mergedBounds.bottom,
        ),
    };
    final results = <String, ExpandLimitResult>{};
    final candidates = <String, TranslationClusterExpandCandidates>{};
    for (final cluster in clusters) {
      final bounds = clusterRects[cluster.clusterId]!;
      final otherBounds = <ui.Rect>[
        for (final other in clusters)
          if (other.clusterId != cluster.clusterId)
            clusterRects[other.clusterId]!,
      ];
      final clusterCandidates = computeExpandLimitCandidates(
        pixels: pixels,
        clusterBoundsNorm: bounds,
        otherOcrBoundsNorm: otherBounds,
        config: config,
        diagPageId: diagPageId,
      );
      candidates[cluster.clusterId] = clusterCandidates;
      results[cluster.clusterId] = clusterCandidates.horizontal
          .toLegacyResult();
    }
    return _ComputedExpandLimits(horizontal: results, candidates: candidates);
  }

  String _buildRequestKey({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required int? requestedWidth,
    required int? requestedHeight,
    required int? effectiveWidth,
    required int? effectiveHeight,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> obstacleRegions,
    required ExpandLimitConfig config,
    required bool includeExpandLimits,
    required bool forceHorizontal,
  }) {
    return jsonEncode({
      'v': translationSamplingAlgorithmVersion,
      'sourceKey': sourceKey,
      'cid': cid,
      'eid': eid,
      'rawIndex': rawIndex,
      'imageKey': imageKey,
      'expectedWidth': requestedWidth,
      'expectedHeight': requestedHeight,
      'width': effectiveWidth,
      'height': effectiveHeight,
      'regions': _regionGeometry(regions),
      'obstacleRegions': _regionGeometry(obstacleRegions),
      'expandLimitConfig': _expandLimitConfigValues(config),
      'includeExpandLimits': includeExpandLimits,
      'forceHorizontal': forceHorizontal,
    });
  }

  String _buildLookupKey({
    required String? sourceKey,
    required String cid,
    required String eid,
    required int rawIndex,
    required String imageKey,
    required int? requestedWidth,
    required int? requestedHeight,
    required int? effectiveWidth,
    required int? effectiveHeight,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> obstacleRegions,
    required String contentDigest,
    required ExpandLimitConfig config,
    required bool includeExpandLimits,
    required bool forceHorizontal,
  }) => jsonEncode({
    'v': translationSamplingAlgorithmVersion,
    'sourceKey': sourceKey,
    'cid': cid,
    'eid': eid,
    'rawIndex': rawIndex,
    'imageKey': imageKey,
    'expectedWidth': requestedWidth,
    'expectedHeight': requestedHeight,
    'width': effectiveWidth,
    'height': effectiveHeight,
    'contentDigest': contentDigest,
    'regions': _regionGeometry(regions),
    'obstacleRegions': _regionGeometry(obstacleRegions),
    'expandLimitConfig': _expandLimitConfigValues(config),
    'includeExpandLimits': includeExpandLimits,
    'forceHorizontal': forceHorizontal,
  });

  String _buildCacheKey({
    required String lookupKey,
    required int imageWidth,
    required int imageHeight,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> obstacleRegions,
    required int? requestedWidth,
    required int? requestedHeight,
    required String contentDigest,
    required ExpandLimitConfig config,
    required bool includeExpandLimits,
    required bool forceHorizontal,
    _SamplingDiagLocal? diagLocal,
  }) {
    final clusters = clusterTranslationRegionsForPage(
      obstacleRegions,
      pageAspectRatio: imageWidth / imageHeight,
      forceHorizontal: forceHorizontal,
    )..sort((a, b) => a.clusterId.compareTo(b.clusterId));
    if (diagLocal != null) diagLocal.keyClusterCount = clusters.length;
    final boundsByCluster = <String, Map<String, double>>{
      for (final cluster in clusters)
        cluster.clusterId: _boundsGeometry(cluster.mergedBounds),
    };
    return jsonEncode({
      'v': translationSamplingAlgorithmVersion,
      'lookupKey': lookupKey,
      'contentDigest': contentDigest,
      'imageWidth': imageWidth,
      'imageHeight': imageHeight,
      'expectedWidth': requestedWidth,
      'expectedHeight': requestedHeight,
      'styleRegions': _regionGeometry(regions),
      'obstacleRegions': _regionGeometry(obstacleRegions),
      'expandLimitConfig': _expandLimitConfigValues(config),
      'includeExpandLimits': includeExpandLimits,
      'forceHorizontal': forceHorizontal,
      'clusters': [
        for (final cluster in clusters)
          {
            'clusterId': cluster.clusterId,
            'bounds': boundsByCluster[cluster.clusterId],
            'otherOcrBounds': [
              for (final other in clusters)
                if (other.clusterId != cluster.clusterId)
                  {
                    'clusterId': other.clusterId,
                    'bounds': boundsByCluster[other.clusterId],
                  },
            ],
          },
      ],
    });
  }

  List<Map<String, Object?>> _regionGeometry(List<TranslationRegion> regions) {
    final sorted = regions.toList()
      ..sort((a, b) {
        final idOrder = a.regionId.compareTo(b.regionId);
        if (idOrder != 0) return idOrder;
        final aBounds = _boundsGeometry(a.bounds);
        final bBounds = _boundsGeometry(b.bounds);
        return jsonEncode(aBounds).compareTo(jsonEncode(bBounds));
      });
    return [
      for (final region in sorted)
        {'regionId': region.regionId, 'bounds': _boundsGeometry(region.bounds)},
    ];
  }

  Map<String, double> _boundsGeometry(OcrBounds bounds) => {
    'left': bounds.left,
    'top': bounds.top,
    'right': bounds.right,
    'bottom': bounds.bottom,
  };

  Map<String, Object> _expandLimitConfigValues(ExpandLimitConfig config) => {
    'maxExpandRatio': config.maxExpandRatio,
    'minBackgroundShare': config.minBackgroundShare,
    'stripInkTolerance': config.stripInkTolerance,
    'bgTolerance': config.bgTolerance,
    'maxAreaRatio': config.maxAreaRatio,
    'safetyInsetPx': config.safetyInsetPx,
    'maxNewAreaNonBgRatio': config.maxNewAreaNonBgRatio,
    'maxGridSide': config.maxGridSide,
    'backgroundHistogramBinWidth': config.backgroundHistogramBinWidth,
    'backgroundStabilityTolerance': config.backgroundStabilityTolerance,
    'minBrightBackgroundShare': config.minBrightBackgroundShare,
    'minBackgroundModePurity': config.minBackgroundModePurity,
    'minBrightBackgroundSurroundingShare':
        config.minBrightBackgroundSurroundingShare,
    'minBrightBackgroundPatchShare': config.minBrightBackgroundPatchShare,
    'brightBackgroundPatchPurity': config.brightBackgroundPatchPurity,
    'darkTextPatchShare': config.darkTextPatchShare,
    'brightBackgroundPatchSide': config.brightBackgroundPatchSide,
    'brightBackgroundMinGray': config.brightBackgroundMinGray,
    'darkTextMaxGray': config.darkTextMaxGray,
    'hardObstacleContrast': config.hardObstacleContrast,
    'hardObstacleStripShare': config.hardObstacleStripShare,
    'otherOcrSafetyMarginPx': config.otherOcrSafetyMarginPx,
    'horizontalSeedPolicy': config.horizontalSeedPolicy.name,
    'verticalSeedPolicy': config.verticalSeedPolicy.name,
    'verticalSeedWidthRatios': config.verticalSeedWidthRatios
        .map((ratio) => ratio.toStringAsPrecision(17))
        .toList(growable: false),
    'minVerticalSeedWidthImageRatio': config.minVerticalSeedWidthImageRatio
        .toStringAsPrecision(17),
    'minVerticalSeedWidthFallbackPx': config.minVerticalSeedWidthFallbackPx,
    'enableVerticalCorridorBackgroundFallback':
        config.enableVerticalCorridorBackgroundFallback,
  };
}

class _ComputedExpandLimits {
  const _ComputedExpandLimits({
    required this.horizontal,
    required this.candidates,
  });

  const _ComputedExpandLimits.empty()
    : horizontal = const <String, ExpandLimitResult>{},
      candidates = const <String, TranslationClusterExpandCandidates>{};

  final Map<String, ExpandLimitResult> horizontal;
  final Map<String, TranslationClusterExpandCandidates> candidates;
}

final TranslationSamplingService translationSamplingService =
    TranslationSamplingService();
final TranslationSamplingService sharedTranslationSamplingService =
    translationSamplingService;

/// Per-sampling-task diagnostic values. Created only in diag builds and
/// owned by a single _runTask invocation, so concurrent tasks never
/// overwrite each other's decode sub-timings or key cluster count.
class _SamplingDiagLocal {
  int? decodeUs;
  int? pixelExtractUs;
  int? rgbaCopyUs;
  int? keyClusterCount;
}
