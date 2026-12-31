import 'dart:async';

import 'ocr_models.dart';
import 'translation_storage.dart';

enum TranslationScope { currentPage, chapter }

enum TranslationRetranslatePolicy {
  /// Translates regions without an existing translation (as well as any region
  /// already marked `failed`), excluding regions with non-empty user edits.
  /// Note: scheduler errors abort the run and leave region statuses unchanged.
  untranslatedOnly,

  /// Retranslates machine-translated regions as well, while still preserving userEditedText.
  retranslateMachine,
}

typedef TranslationDocumentReader =
    Future<TranslationDocument?> Function({
      required String sourceKey,
      required String cid,
      required String eid,
      required String ocrParamHash,
    });

typedef TranslationDocumentWriter =
    Future<void> Function({
      required String sourceKey,
      required String cid,
      required String eid,
      required String ocrParamHash,
      required TranslationDocument document,
    });

typedef TranslationProgressCallback = void Function(TranslationProgress progress);

typedef TranslationDocumentPersistedCallback =
    FutureOr<void> Function(TranslationDocument document);

class TranslationRunSummary {
  const TranslationRunSummary({
    required this.document,
    required this.totalPages,
    required this.completedPages,
    required this.persistedPages,
    required this.translatedRegions,
    required this.skippedRegions,
    required this.cancelled,
    this.invalidated = false,
  });

  final TranslationDocument document;
  final int totalPages;
  final int completedPages;
  final int persistedPages;
  final int translatedRegions;
  final int skippedRegions;
  final bool cancelled;
  final bool invalidated;
}

class TranslationBatchScheduler {
  TranslationBatchScheduler({
    TranslationDocumentReader? readDocument,
    TranslationDocumentWriter? writeDocument,
    this.maxRetries = 2,
    this.initialRetryDelay = const Duration(milliseconds: 50),
  }) : _useDefaultStorage = readDocument == null && writeDocument == null,
       _readDocument = readDocument ?? TranslationStorage.readDocument,
       _writeDocument = writeDocument ?? TranslationStorage.writeDocumentAtomic;

  static final TranslationDocumentLockRegistry _injectedLockRegistry =
      TranslationDocumentLockRegistry();
  static final Map<TranslationDocumentKey, Map<String, int>>
  _injectedLatestRegionSeq = <TranslationDocumentKey, Map<String, int>>{};
  static int _injectedSeqCounter = 0;

  final bool _useDefaultStorage;
  final TranslationDocumentReader _readDocument;
  final TranslationDocumentWriter _writeDocument;
  final int maxRetries;
  final Duration initialRetryDelay;

  Future<TranslationRunSummary> run({
    required TranslationEngine engine,
    required OcrChapter chapter,
    required String sourceKey,
    required String cid,
    required String ocrParamHash,
    required String sourceLanguage,
    required String targetLanguage,
    TranslationScope scope = TranslationScope.chapter,
    int? targetRawIndex,
    TranslationRetranslatePolicy policy =
        TranslationRetranslatePolicy.untranslatedOnly,
    String? sceneInstruction,
    TranslationCancelToken? cancelToken,
    TranslationProgressCallback? onProgress,
    TranslationDocumentPersistedCallback? onDocumentPersisted,
  }) async {
    if (!engine.isConfigured) {
      throw TranslationEngineException(
        message: 'Translation engine "${engine.displayName}" is not configured',
        code: 'engine_not_configured',
        isRetryable: false,
      );
    }
    if (scope == TranslationScope.currentPage && targetRawIndex == null) {
      throw const TranslationEngineException(
        message: 'targetRawIndex is required when scope is currentPage',
        code: 'missing_target_page',
        isRetryable: false,
      );
    }

    final sortedOcrPages = List<OcrPage>.of(chapter.pages)
      ..sort((a, b) => a.rawIndex.compareTo(b.rawIndex));

    final targetPages = scope == TranslationScope.currentPage
        ? sortedOcrPages
              .where((p) => p.rawIndex == targetRawIndex)
              .toList(growable: false)
        : sortedOcrPages;

    if (scope == TranslationScope.currentPage && targetPages.isEmpty) {
      throw TranslationEngineException(
        message:
            'Target rawIndex $targetRawIndex not found in chapter ${chapter.eid}',
        code: 'missing_target_page',
        isRetryable: false,
      );
    }

    final docKey = translationDocumentKey(
      sourceKey,
      cid,
      chapter.eid,
      ocrParamHash,
    );

    final int? runEpoch;
    final TranslationDocument? existingDoc;
    if (_useDefaultStorage) {
      final snapshot = await TranslationStorage.readDocumentWithEpoch(
        sourceKey: sourceKey,
        cid: cid,
        eid: chapter.eid,
        ocrParamHash: ocrParamHash,
      );
      runEpoch = snapshot.epoch;
      existingDoc = snapshot.document;
    } else {
      runEpoch = null;
      existingDoc = await _readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: chapter.eid,
        ocrParamHash: ocrParamHash,
      );
    }

