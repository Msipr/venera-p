import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart'
    as venera_image_provider;
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'activity_header.dart';

/// Heavy reading activity card with collected images carousel.
class ReadingActivityCard extends StatelessWidget {
  const ReadingActivityCard({
    required this.activity,
    this.onCardTap,
    this.onComicTap,
    this.onContinueReading,
    this.onImageTap,
    super.key,
  });

  final ReadingActivity activity;
  final ValueChanged<ReadingActivity>? onCardTap;
  final ValueChanged<ReadingActivity>? onComicTap;
  final VoidCallback? onContinueReading;
  final ValueChanged<ImageFavoriteAttachment>? onImageTap;

  static Map<String, dynamic> _displaySettings() {
    final useCustom = appdata.settings['eventsCustomDisplaySettings'] == true;
    final mode =
        (useCustom
            ? appdata.settings['eventsDisplayMode']
            : appdata.settings['comicDisplayMode']) ??
        'detailed';
    final scaleValue =
        (useCustom
            ? appdata.settings['eventsTileScale']
            : appdata.settings['comicTileScale']) ??
        1.0;
    return {'mode': mode, 'scale': (scaleValue as num).toDouble()};
  }

  static String formatDuration(int? durationMs) {
    if (durationMs == null) {
      return '';
    }

    final minutes = durationMs ~/ 60000;
    if (minutes < 60) {
      return '$minutes min';
    }

    final hours = minutes ~/ 60;
    final remainingMinutes = minutes % 60;
    if (remainingMinutes == 0) {
      return '${hours}h';
    }
    return '${hours}h ${remainingMinutes}m';
  }

  String get _sourceText => (activity.sourceKey ?? '').trim();

  String get _progressText {
    final parts = <String>[];
    if (activity.chapterId != null && activity.chapterId!.isNotEmpty) {
      parts.add('Ch ${activity.chapterId}');
    }
    if (activity.page != null) {
      parts.add('P${activity.page}');
    }
    return parts.join(' · ');
  }

  ValueChanged<ReadingActivity>? get _primaryTap => onComicTap;

  Widget _buildCoverThumbnail(
    BuildContext context, {
    required double width,
    required double height,
    bool showBadge = false,
  }) {
    final cover = activity.cover;
    final badgeText = _sourceText;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(Icons.image_outlined, size: 16),
    );

    if (cover == null || cover.isEmpty) {
      return placeholder;
    }

    final image = HeroMode(
      enabled: false,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: AnimatedImage(
          image: venera_image_provider.CachedImageProvider(
            cover,
            sourceKey: activity.sourceKey,
            cid: activity.comicId,
          ),
          fit: BoxFit.cover,
          width: width,
          height: height,
        ),
      ),
    );

    if (!showBadge || badgeText.isEmpty) {
      return image;
    }

    return Stack(
      children: [
        image,
        Positioned(
          right: 4,
          bottom: 4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              badgeText,
              style: const TextStyle(
                fontSize: 10,
                color: Colors.white,
                height: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSourceBadge(BuildContext context) {
    final sourceText = _sourceText;
    if (sourceText.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Theme.of(
          context,
        ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        sourceText,
        style: TextStyle(
          fontSize: 10,
          color: Theme.of(context).colorScheme.outline,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _buildCollectedImagesCarousel(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;

    return SizedBox(
      height: 96,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: activity.collectedImages.length,
        itemBuilder: (context, index) {
          final attachment = activity.collectedImages[index];
          final imageFavorite = ImageFavorite(
            attachment.page,
            attachment.imageKey,
            false,
            attachment.eid ?? '',
            activity.comicId,
            attachment.ep ?? 0,
            activity.sourceKey ?? '',
            attachment.epName,
          );
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              onTap: onImageTap != null ? () => onImageTap!(attachment) : null,
              child: Stack(
                children: [
                  Container(
                    width: 64,
                    height: 96,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedImage(
                      image: ImageFavoritesProvider(imageFavorite),
                      fit: BoxFit.cover,
                      width: 64,
                      height: 96,
                    ),
                  ),
                  Positioned(
                    bottom: 2,
                    right: 2,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(3, 1, 3, 1),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: const BorderRadius.all(
                          Radius.circular(2),
                        ),
                      ),
                      child: Text(
                        'P${attachment.page}',
                        style: textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDetailedLayout(BuildContext context, {required double scale}) {
    final textTheme = Theme.of(context).textTheme;
    final durationText = formatDuration(activity.durationMs);
    final coverHeight = 152.0 * scale;
    final coverWidth = coverHeight * 0.68;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActivityHeader(activity: activity),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: _primaryTap != null ? () => _primaryTap!(activity) : null,
              borderRadius: BorderRadius.circular(8),
              child: _buildCoverThumbnail(
                context,
                width: coverWidth,
                height: coverHeight,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activity.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (_progressText.isNotEmpty)
                    Text(
                      _progressText,
                      style: textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (durationText.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      durationText,
                      style: textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _buildSourceBadge(context),
                ],
              ),
            ),
          ],
        ),
        if (activity.collectedImages.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildCollectedImagesCarousel(context),
        ],
        if (onContinueReading != null) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.bottomRight,
            child: OutlinedButton.icon(
              onPressed: onContinueReading,
              icon: const Icon(Icons.play_arrow, size: 18),
              label: const Text('Continue reading'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBriefLayout(BuildContext context, {required double scale}) {
    final textTheme = Theme.of(context).textTheme;
    final coverWidth = 140.0 * scale;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActivityHeader(activity: activity),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final coverBoxWidth = width < coverWidth ? width : coverWidth;

            return InkWell(
              onTap: _primaryTap != null ? () => _primaryTap!(activity) : null,
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: coverBoxWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: _buildCoverThumbnail(
                            context,
                            width: coverBoxWidth,
                            height: coverBoxWidth / 0.72,
                            showBadge: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      activity.title,
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_progressText.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        _progressText,
                        style: textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (activity.collectedImages.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _buildCollectedImagesCarousel(context),
                    ],
                    if (onContinueReading != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: onContinueReading,
                          icon: const Icon(Icons.play_arrow, size: 18),
                          label: const Text('Continue reading'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _displaySettings();
    final mode = settings['mode'] as String;
    final scale = settings['scale'] as double;
    final isBrief = mode == 'brief';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: isBrief
            ? _buildBriefLayout(context, scale: scale)
            : _buildDetailedLayout(context, scale: scale),
      ),
    );
  }
}
