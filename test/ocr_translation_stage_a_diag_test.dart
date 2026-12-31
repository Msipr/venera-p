import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_bubble_probe.dart';
import 'package:venera/pages/reader/reader.dart';

TranslationRegion _region(
  String id, {
  required String type,
  required double left,
  required double top,
  required double right,
  required double bottom,
  String text = 'hello world',
}) {
  return TranslationRegion(
    regionId: id,
    rawIndex: 0,
    sourceLineIndices: const [0],
    originalText: 'original-$id',
    bounds: OcrBounds(left: left, top: top, right: right, bottom: bottom),
    quad: const [],
    status: 'translated',
    translatedText: text,
    type: type,
  );
}

Uint8List _whiteRgba(int w, int h) {
  final bytes = Uint8List(w * h * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = 255;
    bytes[i + 1] = 255;
    bytes[i + 2] = 255;
    bytes[i + 3] = 255;
  }
  return bytes;
}

class _SyncImageProvider extends ImageProvider<_SyncImageProvider> {
  const _SyncImageProvider(this.image);
  final ui.Image image;
  @override
  Future<_SyncImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_SyncImageProvider>(this);
  @override
  ImageStreamCompleter loadImage(
    _SyncImageProvider key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
        SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
      );
}

/// Test double for the existing debugSamplingService injection point.
/// The real service swallows loader errors (completes null), so the
/// ComicImage onError branch can only be exercised by an injected service
/// whose returned future fails; this still runs the real widget callbacks.
class _GatedSamplingService extends TranslationSamplingService {
  final gates = <String, Completer<TranslationPageSamplingResult?>>{};

  @override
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
  }) {
    return gates
        .putIfAbsent(
          imageKey,
          () => Completer<TranslationPageSamplingResult?>(),
        )
        .future;
  }
}

