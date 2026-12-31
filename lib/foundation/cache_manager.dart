import 'dart:ffi';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/utils/io.dart';

import 'app.dart';

class CacheManager {
  static String get cachePath => '${App.cachePath}/cache';

  static CacheManager? instance;

  late Database _db;

  int? _currentSize;

  /// size in bytes
  int get currentSize => _currentSize ?? 0;

  int dir = 0;

  int _limitSize = 2 * 1024 * 1024 * 1024;

  static Future<int> _scanDir(Pointer<void> dbP, String dir) async {
    try {
      final dirEntity = Directory(dir);
      if (!dirEntity.existsSync()) {
        return 0;
      }
      var res = await Isolate.run(() async {
        int totalSize = 0;
        List<String> unmanagedFiles = [];
        var db = sqlite3.fromPointer(dbP);
        try {
          final targetDir = Directory(dir);
          if (!targetDir.existsSync()) {
            return {
              'totalSize': 0,
              'unmanagedFiles': <String>[],
            };
          }
          await for (var file in targetDir.list(recursive: true).handleError((_) {})) {
            if (file is File) {
              int size;
              try {
                size = await file.length();
              } catch (_) {
                continue;
              }
              var segments = file.uri.pathSegments;
              var name = segments.last;
              var parentDir = segments.elementAtOrNull(segments.length - 2) ?? "*";
              var res = db.select('''
                SELECT * FROM cache
                WHERE dir = ? AND name = ?
              ''', [parentDir, name]);
              if (res.isEmpty) {
                unmanagedFiles.add(file.path);
              } else {
                totalSize += size;
              }
            }
          }
        } catch (_) {
          return {
            'totalSize': 0,
            'unmanagedFiles': <String>[],
          };
        }
        return {
          'totalSize': totalSize,
          'unmanagedFiles': unmanagedFiles,
        };
      });
      // delete unmanaged files
      // Only modify the database in the main isolate to avoid deadlock
      final unmanaged = res['unmanagedFiles'] as List<String>? ?? const [];
      for (var filePath in unmanaged) {
        try {
          var file = File(filePath);
          if (await file.exists()) {
            await file.delete();
          }
          var segments = file.uri.pathSegments;
          var name = segments.last;
          var parentDir = segments.elementAtOrNull(segments.length - 2) ?? "*";
          CacheManager()._db.execute('''
            DELETE FROM cache
            WHERE dir = ? AND name = ?
          ''', [parentDir, name]);
        } catch (_) {}
      }
      return (res['totalSize'] as int?) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  CacheManager._create() {
    Directory(cachePath).createSync(recursive: true);
    _db = sqlite3.open('${App.dataPath}/cache.db');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS cache (
        key TEXT PRIMARY KEY NOT NULL,
        dir TEXT NOT NULL,
        name TEXT NOT NULL,
        expires INTEGER NOT NULL,
        type TEXT
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS chapter_cache_meta (
        source_key TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        chapter_eid TEXT NOT NULL,
        chapter_title TEXT,
        comic_title TEXT,
        total_pages INTEGER,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (source_key, comic_id, chapter_eid)
      )
    ''');
    _scanDir(_db.handle, cachePath).then((value) {
      if (_isDisposed) return;
      _currentSize = value;
      checkCache();
    }).catchError((_) {});
  }

  /// Get the singleton instance of CacheManager.
  factory CacheManager() => instance ??= CacheManager._create();

  bool _isDisposed = false;
  bool get isDisposed => _isDisposed;

  final Set<String> _lockedKeys = <String>{};
  int _writeTokenSeq = 0;
  int _clearToken = 0;
  final Map<String, int> _keyDeletedTokens = <String, int>{};

  bool isKeyLocked(String key) => _lockedKeys.contains(key);
  void lockKey(String key) => _lockedKeys.add(key);
  void unlockKey(String key) => _lockedKeys.remove(key);
  void lockKeys(Iterable<String> keys) => _lockedKeys.addAll(keys);
  void unlockKeys(Iterable<String> keys) => _lockedKeys.removeAll(keys);

  /// Acquire a write token representing current generation for [key] before long async download.
  int acquireWriteToken(String key) => ++_writeTokenSeq;

  /// Check whether a given write token is still valid for [key].
  bool isWriteTokenValid(String key, int token) {
    if (_lockedKeys.contains(key)) return false;
    if (token <= _clearToken) return false;
    final deletedToken = _keyDeletedTokens[key] ?? 0;
    return token > deletedToken;
  }

  /// Mark keys as deleted/stale for any writes initiated at or before this moment.
  void markKeysDeleted(Iterable<String> keys) {
    final token = ++_writeTokenSeq;
    for (final k in keys) {
      _keyDeletedTokens[k] = token;
    }
    if (_keyDeletedTokens.length > 50000) {
      _keyDeletedTokens.clear();
    }
  }

  /// set cache size limit in MB
  void setLimitSize(int size) {
    _limitSize = size * 1024 * 1024;
  }

  /// Write cache to disk.
  Future<void> writeCache(
    String key,
    List<int> data, [
    int duration = 7 * 24 * 60 * 60 * 1000,
    int? writeToken,
    String? type,
  ]) async {
    final token = writeToken ?? ++_writeTokenSeq;
    if (_lockedKeys.contains(key) ||
        token <= _clearToken ||
        ((_keyDeletedTokens[key] ?? 0) >= token)) {
      // Key was locked or deleted/cleared after this write/download started; abort.
      return;
    }
    await _deleteInternal(key);
    this.dir++;
    this.dir %= 100;
    var dir = this.dir;
    var name = md5.convert(key.codeUnits).toString();
    var file = File('$cachePath/$dir/$name');
    await file.create(recursive: true);
    await file.writeAsBytes(data);

    // Final check before SQLite insert: abort and remove file if deletion occurred during write
    if (_lockedKeys.contains(key) ||
        token <= _clearToken ||
        ((_keyDeletedTokens[key] ?? 0) >= token)) {
      if (await file.exists()) {
        await file.delete();
      }
      return;
    }

    var expires = DateTime.now().millisecondsSinceEpoch + duration;
    _db.execute('''
      INSERT OR REPLACE INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?)
    ''', [key, dir.toString(), name, expires, type]);
    if (_currentSize != null) {
      _currentSize = _currentSize! + data.length;
    }
    checkCacheIfRequired();
  }

  /// Find cache by key.
  /// If cache is expired, it will be deleted and return null.
  /// If cache is not found, it will return null.
  /// If cache is found, it will return the file, and update the expires time.
  Future<File?> findCache(String key) async {
    if (_lockedKeys.contains(key)) {
      return null;
    }
    var res = _db.select('''
      SELECT * FROM cache
      WHERE key = ?
    ''', [key]);
    if (res.isEmpty) {
      return null;
    }
    var row = res.first;
    var dir = row[1] as String;
    var name = row[2] as String;
    var expires = row[3] as int;
    var file = File('$cachePath/$dir/$name');
    var now = DateTime.now().millisecondsSinceEpoch;
    if (expires < now) {
      // expired
      _db.execute('''
        DELETE FROM cache
        WHERE key = ?
      ''', [key]);
      if (await file.exists()) {
        await file.delete();
      }
      return null;
    }
    if (await file.exists()) {
      // update time
      var expires = now + 7 * 24 * 60 * 60 * 1000;
      _db.execute('''
        UPDATE cache
        SET expires = ?
        WHERE key = ?
      ''', [expires, key]);
      return file;
    } else {
      _db.execute('''
        DELETE FROM cache
        WHERE key = ?
      ''', [key]);
    }
    return null;
  }

  bool _isChecking = false;

  /// Check cache size and delete expired cache.
  /// Only check cache if current size is greater than limit size.
  void checkCacheIfRequired() {
    if (_currentSize != null && _currentSize! > _limitSize) {
      checkCache();
    }
  }

  /// Check cache size and delete expired cache.
  /// If current size is greater than limit size,
  /// delete cache until current size is less than limit size.
  Future<void> checkCache() async {
    if (_isDisposed || _isChecking) {
      return;
    }
    _isChecking = true;
    try {
      var res = _db.select('''
        SELECT * FROM cache
        WHERE expires < ?
      ''', [DateTime.now().millisecondsSinceEpoch]);
      for (var row in res) {
        if (_isDisposed) return;
        var dir = row[1] as String;
        var name = row[2] as String;
        var file = File('$cachePath/$dir/$name');
        if (await file.exists()) {
          try {
            var size = await file.length();
            _currentSize = _currentSize! - size;
            await file.delete();
          } catch (_) {}
        }
      }
      if (res.isNotEmpty && !_isDisposed) {
        _db.execute('''
        DELETE FROM cache
        WHERE expires < ?
      ''', [DateTime.now().millisecondsSinceEpoch]);
      }

      while (!_isDisposed && _currentSize != null && _currentSize! > _limitSize) {
        var res = _db.select('''
          SELECT * FROM cache
          ORDER BY expires ASC
          limit 10
        ''');
        if (res.isEmpty) {
          // There are many files unmanaged by the cache manager.
          // Clear all cache.
          await Directory(cachePath).delete(recursive: true);
          Directory(cachePath).createSync(recursive: true);
          break;
        }
        for (var row in res) {
          if (_isDisposed) return;
          var key = row[0] as String;
          var dir = row[1] as String;
          var name = row[2] as String;
          var file = File('$cachePath/$dir/$name');
          if (await file.exists()) {
            try {
              var size = await file.length();
              await file.delete();
              _db.execute('''
                DELETE FROM cache
                WHERE key = ?
              ''', [key]);
              _currentSize = _currentSize! - size;
              if (_currentSize! <= _limitSize) {
                break;
              }
            } catch (_) {}
          } else {
            _db.execute('''
              DELETE FROM cache
              WHERE key = ?
            ''', [key]);
          }
        }
      }
    } catch (_) {
      // Ignore database closed or disposed errors
    } finally {
      _isChecking = false;
    }
  }

  Future<void> _deleteInternal(String key) async {
    var res = _db.select('''
      SELECT * FROM cache
      WHERE key = ?
    ''', [key]);
    if (res.isEmpty) {
      return;
    }
    var row = res.first;
    var dir = row[1] as String;
    var name = row[2] as String;
    var file = File('$cachePath/$dir/$name');
    var fileSize = 0;
    if (await file.exists()) {
      fileSize = await file.length();
      await file.delete();
    }
    _db.execute('''
      DELETE FROM cache
      WHERE key = ?
    ''', [key]);
    if (_currentSize != null) {
      _currentSize = _currentSize! - fileSize;
    }
  }

  /// Delete cache by key.
  Future<void> delete(String key) async {
    _keyDeletedTokens[key] = ++_writeTokenSeq;
    await _deleteInternal(key);
  }

  /// Securely delete multiple cache keys in batch with locking and SQLite transaction.
  Future<int> deleteKeysSafely(Iterable<String> keys) async {
    if (keys.isEmpty) return 0;
    markKeysDeleted(keys);
    lockKeys(keys);
    var totalFreed = 0;
    try {
      final validKeys = <String>[];
      for (final key in keys) {
        var res = _db.select('''
          SELECT dir, name FROM cache
          WHERE key = ?
        ''', [key]);
        if (res.isNotEmpty) {
          var dir = res.first[0] as String;
          var name = res.first[1] as String;
          var file = File('$cachePath/$dir/$name');
          if (await file.exists()) {
            totalFreed += await file.length();
            await file.delete();
          }
          validKeys.add(key);
        }
      }
      if (validKeys.isNotEmpty) {
        _db.execute('BEGIN TRANSACTION;');
        try {
          for (final k in validKeys) {
            _db.execute('DELETE FROM cache WHERE key = ?;', [k]);
          }
          _db.execute('COMMIT;');
        } catch (e) {
          _db.execute('ROLLBACK;');
          rethrow;
        }
      }
      if (_currentSize != null) {
        _currentSize = (_currentSize! - totalFreed).clamp(0, double.infinity).toInt();
      }
    } finally {
      unlockKeys(keys);
    }
    return totalFreed;
  }

  /// Delete all cache.
  Future<void> clear() async {
    _clearToken = ++_writeTokenSeq;
    _keyDeletedTokens.clear();
    await Directory(cachePath).delete(recursive: true);
    Directory(cachePath).createSync(recursive: true);
    _db.execute('''
      DELETE FROM cache
    ''');
    try {
      _db.execute('''
        DELETE FROM chapter_cache_meta
      ''');
    } catch (_) {}
    _currentSize = 0;
  }

  /// Records chapter cache metadata into `chapter_cache_meta`.
  ///
  /// Non-blocking, fail-safe. If [totalPages] is null or <= 0, preserves existing total_pages.
  /// If [chapterTitle] is blank, preserves existing title.
  void recordChapterMetadata({
    required String sourceKey,
    required String comicId,
    required String chapterEid,
    String? chapterTitle,
    String? comicTitle,
    int? totalPages,
  }) {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final cleanChapterTitle = chapterTitle?.trim().isEmpty == true ? null : chapterTitle?.trim();
      final cleanComicTitle = comicTitle?.trim().isEmpty == true ? null : comicTitle?.trim();
      final validPages = (totalPages != null && totalPages > 0) ? totalPages : null;

      _db.execute('''
        INSERT INTO chapter_cache_meta (
          source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(source_key, comic_id, chapter_eid) DO UPDATE SET
          chapter_title = CASE 
            WHEN excluded.chapter_title IS NOT NULL AND trim(excluded.chapter_title) != '' 
            THEN excluded.chapter_title 
            ELSE chapter_cache_meta.chapter_title 
          END,
          comic_title = CASE 
            WHEN excluded.comic_title IS NOT NULL AND trim(excluded.comic_title) != '' 
            THEN excluded.comic_title 
            ELSE chapter_cache_meta.comic_title 
          END,
          total_pages = CASE 
            WHEN excluded.total_pages IS NOT NULL AND excluded.total_pages > 0 
            THEN excluded.total_pages 
            ELSE chapter_cache_meta.total_pages 
          END,
          updated_at = excluded.updated_at;
      ''', [
        sourceKey,
        comicId,
        chapterEid,
        cleanChapterTitle,
        cleanComicTitle,
        validPages,
        now,
      ]);
    } catch (_) {
      // Fail-safe: never throw or leak asynchronous exceptions
    }
  }

  /// Retrieves chapter cache metadata for a given comic.
  Map<String, ({String? chapterTitle, String? comicTitle, int? totalPages})> getChapterMetadataForComic({
    required String sourceKey,
    required String comicId,
    Database? dbOverride,
  }) {
    try {
      final db = dbOverride ?? _db;
      final rows = db.select('''
        SELECT chapter_eid, chapter_title, comic_title, total_pages
        FROM chapter_cache_meta
        WHERE source_key = ? AND comic_id = ?;
      ''', [sourceKey, comicId]);

      final result = <String, ({String? chapterTitle, String? comicTitle, int? totalPages})>{};
      for (final r in rows) {
        final eid = r['chapter_eid'] as String;
        final ct = r['chapter_title'] as String?;
        final mt = r['comic_title'] as String?;
        final tp = r['total_pages'] as int?;
        result[eid] = (chapterTitle: ct, comicTitle: mt, totalPages: tp);
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Closes the database and resets the instance (useful for test teardown).
  void dispose() {
    _isDisposed = true;
    try {
      _db.dispose();
    } catch (_) {}
    instance = null;
  }
}
