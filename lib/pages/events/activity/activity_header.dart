import 'package:flutter/material.dart';
import 'package:venera/pages/events/activity_model.dart';

/// Displays header information for an activity.
///
/// Responsible for showing:
/// - Activity type icon
/// - Action description
/// - Relative or absolute timestamp
///
/// This is a presentation-only component. It does not read from EventRecord,
/// query the database, or handle navigation.
class ActivityHeader extends StatelessWidget {
  const ActivityHeader({required this.activity, super.key});

  final Activity activity;

  /// Formats timestamp relative to now.
  ///
  /// Returns "Just now" if within ±60 seconds.
  /// Rejects future times > 60s: shows absolute date instead.
  /// Otherwise returns relative time (e.g., "5m ago", "2h ago").
  /// Falls back to date format (MM-DD or YYYY-MM-DD) for older entries.
  static String formatRelativeTime(int timeMs) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final deltaMs = now - timeMs;
    const allowanceMs = 60 * 1000; // ±60 seconds

    // If future time beyond 60s allowance, show absolute date (not "Just now")
    if (deltaMs < -allowanceMs) {
      final date = DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal();
      final currentYear = DateTime.now().year;
      if (date.year == currentYear) {
        return '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      }
      return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    }

    // Within ±60s allowance: show "Just now"
    if (deltaMs.abs() <= allowanceMs) {
      return 'Just now';
    }

    // Past events: show relative time
    final deltaMinutes = deltaMs ~/ Duration.millisecondsPerMinute;
    if (deltaMinutes < 60) {
      return '${deltaMinutes}m ago';
    }

    final deltaHours = deltaMs ~/ Duration.millisecondsPerHour;
    if (deltaHours < 24) {
      return '${deltaHours}h ago';
    }

    final date = DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal();
    final currentYear = DateTime.now().year;
    if (date.year == currentYear) {
      return '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    }
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  /// Formats timestamp as absolute datetime string.
  static String formatFullTime(int timeMs) {
    return DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal().toString();
  }

  /// Returns appropriate icon for this activity type.
  IconData _getIconForActivity() {
    if (activity is ReadingActivity) {
      return Icons.auto_stories_outlined;
    } else if (activity is BrowseActivity) {
      return Icons.visibility_outlined;
    } else if (activity is FavoriteActivity) {
      return (activity as FavoriteActivity).isAdd
          ? Icons.bookmark_added_outlined
          : Icons.bookmark_remove_outlined;
    } else if (activity is SearchActivity) {
      return Icons.search_outlined;
    } else if (activity is ImageFavoriteActivity) {
      return Icons.bookmark_added_outlined;
    } else if (activity is ImageCaptureActivity) {
      return Icons.wallpaper_outlined;
    }
    return Icons.info_outlined;
  }

  /// Returns human-readable action description.
  String _getActionLabel() {
    if (activity is ReadingActivity) {
      return 'Reading';
    } else if (activity is BrowseActivity) {
      return 'Browsing';
    } else if (activity is FavoriteActivity) {
      final favoriteActivity = activity as FavoriteActivity;
      return favoriteActivity.isAdd ? 'Favorited' : 'Unfavorited';
    } else if (activity is SearchActivity) {
      return 'Searched';
    } else if (activity is ImageFavoriteActivity) {
      return 'Collected image';
    } else if (activity is ImageCaptureActivity) {
      return 'Captured';
    } else if (activity is FallbackActivity) {
      return (activity as FallbackActivity).rawType;
    }
    return 'Activity';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(_getIconForActivity(), size: 16, color: colors.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _getActionLabel(),
            style: textTheme.titleSmall?.copyWith(
              color: colors.primary,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: formatFullTime(activity.timestamp),
          child: Text(
            formatRelativeTime(activity.timestamp),
            style: textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
