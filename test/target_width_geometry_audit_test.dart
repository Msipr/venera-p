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
import 'package:venera/foundation/image_processing/image_codec.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/io.dart' as app_io;

class _ViewportSpec {
  const _ViewportSpec({
    required this.label,
    required this.physicalSize,
    required this.dpr,
  });

  final String label;
  final Size physicalSize;
  final double dpr;
}

class _PageSpec {
  const _PageSpec({
    required this.label,
    required this.width,
    required this.height,
    this.enableSplit = false,
  });

  final String label;
  final int width;
  final int height;
  final bool enableSplit;
}

class _RenderedRectMeasurement {
  const _RenderedRectMeasurement({
    required this.renderObjectType,
    required this.physLeft,
    required this.physTop,
    required this.actualPhysicalWidth,
    required this.actualPhysicalHeight,
    required this.filterQuality,
    required this.decodedWidth,
    required this.decodedHeight,
    required this.photoViewScale,
  });

  final String renderObjectType;
  final double physLeft;
  final double physTop;
  final double actualPhysicalWidth;
  final double actualPhysicalHeight;
  final FilterQuality filterQuality;
  final int decodedWidth;
  final int decodedHeight;
  final double? photoViewScale;
}

Future<Uint8List> _makeSolidPng(int width, int height, int shade) async {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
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

_RenderedRectMeasurement? _measureRenderedPageRect(
  WidgetTester tester, {
  required Size logicalViewport,
  required double dpr,
}) {
  final pageImageHosts = <Finder>[
    find.descendant(
      of: find.byType(ComicImage),
      matching: find.byType(RawImage),
    ),
    find.descendant(
      of: find.byType(PhotoView),
      matching: find.byType(RawImage),
    ),
  ];
  for (final rawFinder in pageImageHosts) {
    for (final element in rawFinder.evaluate()) {
      final raw = element.widget as RawImage;
      final img = raw.image;
      if (img == null) continue;
      final ro = element.renderObject;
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
      final dir = Directionality.maybeOf(element) ?? TextDirection.ltr;
      final localSubRect = raw.alignment.resolve(dir).inscribe(
        fitted.destination,
        Offset.zero & ro.size,
      );

      final corners = <Offset>[
        ro.localToGlobal(localSubRect.topLeft),
        ro.localToGlobal(localSubRect.topRight),
        ro.localToGlobal(localSubRect.bottomRight),
        ro.localToGlobal(localSubRect.bottomLeft),
      ];
      final minX = corners.map((c) => c.dx).reduce(math.min);
      final maxX = corners.map((c) => c.dx).reduce(math.max);
      final minY = corners.map((c) => c.dy).reduce(math.min);
      final maxY = corners.map((c) => c.dy).reduce(math.max);
      final centerX = (minX + maxX) * 0.5;
      final centerY = (minY + maxY) * 0.5;
      if (centerX < -1 ||
          centerX > logicalViewport.width + 1 ||
          centerY < -1 ||
          centerY > logicalViewport.height + 1) {
        continue;
      }

      final pv = element.findAncestorWidgetOfExactType<PhotoView>();
      return _RenderedRectMeasurement(
        renderObjectType: 'RenderImage',
        physLeft: minX * dpr,
        physTop: minY * dpr,
        actualPhysicalWidth: (maxX - minX) * dpr,
        actualPhysicalHeight: (maxY - minY) * dpr,
        filterQuality: ro.filterQuality,
        decodedWidth: img.width,
        decodedHeight: img.height,
        photoViewScale: pv?.controller?.scale,
      );
    }
  }

  // Fallback check for _CroppedComicImagePainter ONLY (ignore CircularProgressIndicatorPainter).
  final customPaintFinder = find.descendant(
    of: find.byType(ComicImage),
    matching: find.byType(CustomPaint),
  );
  for (final element in customPaintFinder.evaluate()) {
    final comicImage = element.findAncestorWidgetOfExactType<ComicImage>();
    if (comicImage == null) continue;
    final cp = element.widget as CustomPaint;
    if (cp.painter == null ||
        !cp.painter.runtimeType.toString().contains('Cropped')) {
      continue;
    }
    final ro = element.renderObject;
    if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) continue;
    final corners = <Offset>[
      ro.localToGlobal(Offset.zero),
      ro.localToGlobal(Offset(ro.size.width, 0)),
      ro.localToGlobal(Offset(ro.size.width, ro.size.height)),
      ro.localToGlobal(Offset(0, ro.size.height)),
    ];
    final minX = corners.map((c) => c.dx).reduce(math.min);
    final maxX = corners.map((c) => c.dx).reduce(math.max);
    final minY = corners.map((c) => c.dy).reduce(math.min);
    final maxY = corners.map((c) => c.dy).reduce(math.max);
    final pv = element.findAncestorWidgetOfExactType<PhotoView>();
    return _RenderedRectMeasurement(
      renderObjectType: 'RenderCustomPaint(${cp.painter.runtimeType})',
      physLeft: minX * dpr,
      physTop: minY * dpr,
      actualPhysicalWidth: (maxX - minX) * dpr,
      actualPhysicalHeight: (maxY - minY) * dpr,
      filterQuality: comicImage.filterQuality,
      decodedWidth: 0,
      decodedHeight: 0,
      photoViewScale: pv?.controller?.scale,
    );
  }

  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory rootDir;
  late Map<String, String> pngPaths;
  String? prevDataPath;
  String? prevCachePath;
  late bool prevAppInit;

  setUpAll(() async {
    prevAppInit = App.isInitialized;
    if (prevAppInit) {
      prevDataPath = App.dataPath;
      prevCachePath = App.cachePath;
    }
    rootDir = Directory.systemTemp.createTempSync('venera_width_audit_');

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

    // Generate the 4 geometry PNGs once for the audit matrix:
    // 0.65 (1625x2500), 0.70 (1680x2400), split 0.70 (3360x2400), 1.40 (2240x1600),
    // plus a small 1:2 (400x800) PNG for self-check tests.
    final specs = <String, (int w, int h)>{
      '0.65': (1625, 2500),
      '0.70': (1680, 2400),
      'split_0.70': (3360, 2400),
      '1.40': (2240, 1600),
      'selfcheck_0.5': (400, 800),
    };
    pngPaths = <String, String>{};
    for (final e in specs.entries) {
      final f = File('${rootDir.path}/${e.key}.png');
      await f.writeAsBytes(await _makeSolidPng(e.value.$1, e.value.$2, 160));
      pngPaths[e.key] = f.path;
    }
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      HistoryManager().close();
    } catch (_) {}
    if (prevDataPath != null) {
      App.dataPath = prevDataPath!;
    }
    if (prevCachePath != null) {
      App.cachePath = prevCachePath!;
    }
    App.isInitialized = prevAppInit;
    if (rootDir.existsSync()) {
      rootDir.deleteSync(recursive: true);
    }
  });

  Future<void> mountAndMeasure({
    required WidgetTester tester,
    required _ViewportSpec viewport,
    required _PageSpec pageSpec,
    required String readerModeWire,
    required String caseId,
  }) async {
    return app_io.overrideIO(() async {
    tester.view.physicalSize = viewport.physicalSize;
    tester.view.devicePixelRatio = viewport.dpr;
    addTearDown(tester.view.reset);

    final runCacheDir = Directory('${rootDir.path}/cache_$caseId');
    runCacheDir.createSync(recursive: true);
    App.cachePath = runCacheDir.path;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();

    appdata.settings['readerMode'] = readerModeWire;
    appdata.settings['spreadSplitStrategy'] = pageSpec.enableSplit ? 1 : 0;
    appdata.settings['spreadSplitOrder'] = 0;
    appdata.settings['spreadSplitOffset'] = 0.0;
    appdata.settings['spreadSplitAspectRatioThreshold'] = 1.2;
    appdata.settings['enablePageAnimation'] = false;
    appdata.settings['processingExecutionMode'] =
        ProcessingExecutionMode.localOnly.wireName;
    appdata.settings['imageProcessingRecipe'] =
        ImageProcessingRecipe.presetEinkCrispBw.toJson();

    final sourceKey = 'audit_src_$caseId';
    final imgKey = pageSpec.label;
    final filePath = pngPaths[imgKey]!;
    final source = ComicSource(
      'AuditSource', // 1 name
      sourceKey, // 2 key
      null, // 3 account
      null, // 4 categoryData
      null, // 5 categoryComicsData
      null, // 6 favoriteData
      const [], // 7 explorePages
      null, // 8 searchPageData
      null, // 9 settings
      null, // 10 loadComicInfo
      null, // 11 loadComicThumbnail
      (cid, eid) async => Res(['file://$filePath']), // 12 loadComicPages
      null, // 13 getImageLoadingConfig
      null, // 14 getThumbnailLoadingConfig
      'audit.js', // 15 filePath
      'https://example.com', // 16 url
      '1.0', // 17 version
      null, // 18 commentsLoader
      null, // 19 sendCommentFunc
      null, // 20 chapterCommentsLoader
      null, // 21 sendChapterCommentFunc
      null, // 22 likeOrUnlikeComic
      null, // 23 voteCommentFunc
      null, // 24 likeCommentFunc
      null, // 25 idMatcher
      null, // 26 translations
      null, // 27 handleClickTagEvent
      null, // 28 onTagSuggestionSelected
      null, // 29 linkHandler
      false, // 30 enableTagsSuggestions
      false, // 31 enableTagsTranslate
      null, // 32 starRatingFunc
      null, // 33 archiveDownloader
    );
    ComicSourceManager().add(source);
    addTearDown(() {
      ComicSourceManager().remove(sourceKey);
      App.cachePath = rootDir.path;
      if (runCacheDir.existsSync()) {
        runCacheDir.deleteSync(recursive: true);
      }
    });

    final history = History.fromMap({
      'type': ComicType.fromKey(sourceKey).value,
      'time': DateTime.now().millisecondsSinceEpoch,
      'title': 'Audit $caseId',
      'subtitle': 'Sub',
      'cover': 'cover',
      'ep': 1,
      'page': 1,
      'id': 'cid_$caseId',
      'readEpisode': <String>[],
      'maxPage': 1,
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, c) => WindowFrame(c ?? const SizedBox()),
        home: Scaffold(
          body: Reader(
            type: ComicType.fromKey(sourceKey),
            cid: 'cid_$caseId',
            name: 'Audit $caseId',
            chapters: const ComicChapters({'1': 'Ch 1'}),
            history: history,
            author: 'author',
            tags: const [],
          ),
        ),
      ),
    );

    final readerState = tester.state<ReaderState>(find.byType(Reader));
    final logicalVp = Size(
      viewport.physicalSize.width / viewport.dpr,
      viewport.physicalSize.height / viewport.dpr,
    );

    // Wait for chapter load, spread split probing (when enabled), stableWidth, and image decode.
    _RenderedRectMeasurement? measured;
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 50));

      final splitReady =
          !pageSpec.enableSplit || readerState.visibleScreenCount >= 2;
      if (!splitReady) continue;

      measured = _measureRenderedPageRect(
        tester,
        logicalViewport: logicalVp,
        dpr: viewport.dpr,
      );
      final cropShapeReady =
          !pageSpec.enableSplit ||
          (measured != null && measured.decodedHeight > measured.decodedWidth);
      if (measured != null &&
          cropShapeReady &&
          readerState.targetWidthTracker.stableWidth != null &&
          readerState.targetWidthTracker.stableBox != null) {
        break;
      }
    }

    // Wait an extra 400ms to ensure 300ms debounce in StableTargetWidthTracker has fully settled.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    measured = _measureRenderedPageRect(
      tester,
      logicalViewport: logicalVp,
      dpr: viewport.dpr,
    );

    final stableWidth = readerState.targetWidthTracker.stableWidth;
    final stableBox = readerState.targetWidthTracker.stableBox;
    expect(stableWidth, isNotNull, reason: 'stableWidth should settle for $caseId');
    expect(stableBox, isNotNull, reason: 'stableBox should settle for $caseId');
    expect(measured, isNotNull, reason: 'Rendered image rect missing for $caseId');

    final diffPx = measured!.decodedWidth - measured.actualPhysicalWidth;
    final diffPct = (diffPx / measured.actualPhysicalWidth) * 100.0;
    final ratio = measured.actualPhysicalWidth / measured.decodedWidth;
    final outerBox = tester.renderObject<RenderBox>(find.byType(Reader));
    final errLeft = (measured.physLeft - measured.physLeft.roundToDouble()).abs();
    final errTop = (measured.physTop - measured.physTop.roundToDouble()).abs();
    final errW = (measured.actualPhysicalWidth -
            measured.actualPhysicalWidth.roundToDouble())
        .abs();
    final errH = (measured.actualPhysicalHeight -
            measured.actualPhysicalHeight.roundToDouble())
        .abs();

    final double theoreticalLogicalW;
    if (readerModeWire == 'continuousTopToBottom') {
      final rawColW = (appdata.settings['limitImageWidth'] == true &&
              outerBox.size.width / outerBox.size.height > 0.7)
          ? outerBox.size.height * 0.7
          : outerBox.size.width;
      theoreticalLogicalW = rawColW;
    } else {
      theoreticalLogicalW = outerBox.size.width;
    }
    final theoreticalPhysW = theoreticalLogicalW * viewport.dpr;
    final theoreticalPhysH = outerBox.size.height * viewport.dpr;

    if (pageSpec.enableSplit) {
      expect(
        readerState.visibleScreenCount,
        greaterThanOrEqualTo(2),
        reason:
            'Spread split did not produce half-pages for $caseId: visible=${readerState.visibleScreenCount}, decisions=${readerState.spreadSplitController.splitDecisions}, sizes=${readerState.spreadSplitController.imageSizes}',
      );
    }

    // ignore: avoid_print
    print(
      '[AUDIT_ROW] case=$caseId | mode=$readerModeWire | '
      'vp=${viewport.physicalSize.width.toInt()}x${viewport.physicalSize.height.toInt()}@${viewport.dpr} '
      '(readerOuter=${outerBox.size.width.toStringAsFixed(1)}x${outerBox.size.height.toStringAsFixed(1)}dp, '
      'limitImageWidth=${appdata.settings['limitImageWidth']}, '
      'visibleScreens=${readerState.visibleScreenCount}) | '
      'layoutCalc=${theoreticalPhysW.toStringAsFixed(2)}x${theoreticalPhysH.toStringAsFixed(2)} | '
      'stableBox=${stableBox!.cacheSegment} | '
      'bitmap=${measured.decodedWidth}x${measured.decodedHeight} | '
      'physRect=(left=${measured.physLeft.toStringAsFixed(3)},top=${measured.physTop.toStringAsFixed(3)},w=${measured.actualPhysicalWidth.toStringAsFixed(3)},h=${measured.actualPhysicalHeight.toStringAsFixed(3)}) | '
      'alignErr=(l=${errLeft.toStringAsFixed(4)},t=${errTop.toStringAsFixed(4)},w=${errW.toStringAsFixed(4)},h=${errH.toStringAsFixed(4)}) | '
      'diffPx=${diffPx.toStringAsFixed(3)} (${diffPct.toStringAsFixed(3)}%) | '
      'ratio=${ratio.toStringAsFixed(4)} | '
      'initScale=${measured.photoViewScale?.toStringAsFixed(4) ?? 'n/a'} | '
      'renderObj=${measured.renderObjectType} | '
      'filterQuality=${measured.filterQuality}',
    );

    expect(
      measured.filterQuality,
      FilterQuality.none,
      reason: 'Dithered output in covered mode must use FilterQuality.none for $caseId',
    );
    expect(
      ratio,
      closeTo(1.0, 1e-4),
      reason: 'Expected 1:1 physical pixel scaling in $caseId, got ratio=$ratio',
    );
    expect(errLeft, lessThan(1e-3), reason: 'Non-integer physLeft=${measured.physLeft} in $caseId');
    expect(errTop, lessThan(1e-3), reason: 'Non-integer physTop=${measured.physTop} in $caseId');
    expect(errW, lessThan(1e-3), reason: 'Non-integer physW=${measured.actualPhysicalWidth} in $caseId');
    expect(errH, lessThan(1e-3), reason: 'Non-integer physH=${measured.actualPhysicalHeight} in $caseId');

    expect(
      diffPx.abs(),
      lessThanOrEqualTo(1.0),
      reason:
          'Dithered bitmap width mismatch in $caseId: bitmapW=${measured.decodedWidth}, actualPhysW=${measured.actualPhysicalWidth.toStringAsFixed(2)} (diff=${diffPx.toStringAsFixed(2)})',
    );

    if (readerModeWire == 'continuousTopToBottom' && !pageSpec.enableSplit) {
      final expectedContinuousLogicalW =
          (appdata.settings['limitImageWidth'] == true &&
                  outerBox.size.width / outerBox.size.height > 0.7)
              ? outerBox.size.height * 0.7
              : outerBox.size.width;
      expect(
        (expectedContinuousLogicalW * viewport.dpr - measured.actualPhysicalWidth)
            .abs(),
        lessThanOrEqualTo(2.0),
        reason:
            'continuousTopToBottom width mismatch in $caseId: expected=${expectedContinuousLogicalW * viewport.dpr} actual=${measured.actualPhysicalWidth}',
      );
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    });
  }

  group('Measurement self-checks across Transform & BoxFit', () {
    testWidgets('self-check: PhotoView Transform/BoxFit contained height-limited measurement vs logical box size', (tester) async {
      // Viewport 1200x600 physical @ dpr=2.0 -> 600x300 logical; 1:2 page (400x800).
      // Container height constrains height <= 300dp (with 36dp WindowFrame bar -> 264dp),
      // so displayed width must equal displayedHeight * 0.5, NOT 600dp!
      tester.view.physicalSize = const Size(1200, 600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final ctrl = PhotoViewController();
      addTearDown(ctrl.dispose);
      final pngFile = File(pngPaths['selfcheck_0.5']!);
      final codec = const FlutterImageCodecAdapter();
      final rgba = await tester.runAsync(() async => codec.decodeToRgba(await pngFile.readAsBytes()));
      expect(rgba, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 300,
              child: PhotoView.customChild(
                controller: ctrl,
                childSize: const Size(400, 800),
                initialScale: PhotoViewComputedScale.contained,
                child: SizedBox(
                  width: 400,
                  height: 800,
                  child: Center(
                    child: CustomPaint(
                      size: const Size(400, 800),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // Contained scale inside 600x300 for 400x800 child is 300/800 = 0.375 -> width 150dp (300px).
      final ro = tester.renderObject<RenderBox>(find.byType(CustomPaint).last);
      final p0 = ro.localToGlobal(Offset.zero);
      final p1 = ro.localToGlobal(Offset(ro.size.width, 0));
      final physW1 = (p1.dx - p0.dx) * 2.0;
      expect(physW1, closeTo(300.0, 0.5));

      // Zoom 2x via PhotoViewController -> Transform scale doubles rendered global width to 600px.
      ctrl.scale = ctrl.scale! * 2.0;
      await tester.pump();
      await tester.pump();
      final p0Zoom = ro.localToGlobal(Offset.zero);
      final p1Zoom = ro.localToGlobal(Offset(ro.size.width, 0));
      final physWZoom = (p1Zoom.dx - p0Zoom.dx) * 2.0;
      expect(physWZoom, closeTo(600.0, 0.5));
    });

    testWidgets('self-check: RenderImage applyBoxFit + localToGlobal matches height-limited aspect', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      // 400x800 image in BoxFit.contain inside 600x400 logical box -> drawn rect is 200x400 logical = 400x800 physical.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                height: 400,
                child: Image.file(
                  File(pngPaths['selfcheck_0.5']!),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
        if (find.byType(RawImage).evaluate().isNotEmpty &&
            tester.widget<RawImage>(find.byType(RawImage)).image != null) {
          break;
        }
      }

      final el = find.byType(RawImage).evaluate().first;
      final raw = el.widget as RawImage;
      final ro = el.renderObject! as RenderImage;
      final fitted = applyBoxFit(
        raw.fit!,
        Size(raw.image!.width.toDouble(), raw.image!.height.toDouble()),
        ro.size,
      );
      final sub = Alignment.center.inscribe(fitted.destination, Offset.zero & ro.size);
      final gW = (ro.localToGlobal(sub.topRight).dx - ro.localToGlobal(sub.topLeft).dx) * 2.0;
      expect(ro.size.width, 600.0); // Outer RenderBox stretches to full 600dp width
      expect(gW, closeTo(400.0, 0.5)); // Actual bitmap rect is 200dp * 2.0 = 400px
    });
  });

  const viewports = <_ViewportSpec>[
    _ViewportSpec(
      label: 'portrait_0.75',
      physicalSize: Size(900, 1200),
      dpr: 2.0,
    ),
    _ViewportSpec(
      label: 'desktop_1.60',
      physicalSize: Size(1600, 1000),
      dpr: 1.0,
    ),
    _ViewportSpec(
      label: 'square_1.00',
      physicalSize: Size(1200, 1200),
      dpr: 1.5,
    ),
  ];

  const pageSpecs = <_PageSpec>[
    _PageSpec(label: '0.65', width: 1625, height: 2500),
    _PageSpec(label: '0.70', width: 1680, height: 2400),
    _PageSpec(
      label: 'split_0.70',
      width: 3360,
      height: 2400,
      enableSplit: true,
    ),
    _PageSpec(label: '1.40', width: 2240, height: 1600),
  ];

  group('Target width geometry audit matrix', () {
    for (final vp in viewports) {
      for (final ps in pageSpecs) {
        final galleryId = 'gallery_${vp.label}_${ps.label}';
        testWidgets(
          'Audit $galleryId',
          (tester) => mountAndMeasure(
            tester: tester,
            viewport: vp,
            pageSpec: ps,
            readerModeWire: 'galleryLeftToRight',
            caseId: galleryId,
          ),
          timeout: const Timeout(Duration(seconds: 60)),
        );

        final continuousId = 'continuous_${vp.label}_${ps.label}';
        testWidgets(
          'Audit $continuousId',
          (tester) => mountAndMeasure(
            tester: tester,
            viewport: vp,
            pageSpec: ps,
            readerModeWire: 'continuousTopToBottom',
            caseId: continuousId,
          ),
          timeout: const Timeout(Duration(seconds: 60)),
        );
      }
    }
  });
}
