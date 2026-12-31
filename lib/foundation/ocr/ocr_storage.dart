import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:venera/foundation/app.dart';
import 'ocr_models.dart';

export 'translation_storage.dart';

typedef OcrChapterKey = ({String sourceKey, String cid, String eid});

OcrChapterKey ocrChapterKey(String sourceKey, String cid, String eid) =>
    (sourceKey: sourceKey, cid: cid, eid: eid);

abstract interface class OcrInvalidationListener {
  void onGlobalCacheCleared(int newGlobalEpoch);
  void onChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  );
}

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

String safeOcrHash(String value) =>
    sha256.convert(utf8.encode(value)).toString();

String buildOcrParamHash({
  required String sourceLanguage,
  required String recognitionLevel,
  required bool usesLanguageCorrection,
  List<String>? recognitionLanguages,
  bool automaticallyDetectsLanguage = false,
  double? minimumTextHeight,
  Map<String, double>? regionOfInterest,
  int? revision,
  int? orientationOverride,
  List<String>? customWords,
}) {
  final normalizedSourceLanguage = sourceLanguage.trim();
  final languages = normalizeOcrRecognitionLanguages(
    recognitionLanguages,
    normalizedSourceLanguage,
  );
  final effectiveMinimum = normalizeOcrMinimumTextHeight(minimumTextHeight);
  final effectiveRoi = normalizeOcrRegionOfInterest(regionOfInterest);
  final effectiveRevision = normalizeOcrRevision(revision);
  final effectiveOrientation = normalizeOcrOrientationOverride(orientationOverride);
  final effectiveWords = normalizeOcrCustomWords(customWords);

  final serializedLanguages = jsonEncode(languages);
  final roiJson = effectiveRoi == null
      ? 'null'
      : jsonEncode(<String, double>{
          'x': effectiveRoi['x']!,
          'y': effectiveRoi['y']!,
          'width': effectiveRoi['width']!,
          'height': effectiveRoi['height']!,
        });
  final serialized =
      '$normalizedSourceLanguage|${normalizeOcrRecognitionLevel(recognitionLevel)}|$usesLanguageCorrection'
      '|languages=$serializedLanguages'
      '|auto=$automaticallyDetectsLanguage'
      '|minimum=$effectiveMinimum'
      '|roi=$roiJson'
      '|revision=$effectiveRevision'
      '|orientation=$effectiveOrientation'
      '|custom=${jsonEncode(effectiveWords)}';
  return sha256Hex(utf8.encode(serialized));
}

List<String> normalizedLanguageList(List<String>? values) {
  final result = <String>[];
  for (final value in values ?? const <String>[]) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || result.contains(trimmed)) continue;
    result.add(trimmed);
  }
  return result;
}

String buildOcrParamHashFromOptions(OcrOptions options) {
  return buildOcrParamHash(
    sourceLanguage: options.sourceLanguage,
    recognitionLevel: options.recognitionLevel,
    usesLanguageCorrection: options.usesLanguageCorrection,
    recognitionLanguages: options.recognitionLanguages,
    automaticallyDetectsLanguage: options.automaticallyDetectsLanguage,
    minimumTextHeight: options.minimumTextHeight,
    regionOfInterest: options.regionOfInterest,
    revision: options.revision,
    orientationOverride: options.orientationOverride,
    customWords: options.customWords,
  );
}

String buildOcrParamHashFromDocument(OcrDocument document) {
  return buildOcrParamHash(
    sourceLanguage: document.sourceLanguage,
    recognitionLevel: document.recognitionLevel,
    usesLanguageCorrection: document.usesLanguageCorrection,
    recognitionLanguages: document.recognitionLanguages,
    automaticallyDetectsLanguage: document.automaticallyDetectsLanguage,
    minimumTextHeight: document.minimumTextHeight,
    regionOfInterest: document.regionOfInterest,
    revision: document.revision,
    orientationOverride: document.orientationOverride,
    customWords: document.customWords,
  );
}

class OcrSelection {
  const OcrSelection({
    required this.document,
    required this.file,
    required this.paramHash,
    required this.matchesCurrentParameters,
  });

  final OcrDocument document;
  final File file;
  final String paramHash;
  final bool matchesCurrentParameters;
}

class OcrStorage {
  const OcrStorage._();

  static final List<OcrInvalidationListener> _invalidationListeners =
      <OcrInvalidationListener>[];
  static final Map<OcrChapterKey, int> _chapterEpochs = <OcrChapterKey, int>{};
  static final Map<OcrChapterKey, int> _pendingChapterClears =
      <OcrChapterKey, int>{};
  static int _globalCacheEpoch = 0;
  static int _pendingGlobalClears = 0;
  static int _backupSequence = 0;
  static Future<void> _storageQueueTail = Future<void>.value();

