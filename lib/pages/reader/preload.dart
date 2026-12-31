part of 'reader.dart';

class ReaderPreloadTarget {
  final int chapter;
  final String eid;
  final int rawPage1Based;
  final String imageKey;
  final bool precacheInMemory;

  const ReaderPreloadTarget({
    required this.chapter,
    required this.eid,
    required this.rawPage1Based,
    required this.imageKey,
    this.precacheInMemory = false,
  });

  @override
  bool operator ==(Object other) {
    return other is ReaderPreloadTarget &&
        other.chapter == chapter &&
        other.eid == eid &&
        other.rawPage1Based == rawPage1Based &&
        other.imageKey == imageKey &&
        other.precacheInMemory == precacheInMemory;
  }

  @override
  int get hashCode =>
      Object.hash(chapter, eid, rawPage1Based, imageKey, precacheInMemory);

  @override
  String toString() =>
      'ReaderPreloadTarget(ch=$chapter, eid=$eid, raw=$rawPage1Based, key=$imageKey, mem=$precacheInMemory)';
}

enum ReaderFollowingChapterSkipReason {
  downloaded,
  cooldown,
  emptyImages,
  noVisibleScreens,
  inaccessible,
}

class ReaderFollowingChapter {
  final int chapter;
  final String eid;
  final List<String>? images;
  final List<DisplayScreen>? screens;
  final ReaderFollowingChapterSkipReason? skipReason;

  const ReaderFollowingChapter({
    required this.chapter,
    required this.eid,
    this.images,
    this.screens,
    this.skipReason,
  });
}

class ReaderPreloadPlan {
  final List<ReaderPreloadTarget> targets;
  final int nextChapterLogicalLimit;
  final bool needsNextChapterPages;

  const ReaderPreloadPlan({
    required this.targets,
    required this.nextChapterLogicalLimit,
    required this.needsNextChapterPages,
  });
}

/// Computes the fixed logical-page lookahead preload plan from the current
/// reading position, spanning consecutive following chapters without expanding
/// the budget N when chapters are skipped or pages are filtered.
ReaderPreloadPlan computeReaderPreloadPlan({
  required int currentChapter,
  required String currentEid,
  required List<String> currentImages,
  required List<DisplayScreen> currentScreens,
  required int currentPage,
  required int preloadCount,
  required bool isGallery,
  int? nextChapter,
  String? nextEid,
  List<String>? nextImages,
  List<DisplayScreen>? nextScreens,
  List<ReaderFollowingChapter>? followingChapters,
}) {
  if (preloadCount <= 0 || currentImages.isEmpty) {
    return const ReaderPreloadPlan(
      targets: <ReaderPreloadTarget>[],
      nextChapterLogicalLimit: 0,
      needsNextChapterPages: false,
    );
  }

  final safePage = currentPage < 0 ? 0 : currentPage;
  final remainingCurrentScreens =
      (currentScreens.length - safePage).clamp(0, currentScreens.length);
  final nextChapterLogicalLimit =
      math.max(0, preloadCount - remainingCurrentScreens);

  final effectiveFollowing =
      followingChapters ??
      (nextChapter != null
          ? <ReaderFollowingChapter>[
              ReaderFollowingChapter(
                chapter: nextChapter,
                eid: nextEid ?? '0',
                images: nextImages,
                screens: nextScreens,
              ),
            ]
          : const <ReaderFollowingChapter>[]);

  final needsNextChapterPages =
      effectiveFollowing.isNotEmpty && nextChapterLogicalLimit > 0;

  final targets = <ReaderPreloadTarget>[];

  // Immediate next screen in current chapter first (highest priority).
  final forwardEnd = math.min(currentScreens.length, safePage + preloadCount);
  final firstForwardScreen = safePage + 1;
  if (firstForwardScreen >= 1 && firstForwardScreen <= forwardEnd) {
    final screen = currentScreens[firstForwardScreen - 1];
    for (final rawIdx0Based in screen.rawImageIndices) {
      if (rawIdx0Based >= 0 && rawIdx0Based < currentImages.length) {
        targets.add(
          ReaderPreloadTarget(
            chapter: currentChapter,
            eid: currentEid,
            rawPage1Based: rawIdx0Based + 1,
            imageKey: currentImages[rawIdx0Based],
            precacheInMemory: isGallery,
          ),
        );
      }
    }
  }

  // Immediate previous screen in Gallery mode (for instant back-navigation).
  if (isGallery) {
    final prevScreenIndex = safePage - 1;
    if (prevScreenIndex >= 1 && prevScreenIndex <= currentScreens.length) {
      final screen = currentScreens[prevScreenIndex - 1];
      for (final rawIdx0Based in screen.rawImageIndices) {
        if (rawIdx0Based >= 0 && rawIdx0Based < currentImages.length) {
          targets.add(
            ReaderPreloadTarget(
              chapter: currentChapter,
              eid: currentEid,
              rawPage1Based: rawIdx0Based + 1,
              imageKey: currentImages[rawIdx0Based],
              precacheInMemory: true,
            ),
          );
        }
      }
    }
  }

  // Remaining forward screens in current chapter within window N.
  for (int s = firstForwardScreen + 1; s <= forwardEnd; s++) {
    final screen = currentScreens[s - 1];
    for (final rawIdx0Based in screen.rawImageIndices) {
      if (rawIdx0Based >= 0 && rawIdx0Based < currentImages.length) {
        targets.add(
          ReaderPreloadTarget(
            chapter: currentChapter,
            eid: currentEid,
            rawPage1Based: rawIdx0Based + 1,
            imageKey: currentImages[rawIdx0Based],
            precacheInMemory: false,
          ),
        );
      }
    }
  }

  // Remaining window spilled sequentially across consecutive chapters in the same group.
  if (needsNextChapterPages) {
    var budgetLeft = nextChapterLogicalLimit;
    for (final fc in effectiveFollowing) {
      if (budgetLeft <= 0) break;
      if (fc.skipReason != null) {
        continue;
      }
      final imgs = fc.images;
      final scrs = fc.screens;
      if (imgs == null) {
        // Sequential boundary: wait for this chapter's page list before planning past it.
        break;
      }
      if (imgs.isEmpty || scrs == null || scrs.isEmpty) {
        continue;
      }
      final take = math.min(scrs.length, budgetLeft);
      for (int i = 0; i < take; i++) {
        final screen = scrs[i];
        for (final rawIdx0Based in screen.rawImageIndices) {
          if (rawIdx0Based >= 0 && rawIdx0Based < imgs.length) {
            targets.add(
              ReaderPreloadTarget(
                chapter: fc.chapter,
                eid: fc.eid,
                rawPage1Based: rawIdx0Based + 1,
                imageKey: imgs[rawIdx0Based],
                precacheInMemory: false,
              ),
            );
          }
        }
      }
      budgetLeft -= take;
    }
  }

  return ReaderPreloadPlan(
    targets: targets,
    nextChapterLogicalLimit: nextChapterLogicalLimit,
    needsNextChapterPages: needsNextChapterPages,
  );
}