Future<ui.Image> _solidImage(int size) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..color = const Color(0xffffffff),
  );
  return recorder.endRecording().toImage(size, size);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    OcrPerfDiag.debugReset();
  });

  test('diag switch state matches build define', () {
    // Both configurations run this file; behavior assertions below are
    // identical, only diag side effects differ.
    expect(kVeneraOcrDiag, isA<bool>());
  });

  test('disabled: record/flush write nothing', () async {
    if (kVeneraOcrDiag) return;
    var sinkCalls = 0;
    OcrPerfDiag.debugSinkOverride = (_) async => sinkCalls++;
    OcrPerfDiag.record('sampling pageDiagId=x');
    OcrPerfDiag.recordEvent('coord', {'rawIndex': 1});
    await OcrPerfDiag.flush();
    expect(OcrPerfDiag.bufferedRecordCount, 0);
    expect(sinkCalls, 0);
  });

  test('enabled: formatter sanitizes and hash is short', () {
    if (!kVeneraOcrDiag) return;
    final line = ocrDiagLine('sampling', {
      'pageDiagId': 'p1_abcd1234_100x200',
      'note': 'has spaces=and equals',
    });
    expect(line, startsWith('sampling pageDiagId=p1_abcd1234_100x200'));
    expect(line.contains('has spaces'), isFalse);
    expect(ocrDiagShortHash('some/image/key.png').length, 8);
    expect(
      ocrDiagPageId(
        rawIndex: 3,
        fingerprintSource: 'secret-key',
        ocrWidth: 100,
        ocrHeight: 200,
      ),
      matches(RegExp(r'^p3_[0-9a-f]{8}_100x200$')),
    );
  });

  test('enabled: ring buffer eviction and droppedRecords', () async {
    if (!kVeneraOcrDiag) return;
    for (var i = 0; i < kOcrDiagMaxRecords + 5; i++) {
      OcrPerfDiag.record('rec i=$i');
    }
    expect(OcrPerfDiag.bufferedRecordCount, kOcrDiagMaxRecords);
    expect(OcrPerfDiag.droppedRecords, 5);
    final batches = <List<String>>[];
    OcrPerfDiag.debugSinkOverride = (lines) async => batches.add(lines);
    await OcrPerfDiag.flush();
    expect(batches.single.length, kOcrDiagMaxRecords + 1);
    expect(batches.single.last, contains('droppedRecords=5'));
    expect(OcrPerfDiag.bufferedRecordCount, 0);
  });

  test('enabled: concurrent flush does not duplicate records', () async {
    if (!kVeneraOcrDiag) return;
    final written = <String>[];
    OcrPerfDiag.debugSinkOverride = (lines) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      written.addAll(lines);
    };
    OcrPerfDiag.record('a i=1');
    OcrPerfDiag.record('a i=2');
    final f1 = OcrPerfDiag.flush();
    final f2 = OcrPerfDiag.flush();
    OcrPerfDiag.record('a i=3');
    final f3 = OcrPerfDiag.flush();
    await Future.wait([f1, f2, f3]);
    expect(written, ['a i=1', 'a i=2', 'a i=3']);
  });

  test('enabled: dispose-style plain snapshot flush', () async {
    if (!kVeneraOcrDiag) return;
    final written = <String>[];
    OcrPerfDiag.debugSinkOverride = (lines) async => written.addAll(lines);
    final snapshot = <String, Object?>{
      'pageDiagId': 'p0_deadbeef_10x10',
      'paintCount': 42,
    };
    OcrPerfDiag.recordEvent('dispose_snapshot', snapshot);
    await OcrPerfDiag.flush();
    expect(written.single, contains('dispose_snapshot'));
    expect(written.single, contains('paintCount=42'));
  });

  test('crop expected aspect conversion', () {
    expect(
      ocrDiagCropExpectedAspect(
        ocrWidth: 2000,
        ocrHeight: 1000,
        cropWidthFactor: 0.5,
        cropHeightFactor: 1.0,
      ),
      1.0,
    );
    expect(
      ocrDiagCropExpectedAspect(
        ocrWidth: 2000,
        ocrHeight: 1000,
        cropWidthFactor: 1.0,
        cropHeightFactor: 1.0,
      ),
      2.0,
    );
    expect(
      ocrDiagCropExpectedAspect(
        ocrWidth: null,
        ocrHeight: 1000,
        cropWidthFactor: 1.0,
        cropHeightFactor: 1.0,
      ),
      isNull,
    );
  });

  test('v candidate counting', () {
    final counts = ocrDiagCountVCandidates([
      [true, false, true],
      [false, false],
      <bool>[],
    ]);
    expect(counts.total, 5);
    expect(counts.expandedClusters, 1);
  });

  test('sampling hide tracker stale version', () {
    final tracker = OcrSamplingHideTracker();
    tracker.start(1);
    expect(tracker.finish(2), isNull);
    expect(tracker.finish(1), isNotNull);
    expect(tracker.finish(1), isNull);
    tracker.start(3);
    tracker.reset();
    expect(tracker.finish(3), isNull);
  });

  test('zero behavior: cluster layout, footnote, dest rect', () {
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
      _region('s1', type: 'sfx', left: 0.6, top: 0.6, right: 0.8, bottom: 0.75, text: 'boom'),
      _region('n1', type: 'noise', left: 0.1, top: 0.8, right: 0.3, bottom: 0.9, text: ''),
    ];
    const dest = Rect.fromLTWH(0, 0, 400, 600);
    final layout = computeTranslationClusterLayouts(
      regions: regions,
      destRect: dest,
      cropRect: null,
      pageAspectRatio: 2 / 3,
    );
    // Only dialogue erases; sfx/noise keep original art.
    expect(layout.erasureRects.length, 1);
    expect(layout.erasureRects.single.regionId, 'd1');
    expect(layout.textBoxes.length, 1);
    expect(layout.textBoxes.single.overflowed, isFalse);
    expect(layout.overflowClusterIds, isEmpty);
    final footnotes = computeTranslationFootnoteLayouts(
      regions: regions,
      destRect: dest,
      cropRect: null,
      erasureRects: layout.erasureRects,
      textBoxes: layout.textBoxes,
    );
    expect(footnotes.length, 1);
    expect(footnotes.single.regionId, 's1');

    final destRect = computeOcrDestRect(
      naturalSize: const Size(2000, 1000),
      outputSize: const Size(400, 600),
      fit: BoxFit.contain,
    );
    expect(destRect, const Rect.fromLTWH(0, 200, 400, 200));
  });

  test('zero behavior: H/V candidates on white page', () {
    const w = 1800;
    const h = 1300;
    final rgba = _whiteRgba(w, h);
    void setPx(int x, int y) {
      final o = (y * w + x) * 4;
      rgba[o] = 0;
      rgba[o + 1] = 0;
      rgba[o + 2] = 0;
    }

    for (var x = 420; x <= 1380; x++) {
      setPx(x, 250);
      setPx(x, 1050);
    }
    for (var y = 250; y <= 1050; y++) {
      setPx(420, y);
      setPx(1380, y);
    }
    final pixels = PixelBuffer(width: w, height: h, rawRgba: rgba);
    final result = computeExpandLimitCandidates(
      pixels: pixels,
      clusterBoundsNorm: const Rect.fromLTRB(
        700 / 1800,
        520 / 1300,
        1100 / 1800,
        780 / 1300,
      ),
      otherOcrBoundsNorm: const [],
    );
    expect(result.horizontal.status, ExpandLimitStatus.expanded);
    expect(result.vertical, isNotEmpty);
    expect(result.vertical.length, lessThanOrEqualTo(3));
  });

  test('zero behavior: sampling result and cache', () async {
    var loads = 0;
    final service = TranslationSamplingService(
      loader: ({required imageKey, required sourceKey, required cid, required eid}) async {
        loads++;
        return Uint8List.fromList([1, 2, 3]);
      },
      decoder: (_) async => TranslationDecodedPage(
        width: 100,
        height: 100,
        rgba: _whiteRgba(100, 100),
      ),
      estimator: ({required rgbaBytes, required imageWidth, required imageHeight, required regions}) => {
        for (final r in regions)
          r.regionId: const TranslationRegionStyle(
            backgroundColor: Color(0xffffffff),
            textColor: Color(0xff111111),
            indicatorColor: Color(0xff404040),
          ),
      },
    );
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ];
    Future<TranslationPageSamplingResult?> run() => service.samplePageWithExpandLimits(
          sourceKey: 's',
          cid: 'c',
          eid: 'e',
          rawIndex: 0,
          imageKey: 'img',
          regions: regions,
          obstacleRegions: regions,
          expectedWidth: 100,
          expectedHeight: 100,
        );
    final first = await run();
    expect(first, isNotNull);
    expect(first!.styles.keys, ['d1']);
    expect(first.imageWidth, 100);
    final second = await run();
    expect(second, isNotNull);
    expect(second!.styles.keys, ['d1']);
    // The cache lookup key includes the content digest, so the loader runs
    // before the cache check on every call: the second call loads again
    // (loads == 2) and then hits the cache. It is not 1.
    expect(loads, 2);
    if (kVeneraOcrDiag) {
      final lines = OcrPerfDiag.debugBufferedRecords.join('\n');
      expect(lines, contains('sampling pageDiagId=p0_'));
      expect(lines, contains('decoderTotalUs='));
      // Custom decoder: sub-timings unavailable, not fake zero.
      expect(lines, contains('decodeUs=na'));
      expect(lines.contains('img'), isFalse);
      // No OCR original or translated text in diagnostics.
      expect(lines.contains('original-d1'), isFalse);
      expect(lines.contains('hello world'), isFalse);
    }
  });

  test('enabled: default decoder sub-timings are recorded', () async {
    if (!kVeneraOcrDiag) return;
    // Encode a real 4x4 PNG via dart:ui, then sample with default decoder.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 4, 4),
      Paint()..color = const Color(0xffffffff),
    );
    final image = await recorder.endRecording().toImage(4, 4);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final service = TranslationSamplingService(
      loader: ({required imageKey, required sourceKey, required cid, required eid}) async =>
          png!.buffer.asUint8List(),
      estimator: ({required rgbaBytes, required imageWidth, required imageHeight, required regions}) => {
        for (final r in regions)
          r.regionId: const TranslationRegionStyle(
            backgroundColor: Color(0xffffffff),
            textColor: Color(0xff111111),
            indicatorColor: Color(0xff404040),
          ),
      },
    );
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ];
    final result = await service.samplePageWithExpandLimits(
      sourceKey: 's',
      cid: 'c',
      eid: 'e',
      rawIndex: 0,
      imageKey: 'img2',
      regions: regions,
      obstacleRegions: regions,
      expectedWidth: 4,
      expectedHeight: 4,
    );
    expect(result, isNotNull);
    final lines = OcrPerfDiag.debugBufferedRecords.join('\n');
    expect(lines, contains('decodeUs='));
    expect(lines.contains('decodeUs=na'), isFalse);
    expect(lines, contains('pixelExtractUs='));
    expect(lines, contains('rgbaCopyUs='));
    expect(lines, contains('rgbaBytes=64'));
  });

  // ---- Stage A1 diagnostic integrity ----

  String? pageDiagIdOf(String line) =>
      RegExp(r'pageDiagId=(\S+)').firstMatch(line)?.group(1);

  final flushedLines = <String>[];
  List<String> recordsOf(String event) => [
        ...flushedLines,
        ...OcrPerfDiag.debugBufferedRecords,
      ].where((l) => l.startsWith('$event ')).toList();

  TranslationSamplingService fakeService({int size = 100}) {
    return TranslationSamplingService(
      loader: ({required imageKey, required sourceKey, required cid, required eid}) async =>
          Uint8List.fromList([1, 2, 3]),
      decoder: (_) async => TranslationDecodedPage(
        width: size,
        height: size,
        rgba: _whiteRgba(size, size),
      ),
      estimator: ({required rgbaBytes, required imageWidth, required imageHeight, required regions}) => {
        for (final r in regions)
          r.regionId: const TranslationRegionStyle(
            backgroundColor: Color(0xffffffff),
            textColor: Color(0xff111111),
            indicatorColor: Color(0xff404040),
          ),
      },
    );
  }

  testWidgets('A1: six record kinds share one pageDiagId', (tester) async {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    OcrPerfDiag.debugSinkOverride = (lines) async => flushedLines.addAll(lines);
    final doc = TranslationDocument(
      schemaVersion: 1,
      sourceKey: 'src',
      cid: 'cid',
      eid: 'eid',
      ocrParamHash: 'hash',
      pages: [
        TranslationPage(rawIndex: 0, regions: [
          _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
        ]),
      ],
    );
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    Widget build(TranslationDocument d) => Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 200,
            height: 200,
            child: ComicImage(
              image: _SyncImageProvider(img!),
              rawIndex: 0,
              debugTranslationDocument: d,
              debugTranslationEnabled: true,
              debugSamplingService: fakeService(),
              debugImageKey: 'page_0',
              debugSourceKey: 'src',
              debugCid: 'cid',
              debugEid: 'eid',
            ),
          ),
        );
    final emptyDoc = TranslationDocument(
      schemaVersion: 1,
      sourceKey: 'src',
      cid: 'cid',
      eid: 'eid',
      ocrParamHash: 'hash',
      pages: [TranslationPage(rawIndex: 0, regions: const [])],
    );
    await tester.pumpWidget(build(emptyDoc));
    await tester.pump(const Duration(milliseconds: 20));
    flushedLines.clear();
    OcrPerfDiag.debugReset();
    OcrPerfDiag.debugSinkOverride = (lines) async => flushedLines.addAll(lines);
    await tester.pumpWidget(build(doc));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (recordsOf('sampling_hide').isNotEmpty &&
          recordsOf('coord').any((l) => pageDiagIdOf(l) != 'na')) {
        break;
      }
    }
    await tester.pump(const Duration(milliseconds: 20));

    final ids = <String, Set<String?>>{};
    for (final event in [
      'sampling',
      'sampling_hide',
      'coord',
      'probe_cluster',
      'layout_cluster',
      'layout_summary',
    ]) {
      final lines = recordsOf(event)
          .where((l) => pageDiagIdOf(l) != 'na')
          .toList();
      expect(lines, isNotEmpty, reason: 'missing $event record');
      ids[event] = lines.map(pageDiagIdOf).toSet();
    }
    final all = ids.values.expand((e) => e).toSet();
    expect(all.length, 1, reason: 'ids diverged: $ids');
    expect(all.single, startsWith('p0_'));
    // orientationOverride not carried by context: na, no global residue.
    expect(recordsOf('coord').join('\n'), contains('orientationOverride=na'));
  });

  testWidgets('A1: coord before sampling outputs pageDiagId=na', (tester) async {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    OcrPerfDiag.debugSinkOverride = (lines) async => flushedLines.addAll(lines);
    final doc = TranslationDocument(
      schemaVersion: 1,
      sourceKey: 'src',
      cid: 'cid',
      eid: 'eid',
      ocrParamHash: 'hash',
      pages: [
        TranslationPage(rawIndex: 0, regions: [
          _region('s1', type: 'sfx', left: 0.2, top: 0.2, right: 0.5, bottom: 0.4, text: 'boom'),
        ]),
      ],
    );
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 200,
          height: 200,
          child: ComicImage(
            image: _SyncImageProvider(img!),
            rawIndex: 0,
            debugTranslationDocument: doc,
            debugTranslationEnabled: true,
            debugSamplingService: fakeService(),
            debugImageKey: 'page_0',
            debugSourceKey: 'src',
            debugCid: 'cid',
            debugEid: 'eid',
          ),
        ),
      ),
    );
    for (var i = 0; i < 20 && recordsOf('coord').isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(recordsOf('coord'), isNotEmpty);
    expect(recordsOf('coord').every((l) => pageDiagIdOf(l) == 'na'), isTrue);
    expect(recordsOf('coord').join('\n'), contains('orientationOverride=na'));
    expect(const OcrDiagContext().orientationOverride, isNull);
  });

  test('A1: two pages do not share pageDiagId', () async {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    final service = fakeService();
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ];
    for (final (rawIndex, key) in [(0, 'page_a'), (1, 'page_b')]) {
      await service.samplePageWithExpandLimits(
        sourceKey: 's', cid: 'c', eid: 'e',
        rawIndex: rawIndex, imageKey: key,
        regions: regions, obstacleRegions: regions,
        expectedWidth: 100, expectedHeight: 100,
      );
    }
    final ids = recordsOf('sampling').map(pageDiagIdOf).toSet();
    expect(ids.length, 2);
    expect(ids.any((id) => id!.startsWith('p0_')), isTrue);
    expect(ids.any((id) => id!.startsWith('p1_')), isTrue);
    // probe records carry the same ids, no cross-page mixing.
    final probeIds = recordsOf('probe_cluster').map(pageDiagIdOf).toSet();
    expect(probeIds, ids);
  });

  test('A1: concurrent sampling diag isolation', () async {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    Future<Uint8List> makePng(int size) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
        Paint()..color = const Color(0xffffffff),
      );
      final image = await recorder.endRecording().toImage(size, size);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    }

    final pngA = await makePng(20);
    final pngB = await makePng(30);
    final gateA = Completer<void>();
    final service = TranslationSamplingService(
      loader: ({required imageKey, required sourceKey, required cid, required eid}) async {
        if (imageKey == 'page_a') {
          await gateA.future;
          return pngA;
        }
        return pngB;
      },
      estimator: ({required rgbaBytes, required imageWidth, required imageHeight, required regions}) => {
        for (final r in regions)
          r.regionId: const TranslationRegionStyle(
            backgroundColor: Color(0xffffffff),
            textColor: Color(0xff111111),
            indicatorColor: Color(0xff404040),
          ),
      },
    );
    final regionsA = [
      _region('a1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.4, bottom: 0.3),
    ];
    final regionsB = [
      _region('b1', type: 'dialogue', left: 0.05, top: 0.05, right: 0.3, bottom: 0.2),
      _region('b2', type: 'dialogue', left: 0.6, top: 0.7, right: 0.9, bottom: 0.9),
    ];
    final futureA = service.samplePageWithExpandLimits(
      sourceKey: 's', cid: 'c', eid: 'e', rawIndex: 0, imageKey: 'page_a',
      regions: regionsA, obstacleRegions: regionsA,
      expectedWidth: 20, expectedHeight: 20,
    );
    final futureB = service.samplePageWithExpandLimits(
      sourceKey: 's', cid: 'c', eid: 'e', rawIndex: 1, imageKey: 'page_b',
      regions: regionsB, obstacleRegions: regionsB,
      expectedWidth: 30, expectedHeight: 30,
    );
    // B completes while A is still gated; then release A.
    await futureB;
    gateA.complete();
    await futureA;

    final lines = recordsOf('sampling');
    final lineA = lines.singleWhere((l) => pageDiagIdOf(l)!.startsWith('p0_'));
    final lineB = lines.singleWhere((l) => pageDiagIdOf(l)!.startsWith('p1_'));
    expect(lineA, contains('keyClusterCount=1'));
    expect(lineB, contains('keyClusterCount=2'));
    expect(lineA, contains('rgbaBytes=1600'));
    expect(lineB, contains('rgbaBytes=3600'));
    for (final line in [lineA, lineB]) {
      expect(line.contains('decodeUs=na'), isFalse);
      expect(line, contains('pixelExtractUs='));
      expect(line, contains('rgbaCopyUs='));
    }
  });

  test('A1: paint aggregates are per-instance', () {
    final a = OcrDiagPaintAggregate();
    final b = OcrDiagPaintAggregate();
    for (var i = 0; i < 59; i++) {
      expect(a.add(clusterLayoutUs: 10, footnoteLayoutUs: 1), isFalse);
    }
    expect(b.paintCount, 0);
    expect(a.add(clusterLayoutUs: 10, footnoteLayoutUs: 1), isTrue);
    expect(a.snapshot(pageDiagId: 'p0_x_1x1')['paintCount'], 60);
    expect(a.snapshot(pageDiagId: 'p0_x_1x1')['clusterLayoutUsTotal'], 600);
    a.reset();
    expect(a.paintCount, 0);
    expect(b.add(clusterLayoutUs: 5, footnoteLayoutUs: 2), isFalse);
    expect(b.snapshot(pageDiagId: null)['pageDiagId'], 'na');
  });

  test('A1: verticalFontTrialCount attributed per cluster', () {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.3, right: 0.7, bottom: 0.45,
          text: 'a fairly long translated sentence for vertical layout'),
    ];
    computeTranslationClusterLayouts(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 400, 600),
      cropRect: null,
      pageAspectRatio: 2 / 3,
      textOrientationMode: TranslationTextOrientationMode.vertical,
      diagPageId: 'p9_test_100x100',
    );
    final cluster = recordsOf('layout_cluster').single;
    final summary = recordsOf('layout_summary').single;
    expect(pageDiagIdOf(cluster), 'p9_test_100x100');
    expect(pageDiagIdOf(summary), 'p9_test_100x100');
    int field(String line, String name) =>
        int.parse(RegExp('$name=(\\d+)').firstMatch(line)!.group(1)!);
    final vertical = field(cluster, 'verticalFontTrialCount');
    final fontTrial = field(cluster, 'fontTrialCount');
    final total = field(summary, 'fontTrialCountTotal');
    expect(vertical, greaterThan(0));
    // Single cluster, counters reset at layout start:
    // fontTrialCount + verticalFontTrialCount == fontTrialCountTotal.
    expect(fontTrial + vertical, total);
  });

  test('A1: disabled build does not count trials', () {
    if (kVeneraOcrDiag) return;
    OcrDiagCounters.resetLayoutTrials();
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ];
    computeTranslationClusterLayouts(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 400, 600),
      cropRect: null,
      pageAspectRatio: 2 / 3,
      textOrientationMode: TranslationTextOrientationMode.vertical,
    );
    expect(OcrDiagCounters.fontTrials, 0);
    expect(OcrDiagCounters.textPainterLayouts, 0);
    expect(OcrPerfDiag.bufferedRecordCount, 0);
  });

  // ---- Stage A1.1 diagnostic bug regression ----

  int diagField(String line, String name) =>
      int.parse(RegExp('$name=(-?\\d+)').firstMatch(line)!.group(1)!);

  TranslationDocument docOf(List<TranslationRegion> regions) =>
      TranslationDocument(
        schemaVersion: 1,
        sourceKey: 'src',
        cid: 'cid',
        eid: 'eid',
        ocrParamHash: 'hash',
        pages: [TranslationPage(rawIndex: 0, regions: regions)],
      );

  Widget comicWidget({
    required ui.Image img,
    required TranslationDocument doc,
    required TranslationSamplingService service,
    required String imageKey,
    Key? key,
    double size = 200,
  }) => Directionality(
        textDirection: TextDirection.ltr,
        // Center loosens the tight root constraints so size takes effect
        // (coord dedup signature includes canvas size).
        child: Center(
          child: SizedBox(
            width: size,
            height: size,
          child: ComicImage(
            key: key,
            image: _SyncImageProvider(img),
            rawIndex: 0,
            debugTranslationDocument: doc,
            debugTranslationEnabled: true,
            debugSamplingService: service,
            debugImageKey: imageKey,
            debugSourceKey: 'src',
            debugCid: 'cid',
            debugEid: 'eid',
            ),
          ),
        ),
      );

  // Flush drains the ring buffer into an async sink chain; give the fake
  // async zone several frames so flushed lines land in flushedLines.
  Future<void> settleDiag(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  void useSink() {
    flushedLines.clear();
    // Reset inside the testWidgets fake-async zone so the flush write
    // chain's microtasks are driven by tester.pump.
    OcrPerfDiag.debugReset();
    OcrPerfDiag.debugSinkOverride = (lines) async => flushedLines.addAll(lines);
  }

  test('A1.1 Bug1: per-frame footnote diff and aggregate accumulation', () {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
      _region('s1', type: 'sfx', left: 0.6, top: 0.6, right: 0.8, bottom: 0.75, text: 'boom'),
    ];
    final frameCalls = <int>[];
    final aggregate = OcrDiagPaintAggregate();
    final painter = TranslationOverlayPainter(
      regions: regions,
      naturalSize: const Size(400, 600),
      outputSize: const Size(400, 600),
      fit: BoxFit.contain,
      cropRect: null,
      alignment: Alignment.center,
      isDark: false,
      diagPageId: 'p0_frame_400x600',
      diagPaintCallback: (clusterUs, footnoteUs, footnoteCalls) {
        frameCalls.add(footnoteCalls);
        aggregate.add(
          clusterLayoutUs: clusterUs,
          footnoteLayoutUs: footnoteUs,
          footnoteLayoutCalls: footnoteCalls,
        );
      },
    );
    for (var i = 0; i < 3; i++) {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(400, 600));
      recorder.endRecording().dispose();
    }
    // computeTranslationFootnoteLayouts runs exactly once per paint, so the
    // per-frame diff is exactly 1 every frame (not a growing global total).
    expect(frameCalls, [1, 1, 1]);
    expect(aggregate.paintCount, 3);
    expect(aggregate.footnoteLayoutCallsTotal, 3);
    expect(
      aggregate.snapshot(pageDiagId: 'p0_frame_400x600')['footnoteLayoutCalls'],
      3,
    );
    aggregate.reset();
    expect(aggregate.footnoteLayoutCallsTotal, 0);
    expect(
      aggregate.snapshot(pageDiagId: null)['footnoteLayoutCalls'],
      0,
    );
    // layout_summary no longer carries the global footnote counter.
    final summaries = recordsOf('layout_summary');
    expect(summaries, isNotEmpty);
    expect(
      summaries.every((l) => !l.contains('footnoteLayoutCalls=')),
      isTrue,
    );
  });

  testWidgets('A1.1 Bug1: two ComicImages dispose snapshots do not mix',
      (tester) async {
    if (!kVeneraOcrDiag) return;
    useSink();
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    final doc = docOf([
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
      _region('s1', type: 'sfx', left: 0.6, top: 0.6, right: 0.8, bottom: 0.75, text: 'boom'),
    ]);

    Future<String> renderAndDispose(String imageKey) async {
      await tester.pumpWidget(comicWidget(
        img: img!,
        doc: doc,
        service: fakeService(),
        imageKey: imageKey,
      ));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (recordsOf('sampling_hide')
            .any((l) => pageDiagIdOf(l) != 'na')) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 20));
      final before = recordsOf('dispose_snapshot').length;
      await tester.pumpWidget(const SizedBox());
      await settleDiag(tester);
      final snapshots = recordsOf('dispose_snapshot');
      expect(snapshots.length, before + 1);
      return snapshots.last;
    }

    final snapA = await renderAndDispose('page_a');
    final snapB = await renderAndDispose('page_b');
    expect(pageDiagIdOf(snapA), isNot(pageDiagIdOf(snapB)));
    for (final snap in [snapA, snapB]) {
      final paints = diagField(snap, 'paintCount');
      expect(paints, greaterThan(0));
      // Exactly one footnote layout call per paint of this instance; a
      // leaked global counter would make B exceed its own paint count.
      expect(diagField(snap, 'footnoteLayoutCalls'), paints);
    }
  });

  testWidgets('A1.1 Bug2: reset clears old page diag state, same State',
      (tester) async {
    if (!kVeneraOcrDiag) return;
    useSink();
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    final key = GlobalKey();
    final doc = docOf([
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ]);
    final emptyDoc = docOf([
      _region('s1', type: 'sfx', left: 0.2, top: 0.2, right: 0.5, bottom: 0.4, text: 'boom'),
    ]);

    await tester.pumpWidget(comicWidget(
      img: img!,
      doc: doc,
      service: fakeService(),
      imageKey: 'page_bug2',
      key: key,
      // Unique canvas size: coord dedup signature is static across tests,
      // so the na coord must not collide with earlier tests' signatures.
      size: 240,
    ));
    String? oldId;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final ids = recordsOf('coord')
          .map(pageDiagIdOf)
          .where((id) => id != null && id != 'na')
          .toList();
      if (ids.isNotEmpty && recordsOf('sampling_hide').isNotEmpty) {
        oldId = ids.first;
        break;
      }
    }
    expect(oldId, isNotNull);
    await tester.pump(const Duration(milliseconds: 20));
    final stateBefore = tester.state(find.byKey(key));

    await tester.pumpWidget(comicWidget(
      img: img,
      doc: emptyDoc,
      service: fakeService(),
      imageKey: 'page_bug2',
      key: key,
      // Unique canvas size: coord dedup signature is static across tests,
      // so the na coord must not collide with earlier tests' signatures.
      size: 240,
    ));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (recordsOf('coord').any((l) => pageDiagIdOf(l) == 'na')) break;
    }
    final stateAfter = tester.state(find.byKey(key));
    expect(identical(stateBefore, stateAfter), isTrue);

    // Old page aggregate flushed exactly under the old id via reset_snapshot.
    final resets = recordsOf('reset_snapshot');
    expect(resets, isNotEmpty);
    expect(pageDiagIdOf(resets.last), oldId);
    expect(diagField(resets.last, 'paintCount'), greaterThan(0));
    expect(
      diagField(resets.last, 'footnoteLayoutCalls'),
      diagField(resets.last, 'paintCount'),
    );
    // New coord records after the switch carry na, never the old id. The
    // last coord record overall must be na (old-id coords precede reset).
    final coords = recordsOf('coord');
    expect(pageDiagIdOf(coords.last), 'na', reason: 'coords=$coords');

    // Dispose afterwards: aggregate was reset, so no old paints reappear.
    await tester.pumpWidget(const SizedBox());
    await settleDiag(tester);
    final dispose = recordsOf('dispose_snapshot').last;
    expect(pageDiagIdOf(dispose), 'na');
    expect(
      diagField(dispose, 'footnoteLayoutCalls'),
      diagField(dispose, 'paintCount'),
    );
  });

  testWidgets('A1.1 Bug3: stale sampling_hide keeps request page id',
      (tester) async {
    if (!kVeneraOcrDiag) return;
    useSink();
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    final service = _GatedSamplingService();
    final docA = docOf([
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ]);
    final docB = docOf([
      _region('d2', type: 'dialogue', left: 0.2, top: 0.4, right: 0.6, bottom: 0.6,
          text: 'another translated line'),
    ]);
    final idA = ocrDiagPageId(
      rawIndex: 0, fingerprintSource: 'page_a', ocrWidth: null, ocrHeight: null);
    final idB = ocrDiagPageId(
      rawIndex: 0, fingerprintSource: 'page_b', ocrWidth: null, ocrHeight: null);
    expect(idA, isNot(idB));

    await tester.pumpWidget(comicWidget(
      img: img!, doc: docA, service: service, imageKey: 'page_a'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.gates.containsKey('page_a'), isTrue);

    // Switch to page B; its request is gated too.
    await tester.pumpWidget(comicWidget(
      img: img, doc: docB, service: service, imageKey: 'page_b'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.gates.containsKey('page_b'), isTrue);

    // Old request A fails late.
    service.gates['page_a']!.completeError(StateError('late failure'));
    await settleDiag(tester);
    final hideA = recordsOf('sampling_hide')
        .where((l) => pageDiagIdOf(l) == idA)
        .toList();
    expect(hideA.length, 1);
    expect(hideA.single, contains('error=true'));
    expect(hideA.single, contains('stale=true'));
    expect(hideA.single, contains('samplingHideUs=null'));

    // B completes normally; its hide timing was not consumed by A.
    service.gates['page_b']!.complete(TranslationPageSamplingResult(
      styles: const {},
      expandLimits: const {},
      imageWidth: 100,
      imageHeight: 100,
    ));
    await settleDiag(tester);
    final hideB = recordsOf('sampling_hide')
        .where((l) => pageDiagIdOf(l) == idB)
        .toList();
    expect(hideB.length, 1);
    expect(hideB.single.contains('stale='), isFalse);
    expect(
      RegExp(r'samplingHideUs=(\d+)').hasMatch(hideB.single),
      isTrue,
    );
  });

  testWidgets('A1.1 Bug3: sampling_hide after dispose is stale with old id',
      (tester) async {
    if (!kVeneraOcrDiag) return;
    useSink();
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    final service = _GatedSamplingService();
    final docA = docOf([
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ]);
    final idA = ocrDiagPageId(
      rawIndex: 0, fingerprintSource: 'page_a', ocrWidth: null, ocrHeight: null);

    await tester.pumpWidget(comicWidget(
      img: img!, doc: docA, service: service, imageKey: 'page_a'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.gates.containsKey('page_a'), isTrue);

    await tester.pumpWidget(const SizedBox());
    await settleDiag(tester);
    service.gates['page_a']!.completeError(StateError('after dispose'));
    await settleDiag(tester);
    final hide = recordsOf('sampling_hide')
        .where((l) => pageDiagIdOf(l) == idA)
        .toList();
    expect(hide.length, 1);
    expect(hide.single, contains('error=true'));
    expect(hide.single, contains('stale=true'));
  });

  testWidgets(
      'A1.2: A to B same State key change flushes old page diag state',
      (tester) async {
    if (!kVeneraOcrDiag) return;
    useSink();
    final img = await tester.runAsync(() => _solidImage(40));
    addTearDown(() => img?.dispose());
    final key = GlobalKey();
    // _GatedSamplingService triggers the onError variant; the real service
    // swallows loader errors (completes null). The success variant is
    // already covered by the Bug3 test above.
    final service = _GatedSamplingService();
    final docA = docOf([
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ]);
    final docB = docOf([
      _region('d2', type: 'dialogue', left: 0.2, top: 0.4, right: 0.6, bottom: 0.6,
          text: 'another translated line'),
    ]);

    ExpandLimitCandidateResult expandedCandidate(Rect seed, Rect candidate) =>
        ExpandLimitCandidateResult(
          seedRectNorm: seed,
          candidateRectNorm: candidate,
          status: ExpandLimitStatus.expanded,
          reason: ExpandLimitReason.ok,
          areaRatio: 2,
          directionStops: const {},
          directionDiagnostics: const {},
          backgroundDiagnostics: null,
          newAreaSafeFailed: false,
          newAreaSafetyRetractions: 0,
          safetyFailures: const [],
        );
    const seed = Rect.fromLTRB(0.1, 0.1, 0.5, 0.3);
    const expandedRect = Rect.fromLTRB(0.05, 0.05, 0.6, 0.4);
    // Page A result: one expanded H limit and one expanded V candidate, so
    // all three diag counters are > 0 and therefore falsifiable after B.
    final resultA = TranslationPageSamplingResult(
      styles: const {
        'd1': TranslationRegionStyle(
          backgroundColor: Color(0xffffffff),
          textColor: Color(0xff111111),
          indicatorColor: Color(0xff404040),
        ),
      },
      expandLimits: {
        'cluster_0_d1': ExpandLimitResult(
          limitRectNorm: expandedRect,
          status: ExpandLimitStatus.expanded,
          reason: ExpandLimitReason.ok,
          areaRatio: 2,
          directionStops: const {},
        ),
      },
      expandLimitCandidates: {
        'cluster_0_d1': TranslationClusterExpandCandidates(
          horizontal: expandedCandidate(seed, expandedRect),
          vertical: [
            VerticalExpandLimitCandidate(
              seedRectNorm: seed,
              widthRatios: const [0.7],
              result: expandedCandidate(seed, expandedRect),
            ),
          ],
        ),
      },
      imageWidth: 100,
      imageHeight: 100,
    );

    // Unique canvas size (260): coord dedup signature is static across tests.
    await tester.pumpWidget(comicWidget(
      img: img!, doc: docA, service: service, imageKey: 'page_a',
      key: key, size: 260));
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.gates.containsKey('page_a'), isTrue);
    service.gates['page_a']!.complete(resultA);

    String? idA;
    String? coordA;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final coords = recordsOf('coord')
          .where((l) => pageDiagIdOf(l) != null && pageDiagIdOf(l) != 'na')
          .toList();
      if (coords.isNotEmpty && recordsOf('sampling_hide').isNotEmpty) {
        coordA = coords.first;
        idA = pageDiagIdOf(coordA);
        break;
      }
    }
    expect(idA, isNotNull, reason: 'no page A coord record');
    // All three counters observed > 0 on page A before the switch.
    expect(diagField(coordA!, 'hExpandedCount'), greaterThan(0));
    expect(diagField(coordA, 'vCandidateTotal'), greaterThan(0));
    expect(diagField(coordA, 'vExpandedClusterCount'), greaterThan(0));
    await tester.pump(const Duration(milliseconds: 20));
    final stateBefore = tester.state(find.byKey(key));

    // Same State, key change to page B whose sampling stays gated. This
    // path bypasses _resetTranslationSampling, so the key-change branch
    // itself must flush/reset the old page diag state.
    await tester.pumpWidget(comicWidget(
      img: img, doc: docB, service: service, imageKey: 'page_b',
      key: key, size: 260));
    await tester.pump(const Duration(milliseconds: 20));
    expect(service.gates.containsKey('page_b'), isTrue);
    final stateAfter = tester.state(find.byKey(key));
    expect(identical(stateBefore, stateAfter), isTrue);

    final resets = recordsOf('reset_snapshot')
        .where((l) => pageDiagIdOf(l) == idA)
        .toList();
    expect(resets.length, 1, reason: 'resets=${recordsOf('reset_snapshot')}');
    final resetPaints = diagField(resets.single, 'paintCount');
    expect(resetPaints, greaterThan(0));
    expect(
      resetPaints,
      recordsOf('layout_summary')
          .where((l) => pageDiagIdOf(l) == idA)
          .length,
    );
    // paint() calls computeTranslationFootnoteLayouts exactly once.
    expect(diagField(resets.single, 'footnoteLayoutCalls'), resetPaints);

    // Page B sampling fails via onError, which does not overwrite the H/V
    // counters; a leaked page A value would remain visible on B's coord.
    service.gates['page_b']!.completeError(StateError('page b failure'));
    String? idB;
    String? coordB;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      final coords = recordsOf('coord')
          .where((l) =>
              pageDiagIdOf(l) != null &&
              pageDiagIdOf(l) != 'na' &&
              pageDiagIdOf(l) != idA)
          .toList();
      if (coords.isNotEmpty) {
        coordB = coords.first;
        idB = pageDiagIdOf(coordB);
        break;
      }
    }
    expect(idB, isNotNull,
        reason: 'no page B coord after onError; painter may not mount');
    expect(idA, isNot(equals(idB)));
    expect(diagField(coordB!, 'hExpandedCount'), 0);
    expect(diagField(coordB, 'vCandidateTotal'), 0);
    expect(diagField(coordB, 'vExpandedClusterCount'), 0);

    final hideB = recordsOf('sampling_hide')
        .where((l) => pageDiagIdOf(l) == idB)
        .toList();
    expect(hideB.length, 1);
    expect(hideB.single, contains('error=true'));
    expect(hideB.single, contains('stale=false'));
    // B's hide timer was not cleared by the old-page flush.
    expect(RegExp(r'samplingHideUs=(\d+)').hasMatch(hideB.single), isTrue);

    await tester.pumpWidget(const SizedBox());
    await settleDiag(tester);
    final dispose = recordsOf('dispose_snapshot').last;
    expect(pageDiagIdOf(dispose), idB);
    final disposePaints = diagField(dispose, 'paintCount');
    expect(disposePaints, greaterThan(0));
    expect(
      disposePaints,
      recordsOf('layout_summary')
          .where((l) => pageDiagIdOf(l) == idB)
          .length,
    );
    expect(diagField(dispose, 'footnoteLayoutCalls'), disposePaints);
  });

  test('A1.1: multi-cluster verticalFontTrialCount attribution', () {
    if (!kVeneraOcrDiag) return;
    flushedLines.clear();
    // Skip branch (models rankedCandidates): box orientation not vertical
    // OR cluster orientation not horizontal => no vertical trials.
    final regions = [
      // Originally vertical cluster: skipped even in vertical mode.
      _region('v1', type: 'dialogue', left: 0.84, top: 0.08, right: 0.92, bottom: 0.48,
          text: 'originally vertical dialogue text'),
      // Small horizontal cluster turned vertical.
      _region('h1', type: 'dialogue', left: 0.05, top: 0.06, right: 0.4, bottom: 0.14,
          text: 'short line'),
      // Large horizontal cluster turned vertical, much longer text.
      _region('h2', type: 'dialogue', left: 0.05, top: 0.55, right: 0.75, bottom: 0.72,
          text: 'a considerably longer translated sentence that needs many '
              'more vertical columns and font size trials to fit'),
    ];
    computeTranslationClusterLayouts(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 400, 600),
      cropRect: null,
      pageAspectRatio: 2 / 3,
      textOrientationMode: TranslationTextOrientationMode.vertical,
      diagPageId: 'p9_multi_400x600',
    );
    final clusters = recordsOf('layout_cluster');
    expect(clusters.length, 3);
    String lineFor(String regionId) {
      final hash = ocrDiagShortHash('cluster_0_$regionId');
      return clusters.singleWhere((l) => l.contains('cluster=$hash'));
    }

    final v1 = lineFor('v1');
    final h1 = lineFor('h1');
    final h2 = lineFor('h2');
    expect(diagField(v1, 'verticalFontTrialCount'), 0);
    final h1Trials = diagField(h1, 'verticalFontTrialCount');
    final h2Trials = diagField(h2, 'verticalFontTrialCount');
    expect(h1Trials, greaterThan(0));
    expect(h2Trials, greaterThan(0));
    expect(h1Trials, isNot(h2Trials),
        reason: 'h1=$h1Trials h2=$h2Trials must be distinguishable');
    final summary = recordsOf('layout_summary').single;
    final sum = clusters.fold<int>(
      0,
      (acc, l) =>
          acc +
          diagField(l, 'fontTrialCount') +
          diagField(l, 'verticalFontTrialCount'),
    );
    expect(sum, diagField(summary, 'fontTrialCountTotal'));

    // Horizontal mode: box orientation is horizontal, so the same skip
    // branch gives every cluster verticalFontTrialCount == 0.
    flushedLines.clear();
    OcrPerfDiag.debugReset();
    computeTranslationClusterLayouts(
      regions: regions,
      destRect: const Rect.fromLTWH(0, 0, 400, 600),
      cropRect: null,
      pageAspectRatio: 2 / 3,
      textOrientationMode: TranslationTextOrientationMode.horizontal,
      diagPageId: 'p9_multi_400x600',
    );
    final horizontalClusters = recordsOf('layout_cluster');
    expect(horizontalClusters.length, 3);
    expect(
      horizontalClusters.every(
        (l) => diagField(l, 'verticalFontTrialCount') == 0,
      ),
      isTrue,
    );
  });

  test('A1.1: ring buffer byte cap eviction', () async {
    if (!kVeneraOcrDiag) return;
    // Few very long lines: byte cap hit far below the record cap.
    final longLine = 'rec payload=${'x' * 100000}';
    for (var i = 0; i < 10; i++) {
      OcrPerfDiag.record(longLine);
    }
    expect(OcrPerfDiag.bufferedRecordCount, lessThan(10));
    expect(
      OcrPerfDiag.bufferedRecordCount,
      lessThan(kOcrDiagMaxRecords),
    );
    expect(OcrPerfDiag.droppedRecords, greaterThan(0));
    expect(
      OcrPerfDiag.bufferedRecordCount + OcrPerfDiag.droppedRecords,
      10,
    );
  });

  test('A1: cross-config snapshot serialization', () async {
    const snapshotPath = String.fromEnvironment('DIAG_SNAPSHOT_PATH');
    String rect(Rect r) =>
        '${r.left.toStringAsFixed(6)},${r.top.toStringAsFixed(6)},'
        '${r.right.toStringAsFixed(6)},${r.bottom.toStringAsFixed(6)}';
    final out = StringBuffer();

    // H/V candidates, full list and order.
    const w = 1800;
    const h = 1300;
    final rgba = _whiteRgba(w, h);
    void setPx(int x, int y) {
      final o = (y * w + x) * 4;
      rgba[o] = 0;
      rgba[o + 1] = 0;
      rgba[o + 2] = 0;
    }

    for (var x = 420; x <= 1380; x++) {
      setPx(x, 250);
      setPx(x, 1050);
    }
    for (var y = 250; y <= 1050; y++) {
      setPx(420, y);
      setPx(1380, y);
    }
    final candidates = computeExpandLimitCandidates(
      pixels: PixelBuffer(width: w, height: h, rawRgba: rgba),
      clusterBoundsNorm: const Rect.fromLTRB(700 / 1800, 520 / 1300, 1100 / 1800, 780 / 1300),
      otherOcrBoundsNorm: const [],
      diagPageId: 'p0_snapshot_1800x1300',
    );
    out.writeln('h=${candidates.horizontal.status.name}/${candidates.horizontal.reason.name}/'
        '${candidates.horizontal.areaRatio.toStringAsFixed(6)}/'
        '${candidates.horizontal.candidateRectNorm == null ? 'null' : rect(candidates.horizontal.candidateRectNorm!)}');
    for (final v in candidates.vertical) {
      out.writeln('v=${v.result.status.name}/${v.result.reason.name}/'
          '${v.result.areaRatio.toStringAsFixed(6)}/'
          '${v.result.candidateRectNorm == null ? 'null' : rect(v.result.candidateRectNorm!)}/'
          'seed=${rect(v.seedRectNorm)}');
    }

    // Layout: erasure, textBoxes, overflow, footnote, dest.
    final regions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
      _region('s1', type: 'sfx', left: 0.6, top: 0.6, right: 0.8, bottom: 0.75, text: 'boom'),
      _region('n1', type: 'noise', left: 0.1, top: 0.8, right: 0.3, bottom: 0.9, text: ''),
    ];
    const dest = Rect.fromLTWH(0, 0, 400, 600);
    final layout = computeTranslationClusterLayouts(
      regions: regions,
      destRect: dest,
      cropRect: null,
      pageAspectRatio: 2 / 3,
      diagPageId: 'p0_snapshot_1800x1300',
    );
    for (final e in layout.erasureRects) {
      out.writeln('erasure=${e.regionId}/${e.clusterId}/${rect(e.rect)}');
    }
    for (final b in layout.textBoxes) {
      out.writeln('textbox=${b.clusterId}/${b.primaryRegionId}/${rect(b.rect)}/'
          'font=${b.fontSize}/overflow=${b.overflowed}/orient=${b.orientation.name}');
    }
    out.writeln('overflowIds=${(layout.overflowClusterIds.toList()..sort()).join(',')}');
    final footnotes = computeTranslationFootnoteLayouts(
      regions: regions,
      destRect: dest,
      cropRect: null,
      erasureRects: layout.erasureRects,
      textBoxes: layout.textBoxes,
    );
    for (final f in footnotes) {
      out.writeln('footnote=${f.regionId}/${rect(f.rect)}');
    }
    out.writeln('dest=${rect(computeOcrDestRect(naturalSize: const Size(2000, 1000), outputSize: const Size(400, 600), fit: BoxFit.contain))}');

    // Sampling result and actual cache keys.
    final service = fakeService();
    final sampleRegions = [
      _region('d1', type: 'dialogue', left: 0.1, top: 0.1, right: 0.5, bottom: 0.3),
    ];
    final result = await service.samplePageWithExpandLimits(
      sourceKey: 's', cid: 'c', eid: 'e', rawIndex: 0, imageKey: 'img',
      regions: sampleRegions, obstacleRegions: sampleRegions,
      expectedWidth: 100, expectedHeight: 100,
    );
    out.writeln('sampleStyles=${(result!.styles.keys.toList()..sort()).join(',')}');
    out.writeln('sampleSize=${result.imageWidth}x${result.imageHeight}');
    for (final entry in result.expandLimits.entries) {
      out.writeln('expandLimit=${entry.key}/${entry.value.status.name}/'
          '${rect(entry.value.limitRectNorm)}');
    }
    for (final entry in result.expandLimitCandidates.entries) {
      out.writeln('candH=${entry.key}/${entry.value.horizontal.status.name}');
      for (final v in entry.value.vertical) {
        out.writeln('candV=${entry.key}/${v.result.status.name}/${rect(v.seedRectNorm)}');
      }
    }
    final keys = service.debugCacheKeys.toList()..sort();
    for (final key in keys) {
      out.writeln('cacheKey=$key');
    }

    expect(out.toString(), contains('erasure=d1/'));
    if (snapshotPath.isNotEmpty) {
      final file = File(snapshotPath);
      await file.parent.create(recursive: true);
      await file.writeAsString(out.toString());
    }
  });
}
