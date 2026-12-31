import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:venera/foundation/app.dart';

import 'image_codec.dart';
import 'logical_page.dart';
import 'pixel_kernel.dart';
import 'processed_image_cache.dart';
import 'processing_recipe.dart';

/// Delegate interface implemented by LAN collaboration client in Phase 3.
///
/// The core engine depends only on this abstract interface and remains completely
/// functional without networking.
abstract interface class RemotePageProcessor {
  bool get isAvailable;

  /// Requests remote processing for [page] with [recipe].
  /// Implementations may supply [rawBytes] if the server does not hold the file.
  Future<LogicalPageResult> processRemote({
    required LogicalPageRef page,
    required ImageProcessingRecipe recipe,
    required Future<Uint8List> Function() loadRawBytes,
    required LogicalPagePriority priority,
    required int epoch,
    ProcessingCancelToken? cancelToken,
  });
}

/// Platform- and UI-independent generic image processing engine.
class ImageProcessingEngine {
  ImageProcessingEngine({
    ProcessedImageCache? cache,
    ImageCodecAdapter? codec,
    this.remoteProcessor,
    ImageProcessingStageRegistry? stageRegistry,
    AlgorithmCostTier? localCapabilityTier,
    this.remoteCapabilityTier,
    bool? isDesktopOverride,
  }) : _explicitCache = cache,
       _codec = codec ?? const FlutterImageCodecAdapter(),
       stageRegistry = stageRegistry ?? ImageProcessingStageRegistry(),
       _explicitLocalCapabilityTier = localCapabilityTier,
       _isDesktopOverride = isDesktopOverride;

  static ImageProcessingEngine? _instance;
  static ImageProcessingEngine get instance =>
      _instance ??= ImageProcessingEngine();

  final ProcessedImageCache? _explicitCache;
  ProcessedImageCache? _defaultCache;
  final ImageCodecAdapter _codec;
  final ImageProcessingStageRegistry stageRegistry;
  RemotePageProcessor? remoteProcessor;
  final AlgorithmCostTier? _explicitLocalCapabilityTier;
  AlgorithmCostTier? remoteCapabilityTier;
  final bool? _isDesktopOverride;
  int? _lastProcessingElapsedMs;

  /// Actual duration of the most recent non-cached processing execution, or
  /// `null` if no processing has run yet.
  int? get lastProcessingElapsedMs => _lastProcessingElapsedMs;

  @visibleForTesting
  void clearLastProcessingElapsedMsForTesting() {
    _lastProcessingElapsedMs = null;
  }

  /// Resolves the local execution capability tier, clamping `Heavy` to `Fine`.
  AlgorithmCostTier resolveLocalCapabilityTier({AlgorithmCostTier? override}) {
    final raw =
        override ??
        _explicitLocalCapabilityTier ??
        defaultCapabilityTierForPlatform(
          isDesktop: _isDesktopOverride ?? App.isDesktop,
        );
    return raw == AlgorithmCostTier.heavy ? AlgorithmCostTier.fine : raw;
  }

  ProcessedImageCache get cache {
    if (_explicitCache != null) return _explicitCache;
    return _defaultCache ??= ProcessedImageCache(
      diskCacheDirPath: App.isInitialized && App.cachePath.isNotEmpty
          ? '${App.cachePath}/processed_pages'
          : null,
    );
  }

