import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_provider/cached_image.dart'
    as venera_image_provider;
import 'package:venera/pages/events/activity_model.dart';
import 'activity_header.dart';

/// Presentation card for browse activity.
class BrowseActivityCard extends StatelessWidget {
  const BrowseActivityCard({
    required this.activity,
    this.onComicTap,
    super.key,
  });

  final BrowseActivity activity;
  final ValueChanged<BrowseComicItem>? onComicTap;

  static Map<String, dynamic> _displaySettings() {
    final useCustom = appdata.settings['eventsCustomDisplaySettings'] == true;
    final mode =
        (useCustom
            ? appdata.settings['eventsDisplayMode']
            : appdata.settings['comicDisplayMode']) ??
        'detailed';
    final scale =
        ((useCustom
                    ? appdata.settings['eventsTileScale']
                    : appdata.settings['comicTileScale']) ??
                1.0)
            as num;
    return {'mode': mode, 'scale': scale.toDouble()};
  }

  Widget _buildDetailedItem(
    BuildContext context,
    BrowseComicItem item, {
    required double scale,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final sourceText = (item.sourceKey ?? '').trim();
    final itemHeight = 152.0 * scale;
    final coverHeight = itemHeight - 16.0;
    final coverWidth = coverHeight * 0.68;

    return InkWell(
      onTap: onComicTap != null ? () => onComicTap!(item) : null,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HeroMode(
            enabled: false,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: coverWidth,
                height: coverHeight,
                child: AnimatedImage(
                  image: venera_image_provider.CachedImageProvider(
                    item.cover ?? '',
                    sourceKey: item.sourceKey,
                    cid: item.comicId,
                  ),
                  fit: BoxFit.cover,
                  width: coverWidth,
                  height: coverHeight,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  item.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 6),
                if (sourceText.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.6),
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
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBriefItem(
    BuildContext context,
    BrowseComicItem item, {
    required double scale,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final coverSize = 140.0 * scale;
    final badgeText = (item.sourceKey ?? '').trim();

    return SizedBox(
      width: coverSize,
      child: InkWell(
        onTap: onComicTap != null ? () => onComicTap!(item) : null,
        borderRadius: BorderRadius.circular(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 0.72,
              child: HeroMode(
                enabled: false,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    children: [
                      AnimatedImage(
                        image: venera_image_provider.CachedImageProvider(
                          item.cover ?? '',
                          sourceKey: item.sourceKey,
                          cid: item.comicId,
                        ),
                        fit: BoxFit.cover,
                        width: coverSize,
                        height: coverSize / 0.72,
                      ),
                      if (badgeText.isNotEmpty)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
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
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              item.title,
              style: textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMultipleItems(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final settings = _displaySettings();
    final mode = settings['mode'] as String;
    final scale = settings['scale'] as double;
    final isBrief = mode == 'brief';

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Browsed ${activity.items.length} comics',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              if (isBrief) {
                final maxItemWidth = (constraints.maxWidth / 2).clamp(
                  150.0,
                  220.0,
                );
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.start,
                  children: [
                    for (final item in activity.items)
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxItemWidth),
                        child: _buildBriefItem(context, item, scale: scale),
                      ),
                  ],
                );
              }

              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 4),
                itemCount: activity.items.length,
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 360.0 * scale,
                  mainAxisExtent: 120.0 * scale,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 10,
                ),
                itemBuilder: (context, index) {
                  final item = activity.items[index];
                  return _buildDetailedItem(context, item, scale: scale);
                },
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (activity.items.isEmpty) {
      return Card(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ActivityHeader(activity: activity),
              const SizedBox(height: 12),
              const Text('No comics to display'),
            ],
          ),
        ),
      );
    }

    final settings = _displaySettings();
    final mode = settings['mode'] as String;
    final scale = settings['scale'] as double;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: ActivityHeader(activity: activity),
          ),
          if (mode == 'brief')
            _buildMultipleItems(context)
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: activity.items.length,
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 360.0 * scale,
                  mainAxisExtent: 152.0 * scale,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemBuilder: (context, index) {
                  final item = activity.items[index];
                  return _buildDetailedItem(context, item, scale: scale);
                },
              ),
            ),
        ],
      ),
    );
  }
}
