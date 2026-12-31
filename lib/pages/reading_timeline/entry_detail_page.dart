import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/widgets/attachment_gallery.dart';
import 'package:venera/pages/reading_timeline/widgets/conversation_thread.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_meta_badges.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_tags_wrap.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Detail page displaying full [ReadingEntry] contents, attachments, and multi-level reply tree.
class ReadingEntryDetailPage extends StatefulWidget {
  final String entryId;
  final String? focusReplyId;
  final ReadingTimelineManager? manager;
  final void Function(ReadingEntry entry)? onComicTap;
  final void Function(ReadingEntry entry)? onJumpToReader;
  final void Function(ReadingTag tag)? onTagTap;

  const ReadingEntryDetailPage({
    super.key,
    required this.entryId,
    this.focusReplyId,
    this.manager,
    this.onComicTap,
    this.onJumpToReader,
    this.onTagTap,
  });

  @override
  State<ReadingEntryDetailPage> createState() => _ReadingEntryDetailPageState();
}

class _ReadingEntryDetailPageState extends State<ReadingEntryDetailPage> {
  late final ReadingTimelineManager _manager;
  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  ReadingEntry? _entry;
  ReadingReply? _focusedHeroReply;
  List<ThreadRenderItem> _backtrackAncestors = const [];
  List<ThreadRenderItem> _focusSubReplies = const [];
  List<ThreadRenderItem> _entryTreeItems = const [];
  String? _activeFocusReplyId;
  bool _initialFocusApplied = false;
  ReadingReply? _replyingTo;
  bool _submittingReply = false;
  String? _replyError;

  @override
  void initState() {
    super.initState();
    _manager = widget.manager ?? ReadingTimelineManager.instance;
    _activeFocusReplyId = widget.focusReplyId;
    _manager.addListener(_onManagerChanged);
    _reloadData();
  }

