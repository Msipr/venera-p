/// Topic / cross-source alias persistence + live aggregation
/// (Stage 7B-3A). Settings keys are regular (non-isolated) defaults so
/// they travel with app-data export/backup; the 37-key sync isolation
/// list is unchanged.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/foundation/network_favorite_snapshot.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_ai_organizer.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

const topicScopeConfigPrefsKey = 'topicScopeConfigPrefs';
const customTopicsPrefsKey = 'customTopicsPrefs';
const mergedTopicGroupsPrefsKey = 'mergedTopicGroupsPrefs';
const comicAliasGroupsPrefsKey = 'comicAliasGroupsPrefs';
const topicAiConfigPrefsKey = 'topicAiConfigPrefs';
const followLastRunAtPrefsKey = 'topicFollowLastRunAtMs';
const followLastDailyRunAtPrefsKey = 'topicFollowLastDailyRunAtMs';
const followSourceLastRunAtPrefsKey = 'topicFollowSourceLastRunAtMs';
const followSourceLastDailyRunAtPrefsKey = 'topicFollowSourceLastDailyRunAtMs';

/// Validates a Unix-millisecond reading timestamp against the positive lower
/// bound and a 60s future skew ceiling (Phase 14-1).
int? normalizeTopicReadTimestampMs(Object? raw, {required int nowMs}) {
  final ms = raw is num ? raw.toInt() : null;
  if (ms == null || ms <= 0 || ms > nowMs + 60000) return null;
  return ms;
}

/// Strictly read-only scan of `reading_stats` returning both cumulative seconds
/// and valid `last_read_at` timestamps (Unix ms).
({Map<String, int> totalSecondsByKey, Map<String, int> lastReadAtByKey})
readReadingStatsFromLocalDb(Database db, {required int nowMs}) {
  final secs = <String, int>{};
  final lastRead = <String, int>{};
  for (final row in db.select(
    'SELECT source_key, comic_id, total_seconds, last_read_at FROM reading_stats;',
  )) {
    final sourceKey = row['source_key'];
    final comicId = row['comic_id'];
    if (sourceKey is! String || comicId is! String) continue;
    if (sourceKey.isEmpty || comicId.isEmpty) continue;
    final key = '$sourceKey@$comicId';
    final total = row['total_seconds'];
    if (total is num && total.toInt() > (secs[key] ?? 0)) {
      secs[key] = total.toInt();
    }
    final ms = normalizeTopicReadTimestampMs(row['last_read_at'], nowMs: nowMs);
    if (ms != null && (lastRead[key] == null || ms > lastRead[key]!)) {
      lastRead[key] = ms;
    }
  }
  return (totalSecondsByKey: secs, lastReadAtByKey: lastRead);
}

/// Strictly read-only scan of `reading_sessions` returning per-comic valid
/// `MAX(last_read_at)` (Unix ms).
Map<String, int> readSessionMaxLastReadAtFromLocalDb(
  Database db, {
  required int nowMs,
}) {
  final cap = nowMs + 60000;
  final out = <String, int>{};
  for (final row in db.select(
    'SELECT source_key, comic_id, MAX(last_read_at) AS max_at '
    'FROM reading_sessions '
    'WHERE last_read_at IS NOT NULL AND last_read_at > 0 AND last_read_at <= ? '
    'GROUP BY source_key, comic_id;',
    [cap],
  )) {
    final sk = '${row['source_key'] ?? ''}'.trim();
    final cid = '${row['comic_id'] ?? ''}'.trim();
    if (!isUsableComicKey('$sk@$cid')) continue;
    final ms = normalizeTopicReadTimestampMs(row['max_at'], nowMs: nowMs);
    if (ms == null) continue;
    final key = '$sk@$cid';
    if (out[key] == null || ms > out[key]!) out[key] = ms;
  }
  return out;
}

/// Strictly read-only READING_START aggregation from events.db.
/// Never creates the file and never calls EventManager().init().
Map<String, int> readFrequentCountsFromEventsDb(
  String dbPath, {
  Map<String, String> aliasLookup = const {},
}) {
  if (!File(dbPath).existsSync()) return const {};
  Database? db;
  try {
    db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    db.execute('PRAGMA query_only = ON;');
    db.execute('PRAGMA busy_timeout = 3000;');
    final rows = db.select(
      "SELECT comic_type, comic_id, metadata FROM events "
      "WHERE type = 'READING_START' AND comic_id IS NOT NULL",
    );
    final counts = <String, int>{};
    for (final row in rows) {
      final comicId = '${row['comic_id'] ?? ''}'.trim();
      if (comicId.isEmpty) continue;
      String? sourceKey;
      final metadata = row['metadata'];
      if (metadata != null && '$metadata'.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode('$metadata');
          if (decoded is Map) {
            final v = '${decoded['sourceKey'] ?? ''}'.trim();
            if (v.isNotEmpty) sourceKey = v;
          }
        } catch (_) {}
      }
      if (sourceKey == null) {
        final comicType = (row['comic_type'] as num?)?.toInt();
        if (comicType == null) continue;
        sourceKey = ComicType(comicType).sourceKey;
      }
      if (sourceKey.startsWith('Unknown:')) continue;
      final key = '$sourceKey@$comicId';
      if (!isUsableComicKey(key)) continue;
      final workKey = aliasLookup[key] ?? key;
      counts[workKey] = (counts[workKey] ?? 0) + 1;
    }
    return counts;
  } catch (_) {
    return const {};
  } finally {
    db?.dispose();
  }
}

/// Aggregated local review signal for one comic key (SmartTopics-3).
class TopicReviewSignal {
  final int commentCount;
  final int ratedCount;
  final int ratingSum;
  final int? lastCommentedAtMs;
  final String? titleSnapshot;
  final String? coverSnapshot;
  final String? lastCommentExcerpt;
  const TopicReviewSignal({
    this.commentCount = 0,
    this.ratedCount = 0,
    this.ratingSum = 0,
    this.lastCommentedAtMs,
    this.titleSnapshot,
    this.coverSnapshot,
    this.lastCommentExcerpt,
  });
  double? get userRating => ratedCount > 0 ? ratingSum / ratedCount : null;
}

