part of 'reader.dart';

typedef OcrSheetContextReader = OcrSchedulerContext Function();
typedef OcrSheetSelectChapter =
    Future<OcrSelection?> Function({
      required String sourceKey,
      required String cid,
      required String eid,
      required String paramHash,
    });
typedef OcrSheetPageSizeLoader = Future<Size?> Function(OcrPage page);

List<int> extractOrderedUniqueRawIndicesFromScreens(
  Iterable<DisplayScreen> screens, {
  required int totalImages,
}) {
  if (totalImages <= 0) return const <int>[];
  final ordered = <int>[];
  final seen = <int>{};
  for (final screen in screens) {
    for (final fragment in screen.fragments) {
      final rawIndex = fragment.rawImageIndex;
      if (rawIndex < 0 || rawIndex >= totalImages) continue;
      if (seen.add(rawIndex)) {
        ordered.add(rawIndex);
      }
    }
  }
  return ordered;
}

class _OcrManualBatchState {
  _OcrManualBatchState({
    required this.batchId,
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.paramHash,
    required this.generation,
    required this.globalEpoch,
    required this.chapterEpoch,
    required this.language,
    required this.isForce,
    required Set<int> pendingRawIndices,
  }) : pendingRawIndices = Set<int>.of(pendingRawIndices);

  final int batchId;
  final String sourceKey;
  final String cid;
  final String eid;
  final String paramHash;
  final int generation;
  final int globalEpoch;
  final int chapterEpoch;
  final String language;
  final bool isForce;
  final Set<int> pendingRawIndices;
  final Completer<void> completer = Completer<void>();

  int totalElapsed = 0;
  int totalLines = 0;
  int recognizedCount = 0;
  int cachedHitCount = 0;
  bool dimensionMismatch = false;
  String? errorMessage;

  bool matchesTask(OcrScheduledTask task) {
    final matchesPriority = isForce
        ? task.priority == OcrTaskPriority.manualForce
        : (task.priority == OcrTaskPriority.manualNormal ||
              task.priority == OcrTaskPriority.manualForce);
    return matchesPriority &&
        task.identity.sourceKey == sourceKey &&
        task.identity.cid == cid &&
        task.identity.eid == eid &&
        task.identity.paramHash == paramHash &&
        task.identity.generation == generation &&
        task.globalCacheEpoch == globalEpoch &&
        task.chapterEpoch == chapterEpoch;
  }
}

int _ocrManualBatchSequence = 0;

enum OcrChapterBatchStatus {
  idle,
  scanning,
  running,
  paused,
  completed,
  completedWithErrors,
  cancelled,
}

enum OcrChapterBatchPageStatus {
  pending,
  running,
  succeeded,
  cachedSkipped,
  failed,
}

class OcrChapterBatchPageState {
  const OcrChapterBatchPageState({
    required this.rawIndex,
    required this.imageKey,
    required this.status,
    this.errorMessage,
    this.elapsedMs = 0,
    this.lineCount = 0,
  });

  final int rawIndex;
  int get pageNumber => rawIndex + 1;
  final String imageKey;
  final OcrChapterBatchPageStatus status;
  final String? errorMessage;
  final int elapsedMs;
  final int lineCount;

  OcrChapterBatchPageState copyWith({
    OcrChapterBatchPageStatus? status,
    String? errorMessage,
    bool clearErrorMessage = false,
    int? elapsedMs,
    int? lineCount,
  }) {
    return OcrChapterBatchPageState(
      rawIndex: rawIndex,
      imageKey: imageKey,
      status: status ?? this.status,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      elapsedMs: elapsedMs ?? this.elapsedMs,
      lineCount: lineCount ?? this.lineCount,
    );
  }
}

class OcrChapterBatchSnapshot {
  const OcrChapterBatchSnapshot({
    required this.batchRunId,
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.paramHash,
    required this.generation,
    required this.globalCacheEpoch,
    required this.chapterEpoch,
    required this.chapterImagesVersion,
    required this.imageKeys,
  });

  final String batchRunId;
  final String sourceKey;
  final String cid;
  final String eid;
  final String paramHash;
  final int generation;
  final int globalCacheEpoch;
  final int chapterEpoch;
  final int chapterImagesVersion;
  final List<String> imageKeys;

  int get totalRawPages => imageKeys.length;
}

typedef OcrChapterBatchCachedReader =
    Future<Set<int>> Function({
      required OcrSchedulerContext ctx,
      required List<String> imageKeys,
      required int generation,
      required int globalEpoch,
      required int chapterEpoch,
    });

class _OcrBatchCancelledException implements Exception {
  const _OcrBatchCancelledException();

  @override
  String toString() => 'OCR chapter batch cancelled';
}

class _OcrChapterBatchRun {
  _OcrChapterBatchRun({required this.snapshot, required this.pages});

  final OcrChapterBatchSnapshot snapshot;
  final List<OcrChapterBatchPageState> pages;
  OcrChapterBatchStatus status = OcrChapterBatchStatus.scanning;
  bool pauseRequested = false;
  bool isCancelled = false;
  bool isScanningAsync = false;
  bool staleFromContextChange = false;
  int scanToken = 0;

  bool get isActive =>
      status == OcrChapterBatchStatus.scanning ||
      status == OcrChapterBatchStatus.running ||
      status == OcrChapterBatchStatus.paused;
}

class OcrChapterBatchController extends ChangeNotifier {
  OcrChapterBatchController({
    required OcrTaskScheduler scheduler,
    required OcrSchedulerContext? Function() readContext,
    required List<String>? Function() readImages,
    required int Function() readChapterImagesVersion,
    required bool Function() isChapterReady,
    required bool Function() isEngineAvailable,
    bool Function()? isMounted,
    OcrChapterBatchCachedReader? readCachedRawIndices,
    void Function(String message)? onNotifyMessage,
  }) : _scheduler = scheduler,
       _readContext = readContext,
       _readImages = readImages,
       _readChapterImagesVersion = readChapterImagesVersion,
       _isChapterReady = isChapterReady,
       _isEngineAvailable = isEngineAvailable,
       _isMounted = isMounted ?? (() => true),
       _readCachedRawIndices =
           readCachedRawIndices ?? _defaultReadCachedRawIndices,
       _onNotifyMessage = onNotifyMessage;

  final OcrTaskScheduler _scheduler;
  final OcrSchedulerContext? Function() _readContext;
  final List<String>? Function() _readImages;
  final int Function() _readChapterImagesVersion;
  final bool Function() _isChapterReady;
  final bool Function() _isEngineAvailable;
  final bool Function() _isMounted;
  final OcrChapterBatchCachedReader _readCachedRawIndices;
  final void Function(String message)? _onNotifyMessage;

  int _batchRunSequence = 0;
  int _deferredNotifyToken = 0;
  bool _disposed = false;
  bool _dismissed = false;
  _OcrChapterBatchRun? _activeRun;

  static Future<Set<int>> _defaultReadCachedRawIndices({
    required OcrSchedulerContext ctx,
    required List<String> imageKeys,
    required int generation,
    required int globalEpoch,
    required int chapterEpoch,
  }) async {
    final doc = await OcrStorage.readExactPageDocument(
      sourceKey: ctx.sourceKey,
      cid: ctx.cid,
      eid: ctx.eid,
      paramHash: ctx.paramHash,
    );
    if (doc == null) return const <int>{};
    final cached = <int>{};
    for (final chapter in doc.chapters) {
      if (chapter.eid != ctx.eid) continue;
      for (final page in chapter.pages) {
        if (page.rawIndex >= 0 && page.rawIndex < imageKeys.length) {
          cached.add(page.rawIndex);
        }
      }
    }
    return cached;
  }

  bool get isDisposed => _disposed;
  OcrChapterBatchStatus get status =>
      _activeRun?.status ?? OcrChapterBatchStatus.idle;
  String? get batchRunId => _activeRun?.snapshot.batchRunId;
  OcrChapterBatchSnapshot? get snapshot => _activeRun?.snapshot;
  List<OcrChapterBatchPageState> get pages => _activeRun == null
      ? const <OcrChapterBatchPageState>[]
      : List<OcrChapterBatchPageState>.unmodifiable(_activeRun!.pages);
  List<OcrChapterBatchPageState> get failedPages => _activeRun == null
      ? const <OcrChapterBatchPageState>[]
      : List<OcrChapterBatchPageState>.unmodifiable(
          _activeRun!.pages.where(
            (page) => page.status == OcrChapterBatchPageStatus.failed,
          ),
        );

  int get totalCount => _activeRun?.pages.length ?? 0;
  int get succeededCount => _countByStatus(OcrChapterBatchPageStatus.succeeded);
  int get cachedSkippedCount =>
      _countByStatus(OcrChapterBatchPageStatus.cachedSkipped);
  int get failedCount => _countByStatus(OcrChapterBatchPageStatus.failed);
  int get runningCount => _countByStatus(OcrChapterBatchPageStatus.running);
  int get pendingCount => _countByStatus(OcrChapterBatchPageStatus.pending);
  int get remainingCount => pendingCount + runningCount;
  int get settledCount => succeededCount + cachedSkippedCount + failedCount;
  double get progress => totalCount <= 0 ? 0.0 : settledCount / totalCount;

  bool get isActive => _activeRun?.isActive ?? false;
  bool get canPause =>
      status == OcrChapterBatchStatus.scanning ||
      status == OcrChapterBatchStatus.running;
  bool get canResume {
    final run = _activeRun;
    return run != null &&
        !run.staleFromContextChange &&
        !run.isCancelled &&
        run.status == OcrChapterBatchStatus.paused &&
        _matchesCurrentReaderSnapshot(run);
  }

  bool get canCancel => isActive;
  bool get canRetryFailedPages {
    final run = _activeRun;
    return run != null &&
        !run.staleFromContextChange &&
        !run.isCancelled &&
        run.status == OcrChapterBatchStatus.completedWithErrors &&
        failedCount > 0 &&
        _matchesCurrentReaderSnapshot(run);
  }

  bool get isStaleFromContextChange =>
      _activeRun?.staleFromContextChange ?? false;
  bool get shouldShowStatusBanner =>
      !_dismissed &&
      !isStaleFromContextChange &&
      status != OcrChapterBatchStatus.idle;

  OcrChapterBatchPageState? pageStateAt(int rawIndex) {
    final run = _activeRun;
    if (run == null || rawIndex < 0 || rawIndex >= run.pages.length) {
      return null;
    }
    return run.pages[rawIndex];
  }

  int _countByStatus(OcrChapterBatchPageStatus target) {
    final run = _activeRun;
    if (run == null) return 0;
    var count = 0;
    for (final page in run.pages) {
      if (page.status == target) count++;
    }
    return count;
  }

  void dismissBanner() {
    if (_disposed || isActive) return;
    _dismissed = true;
    _safeNotifyListeners();
  }

  Future<void> start() async {
    if (_disposed || _scheduler.isDisposed || !_isMounted()) return;
    if (!_isEngineAvailable()) {
      _onNotifyMessage?.call('仅 iOS 可识别，可导入 JSON'.tl);
      return;
    }
    final ctx = _readContext();
    final imgs = _readImages();
    if (ctx == null || !_isChapterReady() || imgs == null || imgs.isEmpty) {
      _onNotifyMessage?.call('当前章节图片尚未加载完成'.tl);
      return;
    }
    if (OcrStorage.hasPendingClearFor(ctx.sourceKey, ctx.cid, ctx.eid)) {
      _onNotifyMessage?.call('OCR 缓存正在清理，请稍后重试'.tl);
      return;
    }

    final previous = _activeRun;
    if (previous != null && previous.isActive) {
      previous.isCancelled = true;
      _scheduler.cancelChapterBatch(previous.snapshot.batchRunId);
    }

    final batchRunId = 'batch_${++_batchRunSequence}';
    final imageKeys = List<String>.unmodifiable(imgs);
    final snapshot = OcrChapterBatchSnapshot(
      batchRunId: batchRunId,
      sourceKey: ctx.sourceKey,
      cid: ctx.cid,
      eid: ctx.eid,
      paramHash: ctx.paramHash,
      generation: _scheduler.generation,
      globalCacheEpoch: OcrStorage.globalCacheEpoch,
      chapterEpoch: OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid),
      chapterImagesVersion: _readChapterImagesVersion(),
      imageKeys: imageKeys,
    );
    final pages = List<OcrChapterBatchPageState>.generate(
      imageKeys.length,
      (i) => OcrChapterBatchPageState(
        rawIndex: i,
        imageKey: imageKeys[i],
        status: OcrChapterBatchPageStatus.pending,
      ),
    );

    final run = _OcrChapterBatchRun(snapshot: snapshot, pages: pages)
      ..isScanningAsync = true;
    final token = ++run.scanToken;
    _activeRun = run;
    _dismissed = false;
    _safeNotifyListeners();

    Set<int> cachedRawIndices;
    try {
      cachedRawIndices = await _readCachedRawIndices(
        ctx: ctx,
        imageKeys: imageKeys,
        generation: snapshot.generation,
        globalEpoch: snapshot.globalCacheEpoch,
        chapterEpoch: snapshot.chapterEpoch,
      );
    } catch (_) {
      cachedRawIndices = const <int>{};
    }

    if (identical(_activeRun, run) && run.scanToken == token) {
      run.isScanningAsync = false;
    }

