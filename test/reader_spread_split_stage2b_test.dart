import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';

Uint8List _makeSyntheticSpreadRgba({
  int width = 320,
  int height = 220,
  int gutterStart = 154,
  int gutterEnd = 164,
}) {
  final buf = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final inGutter = x >= gutterStart && x < gutterEnd;
      final inMargin = x < 8 || x >= width - 8 || y < 8 || y >= height - 8;
      if (inGutter || inMargin) {
        buf[p] = 248;
        buf[p + 1] = 248;
        buf[p + 2] = 248;
      } else {
        final v = ((x * 13 + y * 29) % 150) + 40;
        buf[p] = v;
        buf[p + 1] = (v + 10).clamp(0, 255);
        buf[p + 2] = (v + 20).clamp(0, 255);
      }
      buf[p + 3] = 255;
    }
  }
  return buf;
}

class _ManualImageStreamCompleter extends ImageStreamCompleter {
  void completeImage(ui.Image image) {
    setImage(ImageInfo(image: image.clone(), scale: 1.0));
  }
}

class _AsyncImageProvider extends ImageProvider<_AsyncImageProvider> {
  _AsyncImageProvider(this.id, this.completer);

  final String id;
  final _ManualImageStreamCompleter completer;

  @override
  Future<_AsyncImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _AsyncImageProvider key,
    ImageDecoderCallback decode,
  ) =>
      completer;

  @override
  bool operator ==(Object other) =>
      other is _AsyncImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class _SyncImageProvider extends ImageProvider<_SyncImageProvider> {
  _SyncImageProvider(this.id, this.image);

  final String id;
  final ui.Image image;

  @override
  Future<_SyncImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _SyncImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: image.clone(), scale: 1.0)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _SyncImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Future<ui.Image> _makeUiImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..color = const Color(0xFFF5F5F5);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    paint,
  );
  canvas.drawRect(
    Rect.fromLTWH(10, 10, width * 0.4, height - 20.0),
    Paint()..color = const Color(0xFF333333),
  );
  canvas.drawRect(
    Rect.fromLTWH(width * 0.55, 10, width * 0.4, height - 20.0),
    Paint()..color = const Color(0xFF444444),
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(width, height);
  picture.dispose();
  return img;
}

