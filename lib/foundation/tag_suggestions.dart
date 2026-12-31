import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/utils/tags_translation.dart';

class TagSuggestion {
  final String rawInputMatchedTag;
  final String englishName;
  final String? chineseName;
  final String? namespace;
  final String canonicalName;
  final int occurrenceCount;

  const TagSuggestion({
    required this.rawInputMatchedTag,
    required this.englishName,
    this.chineseName,
    this.namespace,
    required this.canonicalName,
    this.occurrenceCount = 1,
  });

  TagSuggestion copyWith({
    int? occurrenceCount,
  }) {
    return TagSuggestion(
      rawInputMatchedTag: rawInputMatchedTag,
      englishName: englishName,
      chineseName: chineseName,
      namespace: namespace,
      canonicalName: canonicalName,
      occurrenceCount: occurrenceCount ?? this.occurrenceCount,
    );
  }
}

/// Pure function for matching tag suggestions.
/// All external dependencies (translationData, tagMappingLookup, extraTags) are injected as parameters.
List<TagSuggestion> matchTagSuggestions({
  required String query,
  required Map<String, Map<String, String>> translationData,
  Map<String, String>? tagMappingLookup,
  List<String>? extraTags,
  bool enableTagsTranslate = true,
  int limit = 100,
}) {
  final cleanQuery = query.trim();
  if (cleanQuery.isEmpty) return const [];

  final textToMatch = cleanQuery.contains(' ')
      ? cleanQuery.split(' ').last.trim()
      : cleanQuery;
  if (textToMatch.isEmpty) return const [];

  final textLower = textToMatch.toLowerCase();

  bool check(String key, String value) {
    final kLower = key.toLowerCase();
    final vLower = value.toLowerCase();

    if (kLower.length >= textLower.length &&
            kLower.substring(0, textLower.length) == textLower ||
        (kLower.contains(' ') &&
            kLower.split(' ').last.length >= textLower.length &&
            kLower.split(' ').last.substring(0, textLower.length) == textLower)) {
      return true;
    } else if (vLower.length >= textLower.length && vLower.contains(textLower)) {
      return true;
    }
    return false;
  }

  final Map<String, TagSuggestion> suggestionsMap = {};

  // 1. TagsTranslation dictionaries
  if (enableTagsTranslate) {
    translationData.forEach((namespace, tagMap) {
      tagMap.forEach((englishKey, chineseVal) {
        if (suggestionsMap.length >= limit) return;

        if (check(englishKey, chineseVal)) {
          final rawTag = namespace.isNotEmpty ? '$namespace:$englishKey' : englishKey;
          final canonical = tagMappingLookup?[englishKey] ??
              tagMappingLookup?[rawTag] ??
              englishKey;

          if (suggestionsMap.containsKey(canonical)) {
            final existing = suggestionsMap[canonical]!;
            suggestionsMap[canonical] = existing.copyWith(
              occurrenceCount: existing.occurrenceCount + 1,
            );
          } else {
            suggestionsMap[canonical] = TagSuggestion(
              rawInputMatchedTag: englishKey,
              englishName: englishKey,
              chineseName: chineseVal,
              namespace: namespace.isNotEmpty ? namespace : null,
              canonicalName: canonical,
            );
          }
        }
      });
    });
  }

  // 2. Extra tags (from local favorites, search history, or tag mapping)
  if (extraTags != null) {
    for (final rawTag in extraTags) {
      if (suggestionsMap.length >= limit) break;

      String? namespace;
      String tagName = rawTag;
      final colonIdx = rawTag.indexOf(':');
      if (colonIdx != -1) {
        namespace = rawTag.substring(0, colonIdx);
        tagName = rawTag.substring(colonIdx + 1);
      }

      String? chineseVal;
      if (namespace != null && namespace.isNotEmpty) {
        chineseVal = translationData[namespace]?[tagName];
      } else {
        for (final map in translationData.values) {
          if (map.containsKey(tagName)) {
            chineseVal = map[tagName];
            break;
          }
        }
      }

      if (check(tagName, chineseVal ?? tagName)) {
        final canonical = tagMappingLookup?[tagName] ??
            tagMappingLookup?[rawTag] ??
            tagName;

        if (suggestionsMap.containsKey(canonical)) {
          final existing = suggestionsMap[canonical]!;
          suggestionsMap[canonical] = existing.copyWith(
            occurrenceCount: existing.occurrenceCount + 1,
          );
        } else {
          suggestionsMap[canonical] = TagSuggestion(
            rawInputMatchedTag: tagName,
            englishName: tagName,
            chineseName: chineseVal,
            namespace: namespace,
            canonicalName: canonical,
          );
        }
      }
    }
  }

  return suggestionsMap.values.toList();
}

/// Thin wrapper function for production use, passing real singletons/data.
List<TagSuggestion> findTagSuggestions({
  required String query,
  String? sourceKey,
  bool? enableTagsTranslateOverride,
  bool includeSynonyms = false,
  int limit = 100,
}) {
  final source = sourceKey != null ? ComicSource.find(sourceKey) : null;
  final enableTagsTranslate = enableTagsTranslateOverride ?? source?.enableTagsTranslate ?? true;

  final translationData = TagsTranslation.data;

  Map<String, String>? tagMappingLookup;
  if (includeSynonyms) {
    try {
      tagMappingLookup = TagMappingManager().buildLookup();
    } catch (_) {}
  }

  final extraTags = <String>{};

  // Local favorites tags
  try {
    final favComics = LocalFavoritesManager().getAllComics();
    for (final c in favComics) {
      if (c.tags.isNotEmpty) {
        extraTags.addAll(c.tags);
      }
    }
  } catch (_) {}

  // Tag mapping canonical names & aliases
  if (tagMappingLookup != null) {
    extraTags.addAll(tagMappingLookup.keys);
    extraTags.addAll(tagMappingLookup.values);
  }

  return matchTagSuggestions(
    query: query,
    translationData: translationData,
    tagMappingLookup: tagMappingLookup,
    extraTags: extraTags.toList(),
    enableTagsTranslate: enableTagsTranslate,
    limit: limit,
  );
}
