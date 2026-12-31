/// Constants for explicit cache types stored in `cache.db.type`.
class StorageCacheType {
  /// Online reading slice / comic page image cache.
  static const String comicPage = 'comic_page';

  /// Thumbnail / cover image cache.
  static const String thumbnail = 'thumbnail';
}

/// Logical classification categories for cached items in Venera-P Storage Manager.
enum StorageCacheCategory {
  /// Online reading page slices belonging to a specific comic and chapter.
  readingSlice,

  /// Comic cover or thumbnail image cache.
  coverThumbnail,

  /// Unclassified, orphaned, or non-comic caches (avatars, generic thumbnails, etc.).
  unclassified,
}

/// Structured parse result for a cache key and record.
class StorageCacheKeyParsed {
  final String key;
  final StorageCacheCategory category;
  final String? sourceKey;
  final String? comicId;
  final String? chapterEid;
  final String? rawType;
  final String imageKeyOrUrl;

  const StorageCacheKeyParsed({
    required this.key,
    required this.category,
    this.sourceKey,
    this.comicId,
    this.chapterEid,
    this.rawType,
    required this.imageKeyOrUrl,
  });

  /// Whether this cache item has reliably confirmed comic attribution (sourceKey and comicId).
  bool get isComicAttributed =>
      sourceKey != null &&
      sourceKey!.isNotEmpty &&
      sourceKey != 'null' &&
      comicId != null &&
      comicId!.isNotEmpty &&
      comicId != 'null';

  /// Whether this cache item represents a single-episode chapter convention ('0' or '').
  bool get isSingleEpisodeBranch =>
      chapterEid == '0' || (chapterEid != null && chapterEid!.isEmpty);

  @override
  String toString() =>
      'StorageCacheKeyParsed(category: $category, sk: $sourceKey, cid: $comicId, eid: $chapterEid, type: $rawType)';
}

/// Unified classifier and key parser for Storage Manager Stage 3B-2.
///
/// Implements strict classification precedence:
/// 1. Explicit `cache.db.type` tag if present (`comic_page` vs `thumbnail`);
/// 2. Anchored legacy matching using known `(sourceKey, comicId)` or `knownSourceKeys`;
/// 3. Fail-closed fallback to `unclassified` (never guess).
abstract class StorageCacheClassifier {
  /// Unifies SQL LIKE escaping for SQLite queries using [escapeChar] (default `/`).
  ///
  /// Properly escapes [escapeChar], `%`, and `_`.
  static String escapeSqlLike(String val, [String escapeChar = '/']) {
    return val
        .replaceAll(escapeChar, '$escapeChar$escapeChar')
        .replaceAll('%', '$escapeChar%')
        .replaceAll('_', '${escapeChar}_');
  }

  /// Classifies a cache entry in the context of a target comic `(targetSourceKey, targetComicId)`.
  ///
  /// Solves the `@` in URL boundary by anchoring matches to target sourceKey and comicId from the right.
  static StorageCacheKeyParsed classifySingleComic({
    required String key,
    String? type,
    required String targetSourceKey,
    required String targetComicId,
  }) {
    final trimmedKey = key.trim();
    final parts = trimmedKey.split('@');

    // 1. Check explicit type tag precedence
    if (type == StorageCacheType.comicPage) {
      if (parts.length >= 4) {
        final sk = parts[parts.length - 3].trim();
        final cid = parts[parts.length - 2].trim();
        if (sk == targetSourceKey && cid == targetComicId) {
          final eid = parts[parts.length - 1];
          final imgKey = parts.sublist(0, parts.length - 3).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.readingSlice,
            sourceKey: sk,
            comicId: cid,
            chapterEid: eid,
            rawType: type,
            imageKeyOrUrl: imgKey,
          );
        }
      }
      return StorageCacheKeyParsed(
        key: trimmedKey,
        category: StorageCacheCategory.unclassified,
        rawType: type,
        imageKeyOrUrl: trimmedKey,
      );
    }

