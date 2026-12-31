import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';

/// Source tiers: richer sources win field-level merges.
const int kTierList = 1;
const int kTierFavorite = 2;
const int kTierDetail = 3;

const String comicMetaCacheDbName = 'comic_meta_cache.db';

bool _isUsableKey(String sourceKey, String comicId) =>
    sourceKey.isNotEmpty &&
    comicId.isNotEmpty &&
    !sourceKey.startsWith('Unknown:');

String? _nonEmpty(String? v) {
  if (v == null) return null;
  final t = v.trim();
  return t.isEmpty ? null : v;
}

/// Lightweight metadata record. Own schema; deliberately does not reuse
/// [ComicDetails.toJson] (which drops stars/maxPage).
class ComicMetaRecord {
  final String sourceKey;
  final String comicId;
  final String? title;
  final String? subtitle;
  final String? cover;
  final String? author;
  final String? description;
  final Map<String, List<String>> tags;
  final List<String> plainTags;
  final String? uploader;
  final String? uploadTime;
  final String? updateTime;
  final double? stars;
  final int? maxPage;
  final int? chapterCount;
  final int sourceTier;
  final int byteSize;
  final int updatedAt;
  final int lastAccessedAt;

  const ComicMetaRecord({
    required this.sourceKey,
    required this.comicId,
    this.title,
    this.subtitle,
    this.cover,
    this.author,
    this.description,
    this.tags = const {},
    this.plainTags = const [],
    this.uploader,
    this.uploadTime,
    this.updateTime,
    this.stars,
    this.maxPage,
    this.chapterCount,
    this.sourceTier = kTierList,
    this.byteSize = 0,
    this.updatedAt = 0,
    this.lastAccessedAt = 0,
  });

  String get key => '$sourceKey@$comicId';

  ComicMetaRecord copyWith({
    String? title,
    String? subtitle,
    String? cover,
    String? author,
    String? description,
    Map<String, List<String>>? tags,
    List<String>? plainTags,
    String? uploader,
    String? uploadTime,
    String? updateTime,
    double? stars,
    int? maxPage,
    int? chapterCount,
    int? sourceTier,
    int? byteSize,
    int? updatedAt,
    int? lastAccessedAt,
  }) {
    return ComicMetaRecord(
      sourceKey: sourceKey,
      comicId: comicId,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      cover: cover ?? this.cover,
      author: author ?? this.author,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      plainTags: plainTags ?? this.plainTags,
      uploader: uploader ?? this.uploader,
      uploadTime: uploadTime ?? this.uploadTime,
      updateTime: updateTime ?? this.updateTime,
      stars: stars ?? this.stars,
      maxPage: maxPage ?? this.maxPage,
      chapterCount: chapterCount ?? this.chapterCount,
      sourceTier: sourceTier ?? this.sourceTier,
      byteSize: byteSize ?? this.byteSize,
      updatedAt: updatedAt ?? this.updatedAt,
      lastAccessedAt: lastAccessedAt ?? this.lastAccessedAt,
    );
  }

  /// Logical UTF-8 byte estimate (cover is a URL/path, never image bytes).
  int computeByteSize() {
    var n = 128; // row overhead
    for (final s in [
      sourceKey,
      comicId,
      title,
      subtitle,
      cover,
      author,
      description,
      uploader,
      uploadTime,
      updateTime,
    ]) {
      if (s != null) n += utf8.encode(s).length;
    }
    n += utf8.encode(jsonEncode(tags)).length;
    n += utf8.encode(jsonEncode(plainTags)).length;
    if (chapterCount != null) n += 8;
    return n;
  }

