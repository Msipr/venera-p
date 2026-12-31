import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ocr_models.dart';
import 'ocr_storage.dart';

enum OcrTaskPriority {
  manualForce(0),
  manualNormal(1),
  autoVisible(2),
  autoPreload(3),
  chapterBatch(4);

  const OcrTaskPriority(this.rank);

  final int rank;
}

class OcrTaskIdentity {
  const OcrTaskIdentity({
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.rawIndex,
    required this.paramHash,
    required this.generation,
  });

  final String sourceKey;
  final String cid;
  final String eid;
  final int rawIndex;
  final String paramHash;
  final int generation;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is OcrTaskIdentity &&
            sourceKey == other.sourceKey &&
            cid == other.cid &&
            eid == other.eid &&
            rawIndex == other.rawIndex &&
            paramHash == other.paramHash &&
            generation == other.generation;
  }

  @override
  int get hashCode => Object.hash(
    sourceKey,
    cid,
    eid,
    rawIndex,
    paramHash,
    generation,
  );
}

class OcrTaskPausedException implements Exception {
  const OcrTaskPausedException([this.message = 'OCR task paused']);

  final String message;

  @override
  String toString() => message;
}

class OcrScheduledTask {
  const OcrScheduledTask({
    required this.identity,
    required this.priority,
    required this.bypassCache,
    required this.globalCacheEpoch,
    required this.chapterEpoch,
    required this.sequence,
    this.batchRunId,
  });

  final OcrTaskIdentity identity;
  final OcrTaskPriority priority;
  final bool bypassCache;
  final int globalCacheEpoch;
  final int chapterEpoch;
  final int sequence;
  final String? batchRunId;

  OcrScheduledTask copyWith({
    OcrTaskPriority? priority,
    bool? bypassCache,
    int? sequence,
    String? batchRunId,
    bool clearBatchRunId = false,
  }) {
    return OcrScheduledTask(
      identity: identity,
      priority: priority ?? this.priority,
      bypassCache: bypassCache ?? this.bypassCache,
      globalCacheEpoch: globalCacheEpoch,
      chapterEpoch: chapterEpoch,
      sequence: sequence ?? this.sequence,
      batchRunId: clearBatchRunId ? null : (batchRunId ?? this.batchRunId),
    );
  }
}

class OcrSchedulerContext {
  const OcrSchedulerContext({
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.paramHash,
    this.title = '',
    this.options,
  });

  final String sourceKey;
  final String cid;
  final String eid;
  final String paramHash;
  final String title;
  final OcrOptions? options;
}

class OcrDecodedPagePayload {
  const OcrDecodedPagePayload({
    required this.imageKey,
    required this.bytes,
    required this.sha256,
    required this.flutterWidth,
    required this.flutterHeight,
  });

  final String imageKey;
  final Uint8List bytes;
  final String sha256;
  final int flutterWidth;
  final int flutterHeight;
}

typedef OcrTaskCacheChecker = Future<bool> Function(OcrScheduledTask task);
typedef OcrPageDecoder =
    Future<OcrDecodedPagePayload> Function(OcrScheduledTask task);
typedef OcrPageRecognizer =
    Future<OcrDocument> Function(
      OcrScheduledTask task,
      OcrDecodedPagePayload decoded,
    );
typedef OcrDocumentCommitter =
    Future<OcrMergeOutcome> Function(
      OcrScheduledTask task,
      OcrDocument document,
      bool Function() shouldCommit,
    );
typedef OcrTaskSuccessCallback =
    void Function(OcrScheduledTask task, OcrDocument mergedDocument);
typedef OcrTaskSkippedCachedCallback = void Function(OcrScheduledTask task);
typedef OcrTaskFailureCallback =
    void Function(OcrScheduledTask task, String errorMessage);
typedef OcrTaskErrorCallback =
    void Function(OcrScheduledTask task, Object error, StackTrace stackTrace);
typedef OcrTaskLifecycleCallback = void Function(OcrScheduledTask task);
typedef OcrTaskPredicate = bool Function(OcrScheduledTask task);

typedef _OcrAutoPreloadSignature = ({
  String sourceKey,
  String cid,
  String eid,
  String paramHash,
  int generation,
  int globalEpoch,
  int chapterEpoch,
});

