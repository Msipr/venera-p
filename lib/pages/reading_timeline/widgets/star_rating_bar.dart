import 'package:flutter/material.dart';
import 'package:venera/utils/translations.dart';

/// Compact single-line 1-5 integer star rating selector.
///
/// Clicking an already-selected star or tapping the clear button resets [value] to `null`
/// (never uses `0` to represent unrated).
class ReviewStarRatingInput extends StatelessWidget {
  final int? value;
  final ValueChanged<int?> onChanged;
  final double starSize;

  const ReviewStarRatingInput({
    super.key,
    required this.value,
    required this.onChanged,
    this.starSize = 24,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final activeColor = Colors.amber.shade700;

    return Row(
      children: [
        Text(
          '评分'.tl,
          style: textTheme.labelLarge?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(5, (index) {
                final starValue = index + 1;
                final isFilled = value != null && starValue <= value!;
                return IconButton(
                  key: ValueKey('review_star_$starValue'),
                  tooltip: '$starValue 星',
                  padding: const EdgeInsets.all(2),
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    if (value == starValue) {
                      onChanged(null);
                    } else {
                      onChanged(starValue);
                    }
                  },
                  icon: Icon(
                    isFilled ? Icons.star_rounded : Icons.star_border_rounded,
                    size: starSize,
                    color: isFilled ? activeColor : scheme.outline,
                  ),
                );
              }),
            ),
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 4),
          Text(
            '$value / 5',
            style: textTheme.labelMedium?.copyWith(
              color: activeColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            key: const ValueKey('clear_review_rating_button'),
            tooltip: '清除评分'.tl,
            padding: const EdgeInsets.all(2),
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            visualDensity: VisualDensity.compact,
            onPressed: () => onChanged(null),
            icon: Icon(
              Icons.close,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ] else
          Text(
            '未评分'.tl,
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}

/// Compact read-only 1-5 integer star row for cards and details.
class ReviewStarRatingDisplay extends StatelessWidget {
  final int rating;
  final double iconSize;
  final bool showNumericLabel;

  const ReviewStarRatingDisplay({
    super.key,
    required this.rating,
    this.iconSize = 16,
    this.showNumericLabel = true,
  });

  @override
  Widget build(BuildContext context) {
    final safeRating = rating.clamp(1, 5);
    final activeColor = Colors.amber.shade700;
    final outlineColor = Theme.of(context).colorScheme.outlineVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...List.generate(5, (index) {
          final isFilled = (index + 1) <= safeRating;
          return Icon(
            isFilled ? Icons.star_rounded : Icons.star_border_rounded,
            size: iconSize,
            color: isFilled ? activeColor : outlineColor,
          );
        }),
        if (showNumericLabel) ...[
          const SizedBox(width: 6),
          Text(
            '$safeRating / 5',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: activeColor,
            ),
          ),
        ],
      ],
    );
  }
}