/// Strictly read-only aggregation from reading_timeline.db.
/// Never creates the file, never initializes the timeline manager,
/// and never filters by record_type (ratings live on moment rows).
Map<String, TopicReviewSignal> readReviewSignalsFromTimelineDb(
  String dbPath, {
  Map<String, String> aliasLookup = const {},
  int? nowMs,
}) {
  if (!File(dbPath).existsSync()) return const {};
  Database? db;
  try {
    db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    db.execute('PRAGMA query_only = ON;');
    db.execute('PRAGMA busy_timeout = 3000;');
    final tables = {
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type='table'",
      ))
        '${r['name']}',
    };
    if (!tables.contains('reading_entries')) return const {};
    final cap = (nowMs ?? DateTime.now().millisecondsSinceEpoch) + 60000;
    int? clampMs(Object? v) {
      final ms = (v as num?)?.toInt();
      if (ms == null || ms <= 0) return null;
      return ms > cap ? cap : ms;
    }

    final acc = <String, Map<String, Object?>>{};
    Map<String, Object?> bucket(String key) => acc.putIfAbsent(
      key,
      () => {
        'comments': 0,
        'rated': 0,
        'sum': 0,
        'last': null,
        'title': null,
        'cover': null,
        'excerpt': null,
        'excerptAt': null,
      },
    );
    void offer(
      String rawKey, {
      int comments = 0,
      int rated = 0,
      int sum = 0,
      int? last,
      String? title,
      String? cover,
      String? excerpt,
      int? excerptAt,
    }) {
      final sep = rawKey.indexOf('@');
      if (sep <= 0 || rawKey.substring(0, sep).startsWith('Unknown:')) return;
      if (!isUsableComicKey(rawKey)) return;
      final b = bucket(aliasLookup[rawKey] ?? rawKey);
      b['comments'] = (b['comments'] as int) + comments;
      b['rated'] = (b['rated'] as int) + rated;
      b['sum'] = (b['sum'] as int) + sum;
      final cur = b['last'] as int?;
      if (last != null && (cur == null || last > cur)) b['last'] = last;
      if ((b['title'] as String?)?.isEmpty ?? true) {
        if (title != null && title.trim().isNotEmpty) b['title'] = title.trim();
      }
      if ((b['cover'] as String?)?.isEmpty ?? true) {
        if (cover != null && cover.trim().isNotEmpty) b['cover'] = cover.trim();
      }
      final cleanExcerpt = excerpt?.trim() ?? '';
      if (cleanExcerpt.isNotEmpty) {
        final at = excerptAt ?? last ?? 0;
        final curAt = b['excerptAt'] as int?;
        // Latest wins; equal timestamps keep the first (the
        // excerpt query is ordered newest-first).
        if (curAt == null || at > curAt) {
          b['excerpt'] = cleanExcerpt;
          b['excerptAt'] = at;
        }
      }
    }

    String excerptOf(Object? raw) {
      final flat = '${raw ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      final runes = flat.runes.toList();
      if (runes.length <= 80) return flat;
      return '${String.fromCharCodes(runes.take(79))}…';
    }

    for (final row in db.select(
      'SELECT source_key, comic_id, '
      "COALESCE(SUM(CASE WHEN TRIM(content) <> '' THEN 1 ELSE 0 END),0) AS c, "
      'SUM(CASE WHEN rating IS NOT NULL THEN 1 ELSE 0 END) AS rated, '
      'COALESCE(SUM(rating),0) AS rating_sum, '
      "MAX(CASE WHEN TRIM(content) <> '' THEN updated_at END) AS last_ms, "
      "MAX(NULLIF(TRIM(comic_title_snapshot),'')) AS title_snap, "
      "MAX(NULLIF(TRIM(comic_cover_snapshot),'')) AS cover_snap "
      'FROM reading_entries WHERE source_key IS NOT NULL '
      'AND comic_id IS NOT NULL GROUP BY source_key, comic_id',
    )) {
      offer(
        '${'${row['source_key']}'.trim()}@${'${row['comic_id']}'.trim()}',
        comments: (row['c'] as num?)?.toInt() ?? 0,
        rated: (row['rated'] as num?)?.toInt() ?? 0,
        sum: (row['rating_sum'] as num?)?.toInt() ?? 0,
        last: clampMs(row['last_ms']),
        title: row['title_snap']?.toString(),
        cover: row['cover_snap']?.toString(),
      );
    }
    if (tables.contains('reading_replies')) {
      for (final row in db.select(
        'SELECT e.source_key AS sk, e.comic_id AS cid, COUNT(*) AS c, '
        'MAX(r.updated_at) AS last_ms FROM reading_replies r '
        'JOIN reading_entries e ON e.entry_id = r.entry_id '
        'WHERE r.is_deleted = 0 AND e.source_key IS NOT NULL '
        'AND e.comic_id IS NOT NULL GROUP BY e.source_key, e.comic_id',
      )) {
        offer(
          '${'${row['sk']}'.trim()}@${'${row['cid']}'.trim()}',
          comments: (row['c'] as num?)?.toInt() ?? 0,
          last: clampMs(row['last_ms']),
        );
      }
    }
    // Latest non-empty comment excerpt per comic, same read-only
    // connection. Ordering is newest-first; truncation happens in
    // Dart by runes so multi-byte characters are never split.
    final excerptSql = tables.contains('reading_replies')
        ? 'SELECT sk, cid, content, updated_at FROM ('
              'SELECT source_key AS sk, comic_id AS cid, content, '
              'updated_at FROM reading_entries '
              "WHERE source_key IS NOT NULL AND comic_id IS NOT NULL "
              "AND TRIM(content) <> '' AND updated_at > 0 "
              'UNION ALL '
              'SELECT e.source_key, e.comic_id, r.content, r.updated_at '
              'FROM reading_replies r '
              'JOIN reading_entries e ON e.entry_id = r.entry_id '
              'WHERE r.is_deleted = 0 AND e.source_key IS NOT NULL '
              "AND e.comic_id IS NOT NULL AND TRIM(r.content) <> '' "
              'AND r.updated_at > 0'
              ') ORDER BY updated_at DESC'
        : 'SELECT source_key AS sk, comic_id AS cid, content, '
              'updated_at FROM reading_entries '
              "WHERE source_key IS NOT NULL AND comic_id IS NOT NULL "
              "AND TRIM(content) <> '' AND updated_at > 0 "
              'ORDER BY updated_at DESC';
    for (final row in db.select(excerptSql)) {
      offer(
        '${'${row['sk']}'.trim()}@${'${row['cid']}'.trim()}',
        excerpt: excerptOf(row['content']),
        excerptAt: clampMs(row['updated_at']),
      );
    }
    return {
      for (final e in acc.entries)
        e.key: TopicReviewSignal(
          commentCount: e.value['comments'] as int,
          ratedCount: e.value['rated'] as int,
          ratingSum: e.value['sum'] as int,
          lastCommentedAtMs: e.value['last'] as int?,
          titleSnapshot: e.value['title'] as String?,
          coverSnapshot: e.value['cover'] as String?,
          lastCommentExcerpt: e.value['excerpt'] as String?,
        ),
    };
  } catch (_) {
    return const {};
  } finally {
    db?.dispose();
  }
}

/// One read-only comment/reply record for a topic subpage
/// (Stage 8-TopicSubpages-1). Never persisted by topic code.
class TopicCommentRecord {
  final String workKey;
  final String memberKey;
  final String? workTitle;
  final String? workCover;
  final String content;
  final int createdAtMs;
  final bool isReply;
  final int? userRating;
  const TopicCommentRecord({
    required this.workKey,
    required this.memberKey,
    this.workTitle,
    this.workCover,
    required this.content,
    required this.createdAtMs,
    this.isReply = false,
    this.userRating,
  });
}

/// Strictly read-only per-topic comment window from
/// reading_timeline.db. Missing file returns empty without
/// creating it; the connection is readOnly + query_only and
/// no statement writes. Deleted replies are excluded.
List<TopicCommentRecord> readTopicCommentsFromTimelineDb(
  String dbPath, {
  required Set<String> memberKeys,
  Map<String, String> aliasLookup = const {},
  Map<String, TopicWorkItem> workByKey = const {},
  int limit = 200,
}) {
  if (memberKeys.isEmpty || limit <= 0) return const [];
  if (!File(dbPath).existsSync()) return const [];
  Database? db;
  try {
    db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    db.execute('PRAGMA query_only = ON;');
    db.execute('PRAGMA busy_timeout = 3000;');
    final tables = {
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type='table'",
      ))
        '${r['name']}',
    };
    if (!tables.contains('reading_entries')) return const [];
    final sql = tables.contains('reading_replies')
        ? 'SELECT sk, cid, content, created_at, rating, is_reply, '
              'title_snap, cover_snap FROM ('
              'SELECT source_key AS sk, comic_id AS cid, content, '
              'created_at, rating, 0 AS is_reply, '
              'comic_title_snapshot AS title_snap, '
              'comic_cover_snapshot AS cover_snap '
              'FROM reading_entries WHERE source_key IS NOT NULL '
              "AND comic_id IS NOT NULL AND TRIM(content) <> '' "
              'UNION ALL '
              'SELECT e.source_key, e.comic_id, r.content, '
              'r.created_at, NULL, 1, e.comic_title_snapshot, '
              'e.comic_cover_snapshot FROM reading_replies r '
              'JOIN reading_entries e ON e.entry_id = r.entry_id '
              'WHERE r.is_deleted = 0 AND e.source_key IS NOT NULL '
              "AND e.comic_id IS NOT NULL AND TRIM(r.content) <> ''"
              ') ORDER BY created_at DESC'
        : 'SELECT source_key AS sk, comic_id AS cid, content, '
              'created_at, rating, 0 AS is_reply, '
              'comic_title_snapshot AS title_snap, '
              'comic_cover_snapshot AS cover_snap '
              'FROM reading_entries WHERE source_key IS NOT NULL '
              "AND comic_id IS NOT NULL AND TRIM(content) <> '' "
              'ORDER BY created_at DESC';
    final out = <TopicCommentRecord>[];
    for (final row in db.select(sql)) {
      final memberKey = '${'${row['sk']}'.trim()}@${'${row['cid']}'.trim()}';
      final workKey = aliasLookup[memberKey] ?? memberKey;
      if (!memberKeys.contains(memberKey) && !memberKeys.contains(workKey)) {
        continue;
      }
      if (!isUsableComicKey(memberKey)) continue;
      final work = workByKey[workKey] ?? workByKey[memberKey];
      final content = '${row['content'] ?? ''}'.trim();
      if (content.isEmpty) continue;
      out.add(
        TopicCommentRecord(
          workKey: work?.workKey ?? workKey,
          memberKey: memberKey,
          workTitle: work?.title ?? row['title_snap']?.toString(),
          workCover: work?.cover ?? row['cover_snap']?.toString(),
          content: content,
          createdAtMs: (row['created_at'] as num?)?.toInt() ?? 0,
          isReply: ((row['is_reply'] as num?)?.toInt() ?? 0) != 0,
          userRating: (row['rating'] as num?)?.toInt(),
        ),
      );
      if (out.length >= limit) break;
    }
    return List.unmodifiable(out);
  } catch (_) {
    return const [];
  } finally {
    db?.dispose();
  }
}

