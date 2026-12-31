import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_progress_resolver.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Lightweight recent-records preview card placed in ComicPage body.
///
/// Displays an X-style composer trigger, a brief summary, and opens the unified
/// comments/records container on tap.
class ComicTimelinePreviewCard extends StatelessWidget {
  const ComicTimelinePreviewCard({
    super.key,
    required this.sourceKey,
    required this.comicId,
    required this.onTap,
    this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.chapters,
    this.manager,
  });

  final String sourceKey;
  final String comicId;
  final VoidCallback onTap;
  final String? comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final ComicChapters? chapters;
  final ReadingTimelineManager? manager;

  @override
  Widget build(BuildContext context) {
    final effectiveManager = manager ?? ReadingTimelineManager.instance;
    if (!effectiveManager.isInitialized) {
      return const SizedBox.shrink();
    }

    return ListenableBuilder(
      listenable: effectiveManager,
      builder: (context, _) {
        final summary = effectiveManager.getComicSummary(sourceKey, comicId);
        final latest = effectiveManager.listUnifiedFeed(
          ReadingEntryQuery(
            sourceKey: sourceKey,
            comicId: comicId,
            limit: 3,
          ),
        );
        final avgRating = summary.averageRating;
        final scheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              key: const ValueKey('comic_timeline_preview_card'),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.rate_review_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '我的记录'.tl,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (latest.totalCount > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            '(${latest.totalCount})',
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (avgRating != null) ...[
                          const SizedBox(width: 10),
                          Icon(
                            Icons.star_rounded,
                            size: 16,
                            color: Colors.amber.shade700,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            avgRating.toStringAsFixed(1),
                            style: textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const Spacer(),
                        TextButton.icon(
                          key: const ValueKey('comic_preview_compose_button'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                          ),
                          onPressed: () => ReadingEntryEditorPage.show(
                            context,
                            manager: effectiveManager,
                            initialComicContext:
                                ReadingProgressResolver.buildOutsideReaderContext(
                                  sourceKey: sourceKey,
                                  comicId: comicId,
                                  comicTitleSnapshot: comicTitleSnapshot,
                                  comicCoverSnapshot: comicCoverSnapshot,
                                  chapters: chapters,
                                ),
                          ),
                          icon: const Icon(Icons.edit_note, size: 18),
                          label: Text('撰写'.tl),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (latest.items.isEmpty)
                      Text(
                        '暂无记录'.tl,
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      for (final item in latest.items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: switch (item) {
                            EntryTimelineItem(:final entry) => Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (entry.rating != null) ...[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: ReviewStarRatingDisplay(
                                      rating: entry.rating!,
                                      iconSize: 12,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Expanded(
                                  child: Text(
                                    entry.content.trim().isNotEmpty
                                        ? entry.content.trim()
                                        : (entry.attachments.isNotEmpty
                                              ? '[${entry.attachments.length} 张图片]'
                                              : ''),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatTimelineTimestamp(entry.createdAt),
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            ReplyTimelineItem(:final reply) => Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    reply.content.trim(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatTimelineTimestamp(reply.createdAt),
                                  style: textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          },
                        ),
                  ],
                ),
              ),
            ),
            const Divider(),
          ],
        );
      },
    );
  }
}

/// Unified comments container integrating local personal records and the
/// comic source's online comments without altering upstream comment networking.
class ComicUnifiedCommentsPage extends StatefulWidget {
  const ComicUnifiedCommentsPage({
    super.key,
    required this.data,
    required this.source,
    this.initialTab = 'source',
    this.manager,
    this.sourceCommentsBuilder,
  });

  final ComicDetails data;
  final ComicSource? source;
  final String initialTab;
  final ReadingTimelineManager? manager;
  final WidgetBuilder? sourceCommentsBuilder;

  @override
  State<ComicUnifiedCommentsPage> createState() =>
      _ComicUnifiedCommentsPageState();
}

class _ComicUnifiedCommentsPageState extends State<ComicUnifiedCommentsPage> {
  final GlobalKey<NavigatorState> _localNavKey = GlobalKey<NavigatorState>();

  bool get _supportsSourceComments =>
      widget.source?.commentsLoader != null ||
      widget.sourceCommentsBuilder != null;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final localNav = _localNavKey.currentState;
        if (localNav != null && localNav.canPop()) {
          localNav.pop();
        } else {
          final outerNav = Navigator.of(context);
          if (outerNav.canPop()) {
            outerNav.pop();
          }
        }
      },
      child: Navigator(
        key: _localNavKey,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => _UnifiedCommentsRootBody(
            data: widget.data,
            source: widget.source,
            initialTab: widget.initialTab,
            supportsSourceComments: _supportsSourceComments,
            manager: widget.manager,
            sourceCommentsBuilder: widget.sourceCommentsBuilder,
            onCloseSideBar: () {
              final outerNav = Navigator.of(context);
              if (outerNav.canPop()) {
                outerNav.pop();
              }
            },
          ),
        ),
      ),
    );
  }
}