    if (_disposed ||
        !identical(_activeRun, run) ||
        run.isCancelled ||
        run.scanToken != token ||
        !_matchesCurrentReaderSnapshot(run)) {
      if (!_disposed && identical(_activeRun, run) && !run.isCancelled) {
        _cancelRun(run, staleFromContextChange: true);
      }
      return;
    }

    final toEnqueue = <int>[];
    for (var i = 0; i < imageKeys.length; i++) {
      if (cachedRawIndices.contains(i)) {
        run.pages[i] = run.pages[i].copyWith(
          status: OcrChapterBatchPageStatus.cachedSkipped,
          clearErrorMessage: true,
        );
      } else {
        toEnqueue.add(i);
      }
    }

    if (toEnqueue.isEmpty) {
      run.pauseRequested = false;
      run.status = OcrChapterBatchStatus.completed;
      _safeNotifyListeners();
      return;
    }

    if (run.pauseRequested) {
      run.status = OcrChapterBatchStatus.paused;
      _safeNotifyListeners();
      _scheduler.scheduleChapterBatchPages(
        toEnqueue,
        batchRunId: batchRunId,
        startPaused: true,
      );
      return;
    }

    run.status = OcrChapterBatchStatus.running;
    _safeNotifyListeners();
    _scheduler.scheduleChapterBatchPages(toEnqueue, batchRunId: batchRunId);
  }

  void pause() {
    final run = _activeRun;
    if (_disposed || run == null || run.isCancelled) return;
    if (run.status == OcrChapterBatchStatus.scanning) {
      run.pauseRequested = true;
      run.status = OcrChapterBatchStatus.paused;
      _safeNotifyListeners();
      return;
    }
    if (run.status == OcrChapterBatchStatus.running) {
      run.pauseRequested = true;
      run.status = OcrChapterBatchStatus.paused;
      _scheduler.pauseChapterBatch(run.snapshot.batchRunId);
      _safeNotifyListeners();
    }
  }

  void resume() {
    final run = _activeRun;
    if (_disposed ||
        run == null ||
        run.isCancelled ||
        run.status != OcrChapterBatchStatus.paused) {
      return;
    }
    if (!_matchesCurrentReaderSnapshot(run)) {
      _cancelRun(run, staleFromContextChange: true);
      return;
    }
    run.pauseRequested = false;
    if (run.isScanningAsync) {
      run.status = OcrChapterBatchStatus.scanning;
      _safeNotifyListeners();
      return;
    }
    run.status = OcrChapterBatchStatus.running;
    _safeNotifyListeners();
    _scheduler.resumeChapterBatch(run.snapshot.batchRunId);
  }

  void cancel() {
    final run = _activeRun;
    if (_disposed || run == null || !run.isActive) return;
    _cancelRun(run, staleFromContextChange: false);
  }

  Future<void> retryFailedPages() async {
    final run = _activeRun;
    if (_disposed ||
        _scheduler.isDisposed ||
        !_isMounted() ||
        run == null ||
        run.isCancelled ||
        run.staleFromContextChange ||
        run.status != OcrChapterBatchStatus.completedWithErrors) {
      return;
    }
    if (!_isEngineAvailable()) {
      _onNotifyMessage?.call('仅 iOS 可识别，可导入 JSON'.tl);
      return;
    }
    if (!_matchesCurrentReaderSnapshot(run)) {
      _cancelRun(run, staleFromContextChange: true);
      return;
    }

    final failedIndices = <int>[
      for (final page in run.pages)
        if (page.status == OcrChapterBatchPageStatus.failed) page.rawIndex,
    ];
    if (failedIndices.isEmpty) return;

    final ctx = _readContext();
    if (ctx == null) return;

    run.status = OcrChapterBatchStatus.scanning;
    run.pauseRequested = false;
    run.isScanningAsync = true;
    _dismissed = false;
    final token = ++run.scanToken;
    _safeNotifyListeners();

    Set<int> cachedRawIndices;
    try {
      cachedRawIndices = await _readCachedRawIndices(
        ctx: ctx,
        imageKeys: run.snapshot.imageKeys,
        generation: run.snapshot.generation,
        globalEpoch: run.snapshot.globalCacheEpoch,
        chapterEpoch: run.snapshot.chapterEpoch,
      );
    } catch (_) {
      cachedRawIndices = const <int>{};
    }

    if (identical(_activeRun, run) && run.scanToken == token) {
      run.isScanningAsync = false;
    }

    if (_disposed ||
        !identical(_activeRun, run) ||
        run.isCancelled ||
        run.scanToken != token ||
        !_matchesCurrentReaderSnapshot(run)) {
      if (!_disposed && identical(_activeRun, run) && !run.isCancelled) {
        _cancelRun(run, staleFromContextChange: true);
      }
      return;
    }

    final toRetry = <int>[];
    for (final rawIndex in failedIndices) {
      if (cachedRawIndices.contains(rawIndex)) {
        run.pages[rawIndex] = run.pages[rawIndex].copyWith(
          status: OcrChapterBatchPageStatus.cachedSkipped,
          clearErrorMessage: true,
        );
      } else {
        run.pages[rawIndex] = run.pages[rawIndex].copyWith(
          status: OcrChapterBatchPageStatus.pending,
          clearErrorMessage: true,
        );
        toRetry.add(rawIndex);
      }
    }

    if (toRetry.isEmpty) {
      _finalizeStatusIfSettled(run);
      _safeNotifyListeners();
      return;
    }

    if (run.pauseRequested) {
      run.status = OcrChapterBatchStatus.paused;
      _safeNotifyListeners();
      _scheduler.scheduleChapterBatchPages(
        toRetry,
        batchRunId: run.snapshot.batchRunId,
        startPaused: true,
      );
      return;
    }

    run.status = OcrChapterBatchStatus.running;
    _safeNotifyListeners();
    _scheduler.scheduleChapterBatchPages(
      toRetry,
      batchRunId: run.snapshot.batchRunId,
    );
  }

  String? expectedImageKeyFor(OcrScheduledTask task) {
    final run = _activeRun;
    if (run == null ||
        task.batchRunId == null ||
        task.batchRunId != run.snapshot.batchRunId) {
      return null;
    }
    final rawIndex = task.identity.rawIndex;
    if (rawIndex < 0 || rawIndex >= run.snapshot.imageKeys.length) {
      return null;
    }
    return run.snapshot.imageKeys[rawIndex];
  }

  bool canExecuteTask(OcrScheduledTask task) {
    if (task.batchRunId == null) return true;
    final run = _activeRun;
    if (_disposed ||
        run == null ||
        run.isCancelled ||
        run.staleFromContextChange) {
      return false;
    }
    final snap = run.snapshot;
    if (task.batchRunId != snap.batchRunId) return false;
    if (task.identity.sourceKey != snap.sourceKey ||
        task.identity.cid != snap.cid ||
        task.identity.eid != snap.eid ||
        task.identity.paramHash != snap.paramHash ||
        task.identity.generation != snap.generation) {
      return false;
    }
    if (task.globalCacheEpoch != snap.globalCacheEpoch ||
        task.chapterEpoch != snap.chapterEpoch) {
      return false;
    }
    if (!_matchesCurrentReaderSnapshot(run)) return false;
    final rawIndex = task.identity.rawIndex;
    if (rawIndex < 0 || rawIndex >= snap.imageKeys.length) return false;
    final imgs = _readImages();
    if (imgs == null ||
        rawIndex >= imgs.length ||
        imgs[rawIndex] != snap.imageKeys[rawIndex]) {
      return false;
    }
    return true;
  }

  void handleTaskStarted(OcrScheduledTask task) {
    final run = _matchingActiveRunForEvent(task);
    if (run == null) return;
    final rawIndex = task.identity.rawIndex;
    final current = run.pages[rawIndex];
    if (current.status == OcrChapterBatchPageStatus.pending) {
      run.pages[rawIndex] = current.copyWith(
        status: OcrChapterBatchPageStatus.running,
        clearErrorMessage: true,
      );
      _safeNotifyListeners();
    }
  }

  void handleTaskPausedRequeued(OcrScheduledTask task) {
    final run = _matchingActiveRunForEvent(task);
    if (run == null) return;
    final rawIndex = task.identity.rawIndex;
    final current = run.pages[rawIndex];
    if (current.status == OcrChapterBatchPageStatus.running) {
      run.pages[rawIndex] = current.copyWith(
        status: OcrChapterBatchPageStatus.pending,
      );
      _safeNotifyListeners();
    }
  }

  void handleTaskSucceeded(OcrScheduledTask task, OcrDocument mergedDoc) {
    final run = _matchingActiveRunForEvent(task);
    if (run == null) return;
    final rawIndex = task.identity.rawIndex;
    final current = run.pages[rawIndex];
    if (current.status != OcrChapterBatchPageStatus.pending &&
        current.status != OcrChapterBatchPageStatus.running) {
      return;
    }
    final chapter = mergedDoc.chapters
        .where((c) => c.eid == task.identity.eid)
        .firstOrNull;
    final page = chapter?.pages
        .where((p) => p.rawIndex == rawIndex)
        .firstOrNull;
    run.pages[rawIndex] = current.copyWith(
      status: OcrChapterBatchPageStatus.succeeded,
      clearErrorMessage: true,
      elapsedMs: page?.elapsedMs ?? current.elapsedMs,
      lineCount: page?.lines.length ?? current.lineCount,
    );
    _finalizeStatusIfSettled(run);
    _safeNotifyListeners();
  }

  void handleTaskSkippedCached(OcrScheduledTask task) {
    final run = _matchingActiveRunForEvent(task);
    if (run == null) return;
    final rawIndex = task.identity.rawIndex;
    final current = run.pages[rawIndex];
    if (current.status != OcrChapterBatchPageStatus.pending &&
        current.status != OcrChapterBatchPageStatus.running) {
      return;
    }
    run.pages[rawIndex] = current.copyWith(
      status: OcrChapterBatchPageStatus.cachedSkipped,
      clearErrorMessage: true,
    );
    _finalizeStatusIfSettled(run);
    _safeNotifyListeners();
  }

  void handleTaskFailed(OcrScheduledTask task, String errorMessage) {
    final run = _matchingActiveRunForEvent(task);
    if (run == null) return;
    final rawIndex = task.identity.rawIndex;
    final current = run.pages[rawIndex];
    if (current.status != OcrChapterBatchPageStatus.pending &&
        current.status != OcrChapterBatchPageStatus.running) {
      return;
    }
    run.pages[rawIndex] = current.copyWith(
      status: OcrChapterBatchPageStatus.failed,
      errorMessage: errorMessage,
    );
    _finalizeStatusIfSettled(run);
    _safeNotifyListeners();
  }

  void invalidateForContextChange({bool deferNotify = false}) {
    final run = _activeRun;
    if (_disposed || run == null) return;
    if (run.isActive) {
      _cancelRun(run, staleFromContextChange: true, deferNotify: deferNotify);
    } else if (!run.staleFromContextChange) {
      run.staleFromContextChange = true;
      _safeNotifyListeners(deferNotify: deferNotify);
    }
  }

  void invalidateForGlobalCacheCleared(int newGlobalEpoch) {
    final run = _activeRun;
    if (_disposed || run == null) return;
    if (run.snapshot.globalCacheEpoch == newGlobalEpoch) return;
    if (run.isActive) {
      _cancelRun(run, staleFromContextChange: true);
    } else if (!run.staleFromContextChange) {
      run.staleFromContextChange = true;
      _safeNotifyListeners();
    }
  }

  void invalidateForChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) {
    final run = _activeRun;
    if (_disposed || run == null) return;
    if (run.snapshot.sourceKey != sourceKey ||
        run.snapshot.cid != cid ||
        run.snapshot.eid != eid ||
        run.snapshot.chapterEpoch == newChapterEpoch) {
      return;
    }
    if (run.isActive) {
      _cancelRun(run, staleFromContextChange: true);
    } else if (!run.staleFromContextChange) {
      run.staleFromContextChange = true;
      _safeNotifyListeners();
    }
  }

  void invalidateForImagesChanged({bool deferNotify = false}) {
    final run = _activeRun;
    if (_disposed || run == null) return;
    if (run.isActive) {
      _cancelRun(run, staleFromContextChange: true, deferNotify: deferNotify);
    } else if (!run.staleFromContextChange) {
      run.staleFromContextChange = true;
      _safeNotifyListeners(deferNotify: deferNotify);
    }
  }

  _OcrChapterBatchRun? _matchingActiveRunForEvent(OcrScheduledTask task) {
    if (_disposed) return null;
    final run = _activeRun;
    if (run == null || run.isCancelled || run.staleFromContextChange) {
      return null;
    }
    if (task.batchRunId == null || task.batchRunId != run.snapshot.batchRunId) {
      return null;
    }
    if (!canExecuteTask(task)) {
      return null;
    }
    return run;
  }

  bool _matchesCurrentReaderSnapshot(_OcrChapterBatchRun run) {
    if (_disposed || !_isMounted() || _scheduler.isDisposed) return false;
    final snap = run.snapshot;
    if (snap.generation != _scheduler.generation) return false;
    if (snap.globalCacheEpoch != OcrStorage.globalCacheEpoch) return false;
    if (snap.chapterEpoch !=
        OcrStorage.chapterEpochFor(snap.sourceKey, snap.cid, snap.eid)) {
      return false;
    }
    if (OcrStorage.hasPendingClearFor(snap.sourceKey, snap.cid, snap.eid)) {
      return false;
    }
    final ctx = _readContext();
    if (ctx == null ||
        ctx.sourceKey != snap.sourceKey ||
        ctx.cid != snap.cid ||
        ctx.eid != snap.eid ||
        ctx.paramHash != snap.paramHash) {
      return false;
    }
    if (!_isChapterReady()) return false;
    if (_readChapterImagesVersion() != snap.chapterImagesVersion) return false;
    final imgs = _readImages();
    if (imgs == null || imgs.length != snap.imageKeys.length) return false;
    for (var i = 0; i < imgs.length; i++) {
      if (imgs[i] != snap.imageKeys[i]) return false;
    }
    return true;
  }

  void _cancelRun(
    _OcrChapterBatchRun run, {
    required bool staleFromContextChange,
    bool deferNotify = false,
  }) {
    run.isCancelled = true;
    run.pauseRequested = false;
    run.isScanningAsync = false;
    if (staleFromContextChange) {
      run.staleFromContextChange = true;
    }
    if (run.isActive) {
      run.status = OcrChapterBatchStatus.cancelled;
      for (var i = 0; i < run.pages.length; i++) {
        if (run.pages[i].status == OcrChapterBatchPageStatus.running) {
          run.pages[i] = run.pages[i].copyWith(
            status: OcrChapterBatchPageStatus.pending,
          );
        }
      }
    }
    _scheduler.cancelChapterBatch(run.snapshot.batchRunId);
    _safeNotifyListeners(deferNotify: deferNotify);
  }

  void _finalizeStatusIfSettled(_OcrChapterBatchRun run) {
    if (run.isCancelled || run.staleFromContextChange) return;
    var hasRemaining = false;
    var hasFailed = false;
    for (final page in run.pages) {
      if (page.status == OcrChapterBatchPageStatus.pending ||
          page.status == OcrChapterBatchPageStatus.running) {
        hasRemaining = true;
        break;
      }
      if (page.status == OcrChapterBatchPageStatus.failed) {
        hasFailed = true;
      }
    }
    if (!hasRemaining) {
      run.pauseRequested = false;
      run.status = hasFailed
          ? OcrChapterBatchStatus.completedWithErrors
          : OcrChapterBatchStatus.completed;
    }
  }

  void _safeNotifyListeners({bool deferNotify = false}) {
    if (_disposed) return;
    if (deferNotify) {
      final token = ++_deferredNotifyToken;
      if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
        SchedulerBinding.instance.scheduleFrame();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || token != _deferredNotifyToken) return;
        notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _deferredNotifyToken++;
    final run = _activeRun;
    if (run != null && run.isActive) {
      run.isCancelled = true;
      run.pauseRequested = false;
      run.isScanningAsync = false;
      run.staleFromContextChange = true;
      run.status = OcrChapterBatchStatus.cancelled;
      _scheduler.cancelChapterBatch(run.snapshot.batchRunId);
    }
    super.dispose();
  }
}

