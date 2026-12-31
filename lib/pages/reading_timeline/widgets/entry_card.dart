import 'package:flutter/material.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/widgets/attachment_gallery.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_meta_badges.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_tags_wrap.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/swipeable_timeline_card.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// X-style content-flow card rendering a single [ReadingEntry].
///
/// Tap opens details (or toggles selection in multi-select mode), long-press
/// enters list multi-select mode, horizontal swipe reveals Edit / Delete
/// actions without auto-deleting, and desktop secondary click opens the
/// panel-local context menu.
class ReadingEntryCard extends StatelessWidget {
  final ReadingEntry entry;
  final ReadingTimelineManager manager;
  final bool showComicHeader;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onComicTap;
  final VoidCallback? onJumpToReader;
  final void Function(ReadingTag tag)? onTagTap;

  const ReadingEntryCard({
    super.key,
    required this.entry,
    required this.manager,
    this.showComicHeader = true,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onTap,
    this.onLongPress,
    this.onEdit,
    this.onDelete,
    this.onComicTap,
    this.onJumpToReader,
    this.onTagTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final mediaItems = entry.attachments
        .map((a) => TimelineMediaItem.fromAttachment(a, manager))
        .toList(growable: false);

    final hasPaired = entry.comicContext.hasPairedComicReference;
    final hasComicRow = showComicHeader && hasPaired;
    final hasProgress = buildChapterPageDisplayLabel(entry.comicContext) != null;
    final hasTopInfo = hasComicRow || isSelectionMode;
    final hasContent = entry.content.trim().isNotEmpty;
    final hasMedia = mediaItems.isNotEmpty;
    final hasTags = entry.tags.isNotEmpty;

    Widget buildCardBody(
      BuildContext context,
      bool isSwipeOpen,
      VoidCallback closeSwipe,
    ) => Material(
      color: isSelected
          ? scheme.primaryContainer.withValues(alpha: 0.28)
          : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('card_tap_surface_${entry.entryId}'),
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
              if (hasTopInfo)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (hasComicRow)
                      Expanded(
                        child: InkWell(
                          key: ValueKey('comic_header_${entry.entryId}'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: isSelectionMode ? null : onComicTap,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.menu_book_outlined,
                                  size: 15,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    entry.comicTitleSnapshot ?? entry.comicId!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ],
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
                        key: ValueKey('select_indicator_${entry.entryId}'),
                        size: 20,
                        color: isSelected ? scheme.primary : scheme.outline,
                      ),
                    ],
                  ],
                ),
              if (hasContent) ...[
                if (hasTopInfo) const SizedBox(height: 8),
                Text(
                  entry.content,
                  style: textTheme.bodyMedium?.copyWith(height: 1.45),
                ),
              ],
              if (hasMedia) ...[
                if (hasTopInfo || hasContent) const SizedBox(height: 10),
                TimelineAttachmentPreview(
                  items: mediaItems,
                  onImageTap: isSelectionMode
                      ? null
                      : (index) {
                          if (isSwipeOpen) {
                            closeSwipe();
                            return;
                          }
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
                if (hasTopInfo || hasContent || hasMedia)
                  const SizedBox(height: 10),
                ReadingEntryTagsWrap(
                  tags: entry.tags,
                  maxVisible: 3,
                  enabled: !isSelectionMode,
                  onTagTap: onTagTap,
                ),
              ],
              if (hasProgress || entry.rating != null) ...[
                if (hasTopInfo || hasContent || hasMedia || hasTags)
                  const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (hasProgress)
                      ReadingEntryProgressBadge(
                        key: ValueKey('jump_reader_${entry.entryId}'),
                        entry: entry,
                        onTap: isSelectionMode
                            ? null
                            : (onJumpToReader ??
                                  () => openTimelineEntryInReader(
                                    context,
                                    entry,
                                  )),
                      ),
                    if (entry.rating != null)
                      ReviewStarRatingDisplay(
                        rating: entry.rating!,
                        iconSize: 15,
                        showNumericLabel: false,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              ReadingEntryMetaBadges(entry: entry),
            ],
          ),
        ),
      ),
    );

    return Padding(
      key: ValueKey('reading_entry_card_${entry.entryId}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SwipeableTimelineCard(
        itemKeyId: entry.entryId,
        isSwipeEnabled: !isSelectionMode,
        onEdit: onEdit,
        onDelete: onDelete,
        builder: buildCardBody,
      ),
    );
  }
}