typedef TopicSnapshot = ({
  List<TopicWorkItem> works,
  List<TopicAlbum> autoAlbums,
  List<TopicAlbum> customAlbums,
  List<TopicAlbum> smartAlbums,
  Set<String> knownKeys,
  Map<String, String> aliasLookup,
  List<TopicCandidateComic> candidates,
});

/// Lightweight local-pool candidate for live keyword suggestions.
class TopicCandidateComic {
  final String key;
  final String title;
  final String? author;
  final String sourceKey;
  final String? cover;
  final List<String> tags;

  const TopicCandidateComic({
    required this.key,
    required this.title,
    this.author,
    required this.sourceKey,
    this.cover,
    this.tags = const [],
  });

  String get comicId {
    final i = key.indexOf('@');
    return i < 0 ? key : key.substring(i + 1);
  }
}

int _matchRank(String query, Iterable<String?> fields) {
  var best = 99;
  for (final f in fields) {
    if (f == null) continue;
    final v = f.trim().toLowerCase();
    if (v.isEmpty) continue;
    if (v == query) {
      best = 0;
    } else if (v.startsWith(query)) {
      if (best > 1) best = 1;
    } else if (v.contains(query)) {
      if (best > 2) best = 2;
    }
  }
  return best;
}

/// Prefix-first, then substring, live filtering of the local pool by
/// title / author / source name / tags. Zero network; pure Dart.
List<TopicCandidateComic> searchCandidateComics(
  String query,
  Iterable<TopicCandidateComic> pool, {
  Set<String> excludeKeys = const {},
  int limit = 20,
}) {
  final q = query.trim().toLowerCase();
  final scored = <(int, TopicCandidateComic)>[];
  for (final c in pool) {
    if (excludeKeys.contains(c.key)) continue;
    if (q.isEmpty) {
      scored.add((3, c));
      continue;
    }
    final rank = _matchRank(q, [c.title, c.author, c.sourceKey, ...c.tags]);
    if (rank < 99) scored.add((rank, c));
  }
  scored.sort((a, b) {
    final r = a.$1.compareTo(b.$1);
    if (r != 0) return r;
    final t = a.$2.title.toLowerCase().compareTo(b.$2.title.toLowerCase());
    return t != 0 ? t : a.$2.key.compareTo(b.$2.key);
  });
  return [for (final e in scored.take(limit)) e.$2];
}

/// Prefix-first tag/author suggestions (E-Hentai style).
List<String> searchTagOrAuthorCandidates(
  String query,
  Iterable<String> pool, {
  Set<String> exclude = const {},
  int limit = 20,
  Map<String, int> counts = const {},
}) {
  final q = query.trim().toLowerCase();
  final seen = <String>{};
  final scored = <(int, String)>[];
  for (final raw in pool) {
    final v = raw.trim();
    if (v.isEmpty || exclude.contains(v) || !seen.add(v)) continue;
    if (q.isEmpty) {
      scored.add((3, v));
      continue;
    }
    final rank = _matchRank(q, [v]);
    if (rank < 99) scored.add((rank, v));
  }
  scored.sort((a, b) {
    final r = a.$1.compareTo(b.$1);
    if (r != 0) return r;
    final c = (counts[b.$2] ?? 0).compareTo(counts[a.$2] ?? 0);
    return c != 0 ? c : a.$2.toLowerCase().compareTo(b.$2.toLowerCase());
  });
  return [for (final e in scored.take(limit)) e.$2];
}

class _EntryBuilder {
  final String sourceKey;
  final String comicId;
  bool inFavorite = false;
  final favoriteGroups = <String>{};
  String? favoriteAuthor;
  String? historySubtitle;
  final favoriteTags = <String>{};
  bool inHistory = false;
  bool hasProgress = false;
  int? lastReadAtMs;
  int totalReadSeconds = 0;

  void offerLastReadAt(int? value, {required int capMs}) {
    if (value == null || value <= 0 || value > capMs) return;
    if (lastReadAtMs == null || value > lastReadAtMs!) lastReadAtMs = value;
  }
  ComicMetaRecord? meta;
  Map<String, List<String>> rescueTags = const {};
  String? title;
  String? cover;
  int? historyEp;
  int? historyPage;
  int? historyMaxPage;
  int? historyGroup;
  final historyReadEpisode = <String>{};
  int? addedAtMs;
  bool hasReview = false;
  int commentCount = 0;
  int ratedCount = 0;
  int ratingSum = 0;
  int? lastCommentedAtMs;
  String? lastCommentExcerpt;

  /// Keep the latest positive added-at signal (Stage
  /// 8-TopicPolish-2). Only local-favorite time, network-favorite
  /// first-seen and local-comic creation may offer values here;
  /// never metadata `updatedAt` or history read time.
  void offerAddedAt(int? value) {
    if (value == null || value <= 0) return;
    if (addedAtMs == null || value > addedAtMs!) addedAtMs = value;
  }

  _EntryBuilder(this.sourceKey, this.comicId);
  String get key => '$sourceKey@$comicId';
  void offerTitle(String? value) {
    final next = value?.trim() ?? '';
    if (next.isEmpty) return;
    final current = title?.trim() ?? '';
    if (current.isEmpty ||
        (isPlaceholderComicTitle(
              current,
              comicId: comicId,
              sourceKey: sourceKey,
            ) &&
            !isPlaceholderComicTitle(
              next,
              comicId: comicId,
              sourceKey: sourceKey,
            ))) {
      title = next;
    }
  }

  TopicSourceEntry build() => TopicSourceEntry(
    sourceKey: sourceKey,
    comicId: comicId,
    inFavorite: inFavorite,
    favoriteGroups: favoriteGroups.toList()..sort(),
    favoriteAuthor: favoriteAuthor,
    historySubtitle: historySubtitle,
    favoriteTags: favoriteTags.toList(),
    inHistory: inHistory,
    hasProgress: hasProgress,
    lastReadAtMs: lastReadAtMs,
    totalReadSeconds: totalReadSeconds,
    meta: meta,
    rescueTags: rescueTags,
    title: title,
    cover: cover,
    historyEp: historyEp,
    historyPage: historyPage,
    historyMaxPage: historyMaxPage,
    historyGroup: historyGroup,
    historyReadEpisode: {...historyReadEpisode},
    addedAtMs: addedAtMs,
    hasReview: hasReview,
    commentCount: commentCount,
    ratedCount: ratedCount,
    ratingSum: ratingSum,
    lastCommentedAtMs: lastCommentedAtMs,
    lastCommentExcerpt: lastCommentExcerpt,
  );
}

