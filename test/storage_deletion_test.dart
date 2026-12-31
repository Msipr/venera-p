import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/storage/storage_deletion_service.dart';
import 'package:venera/foundation/storage/storage_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Manager Stage 3 Safety Deletion & Space Reclamation Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late Database testDb;
    late Database testCacheDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_deletion_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      CacheManager.instance = null;

      // Create test SQLite databases
      testDb = sqlite3.open(p.join(dataPath, 'appdata.db'));
      testDb.execute('PRAGMA busy_timeout = 5000;');
      testDb.execute('''
        CREATE TABLE IF NOT EXISTS comic_backgrounds (
          id TEXT PRIMARY KEY NOT NULL,
          comic_id TEXT NOT NULL,
          source_key TEXT NOT NULL,
          file_name TEXT NOT NULL,
          cache_file_name TEXT,
          is_selected INTEGER DEFAULT 0,
          created_at INTEGER
        );
      ''');

      testCacheDb = sqlite3.open(p.join(dataPath, 'cache.db'));
      testCacheDb.execute('PRAGMA journal_mode = WAL;');
      testCacheDb.execute('PRAGMA busy_timeout = 5000;');
      testCacheDb.execute('''
        CREATE TABLE IF NOT EXISTS cache (
          key TEXT PRIMARY KEY NOT NULL,
          dir TEXT NOT NULL,
          name TEXT NOT NULL,
          expires INTEGER NOT NULL,
          type TEXT
        );
      ''');

      // Inject test overrides
      StorageDeletionService.customDataPath = dataPath;
      StorageDeletionService.customCachePath = cachePath;
      StorageDeletionService.customDb = testDb;
      StorageDeletionService.customCacheDb = testCacheDb;

      ActiveTaskTracker.resetAll();
      StorageResourceLeaseManager.resetAll();
    });

    tearDown(() async {
      StorageResourceLeaseManager.resetAll();
      StorageDeletionService.customDataPath = null;
      StorageDeletionService.customCachePath = null;
      StorageDeletionService.customDb = null;
      StorageDeletionService.customCacheDb = null;

      try {
        CacheManager.instance = null;
      } catch (_) {}
      try {
        testDb.dispose();
      } catch (_) {}
      try {
        testCacheDb.dispose();
      } catch (_) {}

      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('1. 正常删除 (Normal deletion): 物理文件与数据库记录同步原子清理', () async {
      final cacheDir = p.join(cachePath, 'cache', '1');
      Directory(cacheDir).createSync(recursive: true);
      final cacheFile = File(p.join(cacheDir, 'file1.bin'))..writeAsBytesSync(List.filled(2048, 1));

      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires) VALUES (?, ?, ?, ?);',
        ['page0@test_source@comic_1@ep1', '1', 'file1.bin', DateTime.now().millisecondsSinceEpoch + 100000],
      );

      final result = await StorageDeletionService.deleteNetworkCacheKeys(
        cacheKeys: ['page0@test_source@comic_1@ep1'],
        dbOverride: testCacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      expect(result.success, isTrue);
      expect(result.deletedFiles, equals(1));
      expect(result.deletedBytes, equals(2048));
      expect(cacheFile.existsSync(), isFalse);

      final rows = testCacheDb.select('SELECT * FROM cache WHERE key = ?;', ['page0@test_source@comic_1@ep1']);
      expect(rows.isEmpty, isTrue);
    });

    test('2. 物理文件不存在 (Physical file missing): 自愈清理数据库死记录而不抛异常', () async {
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires) VALUES (?, ?, ?, ?);',
        ['page1@test_source@comic_1@ep1', '99', 'ghost.bin', DateTime.now().millisecondsSinceEpoch + 100000],
      );

      final result = await StorageDeletionService.deleteNetworkCacheKeys(
        cacheKeys: ['page1@test_source@comic_1@ep1'],
        dbOverride: testCacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      expect(result.success, isTrue);
      expect(result.deletedFiles, equals(0));
      expect(result.deletedBytes, equals(0));

      // DB row should be cleared to self-heal
      final rows = testCacheDb.select('SELECT * FROM cache WHERE key = ?;', ['page1@test_source@comic_1@ep1']);
      expect(rows.isEmpty, isTrue);
    });

    test('3. 数据库记录不存在 (DB record missing): 物理切片文件安全清理', () async {
      final cacheDir = p.join(cachePath, 'cache', '2');
      Directory(cacheDir).createSync(recursive: true);
      final orphanFile = File(p.join(cacheDir, 'orphan.bin'))..writeAsBytesSync(List.filled(1024, 2));

      final item = StorageFileItem(
        path: orphanFile.path,
        name: 'orphan.bin',
        bytes: 1024,
        extension: 'bin',
        directoryPath: cacheDir,
        categoryId: 'cache',
      );

      final result = await StorageDeletionService.deleteItems(
        items: [item],
        autoRefreshStorage: false,
      );

      expect(result.deletedFiles, equals(1));
      expect(result.deletedBytes, equals(1024));
      expect(orphanFile.existsSync(), isFalse);
    });

    test('4. 数据库操作失败 (DB operation fails): 两阶段回滚保障原文件自动还原', () async {
      final bgDir = p.join(dataPath, 'custom_backgrounds', 'comic_fail');
      Directory(bgDir).createSync(recursive: true);
      final bgFile = File(p.join(bgDir, 'default_cover_bg_fail.jpg'))..writeAsBytesSync(List.filled(4096, 4));

      testDb.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name) VALUES (?, ?, ?, ?);',
        ['bg_fail', 'comic_fail', 'src_test', 'default_cover_bg_fail.jpg'],
      );

      final item = StorageFileItem(
        path: bgFile.path,
        name: 'default_cover_bg_fail.jpg',
        bytes: 4096,
        extension: 'jpg',
        directoryPath: bgDir,
        categoryId: 'custom_backgrounds',
        origin: StorageItemOrigin.generated,
      );

      // Create a read-only database connection to force database deletion transaction to throw
      final roDb = sqlite3.open(p.join(dataPath, 'appdata.db'));
      roDb.execute('PRAGMA query_only = ON;');

      final result = await StorageDeletionService.deleteAutoGeneratedBackgrounds(
        items: [item],
        dbOverride: roDb,
        dataDirOverride: dataPath,
      );

      roDb.dispose();

      // Operation should report failure
      expect(result.success, isFalse);
      expect(result.deletedFiles, equals(0));

      // File MUST be restored back to its original location!
      expect(bgFile.existsSync(), isTrue);
      expect(bgFile.lengthSync(), equals(4096));

      // Record in main db should remain intact
      final rows = testDb.select('SELECT * FROM comic_backgrounds WHERE id = ?;', ['bg_fail']);
      expect(rows.length, equals(1));
    });

    test('5. 文件移动失败 (File move fails): 隔离阶段中止并不触碰数据库', () async {
      final bgDir = p.join(dataPath, 'custom_backgrounds', 'comic_unmoveable');
      Directory(bgDir).createSync(recursive: true);
      final bgFile = File(p.join(bgDir, 'default_cover_bg_locked.jpg'))..writeAsBytesSync(List.filled(100, 5));

      testDb.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name) VALUES (?, ?, ?, ?);',
        ['bg_locked', 'comic_unmoveable', 'src_test', 'default_cover_bg_locked.jpg'],
      );

      // Create a blocking file where the quarantine directory wants to be
      final trashRoot = p.join(dataPath, '.storage_trash');
      Directory(trashRoot).createSync(recursive: true);

      // Force file move to fail by making destination invalid / nonexistent file
      final fakeItem = StorageFileItem(
        path: p.join(dataPath, 'non_existent_dir_xyz', 'default_cover_bg_locked.jpg'),
        name: 'default_cover_bg_locked.jpg',
        bytes: 100,
        extension: 'jpg',
        directoryPath: bgDir,
        categoryId: 'custom_backgrounds',
        origin: StorageItemOrigin.generated,
      );

      final result = await StorageDeletionService.deleteAutoGeneratedBackgrounds(
        items: [fakeItem],
        dbOverride: testDb,
        dataDirOverride: dataPath,
      );

      expect(result.success, isFalse);
      expect(bgFile.existsSync(), isTrue);

      // DB remains untouched
      final rows = testDb.select('SELECT * FROM comic_backgrounds WHERE id = ?;', ['bg_locked']);
      expect(rows.length, equals(1));
    });

    test('6. 隔离阶段异常退出后的恢复 (Prepared stage recovery): 重启自动原路还原文件', () async {
      final trashRoot = p.join(dataPath, '.storage_trash');
      final taskDir = Directory(p.join(trashRoot, 'task_crash_prepared'))..createSync(recursive: true);

      final originalPath = p.join(dataPath, 'custom_backgrounds', 'cid_rec', 'default_cover_bg_rec.jpg');
      final quarantinePath = p.join(taskDir.path, 'default_cover_bg_rec.jpg');

      File(quarantinePath).writeAsBytesSync(List.filled(3000, 6));

      // Simulate crash during prepared state before DB commit
      final manifestFile = File(p.join(trashRoot, 'manifest.json'));
      manifestFile.writeAsStringSync(jsonEncode({
        'version': 1,
        'tasks': {
          'task_crash_prepared': {
            'taskId': 'task_crash_prepared',
            'status': 'prepared',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
            'files': [
              {
                'originalPath': originalPath,
                'quarantinePath': quarantinePath,
                'name': 'default_cover_bg_rec.jpg',
                'bytes': 3000,
              }
            ],
          }
        }
      }));

      expect(File(originalPath).existsSync(), isFalse);

      final recovered = await StorageDeletionService.recoverQuarantineTasks(
        dataDirOverride: dataPath,
        dbOverride: testDb,
      );

      expect(recovered, equals(1));
      // Original file MUST be restored!
      expect(File(originalPath).existsSync(), isTrue);
      expect(File(originalPath).lengthSync(), equals(3000));
      // Quarantine file and directory cleaned up
      expect(File(quarantinePath).existsSync(), isFalse);
    });

    test('7. 数据库提交后物理销毁前异常退出后的恢复 (Committed stage recovery): 重启继续完成物理销毁', () async {
      final trashRoot = p.join(dataPath, '.storage_trash');
      final taskDir = Directory(p.join(trashRoot, 'task_crash_committed'))..createSync(recursive: true);

      final quarantinePath = p.join(taskDir.path, 'default_cover_bg_comm.jpg');
      File(quarantinePath).writeAsBytesSync(List.filled(5000, 7));

      // Simulate crash after DB commit but before purge
      final manifestFile = File(p.join(trashRoot, 'manifest.json'));
      manifestFile.writeAsStringSync(jsonEncode({
        'version': 1,
        'tasks': {
          'task_crash_committed': {
            'taskId': 'task_crash_committed',
            'status': 'committed',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
            'files': [
              {
                'originalPath': p.join(dataPath, 'custom_backgrounds', 'cid_rec', 'default_cover_bg_comm.jpg'),
                'quarantinePath': quarantinePath,
                'name': 'default_cover_bg_comm.jpg',
                'bytes': 5000,
              }
            ],
          }
        }
      }));

      final recovered = await StorageDeletionService.recoverQuarantineTasks(
        dataDirOverride: dataPath,
        dbOverride: testDb,
      );

      expect(recovered, equals(1));
      // File in quarantine must be safely destroyed
      expect(File(quarantinePath).existsSync(), isFalse);
      expect(taskDir.existsSync(), isFalse);
    });

    test('8. 缓存删除与并发重新加载 (Concurrent locking and reloading): 锁定时拒绝写入，解除后正常重建', () async {
      const lockKey = 'concurrent_test_key';
      CacheManager().lockKey(lockKey);

      expect(CacheManager().isKeyLocked(lockKey), isTrue);

      // While locked, writeCache is ignored to prevent race condition
      await CacheManager().writeCache(lockKey, [1, 2, 3]);
      var cacheFile = await CacheManager().findCache(lockKey);
      expect(cacheFile, isNull);

      // Unlock key
      CacheManager().unlockKey(lockKey);
      expect(CacheManager().isKeyLocked(lockKey), isFalse);

      // After unlocking, writeCache and findCache function normally to rebuild cache
      await CacheManager().writeCache(lockKey, [9, 8, 7]);
      cacheFile = await CacheManager().findCache(lockKey);
      expect(cacheFile, isNotNull);
      expect(await cacheFile!.readAsBytes(), equals([9, 8, 7]));

      // Clean up
      await CacheManager().delete(lockKey);
    });

    test('9. 活跃阅读保护 (Active reading protection): 正在阅读的漫画拦截删除，不阻塞其他漫画', () async {
      const readingComicId = 'cid_reading_101';
      const sourceKey = 'src_jm';
      const unrelatedComicId = 'cid_other_202';

      // Register active reader for comic 101
      ActiveTaskTracker.registerReadingComic(sourceKey, readingComicId);

      expect(ActiveTaskTracker.isComicReading(sourceKey, readingComicId), isTrue);
      expect(ActiveTaskTracker.isComicReading(sourceKey, unrelatedComicId), isFalse);

      // Attempting to delete reading cache of the active comic MUST be rejected!
      final blockedResult = await StorageDeletionService.deleteComicReadingCache(
        sourceKey: sourceKey,
        comicId: readingComicId,
        dbOverride: testCacheDb,
      );

      expect(blockedResult.success, isFalse);
      expect(blockedResult.failures.length, equals(1));
      expect(blockedResult.failures.first.reason, contains('活跃任务保护'));

      // Populate dummy cache for unrelated comic
      final cacheDir = p.join(cachePath, 'cache', '3');
      Directory(cacheDir).createSync(recursive: true);
      File(p.join(cacheDir, 'other.jpg')).writeAsBytesSync(List.filled(100, 9));

      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires) VALUES (?, ?, ?, ?);',
        ['img1@$sourceKey@$unrelatedComicId@ch1', '3', 'other.jpg', DateTime.now().millisecondsSinceEpoch + 100000],
      );

      // Deleting unrelated comic reading cache MUST succeed without being blocked
      final allowedResult = await StorageDeletionService.deleteComicReadingCache(
        sourceKey: sourceKey,
        comicId: unrelatedComicId,
        dbOverride: testCacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      expect(allowedResult.success, isTrue);
      expect(allowedResult.deletedFiles, equals(1));
    });

    test('10. 背景原图与裁剪缓存隔离 (Background raw vs crop isolation): 仅清理切片并保留 raw 原图', () async {
      final bgDir = p.join(dataPath, 'custom_backgrounds', 'cid_iso');
      Directory(bgDir).createSync(recursive: true);

      final rawFile = File(p.join(bgDir, 'raw_hero.jpg'))..writeAsBytesSync(List.filled(10000, 10));
      final cropFile = File(p.join(bgDir, 'cache_hero_slice.jpg'))..writeAsBytesSync(List.filled(2000, 11));

      testDb.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name, cache_file_name) '
        'VALUES (?, ?, ?, ?, ?);',
        ['bg_iso', 'cid_iso', 'src_test', 'raw_hero.jpg', 'cache_hero_slice.jpg'],
      );

      final cropItem = StorageFileItem(
        path: cropFile.path,
        name: 'cache_hero_slice.jpg',
        bytes: 2000,
        extension: 'jpg',
        directoryPath: bgDir,
        categoryId: 'custom_backgrounds',
        origin: StorageItemOrigin.generated,
      );

      final result = await StorageDeletionService.deleteBackgroundCropSlices(
        items: [cropItem],
        dbOverride: testDb,
        dataDirOverride: dataPath,
      );

      expect(result.success, isTrue);
      expect(result.deletedFiles, equals(1));
      expect(result.deletedBytes, equals(2000));

      // Crop slice MUST be deleted
      expect(cropFile.existsSync(), isFalse);

      // Raw original background MUST be 100% retained!
      expect(rawFile.existsSync(), isTrue);
      expect(rawFile.lengthSync(), equals(10000));

      // DB record cache_file_name pointer updated to NULL
      final row = testDb.select('SELECT file_name, cache_file_name FROM comic_backgrounds WHERE id = ?;', ['bg_iso']).first;
      expect(row['file_name'], equals('raw_hero.jpg'));
      expect(row['cache_file_name'], isNull);
    });

    test('11. 用户导入和截屏背景保护 (User background protection): 拒绝进入批量清理', () async {
      final rawItem = StorageFileItem(
        path: '/path/raw_screen.jpg',
        name: 'raw_screen.jpg',
        bytes: 8000,
        extension: 'jpg',
        directoryPath: '/path',
        categoryId: 'custom_backgrounds',
        origin: StorageItemOrigin.capture,
      );

      final userImportItem = StorageFileItem(
        path: '/path/custom_wallpaper.png',
        name: 'custom_wallpaper.png',
        bytes: 12000,
        extension: 'png',
        directoryPath: '/path',
        categoryId: 'custom_backgrounds',
        origin: StorageItemOrigin.userImport,
      );

      final dbItem = StorageFileItem(
        path: '/path/appdata.db',
        name: 'appdata.db',
        bytes: 50000,
        extension: 'db',
        directoryPath: '/path',
        categoryId: 'databases',
      );

      final downloadComicItem = StorageFileItem(
        path: '/path/download/c1/01.jpg',
        name: '01.jpg',
        bytes: 4000,
        extension: 'jpg',
        directoryPath: '/path/download/c1',
        categoryId: 'local_comics',
        origin: StorageItemOrigin.download,
      );

      expect(StorageDeletionService.isProtectedAsset(rawItem), isTrue);
      expect(StorageDeletionService.isProtectedAsset(userImportItem), isTrue);
      expect(StorageDeletionService.isProtectedAsset(dbItem), isTrue);
      expect(StorageDeletionService.isProtectedAsset(downloadComicItem), isTrue);

      final (canDel, reason) = StorageDeletionService.canDelete(rawItem);
      expect(canDel, isFalse);
      expect(reason, contains('不可再生'));

      // Attempting to delete these in batch deleteItems MUST be intercepted
      final result = await StorageDeletionService.deleteItems(
        items: [rawItem, userImportItem, dbItem, downloadComicItem],
        autoRefreshStorage: false,
      );

      expect(result.deletedFiles, equals(0));
      expect(result.failures.length, equals(4));
    });

    test('12. 遗留 favorite_cover 清理 (Legacy favorite_cover): 释放空间且不影响数据库', () async {
      final favCoverDir = Directory(p.join(dataPath, 'favorite_cover'))..createSync(recursive: true);
      File(p.join(favCoverDir.path, 'hash1')).writeAsBytesSync(List.filled(1500, 12));
      File(p.join(favCoverDir.path, 'hash2')).writeAsBytesSync(List.filled(2500, 12));

      final result = await StorageDeletionService.cleanLegacyFavoriteCovers(
        dataDirOverride: dataPath,
      );

      expect(result.success, isTrue);
      expect(result.deletedFiles, equals(2));
      expect(result.deletedBytes, equals(4000));
      expect(File(p.join(favCoverDir.path, 'hash1')).existsSync(), isFalse);
      expect(File(p.join(favCoverDir.path, 'hash2')).existsSync(), isFalse);
    });

    test('13. ActiveTaskTracker 引用计数与多实例生命周期保护 (Reader Reference Counting)', () async {
      const src = 'test_source';
      const cid = 'comic_dual_tabs';

      expect(ActiveTaskTracker.isComicReading(src, cid), isFalse);

      // Tab 1 opens reader
      ActiveTaskTracker.registerReadingComic(src, cid);
      expect(ActiveTaskTracker.isComicReading(src, cid), isTrue);

      // Tab 2 or Dual-pane right pane opens the same comic
      ActiveTaskTracker.registerReadingComic(src, cid);
      expect(ActiveTaskTracker.isComicReading(src, cid), isTrue);

      // Tab 1 closes (disposes)
      ActiveTaskTracker.unregisterReadingComic(src, cid);
      // Must STILL be reading because Tab 2 is active!
      expect(ActiveTaskTracker.isComicReading(src, cid), isTrue);

      // Attempting deletion of comic while Tab 2 is open MUST be blocked
      final (canDelete, reason) = StorageDeletionService.canDelete(StorageFileItem(
        path: '/dummy/comic_dual_tabs/01.jpg',
        name: '01.jpg',
        bytes: 100,
        extension: 'jpg',
        directoryPath: '/dummy/comic_dual_tabs',
        categoryId: 'cache',
        origin: StorageItemOrigin.cache,
        sourceKey: src,
        comicId: cid,
      ));
      expect(canDelete, isFalse);
      expect(reason, contains('正在阅读'));

      // Tab 2 closes (disposes)
      ActiveTaskTracker.unregisterReadingComic(src, cid);
      expect(ActiveTaskTracker.isComicReading(src, cid), isFalse);

      // Extra unregisters should not cause underflow issues
      ActiveTaskTracker.unregisterReadingComic(src, cid);
      expect(ActiveTaskTracker.isComicReading(src, cid), isFalse);

      // Invalid inputs handled safely
      ActiveTaskTracker.registerReadingComic('', '');
      expect(ActiveTaskTracker.isComicReading('', ''), isFalse);
    });

    test('14. 隔离区崩溃窗口 staging 状态恢复 (Quarantine crash window staging recovery)', () async {
      final trashRoot = p.join(dataPath, '.storage_trash');
      final taskDir = Directory(p.join(trashRoot, 'task_crash_staging'))..createSync(recursive: true);

      final origDir = Directory(p.join(dataPath, 'custom_backgrounds', 'comic_staging_test'))..createSync(recursive: true);
      final origFile = File(p.join(origDir.path, 'default_cover_bg_staging.jpg'));
      final quarantinedFile = File(p.join(taskDir.path, 'default_cover_bg_staging.jpg'))
        ..writeAsBytesSync(List.filled(250, 8));

      // Manifest recorded with status: staging (file moved, but crash occurred before prepared status)
      final manifestFile = File(p.join(trashRoot, 'manifest.json'));
      final manifestData = {
        'version': 1,
        'tasks': {
          'task_crash_staging': {
            'taskId': 'task_crash_staging',
            'status': 'staging',
            'createdAt': DateTime.now().millisecondsSinceEpoch,
            'files': [
              {
                'originalPath': origFile.path,
                'quarantinePath': quarantinedFile.path,
                'name': 'default_cover_bg_staging.jpg',
                'bytes': 250,
              }
            ],
          }
        }
      };
      manifestFile.writeAsStringSync(jsonEncode(manifestData));

      final recovered = await StorageDeletionService.recoverQuarantineTasks(
        dataDirOverride: dataPath,
        dbOverride: testDb,
      );

      expect(recovered, equals(1));
      expect(origFile.existsSync(), isTrue);
      expect(origFile.lengthSync(), equals(250));
      expect(taskDir.existsSync(), isFalse);

      // Manifest updated with task removed
      final updatedManifest = jsonDecode(manifestFile.readAsStringSync());
      expect((updatedManifest['tasks'] as Map).containsKey('task_crash_staging'), isFalse);
    });

    test('15. 隔离区 manifest 损坏时安全保护 (Corrupt manifest safety protection)', () async {
      final trashRoot = p.join(dataPath, '.storage_trash');
      final taskDir = Directory(p.join(trashRoot, 'task_corrupt_manifest'))..createSync(recursive: true);
      final quarantinedFile = File(p.join(taskDir.path, 'important_backup.jpg'))
        ..writeAsBytesSync(List.filled(500, 9));

      final manifestFile = File(p.join(trashRoot, 'manifest.json'));
      // Write corrupted/unparseable json
      manifestFile.writeAsStringSync('{ this is not valid JSON !!!');

      final recovered = await StorageDeletionService.recoverQuarantineTasks(
        dataDirOverride: dataPath,
        dbOverride: testDb,
      );

      // Recovery should abort safely without deleting files
      expect(recovered, equals(0));
      expect(quarantinedFile.existsSync(), isTrue);
      expect(taskDir.existsSync(), isTrue);
      expect(manifestFile.readAsStringSync(), contains('not valid JSON'));
    });

    test('16. 异步下载过期写入防穿透 (Write token invalidates stale downloads after deletion)', () async {
      const staleKey = 'image_url_stale@source@c1@e1';

      // 1. ImageManager initiates async download and acquires write token
      final tokenOld = CacheManager().acquireWriteToken(staleKey);

      // 2. Before download finishes, user initiates cache deletion
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires) VALUES (?, ?, ?, ?);',
        [staleKey, '0', 'file_stale.bin', DateTime.now().millisecondsSinceEpoch + 100000],
      );
      final cacheDir = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      final oldFile = File(p.join(cacheDir.path, 'file_stale.bin'))..writeAsBytesSync([1, 2, 3]);

      await StorageDeletionService.deleteNetworkCacheKeys(
        cacheKeys: [staleKey],
        cacheDirOverride: p.join(cachePath, 'cache'),
        dbOverride: testCacheDb,
      );

      expect(oldFile.existsSync(), isFalse);
      expect(testCacheDb.select('SELECT * FROM cache WHERE key = ?;', [staleKey]).isEmpty, isTrue);

      // 3. Stale download completes in background and calls writeCache with tokenOld
      await CacheManager().writeCache(
        staleKey,
        [9, 9, 9, 9],
        100000,
        tokenOld,
      );

      // Stale data MUST be dropped; cache.db and filesystem must remain clean
      final resStale = testCacheDb.select('SELECT * FROM cache WHERE key = ?;', [staleKey]);
      expect(resStale.isEmpty, isTrue);

      // 4. Later, user re-requests the image (new download started AFTER deletion)
      final tokenNew = CacheManager().acquireWriteToken(staleKey);
      await CacheManager().writeCache(
        staleKey,
        [4, 5, 6, 7],
        100000,
        tokenNew,
      );

      // New data IS accepted
      final resNew = testCacheDb.select('SELECT * FROM cache WHERE key = ?;', [staleKey]);
      expect(resNew.isNotEmpty, isTrue);
    });

    test('17. 全局缓存清空后写入拦截 (CacheManager.clear invalidates prior write tokens)', () async {
      const clearKey = 'image_url_clear@source';
      final token = CacheManager().acquireWriteToken(clearKey);

      // Global clear occurs
      await CacheManager().clear();

      // Stale write initiated before clear finishes
      await CacheManager().writeCache(clearKey, [1, 2, 3], 100000, token);

      expect(testCacheDb.select('SELECT * FROM cache WHERE key = ?;', [clearKey]).isEmpty, isTrue);
    });
  });
}
