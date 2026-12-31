import 'dart:math' as math;
import 'package:venera/utils/translations.dart';

import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_progress_resolver.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_composer_trigger.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Shared comic-scoped timeline body used by both [ComicTimelinePage]
/// and the unified comic comments container.
class ComicTimelineContent extends StatefulWidget {
  final String sourceKey;
  final String comicId;
  final String? comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final ComicChapters? chapters;
  final ReadingTimelineManager? manager;
  final bool showComicMetaHeader;

  const ComicTimelineContent({
    super.key,
    required this.sourceKey,
    required this.comicId,
    this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.chapters,
    this.manager,
    this.showComicMetaHeader = true,
  });

  @override
  State<ComicTimelineContent> createState() => _ComicTimelineContentState();
}

class _ComicTimelineContentState extends State<ComicTimelineContent> {
  final ValueNotifier<ReadingTag?> _tagFilterNotifier =
      ValueNotifier<ReadingTag?>(null);

  ReadingTimelineManager get _effectiveManager =>
      widget.manager ?? ReadingTimelineManager.instance;

  ComicChapterContext get _baseContext =>
      ReadingProgressResolver.buildOutsideReaderContext(
        sourceKey: widget.sourceKey,
        comicId: widget.comicId,
        comicTitleSnapshot: widget.comicTitleSnapshot,
        comicCoverSnapshot: widget.comicCoverSnapshot,
        chapters: widget.chapters,
      );

  @override
  void dispose() {
    _tagFilterNotifier.dispose();
    super.dispose();
  }

  Future<void> _openCreateEditor(BuildContext context) async {
    await ReadingEntryEditorPage.show(
      context,
      manager: _effectiveManager,
      initialComicContext: _baseContext,
    );
  }

