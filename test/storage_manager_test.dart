import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/tab_list_cache.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/foundation/storage/storage_scanner.dart';
import 'package:venera/foundation/storage/storage_manager.dart';

void main() {
  group('Storage Manager Step 2B Unit Tests (14 Scenarios)', () {
    late Directory tempDir;
    late Directory dataDir;
    late Directory cacheDir;
    late Directory localDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_manager_test_');
      dataDir = Directory(p.join(tempDir.path, 'data'))..createSync(recursive: true);
      cacheDir = Directory(p.join(tempDir.path, 'cache_root'))..createSync(recursive: true);
      localDir = Directory(p.join(tempDir.path, 'local_comics'))..createSync(recursive: true);
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    // Test 1: Parent-child scan root deduplication
    test('1. 父子扫描根去重测试', () {
      final subLocal = Directory(p.join(dataDir.path, 'local'))..createSync();
      File(p.join(subLocal.path, 'dummy.txt')).writeAsStringSync('dummy content');

      final roots = StorageScanner.resolveScanRoots(
        dataPath: dataDir.path,
        cachePath: cacheDir.path,
        localPath: subLocal.path,
      );

      // subLocal is within dataDir, so it should not be an independent root
      expect(roots.any((r) => r.path == StorageScanner.normalizePath(subLocal.path)), isFalse);
      expect(roots.any((r) => r.path == StorageScanner.normalizePath(dataDir.path)), isTrue);
      expect(roots.length, 2); // dataDir + cacheDir
    });

    // Test 2: LocalManager().path external directory test
    test('2. LocalManager().path 外部路径测试', () async {
      final externalLocal = Directory(p.join(tempDir.path, 'external_local'))..createSync();
      final comicFolder = Directory(p.join(externalLocal.path, 'comic_ext'))..createSync();
      File(p.join(comicFolder.path, '001.jpg')).writeAsStringSync('image bytes');

      final roots = StorageScanner.resolveScanRoots(
        dataPath: dataDir.path,
        cachePath: cacheDir.path,
        localPath: externalLocal.path,
      );

      expect(roots.length, 3);
      expect(roots.any((r) => r.path == StorageScanner.normalizePath(externalLocal.path)), isTrue);

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          localPath: externalLocal.path,
          runInIsolate: false,
        ),
      );

      final localItem = snapshot.classifiedItems['local_comics'];
      expect(localItem, isNotNull);
      expect(localItem!.totalBytes, greaterThan(0));
      expect(localItem.subDetails.any((s) => s.name == 'comic_ext'), isTrue);
    });

    // Test 3: Symlinks not followed (followLinks: false)
    test('3. 符号链接不跟随测试（followLinks: false）', () async {
      final externalLargeDir = Directory(p.join(tempDir.path, 'ext_large'))..createSync();
      final largeFile = File(p.join(externalLargeDir.path, 'large.bin'));
      largeFile.writeAsBytesSync(List.filled(100 * 1024, 0xAA)); // 100KB

      // Create symlink inside dataDir pointing to largeFile
      final link = Link(p.join(dataDir.path, 'link_to_large.bin'));
      try {
        link.createSync(largeFile.path);
      } on FileSystemException {
        // Skip link creation if OS/permission forbids symlinks
        return;
      }

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      // Large file bytes must not be included
      expect(snapshot.totalSuccessfulBytes, lessThan(100 * 1024));
    });

    // Test 4: Partial read failure and partial status
    test('4. 局部读取失败与 partial 状态测试', () async {
      File(p.join(dataDir.path, 'normal.txt')).writeAsStringSync('normal file');
      File(p.join(dataDir.path, 'unreadable_test.txt')).writeAsStringSync('secret file');

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
          simulateReadErrorHook: (path) => path.contains('unreadable_test'),
        ),
      );

      expect(snapshot.status, StorageScanStatus.partial);
      expect(snapshot.errorCount, greaterThan(0));
      expect(snapshot.scanErrors.isNotEmpty, isTrue);
      expect(snapshot.isPhysicallyConserved, isTrue);
    });

    // Test 5: Unclassified files collection
    test('5. 未归类文件完整归集测试', () async {
      final legacyFile = File(p.join(dataDir.path, 'legacy.bin'))..writeAsStringSync('legacy binary');
      final backupFile = File(p.join(dataDir.path, 'appdata.json.bak'))..writeAsStringSync('backup data');

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      expect(snapshot.unclassifiedFiles.length, 2);
      expect(
        snapshot.unclassifiedFiles.any((f) => f.fullPath == StorageScanner.normalizePath(legacyFile.path)),
        isTrue,
      );
      expect(
        snapshot.unclassifiedFiles.any((f) => f.fullPath == StorageScanner.normalizePath(backupFile.path)),
        isTrue,
      );
    });

    // Test 6: Unclassified directory rollup without double counting
    test('6. 未归类目录树形汇总不重计测试', () async {
      final subFolder = Directory(p.join(dataDir.path, 'unknown_dir'))..createSync();
      File(p.join(subFolder.path, 'file1.dat')).writeAsBytesSync([1, 2, 3]);
      File(p.join(subFolder.path, 'file2.dat')).writeAsBytesSync([4, 5, 6, 7]);
      Directory(p.join(dataDir.path, 'empty_dir')).createSync();

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final rollup = snapshot.unclassifiedRollup;
      final targetRollup = rollup.firstWhere(
        (r) => r.directoryPath == StorageScanner.normalizePath(subFolder.path),
      );

      expect(targetRollup.fileCount, 2);
      expect(targetRollup.derivedTotalBytes, 7); // 3 + 4 bytes
      expect(snapshot.isPhysicallyConserved, isTrue);
    });

    // Test 7: SQLite companion files merging
    test('7. SQLite 精确伴生文件合并计量测试', () async {
      File(p.join(dataDir.path, 'local.db')).writeAsBytesSync(List.filled(10240, 0));
      File(p.join(dataDir.path, 'local.db-wal')).writeAsBytesSync(List.filled(4096, 0));
      File(p.join(dataDir.path, 'local.db-shm')).writeAsBytesSync(List.filled(2048, 0));
      File(p.join(dataDir.path, 'local.db-journal')).writeAsBytesSync(List.filled(1024, 0));

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final item = snapshot.classifiedItems['local.db'];
      expect(item, isNotNull);
      expect(item!.totalBytes, 10240 + 4096 + 2048 + 1024);
      expect(item.fileCount, 4);
      expect(item.dbGroup?.mainDbExists, isTrue);
      expect(item.dbGroup?.companionFiles.length, 3);
    });

    // Test 8: Orphan companion file & anomaly flag
    test('8. 孤立伴生文件保留计量与异常标示测试', () async {
      File(p.join(dataDir.path, 'events.db-wal')).writeAsBytesSync(List.filled(4096, 0));
      // Notice: events.db main file is intentionally omitted!

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final item = snapshot.classifiedItems['events.db'];
      expect(item, isNotNull);
      expect(item!.totalBytes, 4096);
      expect(item.fileCount, 1);
      expect(item.dbGroup?.mainDbExists, isFalse);
      expect(item.dbGroup?.isAnomalous, isTrue);
    });

    // Test 9: Unknown db and backup files isolation
    test('9. 未知 .db 与假备份文件隔离测试', () async {
      File(p.join(dataDir.path, 'local.db_backup')).writeAsBytesSync([1, 2, 3]);
      File(p.join(dataDir.path, 'local.db.old')).writeAsBytesSync([4, 5]);
      File(p.join(dataDir.path, 'custom.db')).writeAsBytesSync([6, 7, 8]);

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final localDb = snapshot.classifiedItems['local.db'];
      expect(localDb!.totalBytes, 0);

      expect(snapshot.unclassifiedFiles.length, 3);
      expect(
        snapshot.unclassifiedFiles.any((f) => f.fullPath.endsWith('local.db_backup')),
        isTrue,
      );
      expect(
        snapshot.unclassifiedFiles.any((f) => f.fullPath.endsWith('local.db.old')),
        isTrue,
      );
      expect(
        snapshot.unclassifiedFiles.any((f) => f.fullPath.endsWith('custom.db')),
        isTrue,
      );
    });

    // Test 10: cache.db unique attribution & single accounting
    test('10. cache.db 唯一归属校验测试', () async {
      final imgCacheDir = Directory(p.join(cacheDir.path, 'cache', '0'))..createSync(recursive: true);
      File(p.join(imgCacheDir.path, 'thumb.jpg')).writeAsBytesSync(List.filled(1000, 0));
      File(p.join(dataDir.path, 'cache.db')).writeAsBytesSync(List.filled(2000, 0));

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final netCache = snapshot.classifiedItems['network_image_cache'];
      expect(netCache, isNotNull);
      expect(netCache!.totalBytes, 3000);
      expect(netCache.fileCount, 2);
      expect(netCache.dbGroup?.mainDbBytes, 2000);

      // Verify physical conservation: cache.db is NOT counted twice!
      expect(snapshot.totalSuccessfulBytes, 3000);
      expect(snapshot.isPhysicallyConserved, isTrue);
    });

    // Test 11: Loose files in local comics root directory
    test('11. 本地漫画与背景根目录散落文件测试', () async {
      final comicSub = Directory(p.join(localDir.path, 'comicA'))..createSync();
      File(p.join(comicSub.path, 'page1.jpg')).writeAsBytesSync(List.filled(500, 0));
      File(p.join(localDir.path, '.nomedia')).writeAsBytesSync([]);
      File(p.join(localDir.path, 'readme.txt')).writeAsBytesSync(List.filled(100, 0));

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          localPath: localDir.path,
          runInIsolate: false,
        ),
      );

      final localComics = snapshot.classifiedItems['local_comics'];
      expect(localComics, isNotNull);
      expect(localComics!.totalBytes, 600);
      expect(localComics.fileCount, 3);

      final looseDetail = localComics.subDetails.firstWhere((s) => s.isRootLooseFiles);
      expect(looseDetail.name, '[根目录散落文件]');
      expect(looseDetail.bytes, 100);
      expect(looseDetail.fileCount, 2);
    });

    // Test 12: Sub-details sum equals item totalBytes
    test('12. 分类内部明细之和与分类总占用一致性测试', () async {
      // Setup local comics
      final comicA = Directory(p.join(localDir.path, 'A'))..createSync();
      final comicB = Directory(p.join(localDir.path, 'B'))..createSync();
      File(p.join(comicA.path, '1.jpg')).writeAsBytesSync(List.filled(300, 0));
      File(p.join(comicB.path, '2.jpg')).writeAsBytesSync(List.filled(450, 0));
      File(p.join(localDir.path, 'loose.txt')).writeAsBytesSync(List.filled(50, 0));

      // Setup custom backgrounds
      final bgDir = Directory(p.join(dataDir.path, 'custom_backgrounds'))..createSync();
      final bgSub = Directory(p.join(bgDir.path, '123'))..createSync();
      File(p.join(bgSub.path, 'bg.jpg')).writeAsBytesSync(List.filled(800, 0));
      File(p.join(bgDir.path, 'loose_bg.jpg')).writeAsBytesSync(List.filled(200, 0));

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          localPath: localDir.path,
          runInIsolate: false,
        ),
      );

      final localComics = snapshot.classifiedItems['local_comics']!;
      final localDetailSum = localComics.subDetails.fold<int>(0, (sum, d) => sum + d.bytes);
      expect(localDetailSum, localComics.totalBytes);

      final customBg = snapshot.classifiedItems['custom_backgrounds']!;
      final bgDetailSum = customBg.subDetails.fold<int>(0, (sum, d) => sum + d.bytes);
      expect(bgDetailSum, customBg.totalBytes);
    });

    // Test 13: Physical count vs DB record count separation and degradation
    test('13. 物理文件数与数据库记录数分离与降级测试', () async {
      final imgFavDir = Directory(p.join(cacheDir.path, 'image_favorites'))..createSync();
      for (int i = 0; i < 10; i++) {
        File(p.join(imgFavDir.path, 'fav_$i.jpg')).writeAsBytesSync(List.filled(100, 0));
      }

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          runInIsolate: false,
        ),
      );

      final enriched = StorageManager.enrichSnapshot(snapshot);
      final imgFav = enriched.classifiedItems['image_favorites_media'];

      expect(imgFav, isNotNull);
      expect(imgFav!.fileCount, 10);
      expect(imgFav.totalBytes, 1000);
      expect(imgFav.dbRecordCount, isNull);
      expect(imgFav.dbRecordCountUnavailableReason, contains('并发安全'));
    });

    // Test 14: Global physical conservation invariant
    test('14. 全局物理守恒断言测试', () async {
      // Add files across multiple categories
      File(p.join(dataDir.path, 'local.db')).writeAsBytesSync(List.filled(2048, 0));
      File(p.join(dataDir.path, 'appdata.json')).writeAsBytesSync(List.filled(512, 0));
      File(p.join(dataDir.path, 'random_unclassified.xyz')).writeAsBytesSync(List.filled(1234, 0));

      final tabDir = Directory(p.join(cacheDir.path, 'tab_list_cache'))..createSync();
      File(p.join(tabDir.path, 'tab1.json')).writeAsBytesSync(List.filled(300, 0));

      final snapshot = await StorageScanner.scan(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          localPath: localDir.path,
          runInIsolate: false,
        ),
      );

      expect(snapshot.isPhysicallyConserved, isTrue);
      final classifiedSum = snapshot.classifiedItems.values.fold<int>(0, (s, i) => s + i.totalBytes);
      final unclassifiedSum = snapshot.unclassifiedFiles.fold<int>(0, (s, f) => s + f.bytes);
      expect(snapshot.totalSuccessfulBytes, classifiedSum + unclassifiedSum);
    });
  });

  group('Storage Manager Batch 1 Safe Cleaning Tests (iOS Priority P0)', () {
    late Directory tempDir;
    late Directory dataDir;
    late Directory cacheDir;
    late Directory localDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_clean_test_');
      dataDir = Directory(p.join(tempDir.path, 'data'))..createSync(recursive: true);
      cacheDir = Directory(p.join(tempDir.path, 'cache_root'))..createSync(recursive: true);
      localDir = Directory(p.join(tempDir.path, 'local_comics'))..createSync(recursive: true);

      App.dataPath = dataDir.path;
      App.cachePath = cacheDir.path;
      App.isInitialized = true;
      CacheManager.instance = null;
      TabListCacheStore.instance = null;
    });

    tearDown(() async {
      ActiveTaskTracker.resetAll();
      try {
        await Log.clearDisk();
      } catch (_) {}
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('B1-1: network_image_cache 清理与 cache.db 同步', () async {
      final cacheManager = CacheManager();
      await cacheManager.writeCache('key_img1', [1, 2, 3, 4, 5]);
      await cacheManager.writeCache('key_img2', [6, 7, 8, 9, 10, 11]);

      final cacheFilesDir = Directory(p.join(cacheDir.path, 'cache'));
      expect(cacheFilesDir.existsSync(), isTrue);

      final result = await StorageManager().cleanNetworkImageCache();

      expect(result.success, isTrue);
      expect(result.freedBytes, greaterThan(0));
      expect(result.freedFiles, 2);

      // Verify files in cache dir deleted
      final remainingFiles = cacheFilesDir.listSync(recursive: true).whereType<File>();
      expect(remainingFiles.isEmpty, isTrue);

      // Verify cache.db records cleared
      expect(await cacheManager.findCache('key_img1'), isNull);
      expect(await cacheManager.findCache('key_img2'), isNull);
    });

    test('B1-2: tab_list_cache 清理与重新生成能力', () async {
      final tabDir = Directory(p.join(cacheDir.path, 'tab_list_cache'))..createSync(recursive: true);
      File(p.join(tabDir.path, 'entry1.json')).writeAsStringSync('{"page": 1}');
      File(p.join(tabDir.path, 'entry2.json')).writeAsStringSync('{"page": 2}');

      final result = await StorageManager().cleanTabListCache();

      expect(result.success, isTrue);
      expect(result.freedBytes, greaterThan(0));
      expect(result.freedFiles, 2);

      // Verify tab list cache directory is empty
      final remaining = tabDir.listSync().whereType<File>();
      expect(remaining.isEmpty, isTrue);

      // Verify cache can safely regenerate / store entries again
      final store = TabListCacheStore.instance;
      expect(store, isNotNull);
    });

    test('B1-3: temp_transfer_files 清理且严格保留 image_favorites 与 local_comics', () async {
      // Create temp transfer files
      final zip = File(p.join(dataDir.path, 'archive_downloading.zip'))..writeAsStringSync('zip content');
      final cbzImport = Directory(p.join(cacheDir.path, 'cbz_import'))..createSync(recursive: true);
      File(p.join(cbzImport.path, 'import.jpg')).writeAsStringSync('import page');
      final tempData = Directory(p.join(cacheDir.path, 'temp_data'))..createSync(recursive: true);
      File(p.join(tempData.path, 'export.json')).writeAsStringSync('export data');
      final veneraFile = File(p.join(cacheDir.path, '123456.venera'))..writeAsStringSync('venera pkg');
      veneraFile.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 10)));

      // Create protected user assets (MUST NOT BE TOUCHED!)
      final imgFavDir = Directory(p.join(cacheDir.path, 'image_favorites'))..createSync(recursive: true);
      final favOriginal = File(p.join(imgFavDir.path, 'fav_original.jpg'))..writeAsStringSync('PROTECTED FAVORITE');
      final localComicSub = Directory(p.join(localDir.path, 'comic1'))..createSync(recursive: true);
      final comicFile = File(p.join(localComicSub.path, '001.jpg'))..writeAsStringSync('PROTECTED COMIC');

      final result = await StorageManager().cleanTempTransferFiles();

      expect(result.success, isTrue);
      expect(result.freedBytes, greaterThan(0));

      // Temp transfer files must be deleted
      expect(zip.existsSync(), isFalse);
      expect(cbzImport.existsSync(), isFalse);
      expect(tempData.existsSync(), isFalse);
      expect(veneraFile.existsSync(), isFalse);

      // CRITICAL: User assets MUST remain intact!
      expect(favOriginal.existsSync(), isTrue);
      expect(comicFile.existsSync(), isTrue);
      expect(favOriginal.readAsStringSync(), 'PROTECTED FAVORITE');
      expect(comicFile.readAsStringSync(), 'PROTECTED COMIC');
    });

    test('B1-4: log_files 磁盘文件安全截断与重写能力', () async {
      Log.info('TestTitle', 'Initial test log content');
      await Log.flush();
      final logFile = Log.getLogFile();
      expect(logFile, isNotNull);
      expect(logFile!.existsSync(), isTrue);
      expect(logFile.lengthSync(), greaterThan(0));

      final result = await StorageManager().cleanLogFiles();

      expect(result.success, isTrue);
      expect(result.freedBytes, greaterThan(0));

      // File should be truncated to 0 bytes
      expect(logFile.lengthSync(), 0);

      // Verify Log can continue writing after clear
      Log.warning('AfterClear', 'New log after clear');
      await Log.flush();
      expect(logFile.lengthSync(), greaterThan(0));
    });

    test('B1-5: 幂等性与重复清理安全测试', () async {
      // First clean to empty
      await StorageManager().cleanNetworkImageCache();
      await StorageManager().cleanTabListCache();
      await StorageManager().cleanTempTransferFiles();
      await StorageManager().cleanLogFiles();

      // Second clean when already empty: must not throw, must report 0 freed
      final r1 = await StorageManager().cleanNetworkImageCache();
      final r2 = await StorageManager().cleanTabListCache();
      final r3 = await StorageManager().cleanTempTransferFiles();
      final r4 = await StorageManager().cleanLogFiles();

      expect(r1.success, isTrue);
      expect(r1.freedBytes, 0);
      expect(r2.success, isTrue);
      expect(r2.freedBytes, 0);
      expect(r3.success, isTrue);
      expect(r3.freedBytes, 0);
      expect(r4.success, isTrue);
      expect(r4.freedBytes, 0);
    });

    test('B1-6: Log.clearDisk() 并发写入安全测试', () async {
      Log.info('ConcurrentTest', 'Pre-clear log entry');
      await Log.flush();

      // Start asynchronous clear
      final clearFuture = Log.clearDisk();

      // Concurrently add new logs during clear
      Log.info('ConcurrentDuring', 'Log added while clearDisk is in-flight');
      Log.warning('ConcurrentDuring', 'Second log added while clearDisk is in-flight');

      // Await clear completion: must not throw StateError or conflict
      await clearFuture;

      final logFile = Log.getLogFile();
      expect(logFile, isNotNull);
      expect(logFile!.existsSync(), isTrue);

      // Subsequent log writes after clear must succeed and write to disk
      Log.error('ConcurrentAfter', 'Log written after clear finishes');
      await Log.flush();
      expect(logFile.lengthSync(), greaterThan(0));
    });

    test('B1-7: Log.clearDisk() 重复与并发清理去重测试', () async {
      Log.info('DupTest', 'Log before duplicate clear');
      await Log.flush();

      // Launch two concurrent clearDisk calls
      final f1 = Log.clearDisk();
      final f2 = Log.clearDisk();

      // Both must complete cleanly without re-entrancy error
      await Future.wait([f1, f2]);

      final logFile = Log.getLogFile();
      expect(logFile!.lengthSync(), 0);
    });

    test('B1-8: Log.clearDisk() 截断失败返回明确错误测试', () async {
      // Delete data directory to induce file truncation error
      final logFile = Log.getLogFile();
      expect(logFile, isNotNull);
      
      // Point App.dataPath to a non-existent read-only path to force failure
      final realDataPath = App.dataPath;
      App.dataPath = '/sys/venera_non_writable_test_path';
      
      final result = await StorageManager().cleanLogFiles();
      // Restore path
      App.dataPath = realDataPath;

      expect(result.categoryId, 'log_files');
      // When log file doesn't exist or cannot be accessed, expectedBytes is 0
      expect(result.freedBytes, 0);
    });

    test('B1-9: 正在运行的 CBZ 导入与导出保护测试', () async {
      final cbzImport = Directory(p.join(cacheDir.path, 'cbz_import'))..createSync(recursive: true);
      File(p.join(cbzImport.path, 'active_import.jpg')).writeAsStringSync('in flight import');

      final cbzExport = Directory(p.join(cacheDir.path, 'cbz_export'))..createSync(recursive: true);
      File(p.join(cbzExport.path, 'active_export.jpg')).writeAsStringSync('in flight export');

      // Simulate active CBZ operations
      ActiveTaskTracker.startCbzImport();
      ActiveTaskTracker.startCbzExport();

      final inFlightResult = await StorageManager().cleanTempTransferFiles();
      expect(inFlightResult.success, isTrue);
      expect(inFlightResult.freedFiles, 0);

      // MUST NOT be cleaned while tasks are in-flight!
      expect(cbzImport.existsSync(), isTrue);
      expect(cbzExport.existsSync(), isTrue);
      expect(File(p.join(cbzImport.path, 'active_import.jpg')).existsSync(), isTrue);
      expect(File(p.join(cbzExport.path, 'active_export.jpg')).existsSync(), isTrue);

      // Once tasks finish, clean will delete them
      ActiveTaskTracker.endCbzImport();
      ActiveTaskTracker.endCbzExport();

      final cleanResult = await StorageManager().cleanTempTransferFiles();
      expect(cleanResult.success, isTrue);
      expect(cbzImport.existsSync(), isFalse);
      expect(cbzExport.existsSync(), isFalse);
    });

    test('B1-10: 正在运行的漫画批量导出与压缩包保护测试', () async {
      final comicsExportDir = Directory(p.join(cacheDir.path, 'comics_export'))..createSync(recursive: true);
      File(p.join(comicsExportDir.path, 'comic_01.cbz')).writeAsStringSync('exporting comic');
      final exportZip = File(p.join(cacheDir.path, 'comics_export.zip'))..writeAsStringSync('exporting zip');

      // Simulate active comics export
      ActiveTaskTracker.startComicsExport();

      await StorageManager().cleanTempTransferFiles();

      // Protected while export is active
      expect(comicsExportDir.existsSync(), isTrue);
      expect(exportZip.existsSync(), isTrue);

      ActiveTaskTracker.endComicsExport();
      exportZip.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 10)));

      await StorageManager().cleanTempTransferFiles();
      expect(comicsExportDir.existsSync(), isFalse);
      expect(exportZip.existsSync(), isFalse);
    });

    test('B1-11: 正在运行的 AppData 传输与近期 .venera 备份保护测试', () async {
      final tempData = Directory(p.join(cacheDir.path, 'temp_data'))..createSync(recursive: true);
      File(p.join(tempData.path, 'sync.db')).writeAsStringSync('syncing db');
      final recentVenera = File(p.join(cacheDir.path, '999999.venera'))..writeAsStringSync('fresh backup');

      // Simulate active app data transfer
      ActiveTaskTracker.startAppDataTransfer();

      await StorageManager().cleanTempTransferFiles();

      expect(tempData.existsSync(), isTrue);
      expect(recentVenera.existsSync(), isTrue);

      ActiveTaskTracker.endAppDataTransfer();

      // Even when transfer ends, recent file (< 5 mins) is still protected
      await StorageManager().cleanTempTransferFiles();
      expect(tempData.existsSync(), isFalse);
      expect(recentVenera.existsSync(), isTrue); // Protected by age guard

      // Once older than 5 mins, safe to reclaim
      recentVenera.setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 10)));
      await StorageManager().cleanTempTransferFiles();
      expect(recentVenera.existsSync(), isFalse);
    });

    test('B1-12: selected_directory 活动与近期使用保护测试', () async {
      final selDir = Directory(p.join(cacheDir.path, 'selected_directory'))..createSync(recursive: true);
      File(p.join(selDir.path, 'picked_comic.cbz')).writeAsStringSync('picked file');

      // 1. Freshly created (< 24 hours): MUST NOT be deleted
      await StorageManager().cleanTempTransferFiles();
      expect(selDir.existsSync(), isTrue);
      expect(File(p.join(selDir.path, 'picked_comic.cbz')).existsSync(), isTrue);

      // 2. Expired (> 24 hours): safe to clean
      Process.runSync('touch', ['-d', '2 days ago', selDir.path]);
      await StorageManager().cleanTempTransferFiles();
      expect(selDir.existsSync(), isFalse);
    });
  });

  group('Storage Manager iOS Full Container Scan Tests', () {
    late Directory containerDir;
    late Directory docsDir;
    late Directory libDir;
    late Directory dataDir;
    late Directory cacheDir;
    late Directory tmpDir;
    late Directory externalLocalDir;

    setUp(() {
      containerDir = Directory.systemTemp.createTempSync('venera_ios_container_test_');
      docsDir = Directory(p.join(containerDir.path, 'Documents'))..createSync(recursive: true);
      libDir = Directory(p.join(containerDir.path, 'Library'))..createSync(recursive: true);
      dataDir = Directory(p.join(libDir.path, 'Application Support'))..createSync(recursive: true);
      cacheDir = Directory(p.join(libDir.path, 'Caches'))..createSync(recursive: true);
      tmpDir = Directory(p.join(containerDir.path, 'tmp'))..createSync(recursive: true);
      externalLocalDir = Directory.systemTemp.createTempSync('venera_external_local_test_');
    });

    tearDown(() {
      if (containerDir.existsSync()) {
        containerDir.deleteSync(recursive: true);
      }
      if (externalLocalDir.existsSync()) {
        externalLocalDir.deleteSync(recursive: true);
      }
    });

    test('iOS-1: 父子扫描根去重（Documents、Library、tmp 吸收子目录，外部 localPath 独立保留）', () {
      final internalLocalDir = Directory(p.join(docsDir.path, 'local'))..createSync();

      // Case A: internal localPath (Documents/local)
      final internalRoots = StorageScanner.resolveScanRoots(
        dataPath: dataDir.path,
        cachePath: cacheDir.path,
        documentsPath: docsDir.path,
        temporaryPath: tmpDir.path,
        localPath: internalLocalDir.path,
        isIOS: true,
      );

      // Should only contain Documents, Library, tmp; local, dataPath, cachePath absorbed
      expect(internalRoots.length, 3);
      expect(internalRoots.map((r) => r.path).toSet(), {
        StorageScanner.normalizePath(docsDir.path),
        StorageScanner.normalizePath(libDir.path),
        StorageScanner.normalizePath(tmpDir.path),
      });

      // Case B: external localPath
      final externalRoots = StorageScanner.resolveScanRoots(
        dataPath: dataDir.path,
        cachePath: cacheDir.path,
        documentsPath: docsDir.path,
        temporaryPath: tmpDir.path,
        localPath: externalLocalDir.path,
        isIOS: true,
      );

      expect(externalRoots.length, 4);
      expect(externalRoots.map((r) => r.path).toSet(), {
        StorageScanner.normalizePath(docsDir.path),
        StorageScanner.normalizePath(libDir.path),
        StorageScanner.normalizePath(tmpDir.path),
        StorageScanner.normalizePath(externalLocalDir.path),
      });
    });

    test('iOS-2: Library 局部降级测试（若 Library 三重校验失败，仅降级 Library，保留 Documents 和 tmp）', () {
      // Create a fake dataPath where parent is NOT named 'Library'
      final nonLibParent = Directory.systemTemp.createTempSync('venera_non_lib_');
      final fakeDataDir = Directory(p.join(nonLibParent.path, 'AppData'))..createSync(recursive: true);
      final fakeCacheDir = Directory(p.join(nonLibParent.path, 'Cache'))..createSync(recursive: true);

      final roots = StorageScanner.resolveScanRoots(
        dataPath: fakeDataDir.path,
        cachePath: fakeCacheDir.path,
        documentsPath: docsDir.path,
        temporaryPath: tmpDir.path,
        isIOS: true,
      );

      // Documents and tmp must be preserved, Library degraded to dataPath + cachePath
      expect(roots.length, 4);
      expect(roots.map((r) => r.path).toSet(), {
        StorageScanner.normalizePath(docsDir.path),
        StorageScanner.normalizePath(fakeDataDir.path),
        StorageScanner.normalizePath(fakeCacheDir.path),
        StorageScanner.normalizePath(tmpDir.path),
      });

      nonLibParent.deleteSync(recursive: true);
    });

    test('iOS-3: P1 ~ P19 First-Match 精确归类与业务分类保持测试', () {
      final internalLocalDir = Directory(p.join(docsDir.path, 'local'))..createSync();

      // P1: SQLite DB
      File(p.join(dataDir.path, 'local.db')).writeAsStringSync('dummy local db');
      File(p.join(dataDir.path, 'local.db-wal')).writeAsStringSync('wal log');

      // P2: Local Comics
      final comicDir = Directory(p.join(internalLocalDir.path, 'comic_abc'))..createSync(recursive: true);
      File(p.join(comicDir.path, '01.jpg')).writeAsStringSync('comic page 1');

      // P3: Custom Backgrounds
      final bgDir = Directory(p.join(dataDir.path, 'custom_backgrounds', 'c1'))..createSync(recursive: true);
      File(p.join(bgDir.path, 'bg.png')).writeAsStringSync('bg image');

      // P4: Image Favorites Media
      final imgFavDir = Directory(p.join(cacheDir.path, 'image_favorites'))..createSync(recursive: true);
      File(p.join(imgFavDir.path, 'fav1.png')).writeAsStringSync('fav image');

      // P5: Favorite Covers
      final favCoverDir = Directory(p.join(dataDir.path, 'favorite_cover'))..createSync(recursive: true);
      File(p.join(favCoverDir.path, 'cover1.jpg')).writeAsStringSync('cover image');

      // P6: Comic Sources
      final sourceDir = Directory(p.join(dataDir.path, 'comic_source'))..createSync(recursive: true);
      File(p.join(sourceDir.path, 'src.js')).writeAsStringSync('source code');

      // P7: Tab List Cache
      final tabDir = Directory(p.join(cacheDir.path, 'tab_list_cache'))..createSync(recursive: true);
      File(p.join(tabDir.path, 'tabs.json')).writeAsStringSync('tabs data');

      // P8: Webview Runtime (Desktop)
      final webviewDir = Directory(p.join(dataDir.path, 'webview'))..createSync(recursive: true);
      File(p.join(webviewDir.path, 'lib.dll')).writeAsStringSync('webview dll');

      // P9: Temp Transfer
      final transferDir = Directory(p.join(cacheDir.path, 'cbz_import'))..createSync(recursive: true);
      File(p.join(transferDir.path, 'temp.cbz')).writeAsStringSync('temp import');

      // P10: Log Files
      File(p.join(dataDir.path, 'logs.txt')).writeAsStringSync('logs text');

      // P11: Network Image Cache
      final netCacheDir = Directory(p.join(cacheDir.path, 'cache'))..createSync(recursive: true);
      File(p.join(netCacheDir.path, 'cached.img')).writeAsStringSync('cached image data');

      // P12: App Config
      File(p.join(dataDir.path, 'appdata.json')).writeAsStringSync('{}');

      // P13: iOS Documents/Inbox
      final inboxDir = Directory(p.join(docsDir.path, 'Inbox'))..createSync(recursive: true);
      File(p.join(inboxDir.path, 'airdrop_manga.cbz')).writeAsStringSync('airdrop file content');

      // P14: iOS Documents User Files
      File(p.join(docsDir.path, 'imported_manual.zip')).writeAsStringSync('zip in docs root');

      // P15: iOS WebKit Data
      final webkitDir = Directory(p.join(libDir.path, 'WebKit', 'WebsiteData'))..createSync(recursive: true);
      File(p.join(webkitDir.path, 'localstorage.db')).writeAsStringSync('webkit storage');

      // P16: iOS HTTPStorages
      final httpDir = Directory(p.join(libDir.path, 'HTTPStorages'))..createSync(recursive: true);
      File(p.join(httpDir.path, 'net.sqlite')).writeAsStringSync('http storage');

      // P17: iOS Preferences
      final prefDir = Directory(p.join(libDir.path, 'Preferences'))..createSync(recursive: true);
      File(p.join(prefDir.path, 'com.venera.app.plist')).writeAsStringSync('plist content');

      // P18: iOS tmp
      File(p.join(tmpDir.path, 'share_tmp.dat')).writeAsStringSync('tmp share file');

      // P19: Unclassified Files
      final splashDir = Directory(p.join(libDir.path, 'SplashBoard'))..createSync(recursive: true);
      File(p.join(splashDir.path, 'snap.png')).writeAsStringSync('snapshot image');

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          documentsPath: docsDir.path,
          temporaryPath: tmpDir.path,
          localPath: internalLocalDir.path,
          isIOS: true,
          runInIsolate: false,
        ),
      );

      // Assert each category matches precisely
      expect(snapshot.classifiedItems['local.db']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['local_comics']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['custom_backgrounds']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['image_favorites_media']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['favorite_covers']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['comic_sources_and_credentials']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['tab_list_cache']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['webview_runtime']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['temp_transfer_files']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['log_files']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['network_image_cache']!.totalBytes, greaterThan(0));
      expect(snapshot.classifiedItems['app_configuration']!.totalBytes, greaterThan(0));

      // Assert new iOS categories
      expect(snapshot.classifiedItems['ios_inbox']!.totalBytes, File(p.join(inboxDir.path, 'airdrop_manga.cbz')).lengthSync());
      expect(snapshot.classifiedItems['ios_documents_user_files']!.totalBytes, File(p.join(docsDir.path, 'imported_manual.zip')).lengthSync());
      expect(snapshot.classifiedItems['ios_webkit_data']!.totalBytes, File(p.join(webkitDir.path, 'localstorage.db')).lengthSync());
      expect(snapshot.classifiedItems['ios_http_storages']!.totalBytes, File(p.join(httpDir.path, 'net.sqlite')).lengthSync());
      expect(snapshot.classifiedItems['ios_preferences']!.totalBytes, File(p.join(prefDir.path, 'com.venera.app.plist')).lengthSync());
      expect(snapshot.classifiedItems['ios_tmp_files']!.totalBytes, File(p.join(tmpDir.path, 'share_tmp.dat')).lengthSync());

      // Assert unclassified
      expect(snapshot.unclassifiedFiles.length, 1);
      expect(snapshot.unclassifiedFiles.first.fullPath, File(p.join(splashDir.path, 'snap.png')).path);

      // Global Physical Conservation
      expect(snapshot.isPhysicallyConserved, isTrue);
    });

    test('iOS-4: 目录层级展开与防卡顿数据结构测试', () {
      final docSub = Directory(p.join(docsDir.path, 'my_manga_folder'))..createSync(recursive: true);
      File(p.join(docSub.path, 'small.cbz')).writeAsStringSync('small'); // 5 bytes
      File(p.join(docSub.path, 'large.cbz')).writeAsStringSync('large file content'); // 18 bytes

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          documentsPath: docsDir.path,
          temporaryPath: tmpDir.path,
          isIOS: true,
          runInIsolate: false,
        ),
      );

      final docItem = snapshot.classifiedItems['ios_documents_user_files'];
      expect(docItem, isNotNull);
      expect(docItem!.directoryRollups.isNotEmpty, isTrue);

      final rollup = docItem.directoryRollups.firstWhere((r) => r.directoryPath == docSub.path);
      expect(rollup.fileCount, 2);
      expect(rollup.files.length, 2);
      expect(rollup.derivedTotalBytes, 23);

      // 验证按文件实际大小降序排列
      expect(rollup.files.first.relativePath, contains('large.cbz'));
      expect(rollup.files.first.bytes, 18);
      expect(rollup.files.last.relativePath, contains('small.cbz'));
      expect(rollup.files.last.bytes, 5);
    });

    test('iOS-5: 顶层目录派生容量汇总与容器内外严格分账测试', () {
      // 1. Files inside container
      File(p.join(docsDir.path, 'file1.txt')).writeAsStringSync('12345'); // 5 bytes
      File(p.join(dataDir.path, 'file2.txt')).writeAsStringSync('1234567890'); // 10 bytes
      File(p.join(tmpDir.path, 'file3.txt')).writeAsStringSync('123'); // 3 bytes

      // 2. Files in external localPath
      File(p.join(externalLocalDir.path, 'external_comic.jpg')).writeAsStringSync('external file bytes'); // 19 bytes

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          documentsPath: docsDir.path,
          temporaryPath: tmpDir.path,
          localPath: externalLocalDir.path,
          isIOS: true,
          runInIsolate: false,
        ),
      );

      // (1) 容器内部字节数正确：5 (docs) + 10 (data) + 3 (tmp) = 18 bytes
      expect(snapshot.containerTotalBytes, 18);

      // (2) 外部目录字节数正确：19 bytes
      expect(snapshot.externalTotalBytes, 19);

      // (3) 外部目录未混入容器内部总量
      expect(snapshot.containerTotalBytes, isNot(equals(snapshot.totalSuccessfulBytes)));
      expect(snapshot.containerTotalBytes + snapshot.externalTotalBytes, equals(snapshot.totalSuccessfulBytes));
      expect(snapshot.totalSuccessfulBytes, 37);

      // (4) 分类总和与总扫描字节数一致（全局物理守恒）
      final classifiedSum = snapshot.classifiedItems.values.fold<int>(0, (s, i) => s + i.totalBytes);
      final unclassifiedSum = snapshot.unclassifiedFiles.fold<int>(0, (s, f) => s + f.bytes);
      expect(classifiedSum + unclassifiedSum, equals(snapshot.totalSuccessfulBytes));
      expect(snapshot.isPhysicallyConserved, isTrue);

      // (5) 不存在重复计数：顶层目录指标与总成功字节数/文件数完全一致
      expect(snapshot.topLevelMetrics.length, 4);
      final docsMetric = snapshot.topLevelMetrics.firstWhere((m) => m.key == 'documents');
      expect(docsMetric.bytes, 5);
      final libMetric = snapshot.topLevelMetrics.firstWhere((m) => m.key == 'library');
      expect(libMetric.bytes, 10);
      final tmpMetric = snapshot.topLevelMetrics.firstWhere((m) => m.key == 'tmp');
      expect(tmpMetric.bytes, 3);
      final extMetric = snapshot.topLevelMetrics.firstWhere((m) => m.key == 'external');
      expect(extMetric.bytes, 19);
      expect(extMetric.isExternal, isTrue);

      // 容器各顶层之和等于 containerTotalBytes，且不含外部存储
      expect(docsMetric.bytes + libMetric.bytes + tmpMetric.bytes, equals(snapshot.containerTotalBytes));
      expect(extMetric.bytes, equals(snapshot.externalTotalBytes));

      // 顶层汇总无重复计算
      final topLevelSum = snapshot.topLevelMetrics.fold<int>(0, (s, m) => s + m.bytes);
      expect(topLevelSum, equals(snapshot.totalSuccessfulBytes));
      expect(snapshot.totalSuccessfulFiles, 4);
      final topLevelFiles = snapshot.topLevelMetrics.fold<int>(0, (s, m) => s + m.fileCount);
      expect(topLevelFiles, equals(snapshot.totalSuccessfulFiles));
    });

    test('iOS-6: 局部读取错误触发 partial 状态测试', () {
      File(p.join(tmpDir.path, 'tmp_corrupted.bin')).writeAsStringSync('bad file');

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          documentsPath: docsDir.path,
          temporaryPath: tmpDir.path,
          isIOS: true,
          runInIsolate: false,
          simulateReadErrorHook: (path) => path.contains('tmp_corrupted.bin'),
        ),
      );

      expect(snapshot.status, StorageScanStatus.partial);
      expect(snapshot.errorCount, greaterThan(0));
      expect(snapshot.scanErrors.any((e) => e.contains('tmp_corrupted.bin')), isTrue);
    });

    test('iOS-7: 非 iOS 平台（isIOS: false）零回归测试', () {
      File(p.join(dataDir.path, 'local.db')).writeAsStringSync('local db');
      File(p.join(cacheDir.path, 'temp.txt')).writeAsStringSync('cache temp');
      File(p.join(docsDir.path, 'should_not_scan.txt')).writeAsStringSync('should not scan');

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataDir.path,
          cachePath: cacheDir.path,
          documentsPath: docsDir.path,
          temporaryPath: tmpDir.path,
          isIOS: false, // Non-iOS platform
          runInIsolate: false,
        ),
      );

      // When isIOS: false, documentsPath and tmpPath are not added to roots
      expect(snapshot.scanRoots.any((r) => r.path == StorageScanner.normalizePath(docsDir.path)), isFalse);
      expect(snapshot.scanRoots.any((r) => r.path == StorageScanner.normalizePath(tmpDir.path)), isFalse);
      expect(snapshot.totalSuccessfulFiles, 2);
      expect(snapshot.containerTotalBytes, snapshot.totalSuccessfulBytes);
      expect(snapshot.externalTotalBytes, 0);
    });
  });
}
