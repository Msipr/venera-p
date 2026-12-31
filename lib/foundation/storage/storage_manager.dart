import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../utils/io.dart';
import '../app.dart';
import '../cache_manager.dart';
import '../comic_meta_cache.dart';
import '../favorites.dart';
import '../local.dart';
import '../log.dart';
import '../reading_timeline/reading_timeline_manager.dart';
import '../tab_list_cache.dart';
import 'storage_cache_conversion_service.dart';
import 'storage_deletion_service.dart';
import 'storage_export_service.dart';
import 'storage_metadata_resolver.dart';
import 'storage_models.dart';
import 'storage_scanner.dart';

/// StorageManager provides unified reactive storage metrics.
///
/// Ensures strict separation between physical background Isolate scan
/// and main-thread safe metadata enrichment.
class StorageManager extends ChangeNotifier {
  static final StorageManager _instance = StorageManager._();
  factory StorageManager() => _instance;
  StorageManager._();

  StorageScanSnapshot? _snapshot;
  StorageScanSnapshot? get snapshot => _snapshot;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  String? _lastError;
  String? get lastError => _lastError;

  List<StorageComicEntity>? _cachedUnifiedEntities;
  int _unifiedEntitiesGeneration = 0;

  List<StorageComicEntity>? get cachedUnifiedEntities => _cachedUnifiedEntities;
  int get unifiedEntitiesGeneration => _unifiedEntitiesGeneration;

  /// Invalidate cached unified entities and increment generation counter.
  void invalidateUnifiedComicEntities() {
    _cachedUnifiedEntities = null;
    _unifiedEntitiesGeneration++;
  }

  /// Asynchronously retrieve unified comic entities with session memory cache.
  ///
  /// Protected against race conditions using a generation counter:
  /// Stale responses will not overwrite the cache if invalidation or newer requests occur.
  Future<List<StorageComicEntity>> getUnifiedComicEntities({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedUnifiedEntities != null) {
      return _cachedUnifiedEntities!;
    }

    final int currentGen = ++_unifiedEntitiesGeneration;

    final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
      customCachePath: App.cachePath,
    );

    if (currentGen == _unifiedEntitiesGeneration) {
      _cachedUnifiedEntities = entities;
    }

