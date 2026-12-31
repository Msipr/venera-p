import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

/// Reusable bottom auxiliary metadata strip showing independent comic source
/// and creation/edited timestamp badges below the main content.
class ReadingEntryMetaBadges extends StatelessWidget {
  final ReadingEntry entry;

  const ReadingEntryMetaBadges({
    super.key,
    required this.entry,
  });

  bool get _isEdited => entry.updatedAt.isAfter(entry.createdAt);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasPaired = entry.comicContext.hasPairedComicReference;
    final sourceLabel = entry.sourceKey == 'local'
        ? '本地'.tl
        : (entry.sourceKey ?? '');

    Widget buildBadge(String text, {Key? key}) {
      return Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final sourceBadge = (hasPaired && sourceLabel.isNotEmpty)
        ? buildBadge(
            sourceLabel,
            key: ValueKey('entry_source_badge_${entry.entryId}'),
          )
        : null;

    final timeGroup = Wrap(
      spacing: 6,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        buildBadge(
          formatTimelineTimestamp(entry.createdAt),
          key: ValueKey('entry_time_badge_${entry.entryId}'),
        ),
        if (_isEdited)
          buildBadge(
            '已编辑'.tl,
            key: ValueKey('entry_edited_badge_${entry.entryId}'),
          ),
      ],
    );

    if (sourceBadge == null) {
      return Align(
        alignment: Alignment.centerRight,
        child: timeGroup,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 280.0;
        if (maxWidth < 230.0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: sourceBadge,
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: timeGroup,
              ),
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: sourceBadge,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 3,
              child: Align(
                alignment: Alignment.centerRight,
                child: timeGroup,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Reusable compact reading progress capsule shown alongside comic title.
class ReadingEntryProgressBadge extends StatelessWidget {
  final ReadingEntry entry;
  final VoidCallback? onTap;

  const ReadingEntryProgressBadge({
    super.key,
    required this.entry,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final locationLabel = buildChapterPageDisplayLabel(entry.comicContext);
    if (locationLabel == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasPaired = entry.comicContext.hasPairedComicReference;

    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: hasPaired ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasPaired) ...[
              Icon(
                Icons.play_arrow_rounded,
                size: 13,
                color: scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 2),
            ],
            Flexible(
              child: Text(
                locationLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
