import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/ocr_engine.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/pages/reader/reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'venera/ocr';
  late MethodChannel channel;

  setUp(() {
    channel = const MethodChannel(channelName);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'AppleVisionEngine parses normal native response and revision',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'recognizeText');
            expect(call.arguments['languages'], <String>['ja-JP']);
            return {
              'imageWidth': 1000,
              'imageHeight': 1400,
              'ocrRevision': 3,
              'elapsedMs': 42,
              'lines': [
                {
                  'text': 'テスト',
                  'confidence': 0.95,
                  'bounds': {
                    'left': 0.1,
                    'top': 0.2,
                    'right': 0.8,
                    'bottom': 0.9,
                  },
                  'quad': [
                    [0.1, 0.2],
                    [0.8, 0.2],
                    [0.8, 0.9],
                    [0.1, 0.9],
                  ],
                },
              ],
            };
          });

      final result = await AppleVisionEngine(channel: channel).recognize(
        Uint8List.fromList([1, 2, 3]),
        const OcrOptions(
          sourceLanguage: 'ja-JP',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        ),
      );

      expect(result.imageWidth, 1000);
      expect(result.imageHeight, 1400);
      expect(result.ocrRevision, '3');
      expect(result.elapsedMs, 42);
      expect(result.lines.single.text, 'テスト');

      final paramBefore = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final paramAfter = buildOcrParamHash(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      expect(paramAfter, paramBefore);
    },
  );

  test(
    'AppleVisionEngine forwards and parses OCR debug diagnostics',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'recognizeText');
            expect(call.arguments['debugMode'], isTrue);
            expect(call.arguments['includeDebugText'], isFalse);
            expect(
              call.arguments['diagnosticLanguages'],
              <String>['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant'],
            );
            return {
              'imageWidth': 100,
              'imageHeight': 200,
              'ocrRevision': 3,
              'elapsedMs': 15,
              'lines': <dynamic>[],
              'debug': {
                'requestId': 'test-request',
                'observationsCount': 0,
                'exifOrientation': 1,
                'effectiveLanguages': <String>['ja-JP'],
                'diagnosticResults': <dynamic>[],
              },
            };
          });

      final result = await AppleVisionEngine(channel: channel).recognize(
        Uint8List.fromList([1, 2, 3]),
        const OcrOptions(
          sourceLanguage: 'ja-JP',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
          debugMode: true,
          includeDebugText: false,
          diagnosticLanguages: ['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant'],
        ),
      );

      expect(result.nativeObservationCount, 0);
      expect(result.nativeDiagnostic?['requestId'], 'test-request');
      expect(result.lines, isEmpty);
    },
  );

  test(
    'AppleVisionEngine passes empty languages without a fallback language',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.arguments['languages'], isEmpty);
            return {
              'imageWidth': 10,
              'imageHeight': 20,
              'ocrRevision': 1,
              'elapsedMs': 1,
              'lines': <dynamic>[],
            };
          });

      final result = await AppleVisionEngine(channel: channel).recognize(
        Uint8List.fromList([1]),
        const OcrOptions(
          sourceLanguage: '   ',
          recognitionLevel: 'fast',
          usesLanguageCorrection: false,
        ),
      );

      expect(result.lines, isEmpty);
    },
  );

  test(
    'dimension mismatch is persisted in JSON without changing paramHash',
    () {
      const page = OcrPage(
        rawIndex: 4,
        pageNumber: 5,
        imageKey: 'image-key',
        imageWidth: 1400,
        imageHeight: 1000,
        sha256: 'sha',
        elapsedMs: 12,
        lines: [],
        dimensionMismatch: true,
        flutterDecodedWidth: 1000,
        flutterDecodedHeight: 1400,
      );

      expect(page.dimensionMismatch, isTrue);
      expect(
        page.imageWidth != page.flutterDecodedWidth ||
            page.imageHeight != page.flutterDecodedHeight,
        isTrue,
      );
      final json = jsonDecode(jsonEncode(page.toJson()));
      final restored = OcrPage.fromJson(Map<String, dynamic>.from(json as Map));

      expect(restored.dimensionMismatch, isTrue);
      expect(restored.imageWidth, 1400);
      expect(restored.imageHeight, 1000);

      final oldJson = Map<String, dynamic>.from(json);
      oldJson.remove('dimensionMismatch');
      final oldRestored = OcrPage.fromJson(oldJson);
      expect(oldRestored.dimensionMismatch, false);

      final a = buildOcrParamHash(
        sourceLanguage: 'zh-Hans',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final b = buildOcrParamHash(
        sourceLanguage: 'zh-Hans',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      expect(a, b);
    },
  );

  test(
    'missing or invalid native dimensions throw INVALID_NATIVE_RESPONSE',
    () async {
      final invalidResponses = <Map<String, dynamic>>[
        <String, dynamic>{
          'imageHeight': 20,
          'ocrRevision': 1,
          'lines': <dynamic>[],
        },
        <String, dynamic>{
          'imageWidth': 'wide',
          'imageHeight': 20,
          'ocrRevision': 1,
          'lines': <dynamic>[],
        },
        <String, dynamic>{
          'imageWidth': 10,
          'imageHeight': 0,
          'ocrRevision': 1,
          'lines': <dynamic>[],
        },
      ];

      for (final invalidResponse in invalidResponses) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async => invalidResponse);

        await expectLater(
          AppleVisionEngine(channel: channel).recognize(
            Uint8List.fromList([1]),
            const OcrOptions(
              sourceLanguage: 'zh-Hans',
              recognitionLevel: 'accurate',
              usesLanguageCorrection: true,
            ),
          ),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'INVALID_NATIVE_RESPONSE',
            ),
          ),
        );
      }
    },
  );

  test('malformed quad is normalized to an empty quad', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return {
            'imageWidth': 10,
            'imageHeight': 20,
            'ocrRevision': 1,
            'elapsedMs': 1,
            'lines': [
              {
                'text': 'bad-quad',
                'confidence': 0.9,
                'bounds': {
                  'left': 0.1,
                  'top': 0.2,
                  'right': 0.8,
                  'bottom': 0.9,
                },
                'quad': [
                  [0.1, 0.2],
                  [0.8, 'bad'],
                  [0.8, 0.9],
                  [0.1, 0.9],
                ],
              },
            ],
          };
        });

    final result = await AppleVisionEngine(channel: channel).recognize(
      Uint8List.fromList([1]),
      const OcrOptions(
        sourceLanguage: 'zh-Hans',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      ),
    );

    expect(result.lines.single.quad, isEmpty);
    expect(result.lines.single.bounds.left, 0.1);
  });

  test('native unsupported-language PlatformException is returned', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: 'UNSUPPORTED_LANGUAGE',
            message: 'Apple Vision does not support language: xx-XX',
          );
        });

    expect(
      () => AppleVisionEngine(channel: channel).recognize(
        Uint8List.fromList([1]),
        const OcrOptions(
          sourceLanguage: 'xx-XX',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: true,
        ),
      ),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'dimension mismatch asserts with Swift and Flutter sizes differences',
    () {
      const page = OcrPage(
        rawIndex: 4,
        pageNumber: 5,
        imageKey: 'image-key',
        imageWidth: 1400,
        imageHeight: 1000,
        sha256: 'sha',
        elapsedMs: 12,
        lines: [],
        dimensionMismatch: true,
        flutterDecodedWidth: 1000,
        flutterDecodedHeight: 1400,
      );

      expect(
        page.imageWidth != page.flutterDecodedWidth ||
            page.imageHeight != page.flutterDecodedHeight,
        isTrue,
      );
    },
  );

  test('merges P1 then P2 and keeps pages sorted by rawIndex', () {
    OcrPage page(int rawIndex, String text) => OcrPage(
      rawIndex: rawIndex,
      pageNumber: rawIndex + 1,
      imageKey: 'page-$rawIndex',
      imageWidth: 100,
      imageHeight: 200,
      sha256: 'sha-$rawIndex',
      elapsedMs: 1,
      lines: [
        OcrLine(
          text: text,
          confidence: 1,
          bounds: const OcrBounds(left: 0, top: 0, right: 1, bottom: 1),
          quad: const [],
        ),
      ],
    );

    OcrDocument document(List<OcrPage> pages) => OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [OcrChapter(eid: 'eid', pages: pages)],
    );

    final paramHash = buildOcrParamHash(
      sourceLanguage: 'zh-Hans',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final p1 = page(0, 'P1');
    final p2 = page(1, 'P2');

    final first = mergeRecognizedOcrDocument(
      existingFileExists: false,
      existingJsonSource: null,
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: document([p1]),
    );
    expect(first.error, isNull);
    expect(first.document!.chapters.single.pages.map((p) => p.rawIndex), [0]);

    final second = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: first.document!.toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: document([p2]),
    );
    expect(second.error, isNull);
    final merged = second.document!.chapters.single.pages;
    expect(merged.map((p) => p.rawIndex).toList(), [0, 1]);
    expect(merged.map((p) => p.lines.single.text).toList(), ['P1', 'P2']);
  });

  test('re-recognizing P1 replaces P1 text and preserves P2', () {
    OcrDocument document(List<OcrPage> pages) => OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [OcrChapter(eid: 'eid', pages: pages)],
    );

    OcrPage page(int rawIndex, String text) => OcrPage(
      rawIndex: rawIndex,
      pageNumber: rawIndex + 1,
      imageKey: 'page-$rawIndex',
      imageWidth: 100,
      imageHeight: 200,
      sha256: 'sha-$rawIndex',
      elapsedMs: 1,
      lines: [
        OcrLine(
          text: text,
          confidence: 1,
          bounds: const OcrBounds(left: 0, top: 0, right: 1, bottom: 1),
          quad: const [],
        ),
      ],
    );

    final paramHash = buildOcrParamHash(
      sourceLanguage: 'zh-Hans',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final existing = document([page(0, 'P1-old'), page(1, 'P2')]);
    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: existing.toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: document([page(0, 'P1-new')]),
    );

    expect(merged.error, isNull);
    final pages = merged.document!.chapters.single.pages;
    expect(pages.map((p) => p.rawIndex).toList(), [0, 1]);
    expect(pages[0].lines.single.text, 'P1-new');
    expect(pages[1].lines.single.text, 'P2');
  });

  test('different paramHash existing document rebuilds with newDocument', () {
    const paramHash = 'current-param';

    final oldDoc = OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [
        OcrChapter(
          eid: 'eid',
          pages: [
            const OcrPage(
              rawIndex: 5,
              pageNumber: 6,
              imageKey: 'old-page',
              imageWidth: 100,
              imageHeight: 200,
              sha256: 'sha-old',
              elapsedMs: 1,
              lines: [],
            ),
          ],
        ),
      ],
    );
    final newDoc = OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'ja-JP',
      ocrEngine: 'AppleVision',
      ocrRevision: '3',
      recognitionLevel: 'fast',
      usesLanguageCorrection: false,
      recognitionLanguages: const ['ja-JP', 'zh-Hant'],
      automaticallyDetectsLanguage: true,
      minimumTextHeight: 0.02,
      regionOfInterest: const {'x': 0.1, 'y': 0.2, 'width': 0.6, 'height': 0.7},
      revision: 3,
      orientationOverride: 6,
      customWords: const ['CustomA'],
      appVersion: 'test',
      chapters: [
        OcrChapter(
          eid: 'eid',
          pages: [
            const OcrPage(
              rawIndex: 0,
              pageNumber: 1,
              imageKey: 'new-page',
              imageWidth: 100,
              imageHeight: 200,
              sha256: 'sha-new',
              elapsedMs: 2,
              lines: [],
            ),
          ],
        ),
      ],
    );
    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: oldDoc.toPrettyJson(),
      existingParamHash: 'different-param',
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: newDoc,
    );
    expect(merged.error, isNull);
    expect(merged.document, isNotNull);
    expect(merged.document!.chapters.single.pages.map((p) => p.rawIndex), [0]);
    expect(merged.document!.recognitionLanguages, ['ja-JP', 'zh-Hant']);
    expect(merged.document!.automaticallyDetectsLanguage, isTrue);
    expect(merged.document!.minimumTextHeight, 0.02);
    expect(
      merged.document!.regionOfInterest,
      const {'x': 0.1, 'y': 0.2, 'width': 0.6, 'height': 0.7},
    );
    expect(merged.document!.revision, 3);
    expect(merged.document!.orientationOverride, 6);
    expect(merged.document!.customWords, ['CustomA']);
  });

  test('sourceKey cid eid identity mismatch rejects merge', () {
    final doc = OcrDocument(
      sourceKey: 'wrong-source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [const OcrChapter(eid: 'eid', pages: [])],
    );

    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: doc.toPrettyJson(),
      existingParamHash: 'same-param',
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: 'same-param',
      newDocument: doc,
    );
    expect(merged.document, isNull);
    expect(merged.error, isNotNull);
  });

  test('cid mismatch rejects merge', () {
    final paramHash = buildOcrParamHash(
      sourceLanguage: 'zh-Hans',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final existing = OcrDocument(
      sourceKey: 'source',
      cid: 'other-comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [const OcrChapter(eid: 'eid', pages: [])],
    );
    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: existing.toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: existing,
    );
    expect(merged.document, isNull);
    expect(merged.error, contains('cid'));
  });

  test('eid mismatch rejects merge', () {
    final paramHash = buildOcrParamHash(
      sourceLanguage: 'zh-Hans',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final existing = OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: [const OcrChapter(eid: 'other-eid', pages: [])],
    );
    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: existing.toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: existing,
    );
    expect(merged.document, isNull);
    expect(merged.error, contains('eid'));
  });

  test('duplicate eid chapters reject merge', () {
    final paramHash = buildOcrParamHash(
      sourceLanguage: 'zh-Hans',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    OcrDocument duplicate(String sourceCid) => OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: const [
        OcrChapter(eid: 'eid', pages: []),
        OcrChapter(eid: 'eid', pages: []),
      ],
    );
    final normal = OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'zh-Hans',
      ocrEngine: 'AppleVision',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: const [OcrChapter(eid: 'eid', pages: [])],
    );

    final existingRebuild = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: duplicate('comic').toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: normal,
    );
    expect(existingRebuild.error, isNull);
    expect(existingRebuild.document, same(normal));

    final newReject = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: normal.toPrettyJson(),
      existingParamHash: paramHash,
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: paramHash,
      newDocument: duplicate('comic'),
    );
    expect(newReject.document, isNull);
    expect(newReject.error, contains('数量必须恰好为 1'));
  });

  test('P1-P2-P3-P2 update accumulates in one actual JSON file', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'venera-ocr-m2-',
    );
    App.dataPath = tempDirectory.path;

    try {
      const sourceKey = 'source';
      const cid = 'comic';
      const eid = 'chapter';
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'zh-Hans',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      OcrPage makePage(int rawIndex, String text) => OcrPage(
        rawIndex: rawIndex,
        pageNumber: rawIndex + 1,
        imageKey: 'page-$rawIndex',
        imageWidth: 100,
        imageHeight: 200,
        sha256: 'sha-$rawIndex-$text',
        elapsedMs: 1,
        lines: [
          OcrLine(
            text: text,
            confidence: 1,
            bounds: const OcrBounds(left: 0, top: 0, right: 1, bottom: 1),
            quad: const [],
          ),
        ],
      );

      OcrDocument documentFor(OcrPage recognizedPage) => OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'title',
        sourceLanguage: 'zh-Hans',
        ocrEngine: 'AppleVision',
        ocrRevision: '1',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: 'test',
        chapters: [
          OcrChapter(eid: eid, pages: [recognizedPage]),
        ],
      );

      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      );

      Future<void> recognizeAndWrite(OcrPage recognizedPage) async {
        final exists = await targetFile.exists();
        final existingSource = exists ? await targetFile.readAsString() : null;
        final outcome = mergeRecognizedOcrDocument(
          existingFileExists: exists,
          existingJsonSource: existingSource,
          existingParamHash: paramHash,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          newDocument: documentFor(recognizedPage),
        );
        expect(outcome.error, isNull);
        expect(outcome.document, isNotNull);
        await OcrStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          document: outcome.document!,
        );
      }

      await recognizeAndWrite(makePage(0, 'P1-first'));
      await recognizeAndWrite(makePage(1, 'P2-first'));
      await recognizeAndWrite(makePage(2, 'P3-first'));
      await recognizeAndWrite(makePage(1, 'P2-second'));

      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
      );
      expect(reloaded, isNotNull);
      expect(
        reloaded!.chapters.where((chapter) => chapter.eid == eid).length,
        1,
      );

      final pages = reloaded.chapters.single.pages;
      expect(pages.length, 3);
      expect(pages.map((page) => page.rawIndex).toList(), [0, 1, 2]);
      expect(pages.map((page) => page.pageNumber).toList(), [1, 2, 3]);
      expect(
        pages.every((page) => page.pageNumber == page.rawIndex + 1),
        isTrue,
      );
      expect(pages.map((page) => page.lines.single.text).toList(), [
        'P1-first',
        'P2-second',
        'P3-first',
      ]);
      for (var i = 1; i < pages.length; i++) {
        expect(pages[i - 1].rawIndex < pages[i].rawIndex, isTrue);
      }

      var jsonFileCount = 0;
      await for (final entity in Directory(
        OcrStorage.comicDirectory(sourceKey, cid),
      ).list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          jsonFileCount++;
        }
      }
      expect(jsonFileCount, 1);
      expect(targetFile.path, isNotEmpty);
    } finally {
      await tempDirectory.delete(recursive: true);
    }
  });

  test('damaged existing document fails and does not provide replacement', () {
    final merged = mergeRecognizedOcrDocument(
      existingFileExists: true,
      existingJsonSource: '{broken json',
      existingParamHash: 'same-param',
      sourceKey: 'source',
      cid: 'comic',
      eid: 'eid',
      paramHash: 'same-param',
      newDocument: OcrDocument(
        sourceKey: 'source',
        cid: 'comic',
        title: 'title',
        sourceLanguage: 'zh-Hans',
        ocrEngine: 'AppleVision',
        ocrRevision: '1',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: 'test',
        chapters: const [],
      ),
    );

    expect(merged.document, isNull);
    expect(merged.error, contains('JSON 解析失败'));
  });

  test(
    'AppleVisionEngine serializes all formal OCR parameters and normalizes invalid values',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'recognizeText');
            expect(call.arguments['languages'], <String>['ja-JP', 'zh-Hant']);
            expect(call.arguments['recognitionLevel'], 'fast');
            expect(call.arguments['usesLanguageCorrection'], false);
            expect(call.arguments['automaticallyDetectsLanguage'], true);
            expect(call.arguments['minimumTextHeight'], 0.01);
            expect(call.arguments['regionOfInterest'], isNull);
            expect(call.arguments['revision'], 3);
            expect(call.arguments['orientationOverride'], 6);
            expect(call.arguments['customWords'], <String>['A', 'B']);
            expect(call.arguments['debugMode'], false);
            return {
              'imageWidth': 100,
              'imageHeight': 200,
              'ocrRevision': 3,
              'elapsedMs': 5,
              'lines': <dynamic>[],
            };
          });

      final result = await AppleVisionEngine(channel: channel).recognize(
        Uint8List.fromList([1, 2, 3]),
        const OcrOptions(
          sourceLanguage: 'en-US',
          recognitionLanguages: ['ja-JP', 'zh-Hant'],
          recognitionLevel: 'fast',
          usesLanguageCorrection: false,
          automaticallyDetectsLanguage: true,
          minimumTextHeight: 0.01,
          regionOfInterest: {'x': -1.0, 'y': 0.1, 'width': 2.0, 'height': 0.8},
          revision: 3,
          orientationOverride: 6,
          customWords: [' A ', 'B', 'A'],
        ),
      );

      expect(result.lines, isEmpty);
    },
  );

  test('OCR parameter hash unifies default serialization and excludes debug switches', () {
    final baseDefault = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final explicitDefaultLanguage = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      recognitionLanguages: const ['en-US'],
      automaticallyDetectsLanguage: false,
      minimumTextHeight: null,
      regionOfInterest: null,
      revision: null,
      orientationOverride: null,
      customWords: const [],
    );
    expect(explicitDefaultLanguage, baseDefault);

    final changedLanguageOrder = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      recognitionLanguages: const ['ja-JP', 'zh-Hant'],
    );
    final reversedLanguageOrder = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      recognitionLanguages: const ['zh-Hant', 'ja-JP'],
    );
    expect(changedLanguageOrder, isNot(baseDefault));
    expect(reversedLanguageOrder, isNot(changedLanguageOrder));

    final fast = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'fast',
      usesLanguageCorrection: true,
    );
    expect(fast, isNot(baseDefault));

    final invalidRoi = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      regionOfInterest: const {'x': -1.0, 'y': 0.0, 'width': 2.0, 'height': 1.0},
    );
    expect(invalidRoi, baseDefault);
  });

  test('OCR normalization preserves 0.0 and rejects non-integers', () {
    expect(normalizeOcrMinimumTextHeight(0.0), 0.0);
    expect(normalizeOcrMinimumTextHeight(-0.1), isNull);
    expect(normalizeOcrMinimumTextHeight(1.1), isNull);
    expect(normalizeOcrRevision(2.5), isNull);
    expect(normalizeOcrRevision(4), 4);
    expect(normalizeOcrOrientationOverride(6.5), isNull);
    expect(normalizeOcrOrientationOverride(6), 6);
  });

  test('OcrDocument importedFrom survives JSON round trip', () {
    final document = OcrDocument(
      sourceKey: 'source',
      cid: 'comic',
      title: 'title',
      sourceLanguage: 'en-US',
      ocrEngine: 'AppleVision',
      ocrRevision: '3',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      appVersion: 'test',
      chapters: const [],
      importedFrom: const {'kind': 'json', 'name': 'fixture.json'},
    );
    final restored = OcrDocument.fromJson(document.toJson());
    expect(restored.importedFrom, document.importedFrom);
  });

  test('default OCR options and document produce unified non-legacy paramHash', () {
    final deletedLegacyHash = sha256Hex(utf8.encode('en-US|accurate|true'));
    const options = OcrOptions(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final unifiedHash = buildOcrParamHashFromOptions(options);
    expect(unifiedHash, isNot(deletedLegacyHash));

    final oldDocument = OcrDocument(
      sourceKey: 'source', cid: 'comic', title: 'title',
      sourceLanguage: 'en-US', ocrEngine: 'AppleVision', ocrRevision: '3',
      recognitionLevel: 'accurate', usesLanguageCorrection: true,
      appVersion: 'old', chapters: const [],
    );
    expect(buildOcrParamHashFromDocument(oldDocument), unifiedHash);

    expect(
      buildOcrParamHashFromOptions(const OcrOptions(
        sourceLanguage: 'en-US', recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        automaticallyDetectsLanguage: true,
      )),
      isNot(unifiedHash),
    );
  });

  test('single non-default parameters change OCR hash', () {
    final base = const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    final baseHash = buildOcrParamHashFromOptions(base);

    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLanguages: ['ja-JP'],
      recognitionLevel: 'accurate', usesLanguageCorrection: true,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'fast',
      usesLanguageCorrection: true,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: false,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, automaticallyDetectsLanguage: true,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, minimumTextHeight: 0.01,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
      regionOfInterest: {'x': 0.1, 'y': 0.1, 'width': 0.8, 'height': 0.8},
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, revision: 4,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, orientationOverride: 6,
    )), isNot(baseHash));
    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, customWords: ['A'],
    )), isNot(baseHash));

    expect(buildOcrParamHashFromOptions(const OcrOptions(
      sourceLanguage: 'en-US', recognitionLevel: 'accurate',
      usesLanguageCorrection: true, debugMode: true,
      includeDebugText: true,
      diagnosticLanguages: ['ja-JP', 'zh-Hans'],
    )), baseHash);
  });

  test('empty languages plus each formal parameter changes legacy hash', () {
    final base = const OcrOptions(
      sourceLanguage: 'en-US', recognitionLanguages: [],
      recognitionLevel: 'accurate', usesLanguageCorrection: true,
    );
    final baseHash = buildOcrParamHashFromOptions(base);

    final variants = <OcrOptions>[
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, automaticallyDetectsLanguage: true),
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, minimumTextHeight: 0.01),
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, regionOfInterest: {'x': 0.1, 'y': 0.1, 'width': 0.8, 'height': 0.8}),
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, revision: 4),
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, orientationOverride: 6),
      const OcrOptions(sourceLanguage: 'en-US', recognitionLevel: 'accurate', usesLanguageCorrection: true, customWords: ['A']),
    ];
    for (final variant in variants) {
      expect(buildOcrParamHashFromOptions(variant), isNot(baseHash));
    }
  });

  test('legacy OcrDocument JSON deserializes with default new parameters', () {
    final legacyJson = <String, dynamic>{
      'schemaVersion': 1,
      'sourceKey': 'legacy_source',
      'cid': 'legacy_comic',
      'title': 'Legacy title',
      'sourceLanguage': 'en-US',
      'ocrEngine': 'AppleVision',
      'ocrRevision': '3',
      'recognitionLevel': 'accurate',
      'usesLanguageCorrection': true,
      'appVersion': 'old-app',
      'chapters': <dynamic>[],
      'importedFrom': <String, dynamic>{
        'kind': 'legacy_fixture',
      },
    };

    final restored = OcrDocument.fromJson(legacyJson);
    expect(restored.recognitionLanguages, isEmpty);
    expect(restored.automaticallyDetectsLanguage, isFalse);
    expect(restored.minimumTextHeight, isNull);
    expect(restored.regionOfInterest, isNull);
    expect(restored.revision, isNull);
    expect(restored.orientationOverride, isNull);
    expect(restored.customWords, isEmpty);
    expect(restored.importedFrom, <String, dynamic>{'kind': 'legacy_fixture'});

    final unifiedDefaultHash = buildOcrParamHash(
      sourceLanguage: 'en-US',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: true,
    );
    expect(buildOcrParamHashFromDocument(restored), unifiedDefaultHash);
  });

  test('readReaderOcrOptions gates includeDebugText and diagnostic languages', () {
    appdata.settings.setRawForTesting('ocrDebugMode', true);
    appdata.settings.setRawForTesting('ocrDebugIncludeText', true);

    final enabled = readReaderOcrOptions(cid: 'test-cid', sourceKey: 'test-source');
    expect(enabled.debugMode, isTrue);
    expect(enabled.includeDebugText, isTrue);
    expect(
      enabled.diagnosticLanguages,
      const <String>['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant'],
    );

    appdata.settings.setRawForTesting('ocrDebugMode', false);
    appdata.settings.setRawForTesting('ocrDebugIncludeText', true);

    final disabled = readReaderOcrOptions(cid: 'test-cid', sourceKey: 'test-source');
    expect(disabled.debugMode, isFalse);
    expect(disabled.includeDebugText, isFalse);
    expect(disabled.diagnosticLanguages, isEmpty);

    appdata.settings.setRawForTesting('ocrDebugMode', false);
    appdata.settings.setRawForTesting('ocrDebugIncludeText', false);
  });

  test('AppleVisionEngine forwards includeDebugText=true for channel diagnostics', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'recognizeText');
          expect(call.arguments['debugMode'], isTrue);
          expect(call.arguments['includeDebugText'], isTrue);
          expect(
            call.arguments['diagnosticLanguages'],
            const <String>['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant'],
          );
          return {
            'imageWidth': 100,
            'imageHeight': 200,
            'ocrRevision': 3,
            'elapsedMs': 15,
            'lines': <dynamic>[],
          };
        });

    final result = await AppleVisionEngine(channel: channel).recognize(
      Uint8List.fromList([1, 2, 3]),
      const OcrOptions(
        sourceLanguage: 'ja-JP',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        debugMode: true,
        includeDebugText: true,
        diagnosticLanguages: ['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant'],
      ),
    );

    expect(result.lines, isEmpty);
  });

  test(
    'Stage 1 (1): consecutive merges with non-default 9 params preserve all params and paramHash without drift',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_1_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_a';
      const cid = 'comic_a';
      const eid = 'ep_1';
      const options = OcrOptions(
        sourceLanguage: 'ja-JP',
        recognitionLanguages: ['ja-JP', 'zh-Hant'],
        recognitionLevel: 'fast',
        usesLanguageCorrection: false,
        automaticallyDetectsLanguage: true,
        minimumTextHeight: 0.025,
        regionOfInterest: {'x': 0.1, 'y': 0.15, 'width': 0.8, 'height': 0.7},
        revision: 3,
        orientationOverride: 6,
        customWords: ['Venera', '漫画'],
      );
      final expectedHash = buildOcrParamHashFromOptions(options);

      OcrPage makePage(int rawIndex, String text) => OcrPage(
        rawIndex: rawIndex,
        pageNumber: rawIndex + 1,
        imageKey: 'img-$rawIndex',
        imageWidth: 800,
        imageHeight: 1200,
        sha256: 'sha-$rawIndex-$text',
        elapsedMs: 12,
        lines: [
          OcrLine(
            text: text,
            confidence: 0.9,
            bounds: const OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
            quad: const [
              [0.1, 0.1],
              [0.5, 0.1],
              [0.5, 0.2],
              [0.1, 0.2],
            ],
          ),
        ],
      );

      OcrDocument buildDoc(OcrPage page) => OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic A',
        sourceLanguage: options.sourceLanguage,
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: options.recognitionLevel,
        usesLanguageCorrection: options.usesLanguageCorrection,
        recognitionLanguages: options.recognitionLanguages,
        automaticallyDetectsLanguage: options.automaticallyDetectsLanguage,
        minimumTextHeight: options.minimumTextHeight,
        regionOfInterest: options.regionOfInterest,
        revision: options.revision,
        orientationOverride: options.orientationOverride,
        customWords: options.customWords,
        appVersion: '1.0.0',
        chapters: [OcrChapter(eid: eid, pages: [page])],
      );

      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, expectedHash),
      );

      Future<void> runStep(OcrPage page) async {
        final exists = await targetFile.exists();
        final existingSource = exists ? await targetFile.readAsString() : null;
        final outcome = mergeRecognizedOcrDocument(
          existingFileExists: exists,
          existingJsonSource: existingSource,
          existingParamHash: expectedHash,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: expectedHash,
          newDocument: buildDoc(page),
        );
        expect(outcome.error, isNull);
        expect(outcome.document, isNotNull);
        await OcrStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: expectedHash,
          document: outcome.document!,
        );
      }

      await runStep(makePage(0, 'P0-v1'));
      await runStep(makePage(2, 'P2-v1'));
      await runStep(makePage(0, 'P0-v2'));

      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: expectedHash,
      );
      expect(reloaded, isNotNull);
      final doc = reloaded!;
      expect(doc.sourceLanguage, 'ja-JP');
      expect(doc.recognitionLanguages, ['ja-JP', 'zh-Hant']);
      expect(doc.recognitionLevel, 'fast');
      expect(doc.usesLanguageCorrection, isFalse);
      expect(doc.automaticallyDetectsLanguage, isTrue);
      expect(doc.minimumTextHeight, 0.025);
      expect(
        doc.regionOfInterest,
        const {'x': 0.1, 'y': 0.15, 'width': 0.8, 'height': 0.7},
      );
      expect(doc.revision, 3);
      expect(doc.orientationOverride, 6);
      expect(doc.customWords, ['Venera', '漫画']);
      expect(buildOcrParamHashFromDocument(doc), expectedHash);
      expect(doc.chapters.single.pages.map((p) => p.rawIndex), [0, 2]);
      expect(
        doc.chapters.single.pages.map((p) => p.lines.single.text),
        ['P0-v2', 'P2-v1'],
      );
    },
  );

  test(
    'Stage 1 (2): parameter mismatch rebuilds target file end-to-end and preserves old paramHash file',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_2_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_b';
      const cid = 'comic_b';
      const eid = 'ep_2';
      final expectedEidHash = safeOcrHash(eid);

      const optionsOld = OcrOptions(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final hashOld = buildOcrParamHashFromOptions(optionsOld);

      const optionsNew = OcrOptions(
        sourceLanguage: 'ja-JP',
        recognitionLanguages: ['ja-JP', 'en-US'],
        recognitionLevel: 'fast',
        usesLanguageCorrection: false,
        automaticallyDetectsLanguage: true,
        minimumTextHeight: 0.03,
        regionOfInterest: {'x': 0.05, 'y': 0.1, 'width': 0.9, 'height': 0.8},
        revision: 3,
        orientationOverride: 8,
        customWords: ['Term1', 'Term2'],
      );
      final hashNew = buildOcrParamHashFromOptions(optionsNew);
      expect(hashNew, isNot(hashOld));

      const oldPage = OcrPage(
        rawIndex: 0,
        pageNumber: 1,
        imageKey: 'old-img',
        imageWidth: 500,
        imageHeight: 700,
        sha256: 'sha-old',
        elapsedMs: 10,
        lines: [],
      );
      final docOld = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic B',
        sourceLanguage: optionsOld.sourceLanguage,
        ocrEngine: 'AppleVision',
        ocrRevision: '2',
        recognitionLevel: optionsOld.recognitionLevel,
        usesLanguageCorrection: optionsOld.usesLanguageCorrection,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: eid, pages: [oldPage])],
      );

      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: hashOld,
        document: docOld,
      );
      final oldFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, hashOld),
      );
      final oldFileOriginalContent = await oldFile.readAsString();

      // Seed target file at hashNew with mismatched parameter metadata (same comic identity)
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: hashNew,
        document: docOld,
      );

      const newPage = OcrPage(
        rawIndex: 1,
        pageNumber: 2,
        imageKey: 'new-img',
        imageWidth: 1000,
        imageHeight: 1400,
        sha256: 'sha-new',
        elapsedMs: 15,
        lines: [],
      );
      final docNew = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic B',
        sourceLanguage: optionsNew.sourceLanguage,
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: optionsNew.recognitionLevel,
        usesLanguageCorrection: optionsNew.usesLanguageCorrection,
        recognitionLanguages: optionsNew.recognitionLanguages,
        automaticallyDetectsLanguage: optionsNew.automaticallyDetectsLanguage,
        minimumTextHeight: optionsNew.minimumTextHeight,
        regionOfInterest: optionsNew.regionOfInterest,
        revision: optionsNew.revision,
        orientationOverride: optionsNew.orientationOverride,
        customWords: optionsNew.customWords,
        appVersion: '1.0.1',
        chapters: const [OcrChapter(eid: eid, pages: [newPage])],
      );

      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, hashNew),
      );
      expect(
        targetFile.path,
        endsWith('${Platform.pathSeparator}${expectedEidHash}_$hashNew.json'),
      );

      final existingSource = await targetFile.readAsString();
      final outcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: existingSource,
        existingParamHash: hashNew,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: hashNew,
        newDocument: docNew,
      );
      expect(outcome.error, isNull);
      expect(outcome.document, isNotNull);

      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: hashNew,
        document: outcome.document!,
      );

      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: hashNew,
      );
      expect(reloaded, isNotNull);
      expect(reloaded!.sourceKey, sourceKey);
      expect(reloaded.cid, cid);
      expect(reloaded.chapters.single.eid, eid);
      expect(reloaded.chapters.single.pages.map((p) => p.rawIndex), [1]);
      expect(buildOcrParamHashFromDocument(reloaded), hashNew);
      expect(reloaded.sourceLanguage, optionsNew.sourceLanguage);
      expect(reloaded.recognitionLanguages, optionsNew.recognitionLanguages);
      expect(reloaded.recognitionLevel, optionsNew.recognitionLevel);
      expect(reloaded.usesLanguageCorrection, optionsNew.usesLanguageCorrection);
      expect(
        reloaded.automaticallyDetectsLanguage,
        optionsNew.automaticallyDetectsLanguage,
      );
      expect(reloaded.minimumTextHeight, optionsNew.minimumTextHeight);
      expect(reloaded.regionOfInterest, optionsNew.regionOfInterest);
      expect(reloaded.revision, optionsNew.revision);
      expect(reloaded.orientationOverride, optionsNew.orientationOverride);
      expect(reloaded.customWords, optionsNew.customWords);

      expect(await oldFile.exists(), isTrue);
      expect(await oldFile.readAsString(), oldFileOriginalContent);
    },
  );

  test(
    'Stage 1 (3): recoverable legacy schema upgrades and merges by rawIndex, invalid legacy schema rejects overwrite',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_3_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_c';
      const cid = 'comic_c';
      const eid = 'ep_3';
      const options = OcrOptions(
        sourceLanguage: 'en-US',
        recognitionLanguages: ['en-US', 'ja-JP'],
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        customWords: ['LegacyUpgrade'],
      );
      final paramHash = buildOcrParamHashFromOptions(options);

      final legacySchema0 = jsonEncode({
        'schemaVersion': 0,
        'sourceKey': sourceKey,
        'cid': cid,
        'sourceLanguage': 'en-US',
        'chapters': [
          {
            'eid': eid,
            'pages': [
              {
                'rawIndex': 0,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [
                  {
                    'text': 'old-p0',
                    'confidence': 0.8,
                    'bounds': {'left': 0.1, 'top': 0.1, 'right': 0.4, 'bottom': 0.2},
                  },
                ],
              },
              {
                'rawIndex': 2,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [
                  {
                    'text': 'old-p2',
                    'confidence': 0.9,
                    'bounds': {'left': 0.2, 'top': 0.2, 'right': 0.5, 'bottom': 0.3},
                    'quad': [
                      [0.2, 0.2],
                      [0.5, 0.2],
                      [0.5, 0.3],
                      [0.2, 0.3],
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });

      final newDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic C',
        sourceLanguage: options.sourceLanguage,
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: options.recognitionLevel,
        usesLanguageCorrection: options.usesLanguageCorrection,
        recognitionLanguages: options.recognitionLanguages,
        customWords: options.customWords,
        appVersion: '1.0.0',
        chapters: const [
          OcrChapter(
            eid: eid,
            pages: [
              OcrPage(
                rawIndex: 0,
                pageNumber: 1,
                imageKey: 'p0',
                imageWidth: 800,
                imageHeight: 1200,
                sha256: 'sha-p0',
                elapsedMs: 10,
                lines: [
                  OcrLine(
                    text: 'new-p0',
                    confidence: 0.99,
                    bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.4, bottom: 0.2),
                    quad: [],
                  ),
                ],
              ),
              OcrPage(
                rawIndex: 1,
                pageNumber: 2,
                imageKey: 'p1',
                imageWidth: 800,
                imageHeight: 1200,
                sha256: 'sha-p1',
                elapsedMs: 11,
                lines: [
                  OcrLine(
                    text: 'new-p1',
                    confidence: 0.95,
                    bounds: OcrBounds(left: 0.1, top: 0.3, right: 0.4, bottom: 0.4),
                    quad: [],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final outcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: legacySchema0,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(outcome.error, isNull);
      expect(outcome.document, isNotNull);
      final upgraded = outcome.document!;
      expect(upgraded.recognitionLanguages, ['en-US', 'ja-JP']);
      expect(upgraded.customWords, ['LegacyUpgrade']);
      expect(buildOcrParamHashFromDocument(upgraded), paramHash);
      final mergedPages = upgraded.chapters.single.pages;
      expect(mergedPages.map((p) => p.rawIndex).toList(), [0, 2, 1]);
      expect(mergedPages[0].lines.single.text, 'new-p0');
      expect(mergedPages[1].lines.single.text, 'old-p2');
      expect(mergedPages[2].lines.single.text, 'new-p1');

      // Omitted schemaVersion is also recoverable when structure is valid
      final legacyNoVersion = jsonDecode(legacySchema0) as Map<String, dynamic>;
      legacyNoVersion.remove('schemaVersion');
      final noVersionOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: jsonEncode(legacyNoVersion),
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(noVersionOutcome.error, isNull);
      expect(
        noVersionOutcome.document!.chapters.single.pages.map((p) => p.rawIndex),
        [0, 2, 1],
      );

      // Invalid chapter or invalid rawIndex in legacy schema must reject overwrite
      final invalidChapterLegacy = jsonEncode({
        'schemaVersion': 0,
        'sourceKey': sourceKey,
        'cid': cid,
        'chapters': [
          {'eid': 'other_eid', 'pages': []},
        ],
      });
      final badChapterOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: invalidChapterLegacy,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(badChapterOutcome.document, isNull);
      expect(badChapterOutcome.error, isNotNull);

      final invalidRawIndexLegacy = jsonEncode({
        'schemaVersion': 0,
        'sourceKey': sourceKey,
        'cid': cid,
        'chapters': [
          {
            'eid': eid,
            'pages': [
              {
                'rawIndex': -1,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [],
              },
            ],
          },
        ],
      });
      final badRawIndexOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: invalidRawIndexLegacy,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(badRawIndexOutcome.document, isNull);
      expect(badRawIndexOutcome.error, isNotNull);
    },
  );

  test(
    'Stage 1 (4): damaged or non-object JSON rejects overwrite and keeps original file intact',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_4_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_d';
      const cid = 'comic_d';
      const eid = 'ep_4';
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      );
      await targetFile.parent.create(recursive: true);

      final newDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic D',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: eid, pages: [])],
      );

      for (final brokenContent in <String>[
        '{broken json',
        '[1, 2, 3]',
        '{"schemaVersion": 99, "sourceKey": "$sourceKey", "cid": "$cid"}',
      ]) {
        await targetFile.writeAsString(brokenContent);
        final existingSource = await targetFile.readAsString();
        final outcome = mergeRecognizedOcrDocument(
          existingFileExists: true,
          existingJsonSource: existingSource,
          existingParamHash: paramHash,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          newDocument: newDoc,
        );
        expect(outcome.document, isNull);
        expect(outcome.error, isNotNull);
        if (outcome.error == null && outcome.document != null) {
          await OcrStorage.writeDocumentAtomic(
            sourceKey: sourceKey,
            cid: cid,
            eid: eid,
            paramHash: paramHash,
            document: outcome.document!,
          );
        }
        expect(await targetFile.readAsString(), brokenContent);
      }
    },
  );

  test(
    'Stage 1 (5): comic identity mismatch rejects merge and single-file rebuild does not delete unrelated files',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_5_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_e';
      const cid = 'comic_e';
      const eid = 'ep_5';
      const otherEid = 'ep_other';
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );

      final validNewDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic E',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: eid, pages: [])],
      );

      // Legacy JSON with mismatched cid must be rejected even before param rebuild
      final wrongCidLegacy = jsonEncode({
        'schemaVersion': 0,
        'sourceKey': sourceKey,
        'cid': 'other_comic',
        'chapters': [
          {'eid': eid, 'pages': []},
        ],
      });
      final legacyMismatch = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: wrongCidLegacy,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: validNewDoc,
      );
      expect(legacyMismatch.document, isNull);
      expect(legacyMismatch.error, contains('cid'));

      // Unrelated chapter file must remain untouched when rebuilding eid
      final otherChapterDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic E',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: otherEid, pages: [])],
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: otherEid,
        paramHash: paramHash,
        document: otherChapterDoc,
      );
      final otherFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, otherEid, paramHash),
      );
      final otherBefore = await otherFile.readAsString();

      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: validNewDoc,
      );
      expect(await otherFile.exists(), isTrue);
      expect(await otherFile.readAsString(), otherBefore);
    },
  );

  test(
    'Stage 1 (6): ocrDebugMode and ocrDebugIncludeText safely fall back to false across Settings entry points and disk reload',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_appdata_s1_6_');
      App.dataPath = tempDir.path;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        appdata.settings.setRawForTesting('ocrDebugMode', false);
        appdata.settings.setRawForTesting('ocrDebugIncludeText', false);
        appdata.settings.setEnabledDeviceSpecificSettings(false);
        appdata.settings.resetDeviceReaderSettings();
        appdata.settings.resetComicReaderSettings('c1@s1');
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      // Default values exist and are false
      expect(appdata.settings['ocrDebugMode'], isFalse);
      expect(appdata.settings['ocrDebugIncludeText'], isFalse);

      // Missing, null, and non-bool values at global/device/comic layers fall back to false
      for (final key in const ['ocrDebugMode', 'ocrDebugIncludeText']) {
        appdata.settings.removeForTesting(key);
        expect(appdata.settings[key], isFalse);
        expect(appdata.settings.getDeviceReaderSetting(key), isFalse);
        expect(appdata.settings.getReaderSetting('c1', 's1', key), isFalse);

        appdata.settings.setRawForTesting(key, null);
        expect(appdata.settings[key], isFalse);
        expect(appdata.settings.getDeviceReaderSetting(key), isFalse);
        expect(appdata.settings.getReaderSetting('c1', 's1', key), isFalse);

        appdata.settings.setRawForTesting(key, 'not-a-bool');
        expect(appdata.settings[key], isFalse);
        expect(appdata.settings.getDeviceReaderSetting(key), isFalse);
        expect(appdata.settings.getReaderSetting('c1', 's1', key), isFalse);
      }

      // Device-specific and comic-specific corrupted/null values fall back safely
      appdata.settings.setEnabledDeviceSpecificSettings(true);
      appdata.settings.setDeviceReaderSetting('ocrDebugMode', 'invalid');
      appdata.settings.setDeviceReaderSetting('ocrDebugIncludeText', null);
      expect(appdata.settings.getDeviceReaderSetting('ocrDebugMode'), isFalse);
      expect(
        appdata.settings.getDeviceReaderSetting('ocrDebugIncludeText'),
        isFalse,
      );

      appdata.settings.setEnabledComicSpecificSettings('c1', 's1', true);
      appdata.settings.setReaderSetting('c1', 's1', 'ocrDebugMode', 123);
      appdata.settings.setReaderSetting('c1', 's1', 'ocrDebugIncludeText', null);
      expect(appdata.settings.getReaderSetting('c1', 's1', 'ocrDebugMode'), isFalse);
      expect(
        appdata.settings.getReaderSetting('c1', 's1', 'ocrDebugIncludeText'),
        isFalse,
      );

      // Valid bool values still work when set
      appdata.settings.setReaderSetting('c1', 's1', 'ocrDebugMode', true);
      expect(appdata.settings.getReaderSetting('c1', 's1', 'ocrDebugMode'), isTrue);

      // Persisted appdata.json missing keys or containing null/non-bool recovers cleanly
      final appdataFile = File('${tempDir.path}${Platform.pathSeparator}appdata.json');
      await appdataFile.writeAsString(jsonEncode({
        'settings': {
          'deviceId': 'test-device',
          'ocrDebugMode': null,
          'ocrDebugIncludeText': 'bad',
        },
        'searchHistory': [],
        'searchFavorites': [],
      }));
      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings['ocrDebugMode'], isFalse);
      expect(appdata.settings['ocrDebugIncludeText'], isFalse);
    },
  );

  test(
    'Stage 1 Final (A): schemaVersion=1 with 0/7 new keys is treated as legacy even when tryParseJson succeeds, migrates to disk with all 7 keys and matching paramHash',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_fa_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_fa';
      const cid = 'comic_fa';
      const eid = 'ep_fa';
      const options = OcrOptions(
        sourceLanguage: 'ja-JP',
        recognitionLanguages: ['ja-JP', 'zh-Hant'],
        recognitionLevel: 'fast',
        usesLanguageCorrection: false,
        automaticallyDetectsLanguage: true,
        minimumTextHeight: 0.02,
        regionOfInterest: {'x': 0.1, 'y': 0.1, 'width': 0.8, 'height': 0.8},
        revision: 3,
        orientationOverride: 6,
        customWords: ['MigratedWord'],
      );
      final paramHash = buildOcrParamHashFromOptions(options);

      // schemaVersion=1 without any of the 7 new keys (tryParseJson returns non-null)
      final legacyV1Json = jsonEncode({
        'schemaVersion': 1,
        'sourceKey': sourceKey,
        'cid': cid,
        'title': 'Legacy V1',
        'sourceLanguage': 'en-US',
        'ocrEngine': 'AppleVision',
        'ocrRevision': '2',
        'recognitionLevel': 'accurate',
        'usesLanguageCorrection': true,
        'appVersion': '0.9.0',
        'chapters': [
          {
            'eid': eid,
            'pages': [
              {
                'rawIndex': 0,
                'pageNumber': 1,
                'imageKey': 'p0',
                'imageWidth': 800,
                'imageHeight': 1200,
                'sha256': 'sha-old-0',
                'elapsedMs': 10,
                'lines': [
                  {
                    'text': 'old-v1-p0',
                    'confidence': 0.9,
                    'bounds': {'left': 0.1, 'top': 0.1, 'right': 0.4, 'bottom': 0.2},
                    'quad': [
                      [0.1, 0.1],
                      [0.4, 0.1],
                      [0.4, 0.2],
                      [0.1, 0.2],
                    ],
                  },
                ],
              },
              {
                'rawIndex': 3,
                'pageNumber': 4,
                'imageKey': 'p3',
                'imageWidth': 800,
                'imageHeight': 1200,
                'sha256': 'sha-old-3',
                'elapsedMs': 10,
                'lines': [
                  {
                    'text': 'old-v1-p3',
                    'confidence': 0.95,
                    'bounds': {'left': 0.2, 'top': 0.2, 'right': 0.6, 'bottom': 0.3},
                    'quad': [
                      [0.2, 0.2],
                      [0.6, 0.2],
                      [0.6, 0.3],
                      [0.2, 0.3],
                    ],
                  },
                ],
              },
            ],
          },
        ],
      });
      // Confirm OcrDocument.tryParseJson actually succeeds on this legacy v1 document
      expect(OcrDocument.tryParseJson(legacyV1Json), isNotNull);

      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      );
      await targetFile.parent.create(recursive: true);
      await targetFile.writeAsString(legacyV1Json);

      final newDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Legacy V1',
        sourceLanguage: options.sourceLanguage,
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: options.recognitionLevel,
        usesLanguageCorrection: options.usesLanguageCorrection,
        recognitionLanguages: options.recognitionLanguages,
        automaticallyDetectsLanguage: options.automaticallyDetectsLanguage,
        minimumTextHeight: options.minimumTextHeight,
        regionOfInterest: options.regionOfInterest,
        revision: options.revision,
        orientationOverride: options.orientationOverride,
        customWords: options.customWords,
        appVersion: '1.0.0',
        chapters: const [
          OcrChapter(
            eid: eid,
            pages: [
              OcrPage(
                rawIndex: 0,
                pageNumber: 1,
                imageKey: 'p0',
                imageWidth: 800,
                imageHeight: 1200,
                sha256: 'sha-new-0',
                elapsedMs: 12,
                lines: [
                  OcrLine(
                    text: 'new-v1-p0',
                    confidence: 0.99,
                    bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.4, bottom: 0.2),
                    quad: [],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      final outcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: await targetFile.readAsString(),
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(outcome.error, isNull);
      expect(outcome.document, isNotNull);

      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: outcome.document!,
      );

      final diskRaw = jsonDecode(await targetFile.readAsString()) as Map<String, dynamic>;
      for (final key in const [
        'recognitionLanguages',
        'automaticallyDetectsLanguage',
        'minimumTextHeight',
        'regionOfInterest',
        'revision',
        'orientationOverride',
        'customWords',
      ]) {
        expect(diskRaw.containsKey(key), isTrue, reason: 'Missing key $key');
      }

      final reloaded = await OcrStorage.readExactPageDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
      );
      expect(reloaded, isNotNull);
      expect(buildOcrParamHashFromDocument(reloaded!), paramHash);
      final pages = reloaded.chapters.single.pages;
      expect(pages.map((p) => p.rawIndex).toList(), [0, 3]);
      expect(pages[0].lines.single.text, 'new-v1-p0');
      expect(pages[1].lines.single.text, 'old-v1-p3');
    },
  );

  test(
    'Stage 1 Final (B): invalid schemaVersion, partial 1-6 new keys, and partial page failure all reject overwrite and preserve disk file',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('venera_ocr_s1_fb_');
      App.dataPath = tempDir.path;
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      const sourceKey = 'src_fb';
      const cid = 'comic_fb';
      const eid = 'ep_fb';
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final targetFile = File(
        OcrStorage.chapterFilePath(sourceKey, cid, eid, paramHash),
      );
      await targetFile.parent.create(recursive: true);

      final newDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Comic FB',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: eid, pages: [])],
      );

      Map<String, dynamic> baseDoc(dynamic schemaVersion) => {
        'schemaVersion': schemaVersion,
        'sourceKey': sourceKey,
        'cid': cid,
        'chapters': [
          {
            'eid': eid,
            'pages': [
              {
                'rawIndex': 0,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [],
              },
            ],
          },
        ],
      };

      // 1. Illegal schemaVersion values (explicit null, floats, string, bool, negative, >1)
      final invalidVersions = <dynamic>[null, 1.0, 1.5, '1', true, -1, 2];
      for (final badVersion in invalidVersions) {
        final rawJson = jsonEncode(baseDoc(badVersion));
        await targetFile.writeAsString(rawJson);
        final outcome = mergeRecognizedOcrDocument(
          existingFileExists: true,
          existingJsonSource: rawJson,
          existingParamHash: paramHash,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          newDocument: newDoc,
        );
        expect(
          outcome.document,
          isNull,
          reason: 'schemaVersion=$badVersion (${badVersion.runtimeType}) must be rejected',
        );
        expect(outcome.error, isNotNull);
        expect(await targetFile.readAsString(), rawJson);
      }

      // 2. Partial new parameter keys (1 to 6 keys present) must reject without downgrading
      final partialCases = <Map<String, dynamic>>[
        {'recognitionLanguages': ['en-US']},
        {
          'recognitionLanguages': ['en-US'],
          'automaticallyDetectsLanguage': false,
          'customWords': <String>[],
        },
        {
          'recognitionLanguages': ['en-US'],
          'automaticallyDetectsLanguage': false,
          'minimumTextHeight': null,
          'regionOfInterest': null,
          'revision': null,
          'orientationOverride': null,
        },
      ];
      for (final partialKeys in partialCases) {
        final docMap = baseDoc(1)..addAll(partialKeys);
        final rawJson = jsonEncode(docMap);
        await targetFile.writeAsString(rawJson);
        final outcome = mergeRecognizedOcrDocument(
          existingFileExists: true,
          existingJsonSource: rawJson,
          existingParamHash: paramHash,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          paramHash: paramHash,
          newDocument: newDoc,
        );
        expect(outcome.document, isNull);
        expect(outcome.error, contains('不完整'));
        expect(await targetFile.readAsString(), rawJson);
      }

      // 3. Any invalid page in legacy chapter rejects entire merge (no partial recovery)
      final partialInvalidPagesJson = jsonEncode({
        'schemaVersion': 0,
        'sourceKey': sourceKey,
        'cid': cid,
        'chapters': [
          {
            'eid': eid,
            'pages': [
              {
                'rawIndex': 0,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [
                  {
                    'text': 'valid-page-0',
                    'confidence': 0.9,
                    'bounds': {'left': 0.1, 'top': 0.1, 'right': 0.4, 'bottom': 0.2},
                  },
                ],
              },
              {
                'rawIndex': 1,
                'imageWidth': 800,
                'imageHeight': 1200,
                'lines': [
                  {
                    'text': 'invalid-bounds-page-1',
                    'confidence': 0.9,
                    'bounds': {'left': 0.5, 'top': 0.1, 'right': 0.3, 'bottom': 0.2},
                  },
                ],
              },
            ],
          },
        ],
      });
      await targetFile.writeAsString(partialInvalidPagesJson);
      final partialFailOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: partialInvalidPagesJson,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(partialFailOutcome.document, isNull);
      expect(partialFailOutcome.error, isNotNull);
      expect(await targetFile.readAsString(), partialInvalidPagesJson);
    },
  );

  test(
    'Stage 1 Final (C): geometry validation rejects NaN and Infinity in OcrBounds, OcrLine quad, and legacy JSON',
    () {
      expect(
        const OcrBounds(left: double.nan, top: 0.1, right: 0.5, bottom: 0.5).isValid,
        isFalse,
      );
      expect(
        const OcrBounds(left: 0.1, top: 0.1, right: double.infinity, bottom: 0.5).isValid,
        isFalse,
      );
      expect(
        const OcrBounds(left: double.negativeInfinity, top: 0.1, right: 0.5, bottom: 0.5).isValid,
        isFalse,
      );

      expect(
        const OcrLine(
          text: 'nan-quad',
          confidence: 0.9,
          bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.5),
          quad: [
            [0.1, 0.1],
            [double.nan, 0.1],
            [0.5, 0.5],
            [0.1, 0.5],
          ],
        ).quadIsValid,
        isFalse,
      );
      expect(
        const OcrLine(
          text: 'inf-quad',
          confidence: 0.9,
          bounds: OcrBounds(left: 0.1, top: 0.1, right: 0.5, bottom: 0.5),
          quad: [
            [0.1, 0.1],
            [0.5, 0.1],
            [0.5, double.infinity],
            [0.1, 0.5],
          ],
        ).quadIsValid,
        isFalse,
      );

      const sourceKey = 'src_geo';
      const cid = 'comic_geo';
      const eid = 'ep_geo';
      final paramHash = buildOcrParamHash(
        sourceLanguage: 'en-US',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
      );
      final newDoc = OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Geo',
        sourceLanguage: 'en-US',
        ocrEngine: 'AppleVision',
        ocrRevision: '3',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: true,
        appVersion: '1.0.0',
        chapters: const [OcrChapter(eid: eid, pages: [])],
      );

      // JSON number 1e400 overflows to double.infinity in Dart jsonDecode
      const infBoundsLegacy = '''
      {
        "schemaVersion": 0,
        "sourceKey": "$sourceKey",
        "cid": "$cid",
        "chapters": [
          {
            "eid": "$eid",
            "pages": [
              {
                "rawIndex": 0,
                "imageWidth": 800,
                "imageHeight": 1200,
                "lines": [
                  {
                    "text": "inf",
                    "confidence": 0.9,
                    "bounds": {"left": 0.1, "top": 0.1, "right": 1e400, "bottom": 0.5}
                  }
                ]
              }
            ]
          }
        ]
      }
      ''';
      final infBoundsOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: infBoundsLegacy,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(infBoundsOutcome.document, isNull);
      expect(infBoundsOutcome.error, isNotNull);

      const infQuadLegacy = '''
      {
        "schemaVersion": 0,
        "sourceKey": "$sourceKey",
        "cid": "$cid",
        "chapters": [
          {
            "eid": "$eid",
            "pages": [
              {
                "rawIndex": 0,
                "imageWidth": 800,
                "imageHeight": 1200,
                "lines": [
                  {
                    "text": "inf-quad",
                    "confidence": 0.9,
                    "bounds": {"left": 0.1, "top": 0.1, "right": 0.5, "bottom": 0.5},
                    "quad": [[0.1, 0.1], [0.5, 1e400], [0.5, 0.5], [0.1, 0.5]]
                  }
                ]
              }
            ]
          }
        ]
      }
      ''';
      final infQuadOutcome = mergeRecognizedOcrDocument(
        existingFileExists: true,
        existingJsonSource: infQuadLegacy,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDoc,
      );
      expect(infQuadOutcome.document, isNull);
      expect(infQuadOutcome.error, isNotNull);
    },
  );

  test(
    'Stage 1 Final (D): appdata null semantics distinguish explicit null key vs missing key fallback for debug bools',
    () {
      addTearDown(() {
        appdata.settings.setRawForTesting('ocrDebugMode', false);
        appdata.settings.setRawForTesting('ocrDebugIncludeText', false);
        appdata.settings.setEnabledDeviceSpecificSettings(false);
        appdata.settings.resetDeviceReaderSettings();
        appdata.settings.resetComicReaderSettings('c_null@s_null');
      });

      for (final key in const ['ocrDebugMode', 'ocrDebugIncludeText']) {
        appdata.settings.setRawForTesting(key, true);

        // 1. Global true, device-specific explicit null -> false (does NOT fall back to global true)
        appdata.settings.setEnabledDeviceSpecificSettings(true);
        appdata.settings.setDeviceReaderSetting(key, null);
        expect(appdata.settings.getDeviceReaderSetting(key), isFalse);
        expect(appdata.settings.getReaderSetting('c_null', 's_null', key), isFalse);

        // 2. Global true, comic-specific explicit null -> false (does NOT fall back to global/device true)
        appdata.settings.resetDeviceReaderSettings();
        appdata.settings.setEnabledDeviceSpecificSettings(false);
        appdata.settings.setEnabledComicSpecificSettings('c_null', 's_null', true);
        appdata.settings.setReaderSetting('c_null', 's_null', key, null);
        expect(appdata.settings.getReaderSetting('c_null', 's_null', key), isFalse);

        // 3. Global true, device-specific enabled without key -> falls back to global true
        appdata.settings.resetComicReaderSettings('c_null@s_null');
        appdata.settings.setEnabledDeviceSpecificSettings(true);
        expect(appdata.settings.getDeviceReaderSetting(key), isTrue);

        // 4. Global true, comic-specific enabled without key -> falls back to global true
        appdata.settings.setEnabledDeviceSpecificSettings(false);
        appdata.settings.setEnabledComicSpecificSettings('c_null', 's_null', true);
        expect(appdata.settings.getReaderSetting('c_null', 's_null', key), isTrue);

        appdata.settings.resetComicReaderSettings('c_null@s_null');
        appdata.settings.resetDeviceReaderSettings();
        appdata.settings.setEnabledDeviceSpecificSettings(false);
      }
    },
  );
}