    return entities;
  }

  /// Trigger a storage scan and enrich it safely on the main Isolate.
  Future<void> scan({bool runInIsolate = true}) async {
    if (_isScanning) return;
    _isScanning = true;
    _lastError = null;
    invalidateUnifiedComicEntities();
    notifyListeners();

    try {
      StorageExportService.cleanupStaleTransitDirectories();
      try {
        await StorageDeletionService.recoverQuarantineTasks();
      } catch (_) {}
      try {
        await StorageCacheConversionService.recoverPendingCommits(App.dataPath);
      } catch (_) {}
      String? localPath;
      try {
        localPath = LocalManager().path;
      } catch (_) {
        localPath = null;
      }

      String? documentsPath;
      String? temporaryPath;
      if (Platform.isIOS) {
        try {
          documentsPath = (await getApplicationDocumentsDirectory()).path;
        } catch (_) {}
        try {
          temporaryPath = (await getTemporaryDirectory()).path;
        } catch (_) {}
      }

      final params = StorageScanParams(
        dataPath: App.dataPath,
        cachePath: App.cachePath,
        externalStoragePath: App.externalStoragePath,
        localPath: localPath,
        documentsPath: documentsPath,
        temporaryPath: temporaryPath,
        isIOS: Platform.isIOS,
        runInIsolate: runInIsolate && !Platform.environment.containsKey('FLUTTER_TEST'),
      );

      final rawSnapshot = await StorageScanner.scan(params);
      _snapshot = enrichSnapshot(rawSnapshot);
    } catch (e, s) {
      _lastError = '$e\n$s';
    } finally {
      _isScanning = false;
      invalidateUnifiedComicEntities();
      notifyListeners();
    }
  }

  /// Clean network image cache (Batch 1: regenerable cache).
  ///
  /// Clears regenerable image files from disk and removes corresponding records
  /// from cache.db via CacheManager.clear(). Leaves all other DB tables intact.
  Future<StorageCleanResult> cleanNetworkImageCache() async {
    if (!StorageResourceLeaseManager.tryAcquireGlobalWipeLease()) {
      return const StorageCleanResult(
        categoryId: 'network_image_cache',
        displayName: '网络图片与缩略图缓存 (network_image_cache)',
        expectedBytes: 0,
        freedBytes: 0,
        freedFiles: 0,
        success: false,
        errorMessage: '当前存在活跃的漫画转换或删除任务，全局缓存清理已拒绝执行',
      );
    }

    try {
      int expectedBytes = 0;
      int expectedFiles = 0;
      final errors = <String>[];

      final cacheDir = Directory('${App.cachePath}/cache');
      if (cacheDir.existsSync()) {
        try {
          for (final entity in cacheDir.listSync(recursive: true, followLinks: false)) {
            if (entity is File) {
              expectedFiles++;
              try {
                expectedBytes += entity.lengthSync();
              } catch (_) {}
            }
          }
        } catch (e) {
          errors.add('Failed to scan image cache dir: $e');
        }
      }

      try {
        await CacheManager().clear();
      } catch (e) {
        errors.add('CacheManager.clear failed: $e');
      }

      int remainingBytes = 0;
      int remainingFiles = 0;
      if (cacheDir.existsSync()) {
        try {
          for (final entity in cacheDir.listSync(recursive: true, followLinks: false)) {
            if (entity is File) {
              remainingFiles++;
              try {
                remainingBytes += entity.lengthSync();
              } catch (_) {}
            }
          }
        } catch (_) {}
      }

      final freedBytes = expectedBytes - remainingBytes;
      final freedFiles = expectedFiles - remainingFiles;

      await scan(runInIsolate: true);

      return StorageCleanResult(
        categoryId: 'network_image_cache',
        displayName: '网络图片与缩略图缓存 (network_image_cache)',
        expectedBytes: expectedBytes,
        freedBytes: freedBytes > 0 ? freedBytes : 0,
        freedFiles: freedFiles > 0 ? freedFiles : 0,
        success: errors.isEmpty,
        errorMessage: errors.isNotEmpty ? errors.join('; ') : null,
      );
    } finally {
      StorageResourceLeaseManager.releaseGlobalWipeLease();
    }
  }

  /// Clean tab list cache (Batch 1: regenerable cache).
  ///
  /// Clears dedicated tab list pagination cache directory and in-memory LRU
  /// via TabListCacheStore.instance.clear(). User tab configuration is not touched.
  Future<StorageCleanResult> cleanTabListCache({bool rescan = true}) async {
    int expectedBytes = 0;
    int expectedFiles = 0;
    final errors = <String>[];

    final tabDir = Directory('${App.cachePath}/tab_list_cache');
    if (tabDir.existsSync()) {
      try {
        for (final entity in tabDir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            expectedFiles++;
            try {
              expectedBytes += entity.lengthSync();
            } catch (_) {}
          }
        }
      } catch (e) {
        errors.add('Failed to scan tab list cache dir: $e');
      }
    }

    try {
      await TabListCacheStore.instance.clear();
    } catch (e) {
      errors.add('TabListCacheStore.clear failed: $e');
    }

    if (tabDir.existsSync()) {
      try {
        for (final entity in tabDir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              entity.deleteSync();
            } catch (e) {
              errors.add('Failed to delete tab cache file ${entity.path}: $e');
            }
          }
        }
      } catch (e) {
        errors.add('Failed to clean tab_list_cache directory: $e');
      }
    }

    final freedBytes = expectedBytes;
    final freedFiles = expectedFiles;

    if (rescan) {
      await scan(runInIsolate: true);
    }

    return StorageCleanResult(
      categoryId: 'tab_list_cache',
      displayName: '标签页列表分页缓存 (tab_list_cache)',
      expectedBytes: expectedBytes,
      freedBytes: freedBytes,
      freedFiles: freedFiles,
      success: errors.isEmpty,
      errorMessage: errors.isNotEmpty ? errors.join('; ') : null,
    );
  }

  /// Clean temporary transfer and intermediate files (Batch 1: safe temp files).
  ///
  /// Strictly protects:
  /// - In-progress downloads (active or paused)
  /// - In-progress CBZ import / export operations
  /// - In-progress comics export operations
  /// - In-progress app data import / export / sync
  /// - Selected directory when active or recently accessed (< 24 hours)
  /// - Recently created loose backup/export files (< 5 minutes)
  Future<StorageCleanResult> cleanTempTransferFiles() async {
    int expectedBytes = 0;
    int freedBytes = 0;
    int freedFiles = 0;
    final errors = <String>[];

    final normData = StorageScanner.normalizePath(App.dataPath);
    final normCache = StorageScanner.normalizePath(App.cachePath);

    final targets = <FileSystemEntity>[];

    // 1. archive_downloading (zip in dataPath, extracted dir in cachePath)
    // Strictly protects against ANY downloading tasks (both active and paused).
    bool hasDownloadTasks = false;
    try {
      hasDownloadTasks = LocalManager().downloadingTasks.isNotEmpty;
    } catch (_) {}

    if (!hasDownloadTasks) {
      final zip = File(p.join(normData, 'archive_downloading.zip'));
      if (zip.existsSync()) targets.add(zip);
      final cacheDir = Directory(p.join(normCache, 'archive_downloading'));
      if (cacheDir.existsSync()) targets.add(cacheDir);
    }

    // 2. cbz_import: protect in-progress CBZ imports
    if (!ActiveTaskTracker.isCbzImporting) {
      final dir = Directory(p.join(normCache, 'cbz_import'));
      if (dir.existsSync()) targets.add(dir);
    }

    // 3. cbz_export: protect in-progress CBZ exports
    if (!ActiveTaskTracker.isCbzExporting) {
      final dir = Directory(p.join(normCache, 'cbz_export'));
      if (dir.existsSync()) targets.add(dir);
    }

    // 4. comics_export directory: protect in-progress comics batch exports
    if (!ActiveTaskTracker.isComicsExporting) {
      final dir = Directory(p.join(normCache, 'comics_export'));
      if (dir.existsSync()) targets.add(dir);
    }

    // 5. temp_data: protect in-progress data backup & sync extraction
    if (!ActiveTaskTracker.isAppDataTransferring) {
      final dir = Directory(p.join(normCache, 'temp_data'));
      if (dir.existsSync()) targets.add(dir);
    }

    // 6. selected_directory: lacks reliable completion flag across external pickers.
    // Must never delete active picker directory, and only clean if proven expired (> 24 hours inactive).
    if (!IO.isSelectingFiles) {
      final selDir = Directory(p.join(normCache, 'selected_directory'));
      if (selDir.existsSync()) {
        try {
          final stat = selDir.statSync();
          final age = DateTime.now().difference(stat.modified);
          if (age.inHours >= 24) {
            targets.add(selDir);
          }
        } catch (_) {}
      }
    }

    // 7. Loose cache root files: comics_export*.zip and ^\d+\.venera$
    final cacheDir = Directory(normCache);
    if (cacheDir.existsSync()) {
      try {
        final now = DateTime.now();
        for (final entity in cacheDir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final base = p.basename(entity.path);

          // comics_export*.zip (protect in-progress export or recent export < 5 mins)
          if (base.startsWith('comics_export')) {
            if (!ActiveTaskTracker.isComicsExporting) {
              try {
                if (now.difference(entity.statSync().modified).inMinutes >= 5) {
                  targets.add(entity);
                }
              } catch (_) {}
            }
          }

          // ^\d+\.venera$ (protect in-progress data backup or recent export < 5 mins)
          if (RegExp(r'^\d+\.venera$').hasMatch(base)) {
            if (!ActiveTaskTracker.isAppDataTransferring) {
              try {
                if (now.difference(entity.statSync().modified).inMinutes >= 5) {
                  targets.add(entity);
                }
              } catch (_) {}
            }
          }
        }
      } catch (e) {
        errors.add('Failed to list cacheDir: $e');
      }
    }

    // Calculate expected size
    for (final target in targets) {
      if (target is File) {
        try {
          expectedBytes += target.lengthSync();
        } catch (_) {}
      } else if (target is Directory) {
        try {
          for (final f in target.listSync(recursive: true, followLinks: false)) {
            if (f is File) {
              try {
                expectedBytes += f.lengthSync();
              } catch (_) {}
            }
          }
        } catch (_) {}
      }
    }

    // Execute deletion with per-item safety
    for (final target in targets) {
      try {
        if (target is File) {
          final size = target.lengthSync();
          target.deleteSync();
          freedBytes += size;
          freedFiles++;
        } else if (target is Directory) {
          int dirBytes = 0;
          int dirFiles = 0;
          try {
            for (final f in target.listSync(recursive: true, followLinks: false)) {
              if (f is File) {
                dirFiles++;
                try {
                  dirBytes += f.lengthSync();
                } catch (_) {}
              }
            }
          } catch (_) {}
          target.deleteSync(recursive: true);
          freedBytes += dirBytes;
          freedFiles += dirFiles;
        }
      } catch (e) {
        errors.add('Failed to delete ${target.path}: $e');
      }
    }

    await scan(runInIsolate: true);

    return StorageCleanResult(
      categoryId: 'temp_transfer_files',
      displayName: '导入导出与下载中转 (temp_transfer_files)',
      expectedBytes: expectedBytes,
      freedBytes: freedBytes,
      freedFiles: freedFiles,
      success: errors.isEmpty,
      errorMessage: errors.isNotEmpty ? errors.join('; ') : null,
    );
  }

  /// Clean log files (Batch 1: log files).
  ///
  /// Closes the active IOSink, clears memory logs, and safely truncates logs.txt to 0 bytes.
  Future<StorageCleanResult> cleanLogFiles() async {
    int expectedBytes = 0;
    final errors = <String>[];

    final logFile = Log.getLogFile();
    if (logFile != null && logFile.existsSync()) {
      try {
        expectedBytes = logFile.lengthSync();
      } catch (_) {}
    }

    try {
      await Log.clearDisk();
    } catch (e) {
      errors.add('Log.clearDisk failed: $e');
    }

    int remainingBytes = 0;
    if (logFile != null && logFile.existsSync()) {
      try {
        remainingBytes = logFile.lengthSync();
      } catch (_) {}
    }

    final freedBytes = expectedBytes - remainingBytes;

    await scan(runInIsolate: true);

    return StorageCleanResult(
      categoryId: 'log_files',
      displayName: '运行日志文件 (log_files)',
      expectedBytes: expectedBytes,
      freedBytes: freedBytes > 0 ? freedBytes : 0,
      freedFiles: freedBytes > 0 ? 1 : 0,
      success: errors.isEmpty,
      errorMessage: errors.isNotEmpty ? errors.join('; ') : null,
    );
  }

  /// Safe metadata enrichment on the main Isolate.
  ///
  /// Guarantees:
  /// - Only queries LocalManager.db if already initialized.
  /// - Only queries in-memory LocalFavoritesManager.totalComics if already initialized.
  /// - Never attempts initialization or schema migration.
  /// - Degrades unconfirmed queries cleanly to null with explanatory reasons.
  static StorageScanSnapshot enrichSnapshot(StorageScanSnapshot snapshot) {
    final updatedClassified =
        Map<String, PhysicalItemRecord>.from(snapshot.classifiedItems);

    // 1. Enrich local_comics subDirectory titles via LocalManager.findByName
    final localItem = updatedClassified['local_comics'];
    if (localItem != null) {
      bool isLocalReady = false;
      try {
        final _ = LocalManager().db;
        isLocalReady = true;
      } catch (_) {
        isLocalReady = false;
      }

      final enrichedDetails = <SubDirectoryDetail>[];
      for (final detail in localItem.subDetails) {
        if (detail.isRootLooseFiles) {
          enrichedDetails.add(detail);
        } else if (isLocalReady) {
          String? title;
          try {
            final comic = LocalManager().findByName(detail.name);
            title = comic?.title;
          } catch (_) {
            title = null;
          }
          enrichedDetails.add(
            SubDirectoryDetail(
              name: detail.name,
              fullPath: detail.fullPath,
              bytes: detail.bytes,
              fileCount: detail.fileCount,
              title: title,
              isOrphanOrUnindexed: title == null,
            ),
          );
        } else {
          enrichedDetails.add(
            SubDirectoryDetail(
              name: detail.name,
              fullPath: detail.fullPath,
              bytes: detail.bytes,
              fileCount: detail.fileCount,
              title: null,
              isOrphanOrUnindexed: true,
            ),
          );
        }
      }
      updatedClassified['local_comics'] =
          localItem.copyWith(subDetails: enrichedDetails);
    }

    // 2. Enrich local.db core table counts
    final localDbItem = updatedClassified['local.db'];
    if (localDbItem != null) {
      bool isLocalReady = false;
      try {
        final _ = LocalManager().db;
        isLocalReady = true;
      } catch (_) {
        isLocalReady = false;
      }

      if (isLocalReady) {
        const coreTables = [
          'comics',
          'comic_backgrounds',
          'custom_tags',
          'reading_stats',
          'reading_sessions',
          'tag_stats',
          'tag_comic_seen',
        ];
        final tableCounts = <String, int?>{};
        int totalCoreRows = 0;
        for (final table in coreTables) {
          try {
            final res = LocalManager().db.select('SELECT count(*) FROM $table');
            if (res.isNotEmpty && res.first.isNotEmpty) {
              final count = res.first.values.first as int?;
              tableCounts[table] = count;
              if (count != null) totalCoreRows += count;
            } else {
              tableCounts[table] = 0;
            }
          } catch (_) {
            tableCounts[table] = null;
          }
        }
        final enrichedDbGroup = localDbItem.dbGroup?.copyWith(
          tableRowCounts: tableCounts,
        );
        updatedClassified['local.db'] = localDbItem.copyWith(
          dbGroup: enrichedDbGroup,
          dbRecordCount: totalCoreRows,
          note: '核心业务表记录数（非整库全部 10 张表汇总）',
        );
      } else {
        updatedClassified['local.db'] = localDbItem.copyWith(
          dbRecordCount: null,
          dbRecordCountUnavailableReason: 'LocalManager 未初始化，行数不可用',
          note: '核心业务表记录数（非整库全部 10 张表汇总）',
        );
      }
    }

    // 3. Enrich local_favorite.db with in-memory totalComics
    final favDbItem = updatedClassified['local_favorite.db'];
    if (favDbItem != null) {
      int? favTotalComics;
      try {
        // Checking counts ensures initialization occurred
        final _ = LocalFavoritesManager().counts;
        favTotalComics = LocalFavoritesManager().totalComics;
      } catch (_) {
        favTotalComics = null;
      }

      if (favTotalComics != null) {
        updatedClassified['local_favorite.db'] = favDbItem.copyWith(
          dbRecordCount: favTotalComics,
          note: '收藏漫画数（非整库全部表行数）',
        );
      } else {
        updatedClassified['local_favorite.db'] = favDbItem.copyWith(
          dbRecordCount: null,
          dbRecordCountUnavailableReason: 'LocalFavoritesManager 未初始化，行数不可用',
          note: '收藏漫画数（非整库全部表行数）',
        );
      }
    }

    // 4. Enrich reading_timeline.db core table counts if already initialized
    final rtDbItem = updatedClassified['reading_timeline.db'];
    if (rtDbItem != null) {
      if (ReadingTimelineManager.instance.isInitialized) {
        final tableCounts =
            ReadingTimelineManager.instance.getCoreTableRowCountsSafe();
        final totalCoreRows = tableCounts.values
            .whereType<int>()
            .fold<int>(0, (sum, v) => sum + v);
        final enrichedDbGroup = rtDbItem.dbGroup?.copyWith(
          tableRowCounts: tableCounts,
        );
        updatedClassified['reading_timeline.db'] = rtDbItem.copyWith(
          dbGroup: enrichedDbGroup,
          dbRecordCount: totalCoreRows,
          note: '阅读时间线核心业务表记录数',
        );
      } else {
        updatedClassified['reading_timeline.db'] = rtDbItem.copyWith(
          dbRecordCount: null,
          dbRecordCountUnavailableReason: 'ReadingTimelineManager 未初始化，行数不可用',
          note: '阅读时间线核心业务表记录数',
        );
      }
    }

    // 5. Enrich comic_meta_cache.db record count if already initialized
    final metaDbItem = updatedClassified['comic_meta_cache.db'];
    if (metaDbItem != null) {
      if (ComicMetaCache().isInitialized) {
        updatedClassified['comic_meta_cache.db'] = metaDbItem.copyWith(
          dbRecordCount: ComicMetaCache().getRecordCount(),
          note: '漫画元数据缓存记录数',
        );
      } else {
        updatedClassified['comic_meta_cache.db'] = metaDbItem.copyWith(
          dbRecordCount: null,
          dbRecordCountUnavailableReason: 'ComicMetaCache 未初始化，行数不可用',
          note: '漫画元数据缓存记录数',
        );
      }
    }

    final enrichedSnapshot = snapshot.copyWith(classifiedItems: updatedClassified);
    final topConsumers = StorageMetadataResolver.resolveTopContentConsumers(enrichedSnapshot);
    return enrichedSnapshot.copyWith(topConsumers: topConsumers);
  }

  /// Safely deletes a list of storage items through StorageDeletionService.
  Future<StorageDeletionResult> deleteItems(List<StorageFileItem> items) async {
    return await StorageDeletionService.deleteItems(items: items);
  }

  /// Safely deletes online reading cache for a specific comic.
  Future<StorageDeletionResult> deleteComicReadingCache(String sourceKey, String comicId) async {
    return await StorageDeletionService.deleteComicReadingCache(
      sourceKey: sourceKey,
      comicId: comicId,
    );
  }

  /// Clean comic metadata cache (regenerable passive cache).
  Future<StorageCleanResult> cleanMetaCache() async {
    final expectedBytes =
        _snapshot?.classifiedItems['comic_meta_cache.db']?.totalBytes ?? 0;
    final errors = <String>[];
    try {
      await ComicMetaCache().clearAll();
    } catch (e) {
      errors.add('ComicMetaCache.clearAll failed: $e');
    }
    await scan(runInIsolate: true);
    final remainingBytes =
        _snapshot?.classifiedItems['comic_meta_cache.db']?.totalBytes ?? 0;
    final freedBytes = expectedBytes - remainingBytes;
    return StorageCleanResult(
      categoryId: 'comic_meta_cache',
      displayName: '漫画元数据缓存 (comic_meta_cache)',
      expectedBytes: expectedBytes,
      freedBytes: freedBytes > 0 ? freedBytes : 0,
      freedFiles: freedBytes > 0 ? 1 : 0,
      success: errors.isEmpty,
      errorMessage: errors.isNotEmpty ? errors.join('; ') : null,
    );
  }

  /// Cleans legacy favorite cover directory.
  Future<StorageDeletionResult> cleanLegacyFavoriteCovers() async {
    final res = await StorageDeletionService.cleanLegacyFavoriteCovers();
    await scan(runInIsolate: true);
    return res;
  }
}
