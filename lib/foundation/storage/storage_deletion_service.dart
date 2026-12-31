import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import '../../network/images.dart';
import '../app.dart';
import '../cache_manager.dart';
import '../local.dart';
import 'storage_cache_classifier.dart';
import 'storage_manager.dart';
import 'storage_models.dart';
import 'storage_scanner.dart';

/// Centralized, safety-guaranteed deletion service for Venera-P Storage Manager.
///
/// Implements resource-specific deletion policies, business reference checks,
/// active task protection, reversible two-phase quarantine for background entities,
/// concurrent lock coordination for network caches, and accurate physical reclamation accounting.
class StorageDeletionService {
  /// Test override for data directory path.
  static String? customDataPath;

  /// Test override for cache directory path.
  static String? customCachePath;

  /// Test override for main SQLite database (appdata.db).
  static Database? customDb;

  /// Test override for cache SQLite database (cache.db).
  static Database? customCacheDb;

  static String get _dataPath => customDataPath ?? App.dataPath;
  static String get _cachePath => customCachePath ?? App.cachePath;
  static Database get _db => customDb ?? LocalManager().db;
  static Database get _cacheDb =>
      customCacheDb ?? sqlite3.open(p.join(_dataPath, 'cache.db'));

  static String get quarantineRoot => p.join(_dataPath, '.storage_trash');
  static String get manifestPath => p.join(quarantineRoot, 'manifest.json');

  // ===========================================================================
  // SECTION 1: Safety & Exclusions Inspection
  // ===========================================================================

  static String? get _safeDataPathOrNull {
    if (customDataPath != null) return customDataPath;
    try {
      return App.dataPath;
    } catch (_) {
      return null;
    }
  }

  static bool _isReadingTimelineMediaPath(String itemPath) {
    final dataPath = _safeDataPathOrNull;
    if (dataPath == null || dataPath.trim().isEmpty || itemPath.trim().isEmpty) {
      return false;
    }
    final normItem = StorageScanner.normalizePath(itemPath);
    final rtMediaRoot = StorageScanner.normalizePath(
      p.join(dataPath, 'reading_timeline_media'),
    );
    return StorageScanner.isSamePath(normItem, rtMediaRoot) ||
        StorageScanner.isPathWithin(rtMediaRoot, normItem);
  }

  static bool _isReadingTimelineDbPath(String itemPath) {
    final dataPath = _safeDataPathOrNull;
    if (dataPath == null || dataPath.trim().isEmpty || itemPath.trim().isEmpty) {
      return false;
    }
    final normItem = StorageScanner.normalizePath(itemPath);
    for (final suffix in StorageScanner.sqliteCompanionSuffixes) {
      final dbPath = StorageScanner.normalizePath(
        p.join(dataPath, 'reading_timeline.db$suffix'),
      );
      if (StorageScanner.isSamePath(normItem, dbPath)) {
        return true;
      }
    }
    return false;
  }

  /// Checks if a file item is a permanently protected or user-owned irreplaceable asset.
  ///
  /// Protected assets include:
  /// - All SQLite databases (*.db, *.db-wal, *.db-shm, *.db-journal)
  /// - Local downloaded comics and downloaded chapters
  /// - User capture original backgrounds (raw_*.jpg) and user-imported backgrounds
  /// - Reading Timeline media root (`reading_timeline_media/`) and database
  static bool isProtectedAsset(StorageFileItem item) {
    final lowerName = item.name.toLowerCase();

    // 1. Databases are strictly protected against physical deletion
    if (item.categoryId == 'databases' ||
        item.categoryId == 'reading_timeline.db' ||
        lowerName.endsWith('.db') ||
        lowerName.endsWith('.db-wal') ||
        lowerName.endsWith('.db-shm') ||
        lowerName.endsWith('.db-journal') ||
        _isReadingTimelineDbPath(item.path)) {
      return true;
    }

    // 2. Downloaded comics and chapters (core user assets)
    if (item.categoryId == 'local_comics' ||
        item.origin == StorageItemOrigin.download) {
      return true;
    }

    // 2b. Reading Timeline media attachments and staging workspace
    if (item.categoryId == 'reading_timeline_media' ||
        _isReadingTimelineMediaPath(item.path)) {
      return true;
    }

    // 3. User original backgrounds (capture or user import)
    if (item.categoryId == 'custom_backgrounds') {
      if (lowerName.startsWith('default_cover_bg_') ||
          lowerName.startsWith('cache_')) {
        return false;
      }
      return true;
    }

    // If an item explicitly specifies capture origin, it is also protected
    if (item.origin == StorageItemOrigin.capture) {
      return true;
    }

    return false;
  }

  /// Determines whether an item can be safely deleted, returning a reason if blocked.
  static (bool allowed, String? reason) canDelete(StorageFileItem item) {
    if (isProtectedAsset(item)) {
      final lowerName = item.name.toLowerCase();
      if (item.categoryId == 'databases' ||
          item.categoryId == 'reading_timeline.db' ||
          lowerName.endsWith('.db') ||
          lowerName.endsWith('.db-wal') ||
          lowerName.endsWith('.db-shm') ||
          lowerName.endsWith('.db-journal') ||
          _isReadingTimelineDbPath(item.path)) {
        return (false, '业务数据库文件严禁直接物理删除，仅允许导出或VACUUM');
      }
      if (item.categoryId == 'local_comics' ||
          item.origin == StorageItemOrigin.download) {
        return (false, '本地下载漫画属于核心资产，请在漫画下载列表中管理删除');
      }
      if (item.categoryId == 'reading_timeline_media' ||
          _isReadingTimelineMediaPath(item.path)) {
        return (false, '阅读时间线原图附件属于个人核心数据，受保护禁止直接清理');
      }
      return (false, '用户原始背景原图（截屏或导入）不可再生，禁止批量清理');
    }

    // Check active reading or active conversion if it's reading cache
    if (item.comicId != null && item.sourceKey != null) {
      if (ActiveTaskTracker.isComicReading(item.sourceKey!, item.comicId!)) {
        return (false, '该漫画当前正在阅读中，受活跃任务保护，禁止删除正文缓存');
      }
      if (StorageResourceLeaseManager.isConversionLeaseHeld(item.sourceKey!, item.comicId!)) {
        return (false, '该漫画当前正在执行缓存转本地转换，受独占租约保护，禁止删除正文缓存');
      }
    }

    return (true, null);
  }