class _UnifiedCommentsRootBody extends StatefulWidget {
  const _UnifiedCommentsRootBody({
    required this.data,
    required this.source,
    required this.initialTab,
    required this.supportsSourceComments,
    required this.onCloseSideBar,
    this.manager,
    this.sourceCommentsBuilder,
  });

  final ComicDetails data;
  final ComicSource? source;
  final String initialTab;
  final bool supportsSourceComments;
  final VoidCallback onCloseSideBar;
  final ReadingTimelineManager? manager;
  final WidgetBuilder? sourceCommentsBuilder;

  @override
  State<_UnifiedCommentsRootBody> createState() =>
      _UnifiedCommentsRootBodyState();
}

class _UnifiedCommentsRootBodyState extends State<_UnifiedCommentsRootBody> {
  late String _activeTab;

  @override
  void initState() {
    super.initState();
    if (!widget.supportsSourceComments) {
      _activeTab = 'mine';
    } else {
      _activeTab = widget.initialTab == 'mine' ? 'mine' : 'source';
    }
  }

  @override
  Widget build(BuildContext context) {
    final mineView = ComicTimelineContent(
      sourceKey: widget.data.sourceKey,
      comicId: widget.data.comicId,
      comicTitleSnapshot: widget.data.title,
      comicCoverSnapshot: widget.data.cover,
      chapters: widget.data.chapters,
      manager: widget.manager,
      showComicMetaHeader: false,
    );

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: Appbar(
        title: Text(widget.supportsSourceComments ? '记录与评论'.tl : '我的记录'.tl),
        style: AppbarStyle.shadow,
        leading: BackButton(
          key: const ValueKey('unified_comments_back_button'),
          onPressed: widget.onCloseSideBar,
        ),
      ),
      body: widget.supportsSourceComments
          ? Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      key: ValueKey('unified_comments_segmented'),
                      segments: [
                        ButtonSegment<String>(
                          value: 'mine',
                          label: Text(
                            '我的记录'.tl,
                            maxLines: 1,
                            softWrap: false,
                          ),
                          icon: Icon(Icons.edit_note, size: 18),
                        ),
                        ButtonSegment<String>(
                          value: 'source',
                          label: Text(
                            '源评论'.tl,
                            maxLines: 1,
                            softWrap: false,
                          ),
                          icon: Icon(Icons.comment_outlined, size: 18),
                        ),
                      ],
                      selected: {_activeTab},
                      onSelectionChanged: (selection) {
                        if (selection.isEmpty ||
                            selection.first == _activeTab) {
                          return;
                        }
                        setState(() {
                          _activeTab = selection.first;
                        });
                      },
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: IndexedStack(
                    index: _activeTab == 'mine' ? 0 : 1,
                    children: [
                      mineView,
                      widget.sourceCommentsBuilder != null
                          ? widget.sourceCommentsBuilder!(context)
                          : CommentsPage(
                              data: widget.data,
                              source: widget.source!,
                              showAppBar: false,
                            ),
                    ],
                  ),
                ),
              ],
            )
          : mineView,
    );
  }
}
