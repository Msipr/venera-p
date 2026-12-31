import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart'
    as venera_image_provider;
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';

class EventRow extends StatelessWidget {
  const EventRow({required this.record, this.onTap, super.key});

  final EventRecord record;
  final VoidCallback? onTap;

  static const Set<String> _comicEventTypes = {
    'COMIC_DETAIL_VIEW',
    'FAVORITE_ADD',
    'FAVORITE_REMOVE',
    'READING_START',
    'READING_END',
    'IMAGE_CAPTURE',
  };

  static String formatFullTime(int timeMs) {
    return DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal().toString();
  }

  static String formatRelativeTime(int timeMs) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final deltaMs = now - timeMs;
    if (deltaMs <= 0) {
      return 'Just now';
    }

    final deltaMinutes = deltaMs ~/ Duration.millisecondsPerMinute;
    if (deltaMinutes < 1) {
      return 'Just now';
    }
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

  String getSourceLabel() {
    final metadata = record.metadata;
    if (metadata != null && metadata.containsKey('sourceKey')) {
      final source = metadata['sourceKey'];
      if (source != null && source.toString().isNotEmpty) {
        return source.toString();
      }
    }
    return record.comicType?.toString() ?? '—';
  }

  String getMetadataText() {
    final data = record.metadata;
    if (data == null || data.isEmpty) {
      return '—';
    }
    return data.entries
        .map((entry) => '${entry.key}: ${entry.value}')
        .join('\n');
  }

  String _actionLabel() {
    switch (record.type) {
      case 'COMIC_DETAIL_VIEW':
        return 'Viewed comic';
      case 'FAVORITE_ADD':
        return 'Added favorite';
      case 'FAVORITE_REMOVE':
        return 'Removed favorite';
      case 'READING_START':
        return 'Started reading';
      case 'READING_END':
        return 'Finished reading';
      case 'IMAGE_CAPTURE':
        return 'Captured background';
      default:
        return record.type;
    }
  }

  String? _readingProgressText() {
    if (record.type != 'READING_START' && record.type != 'READING_END') {
      return null;
    }

    final parts = <String>[];
    if (record.chapterId != null && record.chapterId!.isNotEmpty) {
      parts.add('Chapter ${record.chapterId}');
    }
    if (record.page != null) {
      parts.add('Page ${record.page}');
    }

    if (parts.isEmpty) {
      return null;
    }

    return parts.join(' · ');
  }

  String? _metadataValue(String key) {
    final metadata = record.metadata;
    final value = metadata?[key];
    if (value is String) {
      return value.trim().isEmpty ? null : value.trim();
    }
    return value?.toString();
  }

