import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_scheduler.dart';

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

void main() {
  const sourceKey = 'test_source';
  const cid = 'comic_101';
  const eid = 'ep_1';
  const paramHash = 'hash_v1';

  test('1. Single page translation translates target page only and persists atomically', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [
        _makeOcrPage(0, ['こんにちは', '元気ですか']),
        _makeOcrPage(1, ['二ページ目']),
      ],
    );

    TranslationDocument? stored;
    final engine = PassthroughMockTranslationEngine(prefix: 'ZH:');
    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
    );

    final summary = await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      scope: TranslationScope.currentPage,
      targetRawIndex: 0,
      sceneInstruction: '校园日常对话',
    );

    expect(summary.totalPages, 1);
    expect(summary.completedPages, 1);
    expect(summary.persistedPages, 1);
    expect(summary.translatedRegions, 2);
    expect(summary.cancelled, isFalse);
    expect(engine.recordedRequests, hasLength(1));
    expect(engine.recordedRequests.single.sceneInstruction, '校园日常对话');
    expect(engine.recordedRequests.single.pageRegionsInOrder, hasLength(2));

    expect(stored, isNotNull);
    final page0 = stored!.pages.firstWhere((p) => p.rawIndex == 0);
    final page1 = stored!.pages.firstWhere((p) => p.rawIndex == 1);
    expect(page0.regions[0].translatedText, 'ZH:こんにちは');
    expect(page0.regions[0].status, 'translated');
    expect(page0.regions[1].translatedText, 'ZH:元気ですか');
    expect(page1.regions[0].translatedText, isNull);
    expect(page1.regions[0].status, 'pending');
  });

  test('2. Omitted (null) targetRawIndex in currentPage scope throws missing_target_page', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['こんにちは'])],
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {},
    );

    await expectLater(
      () => scheduler.run(
        engine: PassthroughMockTranslationEngine(),
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        scope: TranslationScope.currentPage,
      ),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'missing_target_page')
            .having((e) => e.isRetryable, 'isRetryable', isFalse),
      ),
    );
  });

  test('3. Non-existent targetRawIndex in currentPage scope throws missing_target_page', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['こんにちは'])],
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {},
    );

    await expectLater(
      () => scheduler.run(
        engine: PassthroughMockTranslationEngine(),
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        scope: TranslationScope.currentPage,
        targetRawIndex: 99,
      ),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'missing_target_page')
            .having((e) => e.isRetryable, 'isRetryable', isFalse),
      ),
    );
  });

  test('4. Multi-page sequential scheduling passes previous page context without masquerading untranslated text', () async {
    final page0 = _makeOcrPage(0, ['第一页未译原文', '第一页人工编辑原文']);
    final page1 = _makeOcrPage(1, ['第二页台词']);
    final page2 = _makeOcrPage(2, ['第三页台词']);
    final chapter = OcrChapter(eid: eid, pages: [page2, page0, page1]);
    final page0Base = buildTranslationRegionsFromOcrPage(eid, page0);

    TranslationDocument? stored = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
      pages: [
        TranslationPage(
          rawIndex: 0,
          regions: [
            page0Base[0],
            TranslationRegion(
              regionId: page0Base[1].regionId,
              rawIndex: 0,
              sourceLineIndices: const [1],
              originalText: '第一页人工编辑原文',
              bounds: page0Base[1].bounds,
              quad: page0Base[1].quad,
              status: 'edited',
              translatedText: '旧机器译文',
              userEditedText: '人工确认译文',
            ),
          ],
        ),
      ],
    );

    final engine = PassthroughMockTranslationEngine(
      prefix: '译:',
      handler: (request, attempt) async {
        // Leave page 0 region 0 untranslated by returning empty/no entry for it
        if (request.rawIndex == 0) {
          return const [];
        }
        return request.regions
            .map((r) => MapEntry<String, String?>(r.regionId, '译:${r.originalText}'))
            .toList();
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
    );

    final summary = await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
    );

    expect(summary.completedPages, 3);
    expect(engine.recordedRequests.map((r) => r.rawIndex).toList(), [0, 1, 2]);
    expect(engine.recordedRequests[0].previousPageContext, isEmpty);

    // Page 1 sees Page 0 context: untranslated region has translatedText == null, user-edited region prefers userEditedText
    final p1Prev = engine.recordedRequests[1].previousPageContext;
    expect(p1Prev, hasLength(2));
    expect(p1Prev[0].originalText, '第一页未译原文');
    expect(p1Prev[0].translatedText, isNull);
    expect(p1Prev[1].originalText, '第一页人工编辑原文');
    expect(p1Prev[1].translatedText, '人工确认译文');

    expect(engine.recordedRequests[2].previousPageContext.single.translatedText, '译:第二页台词');
  });

  test('5. Incremental persistence saves after each page and triggers callback only AFTER write completes', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [
        _makeOcrPage(0, ['P0']),
        _makeOcrPage(1, ['P1']),
      ],
    );

    final events = <String>[];
    TranslationDocument? stored;
    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        events.add('write_start_${document.pages.where((p) => p.regions.any((r) => r.status == 'translated')).length}');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        stored = document;
        events.add('write_done_${stored!.pages.where((p) => p.regions.any((r) => r.status == 'translated')).length}');
      },
    );

    await scheduler.run(
      engine: PassthroughMockTranslationEngine(),
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      onDocumentPersisted: (doc) {
        expect(identical(stored, doc), isTrue);
        final translatedPages = doc.pages
            .where((p) => p.regions.any((r) => r.status == 'translated'))
            .length;
        events.add('callback_$translatedPages');
      },
    );

    expect(events, [
      'write_start_1',
      'write_done_1',
      'callback_1',
      'write_start_2',
      'write_done_2',
      'callback_2',
    ]);
  });

  test('6. Cancellation preserves all already persisted pages and interrupts retry backoff immediately', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [
        _makeOcrPage(0, ['P0']),
        _makeOcrPage(1, ['P1']),
        _makeOcrPage(2, ['P2']),
      ],
    );

    final cancelToken = TranslationCancelToken();
    TranslationDocument? stored;
    final engine = PassthroughMockTranslationEngine(
      handler: (request, attempt) async {
        if (request.rawIndex == 0) {
          return [MapEntry(request.regions.single.regionId, 'OK:P0')];
        }
        Timer(const Duration(milliseconds: 15), cancelToken.cancel);
        throw const TranslationEngineException(
          message: 'Transient network error',
          code: 'network_timeout',
          isRetryable: true,
        );
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
      maxRetries: 3,
      initialRetryDelay: const Duration(seconds: 5),
    );

    final sw = Stopwatch()..start();
    final summary = await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      cancelToken: cancelToken,
    );
    sw.stop();

    expect(summary.cancelled, isTrue);
    expect(summary.persistedPages, 1);
    expect(sw.elapsedMilliseconds, lessThan(1000));
    expect(stored!.pages[0].regions.single.translatedText, 'OK:P0');
    expect(stored!.pages[1].regions.single.translatedText, isNull);
    expect(stored!.pages[2].regions.single.translatedText, isNull);
  });

  test('7. Transient retryable errors succeed with backoff retry', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['RetryMe'])],
    );

    TranslationDocument? stored;
    final engine = PassthroughMockTranslationEngine(
      handler: (request, attempt) async {
        if (attempt < 2) {
          throw const TranslationEngineException(
            message: 'HTTP 429 rate limited',
            code: 'rate_limit',
            isRetryable: true,
          );
        }
        return [MapEntry(request.regions.single.regionId, 'Recovered')];
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
      maxRetries: 3,
      initialRetryDelay: const Duration(milliseconds: 5),
    );

    final summary = await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
    );

    expect(engine.callCount, 3);
    expect(summary.translatedRegions, 1);
    expect(stored!.pages.single.regions.single.translatedText, 'Recovered');
  });

  test('8. Exhausting retries on retryable error reports failedPages == 1 and rethrows original exception', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['AlwaysFlaky'])],
    );

    final progressSnapshots = <TranslationProgress>[];
    const boom = TranslationEngineException(
      message: 'Upstream still 503',
      code: 'upstream_503',
      isRetryable: true,
    );
    final engine = PassthroughMockTranslationEngine(
      handler: (request, attempt) async {
        throw boom;
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {},
      maxRetries: 2,
      initialRetryDelay: const Duration(milliseconds: 5),
    );

    await expectLater(
      () => scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        onProgress: progressSnapshots.add,
      ),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'upstream_503')
            .having((e) => e.message, 'message', 'Upstream still 503'),
      ),
    );
    expect(engine.callCount, 3);
    expect(progressSnapshots.last.failedPages, 1);
    expect(progressSnapshots.last.currentRawIndex, 0);
  });

  test('9. Non-retryable auth/config error fails immediately and reports failedPages in progress', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['AuthFail'])],
    );

    final progressSnapshots = <TranslationProgress>[];
    final engine = PassthroughMockTranslationEngine(
      handler: (request, attempt) async {
        throw const TranslationEngineException(
          message: 'Invalid API key',
          code: 'unauthorized',
          isRetryable: false,
        );
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {},
      maxRetries: 3,
      initialRetryDelay: const Duration(milliseconds: 5),
    );

    await expectLater(
      () => scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        onProgress: progressSnapshots.add,
      ),
      throwsA(
        isA<TranslationEngineException>().having((e) => e.code, 'code', 'unauthorized'),
      ),
    );
    expect(engine.callCount, 1);
    expect(progressSnapshots.last.failedPages, 1);
    expect(progressSnapshots.last.currentRawIndex, 0);
  });

  test('10. Plain non-TranslationEngineException is wrapped as unexpected_engine_error with failedPages == 1', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['RawBoom'])],
    );

    final progressSnapshots = <TranslationProgress>[];
    const rawException = FormatException('Malformed upstream payload');
    final engine = PassthroughMockTranslationEngine(
      handler: (request, attempt) async {
        throw rawException;
      },
    );

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {},
      maxRetries: 3,
      initialRetryDelay: const Duration(milliseconds: 5),
    );

    await expectLater(
      () => scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        onProgress: progressSnapshots.add,
      ),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'unexpected_engine_error')
            .having((e) => e.isRetryable, 'isRetryable', isFalse)
            .having((e) => e.cause, 'cause', same(rawException)),
      ),
    );
    expect(engine.callCount, 1);
    expect(progressSnapshots.last.failedPages, 1);
  });

  test('11. User manual edits and unmapped existing regions are strictly preserved across retranslate policies', () async {
    final page = _makeOcrPage(0, ['Line0', 'Line1', 'Line2']);
    final chapter = OcrChapter(eid: eid, pages: [page]);
    final baseRegions = buildTranslationRegionsFromOcrPage(eid, page);

    TranslationDocument? stored = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
      pages: [
        TranslationPage(
          rawIndex: 0,
          regions: [
            TranslationRegion(
              regionId: baseRegions[0].regionId,
              rawIndex: 0,
              sourceLineIndices: const [0],
              originalText: 'Line0',
              bounds: baseRegions[0].bounds,
              quad: baseRegions[0].quad,
              status: 'edited',
              translatedText: 'OldMachine0',
              userEditedText: 'ManualUserEdit0',
            ),
            TranslationRegion(
              regionId: baseRegions[1].regionId,
              rawIndex: 0,
              sourceLineIndices: const [1],
              originalText: 'Line1',
              bounds: baseRegions[1].bounds,
              quad: baseRegions[1].quad,
              status: 'translated',
              translatedText: 'OldMachine1',
            ),
            baseRegions[2],
            TranslationRegion(
              regionId: 'legacy_custom_region_99',
              rawIndex: 0,
              sourceLineIndices: const [99],
              originalText: 'LegacyNote',
              bounds: baseRegions[0].bounds,
              quad: baseRegions[0].quad,
              status: 'edited',
              userEditedText: 'PreservedLegacyUserNote',
            ),
          ],
        ),
      ],
    );

    final engine = PassthroughMockTranslationEngine(prefix: 'New:');
    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
    );

    await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      policy: TranslationRetranslatePolicy.untranslatedOnly,
    );

    expect(engine.recordedRequests.single.regions.map((r) => r.regionId).toList(), [
      baseRegions[2].regionId,
    ]);
    expect(stored!.pages.single.regions[0].userEditedText, 'ManualUserEdit0');
    expect(stored!.pages.single.regions[0].translatedText, 'OldMachine0');
    expect(stored!.pages.single.regions[1].translatedText, 'OldMachine1');
    expect(stored!.pages.single.regions[2].translatedText, 'New:Line2');
    final legacy = stored!.pages.single.regions.firstWhere(
      (r) => r.regionId == 'legacy_custom_region_99',
    );
    expect(legacy.userEditedText, 'PreservedLegacyUserNote');

    await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      policy: TranslationRetranslatePolicy.retranslateMachine,
    );

    expect(engine.recordedRequests.last.regions.map((r) => r.regionId).toList(), [
      baseRegions[1].regionId,
      baseRegions[2].regionId,
    ]);
    expect(stored!.pages.single.regions[0].userEditedText, 'ManualUserEdit0');
    expect(stored!.pages.single.regions[0].translatedText, 'OldMachine0');
    expect(stored!.pages.single.regions[1].translatedText, 'New:Line1');
    expect(stored!.pages.single.regions[2].translatedText, 'New:Line2');
  });

  test('12. Scheduler ignores translations returned for skipped/unrequested regionIds under untranslatedOnly', () async {
    final page = _makeOcrPage(0, ['AlreadyDone', 'NeedsTranslation']);
    final chapter = OcrChapter(eid: eid, pages: [page]);
    final baseRegions = buildTranslationRegionsFromOcrPage(eid, page);
    final skippedRegionId = baseRegions[0].regionId;
    final pendingRegionId = baseRegions[1].regionId;

    TranslationDocument? stored = TranslationDocument(
      schemaVersion: 1,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
      pages: [
        TranslationPage(
          rawIndex: 0,
          regions: [
            TranslationRegion(
              regionId: skippedRegionId,
              rawIndex: 0,
              sourceLineIndices: const [0],
              originalText: 'AlreadyDone',
              bounds: baseRegions[0].bounds,
              quad: baseRegions[0].quad,
              status: 'translated',
              translatedText: 'ProtectedMachineTranslation',
            ),
            baseRegions[1],
          ],
        ),
      ],
    );

    final engine = _RogueEngine({
      skippedRegionId: 'OverwrittenRogueTranslation',
      pendingRegionId: 'TranslatedPending',
    });

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => stored,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        stored = document;
      },
    );

    await scheduler.run(
      engine: engine,
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
      policy: TranslationRetranslatePolicy.untranslatedOnly,
    );

    expect(stored!.pages.single.regions[0].translatedText, 'ProtectedMachineTranslation');
    expect(stored!.pages.single.regions[1].translatedText, 'TranslatedPending');
  });

  test('13. Validates unknown, empty, and duplicate regionIds strictly', () async {
    final validResult = TranslationBatchResult.validated(
      rawEntries: const [
        MapEntry('r1', 'Valid Text'),
        MapEntry('unknown_id', 'Should Be Ignored'),
        MapEntry('r2', '   '),
      ],
      allowedRegionIds: {'r1', 'r2'},
    );
    expect(validResult.translationsByRegionId, {'r1': 'Valid Text'});
    expect(validResult.ignoredUnknownIds, 1);
    expect(validResult.ignoredEmptyCount, 1);

    expect(
      () => TranslationBatchResult.validated(
        rawEntries: const [
          MapEntry('r1', 'First'),
          MapEntry('r1', 'Duplicate'),
        ],
        allowedRegionIds: {'r1'},
      ),
      throwsA(
        isA<TranslationEngineException>()
            .having((e) => e.code, 'code', 'duplicate_region_id')
            .having((e) => e.isRetryable, 'isRetryable', isFalse),
      ),
    );
  });

  test('14. Storage write failure propagates error and does not invoke onDocumentPersisted', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [_makeOcrPage(0, ['P0'])],
    );

    var callbackInvoked = false;
    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        throw StateError('Disk full');
      },
    );

    await expectLater(
      () => scheduler.run(
        engine: PassthroughMockTranslationEngine(),
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: paramHash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        onDocumentPersisted: (_) {
          callbackInvoked = true;
        },
      ),
      throwsA(isA<StateError>()),
    );
    expect(callbackInvoked, isFalse);
  });

  test('15. Serialized persistence queue prevents out-of-order stale snapshot overwrites', () async {
    final chapter = OcrChapter(
      eid: eid,
      pages: [
        _makeOcrPage(0, ['P0']),
        _makeOcrPage(1, ['P1']),
      ],
    );

    var activeWrites = 0;
    var maxConcurrentWrites = 0;
    final writtenSnapshots = <TranslationDocument>[];

    final scheduler = TranslationBatchScheduler(
      readDocument: ({required sourceKey, required cid, required eid, required ocrParamHash}) async => null,
      writeDocument: ({required sourceKey, required cid, required eid, required ocrParamHash, required document}) async {
        activeWrites++;
        if (activeWrites > maxConcurrentWrites) {
          maxConcurrentWrites = activeWrites;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        writtenSnapshots.add(document);
        activeWrites--;
      },
    );

    await scheduler.run(
      engine: PassthroughMockTranslationEngine(prefix: 'Done:'),
      chapter: chapter,
      sourceKey: sourceKey,
      cid: cid,
      ocrParamHash: paramHash,
      sourceLanguage: 'ja',
      targetLanguage: 'zh-CN',
    );

    expect(maxConcurrentWrites, 1);
    expect(writtenSnapshots, hasLength(2));
    final finalDoc = writtenSnapshots.last;
    expect(finalDoc.pages[0].regions.single.translatedText, 'Done:P0');
    expect(finalDoc.pages[1].regions.single.translatedText, 'Done:P1');
  });

  test('16. Existing TranslationDocument JSON round-trip and manual import remain compatible', () async {
    final page = _makeOcrPage(0, ['テスト']);
    final ocrDoc = OcrDocument(
      sourceKey: sourceKey,
      cid: cid,
      title: 'Stage4A Test',
      sourceLanguage: 'ja',
      ocrEngine: 'mock',
      ocrRevision: '1',
      recognitionLevel: 'accurate',
      usesLanguageCorrection: false,
      appVersion: 'test',
      chapters: [
        OcrChapter(eid: eid, pages: [page]),
      ],
    );
    final regionId = deterministicTranslationRegionId(eid, 0, 0);

    final manualJson = jsonEncode({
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
              'regionId': regionId,
              'rawIndex': 0,
              'sourceLineIndices': [0],
              'originalText': 'テスト',
              'translatedText': '测试',
              'bounds': {'left': 0.1, 'top': 0.1, 'right': 0.5, 'bottom': 0.2},
              'quad': [
                [0.1, 0.1],
                [0.5, 0.1],
                [0.5, 0.2],
                [0.1, 0.2],
              ],
              'status': 'translated',
            },
          ],
        },
      ],
    });

    final importRes = validateAndImportTranslationDocument(
      sourceJson: manualJson,
      ocrDocument: ocrDoc,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: paramHash,
    );
    expect(importRes.document, isNotNull);
    expect(importRes.successCount, 1);

    final reparsed = TranslationDocument.tryParseJson(importRes.document!.toPrettyJson());
    expect(reparsed, isNotNull);
    expect(reparsed!.pages.single.regions.single.displayText, '测试');
  });
}

class _RogueEngine implements TranslationEngine {
  _RogueEngine(this._map);

  final Map<String, String> _map;

  @override
  String get id => 'rogue_test_engine';

  @override
  String get displayName => 'Rogue Test Engine';

  @override
  bool get isConfigured => true;

  @override
  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  ) async {
    return TranslationBatchResult(translationsByRegionId: _map);
  }
}
