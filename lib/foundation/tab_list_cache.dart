import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/log.dart';

// ============================================================================
// JSON Safety Validation & Canonical Serialization
// ============================================================================

/// Recursively validates that [value] contains only safe JSON types:
/// `null`, `bool`, finite `num` (rejects NaN, Infinity, -Infinity), `String`,
/// `List`, and `Map` with `String` keys.
///
/// Throws [ArgumentError] with JSON path if any illegal type is encountered.
void validateJsonSafe(dynamic value, [String path = r'$']) {
  if (value == null || value is bool || value is String) {
    return;
  }
  if (value is num) {
    if (value.isNaN || value.isInfinite) {
      throw ArgumentError('Invalid non-finite number at $path: $value');
    }
    return;
  }
  if (value is List) {
    for (var i = 0; i < value.length; i++) {
      validateJsonSafe(value[i], '$path[$i]');
    }
    return;
  }
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String) {
        throw ArgumentError(
          'Invalid non-string Map key at $path: ${entry.key} (${entry.key.runtimeType})',
        );
      }
      validateJsonSafe(entry.value, '$path.${entry.key}');
    }
    return;
  }
  throw ArgumentError(
    'Unsupported non-JSON type at $path: ${value.runtimeType} ($value)',
  );
}

/// Recursively sorts all [Map] keys in lexicographical order (ASCII/UTF-16 code units)
/// while strictly preserving [List] element ordering.
dynamic canonicalizeJsonValue(dynamic value) {
  if (value is Map) {
    final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
    final result = <String, dynamic>{};
    for (final k in sortedKeys) {
      result[k] = canonicalizeJsonValue(value[k]);
    }
    return result;
  }
  if (value is List) {
    return value.map((e) => canonicalizeJsonValue(e)).toList();
  }
  return value;
}

/// Generates a canonical, deterministically-sorted JSON string.
String toCanonicalJson(dynamic value) {
  validateJsonSafe(value);
  final canonical = canonicalizeJsonValue(value);
  return jsonEncode(canonical);
}

// ============================================================================
// CacheEntryId Generation & Path Safety
// ============================================================================

/// Generates reliable, safe unique identifiers for cache entries.
class CacheEntryIdGenerator {
  static const _uuid = Uuid();
  static final _secureRandom = Random.secure();
  static int _counter = 0;
  static final _safePattern = RegExp(r'^[a-zA-Z0-9_-]+$');

  /// Generates a reliable unique CacheEntryId matching `^[a-zA-Z0-9_-]+$`.
  /// Combines prefix, microseconds timestamp, monotonic counter, UUID v4 fragment,
  /// and secure random bits to guarantee uniqueness across processes and restarts.
  static String generate([String prefix = 'cache']) {
    _counter++;
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final uuidPart = _uuid.v4().replaceAll('-', '');
    final randomPart =
        _secureRandom.nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
    return '${prefix}_${timestamp}_${_counter}_${uuidPart.substring(0, 8)}_$randomPart';
  }

