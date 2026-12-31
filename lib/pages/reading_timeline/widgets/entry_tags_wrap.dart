import 'package:flutter/material.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

/// Lightweight, low-contrast tag pill row for Reading Timeline cards and detail pages.
class ReadingEntryTagsWrap extends StatelessWidget {
  final List<ReadingTag> tags;
  final int? maxVisible;
  final bool enabled;
  final void Function(ReadingTag tag)? onTagTap;

  const ReadingEntryTagsWrap({
    super.key,
    required this.tags,
    this.maxVisible,
    this.enabled = true,
    this.onTagTap,
  });

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final limit = maxVisible;
    final hasOverflow = limit != null && tags.length > limit;
    final visibleTags = hasOverflow ? tags.sublist(0, limit) : tags;
    final overflowCount = hasOverflow ? tags.length - limit : 0;

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final tag in visibleTags)
          Material(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              key: ValueKey('entry_tag_chip_${tag.tagId}'),
              borderRadius: BorderRadius.circular(8),
              onTap: (enabled && onTagTap != null) ? () => onTagTap!(tag) : null,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    tag.displayName,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (overflowCount > 0)
          Container(
            key: const ValueKey('entry_tags_overflow_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '+$overflowCount',
              maxLines: 1,
              softWrap: false,
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
