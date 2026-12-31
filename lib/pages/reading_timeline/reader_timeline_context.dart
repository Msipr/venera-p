import 'dart:math' as math;
import 'package:venera/utils/translations.dart';

import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

/// Represents an individual 1-based original image candidate currently visible in the Reader.
class ReaderPageCandidate {
  /// 0-based index into `ReaderState.images`.
  final int rawImageIndex;

  /// 1-based original image page number (never display screen index).
  final int originalPage;

  /// Visual side placement on the current screen (`single`, `left`, `right`).
  final AttachmentSide side;

  /// Backing image key (`file://...` for local or remote URL/key for network sources).
  final String imageKey;

  /// Concise label shown in UI candidate selector chips.
  final String displayLabel;

  const ReaderPageCandidate({
    required this.rawImageIndex,
    required this.originalPage,
    required this.side,
    required this.imageKey,
    required this.displayLabel,
  });
}

/// Viewport visibility record matching `scrollable_positioned_list` `ItemPosition`.
typedef ContinuousScreenVisibility = ({
  int screenIndex,
  double leadingEdge,
  double trailingEdge,
});

/// Immutable read-only snapshot of Reader state consumed by Reading Timeline.
///
/// Strictly separates Reading Timeline page extraction from Reader background
/// capture internals and never infers original page numbers directly from `reader.page`.
class ReaderTimelineContext {
  final String sourceKey;
  final String comicId;
  final String comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final String? chapterId;

  /// 1-based chapter index (within group when [chapterGroup] is non-null; null when comic has no chapters).
  final int? chapterIndex;

  /// Optional 1-based chapter group index matching `History.group`.
  final int? chapterGroup;
  final String? chapterTitleSnapshot;

  /// Internal chapter ID passed to `CacheManager` (`eid`, defaults `'0'` when no chapters).
  final String cacheEid;

  final String readingMode;

  /// 1-based display screen index in `visibleScreens`.
  final int displayScreenIndex;

  /// Primary 1-based raw image page number (`rawImageIndex + 1`).
  final int primaryOriginalPage;

  /// Visible raw image page candidates for Page Note switching (never stitched).
  final List<ReaderPageCandidate> candidates;

  /// Full ordered list of image keys for the current chapter (0-based by physical index).
  final List<String> chapterImages;

  final bool isOnCommentsPage;

  const ReaderTimelineContext({
    required this.sourceKey,
    required this.comicId,
    required this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.chapterId,
    this.chapterIndex,
    this.chapterGroup,
    this.chapterTitleSnapshot,
    required this.cacheEid,
    required this.readingMode,
    required this.displayScreenIndex,
    required this.primaryOriginalPage,
    required this.candidates,
    this.chapterImages = const [],
    this.isOnCommentsPage = false,
  });

  int get totalOriginalPages {
    if (chapterImages.isNotEmpty) return chapterImages.length;
    if (candidates.isEmpty) return 0;
    return candidates.map((c) => c.originalPage).reduce(math.max);
  }

  /// Resolves a [ReaderPageCandidate] for a 1-based physical original page number.
  ReaderPageCandidate? candidateForOriginalPage(int page1Based) {
    for (final c in candidates) {
      if (c.originalPage == page1Based) return c;
    }
    final rawIdx = page1Based - 1;
    if (rawIdx < 0 || rawIdx >= chapterImages.length) return null;
    return ReaderPageCandidate(
      rawImageIndex: rawIdx,
      originalPage: page1Based,
      side: AttachmentSide.single,
      imageKey: chapterImages[rawIdx],
      displayLabel: '第 $page1Based 页',
    );
  }

  /// Returns the primary [ReaderPageCandidate], or `null` if no page image is currently active.
  ReaderPageCandidate? get primaryCandidate {
    if (candidates.isEmpty) return null;
    for (final c in candidates) {
      if (c.originalPage == primaryOriginalPage) {
        return c;
      }
    }
    return candidates.first;
  }