enum _OcrClearScope { global, chapter }

class _OcrClearInvalidationEvent {
  const _OcrClearInvalidationEvent({
    required this.seq,
    required this.scope,
    required this.globalEpoch,
    required this.chapterEpoch,
    this.sourceKey,
    this.cid,
    this.eid,
  });

  final int seq;
  final _OcrClearScope scope;
  final int globalEpoch;
  final int chapterEpoch;
  final String? sourceKey;
  final String? cid;
  final String? eid;
}

class _ReaderOcrInvalidationBridge implements OcrInvalidationListener {
  _ReaderOcrInvalidationBridge(this._state);

  final ReaderState _state;
  int _nextSeq = 0;
  bool _disposed = false;
  final List<_OcrClearInvalidationEvent> _events =
      <_OcrClearInvalidationEvent>[];

  int get latestSeq => _nextSeq;
  bool get isDisposed => _disposed;

  void markDisposed() {
    _disposed = true;
    _events.clear();
  }

  void recordGlobalClear(int newGlobalEpoch) {
    _appendEvent(
      _OcrClearInvalidationEvent(
        seq: ++_nextSeq,
        scope: _OcrClearScope.global,
        globalEpoch: newGlobalEpoch,
        chapterEpoch: 0,
      ),
    );
  }

  void recordChapterClear(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) {
    _appendEvent(
      _OcrClearInvalidationEvent(
        seq: ++_nextSeq,
        scope: _OcrClearScope.chapter,
        globalEpoch: OcrStorage.globalCacheEpoch,
        chapterEpoch: newChapterEpoch,
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
      ),
    );
  }

  void _appendEvent(_OcrClearInvalidationEvent event) {
    _events.add(event);
    if (_events.length > 64) {
      _events.removeRange(0, _events.length - 64);
    }
  }

  List<_OcrClearInvalidationEvent> eventsSince(int lastSeenSeq) {
    if (_events.isEmpty || _nextSeq <= lastSeenSeq) {
      return const <_OcrClearInvalidationEvent>[];
    }
    return _events.where((e) => e.seq > lastSeenSeq).toList(growable: false);
  }

  @override
  void onGlobalCacheCleared(int newGlobalEpoch) {
    if (_disposed) return;
    _state._handleExternalGlobalCacheCleared(newGlobalEpoch);
  }

  @override
  void onChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) {
    if (_disposed) return;
    _state._handleExternalChapterCacheCleared(
      sourceKey,
      cid,
      eid,
      newChapterEpoch,
    );
  }
}

@visibleForTesting
void Function(String message)? debugOnReaderOcrMessage;

@visibleForTesting
void Function(int rawIndex, int chapter, String eid)?
debugOnPreloadRawPageReadyForOcr;

@visibleForTesting
bool debugForceEmptyVisibleRawIndicesForOcr = false;

extension ReaderOcrActions on ReaderState {
  void _showReaderOcrMessage(String message) {
    final testHook = debugOnReaderOcrMessage;
    if (testHook != null) {
      testHook(message);
      return;
    }
    final rootCtx = App.rootNavigatorKey.currentContext;
    if (rootCtx != null) {
      rootCtx.showMessage(message: message);
      return;
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  OcrAutoRecognizeMode _currentAutoOcrMode() {
    return appdata.settings.getOcrAutoRecognizeMode(
      comicId: cid,
      sourceKey: type.sourceKey,
    );
  }

  bool _isAutoOcrEnabled() => _currentAutoOcrMode().includesVisible;

  bool _isAutoPreloadOcrEnabled() => _currentAutoOcrMode().includesPreload;

  TranslationAutoMode _currentTranslationAutoMode() =>
      readTranslationAutoMode(cid, type.sourceKey);

  bool _isAutoPreloadTranslationEnabled() =>
      _currentTranslationAutoMode().includesPreload;

  bool get _hasRecognizableOcrEngine =>
      isNativeOcrSupported || widget.debugOcrEngine != null;

  OcrSchedulerContext _buildOcrSchedulerContext() {
    final ocrOptions = readReaderOcrOptions(
      cid: cid,
      sourceKey: type.sourceKey,
    );
    final paramHash = buildOcrParamHashFromOptions(ocrOptions);
    return OcrSchedulerContext(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      paramHash: paramHash,
      title: widget.name,
      options: ocrOptions,
    );
  }

  void _initOcrRuntime() {
    final initialCtx = _buildOcrSchedulerContext();
    _lastKnownOcrParamHash = initialCtx.paramHash;
    _lastKnownAutoOcrMode = _currentAutoOcrMode();
    appdata.settings.addListener(_handleAppdataOcrSettingsChanged);
    _ocrInvalidationBridge = _ReaderOcrInvalidationBridge(this);
    OcrStorage.registerInvalidationListener(_ocrInvalidationBridge!);
    final scheduler = OcrTaskScheduler(
      readContext: () => mounted ? _buildOcrSchedulerContext() : null,
      isAutoRecognizeEnabled: () => mounted && _isAutoOcrEnabled(),
      isAutoPreloadEnabled: () => mounted && _isAutoPreloadOcrEnabled(),
      currentVisibleRawIndices: () =>
          _extractCurrentVisibleRawIndicesForOcr().toSet(),
      isMounted: () => mounted,
      checkCached: widget.debugOcrCacheChecker,
      decodePage: _decodeOcrPageForScheduler,
      recognizePage: _recognizeOcrPageForScheduler,
      commitDocument: widget.debugOcrDocumentCommitter,
      onOverlayRefresh: _handleOcrTaskOverlayRefresh,
      onTaskSkippedCached: _handleOcrTaskSkippedCached,
      onTaskFailure: _handleOcrTaskFailure,
      onTaskError: _handleOcrTaskError,
      onTaskStarted: (task) => _chapterBatchController?.handleTaskStarted(task),
      onTaskPausedRequeued: (task) =>
          _chapterBatchController?.handleTaskPausedRequeued(task),
      canExecuteBatchTask: _canExecuteOcrBatchTask,
    );
    _ocrScheduler = scheduler;
    _translationCoordinator = ReaderTranslationCoordinator(
      readOcrParamHash: (targetCid, targetSourceKey) =>
          buildOcrParamHashFromOptions(
            readReaderOcrOptions(cid: targetCid, sourceKey: targetSourceKey),
          ),
    )..updateContext(sourceKey: type.sourceKey, cid: cid, eid: eid);
    _chapterBatchController = OcrChapterBatchController(
      scheduler: scheduler,
      readContext: () => mounted ? _buildOcrSchedulerContext() : null,
      readImages: () => _images,
      readChapterImagesVersion: () => _chapterImagesVersion,
      isChapterReady: () =>
          mounted && !isLoading && _isCurrentChapterImagesReady,
      isEngineAvailable: () => _hasRecognizableOcrEngine,
      isMounted: () => mounted,
      readCachedRawIndices: widget.debugOcrCacheChecker != null
          ? _readCachedRawIndicesWithDebugChecker
          : null,
      onNotifyMessage: _showReaderOcrMessage,
    );
  }

  Future<Set<int>> _readCachedRawIndicesWithDebugChecker({
    required OcrSchedulerContext ctx,
    required List<String> imageKeys,
    required int generation,
    required int globalEpoch,
    required int chapterEpoch,
  }) async {
    final checker = widget.debugOcrCacheChecker;
    if (checker == null) {
      return OcrChapterBatchController._defaultReadCachedRawIndices(
        ctx: ctx,
        imageKeys: imageKeys,
        generation: generation,
        globalEpoch: globalEpoch,
        chapterEpoch: chapterEpoch,
      );
    }
    final cached = <int>{};
    for (var i = 0; i < imageKeys.length; i++) {
      final hit = await checker(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: i,
            paramHash: ctx.paramHash,
            generation: generation,
          ),
          priority: OcrTaskPriority.chapterBatch,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: 0,
        ),
      );
      if (hit) {
        cached.add(i);
      }
    }
    return cached;
  }

  bool _canExecuteOcrBatchTask(OcrScheduledTask task) {
    final controller = _chapterBatchController;
    if (controller == null) return task.batchRunId == null;
    return controller.canExecuteTask(task);
  }

  OcrChapterBatchController get chapterBatchController =>
      _chapterBatchController!;

  void _disposeOcrRuntime() {
    _ocrContextNotificationGeneration++;
    _ocrContextNotificationScheduled = false;
    _pendingNotifyOcrOverlay = false;
    appdata.settings.removeListener(_handleAppdataOcrSettingsChanged);
    if (_ocrInvalidationBridge != null) {
      OcrStorage.unregisterInvalidationListener(_ocrInvalidationBridge!);
      _ocrInvalidationBridge!.markDisposed();
      _ocrInvalidationBridge = null;
    }
    _completeAllManualBatchesSilently();
    _chapterBatchController?.dispose();
    _chapterBatchController = null;
    _translationCoordinator?.dispose();
    _translationCoordinator = null;
    _ocrScheduler?.dispose();
    _ocrScheduler = null;
    ocrLocalOverlayResetNotifier.dispose();
    ocrContextChangedNotifier.dispose();
  }

