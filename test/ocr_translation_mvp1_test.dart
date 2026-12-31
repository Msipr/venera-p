import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/pages/reader/reader.dart';

class _MvpMemoryImageProvider extends ImageProvider<_MvpMemoryImageProvider> {
  _MvpMemoryImageProvider(this.id, this.image);

  final String id;
  final ui.Image image;

  @override
  Future<_MvpMemoryImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_MvpMemoryImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _MvpMemoryImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone(), scale: 1.0)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _MvpMemoryImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Future<ui.Image> _createMvpTestImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 200, 100),
    Paint()..color = const Color(0xFF888888),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(200, 100);
  picture.dispose();
  return image;
}

bool _rectCovers(Rect outer, Rect inner, [double eps = 1e-6]) =>
    outer.left <= inner.left + eps &&
    outer.top <= inner.top + eps &&
    outer.right >= inner.right - eps &&
    outer.bottom >= inner.bottom - eps;

void main() {
  const sourceKey = 'fixture_source';
  const cid = 'fixture_comic';
  const eid = 'fixture_ep';

  OcrDocument fixtureOcr() => OcrDocument.tryParseJson(
    File('test/fixtures/ocr/sample_schema_v1.json').readAsStringSync(),
  )!;

  String fixtureParamHash(OcrDocument doc) => buildOcrParamHash(
    sourceLanguage: doc.sourceLanguage,
    recognitionLevel: doc.recognitionLevel,
    usesLanguageCorrection: doc.usesLanguageCorrection,
  );

  Map<String, dynamic> fixtureTranslationJson() =>
      jsonDecode(
            File(
              'test/fixtures/ocr/sample_translation_zh_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  test('1. builds deterministic regions from OCR lines', () {
    final ocr = fixtureOcr();
    final page = ocr.chapters.single.pages.single;
    final regions = buildTranslationRegionsFromOcrPage(eid, page);

    expect(regions.length, 7);
    for (var i = 0; i < regions.length; i++) {
      expect(regions[i].regionId, 'e${eid}_p0_l$i');
      expect(regions[i].sourceLineIndices, [i]);
      expect(regions[i].status, 'pending');
      expect(regions[i].originalText, page.lines[i].text);
    }
  });

  test(
    '2. translation storage round trip preserves OCR bytes and identity',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'venera_translation_mvp1_',
      );
      App.dataPath = temp.path;
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });

      final ocr = fixtureOcr();
      final paramHash = fixtureParamHash(ocr);
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: ocr,
      );
      final ocrFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      );
      expect(await ocrFile.exists(), isTrue);
      final ocrBefore = await ocrFile.readAsBytes();

      final raw = fixtureTranslationJson();
      raw['ocrParamHash'] = paramHash;

      final result = validateAndImportTranslationDocument(
        sourceJson: jsonEncode(raw),
        ocrDocument: ocr,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(result.document, isNotNull);

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
        document: result.document!,
      );

      final read = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(read, isNotNull);
      expect(await ocrFile.readAsBytes(), ocrBefore);

      final mismatchedMap = Map<String, dynamic>.from(ocr.toJson());
      mismatchedMap['sourceKey'] = 'wrong_source';
      final mismatchedOcr = OcrDocument.fromJson(mismatchedMap);
      final mismatchedImport = validateAndImportTranslationDocument(
        sourceJson: jsonEncode(raw),
        ocrDocument: mismatchedOcr,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(mismatchedImport.document, isNull);
      expect(mismatchedImport.successCount, 0);
      expect(mismatchedImport.skippedCount, 0);
      expect(mismatchedImport.reasons, isNotEmpty);
      expect(await ocrFile.readAsBytes(), ocrBefore);

      final tampered = jsonDecode(read!.toPrettyJson()) as Map<String, dynamic>;
      tampered['eid'] = 'wrong_eid';
      await File(
        TranslationStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      ).writeAsString(jsonEncode(tampered));
      expect(
        await TranslationStorage.readDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: paramHash,
        ),
        isNull,
      );
      expect(await ocrFile.readAsBytes(), ocrBefore);

      expect(
        await TranslationStorage.clearDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: paramHash,
        ),
        isTrue,
      );
      expect(await ocrFile.exists(), isTrue);
      expect(await ocrFile.readAsBytes(), ocrBefore);
    },
  );

  test('3. document-level validation rejects dirty identities', () {
    final ocr = fixtureOcr();
    final paramHash = fixtureParamHash(ocr);

    Map<String, dynamic> valid() {
      final map = fixtureTranslationJson();
      map['ocrParamHash'] = paramHash;
      return map;
    }

    final invalidCases = <Map<String, dynamic>>[];

    var map = valid();
    map['schemaVersion'] = 2;
    invalidCases.add(map);

    map = valid();
    map['sourceKey'] = 'wrong-source';
    invalidCases.add(map);

    map = valid();
    map['cid'] = 'wrong-cid';
    invalidCases.add(map);

    map = valid();
    map['eid'] = 'wrong-eid';
    invalidCases.add(map);

    map = valid();
    map['ocrParamHash'] = 'wrong-param';
    invalidCases.add(map);

    map = valid();
    map['pages'] = {'rawIndex': 0};
    invalidCases.add(map);

    for (final invalid in invalidCases) {
      final result = validateAndImportTranslationDocument(
        sourceJson: jsonEncode(invalid),
        ocrDocument: ocr,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(result.document, isNull);
      expect(result.successCount, 0);
      expect(result.skippedCount, 0);
      expect(result.reasons, isNotEmpty);
    }

    final badJson = validateAndImportTranslationDocument(
      sourceJson: '{not json',
      ocrDocument: ocr,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(badJson.document, isNull);
    expect(badJson.successCount, 0);
    expect(badJson.skippedCount, 0);
    expect(badJson.reasons, isNotEmpty);

    final mismatchedSourceMap = Map<String, dynamic>.from(ocr.toJson());
    mismatchedSourceMap['sourceKey'] = 'wrong_source';
    final mismatchedSource = OcrDocument.fromJson(mismatchedSourceMap);
    final sourceMismatch = validateAndImportTranslationDocument(
      sourceJson: jsonEncode(valid()),
      ocrDocument: mismatchedSource,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(sourceMismatch.document, isNull);
    expect(sourceMismatch.successCount, 0);
    expect(sourceMismatch.skippedCount, 0);
    expect(sourceMismatch.reasons, isNotEmpty);

    final mismatchedCidMap = Map<String, dynamic>.from(ocr.toJson());
    mismatchedCidMap['cid'] = 'wrong_cid';
    final mismatchedCid = OcrDocument.fromJson(mismatchedCidMap);
    final cidMismatch = validateAndImportTranslationDocument(
      sourceJson: jsonEncode(valid()),
      ocrDocument: mismatchedCid,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(cidMismatch.document, isNull);
    expect(cidMismatch.successCount, 0);
    expect(cidMismatch.skippedCount, 0);
    expect(cidMismatch.reasons, isNotEmpty);

    final positive = validateAndImportTranslationDocument(
      sourceJson: jsonEncode(valid()),
      ocrDocument: ocr,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(positive.document, isNotNull);
    expect(positive.successCount, greaterThan(0));
  });

  test('4. region errors are counted and duplicate pages merge', () {
    final ocr = fixtureOcr();
    final paramHash = fixtureParamHash(ocr);
    final source = {
      'schemaVersion': 1,
      'sourceKey': sourceKey,
      'cid': cid,
      'eid': eid,
      'ocrParamHash': paramHash,
      'pages': [
        42,
        {'rawIndex': 999, 'regions': 'not-a-list'},
        {'rawIndex': -1, 'regions': []},
        {
          'rawIndex': 0,
          'regions': [
            7,
            {
              'regionId': 'efixture_ep_p0_l0',
              'rawIndex': 1,
              'translatedText': 'bad',
            },
            {'regionId': 'unknown', 'rawIndex': 0, 'translatedText': 'bad'},
            {
              'regionId': 'efixture_ep_p0_l0',
              'rawIndex': 0,
              'translatedText': 'first',
            },
            {
              'regionId': 'efixture_ep_p0_l0',
              'rawIndex': 0,
              'translatedText': 'duplicate',
            },
            {
              'regionId': 'efixture_ep_p0_l1',
              'rawIndex': 0,
              'translatedText': '   ',
            },
          ],
        },
        {
          'rawIndex': 0,
          'regions': [
            {
              'regionId': 'efixture_ep_p0_l2',
              'rawIndex': 0,
              'translatedText': 'second-page-merge',
            },
          ],
        },
      ],
    };

    final result = validateAndImportTranslationDocument(
      sourceJson: jsonEncode(source),
      ocrDocument: ocr,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(result.document, isNotNull);
    expect(result.successCount, 2);
    expect(
      result.skippedCount,
      result.reasons.values.fold<int>(0, (a, b) => a + b),
    );
    expect(result.document!.pages.single.regions.length, 2);
    expect(
      result.document!.pages.single.regions.map((r) => r.regionId).toSet(),
      {'efixture_ep_p0_l0', 'efixture_ep_p0_l2'},
    );

    final noValid = {
      'schemaVersion': 1,
      'sourceKey': sourceKey,
      'cid': cid,
      'eid': eid,
      'ocrParamHash': paramHash,
      'pages': [
        {
          'rawIndex': 0,
          'regions': [
            {
              'regionId': 'efixture_ep_p0_l0',
              'rawIndex': 0,
              'translatedText': '',
            },
          ],
        },
      ],
    };
    final emptyResult = validateAndImportTranslationDocument(
      sourceJson: jsonEncode(noValid),
      ocrDocument: ocr,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(emptyResult.document, isNull);
    expect(emptyResult.successCount, 0);
  });

  test('5. user-edited text has display priority', () {
    final region = TranslationRegion(
      regionId: 'r',
      rawIndex: 0,
      sourceLineIndices: const [0],
      originalText: 'source',
      translatedText: 'machine',
      userEditedText: '  edited  ',
      bounds: const OcrBounds(left: 0, top: 0, right: 1, bottom: 1),
      quad: const [
        [0, 0],
        [1, 0],
        [1, 1],
        [0, 1],
      ],
      status: 'translated',
    );
    expect(region.displayText, 'edited');
  });

  test('6. layout is immutable, deterministic, clipped and font-safe', () {
    TranslationRegion region(
      String id,
      Rect normalized, {
      String text = 'Hello world',
      List<int>? sourceLineIndices,
    }) {
      return TranslationRegion(
        regionId: id,
        rawIndex: 0,
        sourceLineIndices: sourceLineIndices ?? const [0],
        originalText: text,
        translatedText: text,
        bounds: OcrBounds(
          left: normalized.left,
          top: normalized.top,
          right: normalized.right,
          bottom: normalized.bottom,
        ),
        quad: normalized == const Rect.fromLTRB(0, 0, 0, 0)
            ? const [
                [0, 0],
                [0, 0],
                [0, 0],
                [0, 0],
              ]
            : [
                [normalized.left, normalized.top],
                [normalized.right, normalized.top],
                [normalized.right, normalized.bottom],
                [normalized.left, normalized.bottom],
              ],
        status: 'translated',
      );
    }

    final regions = [
      region('a', const Rect.fromLTRB(0.1, 0.1, 0.2, 0.12)),
      region('b', const Rect.fromLTRB(0.205, 0.1, 0.3, 0.12)),
      region('l4', const Rect.fromLTRB(0.45, 0.45, 0.55, 0.55)),
      region('l5', const Rect.fromLTRB(0.48, 0.48, 0.58, 0.58)),
    ];

    final originalBounds = regions
        .map(
          (r) => <double>[
            r.bounds.left,
            r.bounds.top,
            r.bounds.right,
            r.bounds.bottom,
          ],
        )
        .toList();
    final originalQuad = regions
        .map((r) => r.quad.map((point) => List<double>.from(point)).toList())
        .toList();
    final originalSourceIndices = regions
        .map((r) => List<int>.from(r.sourceLineIndices))
        .toList();

    final dest = const Rect.fromLTRB(0, 0, 300, 300);
    final first = computeTranslationRegionRects(
      regions: regions,
      destRect: dest,
      cropRect: null,
      expansion: 8,
      minFontSize: 10,
      maxFontSize: 18,
    );
    final second = computeTranslationRegionRects(
      regions: regions,
      destRect: dest,
      cropRect: null,
      expansion: 8,
      minFontSize: 10,
      maxFontSize: 18,
    );

    expect(
      first.rects.map((r) => r.rect).toList(),
      second.rects.map((r) => r.rect).toList(),
    );

    for (var i = 0; i < regions.length; i++) {
      expect(regions[i].bounds.left, originalBounds[i][0]);
      expect(regions[i].bounds.top, originalBounds[i][1]);
      expect(regions[i].bounds.right, originalBounds[i][2]);
      expect(regions[i].bounds.bottom, originalBounds[i][3]);
      expect(regions[i].quad, originalQuad[i]);
      expect(regions[i].sourceLineIndices, originalSourceIndices[i]);
    }

    for (final item in first.rects) {
      expect(item.rect.left >= dest.left, isTrue);
      expect(item.rect.top >= dest.top, isTrue);
      expect(item.rect.right <= dest.right, isTrue);
      expect(item.rect.bottom <= dest.bottom, isTrue);
      expect(item.rect.width > 0, isTrue);
      expect(item.rect.height > 0, isTrue);
      expect(item.fontSize >= 10, isTrue);
      expect(item.fontSize <= 18, isTrue);

      final region = regions.firstWhere((r) => r.regionId == item.regionId);
      final base = Rect.fromLTRB(
        dest.left + region.bounds.left * dest.width,
        dest.top + region.bounds.top * dest.height,
        dest.left + region.bounds.right * dest.width,
        dest.top + region.bounds.bottom * dest.height,
      ).intersect(dest);
      expect(_rectCovers(item.rect, base), isTrue);
    }

    final a = first.rects.firstWhere((r) => r.regionId == 'a').rect;
    final b = first.rects.firstWhere((r) => r.regionId == 'b').rect;
    expect(a.overlaps(b), isFalse);

    final aBaseGap =
        (regions[1].bounds.left - regions[0].bounds.right) * dest.width;
    expect(
      b.left - a.right,
      greaterThanOrEqualTo(math.min(2.0, aBaseGap) - 1e-6),
    );

    final l4 = first.rects.firstWhere((r) => r.regionId == 'l4').rect;
    final l5 = first.rects.firstWhere((r) => r.regionId == 'l5').rect;
    final l4Base = const Rect.fromLTRB(135, 135, 165, 165);
    final l5Base = const Rect.fromLTRB(144, 144, 174, 174);
    expect(_rectCovers(l4, l4Base), isTrue);
    expect(_rectCovers(l5, l5Base), isTrue);
    expect(l4.right, lessThanOrEqualTo(l4Base.right + 1e-6));
    expect(l5.left, greaterThanOrEqualTo(l5Base.left - 1e-6));
    expect(l4.left, lessThan(l4Base.left));
    expect(l5.right, greaterThan(l5Base.right));

    final three = [
      region('c1', const Rect.fromLTRB(0.05, 0.2, 0.15, 0.24)),
      region('c2', const Rect.fromLTRB(0.155, 0.2, 0.255, 0.24)),
      region('c3', const Rect.fromLTRB(0.265, 0.2, 0.365, 0.24)),
    ];
    final threeLayout = computeTranslationRegionRects(
      regions: three,
      destRect: dest,
      cropRect: null,
      expansion: 8,
      minFontSize: 10,
      maxFontSize: 18,
    );

    final cRects = {
      for (final item in threeLayout.rects) item.regionId: item.rect,
    };
    expect(cRects['c1']!.overlaps(cRects['c2']!), isFalse);
    expect(cRects['c1']!.overlaps(cRects['c3']!), isFalse);
    expect(cRects['c2']!.overlaps(cRects['c3']!), isFalse);
    final gap12 = (three[1].bounds.left - three[0].bounds.right) * dest.width;
    final gap23 = (three[2].bounds.left - three[1].bounds.right) * dest.width;
    expect(
      cRects['c2']!.left - cRects['c1']!.right,
      greaterThanOrEqualTo(math.min(2.0, gap12) - 1e-6),
    );
    expect(
      cRects['c3']!.left - cRects['c2']!.right,
      greaterThanOrEqualTo(math.min(2.0, gap23) - 1e-6),
    );
    for (final item in threeLayout.rects) {
      final source = three.firstWhere((r) => r.regionId == item.regionId);
      final base = Rect.fromLTRB(
        source.bounds.left * dest.width,
        source.bounds.top * dest.height,
        source.bounds.right * dest.width,
        source.bounds.bottom * dest.height,
      );
      expect(_rectCovers(item.rect, base), isTrue);
      expect(_rectCovers(dest, item.rect), isTrue);
    }

    final cramped = computeTranslationRegionRects(
      regions: [
        region(
          'cramped',
          const Rect.fromLTRB(0.4, 0.4, 0.401, 0.402),
          text: 'this text is deliberately much too long for a tiny plate',
        ),
      ],
      destRect: dest,
      cropRect: null,
      expansion: 0,
      minFontSize: 10,
      maxFontSize: 18,
    );
    expect(cramped.rects.single.fontSize, greaterThanOrEqualTo(10));
    expect(cramped.rects.single.overflowed, isTrue);
  });

  test('7. crop remapping filters and overlay visibility decisions', () {
    final left = const Rect.fromLTRB(0.0, 0.0, 0.5, 1.0);
    final right = const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0);
    final region = TranslationRegion(
      regionId: 'cross',
      rawIndex: 0,
      sourceLineIndices: const [0],
      originalText: 'cross',
      translatedText: 'cross',
      bounds: const OcrBounds(left: 0.47, top: 0.35, right: 0.53, bottom: 0.65),
      quad: const [
        [0.47, 0.35],
        [0.53, 0.35],
        [0.53, 0.65],
        [0.47, 0.65],
      ],
      status: 'translated',
    );

    expect(ocrLineIntersectsCrop(region.bounds, left), isTrue);
    expect(ocrLineIntersectsCrop(region.bounds, right), isTrue);

    final leftLayout = computeTranslationRegionRects(
      regions: [region],
      destRect: const Rect.fromLTRB(0, 0, 300, 420),
      cropRect: left,
    );
    final rightLayout = computeTranslationRegionRects(
      regions: [region],
      destRect: const Rect.fromLTRB(0, 0, 300, 420),
      cropRect: right,
    );
    expect(leftLayout.rects.single.rect.left, lessThan(300));
    expect(rightLayout.rects.single.rect.left, greaterThanOrEqualTo(0));

    expect(
      shouldDrawTranslationOverlay(enabled: false, regions: [region]),
      isFalse,
    );
    expect(
      shouldDrawTranslationOverlay(enabled: true, regions: const []),
      isFalse,
    );
    expect(
      shouldDrawTranslationOverlay(enabled: true, regions: [region]),
      isTrue,
    );
  });

  testWidgets(
    '7b. OCR off and translation on mounts only translation painter',
    (tester) async {
      final image = await tester.runAsync(_createMvpTestImage);
      addTearDown(image!.dispose);
      final document = TranslationDocument(
        schemaVersion: 1,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: 'fixture_param',
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              TranslationRegion(
                regionId: 'r0',
                rawIndex: 0,
                originalText: 'source',
                translatedText: 'translated',
                sourceLineIndices: const [0],
                bounds: const OcrBounds(
                  left: 0.1,
                  top: 0.1,
                  right: 0.3,
                  bottom: 0.2,
                ),
                quad: const [
                  [0.1, 0.1],
                  [0.3, 0.1],
                  [0.3, 0.2],
                  [0.1, 0.2],
                ],
                status: 'translated',
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicImage(
              image: _MvpMemoryImageProvider('translation_only', image),
              width: 200,
              height: 100,
              rawIndex: 0,
              debugOverlayMode: 0,
              debugTranslationEnabled: true,
              debugTranslationDocument: document,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(ComicImage),
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is TranslationOverlayPainter,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ComicImage),
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is OcrOverlayPainter,
          ),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('7c. translation disabled mounts no painter', (tester) async {
    final image = await tester.runAsync(_createMvpTestImage);
    addTearDown(image!.dispose);
    final document = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: 'fixture_param',
      pages: [
        TranslationPage(
          rawIndex: 0,
          regions: [
            TranslationRegion(
              regionId: 'r0',
              rawIndex: 0,
              originalText: 'source',
              translatedText: 'translated',
              sourceLineIndices: const [0],
              bounds: const OcrBounds(
                left: 0.1,
                top: 0.1,
                right: 0.3,
                bottom: 0.2,
              ),
              quad: const [
                [0.1, 0.1],
                [0.3, 0.1],
                [0.3, 0.2],
                [0.1, 0.2],
              ],
              status: 'translated',
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicImage(
            image: _MvpMemoryImageProvider('disabled', image),
            width: 200,
            height: 100,
            rawIndex: 0,
            debugOverlayMode: 0,
            debugTranslationEnabled: false,
            debugTranslationDocument: document,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ComicImage),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TranslationOverlayPainter,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('7d. document without current rawIndex mounts no painter', (
    tester,
  ) async {
    final image = await tester.runAsync(_createMvpTestImage);
    addTearDown(image!.dispose);
    final document = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: 'fixture_param',
      pages: [
        TranslationPage(
          rawIndex: 1,
          regions: [
            TranslationRegion(
              regionId: 'r1',
              rawIndex: 1,
              originalText: 'source',
              translatedText: 'translated',
              sourceLineIndices: const [0],
              bounds: const OcrBounds(
                left: 0.1,
                top: 0.1,
                right: 0.3,
                bottom: 0.2,
              ),
              quad: const [
                [0.1, 0.1],
                [0.3, 0.1],
                [0.3, 0.2],
                [0.1, 0.2],
              ],
              status: 'translated',
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicImage(
            image: _MvpMemoryImageProvider('wrong_page', image),
            width: 200,
            height: 100,
            rawIndex: 0,
            debugOverlayMode: 0,
            debugTranslationEnabled: true,
            debugTranslationDocument: document,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ComicImage),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TranslationOverlayPainter,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('7e. left and right cropRect painter', (tester) async {
    final image = await tester.runAsync(_createMvpTestImage);
    addTearDown(image!.dispose);
    final document = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: 'fixture_param',
      pages: [
        TranslationPage(
          rawIndex: 0,
          regions: [
            TranslationRegion(
              regionId: 'r0',
              rawIndex: 0,
              originalText: 'source',
              translatedText: 'translated',
              sourceLineIndices: const [0],
              bounds: const OcrBounds(
                left: 0.1,
                top: 0.1,
                right: 0.3,
                bottom: 0.2,
              ),
              quad: const [
                [0.1, 0.1],
                [0.3, 0.1],
                [0.3, 0.2],
                [0.1, 0.2],
              ],
              status: 'translated',
            ),
          ],
        ),
      ],
    );
    const left = Rect.fromLTRB(0, 0, 0.5, 1);
    const right = Rect.fromLTRB(0.5, 0, 1, 1);
    for (final crop in [left, right]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicImage(
              image: _MvpMemoryImageProvider('crop_$crop', image),
              width: 200,
              height: 100,
              rawIndex: 0,
              cropRect: crop,
              debugOverlayMode: 0,
              debugTranslationEnabled: true,
              debugTranslationDocument: document,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final finder = find.descendant(
        of: find.byType(ComicImage),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TranslationOverlayPainter,
        ),
      );
      expect(finder, findsOneWidget);
      final painter =
          tester.widget<CustomPaint>(finder).painter!
              as TranslationOverlayPainter;
      expect(painter.cropRect, crop);
    }
  });

  testWidgets('7f. OCR and translation painters mount simultaneously', (
    tester,
  ) async {
    final ocr = fixtureOcr();
    final page = ocr.chapters.single.pages.single;
    final image = await tester.runAsync(_createMvpTestImage);
    addTearDown(image!.dispose);
    final document = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: 'fixture_param',
      pages: [
        TranslationPage(
          rawIndex: page.rawIndex,
          regions: [
            TranslationRegion(
              regionId: 'r0',
              rawIndex: page.rawIndex,
              originalText: 'source',
              translatedText: 'translated',
              sourceLineIndices: const [0],
              bounds: const OcrBounds(
                left: 0.1,
                top: 0.1,
                right: 0.3,
                bottom: 0.2,
              ),
              quad: const [
                [0.1, 0.1],
                [0.3, 0.1],
                [0.3, 0.2],
                [0.1, 0.2],
              ],
              status: 'translated',
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicImage(
            image: _MvpMemoryImageProvider('both', image),
            width: 200,
            height: 100,
            rawIndex: page.rawIndex,
            debugOverlayMode: 1,
            debugOcrPage: page,
            debugTranslationEnabled: true,
            debugTranslationDocument: document,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ComicImage),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is OcrOverlayPainter,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ComicImage),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TranslationOverlayPainter,
        ),
      ),
      findsOneWidget,
    );
  });

  test(
    '8. translation setting default is false without changing OCR defaults',
    () {
      expect(appdata.settings['translationOverlayEnabled'], isFalse);
      expect(appdata.settings['ocrSourceLanguage'], 'en-US');
      expect(appdata.settings['ocrUsesLanguageCorrection'], isTrue);
      expect(appdata.settings['ocrOverlayMode'], 0);
    },
  );
}
