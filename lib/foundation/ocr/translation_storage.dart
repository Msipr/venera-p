import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:venera/foundation/app.dart';
import 'ocr_storage.dart';
import 'translation_models.dart';

typedef TranslationDocumentKey = ({
  String sourceKey,
  String cid,
  String eid,
  String ocrParamHash,
});

TranslationDocumentKey translationDocumentKey(
  String sourceKey,
  String cid,
  String eid,
  String ocrParamHash,
) => (
  sourceKey: sourceKey,
  cid: cid,
  eid: eid,
  ocrParamHash: ocrParamHash,
);

/// Exception thrown when an atomic storage write fails and cleanup/recovery
/// also encounters an error, preserving both the original cause and cleanup error.
class TranslationStorageWriteException implements Exception {
  const TranslationStorageWriteException(
    this.message, {
    required this.cause,
    this.cleanupError,
    this.recoveryError,
  });

  final String message;
  final Object cause;
  final Object? cleanupError;
  final Object? recoveryError;

  @override
  String toString() => 'TranslationStorageWriteException: $message';
}

/// Non-reentrant per-document asynchronous serial lock registry.
///
/// Lock entries are automatically evicted as soon as the tail waiter for a
/// document completes so completed lock objects are never retained unboundedly.
class TranslationDocumentLockRegistry {
  static final Object _activeLocksZoneKey = Object();

  final Map<TranslationDocumentKey, Future<void>> _tails =
      <TranslationDocumentKey, Future<void>>{};

  @visibleForTesting
  int get activeLockCount => _tails.length;

  Future<T> runWithLock<T>(
    TranslationDocumentKey key,
    Future<T> Function() action,
  ) async {
    final activeInZone =
        Zone.current[_activeLocksZoneKey] as Set<TranslationDocumentKey>?;
    if (activeInZone != null && activeInZone.contains(key)) {
      throw StateError(
        'Reentrant TranslationDocumentLockRegistry lock acquisition for $key',
      );
    }

    final previous = _tails[key];
    final gate = Completer<void>();
    _tails[key] = gate.future;
    final nextActive = <TranslationDocumentKey>{
      if (activeInZone != null) ...activeInZone,
      key,
    };

    try {
      if (previous != null) {
        await previous;
      }
      return await runZoned(
        action,
        zoneValues: <Object, Object?>{_activeLocksZoneKey: nextActive},
      );
    } finally {
      if (identical(_tails[key], gate.future)) {
        _tails.remove(key);
      }
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }
}

class TranslationDocumentSnapshot {
  const TranslationDocumentSnapshot({
    required this.document,
    required this.epoch,
  });

  final TranslationDocument? document;
  final int epoch;
}

class TranslationBatchTicket {
  const TranslationBatchTicket({
    required this.documentKey,
    required this.epoch,
    required this.regionRequestSeqs,
    required this.isValid,
  });

  final TranslationDocumentKey documentKey;
  final int epoch;
  final Map<String, int> regionRequestSeqs;
  final bool isValid;
}

class TranslationCommitResult {
  const TranslationCommitResult({
    required this.committed,
    required this.document,
    required this.epoch,
    this.epochInvalidated = false,
    this.appliedRegionIds = const <String>[],
    this.skippedUserEditRegionIds = const <String>[],
    this.skippedStaleTicketRegionIds = const <String>[],
    this.skippedUnrequestedRegionIds = const <String>[],
  });

  final bool committed;
  final TranslationDocument? document;
  final int epoch;
  final bool epochInvalidated;
  final List<String> appliedRegionIds;
  final List<String> skippedUserEditRegionIds;
  final List<String> skippedStaleTicketRegionIds;
  final List<String> skippedUnrequestedRegionIds;
}

class TranslationStorage {
  const TranslationStorage._();