  void _handleExternalGlobalCacheCleared(int newGlobalEpoch) {
    _lastAutoOcrScheduleKey = null;
    final staleIds = _ocrManualBatches.entries
        .where((e) => e.value.globalEpoch != newGlobalEpoch)
        .map((e) => e.key)
        .toList(growable: false);
    for (final id in staleIds) {
      final batch = _ocrManualBatches.remove(id);
      if (batch != null && !batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
    _chapterBatchController?.invalidateForGlobalCacheCleared(newGlobalEpoch);
    if (mounted) {
      _ocrInvalidationBridge?.recordGlobalClear(newGlobalEpoch);
      ocrContextChangedNotifier.value++;
    }
  }

  void _handleExternalChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) {
    final matchesCurrent =
        mounted &&
        type.sourceKey == sourceKey &&
        this.cid == cid &&
        this.eid == eid;
    if (matchesCurrent) {
      _lastAutoOcrScheduleKey = null;
    }
    final staleIds = _ocrManualBatches.entries
        .where(
          (e) =>
              e.value.sourceKey == sourceKey &&
              e.value.cid == cid &&
              e.value.eid == eid &&
              e.value.chapterEpoch != newChapterEpoch,
        )
        .map((e) => e.key)
        .toList(growable: false);
    for (final id in staleIds) {
      final batch = _ocrManualBatches.remove(id);
      if (batch != null && !batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
    _chapterBatchController?.invalidateForChapterCacheCleared(
      sourceKey,
      cid,
      eid,
      newChapterEpoch,
    );
    if (matchesCurrent) {
      _ocrInvalidationBridge?.recordChapterClear(
        sourceKey,
        cid,
        eid,
        newChapterEpoch,
      );
      ocrContextChangedNotifier.value++;
    }
  }

  void _completeAllManualBatchesSilently() {
    if (_ocrManualBatches.isEmpty) return;
    final batches = _ocrManualBatches.values.toList(growable: false);
    _ocrManualBatches.clear();
    for (final batch in batches) {
      if (!batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
  }

  void _emitOcrContextNotifications({required bool notifyOverlay}) {
    _ocrContextNotificationGeneration++;
    _ocrContextNotificationScheduled = false;
    final shouldNotifyOverlay = notifyOverlay || _pendingNotifyOcrOverlay;
    _pendingNotifyOcrOverlay = false;
    ocrContextChangedNotifier.value++;
    if (shouldNotifyOverlay) {
      notifyOcrOverlayChanged();
    }
  }

  void _schedulePostFrameOcrContextNotifications({
    required bool notifyOverlay,
  }) {
    _pendingNotifyOcrOverlay = _pendingNotifyOcrOverlay || notifyOverlay;
    if (_ocrContextNotificationScheduled) {
      return;
    }
    _ocrContextNotificationScheduled = true;
    final scheduledGeneration = _ocrContextNotificationGeneration;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      SchedulerBinding.instance.scheduleFrame();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_ocrContextNotificationScheduled ||
          scheduledGeneration != _ocrContextNotificationGeneration) {
        return;
      }
      _emitOcrContextNotifications(notifyOverlay: false);
    });
  }

  void invalidateOcrContext({
    bool notifyOverlay = false,
    bool deferNotifications = false,
  }) {
    _lastAutoOcrScheduleKey = null;
    _lastKnownOcrParamHash = buildOcrParamHashFromOptions(
      readReaderOcrOptions(cid: cid, sourceKey: type.sourceKey),
    );
    _completeAllManualBatchesSilently();
    _chapterBatchController?.invalidateForContextChange(
      deferNotify: deferNotifications,
    );
    _ocrScheduler?.invalidateContext();
    _translationCoordinator?.updateContext(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
    );
    if (deferNotifications) {
      // Clear descendant ComicImage._ocrPage synchronously before frame N
      // paints, while deferring cross-tree notifications until post-frame.
      ocrLocalOverlayResetNotifier.value++;
      _schedulePostFrameOcrContextNotifications(notifyOverlay: notifyOverlay);
      return;
    }
    _emitOcrContextNotifications(notifyOverlay: notifyOverlay);
  }

  void _handleAppdataOcrSettingsChanged() {
    if (!mounted) return;
    final latestParamHash = buildOcrParamHashFromOptions(
      readReaderOcrOptions(cid: cid, sourceKey: type.sourceKey),
    );
    if (latestParamHash != _lastKnownOcrParamHash) {
      _lastKnownOcrParamHash = latestParamHash;
      _lastKnownAutoOcrMode = _currentAutoOcrMode();
      invalidateOcrContext(notifyOverlay: true);
      _scheduleAutoOcrIfReady();
      return;
    }

    final latestMode = _currentAutoOcrMode();
    if (latestMode != _lastKnownAutoOcrMode) {
      final previousMode = _lastKnownAutoOcrMode;
      _lastKnownAutoOcrMode = latestMode;
      _lastAutoOcrScheduleKey = null;
      if (latestMode == OcrAutoRecognizeMode.visibleAndPreload &&
          previousMode != OcrAutoRecognizeMode.visibleAndPreload) {
        _ocrScheduler?.resetAutoPreloadState();
        schedulePreload();
      }
      _scheduleAutoOcrIfReady();
    } else {
      _scheduleAutoTranslationIfReady();
    }
  }

  void onOcrSettingChangedFromUi(String key) {
    _handleAppdataOcrSettingsChanged();
  }

  void onReaderViewportReady() {
    _scheduleAutoOcrIfReady();
  }

  void onContinuousViewportPositionsChanged() {
    _scheduleAutoOcrIfReady();
  }

  void onPreloadWindowUpdatedForOcr(Set<int> windowRawIndices) {
    if (!mounted) return;
    _preloadWindowRawIndices
      ..clear()
      ..addAll(windowRawIndices);
    _readyPreloadRawIndices.removeWhere(
      (rawIndex) => !_preloadWindowRawIndices.contains(rawIndex),
    );
    _scheduleAutoOcrIfReady();
  }

  void onPreloadRawPageReadyForOcr({
    required int rawIndex,
    required int chapter,
    required String eid,
  }) {
    if (!mounted ||
        !_isCurrentChapterImagesReady ||
        this.chapter != chapter ||
        this.eid != eid) {
      return;
    }
    if (!_preloadWindowRawIndices.contains(rawIndex)) {
      return;
    }
    debugOnPreloadRawPageReadyForOcr?.call(rawIndex, chapter, eid);
    final added = _readyPreloadRawIndices.add(rawIndex);
    if (added &&
        (_isAutoPreloadOcrEnabled() || _isAutoPreloadTranslationEnabled())) {
      _scheduleAutoOcrIfReady();
    }
  }

  List<int> _extractCurrentVisibleRawIndicesForOcr() {
    if (debugForceEmptyVisibleRawIndicesForOcr) {
      return const <int>[];
    }
    if (!mounted || isLoading || !_isCurrentChapterImagesReady) {
      return const <int>[];
    }
    final imgs = _images;
    if (imgs == null || imgs.isEmpty || _visibleScreens.isEmpty) {
      return const <int>[];
    }
    if (isAllPagesFiltered || isOnChapterCommentsPage) {
      return const <int>[];
    }
    final controller = _imageViewController;
    if (controller == null) {
      return const <int>[];
    }

    if (!mode.isContinuous) {
      if (controller is! _GalleryModeState ||
          !controller.mounted ||
          !controller.hasCompletedFirstLayout) {
        return const <int>[];
      }
      final screen = getVisibleScreen(page);
      if (screen == null) {
        return const <int>[];
      }
      return extractOrderedUniqueRawIndicesFromScreens(<DisplayScreen>[
        screen,
      ], totalImages: imgs.length);
    }

    if (controller is! _ContinuousModeState || !controller.mounted) {
      return const <int>[];
    }
    final positions = controller.itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) {
      return const <int>[];
    }
    final visiblePositions =
        positions
            .where(
              (pos) =>
                  pos.itemLeadingEdge < 1.0 &&
                  pos.itemTrailingEdge > 0.0 &&
                  pos.index >= 1 &&
                  pos.index <= _visibleScreens.length,
            )
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));
    if (visiblePositions.isEmpty) {
      return const <int>[];
    }
    final screens = <DisplayScreen>[];
    for (final pos in visiblePositions) {
      final screen = getVisibleScreen(pos.index);
      if (screen != null) {
        screens.add(screen);
      }
    }
    if (screens.isEmpty) {
      return const <int>[];
    }
    return extractOrderedUniqueRawIndicesFromScreens(
      screens,
      totalImages: imgs.length,
    );
  }

  void _scheduleAutoTranslationIfReady() {
    final coordinator = _translationCoordinator;
    if (coordinator == null || coordinator.isDisposed || !mounted) return;
    coordinator.updateContext(sourceKey: type.sourceKey, cid: cid, eid: eid);
    final autoMode = _currentTranslationAutoMode();
    if (autoMode == TranslationAutoMode.off) return;
    final visibleRawIndices = _extractCurrentVisibleRawIndicesForOcr();
    if (visibleRawIndices.isEmpty) return;

    final visibleSet = visibleRawIndices.toSet();
    final readyPreloadRawIndices = autoMode.includesPreload
        ? (_preloadWindowRawIndices
              .where(
                (rawIndex) =>
                    !visibleSet.contains(rawIndex) &&
                    _readyPreloadRawIndices.contains(rawIndex),
              )
              .toList()
            ..sort())
        : const <int>[];
    final targetRawIndices = <int>[
      ...visibleRawIndices,
      ...readyPreloadRawIndices,
    ];

    unawaited(
      coordinator.scheduleVisiblePagesIfReady(
        sourceKey: type.sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: targetRawIndices,
      ),
    );
  }

  Future<void> setTranslationAutoMode(TranslationAutoMode mode) async {
    await writeTranslationAutoMode(cid, type.sourceKey, mode);
    update();
    _scheduleAutoTranslationIfReady();
  }

  Future<ManualTranslationResult> translateCurrentVisiblePagesManually({
    TranslationRetranslatePolicy policy =
        TranslationRetranslatePolicy.untranslatedOnly,
  }) async {
    final coordinator = _translationCoordinator;
    if (coordinator == null || coordinator.isDisposed || !mounted) {
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.disposed,
        errorCode: 'coordinator_unavailable',
        errorMessage: '翻译协调器未就绪'.tl,
      );
    }
    final visibleRawIndices = _extractCurrentVisibleRawIndicesForOcr();
    if (visibleRawIndices.isEmpty) {
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.invalidContext,
        errorCode: 'no_visible_pages',
        errorMessage: '当前没有可翻译的可见页面'.tl,
      );
    }
    return coordinator.translatePagesManually(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      rawIndices: visibleRawIndices,
      policy: policy,
    );
  }

  Future<void> retryCurrentVisiblePageTranslation({
    TranslationRetranslatePolicy policy =
        TranslationRetranslatePolicy.untranslatedOnly,
  }) async {
    final coordinator = _translationCoordinator;
    if (coordinator == null || coordinator.isDisposed || !mounted) return;
    final visibleRawIndices = _extractCurrentVisibleRawIndicesForOcr();
    if (visibleRawIndices.isEmpty) return;
    await coordinator.retryPages(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      rawIndices: visibleRawIndices,
      policy: policy,
    );
  }

  void _scheduleAutoOcrIfReady() {
    final scheduler = _ocrScheduler;
    if (scheduler == null || scheduler.isDisposed || !mounted) return;
    _scheduleAutoTranslationIfReady();

    final autoMode = _currentAutoOcrMode();
    if (autoMode == OcrAutoRecognizeMode.off) {
      _lastAutoOcrScheduleKey = null;
      scheduler.reconcileAutoTasks(
        visibleRawIndices: const <int>[],
        preloadRawIndices: const <int>[],
        preloadWindowRawIndices: const <int>{},
      );
      return;
    }

    if (!_hasRecognizableOcrEngine) return;

    final rawIndices = _extractCurrentVisibleRawIndicesForOcr();
    final visibleSet = rawIndices.toSet();
    final readyPreloadRawIndices = autoMode.includesPreload
        ? _preloadWindowRawIndices
              .where(
                (rawIndex) =>
                    !visibleSet.contains(rawIndex) &&
                    _readyPreloadRawIndices.contains(rawIndex),
              )
              .toList(growable: false)
        : const <int>[];
    final windowRawIndices = autoMode.includesPreload
        ? Set<int>.of(_preloadWindowRawIndices)
        : const <int>{};

    final ctx = _buildOcrSchedulerContext();
    final globalEpoch = OcrStorage.globalCacheEpoch;
    final chapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );
    final scheduleKey =
        '${ctx.sourceKey}\u0000${ctx.cid}\u0000${ctx.eid}\u0000'
        '${ctx.paramHash}\u0000$globalEpoch\u0000$chapterEpoch\u0000'
        '${autoMode.wireName}\u0000${rawIndices.join(',')}\u0000'
        '${_preloadWindowRawIndices.join(',')}\u0000'
        '${readyPreloadRawIndices.join(',')}';
    if (scheduleKey == _lastAutoOcrScheduleKey) {
      return;
    }
    _lastAutoOcrScheduleKey = scheduleKey;
    scheduler.reconcileAutoTasks(
      visibleRawIndices: rawIndices,
      preloadRawIndices: readyPreloadRawIndices,
      preloadWindowRawIndices: windowRawIndices,
    );
  }

  Future<OcrDecodedPagePayload> _decodeOcrPageForScheduler(
    OcrScheduledTask task,
  ) async {
    final scheduler = _ocrScheduler;
    void throwIfBatchStopped() {
      if (!mounted ||
          scheduler == null ||
          scheduler.isDisposed ||
          !scheduler.canPersist(task) ||
          scheduler.isBatchCancelled(task.batchRunId) ||
          !_canExecuteOcrBatchTask(task)) {
        throw const _OcrBatchCancelledException();
      }
      if (task.priority == OcrTaskPriority.chapterBatch &&
          task.batchRunId != null &&
          scheduler.isBatchPaused(task.batchRunId!)) {
        throw const OcrTaskPausedException();
      }
    }

    throwIfBatchStopped();

    if (widget.debugOcrPageDecoder != null) {
      final decoded = await widget.debugOcrPageDecoder!(task);
      throwIfBatchStopped();
      return decoded;
    }

    final imgs = _images;
    final rawIndex = task.identity.rawIndex;
    if (!mounted || imgs == null || rawIndex < 0 || rawIndex >= imgs.length) {
      throw StateError('OCR page out of range: $rawIndex');
    }
    final imageKey = imgs[rawIndex];
    if (task.batchRunId != null) {
      final expectedKey = _chapterBatchController?.expectedImageKeyFor(task);
      if (expectedKey != imageKey) {
        throw const _OcrBatchCancelledException();
      }
    }

    final Uint8List bytes;
    try {
      bytes = await loadReaderRawPageBytes(
        imageKey: imageKey,
        sourceKey: task.identity.sourceKey,
        cid: task.identity.cid,
        eid: task.identity.eid,
        isPreload: task.priority == OcrTaskPriority.chapterBatch,
        checkStop: throwIfBatchStopped,
        registerCancelListener: task.batchRunId == null || scheduler == null
            ? null
            : (listener) =>
                  scheduler.registerInFlightDownloadCancel(task, listener),
      );
    } finally {
      scheduler?.clearInFlightDownloadCancel(task);
    }
    throwIfBatchStopped();

    final sha = sha256Hex(bytes);
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, (image) => completer.complete(image));
    final flutterImage = await completer.future;
    final int flutterWidth;
    final int flutterHeight;
    try {
      flutterWidth = flutterImage.width;
      flutterHeight = flutterImage.height;
    } finally {
      flutterImage.dispose();
    }
    throwIfBatchStopped();

    return OcrDecodedPagePayload(
      imageKey: imageKey,
      bytes: bytes,
      sha256: sha,
      flutterWidth: flutterWidth,
      flutterHeight: flutterHeight,
    );
  }

  Future<OcrDocument> _recognizeOcrPageForScheduler(
    OcrScheduledTask task,
    OcrDecodedPagePayload decoded,
  ) async {
    final ctx = _buildOcrSchedulerContext();
    final ocrOptions =
        ctx.options ??
        readReaderOcrOptions(
          cid: task.identity.cid,
          sourceKey: task.identity.sourceKey,
        );
    final engine = widget.debugOcrEngine ?? createDefaultOcrEngine();
    final result = await engine.recognize(decoded.bytes, ocrOptions);
    final mismatch = !result.dimensionsMatch(
      decoded.flutterWidth,
      decoded.flutterHeight,
    );
    if (ocrOptions.debugMode) {
      debugPrint(
        'OCR_DEBUG dart rawIndex=${task.identity.rawIndex} '
        'nativeObservations=${result.nativeObservationCount ?? -1} '
        'dartParsed=${result.lines.length} '
        'dimensionsNative=${result.imageWidth}x${result.imageHeight} '
        'dimensionsFlutter=${decoded.flutterWidth}x${decoded.flutterHeight} '
        'mismatch=$mismatch postFilters=none',
      );
      if (result.nativeDiagnostic != null) {
        debugPrint('OCR_DEBUG dartNativeDiagnostic=${result.nativeDiagnostic}');
      }
    }
    final pageEntry = OcrPage(
      rawIndex: task.identity.rawIndex,
      pageNumber: task.identity.rawIndex + 1,
      imageKey: decoded.imageKey,
      imageWidth: result.imageWidth,
      imageHeight: result.imageHeight,
      sha256: decoded.sha256,
      elapsedMs: result.elapsedMs,
      lines: result.lines,
      dimensionMismatch: mismatch,
      flutterDecodedWidth: decoded.flutterWidth,
      flutterDecodedHeight: decoded.flutterHeight,
    );
    return OcrDocument(
      sourceKey: task.identity.sourceKey,
      cid: task.identity.cid,
      title: ctx.title.isNotEmpty ? ctx.title : widget.name,
      sourceLanguage: ocrOptions.sourceLanguage,
      ocrEngine: 'AppleVision',
      ocrRevision: result.ocrRevision,
      recognitionLevel: ocrOptions.recognitionLevel,
      usesLanguageCorrection: ocrOptions.usesLanguageCorrection,
      recognitionLanguages: ocrOptions.recognitionLanguages,
      automaticallyDetectsLanguage: ocrOptions.automaticallyDetectsLanguage,
      minimumTextHeight: ocrOptions.minimumTextHeight,
      regionOfInterest: ocrOptions.regionOfInterest,
      revision: ocrOptions.revision,
      orientationOverride: ocrOptions.orientationOverride,
      customWords: ocrOptions.customWords,
      appVersion: App.version,
      chapters: [
        OcrChapter(eid: task.identity.eid, pages: [pageEntry]),
      ],
    );
  }

  void _handleOcrTaskOverlayRefresh(
    OcrScheduledTask task,
    OcrDocument mergedDoc,
  ) {
    notifyOcrOverlayChanged();
    if (task.priority != OcrTaskPriority.chapterBatch && mounted) {
      update();
    }
    _chapterBatchController?.handleTaskSucceeded(task, mergedDoc);
    _scheduleAutoTranslationIfReady();
    final chapter = mergedDoc.chapters
        .where((c) => c.eid == task.identity.eid)
        .firstOrNull;
    final page = chapter?.pages
        .where((p) => p.rawIndex == task.identity.rawIndex)
        .firstOrNull;

    final matchedBatchIds = <int>[];
    for (final entry in _ocrManualBatches.entries) {
      final batch = entry.value;
      if (!batch.matchesTask(task)) continue;
      if (batch.pendingRawIndices.remove(task.identity.rawIndex)) {
        batch.recognizedCount++;
        if (page != null) {
          batch.totalElapsed += page.elapsedMs;
          batch.totalLines += page.lines.length;
          batch.dimensionMismatch =
              batch.dimensionMismatch || (page.dimensionMismatch == true);
        }
        if (batch.pendingRawIndices.isEmpty) {
          matchedBatchIds.add(entry.key);
        }
      }
    }
    for (final id in matchedBatchIds) {
      final batch = _ocrManualBatches.remove(id);
      if (batch != null && !batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
  }

  void _handleOcrTaskSkippedCached(OcrScheduledTask task) {
    _chapterBatchController?.handleTaskSkippedCached(task);
    _scheduleAutoTranslationIfReady();
    if (task.priority != OcrTaskPriority.manualNormal &&
        task.priority != OcrTaskPriority.manualForce) {
      return;
    }
    final matchedBatchIds = <int>[];
    var matchedAny = false;
    for (final entry in _ocrManualBatches.entries) {
      final batch = entry.value;
      if (!batch.matchesTask(task)) continue;
      if (batch.pendingRawIndices.remove(task.identity.rawIndex)) {
        matchedAny = true;
        batch.cachedHitCount++;
        if (batch.pendingRawIndices.isEmpty) {
          matchedBatchIds.add(entry.key);
        }
      }
    }
    if (matchedAny) {
      notifyOcrOverlayChanged();
      if (mounted) {
        update();
      }
    }
    for (final id in matchedBatchIds) {
      final batch = _ocrManualBatches.remove(id);
      if (batch != null && !batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
  }

  void _handleOcrTaskFailure(OcrScheduledTask task, String errorMessage) {
    final message = 'OCR merge failed: @error'.tlParams({
      'error': errorMessage,
    });
    _failMatchingManualBatches(task, message);
    _chapterBatchController?.handleTaskFailed(task, message);
    if (task.priority == OcrTaskPriority.manualForce ||
        task.priority == OcrTaskPriority.manualNormal) {
      _showReaderOcrMessage(message);
    }
  }

  void _handleOcrTaskError(
    OcrScheduledTask task,
    Object error,
    StackTrace stackTrace,
  ) {
    if (error is _OcrBatchCancelledException ||
        error is OcrTaskPausedException) {
      return;
    }
    final String message;
    if (error is PlatformException) {
      final detail = error.message?.isNotEmpty == true
          ? error.message!
          : error.code;
      message = 'Apple Vision recognition failed (@code): @detail'.tlParams({
        'code': error.code,
        'detail': detail,
      });
    } else {
      message = 'Apple Vision recognition failed: @error'.tlParams({
        'error': error,
      });
    }
    _failMatchingManualBatches(task, message);
    _chapterBatchController?.handleTaskFailed(task, message);
    if (task.priority == OcrTaskPriority.manualForce ||
        task.priority == OcrTaskPriority.manualNormal) {
      _showReaderOcrMessage(message);
    }
  }

  void _failMatchingManualBatches(OcrScheduledTask task, String message) {
    final matchedIds = <int>[];
    for (final entry in _ocrManualBatches.entries) {
      final batch = entry.value;
      if (batch.matchesTask(task) &&
          batch.pendingRawIndices.contains(task.identity.rawIndex)) {
        batch.errorMessage ??= message;
        matchedIds.add(entry.key);
      }
    }
    for (final id in matchedIds) {
      final batch = _ocrManualBatches.remove(id);
      if (batch != null && !batch.completer.isCompleted) {
        batch.completer.complete();
      }
    }
  }

  Future<bool> _hasExactCachedPageForPrecheck({
    required OcrSchedulerContext ctx,
    required int rawIndex,
    required int generation,
    required int globalEpoch,
    required int chapterEpoch,
  }) {
    final customChecker = widget.debugOcrCacheChecker;
    if (customChecker != null) {
      return customChecker(
        OcrScheduledTask(
          identity: OcrTaskIdentity(
            sourceKey: ctx.sourceKey,
            cid: ctx.cid,
            eid: ctx.eid,
            rawIndex: rawIndex,
            paramHash: ctx.paramHash,
            generation: generation,
          ),
          priority: OcrTaskPriority.manualNormal,
          bypassCache: false,
          globalCacheEpoch: globalEpoch,
          chapterEpoch: chapterEpoch,
          sequence: 0,
        ),
      );
    }
    return OcrStorage.hasExactCachedPage(
      sourceKey: ctx.sourceKey,
      cid: ctx.cid,
      eid: ctx.eid,
      paramHash: ctx.paramHash,
      rawIndex: rawIndex,
    );
  }

  Future<void> setOcrOverlayMode(int mode) async {
    await writeEffectiveOcrOverlayMode(cid, type.sourceKey, mode);
  }

  Future<void> clearCurrentChapterOcrCache() async {
    final bridge = _ocrInvalidationBridge;
    final beforeSeq = bridge?.latestSeq ?? 0;
    try {
      final deletedCount = await OcrStorage.clearChapterCache(
        sourceKey: type.sourceKey,
        cid: cid,
        eid: eid,
      );
      _lastAutoOcrScheduleKey = null;
      if (!mounted) return;
      update();
      _showReaderOcrMessage(
        deletedCount > 0
            ? 'Cleared OCR cache for this chapter (@count files)'.tlParams({
                'count': deletedCount,
              })
            : '当前章节无 OCR 缓存'.tl,
      );
    } finally {
      // Storage listener already notifies ocrContextChangedNotifier at clear start
      // and OcrStorage emits notifyOcrOverlayChanged() on completion. Only supplement
      // if this path bypassed the bridge or failed before emitting the bridge event.
      if (mounted && (bridge == null || bridge.latestSeq == beforeSeq)) {
        ocrContextChangedNotifier.value++;
        notifyOcrOverlayChanged();
      }
    }
  }

  Future<void> recognizeCurrentVisiblePages({bool force = false}) async {
    if (!_hasRecognizableOcrEngine) {
      _showReaderOcrMessage('仅 iOS 可识别，可导入 JSON'.tl);
      return;
    }
    final scheduler = _ocrScheduler;
    if (scheduler == null || scheduler.isDisposed || !mounted) return;
    if (isLoading || !_isCurrentChapterImagesReady) return;
    final imgs = _images;
    if (imgs == null || imgs.isEmpty) return;

    final rawIndices = _extractCurrentVisibleRawIndicesForOcr();
    if (rawIndices.isEmpty) return;

    final ctx = _buildOcrSchedulerContext();
    if (OcrStorage.hasPendingClearFor(ctx.sourceKey, ctx.cid, ctx.eid)) {
      return;
    }
    final startGlobalEpoch = OcrStorage.globalCacheEpoch;
    final startChapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );
    final startGeneration = scheduler.generation;

    final List<int> targetRawIndices;
    if (force) {
      targetRawIndices = rawIndices;
    } else {
      final uncached = <int>[];
      for (final rawIndex in rawIndices) {
        final cached = await _hasExactCachedPageForPrecheck(
          ctx: ctx,
          rawIndex: rawIndex,
          generation: startGeneration,
          globalEpoch: startGlobalEpoch,
          chapterEpoch: startChapterEpoch,
        );
        if (!cached) {
          uncached.add(rawIndex);
        }
      }
      targetRawIndices = uncached;
    }

    // Re-verify context, generation, and epochs after async cache precheck.
    if (!mounted || scheduler.isDisposed) return;
    if (scheduler.generation != startGeneration) return;
    if (OcrStorage.globalCacheEpoch != startGlobalEpoch ||
        OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid) !=
            startChapterEpoch ||
        OcrStorage.hasPendingClearFor(ctx.sourceKey, ctx.cid, ctx.eid)) {
      return;
    }
    final latestCtx = _buildOcrSchedulerContext();
    if (latestCtx.sourceKey != ctx.sourceKey ||
        latestCtx.cid != ctx.cid ||
        latestCtx.eid != ctx.eid ||
        latestCtx.paramHash != ctx.paramHash) {
      return;
    }

    if (targetRawIndices.isEmpty) {
      notifyOcrOverlayChanged();
      _showReaderOcrMessage('当前页已有对应参数 OCR 缓存'.tl);
      return;
    }

    final batchId = ++_ocrManualBatchSequence;
    final language =
        ctx.options?.sourceLanguage ??
        readReaderOcrOptions(
          cid: cid,
          sourceKey: type.sourceKey,
        ).sourceLanguage;
    final batch = _OcrManualBatchState(
      batchId: batchId,
      sourceKey: ctx.sourceKey,
      cid: ctx.cid,
      eid: ctx.eid,
      paramHash: ctx.paramHash,
      generation: startGeneration,
      globalEpoch: startGlobalEpoch,
      chapterEpoch: startChapterEpoch,
      language: language,
      isForce: force,
      pendingRawIndices: targetRawIndices.toSet(),
    );
    _ocrManualBatches[batchId] = batch;

    scheduler.scheduleManualPages(targetRawIndices, force: force);
    await batch.completer.future;

    if (!mounted || scheduler.isDisposed) return;
    if (scheduler.generation != startGeneration ||
        OcrStorage.globalCacheEpoch != startGlobalEpoch ||
        OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid) !=
            startChapterEpoch) {
      return;
    }
    final postCtx = _buildOcrSchedulerContext();
    if (postCtx.sourceKey != ctx.sourceKey ||
        postCtx.cid != ctx.cid ||
        postCtx.eid != ctx.eid ||
        postCtx.paramHash != ctx.paramHash) {
      return;
    }
    if (batch.errorMessage == null && batch.pendingRawIndices.isEmpty) {
      if (batch.recognizedCount == 0 && batch.cachedHitCount > 0) {
        _showReaderOcrMessage('当前页已有对应参数 OCR 缓存'.tl);
      } else {
        _showReaderOcrMessage(
          'Recognition done: @lines lines, @elapsed ms, language @language@warning'
              .tlParams({
                'lines': batch.totalLines,
                'elapsed': batch.totalElapsed,
                'language': batch.language,
                'warning': batch.dimensionMismatch
                    ? '; dimension mismatch warning'.tl
                    : '',
              }),
        );
      }
    }
  }

  Future<Size?> _loadOcrPanelPageSize(OcrPage page) async {
    final imgs = _images;
    if (!mounted ||
        !_isCurrentChapterImagesReady ||
        imgs == null ||
        page.rawIndex < 0 ||
        page.rawIndex >= imgs.length) {
      return null;
    }
    try {
      final bytes = await loadReaderRawPageBytes(
        imageKey: imgs[page.rawIndex],
        sourceKey: type.sourceKey,
        cid: cid,
        eid: eid,
      );
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, (image) => completer.complete(image));
      final image = await completer.future;
      try {
        return Size(image.width.toDouble(), image.height.toDouble());
      } finally {
        image.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> startChapterBatchOcr() async {
    final controller = _chapterBatchController;
    if (controller == null) return;
    await controller.start();
  }

  void pauseChapterBatchOcr() {
    _chapterBatchController?.pause();
  }

  void resumeChapterBatchOcr() {
    _chapterBatchController?.resume();
  }

  void cancelChapterBatchOcr() {
    _chapterBatchController?.cancel();
  }

  Future<void> retryFailedChapterBatchPages() async {
    final controller = _chapterBatchController;
    if (controller == null) return;
    await controller.retryFailedPages();
  }

  Future<void> openChapterBatchProgressSheet() async {
    final controller = _chapterBatchController;
    if (!mounted || controller == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return _OcrChapterBatchSheet(
          controller: controller,
          canStartBatch: () =>
              mounted &&
              _hasRecognizableOcrEngine &&
              !isLoading &&
              _isCurrentChapterImagesReady &&
              (_images?.isNotEmpty ?? false),
        );
      },
    );
  }

  Future<void> openOcrResultsPanel({
    @visibleForTesting OcrSheetSelectChapter? debugSelectChapter,
  }) async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return _OcrResultsSheet(
          readContext: _buildOcrSchedulerContext,
          contextListenable: ocrContextChangedNotifier,
          invalidationBridge: _ocrInvalidationBridge,
          selectChapter: debugSelectChapter,
          readVisibleRawIndices: () =>
              _extractCurrentVisibleRawIndicesForOcr().toSet(),
          readCurrentDisplayPage: () => page,
          loadPageSize: _loadOcrPanelPageSize,
        );
      },
    );
  }

  Future<void> exportCurrentOcrChapter() async {
    final ocrOptions = readReaderOcrOptions(
      cid: cid,
      sourceKey: type.sourceKey,
    );
    final paramHash = buildOcrParamHashFromOptions(ocrOptions);
    final selection = await OcrStorage.selectChapter(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      paramHash: paramHash,
    );
    if (selection == null) {
      App.rootContext.showMessage(message: '未找到可导出的 OCR JSON'.tl);
      return;
    }
    final data = Uint8List.fromList(
      utf8.encode(
        selection.document.toPrettyJson(includeRuntimeDiagnostics: true),
      ),
    );
    final filename = OcrStorage.safeExportFileName(eid, paramHash);
    await saveFile(data: data, filename: filename);
    Share.shareFile(data: data, filename: filename, mime: 'application/json');
  }

  Future<void> importOcrDocument() async {
    final selected = await selectFile(ext: ['json']);
    if (selected == null) return;
    final doc = OcrDocument.tryParseJson(
      await File(selected.path).readAsString(),
    );
    if (doc == null) {
      App.rootContext.showMessage(
        message: 'OCR JSON 校验失败：schema 或字段不符合版本 1'.tl,
      );
      return;
    }

    final exactMatch = doc.sourceKey == type.sourceKey && doc.cid == cid;
    if (!exactMatch) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('跨漫画导入确认'.tl),
          content: Text(
            'Source: @source / @cid\nTarget: @target / @targetCid\nApply by chapter order and rawIndex?'
                .tlParams({
                  'source': doc.sourceKey,
                  'cid': doc.cid,
                  'target': type.sourceKey,
                  'targetCid': cid,
                }),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('取消'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('确认套用'.tl),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    final sourcePages = doc.chapters.expand((c) => c.pages).toList()
      ..sort((a, b) => a.rawIndex.compareTo(b.rawIndex));
    var mismatchWarning = false;
    for (final page in sourcePages) {
      if (page.rawIndex < 0 || page.rawIndex >= (_images?.length ?? 0)) {
        continue;
      }
      final bytes = await loadReaderRawPageBytes(
        imageKey: _images![page.rawIndex],
        sourceKey: type.sourceKey,
        cid: cid,
        eid: eid,
      );
      if (sha256Hex(bytes) != page.sha256) mismatchWarning = true;
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, (image) => completer.complete(image));
      final image = await completer.future;
      if (image.width != page.imageWidth || image.height != page.imageHeight) {
        mismatchWarning = true;
      }
      image.dispose();
    }
    if (mismatchWarning) {
      final continueImport = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('宽高或 sha256 不一致'.tl),
          content: Text('检测到目标原图与导入结果存在宽高或 sha256 差异，是否继续？'.tl),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('取消'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('继续导入'.tl),
            ),
          ],
        ),
      );
      if (continueImport != true) return;
    }

    final paramHash = buildOcrParamHashFromDocument(doc);
    final targetFile = File(
      OcrStorage.chapterFilePath(type.sourceKey, cid, eid, paramHash),
    );
    if (await targetFile.exists()) {
      final overwrite = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('覆盖已有 OCR 结果'.tl),
          content: Text(
            'A file with the same paramHash exists:\n@path\nOverwrite?'
                .tlParams({'path': targetFile.path}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('取消'.tl),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('覆盖'.tl),
            ),
          ],
        ),
      );
      if (overwrite != true) return;
    }

    final imported = OcrDocument(
      sourceKey: type.sourceKey,
      cid: cid,
      title: widget.name,
      sourceLanguage: doc.sourceLanguage,
      ocrEngine: doc.ocrEngine,
      ocrRevision: doc.ocrRevision,
      recognitionLevel: doc.recognitionLevel,
      usesLanguageCorrection: doc.usesLanguageCorrection,
      recognitionLanguages: doc.recognitionLanguages,
      automaticallyDetectsLanguage: doc.automaticallyDetectsLanguage,
      minimumTextHeight: doc.minimumTextHeight,
      regionOfInterest: doc.regionOfInterest,
      revision: doc.revision,
      orientationOverride: doc.orientationOverride,
      customWords: doc.customWords,
      appVersion: doc.appVersion,
      importedFrom: {
        'sourceKey': doc.sourceKey,
        'cid': doc.cid,
        'title': doc.title,
        'chapters': doc.chapters.map((c) => c.eid).toList(),
      },
      chapters: [OcrChapter(eid: eid, pages: sourcePages)],
    );
    await OcrStorage.writeDocumentAtomic(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      paramHash: paramHash,
      document: imported,
    );
    notifyOcrOverlayChanged();
    update();
    _scheduleAutoTranslationIfReady();
    App.rootContext.showMessage(message: 'OCR JSON 已导入并落盘到当前章节'.tl);
  }

  Future<void> setTranslationOverlayEnabled(bool enabled) async {
    await writeTranslationOverlayEnabled(cid, type.sourceKey, enabled);
    notifyTranslationOverlayChanged();
    update();
  }

  void onTranslationSettingsChangedFromUi() {
    if (!mounted) return;
    _translationCoordinator?.invalidateForConfigChange();
    notifyTranslationOverlayChanged();
    _scheduleAutoTranslationIfReady();
    update();
  }

  Future<void> setTranslationTextOrientationMode(int mode) async {
    await writeTranslationTextOrientationMode(cid, type.sourceKey, mode);
    update();
  }

  Future<void> importTranslationJson() async {
    final selected = await selectFile(ext: ['json']);
    if (selected == null) return;

    final ocrOptions = readReaderOcrOptions(
      cid: cid,
      sourceKey: type.sourceKey,
    );
    final configuredParamHash = buildOcrParamHashFromOptions(ocrOptions);

    final ocrSelection = await OcrStorage.selectChapter(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      paramHash: configuredParamHash,
    );
    if (ocrSelection == null ||
        ocrSelection.paramHash.trim().isEmpty ||
        ocrSelection.document.sourceKey != type.sourceKey ||
        ocrSelection.document.cid != cid) {
      App.rootContext.showMessage(message: '导入翻译失败：当前章节不存在对应 OCR 文档'.tl);
      return;
    }

    String sourceJson;
    try {
      sourceJson = await File(selected.path).readAsString();
    } catch (_) {
      App.rootContext.showMessage(message: '导入翻译失败：无法读取 JSON 文件'.tl);
      return;
    }

    final chapterMatches = ocrSelection.document.chapters
        .where((chapter) => chapter.eid == eid)
        .toList();
    if (chapterMatches.length != 1) {
      App.rootContext.showMessage(message: '导入翻译失败：当前 OCR 章节身份无效'.tl);
      return;
    }
    final activeParamHash = ocrSelection.paramHash;

    final result = validateAndImportTranslationDocument(
      sourceJson: sourceJson,
      ocrDocument: ocrSelection.document,
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: activeParamHash,
    );
    if (result.document == null) {
      final reason = result.reasons.entries
          .map(
            (entry) => '@key @count entries'.tlParams({
              'key': entry.key,
              'count': entry.value,
            }),
          )
          .join('；');
      App.rootContext.showMessage(
        message:
            'Translation import failed: 0 valid entries; skipped @count@reason'
                .tlParams({
                  'count': result.skippedCount,
                  'reason': reason.isEmpty ? '' : ' ($reason)',
                }),
      );
      return;
    }

    await TranslationStorage.writeDocumentAtomic(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: activeParamHash,
      document: result.document!,
    );
    notifyTranslationOverlayChanged();
    update();
    App.rootContext.showMessage(
      message: 'Translation import done: @ok imported, @skipped skipped'
          .tlParams({
            'ok': result.successCount,
            'skipped': result.skippedCount,
          }),
    );
  }

  Future<void> clearTranslationJson() async {
    final ocrOptions = readReaderOcrOptions(
      cid: cid,
      sourceKey: type.sourceKey,
    );
    final configuredParamHash = buildOcrParamHashFromOptions(ocrOptions);
    final ocrSelection = await OcrStorage.selectChapter(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      paramHash: configuredParamHash,
    );
    final hasValidSelection =
        ocrSelection != null &&
        ocrSelection.paramHash.trim().isNotEmpty &&
        ocrSelection.document.sourceKey == type.sourceKey &&
        ocrSelection.document.cid == cid &&
        ocrSelection.document.chapters.any((chapter) => chapter.eid == eid);
    final activeParamHash = hasValidSelection
        ? ocrSelection.paramHash
        : configuredParamHash;
    await TranslationStorage.clearDocument(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
      ocrParamHash: activeParamHash,
    );
    if (activeParamHash != configuredParamHash) {
      await TranslationStorage.clearDocument(
        sourceKey: type.sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: configuredParamHash,
      );
    }
    _translationCoordinator?.resetForChapterClear(
      sourceKey: type.sourceKey,
      cid: cid,
      eid: eid,
    );
    notifyTranslationOverlayChanged();
    update();
    App.rootContext.showMessage(message: '已清除当前章译文'.tl);
  }
}

