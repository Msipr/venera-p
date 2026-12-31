import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_processing/display_fit.dart';
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';
import 'package:venera/foundation/image_processing/target_width.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/io.dart' as app_io;

class _FakeRemoteProcessor implements RemotePageProcessor {
  _FakeRemoteProcessor({this.available = true});

  final bool available;
  int callCount = 0;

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
    final raw = await loadRawBytes();
    final codec = const FlutterImageCodecAdapter();
    final decoded = await codec.decodeToRgba(raw);
    return LogicalPageResult(
      bytes: raw,
      width: decoded.width,
      height: decoded.height,
      appliedRecipeKey: recipe.cacheKey,
      isCropped: page.cropRect != null && !page.cropRect!.isFullImage,
      fromRemote: true,
    );
  }
}

ImageRgbaData _makeGradientRgba(int width, int height) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final v = ((x * 255) ~/ (width > 1 ? width - 1 : 1)).clamp(0, 255);
      rgba[p] = v;
      rgba[p + 1] = ((v + y) % 256);
      rgba[p + 2] = 180;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

Future<Uint8List> _makeSolidPng(int width, int height, int shade) async {
  final rgba = Uint8List(width * height * 4);
  for (int i = 0; i < width * height; i++) {
    final p = i * 4;
    rgba[p] = shade;
    rgba[p + 1] = shade;
    rgba[p + 2] = shade;
    rgba[p + 3] = 255;
  }
  return const FlutterImageCodecAdapter().encodeRgbaToPng(
    ImageRgbaData(rgba: rgba, width: width, height: height),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 2A.6-a display fit & target box unit tests', () {
    test('computeDisplayFitSize fits width/height limits without upscaling', () {
      // Portrait 0.65 (1625x2500) inside portrait box 900x1128 -> height-limited:
      // 1128 * (1625/2500) = 733.2 -> 733x1128
      final pFit = computeDisplayFitSize(
        srcWidth: 1625,
        srcHeight: 2500,
        maxWidth: 900,
        maxHeight: 1128,
      );
      expect(pFit.width, 733);
      expect(pFit.height, 1128);

      // Landscape 1.40 (2240x1600) inside portrait box 900x1128 -> width-limited:
      // 900 / 1.40 = 642.857 -> 900x643
      final lFit = computeDisplayFitSize(
        srcWidth: 2240,
        srcHeight: 1600,
        maxWidth: 900,
        maxHeight: 1128,
      );
      expect(lFit.width, 900);
      expect(lFit.height, 643);

      // Continuous vertical column (maxHeight: null, maxWidth: 675) on 2240x1600:
      // 675 / 1.40 = 482.14 -> 675x482
      final contFit = computeDisplayFitSize(
        srcWidth: 2240,
        srcHeight: 1600,
        maxWidth: 675,
        maxHeight: null,
      );
      expect(contFit.width, 675);
      expect(contFit.height, 482);

      // No upscale on small source (500x700) inside large box (900x1128):
      final noUpscale = computeDisplayFitSize(
        srcWidth: 500,
        srcHeight: 700,
        maxWidth: 900,
        maxHeight: 1128,
      );
      expect(noUpscale.width, 500);
      expect(noUpscale.height, 700);

      // Boundary guard for extreme aspect ratio: never < 1px
      final clamped = computeDisplayFitSize(
        srcWidth: 10,
        srcHeight: 10000,
        maxWidth: 1000,
        maxHeight: 10,
      );
      expect(clamped.width, 1);
      expect(clamped.height, 10);
    });

    test('computeDisplayFitSize enforces decode total-pixel ceiling for [0.5, 2.0] ratio only', () {
      // Oversized box 5760x3492 with 4000x5000 (aspect 0.8 in [0.5, 2.0]):
      final capped = computeDisplayFitSize(
        srcWidth: 4000,
        srcHeight: 5000,
        maxWidth: 5760,
        maxHeight: 3492,
      );
      expect(
        capped.width * capped.height,
        lessThanOrEqualTo(kReaderDecodeMaxImagePixels),
      );
      expect(capped.width / capped.height, closeTo(0.8, 0.01));

      // Extreme webtoon strip (1200x10000, ratio 0.12 < 0.5): matches engine decode
      // rule which skips maxImagePixel scaling outside [0.5, 2.0].
      final webtoon = computeDisplayFitSize(
        srcWidth: 1200,
        srcHeight: 10000,
        maxWidth: 1200,
        maxHeight: null,
      );
      expect(webtoon.width, 1200);
      expect(webtoon.height, 10000);
    });

    test('pixelKernel crops spread before fitting targetBox and preserves non-dithered targetWidth', () {
      // Spread 336x240 split half -> 168x240 (0.70 aspect).
      final src = _makeGradientRgba(336, 240);
      const box = DisplayTargetBox(maxWidth: 160, maxHeight: 100);

      // Dithered recipe with both targetBox and legacy targetWidth: targetBox wins.
      final ditherOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: ImageProcessingRecipe.presetEinkCrispBw,
          cropRect: const NormalizedCropRect(
            left: 0,
            top: 0,
            right: 0.5,
            bottom: 1.0,
          ),
          targetWidth: 160,
          targetBox: box,
        ),
      );
      // 168x240 cropped into 160x100 -> height-limited 100px -> width = (100 * 168/240).round() = 70.
      expect(ditherOut.width, 70);
      expect(ditherOut.height, 100);

      // Non-dithered recipe ignores targetBox and honors targetWidth.
      const nonDitherRecipe = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.none,
      );
      expect(normalizeEffectiveTargetBox(box, nonDitherRecipe), isNull);

      final nonDitherOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: nonDitherRecipe,
          cropRect: const NormalizedCropRect(
            left: 0,
            top: 0,
            right: 0.5,
            bottom: 1.0,
          ),
          targetWidth: 128,
          targetBox: box,
        ),
      );
      // Width matches targetWidth 128, height = (240 * 128 / 168).round() = 183.
      expect(nonDitherOut.width, 128);
      expect(nonDitherOut.height, 183);
    });

    test('cache keys isolate targetBox under dithered recipes and ignore it under non-dithered recipes', () {
      const page = LogicalPageRef(
        sourceKey: 's',
        comicId: 'c',
        chapterEid: 'e',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img0',
      );
      const ditherRecipe = ImageProcessingRecipe.presetEinkCrispBw;
      const nonDitherRecipe = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.none,
      );

      final box1 = const DisplayTargetBox(maxWidth: 900, maxHeight: 1128);
      final box2 = const DisplayTargetBox(maxWidth: 900, maxHeight: 1200);
      final boxCont = const DisplayTargetBox(maxWidth: 790);

      final kBox1 = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: ditherRecipe.cacheKey,
        targetBox: normalizeEffectiveTargetBox(box1, ditherRecipe),
      );
      final kBox2 = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: ditherRecipe.cacheKey,
        targetBox: normalizeEffectiveTargetBox(box2, ditherRecipe),
      );
      final kCont = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: ditherRecipe.cacheKey,
        targetBox: normalizeEffectiveTargetBox(boxCont, ditherRecipe),
      );
      expect({kBox1, kBox2, kCont}.length, 3);

      final provBox1 = LogicalPageImageProvider(
        page: page,
        recipe: ditherRecipe,
        targetBox: box1,
      );
      final provCont = LogicalPageImageProvider(
        page: page,
        recipe: ditherRecipe,
        targetBox: boxCont,
      );
      expect(provBox1.identityKey, contains('box900x1128'));
      expect(provCont.identityKey, contains('box790xinf'));

      final kNonDitherA = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: nonDitherRecipe.cacheKey,
        targetWidth: normalizeEffectiveTargetWidth(900, nonDitherRecipe),
        targetBox: normalizeEffectiveTargetBox(
          const DisplayTargetBox(maxWidth: 733, maxHeight: 1128),
          nonDitherRecipe,
        ),
      );
      final kNonDitherB = ProcessedImageCache.buildKey(
        page: page,
        recipeKey: nonDitherRecipe.cacheKey,
        targetWidth: normalizeEffectiveTargetWidth(900, nonDitherRecipe),
      );
      expect(kNonDitherA, kNonDitherB);

      final provNonDither = LogicalPageImageProvider(
        page: page,
        recipe: nonDitherRecipe,
        targetWidth: 900,
        targetBox: box1,
      );
      expect(provNonDither.identityKey, contains('w960'));
      expect(provNonDither.identityKey, isNot(contains('box')));
    });

    test('remoteAssisted executes locally without calling remote processor when targetBox is active', () async {
      final remote = _FakeRemoteProcessor(available: true);
      final engine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        codec: const FlutterImageCodecAdapter(),
        remoteProcessor: remote,
      );
      final rawBytes = await _makeSolidPng(1600, 1200, 150);
      const page = LogicalPageRef(
        sourceKey: 's',
        comicId: 'c',
        chapterEid: 'e',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img0',
      );
      const box = DisplayTargetBox(maxWidth: 900, maxHeight: 1128);

      final res = await engine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        loadRawBytes: () async => rawBytes,
        mode: ProcessingExecutionMode.remoteAssisted,
        targetWidth: 900,
        targetBox: box,
      );
      expect(remote.callCount, 0);
      expect(res.fromRemote, isFalse);
      expect(res.remoteFallbackDegraded, isFalse);
      expect(res.width, 900);
      expect(res.height, 675);

      // Without targetBox, remoteAssisted still delegates to remote processor.
      final resRemote = await engine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        loadRawBytes: () async => rawBytes,
        mode: ProcessingExecutionMode.remoteAssisted,
        targetWidth: 900,
      );
      expect(remote.callCount, 1);
      expect(resRemote.fromRemote, isTrue);
    });

    test('StableTargetWidthTracker debounces box updates by 300ms', () async {
      final changes = <DisplayTargetBox>[];
      final tracker = StableTargetWidthTracker(
        onStableBoxChanged: changes.add,
      );
      addTearDown(tracker.dispose);

      const b1 = DisplayTargetBox(maxWidth: 800, maxHeight: 600);
      const b2 = DisplayTargetBox(maxWidth: 820, maxHeight: 610);
      const b3 = DisplayTargetBox(maxWidth: 900, maxHeight: 700);

      // First box settles immediately without firing callback.
      expect(tracker.updateBox(b1), b1);
      expect(tracker.stableBox, b1);
      expect(changes, isEmpty);

      // Rapid jitter keeps stableBox pinned to b1 within 300ms window.
      expect(tracker.updateBox(b2), b1);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(tracker.updateBox(b3), b1);
      expect(changes, isEmpty);

      // Wait past 300ms -> commits only latest b3 once.
      await Future<void>.delayed(const Duration(milliseconds: 360));
      expect(tracker.stableBox, b3);
      expect(changes, [b3]);
    });
  });

  group('Stage 2A.6-a Reader regression & pixel ceiling widget tests', () {
    late Directory rootDir;
    String? prevDataPath;
    String? prevCachePath;
    late bool prevAppInit;

    setUpAll(() async {
      prevAppInit = App.isInitialized;
      if (prevAppInit) {
        prevDataPath = App.dataPath;
        prevCachePath = App.cachePath;
      }
      rootDir = Directory.systemTemp.createTempSync('venera_2a6a_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => rootDir.path,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('flutter_memory_info'),
            (call) async => 2 * 1024 * 1024 * 1024,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            (call) async => false,
          );
      App.dataPath = rootDir.path;
      App.cachePath = rootDir.path;
      App.isInitialized = true;
      appdata.settings['eventsEnabled'] = false;

      await HistoryManager().init();
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
      LocalManager().path = rootDir.path;
    });

    tearDownAll(() {
      try {
        LocalManager().dispose();
      } catch (_) {}
      try {
        HistoryManager().close();
      } catch (_) {}
      if (prevDataPath != null) App.dataPath = prevDataPath!;
      if (prevCachePath != null) App.cachePath = prevCachePath!;
      App.isInitialized = prevAppInit;
      if (rootDir.existsSync()) rootDir.deleteSync(recursive: true);
    });

    testWidgets(
      'non-dithered recipe keeps targetWidth (900/1600/1200) and leaves targetBox null across 3 viewports x 2 modes',
      (tester) async {
        final pngBytes = await tester.runAsync(
          () => _makeSolidPng(1200, 1600, 160),
        );
        final sampleFile = File('${rootDir.path}/non_dither_sample.png');
        await tester.runAsync(() => sampleFile.writeAsBytes(pngBytes!));

        const cases = <({Size physSize, double dpr, int expectedWidth})>[
          (physSize: Size(900, 1200), dpr: 2.0, expectedWidth: 900),
          (physSize: Size(1600, 1000), dpr: 1.0, expectedWidth: 1600),
          (physSize: Size(1200, 1200), dpr: 1.5, expectedWidth: 1200),
        ];

        for (final vp in cases) {
          for (final modeWire in [
            'galleryLeftToRight',
            'continuousTopToBottom',
          ]) {
            await app_io.overrideIO(() async {
              tester.view.physicalSize = vp.physSize;
              tester.view.devicePixelRatio = vp.dpr;
              addTearDown(tester.view.reset);

              final caseKey = 'nd_${vp.expectedWidth}_$modeWire';
              appdata.settings['readerMode'] = modeWire;
              appdata.settings['spreadSplitStrategy'] = 0;
              appdata.settings['enablePageAnimation'] = false;
              appdata.settings['processingExecutionMode'] =
                  ProcessingExecutionMode.localOnly.wireName;
              appdata.settings['imageProcessingRecipe'] =
                  const ImageProcessingRecipe(
                    enabled: true,
                    grayscale: true,
                    ditherAlgorithm: DitherAlgorithm.none,
                  ).toJson();

              final source = ComicSource(
                'NDSource',
                caseKey,
                null,
                null,
                null,
                null,
                const [],
                null,
                null,
                null,
                null,
                (cid, eid) async => Res(['file://${sampleFile.path}']),
                null,
                null,
                'nd.js',
                'https://example.com',
                '1.0',
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                null,
                false,
                false,
                null,
                null,
              );
              ComicSourceManager().add(source);
              addTearDown(() => ComicSourceManager().remove(caseKey));

              final history = History.fromMap({
                'type': ComicType.fromKey(caseKey).value,
                'time': DateTime.now().millisecondsSinceEpoch,
                'title': caseKey,
                'subtitle': 'Sub',
                'cover': 'cover',
                'ep': 1,
                'page': 1,
                'id': 'cid_$caseKey',
                'readEpisode': <String>[],
                'maxPage': 1,
              });

              await tester.pumpWidget(
                MaterialApp(
                  builder: (context, c) => WindowFrame(c ?? const SizedBox()),
                  home: Scaffold(
                    body: Reader(
                      type: ComicType.fromKey(caseKey),
                      cid: 'cid_$caseKey',
                      name: caseKey,
                      chapters: const ComicChapters({'1': 'Ch 1'}),
                      history: history,
                      author: 'author',
                      tags: const [],
                    ),
                  ),
                ),
              );

              final readerState = tester.state<ReaderState>(
                find.byType(Reader),
              );
              for (int i = 0;
                  i < 20 && readerState.targetWidthTracker.stableWidth == null;
                  i++) {
                await tester.runAsync(
                  () => Future.delayed(const Duration(milliseconds: 30)),
                );
                await tester.pump(const Duration(milliseconds: 30));
              }

              expect(
                readerState.targetWidthTracker.stableWidth,
                vp.expectedWidth,
              );
              expect(readerState.targetWidthTracker.stableBox, isNull);
              expect(
                readerState.resolveTargetBoxForDisplay(
                  readerState.context,
                  screenImageCount: 1,
                ),
                isNull,
              );
              expect(
                readerState.currentStableTargetBoxForPreload(screen: null),
                isNull,
              );

              final provider = readerState.createLogicalImageProvider(
                imageKey: 'file://${sampleFile.path}',
                rawImageIndex: 0,
                targetWidth: vp.expectedWidth,
              ) as LogicalPageImageProvider;
              expect(provider.targetWidth, vp.expectedWidth);
              expect(provider.targetBox, isNull);

              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(seconds: 2));
            });
          }
        }
      },
    );

    testWidgets(
      'oversized viewport respects kReaderDecodeMaxImagePixels without second decode resize',
      (tester) async {
        // Large 4000x5000 source in oversized 3840x2400 @ 1.5 (5760x3600 physical).
        final bigBytes = await tester.runAsync(
          () => _makeSolidPng(4000, 5000, 140),
        );
        final bigFile = File('${rootDir.path}/oversized_4k.png');
        await tester.runAsync(() => bigFile.writeAsBytes(bigBytes!));

        await app_io.overrideIO(() async {
          tester.view.physicalSize = const Size(5760, 3600);
          tester.view.devicePixelRatio = 1.5;
          addTearDown(tester.view.reset);

          appdata.settings['readerMode'] = 'galleryLeftToRight';
          appdata.settings['spreadSplitStrategy'] = 0;
          appdata.settings['enablePageAnimation'] = false;
          appdata.settings['processingExecutionMode'] =
              ProcessingExecutionMode.localOnly.wireName;
          appdata.settings['imageProcessingRecipe'] =
              ImageProcessingRecipe.presetEinkCrispBw.toJson();

          const srcKey = 'oversized_2a6a';
          final source = ComicSource(
            'OversizedSource',
            srcKey,
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            null,
            null,
            (cid, eid) async => Res(['file://${bigFile.path}']),
            null,
            null,
            'big.js',
            'https://example.com',
            '1.0',
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            false,
            false,
            null,
            null,
          );
          ComicSourceManager().add(source);
          addTearDown(() => ComicSourceManager().remove(srcKey));

          final history = History.fromMap({
            'type': ComicType.fromKey(srcKey).value,
            'time': DateTime.now().millisecondsSinceEpoch,
            'title': 'Oversized',
            'subtitle': 'Sub',
            'cover': 'cover',
            'ep': 1,
            'page': 1,
            'id': 'cid_big',
            'readEpisode': <String>[],
            'maxPage': 1,
          });

          await tester.pumpWidget(
            MaterialApp(
              builder: (context, c) => WindowFrame(c ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  type: ComicType.fromKey(srcKey),
                  cid: 'cid_big',
                  name: 'Oversized',
                  chapters: const ComicChapters({'1': 'Ch 1'}),
                  history: history,
                  author: 'author',
                  tags: const [],
                ),
              ),
            ),
          );

          final readerState = tester.state<ReaderState>(find.byType(Reader));
          RawImage? rawImage;
          for (int i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future.delayed(const Duration(milliseconds: 40)),
            );
            await tester.pump(const Duration(milliseconds: 50));
            for (final el in find.byType(RawImage).evaluate()) {
              final raw = el.widget as RawImage;
              if (raw.image != null) {
                rawImage = raw;
                break;
              }
            }
            if (rawImage != null &&
                readerState.targetWidthTracker.stableBox != null) {
              break;
            }
          }

          expect(rawImage?.image, isNotNull);
          final img = rawImage!.image!;
          final stableBox = readerState.targetWidthTracker.stableBox!;
          final expectedFit = computeDisplayFitSize(
            srcWidth: 4000,
            srcHeight: 5000,
            maxWidth: stableBox.maxWidth,
            maxHeight: stableBox.maxHeight,
          );
          expect(
            img.width * img.height,
            lessThanOrEqualTo(kReaderDecodeMaxImagePixels),
          );
          expect(img.width, expectedFit.width);
          expect(img.height, expectedFit.height);

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 2));
        });
      },
    );
  });
}
