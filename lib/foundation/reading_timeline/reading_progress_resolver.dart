import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

/// Resolves comic reading progress snapshots for Reading Timeline entries created outside Reader.
class ReadingProgressResolver {
  const ReadingProgressResolver._();

  /// Builds a normalized [ComicChapterContext] matching `(sourceKey, comicId)`.
  ///
  /// Strictly verifies [ComicType] equality when reading [History] so identical
  /// comic IDs across different sources never leak progress across boundaries.
  static ComicChapterContext buildOutsideReaderContext({
    required String sourceKey,
    required String comicId,
    String? comicTitleSnapshot,
    String? comicCoverSnapshot,
    ComicChapters? chapters,
    History? historyOverride,
    History? Function(String comicId, ComicType type)? historyFinder,
    LocalComic? Function(String comicId, ComicType type)? localComicFinder,
  }) {
    final normalizedSource = sourceKey.trim();
    final normalizedComicId = comicId.trim();
    if (normalizedSource.isEmpty || normalizedComicId.isEmpty) {
      return ComicChapterContext.empty;
    }

    final expectedType = ComicType.fromKey(normalizedSource);
    History? history = historyOverride;
    if (history == null) {
      if (historyFinder != null) {
        history = historyFinder(normalizedComicId, expectedType);
      } else {
        final mgr = HistoryManager();
        if (mgr.isInitialized) {
          history = mgr.find(normalizedComicId, expectedType);
        }
      }
    }

    // Strict ComicType isolation guard
    if (history != null && history.type != expectedType) {
      history = null;
    }

    ComicChapters? effectiveChapters = chapters;
    if (effectiveChapters == null && normalizedSource == 'local') {
      final localComic = localComicFinder != null
          ? localComicFinder(normalizedComicId, ComicType.local)
          : LocalManager().find(normalizedComicId, ComicType.local);
      effectiveChapters = localComic?.chapters;
    }

    if (history == null) {
      return ComicChapterContext(
        sourceKey: normalizedSource,
        comicId: normalizedComicId,
        comicTitleSnapshot: comicTitleSnapshot,
        comicCoverSnapshot: comicCoverSnapshot,
      );
    }

    final int? rawPage = history.page > 0 ? history.page : null;
    final int? rawEp = history.ep > 0 ? history.ep : null;
    final int? rawGroup =
        (rawEp != null && history.group != null && history.group! > 0)
        ? history.group
        : null;

    String? chapterId;
    String? chapterTitleSnapshot;
    int? resolvedChapterIndex = rawEp;
    int? resolvedChapterGroup = rawGroup;

    if (effectiveChapters != null && effectiveChapters.length > 0 && rawEp != null) {
      if (effectiveChapters.isGrouped) {
        if (rawGroup != null && rawGroup <= effectiveChapters.groupCount) {
          final groupEntries = effectiveChapters
              .getGroupByIndex(rawGroup - 1)
              .entries;
          final matched = groupEntries.elementAtOrNull(rawEp - 1);
          if (matched != null) {
            chapterId = matched.key;
            chapterTitleSnapshot = matched.value;
          }
        } else if (rawGroup == null) {
          final flatEntries = effectiveChapters.allChapters.entries;
          final matched = flatEntries.elementAtOrNull(rawEp - 1);
          if (matched != null) {
            chapterId = matched.key;
            chapterTitleSnapshot = matched.value;
          }
        }
      } else {
        resolvedChapterGroup = null;
        final matched = effectiveChapters.allChapters.entries.elementAtOrNull(
          rawEp - 1,
        );
        if (matched != null) {
          chapterId = matched.key;
          chapterTitleSnapshot = matched.value;
        }
      }
    } else if (effectiveChapters == null && rawEp == null) {
      resolvedChapterGroup = null;
    }

    return ComicChapterContext(
      sourceKey: normalizedSource,
      comicId: normalizedComicId,
      comicTitleSnapshot: comicTitleSnapshot,
      comicCoverSnapshot: comicCoverSnapshot,
      chapterId: chapterId,
      chapterIndex: resolvedChapterIndex,
      chapterGroup: resolvedChapterGroup,
      chapterTitleSnapshot: chapterTitleSnapshot,
      page: rawPage,
    );
  }
}
