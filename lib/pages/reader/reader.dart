library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_memory_info/flutter_memory_info.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/custom_slider.dart';
import 'package:venera/components/rich_comment_content.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_background.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/global_state.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/foundation/reader_badges.dart';
import 'package:venera/foundation/reader_end_exit.dart';
import 'package:venera/components/reader_badges.dart';
import 'package:venera/foundation/system_ui_controller.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reader_timeline_context.dart';
import 'package:venera/pages/reader/reading_time_tracker.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/clipboard_image.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/volume.dart';
import 'package:window_manager/window_manager.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:venera/pages/reader/spread_split_analyzer.dart';
import 'package:venera/pages/reader/margin_profile.dart';
import 'package:venera/pages/reader/reader_background.dart';
import 'package:venera/foundation/image_processing/display_fit.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/image_processing/reader_integration.dart';
import 'package:venera/foundation/image_processing/target_width.dart';
import 'package:venera/foundation/collab/collab_runtime.dart';
import 'package:venera/foundation/collab/collab_client.dart';
import 'package:venera/foundation/collab/collab_server.dart';
import 'package:venera/pages/image_processing/collab_settings_dialog.dart';
import 'package:venera/pages/image_processing/image_processing_preview_page.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_engine.dart';
import 'package:venera/foundation/ocr/ocr_scheduler.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/pages/reader/translation_coordinator.dart';

export 'package:venera/pages/reader/spread_split_analyzer.dart';

part 'scaffold.dart';

part 'capture_background_dialog.dart';

part 'images.dart';

part 'gesture.dart';

part 'comic_image.dart';

part 'loading.dart';

part 'chapters.dart';

part 'chapter_comments.dart';

part 'preload.dart';

part 'ocr.dart';

part 'spread_split.dart';

part 'badges.dart';

extension _ReaderContext on BuildContext {
  _ReaderState get reader => findAncestorStateOfType<_ReaderState>()!;

  _ReaderScaffoldState get readerScaffold =>
      findAncestorStateOfType<_ReaderScaffoldState>()!;
}

class Reader extends StatefulWidget {
  const Reader({
    super.key,
    required this.type,
    required this.cid,
    required this.name,
    required this.chapters,
    required this.history,
    this.initialPage,
    this.initialChapter,
    this.initialChapterGroup,
    required this.author,
    required this.tags,
    this.tagsMap,
    this.hostTab,
    this.initialHistorySyncLocked = false,
    this.onReaderInitialized,
    @visibleForTesting this.debugOcrEngine,
    @visibleForTesting this.debugOcrPageDecoder,
    @visibleForTesting this.debugOcrCacheChecker,
    @visibleForTesting this.debugOcrDocumentCommitter,
  });

  final ComicType type;

  final String author;

  final List<String> tags;

  final String cid;

  final String name;

  final ComicChapters? chapters;

  /// Starts from 1, invalid values equal to 1
  final int? initialPage;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapter;

  /// Starts from 1, invalid values equal to 1
  final int? initialChapterGroup;

  final History history;
  final Map<String, List<String>>? tagsMap;

  final TabItem? hostTab;
  final bool initialHistorySyncLocked;
  final VoidCallback? onReaderInitialized;

  @visibleForTesting
  final OcrEngine? debugOcrEngine;

  @visibleForTesting
  final OcrPageDecoder? debugOcrPageDecoder;

  @visibleForTesting
  final OcrTaskCacheChecker? debugOcrCacheChecker;

  @visibleForTesting
  final OcrDocumentCommitter? debugOcrDocumentCommitter;

  @override
  State<Reader> createState() => ReaderState();
}

typedef _ReaderState = ReaderState;

class DisplayScreenFragment {
  /// 0-based index into raw chapter images list.
  final int rawImageIndex;

  /// Normalized crop rectangle in `[0, 1] x [0, 1]`, or `null` for full image.
  final Rect? cropRect;

  /// 0-based sub-page index within the same [rawImageIndex] in reading order.
  final int subPageIndex;