  ComicMetaRecord normalized({int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final cleanTags = <String, List<String>>{};
    tags.forEach((k, v) {
      final vals = v.where((e) => e.trim().isNotEmpty).toSet().toList();
      if (k.trim().isNotEmpty && vals.isNotEmpty) cleanTags[k] = vals;
    });
    final cleanPlain = <String>[];
    for (final t in plainTags) {
      if (t.trim().isNotEmpty && !cleanPlain.contains(t)) cleanPlain.add(t);
    }
    final r = ComicMetaRecord(
      sourceKey: sourceKey,
      comicId: comicId,
      title: _nonEmpty(title),
      subtitle: _nonEmpty(subtitle),
      cover: _nonEmpty(cover),
      author: _nonEmpty(author),
      description: _nonEmpty(description),
      tags: cleanTags,
      plainTags: cleanPlain,
      uploader: _nonEmpty(uploader),
      uploadTime: _nonEmpty(uploadTime),
      updateTime: _nonEmpty(updateTime),
      stars: stars,
      maxPage: maxPage,
      chapterCount: (chapterCount != null && chapterCount! > 0)
          ? chapterCount
          : null,
      sourceTier: sourceTier,
      updatedAt: updatedAt == 0 ? now : updatedAt,
      lastAccessedAt: lastAccessedAt == 0 ? now : lastAccessedAt,
    );
    return r.copyWith(byteSize: r.computeByteSize());
  }

  static ComicMetaRecord? fromComicDetails(
    ComicDetails d, {
    int? nowMs,
    bool chaptersKnown = true,
  }) {
    if (!_isUsableKey(d.sourceKey, d.comicId)) return null;
    return ComicMetaRecord(
      sourceKey: d.sourceKey,
      comicId: d.comicId,
      title: d.title,
      subtitle: d.subTitle,
      cover: d.cover,
      author: d.findAuthor(),
      description: d.description,
      tags: d.tags.map((k, v) => MapEntry(k, List<String>.from(v))),
      plainTags: d.plainTags,
      uploader: d.uploader,
      uploadTime: d.uploadTime,
      updateTime: d.updateTime ?? d.findUpdateTime(),
      stars: d.stars,
      maxPage: d.maxPage,
      chapterCount: () {
        if (!chaptersKnown) return null;
        if (d.chapters == null) return 1;
        try {
          final n = d.chapters!.length;
          return n > 0 ? n : null;
        } catch (_) {
          return null;
        }
      }(),
      sourceTier: kTierDetail,
    ).normalized(nowMs: nowMs);
  }

  static ComicMetaRecord? fromComic(Comic c, {int? nowMs}) {
    if (!_isUsableKey(c.sourceKey, c.id)) return null;
    final plain = c.tags ?? const <String>[];
    String? author;
    const prefixes = ['author:', 'artist:', '作者:', '画师:', '作者：', '画师：'];
    for (final t in plain) {
      final lower = t.toLowerCase();
      for (final p in prefixes) {
        if (lower.startsWith(p) && t.length > p.length) {
          author = t.substring(p.length).trim();
          break;
        }
      }
      if (author != null && author.isNotEmpty) break;
    }
    return ComicMetaRecord(
      sourceKey: c.sourceKey,
      comicId: c.id,
      title: c.title,
      subtitle: c.subtitle,
      cover: c.cover,
      author: author,
      description: c.description,
      plainTags: List<String>.from(plain),
      stars: c.stars,
      maxPage: c.maxPage,
      sourceTier: kTierList,
    ).normalized(nowMs: nowMs);
  }

  static ComicMetaRecord? fromFavoriteItem(FavoriteItem f, {int? nowMs}) {
    final sourceKey = f.sourceKey;
    if (!_isUsableKey(sourceKey, f.id)) return null;
    return ComicMetaRecord(
      sourceKey: sourceKey,
      comicId: f.id,
      title: f.name,
      cover: f.coverPath,
      author: f.author,
      plainTags: List<String>.from(f.tags),
      sourceTier: kTierFavorite,
    ).normalized(nowMs: nowMs);
  }
}

/// Pure field-level merge. Higher/equal tier non-empty values overwrite;
/// lower tier only fills blanks and never replaces namespace tags.
ComicMetaRecord mergeComicMeta(
  ComicMetaRecord? existing,
  ComicMetaRecord incoming, {
  int? nowMs,
}) {
  final inc = incoming.normalized(nowMs: nowMs);
  if (existing == null) return inc;
  final old = existing.normalized(nowMs: nowMs);
  final higher = inc.sourceTier >= old.sourceTier;
  T? pick<T>(T? oldV, T? newV) {
    if (newV == null || (newV is String && newV.trim().isEmpty)) return oldV;
    if (higher) return newV;
    return oldV ?? newV;
  }

  final mergedTags = old.tags.map((k, v) => MapEntry(k, List<String>.from(v)));
  inc.tags.forEach((k, v) {
    if (v.isEmpty) return;
    if (higher || !mergedTags.containsKey(k)) {
      mergedTags[k] = List<String>.from(v);
    }
  });
  final plain = <String>[...old.plainTags];
  for (final t in inc.plainTags) {
    if (!plain.contains(t)) plain.add(t);
  }
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final merged = ComicMetaRecord(
    sourceKey: old.sourceKey,
    comicId: old.comicId,
    title: pick(old.title, inc.title),
    subtitle: pick(old.subtitle, inc.subtitle),
    cover: pick(old.cover, inc.cover),
    author: pick(old.author, inc.author),
    description: pick(old.description, inc.description),
    tags: mergedTags,
    plainTags: plain,
    uploader: pick(old.uploader, inc.uploader),
    uploadTime: pick(old.uploadTime, inc.uploadTime),
    updateTime: pick(old.updateTime, inc.updateTime),
    stars: pick(old.stars, inc.stars),
    maxPage: pick(old.maxPage, inc.maxPage),
    chapterCount: pick(old.chapterCount, inc.chapterCount),
    sourceTier: math.max(old.sourceTier, inc.sourceTier),
    updatedAt: now,
    lastAccessedAt: now,
  );
  return merged.copyWith(byteSize: merged.computeByteSize());
}

/// Pure LRU decision: keys to evict (oldest first) to reach 90% of limit.
/// limitBytes <= 0 means unlimited.
List<String> selectLruEvictionKeys(
  List<({String key, int byteSize, int lastAccessedAt})> entries, {
  required int limitBytes,
}) {
  if (limitBytes <= 0) return const [];
  var total = entries.fold<int>(0, (s, e) => s + e.byteSize);
  if (total <= limitBytes) return const [];
  final target = (limitBytes * 0.9).floor();
  final sorted = [...entries]
    ..sort((a, b) {
      final c = a.lastAccessedAt.compareTo(b.lastAccessedAt);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  final evict = <String>[];
  for (final e in sorted) {
    if (total <= target) break;
    evict.add(e.key);
    total -= e.byteSize;
  }
  return evict;
}

/// Independent local SQLite metadata cache. The db file never enters
/// exportAppData/WebDAV sync, so browsing traces stay on-device.
class ComicMetaCache {
  static ComicMetaCache? _instance;
  factory ComicMetaCache() => _instance ??= ComicMetaCache._();

  ComicMetaCache._({
    String? dbPathOverride,
    bool Function()? enabledOverride,
    int Function()? limitMBOverride,
    DateTime Function()? now,
  }) : _dbPathOverride = dbPathOverride,
       _enabledOverride = enabledOverride,
       _limitMBOverride = limitMBOverride,
       _now = now ?? DateTime.now;

  @visibleForTesting
  ComicMetaCache.forTesting({
    required String dbPath,
    bool Function()? enabledOverride,
    int Function()? limitMBOverride,
    DateTime Function()? now,
  }) : this._(
         dbPathOverride: dbPath,
         enabledOverride: enabledOverride,
         limitMBOverride: limitMBOverride,
         now: now,
       );

  final String? _dbPathOverride;
  final bool Function()? _enabledOverride;
  final int Function()? _limitMBOverride;
  final DateTime Function() _now;

  Database? _db;
  bool _openFailed = false;
  final Map<String, ComicMetaRecord> _pending = {};
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  Timer? _debounce;

  /// Lightweight in-memory revision for single-key UI patching.
  /// Incremented only after a record is merged into [_pending].
  ValueNotifier<int> get revision => _revision;

  bool get isInitialized => _db != null;

  @visibleForTesting
  int get pendingCount => _pending.length;

  bool get _enabled {
    try {
      return _enabledOverride?.call() ??
          appdata.settings['comicMetaCacheEnabled'] != false;
    } catch (_) {
      return true;
    }
  }

  int get _limitMB {
    try {
      final v =
          _limitMBOverride?.call() ?? appdata.settings['comicMetaCacheLimitMB'];
      return v is num ? v.toInt() : 100;
    } catch (_) {
      return 100;
    }
  }

  String get _resolvedDbPath =>
      _dbPathOverride ?? '${App.dataPath}/$comicMetaCacheDbName';

  /// Read-only access: never creates an empty .db file. Returns the open
  /// handle, or opens an existing on-disk database; null when no cache
  /// file exists yet (or a previous open failed).
  Database? _openExistingDbIfAny() {
    if (_db != null) return _db;
    if (_openFailed) return null;
    try {
      if (!File(_resolvedDbPath).existsSync()) return null;
    } catch (_) {
      return null;
    }
    return _ensureDb();
  }

  Database? _ensureDb() {
    if (_db != null) return _db;
    if (_openFailed) return null;
    try {
      final path = _resolvedDbPath;
      final parent = File(path).parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      final db = sqlite3.open(path);
      db.execute('PRAGMA journal_mode=WAL;');
      db.execute('PRAGMA synchronous=NORMAL;');
      db.execute('''
        CREATE TABLE IF NOT EXISTS comic_meta (
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          title TEXT, subtitle TEXT, cover TEXT, author TEXT,
          description TEXT, tags_json TEXT NOT NULL DEFAULT '{}',
          plain_tags_json TEXT NOT NULL DEFAULT '[]',
          uploader TEXT, upload_time TEXT, update_time TEXT,
          stars REAL, max_page INTEGER, chapter_count INTEGER,
          source_tier INTEGER NOT NULL DEFAULT 1,
          byte_size INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0,
          last_accessed_at INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (source_key, comic_id)
        );''');
      final columns = db.select('PRAGMA table_info(comic_meta);');
      if (!columns.any((e) => e['name'] == 'chapter_count')) {
        db.execute('ALTER TABLE comic_meta ADD COLUMN chapter_count INTEGER;');
      }
      db.execute(
        'CREATE INDEX IF NOT EXISTS idx_comic_meta_author ON comic_meta(author);',
      );
      db.execute(
        'CREATE INDEX IF NOT EXISTS idx_comic_meta_lru ON comic_meta(last_accessed_at);',
      );
      db.execute('''
        CREATE TABLE IF NOT EXISTS meta_tags (
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          namespace TEXT NOT NULL,
          value TEXT NOT NULL,
          PRIMARY KEY (source_key, comic_id, namespace, value)
        );''');
      db.execute(
        'CREATE INDEX IF NOT EXISTS idx_meta_tags_ns_val ON meta_tags(namespace, value);',
      );
      db.execute(
        'CREATE INDEX IF NOT EXISTS idx_meta_tags_val ON meta_tags(value);',
      );
      _db = db;
      return db;
    } catch (_) {
      _openFailed = true;
      return null;
    }
  }

  void _enqueue(ComicMetaRecord? record) {
    if (record == null || !_enabled) return;
    final nowMs = _now().millisecondsSinceEpoch;
    _pending[record.key] = mergeComicMeta(
      _pending[record.key],
      record,
      nowMs: nowMs,
    );
    _revision.value++;
    if (_pending.length >= 100) {
      unawaited(flushNow());
    } else {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 1500), () {
        unawaited(flushNow());
      });
    }
  }

  void observeDetails(ComicDetails details, {bool chaptersKnown = true}) {
    try {
      _enqueue(
        ComicMetaRecord.fromComicDetails(
          details,
          nowMs: _now().millisecondsSinceEpoch,
          chaptersKnown: chaptersKnown,
        ),
      );
    } catch (_) {}
    // Passive follow snapshot (Stage 8-FollowTopicUI-1): opening
    // any detail refreshes chapter/page/time baseline with zero
    // extra network. Strictly gated so unit tests (App not
    // initialized) have zero disk side effects.
    try {
      if (App.isInitialized &&
          App.dataPath.isNotEmpty &&
          details.sourceKey != 'local') {
        final repo = TopicRepository();
        final scope = repo.loadScope();
        final followConfig = scope.followConfig;
        final workKey = '${details.sourceKey}@${details.comicId}';
        final aliases = <String>{workKey};
        if (followConfig.workRulesByKey.isNotEmpty ||
            followConfig.followedWorkKeys.isNotEmpty ||
            followConfig.followedTopicIds.isNotEmpty) {
          for (final g in repo.loadAliasGroups()) {
            if (g.members.contains(workKey)) {
              aliases
                ..add(g.id)
                ..addAll(g.members);
            }
          }
        }
        var isFollowed = aliases.any(followConfig.followedWorkKeys.contains);
        if (!isFollowed && followConfig.followedTopicIds.isNotEmpty) {
          try {
            final snap = repo.loadTopicSnapshot(scopeOverride: scope);
            final albums = [
              ...snap.customAlbums,
              ...snap.autoAlbums,
              ...snap.smartAlbums,
            ];
            isFollowed = aliases.any(
              (k) => isWorkCurrentlyFollowed(
                workKey: k,
                albums: albums,
                config: followConfig,
              ),
            );
          } catch (_) {}
        }
        final policy = resolveEffectiveFollowPolicy(
          followConfig,
          sourceKey: details.sourceKey,
          workKey: workKey,
          aliases: aliases,
        );
        FollowUpdateStore().recordObservation(
          detectChapters: policy.enabled && policy.detectChapters,
          detectPages: policy.enabled && policy.detectPages,
          detectUpdateTime: policy.enabled && policy.detectUpdateTime,
          sourceKey: details.sourceKey,
          comicId: details.comicId,
          title: details.title,
          cover: details.cover,
          updateTime: details.updateTime ?? details.findUpdateTime(),
          uploadTime: details.uploadTime,
          maxPage: details.maxPage,
          chapters: extractFollowChapters(details.chapters),
          chaptersKnown: chaptersKnown,
          ignoredChapterGroups: policy.ignoredChapterGroups,
          markEventSeenImmediately: !isFollowed,
          nowMs: _now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {}
  }

  void observeComics(Iterable<Comic> comics) {
    try {
      if (!_enabled) return;
      for (final c in comics) {
        _enqueue(
          ComicMetaRecord.fromComic(c, nowMs: _now().millisecondsSinceEpoch),
        );
      }
    } catch (_) {}
  }

  void observeFavorite(FavoriteItem comic) {
    try {
      _enqueue(
        ComicMetaRecord.fromFavoriteItem(
          comic,
          nowMs: _now().millisecondsSinceEpoch,
        ),
      );
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> flushNow() async {
    _debounce?.cancel();
    _debounce = null;
    if (_pending.isEmpty) return;
    final batch = _pending.values.toList();
    _pending.clear();
    final db = _ensureDb();
    if (db == null) return;
    try {
      db.execute('BEGIN IMMEDIATE;');
      try {
        for (final record in batch) {
          final existing = _readOne(db, record.sourceKey, record.comicId);
          final merged = mergeComicMeta(
            existing,
            record,
            nowMs: _now().millisecondsSinceEpoch,
          );
          _upsert(db, merged);
        }
        _applyLru(db);
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }
    } catch (_) {
      // Passive cache: never surface write failures to the main flow.
    }
  }

  void _upsert(Database db, ComicMetaRecord r) {
    db.execute(
      '''INSERT OR REPLACE INTO comic_meta
        (source_key, comic_id, title, subtitle, cover, author, description,
         tags_json, plain_tags_json, uploader, upload_time, update_time,
         stars, max_page, chapter_count, source_tier, byte_size, updated_at, last_accessed_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);''',
      [
        r.sourceKey,
        r.comicId,
        r.title,
        r.subtitle,
        r.cover,
        r.author,
        r.description,
        jsonEncode(r.tags),
        jsonEncode(r.plainTags),
        r.uploader,
        r.uploadTime,
        r.updateTime,
        r.stars,
        r.maxPage,
        r.chapterCount,
        r.sourceTier,
        r.byteSize,
        r.updatedAt,
        r.lastAccessedAt,
      ],
    );
    db.execute('DELETE FROM meta_tags WHERE source_key = ? AND comic_id = ?;', [
      r.sourceKey,
      r.comicId,
    ]);
    final stmt = db.prepare(
      'INSERT OR IGNORE INTO meta_tags (source_key, comic_id, namespace, value) VALUES (?, ?, ?, ?);',
    );
    try {
      r.tags.forEach((ns, values) {
        for (final v in values) {
          stmt.execute([r.sourceKey, r.comicId, ns, v]);
        }
      });
      for (final v in r.plainTags) {
        stmt.execute([r.sourceKey, r.comicId, '', v]);
      }
    } finally {
      stmt.dispose();
    }
  }

  void _applyLru(Database db) {
    final limitMB = _limitMB;
    if (limitMB <= 0) return; // unlimited
    final limitBytes = limitMB * 1024 * 1024;
    // Fast path: single aggregate row; under the limit this allocates no
    // per-record Dart objects at all.
    final totalRows = db.select(
      'SELECT COALESCE(SUM(byte_size), 0) AS s FROM comic_meta;',
    );
    final total = (totalRows.first['s'] as num?)?.toInt() ?? 0;
    if (total <= limitBytes) return;
    final rows = db.select(
      'SELECT source_key, comic_id, byte_size, last_accessed_at FROM comic_meta ORDER BY last_accessed_at ASC;',
    );
    final entries = rows
        .map(
          (row) => (
            key: '${row['source_key']}@${row['comic_id']}',
            byteSize: (row['byte_size'] as num?)?.toInt() ?? 0,
            lastAccessedAt: (row['last_accessed_at'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList();
    final evict = selectLruEvictionKeys(entries, limitBytes: limitBytes);
    for (final key in evict) {
      final i = key.indexOf('@');
      if (i <= 0) continue;
      final sk = key.substring(0, i);
      final id = key.substring(i + 1);
      db.execute(
        'DELETE FROM meta_tags WHERE source_key = ? AND comic_id = ?;',
        [sk, id],
      );
      db.execute(
        'DELETE FROM comic_meta WHERE source_key = ? AND comic_id = ?;',
        [sk, id],
      );
    }
  }

  ComicMetaRecord? _rowToRecord(Row row) {
    Map<String, List<String>> tags = {};
    List<String> plain = [];
    try {
      final decoded = jsonDecode(row['tags_json'] as String? ?? '{}');
      if (decoded is Map) {
        decoded.forEach((k, v) {
          if (v is List) tags['$k'] = v.map((e) => '$e').toList();
        });
      }
    } catch (_) {}
    try {
      final decoded = jsonDecode(row['plain_tags_json'] as String? ?? '[]');
      if (decoded is List) plain = decoded.map((e) => '$e').toList();
    } catch (_) {}
    return ComicMetaRecord(
      sourceKey: row['source_key'] as String,
      comicId: row['comic_id'] as String,
      title: row['title'] as String?,
      subtitle: row['subtitle'] as String?,
      cover: row['cover'] as String?,
      author: row['author'] as String?,
      description: row['description'] as String?,
      tags: tags,
      plainTags: plain,
      uploader: row['uploader'] as String?,
      uploadTime: row['upload_time'] as String?,
      updateTime: row['update_time'] as String?,
      stars: (row['stars'] as num?)?.toDouble(),
      maxPage: (row['max_page'] as num?)?.toInt(),
      chapterCount: () {
        try {
          return (row['chapter_count'] as num?)?.toInt();
        } catch (_) {
          return null;
        }
      }(),
      sourceTier: (row['source_tier'] as num?)?.toInt() ?? kTierList,
      byteSize: (row['byte_size'] as num?)?.toInt() ?? 0,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      lastAccessedAt: (row['last_accessed_at'] as num?)?.toInt() ?? 0,
    );
  }

  ComicMetaRecord? _readOne(Database db, String sourceKey, String comicId) {
    final rows = db.select(
      'SELECT * FROM comic_meta WHERE source_key = ? AND comic_id = ?;',
      [sourceKey, comicId],
    );
    return rows.isEmpty ? null : _rowToRecord(rows.first);
  }

  /// Batch read by '$sourceKey@$comicId' keys, chunked. Read-only by
  /// default; pass [touch] to refresh last_accessed_at (LRU recency).
  Map<String, ComicMetaRecord> getByKeys(
    Iterable<String> keys, {
    bool touch = false,
  }) {
    final result = <String, ComicMetaRecord>{};
    final requestedKeys = keys.toSet();
    final pairs = <(String, String)>[];
    for (final key in requestedKeys) {
      final i = key.indexOf('@');
      if (i > 0 && i < key.length - 1) {
        pairs.add((key.substring(0, i), key.substring(i + 1)));
      }
    }
    if (pairs.isEmpty) return result;
    final db = _openExistingDbIfAny();
    if (db == null) {
      _mergePendingInto(result, onlyKeys: requestedKeys);
      return result;
    }
    try {
      for (var start = 0; start < pairs.length; start += 200) {
        final chunk = pairs.sublist(start, math.min(start + 200, pairs.length));
        final placeholders = List.filled(chunk.length, '(?, ?)').join(', ');
        final rows = db.select(
          'SELECT * FROM comic_meta WHERE (source_key, comic_id) IN ($placeholders);',
          [
            for (final p in chunk) ...[p.$1, p.$2],
          ],
        );
        for (final row in rows) {
          final r = _rowToRecord(row);
          if (r != null) result[r.key] = r;
        }
      }
      if (touch && result.isNotEmpty) {
        final nowMs = _now().millisecondsSinceEpoch;
        db.execute('BEGIN IMMEDIATE;');
        try {
          for (final r in result.values) {
            db.execute(
              'UPDATE comic_meta SET last_accessed_at = ? WHERE source_key = ? AND comic_id = ?;',
              [nowMs, r.sourceKey, r.comicId],
            );
          }
          db.execute('COMMIT;');
        } catch (_) {
          try {
            db.execute('ROLLBACK;');
          } catch (_) {}
        }
      }
    } catch (_) {}
    // Detail return must see observeDetails writes still inside the
    // 1.5s debounce window; merge pending tier-safely over DB rows.
    _mergePendingInto(result, onlyKeys: requestedKeys);
    return result;
  }

  void _mergePendingInto(
    Map<String, ComicMetaRecord> result, {
    Set<String>? onlyKeys,
  }) {
    if (_pending.isEmpty) return;
    for (final pending in _pending.values) {
      if (onlyKeys != null && !onlyKeys.contains(pending.key)) continue;
      result[pending.key] = mergeComicMeta(result[pending.key], pending);
    }
  }

  /// Read-only full scan for topic building (Stage 7B-2). Uses
  /// [_openExistingDbIfAny] so a missing cache never creates an empty
  /// .db file; any failure returns an empty list.
  List<ComicMetaRecord> getAllRecords({int? minTier, int? limit}) {
    final db = _openExistingDbIfAny();
    if (db == null) {
      final merged = <String, ComicMetaRecord>{};
      _mergePendingInto(merged);
      return _filterRecords(merged.values, minTier: minTier, limit: limit);
    }
    try {
      final where = minTier != null ? 'WHERE source_tier >= ? ' : '';
      final limitClause = (limit != null && limit > 0) ? 'LIMIT ? ' : '';
      final rows = db.select(
        'SELECT * FROM comic_meta ${where}ORDER BY last_accessed_at DESC $limitClause;',
        [if (minTier != null) minTier, if (limit != null && limit > 0) limit],
      );
      final merged = <String, ComicMetaRecord>{
        for (final row in rows)
          if (_rowToRecord(row) case final r?) r.key: r,
      };
      _mergePendingInto(merged);
      return _filterRecords(merged.values, minTier: minTier, limit: limit);
    } catch (_) {
      final merged = <String, ComicMetaRecord>{};
      _mergePendingInto(merged);
      return _filterRecords(merged.values, minTier: minTier, limit: limit);
    }
  }

  List<ComicMetaRecord> _filterRecords(
    Iterable<ComicMetaRecord> records, {
    int? minTier,
    int? limit,
  }) {
    final list = [
      for (final r in records)
        if (minTier == null || r.sourceTier >= minTier) r,
    ]..sort((a, b) => b.lastAccessedAt.compareTo(a.lastAccessedAt));
    if (limit != null && limit > 0 && list.length > limit) {
      return list.sublist(0, limit);
    }
    return list;
  }

  int getRecordCount() {
    final db = _openExistingDbIfAny();
    if (db == null) return 0;
    try {
      final rows = db.select('SELECT COUNT(*) AS c FROM comic_meta;');
      return (rows.first['c'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  int getLogicalBytes() {
    final db = _openExistingDbIfAny();
    if (db == null) return 0;
    try {
      final rows = db.select(
        'SELECT COALESCE(SUM(byte_size), 0) AS s FROM comic_meta;',
      );
      return (rows.first['s'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clearAll() async {
    _debounce?.cancel();
    _debounce = null;
    _pending.clear();
    if (_db == null) {
      var exists = false;
      try {
        exists = File(_resolvedDbPath).existsSync();
      } catch (_) {}
      if (!exists) return; // nothing on disk; do not create an empty db
    }
    // A transient earlier open failure must not permanently block a
    // user-requested clear of an existing database file.
    _openFailed = false;
    final db = _ensureDb();
    if (db == null) return;
    try {
      db.execute('BEGIN IMMEDIATE;');
      try {
        db.execute('DELETE FROM meta_tags;');
        db.execute('DELETE FROM comic_meta;');
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }
      try {
        db.execute('VACUUM;');
      } catch (_) {}
    } catch (_) {}
  }

  void dispose() {
    _debounce?.cancel();
    _debounce = null;
    _pending.clear();
    try {
      _db?.dispose();
    } catch (_) {}
    _db = null;
    _openFailed = false;
    if (identical(_instance, this)) _instance = null;
  }
}
