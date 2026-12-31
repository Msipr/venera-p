import 'package:flutter/material.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'activity_header.dart';

/// Lightweight fallback card for unrecognized activity types.
///
/// Displays only essential information to prevent silent hiding of unknown
/// activities in the feed:
/// - Small icon
/// - rawType
/// - description
///
/// Does not display:
/// - event UUID
/// - hash
/// - rawMetadata JSON
/// - database internal fields
///
/// This is a presentation-only component with no navigation or data mutations.
class FallbackActivityCard extends StatelessWidget {
  const FallbackActivityCard({required this.activity, this.onTap, super.key});

  final FallbackActivity activity;
  final ValueChanged<FallbackActivity>? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap != null ? () => onTap!(activity) : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ActivityHeader(activity: activity),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.error_outline, size: 20, color: colors.tertiary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          activity.rawType,
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.tertiary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          activity.description,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
