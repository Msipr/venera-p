import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_provider/cached_image.dart'
    as venera_image_provider;
import 'package:venera/pages/events/activity/activity_header.dart';
import 'package:venera/pages/events/activity_model.dart';

class ImageCaptureActivityCard extends StatelessWidget {
  const ImageCaptureActivityCard({
    required this.activity,
    this.onComicTap,
    this.onImageTap,
    super.key,
  });

  final ImageCaptureActivity activity;
  final ValueChanged<ImageCaptureActivity>? onComicTap;
  final ValueChanged<ImageCaptureActivity>? onImageTap;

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

  String? _resolveCoverSource() {
    final directCover = activity.cover;
    if (directCover != null && directCover.trim().isNotEmpty) {
      return directCover.trim();
    }
    final fallback = activity.imagePath;
    if (fallback.isNotEmpty) {
      return fallback;
    }
    return null;
  }

  void _openImagePreview(BuildContext context, String imagePath) {
    final file = File(imagePath);
    if (!file.existsSync()) {
      return;
    }

    showDialog(
      context: context,
      builder: (dialogContext) => Dialog.fullscreen(
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  child: Image.file(file, fit: BoxFit.contain),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCoverThumbnail(
    BuildContext context, {
    required double width,
    required double height,
  }) {
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        Icons.image_outlined,
        size: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );

    final imageSource = _resolveCoverSource();
    if (imageSource == null || imageSource.isEmpty) {
      return placeholder;
    }

    final normalized = imageSource.trim();
    if (normalized.startsWith('http://') || normalized.startsWith('https://')) {
      return HeroMode(
        enabled: false,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: AnimatedImage(
            image: venera_image_provider.CachedImageProvider(
              normalized,
              sourceKey: activity.sourceKey,
              cid: activity.comicId,
            ),
            fit: BoxFit.cover,
            width: width,
            height: height,
          ),
        ),
      );
    }

    final file = File(normalized);
    if (!file.existsSync()) {
      return placeholder;
    }

    return HeroMode(
      enabled: false,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          file,
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => placeholder,
        ),
      ),
    );
  }

  Widget _buildImageThumbnail(
    BuildContext context,
    String imagePath,
    double scale,
  ) {
    final width = 86.0 * scale;
    final height = 110.0 * scale;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );

    final file = File(imagePath);
    if (!file.existsSync()) {
      return placeholder;
    }

    return GestureDetector(
      onTap: () {
        onImageTap?.call(activity);
        _openImagePreview(context, imagePath);
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          file,
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => placeholder,
        ),
      ),
    );
  }

  Widget _buildDetailedLayout(BuildContext context, {required double scale}) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sourceKey = activity.sourceKey ?? '';
    final imagePaths = activity.imagePaths.isNotEmpty
        ? activity.imagePaths
        : [activity.imagePath];
    final coverHeight = 152.0 * scale;
    final coverWidth = coverHeight * 0.68;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActivityHeader(activity: activity),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: onComicTap != null ? () => onComicTap!(activity) : null,
              child: _buildCoverThumbnail(
                context,
                width: coverWidth,
                height: coverHeight,
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: EdgeInsets.only(top: 12 * scale),
              child: Icon(
                Icons.arrow_forward_rounded,
                size: 18 * scale,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activity.title,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Captured ${imagePaths.length} ${imagePaths.length == 1 ? 'image' : 'images'}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  if (sourceKey.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        sourceKey,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 110.0 * scale,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: imagePaths.length,
                      separatorBuilder: (_, __) => SizedBox(width: 8 * scale),
                      itemBuilder: (context, index) {
                        final imagePath = imagePaths[index];
                        return _buildImageThumbnail(context, imagePath, scale);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBriefLayout(BuildContext context, {required double scale}) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sourceKey = activity.sourceKey ?? '';
    final imagePaths = activity.imagePaths.isNotEmpty
        ? activity.imagePaths
        : [activity.imagePath];
    final coverWidth = 140.0 * scale;
    final coverHeight = coverWidth / 0.72;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActivityHeader(activity: activity),
        const SizedBox(height: 12),
        InkWell(
          onTap: onComicTap != null ? () => onComicTap!(activity) : null,
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: coverWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HeroMode(
                  enabled: false,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _buildCoverThumbnail(
                      context,
                      width: coverWidth,
                      height: coverHeight,
                    ),
                  ),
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
                if (sourceKey.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest.withValues(
                        alpha: 0.6,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      sourceKey,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  height: 110.0 * scale,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: imagePaths.length,
                    separatorBuilder: (_, __) => SizedBox(width: 8 * scale),
                    itemBuilder: (context, index) {
                      final imagePath = imagePaths[index];
                      return _buildImageThumbnail(context, imagePath, scale);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = _displaySettings();
    final mode = settings['mode'] as String;
    final scale = settings['scale'] as double;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: mode == 'brief'
            ? _buildBriefLayout(context, scale: scale)
            : _buildDetailedLayout(context, scale: scale),
      ),
    );
  }
}