class _PreloadQueueEntry {
  final ReaderPreloadTarget target;
  final String cacheKey;

  const _PreloadQueueEntry({
    required this.target,
    required this.cacheKey,
  });
}

class _InFlightPreloadInfo {
  final int chapter;
  final String eid;
  final int generation;
  final PreloadCancelSignal cancelSignal;

  _InFlightPreloadInfo({
    required this.chapter,
    required this.eid,
    required this.generation,
    PreloadCancelSignal? cancelSignal,
  }) : cancelSignal = cancelSignal ?? PreloadCancelSignal();
}

typedef PreloadDiskCacheRecheckScheduler =
    VoidCallback Function(Duration delay, VoidCallback callback);

@visibleForTesting
PreloadDiskCacheRecheckScheduler? debugPreloadDiskCacheRecheckScheduler;

@visibleForTesting
Duration? debugPreloadDiskCacheRecheckDelayOverride;

@visibleForTesting
Duration? debugPreloadFailureCooldownOverride;

@visibleForTesting
DateTime Function() debugPreloadClock = DateTime.now;

class _DiskCacheRecheckState {
  final String cacheKey;
  final ReaderPreloadTarget target;
  final int expectedGen;
  int attemptCount = 0;
  bool cancelled = false;
  bool checking = false;
  VoidCallback? cancelScheduled;

  _DiskCacheRecheckState({
    required this.cacheKey,
    required this.target,
    required this.expectedGen,
  });
}

class _ReaderPreloadController {
  static const int maxConcurrentPreloads = 2;
  static const int maxDiskCacheRecheckAttempts = 3;
  static const Duration _defaultDiskCacheRecheckDelay =
      Duration(milliseconds: 20);
  static const Duration _defaultPreloadFailureCooldownDuration =
      Duration(seconds: 30);
  static const int maxConsecutiveSkippedChapters = 5;
  static const int maxConsecutiveChapterFetchFailures = 5;
  static const int maxScannedFollowingChapters = 16;

  static Duration get _preloadFailureCooldownDuration =>
      debugPreloadFailureCooldownOverride ??
      _defaultPreloadFailureCooldownDuration;

  final ReaderState reader;

  int _generation = 0;
  bool _disposed = false;
  bool _syncScheduled = false;
  bool _awaitingChapterLoad = true;
  int? _lastObservedPreloadCount;
  int? _lastObservedPage;
  int _consecutiveChapterFetchFailures = 0;

  final Map<String, List<String>> _chapterImagesCache = {};
  final Map<String, Future<Res<List<String>>>> _inFlightChapterLoads = {};
  final Map<String, DateTime> _preloadChapterFailureCooldown = {};
  final Set<String> _preloadEmptyChapterKeys = {};
  final Set<String> _fetchingChapterKeys = {};

  final List<_PreloadQueueEntry> _queue = [];
  final Map<String, _PreloadQueueEntry> _queuedMap = {};
  final Map<String, _InFlightPreloadInfo> _inFlightPreloads = {};
  final Map<String, ReaderPreloadTarget> _currentChapterTargetsByCacheKey = {};
  final Set<int> _currentChapterWindowRawIndices = {};
  final Set<String> _watchedInFlightKeys = {};
  final Map<String, _DiskCacheRecheckState> _diskCacheRechecks = {};
  final Map<int, ReaderPreloadTarget> _notifiedReadyTargetsByRawIndex = {};
  int _activeMemoryPrecacheCount = 0;
  Set<String> _desiredPreloadKeys = {};
  final ValueNotifier<int> preloadProgressNotifier = ValueNotifier<int>(0);

  /// (done, total) for the current desired preload window. Targets already
  /// cached never enter the queue, so they count as done.
  (int, int) get preloadProgress {
    final total = _desiredPreloadKeys.length;
    if (total == 0) return (0, 0);
    final pending = _queue.length +
        _inFlightPreloads.keys.where(_desiredPreloadKeys.contains).length;
    return ((total - pending).clamp(0, total), total);
  }

  void _bumpPreloadProgress() => preloadProgressNotifier.value++;

  _ReaderPreloadController(this.reader);

  bool get hasPendingWork =>
      _syncScheduled ||
      _fetchingChapterKeys.isNotEmpty ||
      _queue.isNotEmpty ||
      _inFlightPreloads.isNotEmpty ||
      _activeMemoryPrecacheCount > 0 ||
      _diskCacheRechecks.isNotEmpty;

  void init() {
    _lastObservedPreloadCount = reader.preloadImageCount;
    _lastObservedPage = reader.page;
    _consecutiveChapterFetchFailures = 0;
    appdata.settings.addListener(_onSettingsChanged);
    ImageDownloader.addForegroundStartListener(_onForegroundLoadStarted);
  }

  void dispose() {
    _disposed = true;
    _generation++;
    _consecutiveChapterFetchFailures = 0;
    _lastObservedPage = null;
    appdata.settings.removeListener(_onSettingsChanged);
    ImageDownloader.removeForegroundStartListener(_onForegroundLoadStarted);
    _clearQueue();
    _cancelAllInFlightPreloads();
    _clearOcrPreloadTracking(notifyReader: false);
    _chapterImagesCache.clear();
    _inFlightChapterLoads.clear();
    _preloadChapterFailureCooldown.clear();
    _preloadEmptyChapterKeys.clear();
    _fetchingChapterKeys.clear();
  }

  void _cancelDiskCacheRecheck(String cacheKey) {
    final existing = _diskCacheRechecks.remove(cacheKey);
    if (existing == null) return;
    existing.cancelled = true;
    final cancel = existing.cancelScheduled;
    existing.cancelScheduled = null;
    cancel?.call();
  }

  void _cancelAllDiskCacheRechecks() {
    if (_diskCacheRechecks.isEmpty) return;
    final entries = _diskCacheRechecks.values.toList(growable: false);
    _diskCacheRechecks.clear();
    for (final entry in entries) {
      entry.cancelled = true;
      final cancel = entry.cancelScheduled;
      entry.cancelScheduled = null;
      cancel?.call();
    }
  }

