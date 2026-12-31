import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/reader/translation_coordinator.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

final Uint8List _kTinyPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, //
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, //
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, //
  0x42, 0x60, 0x82,
]);

class _SyncTestImageProvider extends ImageProvider<_SyncTestImageProvider> {
  const _SyncTestImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_SyncTestImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_SyncTestImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _SyncTestImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
  );
}

class _AllowLocalHttpOverrides extends HttpOverrides {}

class _FakeImageHttpAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody(
      Stream.value(_kTinyPng),
      200,
      headers: const {
        Headers.contentTypeHeader: <String>['image/png'],
      },
    );
  }
}

Future<ui.Image> _makeSolidImage(int w, int h, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = color,
  );
  return recorder.endRecording().toImage(w, h);
}

Future<ByteData> _captureBoundary(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  image!.dispose();
  return data!;
}

Color _pixelAt(ByteData data, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    data.getUint8(offset + 3),
    data.getUint8(offset),
    data.getUint8(offset + 1),
    data.getUint8(offset + 2),
  );
}

TranslationRegion _region({
  required String id,
  required Rect bounds,
  required String status,
  String? type,
  String? translatedText,
  String? userEditedText,
  int rawIndex = 0,
}) {
  return TranslationRegion(
    regionId: id,
    rawIndex: rawIndex,
    sourceLineIndices: const [0],
    originalText: 'ORIG_$id',
    translatedText: translatedText,
    userEditedText: userEditedText,
    bounds: OcrBounds(
      left: bounds.left,
      top: bounds.top,
      right: bounds.right,
      bottom: bounds.bottom,
    ),
    quad: [
      [bounds.left, bounds.top],
      [bounds.right, bounds.top],
      [bounds.right, bounds.bottom],
      [bounds.left, bounds.bottom],
    ],
    status: status,
    type: type,
  );
}

List<TranslationOverlayPainter> _findTranslationPainters(WidgetTester tester) =>
    tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<TranslationOverlayPainter>()
        .toList();

ComicSource _makeTestSource({
  required String key,
  required Future<Res<List<String>>> Function(String cid, String? eid)
  loadPages,
}) {
  return ComicSource(
    'Test Source $key',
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
    loadPages,
    null,
    null,
    '$key.js',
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
}

History _makeHistory(String sourceKey, String cid) {
  return History.fromMap(<String, dynamic>{
    'type': ComicType.fromKey(sourceKey).value,
    'time': DateTime.now().millisecondsSinceEpoch,
    'title': 'Test Comic $cid',
    'subtitle': 'Author',
    'cover': 'https://example.com/cover.png',
    'ep': 1,
    'page': 1,
    'id': cid,
    'readEpisode': <String>['1'],
    'max_page': 2,
  });
}

Future<void> _pumpUntilCondition(
  WidgetTester tester,
  bool Function() predicate, {
  String label = 'condition',
  String Function()? describe,
}) async {
  for (var i = 0; i < 200; i++) {
    if (predicate()) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 10));
  }
  throw StateError('Timed out waiting for ${describe != null ? describe() : label}');
}

