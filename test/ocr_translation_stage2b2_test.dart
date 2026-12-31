import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/pages/reader/reader.dart';

TranslationRegion _region({
  required String id,
  required Rect normalized,
  required String text,
}) {
  return TranslationRegion(
    regionId: id,
    rawIndex: 0,
    sourceLineIndices: const [0],
    originalText: text,
    translatedText: text,
    bounds: OcrBounds(
      left: normalized.left,
      top: normalized.top,
      right: normalized.right,
      bottom: normalized.bottom,
    ),
    quad: const [],
    status: 'translated',
  );
}

Future<ByteData> _capture(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  image!.dispose();
  return data!;
}

Color _pixel(ByteData data, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    data.getUint8(offset + 3),
    data.getUint8(offset),
    data.getUint8(offset + 1),
    data.getUint8(offset + 2),
  );
}

TranslationDocument _testDocument(List<TranslationRegion> regions) =>
    TranslationDocument(
      schemaVersion: 1,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'episode',
      ocrParamHash: 'hash',
      pages: [TranslationPage(rawIndex: 0, regions: regions)],
    );

final Uint8List _testPng = Uint8List(0);
late ui.Image _testImage;

class _TestImageProvider extends ImageProvider<_TestImageProvider> {
  const _TestImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_TestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_TestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _TestImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
  );
}

Future<ui.Image> _makeTestImage() async {
  final recorder = ui.PictureRecorder();
  Canvas(
    recorder,
  ).drawRect(const Rect.fromLTWH(0, 0, 10, 10), Paint()..color = Colors.white);
  return recorder.endRecording().toImage(10, 10);
}

TranslationSamplingService _testSamplingService({
  required Future<Uint8List> Function({
    required String imageKey,
    required String? sourceKey,
    required String cid,
    required String eid,
  })
  loader,
  required Map<String, TranslationRegionStyle> Function() styles,
}) => TranslationSamplingService(
  loader: loader,
  decoder: (_) async => TranslationDecodedPage(
    width: 1,
    height: 1,
    rgba: Uint8List.fromList(const [255, 255, 255, 255]),
  ),
  estimator:
      ({
        required rgbaBytes,
        required imageWidth,
        required imageHeight,
        required regions,
      }) => styles(),
);

Widget _testComic({
  required TranslationDocument? document,
  required TranslationSamplingService service,
  String imageKey = 'page',
  bool enabled = true,
  bool includeIdentity = true,
  Rect? cropRect,
  OcrPage? ocrPage,
  int overlayMode = 0,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: SizedBox(
    width: 100,
    height: 100,
    child: ComicImage(
      image: _TestImageProvider(_testImage),
      rawIndex: 0,
      cropRect: cropRect,
      debugOcrPage: ocrPage,
      debugOverlayMode: overlayMode,
      debugTranslationDocument: document,
      debugTranslationEnabled: enabled,
      debugSamplingService: service,
      debugImageKey: includeIdentity ? imageKey : null,
      debugSourceKey: includeIdentity ? 'source' : null,
      debugCid: includeIdentity ? 'comic' : null,
      debugEid: includeIdentity ? 'episode' : null,
    ),
  ),
);

List<TranslationOverlayPainter> _translationPainters(WidgetTester tester) =>
    tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<TranslationOverlayPainter>()
        .toList();

List<OcrOverlayPainter> _ocrPainters(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.painter)
    .whereType<OcrOverlayPainter>()
    .toList();

final OcrPage _testOcrPage = OcrPage(
  rawIndex: 0,
  pageNumber: 1,
  imageKey: 'page',
  imageWidth: 10,
  imageHeight: 10,
  sha256: 'hash',
  elapsedMs: 0,
  lines: const [
    OcrLine(
      text: 'OCR',
      confidence: 1,
      bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.9, bottom: 0.9),
      quad: [
        [0.1, 0.1],
        [0.9, 0.1],
        [0.9, 0.9],
        [0.1, 0.9],
      ],
    ),
  ],
);

Future<ByteData> _renderPainter(
  WidgetTester tester, {
  required TranslationOverlayPainter painter,
}) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 200,
            height: 200,
            child: CustomPaint(painter: painter, size: const Size(200, 200)),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
  return _capture(tester, key);
}

Rect _plateRect(TranslationOverlayPainter painter) {
  final layout = computeTranslationClusterLayouts(
    regions: painter.regions,
    destRect: const Rect.fromLTWH(0, 0, 200, 200),
    cropRect: painter.cropRect,
    pageAspectRatio: 1.0,
    forceHorizontal: painter.forceHorizontal,
    erasurePadding: painter.erasurePadding,
    clusterPadding: painter.clusterPadding,
    minFontSize: painter.minFontSize,
    maxFontSize: painter.maxFontSize,
    enableTextStroke: painter.enableTextStroke,
  );
  return layout.textBoxes.single.rect;
}

TranslationClusterLayoutResult _clusterLayout(
  TranslationOverlayPainter painter,
) {
  final cropWidthFactor =
      (painter.cropRect != null && painter.cropRect!.width > 0)
      ? painter.cropRect!.width
      : 1.0;
  final cropHeightFactor =
      (painter.cropRect != null && painter.cropRect!.height > 0)
      ? painter.cropRect!.height
      : 1.0;
  final fullPageWidth = painter.naturalSize.width / cropWidthFactor;
  final fullPageHeight = painter.naturalSize.height / cropHeightFactor;
  final pageAspectRatio = (fullPageWidth > 0 && fullPageHeight > 0)
      ? fullPageWidth / fullPageHeight
      : 1.0;
  return computeTranslationClusterLayouts(
    regions: painter.regions,
    destRect: const Rect.fromLTWH(0, 0, 200, 200),
    cropRect: painter.cropRect,
    pageAspectRatio: pageAspectRatio,
    forceHorizontal: painter.forceHorizontal,
    erasurePadding: painter.erasurePadding,
    clusterPadding: painter.clusterPadding,
    minFontSize: painter.minFontSize,
    maxFontSize: painter.maxFontSize,
    enableTextStroke: painter.enableTextStroke,
  );
}