  void _clearOcrPreloadTracking({required bool notifyReader}) {
    _cancelAllDiskCacheRechecks();
    _currentChapterTargetsByCacheKey.clear();
    _currentChapterWindowRawIndices.clear();
    _watchedInFlightKeys.clear();
    _notifiedReadyTargetsByRawIndex.clear();
    if (notifyReader && !_disposed && reader.mounted) {
      reader.onPreloadWindowUpdatedForOcr(const <int>{});
    }
  }

  void _onSettingsChanged() {
    if (_disposed || !reader.mounted) return;
    final currentCount = reader.preloadImageCount;
    if (currentCount != _lastObservedPreloadCount) {
      _lastObservedPreloadCount = currentCount;
      if (currentCount <= 0) {
        _generation++;
        _clearQueue();
        _cancelAllInFlightPreloads();
        _clearOcrPreloadTracking(notifyReader: true);
      } else {
        scheduleSync();
      }
    }
  }

  void _onForegroundLoadStarted(String cacheKey) {
    if (_disposed) return;
    final removed = _queuedMap.remove(cacheKey);
    if (removed != null) {
      _queue.removeWhere((e) => e.cacheKey == cacheKey);
    }
    final target =
        removed?.target ?? _currentChapterTargetsByCacheKey[cacheKey];
    if (target != null && !target.imageKey.startsWith('file://')) {
      final inFlightFuture = ImageDownloader.watchInFlightCompletion(cacheKey);
      if (inFlightFuture != null) {
        _attachInFlightCompletionWatcher(
          cacheKey,
          target,
          inFlightFuture,
          expectedGen: _generation,
        );
      } else {
        scheduleSync();
      }
    }
  }

  String _chapterKey(int targetChapter, String targetEid) =>
      '${reader.type.sourceKey}\u0000${reader.cid}\u0000$targetChapter\u0000$targetEid';

  String? _rawChapterEid(int targetChapter) =>
      reader.widget.chapters?.ids.elementAtOrNull(targetChapter - 1);

  String _chapterEid(int targetChapter) => _rawChapterEid(targetChapter) ?? '0';

  bool isChapterDownloadedSafely(int targetChapter) {
    if (reader.type == ComicType.local) return true;
    try {
      return LocalManager().isDownloaded(
        reader.cid,
        reader.type,
        targetChapter,
        reader.widget.chapters,
      );
    } catch (_) {
      return false;
    }
  }

  int _maxChapterInCurrentGroup(int currentChapter) {
    final chapters = reader.widget.chapters;
    if (chapters == null) return currentChapter;
    final maxCh = chapters.length;
    if (!chapters.isGrouped) {
      return maxCh;
    }
    var cumulativeEnd = 0;
    for (int g = 0; g < chapters.groupCount; g++) {
      cumulativeEnd += chapters.getGroupByIndex(g).length;
      if (currentChapter <= cumulativeEnd) {
        return cumulativeEnd;
      }
    }
    return maxCh;
  }

  List<DisplayScreen> _computeScreensForImageCount(int totalImages) {
    return computeVisibleScreensPipeline(
      totalImages: totalImages,
      skipFront: appdata.settings.getSkipFrontPages(
        reader.cid,
        reader.type.sourceKey,
      ),
      skipEnd: appdata.settings.getSkipEndPages(
        reader.cid,
        reader.type.sourceKey,
      ),
      tempShowAllPages: false,
      isContinuous: reader.mode.isContinuous,
      imagesPerPage: reader.imagesPerPage,
      showSingleImageOnFirstPage: reader.showSingleImageOnFirstPage(),
      hideFilteredInMultiPage: appdata.settings.getHideFilteredInMultiPage(
        reader.cid,
        reader.type.sourceKey,
      ),
      combinationFilterMode: appdata.settings.getCombinationFilterMode(
        reader.cid,
        reader.type.sourceKey,
      ),
    );
  }

  Future<Res<List<String>>> loadChapterImages(
    int targetChapter, {
    bool forPreload = false,
    bool forceRefresh = false,
  }) async {
    if (_disposed) {
      return const Res.error('Disposed');
    }
    final targetEid = _chapterEid(targetChapter);
    final key = _chapterKey(targetChapter, targetEid);
    final expectedCid = reader.cid;
    final expectedSourceKey = reader.type.sourceKey;

    if (isChapterDownloadedSafely(targetChapter)) {
      if (forPreload) {
        return const Res.error('Downloaded locally');
      }
      try {
        final localImages = await LocalManager().getImages(
          reader.cid,
          reader.type,
          targetChapter,
        );
        return Res(localImages);
      } catch (e) {
        return Res.error(e.toString());
      }
    }

    if (forceRefresh) {
      _chapterImagesCache.remove(key);
      _preloadChapterFailureCooldown.remove(key);
      _preloadEmptyChapterKeys.remove(key);
    }

    final cached = _chapterImagesCache[key];
    if (cached != null) {
      return Res(cached);
    }

    if (forPreload) {
      if (_preloadEmptyChapterKeys.contains(key)) {
        return const Res(<String>[]);
      }
      final cooldownUntil = _preloadChapterFailureCooldown[key];
      if (cooldownUntil != null &&
          debugPreloadClock().isBefore(cooldownUntil)) {
        return const Res.error('Preload cooldown');
      }
    }

    final existing = _inFlightChapterLoads[key];
    if (existing != null) {
      return await existing;
    }

    final comicSource = reader.type.comicSource;
    final loader = comicSource?.loadComicPages;
    if (loader == null) {
      return const Res.error('Comic source does not support loading pages');
    }

    final cp = reader.widget.chapters?.ids.elementAtOrNull(targetChapter - 1);
    final requestGen = _generation;
    final future = () async {
      try {
        final res = await loader(expectedCid, cp);
        if (!_disposed &&
            reader.cid == expectedCid &&
            reader.type.sourceKey == expectedSourceKey) {
          if (!res.error && res.data.isNotEmpty) {
            _chapterImagesCache[key] = List<String>.unmodifiable(res.data);
            _preloadChapterFailureCooldown.remove(key);
            _preloadEmptyChapterKeys.remove(key);
            if (forPreload && _generation == requestGen) {
              _consecutiveChapterFetchFailures = 0;
            }
          } else if (forPreload) {
            if (!res.error && res.data.isEmpty) {
              _preloadEmptyChapterKeys.add(key);
              _preloadChapterFailureCooldown.remove(key);
            } else {
              _preloadChapterFailureCooldown[key] =
                  debugPreloadClock().add(_preloadFailureCooldownDuration);
              if (_generation == requestGen) {
                _consecutiveChapterFetchFailures++;
              }
            }
          }
        }
        return res;
      } catch (e) {
        if (forPreload &&
            !_disposed &&
            reader.cid == expectedCid &&
            reader.type.sourceKey == expectedSourceKey) {
          _preloadChapterFailureCooldown[key] =
              debugPreloadClock().add(_preloadFailureCooldownDuration);
          if (_generation == requestGen) {
            _consecutiveChapterFetchFailures++;
          }
        }
        return Res<List<String>>.error(e.toString());
      }
    }();

    _inFlightChapterLoads[key] = future;
    future.whenComplete(() {
      if (identical(_inFlightChapterLoads[key], future)) {
        _inFlightChapterLoads.remove(key);
      }
    });
    return await future;
  }