    if (type == StorageCacheType.thumbnail) {
      if (parts.length >= 3) {
        final sk3 = parts[parts.length - 2].trim();
        final cid3 = parts[parts.length - 1].trim();
        if (sk3 == targetSourceKey && cid3 == targetComicId) {
          final url = parts.sublist(0, parts.length - 2).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.coverThumbnail,
            sourceKey: sk3,
            comicId: cid3,
            rawType: type,
            imageKeyOrUrl: url,
          );
        }
        if (parts.length >= 4) {
          final sk4 = parts[parts.length - 3].trim();
          final cid4 = parts[parts.length - 2].trim();
          if (sk4 == targetSourceKey && cid4 == targetComicId) {
            final url = parts.sublist(0, parts.length - 3).join('@');
            return StorageCacheKeyParsed(
              key: trimmedKey,
              category: StorageCacheCategory.coverThumbnail,
              sourceKey: sk4,
              comicId: cid4,
              chapterEid: parts[parts.length - 1],
              rawType: type,
              imageKeyOrUrl: url,
            );
          }
        }
      }
      return StorageCacheKeyParsed(
        key: trimmedKey,
        category: StorageCacheCategory.unclassified,
        rawType: type,
        imageKeyOrUrl: trimmedKey,
      );
    }

    // 2. Legacy / type IS NULL (or unrecognized type like 'application/octet-stream') anchoring
    // 2a. Check 4-part reading slice pattern anchored by target comic:
    // Pattern: $imageKey@$sourceKey@$cid@$eid
    if (parts.length >= 4) {
      final sk = parts[parts.length - 3].trim();
      final cid = parts[parts.length - 2].trim();
      if (sk == targetSourceKey && cid == targetComicId) {
        final eid = parts[parts.length - 1];
        final imgKey = parts.sublist(0, parts.length - 3).join('@');
        return StorageCacheKeyParsed(
          key: trimmedKey,
          category: StorageCacheCategory.readingSlice,
          sourceKey: sk,
          comicId: cid,
          chapterEid: eid,
          rawType: type,
          imageKeyOrUrl: imgKey,
        );
      }
    }

    // 2b. Check 3-part cover pattern anchored by target comic:
    // Pattern: $url@$sourceKey@$cid
    if (parts.length >= 3) {
      final sk = parts[parts.length - 2].trim();
      final cid = parts[parts.length - 1].trim();
      if (sk == targetSourceKey && cid == targetComicId) {
        final url = parts.sublist(0, parts.length - 2).join('@');
        return StorageCacheKeyParsed(
          key: trimmedKey,
          category: StorageCacheCategory.coverThumbnail,
          sourceKey: sk,
          comicId: cid,
          rawType: type,
          imageKeyOrUrl: url,
        );
      }
    }

    // 3. Fail-closed: not attributable to target comic
    return StorageCacheKeyParsed(
      key: trimmedKey,
      category: StorageCacheCategory.unclassified,
      rawType: type,
      imageKeyOrUrl: trimmedKey,
    );
  }

  /// Classifies a cache entry during global scanning.
  ///
  /// Uses [knownSourceKeys] to anchor legacy records and resolve ambiguity when imageKey/URL contains `@`.
  static StorageCacheKeyParsed classifyGlobal({
    required String key,
    String? type,
    Set<String>? knownSourceKeys,
  }) {
    final trimmedKey = key.trim();
    final parts = trimmedKey.split('@');

    // 1. Explicit type tag
    if (type == StorageCacheType.comicPage) {
      if (parts.length >= 4) {
        final sk = parts[parts.length - 3].trim();
        final cid = parts[parts.length - 2].trim();
        if (sk.isNotEmpty && cid.isNotEmpty && sk != 'null' && cid != 'null') {
          if (knownSourceKeys == null || knownSourceKeys.contains(sk)) {
            final eid = parts[parts.length - 1];
            final imgKey = parts.sublist(0, parts.length - 3).join('@');
            return StorageCacheKeyParsed(
              key: trimmedKey,
              category: StorageCacheCategory.readingSlice,
              sourceKey: sk,
              comicId: cid,
              chapterEid: eid,
              rawType: type,
              imageKeyOrUrl: imgKey,
            );
          }
        }
      }
      return StorageCacheKeyParsed(
        key: trimmedKey,
        category: StorageCacheCategory.unclassified,
        rawType: type,
        imageKeyOrUrl: trimmedKey,
      );
    }

    if (type == StorageCacheType.thumbnail) {
      if (parts.length >= 3) {
        final sk3 = parts[parts.length - 2].trim();
        final cid3 = parts[parts.length - 1].trim();
        if (sk3.isNotEmpty && cid3.isNotEmpty && sk3 != 'null' && cid3 != 'null') {
          if (knownSourceKeys == null || knownSourceKeys.contains(sk3)) {
            final url = parts.sublist(0, parts.length - 2).join('@');
            return StorageCacheKeyParsed(
              key: trimmedKey,
              category: StorageCacheCategory.coverThumbnail,
              sourceKey: sk3,
              comicId: cid3,
              rawType: type,
              imageKeyOrUrl: url,
            );
          }
        }
        if (parts.length >= 4) {
          final sk4 = parts[parts.length - 3].trim();
          final cid4 = parts[parts.length - 2].trim();
          if (sk4.isNotEmpty && cid4.isNotEmpty && sk4 != 'null' && cid4 != 'null') {
            if (knownSourceKeys == null || knownSourceKeys.contains(sk4)) {
              final url = parts.sublist(0, parts.length - 3).join('@');
              return StorageCacheKeyParsed(
                key: trimmedKey,
                category: StorageCacheCategory.coverThumbnail,
                sourceKey: sk4,
                comicId: cid4,
                chapterEid: parts[parts.length - 1],
                rawType: type,
                imageKeyOrUrl: url,
              );
            }
          }
        }
      }
      return StorageCacheKeyParsed(
        key: trimmedKey,
        category: StorageCacheCategory.unclassified,
        rawType: type,
        imageKeyOrUrl: trimmedKey,
      );
    }

    // 2. Legacy / type IS NULL (or unrecognized type like 'application/octet-stream')
    // Must be anchored by knownSourceKeys when provided
    if (knownSourceKeys != null) {
      // 2a. Check 4-part reading slice pattern from right:
      if (parts.length >= 4) {
        final sk = parts[parts.length - 3].trim();
        final cid = parts[parts.length - 2].trim();
        if (knownSourceKeys.contains(sk) && cid.isNotEmpty && cid != 'null') {
          final eid = parts[parts.length - 1];
          final imgKey = parts.sublist(0, parts.length - 3).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.readingSlice,
            sourceKey: sk,
            comicId: cid,
            chapterEid: eid,
            rawType: type,
            imageKeyOrUrl: imgKey,
          );
        }
      }

      // 2b. Check 3-part cover pattern from right:
      if (parts.length >= 3) {
        final sk = parts[parts.length - 2].trim();
        final cid = parts[parts.length - 1].trim();
        if (knownSourceKeys.contains(sk) && cid.isNotEmpty && cid != 'null') {
          final url = parts.sublist(0, parts.length - 2).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.coverThumbnail,
            sourceKey: sk,
            comicId: cid,
            rawType: type,
            imageKeyOrUrl: url,
          );
        }
      }
    } else {
      // Fallback structural parsing when knownSourceKeys is not provided (e.g. ad-hoc unit tests or unindexed testing)
      if (parts.length >= 4) {
        final sk = parts[parts.length - 3].trim();
        final cid = parts[parts.length - 2].trim();
        if (sk.isNotEmpty && cid.isNotEmpty && sk != 'null' && cid != 'null') {
          final eid = parts[parts.length - 1];
          final imgKey = parts.sublist(0, parts.length - 3).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.readingSlice,
            sourceKey: sk,
            comicId: cid,
            chapterEid: eid,
            rawType: type,
            imageKeyOrUrl: imgKey,
          );
        }
      }
      if (parts.length >= 3) {
        final sk = parts[parts.length - 2].trim();
        final cid = parts[parts.length - 1].trim();
        if (sk.isNotEmpty && cid.isNotEmpty && sk != 'null' && cid != 'null') {
          final url = parts.sublist(0, parts.length - 2).join('@');
          return StorageCacheKeyParsed(
            key: trimmedKey,
            category: StorageCacheCategory.coverThumbnail,
            sourceKey: sk,
            comicId: cid,
            rawType: type,
            imageKeyOrUrl: url,
          );
        }
      }
    }

    // 3. Fallback: fail-closed unclassified
    return StorageCacheKeyParsed(
      key: trimmedKey,
      category: StorageCacheCategory.unclassified,
      rawType: type,
      imageKeyOrUrl: trimmedKey,
    );
  }

  /// Parses (sourceKey, comicId) attribution from a cache key.
  ///
  /// Replaces legacy `StorageDeletionService.parseComicAttributionFromCacheKey`.
  static (String sourceKey, String comicId)? parseComicAttribution(
    String key, {
    String? type,
    Set<String>? knownSourceKeys,
  }) {
    final parsed = classifyGlobal(
      key: key,
      type: type,
      knownSourceKeys: knownSourceKeys,
    );
    if (parsed.isComicAttributed) {
      return (parsed.sourceKey!, parsed.comicId!);
    }
    return null;
  }
}
