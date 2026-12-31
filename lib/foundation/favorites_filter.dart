import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/utils/opencc.dart';

/// Pure data query for local favorites filtering.
class FavoritesFilterQuery {
  final List<String> sources;
  final List<String> includeTags;
  final List<String> excludeTags;
  final String includeMode; // 'all' or 'any'
  final String keyword;
  final String readStatus; // 'All', 'UnCompleted', 'Completed'
  final String folder;
  final bool showDateTags;

  const FavoritesFilterQuery({
    this.sources = const [],
    this.includeTags = const [],
    this.excludeTags = const [],
    this.includeMode = 'all',
    this.keyword = '',
    this.readStatus = 'All',
    this.folder = '',
    this.showDateTags = false,
  });

  bool get isEmpty =>
      sources.isEmpty &&
      includeTags.isEmpty &&
      excludeTags.isEmpty &&
      keyword.trim().isEmpty &&
      readStatus == 'All';

  FavoritesFilterQuery copyWith({
    List<String>? sources,
    List<String>? includeTags,
    List<String>? excludeTags,
    String? includeMode,
    String? keyword,
    String? readStatus,
    String? folder,
    bool? showDateTags,
  }) {
    return FavoritesFilterQuery(
      sources: sources ?? this.sources,
      includeTags: includeTags ?? this.includeTags,
      excludeTags: excludeTags ?? this.excludeTags,
      includeMode: includeMode ?? this.includeMode,
      keyword: keyword ?? this.keyword,
      readStatus: readStatus ?? this.readStatus,
      folder: folder ?? this.folder,
      showDateTags: showDateTags ?? this.showDateTags,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sources': sources,
      'includeTags': includeTags,
      'excludeTags': excludeTags,
      'includeMode': includeMode,
      'keyword': keyword,
      'readStatus': readStatus,
      'folder': folder,
      'showDateTags': showDateTags,
    };
  }

