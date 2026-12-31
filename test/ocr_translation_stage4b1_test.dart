import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_scheduler.dart';
import 'package:venera/foundation/ocr/translation_storage.dart';

OcrPage _makeOcrPage(int rawIndex, List<String> texts) {
  final lines = <OcrLine>[];
  for (var i = 0; i < texts.length; i++) {
    lines.add(
      OcrLine(
        text: texts[i],
        bounds: OcrBounds(
          left: 0.1,
          top: 0.1 + i * 0.15,
          right: 0.5,
          bottom: 0.2 + i * 0.15,
        ),
        quad: const [
          [0.1, 0.1],
          [0.5, 0.1],
          [0.5, 0.2],
          [0.1, 0.2],
        ],
        confidence: 0.98,
      ),
    );
  }
  return OcrPage(
    rawIndex: rawIndex,
    pageNumber: rawIndex + 1,
    imageKey: 'img_$rawIndex',
    imageWidth: 800,
    imageHeight: 1200,
    sha256: 'sha_$rawIndex',
    elapsedMs: 12,
    lines: lines,
  );
}

TranslationDocument _makeDoc({
  required String sourceKey,
  required String cid,
  required String eid,
  required String ocrParamHash,
  required List<TranslationPage> pages,
}) {
  return TranslationDocument(
    schemaVersion: 1,
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    ocrParamHash: ocrParamHash,
    pages: pages,
  );
}