    final workingPagesByRawIndex = <int, List<TranslationRegion>>{};
    final baselineRegionsByRawIndex = <int, List<TranslationRegion>>{};
    final baselineIdsByRawIndex = <int, Set<String>>{};

    for (final ocrPage in sortedOcrPages) {
      final baseline = buildTranslationRegionsFromOcrPage(chapter.eid, ocrPage);
      baselineRegionsByRawIndex[ocrPage.rawIndex] = baseline;
      baselineIdsByRawIndex[ocrPage.rawIndex] = baseline
          .map((r) => r.regionId)
          .toSet();
    }

    void syncWorkingPagesFromDocument(TranslationDocument? doc) {
      final existingByRawIndex = <int, TranslationPage>{
        if (doc != null)
          for (final page in doc.pages) page.rawIndex: page,
      };

      workingPagesByRawIndex.clear();
      for (final ocrPage in sortedOcrPages) {
        final baseline = baselineRegionsByRawIndex[ocrPage.rawIndex]!;
        final baselineIds = baselineIdsByRawIndex[ocrPage.rawIndex]!;
        final existingPage = existingByRawIndex[ocrPage.rawIndex];
        final existingRegionMap = <String, TranslationRegion>{
          if (existingPage != null)
            for (final r in existingPage.regions) r.regionId: r,
        };

        final mergedRegions = baseline.map((baseRegion) {
          final prev = existingRegionMap[baseRegion.regionId];
          if (prev == null) return baseRegion;
          return baseRegion.copyWith(
            status: prev.status,
            translatedText: prev.translatedText,
            clearTranslatedText: prev.translatedText == null,
            userEditedText: prev.userEditedText,
            clearUserEditedText: prev.userEditedText == null,
            type: prev.type,
            clearType: prev.type == null,
            confidence: prev.confidence,
            clearConfidence: prev.confidence == null,
          );
        }).toList();

        if (existingPage != null) {
          for (final prev in existingPage.regions) {
            if (!baselineIds.contains(prev.regionId)) {
              mergedRegions.add(prev);
            }
          }
        }

        workingPagesByRawIndex[ocrPage.rawIndex] = mergedRegions;
      }

      if (doc != null) {
        for (final page in doc.pages) {
          workingPagesByRawIndex.putIfAbsent(
            page.rawIndex,
            () => List<TranslationRegion>.of(page.regions),
          );
        }
      }
    }

    syncWorkingPagesFromDocument(existingDoc);

    List<TranslationPage> buildBaselineSeedPages() {
      final rawIndices = baselineRegionsByRawIndex.keys.toList()..sort();
      return rawIndices
          .map(
            (idx) => TranslationPage(
              rawIndex: idx,
              regions: List<TranslationRegion>.unmodifiable(
                baselineRegionsByRawIndex[idx]!,
              ),
            ),
          )
          .toList(growable: false);
    }

    final totalPages = targetPages.length;
    var completedPages = 0;
    var persistedPages = 0;
    var translatedRegions = 0;
    var skippedRegions = 0;
    var failedPages = 0;
    var cancelled = false;
    var invalidated = false;

    bool isRunInvalidated() {
      if (!_useDefaultStorage || runEpoch == null) return false;
      return TranslationStorage.documentEpochFor(
                sourceKey,
                cid,
                chapter.eid,
                ocrParamHash,
              ) !=
              runEpoch ||
          TranslationStorage.hasPendingClearFor(
            sourceKey,
            cid,
            chapter.eid,
            ocrParamHash,
          );
    }