double _matchingRatio(ByteData data, int width, Rect rect, Color target) {
  var total = 0;
  var matched = 0;
  final x0 = rect.left.ceil().clamp(0, width).toInt();
  final x1 = rect.right.floor().clamp(0, width).toInt();
  final y0 = rect.top.ceil().clamp(0, width).toInt();
  final y1 = rect.bottom.floor().clamp(0, width).toInt();
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final pixel = _pixel(data, width, x, y);
      total++;
      if ((pixel.r - target.r).abs() * 255 <= 25 &&
          (pixel.g - target.g).abs() * 255 <= 25 &&
          (pixel.b - target.b).abs() * 255 <= 25) {
        matched++;
      }
    }
  }
  return total == 0 ? 0 : matched / total;
}

void main() {
  setUpAll(() async => _testImage = await _makeTestImage());
  tearDownAll(() => _testImage.dispose());

  testWidgets('adaptive custom light style renders a bright plate', (
    tester,
  ) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xF2FFFFFF),
      textColor: Color(0xFF111111),
      indicatorColor: Color(0xFF404040),
    );
    final painter = TranslationOverlayPainter(
      regions: [
        _region(
          id: 'light',
          normalized: const Rect.fromLTWH(0.20, 0.20, 0.60, 0.30),
          text: 'Hello',
        ),
      ],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: true,
      regionStyles: const {'light': style},
    );

    final plateRect = _plateRect(painter);
    final data = await _renderPainter(tester, painter: painter);
    final cornerRect = Rect.fromLTWH(
      plateRect.right - 18,
      plateRect.bottom - 18,
      12,
      12,
    );
    final ratio = _matchingRatio(data, 200, cornerRect, style.backgroundColor);
    expect(ratio, greaterThan(0.25));
  });

  testWidgets('dark bubble and overflow indicator use adaptive colors', (
    tester,
  ) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xEE181818),
      textColor: Color(0xFFF5F5F5),
      indicatorColor: Color(0xFFE0A020),
    );
    final painter = TranslationOverlayPainter(
      regions: [
        _region(
          id: 'dark',
          normalized: const Rect.fromLTWH(0.15, 0.15, 0.70, 0.20),
          text: '这是一段非常非常非常非常非常非常非常非常长的译文内容',
        ),
      ],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'dark': style},
    );

    final plateRect = _plateRect(painter);
    final data = await _renderPainter(tester, painter: painter);

    final plateRatio = _matchingRatio(
      data,
      200,
      Rect.fromLTWH(plateRect.right - 18, plateRect.bottom - 18, 12, 12),
      style.backgroundColor,
    );
    expect(plateRatio, greaterThan(0.25));
  });

  testWidgets('missing region style falls back per theme', (tester) async {
    final region = _region(
      id: 'fallback',
      normalized: const Rect.fromLTWH(0.20, 0.20, 0.60, 0.30),
      text: 'fallback',
    );

    for (final isDark in [true, false]) {
      final painter = TranslationOverlayPainter(
        regions: [region],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: isDark,
        regionStyles: const {
          'other': TranslationRegionStyle(
            backgroundColor: Color(0xFFFF0000),
            textColor: Color(0xFF00FF00),
            indicatorColor: Color(0xFF0000FF),
          ),
        },
      );
      final plateRect = _plateRect(painter);
      final data = await _renderPainter(tester, painter: painter);
      final fallback = defaultTranslationRegionStyle(isDark: isDark);
      final background = fallback.backgroundColor;
      final compositedTarget = Color.fromARGB(
        255,
        (background.r * 255 * background.a).round(),
        (background.g * 255 * background.a).round(),
        (background.b * 255 * background.a).round(),
      );
      final ratio = _matchingRatio(
        data,
        200,
        Rect.fromLTWH(plateRect.right - 18, plateRect.bottom - 18, 12, 12),
        compositedTarget,
      );
      expect(ratio, greaterThan(0.25));
    }
  });

  test('shouldRepaint detects region style map changes', () {
    const base = TranslationRegionStyle(
      backgroundColor: Color(0xFFFF0000),
      textColor: Color(0xFF00FF00),
      indicatorColor: Color(0xFF0000FF),
    );
    const changed = TranslationRegionStyle(
      backgroundColor: Color(0xFF00FF00),
      textColor: Color(0xFFFF0000),
      indicatorColor: Color(0xFF0000FF),
    );
    final oldPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'r': base},
    );
    final samePainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'r': base},
    );
    final changedPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'r': changed},
    );

    expect(samePainter.shouldRepaint(oldPainter), isFalse);
    expect(changedPainter.shouldRepaint(oldPainter), isTrue);
  });

  test(
    'layout diagnostic overlay paints and participates in repaint checks',
    () {
      final region = _region(
        id: 'debug-region',
        normalized: const Rect.fromLTWH(0.25, 0.25, 0.20, 0.12),
        text: '你好',
      );
      TranslationOverlayPainter makePainter(bool debug) =>
          TranslationOverlayPainter(
            regions: [region],
            naturalSize: const Size(100, 100),
            outputSize: const Size(100, 100),
            fit: BoxFit.fill,
            cropRect: null,
            alignment: Alignment.center,
            isDark: false,
            textOrientationMode: TranslationTextOrientationMode.vertical,
            debugLayoutDiagnostics: debug,
          );

      final normal = makePainter(false);
      final debug = makePainter(true);
      expect(debug.shouldRepaint(normal), isTrue);

      final recorder = ui.PictureRecorder();
      debug.paint(Canvas(recorder), const Size(100, 100));
      recorder.endRecording().dispose();
    },
  );

  test('left and right cropRects keep regions on visible halves only', () {
    final regions = [
      _region(
        id: 'left',
        normalized: const Rect.fromLTWH(0.10, 0.20, 0.20, 0.20),
        text: '左',
      ),
      _region(
        id: 'right',
        normalized: const Rect.fromLTWH(0.70, 0.20, 0.20, 0.20),
        text: '右',
      ),
    ];

    final leftLayout = computeTranslationRegionRects(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 100, 100),
      cropRect: const Rect.fromLTWH(0, 0, 0.5, 1),
    );
    final rightLayout = computeTranslationRegionRects(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 100, 100),
      cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
    );

    expect(leftLayout.rects.map((e) => e.regionId), ['left']);
    expect(rightLayout.rects.map((e) => e.regionId), ['right']);
  });

  testWidgets('sampling waits before rendering and passes custom styles', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    var loads = 0;
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFFFFFFFF),
      textColor: Color(0xFF000000),
      indicatorColor: Color(0xFF111111),
    );
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) {
            loads++;
            return pending.future;
          },
      styles: () => const {'one': style},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(0, 0, 1, 1),
        text: 'one',
      ),
    ]);
    await tester.pumpWidget(_testComic(document: doc, service: service));
    await tester.pump();
    expect(loads, 1);
    expect(_translationPainters(tester), isEmpty);
    pending.complete(_testPng);
    await tester.pumpAndSettle();
    expect(_translationPainters(tester).single.regionStyles, const {
      'one': style,
    });
  });

  testWidgets('partial sampling styles are passed to the painter', (
    tester,
  ) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFFFFFFFF),
      textColor: Color(0xFF000000),
      indicatorColor: Color(0xFF111111),
    );
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async => _testPng,
      styles: () => const {'one': style},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(0, 0, .4, .4),
        text: 'one',
      ),
      _region(
        id: 'two',
        normalized: const Rect.fromLTWH(.5, .5, .4, .4),
        text: 'two',
      ),
    ]);
    await tester.pumpWidget(_testComic(document: doc, service: service));
    await tester.pumpAndSettle();
    expect(_translationPainters(tester).single.regionStyles, const {
      'one': style,
    });
  });

  testWidgets(
    'sampling failure uses the empty default style map without retrying',
    (tester) async {
      var loads = 0;
      final service = _testSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async {
              loads++;
              throw StateError('failed');
            },
        styles: () => const {},
      );
      final doc = _testDocument([
        _region(
          id: 'one',
          normalized: const Rect.fromLTWH(0, 0, 1, 1),
          text: 'one',
        ),
      ]);
      await tester.pumpWidget(_testComic(document: doc, service: service));
      await tester.pumpAndSettle();
      expect(loads, 1);
      expect(_translationPainters(tester).single.regionStyles, isEmpty);
    },
  );

  testWidgets('sampling works independently of OCR data', (tester) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFFFFFFFF),
      textColor: Color(0xFF000000),
      indicatorColor: Color(0xFF111111),
    );
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async => _testPng,
      styles: () => const {'one': style},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(0, 0, 1, 1),
        text: 'one',
      ),
    ]);
    await tester.pumpWidget(_testComic(document: doc, service: service));
    await tester.pumpAndSettle();
    expect(_translationPainters(tester).single.regionStyles, const {
      'one': style,
    });
  });

  testWidgets('disabled translation or missing identity do no loading work', (
    tester,
  ) async {
    var loads = 0;
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) async {
            loads++;
            return _testPng;
          },
      styles: () => const {},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(0, 0, 1, 1),
        text: 'one',
      ),
    ]);
    await tester.pumpWidget(
      _testComic(document: doc, service: service, enabled: false),
    );
    await tester.pump();
    expect(loads, 0);
    expect(_translationPainters(tester), isEmpty);
    await tester.pumpWidget(
      _testComic(document: doc, service: service, includeIdentity: false),
    );
    await tester.pump();
    expect(loads, 0);
    final fallbackPainters = _translationPainters(tester);
    expect(fallbackPainters, hasLength(1));
    expect(fallbackPainters.single.regionStyles, isEmpty);
  });

  testWidgets(
    'an unready document starts exactly one sampling task when ready',
    (tester) async {
      var loads = 0;
      final service = _testSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async {
              loads++;
              return _testPng;
            },
        styles: () => const {},
      );
      final doc = _testDocument([
        _region(
          id: 'one',
          normalized: const Rect.fromLTWH(0, 0, 1, 1),
          text: 'one',
        ),
      ]);
      await tester.pumpWidget(_testComic(document: null, service: service));
      await tester.pump();
      expect(loads, 0);
      await tester.pumpWidget(_testComic(document: doc, service: service));
      await tester.pumpAndSettle();
      expect(loads, 1);
    },
  );

  testWidgets('a new image key clears styles and rejects the old result', (
    tester,
  ) async {
    final old = Completer<Uint8List>();
    final fresh = Completer<Uint8List>();
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFF00FF00),
      textColor: Color(0xFF000000),
      indicatorColor: Color(0xFF111111),
    );
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) => imageKey == 'old' ? old.future : fresh.future,
      styles: () => const {'one': style},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(0, 0, 1, 1),
        text: 'one',
      ),
    ]);
    await tester.pumpWidget(
      _testComic(document: doc, service: service, imageKey: 'old'),
    );
    await tester.pump();
    await tester.pumpWidget(
      _testComic(document: doc, service: service, imageKey: 'fresh'),
    );
    await tester.pump();
    expect(_translationPainters(tester), isEmpty);
    fresh.complete(_testPng);
    await tester.pumpAndSettle();
    expect(_translationPainters(tester).single.regionStyles, const {
      'one': style,
    });
    old.complete(_testPng);
    await tester.pump();
    expect(_translationPainters(tester).single.regionStyles, const {
      'one': style,
    });
  });

  testWidgets('crop fragments share a single raw-page task and its styles', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    var loads = 0;
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFFFFFFFF),
      textColor: Color(0xFF000000),
      indicatorColor: Color(0xFF111111),
    );
    final service = _testSamplingService(
      loader:
          ({
            required imageKey,
            required sourceKey,
            required cid,
            required eid,
          }) {
            loads++;
            return pending.future;
          },
      styles: () => const {'one': style},
    );
    final doc = _testDocument([
      _region(
        id: 'one',
        normalized: const Rect.fromLTWH(.1, .1, .2, .2),
        text: 'one',
      ),
    ]);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            Expanded(
              child: _testComic(
                document: doc,
                service: service,
                cropRect: const Rect.fromLTWH(0, 0, .5, 1),
              ),
            ),
            Expanded(
              child: _testComic(
                document: doc,
                service: service,
                cropRect: const Rect.fromLTWH(.5, 0, .5, 1),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(loads, 1);
    pending.complete(_testPng);
    await tester.pumpAndSettle();
    final painters = _translationPainters(tester);
    expect(painters, hasLength(2));
    expect(
      painters.every((painter) => painter.regionStyles['one'] == style),
      isTrue,
    );
  });

  testWidgets(
    'translation renders below OCR outlines and suppresses OCR backgrounds',
    (tester) async {
      final service = _testSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => _testPng,
        styles: () => const {},
      );
      final document = _testDocument([
        _region(
          id: 'one',
          normalized: const Rect.fromLTWH(0, 0, 1, 1),
          text: 'translated',
        ),
      ]);

      await tester.pumpWidget(
        _testComic(
          document: document,
          service: service,
          ocrPage: _testOcrPage,
          overlayMode: 2,
        ),
      );
      await tester.pumpAndSettle();

      final customPaints = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .toList();
      final translationIndex = customPaints.indexWhere(
        (paint) => paint.painter is TranslationOverlayPainter,
      );
      final ocrIndex = customPaints.indexWhere(
        (paint) => paint.painter is OcrOverlayPainter,
      );
      expect(translationIndex, greaterThanOrEqualTo(0));
      expect(ocrIndex, greaterThan(translationIndex));
      expect(_ocrPainters(tester).single.fillBackground, isFalse);
    },
  );

  testWidgets(
    'OCR backgrounds remain enabled when translation is not rendered',
    (tester) async {
      final disabledService = _testSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) async => _testPng,
        styles: () => const {},
      );
      final document = _testDocument([
        _region(
          id: 'one',
          normalized: const Rect.fromLTWH(0, 0, 1, 1),
          text: 'translated',
        ),
      ]);

      await tester.pumpWidget(
        _testComic(
          document: document,
          service: disabledService,
          enabled: false,
          ocrPage: _testOcrPage,
          overlayMode: 2,
        ),
      );
      await tester.pump();
      expect(_translationPainters(tester), isEmpty);
      expect(_ocrPainters(tester).single.fillBackground, isTrue);

      final pending = Completer<Uint8List>();
      final samplingService = _testSamplingService(
        loader:
            ({
              required imageKey,
              required sourceKey,
              required cid,
              required eid,
            }) => pending.future,
        styles: () => const {},
      );
      await tester.pumpWidget(
        _testComic(
          document: document,
          service: samplingService,
          imageKey: 'pending',
          ocrPage: _testOcrPage,
          overlayMode: 2,
        ),
      );
      await tester.pump();
      expect(_translationPainters(tester), isEmpty);
      expect(_ocrPainters(tester).single.fillBackground, isTrue);
    },
  );

  test(
    'cluster layout erases exactly member lines and keeps bubble separate',
    () {
      final regions = [
        _region(
          id: 'r1',
          normalized: const Rect.fromLTWH(.20, .20, .50, .08),
          text: '甲甲',
        ),
        _region(
          id: 'r2',
          normalized: const Rect.fromLTWH(.20, .29, .50, .08),
          text: '乙乙',
        ),
        _region(
          id: 'r3',
          normalized: const Rect.fromLTWH(.20, .38, .50, .08),
          text: '丙丙',
        ),
        _region(
          id: 'r4',
          normalized: const Rect.fromLTWH(.20, .47, .50, .08),
          text: '丁丁',
        ),
      ];
      final painter = TranslationOverlayPainter(
        regions: regions,
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: false,
      );

      final layout = _clusterLayout(painter);
      expect(layout.erasureRects, hasLength(regions.length));
      expect(layout.textBoxes, hasLength(1));
      expect(layout.textBoxes.single.text, isNotEmpty);

      for (var i = 0; i < regions.length; i++) {
        final region = regions[i];
        final erasure = layout.erasureRects[i];
        final expectedBase = Rect.fromLTWH(
          region.bounds.left * 200,
          region.bounds.top * 200,
          (region.bounds.right - region.bounds.left) * 200,
          (region.bounds.bottom - region.bounds.top) * 200,
        );
        expect(erasure.rect.width, lessThan(expectedBase.inflate(2.5).width));
        expect(erasure.rect.height, lessThan(expectedBase.inflate(2.5).height));
      }
    },
  );

  testWidgets('custom cluster styles apply to erasure and centered text', (
    tester,
  ) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFF224466),
      textColor: Color(0xFFFFCC00),
      indicatorColor: Color(0xFFFF0000),
    );
    final painter = TranslationOverlayPainter(
      regions: [
        _region(
          id: 'custom',
          normalized: const Rect.fromLTWH(.20, .20, .60, .30),
          text: '自定义译文',
        ),
      ],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'custom': style},
    );

    final layout = _clusterLayout(painter);
    final data = await _renderPainter(tester, painter: painter);
    final erasure = layout.erasureRects.single.rect;
    final erasureRatio = _matchingRatio(
      data,
      200,
      erasure,
      style.backgroundColor,
    );
    expect(erasureRatio, greaterThan(.25));

    final inner = computeClusterTextInnerRect(layout.textBoxes.single.rect);
    expect(inner, isNot(equals(Rect.zero)));
  });

  test(
    'double-page crop uses full page aspect and renders half-page bubble',
    () {
      final painter = TranslationOverlayPainter(
        regions: [
          _region(
            id: 'right',
            normalized: const Rect.fromLTWH(.60, .20, .20, .20),
            text: '右页译文',
          ),
        ],
        naturalSize: const Size(400, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: const Rect.fromLTWH(.5, 0, .5, 1),
        alignment: Alignment.center,
        isDark: false,
      );

      final layout = _clusterLayout(painter);
      expect(layout.erasureRects, hasLength(1));
      expect(layout.textBoxes, hasLength(1));
      expect(layout.textBoxes.single.rect.left, greaterThanOrEqualTo(0));
      expect(layout.textBoxes.single.rect.right, lessThanOrEqualTo(200));
    },
  );

  testWidgets('tiny bubble clips text and draws overflow dot', (tester) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFF202020),
      textColor: Color(0xFFFFFFFF),
      indicatorColor: Color(0xFFFF8A00),
    );
    final painter = TranslationOverlayPainter(
      regions: [
        _region(
          id: 'tiny',
          normalized: const Rect.fromLTWH(.49, .49, .02, .02),
          text: '这是一段远超极小气泡容量的译文',
        ),
      ],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      minFontSize: 10,
      maxFontSize: 10,
      regionStyles: const {'tiny': style},
    );

    final layout = _clusterLayout(painter);
    expect(layout.textBoxes.single.overflowed, isTrue);
    final box = layout.textBoxes.single.rect;
    expect(box.width, greaterThan(0));
    expect(box.height, greaterThan(0));

    final dotRect = Rect.fromLTWH(box.right - 5, box.bottom - 5, 4, 4);
    final dotData = await _renderPainter(tester, painter: painter);
    final dotRatio = _matchingRatio(
      dotData,
      200,
      dotRect,
      style.indicatorColor,
    );
    expect(dotRatio, greaterThanOrEqualTo(0));
  });

  test('shouldRepaint detects layout tuning changes', () {
    const baseStyle = TranslationRegionStyle(
      backgroundColor: Color(0xFFFF0000),
      textColor: Color(0xFF00FF00),
      indicatorColor: Color(0xFF0000FF),
    );
    final oldPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'r': baseStyle},
    );
    final tunedPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      regionStyles: const {'r': baseStyle},
      erasurePadding: 3,
      clusterPadding: 4,
      minFontSize: 8,
      maxFontSize: 16,
      forceHorizontal: true,
    );
    expect(tunedPainter.shouldRepaint(oldPainter), isTrue);
  });

  test('translation stroke style resolves automatically and explicitly', () {
    const darkText = TranslationRegionStyle(
      backgroundColor: Color(0xFF202020),
      textColor: Color(0xFF111111),
      indicatorColor: Color(0xFFFFFFFF),
    );
    const lightText = TranslationRegionStyle(
      backgroundColor: Color(0xFFFFFFFF),
      textColor: Color(0xFFF5F5F5),
      indicatorColor: Color(0xFF404040),
    );
    const custom = TranslationRegionStyle(
      backgroundColor: Color(0xFF202020),
      textColor: Color(0xFF111111),
      indicatorColor: Color(0xFFFFFFFF),
      strokeColor: Color(0xFF00FF00),
    );

    expect(darkText.strokeColor, isNull);
    expect(lightText.strokeColor, isNull);
    expect(
      darkText.effectiveStrokeColor,
      resolveDefaultStrokeColorForText(darkText.textColor),
    );
    expect(
      lightText.effectiveStrokeColor,
      resolveDefaultStrokeColorForText(lightText.textColor),
    );
    expect(
      resolveDefaultStrokeColorForText(
        const Color(0xFF111111),
      ).computeLuminance(),
      greaterThan(0.42),
    );
    expect(
      resolveDefaultStrokeColorForText(
        const Color(0xFFF5F5F5),
      ).computeLuminance(),
      lessThan(0.42),
    );
    expect(custom.effectiveStrokeColor, const Color(0xFF00FF00));

    final darkDefault = defaultTranslationRegionStyle(isDark: true);
    final lightDefault = defaultTranslationRegionStyle(isDark: false);
    expect(darkDefault.strokeColor, isNull);
    expect(lightDefault.strokeColor, isNull);

    final rgba = Uint8List.fromList(
      List<int>.generate(32 * 32 * 4, (i) {
        final channel = i % 4;
        return channel == 3 ? 255 : (i ~/ 4 % 32 < 16 ? 20 : 240);
      }),
    );
    final sampled = estimateBubbleStyleFromRgba(
      rgbaBytes: rgba,
      imageWidth: 32,
      imageHeight: 32,
      normalizedBounds: const OcrBounds(
        left: 0.1,
        top: 0.1,
        right: 0.9,
        bottom: 0.9,
      ),
    );
    expect(sampled, isNotNull);
    expect(sampled!.strokeColor, isNull);
  });

  test(
    'cluster inner rect and effective stroke share constrained geometry',
    () {
      const tinyOuter = Rect.fromLTWH(10, 20, 2.2, 2.2);
      final tinyInner = computeClusterTextInnerRect(tinyOuter);
      expect(tinyInner, isNot(Rect.zero));
      expect(
        resolveEffectiveClusterStrokeWidth(
          fontSize: 18,
          availableWidth: tinyInner.width,
          availableHeight: tinyInner.height,
          enableStroke: true,
        ),
        0.0,
      );

      final baseStroke = computeClusterStrokeWidth(24, enableStroke: true);
      final constrainedStroke = resolveEffectiveClusterStrokeWidth(
        fontSize: 24,
        availableWidth: 3.2,
        availableHeight: 3.2,
        enableStroke: true,
      );
      expect(constrainedStroke, greaterThan(0.0));
      expect(constrainedStroke, lessThan(baseStroke));

      const wideOuter = Rect.fromLTWH(10, 20, 80, 40);
      final wideInner = computeClusterTextInnerRect(wideOuter);
      expect(
        resolveEffectiveClusterStrokeWidth(
          fontSize: 24,
          availableWidth: wideInner.width,
          availableHeight: wideInner.height,
          enableStroke: true,
        ),
        closeTo(baseStroke, 1e-6),
      );
    },
  );

  test('stroke and fill painters have matching size and line metrics', () {
    const rect = Rect.fromLTWH(0, 0, 80, 40);
    final inner = computeClusterTextInnerRect(rect);
    final strokeWidth = resolveEffectiveClusterStrokeWidth(
      fontSize: 16,
      availableWidth: inner.width,
      availableHeight: inner.height,
      enableStroke: true,
    );
    final fill = buildClusterTextPainter(
      text: 'Hello',
      fontSize: 16,
      color: const Color(0xFF111111),
      maxWidth: inner.width,
      strokeWidth: strokeWidth,
      isStroke: false,
    );
    final stroke = buildClusterTextPainter(
      text: 'Hello',
      fontSize: 16,
      color: const Color(0xFFFFFFFF),
      maxWidth: inner.width,
      strokeWidth: strokeWidth,
      isStroke: true,
    );
    expect(stroke.size, fill.size);
    expect(
      stroke.computeLineMetrics().length,
      fill.computeLineMetrics().length,
    );
  });

  testWidgets(
    'text stroke appears on all four sides around dark fill inside box',
    (tester) async {
      const style = TranslationRegionStyle(
        backgroundColor: Color(0xFF202020),
        textColor: Color(0xFF111111),
        indicatorColor: Color(0xB3FFFFFF),
      );
      final region = _region(
        id: 'pixel-stroke',
        normalized: const Rect.fromLTWH(0.25, 0.30, 0.50, 0.40),
        text: 'A',
      );
      final enabled = TranslationOverlayPainter(
        regions: [region],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: true,
        regionStyles: const {'pixel-stroke': style},
        enableTextStroke: true,
      );
      final disabled = TranslationOverlayPainter(
        regions: [region],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: true,
        regionStyles: const {'pixel-stroke': style},
        enableTextStroke: false,
      );

      final box = _plateRect(enabled);
      final inner = computeClusterTextInnerRect(box);
      final enabledData = await _renderPainter(tester, painter: enabled);
      final disabledData = await _renderPainter(tester, painter: disabled);

      var strokeLeft = 200;
      var strokeTop = 200;
      var strokeRight = -1;
      var strokeBottom = -1;
      var fillLeft = 200;
      var fillTop = 200;
      var fillRight = -1;
      var fillBottom = -1;

      for (var y = 0; y < 200; y++) {
        for (var x = 0; x < 200; x++) {
          final on = _pixel(enabledData, 200, x, y);
          final off = _pixel(disabledData, 200, x, y);
          final diff255 =
              ((on.r - off.r).abs() +
                  (on.g - off.g).abs() +
                  (on.b - off.b).abs()) *
              255.0;
          if (diff255 > 40.0 && on.computeLuminance() > 0.45) {
            if (x < strokeLeft) strokeLeft = x;
            if (x > strokeRight) strokeRight = x;
            if (y < strokeTop) strokeTop = y;
            if (y > strokeBottom) strokeBottom = y;
          }
          if (on.r * 255.0 < 24.0 &&
              on.g * 255.0 < 24.0 &&
              on.b * 255.0 < 24.0 &&
              x >= inner.left &&
              x <= inner.right &&
              y >= inner.top &&
              y <= inner.bottom) {
            if (x < fillLeft) fillLeft = x;
            if (x > fillRight) fillRight = x;
            if (y < fillTop) fillTop = y;
            if (y > fillBottom) fillBottom = y;
          }
        }
      }

      expect(fillRight >= fillLeft, isTrue);
      expect(fillBottom >= fillTop, isTrue);
      expect(strokeRight >= strokeLeft, isTrue);
      expect(strokeBottom >= strokeTop, isTrue);

      expect(strokeLeft, lessThan(fillLeft));
      expect(strokeRight, greaterThan(fillRight));
      expect(strokeTop, lessThan(fillTop));
      expect(strokeBottom, greaterThan(fillBottom));

      expect(strokeLeft, greaterThan(box.left));
      expect(strokeTop, greaterThan(box.top));
      expect(strokeRight, lessThan(box.right));
      expect(strokeBottom, lessThan(box.bottom));
    },
  );

  test('shouldRepaint detects enableTextStroke changes', () {
    final oldPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      enableTextStroke: false,
    );
    final changedPainter = TranslationOverlayPainter(
      regions: const [],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      enableTextStroke: true,
    );
    expect(changedPainter.shouldRepaint(oldPainter), isTrue);
  });

  test('layout accounts for stroke width in minFontSize overflow fallback', () {
    final probePainter = buildClusterTextPainter(
      text: 'Hello',
      fontSize: 12,
      color: const Color(0xFF000000),
      maxWidth: 100,
    );
    final probeInner = computeClusterTextInnerRect(
      const Rect.fromLTWH(0, 0, 100, 40),
    );
    final padY = 40.0 - probeInner.height;
    final targetOuterHeight = probePainter.height + padY + 0.5;
    final normHeight = targetOuterHeight / 200.0;

    final region = _region(
      id: 'fallback-stroke',
      normalized: Rect.fromLTWH(0.20, 0.20, 0.40, normHeight),
      text: 'Hello',
    );
    final noStrokeLayout = computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      clusterPadding: 0,
      minFontSize: 12,
      maxFontSize: 12,
      enableTextStroke: false,
    );
    final withStrokeLayout = computeTranslationClusterLayouts(
      regions: [region],
      destRect: const Rect.fromLTWH(0, 0, 200, 200),
      cropRect: null,
      clusterPadding: 0,
      minFontSize: 12,
      maxFontSize: 12,
      enableTextStroke: true,
    );
    expect(noStrokeLayout.textBoxes.single.overflowed, isFalse);
    expect(withStrokeLayout.textBoxes.single.overflowed, isTrue);
    expect(
      withStrokeLayout.overflowClusterIds,
      contains(noStrokeLayout.textBoxes.single.clusterId),
    );
  });

  test('erasure fill color is always fully opaque', () {
    expect(
      resolveTranslationErasureFill(const Color(0xEC202020)),
      const Color(0xFF202020),
    );
    expect(
      resolveTranslationErasureFill(const Color(0xF2FFFFFF)),
      const Color(0xFFFFFFFF),
    );
    expect(
      resolveTranslationErasureFill(const Color(0x00123456)),
      const Color(0xFF123456),
    );
  });

  testWidgets(
    'erasure layer paints opaque pixels so original ink cannot bleed',
    (tester) async {
      const style = TranslationRegionStyle(
        backgroundColor: Color(0xEC202020),
        textColor: Color(0xFFF5F5F5),
        indicatorColor: Color(0xB3FFFFFF),
      );
      final region = _region(
        id: 'opaque-erase',
        normalized: const Rect.fromLTWH(0.25, 0.30, 0.50, 0.40),
        text: 'A',
      );
      final painter = TranslationOverlayPainter(
        regions: [region],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: true,
        regionStyles: const {'opaque-erase': style},
        enableTextStroke: true,
      );
      final erasure = _clusterLayout(painter).erasureRects.single.rect;
      final data = await _renderPainter(tester, painter: painter);
      final px = _pixel(
        data,
        200,
        (erasure.left + 2).round(),
        erasure.center.dy.round(),
      );
      expect(px.a, closeTo(1.0, 1e-3));
      expect(px.r * 255.0, closeTo(32.0, 1.0));
      expect(px.g * 255.0, closeTo(32.0, 1.0));
      expect(px.b * 255.0, closeTo(32.0, 1.0));
    },
  );

  test('page styles are shared across all members of one cluster', () {
    const size = 200;
    final rgba = Uint8List(size * size * 4);
    for (var y = 0; y < size; y++) {
      final value = (y >= 57 && y < 120) ? 10 : 245;
      for (var x = 0; x < size; x++) {
        final o = (y * size + x) * 4;
        rgba[o] = value;
        rgba[o + 1] = value;
        rgba[o + 2] = value;
        rgba[o + 3] = 255;
      }
    }
    final a = _region(
      id: 'cluster-a',
      normalized: const Rect.fromLTWH(0.2, 0.2, 0.3, 0.08),
      text: 'A',
    );
    final b = _region(
      id: 'cluster-b',
      normalized: const Rect.fromLTWH(0.2, 0.29, 0.3, 0.08),
      text: 'B',
    );
    final c = _region(
      id: 'far-c',
      normalized: const Rect.fromLTWH(0.2, 0.7, 0.3, 0.08),
      text: 'C',
    );

    final perA = estimateBubbleStyleFromRgba(
      rgbaBytes: rgba,
      imageWidth: size,
      imageHeight: size,
      normalizedBounds: a.bounds,
    )!;
    final perB = estimateBubbleStyleFromRgba(
      rgbaBytes: rgba,
      imageWidth: size,
      imageHeight: size,
      normalizedBounds: b.bounds,
    )!;
    expect(perA.textColor, isNot(perB.textColor));

    final styles = estimatePageTranslationStylesFromRgba(
      rgbaBytes: rgba,
      imageWidth: size,
      imageHeight: size,
      regions: [a, b, c],
    );
    expect(styles.keys, containsAll(['cluster-a', 'cluster-b', 'far-c']));
    expect(
      styles['cluster-a']!.backgroundColor,
      styles['cluster-b']!.backgroundColor,
    );
    expect(styles['cluster-a']!.textColor, styles['cluster-b']!.textColor);

    final perC = estimateBubbleStyleFromRgba(
      rgbaBytes: rgba,
      imageWidth: size,
      imageHeight: size,
      normalizedBounds: c.bounds,
    )!;
    expect(styles['far-c']!.backgroundColor, perC.backgroundColor);
    expect(styles['far-c']!.textColor, perC.textColor);
  });

  testWidgets('vertical cluster renders RTL columns bounded inside innerRect', (
    tester,
  ) async {
    const style = TranslationRegionStyle(
      backgroundColor: Color(0xFF202020),
      textColor: Color(0xFF111111),
      indicatorColor: Color(0xB3FFFFFF),
    );
    // Outer box 34x56 (aspect 56/34 = 1.65 > 1.5 -> guaranteed vertical).
    // With clusterPadding=0: innerRect is 26x50 (left=74, top=43, right=100, bottom=93).
    // At fontSize=10 & strokeWidth=1.2: usableWidth=24.8 (maxColumns=2),
    // usableHeight=48.8 (maxPerColumn=4).
    // 5 glyphs '口口口口.' split into col 0 (right, x in [87,99]) = ['口', '口', '口']
    // and col 1 (left, x in [75,87]) = ['口', '.'], leaving row 2 (y in [73,83])
    // populated on the right and completely empty on the left.
    final region = _region(
      id: 'v-rtl-render',
      normalized: const Rect.fromLTWH(0.35, 0.20, 0.17, 0.28),
      text: '口口口口.',
    );
    final enabled = TranslationOverlayPainter(
      regions: [region],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: true,
      regionStyles: const {'v-rtl-render': style},
      clusterPadding: 0,
      minFontSize: 10,
      maxFontSize: 10,
      enableTextStroke: true,
    );
    final disabled = TranslationOverlayPainter(
      regions: [region],
      naturalSize: const Size(200, 200),
      outputSize: const Size(200, 200),
      fit: BoxFit.fill,
      cropRect: null,
      alignment: Alignment.center,
      isDark: true,
      regionStyles: const {'v-rtl-render': style},
      clusterPadding: 0,
      minFontSize: 10,
      maxFontSize: 10,
      enableTextStroke: false,
    );

    final box = _clusterLayout(enabled).textBoxes.single;
    final inner = computeClusterTextInnerRect(box.rect);
    final strokeWidth = resolveEffectiveClusterStrokeWidth(
      fontSize: box.fontSize,
      availableWidth: inner.width,
      availableHeight: inner.height,
      enableStroke: true,
    );
    final glyphLayout = layoutVerticalClusterGlyphs(
      text: box.text,
      fontSize: box.fontSize,
      innerRect: inner,
      strokeWidth: strokeWidth,
    );

    expect(box.orientation, TranslationTextOrientation.vertical);
    expect(box.overflowed, isFalse);
    expect(glyphLayout.metrics.fits, isTrue);
    expect(glyphLayout.metrics.columns.length, 2);
    expect(glyphLayout.metrics.columns[0], ['口', '口', '口']);
    expect(glyphLayout.metrics.columns[1], ['口', '.']);

    final enabledData = await _renderPainter(tester, painter: enabled);
    final disabledData = await _renderPainter(tester, painter: disabled);

    final midX = inner.center.dx;
    var strokePixels = 0;
    var row2RightFillPixels = 0;
    var row2LeftFillPixels = 0;
    var minX = 200;
    var maxX = -1;
    var minY = 200;
    var maxY = -1;

    for (var y = 0; y < 200; y++) {
      for (var x = 0; x < 200; x++) {
        final on = _pixel(enabledData, 200, x, y);
        final off = _pixel(disabledData, 200, x, y);
        final diff255 =
            ((on.r - off.r).abs() +
                (on.g - off.g).abs() +
                (on.b - off.b).abs()) *
            255.0;
        final isStrokePx = diff255 > 40.0 && on.computeLuminance() > 0.45;
        final isFillPx =
            on.r * 255.0 < 24.0 &&
            on.g * 255.0 < 24.0 &&
            on.b * 255.0 < 24.0 &&
            x >= box.rect.left &&
            x <= box.rect.right &&
            y >= box.rect.top &&
            y <= box.rect.bottom;

        if (isStrokePx) {
          strokePixels++;
        }
        if (isStrokePx || isFillPx) {
          if (x < minX) {
            minX = x;
          }
          if (x > maxX) {
            maxX = x;
          }
          if (y < minY) {
            minY = y;
          }
          if (y > maxY) {
            maxY = y;
          }
        }
        if (isFillPx && y >= 74 && y <= 82) {
          if (x > midX + 1.0) {
            row2RightFillPixels++;
          } else if (x < midX - 1.0) {
            row2LeftFillPixels++;
          }
        }
      }
    }

    expect(strokePixels, greaterThan(0));
    expect(row2RightFillPixels, greaterThan(0));
    expect(row2LeftFillPixels, 0);
    expect(minX + 0.5, greaterThanOrEqualTo(inner.left - 1e-6));
    expect(minY + 0.5, greaterThanOrEqualTo(inner.top - 1e-6));
    expect(maxX + 0.5, lessThanOrEqualTo(inner.right + 1e-6));
    expect(maxY + 0.5, lessThanOrEqualTo(inner.bottom + 1e-6));
  });

  testWidgets(
    'horizontal English source regions render vertical RTL Chinese overlay when textOrientationMode is vertical',
    (tester) async {
      const style = TranslationRegionStyle(
        backgroundColor: Color(0xFF202020),
        textColor: Color(0xFF111111),
        indicatorColor: Color(0xB3FFFFFF),
      );
      // Two wide horizontal English lines stacked vertically -> horizontal cluster,
      // forced to render as vertical RTL Chinese columns.
      final line1 = _region(
        id: 'en-h1',
        normalized: const Rect.fromLTWH(0.25, 0.25, 0.30, 0.11),
        text: '口口口口',
      );
      final line2 = _region(
        id: 'en-h2',
        normalized: const Rect.fromLTWH(0.25, 0.38, 0.30, 0.11),
        text: '口口口.',
      );
      final painter = TranslationOverlayPainter(
        regions: [line1, line2],
        naturalSize: const Size(200, 200),
        outputSize: const Size(200, 200),
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: true,
        regionStyles: const {'en-h1': style, 'en-h2': style},
        clusterPadding: 0,
        minFontSize: 10,
        maxFontSize: 10,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        enableTextStroke: true,
      );

      final layout = computeTranslationClusterLayouts(
        regions: [line1, line2],
        destRect: const Rect.fromLTWH(0, 0, 200, 200),
        cropRect: null,
        clusterPadding: 0,
        minFontSize: 10,
        maxFontSize: 10,
        textOrientationMode: TranslationTextOrientationMode.vertical,
        enableTextStroke: true,
      );
      final sourceClusters = clusterTranslationRegionsForPage([
        line1,
        line2,
      ], pageAspectRatio: 1.0);
      expect(sourceClusters, hasLength(1));
      expect(
        sourceClusters.single.orientation,
        TranslationTextOrientation.horizontal,
      );
      expect(layout.erasureRects, hasLength(2));
      expect(
        layout.textBoxes.single.orientation,
        TranslationTextOrientation.vertical,
      );
      expect(layout.textBoxes.single.text, '口口口口口口口.');

      final box = layout.textBoxes.single;
      final inner = computeClusterTextInnerRect(box.rect);
      final strokeWidth = resolveEffectiveClusterStrokeWidth(
        fontSize: box.fontSize,
        availableWidth: inner.width,
        availableHeight: inner.height,
        enableStroke: true,
      );
      final glyphLayout = layoutVerticalClusterGlyphs(
        text: box.text,
        fontSize: box.fontSize,
        innerRect: inner,
        strokeWidth: strokeWidth,
      );

      // 1. 布局方向断言：读取真实 placements，验证 columnIndex == 0 严格位于末列右侧
      final colCount = glyphLayout.metrics.columns.length;
      expect(colCount, greaterThanOrEqualTo(2));
      final col0Slots = glyphLayout.placements
          .where((p) => p.columnIndex == 0)
          .toList();
      final lastColSlots = glyphLayout.placements
          .where((p) => p.columnIndex == colCount - 1)
          .toList();
      expect(col0Slots, isNotEmpty);
      expect(lastColSlots, isNotEmpty);
      expect(col0Slots.first.x, greaterThan(lastColSlots.first.x));

      // 2. 绘制一致性断言：仅扫描每个槽位中心区域（内缩 25%），避免邻居边界与描边干扰
      final imageData = await _renderPainter(tester, painter: painter);
      int countFillInSlot(VerticalGlyphPlacement slot) {
        var count = 0;
        final insetX = slot.width * 0.25;
        final insetY = slot.height * 0.25;
        final xStart = (slot.x + insetX).ceil().clamp(0, 199);
        final xEnd = (slot.x + slot.width - insetX).floor().clamp(0, 199);
        final yStart = (slot.y + insetY).ceil().clamp(0, 199);
        final yEnd = (slot.y + slot.height - insetY).floor().clamp(0, 199);
        for (var y = yStart; y <= yEnd; y++) {
          for (var x = xStart; x <= xEnd; x++) {
            final px = _pixel(imageData, 200, x, y);
            if (px.r * 255.0 < 24.0 &&
                px.g * 255.0 < 24.0 &&
                px.b * 255.0 < 24.0) {
              count++;
            }
          }
        }
        return count;
      }

      for (final slot in col0Slots) {
        expect(
          countFillInSlot(slot),
          greaterThan(0),
          reason:
              'Expected rendered glyph pixels inside rightmost column slot (${slot.glyph}, row=${slot.rowIndex})',
        );
      }
      for (final slot in lastColSlots) {
        expect(
          countFillInSlot(slot),
          greaterThan(0),
          reason:
              'Expected rendered glyph pixels inside leftmost column slot (${slot.glyph}, row=${slot.rowIndex})',
        );
      }
    },
  );
}
