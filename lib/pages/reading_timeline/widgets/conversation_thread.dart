import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Render model for a single node inside the R2 continuous conversation thread.
class ThreadRenderItem {
  final ReadingReplyNode node;
  final int displayDepth;
  final bool connectTop;
  final bool connectBottom;
  final bool isFocus;
  final String? parentSummary;
  final bool isOtherBranchStart;

  const ThreadRenderItem({
    required this.node,
    required this.displayDepth,
    required this.connectTop,
    required this.connectBottom,
    this.isFocus = false,
    this.parentSummary,
    this.isOtherBranchStart = false,
  });
}

/// X-style vertical thread node for a single [ReadingReply] (or soft-deleted
/// placeholder) in [ReadingEntryDetailPage].
///
/// Caps visual indentation at 3 levels (`48px`) and shows a compact parent
/// summary hint for deeper replies so 320px–360px sidebars never overflow.
class ConversationReplyTile extends StatelessWidget {
  final ThreadRenderItem item;
  final VoidCallback? onTap;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const ConversationReplyTile({
    super.key,
    required this.item,
    this.onTap,
    this.onReply,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final reply = item.node.reply;
    final cappedDepth = item.displayDepth.clamp(0, 3);
    final leftIndent = cappedDepth * 16.0;
    final lineColor = scheme.outlineVariant.withValues(alpha: 0.7);
    final dotColor = item.isFocus
        ? scheme.primary
        : (reply.isDeleted
              ? scheme.outlineVariant
              : scheme.primary.withValues(alpha: 0.65));

    return Padding(
      key: ValueKey('reply_node_${reply.replyId}'),
      padding: EdgeInsets.only(left: leftIndent, top: 4, bottom: 4),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 16,
              child: Column(
                children: [
                  SizedBox(
                    height: 14,
                    width: 2,
                    child: ColoredBox(
                      color: item.connectTop ? lineColor : Colors.transparent,
                    ),
                  ),
                  Container(
                    width: item.isFocus ? 10 : 8,
                    height: item.isFocus ? 10 : 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dotColor,
                    ),
                  ),
                  Expanded(
                    child: SizedBox(
                      width: 2,
                      child: ColoredBox(
                        color: item.connectBottom
                            ? lineColor
                            : Colors.transparent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Material(
                color: item.isFocus
                    ? scheme.primaryContainer.withValues(alpha: 0.28)
                    : (reply.isDeleted
                          ? scheme.surfaceContainerLowest
                          : scheme.surfaceContainerLow),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: reply.isDeleted ? null : onTap,
                  child: Container(
                    key: item.isFocus
                        ? ValueKey('focused_reply_highlight_${reply.replyId}')
                        : null,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: item.isFocus
                          ? Border.all(color: scheme.primary, width: 1.5)
                          : Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.35,
                              ),
                            ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                child: reply.isDeleted
                    ? Row(
                        children: [
                          Icon(Icons.block, size: 15, color: scheme.outline),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '此回复已删除'.tl,
                              style: textTheme.bodyMedium?.copyWith(
                                fontStyle: FontStyle.italic,
                                color: scheme.outline,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (item.displayDepth > 3 &&
                              item.parentSummary != null) ...[
                            Text(
                              '回复：${item.parentSummary!}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                          ],
                          Text(
                            reply.content,
                            style: textTheme.bodyMedium?.copyWith(height: 1.4),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              if (item.displayDepth > 0) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    item.displayDepth > 3
                                        ? '回复 · L${item.displayDepth}'
                                        : '回复'.tl,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    reply.updatedAt.isAfter(reply.createdAt)
                                        ? '${formatTimelineTimestamp(reply.createdAt)} · 已编辑'
                                        : formatTimelineTimestamp(
                                            reply.createdAt,
                                          ),
                                    key: ValueKey(
                                      'reply_time_label_${reply.replyId}',
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              _ReplyMoreMenuButton(
                                replyId: reply.replyId,
                                onReply: onReply,
                                onEdit: onEdit,
                                onDelete: onDelete,
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top hero card for the currently focused reply `F` in reply-detail mode.
///
/// Content-first layout: reply body -> timestamp/edited status -> actions.
/// Comic title is displayed once in the page AppBar and not repeated here.
class ConversationHeroReplyCard extends StatelessWidget {
  final ReadingReply reply;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const ConversationHeroReplyCard({
    super.key,
    required this.reply,
    this.onReply,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isEdited = reply.updatedAt.isAfter(reply.createdAt);

    return Container(
      key: ValueKey('reply_node_${reply.replyId}'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.primary, width: 1.5),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(
        key: ValueKey('focused_reply_highlight_${reply.replyId}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            reply.content,
            style: textTheme.bodyLarge?.copyWith(
              height: 1.5,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    isEdited
                        ? '${formatTimelineTimestamp(reply.createdAt)} · 已编辑'
                        : formatTimelineTimestamp(reply.createdAt),
                    key: ValueKey('reply_time_label_${reply.replyId}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _ReplyMoreMenuButton(
                replyId: reply.replyId,
                onReply: onReply,
                onEdit: onEdit,
                onDelete: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReplyMoreMenuButton extends StatelessWidget {
  final String replyId;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _ReplyMoreMenuButton({
    required this.replyId,
    this.onReply,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      key: ValueKey('reply_more_menu_$replyId'),
      useRootNavigator: false,
      tooltip: '更多操作'.tl,
      padding: EdgeInsets.zero,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      icon: Icon(
        Icons.more_horiz,
        size: 18,
        color: scheme.onSurfaceVariant,
      ),
      onSelected: (value) {
        switch (value) {
          case 'reply':
            onReply?.call();
          case 'edit':
            onEdit?.call();
          case 'delete':
            onDelete?.call();
        }
      },
      itemBuilder: (menuContext) => [
        if (onReply != null)
          PopupMenuItem<String>(
            key: ValueKey('reply_to_$replyId'),
            value: 'reply',
            child: Text('回复'.tl),
          ),
        if (onEdit != null)
          PopupMenuItem<String>(
            key: ValueKey('edit_reply_$replyId'),
            value: 'edit',
            child: Text('编辑'.tl),
          ),
        if (onDelete != null)
          PopupMenuItem<String>(
            key: ValueKey('delete_reply_$replyId'),
            value: 'delete',
            child: Text(
              '删除'.tl,
              style: TextStyle(color: Theme.of(menuContext).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
