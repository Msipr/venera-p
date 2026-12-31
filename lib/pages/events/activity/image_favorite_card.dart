import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'activity_header.dart';

/// Heavy multi-image favorite card with adaptive grid layout.
///
/// Displays collected images in an optimized grid based on count:
/// - 1 image: single large image (height ~160px)
/// - 2 images: two-column equal-width layout
/// - 3 images: left main image + right two smaller images (asymmetric)
/// - 4+ images: 2x2 grid; if count > 4, show "+N" overlay on 4th cell
///
/// Maximum card height is capped at ~220px to prevent vertical bloat.
///
/// This is a presentation-only component. Does not access database,
/// EventManager, or call Navigator directly.
class ImageFavoriteCard extends StatelessWidget {
  const ImageFavoriteCard({
    required this.activity,
    this.onTitleTap,
    this.onImageTap,
    super.key,
  });

  final ImageFavoriteActivity activity;
  final ValueChanged<ImageFavoriteActivity>? onTitleTap;
  final ValueChanged<ImageFavoriteAttachment>? onImageTap;

  /// Builds a single image cell for the grid.
  ///
  /// Each cell is a GestureDetector wrapping an AnimatedImage with
  /// ImageFavoritesProvider for proper image decoding (requires ImageFavorite).
  Widget _buildImageCell(
    BuildContext context,
    ImageFavoriteAttachment image, {
    double? width,
    double? height,
    bool showOverlay = false,
    int? overlayCount,
  }) {
    final colors = Theme.of(context).colorScheme;
    // Construct ImageFavorite for proper image decoding
    final imageFavorite = ImageFavorite(
      image.page,
      image.imageKey,
      false,
      image.eid ?? '',
      activity.comicId,
      image.ep ?? 0,
      activity.sourceKey ?? '',
      image.epName,
    );

    return GestureDetector(
      onTap: onImageTap != null ? () => onImageTap!(image) : null,
      child: Container(
        width: width,
        height: height,
        color: colors.surfaceContainerHighest,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedImage(
              image: ImageFavoritesProvider(imageFavorite),
              fit: BoxFit.cover,
            ),
            if (showOverlay && overlayCount != null)
              Container(
                color: Colors.black.withValues(alpha: 0.5),
                child: Center(
                  child: Text(
                    '+$overlayCount',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Single image layout.
  Widget _buildSingleImageLayout(BuildContext context) {
    final image = activity.images[0];
    return _buildImageCell(context, image, width: double.infinity, height: 160);
  }

  /// Two-image layout (equal-width columns).
  Widget _buildTwoImageLayout(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _buildImageCell(context, activity.images[0], height: 120),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: _buildImageCell(context, activity.images[1], height: 120),
        ),
      ],
    );
  }

  /// Three-image layout (left main + right stack).
  Widget _buildThreeImageLayout(BuildContext context) {
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: _buildImageCell(context, activity.images[0], height: 160),
        ),
        const SizedBox(width: 4),
        Expanded(
          flex: 1,
          child: Column(
            children: [
              Expanded(child: _buildImageCell(context, activity.images[1])),
              const SizedBox(height: 4),
              Expanded(child: _buildImageCell(context, activity.images[2])),
            ],
          ),
        ),
      ],
    );
  }

  /// Four-or-more-image layout (2x2 grid with overlay on 4th if count > 4).
  Widget _buildGridLayout(BuildContext context) {
    final showOverlay = activity.images.length > 4;
    final overlayCount = activity.images.length - 4;

    return SizedBox(
      height: 160,
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: _buildImageCell(context, activity.images[0])),
                const SizedBox(width: 4),
                Expanded(child: _buildImageCell(context, activity.images[1])),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Row(
              children: [
                Expanded(child: _buildImageCell(context, activity.images[2])),
                const SizedBox(width: 4),
                Expanded(
                  child: _buildImageCell(
                    context,
                    activity.images[3],
                    showOverlay: showOverlay,
                    overlayCount: overlayCount,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Dispatches to the appropriate layout based on image count.
  Widget _buildImageGrid(BuildContext context) {
    final count = activity.images.length;

    if (count == 0) {
      return const SizedBox.shrink();
    }

    if (count == 1) {
      return _buildSingleImageLayout(context);
    }

    if (count == 2) {
      return _buildTwoImageLayout(context);
    }

    if (count == 3) {
      return _buildThreeImageLayout(context);
    }

    // 4 or more
    return _buildGridLayout(context);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ActivityHeader(activity: activity),
              const SizedBox(height: 12),
              // Comic info
              GestureDetector(
                onTap: onTitleTap != null ? () => onTitleTap!(activity) : null,
                child: Text(
                  activity.title,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                activity.epName,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (activity.sourceKey != null &&
                  activity.sourceKey!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  decoration: BoxDecoration(
                    color: colors.tertiaryContainer,
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                  ),
                  child: Text(
                    "${activity.sourceKey![0].toUpperCase()}${activity.sourceKey!.substring(1).toLowerCase()}",
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              if (activity.images.isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: _buildImageGrid(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