    TranslationDocument snapshotDocument() {
      final orderedRawIndices = workingPagesByRawIndex.keys.toList()..sort();
      return TranslationDocument(
        schemaVersion: 1,
        sourceKey: sourceKey,
        cid: cid,
        eid: chapter.eid,
        ocrParamHash: ocrParamHash,
        pages: orderedRawIndices
            .map(
              (rawIdx) => TranslationPage(
                rawIndex: rawIdx,
                regions: List<TranslationRegion>.unmodifiable(
                  workingPagesByRawIndex[rawIdx]!,
                ),
              ),
            )
            .toList(growable: false),
      );
    }

    Future<void> persistChain = Future<void>.value();

    Future<void> enqueueDefaultStoragePersist({
      required int rawIndex,
      TranslationBatchResult? batchResult,
      Set<String> failedRegionIds = const <String>{},
      required Set<String> requestedRegionIds,
      required TranslationBatchTicket ticket,
      bool isFailurePersist = false,
    }) {
      final baselinePageRegions = List<TranslationRegion>.unmodifiable(
        baselineRegionsByRawIndex[rawIndex] ?? const <TranslationRegion>[],
      );
      final initialSeedPages = buildBaselineSeedPages();
      persistChain = persistChain.then((_) async {
        if (cancelToken?.isCancelled ?? false) {
          cancelled = true;
          return;
        }
        final commitResult = await TranslationStorage.commitPageTranslations(
          sourceKey: sourceKey,
          cid: cid,
          eid: chapter.eid,
          ocrParamHash: ocrParamHash,
          rawIndex: rawIndex,
          baselinePageRegions: baselinePageRegions,
          outputsByRegionId: batchResult?.outputsByRegionId,
          failedRegionIds: failedRegionIds,
          requestedRegionIds: requestedRegionIds,
          expectedEpoch: runEpoch,
          regionRequestSeqs: ticket.regionRequestSeqs,
          initialSeedPages: initialSeedPages,
        );

        if (commitResult.epochInvalidated) {
          invalidated = true;
          return;
        }

        if (commitResult.document != null) {
          syncWorkingPagesFromDocument(commitResult.document);
        }

        if (!commitResult.committed || isFailurePersist) {
          return;
        }

        translatedRegions += commitResult.appliedRegionIds.length;
        persistedPages++;
        if (onDocumentPersisted != null && commitResult.document != null) {
          await onDocumentPersisted(commitResult.document!);
        }
      });
      return persistChain;
    }

