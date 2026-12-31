import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';
import 'package:venera/foundation/image_processing/target_width.dart';

ImageRgbaData _makeSplitTestRgba(int width, int height) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final isRightHalf = x >= width ~/ 2;
      final base = isRightHalf ? 200 : 60;
      final grad = (y * 40) ~/ height;
      final v = (base + grad).clamp(0, 255);
      rgba[p] = v;
      rgba[p + 1] = v;
      rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

class _SwitchableMockRemoteProcessor implements RemotePageProcessor {
  _SwitchableMockRemoteProcessor({required this.remoteBytes});

  bool available = false;
  bool failWhenAvailable = false;
  int callCount = 0;
  ImageProcessingRecipe? lastRecipe;
  final Uint8List remoteBytes;

  @override
  bool get isAvailable => available;

  @override
  Future<LogicalPageResult> processRemote({
    required LogicalPageRef page,
    required ImageProcessingRecipe recipe,
    required Future<Uint8List> Function() loadRawBytes,
    required LogicalPagePriority priority,
    required int epoch,
    ProcessingCancelToken? cancelToken,
  }) async {
    callCount++;
    lastRecipe = recipe;
    if (failWhenAvailable) {
      throw StateError('Simulated remote error');
    }
    return LogicalPageResult(
      bytes: remoteBytes,
      width: 24,
      height: 24,
      appliedRecipeKey: recipe.cacheKey,
      isCropped: page.cropRect != null && !page.cropRect!.isFullImage,
      fromRemote: true,
      elapsedMs: 17,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 1B-1 Tier model & downgrade resolution', () {
    test('default platform capability tier and injectable appdata setting', () {
      expect(
        defaultCapabilityTierForPlatform(isDesktop: true),
        AlgorithmCostTier.fine,
      );
      expect(
        defaultCapabilityTierForPlatform(isDesktop: false),
        AlgorithmCostTier.balanced,
      );

      final prev = appdata.settings['processingCapabilityTier'];
      addTearDown(() {
        appdata.settings.setRawForTesting('processingCapabilityTier', prev);
      });

      appdata.settings.setProcessingCapabilityTier(null);
      expect(
        appdata.settings.getProcessingCapabilityTier(isDesktopOverride: true),
        AlgorithmCostTier.fine,
      );
      expect(
        appdata.settings.getProcessingCapabilityTier(isDesktopOverride: false),
        AlgorithmCostTier.balanced,
      );

      appdata.settings.setProcessingCapabilityTier(AlgorithmCostTier.light);
      expect(
        appdata.settings.getProcessingCapabilityTier(isDesktopOverride: true),
        AlgorithmCostTier.light,
      );
      // Heavy cannot be stored as local device capability.
      appdata.settings.setProcessingCapabilityTier(AlgorithmCostTier.heavy);
      expect(
        appdata.settings.getProcessingCapabilityTier(isDesktopOverride: true),
        AlgorithmCostTier.fine,
      );
    });

    test('default presets keep Floyd-Steinberg unchanged on desktop and mobile', () {
      for (final preset in <ImageProcessingRecipe>[
        ImageProcessingRecipe.presetEinkCrispBw,
        ImageProcessingRecipe.presetEinkGray16,
      ]) {
        expect(preset.qualityTier, AlgorithmCostTier.balanced);
        expect(preset.allowExceedCapability, isFalse);
        for (final isDesktop in <bool>[true, false]) {
          final res = resolveEffectiveRecipe(
            preset,
            defaultCapabilityTierForPlatform(isDesktop: isDesktop),
            preset.qualityTier,
            preset.allowExceedCapability,
          );
          expect(res.actualAlgorithm, DitherAlgorithm.floydSteinberg);
          expect(res.isTierClamped, isFalse);
          expect(res.pixelRecipeHash, equals(preset.cacheKey));
        }
      }

      // Old JSON without tier fields loads safe defaults and shares cacheKey.
      final legacy = ImageProcessingRecipe.fromJson({
        'enabled': true,
        'grayscale': true,
        'ditherAlgorithm': 'floyd_steinberg',
        'ditherLevels': 2,
      });
      const currentDefault = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.floydSteinberg,
        ditherLevels: 2,
      );
      expect(legacy.qualityTier, AlgorithmCostTier.balanced);
      expect(legacy.allowExceedCapability, isFalse);
      expect(legacy.cacheKey, equals(currentDefault.cacheKey));
    });

    test('exhaustive iterative downgrade guarantees output fits effective tier', () {
      for (final tier in <AlgorithmCostTier>[
        AlgorithmCostTier.light,
        AlgorithmCostTier.balanced,
        AlgorithmCostTier.fine,
      ]) {
        for (final algo in DitherAlgorithm.values) {
          final recipe = ImageProcessingRecipe(
            enabled: true,
            ditherAlgorithm: algo,
            qualityTier: tier,
            allowExceedCapability: true,
          );
          final resolved = resolveEffectiveRecipe(
            recipe,
            tier,
            tier,
            true,
          );
          expect(
            resolved.actualAlgorithm.costTier.rank,
            lessThanOrEqualTo(tier.rank),
            reason: '$algo under $tier resolved to ${resolved.actualAlgorithm}',
          );
          expect(resolved.isTierClamped, equals(resolved.actualAlgorithm != algo));
        }
      }

      // Light + Jarvis -> Fine -> Floyd-Steinberg -> Bayer 8x8.
      final jarvisOnLight = resolveEffectiveRecipe(
        const ImageProcessingRecipe(
          enabled: true,
          ditherAlgorithm: DitherAlgorithm.jarvis,
        ),
        AlgorithmCostTier.light,
        AlgorithmCostTier.fine,
        false,
      );
      expect(jarvisOnLight.effectiveTier, AlgorithmCostTier.light);
      expect(jarvisOnLight.actualAlgorithm, DitherAlgorithm.bayer8x8);
      expect(jarvisOnLight.isTierClamped, isTrue);

      // Balanced algorithms -> Bayer 8x8 on Light.
      for (final balancedAlgo in <DitherAlgorithm>[
        DitherAlgorithm.blueNoise64x64,
        DitherAlgorithm.atkinson,
        DitherAlgorithm.sierraLite,
        DitherAlgorithm.floydSteinberg,
      ]) {
        expect(
          downgradeAlgorithmToTier(balancedAlgo, AlgorithmCostTier.light),
          DitherAlgorithm.bayer8x8,
        );
      }

      // Fine algorithms -> Floyd-Steinberg on Balanced.
      for (final fineAlgo in <DitherAlgorithm>[
        DitherAlgorithm.burkes,
        DitherAlgorithm.sierraTwoRow,
        DitherAlgorithm.sierra,
        DitherAlgorithm.stucki,
        DitherAlgorithm.jarvis,
      ]) {
        expect(
          downgradeAlgorithmToTier(fineAlgo, AlgorithmCostTier.balanced),
          DitherAlgorithm.floydSteinberg,
        );
      }
    });

    test('allowExceedCapability and local Heavy->Fine clamping work properly', () {
      const base = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
        allowExceedCapability: false,
      );
      final limited = resolveEffectiveRecipe(
        base,
        AlgorithmCostTier.balanced,
        base.qualityTier,
        false,
      );
      expect(limited.effectiveTier, AlgorithmCostTier.balanced);
      expect(limited.actualAlgorithm, DitherAlgorithm.floydSteinberg);
      expect(limited.isTierClamped, isTrue);

      final allowed = resolveEffectiveRecipe(
        base,
        AlgorithmCostTier.balanced,
        base.qualityTier,
        true,
      );
      expect(allowed.effectiveTier, AlgorithmCostTier.fine);
      expect(allowed.actualAlgorithm, DitherAlgorithm.jarvis);
      expect(allowed.isTierClamped, isFalse);

      // Local Heavy must clamp to Fine and set tier-clamped flag.
      final heavyLocal = resolveEffectiveRecipe(
        base,
        AlgorithmCostTier.fine,
        AlgorithmCostTier.heavy,
        true,
        isLocalExecution: true,
      );
      expect(heavyLocal.effectiveTier, AlgorithmCostTier.fine);
      expect(heavyLocal.isTierClamped, isTrue);
    });