OcrOptions readReaderOcrOptions({
  required String cid,
  required String sourceKey,
}) {
  final sourceLanguage = appdata.settings
      .getReaderSetting(cid, sourceKey, 'ocrSourceLanguage')
      .toString()
      .trim();
  final rawLanguages = appdata.settings.getReaderSetting(
    cid,
    sourceKey,
    'ocrRecognitionLanguages',
  );
  final recognitionLanguages = rawLanguages is List
      ? normalizeOcrRecognitionLanguages(rawLanguages, '')
      : const <String>[];
  final recognitionLevel = normalizeOcrRecognitionLevel(
    appdata.settings
        .getReaderSetting(cid, sourceKey, 'ocrRecognitionLevel')
        .toString(),
  );
  final usesLanguageCorrection =
      appdata.settings.getReaderSetting(
        cid,
        sourceKey,
        'ocrUsesLanguageCorrection',
      ) ==
      true;
  final automaticallyDetectsLanguage =
      appdata.settings.getReaderSetting(
        cid,
        sourceKey,
        'ocrAutomaticallyDetectsLanguage',
      ) ==
      true;
  final minimumTextHeight = normalizeOcrMinimumTextHeight(
    appdata.settings.getReaderSetting(cid, sourceKey, 'ocrMinimumTextHeight'),
  );
  final regionOfInterest = normalizeOcrRegionOfInterest(
    appdata.settings.getReaderSetting(cid, sourceKey, 'ocrRegionOfInterest'),
  );
  final revision = normalizeOcrRevision(
    appdata.settings.getReaderSetting(cid, sourceKey, 'ocrRevision'),
  );
  final orientationOverride = normalizeOcrOrientationOverride(
    appdata.settings.getReaderSetting(cid, sourceKey, 'ocrOrientationOverride'),
  );
  final rawCustomWords = appdata.settings.getReaderSetting(
    cid,
    sourceKey,
    'ocrCustomWords',
  );
  final customWords = rawCustomWords is List
      ? normalizeOcrCustomWords(rawCustomWords)
      : const <String>[];
  final debugMode =
      appdata.settings.getReaderSetting(cid, sourceKey, 'ocrDebugMode') == true;
  final includeDebugText =
      debugMode &&
      appdata.settings.getReaderSetting(
            cid,
            sourceKey,
            'ocrDebugIncludeText',
          ) ==
          true;

  return OcrOptions(
    sourceLanguage: sourceLanguage,
    recognitionLevel: recognitionLevel,
    usesLanguageCorrection: usesLanguageCorrection,
    recognitionLanguages: recognitionLanguages,
    automaticallyDetectsLanguage: automaticallyDetectsLanguage,
    minimumTextHeight: minimumTextHeight,
    regionOfInterest: regionOfInterest,
    revision: revision,
    orientationOverride: orientationOverride,
    customWords: customWords,
    debugMode: debugMode,
    includeDebugText: includeDebugText,
    diagnosticLanguages: debugMode
        ? const ['en-US', 'ja-JP', 'zh-Hans', 'zh-Hant']
        : const [],
  );
}

