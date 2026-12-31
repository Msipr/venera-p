/// Pure tag-dimension extraction shared by reading stats (Stage 7B-1)
/// and the topic engine (Stage 7B-2) so both use identical caliber.
/// No UI/DB dependencies.
library;

import 'package:venera/foundation/comic_meta_cache.dart';

const kAuthorDimension = 'author';

const Set<String> authorTagNamespaces = {
  'author',
  'authors',
  'artist',
  'artists',
  '作者',
  '画师',
};

/// Mirrors LocalManager.isTypeCategoryField keyword logic (pure copy;
/// local.dart keeps its own for its DB-side callers).
bool isTypeCategoryFieldPure(String key, String title) {
  final normalizedKey = key.toLowerCase();
  final normalizedTitle = title.toLowerCase();
  const keywords = [
    '类',
    'type',
    '标',
    'tag',
    '题',
    'genre',
    '分',
    'cat',
    '主题',
    'theme',
    '风格',
  ];
  for (final keyword in keywords) {
    if (normalizedKey.contains(keyword) || normalizedTitle.contains(keyword)) {
      return true;
    }
  }
  return false;
}

const Set<String> _nonContentTagNamespaces = {
  '年代',
  '年份',
  '状态',
  '连载状态',
  '連載狀態',
  '状态信息',
  '更新',
  '更新时间',
  '更新時間',
  '更新日期',
  '最后更新',
  '最後更新',
  '时间',
  '時間',
  '日期',
  '语言',
  '語言',
  '页数',
  '頁數',
  '话数',
  '話數',
  '章节',
  '章節',
  '最新章节',
  '最新章節',
  '上传者',
  '上傳者',
  '上传时间',
  '上傳時間',
  '评分',
  '評分',
  '字数',
  '点击',
  '人气',
  'year',
  'status',
  'update',
  'updated',
  'updatetime',
  'lastupdate',
  'lastupdated',
  'updatedate',
  'lastupdatedate',
  'time',
  'date',
  'language',
  'lang',
  'pages',
  'page',
  'length',
  'chapters',
  'chapter',
  'latestchapter',
  'uploader',
  'uploadtime',
  'rating',
  'score',
  'views',
  '最近阅读时间',
  '最近閱讀時間',
  '阅读时间',
  '閱讀時間',
  '最近阅读',
  '最近閱讀',
  'lastread',
  'lastreadtime',
  'readtime',
  'readingtime',
};

String _normalizeTagNamespace(String key) =>
    key.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');

/// Metadata namespaces that describe publication state rather than
/// comic content (Stage 8-TopicArch-1). Exact match after removing
/// whitespace, underscores and hyphens.
bool isNonContentTagNamespace(String key) =>
    _nonContentTagNamespaces.contains(_normalizeTagNamespace(key));

final List<RegExp> _nonContentFlatTagPatterns = [
  RegExp(r'^第?\d+(\.\d+)?\s*(话|話|章|回|卷|集)$'),
  RegExp(r'^\d{4}[-/.]\d{1,2}[-/.]\d{1,2}$'),
  RegExp(r'^(19|20)\d{2}年?$'),
  RegExp(r'^\d+\s*(页|頁|p|P)$'),
];

/// High-precision chapter/date/year/page values found in colon-free
/// plain/favorite tags. Never apply this to user custom tags.
bool isNonContentFlatTagValue(String tag) {
  final value = tag.trim();
  if (value.startsWith('更新至')) return true;
  return _nonContentFlatTagPatterns.any((pattern) => pattern.hasMatch(value));
}

bool isAuthorDimensionValue(String? value) {
  final v = value?.trim().toLowerCase();
  return v == kAuthorDimension || v == '作者';
}

/// Explicit user configuration for [categoryKey]: exact key first,
/// then case-insensitive key match. Null when unconfigured.
String? configuredTagDimension(
  Map<String, String> dimensions,
  String categoryKey,
) {
  final exact = dimensions[categoryKey];
  if (exact != null) return exact;
  final lower = categoryKey.trim().toLowerCase();
  for (final e in dimensions.entries) {
    if (e.key.trim().toLowerCase() == lower) return e.value;
  }
  return null;
}

/// Priority: explicit user configuration > non-content denylist >
/// author namespaces > type-like fields. Unconfigured non-content
/// namespaces resolve to none and are also excluded from 'all' by
/// [extractMetaTagsForDimension].
String resolveTagDimensionPure(
  Map<String, String> dimensions,
  String categoryKey,
) {
  final configured = configuredTagDimension(dimensions, categoryKey);
  if (configured != null) {
    if (isAuthorDimensionValue(configured)) return kAuthorDimension;
    return configured.trim();
  }
  if (isNonContentTagNamespace(categoryKey)) return 'none';
  if (authorTagNamespaces.contains(categoryKey.trim().toLowerCase())) {
    return kAuthorDimension;
  }
  return isTypeCategoryFieldPure(categoryKey, categoryKey) ? 'genre' : 'none';
}