Future<void> _pumpMicrotasks([int ticks = 8]) async {
  for (int i = 0; i < ticks; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 2B Isolate contract & Path A RGBA extractor', () {
    test('Isolate.run smoke test analyzes pure-data request across isolate boundary',
        () async {
      final rgba = _makeSyntheticSpreadRgba();
      final result = await runSpreadPixelAnalysisInIsolate(
        SpreadPixelAnalysisRequest(
          rgba: rgba,
          width: 320,
          height: 220,
          strategy: SpreadPixelStrategy.smart,
          config: const SpreadAnalyzeConfig(),
        ),
      );

      expect(result.shouldSplit, isTrue);
      expect(result.leftEndX, inInclusiveRange(0.47, 0.52));
      expect(result.rightStartX, inInclusiveRange(0.47, 0.52));
      expect(
        result.diagnostics.structureClass,
        SpreadStructureClass.probableDoubleSpread,
      );
      final decision = SpreadSplitDecision.fromPixelAnalysis(result);
      expect(decision.isSplit, isTrue);
      expect(decision.diagnostics, result.diagnostics);
    });

    test('extractLowResRgbaFromImageInfo downsamples proportionally and disposes ImageInfo',
        () async {
      final raw = await _makeUiImage(640, 400);
      addTearDown(raw.dispose);

      final info = ImageInfo(image: raw.clone(), scale: 1.0);
      final sample = await extractLowResRgbaFromImageInfo(info, maxWidth: 320);

      expect(sample, isNotNull);
      expect(sample!.width, 320);
      expect(sample.height, 200);
      expect(sample.byteLength, 320 * 200 * 4);
      expect(info.image.debugDisposed, isTrue);
    });

    test('extractLowResRgbaFromImageInfo returns null and disposes ImageInfo when scaled dim < 16',
        () async {
      final tiny = await _makeUiImage(400, 10);
      addTearDown(tiny.dispose);

      final info = ImageInfo(image: tiny.clone(), scale: 1.0);
      final sample = await extractLowResRgbaFromImageInfo(info, maxWidth: 320);

      expect(sample, isNull);
      expect(info.image.debugDisposed, isTrue);
    });
  });

  group('Stage 2B SpreadSplitController pixel workflow & caches', () {
    test('wide page runs extraction+analysis while portrait short-circuits without GPU readback',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      final portraitImg = await _makeUiImage(800, 1200);
      addTearDown(wideImg.dispose);
      addTearDown(portraitImg.dispose);

      int extractorCalls = 0;
      int analyzerCalls = 0;
      int notifyCount = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) {
          if (idx == 0) return _SyncImageProvider('p_$idx', portraitImg);
          if (idx == 1) return _SyncImageProvider('w_$idx', wideImg);
          return null;
        },
        onDecisionsUpdated: (_, __) => notifyCount++,
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          extractorCalls++;
          info.dispose();
          return SpreadRgbaSample(
            rgba: _makeSyntheticSpreadRgba(width: 64, height: 40, gutterStart: 30, gutterEnd: 34),
            width: 64,
            height: 40,
          );
        },
        pixelAnalyzerRunner: (req) async {
          analyzerCalls++;
          return const SpreadPixelAnalysisResult.split(
            leftEndX: 0.48,
            rightStartX: 0.52,
            diagnostics: SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.skipping,
              confidence: 0.9,
              spreadContinuityRisk: 0.1,
              safetyScore: 0.9,
              primarySignal: SpreadAnchorSignal.bindingShadow,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 2);
      await _pumpMicrotasks();

      expect(extractorCalls, 1);
      expect(analyzerCalls, 1);
      expect(controller.getCachedImageSize(0), const Size(800, 1200));
      expect(controller.getCachedImageSize(1), const Size(1600, 1000));
      expect(controller.splitDecisions.containsKey(0), isFalse);
      expect(controller.splitDecisions[1]?.leftEndX, 0.48);
      expect(controller.splitDecisions[1]?.rightStartX, 0.52);
      expect(notifyCount, greaterThanOrEqualTo(2));
    });

    test('Strategy 1 -> Strategy 2 transitions without already-probed size dead-zone',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      int extractorCalls = 0;
      int analyzerCalls = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('s1_s2_$idx', wideImg),
        onDecisionsUpdated: (_, __) {},
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          extractorCalls++;
          info.dispose();
          return SpreadRgbaSample(
            rgba: Uint8List(64 * 40 * 4),
            width: 64,
            height: 40,
          );
        },
        pixelAnalyzerRunner: (req) async {
          analyzerCalls++;
          return const SpreadPixelAnalysisResult.split(
            leftEndX: 0.46,
            rightStartX: 0.54,
            diagnostics: SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.skipping,
              confidence: 0.88,
              spreadContinuityRisk: 0.1,
              safetyScore: 0.9,
              primarySignal: SpreadAnchorSignal.bookSpineBoundary,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();

      expect(controller.getCachedImageSize(0), const Size(1600, 1000));
      expect(controller.splitDecisions[0]?.leftEndX, 0.5);
      expect(extractorCalls, 0);

      // Switch Strategy 1 -> Strategy 2: already cached size must NOT block pixel analysis.
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      await _pumpMicrotasks();

      expect(extractorCalls, 1);
      expect(analyzerCalls, 1);
      expect(controller.splitDecisions[0]?.leftEndX, 0.46);
      expect(controller.splitDecisions[0]?.rightStartX, 0.54);
    });

    test('Strategy 2 <-> 3 reuses RGBA cache and decision cache; order/offset keep analysisConfigVersion while threshold invalidates it',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      int extractorCalls = 0;
      int analyzerCalls = 0;
      final analyzedStrategies = <SpreadPixelStrategy>[];

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('cache_$idx', wideImg),
        onDecisionsUpdated: (_, __) {},
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          extractorCalls++;
          info.dispose();
          return SpreadRgbaSample(
            rgba: Uint8List(64),
            width: 4,
            height: 4,
          );
        },
        pixelAnalyzerRunner: (req) async {
          analyzerCalls++;
          analyzedStrategies.add(req.strategy);
          final cut = req.strategy == SpreadPixelStrategy.verticalAnchor
              ? 0.49
              : 0.51;
          return SpreadPixelAnalysisResult.split(
            leftEndX: cut,
            rightStartX: cut,
            diagnostics: const SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.abutting,
              confidence: 0.92,
              spreadContinuityRisk: 0.05,
              safetyScore: 0.95,
              primarySignal: SpreadAnchorSignal.gutterBand,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      // 1. Strategy 2 extracts + analyzes
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(extractorCalls, 1);
      expect(analyzerCalls, 1);
      expect(controller.splitDecisions[0]?.leftEndX, 0.49);
      final initialAnalysisVersion = controller.analysisConfigVersion;

      // 2. Switch to Strategy 3: hits _rgbaCache (no new extractor call), runs smart analyzer
      controller.configure(
        strategy: SpreadSplitStrategy.smart,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      await _pumpMicrotasks();
      expect(extractorCalls, 1);
      expect(analyzerCalls, 2);
      expect(analyzedStrategies, [
        SpreadPixelStrategy.verticalAnchor,
        SpreadPixelStrategy.smart,
      ]);
      expect(controller.splitDecisions[0]?.leftEndX, 0.51);

      // 3. Switch back to Strategy 2: hits _pixelDecisionCache (no new analyzer call)
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      await _pumpMicrotasks();
      expect(extractorCalls, 1);
      expect(analyzerCalls, 2);
      expect(controller.splitDecisions[0]?.leftEndX, 0.49);

      // 4. Changing order, offset, splitRightToLeft MUST NOT bump analysisConfigVersion or clear caches
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.leftToRight,
        offset: 0.1,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
        splitRightToLeft: false,
      );
      await _pumpMicrotasks();
      expect(controller.analysisConfigVersion, initialAnalysisVersion);
      expect(controller.pixelDecisionCacheCount, 2);
      expect(controller.rgbaCacheCount, 1);
      expect(analyzerCalls, 2);

      // 5. Changing aspectRatioThreshold increments analysisConfigVersion, clears decision cache, preserves size+RGBA caches
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.leftToRight,
        offset: 0.1,
        aspectRatioThreshold: 1.35,
        layoutSupported: true,
      );
      expect(controller.analysisConfigVersion, initialAnalysisVersion + 1);
      expect(controller.pixelDecisionCacheCount, 0);
      expect(controller.getCachedImageSize(0), const Size(1600, 1000));
      expect(controller.rgbaCacheCount, 1);

      await _pumpMicrotasks();
      expect(extractorCalls, 1); // still reused RGBA cache!
      expect(analyzerCalls, 3);
      expect(controller.pixelDecisionCacheCount, 1);
    });

    test('RGBA cache evicts least-recently-used entry under maxRgbaCacheBytes budget',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      // Each sample is 128 bytes; budget 256 holds at most 2 entries.
      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('lru_$idx', wideImg),
        onDecisionsUpdated: (_, __) {},
        maxRgbaCacheBytes: 256,
        lookBehindCount: 0,
        lookAheadCount: 0,
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          info.dispose();
          return SpreadRgbaSample(
            rgba: Uint8List(128),
            width: 8,
            height: 4,
          );
        },
        pixelAnalyzerRunner: (req) async => const SpreadPixelAnalysisResult.keepOriginal(
          diagnostics: SpreadPixelAnalysisDiagnostics(
            structureClass: SpreadStructureClass.unknownWideImage,
            regionRelation: SpreadRegionRelation.none,
            confidence: 0.0,
            spreadContinuityRisk: 0.0,
            safetyScore: 1.0,
            primarySignal: SpreadAnchorSignal.none,
            rejectionReason: SpreadRejectionReason.insufficientAnchorEvidence,
          ),
        ),
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );

      // Extract idx 0 and idx 1
      controller.updateWindow(centerRawIndex: 0, totalImages: 3);
      await _pumpMicrotasks();
      controller.updateWindow(centerRawIndex: 1, totalImages: 3);
      await _pumpMicrotasks();
      expect(controller.rgbaCacheCount, 2);
      expect(controller.rgbaCacheBytes, 256);

      // Switch to Strategy 3 at idx 0 so idx 0 is touched (becomes MRU; idx 1 is LRU)
      controller.configure(
        strategy: SpreadSplitStrategy.smart,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 3);
      await _pumpMicrotasks();

      // Load idx 2 -> evicts LRU (idx 1), keeping idx 0 and idx 2!
      controller.updateWindow(centerRawIndex: 2, totalImages: 3);
      await _pumpMicrotasks();

      expect(controller.rgbaCacheCount, 2);
      expect(controller.rgbaCacheBytes, 256);
      expect(controller.getCachedRgbaSample(0), isNotNull);
      expect(controller.getCachedRgbaSample(1), isNull);
      expect(controller.getCachedRgbaSample(2), isNotNull);
    });

    test('cross-chapter async completion discards stale data and frees global concurrency slot',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      final chapter0Completer = Completer<SpreadPixelAnalysisResult>();
      int analyzerCalls = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider(
          'chap_${analyzerCalls}_$idx',
          wideImg,
        ),
        onDecisionsUpdated: (_, __) {},
        maxConcurrentAnalyses: 1,
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          info.dispose();
          return SpreadRgbaSample(rgba: Uint8List(64), width: 4, height: 4);
        },
        pixelAnalyzerRunner: (req) {
          analyzerCalls++;
          if (analyzerCalls == 1) {
            return chapter0Completer.future;
          }
          return Future.value(
            const SpreadPixelAnalysisResult.split(
              leftEndX: 0.44,
              rightStartX: 0.56,
              diagnostics: SpreadPixelAnalysisDiagnostics(
                structureClass: SpreadStructureClass.probableDoubleSpread,
                regionRelation: SpreadRegionRelation.skipping,
                confidence: 0.9,
                spreadContinuityRisk: 0.1,
                safetyScore: 0.9,
                primarySignal: SpreadAnchorSignal.bookSpineBoundary,
                rejectionReason: SpreadRejectionReason.none,
              ),
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 2);
      await _pumpMicrotasks();

      // Task 0 is in flight holding the single global analysis slot
      expect(controller.globalInFlightAnalysisCount, 1);

      // Change chapter while Task 0 is in flight; chapter 1 waits on slot
      controller.onChapterChanged(totalImages: 1);
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(analyzerCalls, 1); // Chapter 1 waiting because slot is still busy

      // Complete stale chapter 0 task with different split values (0.31)
      chapter0Completer.complete(
        const SpreadPixelAnalysisResult.split(
          leftEndX: 0.31,
          rightStartX: 0.31,
          diagnostics: SpreadPixelAnalysisDiagnostics(
            structureClass: SpreadStructureClass.probableDoubleSpread,
            regionRelation: SpreadRegionRelation.abutting,
            confidence: 0.9,
            spreadContinuityRisk: 0.1,
            safetyScore: 0.9,
            primarySignal: SpreadAnchorSignal.gutterBand,
            rejectionReason: SpreadRejectionReason.none,
          ),
        ),
      );
      await _pumpMicrotasks();

      // Global slot released, stale 0.31 discarded, chapter 1 ran & wrote 0.44..0.56
      expect(analyzerCalls, 2);
      expect(controller.globalInFlightAnalysisCount, 0);
      expect(controller.splitDecisions[0]?.leftEndX, 0.44);
      expect(controller.splitDecisions[0]?.rightStartX, 0.56);
    });

    test('cancelling in-flight Strategy 2 ImageStream via Strategy 0 then re-enabling Strategy 2 does not wedge _inFlightAnalyses',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      final firstCompleter = _ManualImageStreamCompleter();
      final secondCompleter = _ManualImageStreamCompleter();
      int probeCount = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) {
          probeCount++;
          return _AsyncImageProvider(
            'cancel_repro_$probeCount',
            probeCount == 1 ? firstCompleter : secondCompleter,
          );
        },
        onDecisionsUpdated: (_, __) {},
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          info.dispose();
          return SpreadRgbaSample(rgba: Uint8List(64), width: 4, height: 4);
        },
        pixelAnalyzerRunner: (req) async => const SpreadPixelAnalysisResult.split(
          leftEndX: 0.49,
          rightStartX: 0.49,
          diagnostics: SpreadPixelAnalysisDiagnostics(
            structureClass: SpreadStructureClass.probableDoubleSpread,
            regionRelation: SpreadRegionRelation.abutting,
            confidence: 0.9,
            spreadContinuityRisk: 0.1,
            safetyScore: 0.9,
            primarySignal: SpreadAnchorSignal.gutterBand,
            rejectionReason: SpreadRejectionReason.none,
          ),
        ),
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(controller.inFlightProbeCount, 1);
      expect(controller.inFlightAnalysisCount, 1);
      expect(controller.globalInFlightAnalysisCount, 1);

      // Cancel by switching to Strategy 0 while stream is still unresolved
      controller.configure(
        strategy: SpreadSplitStrategy.original,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      expect(controller.inFlightProbeCount, 0);
      expect(controller.inFlightAnalysisCount, 0);
      expect(controller.globalInFlightAnalysisCount, 0);

      // Re-enable Strategy 2 -> must re-probe and complete cleanly
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      expect(probeCount, 2);
      secondCompleter.completeImage(wideImg);
      await _pumpMicrotasks();

      expect(controller.splitDecisions[0]?.leftEndX, 0.49);
      expect(controller.globalInFlightAnalysisCount, 0);
    });

    test('switching Strategy 2 -> 3 while Strategy 2 analysis is in flight automatically runs Strategy 3 from cached RGBA',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      final s2Completer = Completer<SpreadPixelAnalysisResult>();
      int extractorCalls = 0;
      final analyzed = <SpreadPixelStrategy>[];

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('s2_s3_inflight_$idx', wideImg),
        onDecisionsUpdated: (_, __) {},
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          extractorCalls++;
          info.dispose();
          return SpreadRgbaSample(rgba: Uint8List(64), width: 4, height: 4);
        },
        pixelAnalyzerRunner: (req) {
          analyzed.add(req.strategy);
          if (req.strategy == SpreadPixelStrategy.verticalAnchor) {
            return s2Completer.future;
          }
          return Future.value(
            const SpreadPixelAnalysisResult.split(
              leftEndX: 0.52,
              rightStartX: 0.52,
              diagnostics: SpreadPixelAnalysisDiagnostics(
                structureClass: SpreadStructureClass.probableDoubleSpread,
                regionRelation: SpreadRegionRelation.abutting,
                confidence: 0.93,
                spreadContinuityRisk: 0.05,
                safetyScore: 0.95,
                primarySignal: SpreadAnchorSignal.gutterBand,
                rejectionReason: SpreadRejectionReason.none,
              ),
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(analyzed, [SpreadPixelStrategy.verticalAnchor]);

      // Switch to Strategy 3 while Strategy 2 is still in flight
      controller.configure(
        strategy: SpreadSplitStrategy.smart,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      await _pumpMicrotasks();

      // Complete Strategy 2 -> finally must rebuild queue & run Strategy 3 from cached RGBA
      s2Completer.complete(
        const SpreadPixelAnalysisResult.split(
          leftEndX: 0.48,
          rightStartX: 0.48,
          diagnostics: SpreadPixelAnalysisDiagnostics(
            structureClass: SpreadStructureClass.probableDoubleSpread,
            regionRelation: SpreadRegionRelation.abutting,
            confidence: 0.9,
            spreadContinuityRisk: 0.1,
            safetyScore: 0.9,
            primarySignal: SpreadAnchorSignal.gutterBand,
            rejectionReason: SpreadRejectionReason.none,
          ),
        ),
      );
      await _pumpMicrotasks();

      expect(extractorCalls, 1);
      expect(analyzed, [
        SpreadPixelStrategy.verticalAnchor,
        SpreadPixelStrategy.smart,
      ]);
      expect(controller.splitDecisions[0]?.leftEndX, 0.52);
    });

    test('changing aspectRatioThreshold while ImageStream is in flight re-schedules analysis with new threshold',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      final completer1 = _ManualImageStreamCompleter();
      final completer2 = _ManualImageStreamCompleter();
      int probeCount = 0;
      double? seenMinAspect;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) {
          probeCount++;
          return _AsyncImageProvider(
            'thresh_inflight_$probeCount',
            probeCount == 1 ? completer1 : completer2,
          );
        },
        onDecisionsUpdated: (_, __) {},
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          info.dispose();
          return SpreadRgbaSample(rgba: Uint8List(64), width: 4, height: 4);
        },
        pixelAnalyzerRunner: (req) async {
          seenMinAspect = req.config.minAspectRatio;
          return const SpreadPixelAnalysisResult.split(
            leftEndX: 0.5,
            rightStartX: 0.5,
            diagnostics: SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.abutting,
              confidence: 0.9,
              spreadContinuityRisk: 0.1,
              safetyScore: 0.9,
              primarySignal: SpreadAnchorSignal.gutterBand,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(probeCount, 1);

      // Change threshold while first ImageStream is still unresolved
      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.35,
        layoutSupported: true,
      );

      completer1.completeImage(wideImg);
      await _pumpMicrotasks();

      expect(probeCount, 2);
      completer2.completeImage(wideImg);
      await _pumpMicrotasks();

      expect(seenMinAspect, 1.35);
      expect(controller.splitDecisions[0]?.leftEndX, 0.5);
    });

    test('dispose while async extraction is in flight discards result and releases global slot',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      final extractCompleter = Completer<SpreadRgbaSample?>();
      int notifyCount = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('disp_$idx', wideImg),
        onDecisionsUpdated: (_, __) => notifyCount++,
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          info.dispose();
          return extractCompleter.future;
        },
      );

      controller.configure(
        strategy: SpreadSplitStrategy.verticalAnchor,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      await _pumpMicrotasks();
      expect(controller.globalInFlightAnalysisCount, 1);

      final notifyBeforeDispose = notifyCount;
      controller.dispose();
      extractCompleter.complete(
        SpreadRgbaSample(rgba: _makeSyntheticSpreadRgba(), width: 320, height: 220),
      );
      await _pumpMicrotasks();

      expect(controller.isDisposed, isTrue);
      expect(controller.globalInFlightAnalysisCount, 0);
      expect(controller.rgbaCacheCount, 0);
      expect(controller.splitDecisions, isEmpty);
      expect(notifyCount, notifyBeforeDispose);
    });

    test('extractor/analyzer exception falls back safely without retrying loop and proceeds to next page',
        () async {
      final wideImg = await _makeUiImage(1600, 1000);
      addTearDown(wideImg.dispose);

      int extractAttempts = 0;

      final controller = SpreadSplitController(
        imageProviderBuilder: (idx) => _SyncImageProvider('err_$idx', wideImg),
        onDecisionsUpdated: (_, __) {},
        lookBehindCount: 0,
        lookAheadCount: 2,
        rgbaExtractor: (info, {int maxWidth = 320}) async {
          extractAttempts++;
          info.dispose();
          if (extractAttempts == 1) {
            throw StateError('Simulated GPU readback failure');
          }
          return SpreadRgbaSample(rgba: Uint8List(64), width: 4, height: 4);
        },
        pixelAnalyzerRunner: (req) async {
          if (extractAttempts == 2) {
            throw StateError('Simulated analyzer failure');
          }
          return const SpreadPixelAnalysisResult.split(
            leftEndX: 0.5,
            rightStartX: 0.5,
            diagnostics: SpreadPixelAnalysisDiagnostics(
              structureClass: SpreadStructureClass.probableDoubleSpread,
              regionRelation: SpreadRegionRelation.abutting,
              confidence: 0.9,
              spreadContinuityRisk: 0.1,
              safetyScore: 0.9,
              primarySignal: SpreadAnchorSignal.gutterBand,
              rejectionReason: SpreadRejectionReason.none,
            ),
          );
        },
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.smart,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 3);
      await _pumpMicrotasks();

      expect(controller.failedAnalysisIndices, containsAll([0, 1]));
      expect(controller.splitDecisions.containsKey(0), isFalse);
      expect(controller.splitDecisions.containsKey(1), isFalse);
      expect(controller.splitDecisions[2]?.leftEndX, 0.5);
      expect(controller.globalInFlightAnalysisCount, 0);

      // Calling updateWindow again does not infinitely retry pages 0 and 1
      final attemptsBefore = extractAttempts;
      controller.updateWindow(centerRawIndex: 0, totalImages: 3);
      await _pumpMicrotasks();
      expect(extractAttempts, attemptsBefore);
    });
  });

  group('Stage 2B ReaderSettings UI', () {
    testWidgets(
        'ReaderSettings exposes all 4 strategies and shows offset slider only for Strategy 1',
        (tester) async {
      appdata.settings['spreadSplitStrategy'] = 0;
      appdata.settings['spreadSplitOrder'] = 0;
      appdata.settings['spreadSplitOffset'] = 0.0;
      addTearDown(() {
        appdata.settings['spreadSplitStrategy'] = 0;
        appdata.settings['spreadSplitOrder'] = 0;
        appdata.settings['spreadSplitOffset'] = 0.0;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderSettings(onChanged: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Auto split double page'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Open strategy picker and choose Strategy 2 (Vertical Anchor Split)
      await tester.tap(find.text('Auto split double page'));
      await tester.pumpAndSettle();
      expect(find.text('Off (Original)'), findsWidgets);
      expect(find.text('Fixed Ratio Split'), findsWidgets);
      expect(find.text('Vertical Anchor Split'), findsWidgets);
      expect(find.text('Smart Split'), findsWidgets);

      await tester.tap(find.text('Vertical Anchor Split').last);
      await tester.pumpAndSettle();

      expect(appdata.settings['spreadSplitStrategy'], 2);
      expect(find.text('Split reading order'), findsOneWidget);
      expect(find.text('Split seam offset'), findsNothing);

      // Switch to Strategy 3 (Smart Split)
      await tester.tap(find.text('Auto split double page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Smart Split').last);
      await tester.pumpAndSettle();

      expect(appdata.settings['spreadSplitStrategy'], 3);
      expect(find.text('Split reading order'), findsOneWidget);
      expect(find.text('Split seam offset'), findsNothing);

      // Switch to Strategy 1 (Fixed Ratio Split) -> offset slider becomes visible
      await tester.tap(find.text('Auto split double page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixed Ratio Split').last);
      await tester.pumpAndSettle();

      expect(appdata.settings['spreadSplitStrategy'], 1);
      expect(find.text('Split reading order'), findsOneWidget);
      expect(find.text('Split seam offset'), findsOneWidget);
    });
  });
}