  void onChapterChanged(int newChapter) {
    _generation++;
    _awaitingChapterLoad = true;
    _consecutiveChapterFetchFailures = 0;
    _lastObservedPage = null;
    _clearQueue();
    _clearOcrPreloadTracking(notifyReader: true);
    final newEid = _chapterEid(newChapter);
    _cancelInFlightPreloadsExcept(eid: newEid);    _desiredPreloadKeys = {};
    _bumpPreloadProgress();

  }

  void onChapterLoaded(int loadedChapter) {
    if (loadedChapter == reader.chapter) {
      _awaitingChapterLoad = false;
      _lastObservedPage = reader.page;
      scheduleSync();
    }
  }

  void onChapterLoadFailed() {
    _awaitingChapterLoad = true;
    _clearQueue();
    _clearOcrPreloadTracking(notifyReader: true);    _desiredPreloadKeys = {};
    _bumpPreloadProgress();

  }

  void resetForNewComic(String? oldSourceKey, String oldCid) {
    _generation++;
    _awaitingChapterLoad = true;
    _consecutiveChapterFetchFailures = 0;
    _lastObservedPage = null;
    _clearQueue();
    _cancelAllInFlightPreloads();
    _clearOcrPreloadTracking(notifyReader: true);
    _chapterImagesCache.clear();
    _inFlightChapterLoads.clear();
    _preloadChapterFailureCooldown.clear();
    _preloadEmptyChapterKeys.clear();
    _fetchingChapterKeys.clear();    _desiredPreloadKeys = {};
    _bumpPreloadProgress();

  }

  void scheduleSync() {
    if (_disposed || _syncScheduled || !reader.mounted) return;
    _syncScheduled = true;
    final binding = WidgetsBinding.instance;
    if (binding.hasScheduledFrame ||
        binding.schedulerPhase != SchedulerPhase.idle) {
      binding.addPostFrameCallback((_) {
        Future.microtask(_runSync);
      });
    } else {
      Future.microtask(_runSync);
    }
  }

  void _clearQueue() {
    _queue.clear();
    _queuedMap.clear();
  }

  void _cancelAllInFlightPreloads() {
    final infos = _inFlightPreloads.values.toList();
    _inFlightPreloads.clear();
    for (final info in infos) {
      info.cancelSignal.cancel();
    }
  }

  void _cancelInFlightPreloadsExcept({required String eid}) {
    final keysToCancel = <String>[];
    final signalsToCancel = <PreloadCancelSignal>[];
    _inFlightPreloads.forEach((key, info) {
      if (info.eid != eid) {
        keysToCancel.add(key);
        signalsToCancel.add(info.cancelSignal);
      }
    });
    for (final key in keysToCancel) {
      _inFlightPreloads.remove(key);
    }
    for (final signal in signalsToCancel) {
      signal.cancel();
    }
  }

  void _evictInFlightPreloadsOutsideDesired(Set<String> desiredCacheKeys) {
    final keysToEvict = <String>[];
    final signalsToCancel = <PreloadCancelSignal>[];
    _inFlightPreloads.forEach((key, info) {
      if (!desiredCacheKeys.contains(key)) {
        keysToEvict.add(key);
        signalsToCancel.add(info.cancelSignal);
      }
    });
    for (final key in keysToEvict) {
      _inFlightPreloads.remove(key);
    }
    for (final signal in signalsToCancel) {
      signal.cancel();
    }
  }