    Future<void> enqueueInjectedPersist({
      required int rawIndex,
      TranslationBatchResult? batchResult,
      Set<String> failedRegionIds = const <String>{},
      required Set<String> requestedRegionIds,
      required Map<String, int> ticketSeqs,
      bool isFailurePersist = false,
    }) {
      persistChain = persistChain.then((_) async {
        if (cancelToken?.isCancelled ?? false) {
          cancelled = true;
          return;
        }
        TranslationDocument? docToSave;
        var appliedCount = 0;

        await _injectedLockRegistry.runWithLock(docKey, () async {
          final latestDoc = await _readDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: chapter.eid,
            ocrParamHash: ocrParamHash,
          );
          if (latestDoc != null) {
            syncWorkingPagesFromDocument(latestDoc);
          }

          final currentRegions =
              workingPagesByRawIndex[rawIndex] ?? const <TranslationRegion>[];
          final issuedForDoc = _injectedLatestRegionSeq[docKey];

          final updatedRegions = currentRegions
              .map((region) {
                if (_hasUserEdit(region) ||
                    !requestedRegionIds.contains(region.regionId)) {
                  return region;
                }
                final ticketSeq = ticketSeqs[region.regionId];
                final latestSeq = issuedForDoc?[region.regionId];
                if (ticketSeq == null ||
                    latestSeq == null ||
                    ticketSeq != latestSeq) {
                  return region;
                }

                if (isFailurePersist) {
                  if (!failedRegionIds.contains(region.regionId)) {
                    return region;
                  }
                  return region.copyWith(status: 'failed');
                }

                final output = batchResult?.outputsByRegionId[region.regionId];
                if (output == null) {
                  return region;
                }
                final validConfidence = parseValidTranslationConfidence(
                  output.confidence,
                );
                if (output.type == TranslationRegionSemanticType.noise) {
                  appliedCount++;
                  return region.copyWith(
                    status: 'translated',
                    clearTranslatedText: true,
                    type: TranslationRegionSemanticType.noise.wireName,
                    confidence: validConfidence,
                    clearConfidence: validConfidence == null,
                  );
                }
                final newTranslation = output.translation?.trim() ?? '';
                if (newTranslation.isEmpty) {
                  return region;
                }
                appliedCount++;
                return region.copyWith(
                  status: 'translated',
                  translatedText: newTranslation,
                  type: output.type.wireName,
                  confidence: validConfidence,
                  clearConfidence: validConfidence == null,
                );
              })
              .toList(growable: false);

          workingPagesByRawIndex[rawIndex] = updatedRegions;
          docToSave = snapshotDocument();

          await _writeDocument(
            sourceKey: sourceKey,
            cid: cid,
            eid: chapter.eid,
            ocrParamHash: ocrParamHash,
            document: docToSave!,
          );
        });

        if (isFailurePersist) {
          return;
        }
        translatedRegions += appliedCount;
        persistedPages++;
        if (onDocumentPersisted != null && docToSave != null) {
          await onDocumentPersisted(docToSave!);
        }
      });
      return persistChain;
    }

    Future<void> bestEffortPersistPageFailure({
      required int rawIndex,
      required Set<String> requestedRegionIds,
      TranslationBatchTicket? defaultTicket,
      Map<String, int>? injectedTicketSeqs,
    }) async {
      if ((cancelToken?.isCancelled ?? false) || isRunInvalidated()) {
        return;
      }
      try {
        if (_useDefaultStorage) {
          await enqueueDefaultStoragePersist(
            rawIndex: rawIndex,
            failedRegionIds: requestedRegionIds,
            requestedRegionIds: requestedRegionIds,
            ticket: defaultTicket!,
            isFailurePersist: true,
          );
        } else {
          await enqueueInjectedPersist(
            rawIndex: rawIndex,
            failedRegionIds: requestedRegionIds,
            requestedRegionIds: requestedRegionIds,
            ticketSeqs: injectedTicketSeqs!,
            isFailurePersist: true,
          );
        }
      } catch (_) {
        // Never mask the original translation engine failure.
      }
    }

    void emitProgress({int? currentRawIndex, bool isCancelled = false}) {
      onProgress?.call(
        TranslationProgress(
          totalPages: totalPages,
          completedPages: completedPages,
          translatedRegions: translatedRegions,
          skippedRegions: skippedRegions,
          failedPages: failedPages,
          currentRawIndex: currentRawIndex,
          isCancelled: isCancelled,
        ),
      );
    }

    emitProgress();

    var shouldRefreshFromDisk = false;
    for (var idx = 0; idx < targetPages.length; idx++) {
      if (cancelToken?.isCancelled ?? false) {
        cancelled = true;
        emitProgress(isCancelled: true);
        break;
      }
      if (isRunInvalidated()) {
        invalidated = true;
        break;
      }

      if (_useDefaultStorage && shouldRefreshFromDisk) {
        final refreshed = await TranslationStorage.readDocumentWithEpoch(
          sourceKey: sourceKey,
          cid: cid,
          eid: chapter.eid,
          ocrParamHash: ocrParamHash,
        );
        if (refreshed.epoch != runEpoch ||
            TranslationStorage.hasPendingClearFor(
              sourceKey,
              cid,
              chapter.eid,
              ocrParamHash,
            )) {
          invalidated = true;
          break;
        }
        if (refreshed.document != null) {
          syncWorkingPagesFromDocument(refreshed.document);
        }
        shouldRefreshFromDisk = false;
      }

      final ocrPage = targetPages[idx];
      final rawIndex = ocrPage.rawIndex;
      emitProgress(currentRawIndex: rawIndex);

      final pageRegions = workingPagesByRawIndex[rawIndex] ?? const [];
      final baselineIds = baselineIdsByRawIndex[rawIndex] ?? const <String>{};
      final toTranslate = <TranslationRegion>[];
      var pageSkipped = 0;

      for (final region in pageRegions) {
        if (!baselineIds.contains(region.regionId) ||
            _shouldSkipRegion(region, policy)) {
          pageSkipped++;
        } else {
          toTranslate.add(region);
        }
      }

      skippedRegions += pageSkipped;

      if (toTranslate.isEmpty) {
        completedPages++;
        shouldRefreshFromDisk = true;
        emitProgress(currentRawIndex: rawIndex);
        continue;
      }

      final requestedRegionIds = toTranslate.map((r) => r.regionId).toSet();

      TranslationBatchTicket? defaultTicket;
      Map<String, int>? injectedTicketSeqs;
      if (_useDefaultStorage) {
        defaultTicket = await TranslationStorage.beginTranslationBatch(
          sourceKey: sourceKey,
          cid: cid,
          eid: chapter.eid,
          ocrParamHash: ocrParamHash,
          regionIds: requestedRegionIds,
          expectedEpoch: runEpoch,
        );
        if (!defaultTicket.isValid || defaultTicket.epoch != runEpoch) {
          invalidated = true;
          break;
        }
      } else {
        injectedTicketSeqs = await _injectedLockRegistry.runWithLock(docKey, () async {
          final issued = _injectedLatestRegionSeq.putIfAbsent(
            docKey,
            () => <String, int>{},
          );
          final seqs = <String, int>{};
          for (final regionId in requestedRegionIds) {
            final seq = ++_injectedSeqCounter;
            issued[regionId] = seq;
            seqs[regionId] = seq;
          }
          return seqs;
        });
      }

      final previousContext = _buildPreviousPageContext(
        sortedOcrPages: sortedOcrPages,
        currentRawIndex: rawIndex,
        workingPagesByRawIndex: workingPagesByRawIndex,
      );

      final request = TranslationBatchRequest(
        sourceKey: sourceKey,
        cid: cid,
        eid: chapter.eid,
        rawIndex: rawIndex,
        regions: toTranslate,
        pageRegionsInOrder: pageRegions
            .where((r) => baselineIds.contains(r.regionId))
            .toList(growable: false),
        previousPageContext: previousContext,
        sceneInstruction: sceneInstruction,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
        cancelToken: cancelToken,
      );

      // Network/engine execution always runs outside storage locks.
      final TranslationBatchResult batchResult;
      try {
        batchResult = await _executeWithRetry(engine, request, cancelToken);
      } on TranslationEngineException catch (e) {
        if (e.code == 'cancelled' || (cancelToken?.isCancelled ?? false)) {
          cancelled = true;
          emitProgress(currentRawIndex: rawIndex, isCancelled: true);
          break;
        }
        failedPages++;
        emitProgress(currentRawIndex: rawIndex);
        await persistChain;
        await bestEffortPersistPageFailure(
          rawIndex: rawIndex,
          requestedRegionIds: requestedRegionIds,
          defaultTicket: defaultTicket,
          injectedTicketSeqs: injectedTicketSeqs,
        );
        rethrow;
      } catch (e) {
        if (cancelToken?.isCancelled ?? false) {
          cancelled = true;
          emitProgress(currentRawIndex: rawIndex, isCancelled: true);
          break;
        }
        failedPages++;
        emitProgress(currentRawIndex: rawIndex);
        await persistChain;
        await bestEffortPersistPageFailure(
          rawIndex: rawIndex,
          requestedRegionIds: requestedRegionIds,
          defaultTicket: defaultTicket,
          injectedTicketSeqs: injectedTicketSeqs,
        );
        throw TranslationEngineException(
          message: 'Unexpected translation engine error on page $rawIndex: $e',
          code: 'unexpected_engine_error',
          isRetryable: false,
          cause: e,
        );
      }

      if (cancelToken?.isCancelled ?? false) {
        cancelled = true;
        emitProgress(currentRawIndex: rawIndex, isCancelled: true);
        break;
      }
      if (isRunInvalidated()) {
        invalidated = true;
        break;
      }

      if (_useDefaultStorage) {
        await enqueueDefaultStoragePersist(
          rawIndex: rawIndex,
          batchResult: batchResult,
          requestedRegionIds: requestedRegionIds,
          ticket: defaultTicket!,
        );
        if (invalidated) {
          break;
        }
      } else {
        await enqueueInjectedPersist(
          rawIndex: rawIndex,
          batchResult: batchResult,
          requestedRegionIds: requestedRegionIds,
          ticketSeqs: injectedTicketSeqs!,
        );
      }

      completedPages++;
      emitProgress(currentRawIndex: rawIndex);
    }

    await persistChain;

    return TranslationRunSummary(
      document: snapshotDocument(),
      totalPages: totalPages,
      completedPages: completedPages,
      persistedPages: persistedPages,
      translatedRegions: translatedRegions,
      skippedRegions: skippedRegions,
      cancelled: cancelled,
      invalidated: invalidated,
    );
  }

  bool _hasUserEdit(TranslationRegion region) {
    final edited = region.userEditedText?.trim();
    return edited != null && edited.isNotEmpty;
  }

  String? _resolveEffectiveTranslation(TranslationRegion region) {
    final edited = region.userEditedText?.trim();
    if (edited != null && edited.isNotEmpty) {
      return edited;
    }
    final translated = region.translatedText?.trim();
    if (translated != null && translated.isNotEmpty) {
      return translated;
    }
    return null;
  }

  bool _shouldSkipRegion(
    TranslationRegion region,
    TranslationRetranslatePolicy policy,
  ) {
    if (region.originalText.trim().isEmpty) return true;
    if (_hasUserEdit(region)) return true;

    // `failed` takes precedence: always allow retrying failed regions regardless
    // of prior semantic classification (including `noise`).
    if (region.status == 'failed') {
      return false;
    }

    if (policy == TranslationRetranslatePolicy.untranslatedOnly) {
      if (region.status == 'translated' &&
          region.type == TranslationRegionSemanticType.noise.wireName) {
        return true;
      }
      final translated = region.translatedText?.trim();
      final hasTranslation = translated != null && translated.isNotEmpty;
      if (hasTranslation) {
        return true;
      }
    }
    return false;
  }

  List<TranslationContextItem> _buildPreviousPageContext({
    required List<OcrPage> sortedOcrPages,
    required int currentRawIndex,
    required Map<int, List<TranslationRegion>> workingPagesByRawIndex,
  }) {
    OcrPage? prevPage;
    for (final page in sortedOcrPages) {
      if (page.rawIndex < currentRawIndex) {
        prevPage = page;
      } else {
        break;
      }
    }
    if (prevPage == null) return const [];
    final prevRegions = workingPagesByRawIndex[prevPage.rawIndex] ?? const [];
    return prevRegions
        .where(
          (r) =>
              r.type != TranslationRegionSemanticType.noise.wireName ||
              _hasUserEdit(r),
        )
        .map(
          (r) => TranslationContextItem(
            regionId: r.regionId,
            rawIndex: r.rawIndex,
            originalText: r.originalText,
            translatedText: _resolveEffectiveTranslation(r),
          ),
        )
        .toList(growable: false);
  }

  Future<TranslationBatchResult> _executeWithRetry(
    TranslationEngine engine,
    TranslationBatchRequest request,
    TranslationCancelToken? cancelToken,
  ) async {
    var attempt = 0;
    while (true) {
      cancelToken?.throwIfCancelled();
      try {
        return await engine.translateBatch(request);
      } on TranslationEngineException catch (e) {
        if (!e.isRetryable ||
            e.code == 'cancelled' ||
            (cancelToken?.isCancelled ?? false) ||
            attempt >= maxRetries) {
          rethrow;
        }
        final delay = initialRetryDelay * (1 << attempt);
        attempt++;
        if (delay > Duration.zero) {
          await _delayWithCancellation(delay, cancelToken);
        }
      }
    }
  }

  Future<void> _delayWithCancellation(
    Duration delay,
    TranslationCancelToken? cancelToken,
  ) async {
    if (cancelToken == null) {
      await Future<void>.delayed(delay);
      return;
    }
    cancelToken.throwIfCancelled();

    final completer = Completer<void>();
    late final Timer timer;
    void onCancel() {
      if (!completer.isCompleted) {
        timer.cancel();
        completer.completeError(
          const TranslationEngineException(
            message: 'Translation task cancelled during retry backoff',
            code: 'cancelled',
            isRetryable: false,
          ),
        );
      }
    }

    timer = Timer(delay, () {
      cancelToken.removeListener(onCancel);
      if (!completer.isCompleted) {
        completer.complete();
      }
    });

    cancelToken.addListener(onCancel);
    try {
      await completer.future;
    } finally {
      cancelToken.removeListener(onCancel);
    }
  }
}
