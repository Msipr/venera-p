/// Local snapshot of network favorites (Stage 8-NetFavSnapshot).
///
/// Independent database (`network_favorite_snapshot.db`, WAL). Never
/// touches `local_favorite.db`, sync, or export whitelists. Passive
/// observation only upserts; rows are deleted solely after a proven
/// complete refresh (including a successful empty first page) or an
/// explicit user unfavorite.
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';

const String networkFavoriteSnapshotDbName = 'network_favorite_snapshot.db';

class NetworkFavoriteSnapshotItem {
  final String sourceKey;
  final String folderId;
  final String comicId;
  final int sortKey;
  final String? favoriteId;
  final String title;
  final String cover;
  final String? subtitle;
  final List<String> tags;
  final String description;
  final int? maxPage;
  final String? language;
  final double? stars;

  /// First time this comic was seen in a network-favorite snapshot
  /// (epoch ms, from the existing `first_seen_at` column). Null when
  /// unknown / non-positive. Never updated on later refreshes.
  final int? firstSeenAtMs;

  const NetworkFavoriteSnapshotItem({
    required this.sourceKey,
    required this.folderId,
    required this.comicId,
    required this.sortKey,
    this.favoriteId,
    required this.title,
    required this.cover,
    this.subtitle,
    this.tags = const [],
    this.description = '',
    this.maxPage,
    this.language,
    this.stars,
    this.firstSeenAtMs,
  });

  Comic toComic() => Comic.fromJson({
    'title': title,
    'cover': cover,
    'id': comicId,
    'subTitle': subtitle,
    'tags': tags,
    'description': description,
    'maxPage': maxPage,
    'language': language,
    'favoriteId': favoriteId,
    'stars': stars,
  }, sourceKey);
}

/// Immutable summary of one observed network-favorite scope
/// (Stage 8-CustomRule-2). [favoriteGroupKey] matches the
/// `favoriteGroups` entries carried by topic works.
class NetworkFavoriteScopeSummary {
  final String sourceKey;
  final String folderId;
  final String? title;
  final int itemCount;

  const NetworkFavoriteScopeSummary({
    required this.sourceKey,
    required this.folderId,
    this.title,
    required this.itemCount,
  });

  String get favoriteGroupKey => 'network:$sourceKey:$folderId';
}

class NetworkFavoriteSnapshotStore {
  NetworkFavoriteSnapshotStore._({String? dbPathOverride})
    : _dbPathOverride = dbPathOverride;

  static final NetworkFavoriteSnapshotStore _instance =
      NetworkFavoriteSnapshotStore._();

  factory NetworkFavoriteSnapshotStore() => _instance;

  factory NetworkFavoriteSnapshotStore.forTesting({required String dbPath}) =>
      NetworkFavoriteSnapshotStore._(dbPathOverride: dbPath);

  final String? _dbPathOverride;
  Database? _db;
  bool _openFailed = false;

  String get _resolvedDbPath =>
      _dbPathOverride ?? '${App.dataPath}/$networkFavoriteSnapshotDbName';

  void dispose() {
    try {
      _db?.dispose();
    } catch (_) {}
    _db = null;
    _openFailed = false;
  }

