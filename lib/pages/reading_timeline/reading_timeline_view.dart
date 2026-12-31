import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_card.dart';
import 'package:venera/pages/reading_timeline/widgets/reply_card.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Shared timeline list with type filtering, keyset pagination, and CRUD wiring.
///
/// Used both in the global Records hub and inside [ComicTimelinePage].
class ReadingTimelineView extends StatefulWidget {
  final ReadingTimelineManager? manager;
  final String? sourceKey;
  final String? comicId;
  final String? comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final bool showComicHeaderOnCards;
  final Widget? topSection;
  final void Function(ReadingEntry entry)? onComicTap;
  final ValueNotifier<ReadingTag?>? tagFilterNotifier;

  const ReadingTimelineView({
    super.key,
    this.manager,
    this.sourceKey,
    this.comicId,
    this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.showComicHeaderOnCards = true,
    this.topSection,
    this.onComicTap,
    this.tagFilterNotifier,
  });

  @override
  State<ReadingTimelineView> createState() => _ReadingTimelineViewState();
}

class _ReadingTimelineViewState extends State<ReadingTimelineView> {
  static const int _pageSize = 20;

  late final ReadingTimelineManager _manager;
  final ScrollController _scrollController = ScrollController();

  List<ReadingTimelineFeedItem> _feedItems = const [];
  TimelineCursor? _nextCursor;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _isSelectionMode = false;
  final Set<String> _selectedEntryIds = <String>{};
  final Map<String, String> _selectedReplyEntryIds = <String, String>{};
  ReadingTag? _selectedTag;

  @override
  void initState() {
    super.initState();
    _manager = widget.manager ?? ReadingTimelineManager.instance;
    _manager.addListener(_onManagerChanged);
    _selectedTag = widget.tagFilterNotifier?.value;
    widget.tagFilterNotifier?.addListener(_onExternalTagFilterChanged);
    _scrollController.addListener(_onScroll);
    _reloadFromStart();
  }