  List<String> _resolveSearchOptionLabels(Map<String, dynamic> metadata) {
    final sourceKey = metadata['source'];
    if (sourceKey is! String || sourceKey.isEmpty) {
      return const [];
    }

    final source = ComicSource.find(sourceKey);
    final searchOptions = source?.searchPageData?.searchOptions;
    if (searchOptions == null || searchOptions.isEmpty) {
      return const [];
    }

    final rawOptions = metadata['options'];
    if (rawOptions is! List || rawOptions.isEmpty) {
      return const [];
    }

    String formatLabel(String label, String optionGroupLabel) {
      final trimmed = label.trim();
      if (trimmed.isEmpty) {
        return '';
      }
      final title = optionGroupLabel.trim();
      if (int.tryParse(trimmed) != null && title.isNotEmpty) {
        return '$title: $trimmed';
      }
      return trimmed;
    }

    final labels = <String>[];
    for (int i = 0; i < searchOptions.length; i++) {
      final optionGroup = searchOptions[i];
      if (i >= rawOptions.length) {
        continue;
      }

      if (optionGroup.type == 'multi-select') {
        final currentValue = rawOptions[i];
        if (currentValue is! String) {
          continue;
        }

        Set<String>? currentKeys;
        try {
          final decodedCurrent = jsonDecode(currentValue);
          if (decodedCurrent is List) {
            currentKeys = decodedCurrent
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toSet();
          }
        } catch (_) {}

        if (currentKeys == null) {
          continue;
        }

        Set<String>? defaultKeys;
        final defaultValStr = optionGroup.defaultVal;
        if (defaultValStr != null) {
          try {
            final decodedDefault = jsonDecode(defaultValStr);
            if (decodedDefault is List) {
              defaultKeys = decodedDefault
                  .map((e) => e.toString().trim())
                  .where((s) => s.isNotEmpty)
                  .toSet();
            }
          } catch (_) {}
        }

        if (defaultKeys != null && setEquals(currentKeys, defaultKeys)) {
          continue;
        }

        if (currentKeys.isEmpty) {
          continue;
        }

        for (final entry in optionGroup.options.entries) {
          if (currentKeys.contains(entry.key)) {
            final formatted = formatLabel(entry.value, optionGroup.label);
            if (formatted.isNotEmpty) {
              labels.add(formatted);
            }
          }
        }
        continue;
      }

      final currentKey = rawOptions[i]?.toString().trim() ?? '';
      if (currentKey.isEmpty) {
        continue;
      }

      String? defaultKey;
      final defaultVal = optionGroup.defaultVal;
      if (defaultVal != null) {
        if (defaultVal.isEmpty) {
          defaultKey = '';
        } else {
          try {
            final decoded = jsonDecode(defaultVal);
            if (decoded is String || decoded is num || decoded is bool) {
              defaultKey = decoded.toString().trim();
            } else {
              defaultKey = defaultVal.trim();
            }
          } catch (_) {
            defaultKey = defaultVal.trim();
          }
        }
      }
      defaultKey ??= optionGroup.options.keys.firstOrNull?.trim();

      if (defaultKey != null && currentKey == defaultKey) {
        continue;
      }

      final rawLabel = (optionGroup.options[currentKey] ?? currentKey).trim();
      final formatted = formatLabel(rawLabel, optionGroup.label);
      if (formatted.isNotEmpty && !labels.contains(formatted)) {
        labels.add(formatted);
      }
    }

    return labels;
  }

  Widget _buildComicEventCover(BuildContext context) {
    final cover = _metadataValue('cover');
    final container = Container(
      width: 84,
      height: 112,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Icon(Icons.image_outlined, size: 28),
    );

    if (cover == null || cover.isEmpty) {
      return container;
    }

    return Container(
      width: 84,
      height: 112,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedImage(
        image: venera_image_provider.CachedImageProvider(
          cover,
          sourceKey: _metadataValue('sourceKey'),
          cid: record.comicId,
        ),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      ),
    );
  }