void main() {
  late Directory tempRoot;
  var caseIndex = 0;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp(
      'venera_translation_stage4b1_',
    );
    App.dataPath = tempRoot.path;
    caseIndex++;
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  ({String sourceKey, String cid, String eid, String paramHash}) nextIds([
    String suffix = '',
  ]) {
    return (
      sourceKey: 'src_$caseIndex$suffix',
      cid: 'cid_$caseIndex$suffix',
      eid: 'ep_$caseIndex$suffix',
      paramHash: 'hash_${caseIndex}_v1$suffix',
    );
  }

  group('TranslationStorage concurrency & atomic safety', () {
    test('1. Concurrent writes to the same document are serialized without temp file races or JSON corruption', () async {
      final ids = nextIds();
      final page0 = _makeOcrPage(0, ['A', 'B', 'C']);
      final base = buildTranslationRegionsFromOcrPage(ids.eid, page0);

      var activeWrites = 0;
      var maxConcurrentWrites = 0;

      final futures = <Future<void>>[];
      for (var i = 0; i < 8; i++) {
        final doc = _makeDoc(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                TranslationRegion(
                  regionId: base[0].regionId,
                  rawIndex: 0,
                  sourceLineIndices: base[0].sourceLineIndices,
                  originalText: base[0].originalText,
                  bounds: base[0].bounds,
                  quad: base[0].quad,
                  status: 'translated',
                  translatedText: 'Write_$i',
                ),
              ],
            ),
          ],
        );

        futures.add(
          TranslationStorage.writeDocumentAtomic(
            sourceKey: ids.sourceKey,
            cid: ids.cid,
            eid: ids.eid,
            ocrParamHash: ids.paramHash,
            document: doc,
            debugWriteTempFile: (temp, content) async {
              activeWrites++;
              if (activeWrites > maxConcurrentWrites) {
                maxConcurrentWrites = activeWrites;
              }
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await temp.writeAsString(content, flush: true);
              activeWrites--;
            },
          ),
        );
      }

      await Future.wait(futures);

      expect(maxConcurrentWrites, 1);
      expect(TranslationStorage.activeLockCountForTesting, 0);

      final file = File(
        TranslationStorage.chapterFilePath(
          ids.sourceKey,
          ids.cid,
          ids.eid,
          ids.paramHash,
        ),
      );
      expect(await file.exists(), isTrue);
      final raw = await file.readAsString();
      expect(jsonDecode(raw), isA<Map<String, dynamic>>());
      final parsed = TranslationDocument.tryParseJson(raw);
      expect(parsed, isNotNull);
      expect(parsed!.pages.single.regions.single.translatedText, startsWith('Write_'));

      // No leftover .tmp or .bak files.
      final leftovers = file.parent
          .listSync()
          .where((e) => e.path.endsWith('.tmp') || e.path.endsWith('.bak'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('2. Different documents do not block each other under TranslationDocumentLockRegistry', () async {
      final docA = nextIds('_A');
      final docB = nextIds('_B');
      final page = _makeOcrPage(0, ['Hello']);
      final baseA = buildTranslationRegionsFromOcrPage(docA.eid, page);
      final baseB = buildTranslationRegionsFromOcrPage(docB.eid, page);

      final docALockEntered = Completer<void>();
      final releaseDocALock = Completer<void>();

      final writeAFuture = TranslationStorage.writeDocumentAtomic(
        sourceKey: docA.sourceKey,
        cid: docA.cid,
        eid: docA.eid,
        ocrParamHash: docA.paramHash,
        document: _makeDoc(
          sourceKey: docA.sourceKey,
          cid: docA.cid,
          eid: docA.eid,
          ocrParamHash: docA.paramHash,
          pages: [TranslationPage(rawIndex: 0, regions: baseA)],
        ),
        debugWriteTempFile: (temp, content) async {
          docALockEntered.complete();
          await releaseDocALock.future;
          await temp.writeAsString(content, flush: true);
        },
      );

      await docALockEntered.future;

      var docBCompletedBeforeDocA = false;
      await TranslationStorage.writeDocumentAtomic(
        sourceKey: docB.sourceKey,
        cid: docB.cid,
        eid: docB.eid,
        ocrParamHash: docB.paramHash,
        document: _makeDoc(
          sourceKey: docB.sourceKey,
          cid: docB.cid,
          eid: docB.eid,
          ocrParamHash: docB.paramHash,
          pages: [TranslationPage(rawIndex: 0, regions: baseB)],
        ),
      );
      final readB = await TranslationStorage.readDocument(
        sourceKey: docB.sourceKey,
        cid: docB.cid,
        eid: docB.eid,
        ocrParamHash: docB.paramHash,
      );
      docBCompletedBeforeDocA = !releaseDocALock.isCompleted && readB != null;

      releaseDocALock.complete();
      await writeAFuture;

      expect(docBCompletedBeforeDocA, isTrue);
      expect(TranslationStorage.activeLockCountForTesting, 0);
    });

    test('3. Non-reentrant TranslationDocumentLockRegistry throws StateError and cleans up lock entry', () async {
      final registry = TranslationDocumentLockRegistry();
      final key = translationDocumentKey('s', 'c', 'e', 'h');

      await expectLater(
        () => registry.runWithLock(key, () async {
          return registry.runWithLock(key, () async => 42);
        }),
        throwsA(isA<StateError>()),
      );
      expect(registry.activeLockCount, 0);
    });

    test('4. Atomic write temp failure and rename failure preserve existing valid document and report cleanup errors', () async {
      final ids = nextIds();
      final page = _makeOcrPage(0, ['Original']);
      final base = buildTranslationRegionsFromOcrPage(ids.eid, page);

      TranslationDocument buildDoc(String text) => _makeDoc(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        pages: [
          TranslationPage(
            rawIndex: 0,
            regions: [
              TranslationRegion(
                regionId: base[0].regionId,
                rawIndex: 0,
                sourceLineIndices: base[0].sourceLineIndices,
                originalText: base[0].originalText,
                bounds: base[0].bounds,
                quad: base[0].quad,
                status: 'translated',
                translatedText: text,
              ),
            ],
          ),
        ],
      );

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        document: buildDoc('ValidOriginal'),
      );

      // 4a. Temp write fails -> original file untouched, temp cleaned up.
      await expectLater(
        () => TranslationStorage.writeDocumentAtomic(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          document: buildDoc('ShouldFailWrite'),
          debugWriteTempFile: (temp, content) async {
            await temp.writeAsString('partial_corrupt');
            throw const FileSystemException('Simulated write failure');
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      var diskDoc = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(diskDoc!.pages.single.regions.single.translatedText, 'ValidOriginal');

      // 4b. Temp write fails AND temp cleanup fails -> reports both without masking original error.
      await expectLater(
        () => TranslationStorage.writeDocumentAtomic(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          document: buildDoc('ShouldFailWriteAndCleanup'),
          debugWriteTempFile: (temp, content) async {
            await temp.writeAsString('partial_corrupt');
            throw const FileSystemException('OriginalWriteBoom');
          },
          debugDeleteFile: (file) async {
            throw const FileSystemException('CleanupBoom');
          },
        ),
        throwsA(
          isA<TranslationStorageWriteException>()
              .having((e) => e.cause.toString(), 'cause', contains('OriginalWriteBoom'))
              .having(
                (e) => e.cleanupError.toString(),
                'cleanupError',
                contains('CleanupBoom'),
              ),
        ),
      );
      // Clean leftover temp manually before next sub-case.
      final targetFile = File(
        TranslationStorage.chapterFilePath(
          ids.sourceKey,
          ids.cid,
          ids.eid,
          ids.paramHash,
        ),
      );
      for (final f in targetFile.parent.listSync().whereType<File>()) {
        if (f.path.endsWith('.tmp')) await f.delete();
      }

      // 4c. Rename fails on .tmp -> target -> backup recovery restores ValidOriginal intact, temp deleted.
      await expectLater(
        () => TranslationStorage.writeDocumentAtomic(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          document: buildDoc('ShouldFailRename'),
          debugRenameFile: (source, newPath) async {
            if (source.path.endsWith('.tmp')) {
              throw const FileSystemException('RenameTmpBoom');
            }
            await source.rename(newPath);
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      diskDoc = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(diskDoc!.pages.single.regions.single.translatedText, 'ValidOriginal');
      final leftovers = targetFile.parent
          .listSync()
          .where((e) => e.path.endsWith('.tmp') || e.path.endsWith('.bak'))
          .toList();
      expect(leftovers, isEmpty);

      // 4d. Rename fails AND temp cleanup fails -> original file preserved, both errors reported.
      await expectLater(
        () => TranslationStorage.writeDocumentAtomic(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          document: buildDoc('ShouldFailRenameAndCleanup'),
          debugRenameFile: (source, newPath) async {
            if (source.path.endsWith('.tmp')) {
              throw const FileSystemException('RenameTmpBoom2');
            }
            await source.rename(newPath);
          },
          debugDeleteFile: (file) async {
            throw const FileSystemException('TempDeleteBoom2');
          },
        ),
        throwsA(
          isA<TranslationStorageWriteException>()
              .having((e) => e.cause.toString(), 'cause', contains('RenameTmpBoom2'))
              .having(
                (e) => e.cleanupError.toString(),
                'cleanupError',
                contains('TempDeleteBoom2'),
              ),
        ),
      );
      diskDoc = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(diskDoc!.pages.single.regions.single.translatedText, 'ValidOriginal');
    });

    test('5. clearDocument bumps epoch and rejects stale commitPageTranslations', () async {
      final ids = nextIds();
      final page = _makeOcrPage(0, ['Line0']);
      final base = buildTranslationRegionsFromOcrPage(ids.eid, page);

      final initialSnapshot = await TranslationStorage.readDocumentWithEpoch(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      final ticket = await TranslationStorage.beginTranslationBatch(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        regionIds: [base[0].regionId],
        expectedEpoch: initialSnapshot.epoch,
      );
      expect(ticket.isValid, isTrue);

      await TranslationStorage.clearDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(
        TranslationStorage.documentEpochFor(
          ids.sourceKey,
          ids.cid,
          ids.eid,
          ids.paramHash,
        ),
        greaterThan(initialSnapshot.epoch),
      );

      final commitResult = await TranslationStorage.commitPageTranslations(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        baselinePageRegions: base,
        translationsByRegionId: {base[0].regionId: 'ZombieTranslation'},
        requestedRegionIds: {base[0].regionId},
        expectedEpoch: ticket.epoch,
        regionRequestSeqs: ticket.regionRequestSeqs,
      );

      expect(commitResult.committed, isFalse);
      expect(commitResult.epochInvalidated, isTrue);
      expect(
        await TranslationStorage.readDocument(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
        ),
        isNull,
      );
    });

    test('6. updateRegionUserEdit updates only target region, preserves machine translation and other pages', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['L0', 'L1']);
      final p1 = _makeOcrPage(1, ['P1_L0']);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);
      final b1 = buildTranslationRegionsFromOcrPage(ids.eid, p1);

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        document: _makeDoc(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                TranslationRegion(
                  regionId: b0[0].regionId,
                  rawIndex: 0,
                  sourceLineIndices: b0[0].sourceLineIndices,
                  originalText: b0[0].originalText,
                  bounds: b0[0].bounds,
                  quad: b0[0].quad,
                  status: 'translated',
                  translatedText: 'MT_0',
                ),
                TranslationRegion(
                  regionId: b0[1].regionId,
                  rawIndex: 0,
                  sourceLineIndices: b0[1].sourceLineIndices,
                  originalText: b0[1].originalText,
                  bounds: b0[1].bounds,
                  quad: b0[1].quad,
                  status: 'translated',
                  translatedText: 'MT_1',
                ),
              ],
            ),
            TranslationPage(
              rawIndex: 1,
              regions: [
                TranslationRegion(
                  regionId: b1[0].regionId,
                  rawIndex: 1,
                  sourceLineIndices: b1[0].sourceLineIndices,
                  originalText: b1[0].originalText,
                  bounds: b1[0].bounds,
                  quad: b1[0].quad,
                  status: 'translated',
                  translatedText: 'MT_P1',
                ),
              ],
            ),
          ],
        ),
      );

      final updated = await TranslationStorage.updateRegionUserEdit(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        regionId: b0[0].regionId,
        userEditedText: 'User_Override_0',
      );

      expect(updated, isNotNull);
      expect(updated!.schemaVersion, 1);
      final r0 = updated.pages[0].regions[0];
      final r1 = updated.pages[0].regions[1];
      final p1r0 = updated.pages[1].regions[0];
      expect(r0.userEditedText, 'User_Override_0');
      expect(r0.translatedText, 'MT_0');
      expect(r0.displayText, 'User_Override_0');
      expect(r0.status, 'edited');
      expect(r1.translatedText, 'MT_1');
      expect(r1.userEditedText, isNull);
      expect(p1r0.translatedText, 'MT_P1');
    });
  });

  group('TranslationBatchScheduler + TranslationStorage concurrency protection', () {
    test('7. User edit during in-flight LLM request is preserved while unedited sibling regions save normally', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['R0_Text', 'R1_Text']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);

      final requestStarted = Completer<void>();
      final releaseRequest = Completer<void>();

      final engine = PassthroughMockTranslationEngine(
        handler: (request, attempt) async {
          requestStarted.complete();
          await releaseRequest.future;
          return request.regions
              .map((r) => MapEntry<String, String?>(r.regionId, 'LLM:${r.originalText}'))
              .toList();
        },
      );

      final scheduler = TranslationBatchScheduler();
      final runFuture = scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );

      await requestStarted.future;

      // While engine.translateBatch is blocked (lock is NOT held!), user edits R0.
      await TranslationStorage.updateRegionUserEdit(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        regionId: b0[0].regionId,
        userEditedText: 'Manual_During_Flight',
        fallbackRegion: b0[0],
      );

      releaseRequest.complete();
      final summary = await runFuture;

      expect(summary.invalidated, isFalse);
      expect(summary.persistedPages, 1);
      expect(summary.translatedRegions, 1);

      final stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(stored, isNotNull);
      final regions = stored!.pages.single.regions;
      expect(regions[0].userEditedText, 'Manual_During_Flight');
      expect(regions[0].translatedText, isNull);
      expect(regions[0].displayText, 'Manual_During_Flight');
      expect(regions[0].status, 'edited');
      expect(regions[1].translatedText, 'LLM:R1_Text');
      expect(regions[1].status, 'translated');
    });

    test('8. Next page previousPageContext sees user edit made during previous page request and skips edited next-page region', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['P0_Line']);
      final p1 = _makeOcrPage(1, ['P1_Edited', 'P1_TranslateMe']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0, p1]);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);
      final b1 = buildTranslationRegionsFromOcrPage(ids.eid, p1);

      final p0Started = Completer<void>();
      final releaseP0 = Completer<void>();

      final engine = PassthroughMockTranslationEngine(
        handler: (request, attempt) async {
          if (request.rawIndex == 0) {
            p0Started.complete();
            await releaseP0.future;
          }
          return request.regions
              .map((r) => MapEntry<String, String?>(r.regionId, 'LLM:${r.originalText}'))
              .toList();
        },
      );

      final scheduler = TranslationBatchScheduler();
      final runFuture = scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );

      await p0Started.future;

      // User edits both P0_Line and P1_Edited while P0 LLM call is in flight.
      await TranslationStorage.updateRegionUserEdit(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        regionId: b0[0].regionId,
        userEditedText: 'User_P0_Edit',
        fallbackRegion: b0[0],
      );
      await TranslationStorage.updateRegionUserEdit(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 1,
        regionId: b1[0].regionId,
        userEditedText: 'User_P1_Edit',
        fallbackRegion: b1[0],
      );

      releaseP0.complete();
      await runFuture;

      expect(engine.recordedRequests, hasLength(2));
      final p1Request = engine.recordedRequests[1];
      expect(p1Request.previousPageContext.single.translatedText, 'User_P0_Edit');
      // P1_Edited must be skipped; only P1_TranslateMe should be requested.
      expect(p1Request.regions.map((r) => r.regionId).toList(), [b1[1].regionId]);

      final stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      final storedP1 = stored!.pages.firstWhere((p) => p.rawIndex == 1);
      expect(storedP1.regions[0].userEditedText, 'User_P1_Edit');
      expect(storedP1.regions[1].translatedText, 'LLM:P1_TranslateMe');
    });

    test('9. Concurrent schedulers on different pages merge without overwriting each other', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['Page0']);
      final p1 = _makeOcrPage(1, ['Page1']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0, p1]);

      final p0Started = Completer<void>();
      final p1Finished = Completer<void>();

      final engineA = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          p0Started.complete();
          await p1Finished.future;
          return [MapEntry(req.regions.single.regionId, 'A:Page0')];
        },
      );
      final engineB = PassthroughMockTranslationEngine(
        handler: (req, _) async => [
          MapEntry(req.regions.single.regionId, 'B:Page1'),
        ],
      );

      final schedulerA = TranslationBatchScheduler();
      final schedulerB = TranslationBatchScheduler();

      final runA = schedulerA.run(
        engine: engineA,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        scope: TranslationScope.currentPage,
        targetRawIndex: 0,
      );

      await p0Started.future;

      await schedulerB.run(
        engine: engineB,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        scope: TranslationScope.currentPage,
        targetRawIndex: 1,
      );
      p1Finished.complete();
      await runA;

      final stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(stored, isNotNull);
      final page0 = stored!.pages.firstWhere((p) => p.rawIndex == 0);
      final page1 = stored.pages.firstWhere((p) => p.rawIndex == 1);
      expect(page0.regions.single.translatedText, 'A:Page0');
      expect(page1.regions.single.translatedText, 'B:Page1');
    });

    test('10. Clearing document during in-flight LLM request prevents disk resurrection and stops remaining pages', () async {
      final ids = nextIds();
      final chapter = OcrChapter(
        eid: ids.eid,
        pages: [
          _makeOcrPage(0, ['P0']),
          _makeOcrPage(1, ['P1']),
        ],
      );

      final p0Started = Completer<void>();
      final releaseP0 = Completer<void>();
      var persistedCallbacks = 0;

      final engine = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          if (req.rawIndex == 0) {
            p0Started.complete();
            await releaseP0.future;
          }
          return [MapEntry(req.regions.single.regionId, 'Stale:${req.rawIndex}')];
        },
      );

      final scheduler = TranslationBatchScheduler();
      final runFuture = scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        onDocumentPersisted: (_) => persistedCallbacks++,
      );

      await p0Started.future;
      await TranslationStorage.clearDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      releaseP0.complete();

      final summary = await runFuture;
      expect(summary.invalidated, isTrue);
      expect(summary.persistedPages, 0);
      expect(persistedCallbacks, 0);
      expect(engine.recordedRequests, hasLength(1));
      expect(
        await TranslationStorage.readDocument(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
        ),
        isNull,
      );
    });

    test('11. Same region: newer request finishes first, older request finishes later -> older cannot overwrite newer', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['Line0']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);

      final oldStarted = Completer<void>();
      final newCommitted = Completer<void>();

      final oldEngine = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          oldStarted.complete();
          await newCommitted.future;
          return [MapEntry(req.regions.single.regionId, 'OldTranslation')];
        },
      );
      final newEngine = PassthroughMockTranslationEngine(
        handler: (req, _) async => [
          MapEntry(req.regions.single.regionId, 'NewTranslation'),
        ],
      );

      final oldFuture = TranslationBatchScheduler().run(
        engine: oldEngine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.retranslateMachine,
      );

      await oldStarted.future;

      await TranslationBatchScheduler().run(
        engine: newEngine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.retranslateMachine,
      );
      newCommitted.complete();
      final oldSummary = await oldFuture;

      expect(oldSummary.persistedPages, 0);
      expect(oldSummary.translatedRegions, 0);

      final stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(stored!.pages.single.regions.single.translatedText, 'NewTranslation');
    });

    test('12. Same region: older request finishes first while newer request is still in-flight -> older is rejected by ticket', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['Line0', 'Line1']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);

      final oldStarted = Completer<void>();
      final newStarted = Completer<void>();
      final releaseOld = Completer<void>();
      final releaseNew = Completer<void>();

      // Seed existing translations so both can use retranslateMachine, or test direct overlap.
      final oldEngine = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          oldStarted.complete();
          await releaseOld.future;
          return req.regions
              .map((r) => MapEntry<String, String?>(r.regionId, 'Old:${r.originalText}'))
              .toList();
        },
      );

      final oldFuture = TranslationBatchScheduler().run(
        engine: oldEngine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      await oldStarted.future;

      // Start a newer ticketed request ONLY for b0[0] before oldFuture finishes.
      final newerTicket = await TranslationStorage.beginTranslationBatch(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        regionIds: [b0[0].regionId],
      );
      newStarted.complete();

      // Release older request FIRST while newer request is still in flight.
      releaseOld.complete();
      await oldFuture;

      // b0[0] must NOT have been written with Old:Line0, while b0[1] (not superseded) WAS written.
      var stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(stored!.pages.single.regions[0].translatedText, isNull);
      expect(stored.pages.single.regions[1].translatedText, 'Old:Line1');

      // Now newer request finishes and commits b0[0].
      releaseNew.complete();
      await newStarted.future;
      final newCommit = await TranslationStorage.commitPageTranslations(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        baselinePageRegions: b0,
        translationsByRegionId: {b0[0].regionId: 'New:Line0'},
        requestedRegionIds: {b0[0].regionId},
        expectedEpoch: newerTicket.epoch,
        regionRequestSeqs: newerTicket.regionRequestSeqs,
      );
      expect(newCommit.committed, isTrue);

      stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(stored!.pages.single.regions[0].translatedText, 'New:Line0');
      expect(stored.pages.single.regions[1].translatedText, 'Old:Line1');
    });

    test('13. Manual document import (writeDocumentAtomic) during in-flight request invalidates old task', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['Line0']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);

      final started = Completer<void>();
      final release = Completer<void>();

      final engine = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          started.complete();
          await release.future;
          return [MapEntry(req.regions.single.regionId, 'StaleBatchOutput')];
        },
      );

      final runFuture = TranslationBatchScheduler().run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
      );
      await started.future;

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        document: _makeDoc(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                TranslationRegion(
                  regionId: b0[0].regionId,
                  rawIndex: 0,
                  sourceLineIndices: b0[0].sourceLineIndices,
                  originalText: b0[0].originalText,
                  bounds: b0[0].bounds,
                  quad: b0[0].quad,
                  status: 'translated',
                  translatedText: 'ImportedManualJson',
                ),
              ],
            ),
          ],
        ),
      );

      release.complete();
      final summary = await runFuture;

      expect(summary.invalidated, isTrue);
      expect(summary.persistedPages, 0);
      final stored = await TranslationStorage.readDocument(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
      );
      expect(
        stored!.pages.single.regions.single.translatedText,
        'ImportedManualJson',
      );
    });

    test('14. Cancelled task never persists results returned after cancelToken.cancel()', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['Line0']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);

      final cancelToken = TranslationCancelToken();
      final started = Completer<void>();
      final release = Completer<void>();

      final engine = PassthroughMockTranslationEngine(
        handler: (req, _) async {
          started.complete();
          await release.future;
          return [MapEntry(req.regions.single.regionId, 'CancelledResult')];
        },
      );

      final runFuture = TranslationBatchScheduler().run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        cancelToken: cancelToken,
      );

      await started.future;
      cancelToken.cancel();
      release.complete();

      final summary = await runFuture;
      expect(summary.cancelled, isTrue);
      expect(summary.persistedPages, 0);
      expect(
        await TranslationStorage.readDocument(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
        ),
        isNull,
      );
    });

    test('15. Existing machine translations & user edits skip correctly, and clearing edit restores MT display', () async {
      final ids = nextIds();
      final p0 = _makeOcrPage(0, ['DoneMT', 'Edited', 'Pending']);
      final chapter = OcrChapter(eid: ids.eid, pages: [p0]);
      final b0 = buildTranslationRegionsFromOcrPage(ids.eid, p0);

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        document: _makeDoc(
          sourceKey: ids.sourceKey,
          cid: ids.cid,
          eid: ids.eid,
          ocrParamHash: ids.paramHash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                TranslationRegion(
                  regionId: b0[0].regionId,
                  rawIndex: 0,
                  sourceLineIndices: b0[0].sourceLineIndices,
                  originalText: b0[0].originalText,
                  bounds: b0[0].bounds,
                  quad: b0[0].quad,
                  status: 'translated',
                  translatedText: 'ExistingMT0',
                ),
                TranslationRegion(
                  regionId: b0[1].regionId,
                  rawIndex: 0,
                  sourceLineIndices: b0[1].sourceLineIndices,
                  originalText: b0[1].originalText,
                  bounds: b0[1].bounds,
                  quad: b0[1].quad,
                  status: 'edited',
                  translatedText: 'ExistingMT1',
                  userEditedText: 'UserEdit1',
                ),
                b0[2],
              ],
            ),
          ],
        ),
      );

      final engine = PassthroughMockTranslationEngine(prefix: 'New:');
      await TranslationBatchScheduler().run(
        engine: engine,
        chapter: chapter,
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        ocrParamHash: ids.paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.untranslatedOnly,
      );

      expect(engine.recordedRequests.single.regions.map((r) => r.regionId).toList(), [
        b0[2].regionId,
      ]);

      // Clearing user edit reverts displayText to preserved ExistingMT1.
      final cleared = await TranslationStorage.updateRegionUserEdit(
        sourceKey: ids.sourceKey,
        cid: ids.cid,
        eid: ids.eid,
        ocrParamHash: ids.paramHash,
        rawIndex: 0,
        regionId: b0[1].regionId,
        userEditedText: '   ',
      );
      final revertedRegion = cleared!.pages.single.regions[1];
      expect(revertedRegion.userEditedText, isNull);
      expect(revertedRegion.translatedText, 'ExistingMT1');
      expect(revertedRegion.displayText, 'ExistingMT1');
      expect(revertedRegion.status, 'translated');
    });
  });
}