  void _runSync() {
    _syncScheduled = false;
    if (_disposed || !reader.mounted) return;
    if (_awaitingChapterLoad ||
        reader.isLoading ||
        reader.images == null ||
        reader.images!.isEmpty) {
      _clearQueue();
      _clearOcrPreloadTracking(notifyReader: true);
      return;
    }

    final preloadCount = reader.preloadImageCount;
    _lastObservedPreloadCount = preloadCount;
    if (preloadCount <= 0) {
      _generation++;
      _clearQueue();
      _cancelAllInFlightPreloads();
      _clearOcrPreloadTracking(notifyReader: true);
      return;
    }

    final currentChapter = reader.chapter;
    final currentEid = reader.eid;
    final currentImages = reader.images!;
    final currentScreens = reader.visibleScreens;

    final observedPage = reader.page;
    if (_lastObservedPage != observedPage) {
      _lastObservedPage = observedPage;
      _consecutiveChapterFetchFailures = 0;
    }

    final safePage = observedPage < 0 ? 0 : observedPage;
    final remainingCurrentScreens =
        (currentScreens.length - safePage).clamp(0, currentScreens.length);
    var remainingBudget = math.max(0, preloadCount - remainingCurrentScreens);

    final chapters = reader.widget.chapters;
    final maxChapterInGroup = _maxChapterInCurrentGroup(currentChapter);
    final followingInputs = <ReaderFollowingChapter>[];
    (int chapter, String eid)? chapterToFetch;

    if (chapters != null &&
        remainingBudget > 0 &&
        currentChapter < maxChapterInGroup &&
        !reader.isLastChapterOfGroup) {
      int consecutiveSkips = 0;
      int scanned = 0;
      final now = debugPreloadClock();

      for (int ch = currentChapter + 1;
          ch <= maxChapterInGroup && remainingBudget > 0;
          ch++) {
        if (scanned >= maxScannedFollowingChapters) {
          break;
        }
        scanned++;

        final rawEid = _rawChapterEid(ch);
        if (ch < 1 || ch > reader.maxChapter || rawEid == null) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: '0',
              skipReason: ReaderFollowingChapterSkipReason.inaccessible,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        if (isChapterDownloadedSafely(ch)) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.downloaded,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        final key = _chapterKey(ch, rawEid);
        if (_preloadEmptyChapterKeys.contains(key)) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.emptyImages,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        final cooldownUntil = _preloadChapterFailureCooldown[key];
        if (cooldownUntil != null && now.isBefore(cooldownUntil)) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.cooldown,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        if (reader.type.comicSource?.loadComicPages == null) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.inaccessible,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        final cachedImages = _chapterImagesCache[key];
        if (cachedImages == null) {
          if (_consecutiveChapterFetchFailures >=
              maxConsecutiveChapterFetchFailures) {
            break;
          }
          chapterToFetch = (ch, rawEid);
          followingInputs.add(
            ReaderFollowingChapter(chapter: ch, eid: rawEid),
          );
          break;
        }

        if (cachedImages.isEmpty) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.emptyImages,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        final screens = _computeScreensForImageCount(cachedImages.length);
        if (screens.isEmpty) {
          followingInputs.add(
            ReaderFollowingChapter(
              chapter: ch,
              eid: rawEid,
              skipReason: ReaderFollowingChapterSkipReason.noVisibleScreens,
            ),
          );
          consecutiveSkips++;
          if (consecutiveSkips >= maxConsecutiveSkippedChapters) {
            break;
          }
          continue;
        }

        consecutiveSkips = 0;
        followingInputs.add(
          ReaderFollowingChapter(
            chapter: ch,
            eid: rawEid,
            images: cachedImages,
            screens: screens,
          ),
        );
        remainingBudget = math.max(0, remainingBudget - screens.length);
      }
    }

    final plan = computeReaderPreloadPlan(
      currentChapter: currentChapter,
      currentEid: currentEid,
      currentImages: currentImages,
      currentScreens: currentScreens,
      currentPage: reader.page,
      preloadCount: preloadCount,
      isGallery: reader.mode.isGallery,
      followingChapters: followingInputs,
    );

    if (chapterToFetch != null) {
      _ensureChapterImagesLoaded(
        chapterToFetch.$1,
        chapterToFetch.$2,
        _generation,
      );
    }

    final sourceKey = reader.type.comicSource?.key;
    _currentChapterTargetsByCacheKey.clear();
    _currentChapterWindowRawIndices.clear();
    final localFileTargetsForOcr = <(String, ReaderPreloadTarget)>[];
    for (final target in plan.targets) {
      if (target.chapter == currentChapter && target.eid == currentEid) {
        final rawIndex = target.rawPage1Based - 1;
        if (rawIndex >= 0 && rawIndex < currentImages.length) {
          _currentChapterWindowRawIndices.add(rawIndex);
          final cacheKey = ImageDownloader.comicImageCacheKey(
            target.imageKey,
            sourceKey,
            reader.cid,
            target.eid,
          );
          if (!_currentChapterTargetsByCacheKey.containsKey(cacheKey)) {
            _currentChapterTargetsByCacheKey[cacheKey] = target;
            if (target.imageKey.startsWith('file://')) {
              localFileTargetsForOcr.add((cacheKey, target));
            }
          }
        }
      }
    }
    _reconcileOcrTrackingWithWindow(sourceKey);
    reader.onPreloadWindowUpdatedForOcr(
      Set<int>.unmodifiable(_currentChapterWindowRawIndices),
    );
    for (final entry in localFileTargetsForOcr) {
      unawaited(
        _verifyLocalFileReadyForOcr(
          entry.$1,
          entry.$2,
          expectedGen: _generation,
        ),
      );
    }
    for (final entry in _currentChapterTargetsByCacheKey.entries) {
      final cacheKey = entry.key;
      final target = entry.value;
      if (target.imageKey.startsWith('file://')) {
        continue;
      }
      if (_hasAlreadyNotifiedTarget(target)) {
        continue;
      }
      if (!_inFlightPreloads.containsKey(cacheKey) &&
          !ImageDownloader.isLoading(cacheKey)) {
        unawaited(
          _checkExistingDiskCacheInWindowForOcr(
            cacheKey,
            target,
            expectedGen: _generation,
          ),
        );
      }
    }

    final desiredOrder = <String, _PreloadQueueEntry>{};
    for (final target in plan.targets) {
      if (target.imageKey.startsWith('file://') && !target.precacheInMemory) {
        continue;
      }
      final cacheKey = ImageDownloader.comicImageCacheKey(
        target.imageKey,
        sourceKey,
        reader.cid,
        target.eid,
      );
      if (desiredOrder.containsKey(cacheKey)) {
        continue;
      }
      desiredOrder[cacheKey] = _PreloadQueueEntry(
        target: target,
        cacheKey: cacheKey,
      );
    }

    // Keep currently displayed screen's in-flight preload alive too (e.g. when
    // switching into page 1 of a preloaded chapter before ComicImage mounts).
    final retainedCacheKeys = desiredOrder.keys.toSet();
    if (safePage >= 1 && safePage <= currentScreens.length) {
      final currentScreen = currentScreens[safePage - 1];
      for (final rawIdx0Based in currentScreen.rawImageIndices) {
        if (rawIdx0Based >= 0 && rawIdx0Based < currentImages.length) {
          retainedCacheKeys.add(
            ImageDownloader.comicImageCacheKey(
              currentImages[rawIdx0Based],
              sourceKey,
              reader.cid,
              currentEid,
            ),
          );
        }
      }
    }

    // Immediately evict any in-flight tasks that slid out of the current window
    // so their background leases cancel and logical concurrency slots free up
    // synchronously before _pumpQueue().
    _evictInFlightPreloadsOutsideDesired(retainedCacheKeys);
    if (reader.isImageProcessingActive) {
      final retainedLogicalIds = <String>{};
      for (final target in plan.targets) {
        retainedLogicalIds.add(
          reader.buildLogicalPageRef(
            rawImageIndex: target.rawPage1Based - 1,
            imageKey: target.imageKey,
            chapterOverride: target.chapter,
            eidOverride: target.eid,
          ).logicalPageId,
        );
      }
      for (final screen in currentScreens) {
        for (final frag in screen.fragments) {
          if (frag.rawImageIndex >= 0 &&
              frag.rawImageIndex < currentImages.length) {
            retainedLogicalIds.add(
              reader.buildLogicalPageRef(
                rawImageIndex: frag.rawImageIndex,
                imageKey: currentImages[frag.rawImageIndex],
                subPageIndex: frag.subPageIndex,
                cropRect: frag.cropRect,
              ).logicalPageId,
            );
          }
        }
      }
      reader.processingScheduler.cancelPreloadsOutside(retainedLogicalIds);
    }

    _queue.clear();
    _queuedMap.clear();

    for (final entry in desiredOrder.values) {
      if (_inFlightPreloads.containsKey(entry.cacheKey)) {
        continue;
      }
      if (!entry.target.imageKey.startsWith('file://')) {
        final inFlightFuture = ImageDownloader.watchInFlightCompletion(
          entry.cacheKey,
        );
        if (inFlightFuture != null) {
          _attachInFlightCompletionWatcher(
            entry.cacheKey,
            entry.target,
            inFlightFuture,
            expectedGen: _generation,
          );
          continue;
        }
      }
      _queue.add(entry);
      _queuedMap[entry.cacheKey] = entry;
    }

    _desiredPreloadKeys = desiredOrder.keys.toSet();
    _pumpQueue();
    _bumpPreloadProgress();
  }