void main() {
  // Initialize the Appdata I/O queue before testWidgets installs FakeAsync zones.
  appdata.settings.toJson();

  group('1. Whitelist & dual-track isolation', () {
    test('separates Track A, Track B, legacy compat, and hides noise/pending/failed/unknown-status/empty', () {
      final regions = <TranslationRegion>[
        _region(
          id: 'dlg_ok',
          bounds: const Rect.fromLTRB(0.05, 0.05, 0.40, 0.14),
          status: 'translated',
          type: 'dialogue',
          translatedText: '你好，世界！',
        ),
        _region(
          id: 'sfx_edited',
          bounds: const Rect.fromLTRB(0.05, 0.22, 0.30, 0.30),
          status: 'edited',
          type: 'sfx',
          translatedText: '原拟声',
          userEditedText: '轰隆隆',
        ),
        _region(
          id: 'unk_ok',
          bounds: const Rect.fromLTRB(0.55, 0.22, 0.85, 0.30),
          status: 'translated',
          type: 'unknown',
          translatedText: '店招文字',
        ),
        _region(
          id: 'noise_null',
          bounds: const Rect.fromLTRB(0.05, 0.40, 0.25, 0.46),
          status: 'translated',
          type: 'noise',
          translatedText: null,
        ),
        _region(
          id: 'noise_dirty_text',
          bounds: const Rect.fromLTRB(0.30, 0.40, 0.50, 0.46),
          status: 'translated',
          type: 'noise',
          translatedText: '不应渲染的噪点',
        ),
        _region(
          id: 'pending_with_residual',
          bounds: const Rect.fromLTRB(0.05, 0.50, 0.40, 0.58),
          status: 'pending',
          type: 'dialogue',
          translatedText: '残留对白',
        ),
        _region(
          id: 'pending_sfx_residual',
          bounds: const Rect.fromLTRB(0.45, 0.50, 0.70, 0.58),
          status: 'pending',
          type: 'sfx',
          translatedText: '残留拟声',
        ),
        _region(
          id: 'failed_with_residual',
          bounds: const Rect.fromLTRB(0.05, 0.62, 0.40, 0.70),
          status: 'failed',
          type: 'dialogue',
          translatedText: '失败残留',
        ),
        _region(
          id: 'queued_unknown_status',
          bounds: const Rect.fromLTRB(0.45, 0.62, 0.80, 0.70),
          status: 'queued',
          type: 'dialogue',
          translatedText: '未知状态',
        ),
        _region(
          id: 'empty_dialogue',
          bounds: const Rect.fromLTRB(0.05, 0.74, 0.35, 0.80),
          status: 'translated',
          type: 'dialogue',
          translatedText: '   ',
        ),
        _region(
          id: 'legacy_null_translated',
          bounds: const Rect.fromLTRB(0.55, 0.05, 0.90, 0.14),
          status: 'translated',
          type: null,
          translatedText: '旧版已译对白',
        ),
        _region(
          id: 'legacy_null_edited',
          bounds: const Rect.fromLTRB(0.55, 0.40, 0.90, 0.48),
          status: 'edited',
          type: null,
          userEditedText: '旧版人工编辑',
        ),
        _region(
          id: 'legacy_null_pending',
          bounds: const Rect.fromLTRB(0.55, 0.74, 0.90, 0.80),
          status: 'pending',
          type: null,
          translatedText: '旧版未译残留',
        ),
        _region(
          id: 'legacy_null_failed',
          bounds: const Rect.fromLTRB(0.55, 0.84, 0.90, 0.90),
          status: 'failed',
          type: null,
          translatedText: '旧版失败残留',
        ),
      ];

      final expectedTrackAIds = <String>{
        'dlg_ok',
        'legacy_null_translated',
        'legacy_null_edited',
      };
      final expectedTrackBIds = <String>{'sfx_edited', 'unk_ok'};

      final clusters = clusterTranslationRegions(regions);
      final pageClusters = clusterTranslationRegionsForPage(
        regions,
        pageAspectRatio: 0.75,
      );
      expect(
        clusters.expand((c) => c.regionIds).toSet(),
        equals(expectedTrackAIds),
      );
      expect(
        pageClusters.expand((c) => c.regionIds).toSet(),
        equals(expectedTrackAIds),
      );

      final rgba = Uint8List.fromList(
        List<int>.generate(100 * 100 * 4, (i) => 255),
      );
      final styles = estimatePageTranslationStylesFromRgba(
        rgbaBytes: rgba,
        imageWidth: 100,
        imageHeight: 100,
        regions: regions,
      );
      expect(styles.keys.toSet(), equals(expectedTrackAIds));

      const destRect = Rect.fromLTWH(0, 0, 800, 1200);
      final layout = computeTranslationClusterLayouts(
        regions: regions,
        destRect: destRect,
        cropRect: null,
        pageAspectRatio: 800 / 1200,
      );
      expect(
        layout.erasureRects.map((e) => e.regionId).toSet(),
        equals(expectedTrackAIds),
      );
      expect(
        layout.textBoxes.expand((b) => b.regionIds).toSet(),
        equals(expectedTrackAIds),
      );

      final footnotes = computeTranslationFootnoteLayouts(
        regions: regions,
        destRect: destRect,
        cropRect: null,
        erasureRects: layout.erasureRects,
        textBoxes: layout.textBoxes,
      );
      expect(
        footnotes.map((f) => f.regionId).toSet(),
        equals(expectedTrackBIds),
      );
      expect(
        footnotes.firstWhere((f) => f.regionId == 'sfx_edited').text,
        'PS: 轰隆隆',
      );
      expect(
        footnotes.firstWhere((f) => f.regionId == 'unk_ok').text,
        'PS: 店招文字',
      );

      // shouldDrawTranslationOverlay whitelist check
      expect(
        shouldDrawTranslationOverlay(enabled: true, regions: regions),
        isTrue,
      );
      expect(
        shouldDrawTranslationOverlay(
          enabled: false,
          regions: [regions.first],
        ),
        isFalse,
      );
      expect(
        shouldDrawTranslationOverlay(
          enabled: true,
          regions: [
            _region(
              id: 'only_sfx',
              bounds: const Rect.fromLTRB(0.1, 0.1, 0.3, 0.2),
              status: 'translated',
              type: 'sfx',
              translatedText: '咚',
            ),
          ],
        ),
        isTrue,
      );
      expect(
        shouldDrawTranslationOverlay(
          enabled: true,
          regions: [
            _region(
              id: 'only_noise',
              bounds: const Rect.fromLTRB(0.1, 0.1, 0.3, 0.2),
              status: 'translated',
              type: 'noise',
              translatedText: 'dirty',
            ),
            _region(
              id: 'only_pending',
              bounds: const Rect.fromLTRB(0.1, 0.3, 0.3, 0.4),
              status: 'pending',
              type: 'dialogue',
              translatedText: 'stale',
            ),
            _region(
              id: 'only_failed',
              bounds: const Rect.fromLTRB(0.1, 0.5, 0.3, 0.6),
              status: 'failed',
              type: 'sfx',
              translatedText: 'fail',
            ),
            _region(
              id: 'only_queued',
              bounds: const Rect.fromLTRB(0.1, 0.7, 0.3, 0.8),
              status: 'queued',
              type: 'dialogue',
              translatedText: 'q',
            ),
          ],
        ),
        isFalse,
      );
    });

    testWidgets('ComicImage skips sampling for Track B only pages and samples only Track A for mixed pages', (tester) async {
      final whiteImg = await tester.runAsync(
        () => _makeSolidImage(40, 40, Colors.white),
      );
      addTearDown(() => whiteImg?.dispose());

      var loaderCalls = 0;
      List<TranslationRegion>? lastEstimatedRegions;
      final samplingService = TranslationSamplingService(
        loader: ({
          required imageKey,
          required sourceKey,
          required cid,
          required eid,
        }) async {
          loaderCalls++;
          return _kTinyPng;
        },
        decoder: (_) async => TranslationDecodedPage(
          width: 40,
          height: 40,
          rgba: Uint8List.fromList(List<int>.filled(40 * 40 * 4, 255)),
        ),
        estimator: ({
          required rgbaBytes,
          required imageWidth,
          required imageHeight,
          required regions,
        }) {
          lastEstimatedRegions = regions;
          return {
            for (final r in regions)
              r.regionId: defaultTranslationRegionStyle(isDark: false),
          };
        },
      );

      final trackBOnlyDoc = TranslationDocument(
        schemaVersion: 1,
        sourceKey: 'src',
        cid: 'cid',
        eid: 'eid',
        ocrParamHash: 'hash',
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              _region(
                id: 'sfx_only',
                bounds: const Rect.fromLTRB(0.2, 0.2, 0.5, 0.4),
                status: 'translated',
                type: 'sfx',
                translatedText: '哗啦',
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 200,
            height: 200,
            child: ComicImage(
              image: _SyncTestImageProvider(whiteImg!),
              rawIndex: 0,
              debugTranslationDocument: trackBOnlyDoc,
              debugTranslationEnabled: true,
              debugSamplingService: samplingService,
              debugImageKey: 'page_0',
              debugSourceKey: 'src',
              debugCid: 'cid',
              debugEid: 'eid',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(loaderCalls, 0);
      expect(_findTranslationPainters(tester), hasLength(1));

      // Now update to mixed Track A + Track B document: sampling runs ONLY for Track A.
      final mixedDoc = TranslationDocument(
        schemaVersion: 1,
        sourceKey: 'src',
        cid: 'cid',
        eid: 'eid',
        ocrParamHash: 'hash',
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              _region(
                id: 'dlg_1',
                bounds: const Rect.fromLTRB(0.1, 0.1, 0.4, 0.2),
                status: 'translated',
                type: 'dialogue',
                translatedText: '对话',
              ),
              _region(
                id: 'sfx_1',
                bounds: const Rect.fromLTRB(0.2, 0.4, 0.5, 0.6),
                status: 'translated',
                type: 'sfx',
                translatedText: '咚',
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 200,
            height: 200,
            child: ComicImage(
              image: _SyncTestImageProvider(whiteImg),
              rawIndex: 0,
              debugTranslationDocument: mixedDoc,
              debugTranslationEnabled: true,
              debugSamplingService: samplingService,
              debugImageKey: 'page_0',
              debugSourceKey: 'src',
              debugCid: 'cid',
              debugEid: 'eid',
            ),
          ),
        ),
      );
      await _pumpUntilCondition(
        tester,
        () => loaderCalls == 1 && _findTranslationPainters(tester).isNotEmpty,
        label: 'mixed sampling complete',
      );
      expect(lastEstimatedRegions?.map((r) => r.regionId).toList(), ['dlg_1']);

      // shouldRepaint detects changes in type, status, and displayText
      final painterBase = _findTranslationPainters(tester).single;
      final painterChangedType = TranslationOverlayPainter(
        regions: [
          mixedDoc.pages.single.regions[0].copyWith(type: 'sfx'),
          mixedDoc.pages.single.regions[1],
        ],
        naturalSize: painterBase.naturalSize,
        outputSize: painterBase.outputSize,
        fit: painterBase.fit,
        cropRect: painterBase.cropRect,
        alignment: painterBase.alignment,
        isDark: painterBase.isDark,
      );
      final painterChangedStatus = TranslationOverlayPainter(
        regions: [
          mixedDoc.pages.single.regions[0].copyWith(status: 'pending'),
          mixedDoc.pages.single.regions[1],
        ],
        naturalSize: painterBase.naturalSize,
        outputSize: painterBase.outputSize,
        fit: painterBase.fit,
        cropRect: painterBase.cropRect,
        alignment: painterBase.alignment,
        isDark: painterBase.isDark,
      );
      final painterChangedText = TranslationOverlayPainter(
        regions: [
          mixedDoc.pages.single.regions[0].copyWith(translatedText: '改后对白'),
          mixedDoc.pages.single.regions[1],
        ],
        naturalSize: painterBase.naturalSize,
        outputSize: painterBase.outputSize,
        fit: painterBase.fit,
        cropRect: painterBase.cropRect,
        alignment: painterBase.alignment,
        isDark: painterBase.isDark,
      );
      final painterIdentical = TranslationOverlayPainter(
        regions: List<TranslationRegion>.of(mixedDoc.pages.single.regions),
        naturalSize: painterBase.naturalSize,
        outputSize: painterBase.outputSize,
        fit: painterBase.fit,
        cropRect: painterBase.cropRect,
        alignment: painterBase.alignment,
        isDark: painterBase.isDark,
        regionStyles: painterBase.regionStyles,
        textOrientationMode: painterBase.textOrientationMode,
      );

      expect(painterChangedType.shouldRepaint(painterBase), isTrue);
      expect(painterChangedStatus.shouldRepaint(painterBase), isTrue);
      expect(painterChangedText.shouldRepaint(painterBase), isTrue);
      expect(painterIdentical.shouldRepaint(painterBase), isFalse);
    });
  });

  group('2. PS: footnote layout, crop/dest clipping & collision avoidance', () {
    test('formats PS: prefix case-insensitively and preserves existing PS:/PS：', () {
      expect(formatTranslationFootnoteText('轰隆'), 'PS: 轰隆');
      expect(formatTranslationFootnoteText('  PS: 轰隆  '), 'PS: 轰隆');
      expect(formatTranslationFootnoteText('ps: swoosh'), 'ps: swoosh');
      expect(formatTranslationFootnoteText('PS：咚咚'), 'PS：咚咚');
      expect(formatTranslationFootnoteText('  ps：啪  '), 'ps：啪');
    });

    test('remaps cropRect, clips to destRect, and avoids anchor, dialogue erasure, and sibling footnotes', () {
      const destRect = Rect.fromLTWH(20, 40, 400, 600);
      const cropRect = Rect.fromLTWH(0.5, 0.0, 0.5, 1.0);

      final regions = <TranslationRegion>[
        // Out of crop (left half) -> skipped
        _region(
          id: 'sfx_left_out',
          bounds: const Rect.fromLTRB(0.1, 0.2, 0.3, 0.3),
          status: 'translated',
          type: 'sfx',
          translatedText: '左侧忽略',
        ),
        // Inside right half, near bottom edge -> Below collides with anchorRect, must place Above inside destRect
        _region(
          id: 'sfx_bottom',
          bounds: const Rect.fromLTRB(0.70, 0.92, 0.96, 0.99),
          status: 'translated',
          type: 'sfx',
          translatedText: '底部拟声词',
        ),
        // Inside right half, with a dialogue box directly below it -> must avoid dialogue erasure & anchor
        _region(
          id: 'sfx_blocked_below',
          bounds: const Rect.fromLTRB(0.60, 0.30, 0.80, 0.36),
          status: 'translated',
          type: 'sfx',
          translatedText: '避让对白',
        ),
        _region(
          id: 'dlg_below_sfx',
          bounds: const Rect.fromLTRB(0.55, 0.365, 0.85, 0.45),
          status: 'translated',
          type: 'dialogue',
          translatedText: '下方的对白气泡',
        ),
        // Two nearby sfx regions -> footnotes must not overlap each other
        _region(
          id: 'sfx_pair_1',
          bounds: const Rect.fromLTRB(0.60, 0.60, 0.78, 0.65),
          status: 'translated',
          type: 'sfx',
          translatedText: '第一声',
        ),
        _region(
          id: 'sfx_pair_2',
          bounds: const Rect.fromLTRB(0.60, 0.66, 0.78, 0.71),
          status: 'translated',
          type: 'unknown',
          translatedText: '第二声',
        ),
      ];

      final clusterLayout = computeTranslationClusterLayouts(
        regions: regions,
        destRect: destRect,
        cropRect: cropRect,
        pageAspectRatio: 400 / 600,
      );
      final footnotes = computeTranslationFootnoteLayouts(
        regions: regions,
        destRect: destRect,
        cropRect: cropRect,
        erasureRects: clusterLayout.erasureRects,
        textBoxes: clusterLayout.textBoxes,
      );

      expect(footnotes.any((f) => f.regionId == 'sfx_left_out'), isFalse);
      expect(footnotes, hasLength(4));

      for (final f in footnotes) {
        // Strictly inside destRect
        expect(f.rect.left, greaterThanOrEqualTo(destRect.left - 1e-6));
        expect(f.rect.top, greaterThanOrEqualTo(destRect.top - 1e-6));
        expect(f.rect.right, lessThanOrEqualTo(destRect.right + 1e-6));
        expect(f.rect.bottom, lessThanOrEqualTo(destRect.bottom + 1e-6));
        // Does not overlap own anchorRect
        expect(f.rect.overlaps(f.anchorRect), isFalse);
        // Does not overlap any Track A erasure or text box
        for (final er in clusterLayout.erasureRects) {
          expect(f.rect.overlaps(er.rect), isFalse);
        }
        for (final tb in clusterLayout.textBoxes) {
          expect(f.rect.overlaps(tb.rect), isFalse);
        }
      }

      // Check sfx_bottom placed above its anchorRect
      final bottomFn = footnotes.firstWhere((f) => f.regionId == 'sfx_bottom');
      expect(bottomFn.rect.bottom, lessThanOrEqualTo(bottomFn.anchorRect.top));

      // Check sfx_blocked_below avoided dialogue below and picked Above
      final blockedFn = footnotes.firstWhere(
        (f) => f.regionId == 'sfx_blocked_below',
      );
      expect(blockedFn.rect.bottom, lessThanOrEqualTo(blockedFn.anchorRect.top));

      // Check pair footnotes do not overlap each other
      final pair1 = footnotes.firstWhere((f) => f.regionId == 'sfx_pair_1');
      final pair2 = footnotes.firstWhere((f) => f.regionId == 'sfx_pair_2');
      expect(pair1.rect.overlaps(pair2.rect), isFalse);
    });

    test('falls back to minimum-overlap candidate strictly inside destRect when all 4 directions collide', () {
      const destRect = Rect.fromLTWH(0, 0, 120, 120);
      final regions = [
        _region(
          id: 'giant_sfx',
          bounds: const Rect.fromLTRB(0.05, 0.05, 0.95, 0.95),
          status: 'translated',
          type: 'sfx',
          translatedText: '全屏震动',
        ),
      ];
      final footnotes = computeTranslationFootnoteLayouts(
        regions: regions,
        destRect: destRect,
        cropRect: null,
      );
      expect(footnotes, hasLength(1));
      final r = footnotes.single.rect;
      expect(r.left, greaterThanOrEqualTo(destRect.left));
      expect(r.top, greaterThanOrEqualTo(destRect.top));
      expect(r.right, lessThanOrEqualTo(destRect.right));
      expect(r.bottom, lessThanOrEqualTo(destRect.bottom));
      expect(r.width, greaterThan(0));
      expect(r.height, greaterThan(0));
    });

    testWidgets('TranslationOverlayPainter leaves Track B anchor artwork untouched and draws pill outside', (tester) async {
      const canvasSize = Size(240, 240);
      final regions = [
        _region(
          id: 'sfx_art',
          bounds: const Rect.fromLTRB(0.25, 0.25, 0.75, 0.45),
          status: 'translated',
          type: 'sfx',
          translatedText: '轰隆',
        ),
      ];
      final painter = TranslationOverlayPainter(
        regions: regions,
        naturalSize: canvasSize,
        outputSize: canvasSize,
        fit: BoxFit.fill,
        cropRect: null,
        alignment: Alignment.center,
        isDark: false,
      );
      final footnotes = computeTranslationFootnoteLayouts(
        regions: regions,
        destRect: Offset.zero & canvasSize,
        cropRect: null,
      );
      expect(footnotes, hasLength(1));
      final fn = footnotes.single;

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: Container(
                width: 240,
                height: 240,
                color: const Color(0xFF22AA44),
                child: CustomPaint(painter: painter, size: canvasSize),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final data = await _captureBoundary(tester, boundaryKey);

      // Center of Track B anchorRect must remain untouched green artwork (no erasure box!).
      final anchorCenterPixel = _pixelAt(
        data,
        240,
        fn.anchorRect.center.dx.round(),
        fn.anchorRect.center.dy.round(),
      );
      expect(anchorCenterPixel, const Color(0xFF22AA44));

      // Inside footnote pill should differ from green background (pill rendered).
      final pillEdgePixel = _pixelAt(
        data,
        240,
        (fn.rect.left + 2).round(),
        (fn.rect.top + 2).round(),
      );
      expect(pillEdgePixel, isNot(const Color(0xFF22AA44)));
    });
  });

  group('3. Missing image degradation & ComicImage rendering', () {
    testWidgets('returns null safely from TranslationSamplingService on missing file and renders Track A + Track B', (tester) async {
      final greenImg = await tester.runAsync(
        () => _makeSolidImage(200, 200, const Color(0xFF109050)),
      );
      addTearDown(() => greenImg?.dispose());

      const missingImageKey =
          'file:///nonexistent_ios_sandbox_container/Documents/missing_page_0.jpg';
      final realService = TranslationSamplingService();

      final sampledDirect = await tester.runAsync(
        () => realService.sample(
          sourceKey: 'src_missing',
          cid: 'cid_missing',
          eid: 'eid_missing',
          rawIndex: 0,
          imageKey: missingImageKey,
          regions: [
            _region(
              id: 'dlg',
              bounds: const Rect.fromLTRB(0.1, 0.1, 0.5, 0.25),
              status: 'translated',
              type: 'dialogue',
              translatedText: '缺图降级对白',
            ),
          ],
        ),
      );
      expect(sampledDirect, isNull);

      final doc = TranslationDocument(
        schemaVersion: 1,
        sourceKey: 'src_missing',
        cid: 'cid_missing',
        eid: 'eid_missing',
        ocrParamHash: 'hash',
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              _region(
                id: 'dlg',
                bounds: const Rect.fromLTRB(0.10, 0.10, 0.50, 0.22),
                status: 'translated',
                type: 'dialogue',
                translatedText: '缺图回退对白',
              ),
              _region(
                id: 'sfx',
                bounds: const Rect.fromLTRB(0.20, 0.45, 0.60, 0.58),
                status: 'translated',
                type: 'sfx',
                translatedText: '咚咚',
              ),
              _region(
                id: 'unk',
                bounds: const Rect.fromLTRB(0.20, 0.72, 0.60, 0.82),
                status: 'edited',
                type: 'unknown',
                userEditedText: '背景标牌',
              ),
            ],
          ),
        ],
      );

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 240,
                height: 240,
                child: ComicImage(
                  image: _SyncTestImageProvider(greenImg!),
                  width: 240,
                  height: 240,
                  rawIndex: 0,
                  fit: BoxFit.fill,
                  debugTranslationDocument: doc,
                  debugTranslationEnabled: true,
                  debugSamplingService: realService,
                  debugImageKey: missingImageKey,
                  debugSourceKey: 'src_missing',
                  debugCid: 'cid_missing',
                  debugEid: 'eid_missing',
                ),
              ),
            ),
          ),
        ),
      );

      await _pumpUntilCondition(
        tester,
        () => _findTranslationPainters(tester).isNotEmpty,
        label: 'fallback painter mounted',
      );
      final painter = _findTranslationPainters(tester).single;
      expect(painter.regionStyles, isEmpty);

      final bytes = await _captureBoundary(tester, boundaryKey);
      // Track A dialogue area is erased with default light style (near white), NOT green artwork.
      final dlgPixel = _pixelAt(bytes, 240, 30, 30);
      expect(dlgPixel, isNot(const Color(0xFF109050)));

      // Track B sfx anchor center remains original green artwork (not erased).
      final sfxAnchorCenter = _pixelAt(bytes, 240, 96, 124);
      expect(sfxAnchorCenter, const Color(0xFF109050));
    });
  });

  group('4. Full E2E integration: Reader (autoOcrMode=off) -> Coordinator -> LLM -> Storage -> notify -> ComicImage', () {
    late Directory tempRoot;

    setUpAll(() async {
      tempRoot = await Directory.systemTemp.createTemp('venera_4b5b_e2e_');
      AppTranslation.translations = {};
      App.dataPath = p.join(tempRoot.path, 'data');
      App.cachePath = p.join(tempRoot.path, 'cache');
      Directory(App.dataPath).createSync(recursive: true);
      Directory(App.cachePath).createSync(recursive: true);
      App.isInitialized = true;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => App.dataPath,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('flutter_memory_info'),
            (call) async => null,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            (call) async => false,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async {
              if (call.method == 'read') {
                final args = Map<Object?, Object?>.from(call.arguments as Map);
                final key = args['key'] as String?;
                if (key == 'venera.translation.credentials.p_e2e') {
                  return jsonEncode(<String, Object?>{'apiKey': 'sk-e2e-secret'});
                }
              }
              return null;
            },
          );

      AppDio.testHttpClientAdapterFactory = () => _FakeImageHttpAdapter();
      await HistoryManager().init();
      HistoryManager().clearHistory();
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
      DataSync();
    });

    tearDownAll(() async {
      AppDio.testHttpClientAdapterFactory = null;
      for (final channel in const [
        'plugins.flutter.io/path_provider',
        'flutter_memory_info',
        'window_manager',
        'plugins.it_nomads.com/flutter_secure_storage',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(channel), null);
      }
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
      App.isInitialized = false;
    });

    testWidgets('autoOcrMode=off with translationOverlayEnabled=true drives real coordinator, storage, notifier, and dual-track ComicImage', (tester) async {
      const sourceKey = 'e2e_4b5b_src';
      const cid = 'e2e_4b5b_cid';
      const eid = 'ep1';

      // Configure Reader settings: autoOcrMode OFF, translationOverlayEnabled ON.
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['enablePageAnimation'] = false;
      appdata.settings['preloadImageCount'] = 0;
      appdata.settings['readerScreenPicNumberForPortrait'] = 1;
      appdata.settings['readerScreenPicNumberForLandscape'] = 1;
      appdata.settings['showSingleImageOnFirstPage'] = false;
      appdata.settings['showChapterComments'] = false;
      appdata.settings['showChapterCommentsAtEnd'] = false;
      appdata.settings['ocrAutoRecognize'] = false;
      appdata.settings.removeForTesting('ocrAutoRecognizeMode');
      appdata.settings['ocrOverlayMode'] = 0;
      appdata.settings['ocrSourceLanguage'] = 'en-US';
      appdata.settings['ocrRecognitionLanguages'] = <String>[];
      appdata.settings['ocrRecognitionLevel'] = 'accurate';
      appdata.settings['ocrUsesLanguageCorrection'] = true;
      appdata.settings['ocrAutomaticallyDetectsLanguage'] = false;
      appdata.settings['ocrMinimumTextHeight'] = null;
      appdata.settings['ocrRegionOfInterest'] = null;
      appdata.settings['ocrRevision'] = null;
      appdata.settings['ocrOrientationOverride'] = null;
      appdata.settings['ocrCustomWords'] = <String>[];
      appdata.settings['translationOverlayEnabled'] = true;
      appdata.settings['translationAutoMode'] = 'visibleOnly';
      appdata.settings['eventsEnabled'] = false;
      appdata.settings.setEnabledDeviceSpecificSettings(false);
      appdata.settings.resetDeviceReaderSettings();
      appdata.settings.setRawForTesting(
        'comicSpecificSettings',
        <String, dynamic>{},
      );

      const pageImageUrl = 'https://img.test/page_0.png';

      // Seed existing OCR document matching Reader's OCR options.
      final paramHash = buildOcrParamHashFromOptions(
        readReaderOcrOptions(cid: cid, sourceKey: sourceKey),
      );
      final ocrDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'E2E Comic',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '1',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        recognitionLanguages: const ['en-US'],
        appVersion: '1.0',
        chapters: [
          OcrChapter(
            eid: eid,
            pages: [
              OcrPage(
                rawIndex: 0,
                pageNumber: 1,
                imageKey: pageImageUrl,
                imageWidth: 1,
                imageHeight: 1,
                sha256: 'sha_0',
                elapsedMs: 12,
                lines: const [
                  OcrLine(
                    text: 'Wait for me!',
                    confidence: 0.99,
                    bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                    quad: [
                      [0.1, 0.1],
                      [0.5, 0.1],
                      [0.5, 0.2],
                      [0.1, 0.2],
                    ],
                  ),
                  OcrLine(
                    text: 'CRASH!!',
                    confidence: 0.94,
                    bounds: OcrBounds(left: 0.2, top: 0.45, right: 0.6, bottom: 0.55),
                    quad: [
                      [0.2, 0.45],
                      [0.6, 0.45],
                      [0.6, 0.55],
                      [0.2, 0.55],
                    ],
                  ),
                  OcrLine(
                    text: '14',
                    confidence: 0.85,
                    bounds: OcrBounds(left: 0.85, top: 0.9, right: 0.95, bottom: 0.96),
                    quad: [
                      [0.85, 0.9],
                      [0.95, 0.9],
                      [0.95, 0.96],
                      [0.85, 0.96],
                    ],
                  ),
                  OcrLine(
                    text: 'CAFE',
                    confidence: 0.91,
                    bounds: OcrBounds(left: 0.6, top: 0.15, right: 0.85, bottom: 0.24),
                    quad: [
                      [0.6, 0.15],
                      [0.85, 0.15],
                      [0.85, 0.24],
                      [0.6, 0.24],
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      await tester.runAsync(
        () => OcrStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          document: ocrDoc,
        ),
      );

      // Start an in-process mock LLM HTTP server (real HttpServer via runAsync)
      // so Reader's own ReaderTranslationCoordinator executes end-to-end.
      late HttpServer server;
      var llmRequests = 0;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((HttpRequest req) async {
          llmRequests++;
          await req.drain<void>();
          final payload = jsonEncode({
            'id': 'chatcmpl-e2e',
            'object': 'chat.completion',
            'choices': [
              {
                'index': 0,
                'message': {
                  'role': 'assistant',
                  'content': jsonEncode([
                    {
                      'index': 1,
                      'type': 'dialogue',
                      'translation': '等等我！',
                      'confidence': 0.98,
                    },
                    {
                      'index': 2,
                      'type': 'sfx',
                      'translation': '轰隆！！',
                      'confidence': 0.90,
                    },
                    {
                      'index': 3,
                      'type': 'noise',
                      'translation': null,
                      'confidence': 0.99,
                    },
                    {
                      'index': 4,
                      'type': 'unknown',
                      'translation': '咖啡馆',
                      'confidence': 0.72,
                    },
                  ]),
                },
                'finish_reason': 'stop',
              },
            ],
          });
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..headers.set(HttpHeaders.connectionHeader, 'close')
            ..write(payload);
          await req.response.close();
        });
      });
      addTearDown(() async {
        await tester.runAsync(() => server.close(force: true));
      });

      // Configure active translation provider pointing to the local mock LLM server.
      appdata.settings['translationProviders'] = [
        TranslationProviderMetadata(
          providerId: 'p_e2e',
          displayName: 'E2E Local Mock',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'http://127.0.0.1:${server.port}',
          model: 'gpt-e2e',
          requiresApiKey: true,
        ).toJson(),
      ];
      appdata.settings['activeTranslationProviderId'] = 'p_e2e';
      appdata.settings['translationSourceLanguage'] = 'en';
      appdata.settings['translationTargetLanguages'] = ['zh-CN'];
      appdata.settings['translationTargetLanguage'] = 'zh-CN';

      final source = _makeTestSource(
        key: sourceKey,
        loadPages: (_, _) async => Res([pageImageUrl]),
      );
      ComicSourceManager().add(source);
      addTearDown(() => ComicSourceManager().remove(sourceKey));

      final beforeNotifyCount = translationOverlayChangedNotifier.value;
      final readerKey = GlobalKey<ReaderState>();

      await HttpOverrides.runWithHttpOverrides(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  key: readerKey,
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'E2E Comic',
                  chapters: const ComicChapters(<String, String>{eid: 'Ep 1'}),
                  history: _makeHistory(sourceKey, cid),
                  initialChapter: 1,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                ),
              ),
            ),
          );

          // Wait for Reader -> ReaderTranslationCoordinator -> Storage -> notifyTranslationOverlayChanged -> ComicImage
          await _pumpUntilCondition(
            tester,
            () =>
                llmRequests >= 1 &&
                translationOverlayChangedNotifier.value > beforeNotifyCount &&
                _findTranslationPainters(tester).isNotEmpty,
            describe: () =>
                'E2E dual-track painter mounted (llmRequests=$llmRequests, '
                'notify=${translationOverlayChangedNotifier.value}>$beforeNotifyCount, '
                'painters=${_findTranslationPainters(tester).length}, '
                'inFlight=${readerKey.currentState?.debugTranslationCoordinator?.inFlightCount}, '
                'failed=${readerKey.currentState?.debugTranslationCoordinator?.debugAutoFailedTaskKeys}, '
                'images=${readerKey.currentState?.images}, '
                'visibleScreens=${readerKey.currentState?.visibleScreens.length}, '
                'comicImages=${find.byType(ComicImage).evaluate().length}, '
                'overlayEnabled=${readTranslationOverlayEnabled(cid, sourceKey)})',
          );

          final savedDoc = await tester.runAsync(
            () => TranslationStorage.readDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: eid,
              ocrParamHash: paramHash,
            ),
          );
          expect(savedDoc, isNotNull);
          final savedRegions = savedDoc!.pages.single.regions;
          expect(savedRegions.map((r) => r.type).toList(), [
            'dialogue',
            'sfx',
            'noise',
            'unknown',
          ]);

          // Verify ComicImage's mounted TranslationOverlayPainter holds the persisted mixed regions
          // and produces Track A (dialogue only) + Track B (sfx & unknown) layouts cleanly.
          final painter = _findTranslationPainters(tester).first;
          expect(painter.regions, hasLength(4));

          final clusterLayout = computeTranslationClusterLayouts(
            regions: painter.regions,
            destRect: const Rect.fromLTWH(0, 0, 400, 600),
            cropRect: painter.cropRect,
          );
          expect(
            clusterLayout.erasureRects.map((e) => e.regionId).toList(),
            [savedRegions[0].regionId],
          );
          expect(
            clusterLayout.textBoxes.map((b) => b.text).toList(),
            ['等等我！'],
          );

          final footnotes = computeTranslationFootnoteLayouts(
            regions: painter.regions,
            destRect: const Rect.fromLTWH(0, 0, 400, 600),
            cropRect: painter.cropRect,
            erasureRects: clusterLayout.erasureRects,
            textBoxes: clusterLayout.textBoxes,
          );
          expect(footnotes.map((f) => f.text).toSet(), {
            'PS: 轰隆！！',
            'PS: 咖啡馆',
          });

          final ocrMenuFinder = find.byWidgetPredicate(
            (widget) =>
                widget is PopupMenuButton<String> && widget.tooltip == 'OCR',
          );
          expect(ocrMenuFinder, findsOneWidget);
          final ocrMenu = tester.widget<PopupMenuButton<String>>(
            ocrMenuFinder,
          );
          final ocrMenuValues = ocrMenu
              .itemBuilder(tester.element(ocrMenuFinder))
              .whereType<PopupMenuItem<String>>()
              .map((item) => item.value)
              .whereType<String>()
              .toSet();
          expect(
            ocrMenuValues,
            containsAll([
              'translation_toggle',
              'translation_auto_off',
              'translation_auto_visible',
              'translation_auto_preload',
              'translation_manual',
              'translation_manual_retranslate',
            ]),
          );
        },
        _AllowLocalHttpOverrides(),
      );

      // Cleanly unmount Reader and drain any idle HTTP/Reader timers.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.runAsync(() => appdata.saveData(false));
    });

    testWidgets('TranslationAutoMode follows comic -> device -> global 3-tier scope and emits notifier', (tester) async {
      const cid = 'scope_cid';
      const src = 'scope_src';

      appdata.settings['translationAutoMode'] = 'off';
      appdata.settings.setEnabledDeviceSpecificSettings(false);
      appdata.settings.resetDeviceReaderSettings();
      appdata.settings.setRawForTesting('comicSpecificSettings', <String, dynamic>{});

      expect(readTranslationAutoMode(cid, src), TranslationAutoMode.off);

      var notifyCount = 0;
      void onModeChanged() => notifyCount++;
      translationAutoModeChangedNotifier.addListener(onModeChanged);
      addTearDown(
        () => translationAutoModeChangedNotifier.removeListener(onModeChanged),
      );

      await tester.runAsync(
        () => writeTranslationAutoMode(cid, src, TranslationAutoMode.visibleOnly),
      );
      expect(readTranslationAutoMode(cid, src), TranslationAutoMode.visibleOnly);
      expect(notifyCount, 1);

      // Device scope overrides global when enabled
      appdata.settings.setEnabledDeviceSpecificSettings(true);
      await tester.runAsync(
        () => writeTranslationAutoMode(
          cid,
          src,
          TranslationAutoMode.visibleAndPreload,
        ),
      );
      expect(
        readTranslationAutoMode(cid, src),
        TranslationAutoMode.visibleAndPreload,
      );
      expect(
        appdata.settings['translationAutoMode'],
        TranslationAutoMode.visibleOnly.wireName,
      );

      // Comic scope overrides device when enabled
      appdata.settings.setEnabledComicSpecificSettings(cid, src, true);
      await tester.runAsync(
        () => writeTranslationAutoMode(cid, src, TranslationAutoMode.off),
      );
      expect(readTranslationAutoMode(cid, src), TranslationAutoMode.off);
      expect(
        appdata.settings.getDeviceTranslationAutoMode(),
        TranslationAutoMode.visibleAndPreload,
      );
      await tester.runAsync(() => appdata.saveData(false));
    });

    testWidgets('Reader decouples autoMode from overlay, honors visibleOnly vs visibleAndPreload, handles manual translation, and supports cross-parameter imported OCR', (tester) async {
      const sourceKey = 'e2e_stage1_matrix_src';
      const cid = 'e2e_stage1_matrix_cid';
      const eid = 'ep1';

      // Clean leftover OCR/translation directories from prior test in same tempRoot
      for (final dirName in const ['ocr', 'ocr_translations']) {
        final d = Directory(p.join(App.dataPath, dirName));
        if (d.existsSync()) d.deleteSync(recursive: true);
      }

      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['enablePageAnimation'] = false;
      appdata.settings['preloadImageCount'] = 1;
      appdata.settings['readerScreenPicNumberForPortrait'] = 1;
      appdata.settings['readerScreenPicNumberForLandscape'] = 1;
      appdata.settings['showSingleImageOnFirstPage'] = false;
      appdata.settings['showChapterComments'] = false;
      appdata.settings['showChapterCommentsAtEnd'] = false;
      appdata.settings['ocrAutoRecognize'] = false;
      appdata.settings.removeForTesting('ocrAutoRecognizeMode');
      appdata.settings['ocrOverlayMode'] = 0;
      appdata.settings['ocrSourceLanguage'] = 'en-US';
      appdata.settings['ocrRecognitionLanguages'] = <String>[];
      appdata.settings['ocrRecognitionLevel'] = 'accurate';
      appdata.settings['ocrUsesLanguageCorrection'] = true;
      appdata.settings['ocrAutomaticallyDetectsLanguage'] = false;
      appdata.settings['ocrMinimumTextHeight'] = null;
      appdata.settings['ocrRegionOfInterest'] = null;
      appdata.settings['ocrRevision'] = null;
      appdata.settings['ocrOrientationOverride'] = null;
      appdata.settings['ocrCustomWords'] = <String>[];
      // Start with TranslationAutoMode.off and overlay ON -> must NOT call LLM!
      appdata.settings['translationAutoMode'] = 'off';
      appdata.settings['translationOverlayEnabled'] = true;
      appdata.settings['eventsEnabled'] = false;
      appdata.settings.setEnabledDeviceSpecificSettings(false);
      appdata.settings.resetDeviceReaderSettings();
      appdata.settings.setRawForTesting(
        'comicSpecificSettings',
        <String, dynamic>{},
      );

      // Seed cross-parameter imported OCR (usesLanguageCorrection: false != Reader default true)
      final importedOcrDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Cross Param Comic',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: false,
        recognitionLanguages: const ['en-US'],
        appVersion: '1.0',
        chapters: [
          OcrChapter(
            eid: eid,
            pages: [
              OcrPage(
                rawIndex: 0,
                pageNumber: 1,
                imageKey: 'https://img.test/p0.png',
                imageWidth: 100,
                imageHeight: 140,
                sha256: 'sha_p0',
                elapsedMs: 10,
                lines: const [
                  OcrLine(
                    text: 'Page 0 line',
                    confidence: 0.99,
                    bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
                    quad: [
                      [0.1, 0.1],
                      [0.5, 0.1],
                      [0.5, 0.2],
                      [0.1, 0.2],
                    ],
                  ),
                ],
              ),
              OcrPage(
                rawIndex: 1,
                pageNumber: 2,
                imageKey: 'https://img.test/p1.png',
                imageWidth: 100,
                imageHeight: 140,
                sha256: 'sha_p1',
                elapsedMs: 10,
                lines: const [
                  OcrLine(
                    text: 'Page 1 preload line',
                    confidence: 0.98,
                    bounds: OcrBounds(left: 0.1, top: 0.3, right: 0.6, bottom: 0.4),
                    quad: [
                      [0.1, 0.3],
                      [0.6, 0.3],
                      [0.6, 0.4],
                      [0.1, 0.4],
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final importedParamHash = buildOcrParamHashFromDocument(importedOcrDoc);
      await tester.runAsync(
        () => OcrStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: importedParamHash,
          document: importedOcrDoc,
        ),
      );

      late HttpServer server;
      final requestedUserPrompts = <String>[];
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((HttpRequest req) async {
          final bodyText = await utf8.decoder.bind(req).join();
          requestedUserPrompts.add(bodyText);
          final isPage1 = bodyText.contains('Page 1 preload line');
          final payload = jsonEncode({
            'id': 'chatcmpl-matrix',
            'object': 'chat.completion',
            'choices': [
              {
                'index': 0,
                'message': {
                  'role': 'assistant',
                  'content': jsonEncode([
                    {
                      'index': 1,
                      'type': 'dialogue',
                      'translation': isPage1 ? '第1页预加载译文' : '第0页导入译文',
                      'confidence': 0.96,
                    },
                  ]),
                },
                'finish_reason': 'stop',
              },
            ],
          });
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..headers.set(HttpHeaders.connectionHeader, 'close')
            ..write(payload);
          await req.response.close();
        });
      });
      addTearDown(() async {
        await tester.runAsync(() => server.close(force: true));
      });

      appdata.settings['translationProviders'] = [
        TranslationProviderMetadata(
          providerId: 'p_e2e',
          displayName: 'Matrix Local Mock',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'http://127.0.0.1:${server.port}',
          model: 'gpt-matrix',
          requiresApiKey: true,
        ).toJson(),
      ];
      appdata.settings['activeTranslationProviderId'] = 'p_e2e';
      appdata.settings['translationSourceLanguage'] = 'en';
      appdata.settings['translationTargetLanguages'] = ['zh-CN'];
      appdata.settings['translationTargetLanguage'] = 'zh-CN';

      final source = _makeTestSource(
        key: sourceKey,
        loadPages: (_, _) async => const Res([
          'https://img.test/p0.png',
          'https://img.test/p1.png',
        ]),
      );
      ComicSourceManager().add(source);
      addTearDown(() => ComicSourceManager().remove(sourceKey));

      final readerKey = GlobalKey<ReaderState>();

      await HttpOverrides.runWithHttpOverrides(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              builder: (context, child) =>
                  WindowFrame(child ?? const SizedBox()),
              home: Scaffold(
                body: Reader(
                  key: readerKey,
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'Matrix Comic',
                  chapters: const ComicChapters(<String, String>{eid: 'Ep 1'}),
                  history: _makeHistory(sourceKey, cid),
                  initialChapter: 1,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                ),
              ),
            ),
          );

          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();

          final state = readerKey.currentState!;
          // 1) TranslationAutoMode.off + overlay ON -> ZERO LLM calls!
          expect(requestedUserPrompts, isEmpty);

          // 2) Turn overlay OFF and manually translate page 0 -> translates & persists in background without rendering!
          await tester.runAsync(() => state.setTranslationOverlayEnabled(false));
          await tester.pump();
          expect(_findTranslationPainters(tester), isEmpty);

          Future<ManualTranslationResult?>? manualFuture;
          await tester.runAsync(() async {
            manualFuture = state.translateCurrentVisiblePagesManually();
          });
          await _pumpUntilCondition(
            tester,
            () => requestedUserPrompts.length == 1,
            label: 'manual translation request sent',
          );
          await _pumpUntilCondition(
            tester,
            () =>
                state.debugTranslationCoordinator?.status.phase ==
                TranslationCoordinatorPhase.succeeded,
            label: 'manual translation persisted',
          );
          final manualResult = await tester.runAsync(() => manualFuture!);
          await tester.pump();
          expect(manualResult!.isSuccess, isTrue);
          expect(manualResult.succeededPages, 1);
          expect(manualResult.translatedRegions, 1);
          expect(requestedUserPrompts, hasLength(1));
          expect(_findTranslationPainters(tester), isEmpty);

          // Verify saved under importedParamHash even though overlay is OFF
          final savedAfterManual = await tester.runAsync(
            () => TranslationStorage.readDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: eid,
              ocrParamHash: importedParamHash,
            ),
          );
          expect(
            savedAfterManual?.pages
                .firstWhere((page) => page.rawIndex == 0)
                .regions
                .single
                .translatedText,
            '第0页导入译文',
          );

          // 3) Re-enable overlay -> reads persisted cross-param translation and mounts painter WITHOUT new LLM call!
          await tester.runAsync(() => state.setTranslationOverlayEnabled(true));
          await _pumpUntilCondition(
            tester,
            () => _findTranslationPainters(tester).isNotEmpty,
            label: 'overlay renders persisted cross-param translation',
          );
          expect(requestedUserPrompts, hasLength(1));
          expect(
            _findTranslationPainters(tester).first.regions.single.translatedText,
            '第0页导入译文',
          );

          // 4) Switch to visibleOnly while preload page 1 is ready -> does NOT translate preload page 1!
          state.onPreloadWindowUpdatedForOcr(const <int>{1});
          state.onPreloadRawPageReadyForOcr(rawIndex: 1, chapter: 1, eid: eid);
          await tester.runAsync(
            () => state.setTranslationAutoMode(TranslationAutoMode.visibleOnly),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          expect(requestedUserPrompts, hasLength(1));

          // 5) Switch to visibleAndPreload -> automatically schedules & translates ready preload page 1!
          await tester.runAsync(
            () => state.setTranslationAutoMode(
              TranslationAutoMode.visibleAndPreload,
            ),
          );
          await _pumpUntilCondition(
            tester,
            () => requestedUserPrompts.length == 2,
            label: 'preload page 1 translated under visibleAndPreload',
          );
          await _pumpUntilCondition(
            tester,
            () =>
                state.debugTranslationCoordinator?.status.phase ==
                TranslationCoordinatorPhase.succeeded,
            label: 'preload page 1 translation persisted',
          );
          final savedWithPreload = await tester.runAsync(
            () => TranslationStorage.readDocument(
              sourceKey: sourceKey,
              cid: cid,
              eid: eid,
              ocrParamHash: importedParamHash,
            ),
          );
          expect(
            savedWithPreload?.pages
                .firstWhere((p) => p.rawIndex == 1)
                .regions
                .single
                .translatedText,
            '第1页预加载译文',
          );
        },
        _AllowLocalHttpOverrides(),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.runAsync(() => appdata.saveData(false));
    });
  });

  group('5. Apple Vision Schema v1 multi-resolution compatibility', () {
    test('handles representative 1125x1600 portrait and 1280x910 landscape pages with split cropRect', () {
      final appleVisionJson = <String, dynamic>{
        'schemaVersion': 1,
        'sourceKey': 'local_apple_vision',
        'cid': 'apple_cid',
        'title': 'Apple Vision Sample',
        'sourceLanguage': 'en-US',
        'ocrEngine': 'AppleVision',
        'ocrRevision': '3',
        'recognitionLevel': 'accurate',
        'usesLanguageCorrection': false,
        'appVersion': '4.3.2',
        'chapters': [
          {
            'eid': 'ep_av',
            'pages': [
              {
                'rawIndex': 0,
                'pageNumber': 1,
                'imageKey': 'p0.jpg',
                'imageWidth': 1125,
                'imageHeight': 1600,
                'sha256': 'sha_p0',
                'elapsedMs': 110,
                'lines': [
                  {
                    'text': 'WAIT RIGHT THERE!',
                    'confidence': 1.0,
                    'bounds': {
                      'left': 0.14,
                      'top': 0.08,
                      'right': 0.38,
                      'bottom': 0.14,
                    },
                    'quad': [
                      [0.14, 0.08],
                      [0.38, 0.08],
                      [0.38, 0.14],
                      [0.14, 0.14],
                    ],
                  },
                  {
                    'text': 'WHOOSH',
                    'confidence': 0.5,
                    'bounds': {
                      'left': 0.62,
                      'top': 0.88,
                      'right': 0.90,
                      'bottom': 0.95,
                    },
                    'quad': [
                      [0.62, 0.88],
                      [0.90, 0.88],
                      [0.90, 0.95],
                      [0.62, 0.95],
                    ],
                  },
                  {
                    'text': '23',
                    'confidence': 0.9,
                    'bounds': {
                      'left': 0.48,
                      'top': 0.96,
                      'right': 0.52,
                      'bottom': 0.99,
                    },
                    'quad': [
                      [0.48, 0.96],
                      [0.52, 0.96],
                      [0.52, 0.99],
                      [0.48, 0.99],
                    ],
                  },
                ],
              },
              {
                'rawIndex': 1,
                'pageNumber': 2,
                'imageKey': 'p1.jpg',
                'imageWidth': 1280,
                'imageHeight': 910,
                'sha256': 'sha_p1',
                'elapsedMs': 95,
                'lines': [
                  {
                    'text': 'LEFT SPREAD',
                    'confidence': 1.0,
                    'bounds': {
                      'left': 0.12,
                      'top': 0.20,
                      'right': 0.34,
                      'bottom': 0.30,
                    },
                    'quad': [
                      [0.12, 0.20],
                      [0.34, 0.20],
                      [0.34, 0.30],
                      [0.12, 0.30],
                    ],
                  },
                  {
                    'text': 'BANG!',
                    'confidence': 0.6,
                    'bounds': {
                      'left': 0.70,
                      'top': 0.40,
                      'right': 0.88,
                      'bottom': 0.50,
                    },
                    'quad': [
                      [0.70, 0.40],
                      [0.88, 0.40],
                      [0.88, 0.50],
                      [0.70, 0.50],
                    ],
                  },
                  {
                    'text': 'CHAPTER 1',
                    'confidence': 0.85,
                    'bounds': {
                      'left': 0.60,
                      'top': 0.10,
                      'right': 0.78,
                      'bottom': 0.16,
                    },
                    'quad': [
                      [0.60, 0.10],
                      [0.78, 0.10],
                      [0.78, 0.16],
                      [0.60, 0.16],
                    ],
                  },
                ],
              },
            ],
          },
        ],
      };

      final ocrDoc = OcrDocument.fromJson(appleVisionJson);
      final pages = ocrDoc.chapters.single.pages;

      // Page 0 (1125x1600 portrait)
      final p0Base = buildTranslationRegionsFromOcrPage('ep_av', pages[0]);
      final p0Regions = [
        p0Base[0].copyWith(
          status: 'translated',
          type: 'dialogue',
          translatedText: '站在那别动！',
        ),
        p0Base[1].copyWith(
          status: 'translated',
          type: 'sfx',
          translatedText: '呼——',
        ),
        p0Base[2].copyWith(
          status: 'translated',
          type: 'noise',
          clearTranslatedText: true,
        ),
      ];
      const p0Dest = Rect.fromLTWH(0, 0, 1125, 1600);
      final p0Cluster = computeTranslationClusterLayouts(
        regions: p0Regions,
        destRect: p0Dest,
        cropRect: null,
        pageAspectRatio: 1125 / 1600,
      );
      final p0Footnotes = computeTranslationFootnoteLayouts(
        regions: p0Regions,
        destRect: p0Dest,
        cropRect: null,
        erasureRects: p0Cluster.erasureRects,
        textBoxes: p0Cluster.textBoxes,
      );
      expect(p0Cluster.erasureRects.map((e) => e.regionId).toList(), [
        p0Base[0].regionId,
      ]);
      expect(p0Footnotes.map((f) => f.regionId).toList(), [p0Base[1].regionId]);
      for (final r in [
        ...p0Cluster.erasureRects.map((e) => e.rect),
        ...p0Cluster.textBoxes.map((b) => b.rect),
        ...p0Footnotes.map((f) => f.rect),
      ]) {
        expect(r.left, greaterThanOrEqualTo(p0Dest.left - 1e-6));
        expect(r.top, greaterThanOrEqualTo(p0Dest.top - 1e-6));
        expect(r.right, lessThanOrEqualTo(p0Dest.right + 1e-6));
        expect(r.bottom, lessThanOrEqualTo(p0Dest.bottom + 1e-6));
      }

      // Page 1 (1280x910 landscape, split right half cropRect)
      final p1Base = buildTranslationRegionsFromOcrPage('ep_av', pages[1]);
      final p1Regions = [
        p1Base[0].copyWith(
          status: 'translated',
          type: 'dialogue',
          translatedText: '左半跨页',
        ),
        p1Base[1].copyWith(
          status: 'translated',
          type: 'sfx',
          translatedText: '砰！',
        ),
        p1Base[2].copyWith(
          status: 'translated',
          type: 'unknown',
          translatedText: '第一章',
        ),
      ];
      const p1Dest = Rect.fromLTWH(0, 0, 640, 910);
      const rightCrop = Rect.fromLTWH(0.5, 0.0, 0.5, 1.0);
      final p1Cluster = computeTranslationClusterLayouts(
        regions: p1Regions,
        destRect: p1Dest,
        cropRect: rightCrop,
        pageAspectRatio: 1280 / 910,
      );
      final p1Footnotes = computeTranslationFootnoteLayouts(
        regions: p1Regions,
        destRect: p1Dest,
        cropRect: rightCrop,
        erasureRects: p1Cluster.erasureRects,
        textBoxes: p1Cluster.textBoxes,
      );
      expect(p1Cluster.erasureRects, isEmpty);
      expect(p1Cluster.textBoxes, isEmpty);
      expect(
        p1Footnotes.map((f) => f.regionId).toSet(),
        {p1Base[1].regionId, p1Base[2].regionId},
      );
      for (final f in p1Footnotes) {
        expect(f.rect.left, greaterThanOrEqualTo(p1Dest.left - 1e-6));
        expect(f.rect.top, greaterThanOrEqualTo(p1Dest.top - 1e-6));
        expect(f.rect.right, lessThanOrEqualTo(p1Dest.right + 1e-6));
        expect(f.rect.bottom, lessThanOrEqualTo(p1Dest.bottom + 1e-6));
      }
    });
  });
}