  // ===========================================================================
  // SECTION 2: Network Cache Deletion (History Covers & Online Reading)
  // ===========================================================================

  /// Parses (sourceKey, comicId) attribution from a cache key.
  /// Recognizes $imageKey@$sourceKey@$cid@$eid and $url@$sourceKey@$cid.
  static (String sourceKey, String comicId)? parseComicAttributionFromCacheKey(String key) {
    return StorageCacheClassifier.parseComicAttribution(key);
  }

  /// Deletes specific network cache keys safely with concurrency lock and DB transaction.
  static Future<StorageDeletionResult> deleteNetworkCacheKeys({
    required Iterable<String> cacheKeys,
    Database? dbOverride,
    String? cacheDirOverride,
  }) =>
      _deleteNetworkCacheKeysInternal(
        cacheKeys: cacheKeys,
        dbOverride: dbOverride,
        cacheDirOverride: cacheDirOverride,
        skipLeaseAcquisition: false,
      );

  static Future<StorageDeletionResult> _deleteNetworkCacheKeysInternal({
    required Iterable<String> cacheKeys,
    Database? dbOverride,
    String? cacheDirOverride,
    bool skipLeaseAcquisition = false,
  }) async {
    final keys = cacheKeys.toSet();
    if (keys.isEmpty) {
      return const StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [],
        success: true,
      );
    }

    final comicAttributions = <(String, String)>{};
    for (final key in keys) {
      final attr = parseComicAttributionFromCacheKey(key);
      if (attr == null) {
        return StorageDeletionResult(
          requestedFiles: keys.length,
          requestedBytes: 0,
          deletedFiles: 0,
          deletedBytes: 0,
          failures: [
            StorageDeletionFailure(
              path: key,
              reason: '存在无法解析漫画归属的缓存 Key，为保障并发安全已整体拒绝删除',
              categoryId: 'cache',
            ),
          ],
          success: false,
          message: '存在无法解析漫画归属的缓存 Key，为保障并发安全已整体拒绝删除',
        );
      }
      comicAttributions.add(attr);
    }

    if (!skipLeaseAcquisition) {
      final acquiredAll = StorageResourceLeaseManager.tryAcquireAllComicDeleteLeases(comicAttributions);
      if (!acquiredAll) {
        return StorageDeletionResult(
          requestedFiles: keys.length,
          requestedBytes: 0,
          deletedFiles: 0,
          deletedBytes: 0,
          failures: [
            const StorageDeletionFailure(
              path: 'batch',
              reason: '部分待删除缓存所在的漫画正在执行转换或全局清理，无法获取删除租约，已整体拒绝删除',
              categoryId: 'cache',
            ),
          ],
          success: false,
          message: '部分待删除缓存所在的漫画正在执行转换或全局清理，已整体拒绝删除',
        );
      }
    }

    final cacheDir = cacheDirOverride ?? p.join(_cachePath, 'cache');
    final db = dbOverride ?? _cacheDb;

    // 1. Mark keys deleted and lock them to prevent concurrent requests from re-writing or reloading
    CacheManager().markKeysDeleted(keys);
    CacheManager().lockKeys(keys);

    int requestedFiles = keys.length;
    int requestedBytes = 0;
    int deletedFiles = 0;
    int deletedBytes = 0;
    final failures = <StorageDeletionFailure>[];
    final validKeysToDeleteFromDb = <String>[];

    try {
      for (final key in keys) {
        // Pre-check: In-flight download task protection
        if (ImageDownloader.isLoading(key)) {
          failures.add(
            StorageDeletionFailure(
              path: key,
              reason: '切片正在下载或写入中，已跳过以防止竞争',
              categoryId: 'cache',
            ),
          );
          continue;
        }

        final rows = db.select(
          'SELECT dir, name FROM cache WHERE key = ? LIMIT 1;',
          [key],
        );

        if (rows.isEmpty) {
          // Key doesn't exist in DB, check if orphan physical file exists under cacheDir
          failures.add(
            StorageDeletionFailure(
              path: key,
              reason: '缓存数据库无对应记录',
              categoryId: 'cache',
            ),
          );
          continue;
        }

        final dir = rows.first['dir'] as String;
        final name = rows.first['name'] as String;
        final file = File(p.join(cacheDir, dir, name));

        if (file.existsSync()) {
          final len = file.lengthSync();
          requestedBytes += len;

          try {
            file.deleteSync();
            if (!file.existsSync()) {
              deletedBytes += len;
              deletedFiles++;
              validKeysToDeleteFromDb.add(key);

              // Evict target from memory image cache (avoid global clearLiveImages)
              try {
                PaintingBinding.instance.imageCache.evict(FileImage(file));
              } catch (_) {}
            } else {
              failures.add(
                StorageDeletionFailure(
                  path: file.path,
                  reason: '物理文件删除失败，文件仍存在',
                  categoryId: 'cache',
                ),
              );
            }
          } catch (e) {
            failures.add(
              StorageDeletionFailure(
                path: file.path,
                reason: '物理文件删除异常: $e',
                categoryId: 'cache',
              ),
            );
          }
        } else {
          // Physical file already gone, mark key for DB index cleanup
          validKeysToDeleteFromDb.add(key);
        }
      }

      // 2. Atomic SQLite transaction to clean DB index
      if (validKeysToDeleteFromDb.isNotEmpty) {
        db.execute('BEGIN TRANSACTION;');
        try {
          for (final k in validKeysToDeleteFromDb) {
            db.execute('DELETE FROM cache WHERE key = ?;', [k]);
          }
          db.execute('COMMIT;');
        } catch (e) {
          db.execute('ROLLBACK;');
          failures.add(
            StorageDeletionFailure(
              path: 'cache.db',
              reason: 'SQLite 事务提交失败: $e',
              categoryId: 'cache',
            ),
          );
        }
      }
    } finally {
      // 3. Always release locks and lease when finished
      CacheManager().unlockKeys(keys);
      if (!skipLeaseAcquisition) {
        StorageResourceLeaseManager.releaseAllComicDeleteLeases(comicAttributions);
      }
    }