  bool _isSamePreloadTargetIdentity(
    ReaderPreloadTarget a,
    ReaderPreloadTarget b,
  ) {
    return a.chapter == b.chapter &&
        a.eid == b.eid &&
        a.rawPage1Based == b.rawPage1Based &&
        a.imageKey == b.imageKey;
  }

  bool _isPreloadTargetStillValid(
    String cacheKey,
    ReaderPreloadTarget target, {
    required int expectedGen,
  }) {
    if (_disposed ||
        !reader.mounted ||
        _generation != expectedGen ||
        reader.preloadImageCount <= 0 ||
        target.chapter != reader.chapter ||
        target.eid != reader.eid) {
      return false;
    }
    final rawIndex = target.rawPage1Based - 1;
    if (!_currentChapterWindowRawIndices.contains(rawIndex)) {
      return false;
    }
    final activeTarget = _currentChapterTargetsByCacheKey[cacheKey];
    if (activeTarget == null ||
        !_isSamePreloadTargetIdentity(activeTarget, target)) {
      return false;
    }
    return true;
  }

  bool _hasAlreadyNotifiedTarget(ReaderPreloadTarget target) {
    final rawIndex = target.rawPage1Based - 1;
    final previous = _notifiedReadyTargetsByRawIndex[rawIndex];
    return previous != null && _isSamePreloadTargetIdentity(previous, target);
  }

  void _reconcileOcrTrackingWithWindow(String? sourceKey) {
    _notifiedReadyTargetsByRawIndex.removeWhere((rawIndex, notifiedTarget) {
      if (!_currentChapterWindowRawIndices.contains(rawIndex)) {
        return true;
      }
      final cacheKey = ImageDownloader.comicImageCacheKey(
        notifiedTarget.imageKey,
        sourceKey,
        reader.cid,
        notifiedTarget.eid,
      );
      final activeTarget = _currentChapterTargetsByCacheKey[cacheKey];
      return activeTarget == null ||
          !_isSamePreloadTargetIdentity(activeTarget, notifiedTarget);
    });
    final invalidRecheckKeys = <String>[];
    _diskCacheRechecks.forEach((cacheKey, state) {
      if (!_isPreloadTargetStillValid(
            cacheKey,
            state.target,
            expectedGen: state.expectedGen,
          ) ||
          _hasAlreadyNotifiedTarget(state.target)) {
        invalidRecheckKeys.add(cacheKey);
      }
    });
    for (final key in invalidRecheckKeys) {
      _cancelDiskCacheRecheck(key);
    }
  }

  void _emitPreloadTargetReadyOnce({
    required String cacheKey,
    required ReaderPreloadTarget target,
    required int expectedGen,
  }) {
    if (!_isPreloadTargetStillValid(
      cacheKey,
      target,
      expectedGen: expectedGen,
    )) {
      return;
    }
    _cancelDiskCacheRecheck(cacheKey);
    if (_hasAlreadyNotifiedTarget(target)) {
      return;
    }
    final rawIndex = target.rawPage1Based - 1;
    _notifiedReadyTargetsByRawIndex[rawIndex] = target;
    reader.onPreloadRawPageReadyForOcr(
      rawIndex: rawIndex,
      chapter: target.chapter,
      eid: target.eid,
    );
  }