  Future<void> _openTagFilterPicker(BuildContext context) async {
    final mgr = _effectiveManager;
    if (!mgr.isInitialized) return;
    final tags = mgr.listTags();
    if (tags.isEmpty) return;

    final viewportSize = resolveReadingTimelineModalViewportSize(context);
    final selected = await showDialog<ReadingTag>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: true,
      builder: (dialogContext) {
        return LayoutBuilder(
          builder: (layoutContext, constraints) {
            final availableWidth =
                constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : viewportSize.width;
            final availableHeight =
                constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : viewportSize.height;
            final horizontalInset = availableWidth < 400 ? 12.0 : 24.0;
            final maxDialogWidth = math.min(
              380.0,
              math.max(200.0, availableWidth - horizontalInset * 2),
            );
            final currentId = _tagFilterNotifier.value?.tagId;
            return Dialog(
              key: const ValueKey('comic_tag_filter_dialog'),
              insetPadding: EdgeInsets.symmetric(
                horizontal: horizontalInset,
                vertical: 20,
              ),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxDialogWidth,
                  maxHeight: availableHeight * 0.65,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '按标签筛选'.tl,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          IconButton(
                            tooltip: '关闭'.tl,
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close, size: 20),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: tags.length,
                        itemBuilder: (ctx, index) {
                          final tag = tags[index];
                          final isSelected = tag.tagId == currentId;
                          return ListTile(
                            key: ValueKey('comic_tag_filter_item_${tag.tagId}'),
                            dense: true,
                            leading: Icon(
                              isSelected
                                  ? Icons.check_circle
                                  : Icons.label_outline,
                              size: 20,
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                            ),
                            title: Text(
                              tag.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.of(dialogContext).pop(tag),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (selected != null && mounted) {
      _tagFilterNotifier.value = selected;
    }
  }

  Widget _buildHeader(BuildContext context) {
    final mgr = _effectiveManager;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    var summary = ComicTimelineSummary.empty(widget.sourceKey, widget.comicId);
    String resolvedTitle = widget.comicTitleSnapshot?.trim().isNotEmpty == true
        ? widget.comicTitleSnapshot!.trim()
        : widget.comicId;
    var hasTags = false;

    if (mgr.isInitialized) {
      hasTags = mgr.listTags().isNotEmpty;
      summary = mgr.getComicSummary(widget.sourceKey, widget.comicId);
      if (resolvedTitle == widget.comicId) {
        final firstPage = mgr.listEntries(
          ReadingEntryQuery(
            sourceKey: widget.sourceKey,
            comicId: widget.comicId,
            limit: 1,
          ),
        );
        final candidateTitle = firstPage.items.firstOrNull?.comicTitleSnapshot
            ?.trim();
        if (candidateTitle != null && candidateTitle.isNotEmpty) {
          resolvedTitle = candidateTitle;
        }
      }
    }

    final totalCount = summary.totalEntryCount;
    final avgRating = summary.averageRating;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showComicMetaHeader || avgRating != null || !widget.showComicMetaHeader)
            Row(
              children: [
                if (widget.showComicMetaHeader)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          resolvedTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.sourceKey == 'local'
                              ? '本地漫画 · 共 $totalCount 条记录'
                              : '来源 ${widget.sourceKey} · 共 $totalCount 条记录',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      '共 $totalCount 条记录',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                if (hasTags) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    key: const ValueKey('comic_timeline_tag_filter_button'),
                    tooltip: '按标签筛选'.tl,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _openTagFilterPicker(context),
                    icon: Icon(
                      Icons.filter_list,
                      size: 18,
                      color: _tagFilterNotifier.value != null
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (avgRating != null) ...[
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${avgRating.toStringAsFixed(1)} / 5',
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Colors.amber.shade800,
                        ),
                      ),
                      ReviewStarRatingDisplay(
                        rating: avgRating.round().clamp(1, 5),
                        iconSize: 14,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          const SizedBox(height: 10),
          TimelineComposerTrigger(
            key: const ValueKey('comic_timeline_write_button'),
            onTap: () => _openCreateEditor(context),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mgr = _effectiveManager;
    return ListenableBuilder(
      listenable: mgr,
      builder: (context, _) {
        return ReadingTimelineView(
          manager: mgr,
          sourceKey: widget.sourceKey,
          comicId: widget.comicId,
          comicTitleSnapshot: widget.comicTitleSnapshot,
          comicCoverSnapshot: widget.comicCoverSnapshot,
          showComicHeaderOnCards: false,
          tagFilterNotifier: _tagFilterNotifier,
          topSection: _buildHeader(context),
        );
      },
    );
  }
}

/// Comic-scoped timeline displaying all records for `(sourceKey, comicId)`.
///
/// Strictly avoids opening online ComicPage for `sourceKey == 'local'`.
class ComicTimelinePage extends StatelessWidget {
  final String sourceKey;
  final String comicId;
  final String? comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final ComicChapters? chapters;
  final ReadingTimelineManager? manager;
  final void Function(
    String sourceKey,
    String comicId,
    String? title,
    String? cover,
  )?
  onOpenComicDetail;

  const ComicTimelinePage({
    super.key,
    required this.sourceKey,
    required this.comicId,
    this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.chapters,
    this.manager,
    this.onOpenComicDetail,
  });

  void _openComicDetails(BuildContext context) {
    if (sourceKey == 'local') return;
    if (onOpenComicDetail != null) {
      onOpenComicDetail!(
        sourceKey,
        comicId,
        comicTitleSnapshot,
        comicCoverSnapshot,
      );
      return;
    }
    openComicDetailFromTimeline(
      context,
      sourceKey: sourceKey,
      comicId: comicId,
      title: comicTitleSnapshot,
      cover: comicCoverSnapshot,
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = comicTitleSnapshot?.trim().isNotEmpty == true
        ? comicTitleSnapshot!
        : '个人记录'.tl;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (sourceKey != 'local')
            TextButton.icon(
              key: const ValueKey('open_comic_detail_button'),
              onPressed: () => _openComicDetails(context),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text('打开漫画详情'.tl),
            ),
        ],
      ),
      body: ComicTimelineContent(
        sourceKey: sourceKey,
        comicId: comicId,
        comicTitleSnapshot: comicTitleSnapshot,
        comicCoverSnapshot: comicCoverSnapshot,
        chapters: chapters,
        manager: manager,
      ),
    );
  }
}
