import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/widgets/swipeable_timeline_card.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Independent reply card rendered in the unified Reading Timeline stream,
/// featuring a lightweight X-style quote box for its direct parent.
class ReadingReplyCard extends StatelessWidget {
  final ReplyTimelineItem item;
  final bool showComicHeader;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onComicTap;

  const ReadingReplyCard({
    super.key,
    required this.item,
    this.showComicHeader = true,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onTap,
    this.onLongPress,
    this.onEdit,
    this.onDelete,
    this.onComicTap,
  });

  String _resolveParentQuoteText() {
    final preview = item.parentPreview;
    if (preview.isReplyParent && preview.isDeleted) {
      return '已删除的回复'.tl;
    }
    final trimmed = preview.content.trim();
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    final parts = <String>[];
    if (preview.rating != null) {
      parts.add('★${preview.rating}');
    }
    if (preview.attachmentCount > 0) {
      parts.add('${preview.attachmentCount} 张图片');
    }
    final location = buildChapterPageDisplayLabel(item.comicContext);
    if (location != null) {
      parts.add(location);
    }
    if (parts.isEmpty) {
      return '阅读记录'.tl;
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final reply = item.reply;
    final preview = item.parentPreview;
    final hasComicRow =
        showComicHeader && item.comicContext.hasPairedComicReference;
    final isEdited = reply.updatedAt.isAfter(reply.createdAt);
    final timeLabel = isEdited
        ? '${formatTimelineTimestamp(reply.createdAt)} · 已编辑'
        : formatTimelineTimestamp(reply.createdAt);
    final quoteText = _resolveParentQuoteText();
    final isDeletedQuote = preview.isReplyParent && preview.isDeleted;

    return Padding(
      key: ValueKey('reading_reply_card_${reply.replyId}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SwipeableTimelineCard(
        itemKeyId: reply.replyId,
        isSwipeEnabled: !isSelectionMode,
        onEdit: onEdit,
        onDelete: onDelete,
        builder: (context, isSwipeOpen, closeSwipe) => Material(
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.28)
              : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: ValueKey('reply_card_tap_surface_${reply.replyId}'),
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              if (isSwipeOpen) {
                closeSwipe();
                return;
              }
              onTap?.call();
            },
            onLongPress: isSelectionMode ? null : onLongPress,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected
                      ? scheme.primary
                      : scheme.outlineVariant.withValues(alpha: 0.45),
                  width: isSelected ? 1.5 : 1.0,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasComicRow || isSelectionMode) ...[
                    Row(
                      children: [
                        if (hasComicRow)
                          Expanded(
                            child: InkWell(
                              key: ValueKey(
                                'reply_comic_header_${reply.replyId}',
                              ),
                              borderRadius: BorderRadius.circular(6),
                              onTap: isSelectionMode ? null : onComicTap,
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    WidgetSpan(
                                      alignment: PlaceholderAlignment.middle,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          right: 5,
                                        ),
                                        child: Icon(
                                          Icons.menu_book_outlined,
                                          size: 15,
                                          color: scheme.primary,
                                        ),
                                      ),
                                    ),
                                    TextSpan(
                                      text:
                                          item.comicContext.comicTitleSnapshot ??
                                          item.comicContext.comicId ??
                                          '',
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelLarge?.copyWith(
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        if (isSelectionMode) ...[
                          const SizedBox(width: 6),
                          Icon(
                            isSelected
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            key: ValueKey(
                              'select_reply_indicator_${reply.replyId}',
                            ),
                            size: 20,
                            color: isSelected ? scheme.primary : scheme.outline,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    reply.content,
                    style: textTheme.bodyMedium?.copyWith(height: 1.45),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    key: ValueKey('reply_parent_quote_${reply.replyId}'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.35,
                      ),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      quoteText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: isDeletedQuote
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface.withValues(alpha: 0.85),
                        fontStyle: isDeletedQuote
                            ? FontStyle.italic
                            : FontStyle.normal,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      timeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
          ),
        ),
        ),
      ),
    );
  }
}