class OcrTaskScheduler implements OcrInvalidationListener {
  OcrTaskScheduler({
    required OcrSchedulerContext? Function() readContext,
    required bool Function() isAutoRecognizeEnabled,
    bool Function()? isAutoPreloadEnabled,
    required Set<int> Function() currentVisibleRawIndices,
    required OcrPageDecoder decodePage,
    required OcrPageRecognizer recognizePage,
    bool Function()? isMounted,
    OcrTaskCacheChecker? checkCached,
    OcrDocumentCommitter? commitDocument,
    OcrTaskSuccessCallback? onOverlayRefresh,
    OcrTaskSkippedCachedCallback? onTaskSkippedCached,
    OcrTaskSuccessCallback? onCurrentScreenNotify,
    OcrTaskFailureCallback? onTaskFailure,
    OcrTaskErrorCallback? onTaskError,
    OcrTaskLifecycleCallback? onTaskStarted,
    OcrTaskLifecycleCallback? onTaskEnterRecognize,
    OcrTaskLifecycleCallback? onTaskPausedRequeued,
    OcrTaskPredicate? canExecuteBatchTask,
  }) : _readContext = readContext,
       _isAutoRecognizeEnabled = isAutoRecognizeEnabled,
       _isAutoPreloadEnabled = isAutoPreloadEnabled ?? (() => false),
       _isMounted = isMounted ?? (() => true),
       _currentVisibleRawIndices = currentVisibleRawIndices,
       _checkCached = checkCached ?? _defaultCheckCached,
       _decodePage = decodePage,
       _recognizePage = recognizePage,
       _commitDocument = commitDocument ?? _defaultCommitDocument,
       _onOverlayRefresh = onOverlayRefresh,
       _onTaskSkippedCached = onTaskSkippedCached,
       _onCurrentScreenNotify = onCurrentScreenNotify,
       _onTaskFailure = onTaskFailure,
       _onTaskError = onTaskError,
       _onTaskStarted = onTaskStarted,
       _onTaskEnterRecognize = onTaskEnterRecognize,
       _onTaskPausedRequeued = onTaskPausedRequeued,
       _canExecuteBatchTask = canExecuteBatchTask {
    OcrStorage.registerInvalidationListener(this);
  }

  final OcrSchedulerContext? Function() _readContext;
  final bool Function() _isAutoRecognizeEnabled;
  final bool Function() _isAutoPreloadEnabled;
  final bool Function() _isMounted;
  final Set<int> Function() _currentVisibleRawIndices;
  final OcrTaskCacheChecker _checkCached;
  final OcrPageDecoder _decodePage;
  final OcrPageRecognizer _recognizePage;
  final OcrDocumentCommitter _commitDocument;
  final OcrTaskSuccessCallback? _onOverlayRefresh;
  final OcrTaskSkippedCachedCallback? _onTaskSkippedCached;
  final OcrTaskSuccessCallback? _onCurrentScreenNotify;
  final OcrTaskFailureCallback? _onTaskFailure;
  final OcrTaskErrorCallback? _onTaskError;
  final OcrTaskLifecycleCallback? _onTaskStarted;
  final OcrTaskLifecycleCallback? _onTaskEnterRecognize;
  final OcrTaskLifecycleCallback? _onTaskPausedRequeued;
  final OcrTaskPredicate? _canExecuteBatchTask;