  @override
  void didUpdateWidget(covariant ReadingEntryDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entryId != widget.entryId ||
        oldWidget.focusReplyId != widget.focusReplyId) {
      _activeFocusReplyId = widget.focusReplyId;
      _initialFocusApplied = false;
      _replyingTo = null;
      _reloadData();
      _scheduleScrollResetToTop();
    }
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    _replyController.dispose();
    _replyFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    setState(_reloadData);
  }

  void _scheduleScrollResetToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(0);
    });
  }

  void _switchToEntryView() {
    if (_activeFocusReplyId == null) return;
    setState(() {
      _activeFocusReplyId = null;
      _replyingTo = null;
      _initialFocusApplied = false;
      _reloadData();
    });
    _scheduleScrollResetToTop();
  }

  void _switchToReplyFocus(String replyId) {
    if (_activeFocusReplyId == replyId) return;
    final tree = _manager.getReplyTree(widget.entryId);
    ReadingReply? target;
    void findTarget(List<ReadingReplyNode> nodes) {
      for (final n in nodes) {
        if (n.reply.replyId == replyId) {
          target = n.reply;
          return;
        }
        if (n.children.isNotEmpty) {
          findTarget(n.children);
        }
      }
    }

    findTarget(tree);
    if (target == null || target!.isDeleted) return;

    setState(() {
      _activeFocusReplyId = replyId;
      _initialFocusApplied = false;
      _replyingTo = target;
      _reloadData();
    });
    _scheduleScrollResetToTop();
  }

  void _reloadData() {
    _entry = _manager.getEntry(widget.entryId);
    if (_entry == null) {
      _focusedHeroReply = null;
      _backtrackAncestors = const [];
      _focusSubReplies = const [];
      _entryTreeItems = const [];
      _activeFocusReplyId = null;
      _replyingTo = null;
      return;
    }

    final tree = _manager.getReplyTree(widget.entryId);
    final nodeById = <String, ReadingReplyNode>{};
    void indexTree(List<ReadingReplyNode> nodes) {
      for (final node in nodes) {
        nodeById[node.reply.replyId] = node;
        if (node.children.isNotEmpty) {
          indexTree(node.children);
        }
      }
    }

    indexTree(tree);

    if (_activeFocusReplyId != null) {
      final focusNode = nodeById[_activeFocusReplyId!];
      if (focusNode == null || focusNode.reply.isDeleted) {
        if (_replyingTo?.replyId == _activeFocusReplyId) {
          _replyingTo = null;
        }
        _activeFocusReplyId = null;
      } else if (!_initialFocusApplied) {
        _replyingTo = focusNode.reply;
        _initialFocusApplied = true;
      }
    }

    if (_replyingTo != null) {
      final latestTarget = nodeById[_replyingTo!.replyId];
      if (latestTarget == null || latestTarget.reply.isDeleted) {
        _replyingTo = null;
      } else {
        _replyingTo = latestTarget.reply;
      }
    }

    final focusId = _activeFocusReplyId;
    if (focusId != null) {
      final path = _manager.getReplyThreadPath(focusId);
      final focusNode = nodeById[focusId];
      if (path != null &&
          path.entryId == widget.entryId &&
          focusNode != null &&
          !focusNode.reply.isDeleted) {
        _buildFocusedSections(
          nodeById: nodeById,
          path: path,
          focusNode: focusNode,
        );
        return;
      }
      _activeFocusReplyId = null;
    }

    _focusedHeroReply = null;
    _backtrackAncestors = const [];
    _focusSubReplies = const [];
    _entryTreeItems = _buildFullEntryTreeItems(tree, nodeById);
  }

  String? _parentSummaryFor(
    ReadingReplyNode node,
    Map<String, ReadingReplyNode> nodeById,
  ) {
    final parentId = node.reply.parentReplyId;
    if (parentId == null) return null;
    final parent = nodeById[parentId]?.reply;
    if (parent == null) return null;
    if (parent.isDeleted) return '已删除的回复'.tl;
    final text = parent.content.trim();
    return text.isEmpty ? null : text;
  }

  List<ThreadRenderItem> _buildFullEntryTreeItems(
    List<ReadingReplyNode> tree,
    Map<String, ReadingReplyNode> nodeById,
  ) {
    if (tree.isEmpty) return const [];
    final flat = <ReadingReplyNode>[];
    void walk(List<ReadingReplyNode> nodes) {
      for (final node in nodes) {
        flat.add(node);
        if (node.children.isNotEmpty) {
          walk(node.children);
        }
      }
    }

    walk(tree);
    return [
      for (var i = 0; i < flat.length; i++)
        ThreadRenderItem(
          node: flat[i],
          displayDepth: flat[i].depth,
          connectTop: true,
          connectBottom: i < flat.length - 1,
          parentSummary: _parentSummaryFor(flat[i], nodeById),
        ),
    ];
  }

  void _buildFocusedSections({
    required Map<String, ReadingReplyNode> nodeById,
    required ReplyThreadPath path,
    required ReadingReplyNode focusNode,
  }) {
    final renderedIds = <String>{focusNode.reply.replyId};

    // 1. Top hero reply F.
    _focusedHeroReply = focusNode.reply;

    // 2. Middle backtrack chain: direct parent -> earlier ancestors (newest to oldest).
    final reversedAncestors = path.ancestorChain.reversed.toList(
      growable: false,
    );
    final ancestorNodes = <ReadingReplyNode>[];
    for (final ancestor in reversedAncestors) {
      final node = nodeById[ancestor.replyId];
      if (node != null && renderedIds.add(ancestor.replyId)) {
        ancestorNodes.add(node);
      }
    }
    _backtrackAncestors = [
      for (var i = 0; i < ancestorNodes.length; i++)
        ThreadRenderItem(
          node: ancestorNodes[i],
          displayDepth: 0,
          connectTop: true,
          connectBottom: true,
          parentSummary: _parentSummaryFor(ancestorNodes[i], nodeById),
        ),
    ];

    // 3. Bottom sub-replies under F (direct children ordered createdAt DESC).
    final sortedDirect = [...focusNode.children]
      ..sort((a, b) => b.reply.createdAt.compareTo(a.reply.createdAt));
    final subList = <({ReadingReplyNode node, int relativeDepth})>[];
    void walkSub(List<ReadingReplyNode> nodes) {
      for (final child in nodes) {
        if (renderedIds.add(child.reply.replyId)) {
          final relDepth = (child.depth - focusNode.depth - 1).clamp(0, 99);
          subList.add((node: child, relativeDepth: relDepth));
        }
        if (child.children.isNotEmpty) {
          walkSub(child.children);
        }
      }
    }

    walkSub(sortedDirect);
    _focusSubReplies = [
      for (var i = 0; i < subList.length; i++)
        ThreadRenderItem(
          node: subList[i].node,
          displayDepth: subList[i].relativeDepth,
          connectTop: i > 0,
          connectBottom: i < subList.length - 1,
          parentSummary: _parentSummaryFor(subList[i].node, nodeById),
        ),
    ];
    _entryTreeItems = const [];
  }

  Future<void> _submitReply() async {
    if (_submittingReply) return;
    final text = _replyController.text;
    if (text.trim().isEmpty) {
      setState(() => _replyError = '回复内容不能为空'.tl);
      return;
    }

    setState(() {
      _submittingReply = true;
      _replyError = null;
    });
    try {
      await _manager.createReply(
        entryId: widget.entryId,
        parentReplyId: _replyingTo?.replyId,
        content: text,
      );
      if (!mounted) return;
      setState(() {
        _replyController.clear();
        _replyingTo = null;
        _submittingReply = false;
        _replyError = null;
        _reloadData();
      });
    } on ReadingTimelineException catch (e) {
      if (!mounted) return;
      setState(() {
        _submittingReply = false;
        _replyError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submittingReply = false;
        _replyError = '回复失败：$e';
      });
    }
  }

  Future<void> _editReply(ReadingReply reply) async {
    final updated = await showEditReadingReplyDialog(
      context,
      reply: reply,
      manager: _manager,
    );
    if (updated && mounted) {
      setState(_reloadData);
    }
  }

  Future<void> _deleteReply(ReadingReply reply) async {
    final deleted = await confirmAndDeleteReadingReply(
      context,
      manager: _manager,
      entryId: widget.entryId,
      reply: reply,
    );
    if (!deleted || !mounted) return;
    if (_replyingTo?.replyId == reply.replyId) {
      _replyingTo = null;
    }
    setState(_reloadData);
  }

  Future<void> _openEditor(ReadingEntry entry) async {
    await ReadingEntryEditorPage.show(
      context,
      manager: _manager,
      existingEntry: entry,
    );
    if (mounted) {
      setState(_reloadData);
    }
  }

  Future<void> _deleteCurrentEntry(ReadingEntry entry) async {
    final deleted = await confirmAndDeleteReadingEntry(
      context,
      manager: _manager,
      entry: entry,
    );
    if (deleted && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    if (entry == null) {
      return Scaffold(
        appBar: AppBar(title: Text('记录详情'.tl)),
        body: Center(child: Text('该记录不存在或已被删除'.tl)),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final heroReply = _focusedHeroReply;
    final hasPaired = entry.comicContext.hasPairedComicReference;
    final rawTitle = entry.comicTitleSnapshot?.trim();
    final rawId = entry.comicId?.trim();
    final appBarComicTitle = hasPaired
        ? ((rawTitle != null && rawTitle.isNotEmpty)
              ? rawTitle
              : (rawId != null && rawId.isNotEmpty ? rawId : null))
        : null;

    return Scaffold(
      appBar: AppBar(
        title: appBarComicTitle != null
            ? InkWell(
                key: const ValueKey('detail_comic_link'),
                borderRadius: BorderRadius.circular(8),
                onTap: widget.onComicTap != null
                    ? () => widget.onComicTap!(entry)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          appBarComicTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.onComicTap != null)
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                    ],
                  ),
                ),
              )
            : Text('记录详情'.tl),
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (heroReply != null) ...[
                    // 1. Top: Hero focused reply F.
                    ConversationHeroReplyCard(
                      reply: heroReply,
                      onReply: () {
                        setState(() => _replyingTo = heroReply);
                        _replyFocusNode.requestFocus();
                      },
                      onEdit: () => _editReply(heroReply),
                      onDelete: () => _deleteReply(heroReply),
                    ),
                    // 2. Middle: Reverse-chronological backtrack chain (parent -> ancestors -> root entry).
                    Padding(
                      padding: const EdgeInsets.only(left: 7),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: 2,
                          height: 12,
                          child: ColoredBox(
                            color: scheme.outlineVariant.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    ),
                    for (final item in _backtrackAncestors)
                      ConversationReplyTile(
                        item: item,
                        onTap: item.node.reply.isDeleted
                            ? null
                            : () =>
                                  _switchToReplyFocus(item.node.reply.replyId),
                        onReply: () {
                          setState(() => _replyingTo = item.node.reply);
                          _replyFocusNode.requestFocus();
                        },
                        onEdit: () => _editReply(item.node.reply),
                        onDelete: () => _deleteReply(item.node.reply),
                      ),
                    _buildEntryContentCard(
                      context,
                      entry,
                      isBacktrackContext: true,
                    ),
                    // 3. Bottom: Follow-up sub-replies of F (newest first), only when present.
                    if (_focusSubReplies.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const Divider(),
                      const SizedBox(height: 8),
                      Text(
                        '后续回复 (${_focusSubReplies.length})',
                        key: const ValueKey('focus_subreplies_header'),
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final item in _focusSubReplies)
                        ConversationReplyTile(
                          item: item,
                          onTap: item.node.reply.isDeleted
                              ? null
                              : () => _switchToReplyFocus(
                                  item.node.reply.replyId,
                                ),
                          onReply: () {
                            setState(() => _replyingTo = item.node.reply);
                            _replyFocusNode.requestFocus();
                          },
                          onEdit: () => _editReply(item.node.reply),
                          onDelete: () => _deleteReply(item.node.reply),
                        ),
                    ],
                  ] else ...[
                    // Entry A: Root entry on top + full reply tree.
                    _buildEntryContentCard(
                      context,
                      entry,
                      isBacktrackContext: false,
                    ),
                    const SizedBox(height: 20),
                    const Divider(),
                    const SizedBox(height: 10),
                    Text(
                      '回复 (${entry.replyCount})',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (_entryTreeItems.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text(
                            '还没有回复，来写第一条追评吧'.tl,
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.only(left: 7),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            width: 2,
                            height: 12,
                            child: ColoredBox(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                      ),
                      for (final item in _entryTreeItems)
                        ConversationReplyTile(
                          item: item,
                          onTap: item.node.reply.isDeleted
                              ? null
                              : () => _switchToReplyFocus(
                                  item.node.reply.replyId,
                                ),
                          onReply: () {
                            setState(() => _replyingTo = item.node.reply);
                            _replyFocusNode.requestFocus();
                          },
                          onEdit: () => _editReply(item.node.reply),
                          onDelete: () => _deleteReply(item.node.reply),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ),
          _buildReplyComposer(context),
        ],
      ),
    );
  }

  Widget _buildEntryContentCard(
    BuildContext context,
    ReadingEntry entry, {
    required bool isBacktrackContext,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final mediaItems = entry.attachments
        .map((a) => TimelineMediaItem.fromAttachment(a, _manager))
        .toList(growable: false);
    final hasProgress = buildChapterPageDisplayLabel(entry.comicContext) != null;
    final hasContent = entry.content.trim().isNotEmpty;
    final hasMedia = mediaItems.isNotEmpty;
    final hasTags = entry.tags.isNotEmpty;

    final body = GestureDetector(
      key: const ValueKey('detail_entry_body'),
      behavior: HitTestBehavior.translucent,
      onLongPress: () => showReadingEntryActionMenu(
        context,
        onEdit: () => _openEditor(entry),
        onDelete: () => _deleteCurrentEntry(entry),
      ),
      onSecondaryTapUp: (details) => showReadingEntryActionMenu(
        context,
        globalPosition: details.globalPosition,
        onEdit: () => _openEditor(entry),
        onDelete: () => _deleteCurrentEntry(entry),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasContent)
            isBacktrackContext
                ? Text(
                    entry.content,
                    style: textTheme.bodyLarge?.copyWith(height: 1.5),
                  )
                : SelectableText(
                    entry.content,
                    style: textTheme.bodyLarge?.copyWith(height: 1.5),
                  ),
          if (hasMedia) ...[
            if (hasContent) const SizedBox(height: 14),
            TimelineAttachmentPreview(
              items: mediaItems,
              onImageTap: (index) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TimelinePhotoViewerPage(
                      items: mediaItems,
                      initialIndex: index,
                    ),
                  ),
                );
              },
            ),
          ],
          if (hasTags) ...[
            if (hasContent || hasMedia) const SizedBox(height: 12),
            ReadingEntryTagsWrap(
              tags: entry.tags,
              onTagTap: (tag) {
                widget.onTagTap?.call(tag);
                Navigator.of(context).pop(tag);
              },
            ),
          ],
          if (hasProgress || entry.rating != null) ...[
            if (hasContent || hasMedia || hasTags) const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (hasProgress)
                  ReadingEntryProgressBadge(
                    key: const ValueKey('detail_jump_reader_button'),
                    entry: entry,
                    onTap: widget.onJumpToReader != null
                        ? () => widget.onJumpToReader!(entry)
                        : () => openTimelineEntryInReader(context, entry),
                  ),
                if (entry.rating != null)
                  ReviewStarRatingDisplay(
                    rating: entry.rating!,
                    iconSize: 16,
                    showNumericLabel: false,
                  ),
              ],
            ),
          ],
          if (hasContent ||
              hasMedia ||
              hasTags ||
              hasProgress ||
              entry.rating != null)
            const SizedBox(height: 12),
          ReadingEntryMetaBadges(entry: entry),
        ],
      ),
    );

    if (!isBacktrackContext) return body;

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: const ValueKey('backtrack_root_entry_card'),
          borderRadius: BorderRadius.circular(14),
          onTap: _switchToEntryView,
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            padding: const EdgeInsets.all(14),
            child: body,
          ),
        ),
      ),
    );
  }

  Widget _buildReplyComposer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_replyingTo != null)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '回复：${_replyingTo!.content}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                    InkWell(
                      onTap: () => setState(() => _replyingTo = null),
                      child: const Icon(Icons.close, size: 16),
                    ),
                  ],
                ),
              ),
            if (_replyError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  _replyError!,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.error,
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('reply_input_field'),
                    controller: _replyController,
                    focusNode: _replyFocusNode,
                    minLines: 1,
                    maxLines: 4,
                    enabled: !_submittingReply,
                    onChanged: (_) {
                      if (_replyError != null) {
                        setState(() => _replyError = null);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: _replyingTo == null ? '写一条回复…'.tl : '回复该条评论…'.tl,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const ValueKey('send_reply_button'),
                  onPressed: _submittingReply ? null : _submitReply,
                  child: _submittingReply
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text('发送'.tl),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
