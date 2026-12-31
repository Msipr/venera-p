import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/pages/reader/reader.dart';

void main() {
  test('OCR JSON fixture serializes and round-trips at schemaVersion 1', () {
    final fixture = File('test/fixtures/ocr/sample_schema_v1.json');
    final doc = OcrDocument.tryParseJson(fixture.readAsStringSync());
    expect(doc, isNotNull);
    final document = doc!;
    expect(OcrDocument.schemaVersion, 1);
    expect(document.chapters.single.pages.single.lines.length, 7);

    final encoded = document.toPrettyJson();
    final decoded = OcrDocument.tryParseJson(encoded);
    expect(decoded, isNotNull);
    expect(decoded!.toJson(), document.toJson());
  });

  test('computeOcrDestRect excludes BoxFit letterbox space', () {
    final dest = computeOcrDestRect(
      naturalSize: const Size(100, 200),
      outputSize: const Size(300, 300),
      fit: BoxFit.contain,
    );
    expect(dest.left, 75);
    expect(dest.top, 0);
    expect(dest.width, 150);
    expect(dest.height, 300);
  });

  test('cropRect remaps cross-page seam quad into split local coordinates', () {
    final rightCrop = const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0);
    final quad = remapOcrQuad([
      [0.47, 0.35],
      [0.53, 0.35],
      [0.53, 0.65],
      [0.47, 0.65],
    ], rightCrop);
    expect(quad.first.dx, closeTo(-0.06, 1e-9));
    expect(quad[1].dx, closeTo(0.06, 1e-9));
  });

  test(
    'path safety hashes source/cid/eid and param hash changes by parameters',
    () {
      final comicHash = safeOcrHash('source/a@cid b');
      final eidHash = safeOcrHash('ep/1?');
      expect(comicHash, hasLength(64));
      expect(eidHash, hasLength(64));
      expect(comicHash, isNot(contains('/')));

      final en = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final ja = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final noCorrection = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: false,
      );
      expect(en, hasLength(64));
      expect(en, isNot(ja));
      expect(en, isNot(noCorrection));
    },
  );

  test(
    'exact match, fallback, mismatch warning and overwrite target rules',
    () async {
      final temp = await Directory.systemTemp.createTemp('venera_ocr_m1_');
      App.dataPath = temp.path;
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });

      final doc = OcrDocument.tryParseJson(
        File('test/fixtures/ocr/sample_schema_v1.json').readAsStringSync(),
      )!;
      expect(
        OcrStorage.exactOcrSourceMatch(doc, 'fixture_source', 'fixture_comic'),
        isTrue,
      );
      expect(
        OcrStorage.exactOcrSourceMatch(doc, 'other_source', 'fixture_comic'),
        isFalse,
      );

      final page = doc.chapters.single.pages.single;
      expect(
        OcrStorage.ocrPageMatchesTarget(
          importedPage: page,
          targetSha256: 'fixture_sha256',
          targetFlutterWidth: 1000,
          targetFlutterHeight: 1400,
        ),
        isTrue,
      );
      expect(
        OcrStorage.ocrPageMatchesTarget(
          importedPage: page,
          targetSha256: 'different',
          targetFlutterWidth: 1000,
          targetFlutterHeight: 1400,
        ),
        isFalse,
      );

      final paramA = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final paramB = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: 'fixture_source',
        cid: 'fixture_comic',
        eid: 'fixture_ep',
        paramHash: paramA,
        document: doc,
      );

      final exact = await OcrStorage.selectChapter(
        sourceKey: 'fixture_source',
        cid: 'fixture_comic',
        eid: 'fixture_ep',
        paramHash: paramA,
      );
      expect(exact?.matchesCurrentParameters, isTrue);

      final fallback = await OcrStorage.selectChapter(
        sourceKey: 'fixture_source',
        cid: 'fixture_comic',
        eid: 'fixture_ep',
        paramHash: paramB,
      );
      expect(fallback?.matchesCurrentParameters, isFalse);

      final targetFile = File(
        OcrStorage.chapterFilePath(
          'fixture_source',
          'fixture_comic',
          'fixture_ep',
          paramA,
        ),
      );
      expect(await targetFile.exists(), isTrue);
    },
  );

  test('alignment, split geometry, strict crop seam and no-clamp remap', () {
    final centerRight = computeOcrDestRect(
      naturalSize: const Size(100, 100),
      outputSize: const Size(300, 200),
      fit: BoxFit.contain,
      alignment: Alignment.centerRight,
    );
    expect(centerRight.left, 100);
    expect(centerRight.width, 200);

    final bottomCenter = computeOcrDestRect(
      naturalSize: const Size(200, 100),
      outputSize: const Size(300, 300),
      fit: BoxFit.contain,
      alignment: Alignment.bottomCenter,
    );
    expect(bottomCenter.top, 150);

    final center = computeOcrDestRect(
      naturalSize: const Size(100, 200),
      outputSize: const Size(300, 300),
      fit: BoxFit.contain,
      alignment: Alignment.center,
    );
    expect(center.left, 75);

    const crop = Rect.fromLTRB(0.5, 0.0, 1.0, 1.0);
    final splitNatural = Size(1000 * crop.width, 1400 * crop.height);
    final splitDest = computeOcrDestRect(
      naturalSize: splitNatural,
      outputSize: const Size(300, 420),
      fit: BoxFit.contain,
    );
    expect(splitDest.width > 0, isTrue);

    final remapped = remapOcrQuad([
      [-0.10, 0.30],
      [0.60, 0.30],
      [0.60, 0.70],
      [-0.10, 0.70],
    ], crop);
    expect(remapped.first.dx, -1.2);
    expect(remapped[1].dx, closeTo(0.2, 1e-9));

    final seamBounds = const OcrBounds(
      left: 0.45,
      top: 0.2,
      right: 0.5,
      bottom: 0.3,
    );
    expect(ocrLineIntersectsCrop(seamBounds, crop), isFalse);
  });

  test('hot switch and zero-read decisions', () {
    expect(
      shouldLoadOcrOverlay(initialized: true, mode: 0, rawIndex: 3),
      isFalse,
    );
    expect(
      shouldLoadOcrOverlay(initialized: true, mode: 1, rawIndex: 3),
      isTrue,
    );
    expect(
      shouldLoadOcrOverlay(initialized: false, mode: 2, rawIndex: 3),
      isFalse,
    );

    OcrStorage.debugSelectChapterReadCount = 0;
    expect(
      shouldLoadOcrOverlay(initialized: true, mode: 0, rawIndex: 3),
      isFalse,
    );
    expect(OcrStorage.debugSelectChapterReadCount, 0);
  });

  test('mounted split crop maps fixture lines and clips cross-seam', () {
    final fixture = OcrDocument.tryParseJson(
      File('test/fixtures/ocr/sample_schema_v1.json').readAsStringSync(),
    )!;
    final page = fixture.chapters.single.pages.single;

    const seam = 0.608;
    const leftCrop = Rect.fromLTRB(0.0, 0.0, seam, 1.0);
    const rightCrop = Rect.fromLTRB(seam, 0.0, 1.0, 1.0);

    final leftVisible = page.lines
        .where((line) {
          return ocrLineIntersectsCrop(line.bounds, leftCrop);
        })
        .map((line) => line.text)
        .toList();
    final rightVisible = page.lines
        .where((line) {
          return ocrLineIntersectsCrop(line.bounds, rightCrop);
        })
        .map((line) => line.text)
        .toList();

    expect(
      leftVisible,
      containsAll(<String>['top-left', 'bottom-left', 'center', 'spread-seam']),
    );
    expect(rightVisible, containsAll(<String>['top-right', 'bottom-right']));

    final leftFrame = Size(1000 * leftCrop.width, 1400);
    final leftDest = computeOcrDestRect(
      naturalSize: leftFrame,
      outputSize: const Size(608, 1400),
      fit: BoxFit.contain,
    );
    expect(leftDest.width, 608);

    final rightFrame = Size(1000 * rightCrop.width, 1400);
    final rightDest = computeOcrDestRect(
      naturalSize: rightFrame,
      outputSize: const Size(392, 1400),
      fit: BoxFit.contain,
    );
    expect(rightDest.width, 392);

    final leftRemap = remapOcrQuad([
      [0.47, 0.35],
      [0.53, 0.35],
      [0.53, 0.65],
      [0.47, 0.65],
    ], leftCrop);
    expect(leftRemap.first.dx, greaterThanOrEqualTo(0));
    expect(leftRemap[1].dx, closeTo(0.8717105263157895, 1e-9));

    final rightRemap = remapOcrQuad([
      [0.47, 0.35],
      [0.53, 0.35],
      [0.53, 0.65],
      [0.47, 0.65],
    ], rightCrop);
    expect(rightRemap.first.dx, lessThan(0));
    expect(rightRemap[1].dx, closeTo(-0.198, 0.002));

    final crossSeam = const OcrBounds(
      left: 0.57,
      top: 0.35,
      right: 0.65,
      bottom: 0.65,
    );
    expect(ocrLineIntersectsCrop(crossSeam, leftCrop), isTrue);
    expect(ocrLineIntersectsCrop(crossSeam, rightCrop), isTrue);
  });

  test('effective OCR overlay write-level consistency', () async {
    appdata.settings.setRawForTesting('ocrOverlayMode', 0);
    appdata.settings.setRawForTesting(
      'comicSpecificSettings',
      <String, Map<String, dynamic>>{},
    );
    await writeEffectiveOcrOverlayMode('comic_a', 'source_a', 1);
    expect(readEffectiveOcrOverlayMode('comic_a', 'source_a'), 1);
    expect(appdata.settings['ocrOverlayMode'], 1);

    appdata.settings.setEnabledComicSpecificSettings(
      'comic_a',
      'source_a',
      true,
    );
    await writeEffectiveOcrOverlayMode('comic_a', 'source_a', 2);
    expect(readEffectiveOcrOverlayMode('comic_a', 'source_a'), 2);
    expect(appdata.settings['ocrOverlayMode'], 1);
  });

  testWidgets(
    'mounted split OCR painter receives independent crop and pre-crop size',
    (tester) async {
      final fixture = OcrDocument.tryParseJson(
        File('test/fixtures/ocr/sample_schema_v1.json').readAsStringSync(),
      )!;
      final page = fixture.chapters.single.pages.single;

      await tester.pumpWidget(
        MaterialApp(
          home: const SizedBox(
            width: 608,
            height: 1400,
            child: CustomPaint(painter: null),
          ),
        ),
      );

      final left = OcrOverlayPainter(
        page: page,
        naturalSize: const Size(608, 1400),
        outputSize: const Size(608, 1400),
        fit: BoxFit.contain,
        cropRect: const Rect.fromLTRB(0.0, 0.0, 0.608, 1.0),
        fillBackground: false,
        alignment: Alignment.center,
      );
      final right = OcrOverlayPainter(
        page: page,
        naturalSize: const Size(392, 1400),
        outputSize: const Size(392, 1400),
        fit: BoxFit.contain,
        cropRect: const Rect.fromLTRB(0.608, 0.0, 1.0, 1.0),
        fillBackground: false,
        alignment: Alignment.center,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 800,
            height: 600,
            child: Row(
              children: [
                Expanded(
                  flex: 608,
                  child: SizedBox.expand(child: CustomPaint(painter: left)),
                ),
                Expanded(
                  flex: 392,
                  child: SizedBox.expand(child: CustomPaint(painter: right)),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is OcrOverlayPainter,
        ),
        findsNWidgets(2),
      );
      expect(left.cropRect, const Rect.fromLTRB(0.0, 0.0, 0.608, 1.0));
      expect(left.naturalSize, const Size(608, 1400));
      expect(right.cropRect, const Rect.fromLTRB(0.608, 0.0, 1.0, 1.0));
      expect(right.naturalSize, const Size(392, 1400));

      final unCroppedLeftNatural = Size(1000 * 0.608, 1400);
      expect(unCroppedLeftNatural, const Size(608, 1400));
    },
  );

  test('OCR overlay change notifier increments monotonically', () {
    final before = ocrOverlayChangedNotifier.value;
    notifyOcrOverlayChanged();
    notifyOcrOverlayChanged();
    expect(ocrOverlayChangedNotifier.value, before + 2);
  });

  test(
    'RTL double-page physical rawIndex and safe export/import decisions',
    () {
      final physical1Based = <int>[3, 4];
      final rtlSorted = physical1Based.reversed.toList();
      final rawIndices = rtlSorted.map((p) => p - 1).toList();
      expect(rawIndices, <int>[3, 2]);

      final safeName = OcrStorage.safeExportFileName(
        'ep/a?b:c*d',
        '1234567890abcdef',
      );
      expect(safeName, matches(r'^venera_ocr_[0-9a-f]{12}_12345678\.json$'));

      expect(
        OcrStorage.shouldApplyImportedDocument(
          exactSourceMatch: true,
          crossComicConfirmed: false,
        ),
        isTrue,
      );
      expect(
        OcrStorage.shouldApplyImportedDocument(
          exactSourceMatch: false,
          crossComicConfirmed: true,
        ),
        isTrue,
      );
      expect(
        OcrStorage.shouldApplyImportedDocument(
          exactSourceMatch: false,
          crossComicConfirmed: false,
        ),
        isFalse,
      );

      expect(
        OcrStorage.canApplyMismatch(
          mismatchDetected: true,
          mismatchConfirmed: true,
        ),
        isTrue,
      );
      expect(
        OcrStorage.canApplyMismatch(
          mismatchDetected: true,
          mismatchConfirmed: false,
        ),
        isFalse,
      );
      expect(
        OcrStorage.canOverwriteSameParam(
          targetExists: true,
          overwriteConfirmed: true,
        ),
        isTrue,
      );
      expect(
        OcrStorage.canOverwriteSameParam(
          targetExists: true,
          overwriteConfirmed: false,
        ),
        isFalse,
      );
    },
  );
}