typedef _OcrSheetContextId = ({
  String sourceKey,
  String cid,
  String eid,
  String paramHash,
});

typedef _OcrSheetLoadSignature = ({
  _OcrSheetContextId ctx,
  int globalEpoch,
  int chapterEpoch,
  int overlaySeq,
});

_OcrSheetContextId _ocrSheetContextId(OcrSchedulerContext ctx) => (
  sourceKey: ctx.sourceKey,
  cid: ctx.cid,
  eid: ctx.eid,
  paramHash: ctx.paramHash,
);

class _PendingClearToken {
  const _PendingClearToken({
    required this.tokenId,
    required this.ctx,
    required this.scope,
    required this.globalEpoch,
    required this.chapterEpoch,
  });

  final int tokenId;
  final _OcrSheetContextId ctx;
  final _OcrClearScope scope;
  final int globalEpoch;
  final int chapterEpoch;
}

class _SheetFallbackInvalidationListener implements OcrInvalidationListener {
  _SheetFallbackInvalidationListener(this._onGlobal, this._onChapter);

  final void Function(int newGlobalEpoch) _onGlobal;
  final void Function(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  )
  _onChapter;

  @override
  void onGlobalCacheCleared(int newGlobalEpoch) => _onGlobal(newGlobalEpoch);