  Widget _buildComicEventCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final title = _metadataValue('title') ?? record.comicId ?? 'Unknown comic';
    final sourceKey = _metadataValue('sourceKey');
    final readingProgress = _readingProgressText();

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          record.type == 'FAVORITE_ADD'
                              ? Icons.bookmark_added_outlined
                              : record.type == 'FAVORITE_REMOVE'
                              ? Icons.bookmark_remove_outlined
                              : record.type == 'READING_START'
                              ? Icons.auto_stories_outlined
                              : record.type == 'READING_END'
                              ? Icons.bookmark_outline
                              : Icons.visibility_outlined,
                          size: 16,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _actionLabel(),
                            style: textTheme.titleSmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: formatFullTime(record.time),
                    child: Text(
                      formatRelativeTime(record.time),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildComicEventCover(context),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 8),
                        if (sourceKey != null && sourceKey.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.tertiaryContainer,
                                borderRadius: const BorderRadius.all(
                                  Radius.circular(8),
                                ),
                              ),
                              child: Text(
                                "${sourceKey[0].toUpperCase()}${sourceKey.substring(1).toLowerCase()}",
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        if (readingProgress != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            readingProgress,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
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

  Widget _buildImageFavoriteAddCard(BuildContext context) {
    final meta = record.metadata ?? const {};
    final sourceKey = meta['sourceKey']?.toString();
    final imageKey = meta['imageKey']?.toString();
    final page = record.page;
    final cid = record.comicId;
    final eid = record.chapterId;
    final epRaw = meta['ep'];
    final ep = epRaw is num
        ? epRaw.toInt()
        : epRaw is String
        ? int.tryParse(epRaw)
        : null;
    final epName = meta['epName']?.toString() ?? '';
    final title = meta['title']?.toString() ?? cid ?? 'Unknown comic';

    if (sourceKey == null ||
        sourceKey.isEmpty ||
        imageKey == null ||
        imageKey.isEmpty ||
        page == null ||
        cid == null ||
        cid.isEmpty ||
        eid == null ||
        eid.isEmpty ||
        ep == null) {
      return _buildComicEventCard(context);
    }

    final imageFavorite = ImageFavorite(
      page,
      imageKey,
      false,
      eid,
      cid,
      ep,
      sourceKey,
      epName,
    );

    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 84,
                height: 112,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: AnimatedImage(
                  image: ImageFavoritesProvider(imageFavorite),
                  fit: BoxFit.cover,
                  width: 84,
                  height: 112,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.bookmark_added_outlined,
                          size: 16,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Collected image',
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
                          message: formatFullTime(record.time),
                          child: Text(
                            formatRelativeTime(record.time),
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      title,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    if (sourceKey.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                        decoration: BoxDecoration(
                          color: colors.tertiaryContainer,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(8),
                          ),
                        ),
                        child: Text(
                          sourceKey,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      epName.isNotEmpty ? '$epName · P$page' : 'P$page',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchEventCard(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final metadata = record.metadata ?? const {};
    final query = metadata['query'] as String? ?? '';
    final aggregated = metadata['aggregated'] as bool? ?? false;
    final source = metadata['source'] as String?;
    final optionLabels = _resolveSearchOptionLabels(metadata);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(Icons.search, size: 16, color: colors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Searched',
                            style: textTheme.titleSmall?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: formatFullTime(record.time),
                    child: Text(
                      formatRelativeTime(record.time),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      query.isNotEmpty ? query : 'Empty query',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (aggregated)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.tertiaryContainer,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(8),
                          ),
                        ),
                        child: Text(
                          'Aggregated',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    )
                  else if (source != null && source.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.tertiaryContainer,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(8),
                          ),
                        ),
                        child: Text(
                          source,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                ],
              ),
              if (optionLabels.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: optionLabels.map((label) {
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest.withValues(
                          alpha: 0.85,
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        label,
                        style: textTheme.labelSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoChip(
    BuildContext context, {
    required String label,
    required String value,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$label: $value',
        style: Theme.of(context).textTheme.labelSmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final metadata = record.metadata ?? const {};
    final isComicEvent =
        _comicEventTypes.contains(record.type) &&
        record.comicId != null &&
        record.comicId!.isNotEmpty;

    if (record.type == 'IMAGE_FAVORITE_ADD') {
      final hasRequiredSnapshotFields =
          record.comicId != null &&
          record.comicId!.isNotEmpty &&
          record.page != null &&
          record.chapterId != null &&
          record.chapterId!.isNotEmpty &&
          metadata['sourceKey']?.toString().trim().isNotEmpty == true &&
          metadata['imageKey']?.toString().trim().isNotEmpty == true &&
          metadata['ep'] != null;

      if (hasRequiredSnapshotFields) {
        return _buildImageFavoriteAddCard(context);
      }
    }

    if (isComicEvent) {
      return _buildComicEventCard(context);
    }

    if (record.type == 'SEARCH') {
      return _buildSearchEventCard(context);
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      record.type,
                      style: textTheme.titleMedium?.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: formatFullTime(record.time),
                    child: Text(
                      formatRelativeTime(record.time),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _infoChip(
                    context,
                    label: 'Comic',
                    value: record.comicId ?? '—',
                  ),
                  _infoChip(
                    context,
                    label: 'Type',
                    value: record.comicType?.toString() ?? '—',
                  ),
                  _infoChip(context, label: 'Source', value: getSourceLabel()),
                  _infoChip(
                    context,
                    label: 'Chapter',
                    value: record.chapterId ?? '—',
                  ),
                  _infoChip(
                    context,
                    label: 'Page',
                    value: record.page?.toString() ?? '—',
                  ),
                  _infoChip(
                    context,
                    label: 'Session',
                    value: record.sessionId ?? '—',
                  ),
                ],
              ),
              if (metadata.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('Metadata', style: textTheme.labelLarge),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: 0.35,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    getMetadataText(),
                    style: textTheme.bodySmall,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