  @override
  void didUpdateWidget(covariant ReadingTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tagFilterNotifier != widget.tagFilterNotifier) {
      oldWidget.tagFilterNotifier?.removeListener(_onExternalTagFilterChanged);
      widget.tagFilterNotifier?.addListener(_onExternalTagFilterChanged);
      final nextTag = widget.tagFilterNotifier?.value;
      if (nextTag?.tagId != _selectedTag?.tagId) {
        _selectedTag = nextTag;
        _reloadFromStart();
        return;
      }
    }
    if (oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.comicId != widget.comicId) {
      _reloadFromStart();
    }
  }

  @override
  void dispose() {
    widget.tagFilterNotifier?.removeListener(_onExternalTagFilterChanged);
    _manager.removeListener(_onManagerChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onExternalTagFilterChanged() {
    if (!mounted) return;
    final nextTag = widget.tagFilterNotifier?.value;
    if (nextTag?.tagId == _selectedTag?.tagId) return;
    setState(() {
      _selectedTag = nextTag;
    });
    _reloadFromStart();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    if (_selectedTag != null && _manager.isInitialized) {
      final latest = _manager.getTag(_selectedTag!.tagId);
      if (latest == null) {
        _selectedTag = null;
        widget.tagFilterNotifier?.value = null;
        _reloadFromStart();
        return;
      }
      _selectedTag = latest;
    }
    _refreshLoadedCount();
  }

  void _selectTagFilter(ReadingTag tag) {
    if (_selectedTag?.tagId == tag.tagId) {
      _clearTagFilter();
      return;
    }
    setState(() {
      _selectedTag = tag;
    });
    widget.tagFilterNotifier?.value = tag;
    _reloadFromStart();
  }

  void _clearTagFilter() {
    if (_selectedTag == null) return;
    setState(() {
      _selectedTag = null;
    });
    widget.tagFilterNotifier?.value = null;
    _reloadFromStart();
  }

  void _onScroll() {
    if (!_hasMore || _isLoadingMore || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  void _pruneInvalidSelections(List<ReadingTimelineFeedItem> items) {
    if (!_isSelectionMode) return;
    final validEntryIds = items
        .whereType<EntryTimelineItem>()
        .map((e) => e.entry.entryId)
        .toSet();
    final validReplyIds = items
        .whereType<ReplyTimelineItem>()
        .map((r) => r.reply.replyId)
        .toSet();
    _selectedEntryIds.removeWhere((id) => !validEntryIds.contains(id));
    _selectedReplyEntryIds.removeWhere((id, _) => !validReplyIds.contains(id));
    if (_selectedEntryIds.isEmpty && _selectedReplyEntryIds.isEmpty) {
      _isSelectionMode = false;
    }
  }

  void _reloadFromStart() {
    if (!_manager.isInitialized) {
      setState(() {
        _feedItems = const [];
        _nextCursor = null;
        _hasMore = false;
        _isSelectionMode = false;
        _selectedEntryIds.clear();
        _selectedReplyEntryIds.clear();
      });
      return;
    }
    final page = _manager.listUnifiedFeed(
      ReadingEntryQuery(
        sourceKey: widget.sourceKey,
        comicId: widget.comicId,
        tagId: _selectedTag?.tagId,
        limit: _pageSize,
      ),
    );
    setState(() {
      _feedItems = page.items;
      _nextCursor = page.nextCursor;
      _hasMore = page.hasMore;
      _pruneInvalidSelections(page.items);
    });
  }

  void _refreshLoadedCount() {
    if (!_manager.isInitialized) return;
    final targetCount = _feedItems.length > _pageSize
        ? _feedItems.length
        : _pageSize;
    final collected = <ReadingTimelineFeedItem>[];
    TimelineCursor? cursor;
    var hasMore = false;

    while (collected.length < targetCount) {
      final remaining = targetCount - collected.length;
      final batchLimit = remaining.clamp(1, 200);
      final page = _manager.listUnifiedFeed(
        ReadingEntryQuery(
          sourceKey: widget.sourceKey,
          comicId: widget.comicId,
          tagId: _selectedTag?.tagId,
          limit: batchLimit,
        ),
        cursor: cursor,
      );
      hasMore = page.hasMore;
      collected.addAll(page.items);
      cursor = page.nextCursor;
      if (!page.hasMore || page.items.isEmpty || cursor == null) {
        break;
      }
    }

    setState(() {
      _feedItems = collected;
      _nextCursor = cursor;
      _hasMore = hasMore;
      _pruneInvalidSelections(collected);
    });
  }

  void _enterSelectionMode(ReadingEntry entry) {
    setState(() {
      _isSelectionMode = true;
      _selectedEntryIds
        ..clear()
        ..add(entry.entryId);
      _selectedReplyEntryIds.clear();
    });
  }

  void _enterSelectionModeForReply(ReplyTimelineItem item) {
    setState(() {
      _isSelectionMode = true;
      _selectedEntryIds.clear();
      _selectedReplyEntryIds
        ..clear()
        ..[item.reply.replyId] = item.entryId;
    });
  }

  void _toggleSelection(String entryId) {
    setState(() {
      if (_selectedEntryIds.contains(entryId)) {
        _selectedEntryIds.remove(entryId);
      } else {
        _selectedEntryIds.add(entryId);
      }
      if (_selectedEntryIds.isEmpty && _selectedReplyEntryIds.isEmpty) {
        _isSelectionMode = false;
      }
    });
  }

  void _toggleReplySelection(ReplyTimelineItem item) {
    setState(() {
      final replyId = item.reply.replyId;
      if (_selectedReplyEntryIds.containsKey(replyId)) {
        _selectedReplyEntryIds.remove(replyId);
      } else {
        _selectedReplyEntryIds[replyId] = item.entryId;
      }
      if (_selectedEntryIds.isEmpty && _selectedReplyEntryIds.isEmpty) {
        _isSelectionMode = false;
      }
    });
  }

  void _exitSelectionMode() {
    if (!_isSelectionMode &&
        _selectedEntryIds.isEmpty &&
        _selectedReplyEntryIds.isEmpty) {
      return;
    }
    setState(() {
      _isSelectionMode = false;
      _selectedEntryIds.clear();
      _selectedReplyEntryIds.clear();
    });
  }

  void _toggleSelectAll() {
    setState(() {
      final loadedEntryIds = _feedItems
          .whereType<EntryTimelineItem>()
          .map((e) => e.entry.entryId)
          .toSet();
      final loadedReplyMap = <String, String>{
        for (final r in _feedItems.whereType<ReplyTimelineItem>())
          r.reply.replyId: r.entryId,
      };
      final hasAnyLoaded =
          loadedEntryIds.isNotEmpty || loadedReplyMap.isNotEmpty;
      final allSelected =
          hasAnyLoaded &&
          _selectedEntryIds.containsAll(loadedEntryIds) &&
          loadedReplyMap.keys.every(_selectedReplyEntryIds.containsKey);
      if (allSelected) {
        _selectedEntryIds.clear();
        _selectedReplyEntryIds.clear();
      } else {
        _selectedEntryIds
          ..clear()
          ..addAll(loadedEntryIds);
        _selectedReplyEntryIds
          ..clear()
          ..addAll(loadedReplyMap);
      }
    });
  }

  Future<void> _deleteSelectedItems() async {
    final entryTargets = _feedItems
        .whereType<EntryTimelineItem>()
        .map((e) => e.entry)
        .where((e) => _selectedEntryIds.contains(e.entryId))
        .toList(growable: false);
    final replyTargets = _feedItems
        .whereType<ReplyTimelineItem>()
        .where((r) => _selectedReplyEntryIds.containsKey(r.reply.replyId))
        .map((r) => (replyId: r.reply.replyId, entryId: r.entryId))
        .toList(growable: false);
    if (entryTargets.isEmpty && replyTargets.isEmpty) return;

    final result = await confirmAndDeleteMixedTimelineItems(
      context,
      manager: _manager,
      entries: entryTargets,
      replies: replyTargets,
    );
    if (!mounted || result.cancelled) return;
    if (!result.hadFailures) {
      _exitSelectionMode();
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore || _feedItems.isEmpty || _nextCursor == null) {
      return;
    }
    setState(() => _isLoadingMore = true);
    try {
      final page = _manager.listUnifiedFeed(
        ReadingEntryQuery(
          sourceKey: widget.sourceKey,
          comicId: widget.comicId,
          tagId: _selectedTag?.tagId,
          limit: _pageSize,
        ),
        cursor: _nextCursor,
      );
      if (!mounted) return;
      setState(() {
        _feedItems = [..._feedItems, ...page.items];
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingMore = false);
      }
    }
  }

  void _handleComicTapFromContext(ComicChapterContext ctx) {
    final sourceKey = ctx.sourceKey;
    final comicId = ctx.comicId;
    if (sourceKey == null || comicId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicTimelinePage(
          sourceKey: sourceKey,
          comicId: comicId,
          comicTitleSnapshot: ctx.comicTitleSnapshot,
          comicCoverSnapshot: ctx.comicCoverSnapshot,
          manager: _manager,
        ),
      ),
    );
  }

  void _handleComicTap(ReadingEntry entry) {
    if (widget.onComicTap != null) {
      widget.onComicTap!(entry);
      return;
    }
    _handleComicTapFromContext(entry.comicContext);
  }

  Future<void> _openDetail(String entryId, {String? focusReplyId}) async {
    final tappedTag = await Navigator.of(context).push<ReadingTag>(
      MaterialPageRoute(
        builder: (_) => ReadingEntryDetailPage(
          entryId: entryId,
          focusReplyId: focusReplyId,
          manager: _manager,
          onComicTap: widget.showComicHeaderOnCards ? _handleComicTap : null,
        ),
      ),
    );
    if (tappedTag != null && mounted) {
      _selectTagFilter(tappedTag);
    }
  }

  Future<void> _openEditorForExisting(ReadingEntry entry) async {
    await ReadingEntryEditorPage.show(
      context,
      manager: _manager,
      existingEntry: entry,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_manager.isInitialized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _manager.initError != null
                ? '阅读记录数据库初始化失败：${_manager.initError}'
                : '阅读记录系统尚未初始化'.tl,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final headerItemsCount = widget.topSection != null ? 1 : 0;
    final hasEmptyState = _feedItems.isEmpty;
    final footerCount = hasEmptyState ? 1 : (_hasMore ? 1 : 0);
    final loadedEntries = _feedItems.whereType<EntryTimelineItem>().toList(
      growable: false,
    );
    final loadedReplies = _feedItems.whereType<ReplyTimelineItem>().toList(
      growable: false,
    );
    final totalSelectedCount =
        _selectedEntryIds.length + _selectedReplyEntryIds.length;
    final allLoadedSelected =
        (loadedEntries.isNotEmpty || loadedReplies.isNotEmpty) &&
        loadedEntries.every((e) => _selectedEntryIds.contains(e.entry.entryId)) &&
        loadedReplies.every(
          (r) => _selectedReplyEntryIds.containsKey(r.reply.replyId),
        );
    final scheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode) {
          _exitSelectionMode();
        }
      },
      child: Column(
        children: [
          if (_isSelectionMode)
            Container(
              key: const ValueKey('timeline_selection_bar'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('exit_selection_button'),
                    tooltip: '退出多选'.tl,
                    visualDensity: VisualDensity.compact,
                    onPressed: _exitSelectionMode,
                    icon: const Icon(Icons.close, size: 20),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '已选 $totalSelectedCount 项',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('select_all_entries_button'),
                    onPressed: (loadedEntries.isEmpty && loadedReplies.isEmpty)
                        ? null
                        : _toggleSelectAll,
                    child: Text(allLoadedSelected ? '取消全选'.tl : '全选'.tl),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    key: const ValueKey('batch_delete_button'),
                    onPressed: totalSelectedCount == 0
                        ? null
                        : _deleteSelectedItems,
                    style: FilledButton.styleFrom(
                      foregroundColor: scheme.error,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text('删除'.tl),
                  ),
                ],
              ),
            ),
          if (_selectedTag != null)
            Container(
              key: const ValueKey('timeline_tag_filter_bar'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.label_outline,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '标签筛选：${_selectedTag!.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('clear_tag_filter_button'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _clearTagFilter,
                    icon: const Icon(Icons.close, size: 15),
                    label: Text('清除'.tl),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                _reloadFromStart();
              },
              child: ListView.builder(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 24),
                itemCount:
                    headerItemsCount +
                    (hasEmptyState ? 0 : _feedItems.length) +
                    footerCount,
                itemBuilder: (context, index) {
                  var cursor = 0;
                  if (widget.topSection != null) {
                    if (index == cursor) return widget.topSection!;
                    cursor++;
                  }

                  if (hasEmptyState) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 48,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.rate_review_outlined,
                            size: 44,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '还没有任何阅读记录'.tl,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    );
                  }

                  final feedIndex = index - cursor;
                  if (feedIndex < _feedItems.length) {
                    final item = _feedItems[feedIndex];
                    switch (item) {
                      case EntryTimelineItem(:final entry):
                        return ReadingEntryCard(
                          entry: entry,
                          manager: _manager,
                          showComicHeader: widget.showComicHeaderOnCards,
                          isSelectionMode: _isSelectionMode,
                          isSelected: _selectedEntryIds.contains(entry.entryId),
                          onTap: _isSelectionMode
                              ? () => _toggleSelection(entry.entryId)
                              : () => _openDetail(entry.entryId),
                          onLongPress: () => _enterSelectionMode(entry),
                          onEdit: () => _openEditorForExisting(entry),
                          onDelete: () => confirmAndDeleteReadingEntry(
                            context,
                            manager: _manager,
                            entry: entry,
                          ),
                          onComicTap: entry.comicContext.hasPairedComicReference
                              ? () => _handleComicTap(entry)
                              : null,
                          onTagTap: _selectTagFilter,
                        );
                      case ReplyTimelineItem(:final reply, :final entryId):
                        return ReadingReplyCard(
                          item: item,
                          showComicHeader: widget.showComicHeaderOnCards,
                          isSelectionMode: _isSelectionMode,
                          isSelected: _selectedReplyEntryIds.containsKey(
                            reply.replyId,
                          ),
                          onTap: _isSelectionMode
                              ? () => _toggleReplySelection(item)
                              : () => _openDetail(
                                  entryId,
                                  focusReplyId: reply.replyId,
                                ),
                          onLongPress: () => _enterSelectionModeForReply(item),
                          onEdit: _isSelectionMode
                              ? null
                              : () => showEditReadingReplyDialog(
                                  context,
                                  reply: reply,
                                  manager: _manager,
                                ),
                          onDelete: _isSelectionMode
                              ? null
                              : () => confirmAndDeleteReadingReply(
                                  context,
                                  manager: _manager,
                                  entryId: entryId,
                                  reply: reply,
                                ),
                          onComicTap:
                              (!_isSelectionMode &&
                                  item.comicContext.hasPairedComicReference)
                              ? () => _handleComicTapFromContext(
                                  item.comicContext,
                                )
                              : null,
                        );
                    }
                  }

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: _isLoadingMore
                          ? const CircularProgressIndicator(strokeWidth: 2)
                          : OutlinedButton(
                              key: const ValueKey('load_more_entries_button'),
                              onPressed: _loadMore,
                              child: Text('加载更多'.tl),
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
