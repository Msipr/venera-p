import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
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
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/io.dart' as app_io;

class _FailingDecodeCodecAdapter implements ImageCodecAdapter {
  const _FailingDecodeCodecAdapter();

  @override
  Future<ImageRgbaData> decodeToRgba(Uint8List encodedBytes) {
    throw StateError('Simulated local decode failure for fallback test');
  }

  @override
  Future<Uint8List> encodeRgbaToPng(ImageRgbaData rgba) {
    throw UnimplementedError();
  }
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

double _measureRawImagePhysicalWidth(WidgetTester tester, double dpr) {
  for (final el in find.byType(RawImage).evaluate()) {
    final raw = el.widget as RawImage;
    final img = raw.image;
    if (img == null) continue;
    final ro = el.renderObject;
    if (ro is! RenderImage || !ro.hasSize || ro.size.isEmpty) continue;
    final imgLogicalSize = Size(
      img.width.toDouble() / raw.scale,
      img.height.toDouble() / raw.scale,
    );
    final fitted = applyBoxFit(
      raw.fit ?? BoxFit.scaleDown,
      imgLogicalSize,
      ro.size,
    );
    final dir = Directionality.maybeOf(el) ?? TextDirection.ltr;
    final sub = raw.alignment
        .resolve(dir)
        .inscribe(fitted.destination, Offset.zero & ro.size);
    final corners = <Offset>[
      ro.localToGlobal(sub.topLeft),
      ro.localToGlobal(sub.topRight),
    ];
    final minX = math.min(corners[0].dx, corners[1].dx);
    final maxX = math.max(corners[0].dx, corners[1].dx);
    return (maxX - minX) * dpr;
  }
  return 0.0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 2A.6-b alignment & image identity unit tests', () {
    test('computePixelAlignedCenterFactors snaps odd slack within 0.5px without altering zero slack', () {
      // Odd slack: outer=884 at origin=8, child=829 -> rawGlobal = 8 + 27.5 = 35.5 -> 36.0
      final fOdd = computePixelAlignedCenterFactors(
        outerOriginPhysicalX: 8.0,
        outerOriginPhysicalY: 8.0,
        outerPhysicalWidth: 884.0,
        outerPhysicalHeight: 1184.0,
        childPhysicalWidth: 829.0,
        childPhysicalHeight: 1184.0,
      );
      final leftPx = 8.0 + ((884.0 - 829.0) * 0.5) * (fOdd.x + 1.0);
      expect(leftPx, 36.0);
      expect(fOdd.y, 0.0);

      // Even slack: outer=884 at origin=8, child=770 -> 0.0 unchanged
      final fEven = computePixelAlignedCenterFactors(
        outerOriginPhysicalX: 8.0,
        outerOriginPhysicalY: 8.0,
        outerPhysicalWidth: 884.0,
        outerPhysicalHeight: 1184.0,
        childPhysicalWidth: 770.0,
        childPhysicalHeight: 1184.0,
      );
      expect(fEven.x, 0.0);
      expect(fEven.y, 0.0);
    });

    test('LogicalPageResult marks isEffectiveDitheredOutput accurately across success, disabled, none, and raw fallback', () async {
      final pngBytes = await _makeSolidPng(200, 300, 150);
      const page = LogicalPageRef(
        sourceKey: 's',
        comicId: 'c',
        chapterEid: 'e',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'img0',
      );
      final cache = ProcessedImageCache();
      final engine = ImageProcessingEngine(
        cache: cache,
        codec: const FlutterImageCodecAdapter(),
      );

      // 1. Dithered fresh + cache hit -> true.
      final resDither = await engine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        loadRawBytes: () async => pngBytes,
        targetBox: const DisplayTargetBox(maxWidth: 180, maxHeight: 280),
      );
      expect(resDither.isEffectiveDitheredOutput, isTrue);

      final resDitherCached = await engine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        loadRawBytes: () async => pngBytes,
        targetBox: const DisplayTargetBox(maxWidth: 180, maxHeight: 280),
      );
      expect(resDitherCached.fromCache, isTrue);
      expect(resDitherCached.isEffectiveDitheredOutput, isTrue);

      // 2. Tone-only (DitherAlgorithm.none) -> false.
      final resNonDither = await engine.processLogicalPage(
        page: page,
        recipe: const ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          ditherAlgorithm: DitherAlgorithm.none,
        ),
        loadRawBytes: () async => pngBytes,
      );
      expect(resNonDither.isEffectiveDitheredOutput, isFalse);