  const DisplayScreenFragment({
    required this.rawImageIndex,
    this.cropRect,
    this.subPageIndex = 0,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DisplayScreenFragment &&
          rawImageIndex == other.rawImageIndex &&
          cropRect == other.cropRect &&
          subPageIndex == other.subPageIndex;

  @override
  int get hashCode => Object.hash(rawImageIndex, cropRect, subPageIndex);

  @override
  String toString() =>
      'DisplayScreenFragment(rawImageIndex: $rawImageIndex, cropRect: $cropRect, subPageIndex: $subPageIndex)';
}

class DisplayScreen {
  /// 0-based indices into raw chapter images list
  final List<int> rawImageIndices;

  final List<DisplayScreenFragment>? _fragments;

  const DisplayScreen(this.rawImageIndices) : _fragments = null;

  const DisplayScreen._fromFragments(
    List<DisplayScreenFragment> fragments,
    this.rawImageIndices,
  ) : _fragments = fragments;

  factory DisplayScreen.fromFragments(List<DisplayScreenFragment> fragments) {
    if (fragments.isEmpty) {
      throw ArgumentError.value(
        fragments,
        'fragments',
        'fragments must not be empty',
      );
    }
    for (final fragment in fragments) {
      if (fragment.rawImageIndex < 0) {
        throw ArgumentError.value(
          fragment.rawImageIndex,
          'rawImageIndex',
          'rawImageIndex must be non-negative',
        );
      }
      if (fragment.subPageIndex < 0) {
        throw ArgumentError.value(
          fragment.subPageIndex,
          'subPageIndex',
          'subPageIndex must be non-negative',
        );
      }
      final cropRect = fragment.cropRect;
      if (cropRect != null && !ComicImage.isValidCropRect(cropRect)) {
        throw ArgumentError.value(
          cropRect,
          'cropRect',
          'cropRect must be finite, non-empty, and within [0, 1]',
        );
      }
    }
    final frozen = List<DisplayScreenFragment>.unmodifiable(fragments);
    final indices = List<int>.unmodifiable(
      frozen.map((fragment) => fragment.rawImageIndex),
    );
    return DisplayScreen._fromFragments(frozen, indices);
  }

  List<DisplayScreenFragment> get fragments =>
      _fragments ??
      List<DisplayScreenFragment>.unmodifiable(
        rawImageIndices.map(
          (index) => DisplayScreenFragment(rawImageIndex: index),
        ),
      );

  bool get hasCrop =>
      _fragments != null &&
      _fragments.any((fragment) => fragment.cropRect != null);

  @override
  String toString() => hasCrop
      ? 'DisplayScreen(rawImageIndices: $rawImageIndices, fragments: $fragments)'
      : 'DisplayScreen(rawImageIndices: $rawImageIndices)';
}

List<DisplayScreen> computeVisibleScreensPipeline({
  required int totalImages,
  required int skipFront,
  required int skipEnd,
  required bool tempShowAllPages,
  required bool isContinuous,
  required int imagesPerPage,
  required bool showSingleImageOnFirstPage,
  bool? hideFilteredInMultiPage,
  bool? doublePageFilter,
  bool? multiPageFilter,
  required String combinationFilterMode,
  Map<int, SpreadSplitDecision>? splitDecisions,
  bool splitRightToLeft = false,
  double leftInset = 0.0,
  double rightInset = 0.0,
}) {
  if (totalImages <= 0) return const [];
  final safeLeftInset = leftInset.isFinite
      ? leftInset.clamp(0.0, 0.05).toDouble()
      : 0.0;
  final safeRightInset = rightInset.isFinite
      ? rightInset.clamp(0.0, 0.05).toDouble()
      : 0.0;
  final effectiveFront = tempShowAllPages ? 0 : skipFront;
  final effectiveEnd = tempShowAllPages ? 0 : skipEnd;

  // Stage 2: Mark isFiltered for 0 .. totalImages - 1
  final isFiltered = List<bool>.filled(totalImages, false);
  if (effectiveFront > 0 || effectiveEnd > 0) {
    final f = effectiveFront.clamp(0, totalImages);
    final e = effectiveEnd.clamp(0, totalImages);
    for (int i = 0; i < totalImages; i++) {
      if (i < f || i >= totalImages - e) {
        isFiltered[i] = true;
      }
    }
  }

  // Stage 3: Raw layout grouping
  final rawGroups = <List<int>>[];
  if (isContinuous || imagesPerPage == 1) {
    for (int i = 0; i < totalImages; i++) {
      rawGroups.add([i]);
    }
  } else {
    final k = imagesPerPage;
    int start = 0;
    if (showSingleImageOnFirstPage) {
      rawGroups.add([0]);
      start = 1;
    }
    while (start < totalImages) {
      final end = math.min(start + k, totalImages);
      rawGroups.add(List.generate(end - start, (idx) => start + idx));
      start = end;
    }
  }

  // Stage 4: Apply layout filter & switches -> screens
  final screens = <DisplayScreen>[];
  if (isContinuous || imagesPerPage == 1) {
    for (final group in rawGroups) {
      final rawIdx = group.first;
      if (isFiltered[rawIdx]) {
        continue;
      }
      final decision = splitDecisions?[rawIdx];
      if (decision != null && decision.isSplit) {
        final leftEndX = decision.leftEndX!;
        final rightStartX = decision.rightStartX!;
        double insetLeftEnd = leftEndX - safeLeftInset;
        double insetRightStart = rightStartX + safeRightInset;

        // All-or-nothing geometric validation: no fixed threshold beyond
        // finite, positive-width, and [0,1] containment.
        bool validInsetRect(Rect rect) {
          return rect.left.isFinite &&
              rect.top.isFinite &&
              rect.right.isFinite &&
              rect.bottom.isFinite &&
              rect.left >= 0.0 &&
              rect.top >= 0.0 &&
              rect.right <= 1.0 &&
              rect.bottom <= 1.0 &&
              rect.width > 0.0 &&
              rect.height > 0.0;
        }

        final leftBase = Rect.fromLTWH(0.0, 0.0, leftEndX, 1.0);
        final rightBase = Rect.fromLTRB(rightStartX, 0.0, 1.0, 1.0);
        final leftInsetRect = Rect.fromLTWH(0.0, 0.0, insetLeftEnd, 1.0);
        final rightInsetRect = Rect.fromLTRB(insetRightStart, 0.0, 1.0, 1.0);
        final canApplyInsets =
            validInsetRect(leftInsetRect) &&
            validInsetRect(rightInsetRect) &&
            leftInsetRect.left == leftBase.left &&
            leftInsetRect.right <= leftBase.right &&
            rightInsetRect.left >= rightBase.left &&
            rightInsetRect.right == rightBase.right;

        final leftRect = canApplyInsets ? leftInsetRect : leftBase;
        final rightRect = canApplyInsets ? rightInsetRect : rightBase;
        final left = DisplayScreenFragment(
          rawImageIndex: rawIdx,
          cropRect: leftRect,
          subPageIndex: splitRightToLeft ? 1 : 0,
        );
        final right = DisplayScreenFragment(
          rawImageIndex: rawIdx,
          cropRect: rightRect,
          subPageIndex: splitRightToLeft ? 0 : 1,
        );
        final ordered = splitRightToLeft ? [right, left] : [left, right];
        for (final fragment in ordered) {
          screens.add(DisplayScreen.fromFragments([fragment]));
        }
      } else {
        screens.add(DisplayScreen(group));
      }
    }
  } else {
    final filterEnabled =
        hideFilteredInMultiPage ??
        (imagesPerPage == 2
            ? (doublePageFilter ?? false)
            : (multiPageFilter ?? false));
    if (!filterEnabled) {
      for (final group in rawGroups) {
        screens.add(DisplayScreen(group));
      }
    } else {
      for (final group in rawGroups) {
        if (group.length == 1) {
          if (!isFiltered[group.first]) {
            screens.add(DisplayScreen(group));
          }
        } else {
          final hitCount = group.where((i) => isFiltered[i]).length;
          if (hitCount == group.length) {
            continue;
          } else if (hitCount == 0) {
            screens.add(DisplayScreen(group));
          } else {
            if (combinationFilterMode == 'loose') {
              screens.add(DisplayScreen(group));
            } else {
              final remaining = group.where((i) => !isFiltered[i]).toList();
              if (remaining.isNotEmpty) {
                screens.add(DisplayScreen(remaining));
              }
            }
          }
        }
      }
    }
  }
  return screens;
}

int computeRelocationScreenIndex(
  List<DisplayScreen> screens,
  Iterable<int> targetRawPages0Based, {
  int? targetSubPageIndex,
}) {
  final targets = targetRawPages0Based.toList();
  if (screens.isEmpty || targets.isEmpty) return 1;

  // 0. When targetSubPageIndex is provided, prioritize exact (rawIndex, subPageIndex) match.
  if (targetSubPageIndex != null) {
    for (int i = 0; i < screens.length; i++) {
      for (final fragment in screens[i].fragments) {
        if (targets.contains(fragment.rawImageIndex) &&
            fragment.subPageIndex == targetSubPageIndex) {
          return i + 1;
        }
      }
    }
  }

  // 1. Prioritize screen containing any target page still visible
  for (int i = 0; i < screens.length; i++) {
    final screenRaw = screens[i].rawImageIndices;
    for (final target in targets) {
      if (screenRaw.contains(target)) {
        return i + 1; // 1-based display screen
      }
    }
  }

  // 2. All target pages hidden: smooth advance to subsequent visible screen
  final firstTarget = targets.first;
  for (int i = 0; i < screens.length; i++) {
    if (screens[i].rawImageIndices.first > firstTarget) {
      return i + 1;
    }
  }

  // 3. No subsequent visible screen -> clamp to the last visible screen
  return screens.length;
}

/// Computes 0-based valid raw image indices for the next chapter preview in continuous mode.
/// Continuous mode preview displays 1 image per screen and strictly uses single-page front/end filter rules.
/// Returns an empty list if all images are filtered or totalImages <= 0.
List<int> computeContinuousNextChapterVisibleIndices({
  required int totalImages,
  required int skipFront,
  required int skipEnd,
}) {
  if (totalImages <= 0) return const [];
  final f = skipFront < 0 ? 0 : skipFront;
  final e = skipEnd < 0 ? 0 : skipEnd;
  if (f + e >= totalImages && (f > 0 || e > 0)) {
    return const [];
  }
  final clampedF = f.clamp(0, totalImages);
  final clampedE = e.clamp(0, totalImages);
  final start = clampedF;
  final end = totalImages - clampedE;
  if (start >= end) return const [];
  return List<int>.generate(end - start, (i) => start + i);
}

class ReaderState extends State<Reader>
    with
        _ReaderLocation,
        _ReaderWindow,
        _VolumeListener,
        _ImagePerPageHandler,
        WidgetsBindingObserver {
  final DateTime _badgeSessionStart = DateTime.now();
  TabItem? _hostTab;
  TabItem? get hostTab => _hostTab;

  bool tempShowAllPages = false;
  List<DisplayScreen> _visibleScreens = const [];
  int? _pendingInitialRawPage;

  bool get hasActiveFilter {
    if (tempShowAllPages) return false;
    final f = appdata.settings.getSkipFrontPages(cid, type.sourceKey);
    final e = appdata.settings.getSkipEndPages(cid, type.sourceKey);
    return f > 0 || e > 0;
  }

  bool get isFilterCalculationCompleted => images != null && images!.isNotEmpty;

  List<DisplayScreen> get visibleScreens => _visibleScreens;
  int get visibleScreenCount => _visibleScreens.length;

  double _readSpreadInsetSetting(String key) {
    final raw = appdata.settings.getReaderSetting(cid, type.sourceKey, key);
    if (raw is! num || !raw.isFinite) return 0.0;
    return raw.toDouble().clamp(0.0, 0.05);
  }

  bool get isAllPagesFiltered =>
      hasActiveFilter &&
      images != null &&
      images!.isNotEmpty &&
      _visibleScreens.isEmpty;

  DisplayScreen? getVisibleScreen(int screenIndex1Based) {
    if (screenIndex1Based < 1 || screenIndex1Based > _visibleScreens.length) {
      return null;
    }
    return _visibleScreens[screenIndex1Based - 1];
  }

  int findRelocationScreenIndex(
    Iterable<int> targetRawPages0Based, {
    int? targetSubPageIndex,
  }) {
    return computeRelocationScreenIndex(
      _visibleScreens,
      targetRawPages0Based,
      targetSubPageIndex: targetSubPageIndex,
    );
  }

  int _filterRecalculateVersion = 0;

  void recalculatePageFilter({bool preserveTempShowAll = false}) {
    if (!preserveTempShowAll) {
      tempShowAllPages = false;
    }
    final oldDisplayPage = page;
    final oldTargets =
        (oldDisplayPage >= 1 && oldDisplayPage <= _visibleScreens.length)
        ? _visibleScreens[oldDisplayPage - 1].rawImageIndices
        : <int>[];

    final wasOnComments = isOnChapterCommentsPage;

    _computeVisibleScreens();

    if (isAllPagesFiltered) {
      page = 1;
    } else if (wasOnComments && _shouldShowChapterCommentsAtEnd) {
      page = totalPages;
    } else if (oldTargets.isNotEmpty) {
      page = findRelocationScreenIndex(oldTargets);
    } else {
      page = page.clamp(1, totalPages);
    }

    final targetPage = page;
    final expectedEpoch = _userNavigationEpoch;
    final currentVersion = ++_filterRecalculateVersion;
    final currentChapter = chapter;
    update();
    schedulePreload();

    if (!isAllPagesFiltered) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_filterRecalculateVersion != currentVersion) return;
        if (chapter != currentChapter) return;
        if (isAllPagesFiltered) return;
        if (_userNavigationEpoch != expectedEpoch) return;
        if (_imageViewController?.isUserInteracting == true) return;
        final safeTarget = targetPage.clamp(1, totalPages);
        _imageViewController?.syncViewportToPage(safeTarget);
        onReaderViewportReady();
      });
    }
  }

  void _computeVisibleScreens() {
    if (_images == null || _images!.isEmpty) {
      _visibleScreens = const [];
      return;
    }
    _visibleScreens = computeVisibleScreensPipeline(
      totalImages: _images!.length,
      skipFront: appdata.settings.getSkipFrontPages(cid, type.sourceKey),
      skipEnd: appdata.settings.getSkipEndPages(cid, type.sourceKey),
      tempShowAllPages: tempShowAllPages,
      isContinuous: mode.isContinuous,
      imagesPerPage: imagesPerPage,
      showSingleImageOnFirstPage: showSingleImageOnFirstPage(),
      hideFilteredInMultiPage: appdata.settings.getHideFilteredInMultiPage(
        cid,
        type.sourceKey,
      ),
      combinationFilterMode: appdata.settings.getCombinationFilterMode(
        cid,
        type.sourceKey,
      ),
      splitDecisions: _spreadSplitController.isActive
          ? _spreadSplitController.splitDecisions
          : null,
      splitRightToLeft: resolveSpreadSplitRightToLeft(
        mode,
        _spreadSplitController.order,
      ),
      leftInset: _readSpreadInsetSetting('spreadSplitLeftInset'),
      rightInset: _readSpreadInsetSetting('spreadSplitRightInset'),
    );
  }

  bool _isHistorySyncLocked = false;
  bool get isHistorySyncLocked => _isHistorySyncLocked;

  bool _didNotifyInitialized = false;

  void _checkNotifyInitialized() {
    if (_didNotifyInitialized) return;
    if (_hostTab != null && _isInitialized) {
      _didNotifyInitialized = true;
      widget.onReaderInitialized?.call();
    }
  }

  void unlockHistorySync() {
    if (_isHistorySyncLocked) {
      _isHistorySyncLocked = false;
      _hostTab?.historySyncUnlocked = true;
      updateHistory();
    }
  }

  @override
  T performUserNavigation<T>(T Function() action) {
    _userNavigationEpoch++;
    _userNavigationDepth++;
    try {
      return _performUserNavigation(action);
    } finally {
      _userNavigationDepth--;
    }
  }

  T _performUserNavigation<T>(T Function() action) {
    if (!_isHistorySyncLocked) {
      return action();
    }
    final beforeChapter = chapter;
    final beforePage = page;
    T result;
    try {
      result = action();
    } finally {
      final afterChapter = chapter;
      final afterPage = page;
      final afterPending = _pendingPage;
      if (afterChapter != beforeChapter ||
          afterPage != beforePage ||
          (afterPending != null && afterPending != beforePage)) {
        unlockHistorySync();
      }
    }
    return result;
  }

  void _registerHostTabSnapshotCapture() {
    _hostTab?.registerSnapshotCapture(this, () => _buildProgressSnapshot());
    _syncHostTabProgress();
  }

  (int, int?) _calculateCurrentEpAndGroup() {
    if (widget.chapters?.isGrouped ?? false) {
      int g = 0;
      int c = chapter;
      while (c > widget.chapters!.getGroupByIndex(g).length) {
        c -= widget.chapters!.getGroupByIndex(g).length;
        g++;
      }
      return (c, g + 1);
    } else {
      return (chapter, null);
    }
  }

  int _calculateCurrentHistoryPage() {
    if (images == null || images!.isEmpty) {
      if (_pendingInitialRawPage != null) return _pendingInitialRawPage!;
      if (history != null && history!.page > 0) return history!.page;
      return 1;
    }
    if (isOnChapterCommentsPage || page > visibleScreenCount) {
      return images!.length;
    }
    if (visibleScreenCount > 0 && page >= 1 && page <= visibleScreenCount) {
      return _visibleScreens[page - 1].rawImageIndices.first + 1;
    }
    return 1;
  }

  TabProgressSnapshot _buildProgressSnapshot() {
    final epGroup = _calculateCurrentEpAndGroup();
    final effectivePage = _calculateCurrentHistoryPage();
    final existing = _hostTab?.progressSnapshot;
    if (existing != null) {
      return existing.copyWith(
        ep: epGroup.$1,
        page: effectivePage,
        group: epGroup.$2,
      );
    }
    return TabProgressSnapshot(
      ep: epGroup.$1,
      page: effectivePage,
      group: epGroup.$2,
    );
  }

  void _syncHostTabProgress() {
    if (_hostTab != null) {
      _hostTab!.progressSnapshot = _buildProgressSnapshot();
    }
  }

  /// Read-only Reading Timeline context resolved from `DisplayScreen.rawImageIndices`.
  ReaderTimelineContext buildReadingTimelineContext() {
    List<ContinuousScreenVisibility>? continuousPositions;
    final controller = _imageViewController;
    if (mode.isContinuous && controller is _ContinuousModeState) {
      continuousPositions = controller.itemPositionsListener.itemPositions.value
          .map(
            (pos) => (
              screenIndex: pos.index,
              leadingEdge: pos.itemLeadingEdge,
              trailingEdge: pos.itemTrailingEdge,
            ),
          )
          .toList(growable: false);
    }
    return ReaderTimelineContext.buildFromState(
      sourceKey: type.sourceKey,
      comicId: cid,
      comicTitleSnapshot: widget.name,
      comicCoverSnapshot: widget.history.cover,
      chapters: widget.chapters,
      flatChapter1Based: chapter,
      readingModeKey: mode.key,
      isContinuous: mode.isContinuous,
      isGalleryRtl: mode == ReaderMode.galleryRightToLeft,
      displayScreenIndex1Based: page,
      visibleScreenRawIndices: _visibleScreens
          .map((s) => s.rawImageIndices)
          .toList(growable: false),
      images: images ?? const [],
      continuousVisiblePositions: continuousPositions,
      isOnCommentsPage: isOnChapterCommentsPage,
    );
  }

  @override
  void update() {
    setState(() {});
  }

  /// The maximum page number for images only (excluding chapter comments page).
  /// This is used for display purposes and history recording.
  @override
  int get maxPage {
    if (images == null) return 1;
    if (_visibleScreens.isNotEmpty) {
      return _visibleScreens.length;
    }
    return !showSingleImageOnFirstPage()
        ? (images!.length / imagesPerPage).ceil()
        : 1 + ((images!.length - 1) / imagesPerPage).ceil();
  }

  /// Total pages including chapter comments page (used for internal page control).
  @override
  int get totalPages {
    var pages = visibleScreenCount;
    if (_shouldShowChapterCommentsAtEnd) pages++;
    return pages;
  }

  /// Whether the current page is the chapter comments page.
  @override
  bool get isOnChapterCommentsPage {
    return _shouldShowChapterCommentsAtEnd && _page > visibleScreenCount;
  }

  bool get _shouldShowChapterCommentsAtEnd {
    if (mode != ReaderMode.galleryLeftToRight &&
        mode != ReaderMode.galleryRightToLeft) {
      return false;
    }
    if (widget.chapters == null) return false;
    var source = ComicSource.find(type.sourceKey);
    if (source?.chapterCommentsLoader == null) return false;
    return appdata.settings.getReaderSetting(
              cid,
              type.sourceKey,
              'showChapterComments',
            ) ==
            true &&
        appdata.settings.getReaderSetting(
              cid,
              type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
  }

  @override
  ComicType get type => widget.type;

  @override
  String get cid => widget.cid;

  String get eid => widget.chapters?.ids.elementAtOrNull(chapter - 1) ?? '0';

  List<String>? _images;

  @override
  List<String>? get images => _images;

  final ValueNotifier<int> ocrContextChangedNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> ocrLocalOverlayResetNotifier = ValueNotifier<int>(0);
  int _ocrContextNotificationGeneration = 0;
  bool _ocrContextNotificationScheduled = false;
  bool _pendingNotifyOcrOverlay = false;
  OcrTaskScheduler? _ocrScheduler;
  OcrChapterBatchController? _chapterBatchController;
  ReaderTranslationCoordinator? _translationCoordinator;
  _ReaderOcrInvalidationBridge? _ocrInvalidationBridge;
  ({String sourceKey, String cid, String eid, int chapter})?
  _loadedImagesIdentity;
  int _chapterImagesVersion = 0;
  List<String>? _lastImagesSnapshot;
  String? _lastAutoOcrScheduleKey;
  String? _lastKnownOcrParamHash;
  OcrAutoRecognizeMode? _lastKnownAutoOcrMode;
  final Set<int> _preloadWindowRawIndices = <int>{};
  final Set<int> _readyPreloadRawIndices = <int>{};
  final Map<int, _OcrManualBatchState> _ocrManualBatches = {};

  @visibleForTesting
  OcrTaskScheduler? get debugOcrScheduler => _ocrScheduler;

  @visibleForTesting
  OcrChapterBatchController? get debugChapterBatchController =>
      _chapterBatchController;

  @visibleForTesting
  ReaderTranslationCoordinator? get debugTranslationCoordinator =>
      _translationCoordinator;

  @visibleForTesting
  int get debugChapterImagesVersion => _chapterImagesVersion;

  bool get _isCurrentChapterImagesReady {
    final identity = _loadedImagesIdentity;
    if (identity == null) return false;
    return identity.sourceKey == type.sourceKey &&
        identity.cid == cid &&
        identity.eid == eid &&
        identity.chapter == chapter;
  }

  void _clearLoadedImagesIdentity({bool deferNotifications = false}) {
    final hadImages =
        _loadedImagesIdentity != null ||
        _images != null ||
        _lastImagesSnapshot != null;
    _loadedImagesIdentity = null;
    _lastAutoOcrScheduleKey = null;
    _preloadWindowRawIndices.clear();
    _readyPreloadRawIndices.clear();
    if (hadImages) {
      _chapterImagesVersion++;
      _lastImagesSnapshot = null;
      _chapterBatchController?.invalidateForImagesChanged(
        deferNotify: deferNotifications,
      );
    }
  }

  void setChapterImagesIfCurrent({
    required String sourceKey,
    required String cid,
    required String eid,
    required int chapter,
    required List<String> data,
  }) {
    if (!mounted ||
        type.sourceKey != sourceKey ||
        this.cid != cid ||
        this.eid != eid ||
        this.chapter != chapter) {
      return;
    }
    _loadedImagesIdentity = (
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      chapter: chapter,
    );
    _lastAutoOcrScheduleKey = null;
    images = data;
  }

  set images(List<String>? value) {
    final imagesChanged = !listEquals(_lastImagesSnapshot, value);
    _images = value;
    if (value == null) {
      _clearLoadedImagesIdentity();
    } else if (imagesChanged) {
      _chapterImagesVersion++;
      _lastImagesSnapshot = List<String>.unmodifiable(value);
      _chapterBatchController?.invalidateForImagesChanged();
    }
    _pendingSpreadSplitRecompute = false;
    _continuousCenteredScreenIndex = null;
    _clearActiveBackgroundImageStreams();
    _backgroundState.startSession(
      comicId: cid,
      sourceKey: type.sourceKey,
      chapterKey: _currentBackgroundChapterKey(),
    );
    _backgroundState.setMode(readerBackgroundMode);
    _spreadSplitController.onChapterChanged(totalImages: value?.length ?? 0);
    _computeVisibleScreens();
    if (_jumpToLastPageOnLoad) {
      _pendingInitialRawPage = null;
      page = lastValidDisplayPage;
    } else if (_pendingInitialRawPage != null && _visibleScreens.isNotEmpty) {
      final targetRaw0Based = _pendingInitialRawPage! - 1;
      _pendingInitialRawPage = null;
      if (isAllPagesFiltered) {
        page = 1;
      } else {
        page = findRelocationScreenIndex([targetRaw0Based]);
      }
    }
    _scheduleSpreadSplitWindowUpdate();
    _syncReaderBackgroundTarget();
    _recordChapterCacheMetadataSafely(value);
  }

  void _recordChapterCacheMetadataSafely(List<String>? currentImages) {
    try {
      if (currentImages == null || currentImages.isEmpty) return;
      final sk = type.sourceKey;
      if (sk.isEmpty || cid.isEmpty) return;

      final String? chapterTitle;
      if (widget.chapters == null) {
        chapterTitle = null;
      } else {
        final rawTitle =
            widget.chapters?[eid] ??
            widget.chapters?.titles.elementAtOrNull(chapter - 1);
        final trimmed = rawTitle?.trim();
        chapterTitle = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
      }
      final comicTitle = widget.name;
      final pagesCount = currentImages.length;

      CacheManager().recordChapterMetadata(
        sourceKey: sk,
        comicId: cid,
        chapterEid: eid,
        chapterTitle: chapterTitle,
        comicTitle: comicTitle,
        totalPages: pagesCount,
      );
    } catch (_) {}
  }

  @override
  late ReaderMode mode;

  @override
  bool get isPortrait =>
      MediaQuery.of(context).orientation == Orientation.portrait;

  String get continuousSessionId => '$cid:$eid:$chapter';

  bool get continuousChapterTransitionEnabled =>
      appdata.settings.getReaderSetting(
        cid,
        type.sourceKey,
        'continuousChapterTransition',
      ) ==
      true;

  History? history;

  String? _readingSessionId;
  late final ReadingTimeTracker _timeTracker;
  // Identity/tags captured at session start so flushes (incl. periodic
  // ticks and comic switches) always attribute to the right comic.
  String _trackerSourceKey = '';
  String _trackerCid = '';
  Map<String, List<String>>? _trackerTagsMap;
  List<String> _trackerTags = const [];

  void _flushReadingSeconds(int seconds) {
    if (seconds <= 0 || _trackerCid.isEmpty) return;
    // Never block on tagsMap/network: write immediately with whatever
    // tags are already known (empty/flat fallback).
    try {
      ReadingStatsManager()
          .addSession(
            _trackerSourceKey,
            _trackerCid,
            seconds,
            _trackerTagsMap ?? <String, List<String>>{'flat': _trackerTags},
          )
          .catchError((Object e) {
            Log.error('ReadingStats', 'addSession failed', e);
          });
    } catch (e) {
      Log.error('ReadingStats', 'addSession failed', e);
    }
  }

  void _beginReadingSession() {
    _trackerSourceKey = widget.type.sourceKey;
    _trackerCid = widget.cid;
    _trackerTagsMap = widget.tagsMap;
    _trackerTags = widget.tags;
    try {
      if (appdata.settings['eventsEnabled'] != false) {
        _readingSessionId =
            '${DateTime.now().millisecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
        EventManager().recordReadingStart(
          _readingSessionId!,
          cid: widget.cid,
          comicType: widget.type.value,
          sourceKey: widget.type.sourceKey,
          title: widget.name,
          cover: widget.history.cover,
          chapter: chapter,
          page: page,
        );
      } else {
        _readingSessionId = null;
      }
    } catch (_) {}
  }

  void _endReadingSession(Reader sessionWidget) {
    final effectiveSeconds = _timeTracker.finishSession();
    if (appdata.settings['eventsEnabled'] != false &&
        _readingSessionId != null) {
      try {
        EventManager().recordReadingEnd(
          _readingSessionId!,
          cid: sessionWidget.cid,
          comicType: sessionWidget.type.value,
          sourceKey: sessionWidget.type.sourceKey,
          title: sessionWidget.name,
          cover: sessionWidget.history.cover,
          chapter: chapter,
          page: page,
          effectiveSeconds: effectiveSeconds,
        );
      } catch (_) {}
    }
    _readingSessionId = null;
  }

  @override
  bool isLoading = false;

  late final _ReaderPreloadController _preloadController =
      _ReaderPreloadController(this);

  late final SpreadSplitController _spreadSplitController =
      SpreadSplitController(
        imageProviderBuilder: _buildSpreadSplitImageProvider,
        onDecisionsUpdated: _onSpreadSplitDecisionsUpdated,
      );

  SpreadSplitController get spreadSplitController => _spreadSplitController;

  bool _pendingSpreadSplitRecompute = false;
  bool _isUpdatingSpreadSplit = false;

  ImageProvider? _buildSpreadSplitImageProvider(int rawIndex) {
    final imgs = _images;
    if (imgs == null || rawIndex < 0 || rawIndex >= imgs.length) {
      return null;
    }
    return ReaderImageProvider(
      imgs[rawIndex],
      type.comicSource?.key,
      cid,
      eid,
      rawIndex + 1,
      enableResize: mode.isContinuous,
    );
  }

  double _readSpreadDoubleSetting(String key, double fallback) {
    final raw = appdata.settings.getReaderSetting(cid, type.sourceKey, key);
    if (raw is num && raw.isFinite) {
      return raw.toDouble();
    }
    return fallback;
  }

  void _syncSpreadSplitConfig({bool recomputeScreens = true}) {
    final strategy = SpreadSplitStrategy.fromValue(
      appdata.settings.getReaderSetting(
        cid,
        type.sourceKey,
        'spreadSplitStrategy',
      ),
    );
    final order = SpreadSplitOrder.fromValue(
      appdata.settings.getReaderSetting(
        cid,
        type.sourceKey,
        'spreadSplitOrder',
      ),
    );
    final offset = _readSpreadDoubleSetting('spreadSplitOffset', 0.0);
    final threshold = _readSpreadDoubleSetting(
      'spreadSplitAspectRatioThreshold',
      kDefaultSpreadAspectRatioThreshold,
    );
    final layoutSupported = mode.isContinuous || imagesPerPage == 1;

    _spreadSplitController.configure(
      strategy: strategy,
      order: order,
      offset: offset,
      aspectRatioThreshold: threshold,
      layoutSupported: layoutSupported,
      splitRightToLeft: resolveSpreadSplitRightToLeft(mode, order),
      notify: recomputeScreens,
    );
    if (recomputeScreens && _images != null && _images!.isNotEmpty) {
      _scheduleSpreadSplitWindowUpdate();
    }
  }

  void onSpreadSplitConfigChanged() {
    _syncSpreadSplitConfig();
  }

  /// Rebuild visible page fragments only; analysis decisions/caches stay untouched.
  void onSpreadInsetChanged() {
    if (!mounted || _images == null || _images!.isEmpty) return;
    if (_isUpdatingSpreadSplit ||
        _imageViewController?.isUserInteracting == true ||
        isPageAnimating) {
      _pendingSpreadSplitRecompute = true;
      return;
    }
    _applySpreadSplitRecompute();
  }

  void _onSpreadSplitDecisionsUpdated(int chapterToken, int configRevision) {
    if (!mounted) return;
    if (chapterToken != _spreadSplitController.chapterToken) return;
    if (_images == null || _images!.isEmpty) return;

    if (_isUpdatingSpreadSplit ||
        _imageViewController?.isUserInteracting == true ||
        isPageAnimating) {
      _pendingSpreadSplitRecompute = true;
      return;
    }
    _applySpreadSplitRecompute();
  }

  void flushPendingSpreadSplitRecompute() {
    if (!mounted || !_pendingSpreadSplitRecompute) return;
    if (_imageViewController?.isUserInteracting == true || isPageAnimating) {
      return;
    }
    _pendingSpreadSplitRecompute = false;
    _applySpreadSplitRecompute();
  }

  void _applySpreadSplitRecompute() {
    if (!mounted || _images == null || _images!.isEmpty) return;
    _isUpdatingSpreadSplit = true;
    try {
      final oldDisplayPage = page;
      final oldScreen = getVisibleScreen(oldDisplayPage);
      final oldFragment = oldScreen?.fragments.firstOrNull;
      final oldTargets = oldScreen?.rawImageIndices ?? const <int>[];
      final oldSubPage = oldFragment?.subPageIndex;
      final wasOnComments = isOnChapterCommentsPage;

      _imageViewController?.prepareForScreenRelayout();

      _computeVisibleScreens();

      if (isAllPagesFiltered) {
        page = 1;
      } else if (wasOnComments && _shouldShowChapterCommentsAtEnd) {
        page = totalPages;
      } else if (oldTargets.isNotEmpty) {
        page = findRelocationScreenIndex(
          oldTargets,
          targetSubPageIndex: oldSubPage,
        );
      } else {
        page = page.clamp(1, totalPages);
      }

      final targetPage = page.clamp(1, totalPages);
      final expectedEpoch = _userNavigationEpoch;
      final currentVersion = ++_filterRecalculateVersion;
      final currentChapter = chapter;
      update();
      schedulePreload();
      _syncReaderBackgroundTarget();

      if (!isAllPagesFiltered) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_filterRecalculateVersion != currentVersion) return;
          if (chapter != currentChapter) return;
          if (isAllPagesFiltered) return;
          if (_userNavigationEpoch != expectedEpoch) return;
          if (_imageViewController?.isUserInteracting == true ||
              isPageAnimating) {
            _pendingSpreadSplitRecompute = true;
            return;
          }
          _imageViewController?.syncViewportAfterRelayout(targetPage);
          onReaderViewportReady();
        });
      }
    } finally {
      _isUpdatingSpreadSplit = false;
    }
  }

  final ReaderBackgroundState _backgroundState = ReaderBackgroundState();
  final ValueNotifier<int?> readerBackgroundColorNotifier = ValueNotifier<int?>(
    null,
  );
  final Map<
    ImageStream,
    ({ImageStreamListener listener, void Function() cancel})
  >
  _activeBackgroundImageStreams =
      <ImageStream, ({ImageStreamListener listener, void Function() cancel})>{};
  int? _continuousCenteredScreenIndex;

  ReaderBackgroundMode get readerBackgroundMode =>
      ReaderBackgroundMode.fromValue(
        appdata.settings.getReaderSetting(
          cid,
          type.sourceKey,
          'readerBackgroundMode',
        ),
      );

  String _currentBackgroundChapterKey() =>
      widget.chapters?.ids.elementAtOrNull(chapter - 1) ?? '$chapter';

  void _clearActiveBackgroundImageStreams() {
    if (_activeBackgroundImageStreams.isEmpty) {
      return;
    }
    final entries = _activeBackgroundImageStreams.entries.toList(
      growable: false,
    );
    _activeBackgroundImageStreams.clear();
    for (final entry in entries) {
      entry.key.removeListener(entry.value.listener);
      entry.value.cancel();
    }
  }

  void onReaderBackgroundModeChanged() {
    _continuousCenteredScreenIndex = null;
    final nextMode = readerBackgroundMode;
    _backgroundState.setMode(nextMode);
    if (nextMode != ReaderBackgroundMode.off && mode.isContinuous) {
      final controller = _imageViewController;
      if (controller is _ContinuousModeState) {
        final positions = controller.itemPositionsListener.itemPositions.value;
        if (positions.isNotEmpty) {
          _continuousCenteredScreenIndex = resolveCenteredContinuousItemIndex(
            positions.map(
              (p) => ReaderViewportItemPosition(
                index: p.index,
                itemLeadingEdge: p.itemLeadingEdge,
                itemTrailingEdge: p.itemTrailingEdge,
              ),
            ),
            visibleScreenCount,
          );
        }
      }
    }
    _syncReaderBackgroundTarget();
  }

  void onContinuousViewportItemsChanged(int? centeredScreenIndex) {
    if (_continuousCenteredScreenIndex == centeredScreenIndex) {
      return;
    }
    _continuousCenteredScreenIndex = centeredScreenIndex;
    _syncReaderBackgroundTarget();
  }

  String _backgroundPageKeyForFragment(DisplayScreenFragment fragment) {
    final crop = fragment.cropRect;
    final cropL = crop != null ? crop.left.toStringAsFixed(4) : 'full';
    final cropR = crop != null ? crop.right.toStringAsFixed(4) : 'full';
    return '${fragment.rawImageIndex}|${fragment.subPageIndex}|$cropL|$cropR';
  }

  void _syncReaderBackgroundTarget() {
    final currentMode = readerBackgroundMode;
    _backgroundState.setMode(currentMode);
    if (currentMode == ReaderBackgroundMode.off ||
        _images == null ||
        _images!.isEmpty) {
      _backgroundState.setActivePageKey(null);
      readerBackgroundColorNotifier.value = null;
      return;
    }

    final int? targetScreen = mode.isContinuous
        ? (_continuousCenteredScreenIndex ?? (page >= 1 ? page : null))
        : (page >= 1 ? page : null);
    if (targetScreen == null ||
        targetScreen < 1 ||
        targetScreen > visibleScreenCount) {
      _backgroundState.setActivePageKey(null);
      readerBackgroundColorNotifier.value = _backgroundState
          .resolveDisplayColor();
      return;
    }

    final activeScreen = getVisibleScreen(targetScreen);
    final activeFrag = activeScreen?.fragments.firstOrNull;
    if (activeFrag != null) {
      _backgroundState.setActivePageKey(
        _backgroundPageKeyForFragment(activeFrag),
      );
    } else {
      _backgroundState.setActivePageKey(null);
    }
    readerBackgroundColorNotifier.value = _backgroundState
        .resolveDisplayColor();

    final String sessionToken = _backgroundState.sessionToken;
    for (final int idx in <int>[
      targetScreen,
      targetScreen + 1,
      targetScreen - 1,
    ]) {
      if (idx < 1 || idx > visibleScreenCount) continue;
      final screen = getVisibleScreen(idx);
      final frag = screen?.fragments.firstOrNull;
      if (frag == null) continue;
      final rawIdx = frag.rawImageIndex;
      if (rawIdx < 0 || rawIdx >= _images!.length) continue;
      final pageKey = _backgroundPageKeyForFragment(frag);
      _scheduleBackgroundAnalysis(
        sessionToken: sessionToken,
        pageKey: pageKey,
        rawIdx: rawIdx,
        cropRect: frag.cropRect,
      );
    }
  }

  Future<void> _scheduleBackgroundAnalysis({
    required String sessionToken,
    required String pageKey,
    required int rawIdx,
    required Rect? cropRect,
  }) async {
    if (!_backgroundState.tryBeginAnalysis(sessionToken, pageKey)) {
      return;
    }
    int? paperColor;
    bool analysisSucceeded = false;
    ImageInfo? pendingInfo;
    try {
      SpreadRgbaSample? sample = _spreadSplitController.getCachedRgbaSample(
        rawIdx,
      );
      if (sample == null) {
        final imgs = _images;
        if (imgs == null || rawIdx < 0 || rawIdx >= imgs.length) {
          return;
        }
        final provider = ReaderImageProvider(
          imgs[rawIdx],
          type.comicSource?.key,
          cid,
          eid,
          rawIdx + 1,
          enableResize: mode.isContinuous,
        );
        pendingInfo = await _resolveImageInfoForBackground(provider);
        if (pendingInfo == null) {
          return;
        }
        if (!mounted || sessionToken != _backgroundState.sessionToken) {
          pendingInfo.dispose();
          pendingInfo = null;
          return;
        }
        final capturedInfo = pendingInfo;
        pendingInfo =
            null; // Ownership transferred to extractLowResRgbaFromImageInfo.
        sample = await extractLowResRgbaFromImageInfo(
          capturedInfo,
          maxWidth: 320,
        );
      }
      if (!mounted || sessionToken != _backgroundState.sessionToken) {
        return;
      }
      if (sample != null) {
        final s = sample;
        final double? cropLeft = cropRect?.left;
        final double? cropRight = cropRect?.right;
        paperColor = await Isolate.run(
          () => extractReliablePaperColor(
            rgba: s.rgba,
            width: s.width,
            height: s.height,
            cropLeft: cropLeft,
            cropRight: cropRight,
          ),
        );
        analysisSucceeded = true;
      }
    } catch (_) {
      pendingInfo?.dispose();
      pendingInfo = null;
      paperColor = null;
      analysisSucceeded = false;
    } finally {
      if (mounted) {
        if (analysisSucceeded) {
          final bool committed = _backgroundState.commitAnalysisResult(
            sessionToken: sessionToken,
            pageKey: pageKey,
            paperColor: paperColor,
          );
          if (committed) {
            readerBackgroundColorNotifier.value = _backgroundState
                .resolveDisplayColor();
          }
        } else {
          _backgroundState.abortAnalysis(sessionToken, pageKey);
        }
      }
    }
  }

  Future<ImageInfo?> _resolveImageInfoForBackground(ImageProvider provider) {
    final completer = Completer<ImageInfo?>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        _activeBackgroundImageStreams.remove(stream);
        stream.removeListener(listener);
        if (!completer.isCompleted) {
          completer.complete(info);
        } else {
          info.dispose();
        }
      },
      onError: (Object error, StackTrace? stack) {
        _activeBackgroundImageStreams.remove(stream);
        stream.removeListener(listener);
        if (!completer.isCompleted) {
          completer.completeError(error, stack);
        }
      },
    );
    _activeBackgroundImageStreams[stream] = (
      listener: listener,
      cancel: () {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  void _scheduleSpreadSplitWindowUpdate() {
    final imgs = _images;
    if (imgs == null || imgs.isEmpty) return;
    if (!_spreadSplitController.isActive) return;

    int centerRaw = 0;
    if (_visibleScreens.isNotEmpty &&
        page >= 1 &&
        page <= _visibleScreens.length) {
      centerRaw = _visibleScreens[page - 1].rawImageIndices.first;
    } else if (_pendingInitialRawPage != null) {
      centerRaw = (_pendingInitialRawPage! - 1).clamp(0, imgs.length - 1);
    }
    _spreadSplitController.updateWindow(
      centerRawIndex: centerRaw,
      totalImages: imgs.length,
    );
  }

  int get preloadImageCount {
    final raw = appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'preloadImageCount',
    );
    if (raw is num) {
      return raw.toInt();
    }
    return 0;
  }

  Future<Res<List<String>>> loadChapterImages(
    int targetChapter, {
    bool forPreload = false,
    bool forceRefresh = false,
  }) {
    return _preloadController.loadChapterImages(
      targetChapter,
      forPreload: forPreload,
      forceRefresh: forceRefresh,
    );
  }

  void schedulePreload() {
    _preloadController.scheduleSync();
  }

  final LogicalPageTaskScheduler processingScheduler = LogicalPageTaskScheduler(
    maxConcurrent: 2,
  );

  int _lastProcessedPageForEpoch = 1;

  ImageProcessingRecipe get imageProcessingRecipe {
    final raw = appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'imageProcessingRecipe',
    );
    return ImageProcessingRecipe.fromJson(raw);
  }

  ProcessingExecutionMode get processingExecutionMode {
    final raw = appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'processingExecutionMode',
    );
    return ProcessingExecutionMode.fromWireName(raw);
  }

  bool get isImageProcessingActive => imageProcessingRecipe.enabled;

  AlgorithmCostTier get processingCapabilityTier =>
      appdata.settings.getProcessingCapabilityTier();

  late final StableTargetWidthTracker targetWidthTracker =
      StableTargetWidthTracker(
        onStableWidthChanged: (_) {
          if (mounted) update();
        },
        onStableBoxChanged: (_) {
          if (mounted) update();
        },
      );

  Size? _readerLayoutSize;

  Size? _currentReaderLayoutSize() {
    if (_readerLayoutSize != null &&
        _readerLayoutSize!.width > 0 &&
        _readerLayoutSize!.height > 0) {
      return _readerLayoutSize;
    }
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox &&
        renderObject.hasSize &&
        renderObject.size.width > 0 &&
        renderObject.size.height > 0) {
      return renderObject.size;
    }
    return null;
  }

  bool get _hasActiveDitherOrHalftone {
    final recipe = imageProcessingRecipe;
    if (!recipe.enabled) return false;
    final resolved = resolveEffectiveRecipe(
      recipe,
      processingCapabilityTier,
      recipe.qualityTier,
      recipe.allowExceedCapability,
    );
    return resolved.effectiveRecipe.enabled &&
        resolved.effectiveRecipe.ditherAlgorithm != DitherAlgorithm.none;
  }

  bool get hasActiveDitherOrHalftone => _hasActiveDitherOrHalftone;

  Size? get currentLayoutSize => _currentReaderLayoutSize();

  /// Single source of truth determining whether the current display layout
  /// reliably knows a target physical width for pixel-kernel downscaling.
  bool isTargetWidthSupportedForDisplay({
    required int screenImageCount,
    bool isNextChapterPreview = false,
  }) {
    if (isNextChapterPreview) return false;
    if (mode == ReaderMode.continuousTopToBottom) return true;
    if (mode.isGallery && screenImageCount == 1) {
      return true;
    }
    return false;
  }

  /// Display-side width resolution: updates [targetWidthTracker] from the
  /// viewport physical width when [isTargetWidthSupportedForDisplay] holds.
  int? resolveTargetWidthForDisplay(
    BuildContext context, {
    required int screenImageCount,
    bool isNextChapterPreview = false,
  }) {
    if (!isTargetWidthSupportedForDisplay(
      screenImageCount: screenImageCount,
      isNextChapterPreview: isNextChapterPreview,
    )) {
      return null;
    }
    final media = MediaQuery.maybeOf(context);
    if (media == null || media.size.width <= 0) {
      return targetWidthTracker.stableWidth;
    }
    final rawPhysical = (media.size.width * media.devicePixelRatio).round();
    return targetWidthTracker.updateWidth(rawPhysical);
  }

  /// Preload-side width resolution: strictly reuses [targetWidthTracker.stableWidth]
  /// established by layout under the exact same mode predicate, returning `null`
  /// when unsupported or before layout has written the first stable width.
  int? currentStableTargetWidthForPreload({
    required DisplayScreen? screen,
    bool isNextChapterTarget = false,
  }) {
    final screenImageCount = screen == null
        ? imagesPerPage
        : screen.fragments.length;
    if (!isTargetWidthSupportedForDisplay(
      screenImageCount: screenImageCount,
      isNextChapterPreview: isNextChapterTarget,
    )) {
      return null;
    }
    return targetWidthTracker.stableWidth;
  }

  /// Display-side box resolution for dithered/halftone recipes: updates
  /// [targetWidthTracker.stableBox] from actual Reader layout bounds and DPR.
  /// Returns `null` when [isTargetWidthSupportedForDisplay] is false or the
  /// effective recipe has no dithering/halftone enabled.
  DisplayTargetBox? resolveTargetBoxForDisplay(
    BuildContext context, {
    required int screenImageCount,
    bool isNextChapterPreview = false,
  }) {
    if (!isTargetWidthSupportedForDisplay(
      screenImageCount: screenImageCount,
      isNextChapterPreview: isNextChapterPreview,
    )) {
      return null;
    }
    if (!_hasActiveDitherOrHalftone) {
      return null;
    }
    final layoutSize = _currentReaderLayoutSize();
    final media = MediaQuery.maybeOf(context);
    final dpr = media?.devicePixelRatio ?? 1.0;
    if (layoutSize == null ||
        layoutSize.width <= 0 ||
        layoutSize.height <= 0 ||
        dpr <= 0) {
      return targetWidthTracker.stableBox;
    }
    if (mode == ReaderMode.continuousTopToBottom) {
      var logicalWidth = layoutSize.width;
      final logicalHeight = layoutSize.height;
      if (appdata.settings.getEffectiveReaderSetting(
                cid,
                type.sourceKey,
                'limitImageWidth',
              ) ==
              true &&
          logicalWidth / logicalHeight > 0.7) {
        logicalWidth = logicalHeight * 0.7;
      }
      final physWidth = (logicalWidth * dpr).round();
      if (physWidth <= 0) {
        return targetWidthTracker.stableBox;
      }
      return targetWidthTracker.updateBox(
        DisplayTargetBox(maxWidth: physWidth),
      );
    }
    final physWidth = (layoutSize.width * dpr).round();
    final physHeight = (layoutSize.height * dpr).round();
    if (physWidth <= 0 || physHeight <= 0) {
      return targetWidthTracker.stableBox;
    }
    return targetWidthTracker.updateBox(
      DisplayTargetBox(maxWidth: physWidth, maxHeight: physHeight),
    );
  }

  /// Preload-side box resolution: strictly reuses [targetWidthTracker.stableBox]
  /// established by layout under the exact same mode and dither predicates.
  DisplayTargetBox? currentStableTargetBoxForPreload({
    required DisplayScreen? screen,
    bool isNextChapterTarget = false,
  }) {
    final screenImageCount = screen == null
        ? imagesPerPage
        : screen.fragments.length;
    if (!isTargetWidthSupportedForDisplay(
      screenImageCount: screenImageCount,
      isNextChapterPreview: isNextChapterTarget,
    )) {
      return null;
    }
    if (!_hasActiveDitherOrHalftone) {
      return null;
    }
    return targetWidthTracker.stableBox;
  }

  LogicalPageRef buildLogicalPageRef({
    required int rawImageIndex,
    required String imageKey,
    int subPageIndex = 0,
    Rect? cropRect,
    int? displayPage1Based,
    int? chapterOverride,
    String? eidOverride,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) {
    return LogicalPageRef(
      sourceKey: type.comicSource?.key ?? type.sourceKey,
      comicId: cid,
      chapterEid: eidOverride ?? eid,
      chapterIndex: chapterOverride ?? chapter,
      rawImageIndex: rawImageIndex,
      rawPage1Based: rawImageIndex + 1,
      imageKey: imageKey,
      subPageIndex: subPageIndex,
      cropRect: normalizedCropRectFromUi(cropRect),
      displayPage1Based: displayPage1Based,
      targetWidth: targetWidth,
      targetBox: targetBox,
    );
  }

  LogicalPagePriority _priorityForDisplayPage(int? displayPage1Based) {
    if (displayPage1Based == null) return LogicalPagePriority.currentPage;
    if (displayPage1Based == page) return LogicalPagePriority.currentPage;
    if ((displayPage1Based - page).abs() <= 1) {
      return LogicalPagePriority.adjacentPage;
    }
    return LogicalPagePriority.preload;
  }

  ImageProvider createLogicalImageProvider({
    required String imageKey,
    required int rawImageIndex,
    int subPageIndex = 0,
    Rect? cropRect,
    int? displayPage1Based,
    bool enableResize = false,
    bool isPreload = false,
    LogicalPagePriority? priorityOverride,
    int? chapterOverride,
    String? eidOverride,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) {
    final recipe = imageProcessingRecipe;
    if (!recipe.enabled) {
      return ReaderImageProvider(
        imageKey,
        type.comicSource?.key,
        cid,
        eidOverride ?? eid,
        rawImageIndex + 1,
        enableResize: enableResize,
        isPreload: isPreload,
      );
    }
    final useTargetBox =
        targetBox != null && targetBox.isValid && _hasActiveDitherOrHalftone;
    final effectiveTargetBox = useTargetBox ? targetBox : null;
    final effectiveTargetWidth = useTargetBox ? null : targetWidth;
    final logicalPage = buildLogicalPageRef(
      rawImageIndex: rawImageIndex,
      imageKey: imageKey,
      subPageIndex: subPageIndex,
      cropRect: cropRect,
      displayPage1Based: displayPage1Based,
      chapterOverride: chapterOverride,
      eidOverride: eidOverride,
      targetWidth: effectiveTargetWidth,
      targetBox: effectiveTargetBox,
    );
    return LogicalPageImageProvider(
      page: logicalPage,
      recipe: recipe,
      executionMode: processingExecutionMode,
      priority:
          priorityOverride ??
          (isPreload
              ? LogicalPagePriority.preload
              : _priorityForDisplayPage(displayPage1Based)),
      epoch: processingScheduler.currentEpoch,
      enableResize: enableResize,
      isPreload: isPreload,
      scheduler: processingScheduler,
      localCapabilityTier: processingCapabilityTier,
      targetWidth: effectiveTargetWidth,
      targetBox: effectiveTargetBox,
    );
  }

  void onImageProcessingConfigChanged() {
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);
    processingScheduler.invalidateEpoch();
    update();
    schedulePreload();
  }

  Future<void> openImageProcessingPreview() async {
    CollabRuntime.syncFromAppdata(startServerIfEnabled: false);
    final pages = <PreviewLogicalPageSource>[];
    final imgs = _images;
    if (imgs != null && imgs.isNotEmpty) {
      if (_visibleScreens.isNotEmpty) {
        for (int i = 0; i < _visibleScreens.length; i++) {
          final screen = _visibleScreens[i];
          for (final frag in screen.fragments) {
            if (frag.rawImageIndex < 0 || frag.rawImageIndex >= imgs.length) {
              continue;
            }
            final imgKey = imgs[frag.rawImageIndex];
            final logicalRef = buildLogicalPageRef(
              rawImageIndex: frag.rawImageIndex,
              imageKey: imgKey,
              subPageIndex: frag.subPageIndex,
              cropRect: frag.cropRect,
              displayPage1Based: i + 1,
            );
            pages.add(
              PreviewLogicalPageSource(
                label: 'P${i + 1} (img ${frag.rawImageIndex + 1})',
                page: logicalRef,
                loadRawBytes: () => loadReaderRawPageBytes(
                  imageKey: imgKey,
                  sourceKey: type.comicSource?.key,
                  cid: cid,
                  eid: eid,
                ),
              ),
            );
          }
        }
      }
    }
    int initialIdx = 0;
    if (pages.isNotEmpty) {
      final idx = pages.indexWhere((p) => p.page.displayPage1Based == page);
      if (idx >= 0) initialIdx = idx;
    }

    await Navigator.of(context).push<ImageProcessingRecipe>(
      MaterialPageRoute(
        builder: (_) => ImageProcessingPreviewPage(
          initialRecipe: imageProcessingRecipe,
          initialCapabilityTier: processingCapabilityTier,
          onCapabilityTierChanged: (tier) {
            appdata.settings.setProcessingCapabilityTier(tier);
            appdata.saveData();
            onImageProcessingConfigChanged();
          },
          pages: pages,
          initialPageIndex: initialIdx,
          collabButtonBuilder: (btnContext) => TextButton.icon(
            onPressed: () => CollabSettingsDialog.show(
              btnContext,
              comicId: cid,
              sourceKey: type.sourceKey,
              onConfigChanged: (_) => onImageProcessingConfigChanged(),
            ),
            icon: const Icon(Icons.lan_outlined),
            label: Text('LAN Collab'.tl),
          ),
          onSaveRecipe: (updated) {
            final useComicSpecific = appdata.settings
                .isComicSpecificSettingsEnabled(cid, type.sourceKey);
            final useDeviceSpecific =
                !useComicSpecific &&
                appdata.settings.isDeviceSpecificSettingsEnabled();
            if (useComicSpecific) {
              appdata.settings.setReaderSetting(
                cid,
                type.sourceKey,
                'imageProcessingRecipe',
                updated.toJson(),
              );
            } else if (useDeviceSpecific) {
              appdata.settings.setDeviceReaderSetting(
                'imageProcessingRecipe',
                updated.toJson(),
              );
            } else {
              appdata.settings['imageProcessingRecipe'] = updated.toJson();
            }
            CollabServer.instance.updateActiveRecipe(updated);
            appdata.saveData();
            onImageProcessingConfigChanged();
          },
        ),
      ),
    );
  }

  @visibleForTesting
  bool get debugHasPendingPreloadWork => _preloadController.hasPendingWork;

  @visibleForTesting
  bool get debugPendingSpreadSplitRecompute => _pendingSpreadSplitRecompute;

  @visibleForTesting
  bool get debugIsUserInteracting =>
      _imageViewController?.isUserInteracting ?? false;

  var focusNode = FocusNode();

  @override
  void initState() {
    ActiveTaskTracker.registerReadingComic(widget.type.sourceKey, widget.cid);
    _preloadController.init();
    _hostTab = widget.hostTab;
    _isHistorySyncLocked = widget.initialHistorySyncLocked;
    if (_hostTab != null) {
      _registerHostTabSnapshotCapture();
      if (!_isHistorySyncLocked) {
        _hostTab!.historySyncUnlocked = true;
      }
    }
    chapter = widget.initialChapter ?? 1;
    if (chapter < 1) {
      chapter = 1;
    }
    if (widget.initialChapterGroup != null) {
      for (int i = 0; i < (widget.initialChapterGroup! - 1); i++) {
        chapter += widget.chapters!.getGroupByIndex(i).length;
      }
    }
    history = widget.history;
    int initialRaw = 1;
    if (widget.initialPage != null && widget.initialPage! > 0) {
      initialRaw = widget.initialPage!;
    } else if (history != null && history!.page > 0) {
      initialRaw = history!.page;
    } else {
      initialRaw = firstValidDisplayPage;
    }
    _pendingInitialRawPage = initialRaw;
    page = initialRaw;
    mode = ReaderMode.fromKey(
      appdata.settings.getReaderSetting(cid, type.sourceKey, 'readerMode'),
    );
    // If widget provides a name (from freshly loaded comic) and it differs from
    // cached history title, prefer the widget name and ensure it's persisted
    if (history != null &&
        widget.name.isNotEmpty &&
        widget.name != history!.title) {
      history!.title = widget.name;
      // Persist change on next updateHistory call; also mark cache so listeners update now
      if (!_isHistorySyncLocked) {
        HistoryManager().cachedHistories[history!.id] = history!;
      }
    }
    if (!appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'showSystemStatusBar',
    )) {
      SystemUiController.setReaderImmersive(this, true);
    } else {
      SystemUiController.applyAppMode();
    }
    if (appdata.settings.getReaderSetting(
      cid,
      type.sourceKey,
      'enableTurnPageByVolumeKey',
    )) {
      handleVolumeEvent();
    }
    setImageCacheSize();
    Future.delayed(const Duration(milliseconds: 200), () {
      LocalFavoritesManager().onRead(cid, type);
    });
    _timeTracker = ReadingTimeTracker(onFlush: _flushReadingSeconds);
    _beginReadingSession();
    _timeTracker.start();
    WidgetsBinding.instance.addObserver(this);
    // QuickNav/gesture-pair binding happens synchronously in
    // didChangeDependencies (immediately after initState, before the
    // first frame): entering the reader must switch the pair to
    // reading gestures with no post-frame unbound window.
    _initOcrRuntime();
    super.initState();
  }

  String? _desktopId;
  bool _isInitialized = false;

  bool _lastTickerEnabled = true;
  bool _immersivePausedWhileInactive = false;

  String? _quickNavDesktopId;
  bool _quickNavRegistered = false;

  /// Bind this reader to QuickNav/gesture pair immediately and
  /// unconditionally (any pane, tab navigator, or fullscreen route):
  /// the previous post-frame + pane/fullContent gate left fullscreen
  /// readers unbound, so pair icons stayed ^/v and taps did nothing.
  void _registerQuickNavReader() {
    final desktopId = DesktopScope.maybeOf(context) ?? _hostTab?.desktopId;
    if (_quickNavRegistered && _quickNavDesktopId != desktopId) {
      QuickNavController.instance.unregisterReader(
        this,
        desktopId: _quickNavDesktopId,
      );
    }
    _desktopId = desktopId;
    _quickNavDesktopId = desktopId;
    final pane = PaneScope.maybeOf(context);
    final nav = Navigator.maybeOf(context);
    final isFullContent =
        pane == null ||
        (App.contentNavigatorKey?.currentState != null &&
            nav == App.contentNavigatorKey!.currentState) ||
        (App.mainNavigatorKey?.currentState != null &&
            nav == App.mainNavigatorKey!.currentState);
    QuickNavController.instance.registerReader(
      this,
      pane ?? QuickNavPane.single,
      context,
      toNextPage: () {
        if (mounted) performUserNavigation(() => toNextPage());
      },
      toPrevPage: () {
        if (mounted) performUserNavigation(() => toPrevPage());
      },
      exit: () {
        if (mounted) Navigator.of(context).maybePop();
      },
      fullContent: isFullContent,
      modeKeyOf: () => mode.key,
      desktopId: desktopId,
    );
    _quickNavRegistered = true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _registerQuickNavReader();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    // Background tabs (IndexedStack + TickerMode enabled=isActive in
    // tab_bar.dart) must not accrue reading time.
    _timeTracker.setTabVisible(tickerEnabled);
    if (tickerEnabled != _lastTickerEnabled) {
      _lastTickerEnabled = tickerEnabled;
      if (!tickerEnabled) {
        if (SystemUiController.ownsImmersive(this)) {
          _immersivePausedWhileInactive = true;
          SystemUiController.setReaderImmersive(this, false);
        }
      } else if (_immersivePausedWhileInactive) {
        _immersivePausedWhileInactive = false;
        if (!appdata.settings.getReaderSetting(
          cid,
          type.sourceKey,
          'showSystemStatusBar',
        )) {
          SystemUiController.setReaderImmersive(this, true);
        } else {
          SystemUiController.applyAppMode();
        }
      }
    }
    _desktopId ??= DesktopScope.maybeOf(context) ?? _hostTab?.desktopId;
    if (_hostTab == null) {
      final scopeTab = TabItemScope.of(context);
      if (scopeTab != null) {
        _hostTab = scopeTab;
        _registerHostTabSnapshotCapture();
        if (!_isHistorySyncLocked) {
          _hostTab!.historySyncUnlocked = true;
        }
      }
    }
    if (!_isInitialized) {
      _syncSpreadSplitConfig(recomputeScreens: false);
      initImagesPerPage(widget.initialPage ?? page);
      _isInitialized = true;
    } else {
      // For orientation changed
      _checkImagesPerPageChange();
    }
    initReaderWindow();
    _checkNotifyInitialized();
  }

  void setImageCacheSize() async {
    var availableRAM = await MemoryInfo.getFreePhysicalMemorySize();
    if (availableRAM == null) return;
    int maxImageCacheSize;
    if (availableRAM < 1 << 30) {
      maxImageCacheSize = 100 << 20;
    } else if (availableRAM < 2 << 30) {
      maxImageCacheSize = 200 << 20;
    } else if (availableRAM < 4 << 30) {
      maxImageCacheSize = 300 << 20;
    } else {
      maxImageCacheSize = 500 << 20;
    }
    Log.info(
      "Reader",
      "Detect available RAM: $availableRAM, set image cache size to $maxImageCacheSize",
    );
    PaintingBinding.instance.imageCache.maximumSizeBytes = maxImageCacheSize;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Only resumed counts as foreground; inactive/hidden/paused/detached
    // settle immediately and stop the clock (background = 0 seconds,
    // notification-shade round trips lose nothing).
    _timeTracker.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void didUpdateWidget(Reader oldWidget) {
    super.didUpdateWidget(oldWidget);
    var ocrContextChanged = false;
    if (oldWidget.cid != widget.cid ||
        oldWidget.type.sourceKey != widget.type.sourceKey) {
      // Flush + close the old comic's session under its own identity
      // before any state switches to the new comic.
      _endReadingSession(oldWidget);
      _beginReadingSession();
      ocrContextChanged = true;
      _clearLoadedImagesIdentity(deferNotifications: true);
      _clearActiveBackgroundImageStreams();
      _continuousCenteredScreenIndex = null;
      _backgroundState.startSession(
        comicId: cid,
        sourceKey: type.sourceKey,
        chapterKey: _currentBackgroundChapterKey(),
      );
      readerBackgroundColorNotifier.value = null;
      _spreadSplitController.onChapterChanged();
      _pendingSpreadSplitRecompute = false;
      _syncSpreadSplitConfig(recomputeScreens: false);
      _preloadController.resetForNewComic(
        oldWidget.type.comicSource?.key,
        oldWidget.cid,
      );
      processingScheduler.invalidateEpoch();
      ActiveTaskTracker.unregisterReadingComic(
        oldWidget.type.sourceKey,
        oldWidget.cid,
      );
      ActiveTaskTracker.registerReadingComic(widget.type.sourceKey, widget.cid);
    }
    if (widget.initialChapter != null &&
        widget.initialChapter != oldWidget.initialChapter) {
      ocrContextChanged = true;
      _clearLoadedImagesIdentity(deferNotifications: true);
      chapter = widget.initialChapter!;
      _clearActiveBackgroundImageStreams();
      _continuousCenteredScreenIndex = null;
      _backgroundState.startSession(
        comicId: cid,
        sourceKey: type.sourceKey,
        chapterKey: _currentBackgroundChapterKey(),
      );
      readerBackgroundColorNotifier.value = null;
      _pendingSpreadSplitRecompute = false;
      _spreadSplitController.onChapterChanged();
      _preloadController.onChapterChanged(chapter);
      processingScheduler.invalidateEpoch();
    }
    if (ocrContextChanged) {
      invalidateOcrContext(notifyOverlay: true, deferNotifications: true);
    }
    if (widget.initialPage != null &&
        widget.initialPage != oldWidget.initialPage) {
      if (images != null && images!.isNotEmpty && visibleScreens.isNotEmpty) {
        final targetRaw0Based = widget.initialPage! - 1;
        if (isAllPagesFiltered) {
          page = 1;
        } else {
          toPage(findRelocationScreenIndex([targetRaw0Based]));
        }
      } else {
        _pendingInitialRawPage = widget.initialPage!;
        page = widget.initialPage!;
      }
    }
  }

  @override
  void dispose() {
    _disposeOcrRuntime();
    _clearActiveBackgroundImageStreams();
    readerBackgroundColorNotifier.dispose();
    _spreadSplitController.dispose();
    _preloadController.dispose();
    processingScheduler.dispose();
    if (isFullscreen) {
      fullscreen();
    }
    WidgetsBinding.instance.removeObserver(this);
    _endReadingSession(widget);
    _timeTracker.dispose();
    flushHistory();
    autoPageTurningTimer?.cancel();
    targetWidthTracker.dispose();
    focusNode.dispose();
    SystemUiController.setReaderImmersive(this, false);
    stopVolumeEvent();
    Future.microtask(() {
      DataSync().onDataChanged();
    });
    PaintingBinding.instance.imageCache.maximumSizeBytes = 100 << 20;
    disposeReaderWindow();
    QuickNavController.instance.unregisterReader(this, desktopId: _desktopId);
    _hostTab?.unregisterSnapshotCapture(this);
    ActiveTaskTracker.unregisterReadingComic(widget.type.sourceKey, widget.cid);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _checkImagesPerPageChange();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
          _readerLayoutSize = constraints.biggest;
        }
        return QuickNavExclude(
          child: KeyboardListener(
            focusNode: focusNode,
            autofocus: true,
            onKeyEvent: onKeyEvent,
            child: Overlay.wrap(
              // StackFit.expand: _ReaderScaffold is all-Positioned, so a
              // loose Stack would collapse it to zero size (black reader,
              // foreground page never built/requested).
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _ReaderScaffold(
                    child: _ReaderGestureDetector(
                      child: mode.isContinuous
                          ? _ReaderImages(
                              key: ValueKey('continuous_${mode.key}_$chapter'),
                            )
                          : _ReaderImages(key: Key(chapter.toString())),
                    ),
                  ),
                  // Corner infos + badges: unified overlay inside
                  // _ReaderScaffold (same-slot horizontal rows).
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void onKeyEvent(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.f12 && event is KeyUpEvent) {
      fullscreen();
    }
    _imageViewController?.handleKeyEvent(event);
  }

  @override
  void exitReaderAtEnd() {
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  int get maxChapter => widget.chapters?.length ?? 1;

  @override
  void onPageChanged() {
    final isJump = (page - _lastProcessedPageForEpoch).abs() > 2;
    _lastProcessedPageForEpoch = page;
    if (isImageProcessingActive) {
      final retainedIds = <String>{};
      final imgs = _images;
      if (imgs != null && _visibleScreens.isNotEmpty) {
        final startScreen = math.max(1, page - 1);
        final endScreen = math.min(
          _visibleScreens.length,
          page + math.max(1, preloadImageCount),
        );
        for (int s = startScreen; s <= endScreen; s++) {
          for (final frag in _visibleScreens[s - 1].fragments) {
            if (frag.rawImageIndex >= 0 && frag.rawImageIndex < imgs.length) {
              retainedIds.add(
                buildLogicalPageRef(
                  rawImageIndex: frag.rawImageIndex,
                  imageKey: imgs[frag.rawImageIndex],
                  subPageIndex: frag.subPageIndex,
                  cropRect: frag.cropRect,
                  displayPage1Based: s,
                ).logicalPageId,
              );
            }
          }
        }
      }
      processingScheduler.onPageTurn(retainedIds: retainedIds, isJump: isJump);
    }
    _syncHostTabProgress();
    updateHistory();
    schedulePreload();
    _syncReaderBackgroundTarget();
    if (!_isUpdatingSpreadSplit) {
      _scheduleSpreadSplitWindowUpdate();
    }
    _scheduleAutoOcrIfReady();
  }

  /// Prevent multiple history updates in a short time.
  /// `HistoryManager().addHistoryAsync` is a high-cost operation because it creates a new isolate.
  Timer? _updateHistoryTimer;

  void flushHistory() {
    _updateHistoryTimer?.cancel();
    _updateHistoryTimer = null;
    if (_isHistorySyncLocked) {
      return;
    }
    if (history != null) {
      try {
        HistoryManager().addHistory(history!);
      } catch (e, st) {
        Log.error('Reader', 'Failed to flush history: $e', st);
      }
    }
  }

  void updateHistory() {
    _syncHostTabProgress();
    if (_isHistorySyncLocked) {
      _updateHistoryTimer?.cancel();
      _updateHistoryTimer = null;
      return;
    }
    if (history != null) {
      if (images == null || images!.isEmpty) {
        if (_pendingInitialRawPage != null) {
          history!.page = _pendingInitialRawPage!;
        }
      } else if (isOnChapterCommentsPage || page > visibleScreenCount) {
        history!.page = images!.length;
      } else if (visibleScreenCount > 0 &&
          page >= 1 &&
          page <= visibleScreenCount) {
        history!.page = _visibleScreens[page - 1].rawImageIndices.first + 1;
      } else {
        history!.page = 1;
      }
      history!.maxPage = images?.length ?? 1;
      if (widget.chapters?.isGrouped ?? false) {
        int g = 0;
        int c = chapter;
        while (c > widget.chapters!.getGroupByIndex(g).length) {
          c -= widget.chapters!.getGroupByIndex(g).length;
          g++;
        }
        history!.readEpisode.add('${g + 1}-$c');
        history!.ep = c;
        history!.group = g + 1;
      } else {
        history!.readEpisode.add(chapter.toString());
        history!.ep = chapter;
      }
      history!.time = DateTime.now();
      _updateHistoryTimer?.cancel();
      _updateHistoryTimer = Timer(const Duration(seconds: 1), () {
        if (!_isHistorySyncLocked) {
          try {
            HistoryManager().addHistoryAsync(history!);
          } catch (_) {}
        }
        _updateHistoryTimer = null;
      });
    }
  }

  bool get isFirstChapterOfGroup {
    if (widget.chapters?.isGrouped ?? false) {
      int c = chapter - 1;
      int g = 1;
      while (c > 0) {
        c -= widget.chapters!.getGroupByIndex(g - 1).length;
        g++;
      }
      if (c == 0) {
        return true;
      } else {
        return false;
      }
    }
    return chapter == 1;
  }

  bool get isLastChapterOfGroup {
    if (widget.chapters?.isGrouped ?? false) {
      int c = chapter;
      int g = 1;
      while (c > 0) {
        c -= widget.chapters!.getGroupByIndex(g - 1).length;
        g++;
      }
      if (c == 0) {
        return true;
      } else {
        return false;
      }
    }
    return chapter == maxChapter;
  }

  /// Get the size of the reader.
  /// The size is not always the same as the size of the screen.
  Size get size {
    var renderBox = context.findRenderObject() as RenderBox;
    return renderBox.size;
  }
}

abstract mixin class _ImagePerPageHandler {
  late int _lastImagesPerPage;

  late bool _lastOrientation;

  bool get isPortrait;

  int get page;

  set page(int value);

  ReaderMode get mode;

  String get cid;

  ComicType get type;

  /// Whether the current page is the chapter comments page
  bool get isOnChapterCommentsPage;

  /// Get the max page (excluding comments page)
  int get maxPage;

  /// Get images list for calculating maxPage
  List<String>? get images;

  void initImagesPerPage(int initialPage) {
    _lastImagesPerPage = imagesPerPage;
    _lastOrientation = isPortrait;
    if (this is ReaderState) {
      final reader = this as ReaderState;
      if (reader.images == null || reader.images!.isEmpty) {
        // Images not loaded yet! Do NOT overwrite page with 1.
        reader._pendingInitialRawPage ??= initialPage;
        return;
      }
      reader._computeVisibleScreens();
      if (reader.isAllPagesFiltered) {
        page = 1;
      } else {
        page = reader.findRelocationScreenIndex([initialPage - 1]);
      }
      reader._pendingInitialRawPage = null;
    }
  }

  bool showSingleImageOnFirstPage() => appdata.settings.getReaderSetting(
    cid,
    type.sourceKey,
    'showSingleImageOnFirstPage',
  );

  bool get hideFilteredInMultiPage =>
      appdata.settings.getHideFilteredInMultiPage(cid, type.sourceKey);

  bool isPhysicalImageFiltered(int absIndex) {
    final total = images?.length ?? 0;
    if (total <= 0 || absIndex < 1) return false;
    if (this is ReaderState && (this as ReaderState).tempShowAllPages) {
      return false;
    }
    final skipFront = appdata.settings.getSkipFrontPages(cid, type.sourceKey);
    final skipEnd = appdata.settings.getSkipEndPages(cid, type.sourceKey);
    if (skipFront == 0 && skipEnd == 0) return false;
    return isPhysicalImageFilteredBySettings(
      total,
      skipFront,
      skipEnd,
      absIndex,
    );
  }

  List<int> getPhysicalIndicesForDisplayPage(int displayPage) {
    if (this is ReaderState) {
      final reader = this as ReaderState;
      final screen = reader.getVisibleScreen(displayPage);
      if (screen == null) return const [];
      return screen.rawImageIndices.map((i) => i + 1).toList();
    }
    return const [];
  }

  /// The number of images displayed on one screen
  int get imagesPerPage {
    if (mode.isContinuous) return 1;
    if (isPortrait) {
      return appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerScreenPicNumberForPortrait',
          ) ??
          1;
    } else {
      return appdata.settings.getReaderSetting(
            cid,
            type.sourceKey,
            'readerScreenPicNumberForLandscape',
          ) ??
          1;
    }
  }

  /// Check if the number of images per page has changed
  void _checkImagesPerPageChange() {
    int currentImagesPerPage = imagesPerPage;
    bool currentOrientation = isPortrait;

    if (_lastImagesPerPage != currentImagesPerPage ||
        _lastOrientation != currentOrientation) {
      _lastImagesPerPage = currentImagesPerPage;
      _lastOrientation = currentOrientation;

      if (this is ReaderState) {
        final reader = this as ReaderState;
        if (reader.images == null || reader.images!.isEmpty) {
          reader._syncSpreadSplitConfig(recomputeScreens: false);
          return;
        }
        final wasOnComments = reader.isOnChapterCommentsPage;
        final oldScreen = (page >= 1 && page <= reader.visibleScreenCount)
            ? reader.getVisibleScreen(page)
            : null;
        final oldTargets = oldScreen?.rawImageIndices ?? <int>[];
        final oldSubPage = oldScreen?.fragments.firstOrNull?.subPageIndex;

        reader._syncSpreadSplitConfig(recomputeScreens: false);
        reader._computeVisibleScreens();

        if (reader.isAllPagesFiltered) {
          page = 1;
        } else if (wasOnComments && reader._shouldShowChapterCommentsAtEnd) {
          page = reader.totalPages;
        } else if (oldTargets.isNotEmpty) {
          page = reader.findRelocationScreenIndex(
            oldTargets,
            targetSubPageIndex: oldSubPage,
          );
        } else {
          page = page.clamp(1, reader.totalPages);
        }
        reader.schedulePreload();
        reader._scheduleSpreadSplitWindowUpdate();
      }
    }
  }
}

abstract mixin class _VolumeListener {
  bool toNextPage();

  bool toPrevPage();

  bool toNextChapter();

  bool toPrevChapter({bool toLastPage = false});

  T performUserNavigation<T>(T Function() action);

  VolumeListener? volumeListener;

  void onDown() {
    performUserNavigation(() {
      if (!toNextPage()) {
        // If at boundary and skipEndPages present, attempt to go to next chapter
        toNextChapter();
      }
    });
  }

  void onUp() {
    performUserNavigation(() {
      if (!toPrevPage()) {
        toPrevChapter(toLastPage: true);
      }
    });
  }

  void handleVolumeEvent() {
    if (!App.isAndroid) {
      // Currently only support Android
      return;
    }
    if (volumeListener != null) {
      volumeListener?.cancel();
    }
    volumeListener = VolumeListener(onDown: onDown, onUp: onUp)..listen();
  }

  void stopVolumeEvent() {
    if (volumeListener != null) {
      volumeListener?.cancel();
      volumeListener = null;
    }
  }
}

abstract mixin class _ReaderLocation {
  int _page = 1;
  int? _pendingPage;
  int _userNavigationEpoch = 0;
  int get userNavigationEpoch => _userNavigationEpoch;

  /// Depth of nested user-initiated navigation (tap, swipe, wheel,
  /// keyboard, volume keys, gesture buttons). Programmatic page turns
  /// (auto page turning, preload relocations) run at depth 0 and never
  /// count toward the end-of-comic triple-next exit.
  int _userNavigationDepth = 0;
  bool get _isUserNavigation => _userNavigationDepth > 0;

  final ReaderEndExitCounter _endExitCounter = ReaderEndExitCounter();

  @visibleForTesting
  int get debugEndExitCount => _endExitCounter.count;

  /// Existing normal reader exit navigation, implemented by the state.
  void exitReaderAtEnd();

  /// Register one user next-page attempt at the comic end through the
  /// shared counter; exits via [exitReaderAtEnd] on the third attempt.
  /// Also used by the gallery overswipe path, which reaches the end
  /// without going through [toNextPage].
  void handleUserNextAttemptAtEnd() {
    final shouldExit = _endExitCounter.registerNextAttempt(
      atLastPage: page >= totalPages,
      hasNextChapter: chapter < maxChapter,
      isTransitioning: isLoading || isPageAnimating || _pendingPage != null,
      identity: '${type.sourceKey}|$cid|$chapter|$totalPages',
      now: DateTime.now(),
    );
    if (shouldExit) {
      exitReaderAtEnd();
    }
  }

  void _resetEndExitCounter() => _endExitCounter.reset();

  /// Flag to indicate that the page should jump to the last page after images are loaded.
  bool _jumpToLastPageOnLoad = false;

  int get page => _page;
  final ValueNotifier<int> badgePageNotifier = ValueNotifier<int>(1);

  set page(int value) {
    _page = value;
    badgePageNotifier.value = value;
    onPageChanged();
  }

  int chapter = 1;

  int get maxPage;

  /// Total pages including chapter comments page (for internal page control).
  int get totalPages;

  int get maxChapter;

  bool get isLoading;

  String get cid;

  /// Images list used by reader
  List<String>? get images;

  /// Number of images per page
  int get imagesPerPage;

  /// Whether single image is used on first page
  bool showSingleImageOnFirstPage();

  ComicType get type;

  ReaderMode get mode;

  void update();

  bool enablePageAnimation(String cid, ComicType type) => appdata.settings
      .getReaderSetting(cid, type.sourceKey, 'enablePageAnimation');

  _ImageViewController? _imageViewController;

  void onPageChanged();

  void setPage(int page) {
    // Prevent page change during animation
    if (_animationCount > 0 && _pendingPage != null && page != _pendingPage) {
      return;
    }
    if (page != this.page) {
      _resetEndExitCounter();
    }
    this.page = page;
  }

  bool _validatePage(int page) {
    return page >= 1 && page <= totalPages;
  }

  int absToDisplayPage(int absIndex) {
    if (this is ReaderState) {
      final reader = this as ReaderState;
      if (reader.visibleScreens.isNotEmpty) {
        return reader.findRelocationScreenIndex([absIndex - 1]);
      }
    }
    if (showSingleImageOnFirstPage()) {
      if (absIndex <= 1) return 1;
      return ((absIndex - 2) / imagesPerPage).floor() + 2;
    }
    return ((absIndex - 1) / imagesPerPage).floor() + 1;
  }

  int get firstValidDisplayPage => 1;

  int get lastValidDisplayPage {
    if (this is ReaderState) {
      final count = (this as ReaderState).visibleScreenCount;
      return count > 0 ? count : 1;
    }
    return maxPage;
  }

  /// Returns true if the page is changed
  bool toNextPage() {
    if (images == null || images!.isEmpty || isLoading) return false;
    if (this is ReaderState && (this as ReaderState).isAllPagesFiltered) {
      return false;
    }

    if (page >= totalPages) {
      if (chapter >= maxChapter) {
        // Comic end: no next chapter. Count consecutive user attempts
        // (shared by tap/swipe/wheel/keyboard/volume/gesture buttons,
        // which all dispatch here) and exit on the third.
        if (_isUserNavigation) {
          handleUserNextAttemptAtEnd();
        }
        return false;
      }
      return toNextChapter();
    } else {
      return toPage(page + 1);
    }
  }

  /// Returns true if the page is changed
  bool toPrevPage() {
    _resetEndExitCounter();
    if (images == null || images!.isEmpty || isLoading) return false;
    if (this is ReaderState && (this as ReaderState).isAllPagesFiltered) {
      return false;
    }

    if (page <= 1) {
      return toPrevChapter(toLastPage: true);
    } else {
      return toPage(page - 1);
    }
  }

  int _animationCount = 0;

  bool toPage(int page) {
    if (images == null || images!.isEmpty || isLoading) {
      return false;
    }
    if (_isUserNavigation && page > totalPages && this.page >= totalPages) {
      // Keyboard-style next beyond the last page.
      handleUserNextAttemptAtEnd();
      return false;
    }
    if (_isUserNavigation && page < this.page) {
      _resetEndExitCounter();
    }
    if (_validatePage(page)) {
      if (page != this.page) {
        _resetEndExitCounter();
      }
      if (page == this.page && page != 1 && page != totalPages) {
        return false;
      }
      _userNavigationEpoch++;
      final hasAnimation = enablePageAnimation(cid, type);
      if (hasAnimation) {
        _pendingPage = page;
        _animationCount++;
        update();
        _imageViewController?.animateToPage(page).then((_) {
          _animationCount--;
          if (_pendingPage == page) {
            _pendingPage = null;
          }
          update();
          if (this is ReaderState) {
            (this as ReaderState).flushPendingSpreadSplitRecompute();
          }
        });
      } else {
        this.page = page;
        update();
        _imageViewController?.toPage(page);
      }
      return true;
    }
    return false;
  }

  bool get isPageAnimating => _animationCount > 0;

  bool _validateChapter(int chapter) {
    return chapter >= 1 && chapter <= maxChapter;
  }

  /// Returns true if the chapter is changed
  bool toNextChapter() {
    return toChapter(chapter + 1);
  }

  /// Returns true if the chapter is changed
  /// If [toLastPage] is true, the page will be set to the last page of the previous chapter.
  bool toPrevChapter({bool toLastPage = false}) {
    return toChapter(chapter - 1, toLastPage: toLastPage);
  }

  bool toChapter(int c, {bool toLastPage = false}) {
    if (_validateChapter(c) && !isLoading) {
      _resetEndExitCounter();
      _userNavigationEpoch++;
      if (this is ReaderState) {
        final reader = this as ReaderState;
        reader._clearLoadedImagesIdentity();
        reader.tempShowAllPages = false;
        reader._pendingInitialRawPage = null;
        reader._pendingSpreadSplitRecompute = false;
        reader._spreadSplitController.onChapterChanged();
        reader._preloadController.onChapterChanged(c);
        reader.processingScheduler.invalidateEpoch();
      }
      chapter = c;
      if (this is ReaderState) {
        (this as ReaderState).invalidateOcrContext(notifyOverlay: true);
      }
      page = toLastPage ? lastValidDisplayPage : firstValidDisplayPage;
      _jumpToLastPageOnLoad = toLastPage;
      update();
      return true;
    }
    return false;
  }

  Timer? autoPageTurningTimer;

  void autoPageTurning(String cid, ComicType type) {
    if (autoPageTurningTimer != null) {
      autoPageTurningTimer!.cancel();
      autoPageTurningTimer = null;
    } else {
      int interval = appdata.settings.getReaderSetting(
        cid,
        type.sourceKey,
        'autoPageTurningInterval',
      );
      autoPageTurningTimer = Timer.periodic(Duration(seconds: interval), (_) {
        if (page == maxPage) {
          autoPageTurningTimer!.cancel();
        }
        toNextPage();
      });
    }
  }
}

mixin class _ReaderWindow {
  bool isFullscreen = false;

  WindowFrameController? windowFrame;

  bool _isInit = false;

  void initReaderWindow() {
    if (!App.isDesktop || _isInit) return;
    try {
      if (App.rootNavigatorKey.currentContext != null) {
        windowFrame = WindowFrame.of(App.rootContext);
        windowFrame?.addCloseListener(onWindowClose);
        _isInit = true;
      }
    } catch (_) {}
  }

  void fullscreen() async {
    if (!App.isDesktop) return;
    await windowManager.hide();
    await windowManager.setFullScreen(!isFullscreen);
    await windowManager.show();
    isFullscreen = !isFullscreen;
    try {
      WindowFrame.of(App.rootContext).setWindowFrame(!isFullscreen);
    } catch (_) {}
  }

  bool onWindowClose() {
    if (App.rootNavigatorKey.currentContext != null &&
        Navigator.of(App.rootContext).canPop()) {
      Navigator.of(App.rootContext).pop();
      return false;
    } else {
      return true;
    }
  }

  void disposeReaderWindow() {
    if (!App.isDesktop) return;
    windowFrame?.removeCloseListener(onWindowClose);
  }
}

enum ReaderMode {
  galleryLeftToRight('galleryLeftToRight'),
  galleryRightToLeft('galleryRightToLeft'),
  galleryTopToBottom('galleryTopToBottom'),
  continuousTopToBottom('continuousTopToBottom'),
  continuousLeftToRight('continuousLeftToRight'),
  continuousRightToLeft('continuousRightToLeft');

  final String key;

  bool get isGallery => key.startsWith('gallery');

  bool get isContinuous => key.startsWith('continuous');

  const ReaderMode(this.key);

  static ReaderMode fromKey(String key) {
    for (var mode in values) {
      if (mode.key == key) {
        return mode;
      }
    }
    return galleryLeftToRight;
  }
}

abstract interface class _ImageViewController {
  bool get isUserInteracting;

  void toPage(int page);

  void syncViewportToPage(int page);

  void prepareForScreenRelayout();

  void syncViewportAfterRelayout(int page);

  Future<void> animateToPage(int page);

  void handleDoubleTap(Offset location);

  void handleLongPressDown(Offset location);

  void handleLongPressUp(Offset location);

  void handleKeyEvent(KeyEvent event);

  /// Returns true if the event is handled.
  bool handleOnTap(Offset location);

  Future<Uint8List?> getImageByOffset(Offset offset);

  String? getImageKeyByOffset(Offset offset);
}