    return StorageDeletionResult(
      requestedFiles: requestedFiles,
      requestedBytes: requestedBytes,
      deletedFiles: deletedFiles,
      deletedBytes: deletedBytes,
      failures: failures,
      success: failures.isEmpty,
    );
  }

  /// Deletes online reading cache slices exclusively belonging to a specific comic.
  ///
  /// Strictly checks active reading state (`sourceKey + comicId`).
  /// Does NOT block unrelated comics' deletion.
  static Future<StorageDeletionResult> deleteComicReadingCache({
    required String sourceKey,
    required String comicId,
    Database? dbOverride,
    String? cacheDirOverride,
  }) async {
    // 1. Active reading guard
    if (ActiveTaskTracker.isComicReading(sourceKey, comicId)) {
      return StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [
          StorageDeletionFailure(
            path: '$sourceKey:$comicId',
            reason: '该漫画当前正在阅读中，受活跃任务保护，禁止删除正文缓存',
            categoryId: 'cache',
          )
        ],
        success: false,
        message: '漫画正在阅读中，已拦截删除请求',
      );
    }

    // 2. Atomic comic delete lease
    if (!StorageResourceLeaseManager.tryAcquireComicDeleteLease(sourceKey, comicId)) {
      return StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [
          StorageDeletionFailure(
            path: '$sourceKey:$comicId',
            reason: '该漫画当前正在执行缓存转本地转换或全局清理，受独占租约保护，已拒绝删除',
            categoryId: 'cache',
          )
        ],
        success: false,
        message: '漫画当前正在转换或清理中，无法获取删除租约',
      );
    }

    try {
      final db = dbOverride ?? _cacheDb;

      // 3. Query cache.db for keys matching this comic using exact escaped LIKE pattern
      final escapedSource = StorageCacheClassifier.escapeSqlLike(sourceKey);
      final escapedId = StorageCacheClassifier.escapeSqlLike(comicId);
      final pattern = '%@$escapedSource@$escapedId@%';

      ResultSet rows;
      var hasTypeCol = true;
      try {
        rows = db.select(
          "SELECT key, type FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      } catch (_) {
        hasTypeCol = false;
        rows = db.select(
          "SELECT key FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      }

      // Secondary Dart precision check using StorageCacheClassifier
      final targetKeys = <String>[];
      for (final r in rows) {
        final key = r['key'] as String;
        final type = hasTypeCol ? (r['type'] as String?) : null;
        final parsed = StorageCacheClassifier.classifySingleComic(
          key: key,
          type: type,
          targetSourceKey: sourceKey,
          targetComicId: comicId,
        );
        if (parsed.category == StorageCacheCategory.readingSlice) {
          targetKeys.add(key);
        }
      }

      if (targetKeys.isEmpty) {
        return const StorageDeletionResult(
          requestedFiles: 0,
          requestedBytes: 0,
          deletedFiles: 0,
          deletedBytes: 0,
          failures: [],
          success: true,
          message: '未发现该漫画的在线正文缓存',
        );
      }

      return await _deleteNetworkCacheKeysInternal(
        cacheKeys: targetKeys,
        dbOverride: db,
        cacheDirOverride: cacheDirOverride,
        skipLeaseAcquisition: true,
      );
    } finally {
      StorageResourceLeaseManager.releaseComicDeleteLease(sourceKey, comicId);
    }
  }

  /// Deletes online reading cache slices belonging to a specific chapter of a comic.
  ///
  /// Strictly checks active reading state (`sourceKey + comicId`).
  /// When [isSingleEpisode] is true, cleans both '@0' and '@' (empty eid).
  /// When [isSingleEpisode] is false, cleans only the specific [chapterEid] (even if '0').
  static Future<StorageDeletionResult> deleteComicReadingCacheChapter({
    required String sourceKey,
    required String comicId,
    required String chapterEid,
    bool isSingleEpisode = false,
    Database? dbOverride,
    String? cacheDirOverride,
  }) async {
    // 1. Active reading guard
    if (ActiveTaskTracker.isComicReading(sourceKey, comicId)) {
      return StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [
          StorageDeletionFailure(
            path: '$sourceKey:$comicId:$chapterEid',
            reason: '该漫画当前正在阅读中，受活跃任务保护，禁止删除正文缓存',
            categoryId: 'cache',
          )
        ],
        success: false,
        message: '漫画正在阅读中，已拦截删除请求',
      );
    }

    // 2. Atomic comic delete lease
    if (!StorageResourceLeaseManager.tryAcquireComicDeleteLease(sourceKey, comicId)) {
      return StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [
          StorageDeletionFailure(
            path: '$sourceKey:$comicId:$chapterEid',
            reason: '该漫画当前正在执行缓存转本地转换或全局清理，受独占租约保护，已拒绝删除',
            categoryId: 'cache',
          )
        ],
        success: false,
        message: '漫画当前正在转换或清理中，无法获取删除租约',
      );
    }

    try {
      final db = dbOverride ?? _cacheDb;

      final escapedSource = StorageCacheClassifier.escapeSqlLike(sourceKey);
      final escapedId = StorageCacheClassifier.escapeSqlLike(comicId);
      final pattern = '%@$escapedSource@$escapedId@%';

      ResultSet rows;
      var hasTypeCol = true;
      try {
        rows = db.select(
          "SELECT key, type FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      } catch (_) {
        hasTypeCol = false;
        rows = db.select(
          "SELECT key FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      }

      final targetKeys = <String>[];
      for (final r in rows) {
        final key = r['key'] as String;
        final type = hasTypeCol ? (r['type'] as String?) : null;
        final parsed = StorageCacheClassifier.classifySingleComic(
          key: key,
          type: type,
          targetSourceKey: sourceKey,
          targetComicId: comicId,
        );
        if (parsed.category == StorageCacheCategory.readingSlice) {
          if (isSingleEpisode) {
            if (parsed.isSingleEpisodeBranch) {
              targetKeys.add(key);
            }
          } else {
            if (parsed.chapterEid == chapterEid) {
              targetKeys.add(key);
            }
          }
        }
      }

      if (targetKeys.isEmpty) {
        return const StorageDeletionResult(
          requestedFiles: 0,
          requestedBytes: 0,
          deletedFiles: 0,
          deletedBytes: 0,
          failures: [],
          success: true,
          message: '未发现该章节的在线正文缓存',
        );
      }

      return await _deleteNetworkCacheKeysInternal(
        cacheKeys: targetKeys,
        dbOverride: db,
        cacheDirOverride: cacheDirOverride,
        skipLeaseAcquisition: true,
      );
    } finally {
      StorageResourceLeaseManager.releaseComicDeleteLease(sourceKey, comicId);
    }
  }

  /// Deletes renewable cover and thumbnail cache items specifically belonging to [sourceKey] and [comicId].
  ///
  /// Strictly checks lease protection. Does NOT touch local download covers, backgrounds, or favorites.
  static Future<StorageDeletionResult> deleteComicCoverCache({
    required String sourceKey,
    required String comicId,
    Database? dbOverride,
    String? cacheDirOverride,
  }) async {
    if (!StorageResourceLeaseManager.tryAcquireComicDeleteLease(sourceKey, comicId)) {
      return StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [
          StorageDeletionFailure(
            path: '$sourceKey:$comicId',
            reason: '该漫画当前正在执行缓存转本地转换或全局清理，受独占租约保护，已拒绝删除封面缓存',
            categoryId: 'cache',
          )
        ],
        success: false,
        message: '漫画当前正在转换或清理中，无法获取删除租约',
      );
    }

    try {
      final db = dbOverride ?? _cacheDb;

      final escapedSource = StorageCacheClassifier.escapeSqlLike(sourceKey);
      final escapedId = StorageCacheClassifier.escapeSqlLike(comicId);
      final pattern = '%@$escapedSource@$escapedId%';

      ResultSet rows;
      var hasTypeCol = true;
      try {
        rows = db.select(
          "SELECT key, type FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      } catch (_) {
        hasTypeCol = false;
        rows = db.select(
          "SELECT key FROM cache WHERE key LIKE ? ESCAPE '/';",
          [pattern],
        );
      }

      final targetKeys = <String>[];
      for (final r in rows) {
        final key = r['key'] as String;
        final type = hasTypeCol ? (r['type'] as String?) : null;
        final parsed = StorageCacheClassifier.classifySingleComic(
          key: key,
          type: type,
          targetSourceKey: sourceKey,
          targetComicId: comicId,
        );
        if (parsed.category == StorageCacheCategory.coverThumbnail) {
          targetKeys.add(key);
        }
      }

      if (targetKeys.isEmpty) {
        return const StorageDeletionResult(
          requestedFiles: 0,
          requestedBytes: 0,
          deletedFiles: 0,
          deletedBytes: 0,
          failures: [],
          success: true,
          message: '未发现该漫画的可再生封面缓存',
        );
      }

      return await _deleteNetworkCacheKeysInternal(
        cacheKeys: targetKeys,
        dbOverride: db,
        cacheDirOverride: cacheDirOverride,
        skipLeaseAcquisition: true,
      );
    } finally {
      StorageResourceLeaseManager.releaseComicDeleteLease(sourceKey, comicId);
    }
  }

  /// Batch deletes renewable cover/preview caches that have confirmed comic attribution,
  /// strictly excluding comics that have substantial content.
  static Future<StorageDeletionResult> deletePureCoverAndPreviewCaches({
    required Iterable<String> candidateCoverKeys,
    Database? dbOverride,
    String? cacheDirOverride,
  }) async {
    final validCoverKeys = <String>[];
    for (final key in candidateCoverKeys) {
      final attr = parseComicAttributionFromCacheKey(key);
      if (attr != null) {
        final parsed = StorageCacheClassifier.classifyGlobal(key: key);
        if (parsed.category == StorageCacheCategory.coverThumbnail) {
          validCoverKeys.add(key);
        }
      }
    }

    if (validCoverKeys.isEmpty) {
      return const StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [],
        success: true,
        message: '没有符合条件的纯封面预览缓存',
      );
    }

    final result = await _deleteNetworkCacheKeysInternal(
      cacheKeys: validCoverKeys,
      dbOverride: dbOverride,
      cacheDirOverride: cacheDirOverride,
      skipLeaseAcquisition: false,
    );
    if (result.deletedFiles > 0) {
      try {
        StorageManager().invalidateUnifiedComicEntities();
      } catch (_) {}
    }
    return result;
  }

  // ===========================================================================
  // SECTION 3: Legacy favorite_cover Deletion
  // ===========================================================================

  /// Cleans obsolete legacy `favorite_cover/` files.
  ///
  /// Confirmed to have zero UI readers. Does NOT modify or corrupt `local_favorite.db`.
  static Future<StorageDeletionResult> cleanLegacyFavoriteCovers({
    String? dataDirOverride,
  }) async {
    final dataDir = dataDirOverride ?? _dataPath;
    final dir = Directory(p.join(dataDir, 'favorite_cover'));

    if (!dir.existsSync()) {
      return const StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [],
        success: true,
      );
    }

    int requestedFiles = 0;
    int requestedBytes = 0;
    int deletedFiles = 0;
    int deletedBytes = 0;
    final failures = <StorageDeletionFailure>[];

    try {
      final entities = dir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is File) {
          requestedFiles++;
          final len = entity.lengthSync();
          requestedBytes += len;

          try {
            entity.deleteSync();
            if (!entity.existsSync()) {
              deletedFiles++;
              deletedBytes += len;
              try {
                PaintingBinding.instance.imageCache.evict(FileImage(entity));
              } catch (_) {}
            } else {
              failures.add(
                StorageDeletionFailure(
                  path: entity.path,
                  reason: '遗留封面删除失败，文件依然存在',
                  categoryId: 'favorite_covers',
                ),
              );
            }
          } catch (e) {
            failures.add(
              StorageDeletionFailure(
                path: entity.path,
                reason: '遗留封面删除异常: $e',
                categoryId: 'favorite_covers',
              ),
            );
          }
        }
      }

      // Try removing empty directory
      try {
        if (dir.listSync().isEmpty) {
          dir.deleteSync();
        }
      } catch (_) {}
    } catch (e) {
      failures.add(
        StorageDeletionFailure(
          path: dir.path,
          reason: '遍历遗留收藏封面目录失败: $e',
          categoryId: 'favorite_covers',
        ),
      );
    }

    return StorageDeletionResult(
      requestedFiles: requestedFiles,
      requestedBytes: requestedBytes,
      deletedFiles: deletedFiles,
      deletedBytes: deletedBytes,
      failures: failures,
      success: failures.isEmpty,
    );
  }

  // ===========================================================================
  // SECTION 4: Background Crop Cache Deletion (cache_*.jpg)
  // ===========================================================================

  /// Deletes background crop slices (cache_*.jpg) while strictly retaining original backgrounds.
  ///
  /// Updates `cache_file_name = NULL` in `comic_backgrounds` table.
  /// Never deletes `raw_*` or original background files.
  static Future<StorageDeletionResult> deleteBackgroundCropSlices({
    required List<StorageFileItem> items,
    Database? dbOverride,
    String? dataDirOverride,
  }) async {
    final db = dbOverride ?? _db;
    int requestedFiles = items.length;
    int requestedBytes = 0;
    int deletedFiles = 0;
    int deletedBytes = 0;
    final failures = <StorageDeletionFailure>[];
    final validCacheNames = <String>[];

    for (final item in items) {
      final lowerName = item.name.toLowerCase();

      // Guard: strictly only allow crop slices
      if (!lowerName.startsWith('cache_')) {
        failures.add(
          StorageDeletionFailure(
            path: item.path,
            reason: '仅允许删除背景裁剪切片(cache_*)，原始背景不可在此清理',
            categoryId: 'custom_backgrounds',
          ),
        );
        continue;
      }

      final file = File(item.path);
      if (file.existsSync()) {
        final len = file.lengthSync();
        requestedBytes += len;

        try {
          file.deleteSync();
          if (!file.existsSync()) {
            deletedFiles++;
            deletedBytes += len;
            validCacheNames.add(item.name);
            try {
              PaintingBinding.instance.imageCache.evict(FileImage(file));
            } catch (_) {}
          } else {
            failures.add(
              StorageDeletionFailure(
                path: item.path,
                reason: '切片文件删除失败，文件依然存在',
                categoryId: 'custom_backgrounds',
              ),
            );
          }
        } catch (e) {
          failures.add(
            StorageDeletionFailure(
              path: item.path,
              reason: '切片文件删除异常: $e',
              categoryId: 'custom_backgrounds',
            ),
          );
        }
      } else {
        // File doesn't exist, update DB pointer to NULL anyway
        validCacheNames.add(item.name);
      }
    }

    if (validCacheNames.isNotEmpty) {
      db.execute('BEGIN TRANSACTION;');
      try {
        for (final name in validCacheNames) {
          db.execute(
            'UPDATE comic_backgrounds SET cache_file_name = NULL WHERE cache_file_name = ?;',
            [name],
          );
        }
        db.execute('COMMIT;');
      } catch (e) {
        db.execute('ROLLBACK;');
        failures.add(
          StorageDeletionFailure(
            path: 'comic_backgrounds',
            reason: '更新背景切片数据库指针失败: $e',
            categoryId: 'custom_backgrounds',
          ),
        );
      }
    }

    return StorageDeletionResult(
      requestedFiles: requestedFiles,
      requestedBytes: requestedBytes,
      deletedFiles: deletedFiles,
      deletedBytes: deletedBytes,
      failures: failures,
      success: failures.isEmpty,
    );
  }

  // ===========================================================================
  // SECTION 5: Auto-Generated Default Backgrounds (Two-Phase Quarantine)
  // ===========================================================================

  /// Deletes auto-generated default cover backgrounds (`default_cover_bg_*`) using
  /// reversible two-phase quarantine on the same filesystem.
  ///
  /// Flow:
  /// 1. Rename files into `.storage_trash/<taskId>/` and write manifest status: `prepared`.
  ///    If move fails, roll back already moved files and abort without touching DB.
  /// 2. Run SQLite transaction: `DELETE FROM comic_backgrounds WHERE file_name = ?`.
  ///    If DB fails: rollback transaction and restore files from quarantine back to original location!
  ///    If DB succeeds: update manifest status: `committed`.
  /// 3. Purge quarantine directory. If purge fails, leave task `committed` for subsequent recovery.
  static Future<StorageDeletionResult> deleteAutoGeneratedBackgrounds({
    required List<StorageFileItem> items,
    Database? dbOverride,
    String? dataDirOverride,
  }) async {
    final db = dbOverride ?? _db;
    final dataDir = dataDirOverride ?? _dataPath;
    final trashRoot = p.join(dataDir, '.storage_trash');

    int requestedFiles = items.length;
    int requestedBytes = 0;
    int deletedFiles = 0;
    int deletedBytes = 0;
    final failures = <StorageDeletionFailure>[];

    final validItems = <StorageFileItem>[];
    for (final item in items) {
      if (!item.name.startsWith('default_cover_bg_')) {
        failures.add(
          StorageDeletionFailure(
            path: item.path,
            reason: '非自动生成背景，用户原始背景禁止进入批量删除',
            categoryId: 'custom_backgrounds',
          ),
        );
      } else {
        validItems.add(item);
      }
    }

    if (validItems.isEmpty) {
      return StorageDeletionResult(
        requestedFiles: requestedFiles,
        requestedBytes: requestedBytes,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: failures,
        success: failures.isEmpty,
      );
    }

    final taskId = 'bg_del_${DateTime.now().millisecondsSinceEpoch}_${math.Random().nextInt(999999)}';
    final taskDir = Directory(p.join(trashRoot, taskId));
    taskDir.createSync(recursive: true);

    final plannedEntries = <Map<String, dynamic>>[];
    for (final item in validItems) {
      final file = File(item.path);
      if (!file.existsSync()) {
        failures.add(
          StorageDeletionFailure(
            path: item.path,
            reason: '物理文件不存在',
            categoryId: 'custom_backgrounds',
          ),
        );
        continue;
      }
      final len = file.lengthSync();
      requestedBytes += len;
      plannedEntries.add({
        'originalPath': item.path,
        'quarantinePath': p.join(taskDir.path, item.name),
        'name': item.name,
        'bytes': len,
      });
    }

    if (plannedEntries.isEmpty) {
      try {
        taskDir.deleteSync(recursive: true);
      } catch (_) {}
      return StorageDeletionResult(
        requestedFiles: requestedFiles,
        requestedBytes: requestedBytes,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: failures,
        success: failures.isEmpty,
      );
    }

    // Persist manifest with status: staging BEFORE moving any files
    final manifest = _readManifest(trashRoot);
    manifest['tasks'][taskId] = {
      'taskId': taskId,
      'status': 'staging',
      'createdAt': DateTime.now().millisecondsSinceEpoch,
      'files': plannedEntries,
    };
    _writeManifest(trashRoot, manifest);

    final stagedEntries = <Map<String, dynamic>>[];
    bool prepareSuccess = true;

    // --- Phase 1: Reversible rename into quarantine ---
    for (final entry in plannedEntries) {
      final file = File(entry['originalPath'] as String);
      final targetPath = entry['quarantinePath'] as String;
      try {
        file.renameSync(targetPath);
        stagedEntries.add(entry);
      } catch (e) {
        prepareSuccess = false;
        failures.add(
          StorageDeletionFailure(
            path: entry['originalPath'] as String,
            reason: '文件移入隔离区失败: $e',
            categoryId: 'custom_backgrounds',
          ),
        );
        break;
      }
    }

    if (!prepareSuccess) {
      // Rollback Phase 1
      for (final entry in stagedEntries) {
        try {
          final qf = File(entry['quarantinePath'] as String);
          if (qf.existsSync()) {
            qf.renameSync(entry['originalPath'] as String);
          }
        } catch (_) {}
      }
      try {
        taskDir.deleteSync(recursive: true);
      } catch (_) {}
      manifest['tasks'].remove(taskId);
      _writeManifest(trashRoot, manifest);

      return StorageDeletionResult(
        requestedFiles: requestedFiles,
        requestedBytes: requestedBytes,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: failures,
        success: false,
        message: '隔离阶段移动失败，已自动回滚全部文件',
      );
    }

    // Persist manifest with status: prepared after renames succeed
    manifest['tasks'][taskId]['status'] = 'prepared';
    manifest['tasks'][taskId]['files'] = stagedEntries;
    _writeManifest(trashRoot, manifest);

    // --- Phase 2: Database transaction ---
    bool dbSuccess = true;
    db.execute('BEGIN TRANSACTION;');
    try {
      for (final entry in stagedEntries) {
        db.execute(
          'DELETE FROM comic_backgrounds WHERE file_name = ?;',
          [entry['name'] as String],
        );
      }
      db.execute('COMMIT;');
    } catch (e) {
      db.execute('ROLLBACK;');
      dbSuccess = false;
      failures.add(
        StorageDeletionFailure(
          path: 'comic_backgrounds',
          reason: '数据库删除事务失败: $e',
          categoryId: 'custom_backgrounds',
        ),
      );
    }

    if (!dbSuccess) {
      // Rollback files from quarantine back to original locations
      for (final entry in stagedEntries) {
        try {
          final qf = File(entry['quarantinePath'] as String);
          if (qf.existsSync()) {
            qf.renameSync(entry['originalPath'] as String);
          }
        } catch (_) {}
      }
      try {
        taskDir.deleteSync(recursive: true);
      } catch (_) {}
      manifest['tasks'].remove(taskId);
      _writeManifest(trashRoot, manifest);

      return StorageDeletionResult(
        requestedFiles: requestedFiles,
        requestedBytes: requestedBytes,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: failures,
        success: false,
        message: '数据库操作失败，已自动回滚原文件',
      );
    }

    // Phase 2 committed: update manifest
    manifest['tasks'][taskId]['status'] = 'committed';
    _writeManifest(trashRoot, manifest);

    // --- Phase 3: Final physical purge ---
    bool purgeSuccess = true;
    for (final entry in stagedEntries) {
      final qf = File(entry['quarantinePath'] as String);
      final bytes = entry['bytes'] as int;
      try {
        if (qf.existsSync()) {
          qf.deleteSync();
        }
        deletedFiles++;
        deletedBytes += bytes;
        try {
          PaintingBinding.instance.imageCache.evict(FileImage(File(entry['originalPath'] as String)));
        } catch (_) {}
      } catch (e) {
        purgeSuccess = false;
        failures.add(
          StorageDeletionFailure(
            path: entry['originalPath'] as String,
            reason: '物理销毁失败: $e',
            categoryId: 'custom_backgrounds',
          ),
        );
      }
    }

    if (purgeSuccess) {
      try {
        taskDir.deleteSync(recursive: true);
      } catch (_) {}
      manifest['tasks'].remove(taskId);
      _writeManifest(trashRoot, manifest);
    }

    final pendingCount = (manifest['tasks'] as Map).length;

    return StorageDeletionResult(
      requestedFiles: requestedFiles,
      requestedBytes: requestedBytes,
      deletedFiles: deletedFiles,
      deletedBytes: deletedBytes,
      failures: failures,
      pendingQuarantineTasks: pendingCount,
      success: failures.isEmpty,
    );
  }

  // ===========================================================================
  // SECTION 6: Quarantine Manifest & Recovery
  // ===========================================================================

  static Map<String, dynamic> _readManifest(String trashRoot) {
    final file = File(p.join(trashRoot, 'manifest.json'));
    if (!file.existsSync()) {
      return {'version': 1, 'tasks': <String, dynamic>{}};
    }
    try {
      final content = file.readAsStringSync();
      final decoded = jsonDecode(content);
      if (decoded is Map<String, dynamic> && decoded.containsKey('tasks')) {
        return decoded;
      }
    } catch (_) {}
    return {'version': 1, 'tasks': <String, dynamic>{}};
  }

  static void _writeManifest(String trashRoot, Map<String, dynamic> manifest) {
    final file = File(p.join(trashRoot, 'manifest.json'));
    final tmpFile = File(p.join(trashRoot, 'manifest.json.tmp'));
    try {
      tmpFile.parent.createSync(recursive: true);
      tmpFile.writeAsStringSync(jsonEncode(manifest));
      tmpFile.renameSync(file.path);
    } catch (_) {
      try {
        file.writeAsStringSync(jsonEncode(manifest));
      } catch (_) {}
    }
  }

  /// Recovers quarantine tasks after abnormal app termination or crash.
  ///
  /// - `staging` / `prepared`: Process crashed during file move or before DB commit ->
  ///   Restores all moved files back to original paths.
  /// - `committed`: DB transaction was committed -> Continues physical purge of quarantine files.
  /// - Unknown/corrupt manifest: strictly preserves files without deletion.
  ///
  /// NEVER unconditionally deletes all quarantine files on startup.
  static Future<int> recoverQuarantineTasks({
    String? dataDirOverride,
    Database? dbOverride,
  }) async {
    final dataDir = dataDirOverride ?? _dataPath;
    final trashRoot = p.join(dataDir, '.storage_trash');
    final manifestFile = File(p.join(trashRoot, 'manifest.json'));

    if (!manifestFile.existsSync()) return 0;

    Map<String, dynamic> manifest;
    try {
      final content = manifestFile.readAsStringSync();
      final decoded = jsonDecode(content);
      if (decoded is! Map<String, dynamic> ||
          !decoded.containsKey('tasks') ||
          decoded['tasks'] is! Map) {
        // Unknown or corrupt manifest format: preserve .storage_trash without deleting files
        return 0;
      }
      manifest = decoded;
    } catch (_) {
      // JSON syntax corruption: preserve .storage_trash without deleting files
      return 0;
    }

    final tasks = Map<String, dynamic>.from(manifest['tasks'] as Map);
    if (tasks.isEmpty) return 0;

    int recoveredCount = 0;
    final tasksToRemove = <String>[];

    for (final e in tasks.entries) {
      final taskId = e.key;
      final task = e.value as Map<String, dynamic>;
      final status = task['status'] as String?;
      final files = (task['files'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      final taskDir = Directory(p.join(trashRoot, taskId));

      if (status == 'staging' || status == 'prepared') {
        // DB transaction was NOT committed -> Restore all files to prevent data loss & dead paths
        for (final entry in files) {
          final originalPath = entry['originalPath'] as String?;
          final quarantinePath = entry['quarantinePath'] as String?;
          if (originalPath != null && quarantinePath != null) {
            final qf = File(quarantinePath);
            if (qf.existsSync()) {
              try {
                final origFile = File(originalPath);
                origFile.parent.createSync(recursive: true);
                qf.renameSync(origFile.path);
              } catch (_) {}
            }
          }
        }
        try {
          if (taskDir.existsSync()) {
            taskDir.deleteSync(recursive: true);
          }
        } catch (_) {}
        tasksToRemove.add(taskId);
        recoveredCount++;
      } else if (status == 'committed') {
        // DB transaction was committed -> Continue physical purge
        for (final entry in files) {
          final quarantinePath = entry['quarantinePath'] as String?;
          if (quarantinePath != null) {
            final qf = File(quarantinePath);
            if (qf.existsSync()) {
              try {
                qf.deleteSync();
              } catch (_) {}
            }
          }
        }
        try {
          if (taskDir.existsSync()) {
            taskDir.deleteSync(recursive: true);
          }
        } catch (_) {}
        tasksToRemove.add(taskId);
        recoveredCount++;
      } else {
        // Unknown task status: strictly preserve directory and manifest
        continue;
      }
    }

    if (tasksToRemove.isNotEmpty) {
      for (final id in tasksToRemove) {
        (manifest['tasks'] as Map).remove(id);
      }
      _writeManifest(trashRoot, manifest);
    }

    return recoveredCount;
  }

  // ===========================================================================
  // SECTION 7: Unified Multi-Resource Deletion Dispatcher
  // ===========================================================================

  /// Deletes a heterogeneous list of `StorageFileItem`s according to their specific policies.
  ///
  /// Intercepts protected items (databases, download comics, raw backgrounds).
  /// Automatically refreshes StorageManager snapshot upon completion.
  static Future<StorageDeletionResult> deleteItems({
    required List<StorageFileItem> items,
    bool autoRefreshStorage = true,
  }) async {
    if (items.isEmpty) {
      return const StorageDeletionResult(
        requestedFiles: 0,
        requestedBytes: 0,
        deletedFiles: 0,
        deletedBytes: 0,
        failures: [],
        success: true,
      );
    }

    final taskId = 'del_${DateTime.now().millisecondsSinceEpoch}';
    ActiveTaskTracker.startStorageDeleting(taskId);

    int totalRequestedFiles = items.length;
    int totalRequestedBytes = 0;
    int totalDeletedFiles = 0;
    int totalDeletedBytes = 0;
    final allFailures = <StorageDeletionFailure>[];

    // Partition items by strategy
    final cacheItems = <StorageFileItem>[];
    final legacyCoverItems = <StorageFileItem>[];
    final bgCropItems = <StorageFileItem>[];
    final bgAutoItems = <StorageFileItem>[];
    final tempTransferItems = <StorageFileItem>[];

    for (final item in items) {
      totalRequestedBytes += item.bytes;

      // 1. Check protected asset rules
      if (isProtectedAsset(item)) {
        allFailures.add(
          StorageDeletionFailure(
            path: item.path,
            reason: '受保护资产禁止删除 (用户原始背景/本地下载漫画/数据库文件)',
            categoryId: item.categoryId,
          ),
        );
        continue;
      }

      // 2. Classify by resource type
      if (item.categoryId == 'cache') {
        cacheItems.add(item);
      } else if (item.categoryId == 'favorite_covers' ||
          item.path.contains('/favorite_cover/')) {
        legacyCoverItems.add(item);
      } else if (item.categoryId == 'custom_backgrounds') {
        if (item.name.startsWith('cache_')) {
          bgCropItems.add(item);
        } else if (item.name.startsWith('default_cover_bg_')) {
          bgAutoItems.add(item);
        } else {
          allFailures.add(
            StorageDeletionFailure(
              path: item.path,
              reason: '用户自定义背景原图不可删除',
              categoryId: item.categoryId,
            ),
          );
        }
      } else if (item.categoryId == 'temp_transfer' ||
          item.categoryId == 'storage_export' ||
          item.categoryId == 'tab_overview_snapshot' ||
          item.categoryId == 'tab_list_cache') {
        tempTransferItems.add(item);
      } else {
        // Unknown or loose file
        final file = File(item.path);
        if (file.existsSync()) {
          try {
            final len = file.lengthSync();
            file.deleteSync();
            if (!file.existsSync()) {
              totalDeletedFiles++;
              totalDeletedBytes += len;
              try {
                PaintingBinding.instance.imageCache.evict(FileImage(file));
              } catch (_) {}
            } else {
              allFailures.add(
                StorageDeletionFailure(
                  path: item.path,
                  reason: '物理文件删除失败',
                  categoryId: item.categoryId,
                ),
              );
            }
          } catch (e) {
            allFailures.add(
              StorageDeletionFailure(
                path: item.path,
                reason: '物理删除异常: $e',
                categoryId: item.categoryId,
              ),
            );
          }
        }
      }
    }

    try {
      // Execute Cache Deletions
      if (cacheItems.isNotEmpty) {
        // Extract keys if available, or query DB by path name
        final cacheKeys = <String>[];
        for (final item in cacheItems) {
          final rows = _cacheDb.select(
            'SELECT key FROM cache WHERE name = ? LIMIT 1;',
            [item.name],
          );
          if (rows.isNotEmpty) {
            cacheKeys.add(rows.first['key'] as String);
          } else {
            // Physical file without DB row
            final f = File(item.path);
            if (f.existsSync()) {
              final len = f.lengthSync();
              try {
                f.deleteSync();
                totalDeletedFiles++;
                totalDeletedBytes += len;
              } catch (_) {}
            }
          }
        }
        if (cacheKeys.isNotEmpty) {
          final res = await deleteNetworkCacheKeys(cacheKeys: cacheKeys);
          totalDeletedFiles += res.deletedFiles;
          totalDeletedBytes += res.deletedBytes;
          allFailures.addAll(res.failures);
        }
      }

      // Execute Legacy Covers
      if (legacyCoverItems.isNotEmpty) {
        for (final item in legacyCoverItems) {
          final f = File(item.path);
          if (f.existsSync()) {
            final len = f.lengthSync();
            try {
              f.deleteSync();
              totalDeletedFiles++;
              totalDeletedBytes += len;
            } catch (e) {
              allFailures.add(
                StorageDeletionFailure(
                  path: item.path,
                  reason: '遗留封面删除异常: $e',
                  categoryId: item.categoryId,
                ),
              );
            }
          }
        }
      }

      // Execute Background Crop Slices
      if (bgCropItems.isNotEmpty) {
        final res = await deleteBackgroundCropSlices(items: bgCropItems);
        totalDeletedFiles += res.deletedFiles;
        totalDeletedBytes += res.deletedBytes;
        allFailures.addAll(res.failures);
      }

      // Execute Auto-Generated Backgrounds (Two-Phase Quarantine)
      if (bgAutoItems.isNotEmpty) {
        final res = await deleteAutoGeneratedBackgrounds(items: bgAutoItems);
        totalDeletedFiles += res.deletedFiles;
        totalDeletedBytes += res.deletedBytes;
        allFailures.addAll(res.failures);
      }

      // Execute Temp Transfer / Snapshot files
      if (tempTransferItems.isNotEmpty) {
        for (final item in tempTransferItems) {
          final f = File(item.path);
          if (f.existsSync()) {
            final len = f.lengthSync();
            try {
              f.deleteSync();
              totalDeletedFiles++;
              totalDeletedBytes += len;
            } catch (e) {
              allFailures.add(
                StorageDeletionFailure(
                  path: item.path,
                  reason: '临时文件删除异常: $e',
                  categoryId: item.categoryId,
                ),
              );
            }
          }
        }
      }

      if (autoRefreshStorage) {
        try {
          await StorageManager().scan(runInIsolate: false);
        } catch (_) {}
      }
    } finally {
      ActiveTaskTracker.endStorageDeleting(taskId);
    }

    return StorageDeletionResult(
      requestedFiles: totalRequestedFiles,
      requestedBytes: totalRequestedBytes,
      deletedFiles: totalDeletedFiles,
      deletedBytes: totalDeletedBytes,
      failures: allFailures,
      success: allFailures.isEmpty,
    );
  }
}
