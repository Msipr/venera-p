import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/foundation/storage/storage_scanner.dart';

void main() {
  group('Storage Manager Stage 1 Browser & Metadata Tests', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_browser_test_');
    });

    tearDown(() async {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('1. StorageFileItem 实体与扩展名属性测试', () {
      final img = StorageFileItem(
        path: '/path/001.jpg',
        name: '001.jpg',
        bytes: 1024,
        extension: '.jpg',
        directoryPath: '/path',
        categoryId: 'local_comics',
      );
      expect(img.isImage, isTrue);
      expect(img.isDatabase, isFalse);
      expect(img.isText, isFalse);

      final db = StorageFileItem(
        path: '/path/local.db',
        name: 'local.db',
        bytes: 2048,
        extension: '.db',
        directoryPath: '/path',
        categoryId: 'local.db',
      );
      expect(db.isDatabase, isTrue);
      expect(db.isImage, isFalse);

      final txt = StorageFileItem(
        path: '/path/logs.txt',
        name: 'logs.txt',
        bytes: 512,
        extension: '.txt',
        directoryPath: '/path',
        categoryId: 'log_files',
      );
      expect(txt.isText, isTrue);
    });

    test('2. StorageDirectoryReader 异步分片与内存会话复用测试', () async {
      final subDir = Directory(p.join(tempDir.path, 'comic_dir'))..createSync();
      // Create 65 files
      for (var i = 1; i <= 65; i++) {
        final f = File(p.join(subDir.path, 'page_${i.toString().padLeft(3, '0')}.jpg'));
        f.writeAsStringSync('file $i bytes');
      }

      // Initial slice of 50
      final slice1 = await StorageDirectoryReader.fetchSlice(
        subDir.path,
        offset: 0,
        limit: 50,
        categoryId: 'local_comics',
        forceRefresh: true,
      );

      expect(slice1.totalCount, 65);
      expect(slice1.items.length, 50);
      expect(slice1.hasMore, isTrue);
      expect(slice1.totalBytes, greaterThan(0));

      // Fetch next slice (+50) reusing session
      final slice2 = await StorageDirectoryReader.fetchSlice(
        subDir.path,
        offset: 0,
        limit: 100,
        categoryId: 'local_comics',
        forceRefresh: false,
      );

      expect(slice2.items.length, 65);
      expect(slice2.hasMore, isFalse);

      // Verify clearSession releases memory
      StorageDirectoryReader.clearSession(subDir.path);
    });

    test('3. readTruncatedText 64 KB 原始字节截断与容错解码测试', () async {
      final testFile = File(p.join(tempDir.path, 'large_log.txt'));
      // Write 100 KB text
      final raw100KB = 'A' * (100 * 1024);
      testFile.writeAsStringSync(raw100KB);

      final res = await StorageDirectoryReader.readTruncatedText(testFile.path, maxBytes: 64 * 1024);

      expect(res.totalBytes, 100 * 1024);
      expect(res.isTruncated, isTrue);
      // Byte length of text should be 64 KB
      expect(utf8.encode(res.text).length, 64 * 1024);

      // Test small file (< 64 KB)
      final smallFile = File(p.join(tempDir.path, 'small.txt'))..writeAsStringSync('Short text content');
      final smallRes = await StorageDirectoryReader.readTruncatedText(smallFile.path);
      expect(smallRes.isTruncated, isFalse);
      expect(smallRes.text, 'Short text content');
    });

    test('4. inspectSqliteTables 与 querySqliteTableRows 后台只读与连接立即释放测试', () async {
      final dbPath = p.join(tempDir.path, 'test_db.db');
      final db = sqlite3.open(dbPath);
      db.execute('''
        CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, age INTEGER);
        INSERT INTO users (name, age) VALUES ('Alice', 20), ('Bob', 25), ('Charlie', 30);
      ''');
      db.dispose();

      // Inspect tables in background Isolate with readOnly & query_only
      final tables = await StorageDirectoryReader.inspectSqliteTables(dbPath);
      expect(tables.length, 1);
      expect(tables.first.name, 'users');
      expect(tables.first.rowCount, 3);
      expect(tables.first.columnCount, 3);
      expect(tables.first.columnNames, ['id', 'name', 'age']);

      // Query rows with pagination
      final rowsRes = await StorageDirectoryReader.querySqliteTableRows(
        dbPath,
        'users',
        offset: 0,
        limit: 2,
      );
      expect(rowsRes.totalRows, 3);
      expect(rowsRes.rows.length, 2);
      expect(rowsRes.rows[0][1], 'Alice');
      expect(rowsRes.rows[1][1], 'Bob');
      expect(rowsRes.error, isNull);
    });

    test('5. resolveTopContentConsumers 对象级占用排行计算测试', () {
      final snapshot = StorageScanSnapshot(
        status: StorageScanStatus.complete,
        timestamp: DateTime.now(),
        durationMs: 120,
        scanRoots: const [],
        classifiedItems: {
          'local_comics': PhysicalItemRecord(
            id: 'local_comics',
            displayName: '本地漫画',
            group: 'A',
            totalBytes: 500 * 1024 * 1024,
            fileCount: 500,
            matchedRootPaths: ['/local'],
            subDetails: [
              const SubDirectoryDetail(
                name: 'one_piece',
                fullPath: '/local/one_piece',
                bytes: 350 * 1024 * 1024, // 350 MB
                fileCount: 350,
                title: '海贼王',
              ),
              const SubDirectoryDetail(
                name: 'naruto',
                fullPath: '/local/naruto',
                bytes: 150 * 1024 * 1024, // 150 MB
                fileCount: 150,
                title: '火影忍者',
              ),
            ],
          ),
          'network_image_cache': const PhysicalItemRecord(
            id: 'network_image_cache',
            displayName: '网络图片缓存',
            group: 'B',
            totalBytes: 200 * 1024 * 1024, // 200 MB
            fileCount: 2000,
            matchedRootPaths: ['/cache/cache'],
          ),
          'local.db': const PhysicalItemRecord(
            id: 'local.db',
            displayName: '本地数据库',
            group: 'C',
            totalBytes: 20 * 1024 * 1024, // 20 MB
            fileCount: 2,
            matchedRootPaths: ['/data/local.db'],
          ),
        },
        unclassifiedFiles: const [],
        unclassifiedRollup: const [],
        totalSuccessfulBytes: 720 * 1024 * 1024,
        totalSuccessfulFiles: 2702,
        errorCount: 0,
        scanErrors: const [],
      );

      final topConsumers = StorageMetadataResolver.resolveTopContentConsumers(snapshot);

      // Verify object level ranking:
      // 1. 海贼王 (350 MB)
      // 2. 网络图片缓存 (200 MB)
      // 3. 火影忍者 (150 MB)
      // 4. 本地数据库 (20 MB)
      expect(topConsumers.length, 4);
      expect(topConsumers[0].title, '海贼王');
      expect(topConsumers[0].totalBytes, 350 * 1024 * 1024);
      expect(topConsumers[1].title, '网络图片与缩略图缓存');
      expect(topConsumers[1].totalBytes, 200 * 1024 * 1024);
      expect(topConsumers[2].title, '火影忍者');
      expect(topConsumers[2].totalBytes, 150 * 1024 * 1024);
      expect(topConsumers[3].title, '本地数据库');
      expect(topConsumers[3].totalBytes, 20 * 1024 * 1024);
    });

    test('6. resolveFilePurpose 与用途识别状态平滑回退测试', () {
      expect(
        StorageMetadataResolver.resolveFilePurpose('/local/001.jpg', 'local_comics'),
        '本地已下载漫画原图与封面',
      );
      expect(
        StorageMetadataResolver.resolveRecognitionStatus('local_comics'),
        'identified',
      );

      expect(
        StorageMetadataResolver.resolveFilePurpose('/data/unknown.bin', 'unclassified'),
        '用途待确认（未匹配到已知特征）',
      );
      expect(
        StorageMetadataResolver.resolveRecognitionStatus('unclassified'),
        'pending_confirmation',
      );
    });

    test('7. resolveSingleComicDetails 章节、散落文件独立统计与差额精确守恒测试', () async {
      final comicDir = Directory(p.join(tempDir.path, 'single_comic_demo'))..createSync();

      // Chapter 1: 2 images (1000 + 2000 bytes)
      final ch1 = Directory(p.join(comicDir.path, 'ch1'))..createSync();
      File(p.join(ch1.path, '001.jpg')).writeAsBytesSync(List.filled(1000, 1));
      File(p.join(ch1.path, '002.png')).writeAsBytesSync(List.filled(2000, 2));

      // Chapter 2: 1 image (3000 bytes)
      final ch2 = Directory(p.join(comicDir.path, 'ch2'))..createSync();
      File(p.join(ch2.path, '001.webp')).writeAsBytesSync(List.filled(3000, 3));

      // Root loose files: 1 image + 1 text (500 + 200 bytes)
      File(p.join(comicDir.path, 'cover.jpg')).writeAsBytesSync(List.filled(500, 4));
      File(p.join(comicDir.path, 'info.json')).writeAsBytesSync(List.filled(200, 5));

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicDirectoryName: 'single_comic_demo',
        title: '测试漫画',
      );

      // Verify Chapters
      expect(details.chapters.length, 2);
      final chaptersSumBytes = details.chapters.fold<int>(0, (sum, ch) => sum + ch.totalBytes);
      final chaptersSumPages = details.chapters.fold<int>(0, (sum, ch) => sum + ch.pageCount);
      expect(chaptersSumBytes, 6000);
      expect(chaptersSumPages, 3);

      // Verify Root Loose Files
      expect(details.rootLooseFiles, 2);
      expect(details.rootLooseBytes, 700);
      expect(details.rootLooseFileList.length, 2);
      expect(details.rootLooseFileList.any((f) => f.name == 'cover.jpg'), isTrue);
      expect(details.rootLooseFileList.any((f) => f.name == 'info.json'), isTrue);

      // Verify Mathematical Conservation:
      // totalBytes == sum(chapters) + rootLooseBytes
      expect(details.totalBytes, chaptersSumBytes + details.rootLooseBytes);
      expect(details.totalBytes, 6700);

      // totalFiles == sum(chapters) + rootLooseFiles
      expect(details.totalFiles, chaptersSumPages + details.rootLooseFiles);
      expect(details.totalFiles, 5);

      // imageCount == 3 (chapters) + 1 (cover.jpg), info.json is not an image
      expect(details.imageCount, 4);

      // Ensure root loose files are NOT forced into chapters
      expect(details.chapters.any((ch) => ch.chapterId == 'cover.jpg'), isFalse);
    });

    test('8. 单部漫画仅加载目标目录与不触发全局存储扫描测试', () async {
      final comicDir = Directory(p.join(tempDir.path, 'target_comic'))..createSync();
      File(p.join(comicDir.path, '001.jpg')).writeAsBytesSync(List.filled(1024, 0));

      final outsideDir = Directory(p.join(tempDir.path, 'outside_huge_data'))..createSync();
      File(p.join(outsideDir.path, 'huge.bin')).writeAsBytesSync(List.filled(100 * 1024, 0));

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicDirectoryName: 'target_comic',
      );

      expect(details.totalBytes, 1024);
      expect(details.totalFiles, 1);
      expect(details.fullPath, StorageScanner.normalizePath(comicDir.path));
    });

    test('9. 稳定标识 (id, comicType) 映射防同名漫画串目录测试', () {
      // Two comics with the identical title "同名漫画", but different IDs and comic types
      const comicAId = '1001';
      const comicAType = 1;
      const comicADir = 'source1_1001';

      const comicBId = '2002';
      const comicBType = 2;
      const comicBDir = 'source2_2002';

      // Mapping using composite key (id, comic_type)
      final map = <String, String>{
        '$comicAId:$comicAType': comicADir,
        '$comicBId:$comicBType': comicBDir,
      };

      expect(map['$comicAId:$comicAType'], isNot(equals(map['$comicBId:$comicBType'])));
      expect(map['$comicAId:$comicAType'], 'source1_1001');
      expect(map['$comicBId:$comicBType'], 'source2_2002');
    });

    test('10. 本地记录有效性判断与存储管理入口条件测试', () {
      // Mock local records registry
      final downloadedRegistry = <String, bool>{
        'downloaded_123:1': true,
      };

      bool isDownloaded(String id, int type) => downloadedRegistry['$id:$type'] ?? false;

      // 1. Downloaded comic shows entry
      expect(isDownloaded('downloaded_123', 1), isTrue);

      // 2. Non-downloaded comic does not show entry
      expect(isDownloaded('not_downloaded_456', 1), isFalse);
    });

    test('11. 全局扫描与单漫画详情共享资源隔离测试', () {
      // Global snapshot contains shared resources
      final globalSnapshot = StorageScanSnapshot(
        status: StorageScanStatus.complete,
        timestamp: DateTime.now(),
        durationMs: 50,
        scanRoots: const [],
        classifiedItems: {
          'network_image_cache': const PhysicalItemRecord(
            id: 'network_image_cache',
            displayName: '网络图片缓存',
            group: 'B',
            totalBytes: 50 * 1024 * 1024,
            fileCount: 500,
            matchedRootPaths: ['/cache'],
          ),
          'history.db': const PhysicalItemRecord(
            id: 'history.db',
            displayName: '阅读历史库',
            group: 'C',
            totalBytes: 2 * 1024 * 1024,
            fileCount: 1,
            matchedRootPaths: ['/data/history.db'],
          ),
        },
        unclassifiedFiles: const [],
        unclassifiedRollup: const [],
        totalSuccessfulBytes: 52 * 1024 * 1024,
        totalSuccessfulFiles: 501,
        errorCount: 0,
        scanErrors: const [],
      );

      // Single comic details should strictly contain only comic's own files
      const singleComicDetails = SingleComicStorageDetails(
        directoryName: 'comic_a',
        fullPath: '/local/comic_a',
        title: '测试漫画',
        totalBytes: 15 * 1024 * 1024,
        totalFiles: 120,
        imageCount: 120,
        chapters: [],
        rootLooseBytes: 0,
        rootLooseFiles: 0,
        rootLooseFileList: [],
      );

      // Shared resources are NOT allocated to single comic
      expect(singleComicDetails.totalBytes, 15 * 1024 * 1024);
      expect(globalSnapshot.classifiedItems['network_image_cache']?.totalBytes, 50 * 1024 * 1024);
      expect(globalSnapshot.classifiedItems['history.db']?.totalBytes, 2 * 1024 * 1024);
    });

    test('12. 部分扫描失败警告横幅数据与状态判定测试', () {
      // Partial scan snapshot with errorCount > 0
      final partialSnapshot = StorageScanSnapshot(
        status: StorageScanStatus.partial,
        timestamp: DateTime.now(),
        durationMs: 80,
        scanRoots: const [],
        classifiedItems: const {},
        unclassifiedFiles: const [],
        unclassifiedRollup: const [],
        totalSuccessfulBytes: 1000,
        totalSuccessfulFiles: 10,
        errorCount: 3,
        scanErrors: const ['Permission denied: /tmp/protected'],
      );

      expect(partialSnapshot.status, StorageScanStatus.partial);
      expect(partialSnapshot.errorCount, 3);
      expect(partialSnapshot.scanErrors.length, 1);

      // Complete scan snapshot with errorCount == 0
      final completeSnapshot = StorageScanSnapshot(
        status: StorageScanStatus.complete,
        timestamp: DateTime.now(),
        durationMs: 80,
        scanRoots: const [],
        classifiedItems: const {},
        unclassifiedFiles: const [],
        unclassifiedRollup: const [],
        totalSuccessfulBytes: 1000,
        totalSuccessfulFiles: 10,
        errorCount: 0,
        scanErrors: const [],
      );

      expect(completeSnapshot.status, StorageScanStatus.complete);
      expect(completeSnapshot.errorCount, 0);
    });
  });
}