class TopicRepository {
  TopicRepository({Map<String, dynamic>? settings, void Function()? onSave})
    : _settingsOverride = settings,
      _onSave = onSave;

  static ValueNotifier<TitleCleanConfig>? _titleCleanNotifier;
  static ValueListenable<TitleCleanConfig> get titleCleanListenable =>
      _titleCleanNotifier ??= ValueNotifier<TitleCleanConfig>(
        TopicRepository().loadScope().titleClean,
      );
  @visibleForTesting
  static void resetTitleCleanNotifierForTesting([TitleCleanConfig? config]) {
    final next = config ?? TopicRepository().loadScope().titleClean;
    if (_titleCleanNotifier == null) {
      _titleCleanNotifier = ValueNotifier<TitleCleanConfig>(next);
    } else {
      _titleCleanNotifier!.value = next;
    }
  }

  static final ValueNotifier<int> globalScopeRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> scopeRevision = ValueNotifier<int>(0);
  bool get isIsolated => _settingsOverride != null;

  final Map<String, dynamic>? _settingsOverride;
  final void Function()? _onSave;

  dynamic _get(String key) => _settingsOverride != null
      ? _settingsOverride[key]
      : appdata.settings[key];

  void _set(String key, dynamic value) {
    if (_settingsOverride != null) {
      _settingsOverride[key] = value;
    } else {
      appdata.settings[key] = value;
    }
  }

  void _persist() {
    if (_onSave != null) {
      _onSave();
    } else if (_settingsOverride == null) {
      appdata.saveData();
    }
  }

  TopicScopeConfig loadScope() =>
      TopicScopeConfig.fromJson(_get(topicScopeConfigPrefsKey));

  int? loadFollowLastRunAtMs() {
    final v = _get(followLastRunAtPrefsKey);
    return v is num && v > 0 ? v.toInt() : null;
  }

  void saveFollowLastRunAtMs(int ms) {
    _set(followLastRunAtPrefsKey, ms);
    _persist();
  }

  int? loadFollowLastDailyRunAtMs() {
    final v = _get(followLastDailyRunAtPrefsKey);
    return v is num && v > 0 ? v.toInt() : null;
  }

  void saveFollowLastDailyRunAtMs(int ms) {
    _set(followLastDailyRunAtPrefsKey, ms);
    _persist();
  }