  Future<void> _checkExistingDiskCacheInWindowForOcr(
    String cacheKey,
    ReaderPreloadTarget target, {
    required int expectedGen,
  }) async {
    if (!_isPreloadTargetStillValid(
          cacheKey,
          target,
          expectedGen: expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(target)) {
      return;
    }
    final readable = await _hasValidDiskCache(cacheKey);
    if (!readable) return;
    _emitPreloadTargetReadyOnce(
      cacheKey: cacheKey,
      target: target,
      expectedGen: expectedGen,
    );
  }

  Future<void> _verifyLocalFileReadyForOcr(
    String cacheKey,
    ReaderPreloadTarget target, {
    required int expectedGen,
  }) async {
    if (!_isPreloadTargetStillValid(
          cacheKey,
          target,
          expectedGen: expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(target)) {
      return;
    }
    try {
      final rawPath = target.imageKey.substring(7);
      var file = File(rawPath);
      if (!await file.exists()) {
        file = File(target.imageKey);
      }
      if (!await file.exists()) return;
      if (await file.length() <= 0) return;
    } catch (_) {
      return;
    }
    _emitPreloadTargetReadyOnce(
      cacheKey: cacheKey,
      target: target,
      expectedGen: expectedGen,
    );
  }

  void _attachInFlightCompletionWatcher(
    String cacheKey,
    ReaderPreloadTarget target,
    Future<bool> completionFuture, {
    required int expectedGen,
  }) {
    if (_generation != expectedGen ||
        target.chapter != reader.chapter ||
        target.eid != reader.eid) {
      return;
    }
    final watchKey = '$expectedGen\u0000$cacheKey';
    if (!_watchedInFlightKeys.add(watchKey)) {
      return;
    }
    completionFuture
        .then((succeeded) async {
          _watchedInFlightKeys.remove(watchKey);
          if (!succeeded) return;
          await _notifyDiskCacheReadyIfStillValid(
            cacheKey: cacheKey,
            target: target,
            expectedGen: expectedGen,
          );
        })
        .catchError((_) {
          _watchedInFlightKeys.remove(watchKey);
        });
  }

  void _scheduleDiskCacheRecheck({
    required String cacheKey,
    required ReaderPreloadTarget target,
    required int expectedGen,
  }) {
    if (!_isPreloadTargetStillValid(
          cacheKey,
          target,
          expectedGen: expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(target)) {
      return;
    }
    final existing = _diskCacheRechecks[cacheKey];
    if (existing != null) {
      if (!existing.cancelled &&
          existing.expectedGen == expectedGen &&
          _isSamePreloadTargetIdentity(existing.target, target)) {
        return;
      }
      _cancelDiskCacheRecheck(cacheKey);
    }
    final state = _DiskCacheRecheckState(
      cacheKey: cacheKey,
      target: target,
      expectedGen: expectedGen,
    );
    _diskCacheRechecks[cacheKey] = state;
    _scheduleNextDiskCacheRecheckStep(state);
  }

  void _scheduleNextDiskCacheRecheckStep(_DiskCacheRecheckState state) {
    if (state.cancelled ||
        !identical(_diskCacheRechecks[state.cacheKey], state)) {
      return;
    }
    if (!_isPreloadTargetStillValid(
          state.cacheKey,
          state.target,
          expectedGen: state.expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(state.target) ||
        state.attemptCount >= maxDiskCacheRecheckAttempts) {
      _cancelDiskCacheRecheck(state.cacheKey);
      return;
    }
    state.attemptCount++;
    final delay =
        debugPreloadDiskCacheRecheckDelayOverride ??
        _defaultDiskCacheRecheckDelay;
    final scheduler = debugPreloadDiskCacheRecheckScheduler;
    void runAttempt() {
      unawaited(_executeDiskCacheRecheckAttempt(state));
    }

    if (scheduler != null) {
      final cancel = scheduler(delay, runAttempt);
      if (state.cancelled) {
        cancel();
      } else {
        state.cancelScheduled = cancel;
      }
    } else {
      final timer = Timer(delay, runAttempt);
      state.cancelScheduled = timer.cancel;
    }
  }

  Future<void> _executeDiskCacheRecheckAttempt(
    _DiskCacheRecheckState state,
  ) async {
    state.cancelScheduled = null;
    if (state.cancelled ||
        !identical(_diskCacheRechecks[state.cacheKey], state)) {
      return;
    }
    if (!_isPreloadTargetStillValid(
          state.cacheKey,
          state.target,
          expectedGen: state.expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(state.target)) {
      _cancelDiskCacheRecheck(state.cacheKey);
      return;
    }
    state.checking = true;
    final readable = await _hasValidDiskCache(state.cacheKey);
    state.checking = false;
    if (state.cancelled ||
        !identical(_diskCacheRechecks[state.cacheKey], state)) {
      return;
    }
    if (!_isPreloadTargetStillValid(
          state.cacheKey,
          state.target,
          expectedGen: state.expectedGen,
        ) ||
        _hasAlreadyNotifiedTarget(state.target)) {
      _cancelDiskCacheRecheck(state.cacheKey);
      return;
    }
    if (readable) {
      _emitPreloadTargetReadyOnce(
        cacheKey: state.cacheKey,
        target: state.target,
        expectedGen: state.expectedGen,
      );
      return;
    }
    if (state.attemptCount >= maxDiskCacheRecheckAttempts) {
      _cancelDiskCacheRecheck(state.cacheKey);
      return;
    }
    _scheduleNextDiskCacheRecheckStep(state);
  }

  Future<void> _notifyDiskCacheReadyIfStillValid({
    required String cacheKey,
    required ReaderPreloadTarget target,
    required int expectedGen,
  }) async {
    if (!_isPreloadTargetStillValid(
      cacheKey,
      target,
      expectedGen: expectedGen,
    )) {
      return;
    }
    if (_hasAlreadyNotifiedTarget(target)) {
      _cancelDiskCacheRecheck(cacheKey);
      return;
    }
    final readable = await _hasValidDiskCache(cacheKey);
    if (!_isPreloadTargetStillValid(
      cacheKey,
      target,
      expectedGen: expectedGen,
    )) {
      return;
    }
    if (readable) {
      _emitPreloadTargetReadyOnce(
        cacheKey: cacheKey,
        target: target,
        expectedGen: expectedGen,
      );
      return;
    }
    _scheduleDiskCacheRecheck(
      cacheKey: cacheKey,
      target: target,
      expectedGen: expectedGen,
    );
  }

  void _notifyPreloadTargetReadyIfStillValid({
    required String cacheKey,
    required ReaderPreloadTarget target,
    required int expectedGen,
  }) {
    _emitPreloadTargetReadyOnce(
      cacheKey: cacheKey,
      target: target,
      expectedGen: expectedGen,
    );
  }

  void _ensureChapterImagesLoaded(
    int targetChapter,
    String targetEid,
    int expectedGen,
  ) {
    if (_consecutiveChapterFetchFailures >=
        maxConsecutiveChapterFetchFailures) {
      return;
    }
    final key = _chapterKey(targetChapter, targetEid);
    if (_fetchingChapterKeys.contains(key)) return;
    if (_preloadEmptyChapterKeys.contains(key)) return;
    final cooldownUntil = _preloadChapterFailureCooldown[key];
    if (cooldownUntil != null &&
        debugPreloadClock().isBefore(cooldownUntil)) {
      return;
    }

    _fetchingChapterKeys.add(key);
    loadChapterImages(targetChapter, forPreload: true).then((res) {
      _fetchingChapterKeys.remove(key);
      if (_disposed || !reader.mounted || _generation != expectedGen) {
        return;
      }
      if (!res.error && res.data.isNotEmpty) {
        try {
          final sk = reader.type.comicSource?.key;
          final cid = reader.cid;
          final chapters = reader.widget.chapters;
          if (sk != null && sk.isNotEmpty && cid.isNotEmpty) {
            final rawTitle = chapters?[targetEid] ??
                chapters?.titles.elementAtOrNull(targetChapter - 1);
            final trimmed = rawTitle?.trim();
            final cleanTitle =
                (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
            CacheManager().recordChapterMetadata(
              sourceKey: sk,
              comicId: cid,
              chapterEid: targetEid,
              chapterTitle: cleanTitle,
              comicTitle: reader.widget.name,
              totalPages: res.data.length,
            );
          }
        } catch (_) {}
      }
      if (_consecutiveChapterFetchFailures <
          maxConsecutiveChapterFetchFailures) {
        scheduleSync();
      }
    }).catchError((_) {
      _fetchingChapterKeys.remove(key);
      if (!_disposed &&
          reader.mounted &&
          _generation == expectedGen &&
          _consecutiveChapterFetchFailures <
              maxConsecutiveChapterFetchFailures) {
        scheduleSync();
      }
    });
  }

  void _pumpQueue() {
    if (_disposed || !reader.mounted) return;
    if (_awaitingChapterLoad || reader.isLoading || reader.preloadImageCount <= 0) {
      return;
    }

    while (!_disposed &&
        reader.mounted &&
        _inFlightPreloads.length < maxConcurrentPreloads &&
        _queue.isNotEmpty &&
        !reader.isLoading) {
      final entry = _queue.removeAt(0);
      _queuedMap.remove(entry.cacheKey);
      if (_inFlightPreloads.containsKey(entry.cacheKey)) {
        continue;
      }
      final expectedGen = _generation;
      final info = _InFlightPreloadInfo(
        chapter: entry.target.chapter,
        eid: entry.target.eid,
        generation: expectedGen,
      );
      _inFlightPreloads[entry.cacheKey] = info;
      _executePreloadEntry(entry, info);
    }
  }

  Future<bool> _hasValidDiskCache(String cacheKey) async {
    try {
      final file = await CacheManager().findCache(cacheKey);
      if (file == null) return false;
      if (await file.length() > 0) {
        return true;
      }
      await CacheManager().delete(cacheKey);
      return false;
    } catch (_) {
      return false;
    }
  }

  void _precacheToMemory(
    ReaderPreloadTarget target, {
    required int expectedGeneration,
  }) {
    if (_disposed || !reader.mounted) return;
    if (target.chapter != reader.chapter || expectedGeneration != _generation) {
      return;
    }
    try {
      _activeMemoryPrecacheCount++;
      final ImageProvider provider;
      if (reader.isImageProcessingActive) {
        final rawIdx = target.rawPage1Based - 1;
        DisplayScreen? matchedScreen;
        DisplayScreenFragment? matchedFrag;
        int? matchedDisplayPage;
        for (int i = 0; i < reader.visibleScreens.length; i++) {
          for (final frag in reader.visibleScreens[i].fragments) {
            if (frag.rawImageIndex == rawIdx) {
              matchedScreen = reader.visibleScreens[i];
              matchedFrag = frag;
              matchedDisplayPage = i + 1;
              break;
            }
          }
          if (matchedFrag != null) break;
        }
        provider = reader.createLogicalImageProvider(
          imageKey: target.imageKey,
          rawImageIndex: rawIdx,
          subPageIndex: matchedFrag?.subPageIndex ?? 0,
          cropRect: matchedFrag?.cropRect,
          displayPage1Based: matchedDisplayPage,
          enableResize: reader.mode.isContinuous,
          isPreload: true,
          chapterOverride: target.chapter,
          eidOverride: target.eid,
          targetWidth: reader.currentStableTargetWidthForPreload(
            screen: matchedScreen,
            isNextChapterTarget: target.chapter != reader.chapter,
          ),
          targetBox: reader.currentStableTargetBoxForPreload(
            screen: matchedScreen,
            isNextChapterTarget: target.chapter != reader.chapter,
          ),
        );
      } else {
        provider = ReaderImageProvider(
          target.imageKey,
          reader.type.comicSource?.key,
          reader.cid,
          target.eid,
          target.rawPage1Based,
          enableResize: reader.mode.isContinuous,
          isPreload: true,
        );
      }
      precacheImage(
        provider,
        reader.context,
        onError: (_, __) {},
      ).whenComplete(() {
        if (_activeMemoryPrecacheCount > 0) {
          _activeMemoryPrecacheCount--;
        }
      });
    } catch (_) {
      if (_activeMemoryPrecacheCount > 0) {
        _activeMemoryPrecacheCount--;
      }
    }
  }

  Future<void> _executePreloadEntry(
    _PreloadQueueEntry entry,
    _InFlightPreloadInfo info,
  ) async {
    final expectedGen = info.generation;
    try {
      final target = entry.target;
      if (target.imageKey.startsWith('file://')) {
        if (target.precacheInMemory &&
            !_disposed &&
            reader.mounted &&
            _generation == expectedGen &&
            target.chapter == reader.chapter &&
            !info.cancelSignal.isCancelled &&
            reader.preloadImageCount > 0) {
          _precacheToMemory(target, expectedGeneration: expectedGen);
        }
        return;
      }

      final hasCache = await _hasValidDiskCache(entry.cacheKey);
      if (_disposed ||
          !reader.mounted ||
          info.cancelSignal.isCancelled ||
          reader.preloadImageCount <= 0 ||
          !identical(_inFlightPreloads[entry.cacheKey], info)) {
        return;
      }

      if (hasCache) {
        if (target.precacheInMemory &&
            target.chapter == reader.chapter &&
            _generation == expectedGen &&
            !info.cancelSignal.isCancelled &&
            reader.preloadImageCount > 0) {
          _precacheToMemory(target, expectedGeneration: expectedGen);
        }
        if (!info.cancelSignal.isCancelled) {
          _notifyPreloadTargetReadyIfStillValid(
            cacheKey: entry.cacheKey,
            target: target,
            expectedGen: expectedGen,
          );
        }
        return;
      }

      final inFlightFuture = ImageDownloader.watchInFlightCompletion(
        entry.cacheKey,
      );
      if (inFlightFuture != null) {
        _attachInFlightCompletionWatcher(
          entry.cacheKey,
          target,
          inFlightFuture,
          expectedGen: expectedGen,
        );
        return;
      }

      if (reader.isLoading) {
        if (!info.cancelSignal.isCancelled &&
            identical(_inFlightPreloads[entry.cacheKey], info) &&
            !_queuedMap.containsKey(entry.cacheKey)) {
          _queue.insert(0, entry);
          _queuedMap[entry.cacheKey] = entry;
        }
        return;
      }

      final downloaded = await ImageDownloader.preloadComicImage(
        target.imageKey,
        reader.type.comicSource?.key,
        reader.cid,
        target.eid,
        cancelSignal: info.cancelSignal,
        shouldCancel: () =>
            info.cancelSignal.isCancelled ||
            _disposed ||
            !reader.mounted ||
            reader.preloadImageCount <= 0,
      );

      if (downloaded &&
          !_disposed &&
          reader.mounted &&
          _generation == expectedGen &&
          !info.cancelSignal.isCancelled &&
          reader.preloadImageCount > 0) {
        if (target.precacheInMemory && target.chapter == reader.chapter) {
          _precacheToMemory(target, expectedGeneration: expectedGen);
        }
        await _notifyDiskCacheReadyIfStillValid(
          cacheKey: entry.cacheKey,
          target: target,
          expectedGen: expectedGen,
        );
      }
    } catch (_) {
      // Preload errors must never surface to normal reading.
    } finally {
      if (identical(_inFlightPreloads[entry.cacheKey], info)) {
        _inFlightPreloads.remove(entry.cacheKey);
      }
      _bumpPreloadProgress();
      if (!_disposed && reader.mounted) {
        Future.microtask(() {
          if (!_disposed && reader.mounted) {
            _pumpQueue();
          }
        });
      }
    }
  }
}
