import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';

ImageRgbaData _makeGradientRgba(int width, int height) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final v = ((x / (width - 1)) * 255).round().clamp(0, 255);
      rgba[p] = v;
      rgba[p + 1] = (255 - v) ~/ 2 + 64;
      rgba[p + 2] = ((y / (height - 1)) * 200).round().clamp(0, 255);
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

class _SlowFakeRemoteProcessor implements RemotePageProcessor {
  _SlowFakeRemoteProcessor({this.fail = false, this.delayMs = 30});

  final bool fail;
  final int delayMs;
  int callCount = 0;

  @override
  bool get isAvailable => true;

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
    await Future.delayed(Duration(milliseconds: delayMs));
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }
    if (fail) {
      throw StateError('Simulated remote failure');
    }
    final raw = await loadRawBytes();
    return LogicalPageResult(
      bytes: raw,
      width: 16,
      height: 16,
      appliedRecipeKey: recipe.cacheKey,
      isCropped: page.cropRect != null && !page.cropRect!.isFullImage,
      fromRemote: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ImageProcessingRecipe', () {
    test('serializes roundtrip and produces distinct cache keys on changes', () {
      const base = ImageProcessingRecipe.presetEinkCrispBw;
      final roundtrip = ImageProcessingRecipe.fromJson(base.toJson());
      expect(roundtrip, equals(base));
      expect(roundtrip.cacheKey, equals(base.cacheKey));

      final modified = base.copyWith(gamma: 1.4);
      expect(modified.cacheKey, isNot(equals(base.cacheKey)));
    });

    test('extension stage registry stores and queries slots cleanly', () {
      final registry = ImageProcessingStageRegistry();
      expect(
        registry.bySlot(ImageProcessingExtensionSlot.halftoneDescreen),
        isEmpty,
      );
    });
  });

  group('Pure-Dart PixelKernel', () {
    test('applies grayscale, brightness/contrast, gamma, levels, and threshold', () {
      final src = _makeGradientRgba(16, 16);
      final grayOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            enableBrightnessContrast: true,
            brightness: 0.1,
            contrast: 1.3,
            enableGamma: true,
            gamma: 0.9,
            enableLevels: true,
            blackPoint: 0.05,
            whitePoint: 0.95,
            midtoneCurve: 0.1,
          ),
        ),
      );
      expect(grayOut.width, 16);
      expect(grayOut.height, 16);
      for (int i = 0; i < grayOut.width * grayOut.height; i++) {
        final p = i * 4;
        expect(grayOut.rgba[p], grayOut.rgba[p + 1]);
        expect(grayOut.rgba[p + 1], grayOut.rgba[p + 2]);
        expect(grayOut.rgba[p + 3], 255);
      }

      final threshOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            enableThreshold: true,
            threshold: 128,
          ),
        ),
      );
      for (int i = 0; i < threshOut.width * threshOut.height; i++) {
        final v = threshOut.rgba[i * 4];
        expect(v == 0 || v == 255, isTrue);
      }
    });

    test('applies Floyd-Steinberg 2-level and 16-level dithering', () {
      final src = _makeGradientRgba(32, 32);
      final bw = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.floydSteinberg,
            ditherLevels: 2,
          ),
        ),
      );
      final uniqueBw = <int>{};
      for (int i = 0; i < bw.width * bw.height; i++) {
        uniqueBw.add(bw.rgba[i * 4]);
      }
      expect(uniqueBw, equals({0, 255}));

      final gray16 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.floydSteinberg,
            ditherLevels: 16,
          ),
        ),
      );
      final uniqueGray = <int>{};
      for (int i = 0; i < gray16.width * gray16.height; i++) {
        uniqueGray.add(gray16.rgba[i * 4]);
      }
      expect(uniqueGray.length, greaterThan(2));
    });

    test('crops normalized logical region accurately before processing', () {
      final src = _makeGradientRgba(20, 10);
      final cropped = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          cropRect: const NormalizedCropRect(
            left: 0.5,
            top: 0.0,
            right: 1.0,
            bottom: 1.0,
          ),
          recipe: ImageProcessingRecipe.presetEinkCrispBw,
        ),
      );
      expect(cropped.width, 10);
      expect(cropped.height, 10);
    });
  });

  group('ImageProcessingEngine & Cache & Scheduler', () {
    test('processes real PNG end-to-end, caches separately, and never alters original file', () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_img_proc_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      const codec = FlutterImageCodecAdapter();
      final sampleRgba = _makeGradientRgba(24, 24);
      final originalPng = await codec.encodeRgbaToPng(sampleRgba);
      final origFile = File('${tempDir.path}/raw_page.png');
      await origFile.writeAsBytes(originalPng);

      final cache = ProcessedImageCache(
        diskCacheDirPath: '${tempDir.path}/processed_cache',
      );
      final engine = ImageProcessingEngine(cache: cache, codec: codec);

      final page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'c1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'file://${origFile.path}',
        subPageIndex: 1,
        cropRect: const NormalizedCropRect(
          left: 0.0,
          top: 0.0,
          right: 0.5,
          bottom: 1.0,
        ),
        displayPage1Based: 1,
      );

      final recipe = ImageProcessingRecipe.presetEinkCrispBw;
      int loadCalls = 0;
      Future<Uint8List> loadRaw() async {
        loadCalls++;
        return origFile.readAsBytes();
      }

      final res1 = await engine.processLogicalPage(
        page: page,
        recipe: recipe,
        loadRawBytes: loadRaw,
      );
      expect(res1.fromCache, isFalse);
      expect(res1.isCropped, isTrue);
      expect(res1.width, 12);
      expect(res1.height, 24);
      expect(loadCalls, 1);

      // Second call hits isolated processed cache without re-reading/decoding raw.
      final res2 = await engine.processLogicalPage(
        page: page,
        recipe: recipe,
        loadRawBytes: loadRaw,
      );
      expect(res2.fromCache, isTrue);
      expect(res2.bytes, equals(res1.bytes));
      expect(loadCalls, 1);

      // Original file remains untouched.
      expect(await origFile.readAsBytes(), equals(originalPng));
    });

    test('falls back locally when remote processor fails', () async {
      const codec = FlutterImageCodecAdapter();
      final samplePng = await codec.encodeRgbaToPng(_makeGradientRgba(16, 16));
      final engine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        codec: codec,
        remoteProcessor: _SlowFakeRemoteProcessor(fail: true, delayMs: 5),
      );
      const page = LogicalPageRef(
        sourceKey: 'src',
        comicId: 'c',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img1',
      );
      final res = await engine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetMangaHighContrast,
        loadRawBytes: () async => samplePng,
        mode: ProcessingExecutionMode.remoteAssisted,
      );
      expect(res.fromRemote, isFalse);
      expect(res.fallbackUsed, isTrue);
      expect(res.fallbackReason, contains('Simulated remote failure'));
      expect(res.bytes, isNotEmpty);
    });

    test('cache key distinguishes algorithm version, recipe, crop, and logical page', () {
      const p1 = LogicalPageRef(
        sourceKey: 'src',
        comicId: 'c1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img1',
      );
      const p1Cropped = LogicalPageRef(
        sourceKey: 'src',
        comicId: 'c1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img1',
        cropRect: NormalizedCropRect(left: 0, top: 0, right: 0.5, bottom: 1),
      );
      final k1 = ProcessedImageCache.buildKey(
        page: p1,
        recipeKey: ImageProcessingRecipe.presetEinkCrispBw.cacheKey,
        algorithmVersion: 1,
      );
      final k2 = ProcessedImageCache.buildKey(
        page: p1,
        recipeKey: ImageProcessingRecipe.presetEinkCrispBw.cacheKey,
        algorithmVersion: 2,
      );
      final kCrop = ProcessedImageCache.buildKey(
        page: p1Cropped,
        recipeKey: ImageProcessingRecipe.presetEinkCrispBw.cacheKey,
        algorithmVersion: 1,
      );
      expect(k1, isNot(equals(k2)));
      expect(k1, isNot(equals(kCrop)));
    });

    test('onPageTurn preserves retained in-flight target while cancelling out-of-window preloads', () async {
      const codec = FlutterImageCodecAdapter();
      final samplePng = await codec.encodeRgbaToPng(_makeGradientRgba(12, 12));
      final engine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        codec: codec,
      );
      final scheduler = LogicalPageTaskScheduler(maxConcurrent: 2);
      addTearDown(scheduler.dispose);

      const retainedPage = LogicalPageRef(
        sourceKey: 'src',
        comicId: 'c1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 1,
        rawPage1Based: 2,
        imageKey: 'img_2',
        displayPage1Based: 2,
      );
      const stalePage = LogicalPageRef(
        sourceKey: 'src',
        comicId: 'c1',
        chapterEid: '1',
        chapterIndex: 1,
        rawImageIndex: 8,
        rawPage1Based: 9,
        imageKey: 'img_9',
        displayPage1Based: 9,
      );

      final gate = Completer<void>();
      final retainedFuture = scheduler.schedule(
        page: retainedPage,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.preload,
        epoch: scheduler.currentEpoch,
        loadRawBytes: () async {
          await gate.future;
          return samplePng;
        },
        engine: engine,
      );
      final staleFuture = scheduler.schedule(
        page: stalePage,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.preload,
        epoch: scheduler.currentEpoch,
        loadRawBytes: () async {
          await gate.future;
          return samplePng;
        },
        engine: engine,
      );

      Object? staleError;
      final staleDone = staleFuture.then<void>(
        (_) {},
        onError: (Object e) => staleError = e,
      );

      scheduler.onPageTurn(
        retainedIds: {retainedPage.logicalPageId},
        isJump: true,
      );
      gate.complete();

      final retainedRes = await retainedFuture;
      await staleDone;
      expect(retainedRes.bytes, isNotEmpty);
      expect(staleError, isA<ProcessingCancelledException>());
    });

    test('scheduler prioritizes currentPage over preload and cancels stale epochs', () async {
      const codec = FlutterImageCodecAdapter();
      final samplePng = await codec.encodeRgbaToPng(_makeGradientRgba(12, 12));
      final order = <int>[];
      final engine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        codec: codec,
      );
      final scheduler = LogicalPageTaskScheduler(maxConcurrent: 1);
      addTearDown(scheduler.dispose);

      LogicalPageRef pageFor(int idx) => LogicalPageRef(
            sourceKey: 'src',
            comicId: 'c',
            chapterEid: '1',
            chapterIndex: 1,
            rawImageIndex: idx,
            rawPage1Based: idx + 1,
            imageKey: 'img_$idx',
            displayPage1Based: idx + 1,
          );

      // Queue a blocking preload task first so subsequent tasks sit in the priority queue.
      final blockerGate = Completer<void>();
      final fPreload = scheduler.schedule(
        page: pageFor(5),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.preload,
        epoch: 0,
        loadRawBytes: () async {
          await blockerGate.future;
          order.add(5);
          return samplePng;
        },
        engine: engine,
      );

      final fPreload2 = scheduler.schedule(
        page: pageFor(6),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.preload,
        epoch: 0,
        loadRawBytes: () async {
          order.add(6);
          return samplePng;
        },
        engine: engine,
      );

      final fAdj = scheduler.schedule(
        page: pageFor(2),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.adjacentPage,
        epoch: 0,
        loadRawBytes: () async {
          order.add(2);
          return samplePng;
        },
        engine: engine,
      );

      final fCur = scheduler.schedule(
        page: pageFor(1),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.currentPage,
        epoch: 0,
        loadRawBytes: () async {
          order.add(1);
          return samplePng;
        },
        engine: engine,
      );

      blockerGate.complete();
      await Future.wait([fPreload, fPreload2, fAdj, fCur]);
      // Blocker (5) ran first, then queued tasks executed strictly by priority: current(1) -> adjacent(2) -> preload(6).
      expect(order, equals([5, 1, 2, 6]));

      // Now test epoch jump cancellation on in-flight/queued tasks.
      final staleGate = Completer<void>();
      final fStale = scheduler.schedule(
        page: pageFor(7),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.preload,
        epoch: 0,
        loadRawBytes: () async {
          await staleGate.future;
          return samplePng;
        },
        engine: engine,
      );
      Object? staleError;
      final staleDone = fStale.then<void>(
        (_) {},
        onError: (Object e) {
          staleError = e;
        },
      );

      final newEpoch = scheduler.advanceEpoch(cancelStalePreloads: true);
      expect(newEpoch, 1);
      staleGate.complete();
      await staleDone;
      expect(staleError, isA<ProcessingCancelledException>());

      // New epoch currentPage succeeds cleanly
      final currentRes = await scheduler.schedule(
        page: pageFor(10),
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        mode: ProcessingExecutionMode.localOnly,
        priority: LogicalPagePriority.currentPage,
        epoch: newEpoch,
        loadRawBytes: () async => samplePng,
        engine: engine,
      );
      expect(currentRes.bytes, isNotEmpty);
    });
  });
}