  @override
  void onChapterCacheCleared(
    String sourceKey,
    String cid,
    String eid,
    int newChapterEpoch,
  ) => _onChapter(sourceKey, cid, eid, newChapterEpoch);
}

@visibleForTesting
Widget buildTestOcrResultsSheet({
  required OcrSheetContextReader readContext,
  Listenable? contextListenable,
  OcrSheetSelectChapter? selectChapter,
  Set<int> Function()? readVisibleRawIndices,
  int Function()? readCurrentDisplayPage,
  OcrSheetPageSizeLoader? loadPageSize,
}) {
  return _OcrResultsSheet(
    readContext: readContext,
    contextListenable: contextListenable,
    selectChapter: selectChapter,
    readVisibleRawIndices: readVisibleRawIndices,
    readCurrentDisplayPage: readCurrentDisplayPage,
    loadPageSize: loadPageSize,
  );
}

class _OcrResultsSheet extends StatefulWidget {
  const _OcrResultsSheet({
    required this.readContext,
    this.contextListenable,
    this.invalidationBridge,
    this.selectChapter,
    this.readVisibleRawIndices,
    this.readCurrentDisplayPage,
    this.loadPageSize,
  });

  final OcrSheetContextReader readContext;
  final Listenable? contextListenable;
  final _ReaderOcrInvalidationBridge? invalidationBridge;
  final OcrSheetSelectChapter? selectChapter;
  final Set<int> Function()? readVisibleRawIndices;
  final int Function()? readCurrentDisplayPage;
  final OcrSheetPageSizeLoader? loadPageSize;

  @override
  State<_OcrResultsSheet> createState() => _OcrResultsSheetState();
}

class _OcrResultsSheetState extends State<_OcrResultsSheet> {
  late _OcrSheetContextId _activeContext;
  int _panelLoadVersion = 0;
  bool _isLoading = true;
  bool _disposed = false;
  bool _reloadScheduled = false;
  bool _isLoadingInFlight = false;
  _OcrSheetLoadSignature? _inFlightSignature;
  int _lastBridgeSeq = 0;
  int _nextClearTokenId = 0;
  final List<_PendingClearToken> _pendingClearTokens = <_PendingClearToken>[];
  _SheetFallbackInvalidationListener? _fallbackInvalidationListener;