  static int get globalCacheEpoch => _globalCacheEpoch;

  static int chapterEpochFor(String sourceKey, String cid, String eid) =>
      _chapterEpochs[ocrChapterKey(sourceKey, cid, eid)] ?? 0;

  static bool hasPendingClearFor(String sourceKey, String cid, String eid) =>
      _pendingGlobalClears > 0 ||
      (_pendingChapterClears[ocrChapterKey(sourceKey, cid, eid)] ?? 0) > 0;

  static void registerInvalidationListener(OcrInvalidationListener listener) {
    if (_invalidationListeners.any((e) => identical(e, listener))) return;
    _invalidationListeners.add(listener);
  }

  static void unregisterInvalidationListener(OcrInvalidationListener listener) {
    _invalidationListeners.removeWhere((e) => identical(e, listener));
  }

  static Future<T> _runSerialized<T>(Future<T> Function() action) async {
    final previous = _storageQueueTail;
    final gate = Completer<void>();
    _storageQueueTail = gate.future;
    try {
      await previous;
      return await action();
    } finally {
      if (!gate.isCompleted) {
        gate.complete();
      }
    }
  }

  static bool _isChapterReadStillValid(
    OcrChapterKey key,
    int startGlobalEpoch,
    int startChapterEpoch,
  ) {
    return _pendingGlobalClears == 0 &&
        (_pendingChapterClears[key] ?? 0) == 0 &&
        _globalCacheEpoch == startGlobalEpoch &&
        (_chapterEpochs[key] ?? 0) == startChapterEpoch;
  }

  static String comicDirectory(String sourceKey, String cid) =>
      p.join(App.dataPath, 'ocr', safeOcrHash('$sourceKey@$cid'));

  static String chapterFilePath(
    String sourceKey,
    String cid,
    String eid,
    String paramHash,
  ) {
    final eidHash = safeOcrHash(eid);
    return p.join(comicDirectory(sourceKey, cid), '${eidHash}_$paramHash.json');
  }

  static Future<Directory> ensureDirectory(String sourceKey, String cid) async {
    final dir = Directory(comicDirectory(sourceKey, cid));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<OcrSelection?> selectChapter({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
  }) async {
    debugSelectChapterReadCount++;

    final key = ocrChapterKey(sourceKey, cid, eid);
    if (_pendingGlobalClears > 0 || (_pendingChapterClears[key] ?? 0) > 0) {
      return null;
    }
    final startGlobalEpoch = _globalCacheEpoch;
    final startChapterEpoch = _chapterEpochs[key] ?? 0;

    final exact = File(chapterFilePath(sourceKey, cid, eid, paramHash));
    if (await exact.exists()) {
      final doc = await readDocument(exact);
      if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
        return null;
      }
      if (doc != null) {
        return OcrSelection(
          document: doc,
          file: exact,
          paramHash: paramHash,
          matchesCurrentParameters: true,
        );
      }
    }

    if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
      return null;
    }