  static final TranslationDocumentLockRegistry _lockRegistry =
      TranslationDocumentLockRegistry();
  static final Map<TranslationDocumentKey, int> _documentEpochs =
      <TranslationDocumentKey, int>{};
  static final Map<TranslationDocumentKey, int> _pendingClears =
      <TranslationDocumentKey, int>{};
  static final Map<TranslationDocumentKey, Map<String, int>>
  _latestIssuedRegionSeq = <TranslationDocumentKey, Map<String, int>>{};
  static int _globalRequestSeqCounter = 0;
  static int _tempFileSequence = 0;

  @visibleForTesting
  static int get activeLockCountForTesting => _lockRegistry.activeLockCount;

  static int documentEpochFor(
    String sourceKey,
    String cid,
    String eid,
    String ocrParamHash,
  ) =>
      _documentEpochs[translationDocumentKey(
        sourceKey,
        cid,
        eid,
        ocrParamHash,
      )] ??
      0;

  static bool hasPendingClearFor(
    String sourceKey,
    String cid,
    String eid,
    String ocrParamHash,
  ) =>
      (_pendingClears[translationDocumentKey(
            sourceKey,
            cid,
            eid,
            ocrParamHash,
          )] ??
          0) >
      0;

  static String comicDirectory(String sourceKey, String cid) =>
      p.join(App.dataPath, 'ocr_translations', safeOcrHash('$sourceKey@$cid'));

  static String chapterFilePath(
    String sourceKey,
    String cid,
    String eid,
    String ocrParamHash,
  ) {
    final eidHash = safeOcrHash(eid);
    return p.join(
      comicDirectory(sourceKey, cid),
      '${eidHash}_$ocrParamHash.json',
    );
  }

  static Future<Directory> ensureDirectory(String sourceKey, String cid) async {
    final dir = Directory(comicDirectory(sourceKey, cid));
    await dir.create(recursive: true);
    return dir;
  }

  static int _bumpDocumentEpoch(TranslationDocumentKey key) {
    final nextEpoch = (_documentEpochs[key] ?? 0) + 1;
    _documentEpochs[key] = nextEpoch;
    _latestIssuedRegionSeq.remove(key);
    return nextEpoch;
  }

  static bool _hasNonEmptyUserEdit(TranslationRegion region) {
    final edited = region.userEditedText?.trim();
    return edited != null && edited.isNotEmpty;
  }