    test('tier labels are excluded from pixel hash and share same cache entry', () async {
      const codec = FlutterImageCodecAdapter();
      final png = await codec.encodeRgbaToPng(_makeSplitTestRgba(16, 16));
      final cache = ProcessedImageCache();
      final engine = ImageProcessingEngine(
        cache: cache,
        codec: codec,
        localCapabilityTier: AlgorithmCostTier.balanced,
      );
      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'c_tier',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'p0',
      );

      // Quality=balanced vs Quality=fine (allowExceed=false) on a Balanced device
      // both expand to Floyd-Steinberg -> must produce identical hash & cache hit.
      const recipeBal = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.balanced,
        allowExceedCapability: false,
      );
      const recipeFineClamped = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
        allowExceedCapability: false,
      );
      expect(recipeBal.cacheKey, equals(recipeFineClamped.cacheKey));

      var rawLoads = 0;
      final res1 = await engine.processLogicalPage(
        page: page,
        recipe: recipeBal,
        loadRawBytes: () async {
          rawLoads++;
          return png;
        },
      );
      final res2 = await engine.processLogicalPage(
        page: page,
        recipe: recipeFineClamped,
        loadRawBytes: () async {
          rawLoads++;
          return png;
        },
      );
      expect(rawLoads, 1);
      expect(res1.fromCache, isFalse);
      expect(res2.fromCache, isTrue);
      expect(res1.appliedRecipeKey, equals(res2.appliedRecipeKey));
      expect(res1.remoteFallbackDegraded, isFalse);
    });
  });

  group('Stage 1B-1 Dual recipes, fallback isolation & ImageCache eviction', () {
    test('dual recipe resolution separates remote Fine vs local Balanced and defaults missing target capability to Balanced', () {
      const jarvisFine = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
      );
      final dualDifferent = resolveDualEffectiveRecipes(
        baseRecipe: jarvisFine,
        localCapability: AlgorithmCostTier.balanced,
        targetCapability: AlgorithmCostTier.fine,
        useRemoteTarget: true,
      );
      expect(dualDifferent.desired.actualAlgorithm, DitherAlgorithm.jarvis);
      expect(
        dualDifferent.localFallback.actualAlgorithm,
        DitherAlgorithm.floydSteinberg,
      );
      expect(dualDifferent.hasDistinctFallback, isTrue);

      // Default omitted remote target capability -> Balanced.
      final dualLegacyServer = resolveDualEffectiveRecipes(
        baseRecipe: jarvisFine,
        localCapability: AlgorithmCostTier.light,
        targetCapability: null,
        useRemoteTarget: true,
      );
      expect(
        dualLegacyServer.desired.actualAlgorithm,
        DitherAlgorithm.floydSteinberg,
      );
      expect(
        dualLegacyServer.localFallback.actualAlgorithm,
        DitherAlgorithm.bayer8x8,
      );
      expect(dualLegacyServer.hasDistinctFallback, isTrue);

      // Pure local -> single key, never hasDistinctFallback.
      final dualLocal = resolveDualEffectiveRecipes(
        baseRecipe: jarvisFine,
        localCapability: AlgorithmCostTier.balanced,
        targetCapability: AlgorithmCostTier.fine,
        useRemoteTarget: false,
      );
      expect(dualLocal.hasDistinctFallback, isFalse);
    });

    test('fallback never pollutes desired cache key and evicts ImageCache only when remoteFallbackDegraded is true', () async {
      const codec = FlutterImageCodecAdapter();
      final localPng = await codec.encodeRgbaToPng(_makeSplitTestRgba(24, 24));
      final remotePng = await codec.encodeRgbaToPng(_makeSplitTestRgba(24, 24));

      final remote = _SwitchableMockRemoteProcessor(remoteBytes: remotePng);
      final cache = ProcessedImageCache();
      final engine = ImageProcessingEngine(
        cache: cache,
        codec: codec,
        remoteProcessor: remote,
        localCapabilityTier: AlgorithmCostTier.balanced,
        remoteCapabilityTier: AlgorithmCostTier.fine,
      );

      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic_fallback',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img0',
      );
      const recipe = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
      );

      final dual = resolveDualEffectiveRecipes(
        baseRecipe: recipe,
        localCapability: AlgorithmCostTier.balanced,
        targetCapability: AlgorithmCostTier.fine,
        useRemoteTarget: true,
      );
      final desiredKey = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: dual.desired.pixelRecipeHash,
      );
      final fallbackKey = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: dual.localFallback.pixelRecipeHash,
      );

      // 1. Remote offline: resolves locally to Floyd-Steinberg, stores ONLY under fallbackKey.
      PaintingBinding.instance.imageCache.clear();
      Future<LogicalPageImageInfo> resolveProvider(LogicalPageImageProvider p) {
        final completer = Completer<LogicalPageImageInfo>();
        final stream = p.resolve(ImageConfiguration.empty);
        late ImageStreamListener listener;
        listener = ImageStreamListener(
          (info, _) {
            stream.removeListener(listener);
            completer.complete(info as LogicalPageImageInfo);
          },
          onError: (e, st) {
            stream.removeListener(listener);
            completer.completeError(e, st);
          },
        );
        stream.addListener(listener);
        return completer.future;
      }

      final provider1 = LogicalPageImageProvider(
        page: page,
        recipe: recipe,
        executionMode: ProcessingExecutionMode.remoteAssisted,
        engine: engine,
        customRawLoader: () async => localPng,
      );
      final info1 = await resolveProvider(provider1);
      await Future<void>.delayed(Duration.zero);

      expect(info1.result!.remoteFallbackDegraded, isTrue);
      expect(info1.result!.fallbackUsed, isTrue);
      expect(info1.result!.tierClamped, isTrue);
      expect(
        info1.result!.appliedRecipeKey,
        dual.localFallback.pixelRecipeHash,
      );
      expect(await cache.get(desiredKey), isNull);
      expect(await cache.get(fallbackKey), isNotNull);
      expect(
        PaintingBinding.instance.imageCache.statusForKey(provider1).keepAlive,
        isFalse,
      );
      expect(
        PaintingBinding.instance.imageCache.containsKey(provider1),
        isFalse,
      );

      // 2. Still offline: hits fallbackKey from cache without touching desiredKey.
      var rawCalls = 0;
      final provider2 = LogicalPageImageProvider(
        page: page,
        recipe: recipe,
        executionMode: ProcessingExecutionMode.remoteAssisted,
        engine: engine,
        customRawLoader: () async {
          rawCalls++;
          return localPng;
        },
      );
      final info2 = await resolveProvider(provider2);
      await Future<void>.delayed(Duration.zero);
      expect(rawCalls, 0);
      expect(info2.result!.fromCache, isTrue);
      expect(info2.result!.remoteFallbackDegraded, isTrue);
      expect(await cache.get(desiredKey), isNull);

      // 3. Remote recovers: reloading equal provider reaches remote Jarvis and keeps ImageCache.
      remote.available = true;
      final provider3 = LogicalPageImageProvider(
        page: page,
        recipe: recipe,
        executionMode: ProcessingExecutionMode.remoteAssisted,
        engine: engine,
        customRawLoader: () async => localPng,
      );
      final info3 = await resolveProvider(provider3);
      await Future<void>.delayed(Duration.zero);

      expect(remote.callCount, 1);
      expect(info3.result!.fromRemote, isTrue);
      expect(info3.result!.remoteFallbackDegraded, isFalse);
      expect(info3.result!.appliedRecipeKey, dual.desired.pixelRecipeHash);
      expect(await cache.get(desiredKey), isNotNull);
      expect(
        PaintingBinding.instance.imageCache.statusForKey(provider3).keepAlive,
        isTrue,
      );
      expect(
        PaintingBinding.instance.imageCache.containsKey(provider3),
        isTrue,
      );

      // 4. Equal hash fallback (e.g. remote unavailable on Floyd-Steinberg with Balanced server)
      // must NOT set remoteFallbackDegraded and must NOT evict ImageCache.
      remote.available = false;
      const pageSameHash = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic_fallback',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 1,
        rawPage1Based: 2,
        imageKey: 'img_same_hash',
      );
      const fsRecipe = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.floydSteinberg,
        qualityTier: AlgorithmCostTier.balanced,
      );
      final providerSameHash = LogicalPageImageProvider(
        page: pageSameHash,
        recipe: fsRecipe,
        executionMode: ProcessingExecutionMode.remoteAssisted,
        remoteCapabilityTier: AlgorithmCostTier.balanced,
        engine: engine,
        customRawLoader: () async => localPng,
      );
      final infoSame = await resolveProvider(providerSameHash);
      await Future<void>.delayed(Duration.zero);
      expect(infoSame.result!.fallbackUsed, isTrue);
      expect(infoSame.result!.remoteFallbackDegraded, isFalse);
      expect(
        PaintingBinding.instance.imageCache
            .statusForKey(providerSameHash)
            .keepAlive,
        isTrue,
      );
      expect(
        PaintingBinding.instance.imageCache.containsKey(providerSameHash),
        isTrue,
      );
    });
  });

  group('Stage 1B-1 Target width, bucketing, spread-split, and debounce', () {
    test('targetWidth downscales after crop, never upscales, and uses 64px bucketing only when dither is none', () async {
      final spread = _makeSplitTestRgba(120, 60);
      const ditherRecipe = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.floydSteinberg,
      );
      const toneOnlyRecipe = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.none,
      );

      // Crop left vs right half and scale each to exact width 30.
      final leftOut = processRgbaSync(
        PixelKernelRequest(
          rgba: spread.rgba,
          width: spread.width,
          height: spread.height,
          recipe: ditherRecipe,
          cropRect: const NormalizedCropRect(
            left: 0.0,
            top: 0.0,
            right: 0.5,
            bottom: 1.0,
          ),
          targetWidth: 30,
        ),
      );
      final rightOut = processRgbaSync(
        PixelKernelRequest(
          rgba: spread.rgba,
          width: spread.width,
          height: spread.height,
          recipe: ditherRecipe,
          cropRect: const NormalizedCropRect(
            left: 0.5,
            top: 0.0,
            right: 1.0,
            bottom: 1.0,
          ),
          targetWidth: 30,
        ),
      );
      expect(leftOut.width, 30);
      expect(leftOut.height, 30);
      expect(rightOut.width, 30);
      expect(rightOut.height, 30);
      // Right half is much brighter (~200+) than left half (~60+).
      final leftMean = leftOut.rgba.where((_) => true).toList();
      var leftLuma = 0;
      var rightLuma = 0;
      for (var i = 0; i < 30 * 30; i++) {
        leftLuma += leftOut.rgba[i * 4];
        rightLuma += rightOut.rgba[i * 4];
      }
      expect(rightLuma, greaterThan(leftLuma * 2));
      expect(leftMean, isNotEmpty);

      // Never upscales when targetWidth > cropped width (60).
      final noUpscale = processRgbaSync(
        PixelKernelRequest(
          rgba: spread.rgba,
          width: spread.width,
          height: spread.height,
          recipe: ditherRecipe,
          cropRect: const NormalizedCropRect(
            left: 0.0,
            top: 0.0,
            right: 0.5,
            bottom: 1.0,
          ),
          targetWidth: 400,
        ),
      );
      expect(noUpscale.width, 60);
      expect(noUpscale.height, 60);

      // Width normalization: exact for dithering, 64px ceil bucket for none.
      expect(normalizeEffectiveTargetWidth(500, ditherRecipe), 500);
      expect(normalizeEffectiveTargetWidth(505, ditherRecipe), 505);
      expect(normalizeEffectiveTargetWidth(500, toneOnlyRecipe), 512);
      expect(normalizeEffectiveTargetWidth(512, toneOnlyRecipe), 512);
      expect(normalizeEffectiveTargetWidth(513, toneOnlyRecipe), 576);

      // Verify cache key isolation for dither vs shared bucket for tone-only.
      const codec = FlutterImageCodecAdapter();
      final srcPng = await codec.encodeRgbaToPng(spread);
      final cache = ProcessedImageCache();
      final engine = ImageProcessingEngine(cache: cache, codec: codec);
      const p = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'w',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img_w',
      );

      var loads = 0;
      await engine.processLogicalPage(
        page: p,
        recipe: ditherRecipe,
        targetWidth: 60,
        loadRawBytes: () async {
          loads++;
          return srcPng;
        },
      );
      await engine.processLogicalPage(
        page: p,
        recipe: ditherRecipe,
        targetWidth: 61,
        loadRawBytes: () async {
          loads++;
          return srcPng;
        },
      );
      expect(loads, 2); // Distinct exact widths do not collide.

      await engine.processLogicalPage(
        page: p,
        recipe: toneOnlyRecipe,
        targetWidth: 500,
        loadRawBytes: () async {
          loads++;
          return srcPng;
        },
      );
      final bucketHit = await engine.processLogicalPage(
        page: p,
        recipe: toneOnlyRecipe,
        targetWidth: 510,
        loadRawBytes: () async {
          loads++;
          return srcPng;
        },
      );
      expect(loads, 3); // 500 and 510 both bucket to 512 and share cache!
      expect(bucketHit.fromCache, isTrue);
    });

    testWidgets('StableTargetWidthTracker debounces resize events under fake clock', (tester) async {
      final changes = <int>[];
      final tracker = StableTargetWidthTracker(
        debounceDuration: const Duration(milliseconds: 300),
        onStableWidthChanged: changes.add,
      );
      addTearDown(tracker.dispose);

      // First observation is immediate so initial page load is not stalled.
      expect(tracker.updateWidth(1080), 1080);
      expect(changes, isEmpty);

      // Drag updates within 300ms hold previous stable width 1080.
      await tester.pump(const Duration(milliseconds: 100));
      expect(tracker.updateWidth(1085), 1080);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tracker.updateWidth(1090), 1080);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tracker.updateWidth(1120), 1080);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tracker.stableWidth, 1080);
      expect(changes, isEmpty);

      // Remaining 50ms reaches 300ms quiet -> promotes 1120 once.
      await tester.pump(const Duration(milliseconds: 50));
      expect(tracker.stableWidth, 1120);
      expect(changes, equals([1120]));
    });

    testWidgets('StableTargetWidthTracker never fires during updateWidth and cancels cleanly on dispose', (tester) async {
      final changes = <int>[];
      final tracker = StableTargetWidthTracker(
        debounceDuration: const Duration(milliseconds: 300),
        onStableWidthChanged: changes.add,
      );

      // Build-time updates must never invoke callback synchronously.
      expect(tracker.updateWidth(900), 900);
      expect(changes, isEmpty);
      expect(tracker.updateWidth(960), 900);
      expect(changes, isEmpty);

      // Disposing before debounce expires cancels pending timer cleanly.
      tracker.dispose();
      await tester.pump(const Duration(milliseconds: 400));
      expect(changes, isEmpty);
      expect(tracker.stableWidth, 900);
    });

    test('lowering qualityTier resets allowExceedCapability so lower capability clamps instead of bypassing', () {
      const exceeded = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
        allowExceedCapability: true,
      );
      // Simulate UI reset when quality drops to <= capability (Balanced).
      final lowered = exceeded.copyWith(
        qualityTier: AlgorithmCostTier.balanced,
        allowExceedCapability: false,
      );
      // Later lowering capability to Light must clamp Balanced -> Bayer 8x8.
      final clampedOnLight = resolveEffectiveRecipe(
        lowered,
        AlgorithmCostTier.light,
        lowered.qualityTier,
        lowered.allowExceedCapability,
      );
      expect(clampedOnLight.effectiveTier, AlgorithmCostTier.light);
      expect(clampedOnLight.actualAlgorithm, DitherAlgorithm.bayer8x8);
      expect(clampedOnLight.isTierClamped, isTrue);
    });
  });

  group('Stage 1B-1 UI translation coverage', () {
    test('all .tl keys in preview page exist in zh_CN and zh_TW', () {
      final jsonContent =
          jsonDecode(File('assets/translation.json').readAsStringSync())
              as Map<String, dynamic>;
      final zhCN = Map<String, String>.from(jsonContent['zh_CN'] as Map);
      final zhTW = Map<String, String>.from(jsonContent['zh_TW'] as Map);

      final previewSrc = File(
        'lib/pages/image_processing/image_processing_preview_page.dart',
      ).readAsStringSync();
      final singleQuote = RegExp(r"'([^'\r\n\\]+)'\.tl(?:Params)?");
      final doubleQuote = RegExp(r'"([^"\r\n\\]+)"\.tl(?:Params)?');
      final multiLineSingle = RegExp(r"'([^'\r\n\\]+)'\s*\n\s*\.tl(?:Params)?");
      final keys = <String>{
        for (final m in singleQuote.allMatches(previewSrc)) m.group(1)!,
        for (final m in doubleQuote.allMatches(previewSrc)) m.group(1)!,
        for (final m in multiLineSingle.allMatches(previewSrc)) m.group(1)!,
      };

      expect(keys, isNotEmpty);
      for (final k in keys) {
        expect(zhCN.containsKey(k), isTrue, reason: 'Missing zh_CN for "$k"');
        expect(zhTW.containsKey(k), isTrue, reason: 'Missing zh_TW for "$k"');
      }

      // Also check new settings tier/timing/notice strings in settings/reader.dart.
      for (final settingsKey in <String>[
        'Device Capability Tier',
        'Processing Quality Tier',
        'Last Processing Time',
        'No data yet',
        'Exceed Capability Tier?',
        'Selecting a quality tier higher than this device capability tier may noticeably slow down page processing. Continue?',
        'Actually Using: @algo (Limited by Tier)',
      ]) {
        expect(zhCN.containsKey(settingsKey), isTrue, reason: 'Missing zh_CN: $settingsKey');
        expect(zhTW.containsKey(settingsKey), isTrue, reason: 'Missing zh_TW: $settingsKey');
      }
    });
  });
}