  /// Processes a decoded RGBA buffer in a background isolate.
  ///
  /// Ideal for fast live desktop preview when sliders move on a pre-decoded page.
  Future<ImageRgbaData> processRgbaPreview({
    required ImageRgbaData sourceRgba,
    required ImageProcessingRecipe recipe,
    NormalizedCropRect? cropRect,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) async {
    final sw = Stopwatch()..start();
    final req = PixelKernelRequest(
      rgba: sourceRgba.rgba,
      width: sourceRgba.width,
      height: sourceRgba.height,
      recipe: recipe,
      cropRect: cropRect,
      targetWidth: targetWidth,
      targetBox: targetBox,
    );
    final res = await Isolate.run(() => processRgbaSync(req));
    sw.stop();
    if (recipe.enabled && recipe.hasPixelChanges) {
      _lastProcessingElapsedMs = sw.elapsedMilliseconds;
    }
    return res;
  }

  /// Decodes raw encoded bytes via [ImageCodecAdapter] into RGBA8888.
  Future<ImageRgbaData> decodeRawBytes(Uint8List rawBytes) =>
      _codec.decodeToRgba(rawBytes);

  /// Encodes processed RGBA8888 back to PNG bytes.
  Future<Uint8List> encodeRgbaToPng(ImageRgbaData data) =>
      _codec.encodeRgbaToPng(data);

  /// Processes raw encoded bytes locally without touching disk raw caches.
  /// Reused by Desktop Preview, E-Ink offline mode, and the Desktop LAN Server.
  Future<LogicalPageResult> processRawBytesLocal({
    required LogicalPageRef page,
    required Uint8List rawBytes,
    required ImageProcessingRecipe recipe,
    ProcessingCancelToken? cancelToken,
    bool writeCache = true,
    int? targetWidth,
    DisplayTargetBox? targetBox,
    AlgorithmCostTier? localCapabilityTier,
    EffectiveRecipeResolution? preResolved,
  }) async {
    final sw = Stopwatch()..start();
    final resolution =
        preResolved ??
        resolveEffectiveRecipe(
          recipe,
          resolveLocalCapabilityTier(override: localCapabilityTier),
          recipe.qualityTier,
          recipe.allowExceedCapability,
          isLocalExecution: true,
        );
    final normalized = resolution.effectiveRecipe;
    final effectiveBox = normalizeEffectiveTargetBox(
      targetBox ?? page.targetBox,
      normalized,
    );
    final effectiveWidth = effectiveBox != null
        ? null
        : normalizeEffectiveTargetWidth(
            targetWidth ?? page.targetWidth,
            normalized,
          );
    final cacheKey = ProcessedImageCache.buildKey(
      page: page,
      recipeKey: resolution.pixelRecipeHash,
      targetWidth: effectiveWidth,
      targetBox: effectiveBox,
    );

    if (writeCache) {
      final cached = await cache.get(cacheKey);
      if (cancelToken?.isCancelled == true) {
        throw const ProcessingCancelledException();
      }
      if (cached != null) {
        sw.stop();
        return LogicalPageResult(
          bytes: cached.bytes,
          width: cached.width,
          height: cached.height,
          appliedRecipeKey: resolution.pixelRecipeHash,
          isCropped: cached.isCropped,
          fromCache: true,
          tierClamped: resolution.isTierClamped,
          isDitheredOutput:
              normalized.enabled &&
              resolution.actualAlgorithm != DitherAlgorithm.none,
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
    }

    if (!normalized.enabled && (page.cropRect == null || page.cropRect!.isFullImage)) {
      sw.stop();
      return LogicalPageResult(
        bytes: rawBytes,
        width: 0,
        height: 0,
        appliedRecipeKey: resolution.pixelRecipeHash,
        isCropped: false,
        tierClamped: resolution.isTierClamped,
        isDitheredOutput: false,
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    final decoded = await _codec.decodeToRgba(rawBytes);
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    final req = PixelKernelRequest(
      rgba: decoded.rgba,
      width: decoded.width,
      height: decoded.height,
      recipe: normalized,
      cropRect: page.cropRect,
      targetWidth: effectiveWidth,
      targetBox: effectiveBox,
    );
    final processedRgba = await Isolate.run(() => processRgbaSync(req));
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    final encodedPng = await _codec.encodeRgbaToPng(processedRgba);
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    final isCropped = page.cropRect != null && !page.cropRect!.isFullImage;
    if (writeCache) {
      await cache.put(
        cacheKey,
        CachedProcessedPage(
          bytes: encodedPng,
          width: processedRgba.width,
          height: processedRgba.height,
          isCropped: isCropped,
          recipeKey: resolution.pixelRecipeHash,
        ),
      );
    }

    sw.stop();
    if (normalized.enabled && normalized.hasPixelChanges) {
      _lastProcessingElapsedMs = sw.elapsedMilliseconds;
    }
    return LogicalPageResult(
      bytes: encodedPng,
      width: processedRgba.width,
      height: processedRgba.height,
      appliedRecipeKey: resolution.pixelRecipeHash,
      isCropped: isCropped,
      tierClamped: resolution.isTierClamped,
      isDitheredOutput:
          normalized.enabled &&
          resolution.actualAlgorithm != DitherAlgorithm.none,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  /// Main entry point for resolving a logical page in Reader, Preload, or Preview.
  ///
  /// Guarantees:
  /// - Never modifies raw original bytes or raw disk caches.
  /// - Never swallows [ProcessingCancelledException].
  /// - On remote failure/timeout/disconnect, automatically falls back to local
  ///   processing (or raw original bytes if local processing fails) without
  ///   polluting the desired high-tier cache entry.
  Future<LogicalPageResult> processLogicalPage({
    required LogicalPageRef page,
    required ImageProcessingRecipe recipe,
    required Future<Uint8List> Function() loadRawBytes,
    ProcessingExecutionMode mode = ProcessingExecutionMode.localOnly,
    LogicalPagePriority priority = LogicalPagePriority.currentPage,
    int epoch = 0,
    ProcessingCancelToken? cancelToken,
    AlgorithmCostTier? localCapabilityTier,
    AlgorithmCostTier? remoteCapabilityTier,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) async {
    final sw = Stopwatch()..start();
    final localCap = resolveLocalCapabilityTier(override: localCapabilityTier);
    final rawTargetBox = targetBox ?? page.targetBox;
    // Target-box requests are restricted to local execution because the LAN
    // collaboration protocol does not yet negotiate or validate targetBox.
    final hasActiveTargetBox =
        recipe.enabled &&
        recipe.ditherAlgorithm != DitherAlgorithm.none &&
        rawTargetBox != null &&
        rawTargetBox.isValid;
    final useRemoteTarget =
        mode != ProcessingExecutionMode.localOnly && !hasActiveTargetBox;
    final dual = resolveDualEffectiveRecipes(
      baseRecipe: recipe,
      localCapability: localCap,
      targetCapability: remoteCapabilityTier ?? this.remoteCapabilityTier,
      useRemoteTarget: useRemoteTarget,
    );
    final desired = dual.desired;
    final localFallback = dual.localFallback;
    final hasDistinctFallback = dual.hasDistinctFallback;

    final rawTargetWidth = targetWidth ?? page.targetWidth;
    final desiredBox = normalizeEffectiveTargetBox(
      rawTargetBox,
      desired.effectiveRecipe,
    );
    final fallbackBox = normalizeEffectiveTargetBox(
      rawTargetBox,
      localFallback.effectiveRecipe,
    );
    final desiredWidth = desiredBox != null
        ? null
        : normalizeEffectiveTargetWidth(
            rawTargetWidth,
            desired.effectiveRecipe,
          );
    final fallbackWidth = fallbackBox != null
        ? null
        : normalizeEffectiveTargetWidth(
            rawTargetWidth,
            localFallback.effectiveRecipe,
          );

    final desiredCacheKey = ProcessedImageCache.buildKey(
      page: page,
      recipeKey: desired.pixelRecipeHash,
      targetWidth: desiredWidth,
      targetBox: desiredBox,
    );
    final fallbackCacheKey = ProcessedImageCache.buildKey(
      page: page,
      recipeKey: localFallback.pixelRecipeHash,
      targetWidth: fallbackWidth,
      targetBox: fallbackBox,
    );

    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    // 1. Check desired processed cache entry first.
    final cachedDesired = await cache.get(desiredCacheKey);
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }
    if (cachedDesired != null) {
      sw.stop();
      return LogicalPageResult(
        bytes: cachedDesired.bytes,
        width: cachedDesired.width,
        height: cachedDesired.height,
        appliedRecipeKey: desired.pixelRecipeHash,
        isCropped: cachedDesired.isCropped,
        fromCache: true,
        tierClamped: desired.isTierClamped,
        remoteFallbackDegraded: false,
        isDitheredOutput:
            desired.effectiveRecipe.enabled &&
            desired.actualAlgorithm != DitherAlgorithm.none,
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    // 2. If recipe is disabled, passthrough raw image directly without re-encoding.
    if (!desired.effectiveRecipe.enabled) {
      final raw = await loadRawBytes();
      if (cancelToken?.isCancelled == true) {
        throw const ProcessingCancelledException();
      }
      sw.stop();
      return LogicalPageResult(
        bytes: raw,
        width: 0,
        height: 0,
        appliedRecipeKey: desired.pixelRecipeHash,
        isCropped: false,
        tierClamped: desired.isTierClamped,
        remoteFallbackDegraded: false,
        isDitheredOutput: false,
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    // 3. Try remote collaborative processing when configured & available.
    String? remoteFailure;
    final shouldTryRemote =
        useRemoteTarget &&
        remoteProcessor != null &&
        remoteProcessor!.isAvailable;
    if (shouldTryRemote) {
      try {
        final remoteRes = await remoteProcessor!.processRemote(
          page: page,
          recipe: desired.effectiveRecipe,
          loadRawBytes: loadRawBytes,
          priority: priority,
          epoch: epoch,
          cancelToken: cancelToken,
        );
        if (cancelToken?.isCancelled == true) {
          throw const ProcessingCancelledException();
        }
        await cache.put(
          desiredCacheKey,
          CachedProcessedPage(
            bytes: remoteRes.bytes,
            width: remoteRes.width,
            height: remoteRes.height,
            isCropped: remoteRes.isCropped,
            recipeKey: desired.pixelRecipeHash,
          ),
        );
        sw.stop();
        _lastProcessingElapsedMs = remoteRes.elapsedMs > 0
            ? remoteRes.elapsedMs
            : sw.elapsedMilliseconds;
        return LogicalPageResult(
          bytes: remoteRes.bytes,
          width: remoteRes.width,
          height: remoteRes.height,
          appliedRecipeKey: desired.pixelRecipeHash,
          isCropped: remoteRes.isCropped,
          fromCache: remoteRes.fromCache,
          fromRemote: true,
          fallbackUsed: remoteRes.fallbackUsed,
          tierClamped: desired.isTierClamped,
          remoteFallbackDegraded: false,
          isDitheredOutput: !remoteRes.fallbackUsed
              ? (desired.effectiveRecipe.enabled &&
                    desired.actualAlgorithm != DitherAlgorithm.none)
              : remoteRes.isEffectiveDitheredOutput,
          fallbackReason: remoteRes.fallbackReason,
          elapsedMs: remoteRes.elapsedMs > 0
              ? remoteRes.elapsedMs
              : sw.elapsedMilliseconds,
        );
      } on ProcessingCancelledException {
        rethrow;
      } catch (e) {
        remoteFailure = e.toString();
      }
    }

    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    // 4. Lookup fallback cache key before local recomputation when in remote
    //    fallback/cooldown path. Degraded outputs must never overwrite desired key.
    final isRemoteFallbackPath =
        useRemoteTarget && (!shouldTryRemote || remoteFailure != null);
    if (isRemoteFallbackPath && fallbackCacheKey != desiredCacheKey) {
      final cachedFallback = await cache.get(fallbackCacheKey);
      if (cancelToken?.isCancelled == true) {
        throw const ProcessingCancelledException();
      }
      if (cachedFallback != null) {
        sw.stop();
        return LogicalPageResult(
          bytes: cachedFallback.bytes,
          width: cachedFallback.width,
          height: cachedFallback.height,
          appliedRecipeKey: localFallback.pixelRecipeHash,
          isCropped: cachedFallback.isCropped,
          fromCache: true,
          fromRemote: false,
          fallbackUsed: true,
          tierClamped: localFallback.isTierClamped,
          remoteFallbackDegraded: hasDistinctFallback,
          isDitheredOutput:
              localFallback.effectiveRecipe.enabled &&
              localFallback.actualAlgorithm != DitherAlgorithm.none,
          fallbackReason: remoteFailure != null
              ? 'remote_failed: $remoteFailure'
              : 'remote_unavailable',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
    }

    // 5. Local processing (or fallback from remote unavailability/failure).
    final raw = await loadRawBytes();
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }
    try {
      final localRes = await processRawBytesLocal(
        page: page,
        rawBytes: raw,
        recipe: localFallback.effectiveRecipe,
        targetWidth: fallbackWidth,
        targetBox: fallbackBox,
        localCapabilityTier: localCap,
        preResolved: localFallback,
        cancelToken: cancelToken,
        writeCache: true,
      );
      if (isRemoteFallbackPath) {
        return LogicalPageResult(
          bytes: localRes.bytes,
          width: localRes.width,
          height: localRes.height,
          appliedRecipeKey: localFallback.pixelRecipeHash,
          isCropped: localRes.isCropped,
          fromCache: localRes.fromCache,
          fromRemote: false,
          fallbackUsed: true,
          tierClamped: localFallback.isTierClamped,
          remoteFallbackDegraded: hasDistinctFallback,
          isDitheredOutput: localRes.isDitheredOutput,
          fallbackReason: remoteFailure != null
              ? 'remote_failed: $remoteFailure'
              : 'remote_unavailable',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
      return localRes;
    } on ProcessingCancelledException {
      rethrow;
    } catch (localErr) {
      sw.stop();
      return LogicalPageResult(
        bytes: raw,
        width: 0,
        height: 0,
        appliedRecipeKey: localFallback.pixelRecipeHash,
        isCropped: false,
        fallbackUsed: true,
        tierClamped: localFallback.isTierClamped,
        remoteFallbackDegraded: isRemoteFallbackPath && hasDistinctFallback,
        isDitheredOutput: false,
        fallbackReason: remoteFailure != null
            ? 'remote_and_local_failed: $remoteFailure | $localErr'
            : 'local_failed: $localErr',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
  }
}
