import 'package:flutter/material.dart';
import 'package:venera/pages/events/activity/favorite_activity_card.dart';
import 'package:venera/pages/events/activity/image_capture_card.dart';
import 'package:venera/pages/events/activity/image_favorite_card.dart';
import 'package:venera/pages/events/activity/reading_activity_card.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'browse_activity_card.dart';
import 'fallback_activity_card.dart';
import 'search_activity_card.dart';

/// Main dispatcher for activity cards.
///
/// Polymorphically renders the appropriate card widget based on the activity
/// type.
class ActivityCard extends StatelessWidget {
  const ActivityCard({
    required this.activity,
    this.onSearchActivityTap,
    this.onBrowseComicTap,
    this.onFavoriteActivityTap,
    this.onFallbackTap,
    this.onReadingActivityTap,
    this.onReadingComicTap,
    this.onContinueReading,
    this.onImageTap,
    this.onImageFavoriteActivityTap,
    this.onImageCaptureComicTap,
    this.onImageCaptureImageTap,
    super.key,
  });

  final Activity activity;

  final ValueChanged<SearchActivity>? onSearchActivityTap;
  final ValueChanged<BrowseComicItem>? onBrowseComicTap;
  final ValueChanged<FavoriteActivity>? onFavoriteActivityTap;
  final ValueChanged<FallbackActivity>? onFallbackTap;
  final ValueChanged<ReadingActivity>? onReadingActivityTap;
  final ValueChanged<ReadingActivity>? onReadingComicTap;
  final VoidCallback? onContinueReading;
  final ValueChanged<ImageFavoriteAttachment>? onImageTap;
  final ValueChanged<ImageFavoriteActivity>? onImageFavoriteActivityTap;
  final ValueChanged<ImageCaptureActivity>? onImageCaptureComicTap;
  final ValueChanged<ImageCaptureActivity>? onImageCaptureImageTap;

  @override
  Widget build(BuildContext context) {
    if (activity is SearchActivity) {
      return SearchActivityCard(
        activity: activity as SearchActivity,
        onTap: onSearchActivityTap,
      );
    }

    if (activity is BrowseActivity) {
      return BrowseActivityCard(
        activity: activity as BrowseActivity,
        onComicTap: onBrowseComicTap,
      );
    }

    if (activity is FavoriteActivity) {
      return FavoriteActivityCard(
        activity: activity as FavoriteActivity,
        onComicTap: onFavoriteActivityTap != null
            ? (item) => onFavoriteActivityTap!(activity as FavoriteActivity)
            : null,
      );
    }

    if (activity is FallbackActivity) {
      return FallbackActivityCard(
        activity: activity as FallbackActivity,
        onTap: onFallbackTap,
      );
    }

    if (activity is ReadingActivity) {
      final readingActivity = activity as ReadingActivity;
      return ReadingActivityCard(
        activity: readingActivity,
        onComicTap: onReadingComicTap ?? onReadingActivityTap,
        onCardTap: null,
        onContinueReading: onContinueReading,
        onImageTap: onImageTap,
      );
    }

    if (activity is ImageFavoriteActivity) {
      return ImageFavoriteCard(
        activity: activity as ImageFavoriteActivity,
        onTitleTap: onImageFavoriteActivityTap,
        onImageTap: onImageTap,
      );
    }

    if (activity is ImageCaptureActivity) {
      return ImageCaptureActivityCard(
        activity: activity as ImageCaptureActivity,
        onComicTap: onImageCaptureComicTap,
        onImageTap: onImageCaptureImageTap,
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text('Unknown activity type: ${activity.runtimeType}'),
      ),
    );
  }
}
