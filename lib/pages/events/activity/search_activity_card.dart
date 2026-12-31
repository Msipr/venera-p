import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'activity_header.dart';

/// Presentation card for search activity.
///
/// Displays:
/// - Search query
/// - sourceKey (when available)
/// - Formatted search options (when available)
///
/// Search options are displayed only in the UI layer; rawOptions is never
/// modified. Navigation is delegated to caller via callback.
///
/// This is a presentation-only component with no database access or navigation.
class SearchActivityCard extends StatelessWidget {
  const SearchActivityCard({required this.activity, this.onTap, super.key});

  final SearchActivity activity;
  final ValueChanged<SearchActivity>? onTap;

  /// Helper to format a single option label.
  ///
  /// Rule: if label is pure numeric AND group/title is non-empty,
  /// format as "$title: $label". Otherwise just return the label.
  static String _formatLabel(String label, String optionGroupLabel) {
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

  /// Resolves search options to human-readable labels.
  ///
  /// This is the presentation-layer resolver. It:
  /// 1. Looks up the ComicSource and its searchOptions
  /// 2. Iterates through rawOptions
  /// 3. Handles multi-select and single-select option groups
  /// 4. Skips default values
  /// 5. Formats labels using the "$title: $value" rule for numeric labels
  ///
  /// Never modifies activity.rawOptions.
  List<String> _resolveSearchOptionLabels() {
    if (activity.sourceKey == null || activity.sourceKey!.isEmpty) {
      return const [];
    }

    final source = ComicSource.find(activity.sourceKey!);
    final searchOptions = source?.searchPageData?.searchOptions;
    if (searchOptions == null || searchOptions.isEmpty) {
      return const [];
    }

    if (activity.rawOptions.isEmpty) {
      return const [];
    }

    final labels = <String>[];

    for (int i = 0; i < searchOptions.length; i++) {
      final optionGroup = searchOptions[i];
      if (i >= activity.rawOptions.length) {
        continue;
      }

      // Handle multi-select option groups
      if (optionGroup.type == 'multi-select') {
        final currentValue = activity.rawOptions[i];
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

        // Skip if same as default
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

        if (defaultKeys != null && _setsEqual(currentKeys, defaultKeys)) {
          continue;
        }

        if (currentKeys.isEmpty) {
          continue;
        }

        // Add each selected option
        for (final entry in optionGroup.options.entries) {
          if (currentKeys.contains(entry.key)) {
            final formatted = _formatLabel(entry.value, optionGroup.label);
            if (formatted.isNotEmpty) {
              labels.add(formatted);
            }
          }
        }
        continue;
      }

      // Handle single-select option groups
      final currentKey = activity.rawOptions[i]?.toString().trim() ?? '';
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
      final formatted = _formatLabel(rawLabel, optionGroup.label);
      if (formatted.isNotEmpty && !labels.contains(formatted)) {
        labels.add(formatted);
      }
    }

    return labels;
  }

  /// Simple set equality check.
  static bool _setsEqual<T>(Set<T> a, Set<T> b) {
    if (a.length != b.length) return false;
    return a.every((e) => b.contains(e));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final optionLabels = _resolveSearchOptionLabels();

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
              Text(
                activity.query,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (activity.sourceKey != null &&
                  activity.sourceKey!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                  ),
                  child: Text(
                    "${activity.sourceKey![0].toUpperCase()}${activity.sourceKey!.substring(1).toLowerCase()}",
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
              if (optionLabels.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: optionLabels
                      .map(
                        (label) => Chip(
                          label: Text(label),
                          visualDensity: VisualDensity.compact,
                          backgroundColor: colors.surfaceContainerHighest,
                          labelStyle: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