  static Future<TranslationDocument?> _readDocumentUnlocked({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
  }) async {
    try {
      if (App.dataPath.isEmpty) return null;
      final file = File(chapterFilePath(sourceKey, cid, eid, ocrParamHash));
      if (!await file.exists()) return null;
      final doc = TranslationDocument.tryParseJson(await file.readAsString());
      if (doc == null) return null;
      if (doc.sourceKey != sourceKey ||
          doc.cid != cid ||
          doc.eid != eid ||
          doc.ocrParamHash != ocrParamHash) {
        return null;
      }
      return doc;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDocumentUnlocked({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
    required TranslationDocument document,
    Future<void> Function(File temp, String content)? debugWriteTempFile,
    Future<void> Function(File source, String newPath)? debugRenameFile,
    Future<void> Function(File file)? debugDeleteFile,
  }) async {
    await ensureDirectory(sourceKey, cid);
    final target = File(chapterFilePath(sourceKey, cid, eid, ocrParamHash));
    final seq = ++_tempFileSequence;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final temp = File('${target.path}.${stamp}_$seq.tmp');

    Future<void> writeTemp(File file, String content) async {
      if (debugWriteTempFile != null) {
        await debugWriteTempFile(file, content);
      } else {
        await file.writeAsString(content, flush: true);
      }
    }

    Future<void> renameFile(File source, String newPath) async {
      if (debugRenameFile != null) {
        await debugRenameFile(source, newPath);
      } else {
        await source.rename(newPath);
      }
    }

    Future<void> deleteFile(File file) async {
      if (debugDeleteFile != null) {
        await debugDeleteFile(file);
      } else {
        await file.delete();
      }
    }

    Future<Object?> cleanupTempQuietly() async {
      try {
        if (await temp.exists()) {
          await deleteFile(temp);
        }
        return null;
      } catch (cleanupError) {
        return cleanupError;
      }
    }

    Future<Object?> recoverBackupQuietly(File backup) async {
      try {
        if (!await target.exists() && await backup.exists()) {
          await renameFile(backup, target.path);
        }
        return null;
      } catch (recoveryError) {
        return recoveryError;
      }
    }

    try {
      await writeTemp(temp, document.toPrettyJson());
    } catch (writeError, stackTrace) {
      final cleanupError = await cleanupTempQuietly();
      if (cleanupError != null) {
        Error.throwWithStackTrace(
          TranslationStorageWriteException(
            'Failed to write translation temp file (${temp.path}): '
            '$writeError; temp cleanup failed: $cleanupError',
            cause: writeError,
            cleanupError: cleanupError,
          ),
          stackTrace,
        );
      }
      rethrow;
    }

    try {
      await renameFile(temp, target.path);
    } catch (firstRenameError, firstStackTrace) {
      File? backup;
      if (await target.exists()) {
        final backupSeq = ++_tempFileSequence;
        final backupStamp = DateTime.now().microsecondsSinceEpoch;
        final candidate = File(
          '${target.path}.${backupStamp}_$backupSeq.bak',
        );
        try {
          await renameFile(target, candidate.path);
          backup = candidate;
        } catch (backupError, backupStackTrace) {
          final recoveryError = await recoverBackupQuietly(candidate);
          final cleanupError = await cleanupTempQuietly();
          if (cleanupError != null || recoveryError != null) {
            Error.throwWithStackTrace(
              TranslationStorageWriteException(
                'Failed to backup existing translation document before retry '
                '($backupError, initial rename error: $firstRenameError); '
                'recoveryError=$recoveryError; cleanupError=$cleanupError',
                cause: backupError,
                cleanupError: cleanupError,
                recoveryError: recoveryError,
              ),
              backupStackTrace,
            );
          }
          rethrow;
        }

        try {
          await renameFile(temp, target.path);
        } catch (retryRenameError, retryStackTrace) {
          final recoveryError = await recoverBackupQuietly(backup);
          final cleanupError = await cleanupTempQuietly();
          if (cleanupError != null || recoveryError != null) {
            Error.throwWithStackTrace(
              TranslationStorageWriteException(
                'Failed to rename translation temp file ($retryRenameError); '
                'recoveryError=$recoveryError; cleanupError=$cleanupError',
                cause: retryRenameError,
                cleanupError: cleanupError,
                recoveryError: recoveryError,
              ),
              retryStackTrace,
            );
          }
          rethrow;
        }

        try {
          if (await backup.exists()) {
            await deleteFile(backup);
          }
        } catch (backupCleanupError) {
          debugPrint(
            'TRANSLATION_BACKUP_CLEANUP_WARNING: new document committed, '
            'failed to delete backup (${backup.path}): $backupCleanupError',
          );
        }
        return;
      }

      final cleanupError = await cleanupTempQuietly();
      if (cleanupError != null) {
        Error.throwWithStackTrace(
          TranslationStorageWriteException(
            'Failed to rename translation temp file ($firstRenameError); '
            'temp cleanup failed: $cleanupError',
            cause: firstRenameError,
            cleanupError: cleanupError,
          ),
          firstStackTrace,
        );
      }
      rethrow;
    }
  }

  /// Atomically replaces the entire translation document under the document lock.
  ///
  /// Whole-document replacement invalidates all prior task epochs and in-flight
  /// per-region request tickets for this document so older batches cannot
  /// overwrite the newly imported/replaced document.
  static Future<void> writeDocumentAtomic({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
    required TranslationDocument document,
    @visibleForTesting
    Future<void> Function(File temp, String content)? debugWriteTempFile,
    @visibleForTesting
    Future<void> Function(File source, String newPath)? debugRenameFile,
    @visibleForTesting Future<void> Function(File file)? debugDeleteFile,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      await _writeDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
        document: document,
        debugWriteTempFile: debugWriteTempFile,
        debugRenameFile: debugRenameFile,
        debugDeleteFile: debugDeleteFile,
      );
      _bumpDocumentEpoch(key);
    });
  }