bool _explicitlyExcluded(Map<String, String> dimensions, String key) {
  final c = configuredTagDimension(dimensions, key);
  return c != null &&
      (isAuthorDimensionValue(c) || c.trim().toLowerCase() == 'none');
}

bool _nonContentExcluded(Map<String, String> dimensions, String key) =>
    configuredTagDimension(dimensions, key) == null &&
    isNonContentTagNamespace(key);

int plainTagSeparatorIndex(String tag) {
  final ascii = tag.indexOf(':');
  final fullWidth = tag.indexOf('：');
  if (ascii < 0) return fullWidth;
  if (fullWidth < 0) return ascii;
  return ascii < fullWidth ? ascii : fullWidth;
}

/// Raw (pre-canonical) tags of one metadata record for [dimension],
/// Stage 7B-1-Fix caliber: detail-level structured [ComicMetaRecord.tags]
/// win and plainTags are NOT traversed (they are the same data flattened
/// as 'namespace:value' and would leak non-genre namespaces / double
/// count). Thin records split plainTags namespaces, skip author
/// namespaces, and dimension-check each entry; colon-free plain tags
/// only count for genre/all.
Set<String> extractMetaTagsForDimension(
  ComicMetaRecord meta, {
  required String dimension,
  Map<String, String> dimensions = const {},
}) {
  final rawTags = <String>{};
  if (meta.tags.isNotEmpty) {
    for (final entry in meta.tags.entries) {
      final dim = resolveTagDimensionPure(dimensions, entry.key);
      if (dimension == 'all') {
        if (dim == kAuthorDimension ||
            _explicitlyExcluded(dimensions, entry.key) ||
            _nonContentExcluded(dimensions, entry.key)) {
          continue;
        }
      } else if (dim != dimension) {
        continue;
      }
      for (final t in entry.value) {
        final clean = t.trim();
        if (clean.isNotEmpty) rawTags.add(clean);
      }
    }
  } else {
    for (final t in meta.plainTags) {
      final clean = t.trim();
      if (clean.isEmpty) continue;
      final sep = plainTagSeparatorIndex(clean);
      if (sep > 0 && sep < clean.length - 1) {
        final ns = clean.substring(0, sep).trim();
        final val = clean.substring(sep + 1).trim();
        if (ns.isEmpty || val.isEmpty) continue;
        final dim = resolveTagDimensionPure(dimensions, ns);
        if (dim == kAuthorDimension) continue;
        if (dimension == 'all') {
          if (!_explicitlyExcluded(dimensions, ns) &&
              !_nonContentExcluded(dimensions, ns)) {
            rawTags.add(val);
          }
        } else if (dim == dimension) {
          rawTags.add(val);
        }
      } else if ((dimension == 'genre' || dimension == 'all') &&
          !isNonContentFlatTagValue(clean)) {
        rawTags.add(clean);
      }
    }
  }
  return rawTags;
}

/// Parent-category attribution for the same tags returned by
/// [extractMetaTagsForDimension] (Stage 8-TopicArch-2). Explicitly
/// configured categories align cross-source under their dimension
/// name; unconfigured structured/namespaced categories keep their raw
/// key; colon-free flat tags have parent '' (no parent tab).
Set<({String parent, String tag})> extractMetaTagParentsForDimension(
  ComicMetaRecord meta, {
  required String dimension,
  Map<String, String> dimensions = const {},
}) {
  final result = <({String parent, String tag})>{};
  String parentFor(String key) {
    final configured = configuredTagDimension(dimensions, key);
    return configured == null ? key.trim() : configured.trim();
  }

  bool included(String key) {
    final dim = resolveTagDimensionPure(dimensions, key);
    if (dimension == 'all') {
      return dim != kAuthorDimension &&
          !_explicitlyExcluded(dimensions, key) &&
          !_nonContentExcluded(dimensions, key);
    }
    return dim == dimension;
  }

  if (meta.tags.isNotEmpty) {
    for (final entry in meta.tags.entries) {
      if (!included(entry.key)) continue;
      for (final t in entry.value) {
        final clean = t.trim();
        if (clean.isNotEmpty) {
          result.add((parent: parentFor(entry.key), tag: clean));
        }
      }
    }
  } else {
    for (final t in meta.plainTags) {
      final clean = t.trim();
      if (clean.isEmpty) continue;
      final sep = plainTagSeparatorIndex(clean);
      if (sep > 0 && sep < clean.length - 1) {
        final ns = clean.substring(0, sep).trim();
        final val = clean.substring(sep + 1).trim();
        if (ns.isEmpty || val.isEmpty || !included(ns)) continue;
        result.add((parent: parentFor(ns), tag: val));
      } else if ((dimension == 'genre' || dimension == 'all') &&
          !isNonContentFlatTagValue(clean)) {
        result.add((parent: '', tag: clean));
      }
    }
  }
  return result;
}