  /// Builds a [ComicChapterContext] suitable for saving a `Moment` or `Page Note`.
  ComicChapterContext toComicChapterContext({int? overrideOriginalPage}) {
    final int? effectivePage = overrideOriginalPage ??
        ((isOnCommentsPage && candidates.isEmpty)
            ? null
            : (primaryOriginalPage >= 1 ? primaryOriginalPage : null));

    return ComicChapterContext(
      sourceKey: sourceKey,
      comicId: comicId,
      comicTitleSnapshot: comicTitleSnapshot,
      comicCoverSnapshot: comicCoverSnapshot,
      chapterId: chapterId,
      chapterIndex: chapterIndex,
      chapterGroup: chapterGroup,
      chapterTitleSnapshot: chapterTitleSnapshot,
      page: effectivePage,
    );
  }

  /// Resolves a read-only [ReaderTimelineContext] from Reader mode & `DisplayScreen.rawImageIndices`.
  static ReaderTimelineContext buildFromState({
    required String sourceKey,
    required String comicId,
    required String comicTitleSnapshot,
    String? comicCoverSnapshot,
    required ComicChapters? chapters,
    required int flatChapter1Based,
    required String readingModeKey,
    required bool isContinuous,
    required bool isGalleryRtl,
    required int displayScreenIndex1Based,
    required List<List<int>> visibleScreenRawIndices,
    required List<String> images,
    List<ContinuousScreenVisibility>? continuousVisiblePositions,
    bool isOnCommentsPage = false,
  }) {
    String? chapterId;
    int? chapterIndex;
    int? chapterGroup;
    String? chapterTitleSnapshot;
    String cacheEid = '0';

    if (chapters != null && chapters.length > 0) {
      final safeChapter = flatChapter1Based.clamp(1, chapters.length);
      chapterId = chapters.ids.elementAtOrNull(safeChapter - 1);
      chapterTitleSnapshot = chapters.titles.elementAtOrNull(safeChapter - 1);
      cacheEid = chapterId ?? '0';

      if (chapters.isGrouped) {
        var g = 0;
        var c = safeChapter;
        while (g < chapters.groupCount && c > chapters.getGroupByIndex(g).length) {
          c -= chapters.getGroupByIndex(g).length;
          g++;
        }
        chapterIndex = c;
        chapterGroup = g + 1;
      } else {
        chapterIndex = safeChapter;
        chapterGroup = null;
      }
    }

    if (isOnCommentsPage || images.isEmpty || visibleScreenRawIndices.isEmpty) {
      return ReaderTimelineContext(
        sourceKey: sourceKey,
        comicId: comicId,
        comicTitleSnapshot: comicTitleSnapshot,
        comicCoverSnapshot: comicCoverSnapshot,
        chapterId: chapterId,
        chapterIndex: chapterIndex,
        chapterGroup: chapterGroup,
        chapterTitleSnapshot: chapterTitleSnapshot,
        cacheEid: cacheEid,
        readingMode: readingModeKey,
        displayScreenIndex: displayScreenIndex1Based.clamp(1, 1 << 20),
        primaryOriginalPage: images.isNotEmpty ? images.length : 1,
        candidates: const [],
        chapterImages: List.unmodifiable(images),
        isOnCommentsPage: isOnCommentsPage,
      );
    }

    if (isContinuous &&
        continuousVisiblePositions != null &&
        continuousVisiblePositions.isNotEmpty) {
      final maxScreen = visibleScreenRawIndices.length;
      final inChapterVisible = continuousVisiblePositions
          .where(
            (pos) =>
                pos.screenIndex >= 1 &&
                pos.screenIndex <= maxScreen &&
                pos.leadingEdge < 1.0 &&
                pos.trailingEdge > 0.0,
          )
          .toList(growable: false);

      if (inChapterVisible.isNotEmpty) {
        ContinuousScreenVisibility? best;
        double bestOverlap = -1.0;
        double bestCenterDist = double.infinity;

        for (final pos in inChapterVisible) {
          final visibleStart = math.max(0.0, pos.leadingEdge);
          final visibleEnd = math.min(1.0, pos.trailingEdge);
          final overlap = math.max(0.0, visibleEnd - visibleStart);
          final midpoint = (visibleStart + visibleEnd) / 2.0;
          final centerDist = (midpoint - 0.5).abs();

          final isBetterOverlap = overlap > bestOverlap + 1e-6;
          final isTieCloserToCenter =
              (overlap - bestOverlap).abs() <= 1e-6 &&
              centerDist < bestCenterDist - 1e-6;
          final isTieLowerIndex =
              (overlap - bestOverlap).abs() <= 1e-6 &&
              (centerDist - bestCenterDist).abs() <= 1e-6 &&
              (best == null || pos.screenIndex < best.screenIndex);

          if (best == null ||
              isBetterOverlap ||
              isTieCloserToCenter ||
              isTieLowerIndex) {
            best = pos;
            bestOverlap = overlap;
            bestCenterDist = centerDist;
          }
        }

        final primaryScreenIdx = best!.screenIndex;
        final sortedUniqueScreens = inChapterVisible
            .map((e) => e.screenIndex)
            .toSet()
            .toList()
          ..sort();

        final candidates = <ReaderPageCandidate>[];
        final seenRaw = <int>{};
        for (final screenIdx in sortedUniqueScreens) {
          for (final rawIdx in visibleScreenRawIndices[screenIdx - 1]) {
            if (rawIdx < 0 || rawIdx >= images.length || !seenRaw.add(rawIdx)) {
              continue;
            }
            candidates.add(
              ReaderPageCandidate(
                rawImageIndex: rawIdx,
                originalPage: rawIdx + 1,
                side: AttachmentSide.single,
                imageKey: images[rawIdx],
                displayLabel: '第 ${rawIdx + 1} 页',
              ),
            );
          }
        }

        final primaryScreenRaw = visibleScreenRawIndices[primaryScreenIdx - 1];
        final primaryOriginalPage = primaryScreenRaw.isNotEmpty
            ? (primaryScreenRaw.first + 1)
            : (candidates.isNotEmpty ? candidates.first.originalPage : 1);

        return ReaderTimelineContext(
          sourceKey: sourceKey,
          comicId: comicId,
          comicTitleSnapshot: comicTitleSnapshot,
          comicCoverSnapshot: comicCoverSnapshot,
          chapterId: chapterId,
          chapterIndex: chapterIndex,
          chapterGroup: chapterGroup,
          chapterTitleSnapshot: chapterTitleSnapshot,
          cacheEid: cacheEid,
          readingMode: readingModeKey,
          displayScreenIndex: primaryScreenIdx,
          primaryOriginalPage: primaryOriginalPage,
          candidates: List.unmodifiable(candidates),
          chapterImages: List.unmodifiable(images),
          isOnCommentsPage: false,
        );
      }
    }

    // Gallery single/dual/multi-page (or continuous fallback when positions unavailable)
    final safeScreenIndex = displayScreenIndex1Based.clamp(
      1,
      visibleScreenRawIndices.length,
    );
    final rawIndices = visibleScreenRawIndices[safeScreenIndex - 1]
        .where((idx) => idx >= 0 && idx < images.length)
        .toList(growable: false);

    final candidates = <ReaderPageCandidate>[];
    if (rawIndices.length == 1) {
      final rawIdx = rawIndices.first;
      candidates.add(
        ReaderPageCandidate(
          rawImageIndex: rawIdx,
          originalPage: rawIdx + 1,
          side: AttachmentSide.single,
          imageKey: images[rawIdx],
          displayLabel: '第 ${rawIdx + 1} 页',
        ),
      );
    } else if (rawIndices.length == 2) {
      final firstIdx = rawIndices[0];
      final secondIdx = rawIndices[1];
      // In galleryRightToLeft, images[0] renders visually on the right and images[1] on the left.
      final firstSide = isGalleryRtl
          ? AttachmentSide.right
          : AttachmentSide.left;
      final secondSide = isGalleryRtl
          ? AttachmentSide.left
          : AttachmentSide.right;
      final firstPrefix = firstSide == AttachmentSide.left ? '左页'.tl : '右页'.tl;
      final secondPrefix = secondSide == AttachmentSide.left ? '左页'.tl : '右页'.tl;

      candidates.add(
        ReaderPageCandidate(
          rawImageIndex: firstIdx,
          originalPage: firstIdx + 1,
          side: firstSide,
          imageKey: images[firstIdx],
          displayLabel: '$firstPrefix P${firstIdx + 1}',
        ),
      );
      candidates.add(
        ReaderPageCandidate(
          rawImageIndex: secondIdx,
          originalPage: secondIdx + 1,
          side: secondSide,
          imageKey: images[secondIdx],
          displayLabel: '$secondPrefix P${secondIdx + 1}',
        ),
      );
    } else {
      for (final rawIdx in rawIndices) {
        candidates.add(
          ReaderPageCandidate(
            rawImageIndex: rawIdx,
            originalPage: rawIdx + 1,
            side: AttachmentSide.single,
            imageKey: images[rawIdx],
            displayLabel: '第 ${rawIdx + 1} 页',
          ),
        );
      }
    }

    final primaryOriginalPage = rawIndices.isNotEmpty
        ? (rawIndices.first + 1)
        : 1;

    return ReaderTimelineContext(
      sourceKey: sourceKey,
      comicId: comicId,
      comicTitleSnapshot: comicTitleSnapshot,
      comicCoverSnapshot: comicCoverSnapshot,
      chapterId: chapterId,
      chapterIndex: chapterIndex,
      chapterGroup: chapterGroup,
      chapterTitleSnapshot: chapterTitleSnapshot,
      cacheEid: cacheEid,
      readingMode: readingModeKey,
      displayScreenIndex: safeScreenIndex,
      primaryOriginalPage: primaryOriginalPage,
      candidates: List.unmodifiable(candidates),
      chapterImages: List.unmodifiable(images),
      isOnCommentsPage: false,
    );
  }
}