  static Future<TranslationDocument?> readDocument({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      if ((_pendingClears[key] ?? 0) > 0) {
        return null;
      }
      return _readDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
      );
    });
  }

  /// Atomically reads the current document and its corresponding epoch under
  /// the document lock.
  static Future<TranslationDocumentSnapshot> readDocumentWithEpoch({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      final epoch = _documentEpochs[key] ?? 0;
      if ((_pendingClears[key] ?? 0) > 0) {
        return TranslationDocumentSnapshot(document: null, epoch: epoch);
      }
      final doc = await _readDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
      );
      return TranslationDocumentSnapshot(document: doc, epoch: epoch);
    });
  }

  /// Issues monotonically increasing per-region request tickets under the
  /// document lock before an out-of-lock translation engine call.
  static Future<TranslationBatchTicket> beginTranslationBatch({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
    required Iterable<String> regionIds,
    int? expectedEpoch,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      final currentEpoch = _documentEpochs[key] ?? 0;
      if ((_pendingClears[key] ?? 0) > 0 ||
          (expectedEpoch != null && expectedEpoch != currentEpoch)) {
        return TranslationBatchTicket(
          documentKey: key,
          epoch: currentEpoch,
          regionRequestSeqs: const <String, int>{},
          isValid: false,
        );
      }

      final issued = _latestIssuedRegionSeq.putIfAbsent(
        key,
        () => <String, int>{},
      );
      final batchSeqs = <String, int>{};
      for (final regionId in regionIds) {
        final nextSeq = ++_globalRequestSeqCounter;
        issued[regionId] = nextSeq;
        batchSeqs[regionId] = nextSeq;
      }

      return TranslationBatchTicket(
        documentKey: key,
        epoch: currentEpoch,
        regionRequestSeqs: Map<String, int>.unmodifiable(batchSeqs),
        isValid: true,
      );
    });
  }

  /// Re-reads the latest document under the document lock, verifies epoch and
  /// per-region request tickets, preserves non-empty `userEditedText` and
  /// other pages/regions, and atomically writes the merged document.
  static Future<TranslationCommitResult> commitPageTranslations({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
    required int rawIndex,
    required List<TranslationRegion> baselinePageRegions,
    Map<String, String> translationsByRegionId = const <String, String>{},
    Map<String, TranslationRegionOutput>? outputsByRegionId,
    Set<String> failedRegionIds = const <String>{},
    required Set<String> requestedRegionIds,
    int? expectedEpoch,
    Map<String, int>? regionRequestSeqs,
    List<TranslationPage>? initialSeedPages,
    @visibleForTesting
    Future<void> Function(File temp, String content)? debugWriteTempFile,
    @visibleForTesting
    Future<void> Function(File source, String newPath)? debugRenameFile,
    @visibleForTesting Future<void> Function(File file)? debugDeleteFile,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      final currentEpoch = _documentEpochs[key] ?? 0;
      if ((_pendingClears[key] ?? 0) > 0 ||
          (expectedEpoch != null && expectedEpoch != currentEpoch)) {
        return TranslationCommitResult(
          committed: false,
          document: null,
          epoch: currentEpoch,
          epochInvalidated: true,
        );
      }

      final latestDiskDoc = await _readDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
      );

      final pagesByRawIndex = <int, List<TranslationRegion>>{};
      if (latestDiskDoc != null) {
        for (final page in latestDiskDoc.pages) {
          pagesByRawIndex[page.rawIndex] = List<TranslationRegion>.of(
            page.regions,
          );
        }
      }
      if (initialSeedPages != null) {
        for (final seedPage in initialSeedPages) {
          pagesByRawIndex.putIfAbsent(
            seedPage.rawIndex,
            () => List<TranslationRegion>.of(seedPage.regions),
          );
        }
      }

      final existingTargetRegions = pagesByRawIndex[rawIndex] ?? const [];
      final existingById = <String, TranslationRegion>{
        for (final region in existingTargetRegions) region.regionId: region,
      };
      final baselineIds = baselinePageRegions.map((r) => r.regionId).toSet();
      final issuedForDoc = _latestIssuedRegionSeq[key];

      final appliedRegionIds = <String>[];
      final skippedUserEditRegionIds = <String>[];
      final skippedStaleTicketRegionIds = <String>[];
      final skippedUnrequestedRegionIds = <String>[];
      final seenUnrequested = <String>{};

      void recordUnrequested(Iterable<String> ids) {
        for (final id in ids) {
          if (!requestedRegionIds.contains(id) && seenUnrequested.add(id)) {
            skippedUnrequestedRegionIds.add(id);
          }
        }
      }

      if (outputsByRegionId != null) {
        recordUnrequested(outputsByRegionId.keys);
      } else {
        recordUnrequested(translationsByRegionId.keys);
      }
      recordUnrequested(failedRegionIds);

      final mergedTargetRegions = <TranslationRegion>[];
      for (final baseRegion in baselinePageRegions) {
        final diskRegion = existingById[baseRegion.regionId];
        final candidate = diskRegion == null
            ? baseRegion
            : baseRegion.copyWith(
                status: diskRegion.status,
                translatedText: diskRegion.translatedText,
                clearTranslatedText: diskRegion.translatedText == null,
                userEditedText: diskRegion.userEditedText,
                clearUserEditedText: diskRegion.userEditedText == null,
                type: diskRegion.type,
                clearType: diskRegion.type == null,
                confidence: diskRegion.confidence,
                clearConfidence: diskRegion.confidence == null,
              );

        if (!requestedRegionIds.contains(candidate.regionId)) {
          mergedTargetRegions.add(candidate);
          continue;
        }

        TranslationRegionOutput? incomingOutput;
        if (outputsByRegionId != null) {
          incomingOutput = outputsByRegionId[candidate.regionId];
        } else if (translationsByRegionId.containsKey(candidate.regionId)) {
          final incomingText = translationsByRegionId[candidate.regionId];
          if (incomingText != null && incomingText.trim().isNotEmpty) {
            incomingOutput = TranslationRegionOutput(
              regionId: candidate.regionId,
              type: TranslationRegionSemanticType.unknown,
              translation: incomingText.trim(),
            );
          }
        }

        final hasValidSuccessOutput =
            incomingOutput != null &&
            (incomingOutput.type == TranslationRegionSemanticType.noise ||
                (incomingOutput.translation?.trim().isNotEmpty ?? false));
        final isFailureUpdate =
            !hasValidSuccessOutput &&
            failedRegionIds.contains(candidate.regionId);

        if (!hasValidSuccessOutput && !isFailureUpdate) {
          mergedTargetRegions.add(candidate);
          continue;
        }

        if (_hasNonEmptyUserEdit(candidate)) {
          skippedUserEditRegionIds.add(candidate.regionId);
          mergedTargetRegions.add(candidate);
          continue;
        }

        if (regionRequestSeqs != null) {
          final ticketSeq = regionRequestSeqs[candidate.regionId];
          final latestSeq = issuedForDoc?[candidate.regionId];
          if (ticketSeq == null ||
              latestSeq == null ||
              ticketSeq != latestSeq) {
            skippedStaleTicketRegionIds.add(candidate.regionId);
            mergedTargetRegions.add(candidate);
            continue;
          }
        } else if (issuedForDoc != null &&
            issuedForDoc.containsKey(candidate.regionId)) {
          // A ticketed request has already been issued for this region; an
          // unticketed commit cannot safely supersede it.
          skippedStaleTicketRegionIds.add(candidate.regionId);
          mergedTargetRegions.add(candidate);
          continue;
        }

        appliedRegionIds.add(candidate.regionId);
        if (isFailureUpdate) {
          mergedTargetRegions.add(
            candidate.copyWith(status: 'failed'),
          );
        } else if (incomingOutput!.type ==
            TranslationRegionSemanticType.noise) {
          final validConfidence = parseValidTranslationConfidence(
            incomingOutput.confidence,
          );
          mergedTargetRegions.add(
            candidate.copyWith(
              status: 'translated',
              clearTranslatedText: true,
              type: TranslationRegionSemanticType.noise.wireName,
              confidence: validConfidence,
              clearConfidence: validConfidence == null,
            ),
          );
        } else {
          final validConfidence = parseValidTranslationConfidence(
            incomingOutput.confidence,
          );
          mergedTargetRegions.add(
            candidate.copyWith(
              status: 'translated',
              translatedText: incomingOutput.translation!.trim(),
              type: incomingOutput.type.wireName,
              confidence: validConfidence,
              clearConfidence: validConfidence == null,
            ),
          );
        }
      }

      for (final prev in existingTargetRegions) {
        if (!baselineIds.contains(prev.regionId)) {
          mergedTargetRegions.add(prev);
        }
      }

      if (appliedRegionIds.isEmpty) {
        return TranslationCommitResult(
          committed: false,
          document: latestDiskDoc,
          epoch: currentEpoch,
          appliedRegionIds: const <String>[],
          skippedUserEditRegionIds: List<String>.unmodifiable(
            skippedUserEditRegionIds,
          ),
          skippedStaleTicketRegionIds: List<String>.unmodifiable(
            skippedStaleTicketRegionIds,
          ),
          skippedUnrequestedRegionIds: List<String>.unmodifiable(
            skippedUnrequestedRegionIds,
          ),
        );
      }

      pagesByRawIndex[rawIndex] = mergedTargetRegions;
      final orderedRawIndices = pagesByRawIndex.keys.toList()..sort();
      final mergedDoc = TranslationDocument(
        schemaVersion: 1,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
        pages: orderedRawIndices
            .map(
              (idx) => TranslationPage(
                rawIndex: idx,
                regions: List<TranslationRegion>.unmodifiable(
                  pagesByRawIndex[idx]!,
                ),
              ),
            )
            .toList(growable: false),
      );

      await _writeDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
        document: mergedDoc,
        debugWriteTempFile: debugWriteTempFile,
        debugRenameFile: debugRenameFile,
        debugDeleteFile: debugDeleteFile,
      );

      return TranslationCommitResult(
        committed: true,
        document: mergedDoc,
        epoch: currentEpoch,
        appliedRegionIds: List<String>.unmodifiable(appliedRegionIds),
        skippedUserEditRegionIds: List<String>.unmodifiable(
          skippedUserEditRegionIds,
        ),
        skippedStaleTicketRegionIds: List<String>.unmodifiable(
          skippedStaleTicketRegionIds,
        ),
        skippedUnrequestedRegionIds: List<String>.unmodifiable(
          skippedUnrequestedRegionIds,
        ),
      );
    });
  }

  /// Updates only the target region's `userEditedText` under the document lock,
  /// preserving all other regions, pages, and existing `translatedText`.
  ///
  /// Also advances the per-region request ticket for `regionId` so any older
  /// in-flight translation request for that region cannot overwrite post-edit
  /// state even if the edit is later cleared.
  static Future<TranslationDocument?> updateRegionUserEdit({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
    required int rawIndex,
    required String regionId,
    required String? userEditedText,
    TranslationRegion? fallbackRegion,
    List<TranslationPage>? initialSeedPages,
    @visibleForTesting
    Future<void> Function(File temp, String content)? debugWriteTempFile,
    @visibleForTesting
    Future<void> Function(File source, String newPath)? debugRenameFile,
    @visibleForTesting Future<void> Function(File file)? debugDeleteFile,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    return _lockRegistry.runWithLock(key, () async {
      if ((_pendingClears[key] ?? 0) > 0) {
        return null;
      }

      final latestDiskDoc = await _readDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
      );

      final pagesByRawIndex = <int, List<TranslationRegion>>{};
      if (latestDiskDoc != null) {
        for (final page in latestDiskDoc.pages) {
          pagesByRawIndex[page.rawIndex] = List<TranslationRegion>.of(
            page.regions,
          );
        }
      }
      if (initialSeedPages != null) {
        for (final seedPage in initialSeedPages) {
          pagesByRawIndex.putIfAbsent(
            seedPage.rawIndex,
            () => List<TranslationRegion>.of(seedPage.regions),
          );
        }
      }

      final targetRegions = List<TranslationRegion>.of(
        pagesByRawIndex[rawIndex] ?? const <TranslationRegion>[],
      );
      final targetIndex = targetRegions.indexWhere(
        (r) => r.regionId == regionId,
      );

      final normalizedEdit =
          userEditedText == null || userEditedText.trim().isEmpty
          ? null
          : userEditedText;

      TranslationRegion buildEditedRegion(TranslationRegion existing) {
        final hasExistingTranslation =
            existing.translatedText != null &&
            existing.translatedText!.trim().isNotEmpty;
        final isClassifiedNoise =
            existing.type == TranslationRegionSemanticType.noise.wireName &&
            existing.status != 'failed' &&
            existing.status != 'pending';
        final nextStatus = normalizedEdit != null
            ? 'edited'
            : (hasExistingTranslation || isClassifiedNoise)
            ? 'translated'
            : 'pending';
        return existing.copyWith(
          status: nextStatus,
          userEditedText: normalizedEdit,
          clearUserEditedText: normalizedEdit == null,
        );
      }

      if (targetIndex >= 0) {
        targetRegions[targetIndex] = buildEditedRegion(
          targetRegions[targetIndex],
        );
      } else if (fallbackRegion != null &&
          fallbackRegion.regionId == regionId &&
          fallbackRegion.rawIndex == rawIndex) {
        targetRegions.add(buildEditedRegion(fallbackRegion));
      } else {
        throw StateError(
          'Cannot update user edit: region $regionId on page $rawIndex not found',
        );
      }

      pagesByRawIndex[rawIndex] = targetRegions;
      final orderedRawIndices = pagesByRawIndex.keys.toList()..sort();
      final updatedDoc = TranslationDocument(
        schemaVersion: 1,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
        pages: orderedRawIndices
            .map(
              (idx) => TranslationPage(
                rawIndex: idx,
                regions: List<TranslationRegion>.unmodifiable(
                  pagesByRawIndex[idx]!,
                ),
              ),
            )
            .toList(growable: false),
      );

      // Supersede any in-flight translation ticket for this specific region
      // without invalidating other regions or pages in the document.
      final issued = _latestIssuedRegionSeq.putIfAbsent(
        key,
        () => <String, int>{},
      );
      issued[regionId] = ++_globalRequestSeqCounter;

      await _writeDocumentUnlocked(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: ocrParamHash,
        document: updatedDoc,
        debugWriteTempFile: debugWriteTempFile,
        debugRenameFile: debugRenameFile,
        debugDeleteFile: debugDeleteFile,
      );
      return updatedDoc;
    });
  }

  /// Clears the translation document, invalidating all prior task epochs and
  /// per-region request tickets immediately.
  static Future<bool> clearDocument({
    required String sourceKey,
    required String cid,
    required String eid,
    required String ocrParamHash,
  }) {
    final key = translationDocumentKey(sourceKey, cid, eid, ocrParamHash);
    _bumpDocumentEpoch(key);
    _pendingClears[key] = (_pendingClears[key] ?? 0) + 1;

    return _lockRegistry.runWithLock(key, () async {
      try {
        if (App.dataPath.isEmpty) return false;
        final target = File(chapterFilePath(sourceKey, cid, eid, ocrParamHash));
        var deleted = false;
        if (await target.exists()) {
          await target.delete();
          deleted = true;
        }
        final dir = target.parent;
        if (await dir.exists()) {
          final prefix = '${p.basename(target.path)}.';
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is! File) continue;
            final name = p.basename(entity.path);
            if (!name.startsWith(prefix)) continue;
            if (!name.endsWith('.tmp') && !name.endsWith('.bak')) continue;
            try {
              await entity.delete();
            } on PathNotFoundException {
              // Ignore if already cleaned up.
            }
          }
        }
        return deleted;
      } finally {
        final remaining = (_pendingClears[key] ?? 1) - 1;
        if (remaining <= 0) {
          _pendingClears.remove(key);
        } else {
          _pendingClears[key] = remaining;
        }
      }
    });
  }
}
