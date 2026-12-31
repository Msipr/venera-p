import 'dart:async';
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';

class ReadingStatsManager {
  static ReadingStatsManager? _instance;

  static List<String> parseTagSnapshot(
    dynamic raw, {
    String? targetDimension,
    String? sourceKey,
    Map<String, String>? dimensions,
  }) {
    if (raw == null) return const <String>[];
    final manager = LocalManager();
    try {
      final decoded = jsonDecode(raw.toString());
      if (decoded is Map) {
        final result = <String>[];
        for (final entry in decoded.entries) {
          final categoryKey = entry.key.toString();
          final value = entry.value;
          if (value is! Iterable) continue;

          final dim = dimensions != null
              ? resolveTagDimension(dimensions, categoryKey)
              : manager.getCategoryDimension(sourceKey ?? '', categoryKey) ??
                    (manager.isTypeCategoryField(categoryKey, categoryKey)
                        ? 'genre'
                        : 'none');
          if (targetDimension != null &&
              targetDimension != 'all' &&
              dim != targetDimension) {
            continue;
          }

          for (final item in value) {
            if (item is String) {
              final clean = item.trim();
              if (clean.isNotEmpty) result.add(clean);
            }
          }
        }
        return result;
      }
      if (decoded is List) {
        if (targetDimension != null &&
            targetDimension != 'all' &&
            targetDimension != 'genre') {
          return const <String>[];
        }
        final result = <String>[];
        for (final item in decoded) {
          if (item is String) {
            final clean = item.trim();
            if (clean.isNotEmpty) result.add(clean);
          }
        }
        return result;
      }
    } catch (_) {
      return const <String>[];
    }
    return const <String>[];
  }

  /// Dimension for [categoryKey] given a source's configured
  /// [dimensions] (category_key -> dimension). Configured mapping wins;
  /// otherwise type-like fields fall back to 'genre', the rest 'none'.
  /// Dimension is always resolved before canonical tag mapping.
  static String resolveTagDimension(
    Map<String, String> dimensions,
    String categoryKey,
  ) => resolveTagDimensionPure(dimensions, categoryKey);

  ReadingStatsManager._();

  factory ReadingStatsManager() => _instance ??= ReadingStatsManager._();