      // 3. Disabled recipe passthrough -> false.
      final resDisabled = await engine.processLogicalPage(
        page: page,
        recipe: const ImageProcessingRecipe(enabled: false),
        loadRawBytes: () async => pngBytes,
      );
      expect(resDisabled.isEffectiveDitheredOutput, isFalse);

      // 4. Local processing failure -> returns raw original bytes with isEffectiveDitheredOutput == false.
      final failingEngine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        codec: const _FailingDecodeCodecAdapter(),
      );
      final resFallback = await failingEngine.processLogicalPage(
        page: page,
        recipe: ImageProcessingRecipe.presetEinkCrispBw,
        loadRawBytes: () async => pngBytes,
        targetBox: const DisplayTargetBox(maxWidth: 180, maxHeight: 280),
      );
      expect(resFallback.fallbackUsed, isTrue);
      expect(resFallback.width, 0);
      expect(resFallback.isEffectiveDitheredOutput, isFalse);
      expect(resFallback.bytes, pngBytes);
    });
  });

  group('Stage 2A.6-b ComicImage, identity fallback, low-res, and user zoom tests', () {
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
      rootDir = Directory.systemTemp.createTempSync('venera_2a6b_');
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
      'ComicImage switches to FilterQuality.none only on actual dithered output and stays medium on raw fallback or non-dithered',
      (tester) async {
        final pngBytes = await tester.runAsync(() => _makeSolidPng(200, 300, 150));
        const page = LogicalPageRef(
          sourceKey: 's_ci',
          comicId: 'c_ci',
          chapterEid: 'e_ci',
          chapterIndex: 1,
          rawImageIndex: 0,
          rawPage1Based: 1,
          imageKey: 'img_ci',
        );

        final ditherEngine = ImageProcessingEngine(
          cache: ProcessedImageCache(),
          codec: const FlutterImageCodecAdapter(),
        );
        final fallbackEngine = ImageProcessingEngine(
          cache: ProcessedImageCache(),
          codec: const _FailingDecodeCodecAdapter(),
        );

        // Case A: Actual dithered result with preferCrispDither=true -> FilterQuality.none
        final providerDither = LogicalPageImageProvider(
          page: page,
          recipe: ImageProcessingRecipe.presetEinkCrispBw,
          engine: ditherEngine,
          customRawLoader: () async => pngBytes!,
          targetBox: const DisplayTargetBox(maxWidth: 200, maxHeight: 300),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                height: 300,
                child: ComicImage(
                  image: providerDither,
                  preferCrispDither: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        );
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 25)));
          await tester.pump();
          if (find.byType(RawImage).evaluate().isNotEmpty &&
              tester.widget<RawImage>(find.byType(RawImage)).image != null) {
            break;
          }
        }
        expect(
          tester.renderObject<RenderImage>(find.byType(RawImage)).filterQuality,
          FilterQuality.none,
        );

        // Case B: Raw original fallback (even though recipe requests dithered!) -> FilterQuality.medium
        final providerFallback = LogicalPageImageProvider(
          page: const LogicalPageRef(
            sourceKey: 's_ci',
            comicId: 'c_ci',
            chapterEid: 'e_ci',
            chapterIndex: 1,
            rawImageIndex: 1,
            rawPage1Based: 2,
            imageKey: 'img_fb',
          ),
          recipe: ImageProcessingRecipe.presetEinkCrispBw,
          engine: fallbackEngine,
          customRawLoader: () async => pngBytes!,
          targetBox: const DisplayTargetBox(maxWidth: 200, maxHeight: 300),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                height: 300,
                child: ComicImage(
                  image: providerFallback,
                  preferCrispDither: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        );
        for (int i = 0; i < 20; i++) {
          await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 25)));
          await tester.pump();
          if (find.byType(RawImage).evaluate().isNotEmpty &&
              tester.widget<RawImage>(find.byType(RawImage)).image != null) {
            break;
          }
        }
        expect(
          tester.renderObject<RenderImage>(find.byType(RawImage)).filterQuality,
          FilterQuality.medium,
        );

        // Case C: Dithered result with preferCrispDither=false (e.g. uncovered mode) -> FilterQuality.medium
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 200,
                height: 300,
                child: ComicImage(
                  image: providerDither,
                  preferCrispDither: false,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(
          tester.renderObject<RenderImage>(find.byType(RawImage)).filterQuality,
          FilterQuality.medium,
        );
      },
    );

    testWidgets(
      'Non-dithered recipe in Reader keeps FilterQuality.medium and original targetWidth across Gallery and Continuous',
      (tester) async {
        final pngBytes = await tester.runAsync(() => _makeSolidPng(1625, 2500, 150));
        final file = File('${rootDir.path}/nd_2a6b.png');
        await tester.runAsync(() => file.writeAsBytes(pngBytes!));

        for (final modeWire in ['galleryLeftToRight', 'continuousTopToBottom']) {
          await app_io.overrideIO(() async {
            tester.view.physicalSize = const Size(900, 1200);
            tester.view.devicePixelRatio = 2.0;
            addTearDown(tester.view.reset);

            final key = 'nd2a6b_$modeWire';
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
              'ND2a6b',
              key,
              null,
              null,
              null,
              null,
              const [],
              null,
              null,
              null,
              null,
              (cid, eid) async => Res(['file://${file.path}']),
              null,
              null,
              'nd2a6b.js',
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
            addTearDown(() => ComicSourceManager().remove(key));

            final history = History.fromMap({
              'type': ComicType.fromKey(key).value,
              'time': DateTime.now().millisecondsSinceEpoch,
              'title': key,
              'subtitle': 'Sub',
              'cover': 'cover',
              'ep': 1,
              'page': 1,
              'id': 'cid_$key',
              'readEpisode': <String>[],
              'maxPage': 1,
            });

            await tester.pumpWidget(
              MaterialApp(
                builder: (context, c) => WindowFrame(c ?? const SizedBox()),
                home: Scaffold(
                  body: Reader(
                    type: ComicType.fromKey(key),
                    cid: 'cid_$key',
                    name: key,
                    chapters: const ComicChapters({'1': 'Ch 1'}),
                    history: history,
                    author: 'author',
                    tags: const [],
                  ),
                ),
              ),
            );

            final readerState = tester.state<ReaderState>(find.byType(Reader));
            for (int i = 0; i < 40; i++) {
              await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
              await tester.pump(const Duration(milliseconds: 30));
              if (find.byType(RawImage).evaluate().isNotEmpty &&
                  tester.widget<RawImage>(find.byType(RawImage)).image != null &&
                  readerState.targetWidthTracker.stableWidth != null) {
                break;
              }
            }

            expect(readerState.targetWidthTracker.stableWidth, 900);
            expect(readerState.targetWidthTracker.stableBox, isNull);
            final ro = tester.renderObject<RenderImage>(find.byType(RawImage).first);
            expect(ro.filterQuality, FilterQuality.medium);

            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 2));
          });
        }
      },
    );

    testWidgets(
      'Disabled processing recipe in Reader keeps FilterQuality.medium',
      (tester) async {
        final pngBytes = await tester.runAsync(() => _makeSolidPng(1625, 2500, 150));
        final file = File('${rootDir.path}/disabled_2a6b.png');
        await tester.runAsync(() => file.writeAsBytes(pngBytes!));

        await app_io.overrideIO(() async {
          tester.view.physicalSize = const Size(900, 1200);
          tester.view.devicePixelRatio = 2.0;
          addTearDown(tester.view.reset);

          const key = 'dis_2a6b';
          appdata.settings['readerMode'] = 'galleryLeftToRight';
          appdata.settings['spreadSplitStrategy'] = 0;
          appdata.settings['enablePageAnimation'] = false;
          appdata.settings['imageProcessingRecipe'] =
              const ImageProcessingRecipe(
                enabled: false,
                ditherAlgorithm: DitherAlgorithm.floydSteinberg,
              ).toJson();

          final source = ComicSource(
            'Dis2a6b',
            key,
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            null,
            null,
            (cid, eid) async => Res(['file://${file.path}']),
            null,
            null,
            'dis2a6b.js',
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
          addTearDown(() => ComicSourceManager().remove(key));

          final history = History.fromMap({
            'type': ComicType.fromKey(key).value,
            'time': DateTime.now().millisecondsSinceEpoch,
            'title': key,
            'subtitle': 'Sub',
            'cover': 'cover',
            'ep': 1,
            'page': 1,
            'id': 'cid_$key',
            'readEpisode': <String>[],
            'maxPage': 1,
          });

          await tester.pumpWidget(
            MaterialApp(
              builder: (context, c) => WindowFrame(c ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  type: ComicType.fromKey(key),
                  cid: 'cid_$key',
                  name: key,
                  chapters: const ComicChapters({'1': 'Ch 1'}),
                  history: history,
                  author: 'author',
                  tags: const [],
                ),
              ),
            ),
          );

          for (int i = 0; i < 40; i++) {
            await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
            await tester.pump(const Duration(milliseconds: 30));
            if (find.byType(RawImage).evaluate().isNotEmpty &&
                tester.widget<RawImage>(find.byType(RawImage)).image != null) {
              break;
            }
          }

          final ro = tester.renderObject<RenderImage>(find.byType(RawImage).first);
          expect(ro.filterQuality, FilterQuality.medium);

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 2));
        });
      },
    );

    testWidgets(
      'Low-resolution source (500x700) does not upscale in kernel and preserves Gallery contained fit with FilterQuality.none',
      (tester) async {
        final lowBytes = await tester.runAsync(() => _makeSolidPng(500, 700, 150));
        final lowFile = File('${rootDir.path}/lowres_500.png');
        await tester.runAsync(() => lowFile.writeAsBytes(lowBytes!));

        await app_io.overrideIO(() async {
          tester.view.physicalSize = const Size(900, 1200);
          tester.view.devicePixelRatio = 2.0;
          addTearDown(tester.view.reset);

          const key = 'lowres_2a6b';
          appdata.settings['readerMode'] = 'galleryLeftToRight';
          appdata.settings['spreadSplitStrategy'] = 0;
          appdata.settings['enablePageAnimation'] = false;
          appdata.settings['processingExecutionMode'] =
              ProcessingExecutionMode.localOnly.wireName;
          appdata.settings['imageProcessingRecipe'] =
              ImageProcessingRecipe.presetEinkCrispBw.toJson();

          final source = ComicSource(
            'LowResSrc',
            key,
            null,
            null,
            null,
            null,
            const [],
            null,
            null,
            null,
            null,
            (cid, eid) async => Res(['file://${lowFile.path}']),
            null,
            null,
            'low.js',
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
          addTearDown(() => ComicSourceManager().remove(key));

          final history = History.fromMap({
            'type': ComicType.fromKey(key).value,
            'time': DateTime.now().millisecondsSinceEpoch,
            'title': 'LowRes',
            'subtitle': 'Sub',
            'cover': 'cover',
            'ep': 1,
            'page': 1,
            'id': 'cid_low',
            'readEpisode': <String>[],
            'maxPage': 1,
          });

          await tester.pumpWidget(
            MaterialApp(
              builder: (context, c) => WindowFrame(c ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  type: ComicType.fromKey(key),
                  cid: 'cid_low',
                  name: 'LowRes',
                  chapters: const ComicChapters({'1': 'Ch 1'}),
                  history: history,
                  author: 'author',
                  tags: const [],
                ),
              ),
            ),
          );

          for (int i = 0; i < 40; i++) {
            await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
            await tester.pump(const Duration(milliseconds: 30));
            if (find.byType(RawImage).evaluate().isNotEmpty &&
                tester.widget<RawImage>(find.byType(RawImage)).image != null &&
                tester.renderObject<RenderImage>(find.byType(RawImage).first).filterQuality ==
                    FilterQuality.none) {
              break;
            }
          }

          final raw = tester.widget<RawImage>(find.byType(RawImage).first);
          final ro = tester.renderObject<RenderImage>(find.byType(RawImage).first);
          // Kernel did not upscale 500x700; Gallery contained fit fills 1184px viewport height.
          expect(raw.image!.width, 500);
          expect(raw.image!.height, 700);
          expect(ro.filterQuality, FilterQuality.none);
          final renderedPhysW = _measureRawImagePhysicalWidth(tester, 2.0);
          // Contained scale: 1184 * (500/700) = 845.714px (not forced down to 500px).
          expect(renderedPhysW, closeTo(1184.0 * 500.0 / 700.0, 1.0));

          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 2));
        });
      },
    );

    testWidgets(
      'User zoom remains functional under FilterQuality.none in both Gallery and Continuous modes',
      (tester) async {
        final pngBytes = await tester.runAsync(() => _makeSolidPng(1680, 2400, 150));
        final file = File('${rootDir.path}/zoom_2a6b.png');
        await tester.runAsync(() => file.writeAsBytes(pngBytes!));

        for (final modeWire in ['galleryLeftToRight', 'continuousTopToBottom']) {
          await app_io.overrideIO(() async {
            tester.view.physicalSize = const Size(900, 1200);
            tester.view.devicePixelRatio = 2.0;
            addTearDown(tester.view.reset);

            final key = 'zoom_$modeWire';
            appdata.settings['readerMode'] = modeWire;
            appdata.settings['spreadSplitStrategy'] = 0;
            appdata.settings['enablePageAnimation'] = false;
            appdata.settings['processingExecutionMode'] =
                ProcessingExecutionMode.localOnly.wireName;
            appdata.settings['imageProcessingRecipe'] =
                ImageProcessingRecipe.presetEinkCrispBw.toJson();

            final source = ComicSource(
              'ZoomSrc',
              key,
              null,
              null,
              null,
              null,
              const [],
              null,
              null,
              null,
              null,
              (cid, eid) async => Res(['file://${file.path}']),
              null,
              null,
              'zoom.js',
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
            addTearDown(() => ComicSourceManager().remove(key));

            final history = History.fromMap({
              'type': ComicType.fromKey(key).value,
              'time': DateTime.now().millisecondsSinceEpoch,
              'title': key,
              'subtitle': 'Sub',
              'cover': 'cover',
              'ep': 1,
              'page': 1,
              'id': 'cid_$key',
              'readEpisode': <String>[],
              'maxPage': 1,
            });

            await tester.pumpWidget(
              MaterialApp(
                builder: (context, c) => WindowFrame(c ?? const SizedBox()),
                home: Scaffold(
                  body: Reader(
                    type: ComicType.fromKey(key),
                    cid: 'cid_$key',
                    name: key,
                    chapters: const ComicChapters({'1': 'Ch 1'}),
                    history: history,
                    author: 'author',
                    tags: const [],
                  ),
                ),
              ),
            );

            for (int i = 0; i < 40; i++) {
              await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
              await tester.pump(const Duration(milliseconds: 30));
              if (find.byType(RawImage).evaluate().isNotEmpty &&
                  tester.widget<RawImage>(find.byType(RawImage)).image != null &&
                  tester.renderObject<RenderImage>(find.byType(RawImage).first).filterQuality ==
                      FilterQuality.none) {
                break;
              }
            }

            final beforeW = _measureRawImagePhysicalWidth(tester, 2.0);
            expect(beforeW, closeTo(829.0, 0.01));

            final pv = tester.widget<PhotoView>(find.byType(PhotoView).first);
            expect(pv.controller?.scale, isNotNull);
            pv.controller!.scale = pv.controller!.scale! * 2.0;
            await tester.pump();
            await tester.pump();

            final afterW = _measureRawImagePhysicalWidth(tester, 2.0);
            expect(afterW, closeTo(beforeW * 2.0, 0.5));

            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 2));
          });
        }
      },
    );
  });
}