  factory FavoritesFilterQuery.fromJson(Map<String, dynamic> json) {
    return FavoritesFilterQuery(
      sources: (json['sources'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      includeTags: (json['includeTags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      excludeTags: (json['excludeTags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      includeMode: json['includeMode'] as String? ?? 'all',
      keyword: json['keyword'] as String? ?? '',
      readStatus: json['readStatus'] as String? ?? 'All',
      folder: json['folder'] as String? ?? '',
      showDateTags: json['showDateTags'] as bool? ?? false,
    );
  }
}

/// Regex to classify date-like tags.
/// Supports:
/// - 2026-04-16, 2026/04/16, 2026.04.16
/// - 更新：2026-04-16, 更新:2026-04-16
/// - 2026年04月16日, 2026年04月
/// Pure 4-digit years like '2024' are NOT matched as date tags.
final RegExp dateTagRegExp = RegExp(
  r'^(?:更新[:：]\s*)?\d{4}(?:[-/.]\d{1,2}(?:[-/.]\d{1,2})?|年\d{1,2}月(?:\d{1,2}日)?)$',
);

bool isDateLikeTag(String tag) {
  var clean = tag.trim();
  if (clean.contains(':')) {
    final colonIdx = clean.indexOf(':');
    clean = clean.substring(colonIdx + 1).trim();
  }
  return dateTagRegExp.hasMatch(clean);
}

/// Normalizes tag lookup keys using OpenCC and trim/lowercase (matching TagMatcher).
String normalizeTagKey(String text) {
  var clean = text.trim().toLowerCase();
  return OpenCC.traditionalToSimplified(clean);
}

/// Resolves a raw tag to its canonical name using [lookup] snapshot from TagMappingManager.
/// Tries both "namespace:name" and "name" keys.
String resolveCanonicalTag(String rawTag, Map<String, String> lookup) {
  if (lookup.isEmpty) return rawTag;
  final clean = rawTag.trim();
  if (clean.isEmpty) return rawTag;

  final normFull = normalizeTagKey(clean);
  if (lookup.containsKey(normFull)) {
    return lookup[normFull]!;
  }
  if (lookup.containsKey(clean)) {
    return lookup[clean]!;
  }

  if (clean.contains(':')) {
    final colonIdx = clean.indexOf(':');
    final name = clean.substring(colonIdx + 1).trim();
    final normName = normalizeTagKey(name);
    if (lookup.containsKey(normName)) {
      return lookup[normName]!;
    }
    if (lookup.containsKey(name)) {
      return lookup[name]!;
    }
  }

  return rawTag;
}

/// TagAliasKeysFunction implementation that connects TagMappingManager's lookup map to TagMatcher.
Iterable<String>? createTagAliasKeysFunction(
  Map<String, String> lookup,
  String? sourceKey,
  String namespace,
  String name,
) {
  if (lookup.isEmpty) return null;

  final fullTag = namespace.isNotEmpty ? '$namespace:$name' : name;
  final canonical = resolveCanonicalTag(fullTag, lookup);
  final normFull = normalizeTagKey(fullTag);

  if (lookup.containsKey(fullTag) ||
      lookup.containsKey(normFull) ||
      lookup.values.contains(canonical) ||
      canonical != fullTag) {
    return [canonical];
  }

  if (namespace.isNotEmpty) {
    final canonicalName = resolveCanonicalTag(name, lookup);
    final normName = normalizeTagKey(name);
    if (lookup.containsKey(name) ||
        lookup.containsKey(normName) ||
        lookup.values.contains(canonicalName) ||
        canonicalName != name) {
      return [canonicalName];
    }
  }

  return null;
}

/// Helper to get combined deduplicated raw/translated tags for a FavoriteItem.
/// Known limitation note:
/// Comic tags in SQLite database (`tags` and `translated_tags`) are stored as comma-separated strings (`tag1,tag2`).
/// Tags containing literal commas cannot be split cleanly and will be treated as separate tag parts.
/// We maintain this storage format without modification per specification constraints.
List<String> getCombinedItemTags(FavoriteItem comic) {
  final set = <String>{};
  for (final tag in comic.tags) {
    final trimmed = tag.trim();
    if (trimmed.isNotEmpty) {
      set.add(trimmed);
    }
  }
  return set.toList();
}

/// Calculates comic tag counts in the current scope.
///
/// PER-COMIC DEDUPLICATION COUNTING:
/// For each comic in [comics], merges its tags and translated_tags, resolves each tag
/// to its canonical name using [lookup], deduplicates canonical names PER COMIC, and then
/// increments the count for each canonical tag.
Map<String, int> computeTagCounts({
  required List<FavoriteItem> comics,
  required Map<String, String> lookup,
  required bool showDateTags,
}) {
  final counts = <String, int>{};

  for (final comic in comics) {
    final combinedTags = getCombinedItemTags(comic);
    final comicCanonicalTags = <String>{};

    for (final rawTag in combinedTags) {
      if (!showDateTags && isDateLikeTag(rawTag)) {
        continue;
      }
      final canonical = resolveCanonicalTag(rawTag, lookup);
      if (canonical.trim().isNotEmpty) {
        comicCanonicalTags.add(canonical.trim());
      }
    }

    for (final tag in comicCanonicalTags) {
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
  }

  return counts;
}

/// Pure filter function for local favorites.
List<FavoriteItem> applyFavoritesFilter({
  required List<FavoriteItem> comics,
  required FavoritesFilterQuery query,
  required TagMatcher tagMatcher,
  required Map<String, String> lookup,
  HistoryManager? historyManager,
}) {
  if (comics.isEmpty) return const [];

  return comics.where((comic) {
    // 1. Source filter
    if (query.sources.isNotEmpty) {
      final comicSourceKey = comic.sourceKey;
      if (!query.sources.contains(comicSourceKey)) {
        return false;
      }
    }

    // 2. Reading status filter
    if (query.readStatus != 'All' && historyManager != null) {
      final history = historyManager.find(
        comic.id,
        ComicType(comic.sourceKey.hashCode),
      );
      if (query.readStatus == 'UnCompleted') {
        if (history != null && history.page == history.maxPage) {
          return false;
        }
      } else if (query.readStatus == 'Completed') {
        if (history == null || history.page != history.maxPage) {
          return false;
        }
      }
    }

    // Combined tags for TagMatcher
    final combinedTags = getCombinedItemTags(comic);

    // 3. Exclude tags filter (Hit any => exclude)
    if (query.excludeTags.isNotEmpty) {
      for (final exTag in query.excludeTags) {
        if (tagMatcher.matches(combinedTags, exTag, sourceKey: comic.sourceKey)) {
          return false;
        }
      }
    }

    // 4. Include tags filter
    if (query.includeTags.isNotEmpty) {
      if (query.includeMode == 'any') {
        final matchedAny = tagMatcher.matchesAny(
          combinedTags,
          query.includeTags,
          sourceKey: comic.sourceKey,
        );
        if (!matchedAny) return false;
      } else {
        // default 'all'
        final matchedAll = tagMatcher.matchesAll(
          combinedTags,
          query.includeTags,
          sourceKey: comic.sourceKey,
        );
        if (!matchedAll) return false;
      }
    }

    // 5. Keyword search filter
    if (query.keyword.trim().isNotEmpty) {
      if (!_matchKeyword(query.keyword, comic)) {
        return false;
      }
    }

    return true;
  }).toList();
}

bool _matchKeyword(String keyword, FavoriteItem comic) {
  final hasUpper = keyword.contains(RegExp(r'[A-Z]'));
  if (matchKeywordCore(keyword, comic, hasUpper)) {
    return true;
  }
  if (OpenCC.hasChineseSimplified(keyword)) {
    final tKeyword = OpenCC.simplifiedToTraditional(keyword);
    if (matchKeywordCore(tKeyword, comic, hasUpper)) {
      return true;
    }
  }
  if (OpenCC.hasChineseTraditional(keyword)) {
    final sKeyword = OpenCC.traditionalToSimplified(keyword);
    if (matchKeywordCore(sKeyword, comic, hasUpper)) {
      return true;
    }
  }
  return false;
}

bool matchKeywordCore(String keyword, FavoriteItem comic, bool searchHasUpper) {
  final list = keyword.split(' ');
  for (var k in list) {
    if (k.isEmpty) continue;
    if (_checkKeyWordMatch(k, comic.title, false, searchHasUpper)) {
      continue;
    } else if (comic.subtitle != null &&
        _checkKeyWordMatch(k, comic.subtitle!, false, searchHasUpper)) {
      continue;
    } else if (comic.tags.any((tag) {
      if (_checkKeyWordMatch(k, tag, true, searchHasUpper)) {
        return true;
      } else if (tag.contains(':') &&
          _checkKeyWordMatch(k, tag.split(':')[1], true, searchHasUpper)) {
        return true;
      }
      return false;
    })) {
      continue;
    } else if (_checkKeyWordMatch(k, comic.author, true, searchHasUpper)) {
      continue;
    }
    return false;
  }
  return true;
}

bool _checkKeyWordMatch(
  String keyword,
  String compare,
  bool needEqual,
  bool searchHasUpper,
) {
  String temp = compare;
  if (!searchHasUpper) {
    temp = temp.toLowerCase();
  }
  if (needEqual) {
    return keyword == temp;
  }
  return temp.contains(keyword);
}