  /// Validates whether [id] is safe for filesystem usage (no directory traversal,
  /// no path separators, matching `^[a-zA-Z0-9_-]+$`).
  static bool isValidId(String id) {
    if (id.isEmpty || id.length > 200) return false;
    if (id.contains('..') || id.contains('/') || id.contains(r'\')) return false;
    return _safePattern.hasMatch(id);
  }
}

// ============================================================================
// Tag Jump Origin
// ============================================================================

/// Preserves the original query semantics when navigating from a Tag click
/// (via [PageJumpTarget]).
class TagOrigin {
  final String page; // e.g. 'search', 'category'
  final Map<String, dynamic> attributes;

  const TagOrigin({required this.page, required this.attributes});

  Map<String, dynamic> toJson() => {
        'page': page,
        'attributes': attributes,
      };

  factory TagOrigin.fromJson(Map<String, dynamic> json) => TagOrigin(
        page: json['page'] as String? ?? '',
        attributes: json['attributes'] is Map
            ? Map<String, dynamic>.from(json['attributes'] as Map)
            : const {},
      );

  factory TagOrigin.fromPageJumpTarget(PageJumpTarget target) => TagOrigin(
        page: target.page,
        attributes: target.attributes != null
            ? Map<String, dynamic>.from(target.attributes!)
            : const {},
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TagOrigin &&
          other.page == page &&
          toCanonicalJson(other.attributes) == toCanonicalJson(attributes);

  @override
  int get hashCode => Object.hash(page, toCanonicalJson(attributes));
}

// ============================================================================
// Option Schema, Fingerprints & Migration Validator
// ============================================================================

/// Represents a source search/filter option group definition and user selection.
class OptionSchema {
  final int index;
  final String label;
  final String type;
  final String defaultValue;
  final Map<String, String> options; // key (value) -> label
  final String? selectedValue;

  OptionSchema({
    required this.index,
    required this.label,
    required this.type,
    required this.defaultValue,
    required this.options,
    this.selectedValue,
  });

  /// Group structure fingerprint (independent of group index and selected value).
  /// Used to uniquely identify an option group even after groups are reordered.
  String get groupFingerprint {
    final payload = {
      'defaultValue': defaultValue,
      'label': label,
      'options': canonicalizeJsonValue(options),
      'type': type,
    };
    return sha256.convert(utf8.encode(toCanonicalJson(payload))).toString();
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        'label': label,
        'type': type,
        'defaultValue': defaultValue,
        'options': options,
        if (selectedValue != null) 'selectedValue': selectedValue,
        'groupFingerprint': groupFingerprint,
      };

  factory OptionSchema.fromJson(Map<String, dynamic> json) {
    return OptionSchema(
      index: (json['index'] as num?)?.toInt() ?? 0,
      label: json['label'] as String? ?? '',
      type: json['type'] as String? ?? 'select',
      defaultValue: json['defaultValue'] as String? ?? '',
      options: json['options'] is Map
          ? (json['options'] as Map).map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            )
          : const {},
      selectedValue: json['selectedValue'] as String?,
    );
  }

  OptionSchema copyWith({
    int? index,
    String? label,
    String? type,
    String? defaultValue,
    Map<String, String>? options,
    String? selectedValue,
  }) {
    return OptionSchema(
      index: index ?? this.index,
      label: label ?? this.label,
      type: type ?? this.type,
      defaultValue: defaultValue ?? this.defaultValue,
      options: options ?? this.options,
      selectedValue: selectedValue ?? this.selectedValue,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OptionSchema &&
          other.index == index &&
          other.label == label &&
          other.type == type &&
          other.defaultValue == defaultValue &&
          other.selectedValue == selectedValue &&
          toCanonicalJson(other.options) == toCanonicalJson(options);

  @override
  int get hashCode => Object.hash(
        index,
        label,
        type,
        defaultValue,
        selectedValue,
        toCanonicalJson(options),
      );
}

/// Generates a complete Schema fingerprint for an ordered list of option groups.
/// Includes both group indices and their respective [groupFingerprint]s.
String computeSchemaFingerprint(List<OptionSchema> schemas) {
  final payload = schemas
      .map((s) => {
            'index': s.index,
            'groupFingerprint': s.groupFingerprint,
          })
      .toList();
  return sha256.convert(utf8.encode(toCanonicalJson(payload))).toString();
}

/// Result of an option compatibility validation and migration.
class OptionCompatibilityResult {
  final List<OptionSchema> migratedSchemas;
  final List<String> migratedOptions;
  final bool isFullyCompatible;
  final bool hasDegradations;
  final List<String> degradationReasons;

  const OptionCompatibilityResult({
    required this.migratedSchemas,
    required this.migratedOptions,
    required this.isFullyCompatible,
    required this.hasDegradations,
    required this.degradationReasons,
  });
}

/// Validates and safely migrates user option selections across comic source updates.
class OptionCompatibilityValidator {
  static ({String value, bool degraded, String? reason}) _validateOptionValue(
    OptionSchema curr,
    String? savedVal,
  ) {
    if (curr.type == 'multi-select') {
      if (savedVal == null) {
        return (value: curr.defaultValue, degraded: false, reason: null);
      }
      try {
        final decoded = jsonDecode(savedVal);
        if (decoded is List) {
          final rawItems = decoded.map((e) => e.toString()).toList();
          final validItems =
              rawItems.where((k) => curr.options.containsKey(k)).toList();
          if (validItems.length == rawItems.length) {
            final allStrings = decoded.every((e) => e is String);
            return (
              value: allStrings ? savedVal : jsonEncode(validItems),
              degraded: false,
              reason: null,
            );
          }
          if (validItems.isNotEmpty) {
            return (
              value: jsonEncode(validItems),
              degraded: true,
              reason:
                  'Some multi-select values in "$savedVal" for option "${curr.label}" are no longer valid',
            );
          }
          return (
            value: curr.defaultValue,
            degraded: true,
            reason:
                'Value "$savedVal" for option "${curr.label}" is no longer valid, fallback to default "${curr.defaultValue}"',
          );
        }
      } catch (_) {}
      return (
        value: curr.defaultValue,
        degraded: true,
        reason:
            'Value "$savedVal" for option "${curr.label}" is invalid for multi-select, fallback to default "${curr.defaultValue}"',
      );
    }

    if (savedVal != null && curr.options.containsKey(savedVal)) {
      return (value: savedVal, degraded: false, reason: null);
    }
    if (savedVal == null) {
      return (value: curr.defaultValue, degraded: false, reason: null);
    }
    return (
      value: curr.defaultValue,
      degraded: true,
      reason:
          'Value "$savedVal" for option "${curr.label}" is no longer valid, fallback to default "${curr.defaultValue}"',
    );
  }

  /// Safely migrates user selections from [savedSchemas] to [currentSchemas].
  ///
  /// Migration rules:
  /// 1. Complete Schema fingerprint matches -> 100% lossless restoration.
  /// 2. If option groups are reordered, added, or removed: only matches when
  ///    there is an unambiguous 1:1 mapping (by group fingerprint or label+type).
  /// 3. If duplicate label+type or multiple candidates match -> treated as ambiguous;
  ///    falls back only that group to current defaultValue without guessing.
  /// 4. If matched group's saved value is no longer in current options -> fallback to defaultValue.
  /// 5. Valid selections in all other groups are strictly preserved.
  static OptionCompatibilityResult migrate({
    required List<OptionSchema> savedSchemas,
    required List<OptionSchema> currentSchemas,
  }) {
    final savedFingerprint = computeSchemaFingerprint(savedSchemas);
    final currentFingerprint = computeSchemaFingerprint(currentSchemas);

    // Rule 1: Schema fingerprints match -> direct lossless restoration
    if (savedFingerprint == currentFingerprint) {
      final migrated = <OptionSchema>[];
      final values = <String>[];
      final reasons = <String>[];
      var hasDegradation = false;
      for (var i = 0; i < currentSchemas.length; i++) {
        final curr = currentSchemas[i];
        final validation =
            _validateOptionValue(curr, savedSchemas[i].selectedValue);
        if (validation.degraded) {
          hasDegradation = true;
          if (validation.reason != null) {
            reasons.add(validation.reason!);
          }
        }
        migrated.add(curr.copyWith(selectedValue: validation.value));
        values.add(validation.value);
      }
      return OptionCompatibilityResult(
        migratedSchemas: migrated,
        migratedOptions: values,
        isFullyCompatible: !hasDegradation,
        hasDegradations: hasDegradation,
        degradationReasons: reasons,
      );
    }

    // Rule 2 & 3 & 4: Groups reordered, added, or removed
    final migrated = <OptionSchema>[];
    final values = <String>[];
    final reasons = <String>[];
    var hasDegradation = false;

    // Index saved schemas by groupFingerprint and label+type
    final savedByFingerprint = <String, List<OptionSchema>>{};
    final savedByLabelType = <String, List<OptionSchema>>{};
    for (final s in savedSchemas) {
      savedByFingerprint.putIfAbsent(s.groupFingerprint, () => []).add(s);
      savedByLabelType.putIfAbsent('${s.label}::${s.type}', () => []).add(s);
    }

    // Track used saved schemas to prevent multiple current groups claiming the same saved group
    final usedSavedIndices = <int>{};

    for (final curr in currentSchemas) {
      OptionSchema? matched;

      // 1. Try matching by groupFingerprint
      final fpMatches = (savedByFingerprint[curr.groupFingerprint] ?? const [])
          .where((s) => !usedSavedIndices.contains(s.index))
          .toList();

      if (fpMatches.length == 1) {
        matched = fpMatches.first;
      } else if (fpMatches.length > 1) {
        // Ambiguous match: multiple saved groups share identical fingerprint
        hasDegradation = true;
        reasons.add(
          'Ambiguous match: multiple saved groups share fingerprint for "${curr.label}" (${curr.type}), using default',
        );
      } else {
        // 2. Try matching by label + type
        final ltMatches =
            (savedByLabelType['${curr.label}::${curr.type}'] ?? const [])
                .where((s) => !usedSavedIndices.contains(s.index))
                .toList();

        if (ltMatches.length == 1) {
          matched = ltMatches.first;
        } else if (ltMatches.length > 1) {
          // Ambiguous match: duplicate label + type
          hasDegradation = true;
          reasons.add(
            'Ambiguous match: duplicate label and type "${curr.label}" (${curr.type}), using default',
          );
        }
      }

      if (matched != null) {
        usedSavedIndices.add(matched.index);
        final validation = _validateOptionValue(curr, matched.selectedValue);
        if (validation.degraded) {
          hasDegradation = true;
          if (validation.reason != null) {
            reasons.add(validation.reason!);
          }
        }
        migrated.add(curr.copyWith(selectedValue: validation.value));
        values.add(validation.value);
      } else {
        // Unmatched or ambiguous
        hasDegradation = true;
        if (!reasons.any((r) => r.contains('"${curr.label}"'))) {
          reasons.add(
            'Option group "${curr.label}" was newly added or could not be matched, using default "${curr.defaultValue}"',
          );
        }
        migrated.add(curr.copyWith(selectedValue: curr.defaultValue));
        values.add(curr.defaultValue);
      }
    }

    return OptionCompatibilityResult(
      migratedSchemas: migrated,
      migratedOptions: values,
      isFullyCompatible: !hasDegradation,
      hasDegradations: hasDegradation,
      degradationReasons: reasons,
    );
  }
}

// ============================================================================
// Query Descriptor & Deterministic Query Identity
// ============================================================================

/// Strongly-typed normalized descriptor representing a list query.
class QueryDescriptor {
  /// 'search', 'category', 'explore_single', 'ranking', 'agg_search'
  final String pageType;

  /// Source key, preserved exactly without trimming or case alterations.
  final String? sourceKey;

  final String? keyword;
  final String? categoryKey;
  final String? category;
  final dynamic categoryParam;

  /// Raw option values list (e.g. ['latest', 'all']).
  final List<String> rawOptions;

  /// Source option schema definitions persisted alongside descriptor.
  final List<OptionSchema> optionSchemas;

  final String? rankingOption;
  final TagOrigin? tagOrigin;
  final Map<String, dynamic> extraParams;

  QueryDescriptor({
    required this.pageType,
    this.sourceKey,
    this.keyword,
    this.categoryKey,
    this.category,
    this.categoryParam,
    this.rawOptions = const [],
    this.optionSchemas = const [],
    this.rankingOption,
    this.tagOrigin,
    this.extraParams = const {},
  }) {
    validateJsonSafe(extraParams, r'$.extraParams');
    if (categoryParam != null) {
      validateJsonSafe(categoryParam, r'$.categoryParam');
    }
  }

  /// Extracts the semantic query parameters used for computing [QueryIdentity].
  /// Note: [optionSchemas] is metadata about the source structure and is intentionally
  /// omitted from the query identity payload, ensuring UI display label tweaks do not
  /// alter query identity.
  Map<String, dynamic> toQueryIdentityPayload() => {
        'category': category,
        'categoryKey': categoryKey,
        'categoryParam': categoryParam,
        'extraParams': extraParams,
        'keyword': keyword,
        'pageType': pageType,
        'rankingOption': rankingOption,
        'rawOptions': rawOptions,
        'sourceKey': sourceKey,
        'tagOrigin': tagOrigin?.toJson(),
      };

  /// Computes a deterministic SHA-256 [QueryIdentity] for this query descriptor.
  String computeQueryIdentity() {
    final payload = toQueryIdentityPayload();
    final canonical = toCanonicalJson(payload);
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  Map<String, dynamic> toJson() => {
        'pageType': pageType,
        if (sourceKey != null) 'sourceKey': sourceKey,
        if (keyword != null) 'keyword': keyword,
        if (categoryKey != null) 'categoryKey': categoryKey,
        if (category != null) 'category': category,
        if (categoryParam != null) 'categoryParam': categoryParam,
        'rawOptions': rawOptions,
        if (optionSchemas.isNotEmpty)
          'optionSchemas': optionSchemas.map((s) => s.toJson()).toList(),
        if (rankingOption != null) 'rankingOption': rankingOption,
        if (tagOrigin != null) 'tagOrigin': tagOrigin!.toJson(),
        if (extraParams.isNotEmpty) 'extraParams': extraParams,
      };

  factory QueryDescriptor.fromJson(Map<String, dynamic> json) {
    final extra = json['extraParams'] is Map
        ? Map<String, dynamic>.from(json['extraParams'] as Map)
        : const <String, dynamic>{};
    validateJsonSafe(extra, r'$.extraParams');

    final catParam = json['categoryParam'];
    if (catParam != null) {
      validateJsonSafe(catParam, r'$.categoryParam');
    }

    final rawOpts = (json['rawOptions'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();

    final schemas = (json['optionSchemas'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => OptionSchema.fromJson(Map<String, dynamic>.from(m)))
        .toList();

    final tagOriginJson = json['tagOrigin'];
    final tagOrigin = tagOriginJson is Map
        ? TagOrigin.fromJson(Map<String, dynamic>.from(tagOriginJson))
        : null;

    return QueryDescriptor(
      pageType: json['pageType'] as String? ?? 'search',
      sourceKey: json['sourceKey'] as String?,
      keyword: json['keyword'] as String?,
      categoryKey: json['categoryKey'] as String?,
      category: json['category'] as String?,
      categoryParam: catParam,
      rawOptions: rawOpts,
      optionSchemas: schemas,
      rankingOption: json['rankingOption'] as String?,
      tagOrigin: tagOrigin,
      extraParams: extra,
    );
  }
}

// ============================================================================
// Pagination Mode & Pagination State
// ============================================================================

enum PaginationMode { pageNumber, nextCursor }

/// Unambiguous pagination state supporting both real page numbers and cursor batches.
class ListPaginationState {
  static const int currentVersion = 1;

  final int version;
  final PaginationMode mode;
  final List<int> loadedPages;
  final int? nextPageToLoad;
  final int? maxPage;
  final String? nextCursor;
  final bool hasMore;

  const ListPaginationState({
    this.version = currentVersion,
    required this.mode,
    required this.loadedPages,
    this.nextPageToLoad,
    this.maxPage,
    this.nextCursor,
    required this.hasMore,
  });

  /// Factory for integer page-number pagination.
  factory ListPaginationState.forPageNumber({
    required List<int> loadedPages,
    required int? nextPageToLoad,
    int? maxPage,
    required bool hasMore,
  }) {
    return ListPaginationState(
      mode: PaginationMode.pageNumber,
      loadedPages: List<int>.from(loadedPages)..sort(),
      nextPageToLoad: nextPageToLoad,
      maxPage: maxPage,
      nextCursor: null,
      hasMore: hasMore,
    );
  }

  /// Factory for cursor-based pagination.
  factory ListPaginationState.forCursor({
    required List<int> loadedPages,
    required String? nextCursor,
    required bool hasMore,
  }) {
    return ListPaginationState(
      mode: PaginationMode.nextCursor,
      loadedPages: List<int>.from(loadedPages)..sort(),
      nextPageToLoad: null,
      maxPage: null,
      nextCursor: nextCursor,
      hasMore: hasMore,
    );
  }

  /// Factory creating state from a source cursor response.
  ///
  /// Cursor handling rules:
  /// - If [cursor] is `null` or `cursor.trim().isEmpty`: sets `hasMore = false`.
  /// - If [cursor] is non-empty: sets `hasMore = true`.
  /// - Retains the exact raw cursor string without trimming its content.
  factory ListPaginationState.fromSourceCursorResponse({
    required List<int> loadedBatches,
    required String? cursor,
  }) {
    final hasMore = !(cursor == null || cursor.trim().isEmpty);
    return ListPaginationState(
      mode: PaginationMode.nextCursor,
      loadedPages: List<int>.from(loadedBatches)..sort(),
      nextCursor: cursor,
      hasMore: hasMore,
    );
  }

  /// Returns an updated cursor state after receiving a cursor response.
  ListPaginationState applyCursorResponse(String? nextCursor, int batchIndex) {
    final updatedPages = SplayTreeSet<int>.from(loadedPages)..add(batchIndex);
    final hasMore = !(nextCursor == null || nextCursor.trim().isEmpty);
    return ListPaginationState(
      mode: PaginationMode.nextCursor,
      loadedPages: updatedPages.toList(),
      nextCursor: nextCursor,
      hasMore: hasMore,
    );
  }

  Map<String, dynamic> toJson() => {
        'hasMore': hasMore,
        'loadedPages': loadedPages,
        if (maxPage != null) 'maxPage': maxPage,
        'mode': mode.name,
        if (nextCursor != null) 'nextCursor': nextCursor,
        if (nextPageToLoad != null) 'nextPageToLoad': nextPageToLoad,
        'version': version,
      };

  /// Restores state from JSON directly. Does NOT perform cursor normalization,
  /// preserving historical cache data untouched.
  factory ListPaginationState.fromJson(Map<String, dynamic> json) {
    final rawVersion = json['version'];
    if (rawVersion is! int || rawVersion != currentVersion) {
      throw FormatException('Unsupported pagination state version: $rawVersion');
    }
    final modeName = json['mode'] as String? ?? 'pageNumber';
    final mode = PaginationMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => PaginationMode.pageNumber,
    );
    final pages = (json['loadedPages'] as List? ?? const [])
        .map((e) => (e as num).toInt())
        .toList()
      ..sort();

    return ListPaginationState(
      version: rawVersion,
      mode: mode,
      loadedPages: pages,
      nextPageToLoad: (json['nextPageToLoad'] as num?)?.toInt(),
      maxPage: (json['maxPage'] as num?)?.toInt(),
      nextCursor: json['nextCursor'] as String?,
      hasMore: json['hasMore'] as bool? ?? false,
    );
  }
}

// ============================================================================
// List Cache Entry Envelope
// ============================================================================

/// Represents a persistent cache entry containing comic items and pagination state.
///
/// NOTE: Explore Mixed and MultiPart are heterogeneous list types and are explicitly
/// excluded from this model. They will be handled by independent dedicated models.
class ListCacheEntry {
  static const int currentVersion = 1;

  final int version;
  final String cacheEntryId;
  final String queryIdentity;
  final QueryDescriptor queryDescriptor;
  final ListPaginationState paginationState;
  final Map<int, List<Comic>> pagesData;
  final int updatedAt;
  int lastAccessedAt;

  ListCacheEntry({
    this.version = currentVersion,
    required this.cacheEntryId,
    required this.queryIdentity,
    required this.queryDescriptor,
    required this.paginationState,
    required this.pagesData,
    int? updatedAt,
    int? lastAccessedAt,
  })  : updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch,
        lastAccessedAt = lastAccessedAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'cacheEntryId': cacheEntryId,
        'lastAccessedAt': lastAccessedAt,
        'pagesData': {
          for (final entry in pagesData.entries)
            entry.key.toString(): entry.value.map((c) => c.toJson()).toList(),
        },
        'paginationState': paginationState.toJson(),
        'queryDescriptor': queryDescriptor.toJson(),
        'queryIdentity': queryIdentity,
        'updatedAt': updatedAt,
        'version': version,
      };

  factory ListCacheEntry.fromJson(Map<String, dynamic> json) {
    final rawVersion = json['version'];
    if (rawVersion is! int || rawVersion != currentVersion) {
      throw FormatException('Incompatible cache entry version: $rawVersion');
    }
    final ver = rawVersion;

    final cacheId = json['cacheEntryId'] as String? ?? '';
    final queryId = json['queryIdentity'] as String? ?? '';
    final descriptor = QueryDescriptor.fromJson(
      Map<String, dynamic>.from(json['queryDescriptor'] as Map),
    );
    final pagination = ListPaginationState.fromJson(
      Map<String, dynamic>.from(json['paginationState'] as Map),
    );

    final rawPages = json['pagesData'] as Map? ?? const {};
    final pages = <int, List<Comic>>{};

    final isAggSearch = descriptor.pageType == 'agg_search';
    final rawFallback = descriptor.sourceKey;
    final fallbackSourceKey = (!isAggSearch &&
            rawFallback != null &&
            rawFallback.trim().isNotEmpty)
        ? rawFallback
        : null;

    rawPages.forEach((k, v) {
      final pageNum = int.tryParse(k.toString());
      if (pageNum != null && v is List) {
        pages[pageNum] = v.whereType<Map>().map((m) {
          final comicMap = Map<String, dynamic>.from(m);
          final rawVal = comicMap['sourceKey'];

          // Strictly require String type if present (reject int, bool, Map, List, etc.)
          if (rawVal != null && rawVal is! String) {
            throw FormatException(
              'Corrupt Comic sourceKey: expected String but got ${rawVal.runtimeType} '
              'in cache entry $cacheId (comic id: ${comicMap['id']})',
            );
          }

          final rawSourceKey = rawVal as String?;
          final hasValidRaw =
              rawSourceKey != null && rawSourceKey.trim().isNotEmpty;

          String? effectiveSourceKey;
          if (hasValidRaw) {
            effectiveSourceKey = rawSourceKey;
          } else if (!isAggSearch) {
            effectiveSourceKey = fallbackSourceKey;
          }

          if (effectiveSourceKey == null || effectiveSourceKey.trim().isEmpty) {
            throw FormatException(
              'Missing valid sourceKey for Comic in cache entry $cacheId (comic id: ${comicMap['id']})',
            );
          }
          return Comic.fromJson(comicMap, effectiveSourceKey);
        }).toList();
      }
    });

    return ListCacheEntry(
      version: ver,
      cacheEntryId: cacheId,
      queryIdentity: queryId,
      queryDescriptor: descriptor,
      paginationState: pagination,
      pagesData: pages,
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
      lastAccessedAt: (json['lastAccessedAt'] as num?)?.toInt(),
    );
  }
}

// ============================================================================
// Cache Store Index & Summaries
// ============================================================================

/// Metadata summary of a cached entry stored in `index.json`.
class CacheIndexEntry {
  final String cacheEntryId;
  String queryIdentity;
  final int updatedAt;
  int lastAccessedAt;
  final String pageType;
  final int pageCount;
  final int comicCount;

  CacheIndexEntry({
    required this.cacheEntryId,
    required this.queryIdentity,
    required this.updatedAt,
    required this.lastAccessedAt,
    required this.pageType,
    required this.pageCount,
    required this.comicCount,
  });

  Map<String, dynamic> toJson() => {
        'cacheEntryId': cacheEntryId,
        'comicCount': comicCount,
        'lastAccessedAt': lastAccessedAt,
        'pageCount': pageCount,
        'pageType': pageType,
        'queryIdentity': queryIdentity,
        'updatedAt': updatedAt,
      };

  factory CacheIndexEntry.fromJson(Map<String, dynamic> json) => CacheIndexEntry(
        cacheEntryId: json['cacheEntryId'] as String? ?? '',
        queryIdentity: json['queryIdentity'] as String? ?? '',
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        lastAccessedAt: (json['lastAccessedAt'] as num?)?.toInt() ?? 0,
        pageType: json['pageType'] as String? ?? '',
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
        comicCount: (json['comicCount'] as num?)?.toInt() ?? 0,
      );
}

/// Root index container file.
class CacheStoreIndex {
  static const int currentVersion = 1;

  final int version;
  final Map<String, CacheIndexEntry> entries;

  CacheStoreIndex({
    this.version = currentVersion,
    required this.entries,
  });

  Map<String, dynamic> toJson() => {
        'entries': {
          for (final e in entries.entries) e.key: e.value.toJson(),
        },
        'version': version,
      };

  factory CacheStoreIndex.fromJson(Map<String, dynamic> json) {
    final rawVersion = json['version'];
    if (rawVersion is! int || rawVersion != currentVersion) {
      throw FormatException('Unsupported index version: $rawVersion');
    }
    final ver = rawVersion;
    final rawEntries = json['entries'] as Map? ?? const {};
    final entries = <String, CacheIndexEntry>{};
    final seenInternalIds = <String>{};
    rawEntries.forEach((k, v) {
      if (v is Map) {
        final keyStr = k.toString();
        final entry = CacheIndexEntry.fromJson(Map<String, dynamic>.from(v));
        if (entry.cacheEntryId != keyStr ||
            seenInternalIds.contains(entry.cacheEntryId)) {
          throw FormatException(
            'Corrupt index: entry key mismatch ($keyStr vs ${entry.cacheEntryId}) or duplicate internal ID',
          );
        }
        seenInternalIds.add(entry.cacheEntryId);
        entries[keyStr] = entry;
      }
    });
    return CacheStoreIndex(version: ver, entries: entries);
  }
}

/// Public summary object returned when querying candidates by [QueryIdentity].
class ListCacheEntrySummary {
  final String cacheEntryId;
  final String queryIdentity;
  final int updatedAt;
  final int lastAccessedAt;
  final String pageType;
  final int pageCount;
  final int comicCount;

  const ListCacheEntrySummary({
    required this.cacheEntryId,
    required this.queryIdentity,
    required this.updatedAt,
    required this.lastAccessedAt,
    required this.pageType,
    required this.pageCount,
    required this.comicCount,
  });

  factory ListCacheEntrySummary.fromIndexEntry(CacheIndexEntry e) =>
      ListCacheEntrySummary(
        cacheEntryId: e.cacheEntryId,
        queryIdentity: e.queryIdentity,
        updatedAt: e.updatedAt,
        lastAccessedAt: e.lastAccessedAt,
        pageType: e.pageType,
        pageCount: e.pageCount,
        comicCount: e.comicCount,
      );
}

// ============================================================================
// Asynchronous Mutation Queue
// ============================================================================

/// Guarantees strict FIFO serialized execution for all cache mutations.
class _MutationQueue {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _last = _last.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    }).catchError((_) {});
    return completer.future;
  }
}

// ============================================================================
// Reliable Disk Cache Store (TabListCacheStore)
// ============================================================================

/// Reliable, atomic, self-healing disk storage for list cache entries.
class TabListCacheStore {
  static TabListCacheStore? _instance;
  static TabListCacheStore get instance => _instance ??= TabListCacheStore();
  @visibleForTesting
  static set instance(TabListCacheStore? value) => _instance = value;

  final Directory _directory;
  final int maxEntries;
  final Duration ttl;

  final _MutationQueue _queue = _MutationQueue();
  CacheStoreIndex? _cachedIndex;

  /// Optional testing hook invoked right before writing content to temporary file.
  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile, String content)?
      testBeforeWriteTmpHook;

  /// Optional testing hook invoked right before renaming temporary file to targetFile.
  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile)? testBeforeRenameHook;

  /// Optional testing hook invoked right before restoring backup shard during rollback.
  @visibleForTesting
  Future<void> Function(File backupFile, File targetFile)?
      testBeforeRestoreBackupHook;

  TabListCacheStore({
    Directory? directory,
    this.maxEntries = 80,
    this.ttl = const Duration(days: 7),
  }) : _directory = directory ?? _resolveDefaultDirectory();

  static Directory _resolveDefaultDirectory() {
    try {
      return Directory('${App.cachePath}/tab_list_cache');
    } catch (_) {
      return Directory('.tab_list_cache');
    }
  }

  Directory get directory => _directory;
  File get _indexFile => File('${_directory.path}/index.json');
  File _shardFile(String cacheEntryId) =>
      File('${_directory.path}/$cacheEntryId.json');

  /// Reads a cache entry by [cacheEntryId].
  ///
  /// Validates shard identity, version, and content. If valid, updates [lastAccessedAt]
  /// via the serial mutation queue and flushes both the shard and index to disk.
  Future<ListCacheEntry?> read(String cacheEntryId) {
    if (!CacheEntryIdGenerator.isValidId(cacheEntryId)) {
      return Future.value(null);
    }
    return _queue.run(() async {
      await _ensureInitialized();
      final file = _shardFile(cacheEntryId);
      if (!await file.exists()) {
        if (_cachedIndex!.entries.containsKey(cacheEntryId)) {
          _cachedIndex!.entries.remove(cacheEntryId);
          await _persistIndex();
        }
        return null;
      }

      ListCacheEntry entry;
      try {
        final content = await file.readAsString();
        final json = jsonDecode(content);
        if (json is! Map) throw const FormatException('Not a JSON Map');
        entry = ListCacheEntry.fromJson(Map<String, dynamic>.from(json));
      } catch (e) {
        Log.warning('TabListCacheStore', 'Corrupt shard $cacheEntryId: $e');
        _cachedIndex!.entries.remove(cacheEntryId);
        await _persistIndex();
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }

      // Shard identity verification: filename ID must match internal ID
      if (entry.cacheEntryId != cacheEntryId) {
        Log.warning(
          'TabListCacheStore',
          'Shard filename $cacheEntryId does not match internal ID ${entry.cacheEntryId}',
        );
        _cachedIndex!.entries.remove(cacheEntryId);
        await _persistIndex();
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }

      // Update LRU access timestamp
      final now = DateTime.now().millisecondsSinceEpoch;
      entry.lastAccessedAt = now;

      // Update index entry
      final indexEntry = _cachedIndex!.entries[cacheEntryId];
      if (indexEntry != null) {
        indexEntry.lastAccessedAt = now;
      } else {
        _cachedIndex!.entries[cacheEntryId] = CacheIndexEntry(
          cacheEntryId: entry.cacheEntryId,
          queryIdentity: entry.queryIdentity,
          updatedAt: entry.updatedAt,
          lastAccessedAt: now,
          pageType: entry.queryDescriptor.pageType,
          pageCount: entry.pagesData.length,
          comicCount:
              entry.pagesData.values.fold(0, (sum, l) => sum + l.length),
        );
      }

      // Persist updated shard and index atomically
      await _atomicWriteFile(file, jsonEncode(entry.toJson()));
      await _persistIndex();

      return entry;
    });
  }

  /// Atomically writes or updates a [ListCacheEntry] to disk.
  Future<void> write(ListCacheEntry entry) {
    if (!CacheEntryIdGenerator.isValidId(entry.cacheEntryId)) {
      throw ArgumentError('Invalid cacheEntryId: ${entry.cacheEntryId}');
    }

    return _queue.run(() async {
      await _ensureInitialized();

      final file = _shardFile(entry.cacheEntryId);
      final jsonString = jsonEncode(entry.toJson());

      // If shard already exists, create temporary backup for rollback
      final existedBefore = await file.exists();
      File? backupFile;
      if (existedBefore) {
        final rand = Random().nextInt(0xFFFFFF).toRadixString(16);
        backupFile = File(
          '${file.path}.bak_${DateTime.now().microsecondsSinceEpoch}_$rand',
        );
        try {
          await file.copy(backupFile.path);
        } catch (e) {
          Log.warning('TabListCacheStore', 'Failed to create shard backup: $e');
          rethrow;
        }
      }

      // Atomic write shard first
      try {
        await _atomicWriteFile(file, jsonString);
      } catch (shardError) {
        if (backupFile != null && await backupFile.exists()) {
          try {
            await backupFile.delete();
          } catch (_) {}
        }
        rethrow;
      }

      // Update index with rollback protection on disk failure
      final previousEntry = _cachedIndex!.entries[entry.cacheEntryId];
      _cachedIndex!.entries[entry.cacheEntryId] = CacheIndexEntry(
        cacheEntryId: entry.cacheEntryId,
        queryIdentity: entry.queryIdentity,
        updatedAt: entry.updatedAt,
        lastAccessedAt: entry.lastAccessedAt,
        pageType: entry.queryDescriptor.pageType,
        pageCount: entry.pagesData.length,
        comicCount:
            entry.pagesData.values.fold(0, (sum, l) => sum + l.length),
      );

      // Atomic write index second
      try {
        await _persistIndex();
      } catch (e) {
        if (previousEntry != null) {
          _cachedIndex!.entries[entry.cacheEntryId] = previousEntry;
        } else {
          _cachedIndex!.entries.remove(entry.cacheEntryId);
        }

        // Rollback disk shard if existing entry had a backup
        if (backupFile != null && await backupFile.exists()) {
          try {
            if (testBeforeRestoreBackupHook != null) {
              await testBeforeRestoreBackupHook!(backupFile, file);
            }
            await backupFile.rename(file.path);
          } catch (restoreError) {
            Log.error(
              'TabListCacheStore',
              'Failed to restore backup shard: $restoreError',
            );
            // Retain backup file for error diagnosis and recovery!
            rethrow;
          }
        }
        rethrow;
      }

      // Success: clean up backup file
      if (backupFile != null && await backupFile.exists()) {
        try {
          await backupFile.delete();
        } catch (_) {}
      }
    });
  }

  /// Deletes a cache entry by [cacheEntryId].
  Future<void> delete(String cacheEntryId) {
    if (!CacheEntryIdGenerator.isValidId(cacheEntryId)) {
      return Future.value();
    }

    return _queue.run(() async {
      await _ensureInitialized();

      // Update index first with rollback on failure
      final removed = _cachedIndex!.entries.remove(cacheEntryId);
      if (removed != null) {
        try {
          await _persistIndex();
        } catch (e) {
          _cachedIndex!.entries[cacheEntryId] = removed;
          rethrow;
        }
      }

      // Delete shard file second
      final file = _shardFile(cacheEntryId);
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
    });
  }

  /// Finds all cached candidates matching [queryIdentity], sorted by most recently accessed.
  Future<List<ListCacheEntrySummary>> findByQueryIdentity(String queryIdentity) {
    return _queue.run(() async {
      await _ensureInitialized();

      final candidates = <ListCacheEntrySummary>[];
      final toRemove = <String>[];
      var indexModified = false;

      // 1. Check indexed candidates
      for (final e in _cachedIndex!.entries.values.toList()) {
        if (e.queryIdentity == queryIdentity) {
          final shard = _shardFile(e.cacheEntryId);
          if (!await shard.exists()) {
            toRemove.add(e.cacheEntryId);
            indexModified = true;
            continue;
          }
          // Verify actual shard on disk has matching queryIdentity, version, and filename ID
          try {
            final content = await shard.readAsString();
            final json = jsonDecode(content);
            if (json is Map) {
              final rawVersion = json['version'];
              if (rawVersion is! int || rawVersion != ListCacheEntry.currentVersion) {
                // Incompatible shard version: reject, remove from index, and clean dirty shard
                toRemove.add(e.cacheEntryId);
                indexModified = true;
                try {
                  await shard.delete();
                } catch (delErr) {
                  Log.warning(
                    'TabListCacheStore',
                    'Failed to delete incompatible shard ${shard.path}: $delErr',
                  );
                }
                continue;
              }

              final internalId = json['cacheEntryId'] as String?;
              final internalQueryId = json['queryIdentity'] as String?;

              if (internalId != e.cacheEntryId) {
                // Filename ID does not match internal ID -> reject
                toRemove.add(e.cacheEntryId);
                indexModified = true;
                continue;
              }

              if (internalQueryId == queryIdentity) {
                candidates.add(ListCacheEntrySummary.fromIndexEntry(e));
              } else {
                // Mismatch: index metadata was tampered or corrupted!
                if (internalQueryId != null && internalQueryId.isNotEmpty) {
                  e.queryIdentity = internalQueryId;
                  indexModified = true;
                } else {
                  toRemove.add(e.cacheEntryId);
                  indexModified = true;
                }
              }
            } else {
              toRemove.add(e.cacheEntryId);
              indexModified = true;
              try {
                await shard.delete();
              } catch (_) {}
            }
          } catch (_) {
            toRemove.add(e.cacheEntryId);
            indexModified = true;
            try {
              await shard.delete();
            } catch (_) {}
          }
        }
      }

      // 2. If no candidate found in index, fallback scan disk shards to recover
      // any mislabeled shards (e.g. index was tampered from Q1 to Q2)
      if (candidates.isEmpty && await _directory.exists()) {
        final entities = _directory.listSync();
        for (final entity in entities) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            if (name.endsWith('.json') && name != 'index.json') {
              final id = name.substring(0, name.length - 5);
              if (!CacheEntryIdGenerator.isValidId(id)) continue;

              final existingIndexEntry = _cachedIndex!.entries[id];
              // Only mislabeled indexed entries can be recovered!
              // Orphan shards (where existingIndexEntry == null) are unindexed
              // and must be handled by prune() or self-heal, not falsely adopted
              if (existingIndexEntry == null ||
                  existingIndexEntry.queryIdentity == queryIdentity) {
                continue;
              }

              try {
                final content = entity.readAsStringSync();
                final json = jsonDecode(content);
                if (json is Map) {
                  final rawVersion = json['version'];
                  if (rawVersion is! int || rawVersion != ListCacheEntry.currentVersion) continue;

                  final shardEntryId = json['cacheEntryId'] as String?;
                  if (shardEntryId != id) continue; // Filename ID mismatch

                  final shardQueryId = json['queryIdentity'] as String?;
                  if (shardQueryId == queryIdentity) {
                    final fullEntry =
                        ListCacheEntry.fromJson(Map<String, dynamic>.from(json));
                    final repairedEntry = CacheIndexEntry(
                      cacheEntryId: id,
                      queryIdentity: fullEntry.queryIdentity,
                      updatedAt: fullEntry.updatedAt,
                      lastAccessedAt: fullEntry.lastAccessedAt,
                      pageType: fullEntry.queryDescriptor.pageType,
                      pageCount: fullEntry.pagesData.length,
                      comicCount: fullEntry.pagesData.values
                          .fold(0, (sum, l) => sum + l.length),
                    );
                    _cachedIndex!.entries[id] = repairedEntry;
                    candidates.add(ListCacheEntrySummary.fromIndexEntry(repairedEntry));
                    indexModified = true;
                  }
                }
              } catch (_) {}
            }
          }
        }
      }

      for (final id in toRemove) {
        _cachedIndex!.entries.remove(id);
      }
      if (indexModified) {
        await _persistIndex();
      }

      candidates.sort((a, b) {
        final comp = b.lastAccessedAt.compareTo(a.lastAccessedAt);
        if (comp != 0) return comp;
        return b.updatedAt.compareTo(a.updatedAt);
      });

      return candidates;
    });
  }

  /// Safely clears all cached entries and the index.
  Future<void> clear() {
    return _queue.run(() async {
      if (await _directory.exists()) {
        final entities = _directory.listSync();
        for (final entity in entities) {
          if (entity is File) {
            try {
              entity.deleteSync();
            } catch (_) {}
          }
        }
      }
      _cachedIndex = CacheStoreIndex(entries: {});
      await _persistIndex();
    });
  }

  /// Prunes expired and excess cache entries based on [ttl] and [maxEntries],
  /// and collects orphaned shard files.
  Future<int> prune() {
    return _queue.run(() async {
      await _ensureInitialized();
      final now = DateTime.now().millisecondsSinceEpoch;
      final ttlMs = ttl.inMilliseconds;
      var prunedCount = 0;

      // 1. Identify TTL expired entries
      final expiredIds = <String>{};
      _cachedIndex!.entries.forEach((id, entry) {
        if (now - entry.lastAccessedAt > ttlMs) {
          expiredIds.add(id);
        }
      });

      for (final id in expiredIds) {
        _cachedIndex!.entries.remove(id);
        final file = _shardFile(id);
        if (await file.exists()) {
          try {
            await file.delete();
          } catch (_) {}
        }
        prunedCount++;
      }

      // 2. Identify capacity overflow (LRU eviction)
      if (_cachedIndex!.entries.length > maxEntries) {
        final sorted = _cachedIndex!.entries.values.toList()
          ..sort((a, b) => a.lastAccessedAt.compareTo(b.lastAccessedAt));

        final excessCount = sorted.length - maxEntries;
        for (var i = 0; i < excessCount; i++) {
          final toRemove = sorted[i];
          _cachedIndex!.entries.remove(toRemove.cacheEntryId);
          final file = _shardFile(toRemove.cacheEntryId);
          if (await file.exists()) {
            try {
              await file.delete();
            } catch (_) {}
          }
          prunedCount++;
        }
      }

      // 3. Collect orphaned shard files and temporary files
      if (await _directory.exists()) {
        final entities = _directory.listSync();
        for (final entity in entities) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            if (name.endsWith('.tmp') || name.contains('.tmp_')) {
              try {
                entity.deleteSync();
              } catch (_) {}
            } else if (name.endsWith('.json') && name != 'index.json') {
              final id = name.substring(0, name.length - 5);
              if (!_cachedIndex!.entries.containsKey(id)) {
                try {
                  entity.deleteSync();
                } catch (_) {}
              }
            }
          }
        }
      }

      await _persistIndex();
      return prunedCount;
    });
  }

  // --------------------------------------------------------------------------
  // Internal Helpers & Self-Healing
  // --------------------------------------------------------------------------

  Future<void> _ensureInitialized() async {
    if (_cachedIndex != null) return;
    if (!await _directory.exists()) {
      await _directory.create(recursive: true);
    }
    await _loadOrSelfHealIndex();
  }

  Future<void> _loadOrSelfHealIndex() async {
    if (await _indexFile.exists()) {
      try {
        final content = await _indexFile.readAsString();
        final json = jsonDecode(content);
        if (json is Map) {
          _cachedIndex =
              CacheStoreIndex.fromJson(Map<String, dynamic>.from(json));
          return;
        }
      } catch (e) {
        Log.warning('TabListCacheStore', 'Index damaged or unreadable: $e');
      }
    } else {
      // Check if directory has any candidate shard files
      final hasShards = await _hasPotentialShards();
      if (!hasShards) {
        // State 1: Clean/empty directory initial setup -> create empty index directly without reconstruction log
        _cachedIndex = CacheStoreIndex(entries: {});
        await _persistIndex();
        return;
      }
    }

    // State 2, 3, 4: index.json missing with shards, damaged, or version incompatible -> self-heal
    await _selfHealIndex();
  }

  Future<bool> _hasPotentialShards() async {
    if (!await _directory.exists()) return false;
    final entities = _directory.listSync();
    for (final e in entities) {
      if (e is File) {
        final name = e.uri.pathSegments.last;
        if (name.endsWith('.json') && name != 'index.json') {
          return true;
        }
      }
    }
    return false;
  }

  /// Self-heals the store by scanning existing shard files and reconstructing `index.json`.
  /// Never wipes valid shards!
  Future<void> _selfHealIndex() async {
    Log.info('TabListCacheStore', 'Reconstructing cache index from shards...');
    final reconstructedEntries = <String, CacheIndexEntry>{};

    if (await _directory.exists()) {
      final entities = _directory.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final filename = entity.uri.pathSegments.last;
          if (filename.endsWith('.json') && filename != 'index.json') {
            final id = filename.substring(0, filename.length - 5);
            if (!CacheEntryIdGenerator.isValidId(id)) {
              try {
                entity.deleteSync();
              } catch (_) {}
              continue;
            }

            try {
              final content = entity.readAsStringSync();
              final json = jsonDecode(content);
              if (json is Map) {
                final rawVersion = json['version'];
                if (rawVersion is! int || rawVersion != ListCacheEntry.currentVersion) {
                  Log.warning(
                    'TabListCacheStore',
                    'Rejecting incompatible shard version $rawVersion in $filename',
                  );
                  try {
                    entity.deleteSync();
                  } catch (delErr) {
                    Log.warning(
                      'TabListCacheStore',
                      'Failed to delete incompatible shard $filename: $delErr',
                    );
                  }
                  continue;
                }

                final entry =
                    ListCacheEntry.fromJson(Map<String, dynamic>.from(json));
                // Verify filename matches internal ID
                if (entry.cacheEntryId == id) {
                  // Deterministic convergence: exactly one record per valid shard ID
                  reconstructedEntries[id] = CacheIndexEntry(
                    cacheEntryId: id,
                    queryIdentity: entry.queryIdentity,
                    updatedAt: entry.updatedAt,
                    lastAccessedAt: entry.lastAccessedAt,
                    pageType: entry.queryDescriptor.pageType,
                    pageCount: entry.pagesData.length,
                    comicCount: entry.pagesData.values
                        .fold(0, (sum, l) => sum + l.length),
                  );
                } else {
                  Log.warning(
                    'TabListCacheStore',
                    'Removing mismatching shard $id vs ${entry.cacheEntryId}',
                  );
                  entity.deleteSync();
                }
              }
            } catch (e) {
              Log.warning(
                'TabListCacheStore',
                'Removing unreadable shard $filename during self-heal: $e',
              );
              try {
                entity.deleteSync();
              } catch (_) {}
            }
          }
        }
      }
    }

    _cachedIndex = CacheStoreIndex(entries: reconstructedEntries);
    await _persistIndex();
    Log.info(
      'TabListCacheStore',
      'Index reconstruction complete with ${reconstructedEntries.length} valid entries',
    );
  }

  Future<void> _persistIndex() async {
    if (_cachedIndex == null) return;
    final jsonString = jsonEncode(_cachedIndex!.toJson());
    await _atomicWriteFile(_indexFile, jsonString);
  }

  /// Writes data to a temporary file in the same directory, flushes to disk,
  /// and atomically renames it to the target file.
  Future<void> _atomicWriteFile(File targetFile, String content) async {
    if (!await _directory.exists()) {
      await _directory.create(recursive: true);
    }
    final rand = Random().nextInt(0xFFFFFF).toRadixString(16);
    final tmpFile =
        File('${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}_$rand');

    try {
      if (testBeforeWriteTmpHook != null) {
        await testBeforeWriteTmpHook!(targetFile, tmpFile, content);
      }
      await tmpFile.writeAsString(content, flush: true);

      if (testBeforeRenameHook != null) {
        await testBeforeRenameHook!(targetFile, tmpFile);
      }
      await tmpFile.rename(targetFile.path);
    } catch (e) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }
}