    final dir = Directory(comicDirectory(sourceKey, cid));
    if (!await dir.exists()) return null;
    final eidHash = safeOcrHash(eid);
    final candidates =
        <({File file, DateTime modified, OcrDocument document})>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
        return null;
      }
      if (entity is! File ||
          !entity.path.endsWith('.json') ||
          !p.basename(entity.path).startsWith('${eidHash}_')) {
        continue;
      }
      final doc = await readDocument(entity);
      if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
        return null;
      }
      if (doc == null) continue;
      final stat = await entity.stat();
      candidates.add((file: entity, modified: stat.modified, document: doc));
    }
    if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
      return null;
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.modified.compareTo(a.modified));
    final latest = candidates.first;
    final suffix = p.basename(latest.file.path);
    final latestParamHash = suffix.substring(
      '${eidHash}_'.length,
      suffix.length - '.json'.length,
    );
    return OcrSelection(
      document: latest.document,
      file: latest.file,
      paramHash: latestParamHash,
      matchesCurrentParameters: false,
    );
  }

  static Future<OcrDocument?> readDocument(File file) async {
    try {
      if (!await file.exists()) return null;
      return OcrDocument.tryParseJson(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeDocumentAtomicRaw({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
    required OcrDocument document,
  }) async {
    await ensureDirectory(sourceKey, cid);
    final target = File(chapterFilePath(sourceKey, cid, eid, paramHash));
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(
      document.toPrettyJson(includeRuntimeDiagnostics: false),
      flush: true,
    );
    try {
      await temp.rename(target.path);
    } catch (_) {
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
    }
  }

  static Future<void> writeDocumentAtomic({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
    required OcrDocument document,
  }) {
    return _runSerialized(
      () => _writeDocumentAtomicRaw(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: document,
      ),
    );
  }

  static Future<OcrDocument?> readExactPageDocument({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
  }) async {
    final key = ocrChapterKey(sourceKey, cid, eid);
    if (_pendingGlobalClears > 0 || (_pendingChapterClears[key] ?? 0) > 0) {
      return null;
    }
    final startGlobalEpoch = _globalCacheEpoch;
    final startChapterEpoch = _chapterEpochs[key] ?? 0;

    final file = File(chapterFilePath(sourceKey, cid, eid, paramHash));
    final doc = await readDocument(file);
    if (!_isChapterReadStillValid(key, startGlobalEpoch, startChapterEpoch)) {
      return null;
    }
    if (doc == null) return null;
    if (doc.sourceKey != sourceKey ||
        doc.cid != cid ||
        buildOcrParamHashFromDocument(doc) != paramHash) {
      return null;
    }
    return doc;
  }

  static Future<bool> hasExactCachedPage({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
    required int rawIndex,
  }) async {
    final doc = await readExactPageDocument(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      paramHash: paramHash,
    );
    if (doc == null) return false;
    for (final chapter in doc.chapters) {
      if (chapter.eid != eid) continue;
      if (chapter.pages.any((page) => page.rawIndex == rawIndex)) {
        return true;
      }
    }
    return false;
  }

  static Future<int> clearChapterCache({
    required String sourceKey,
    required String cid,
    required String eid,
  }) {
    final key = ocrChapterKey(sourceKey, cid, eid);
    final newChapterEpoch = (_chapterEpochs[key] ?? 0) + 1;
    _chapterEpochs[key] = newChapterEpoch;
    _pendingChapterClears[key] = (_pendingChapterClears[key] ?? 0) + 1;
    for (final listener in List<OcrInvalidationListener>.of(
      _invalidationListeners,
    )) {
      listener.onChapterCacheCleared(sourceKey, cid, eid, newChapterEpoch);
    }

    return _runSerialized<int>(() async {
      var deletedCount = 0;
      try {
        if (App.dataPath.isNotEmpty) {
          final dir = Directory(comicDirectory(sourceKey, cid));
          if (await dir.exists()) {
            final prefix = '${safeOcrHash(eid)}_';
            await for (final entity in dir.list(followLinks: false)) {
              if (entity is! File) continue;
              final name = p.basename(entity.path);
              if (!name.startsWith(prefix)) continue;
              if (!name.endsWith('.json') &&
                  !name.endsWith('.json.tmp') &&
                  !name.endsWith('.bak')) {
                continue;
              }
              try {
                await entity.delete();
                deletedCount++;
              } on PathNotFoundException {
                // Ignore if already removed
              }
            }
          }
        }
        return deletedCount;
      } finally {
        final remaining = (_pendingChapterClears[key] ?? 1) - 1;
        if (remaining <= 0) {
          _pendingChapterClears.remove(key);
        } else {
          _pendingChapterClears[key] = remaining;
        }
        notifyOcrOverlayChanged();
      }
    });
  }

  static Future<void> clearAllCache() {
    final newGlobalEpoch = ++_globalCacheEpoch;
    _pendingGlobalClears++;
    for (final listener in List<OcrInvalidationListener>.of(
      _invalidationListeners,
    )) {
      listener.onGlobalCacheCleared(newGlobalEpoch);
    }

    return _runSerialized<void>(() async {
      try {
        if (App.dataPath.isNotEmpty) {
          final ocrRoot = Directory(p.join(App.dataPath, 'ocr'));
          if (await ocrRoot.exists()) {
            await ocrRoot.delete(recursive: true);
          }
        }
      } finally {
        _pendingGlobalClears = _pendingGlobalClears > 1
            ? _pendingGlobalClears - 1
            : 0;
        notifyOcrOverlayChanged();
      }
    });
  }

  static Future<OcrMergeOutcome> commitRecognizedChapterDocument({
    required String sourceKey,
    required String cid,
    required String eid,
    required String paramHash,
    required int expectedGlobalEpoch,
    required int expectedChapterEpoch,
    required OcrDocument newDocument,
    bool Function()? shouldCommit,
    @visibleForTesting Future<void> Function()? debugOnTempWritten,
    @visibleForTesting Future<void> Function()? debugProceedRename,
    @visibleForTesting
    Future<void> Function(File source, String newPath)? debugRenameFile,
    @visibleForTesting Future<void> Function(File file)? debugDeleteFile,
  }) {
    final key = ocrChapterKey(sourceKey, cid, eid);
    return _runSerialized<OcrMergeOutcome>(() async {
      bool isCommitStillValid() {
        return expectedGlobalEpoch == _globalCacheEpoch &&
            expectedChapterEpoch == (_chapterEpochs[key] ?? 0) &&
            _pendingGlobalClears == 0 &&
            (_pendingChapterClears[key] ?? 0) == 0 &&
            (shouldCommit?.call() ?? true);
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

      // Check A: critical section entry
      if (!isCommitStillValid()) {
        return const OcrMergeOutcome.failure(
          'OCR 提交已失效（缓存已被清理或上下文已变更），已放弃写入',
        );
      }

      final target = File(chapterFilePath(sourceKey, cid, eid, paramHash));
      String? existingJsonSource;
      final existingFileExists = await target.exists();
      if (existingFileExists) {
        try {
          existingJsonSource = await target.readAsString();
        } catch (e) {
          return OcrMergeOutcome.failure(
            'OCR 合并失败：目标现有文档读取失败，未覆盖原内容 ($e)',
          );
        }
      }

      final mergeOutcome = mergeRecognizedOcrDocument(
        existingFileExists: existingFileExists,
        existingJsonSource: existingJsonSource,
        existingParamHash: paramHash,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        newDocument: newDocument,
      );
      if (mergeOutcome.error != null) {
        return mergeOutcome;
      }
      final mergedDoc = mergeOutcome.document;
      if (mergedDoc == null) {
        return const OcrMergeOutcome.failure('OCR 合并失败：合并结果为空');
      }

      await ensureDirectory(sourceKey, cid);
      final temp = File('${target.path}.tmp');

      Future<File> allocateUniqueBackupFile() async {
        while (true) {
          final stamp = DateTime.now().microsecondsSinceEpoch;
          final seq = ++_backupSequence;
          final candidate = File('${target.path}.${stamp}_$seq.bak');
          if (!await candidate.exists()) {
            return candidate;
          }
        }
      }

      Future<String> deleteTempWithDiagnostic() async {
        try {
          if (await temp.exists()) {
            await deleteFile(temp);
          }
          return '';
        } catch (e) {
          return '；清理残余临时文件失败 (${temp.path}: $e)';
        }
      }

      Future<String> recoverBackupSafely(File backup, String reason) async {
        final targetExists = await target.exists();
        final backupExists = await backup.exists();
        if (!targetExists && backupExists) {
          try {
            await renameFile(backup, target.path);
            return '；已从备份 (${backup.path}) 恢复原目标文件 (${target.path})（原因: $reason）';
          } catch (restoreError) {
            final postTargetExists = await target.exists();
            final postBackupExists = await backup.exists();
            return '；恢复备份失败（原因: $reason, restoreError: $restoreError, '
                'target=${target.path} exists=$postTargetExists, '
                'backup=${backup.path} exists=$postBackupExists；已保留现场不删除备份）';
          }
        }
        if (targetExists && backupExists) {
          return '；检测到目标与备份双份并存，已保留双份现场未执行恢复/覆盖'
              '（原因: $reason, target=${target.path}, backup=${backup.path}）';
        }
        if (targetExists && !backupExists) {
          return '；原目标文件仍保留在 ${target.path}（backup=${backup.path}, 原因: $reason）';
        }
        return '；原目标文件 (${target.path}) 与备份 (${backup.path}) 均不可用（原因: $reason）';
      }

      try {
        await temp.writeAsString(
          mergedDoc.toPrettyJson(includeRuntimeDiagnostics: false),
          flush: true,
        );
      } catch (e) {
        final cleanupDiag = await deleteTempWithDiagnostic();
        return OcrMergeOutcome.failure('OCR 临时文件写入失败 ($e)$cleanupDiag');
      }

      try {
        if (debugOnTempWritten != null) {
          await debugOnTempWritten();
        }
        if (debugProceedRename != null) {
          await debugProceedRename();
        }
      } catch (_) {
        await deleteTempWithDiagnostic();
        rethrow;
      }

      // Check B: right before rename
      if (!isCommitStillValid()) {
        final cleanupDiag = await deleteTempWithDiagnostic();
        return OcrMergeOutcome.failure(
          'OCR 提交在 rename 前已失效（缓存已被清理或上下文已变更），已取消落盘$cleanupDiag',
        );
      }

      try {
        await renameFile(temp, target.path);
      } catch (firstError) {
        if (!isCommitStillValid()) {
          final cleanupDiag = await deleteTempWithDiagnostic();
          return OcrMergeOutcome.failure(
            'OCR 提交在 rename 重试前已失效（$firstError）$cleanupDiag',
          );
        }

        File? backup;
        if (await target.exists()) {
          final allocatedBackup = await allocateUniqueBackupFile();
          try {
            await renameFile(target, allocatedBackup.path);
            backup = allocatedBackup;
          } catch (backupError) {
            final recoveryDiag = await recoverBackupSafely(
              allocatedBackup,
              '备份移动异常: $backupError',
            );
            final cleanupDiag = await deleteTempWithDiagnostic();
            return OcrMergeOutcome.failure(
              'OCR 原子重命名失败 ($firstError)，备份原文件过程中发生异常 ($backupError)'
              '$recoveryDiag$cleanupDiag',
            );
          }
        }

        if (!isCommitStillValid()) {
          final recoveryDiag = backup != null
              ? await recoverBackupSafely(backup, '第二次 rename 前提交已失效')
              : '';
          final cleanupDiag = await deleteTempWithDiagnostic();
          return OcrMergeOutcome.failure(
            'OCR 提交在第二次 rename 前已失效（$firstError）$recoveryDiag$cleanupDiag',
          );
        }

        try {
          await renameFile(temp, target.path);
        } catch (retryError) {
          final recoveryDiag = backup != null
              ? await recoverBackupSafely(backup, '第二次 rename 失败: $retryError')
              : '';
          final cleanupDiag = await deleteTempWithDiagnostic();
          return OcrMergeOutcome.failure(
            'OCR 原子重命名失败 ($retryError)$recoveryDiag$cleanupDiag',
          );
        }

        if (backup != null) {
          try {
            if (await backup.exists()) {
              await deleteFile(backup);
            }
          } catch (backupCleanupError) {
            final warning =
                'OCR_BACKUP_CLEANUP_WARNING: 新文档已成功提交，但清理旧备份失败 (${backup.path}: $backupCleanupError)';
            debugLastBackupCleanupWarning = warning;
            debugPrint(warning);
          }
        }
      }

      return OcrMergeOutcome.success(mergedDoc);
    });
  }

  static bool exactOcrSourceMatch(
    OcrDocument document,
    String sourceKey,
    String cid,
  ) {
    return document.sourceKey == sourceKey && document.cid == cid;
  }

  static bool ocrPageMatchesTarget({
    required OcrPage importedPage,
    required String targetSha256,
    required int targetFlutterWidth,
    required int targetFlutterHeight,
  }) {
    return importedPage.sha256 == targetSha256 &&
        importedPage.imageWidth == targetFlutterWidth &&
        importedPage.imageHeight == targetFlutterHeight;
  }

  static bool shouldApplyImportedDocument({
    required bool exactSourceMatch,
    required bool crossComicConfirmed,
  }) => exactSourceMatch || crossComicConfirmed;

  static bool canApplyMismatch({
    required bool mismatchDetected,
    required bool mismatchConfirmed,
  }) => !mismatchDetected || mismatchConfirmed;

  static bool canOverwriteSameParam({
    required bool targetExists,
    required bool overwriteConfirmed,
  }) => !targetExists || overwriteConfirmed;

  static int debugSelectChapterReadCount = 0;

  @visibleForTesting
  static String? debugLastBackupCleanupWarning;

  static String safeExportFileName(String eid, String paramHash) {
    final shortEid = safeOcrHash(eid).substring(0, 12);
    final shortParam = paramHash.substring(
      0,
      paramHash.length > 8 ? 8 : paramHash.length,
    );
    return 'venera_ocr_${shortEid}_$shortParam.json';
  }
}

class OcrMergeOutcome {
  const OcrMergeOutcome.success(this.document) : error = null;

  const OcrMergeOutcome.failure(this.error) : document = null;

  final OcrDocument? document;
  final String? error;
}

OcrDocument _buildChapterOcrDocument(
  OcrDocument template,
  String eid,
  List<OcrPage> pages,
) {
  return OcrDocument(
    sourceKey: template.sourceKey,
    cid: template.cid,
    title: template.title,
    sourceLanguage: template.sourceLanguage,
    ocrEngine: template.ocrEngine,
    ocrRevision: template.ocrRevision,
    recognitionLevel: template.recognitionLevel,
    usesLanguageCorrection: template.usesLanguageCorrection,
    recognitionLanguages: template.recognitionLanguages,
    automaticallyDetectsLanguage: template.automaticallyDetectsLanguage,
    minimumTextHeight: template.minimumTextHeight,
    regionOfInterest: template.regionOfInterest,
    revision: template.revision,
    orientationOverride: template.orientationOverride,
    customWords: template.customWords,
    appVersion: template.appVersion,
    importedFrom: template.importedFrom,
    chapters: [OcrChapter(eid: eid, pages: pages)],
  );
}

List<OcrPage> _mergeChapterPages(
  List<OcrPage> existingPages,
  List<OcrPage> newPages,
) {
  final mergedByRawIndex = <int, OcrPage>{
    for (final page in existingPages) page.rawIndex: page,
  };
  for (final page in newPages) {
    mergedByRawIndex[page.rawIndex] = page;
  }
  return mergedByRawIndex.values.toList();
}

OcrLine? _parseLegacyOcrLine(dynamic rawLine) {
  if (rawLine is! Map) return null;
  final lineMap = Map<String, dynamic>.from(rawLine);

  final text = lineMap['text'];
  if (text is! String) return null;

  final rawConfidence = lineMap['confidence'];
  if (rawConfidence != null &&
      (rawConfidence is! num || !rawConfidence.isFinite)) {
    return null;
  }
  final confidence = rawConfidence is num ? rawConfidence.toDouble() : 0.0;

  final rawBounds = lineMap['bounds'];
  if (rawBounds is! Map) return null;
  final boundsMap = Map<String, dynamic>.from(rawBounds);
  final left = boundsMap['left'];
  final top = boundsMap['top'];
  final right = boundsMap['right'];
  final bottom = boundsMap['bottom'];
  if (left is! num || top is! num || right is! num || bottom is! num) {
    return null;
  }
  final bounds = OcrBounds(
    left: left.toDouble(),
    top: top.toDouble(),
    right: right.toDouble(),
    bottom: bottom.toDouble(),
  );
  if (!bounds.isValid) return null;

  final rawQuad = lineMap['quad'];
  final quad = <List<double>>[];
  if (rawQuad != null) {
    if (rawQuad is! List) return null;
    if (rawQuad.isNotEmpty) {
      if (rawQuad.length != 4) return null;
      for (final point in rawQuad) {
        if (point is! List || point.length != 2) return null;
        final x = point[0];
        final y = point[1];
        if (x is! num || y is! num) return null;
        quad.add(<double>[x.toDouble(), y.toDouble()]);
      }
      final candidate = OcrLine(
        text: text,
        confidence: confidence,
        bounds: bounds,
        quad: quad,
      );
      if (!candidate.quadIsValid) return null;
      return candidate;
    }
  }

  return OcrLine(
    text: text,
    confidence: confidence,
    bounds: bounds,
    quad: quad,
  );
}

OcrPage? _parseLegacyOcrPage(dynamic rawPage) {
  if (rawPage is! Map) return null;
  final pageMap = Map<String, dynamic>.from(rawPage);

  final rawIndex = pageMap['rawIndex'];
  if (rawIndex is! int || rawIndex < 0) return null;

  final rawPageNumber = pageMap['pageNumber'];
  if (rawPageNumber != null && (rawPageNumber is! int || rawPageNumber < 1)) {
    return null;
  }
  final pageNumber = rawPageNumber is int ? rawPageNumber : rawIndex + 1;

  final rawImageKey = pageMap['imageKey'];
  if (rawImageKey != null && rawImageKey is! String) return null;
  final imageKey = rawImageKey is String ? rawImageKey : '';

  final imageWidth = pageMap['imageWidth'];
  final imageHeight = pageMap['imageHeight'];
  if (imageWidth is! int ||
      imageWidth <= 0 ||
      imageHeight is! int ||
      imageHeight <= 0) {
    return null;
  }

  final rawSha256 = pageMap['sha256'];
  if (rawSha256 != null && rawSha256 is! String) return null;
  final sha256 = rawSha256 is String ? rawSha256 : '';

  final rawElapsedMs = pageMap['elapsedMs'];
  if (rawElapsedMs != null && (rawElapsedMs is! int || rawElapsedMs < 0)) {
    return null;
  }
  final elapsedMs = rawElapsedMs is int ? rawElapsedMs : 0;

  final rawDimensionMismatch = pageMap['dimensionMismatch'];
  if (rawDimensionMismatch != null && rawDimensionMismatch is! bool) {
    return null;
  }
  final dimensionMismatch = rawDimensionMismatch as bool? ?? false;

  final flutterDecodedWidth = pageMap['flutterDecodedWidth'];
  if (flutterDecodedWidth != null &&
      (flutterDecodedWidth is! int || flutterDecodedWidth <= 0)) {
    return null;
  }
  final flutterDecodedHeight = pageMap['flutterDecodedHeight'];
  if (flutterDecodedHeight != null &&
      (flutterDecodedHeight is! int || flutterDecodedHeight <= 0)) {
    return null;
  }

  final rawLines = pageMap['lines'];
  if (rawLines is! List) return null;
  final lines = <OcrLine>[];
  for (final rawLine in rawLines) {
    final parsedLine = _parseLegacyOcrLine(rawLine);
    if (parsedLine == null) return null;
    lines.add(parsedLine);
  }

  return OcrPage(
    rawIndex: rawIndex,
    pageNumber: pageNumber,
    imageKey: imageKey,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    sha256: sha256,
    elapsedMs: elapsedMs,
    lines: lines,
    dimensionMismatch: dimensionMismatch,
    flutterDecodedWidth: flutterDecodedWidth as int?,
    flutterDecodedHeight: flutterDecodedHeight as int?,
  );
}

const List<String> _ocrNewParameterKeys = <String>[
  'recognitionLanguages',
  'automaticallyDetectsLanguage',
  'minimumTextHeight',
  'regionOfInterest',
  'revision',
  'orientationOverride',
  'customWords',
];

OcrMergeOutcome _mergeLegacyOcrJson({
  required Map<String, dynamic> root,
  required dynamic rawSchemaVersion,
  required String sourceKey,
  required String cid,
  required String eid,
  required OcrDocument newDocument,
}) {
  final rawSourceKey = root['sourceKey'];
  if (rawSourceKey is! String || rawSourceKey.isEmpty) {
    return const OcrMergeOutcome.failure('旧 OCR 文档缺少有效的 sourceKey，拒绝覆盖');
  }
  final rawCid = root['cid'];
  if (rawCid is! String || rawCid.isEmpty) {
    return const OcrMergeOutcome.failure('旧 OCR 文档缺少有效的 cid，拒绝覆盖');
  }
  if (rawSourceKey != sourceKey) {
    return const OcrMergeOutcome.failure('旧 OCR 文档 sourceKey 身份不匹配');
  }
  if (rawCid != cid) {
    return const OcrMergeOutcome.failure('旧 OCR 文档 cid 身份不匹配');
  }

  final rawChapters = root['chapters'];
  if (rawChapters is! List) {
    return const OcrMergeOutcome.failure('旧 OCR 文档 chapters 结构无效，拒绝覆盖');
  }
  final matchingChapterMaps = <Map<String, dynamic>>[];
  for (final item in rawChapters) {
    if (item is! Map) {
      return const OcrMergeOutcome.failure('旧 OCR 文档章节条目无效，拒绝覆盖');
    }
    final chapterMap = Map<String, dynamic>.from(item);
    final chapterEid = chapterMap['eid'];
    final chapterPages = chapterMap['pages'];
    if (chapterEid is! String || chapterEid.isEmpty || chapterPages is! List) {
      return const OcrMergeOutcome.failure('旧 OCR 文档章节字段无效，拒绝覆盖');
    }
    if (chapterEid == eid) {
      matchingChapterMaps.add(chapterMap);
    }
  }
  if (matchingChapterMaps.length != 1) {
    return const OcrMergeOutcome.failure(
      '旧 OCR 文档中目标 eid 章节数量必须恰好为 1，拒绝覆盖',
    );
  }

  final rawPages = matchingChapterMaps.single['pages'] as List<dynamic>;
  final recoveredPages = <OcrPage>[];
  final seenRawIndices = <int>{};
  for (final rawPage in rawPages) {
    final parsedPage = _parseLegacyOcrPage(rawPage);
    if (parsedPage == null) {
      return const OcrMergeOutcome.failure('旧 OCR 文档页面索引或几何字段校验失败，拒绝覆盖');
    }
    if (!seenRawIndices.add(parsedPage.rawIndex)) {
      return const OcrMergeOutcome.failure('旧 OCR 文档存在重复 rawIndex，拒绝覆盖');
    }
    recoveredPages.add(parsedPage);
  }

  if (newDocument.sourceKey != sourceKey || newDocument.cid != cid) {
    return const OcrMergeOutcome.failure('本次 OCR 文档身份不匹配');
  }
  final newChapterMatches = newDocument.chapters
      .where((chapter) => chapter.eid == eid)
      .toList();
  if (newChapterMatches.length != 1) {
    return const OcrMergeOutcome.failure('本次 OCR 文档中目标 eid 章节数量必须恰好为 1');
  }

  debugPrint(
    'OCR_MERGE recovered legacy schema: sourceKey=$sourceKey cid=$cid eid=$eid '
    'schemaVersion=$rawSchemaVersion recoveredPages=${recoveredPages.length}',
  );

  final mergedPages = _mergeChapterPages(
    recoveredPages,
    newChapterMatches.first.pages,
  );
  return OcrMergeOutcome.success(
    _buildChapterOcrDocument(newDocument, eid, mergedPages),
  );
}

OcrMergeOutcome mergeRecognizedOcrDocument({
  required bool existingFileExists,
  required String? existingJsonSource,
  required String existingParamHash,
  required String sourceKey,
  required String cid,
  required String eid,
  required String paramHash,
  required OcrDocument newDocument,
}) {
  if (!existingFileExists) {
    return OcrMergeOutcome.success(newDocument);
  }

  if (existingJsonSource == null) {
    return const OcrMergeOutcome.failure('目标 OCR 文档存在但无法读取');
  }

  dynamic decoded;
  try {
    decoded = jsonDecode(existingJsonSource);
  } catch (_) {
    return const OcrMergeOutcome.failure('目标 OCR 文档存在但 JSON 解析失败');
  }
  if (decoded is! Map) {
    return const OcrMergeOutcome.failure('目标 OCR 文档存在但 JSON 解析失败：根节点必须为对象');
  }

  final root = Map<String, dynamic>.from(decoded);
  final hasSchemaVersion = root.containsKey('schemaVersion');
  final rawSchemaVersion = root['schemaVersion'];
  if (hasSchemaVersion &&
      (rawSchemaVersion is! int ||
          (rawSchemaVersion != 0 && rawSchemaVersion != 1))) {
    return OcrMergeOutcome.failure(
      '目标 OCR 文档存在但 JSON 解析失败：不支持的 schemaVersion ($rawSchemaVersion)',
    );
  }

  final presentNewParamCount = _ocrNewParameterKeys
      .where(root.containsKey)
      .length;
  if (presentNewParamCount > 0 &&
      presentNewParamCount < _ocrNewParameterKeys.length) {
    return OcrMergeOutcome.failure(
      '目标 OCR 文档参数字段不完整（仅存在 $presentNewParamCount/${_ocrNewParameterKeys.length} 个新版参数键），拒绝自动迁移与覆盖',
    );
  }

  if (presentNewParamCount == 0) {
    return _mergeLegacyOcrJson(
      root: root,
      rawSchemaVersion: hasSchemaVersion ? rawSchemaVersion : '<missing>',
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      newDocument: newDocument,
    );
  }

  if (!hasSchemaVersion || rawSchemaVersion != 1) {
    return OcrMergeOutcome.failure(
      '目标 OCR 文档存在但 JSON 解析失败：新版文档 schemaVersion 无效 ($rawSchemaVersion)',
    );
  }

  final existingDocument = OcrDocument.tryParseJson(existingJsonSource);
  if (existingDocument == null) {
    return const OcrMergeOutcome.failure('目标 OCR 文档存在但 JSON 解析失败');
  }

  if (existingDocument.sourceKey != sourceKey) {
    return const OcrMergeOutcome.failure('旧 OCR 文档 sourceKey 身份不匹配');
  }
  if (existingDocument.cid != cid) {
    return const OcrMergeOutcome.failure('旧 OCR 文档 cid 身份不匹配');
  }
  if (newDocument.sourceKey != sourceKey || newDocument.cid != cid) {
    return const OcrMergeOutcome.failure('本次 OCR 文档身份不匹配');
  }

  final newChapterMatches = newDocument.chapters
      .where((chapter) => chapter.eid == eid)
      .toList();
  if (newChapterMatches.length != 1) {
    return const OcrMergeOutcome.failure('本次 OCR 文档中目标 eid 章节数量必须恰好为 1');
  }

  final existingParamMetadataHash = buildOcrParamHashFromDocument(
    existingDocument,
  );
  if (existingParamHash != paramHash || existingParamMetadataHash != paramHash) {
    return OcrMergeOutcome.success(newDocument);
  }

  final existingChapterMatches = existingDocument.chapters
      .where((chapter) => chapter.eid == eid)
      .toList();
  if (existingChapterMatches.length != 1) {
    return OcrMergeOutcome.success(newDocument);
  }

  final mergedPages = _mergeChapterPages(
    existingChapterMatches.first.pages,
    newChapterMatches.first.pages,
  );

  return OcrMergeOutcome.success(
    _buildChapterOcrDocument(newDocument, eid, mergedPages),
  );
}