  /// Add a reading session and update reading_stats and tag_stats transactionally.
  Future<void> addSession(
    String sourceKey,
    String comicId,
    int seconds,
    Map<String, List<String>> tagsMap,
  ) async {
    if (seconds <= 0) return;
    final lm = LocalManager();
    final db = lm.db;

    // Capture the full per-dimension tag snapshot so all category buckets remain available.
    final categorizedTags = lm.getCategorizedTagsForStats(
      sourceKey,
      comicId,
      tagsMap,
    );

    try {
      db.execute('BEGIN TRANSACTION;');

      // Update reading_stats
      final r = db.select(
        'SELECT total_seconds FROM reading_stats WHERE source_key = ? AND comic_id = ? LIMIT 1;',
        [sourceKey, comicId],
      );
      if (r.isEmpty) {
        db.execute(
          'INSERT INTO reading_stats(source_key, comic_id, total_seconds, last_read_at) VALUES (?, ?, ?, ?);',
          [sourceKey, comicId, seconds, DateTime.now().millisecondsSinceEpoch],
        );
      } else {
        final old = r.first['total_seconds'] as int;
        final now = DateTime.now().millisecondsSinceEpoch;
        db.execute(
          'UPDATE reading_stats SET total_seconds = ?, last_read_at = ? WHERE source_key = ? AND comic_id = ?;',
          [old + seconds, now, sourceKey, comicId],
        );
      }

      // Insert a session-level record into reading_sessions with a full categorized snapshot.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      try {
        final tagsSnapshot = jsonEncode(categorizedTags);
        db.execute(
          'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at, tags_snapshot) VALUES (?, ?, ?, ?, ?);',
          [sourceKey, comicId, seconds, nowMs, tagsSnapshot],
        );
      } catch (e) {
        // ignore if table missing or other issues; session-level storage is best-effort
      }

      db.execute('COMMIT;');
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Read-only bulk total reading seconds keyed by
  /// `'$sourceKey@$comicId'` (Stage 5A weighted random).
  /// Returns an empty map when the database is not
  /// initialized yet or the query fails; never writes.
  Map<String, int> getAllComicReadingSeconds() {
    try {
      final rows = LocalManager().db.select(
        'SELECT source_key, comic_id, total_seconds FROM reading_stats;',
      );
      final result = <String, int>{};
      for (final row in rows) {
        final sourceKey = row['source_key'];
        final comicId = row['comic_id'];
        final total = row['total_seconds'];
        if (sourceKey is! String || comicId is! String) continue;
        if (sourceKey.isEmpty || comicId.isEmpty) continue;
        result['$sourceKey@$comicId'] = total is num ? total.toInt() : 0;
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  Future<List<Map<String, dynamic>>> getTopComics(
    String sourceKey, {
    int limit = 20,
    int? startTime,
  }) async {
    final db = LocalManager().db;
    if (startTime != null) {
      final rows = sourceKey == 'all'
          ? db.select(
              'SELECT comic_id, SUM(seconds) as total_seconds, MAX(last_read_at) as last_read_at FROM reading_sessions WHERE last_read_at >= ? GROUP BY comic_id ORDER BY total_seconds DESC LIMIT ?;',
              [startTime, limit],
            )
          : db.select(
              'SELECT comic_id, SUM(seconds) as total_seconds, MAX(last_read_at) as last_read_at FROM reading_sessions WHERE source_key = ? AND last_read_at >= ? GROUP BY comic_id ORDER BY total_seconds DESC LIMIT ?;',
              [sourceKey, startTime, limit],
            );
      return rows
          .map(
            (r) => {
              'comic_id': r['comic_id'],
              'total_seconds': (r['total_seconds'] as int?) ?? 0,
              'last_read_at': r['last_read_at'],
            },
          )
          .toList();
    }

    final rows = db.select(
      'SELECT comic_id, total_seconds, last_read_at FROM reading_stats WHERE source_key = ? ORDER BY total_seconds DESC LIMIT ?;',
      [sourceKey, limit],
    );
    return rows
        .map(
          (r) => {
            'comic_id': r['comic_id'],
            'total_seconds': r['total_seconds'],
            'last_read_at': r['last_read_at'],
          },
        )
        .toList();
  }

  Future<List<Map<String, dynamic>>> getTopTags(
    String sourceKey, {
    int limit = 50,
    String dimension = 'genre',
    int? startTime,
    // Test seams (production callers omit these): inject a temporary
    // local.db, preloaded metadata records, per-source category
    // dimensions, and a canonical-tag lookup.
    Database? dbOverride,
    Map<String, ComicMetaRecord>? metaByKeyOverride,
    Map<String, Map<String, String>>? dimensionsBySourceOverride,
    Map<String, String>? tagLookupOverride,
  }) async {
    final db = dbOverride ?? LocalManager().db;
    final rows = startTime != null
        ? (sourceKey == 'all'
              ? db.select(
                  'SELECT source_key, comic_id, SUM(seconds) as total_seconds FROM reading_sessions WHERE last_read_at >= ? GROUP BY source_key, comic_id ORDER BY total_seconds DESC;',
                  [startTime],
                )
              : db.select(
                  'SELECT source_key, comic_id, SUM(seconds) as total_seconds FROM reading_sessions WHERE source_key = ? AND last_read_at >= ? GROUP BY source_key, comic_id ORDER BY total_seconds DESC;',
                  [sourceKey, startTime],
                ))
        : (sourceKey == 'all'
              ? db.select(
                  'SELECT source_key, comic_id, total_seconds FROM reading_stats;',
                )
              : db.select(
                  'SELECT comic_id, total_seconds FROM reading_stats WHERE source_key = ?;',
                  [sourceKey],
                ));

    // Normalize rows once; skip unusable entries.
    final comics = <({String sourceKey, String comicId, int seconds})>[];
    for (final row in rows) {
      final sk = sourceKey == 'all'
          ? (row['source_key'] as String?) ?? ''
          : sourceKey;
      final comicId = (row['comic_id'] as String?) ?? '';
      final totalSeconds = (row['total_seconds'] as int?) ?? 0;
      if (sk.isEmpty || comicId.isEmpty || totalSeconds <= 0) continue;
      comics.add((sourceKey: sk, comicId: comicId, seconds: totalSeconds));
    }

    // Batch metadata fallback (one chunked query for the whole pool;
    // empty/uninitialized cache returns an empty map at zero cost).
    Map<String, ComicMetaRecord> metaByKey;
    if (metaByKeyOverride != null) {
      metaByKey = metaByKeyOverride;
    } else {
      try {
        metaByKey = ComicMetaCache().getByKeys(
          comics.map((c) => '${c.sourceKey}@${c.comicId}'),
        );
      } catch (_) {
        metaByKey = const {};
      }
    }

    // Per-source category dimensions, loaded once per source instead of
    // one query per tag.
    final dimensionsCache = <String, Map<String, String>>{};
    Map<String, String> dimensionsFor(String sk) {
      return dimensionsCache.putIfAbsent(sk, () {
        final override = dimensionsBySourceOverride?[sk];
        if (override != null) return override;
        try {
          return LocalManager().getCategoryDimensions(sk);
        } catch (_) {
          return const {};
        }
      });
    }

    // Canonical tag lookup, built once for the whole aggregation.
    Map<String, String> lookup = const {};
    if (tagLookupOverride != null) {
      lookup = tagLookupOverride;
    } else {
      try {
        if (appdata.settings['enableTagMapping'] == true) {
          final mapper = TagMappingManager();
          await mapper.ensureInitialized();
          lookup = mapper.buildLookup();
        }
      } catch (e, s) {
        Log.error('ReadingStats', 'Failed to build tag lookup', s);
        lookup = const {};
      }
    }

    final totals = <String, int>{};
    final counts = <String, int>{};

    for (final comic in comics) {
      final currentSourceKey = comic.sourceKey;
      final comicId = comic.comicId;
      final totalSeconds = comic.seconds;
      final dimensions = dimensionsFor(currentSourceKey);
      final rawTags = <String>{};

      // 1) Last tags_snapshot from reading_sessions.
      try {
        final snapshotRows = db.select(
          'SELECT tags_snapshot FROM reading_sessions WHERE source_key = ? AND comic_id = ? ORDER BY last_read_at DESC LIMIT 1;',
          [currentSourceKey, comicId],
        );
        if (snapshotRows.isNotEmpty) {
          rawTags.addAll(
            parseTagSnapshot(
              snapshotRows.first['tags_snapshot'],
              targetDimension: dimension,
              sourceKey: currentSourceKey,
              dimensions: dimensions,
            ),
          );
        }
      } catch (e, s) {
        Log.error(
          'ReadingStats',
          'Failed to read tag snapshot for $currentSourceKey/$comicId',
          s,
        );
      }

      // 2) Metadata cache union. Detail-level records carry structured
      // namespaced tags; their plainTags are the same data flattened as
      // 'namespace:value' (ComicDetails.plainTags), so traversing both
      // would leak non-genre namespaces past dimension filtering and
      // double-count prefixed duplicates. Only thin records (favorite /
      // list level, no structured tags) fall back to plainTags, with
      // each entry namespace-split and dimension-checked.
      final meta = metaByKey['$currentSourceKey@$comicId'];
      if (meta != null) {
        rawTags.addAll(extractMetaTagsForDimension(
          meta,
          dimension: dimension,
          dimensions: dimensions,
        ));
      }

      // 3) Local custom tags (empty category_key means genre).
      try {
        final customRows = db.select(
          'SELECT tag, category_key FROM custom_tags WHERE source_key = ? AND comic_id = ?;',
          [currentSourceKey, comicId],
        );
        for (final cr in customRows) {
          final clean = ((cr['tag'] as String?) ?? '').trim();
          if (clean.isEmpty) continue;
          final categoryKey = ((cr['category_key'] as String?) ?? '').trim();
          final resolvedDimension = categoryKey.isEmpty
              ? 'genre'
              : resolveTagDimension(dimensions, categoryKey);
          if (dimension == 'all' || resolvedDimension == dimension) {
            rawTags.add(clean);
          }
        }
      } catch (e, s) {
        Log.error(
          'ReadingStats',
          'Failed to read custom tags for $currentSourceKey/$comicId',
          s,
        );
      }

      // Dimension filtering already happened above; only now map to
      // canonical names, then dedupe per comic so aliases of one comic
      // count exactly once.
      final finalTags = <String>{
        for (final raw in rawTags) lookup[raw.trim()] ?? raw.trim(),
      }..removeWhere((t) => t.isEmpty);
      for (final tag in finalTags) {
        totals[tag] = (totals[tag] ?? 0) + totalSeconds;
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }

    final items = totals.keys
        .map(
          (tag) => {
            'tag': tag,
            'total_seconds': totals[tag],
            'comic_count': counts[tag],
          },
        )
        .toList();
    items.sort(
      (a, b) =>
          (b['total_seconds'] as int).compareTo(a['total_seconds'] as int),
    );
    return items.take(limit).toList();
  }
}