  /// Read paths never create an empty .db file.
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
        CREATE TABLE IF NOT EXISTS nf_scope(
          source_key TEXT NOT NULL,
          folder_id TEXT NOT NULL,
          title TEXT,
          state TEXT,
          max_page INTEGER,
          item_count INTEGER NOT NULL DEFAULT 0,
          generation INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0,
          last_full_at INTEGER,
          PRIMARY KEY(source_key, folder_id)
        );''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS nf_item(
          source_key TEXT NOT NULL,
          folder_id TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          sort_key INTEGER NOT NULL DEFAULT 0,
          page_no INTEGER NOT NULL DEFAULT 1,
          index_in_page INTEGER NOT NULL DEFAULT 0,
          favorite_id TEXT,
          title TEXT NOT NULL DEFAULT '',
          cover TEXT NOT NULL DEFAULT '',
          subtitle TEXT,
          tags_json TEXT NOT NULL DEFAULT '[]',
          description TEXT NOT NULL DEFAULT '',
          max_page INTEGER,
          language TEXT,
          stars REAL,
          first_seen_at INTEGER NOT NULL DEFAULT 0,
          last_seen_at INTEGER NOT NULL DEFAULT 0,
          seen_generation INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY(source_key, folder_id, comic_id)
        );''');
      _db = db;
      return db;
    } catch (_) {
      _openFailed = true;
      return null;
    }
  }

  int beginRefreshGeneration(
    String sourceKey,
    String folderId, {
    String? title,
  }) {
    final db = _ensureDb();
    if (db == null) return 0;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      db.execute(
        'INSERT INTO nf_scope(source_key, folder_id, title, state, '
        'generation, updated_at) VALUES(?, ?, ?, ?, 1, ?) '
        'ON CONFLICT(source_key, folder_id) DO UPDATE SET '
        'generation = generation + 1, updated_at = excluded.updated_at, '
        'title = COALESCE(excluded.title, title);',
        [sourceKey, folderId, title, 'partial', now],
      );
      final rows = db.select(
        'SELECT generation FROM nf_scope WHERE source_key = ? AND folder_id = ?;',
        [sourceKey, folderId],
      );
      return rows.isEmpty ? 0 : (rows.first['generation'] as num).toInt();
    } catch (_) {
      return 0;
    }
  }

  void recordPage({
    required String sourceKey,
    required String folderId,
    required int generation,
    required int pageNo,
    required List<Comic> comics,
    int? maxPage,
    bool isComplete = false,
    String? title,
  }) {
    final db = _ensureDb();
    if (db == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      db.execute('BEGIN IMMEDIATE;');
      try {
        db.execute(
          'INSERT INTO nf_scope(source_key, folder_id, title, state, '
          'max_page, generation, updated_at) VALUES(?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT(source_key, folder_id) DO UPDATE SET '
          'title = COALESCE(excluded.title, title), '
          'max_page = COALESCE(excluded.max_page, max_page), '
          'updated_at = excluded.updated_at;',
          [
            sourceKey,
            folderId,
            title,
            isComplete ? 'complete' : 'partial',
            maxPage,
            generation,
            now,
          ],
        );
        for (var i = 0; i < comics.length; i++) {
          final c = comics[i];
          if (c.id.isEmpty) continue;
          final sortKey = pageNo * 100000 + i;
          db.execute(
            '''
            INSERT INTO nf_item(
              source_key, folder_id, comic_id, sort_key, page_no,
              index_in_page, favorite_id, title, cover, subtitle,
              tags_json, description, max_page, language, stars,
              first_seen_at, last_seen_at, seen_generation
            ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(source_key, folder_id, comic_id) DO UPDATE SET
              sort_key = CASE
                WHEN nf_item.seen_generation = excluded.seen_generation
                THEN MIN(nf_item.sort_key, excluded.sort_key)
                ELSE excluded.sort_key END,
              page_no = excluded.page_no,
              index_in_page = excluded.index_in_page,
              favorite_id = excluded.favorite_id,
              title = excluded.title,
              cover = excluded.cover,
              subtitle = excluded.subtitle,
              tags_json = excluded.tags_json,
              description = excluded.description,
              max_page = excluded.max_page,
              language = excluded.language,
              stars = excluded.stars,
              last_seen_at = excluded.last_seen_at,
              seen_generation = excluded.seen_generation;
            ''',
            [
              sourceKey,
              folderId,
              c.id,
              sortKey,
              pageNo,
              i,
              c.favoriteId,
              c.title,
              c.cover,
              c.subtitle,
              jsonEncode(c.tags ?? const <String>[]),
              c.description,
              c.maxPage,
              c.language,
              c.stars,
              now,
              now,
              generation,
            ],
          );
        }
        if (isComplete) {
          db.execute(
            'DELETE FROM nf_item WHERE source_key = ? AND folder_id = ? '
            'AND seen_generation != ?;',
            [sourceKey, folderId, generation],
          );
          db.execute(
            'UPDATE nf_scope SET state = ?, last_full_at = ?, '
            'updated_at = ? WHERE source_key = ? AND folder_id = ?;',
            ['complete', now, now, sourceKey, folderId],
          );
        } else {
          // Incomplete continuous refresh: unseen old tail rows keep
          // their relative order after every row seen this generation.
          final seen = db.select(
            'SELECT COALESCE(MAX(sort_key), 0) AS m FROM nf_item '
            'WHERE source_key = ? AND folder_id = ? AND seen_generation = ?;',
            [sourceKey, folderId, generation],
          );
          final base = seen.isEmpty
              ? 100000
              : (seen.first['m'] as num).toInt() + 1;
          final tail = db.select(
            'SELECT comic_id FROM nf_item WHERE source_key = ? '
            'AND folder_id = ? AND seen_generation != ? '
            'ORDER BY sort_key ASC, comic_id ASC;',
            [sourceKey, folderId, generation],
          );
          for (var i = 0; i < tail.length; i++) {
            db.execute(
              'UPDATE nf_item SET sort_key = ? WHERE source_key = ? '
              'AND folder_id = ? AND comic_id = ?;',
              [base + i, sourceKey, folderId, tail[i]['comic_id']],
            );
          }
        }
        final count = db.select(
          'SELECT COUNT(*) AS c FROM nf_item WHERE source_key = ? AND folder_id = ?;',
          [sourceKey, folderId],
        );
        db.execute(
          'UPDATE nf_scope SET item_count = ?, updated_at = ? '
          'WHERE source_key = ? AND folder_id = ?;',
          [
            count.isEmpty ? 0 : (count.first['c'] as num).toInt(),
            now,
            sourceKey,
            folderId,
          ],
        );
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }
    } catch (_) {}
  }

  void removeComic({
    required String sourceKey,
    String? folderId,
    required String comicId,
  }) {
    final db = _openExistingDbIfAny();
    if (db == null) return;
    try {
      if (folderId == null) {
        db.execute(
          'DELETE FROM nf_item WHERE source_key = ? AND comic_id = ?;',
          [sourceKey, comicId],
        );
      } else {
        db.execute(
          'DELETE FROM nf_item WHERE source_key = ? AND comic_id = ? '
          'AND folder_id IN (?, ?);',
          [sourceKey, comicId, folderId, ''],
        );
      }
    } catch (_) {}
  }

  NetworkFavoriteSnapshotItem _itemFromRow(Row row) {
    List<String> tags = const [];
    try {
      final decoded = jsonDecode('${row['tags_json'] ?? '[]'}');
      if (decoded is List) {
        tags = [for (final e in decoded) '$e'];
      }
    } catch (_) {}
    return NetworkFavoriteSnapshotItem(
      sourceKey: '${row['source_key']}',
      folderId: '${row['folder_id']}',
      comicId: '${row['comic_id']}',
      sortKey: (row['sort_key'] as num?)?.toInt() ?? 0,
      favoriteId: row['favorite_id'] as String?,
      title: '${row['title'] ?? ''}',
      cover: '${row['cover'] ?? ''}',
      subtitle: row['subtitle'] as String?,
      tags: tags,
      description: '${row['description'] ?? ''}',
      maxPage: (row['max_page'] as num?)?.toInt(),
      language: row['language'] as String?,
      stars: (row['stars'] as num?)?.toDouble(),
      firstSeenAtMs: () {
        final v = (row['first_seen_at'] as num?)?.toInt();
        return (v != null && v > 0) ? v : null;
      }(),
    );
  }

  List<Comic> loadScopeComics(String sourceKey, String folderId) {
    final db = _openExistingDbIfAny();
    if (db == null) return const [];
    try {
      final rows = db.select(
        'SELECT * FROM nf_item WHERE source_key = ? AND folder_id = ? '
        'ORDER BY sort_key ASC, comic_id ASC;',
        [sourceKey, folderId],
      );
      return [for (final row in rows) _itemFromRow(row).toComic()];
    } catch (_) {
      return const [];
    }
  }

  List<NetworkFavoriteSnapshotItem> getAllItems() {
    final db = _openExistingDbIfAny();
    if (db == null) return const [];
    try {
      final rows = db.select(
        'SELECT * FROM nf_item ORDER BY source_key ASC, folder_id ASC, '
        'sort_key ASC, comic_id ASC;',
      );
      return [for (final row in rows) _itemFromRow(row)];
    } catch (_) {
      return const [];
    }
  }

  /// All observed scopes, ordered by source then folder. Read-only:
  /// a missing database returns empty and is never created.
  List<NetworkFavoriteScopeSummary> listScopes() {
    final db = _openExistingDbIfAny();
    if (db == null) return const [];
    try {
      final rows = db.select(
        'SELECT source_key, folder_id, title, item_count FROM nf_scope '
        'ORDER BY source_key, folder_id;',
      );
      return [
        for (final row in rows)
          NetworkFavoriteScopeSummary(
            sourceKey: '${row['source_key']}',
            folderId: '${row['folder_id']}',
            title: row['title'] as String?,
            itemCount: (row['item_count'] as num?)?.toInt() ?? 0,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }
}