/// Parses 1-based physical page expressions (e.g. `3, 5, 8`, `3 5 8`, `3-5`, `1, 3-5, 8`)
/// into sorted, deduplicated 0-based `rawIdx` values after validating bounds and range order.
class ReadingPageRangeParser {
  const ReadingPageRangeParser._();

  static final RegExp _tokenPattern = RegExp(r'^(\d+)(?:-(\d+))?$');

  static List<int> parse(String input, {required int totalPages}) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      throw FormatException('请输入物理原图页码（示例：1, 3-5, 8）'.tl);
    }
    if (totalPages <= 0) {
      throw FormatException('当前章节暂无可用的物理原图页'.tl);
    }

    final rawTokens = trimmed
        .split(RegExp(r'[\s,，]+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (rawTokens.isEmpty) {
      throw FormatException('请输入物理原图页码（示例：1, 3-5, 8）'.tl);
    }

    final validatedRanges = <({int start, int end})>[];
    for (final token in rawTokens) {
      final match = _tokenPattern.firstMatch(token);
      if (match == null) {
        throw FormatException('页码格式无效：$token（支持数字、逗号、空格或区间如 3-5）');
      }
      final start = int.tryParse(match.group(1)!);
      final endRaw = match.group(2);
      final end = endRaw == null ? start : int.tryParse(endRaw);
      if (start == null || end == null) {
        throw FormatException('页码数值无效：$token');
      }
      if (start < 1 || start > totalPages || end < 1 || end > totalPages) {
        throw FormatException('页码 $token 超出当前章节范围（1-$totalPages）');
      }
      if (end < start) {
        throw FormatException('无效的反向区间：$token');
      }
      validatedRanges.add((start: start, end: end));
    }

    final rawIndexSet = <int>{};
    for (final range in validatedRanges) {
      for (var page = range.start; page <= range.end; page++) {
        rawIndexSet.add(page - 1);
      }
    }
    final sorted = rawIndexSet.toList(growable: false)..sort();
    return sorted;
  }
}