  Map<String, int> _loadFollowSourceMap(String key) {
    final raw = _get(key);
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if ('${e.key}'.trim().isNotEmpty &&
            e.value is num &&
            (e.value as num) > 0)
          '${e.key}'.trim(): (e.value as num).toInt(),
    };
  }

  void _saveFollowSourceMap(String key, String sourceKey, int ms) {
    final next = {..._loadFollowSourceMap(key), sourceKey: ms};
    _set(key, next);
    _persist();
  }

  Map<String, int> loadFollowSourceLastRunMap() =>
      _loadFollowSourceMap(followSourceLastRunAtPrefsKey);

  void saveFollowSourceLastRun(String sourceKey, int ms) =>
      _saveFollowSourceMap(followSourceLastRunAtPrefsKey, sourceKey, ms);

  Map<String, int> loadFollowSourceLastDailyMap() =>
      _loadFollowSourceMap(followSourceLastDailyRunAtPrefsKey);

  void saveFollowSourceLastDaily(String sourceKey, int ms) =>
      _saveFollowSourceMap(followSourceLastDailyRunAtPrefsKey, sourceKey, ms);

  /// Read-only history read-episode sets keyed by workKey and by
  /// member key (same string here), for catch-up computation.
  /// Uninitialized / failing history yields an empty map.
  Map<String, Set<String>> loadReadEpisodesByWorkKey() {
    try {
      final out = <String, Set<String>>{};
      for (final h in HistoryManager().getAll()) {
        final key = '${h.sourceKey}@${h.id}';
        if (!isUsableComicKey(key)) continue;
        if (h.readEpisode.isEmpty) continue;
        out.putIfAbsent(key, () => <String>{}).addAll(h.readEpisode);
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  void saveScope(TopicScopeConfig scope) {
    _set(topicScopeConfigPrefsKey, scope.toJson());
    _persist();
    scopeRevision.value++;
    if (_settingsOverride == null) {
      globalScopeRevision.value++;
      final notifier = _titleCleanNotifier;
      if (notifier != null && notifier.value != scope.titleClean) {
        notifier.value = scope.titleClean;
      }
    }
  }

  /// On-demand read-only comments for one album. Falls back to
  /// honest in-memory excerpts already carried by the works
  /// when the timeline DB is absent or has no matching rows.
  List<TopicCommentRecord> loadTopicComments(
    TopicAlbum album, {
    int limit = 200,
  }) {
    if (limit <= 0) return const [];
    final memberKeys = <String>{
      for (final w in album.works) ...[w.workKey, ...w.memberKeys],
    };
    final workByKey = <String, TopicWorkItem>{
      for (final w in album.works) w.workKey: w,
      for (final w in album.works)
        for (final k in w.memberKeys) k: w,
    };
    try {
      if (App.isInitialized && App.dataPath.isNotEmpty) {
        Map<String, String> aliasLookup = const {};
        try {
          aliasLookup = buildComicAliasLookup(loadAliasGroups());
        } catch (_) {}
        final records = readTopicCommentsFromTimelineDb(
          p.join(App.dataPath, 'reading_timeline.db'),
          memberKeys: memberKeys,
          aliasLookup: aliasLookup,
          workByKey: workByKey,
          limit: limit,
        );
        if (records.isNotEmpty) return records;
      }
    } catch (_) {}
    final fallback = <TopicCommentRecord>[
      for (final w in album.works)
        if (w.lastCommentExcerpt?.trim().isNotEmpty ?? false)
          TopicCommentRecord(
            workKey: w.workKey,
            memberKey: w.memberKeys.isEmpty ? w.workKey : w.memberKeys.first,
            workTitle: w.title,
            workCover: w.cover,
            content: w.lastCommentExcerpt!.trim(),
            createdAtMs: w.lastCommentedAtMs ?? 0,
            userRating: w.userRating?.round(),
          ),
    ]..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return List.unmodifiable(fallback.take(limit));
  }

  List<CustomTopicDefinition> loadCustomTopics() {
    final raw = _get(customTopicsPrefsKey);
    if (raw is! List) return const [];
    return [
      for (final e in raw)
        if (CustomTopicDefinition.fromJson(e) != null)
          CustomTopicDefinition.fromJson(e)!,
    ];
  }

  void saveCustomTopics(List<CustomTopicDefinition> topics) {
    _set(customTopicsPrefsKey, [for (final t in topics) t.toJson()]);
    _persist();
  }

  List<ManualMergedTopicGroup> loadMergedTopicGroups() {
    final raw = _get(mergedTopicGroupsPrefsKey);
    if (raw is! List) return const [];
    final seenIds = <String>{};
    final out = <ManualMergedTopicGroup>[];
    for (final e in raw) {
      final parsed = ManualMergedTopicGroup.fromJson(e);
      if (parsed == null || !seenIds.add(parsed.id)) continue;
      out.add(parsed);
    }
    return out;
  }

  void saveMergedTopicGroups(List<ManualMergedTopicGroup> groups) {
    final seenIds = <String>{};
    final serialized = <Map<String, dynamic>>[];
    for (final g in groups) {
      final cleanId = g.id.trim();
      if (cleanId.isEmpty || !seenIds.add(cleanId)) continue;
      serialized.add(g.toJson());
    }
    _set(mergedTopicGroupsPrefsKey, serialized);
    _persist();
  }

  List<ComicAliasGroup> loadAliasGroups() =>
      parseComicAliasGroups(_get(comicAliasGroupsPrefsKey));

  void saveAliasGroups(List<ComicAliasGroup> groups) {
    _set(comicAliasGroupsPrefsKey, comicAliasGroupsToJson(groups));
    _persist();
  }

  TopicAiConfig loadAiConfig() =>
      TopicAiConfig.fromJson(_get(topicAiConfigPrefsKey));

  void saveAiConfig(TopicAiConfig config) {
    _set(topicAiConfigPrefsKey, config.toJson());
    _persist();
  }

  /// Tag-library rows for the current scope (Stage 8-TopicSourceFix-B).
  List<TopicTagLibraryEntry> loadTopicTagLibrary({
    TopicScopeConfig? scopeOverride,
  }) => _loadAll(
    scopeOverride: scopeOverride,
    includeTagLibrary: true,
  ).tagLibrary;

  /// Dynamic parent-category groups (Stage 8-TopicArch-2).
  /// Independent read; TopicSnapshot typedef is unchanged.
  List<({String parent, List<TopicAlbum> albums})> loadTopicParentGroups({
    TopicScopeConfig? scopeOverride,
  }) => _loadAll(
    scopeOverride: scopeOverride,
    includeParentGroups: true,
  ).parentGroups;

  /// Single-load Hub bundle: snapshot + parent groups from one
  /// [_loadAll] pass (no tag library / author counts computed).
  ({
    TopicSnapshot snapshot,
    List<({String parent, List<TopicAlbum> albums})> parentGroups,
    List<({String sourceKey, String parent, List<TopicAlbum> albums})>
    sourceParentGroups,
    List<({TopicParentSelector selector, int workCount})>
    availableParentSelectors,
    List<TopicDailyReading> daily7dReading,
    Map<String, int> smartPeriodSeconds,
  })
  loadTopicHubBundle({TopicScopeConfig? scopeOverride}) {
    final all = _loadAll(
      scopeOverride: scopeOverride,
      includeParentGroups: true,
    );
    return (
      snapshot: all.snapshot,
      parentGroups: all.parentGroups,
      sourceParentGroups: all.sourceParentGroups,
      availableParentSelectors: all.availableParentSelectors,
      daily7dReading: all.daily7dReading,
      smartPeriodSeconds: all.smartPeriodSeconds,
    );
  }

  /// Canonical author work counts for the current scope pool.
  Map<String, int> loadTopicAuthorCounts({TopicScopeConfig? scopeOverride}) =>
      _loadAll(
        scopeOverride: scopeOverride,
        includeAuthorCounts: true,
      ).authorCounts;

  /// Raw tag -> mapped parent lookup (empty when unavailable).
  Map<String, String> loadTagLookup() {
    try {
      return TagMappingManager().buildLookup();
    } catch (_) {
      return const {};
    }
  }

  /// Aggregate every local signal into topic works/albums. Every
  /// underlying DB access is guarded; uninitialized stores contribute
  /// nothing instead of throwing.
  TopicSnapshot loadTopicSnapshot({TopicScopeConfig? scopeOverride}) =>
      _loadAll(scopeOverride: scopeOverride).snapshot;

  ({
    TopicSnapshot snapshot,
    List<TopicTagLibraryEntry> tagLibrary,
    Map<String, int> authorCounts,
    List<({String parent, List<TopicAlbum> albums})> parentGroups,
    List<({String sourceKey, String parent, List<TopicAlbum> albums})>
    sourceParentGroups,
    List<({TopicParentSelector selector, int workCount})>
    availableParentSelectors,
    List<TopicDailyReading> daily7dReading,
    Map<String, int> smartPeriodSeconds,
  })
  _loadAll({
    TopicScopeConfig? scopeOverride,
    bool includeTagLibrary = false,
    bool includeAuthorCounts = false,
    bool includeParentGroups = false,
  }) {
    final scope = scopeOverride ?? loadScope();
    final loadNowMs = DateTime.now().millisecondsSinceEpoch;
    final loadCapMs = loadNowMs + 60000;
    final builders = <String, _EntryBuilder>{};
    _EntryBuilder entry(String sourceKey, String comicId) =>
        builders.putIfAbsent(
          '$sourceKey@$comicId',
          () => _EntryBuilder(sourceKey, comicId),
        );

    try {
      for (final item in LocalFavoritesManager().allComics()) {
        if (!isUsableComicKey('${item.sourceKey}@${item.id}')) continue;
        final b = entry(item.sourceKey, item.id);
        b.inFavorite = true;
        b.favoriteGroups.add(item.folder);
        if (item.author.trim().isNotEmpty) b.favoriteAuthor = item.author;
        b.favoriteTags.addAll(item.tags);
        b.offerTitle(item.name);
        b.offerAddedAt(DateTime.tryParse(item.time)?.millisecondsSinceEpoch);
        if (item.coverPath.isNotEmpty) b.cover ??= item.coverPath;
      }
    } catch (_) {}
    // Network favorite snapshot (read-only; never writes local
    // favorites, and subtitle is never treated as author).
    try {
      if (scope.includeFavorites && scope.networkFavoriteSnapshotEnabled) {
        for (final item in NetworkFavoriteSnapshotStore().getAllItems()) {
          if (!isUsableComicKey('${item.sourceKey}@${item.comicId}')) {
            continue;
          }
          final b = entry(item.sourceKey, item.comicId);
          b.inFavorite = true;
          b.favoriteGroups.add('network:${item.sourceKey}:${item.folderId}');
          b.favoriteTags.addAll(item.tags);
          b.offerAddedAt(item.firstSeenAtMs);
          b.offerTitle(item.title);
          if (item.cover.trim().isNotEmpty &&
              (b.cover?.trim().isEmpty ?? true)) {
            b.cover = item.cover.trim();
          }
        }
      }
    } catch (_) {}
    try {
      for (final h in HistoryManager().getAll()) {
        if (!isUsableComicKey('${h.sourceKey}@${h.id}')) continue;
        final b = entry(h.sourceKey, h.id);
        b.inHistory = true;
        b.hasProgress =
            b.hasProgress || h.ep > 1 || h.page > 1 || h.readEpisode.isNotEmpty;
        final ms = h.time.millisecondsSinceEpoch;
        b.offerLastReadAt(ms, capMs: loadCapMs);
        b.offerTitle(h.title);
        if (h.cover.isNotEmpty) b.cover ??= h.cover;
        // History subtitle is a free-form source field, not an
        // author: keep it separate so it only ever serves as the
        // last validated fallback in resolveCleanTopicAuthor.
        if (h.subtitle.trim().isNotEmpty) b.historySubtitle ??= h.subtitle;
        b.historyEp = h.ep;
        b.historyPage = h.page;
        b.historyMaxPage = h.maxPage;
        b.historyGroup = h.group;
        b.historyReadEpisode.addAll(h.readEpisode);
      }
    } catch (_) {}
    try {
      final stats = readReadingStatsFromLocalDb(
        LocalManager().db,
        nowMs: loadNowMs,
      );
      stats.totalSecondsByKey.forEach((key, secs) {
        final i = key.indexOf('@');
        if (i <= 0 || i >= key.length - 1) return;
        final b = entry(key.substring(0, i), key.substring(i + 1));
        if (secs > b.totalReadSeconds) b.totalReadSeconds = secs;
      });
      stats.lastReadAtByKey.forEach((key, ms) {
        final i = key.indexOf('@');
        if (i <= 0 || i >= key.length - 1) return;
        final b = entry(key.substring(0, i), key.substring(i + 1));
        b.offerLastReadAt(ms, capMs: loadCapMs);
      });
    } catch (_) {
      try {
        ReadingStatsManager().getAllComicReadingSeconds().forEach((key, secs) {
          final i = key.indexOf('@');
          if (i <= 0 || i >= key.length - 1) return;
          final b = entry(key.substring(0, i), key.substring(i + 1));
          if (secs > b.totalReadSeconds) b.totalReadSeconds = secs;
        });
      } catch (_) {}
    }
    try {
      for (final record in ComicMetaCache().getAllRecords()) {
        if (!isUsableComicKey(record.key)) continue;
        final b = entry(record.sourceKey, record.comicId);
        b.meta = record;
        b.offerTitle(record.title);
        if ((record.cover?.trim().isNotEmpty ?? false) &&
            (b.cover?.trim().isEmpty ?? true)) {
          b.cover = record.cover!.trim();
        }
      }
    } catch (_) {}

    // Pure-local tag rescue: downloaded comics' stored tags.
    try {
      for (final c in LocalManager().getComics(LocalSortType.timeDesc)) {
        if (!isUsableComicKey('${c.sourceKey}@${c.id}')) continue;
        final b = entry(c.sourceKey, c.id);
        if (c.tags.isNotEmpty) {
          b.favoriteTags.addAll(c.tags);
        }
        b.offerTitle(c.title);
        b.offerAddedAt(c.createdAt.millisecondsSinceEpoch);
        if (c.cover.isNotEmpty) b.cover ??= c.cover;
      }
    } catch (_) {}
    // Reading-session structured tag snapshots (latest per comic),
    // used only when meta structured tags are missing.
    try {
      final rows = LocalManager().db.select(
        'SELECT source_key, comic_id, tags_snapshot FROM reading_sessions '
        'WHERE tags_snapshot IS NOT NULL ORDER BY last_read_at DESC;',
      );
      for (final row in rows) {
        final sk = '${row['source_key']}';
        final cid = '${row['comic_id']}';
        if (!isUsableComicKey('$sk@$cid')) continue;
        final b = entry(sk, cid);
        if (b.rescueTags.isNotEmpty) continue;
        try {
          final decoded = jsonDecode('${row['tags_snapshot']}');
          if (decoded is Map) {
            b.rescueTags = {
              for (final e in decoded.entries)
                if (e.value is Iterable)
                  '${e.key}': [
                    for (final v in e.value as Iterable)
                      if ('$v'.trim().isNotEmpty) '$v'.trim(),
                  ],
            };
          } else if (decoded is List) {
            b.favoriteTags.addAll([
              for (final v in decoded)
                if ('$v'.trim().isNotEmpty) '$v'.trim(),
            ]);
          }
        } catch (_) {}
      }
    } catch (_) {}

    Map<String, String> onlineBindings = const {};
    try {
      onlineBindings = localComicDetailsStore().onlineBindingKeys;
    } catch (_) {}
    final aliasGroups = loadAliasGroups();
    final aliasLookup = buildComicAliasLookup(
      aliasGroups,
      onlineBindings: onlineBindings,
    );
    Map<String, String> tagLookup = const {};
    var mappedGroups = const <({String canonicalName, List<String> members})>[];
    try {
      tagLookup = TagMappingManager().buildLookup();
      if (includeTagLibrary) {
        mappedGroups = [
          for (final g in TagMappingManager().getAllGroups())
            (canonicalName: g.canonicalName, members: g.members),
        ];
      }
    } catch (_) {}
    // Local reviews/ratings: strictly read-only, no events gate.
    try {
      if (App.isInitialized && App.dataPath.isNotEmpty) {
        final signals = readReviewSignalsFromTimelineDb(
          p.join(App.dataPath, 'reading_timeline.db'),
        );
        signals.forEach((key, sig) {
          final sep = key.indexOf('@');
          if (sep <= 0) return;
          final b = entry(key.substring(0, sep), key.substring(sep + 1));
          b.hasReview = true;
          b.commentCount = sig.commentCount;
          b.ratedCount = sig.ratedCount;
          b.ratingSum = sig.ratingSum;
          b.lastCommentedAtMs = sig.lastCommentedAtMs;
          b.lastCommentExcerpt = sig.lastCommentExcerpt;
          if ((b.title?.trim().isEmpty ?? true) &&
              (sig.titleSnapshot?.trim().isNotEmpty ?? false)) {
            b.title = sig.titleSnapshot!.trim();
          }
          if ((b.cover?.trim().isEmpty ?? true) &&
              (sig.coverSnapshot?.trim().isNotEmpty ?? false)) {
            b.cover = sig.coverSnapshot!.trim();
          }
        });
      }
    } catch (_) {}
    final dimensionsBySource = <String, Map<String, String>>{};
    final customTagsByKey = <String, List<String>>{};
    for (final b in builders.values) {
      dimensionsBySource.putIfAbsent(b.sourceKey, () {
        try {
          return LocalManager().getCategoryDimensions(b.sourceKey);
        } catch (_) {
          return const {};
        }
      });
      try {
        final tags = LocalManager().getCustomTags(b.sourceKey, b.comicId);
        if (tags.isNotEmpty) customTagsByKey[b.key] = tags;
      } catch (_) {}
    }

    final entries = [for (final b in builders.values) b.build()];
    final customTopics = loadCustomTopics();
    final curatedKeys = <String>{
      for (final def in customTopics)
        if (def.mode == CustomTopicMode.curated)
          for (final k in def.memberKeys) ...[
            k.trim(),
            aliasLookup[k.trim()] ?? k.trim(),
          ],
    };
    List<TopicWorkItem> buildWorks({bool includeCurated = false}) =>
        buildTopicWorks(
          entries,
          scope: scope,
          aliasLookup: aliasLookup,
          dimensionsBySource: dimensionsBySource,
          tagLookup: tagLookup,
          customTagsByKey: customTagsByKey,
          canonicalTitlesByWorkKey: {
            for (final g in aliasGroups) g.id: g.canonicalTitle,
          },
          curatedMemberKeys: includeCurated ? curatedKeys : const {},
        );
    // Auto/rule topics use strictly scoped works; curated topics
    // additionally resolve their explicit members (Stage 8-TopicCurate).
    var works = buildWorks();
    var curatedWorks = curatedKeys.isEmpty
        ? works
        : buildWorks(includeCurated: true);
    // Global frequent source: events if enabled and non-empty,
    // otherwise sessions chunks (revisitCount stays 0).
    var frequentSource = TopicFrequentSource.sessions;
    var revisitCounts = const <String, int>{};
    try {
      if (appdata.settings['eventsEnabled'] != false &&
          App.isInitialized &&
          App.dataPath.isNotEmpty) {
        final counts = readFrequentCountsFromEventsDb(
          '${App.dataPath}/events.db',
          aliasLookup: aliasLookup,
        );
        if (counts.isNotEmpty) {
          frequentSource = TopicFrequentSource.events;
          revisitCounts = counts;
        }
      }
    } catch (_) {}
    // Narrow-column time aggregation (never reads tags_snapshot).
    final timeStatsByWorkKey = <String, TopicWorkTimeStats>{};
    final sessionMaxLastReadByWorkKey = <String, int>{};
    // SmartTopics-4 sidecars (TopicSnapshot typedef unchanged):
    // real per-day seconds for the last 7 local days and real
    // period seconds per smart time album, same read pass.
    var daily7dReading = const <TopicDailyReading>[];
    var smartPeriodSeconds = const <String, int>{};
    try {
      final nowMs = loadNowMs;
      final upper = loadCapMs;
      final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
      final thisWeekStart = DateTime(
        now.year,
        now.month,
        now.day - (now.weekday - 1),
      ).millisecondsSinceEpoch;
      final lastWeekStart = DateTime(
        now.year,
        now.month,
        now.day - (now.weekday - 1) - 7,
      ).millisecondsSinceEpoch;
      final recentStart = nowMs - 7 * 86400000;
      // Mutable accumulators keyed by workKey (alias-merged).
      final acc = <String, Map<String, dynamic>>{};
      Map<String, dynamic> bucket(String memberKey) {
        final workKey = aliasLookup[memberKey] ?? memberKey;
        return acc.putIfAbsent(
          workKey,
          () => {
            'l7s': 0,
            'l7at': null,
            'lws': 0,
            'lwat': null,
            'maxAt': null,
            'mAt': <String, int>{},
            'mSec': <String, int>{},
            'chunks': 0,
          },
        );
      }

      final rows = LocalManager().db.select(
        'SELECT source_key, comic_id, '
        'SUM(CASE WHEN last_read_at >= ? THEN seconds ELSE 0 END) AS l7s, '
        'MAX(CASE WHEN last_read_at >= ? THEN last_read_at END) AS l7at, '
        'SUM(CASE WHEN last_read_at >= ? AND last_read_at < ? THEN seconds ELSE 0 END) AS lws, '
        'MAX(CASE WHEN last_read_at >= ? AND last_read_at < ? THEN last_read_at END) AS lwat, '
        'MAX(CASE WHEN last_read_at > 0 THEN last_read_at END) AS max_at, '
        'COUNT(*) AS chunks '
        'FROM reading_sessions WHERE last_read_at IS NOT NULL AND last_read_at <= ? '
        'GROUP BY source_key, comic_id;',
        [
          recentStart,
          recentStart,
          lastWeekStart,
          thisWeekStart,
          lastWeekStart,
          thisWeekStart,
          upper,
        ],
      );
      for (final row in rows) {
        final key =
            '${'${row['source_key']}'.trim()}@${'${row['comic_id']}'.trim()}';
        if (!isUsableComicKey(key)) continue;
        final b = bucket(key);
        b['l7s'] = (b['l7s'] as int) + ((row['l7s'] as num?)?.toInt() ?? 0);
        b['lws'] = (b['lws'] as int) + ((row['lws'] as num?)?.toInt() ?? 0);
        b['chunks'] =
            (b['chunks'] as int) + ((row['chunks'] as num?)?.toInt() ?? 0);
        final l7at = (row['l7at'] as num?)?.toInt();
        if (l7at != null && (b['l7at'] == null || l7at > (b['l7at'] as int))) {
          b['l7at'] = l7at;
        }
        final lwat = (row['lwat'] as num?)?.toInt();
        if (lwat != null && (b['lwat'] == null || lwat > (b['lwat'] as int))) {
          b['lwat'] = lwat;
        }
        final maxAt = normalizeTopicReadTimestampMs(
          row['max_at'],
          nowMs: nowMs,
        );
        if (maxAt != null &&
            (b['maxAt'] == null || maxAt > (b['maxAt'] as int))) {
          b['maxAt'] = maxAt;
        }
      }
      final monthRows = LocalManager().db.select(
        "SELECT source_key, comic_id, "
        "strftime('%Y-%m', last_read_at / 1000, 'unixepoch', 'localtime') AS ym, "
        'SUM(seconds) AS secs, MAX(last_read_at) AS at '
        'FROM reading_sessions WHERE last_read_at IS NOT NULL AND last_read_at <= ? '
        'GROUP BY source_key, comic_id, ym;',
        [upper],
      );
      for (final row in monthRows) {
        final ym = '${row['ym']}';
        if (ym.isEmpty || ym == 'null') continue;
        final key =
            '${'${row['source_key']}'.trim()}@${'${row['comic_id']}'.trim()}';
        if (!isUsableComicKey(key)) continue;
        final b = bucket(key);
        final mAt = b['mAt'] as Map<String, int>;
        final mSec = b['mSec'] as Map<String, int>;
        final at = (row['at'] as num?)?.toInt() ?? 0;
        if (at > (mAt[ym] ?? 0)) mAt[ym] = at;
        mSec[ym] = (mSec[ym] ?? 0) + ((row['secs'] as num?)?.toInt() ?? 0);
      }
      // Daily last-7-local-days seconds, scoped to current works.
      final scopedWorkKeys = {for (final w in works) w.workKey};
      final dayStart = DateTime(now.year, now.month, now.day - 6);
      String label(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-'
          '${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
      final dailySeconds = <String, int>{};
      final dailyWorks = <String, Set<String>>{};
      for (final row in LocalManager().db.select(
        'SELECT source_key, comic_id, '
        "strftime('%Y-%m-%d', last_read_at / 1000, 'unixepoch', "
        "'localtime') AS day, SUM(seconds) AS secs "
        'FROM reading_sessions WHERE last_read_at IS NOT NULL '
        'AND last_read_at >= ? AND last_read_at <= ? '
        'GROUP BY source_key, comic_id, day;',
        [dayStart.millisecondsSinceEpoch, upper],
      )) {
        final day = '${row['day']}';
        final key =
            '${'${row['source_key']}'.trim()}@${'${row['comic_id']}'.trim()}';
        if (day.isEmpty || day == 'null' || !isUsableComicKey(key)) {
          continue;
        }
        final workKey = aliasLookup[key] ?? key;
        if (!scopedWorkKeys.contains(workKey)) continue;
        dailySeconds[day] =
            (dailySeconds[day] ?? 0) + ((row['secs'] as num?)?.toInt() ?? 0);
        dailyWorks.putIfAbsent(day, () => {}).add(workKey);
      }
      daily7dReading = [
        for (var i = 0; i < 7; i++)
          (
            dateLabel: label(
              DateTime(dayStart.year, dayStart.month, dayStart.day + i),
            ),
            seconds:
                dailySeconds[label(
                  DateTime(dayStart.year, dayStart.month, dayStart.day + i),
                )] ??
                0,
            workCount:
                dailyWorks[label(
                      DateTime(dayStart.year, dayStart.month, dayStart.day + i),
                    )]
                    ?.length ??
                0,
          ),
      ];
      acc.forEach((workKey, b) {
        final maxAt = b['maxAt'] as int?;
        if (maxAt != null &&
            maxAt > 0 &&
            (sessionMaxLastReadByWorkKey[workKey] == null ||
                maxAt > sessionMaxLastReadByWorkKey[workKey]!)) {
          sessionMaxLastReadByWorkKey[workKey] = maxAt;
        }
        timeStatsByWorkKey[workKey] = TopicWorkTimeStats(
          last7dSeconds: b['l7s'] as int,
          last7dLastReadAtMs: b['l7at'] as int?,
          lastWeekSeconds: b['lws'] as int,
          lastWeekLastReadAtMs: b['lwat'] as int?,
          monthLastReadAtMs: b['mAt'] as Map<String, int>,
          monthSeconds: b['mSec'] as Map<String, int>,
          sessionChunks: b['chunks'] as int,
        );
      });
    } catch (_) {}
    // Merge revisit + session chunks + reading_sessions last_read_at
    // backfill into works before any album is built, so auto/smart/custom
    // all carry the same signals.
    TopicWorkItem withSignals(TopicWorkItem w) {
      final count = frequentSource == TopicFrequentSource.events
          ? (revisitCounts[w.workKey] ?? 0)
          : w.revisitCount;
      final chunks = timeStatsByWorkKey[w.workKey]?.sessionChunks ?? 0;
      final sessionMaxAt = sessionMaxLastReadByWorkKey[w.workKey];
      final curLast = normalizeTopicReadTimestampMs(
        w.lastReadAtMs,
        nowMs: loadNowMs,
      );
      final nextLast = sessionMaxAt != null &&
              (curLast == null || sessionMaxAt > curLast)
          ? sessionMaxAt
          : curLast;
      if (count == w.revisitCount &&
          chunks == w.sessionChunks &&
          nextLast == w.lastReadAtMs) {
        return w;
      }
      return w.copyWith(
        revisitCount: count,
        sessionChunks: chunks,
        lastReadAtMs: nextLast,
        addedAtMs: w.addedAtMs,
      );
    }

    works = [for (final w in works) withSignals(w)];
    curatedWorks = [for (final w in curatedWorks) withSignals(w)];
    final autoAlbums = buildAutoTopics(works, scope: scope);
    final smartAlbums = buildSmartTopics(
      works,
      scope: scope,
      timeStatsByWorkKey: timeStatsByWorkKey,
      revisitCountsByWorkKey: revisitCounts,
      frequentSource: frequentSource,
    );
    final smartIds = {for (final a in smartAlbums) a.id};
    // Real period seconds from the same timeStats pass; lifetime
    // totals are never relabeled as week/month seconds.
    smartPeriodSeconds = () {
      final out = <String, int>{};
      void addPeriod(String id, int seconds) {
        if (smartIds.contains(id)) out[id] = seconds;
      }

      var recentSecs = 0;
      var lastWeekSecs = 0;
      final monthSecs = <String, int>{};
      for (final w in works) {
        final st = timeStatsByWorkKey[w.workKey];
        if (st == null) continue;
        recentSecs += st.last7dSeconds;
        lastWeekSecs += st.lastWeekSeconds;
        st.monthSeconds.forEach((ym, secs) {
          monthSecs[ym] = (monthSecs[ym] ?? 0) + secs;
        });
      }
      addPeriod('auto:smart:recent-7d', recentSecs);
      addPeriod('auto:smart:last-week', lastWeekSecs);
      monthSecs.forEach((ym, secs) {
        addPeriod('auto:smart:month-$ym', secs);
      });
      return out;
    }();
    // Sidecars from this same pass: work parent selectors feed
    // parentSelectors custom rules and the available-selector list;
    // source->parent groups feed Hub browsing. No extra DB scan.
    final needSelectors =
        includeParentGroups ||
        customTopics.any((d) => d.parentSelectors.isNotEmpty);
    final workParentSelectors = needSelectors
        ? buildWorkParentSelectors(
            entries,
            scope: scope,
            aliasLookup: aliasLookup,
            dimensionsBySource: dimensionsBySource,
            curatedMemberKeys: curatedKeys,
          )
        : const <String, Set<TopicParentSelector>>{};
    final sourceParentGroups = includeParentGroups
        ? buildTopicSourceParentGroups(
            entries,
            autoAlbums: autoAlbums,
            scope: scope,
            aliasLookup: aliasLookup,
            dimensionsBySource: dimensionsBySource,
            tagLookup: tagLookup,
          )
        : const <
            ({String sourceKey, String parent, List<TopicAlbum> albums})
          >[];
    final availableParentSelectors = () {
      if (!includeParentGroups) {
        return const <({TopicParentSelector selector, int workCount})>[];
      }
      final worksBySelector = <TopicParentSelector, Set<String>>{};
      for (final w in works) {
        final selectors = <TopicParentSelector>{
          ...?workParentSelectors[w.workKey],
          for (final k in w.memberKeys) ...?workParentSelectors[k],
        };
        for (final sel in selectors) {
          worksBySelector.putIfAbsent(sel, () => {}).add(w.workKey);
        }
      }
      final list =
          [
            for (final e in worksBySelector.entries)
              (selector: e.key, workCount: e.value.length),
          ]..sort((a, b) {
            final bySource = a.selector.sourceKey.toLowerCase().compareTo(
              b.selector.sourceKey.toLowerCase(),
            );
            if (bySource != 0) return bySource;
            final c = b.workCount.compareTo(a.workCount);
            return c != 0
                ? c
                : a.selector.parent.toLowerCase().compareTo(
                    b.selector.parent.toLowerCase(),
                  );
          });
      return list;
    }();
    final candidates = <TopicCandidateComic>[
      for (final b in builders.values)
        TopicCandidateComic(
          key: b.key,
          title: () {
            for (final candidate in [b.title, b.meta?.title]) {
              final value = candidate?.trim() ?? '';
              if (value.isNotEmpty &&
                  !isPlaceholderComicTitle(
                    value,
                    comicId: b.comicId,
                    sourceKey: b.sourceKey,
                  )) {
                return value;
              }
            }
            final fallback = b.title?.trim() ?? '';
            return fallback.isNotEmpty
                ? fallback
                : ((b.meta?.title?.trim().isNotEmpty ?? false)
                      ? b.meta!.title!.trim()
                      : b.comicId);
          }(),
          author: resolveCleanTopicAuthor(
            meta: b.meta,
            favoriteTags: b.favoriteTags.toList(),
            rescueTags: b.rescueTags,
            dimensions: dimensionsBySource[b.sourceKey] ?? const {},
            tagLookup: tagLookup,
          ),
          sourceKey: b.sourceKey,
          cover: (b.cover?.trim().isNotEmpty ?? false)
              ? b.cover!.trim()
              : ((b.meta?.cover?.trim().isNotEmpty ?? false)
                    ? b.meta!.cover!.trim()
                    : null),
          tags: [
            ...b.favoriteTags,
            ...?b.meta?.plainTags,
            for (final v in (b.meta?.tags ?? const {}).values) ...v,
          ],
        ),
    ]..sort((a, b) => a.title.compareTo(b.title));
    final customAlbums = <TopicAlbum>[
      for (final def in customTopics)
        if (!scope.excludedAlbumIds.contains(def.id) &&
            !smartIds.contains(def.id))
          evaluateCustomTopic(
            def,
            def.mode == CustomTopicMode.curated ? curatedWorks : works,
            aliasLookup: aliasLookup,
            tagLookup: tagLookup,
            scope: scope,
            workParentSelectors: workParentSelectors,
            timeStatsByWorkKey: timeStatsByWorkKey,
          ),
    ];
    final allWorksForFollow = <TopicWorkItem>[...works];
    if (scope.followConfig.followedWorkKeys.isNotEmpty &&
        _settingsOverride == null &&
        App.isInitialized &&
        App.dataPath.isNotEmpty) {
      try {
        final snaps = {
          for (final s in FollowUpdateStore().getAllSnapshots()) s.workKey: s,
        };
        allWorksForFollow.addAll(
          synthesizeFollowedWorksFromSnapshots(
            existingWorks: allWorksForFollow,
            config: scope.followConfig,
            snapshotsByWorkKey: snaps,
          ),
        );
      } catch (_) {}
    }
    final followedWorks = scope.followConfig.hasAnyFollowTargets
        ? resolveAllFollowedWorks(
            allWorks: allWorksForFollow,
            albums: [...customAlbums, ...autoAlbums, ...smartAlbums],
            config: scope.followConfig,
          )
        : const <TopicWorkItem>[];
    final smartWithFollowed = <TopicAlbum>[
      if (followedWorks.isNotEmpty &&
          !scope.excludedAlbumIds.contains(allFollowedSmartTopicId))
        TopicAlbum(
          id: allFollowedSmartTopicId,
          title: 'All followed',
          kind: TopicKind.smart,
          works: followedWorks,
          favoriteCount: followedWorks.where((w) => w.inFavorite).length,
          inProgressCount: followedWorks.where((w) => w.hasProgress).length,
          totalReadSeconds: followedWorks.fold(
            0,
            (sum, w) => sum + w.totalReadSeconds,
          ),
          isPinned: scope.pinnedTopicIds.contains(allFollowedSmartTopicId),
        ),
      ...smartAlbums,
    ];
    return (
      snapshot: (
        works: works,
        autoAlbums: autoAlbums,
        customAlbums: customAlbums,
        smartAlbums: smartWithFollowed,
        knownKeys: builders.keys.toSet(),
        aliasLookup: aliasLookup,
        candidates: candidates,
      ),
      tagLibrary: includeTagLibrary
          ? buildTopicTagLibrary(
              entries,
              scope: scope,
              aliasLookup: aliasLookup,
              dimensionsBySource: dimensionsBySource,
              tagLookup: tagLookup,
              customTagsByKey: customTagsByKey,
              mappedGroups: mappedGroups,
            )
          : const [],
      authorCounts: includeAuthorCounts
          ? buildTopicAuthorCounts(works)
          : const {},
      parentGroups: includeParentGroups
          ? buildTopicParentGroups(
              entries,
              autoAlbums: autoAlbums,
              scope: scope,
              dimensionsBySource: dimensionsBySource,
              tagLookup: tagLookup,
            )
          : const [],
      sourceParentGroups: sourceParentGroups,
      availableParentSelectors: availableParentSelectors,
      daily7dReading: daily7dReading,
      smartPeriodSeconds: smartPeriodSeconds,
    );
  }
}