  final List<OcrScheduledTask> _pending = <OcrScheduledTask>[];
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];
  final Set<int> _settledAutoPreloadRawIndices = <int>{};
  final Set<int> _suppressedAutoPreloadRawIndices = <int>{};
  final Set<String> _pausedBatchRunIds = <String>{};
  final List<String> _cancelledBatchRunIdOrder = <String>[];
  final Set<String> _cancelledBatchRunIds = <String>{};
  _OcrAutoPreloadSignature? _settledSignature;

  bool _isRunning = false;
  bool _disposed = false;
  int _generation = 0;
  int _sequenceCounter = 0;
  OcrScheduledTask? _inFlightTask;
  OcrScheduledTask? _inFlightDownloadTask;
  String? _inFlightDownloadBatchRunId;
  VoidCallback? _inFlightDownloadCancelCallback;
  bool _inFlightEnteredRecognize = false;

  int get generation => _generation;
  bool get isRunning => _isRunning;
  bool get isDisposed => _disposed;
  int get pendingCount => _pending.length;
  OcrScheduledTask? get inFlightTask => _inFlightTask;
  List<OcrScheduledTask> get pendingTasks => List.unmodifiable(_pending);
  bool isBatchPaused(String? batchRunId) =>
      batchRunId != null && _pausedBatchRunIds.contains(batchRunId);
  bool isBatchCancelled(String? batchRunId) =>
      batchRunId != null && _cancelledBatchRunIds.contains(batchRunId);
  @visibleForTesting
  Set<int> get debugSettledAutoPreloadRawIndices =>
      Set.unmodifiable(_settledAutoPreloadRawIndices);
  @visibleForTesting
  Set<int> get debugSuppressedAutoPreloadRawIndices =>
      Set.unmodifiable(_suppressedAutoPreloadRawIndices);

  static Future<bool> _defaultCheckCached(OcrScheduledTask task) {
    return OcrStorage.hasExactCachedPage(
      sourceKey: task.identity.sourceKey,
      cid: task.identity.cid,
      eid: task.identity.eid,
      paramHash: task.identity.paramHash,
      rawIndex: task.identity.rawIndex,
    );
  }

  static Future<OcrMergeOutcome> _defaultCommitDocument(
    OcrScheduledTask task,
    OcrDocument document,
    bool Function() shouldCommit,
  ) {
    return OcrStorage.commitRecognizedChapterDocument(
      sourceKey: task.identity.sourceKey,
      cid: task.identity.cid,
      eid: task.identity.eid,
      paramHash: task.identity.paramHash,
      expectedGlobalEpoch: task.globalCacheEpoch,
      expectedChapterEpoch: task.chapterEpoch,
      newDocument: document,
      shouldCommit: shouldCommit,
    );
  }

  void scheduleAutoVisiblePages(Iterable<int> rawIndices) {
    if (_disposed) return;
    final ctx = _readContext();
    if (ctx == null) return;

    if (!_isAutoRecognizeEnabled()) {
      _demoteOrRemovePendingAutoTasks(
        (task) => task.priority == OcrTaskPriority.autoVisible,
      );
      return;
    }

    final orderedUnique = _deduplicateRawIndices(rawIndices);
    final visibleSet = orderedUnique.toSet();
    _demoteOrRemovePendingAutoTasks(
      (task) =>
          task.priority == OcrTaskPriority.autoVisible &&
          !visibleSet.contains(task.identity.rawIndex),
    );

    if (orderedUnique.isEmpty) return;

    final globalEpoch = OcrStorage.globalCacheEpoch;
    final chapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );

    for (final rawIndex in orderedUnique) {
      _enqueuePendingTask(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: _generation,
          ),
          priority: OcrTaskPriority.autoVisible,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: ++_sequenceCounter,
        ),
      );
    }

    _ensurePump();
  }

  void reconcileAutoTasks({
    required Iterable<int> visibleRawIndices,
    required Iterable<int> preloadRawIndices,
    Set<int>? preloadWindowRawIndices,
  }) {
    if (_disposed) return;
    final ctx = _readContext();
    if (ctx == null) return;
    _syncSettledSignature(ctx);

    final autoVisibleEnabled = _isAutoRecognizeEnabled();
    final autoPreloadEnabled = _isAutoPreloadEnabled();

    final visibleOrdered = autoVisibleEnabled
        ? _deduplicateRawIndices(visibleRawIndices)
        : const <int>[];
    final visibleSet = visibleOrdered.toSet();

    final preloadOrdered = autoPreloadEnabled
        ? _deduplicateRawIndices(
            preloadRawIndices,
          ).where((rawIndex) => !visibleSet.contains(rawIndex)).toList()
        : const <int>[];
    final preloadSet = preloadOrdered.toSet();

    if (!autoPreloadEnabled) {
      _suppressedAutoPreloadRawIndices.clear();
    } else {
      final activeWindow = preloadWindowRawIndices ?? preloadSet;
      _suppressedAutoPreloadRawIndices.removeWhere(
        (rawIndex) => !activeWindow.contains(rawIndex),
      );
    }

    final retained = <OcrScheduledTask>[];
    for (final task in _pending) {
      if (task.priority == OcrTaskPriority.manualForce ||
          task.priority == OcrTaskPriority.manualNormal ||
          task.priority == OcrTaskPriority.chapterBatch) {
        retained.add(task);
        continue;
      }

      final rawIndex = task.identity.rawIndex;
      if (task.priority == OcrTaskPriority.autoVisible) {
        if (visibleSet.contains(rawIndex)) {
          retained.add(task);
        } else if (preloadSet.contains(rawIndex) &&
            !_settledAutoPreloadRawIndices.contains(rawIndex) &&
            !_suppressedAutoPreloadRawIndices.contains(rawIndex)) {
          retained.add(
            task.copyWith(
              priority: OcrTaskPriority.autoPreload,
              sequence: ++_sequenceCounter,
            ),
          );
        } else if (task.batchRunId != null &&
            !isBatchCancelled(task.batchRunId)) {
          retained.add(
            task.copyWith(priority: OcrTaskPriority.chapterBatch),
          );
        }
        continue;
      }

      if (task.priority == OcrTaskPriority.autoPreload) {
        if (visibleSet.contains(rawIndex)) {
          retained.add(
            task.copyWith(
              priority: OcrTaskPriority.autoVisible,
              sequence: ++_sequenceCounter,
            ),
          );
        } else if (preloadSet.contains(rawIndex) &&
            !_settledAutoPreloadRawIndices.contains(rawIndex) &&
            !_suppressedAutoPreloadRawIndices.contains(rawIndex)) {
          retained.add(task);
        } else if (task.batchRunId != null &&
            !isBatchCancelled(task.batchRunId)) {
          retained.add(
            task.copyWith(priority: OcrTaskPriority.chapterBatch),
          );
        }
      }
    }
    _pending
      ..clear()
      ..addAll(retained);

    if (visibleOrdered.isEmpty && preloadOrdered.isEmpty) {
      if (_hasEligiblePendingTask) {
        _ensurePump();
      }
      return;
    }

    final globalEpoch = OcrStorage.globalCacheEpoch;
    final chapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );

    for (final rawIndex in visibleOrdered) {
      _enqueuePendingTask(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: _generation,
          ),
          priority: OcrTaskPriority.autoVisible,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: ++_sequenceCounter,
        ),
      );
    }

    for (final rawIndex in preloadOrdered) {
      if (_settledAutoPreloadRawIndices.contains(rawIndex) ||
          _suppressedAutoPreloadRawIndices.contains(rawIndex)) {
        continue;
      }
      _enqueuePendingTask(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: _generation,
          ),
          priority: OcrTaskPriority.autoPreload,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: ++_sequenceCounter,
        ),
      );
    }

    _ensurePump();
  }

  void resetAutoPreloadState() {
    if (_disposed) return;
    _settledAutoPreloadRawIndices.clear();
    _suppressedAutoPreloadRawIndices.clear();
    _settledSignature = null;
  }

  void scheduleManualPages(
    Iterable<int> rawIndices, {
    bool force = false,
  }) {
    if (_disposed) return;
    final ctx = _readContext();
    if (ctx == null) return;

    final orderedUnique = _deduplicateRawIndices(rawIndices);
    if (orderedUnique.isEmpty) return;

    final priority = force
        ? OcrTaskPriority.manualForce
        : OcrTaskPriority.manualNormal;
    final globalEpoch = OcrStorage.globalCacheEpoch;
    final chapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );

    for (final rawIndex in orderedUnique) {
      _enqueuePendingTask(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: _generation,
          ),
          priority: priority,
          bypassCache: force,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: ++_sequenceCounter,
        ),
      );
    }

    _ensurePump();
  }

  void scheduleChapterBatchPages(
    Iterable<int> rawIndices, {
    required String batchRunId,
    bool startPaused = false,
  }) {
    if (_disposed || batchRunId.isEmpty) return;
    if (_cancelledBatchRunIds.contains(batchRunId)) return;
    final ctx = _readContext();
    if (ctx == null) return;

    final orderedUnique = _deduplicateRawIndices(rawIndices);
    if (orderedUnique.isEmpty) return;

    if (startPaused) {
      _pausedBatchRunIds.add(batchRunId);
    } else {
      _pausedBatchRunIds.remove(batchRunId);
    }

    final globalEpoch = OcrStorage.globalCacheEpoch;
    final chapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );

    for (final rawIndex in orderedUnique) {
      _enqueuePendingTask(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: _generation,
          ),
          priority: OcrTaskPriority.chapterBatch,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: ++_sequenceCounter,
          batchRunId: batchRunId,
        ),
      );
    }

    _ensurePump();
  }

  void pauseChapterBatch(String batchRunId) {
    if (_disposed || batchRunId.isEmpty) return;
    if (_cancelledBatchRunIds.contains(batchRunId)) return;
    _pausedBatchRunIds.add(batchRunId);
    if (!_inFlightEnteredRecognize &&
        _inFlightDownloadTask != null &&
        _inFlightDownloadTask!.priority == OcrTaskPriority.chapterBatch &&
        _inFlightDownloadBatchRunId == batchRunId) {
      final cancelCallback = _inFlightDownloadCancelCallback;
      _clearDownloadCancelSlot();
      cancelCallback?.call();
    }
  }

  void resumeChapterBatch(String batchRunId) {
    if (_disposed || batchRunId.isEmpty) return;
    if (_cancelledBatchRunIds.contains(batchRunId)) return;
    _pausedBatchRunIds.remove(batchRunId);
    _ensurePump();
  }

  void cancelChapterBatch(String batchRunId) {
    if (batchRunId.isEmpty) return;
    _pausedBatchRunIds.remove(batchRunId);
    _recordCancelledBatchRunId(batchRunId);
    for (var i = _pending.length - 1; i >= 0; i--) {
      final task = _pending[i];
      if (task.batchRunId != batchRunId) continue;
      if (task.priority == OcrTaskPriority.chapterBatch) {
        _pending.removeAt(i);
      } else {
        _pending[i] = task.copyWith(clearBatchRunId: true);
      }
    }
    if (!_inFlightEnteredRecognize &&
        _inFlightDownloadBatchRunId == batchRunId) {
      final cancelCallback = _inFlightDownloadCancelCallback;
      _clearDownloadCancelSlot();
      cancelCallback?.call();
    }
    if (!_isRunning && !_hasEligiblePendingTask) {
      _notifyIdleWaiters();
    }
  }

  void registerInFlightDownloadCancel(
    OcrScheduledTask task,
    VoidCallback cancelCallback,
  ) {
    if (_disposed ||
        _inFlightEnteredRecognize ||
        !_matchesInFlightTask(task) ||
        !canPersist(task) ||
        isBatchCancelled(task.batchRunId) ||
        (task.priority == OcrTaskPriority.chapterBatch &&
            isBatchPaused(task.batchRunId))) {
      cancelCallback();
      return;
    }
    _inFlightDownloadTask = task;
    _inFlightDownloadBatchRunId = task.batchRunId;
    _inFlightDownloadCancelCallback = cancelCallback;
  }

  void clearInFlightDownloadCancel(OcrScheduledTask task) {
    if (_inFlightDownloadTask == null) return;
    if (_inFlightDownloadTask!.identity == task.identity &&
        _inFlightDownloadTask!.sequence == task.sequence &&
        _inFlightDownloadTask!.batchRunId == task.batchRunId) {
      _clearDownloadCancelSlot();
    }
  }

  void invalidateContext() {
    if (_disposed) return;
    _generation++;
    _invalidateActiveBatches();
    _pending.clear();
    _clearSettledAndSuppressed();
    if (!_isRunning) {
      _notifyIdleWaiters();
    }
  }

  @override
  void onGlobalCacheCleared(int newGlobalEpoch) {
    if (_disposed) return;
    _generation++;
    _invalidateActiveBatches();
    _pending.clear();
    _clearSettledAndSuppressed();
    if (!_isRunning) {
      _notifyIdleWaiters();
    }
  }

  @override
  void onChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) {
    if (_disposed) return;
    final ctx = _readContext();
    if (ctx == null) return;
    if (ctx.sourceKey == sourceKey && ctx.cid == cid && ctx.eid == eid) {
      _generation++;
      _invalidateActiveBatches();
      _pending.clear();
      _clearSettledAndSuppressed();
      if (!_isRunning) {
        _notifyIdleWaiters();
      }
    }
  }

  bool canPersist(OcrScheduledTask task) {
    if (_disposed) return false;
    if (task.identity.generation != _generation) return false;
    if (task.globalCacheEpoch != OcrStorage.globalCacheEpoch) return false;
    final currentChapterEpoch = OcrStorage.chapterEpochFor(
      task.identity.sourceKey,
      task.identity.cid,
      task.identity.eid,
    );
    if (task.chapterEpoch != currentChapterEpoch) return false;
    final ctx = _readContext();
    if (ctx == null) return false;
    return ctx.sourceKey == task.identity.sourceKey &&
        ctx.cid == task.identity.cid &&
        ctx.eid == task.identity.eid &&
        ctx.paramHash == task.identity.paramHash;
  }

  bool canRefreshOverlay(OcrScheduledTask task) =>
      canPersist(task) && _isMounted();

  bool canNotifyCurrentScreen(OcrScheduledTask task) =>
      canRefreshOverlay(task) &&
      _currentVisibleRawIndices().contains(task.identity.rawIndex);

  Future<void> waitForIdle() {
    if (!_isRunning && !_hasEligiblePendingTask) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _idleWaiters.add(completer);
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _invalidateActiveBatches();
    _pending.clear();
    _clearSettledAndSuppressed();
    OcrStorage.unregisterInvalidationListener(this);
    if (!_isRunning) {
      _notifyIdleWaiters();
    }
  }

  bool get _hasEligiblePendingTask {
    for (final task in _pending) {
      if (!_isTaskPaused(task)) {
        return true;
      }
    }
    return false;
  }

  bool _isTaskPaused(OcrScheduledTask task) =>
      task.priority == OcrTaskPriority.chapterBatch &&
      isBatchPaused(task.batchRunId);

  bool _isTaskBatchCancelled(OcrScheduledTask task) =>
      isBatchCancelled(task.batchRunId);

  bool _matchesInFlightTask(OcrScheduledTask task) {
    final current = _inFlightTask;
    if (current == null) return false;
    return current.identity == task.identity &&
        current.sequence == task.sequence &&
        current.batchRunId == task.batchRunId;
  }

  void _clearDownloadCancelSlot() {
    _inFlightDownloadTask = null;
    _inFlightDownloadBatchRunId = null;
    _inFlightDownloadCancelCallback = null;
  }

  void _recordCancelledBatchRunId(String batchRunId) {
    if (_cancelledBatchRunIds.add(batchRunId)) {
      _cancelledBatchRunIdOrder.add(batchRunId);
      while (_cancelledBatchRunIdOrder.length > 256) {
        final oldest = _cancelledBatchRunIdOrder.removeAt(0);
        _cancelledBatchRunIds.remove(oldest);
      }
    }
  }

  void _invalidateActiveBatches() {
    for (final id in _pausedBatchRunIds) {
      _recordCancelledBatchRunId(id);
    }
    _pausedBatchRunIds.clear();
    for (final task in _pending) {
      if (task.batchRunId != null) {
        _recordCancelledBatchRunId(task.batchRunId!);
      }
    }
    final inFlightBatchId = _inFlightTask?.batchRunId;
    if (inFlightBatchId != null) {
      _recordCancelledBatchRunId(inFlightBatchId);
    }
    if (!_inFlightEnteredRecognize && _inFlightDownloadCancelCallback != null) {
      final cancelCallback = _inFlightDownloadCancelCallback;
      _clearDownloadCancelSlot();
      cancelCallback?.call();
    } else {
      _clearDownloadCancelSlot();
    }
  }

  void _demoteOrRemovePendingAutoTasks(
    bool Function(OcrScheduledTask task) shouldMatch,
  ) {
    for (var i = _pending.length - 1; i >= 0; i--) {
      final task = _pending[i];
      if (!shouldMatch(task)) continue;
      if (task.batchRunId != null && !isBatchCancelled(task.batchRunId)) {
        _pending[i] = task.copyWith(priority: OcrTaskPriority.chapterBatch);
      } else {
        _pending.removeAt(i);
      }
    }
  }

  void _clearSettledAndSuppressed() {
    _settledAutoPreloadRawIndices.clear();
    _suppressedAutoPreloadRawIndices.clear();
    _settledSignature = null;
  }

  _OcrAutoPreloadSignature _signatureForContext(OcrSchedulerContext ctx) => (
    sourceKey: ctx.sourceKey,
    cid: ctx.cid,
    eid: ctx.eid,
    paramHash: ctx.paramHash,
    generation: _generation,
    globalEpoch: OcrStorage.globalCacheEpoch,
    chapterEpoch: OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid),
  );

  void _syncSettledSignature(OcrSchedulerContext ctx) {
    final next = _signatureForContext(ctx);
    if (_settledSignature != next) {
      _settledSignature = next;
      _settledAutoPreloadRawIndices.clear();
      _suppressedAutoPreloadRawIndices.clear();
    }
  }

  bool _taskMatchesCurrentSettledContext(OcrScheduledTask task) {
    if (!canPersist(task)) return false;
    final ctx = _readContext();
    if (ctx == null) return false;
    _syncSettledSignature(ctx);
    final sig = _settledSignature;
    return sig != null &&
        sig.sourceKey == task.identity.sourceKey &&
        sig.cid == task.identity.cid &&
        sig.eid == task.identity.eid &&
        sig.paramHash == task.identity.paramHash &&
        sig.generation == task.identity.generation &&
        sig.globalEpoch == task.globalCacheEpoch &&
        sig.chapterEpoch == task.chapterEpoch;
  }

  void _markRawIndexSettledIfCurrent(OcrScheduledTask task) {
    if (!_taskMatchesCurrentSettledContext(task)) return;
    _suppressedAutoPreloadRawIndices.remove(task.identity.rawIndex);
    _settledAutoPreloadRawIndices.add(task.identity.rawIndex);
  }

  void _markRawIndexSuppressedIfCurrent(OcrScheduledTask task) {
    if (task.priority != OcrTaskPriority.autoPreload) return;
    if (!_taskMatchesCurrentSettledContext(task)) return;
    if (_settledAutoPreloadRawIndices.contains(task.identity.rawIndex)) return;
    _suppressedAutoPreloadRawIndices.add(task.identity.rawIndex);
  }

  List<int> _deduplicateRawIndices(Iterable<int> rawIndices) {
    final orderedUnique = <int>[];
    final seen = <int>{};
    for (final rawIndex in rawIndices) {
      if (rawIndex < 0) continue;
      if (seen.add(rawIndex)) {
        orderedUnique.add(rawIndex);
      }
    }
    return orderedUnique;
  }

  bool _sameTaskSlot(OcrScheduledTask a, OcrScheduledTask b) =>
      a.identity == b.identity &&
      a.globalCacheEpoch == b.globalCacheEpoch &&
      a.chapterEpoch == b.chapterEpoch;

  /// Deduplication applies strictly to the pending queue so an in-flight task
  /// never swallows a newer `manualForce` request for the same page.
  void _enqueuePendingTask(OcrScheduledTask candidate) {
    int existingIndex = -1;
    if (candidate.batchRunId != null) {
      existingIndex = _pending.indexWhere(
        (existing) =>
            _sameTaskSlot(existing, candidate) &&
            existing.batchRunId == candidate.batchRunId,
      );
    } else {
      existingIndex = _pending.indexWhere(
        (existing) =>
            _sameTaskSlot(existing, candidate) && existing.batchRunId == null,
      );
      if (existingIndex < 0) {
        existingIndex = _pending.indexWhere(
          (existing) =>
              _sameTaskSlot(existing, candidate) &&
              existing.batchRunId != null &&
              !isBatchPaused(existing.batchRunId) &&
              !isBatchCancelled(existing.batchRunId),
        );
      }
    }

    if (existingIndex < 0) {
      _pending.add(candidate);
      return;
    }

    final existing = _pending[existingIndex];
    final shouldUpgrade =
        candidate.priority.rank < existing.priority.rank ||
        (candidate.bypassCache && !existing.bypassCache);
    if (shouldUpgrade) {
      _pending[existingIndex] = existing.copyWith(
        priority: candidate.priority.rank < existing.priority.rank
            ? candidate.priority
            : existing.priority,
        bypassCache: candidate.bypassCache || existing.bypassCache,
        sequence: candidate.sequence,
        batchRunId: existing.batchRunId ?? candidate.batchRunId,
      );
    } else if (existing.priority == OcrTaskPriority.autoVisible &&
        candidate.priority == OcrTaskPriority.autoVisible) {
      _pending[existingIndex] = existing.copyWith(
        sequence: candidate.sequence,
      );
    }
  }

  OcrScheduledTask _popNextTask() {
    var bestIndex = -1;
    for (var i = 0; i < _pending.length; i++) {
      final candidate = _pending[i];
      if (_isTaskPaused(candidate)) continue;
      if (bestIndex < 0) {
        bestIndex = i;
        continue;
      }
      final currentBest = _pending[bestIndex];
      if (candidate.priority.rank < currentBest.priority.rank ||
          (candidate.priority.rank == currentBest.priority.rank &&
              candidate.sequence < currentBest.sequence)) {
        bestIndex = i;
      }
    }
    return _pending.removeAt(bestIndex);
  }

  void _ensurePump() {
    if (_isRunning || _disposed || !_hasEligiblePendingTask) return;
    _isRunning = true;
    unawaited(_pump());
  }

  Future<void> _pump() async {
    try {
      while (!_disposed && _hasEligiblePendingTask) {
        final task = _popNextTask();
        _inFlightTask = task;
        _inFlightEnteredRecognize = false;
        _clearDownloadCancelSlot();
        try {
          await _executeTask(task);
        } catch (error, stackTrace) {
          final activeTask = _inFlightTask ?? task;
          if (error is OcrTaskPausedException &&
              activeTask.priority == OcrTaskPriority.chapterBatch &&
              activeTask.batchRunId != null &&
              canPersist(activeTask) &&
              !_isTaskBatchCancelled(activeTask)) {
            _requeuePausedBatchTask(activeTask);
          } else {
            _markRawIndexSuppressedIfCurrent(activeTask);
            if (canRefreshOverlay(activeTask) &&
                !_isTaskBatchCancelled(activeTask)) {
              _onTaskError?.call(activeTask, error, stackTrace);
            }
          }
        } finally {
          _clearDownloadCancelSlot();
          _inFlightEnteredRecognize = false;
          _inFlightTask = null;
        }
      }
    } finally {
      _clearDownloadCancelSlot();
      _inFlightEnteredRecognize = false;
      _inFlightTask = null;
      _isRunning = false;
      if (!_disposed && _hasEligiblePendingTask) {
        _ensurePump();
      } else {
        _notifyIdleWaiters();
      }
    }
  }

  void _requeuePausedBatchTask(OcrScheduledTask task) {
    final batchTask = task.priority == OcrTaskPriority.chapterBatch
        ? task
        : task.copyWith(priority: OcrTaskPriority.chapterBatch);
    _enqueuePendingTask(batchTask);
    if (canRefreshOverlay(batchTask)) {
      _onTaskPausedRequeued?.call(batchTask);
    }
  }

  bool _canContinueTask(OcrScheduledTask task) {
    if (!canPersist(task) || _isTaskBatchCancelled(task)) {
      return false;
    }
    final batchGate = _canExecuteBatchTask;
    if (batchGate != null && !batchGate(task)) {
      return false;
    }
    return true;
  }

  Future<void> _executeTask(OcrScheduledTask task) async {
    var effectiveTask = task;
    if (!_canContinueTask(effectiveTask)) return;
    if (effectiveTask.priority == OcrTaskPriority.autoVisible &&
        !_isAutoRecognizeEnabled()) {
      if (effectiveTask.batchRunId != null) {
        effectiveTask = effectiveTask.copyWith(
          priority: OcrTaskPriority.chapterBatch,
        );
        _inFlightTask = effectiveTask;
      } else {
        return;
      }
    }
    if (effectiveTask.priority == OcrTaskPriority.autoPreload &&
        !_isAutoPreloadEnabled()) {
      if (effectiveTask.batchRunId != null) {
        effectiveTask = effectiveTask.copyWith(
          priority: OcrTaskPriority.chapterBatch,
        );
        _inFlightTask = effectiveTask;
      } else {
        return;
      }
    }

    if (_isTaskPaused(effectiveTask)) {
      _enqueuePendingTask(effectiveTask);
      return;
    }

    if (canRefreshOverlay(effectiveTask)) {
      _onTaskStarted?.call(effectiveTask);
    }

    if (!effectiveTask.bypassCache) {
      final cached = await _checkCached(effectiveTask);
      if (!_canContinueTask(effectiveTask)) return;
      if (cached) {
        _markRawIndexSettledIfCurrent(effectiveTask);
        if (canRefreshOverlay(effectiveTask)) {
          _onTaskSkippedCached?.call(effectiveTask);
        }
        return;
      }
      if (_isTaskPaused(effectiveTask)) {
        _requeuePausedBatchTask(effectiveTask);
        return;
      }
    }

    final decoded = await _decodePage(effectiveTask);
    if (!_canContinueTask(effectiveTask)) return;
    if (_isTaskPaused(effectiveTask)) {
      _requeuePausedBatchTask(effectiveTask);
      return;
    }

    _inFlightEnteredRecognize = true;
    _clearDownloadCancelSlot();
    if (canRefreshOverlay(effectiveTask)) {
      _onTaskEnterRecognize?.call(effectiveTask);
    }
    final recognizedDoc = await _recognizePage(effectiveTask, decoded);
    if (!_canContinueTask(effectiveTask)) return;

    final outcome = await _commitDocument(
      effectiveTask,
      recognizedDoc,
      () => _canContinueTask(effectiveTask),
    );
    if (!_canContinueTask(effectiveTask)) return;
    if (outcome.error != null || outcome.document == null) {
      _markRawIndexSuppressedIfCurrent(effectiveTask);
      if (canRefreshOverlay(effectiveTask)) {
        _onTaskFailure?.call(effectiveTask, outcome.error ?? 'OCR 合并失败');
      }
      return;
    }

    _markRawIndexSettledIfCurrent(effectiveTask);
    final mergedDoc = outcome.document!;
    if (canRefreshOverlay(effectiveTask)) {
      _onOverlayRefresh?.call(effectiveTask, mergedDoc);
    }
    if (canNotifyCurrentScreen(effectiveTask)) {
      _onCurrentScreenNotify?.call(effectiveTask, mergedDoc);
    }
  }

  void _notifyIdleWaiters() {
    if (_idleWaiters.isEmpty) return;
    final waiters = List<Completer<void>>.of(_idleWaiters);
    _idleWaiters.clear();
    for (final completer in waiters) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }
}