  OcrSelection? _selection;
  List<OcrPage> _pages = const <OcrPage>[];
  int _selectedIndex = -1;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _activeContext = _ocrSheetContextId(widget.readContext());
    _lastBridgeSeq = widget.invalidationBridge?.latestSeq ?? 0;
    if (widget.invalidationBridge == null) {
      _fallbackInvalidationListener = _SheetFallbackInvalidationListener(
        (newGlobalEpoch) => _handleClearStartEvent(
          _OcrClearInvalidationEvent(
            seq: 0,
            scope: _OcrClearScope.global,
            globalEpoch: newGlobalEpoch,
            chapterEpoch: 0,
          ),
        ),
        (sourceKey, cid, eid, newChapterEpoch) => _handleClearStartEvent(
          _OcrClearInvalidationEvent(
            seq: 0,
            scope: _OcrClearScope.chapter,
            globalEpoch: OcrStorage.globalCacheEpoch,
            chapterEpoch: newChapterEpoch,
            sourceKey: sourceKey,
            cid: cid,
            eid: eid,
          ),
        ),
      );
      OcrStorage.registerInvalidationListener(_fallbackInvalidationListener!);
    }
    ocrOverlayChangedNotifier.addListener(_handleOverlaySignalChanged);
    widget.contextListenable?.addListener(_handleContextSignalChanged);
    _loadResults();
  }

  @override
  void dispose() {
    _disposed = true;
    _panelLoadVersion++;
    if (_fallbackInvalidationListener != null) {
      OcrStorage.unregisterInvalidationListener(_fallbackInvalidationListener!);
      _fallbackInvalidationListener = null;
    }
    ocrOverlayChangedNotifier.removeListener(_handleOverlaySignalChanged);
    if (widget.invalidationBridge?.isDisposed != true) {
      widget.contextListenable?.removeListener(_handleContextSignalChanged);
    }
    super.dispose();
  }

  bool _eventMatchesContext(
    _OcrClearInvalidationEvent event,
    _OcrSheetContextId ctx,
  ) {
    return event.scope == _OcrClearScope.global ||
        (event.sourceKey == ctx.sourceKey &&
            event.cid == ctx.cid &&
            event.eid == ctx.eid);
  }

  void _recordPendingClearToken(
    _OcrClearInvalidationEvent event,
    _OcrSheetContextId ctx,
  ) {
    _pendingClearTokens.removeWhere((t) => t.ctx != ctx);
    _pendingClearTokens.add(
      _PendingClearToken(
        tokenId: ++_nextClearTokenId,
        ctx: ctx,
        scope: event.scope,
        globalEpoch: event.globalEpoch,
        chapterEpoch: event.scope == _OcrClearScope.chapter
            ? event.chapterEpoch
            : OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid),
      ),
    );
  }

  void _invalidateAndReload(_OcrSheetContextId nextCtx) {
    _pendingClearTokens.removeWhere((t) => t.ctx != nextCtx);
    _activeContext = nextCtx;
    _panelLoadVersion++;
    setState(() {
      _selection = null;
      _pages = const <OcrPage>[];
      _selectedIndex = -1;
      _errorMessage = null;
      _isLoading = true;
    });
    _scheduleCoalescedReload();
  }

  void _handleClearStartEvent(_OcrClearInvalidationEvent event) {
    if (_disposed || !mounted) return;
    final nextCtx = _ocrSheetContextId(widget.readContext());
    if (!_eventMatchesContext(event, nextCtx)) {
      return;
    }
    _recordPendingClearToken(event, nextCtx);
    _invalidateAndReload(nextCtx);
  }

  void _handleContextSignalChanged() {
    if (_disposed || !mounted) return;
    final nextCtx = _ocrSheetContextId(widget.readContext());
    final newClearEvents =
        widget.invalidationBridge?.eventsSince(_lastBridgeSeq) ??
        const <_OcrClearInvalidationEvent>[];
    if (newClearEvents.isNotEmpty) {
      _lastBridgeSeq = newClearEvents.last.seq;
      var matchedAnyClear = false;
      for (final event in newClearEvents) {
        if (_eventMatchesContext(event, nextCtx)) {
          matchedAnyClear = true;
          _recordPendingClearToken(event, nextCtx);
        }
      }
      if (matchedAnyClear || nextCtx != _activeContext) {
        _invalidateAndReload(nextCtx);
      }
      return;
    }

    if (nextCtx != _activeContext) {
      _invalidateAndReload(nextCtx);
      return;
    }
    _scheduleCoalescedReload();
  }

  void _handleOverlaySignalChanged() {
    if (_disposed || !mounted) return;
    final currentCtx = _ocrSheetContextId(widget.readContext());
    if (currentCtx != _activeContext) {
      _invalidateAndReload(currentCtx);
      return;
    }

    _pendingClearTokens.removeWhere((t) => t.ctx != currentCtx);
    if (_pendingClearTokens.isNotEmpty) {
      final globalEpoch = OcrStorage.globalCacheEpoch;
      final chapterEpoch = OcrStorage.chapterEpochFor(
        currentCtx.sourceKey,
        currentCtx.cid,
        currentCtx.eid,
      );
      final hasPendingClear = OcrStorage.hasPendingClearFor(
        currentCtx.sourceKey,
        currentCtx.cid,
        currentCtx.eid,
      );
      if (!hasPendingClear) {
        final exactIndex = _pendingClearTokens.indexWhere(
          (t) => t.globalEpoch == globalEpoch && t.chapterEpoch == chapterEpoch,
        );
        if (exactIndex >= 0) {
          _pendingClearTokens.removeAt(exactIndex);
          _pendingClearTokens.removeWhere(
            (t) =>
                t.globalEpoch != globalEpoch || t.chapterEpoch != chapterEpoch,
          );
          return;
        }
      } else {
        // While any clear is still pending for this context, do not consume or
        // evict Pending-Clear Tokens based on epoch mismatch when an ordinary
        // notifyOcrOverlayChanged() arrives.
        return;
      }
    }

    _scheduleCoalescedReload();
  }

  void _scheduleCoalescedReload() {
    if (_reloadScheduled || _disposed || !mounted) return;
    _reloadScheduled = true;
    Future.microtask(() {
      _reloadScheduled = false;
      if (_disposed || !mounted) return;
      _loadResults();
    });
  }

  Future<void> _loadResults() async {
    if (_disposed || !mounted) return;
    final ctx = widget.readContext();
    final ctxId = _ocrSheetContextId(ctx);
    final startGlobalEpoch = OcrStorage.globalCacheEpoch;
    final startChapterEpoch = OcrStorage.chapterEpochFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );
    final startedDuringPendingClear = OcrStorage.hasPendingClearFor(
      ctx.sourceKey,
      ctx.cid,
      ctx.eid,
    );
    final startOverlaySeq = ocrOverlayChangedNotifier.value;
    final sig = (
      ctx: ctxId,
      globalEpoch: startGlobalEpoch,
      chapterEpoch: startChapterEpoch,
      overlaySeq: startOverlaySeq,
    );
    if (_isLoadingInFlight && _inFlightSignature == sig) {
      return;
    }

    final requestVersion = ++_panelLoadVersion;
    _isLoadingInFlight = true;
    _inFlightSignature = sig;

    if ((!_isLoading || _errorMessage != null) && mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    OcrSelection? selection;
    Object? loadError;
    try {
      final selector = widget.selectChapter ?? OcrStorage.selectChapter;
      selection = await selector(
        sourceKey: ctx.sourceKey,
        cid: ctx.cid,
        eid: ctx.eid,
        paramHash: ctx.paramHash,
      );
    } catch (e) {
      loadError = e;
    } finally {
      if (_inFlightSignature == sig) {
        _isLoadingInFlight = false;
      }
    }

    if (_disposed || !mounted || requestVersion != _panelLoadVersion) {
      return;
    }

    final latestCtxId = _ocrSheetContextId(widget.readContext());
    if (latestCtxId != ctxId) {
      return;
    }

    if (startedDuringPendingClear ||
        OcrStorage.globalCacheEpoch != startGlobalEpoch ||
        OcrStorage.chapterEpochFor(ctx.sourceKey, ctx.cid, ctx.eid) !=
            startChapterEpoch ||
        OcrStorage.hasPendingClearFor(ctx.sourceKey, ctx.cid, ctx.eid)) {
      setState(() {
        _activeContext = ctxId;
        _selection = null;
        _pages = const <OcrPage>[];
        _selectedIndex = -1;
        _errorMessage = null;
        _isLoading = false;
      });
      return;
    }

    if (loadError != null) {
      setState(() {
        _activeContext = ctxId;
        _selection = null;
        _pages = const <OcrPage>[];
        _selectedIndex = -1;
        _errorMessage = 'Failed to read OCR results: @error'.tlParams({
          'error': '$loadError',
        });
        _isLoading = false;
      });
      return;
    }

    final chapterForPanel = selection?.document.chapters
        .where((c) => c.eid == ctx.eid)
        .firstOrNull;
    final pages = List<OcrPage>.of(chapterForPanel?.pages ?? const <OcrPage>[]);
    final visibleRawIndices =
        widget.readVisibleRawIndices?.call() ?? const <int>{};
    final selectedIndex = pages.indexWhere(
      (p) => visibleRawIndices.contains(p.rawIndex),
    );

    setState(() {
      _activeContext = ctxId;
      _selection = selection;
      _pages = pages;
      _selectedIndex = selectedIndex;
      _errorMessage = null;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const SizedBox(
        height: 180,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final errorMessage = _errorMessage;
    if (errorMessage != null) {
      return SizedBox(
        height: 180,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, color: Colors.red),
                const SizedBox(height: 8),
                Text(errorMessage, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      );
    }
    final selection = _selection;
    if (selection == null) {
      return SizedBox(
        height: 180,
        child: Center(child: Text('未找到当前章节的 OCR 结果'.tl)),
      );
    }

    final doc = selection.document;
    final pages = _pages;
    final visibleRawIndices =
        widget.readVisibleRawIndices?.call() ?? const <int>{};
    final currentRawIndex = visibleRawIndices.isNotEmpty
        ? visibleRawIndices.first
        : null;
    final currentPageNumber = currentRawIndex == null
        ? null
        : currentRawIndex + 1;
    final fallbackPage = widget.readCurrentDisplayPage?.call() ?? 1;
    final existingPageNumbers = pages.map((p) => p.pageNumber).toSet().toList()
      ..sort();
    final current = _selectedIndex >= 0 && _selectedIndex < pages.length
        ? pages[_selectedIndex]
        : null;

    return DefaultTabController(
      length: 2,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.62,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Parameters: @language / @level / correction=@correction'
                        .tlParams({
                          'language': doc.sourceLanguage,
                          'level': doc.recognitionLevel,
                          'correction': doc.usesLanguageCorrection,
                        }),
                  ),
                  if (!selection.matchesCurrentParameters)
                    Text(
                      '与当前设置不同（已回退到最近识别/导入的一组）'.tl,
                      style: TextStyle(color: Colors.orange),
                    ),
                  Text(
                    'paramHash：${selection.paramHash.substring(0, selection.paramHash.length > 12 ? 12 : selection.paramHash.length)}',
                  ),
                  if (current == null)
                    Text(
                      'No OCR data for this page (P@page); chapter data: @pages'
                          .tlParams({
                            'page': currentPageNumber ?? fallbackPage,
                            'pages': existingPageNumbers.isEmpty
                                ? 'None'.tl
                                : existingPageNumbers
                                      .map((p) => 'P$p')
                                      .join(', '),
                          }),
                    ),
                  if (current != null && widget.loadPageSize != null)
                    FutureBuilder<Size?>(
                      key: ValueKey(
                        '${_activeContext.sourceKey}/${_activeContext.cid}/'
                        '${_activeContext.eid}/${_activeContext.paramHash}/'
                        '${current.rawIndex}',
                      ),
                      future: widget.loadPageSize!(current),
                      builder: (_, snapshot) {
                        final decoded = snapshot.data;
                        final text = decoded == null
                            ? 'OCR @w×@h; Flutter not decoded'.tlParams({
                                'w': current.imageWidth,
                                'h': current.imageHeight,
                              })
                            : 'OCR ${current.imageWidth}×${current.imageHeight}；Flutter ${decoded.width.toInt()}×${decoded.height.toInt()}';
                        final mismatch =
                            current.dimensionMismatch == true ||
                            (decoded != null &&
                                (current.imageWidth != decoded.width.toInt() ||
                                    current.imageHeight !=
                                        decoded.height.toInt()));
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(text),
                            if (mismatch)
                              Text(
                                '图像方向/尺寸不一致：OCR 与 Flutter 解码宽高不相同'.tl,
                                style: TextStyle(color: Colors.orange),
                              ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
            if (pages.length > 1 && _selectedIndex >= 0)
              DropdownButton<int>(
                value: _selectedIndex,
                items: List.generate(
                  pages.length,
                  (i) => DropdownMenuItem(
                    value: i,
                    child: Text(
                      'Original page @page'.tlParams({
                        'page': pages[i].pageNumber,
                      }),
                    ),
                  ),
                ),
                onChanged: (value) {
                  if (!mounted) return;
                  setState(() => _selectedIndex = value ?? 0);
                },
              ),
            TabBar(
              tabs: [
                Tab(text: '文本列表'.tl),
                Tab(text: '原始 JSON'.tl),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  current == null
                      ? Center(child: Text('当前页没有 OCR 行'.tl))
                      : ListView.builder(
                          itemCount: current.lines.length,
                          itemBuilder: (_, i) => ListTile(
                            leading: CircleAvatar(child: Text('${i + 1}')),
                            title: Text(current.lines[i].text),
                            subtitle: Text(
                              'confidence=${current.lines[i].confidence.toStringAsFixed(3)}',
                            ),
                          ),
                        ),
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(
                      doc.toPrettyJson(includeRuntimeDiagnostics: true),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

@visibleForTesting
Widget buildTestOcrChapterBatchSheet({
  required OcrChapterBatchController controller,
  bool Function()? canStartBatch,
}) {
  return _OcrChapterBatchSheet(
    controller: controller,
    canStartBatch: canStartBatch ?? () => true,
  );
}

class _OcrChapterBatchSheet extends StatefulWidget {
  const _OcrChapterBatchSheet({
    required this.controller,
    required this.canStartBatch,
  });

  final OcrChapterBatchController controller;
  final bool Function() canStartBatch;

  @override
  State<_OcrChapterBatchSheet> createState() => _OcrChapterBatchSheetState();
}

class _OcrChapterBatchSheetState extends State<_OcrChapterBatchSheet> {
  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    if (!widget.controller.isDisposed) {
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void didUpdateWidget(covariant _OcrChapterBatchSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      if (!oldWidget.controller.isDisposed) {
        oldWidget.controller.removeListener(_onControllerChanged);
      }
      if (!widget.controller.isDisposed) {
        widget.controller.addListener(_onControllerChanged);
      }
    }
  }

  @override
  void dispose() {
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_onControllerChanged);
    }
    super.dispose();
  }

  String _statusLabel(OcrChapterBatchStatus status) {
    return switch (status) {
      OcrChapterBatchStatus.idle => '未开始'.tl,
      OcrChapterBatchStatus.scanning => '扫描缓存中'.tl,
      OcrChapterBatchStatus.running => '识别中'.tl,
      OcrChapterBatchStatus.paused => '已暂停'.tl,
      OcrChapterBatchStatus.completed => '已完成'.tl,
      OcrChapterBatchStatus.completedWithErrors => '完成（含失败）'.tl,
      OcrChapterBatchStatus.cancelled => '已取消'.tl,
    };
  }

  String _pageStatusLabel(OcrChapterBatchPageStatus status) {
    return switch (status) {
      OcrChapterBatchPageStatus.pending => '待处理'.tl,
      OcrChapterBatchPageStatus.running => '识别中'.tl,
      OcrChapterBatchPageStatus.succeeded => '成功'.tl,
      OcrChapterBatchPageStatus.cachedSkipped => '缓存跳过'.tl,
      OcrChapterBatchPageStatus.failed => '失败'.tl,
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller.isDisposed) {
      return const SizedBox.shrink();
    }
    final status = controller.status;
    final hasCurrentRun =
        status != OcrChapterBatchStatus.idle &&
        !controller.isStaleFromContextChange;
    final canStart = widget.canStartBatch() && !controller.isActive;
    final failedPages = controller.failedPages;
    final pages = controller.pages;
    final theme = Theme.of(context);

    return SafeArea(
      key: const ValueKey('ocr_batch_details_sheet'),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '整章批量 OCR'.tl,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Chip(
                    label: Text(
                      hasCurrentRun ? _statusLabel(status) : '未开始'.tl,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!hasCurrentRun) ...[
                Text(
                  controller.isStaleFromContextChange
                      ? '章节、图片或 OCR 参数已变更，旧批量任务已失效。'.tl
                      : '将按物理页面顺序识别当前章节全部未缓存页面。'.tl,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const ValueKey('ocr_batch_sheet_start_button'),
                  onPressed: canStart
                      ? () => unawaited(controller.start())
                      : null,
                  icon: const Icon(Icons.play_arrow),
                  label: Text('开始整章批量 OCR'.tl),
                ),
              ] else ...[
                LinearProgressIndicator(value: controller.progress),
                const SizedBox(height: 8),
                Text(
                  'Total progress: @done / @total pages (@percent%)'.tlParams({
                    'done': controller.settledCount,
                    'total': controller.totalCount,
                    'percent': (controller.progress * 100).round(),
                  }),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Text(
                      'Recognized: @count'.tlParams({
                        'count': controller.succeededCount,
                      }),
                    ),
                    Text(
                      'Cache skipped: @count'.tlParams({
                        'count': controller.cachedSkippedCount,
                      }),
                    ),
                    Text(
                      'Failed: @count'.tlParams({
                        'count': controller.failedCount,
                      }),
                    ),
                    Text(
                      'Pending: @count'.tlParams({
                        'count': controller.remainingCount,
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (controller.canPause)
                      FilledButton.tonalIcon(
                        key: const ValueKey('ocr_batch_sheet_pause_button'),
                        onPressed: controller.pause,
                        icon: const Icon(Icons.pause),
                        label: Text('暂停'.tl),
                      ),
                    if (controller.canResume)
                      FilledButton.icon(
                        key: const ValueKey('ocr_batch_sheet_resume_button'),
                        onPressed: controller.resume,
                        icon: const Icon(Icons.play_arrow),
                        label: Text('恢复'.tl),
                      ),
                    if (controller.canCancel)
                      OutlinedButton.icon(
                        key: const ValueKey('ocr_batch_sheet_cancel_button'),
                        onPressed: controller.cancel,
                        icon: const Icon(Icons.close),
                        label: Text('取消'.tl),
                      ),
                    if (controller.canRetryFailedPages)
                      FilledButton.icon(
                        key: const ValueKey('ocr_batch_sheet_retry_button'),
                        onPressed: () =>
                            unawaited(controller.retryFailedPages()),
                        icon: const Icon(Icons.refresh),
                        label: Text('仅重试失败页面'.tl),
                      ),
                    if (!controller.isActive && canStart)
                      OutlinedButton.icon(
                        key: const ValueKey('ocr_batch_sheet_restart_button'),
                        onPressed: () => unawaited(controller.start()),
                        icon: const Icon(Icons.play_arrow),
                        label: Text('重新检查并运行'.tl),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (failedPages.isNotEmpty) ...[
                  Text(
                    'Failed pages (@count)'.tlParams({
                      'count': failedPages.length,
                    }),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 130),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: failedPages.length,
                      itemBuilder: (_, index) {
                        final item = failedPages[index];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.error_outline,
                            color: theme.colorScheme.error,
                          ),
                          title: Text(
                            'Page @page'.tlParams({'page': item.pageNumber}),
                          ),
                          subtitle: Text(
                            item.errorMessage ?? '识别失败'.tl,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      },
                    ),
                  ),
                  const Divider(),
                ],
                Text(
                  'Page status (@count)'.tlParams({'count': pages.length}),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: ListView.builder(
                    itemCount: pages.length,
                    itemBuilder: (_, index) {
                      final item = pages[index];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Page @page'.tlParams({'page': item.pageNumber}),
                        ),
                        subtitle: item.errorMessage != null
                            ? Text(
                                item.errorMessage!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : null,
                        trailing: Text(_pageStatusLabel(item.status)),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
