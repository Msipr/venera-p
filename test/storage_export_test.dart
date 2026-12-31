import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/storage/storage_export_service.dart';
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/settings/storage/widgets/storage_preview_dialog.dart';

void _extractZipForTesting(String zipFilePath, String targetDir) {
  final bytes = File(zipFilePath).readAsBytesSync();
  final archive = ZipDecoder().decodeBytes(bytes);
  for (final file in archive) {
    final filename = file.name;
    if (file.isFile) {
      final outFile = File(p.join(targetDir, filename));
      outFile.createSync(recursive: true);
      outFile.writeAsBytesSync(file.content as List<int>);
    } else {
      Directory(p.join(targetDir, filename)).createSync(recursive: true);
    }
  }
}

void main() {
  group('Storage Manager Stage 2 Export & Comic Attribution Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String exportTransitPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_export_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      exportTransitPath = p.join(tempDir.path, 'transit_root');
      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(exportTransitPath).createSync(recursive: true);
      StorageExportService.customTransitBasePath = exportTransitPath;
    });

    tearDown(() async {
      StorageExportService.customTransitBasePath = null;
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('1. 资源四维度分类模型与实体字段默认值测试', () {
      final item = StorageFileItem(
        path: '/dummy/file.jpg',
        name: 'file.jpg',
        bytes: 1024,
        extension: 'jpg',
        directoryPath: '/dummy',
        categoryId: 'local_comics',
      );

      // Verify default dimension classifications
      expect(item.ownership, equals(StorageItemOwnership.pendingAttribution));
      expect(item.origin, equals(StorageItemOrigin.userImport));
      expect(item.lifecycle, equals(StorageItemLifecycle.standard));
      expect(item.recoverability, equals(StorageItemRecoverability.unknown));
      expect(item.comicId, isNull);
      expect(item.sourceKey, isNull);
      expect(item.chapterId, isNull);

      // Verify custom dimension classifications
      final customItem = StorageFileItem(
        path: '/dummy/cached_slice.jpg',
        name: 'cached_slice.jpg',
        bytes: 2048,
        extension: 'jpg',
        directoryPath: '/dummy',
        categoryId: 'network_image_cache',
        ownership: StorageItemOwnership.singleComicExclusive,
        origin: StorageItemOrigin.cache,
        lifecycle: StorageItemLifecycle.renewableCache,
        recoverability: StorageItemRecoverability.conditionallyRecoverable,
        comicId: 'comic_123',
        sourceKey: 'source_jm',
        chapterId: 'ep_1',
      );

      expect(customItem.ownership, equals(StorageItemOwnership.singleComicExclusive));
      expect(customItem.origin, equals(StorageItemOrigin.cache));
      expect(customItem.lifecycle, equals(StorageItemLifecycle.renewableCache));
      expect(customItem.recoverability, equals(StorageItemRecoverability.conditionallyRecoverable));
      expect(customItem.comicId, equals('comic_123'));
      expect(customItem.sourceKey, equals('source_jm'));
      expect(customItem.chapterId, equals('ep_1'));
    });

    test('2. 漫画级在线阅读切片缓存精确归属与物理守恒测试', () async {
      // Setup cache.db
      final cacheDbFile = File(p.join(dataPath, 'cache.db'));
      final db = sqlite3.open(cacheDbFile.path);
      db.execute('''
        CREATE TABLE cache (
          key TEXT PRIMARY KEY,
          time INTEGER,
          dir TEXT,
          name TEXT
        );
      ''');

      final comicId = 'test_comic_456';
      final sourceKey = 'picacg';
      final chapterEid = 'ep_789';

      // Insert valid record with matching physical file
      final validKey = 'https://example.com/img1.jpg@$sourceKey@$comicId@$chapterEid';
      final sliceDir = Directory(p.join(cachePath, 'cache', 'dir1'))..createSync(recursive: true);
      File(p.join(sliceDir.path, 'slice_001.cache')).writeAsBytesSync([1, 2, 3, 4, 5]);

      db.execute(
        'INSERT INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [validKey, 1000, 'dir1', 'slice_001.cache'],
      );

      // Insert orphan / phantom DB record (file does NOT exist on disk)
      final phantomKey = 'https://example.com/phantom.jpg@$sourceKey@$comicId@$chapterEid';
      db.execute(
        'INSERT INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [phantomKey, 1000, 'dir1', 'phantom_no_exist.cache'],
      );

      // Insert record belonging to another comic
      final otherKey = 'https://example.com/other.jpg@$sourceKey@other_comic_999@$chapterEid';
      File(p.join(sliceDir.path, 'other.cache')).writeAsBytesSync([1, 2]);
      db.execute(
        'INSERT INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [otherKey, 1000, 'dir1', 'other.cache'],
      );
      db.dispose();

      // Setup comic directory
      final comicDir = Directory(p.join(tempDir.path, 'download', 'comic_456'))..createSync(recursive: true);
      final c1Dir = Directory(p.join(comicDir.path, 'Chapter 1'))..createSync(recursive: true);
      File(p.join(c1Dir.path, '001.jpg')).writeAsBytesSync([1, 2, 3]);

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicId: comicId,
        sourceKey: sourceKey,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      // Verify reading cache attribution
      expect(details.readingCacheFiles.length, equals(1));
      expect(details.readingCacheFiles.first.name, equals('slice_001.cache'));
      expect(details.readingCacheFiles.first.bytes, equals(5));
      expect(details.readingCacheFiles.first.chapterId, equals(chapterEid));
      expect(details.readingCacheFiles.first.ownership, equals(StorageItemOwnership.singleComicExclusive));
      expect(details.readingCacheBytes, equals(5));

      // Physical conservation: phantom record must NOT be counted
      expect(details.totalBytes, equals(3)); // only downloaded files
      expect(details.associatedTotalBytes, equals(8)); // 3 downloaded + 5 cache
    });

    test('3. 漫画背景（抓取、自动生成、外部导入）三类归属与切片关联测试', () async {
      final comicId = 'bg_comic_789';
      final sourceKey = 'eh';

      // Setup local.db with comic_backgrounds table
      final localDbFile = File(p.join(dataPath, 'local.db'));
      final db = sqlite3.open(localDbFile.path);
      db.execute('''
        CREATE TABLE comic_backgrounds (
          id TEXT PRIMARY KEY,
          comic_id TEXT,
          source_key TEXT,
          file_name TEXT,
          cache_file_name TEXT
        );
      ''');

      final bgFolder = Directory(p.join(dataPath, 'custom_backgrounds', comicId))..createSync(recursive: true);

      // A: Captured background raw + crop cache
      File(p.join(bgFolder.path, 'raw_123.png')).writeAsBytesSync([10, 20, 30, 40]);
      File(p.join(bgFolder.path, 'crop_123_thumb.png')).writeAsBytesSync([10, 20]);
      db.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name, cache_file_name) VALUES (?, ?, ?, ?, ?);',
        ['bg_1', comicId, sourceKey, 'raw_123.png', 'crop_123_thumb.png'],
      );

      // B: Auto generated background
      File(p.join(bgFolder.path, 'default_cover_bg_456.png')).writeAsBytesSync([1, 2, 3]);
      db.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name, cache_file_name) VALUES (?, ?, ?, ?, ?);',
        ['bg_2', comicId, sourceKey, 'default_cover_bg_456.png', null],
      );

      // C: User imported background
      File(p.join(bgFolder.path, 'user_imported_custom.png')).writeAsBytesSync([1, 2, 3, 4, 5, 6, 7]);
      db.execute(
        'INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name, cache_file_name) VALUES (?, ?, ?, ?, ?);',
        ['bg_3', comicId, sourceKey, 'user_imported_custom.png', null],
      );
      db.dispose();

      final comicDir = Directory(p.join(tempDir.path, 'download', 'bg_comic_789'))..createSync(recursive: true);

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicId: comicId,
        sourceKey: sourceKey,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(details.hasAnyBackgrounds, isTrue);
      // Captured raw + cropped slice
      expect(details.capturedBackgroundFiles.length, equals(2));
      expect(details.capturedBackgroundBytes, equals(6)); // 4 + 2
      expect(details.capturedBackgroundFiles.any((f) => f.name == 'raw_123.png'), isTrue);
      expect(details.capturedBackgroundFiles.any((f) => f.name == 'crop_123_thumb.png'), isTrue);

      // Auto generated
      expect(details.autoGeneratedBackgroundFiles.length, equals(1));
      expect(details.autoGeneratedBackgroundBytes, equals(3));
      expect(details.autoGeneratedBackgroundFiles.first.origin, equals(StorageItemOrigin.generated));

      // User imported
      expect(details.userImportedBackgroundFiles.length, equals(1));
      expect(details.userImportedBackgroundBytes, equals(7));
      expect(details.userImportedBackgroundFiles.first.origin, equals(StorageItemOrigin.userImport));
      expect(details.userImportedBackgroundFiles.first.recoverability, equals(StorageItemRecoverability.nonRecoverable));

      expect(details.totalBackgroundBytes, equals(16)); // 6 + 3 + 7
    });

    test('4. 单页收藏原图 (image_favorites) 与收藏夹封面归属测试', () async {
      final comicId = 'fav_comic_111';
      final sourceKey = 'nhentai';

      // Setup history.db for image_favorites
      final historyDbFile = File(p.join(dataPath, 'history.db'));
      final db = sqlite3.open(historyDbFile.path);
      db.execute('''
        CREATE TABLE image_favorites (
          id TEXT,
          source_key TEXT,
          image_favorites_ep TEXT
        );
      ''');

      final epList = [
        {'imageKey': 'page_5', 'eid': 'chap_1'},
        {'imageKey': 'page_9', 'eid': 'chap_2'},
      ];
      db.execute(
        'INSERT INTO image_favorites (id, source_key, image_favorites_ep) VALUES (?, ?, ?);',
        [comicId, sourceKey, jsonEncode(epList)],
      );
      db.dispose();

      // Create physical files for image favorites in cache/image_favorites
      final favDir = Directory(p.join(cachePath, 'image_favorites'))..createSync(recursive: true);
      final key1 = 'ImageFavorites page_5@$sourceKey@$comicId@chap_1';
      final hash1 = md5.convert(key1.codeUnits).toString();
      File(p.join(favDir.path, hash1)).writeAsBytesSync([1, 1, 1, 1]);

      final key2 = 'ImageFavorites page_9@$sourceKey@$comicId@chap_2';
      final hash2 = md5.convert(key2.codeUnits).toString();
      File(p.join(favDir.path, hash2)).writeAsBytesSync([2, 2]);

      // Setup favorite_cover in dataPath/favorite_cover
      final coverDir = Directory(p.join(dataPath, 'favorite_cover'))..createSync(recursive: true);
      // intKey for comicType (test with intKey 3)
      final hashCover = (comicId + 3.toString()).hashCode.toString();
      File(p.join(coverDir.path, hashCover)).writeAsBytesSync([9, 9, 9]);

      final comicDir = Directory(p.join(tempDir.path, 'download', 'fav_comic_111'))..createSync(recursive: true);

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicId: comicId,
        sourceKey: sourceKey,
        comicType: const ComicType(3),
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      // Verify image favorites
      expect(details.imageFavoritesFiles.length, equals(2));
      expect(details.imageFavoritesBytes, equals(6)); // 4 + 2
      expect(details.imageFavoritesFiles.first.categoryId, equals('image_favorites_media'));
      expect(details.imageFavoritesFiles.first.ownership, equals(StorageItemOwnership.singleComicExclusive));

      // Verify favorite cover
      expect(details.associatedCoverFiles.length, equals(1));
      expect(details.associatedCoverFiles.first.name, equals(hashCover));
      expect(details.associatedCoverBytes, equals(3));
    });

    test('5. 多选文件打包 ZIP 测试（自动避让同名文件与压缩包完整性验证）', () async {
      final f1 = File(p.join(tempDir.path, 'folderA', 'image.jpg'))..createSync(recursive: true)..writeAsBytesSync([1, 2, 3]);
      final f2 = File(p.join(tempDir.path, 'folderB', 'image.jpg'))..createSync(recursive: true)..writeAsBytesSync([4, 5, 6, 7]);
      final f3 = File(p.join(tempDir.path, 'folderC', 'readme.txt'))..createSync(recursive: true)..writeAsStringSync('Hello Venera');

      final items = [
        StorageFileItem(
          path: f1.path,
          name: 'image.jpg',
          bytes: f1.lengthSync(),
          extension: 'jpg',
          directoryPath: f1.parent.path,
          categoryId: 'local_comics',
        ),
        StorageFileItem(
          path: f2.path,
          name: 'image.jpg', // Same name collision
          bytes: f2.lengthSync(),
          extension: 'jpg',
          directoryPath: f2.parent.path,
          categoryId: 'local_comics',
        ),
        StorageFileItem(
          path: f3.path,
          name: 'readme.txt',
          bytes: f3.lengthSync(),
          extension: 'txt',
          directoryPath: f3.parent.path,
          categoryId: 'logs',
        ),
      ];

      final outZipPath = p.join(tempDir.path, 'test_export_multi.zip');
      int reportedCount = 0;
      await StorageExportService.exportFilesToZip(
        items: items,
        suggestedZipName: 'test_export_multi.zip',
        customSavePath: outZipPath,
        onProgress: ({required currentBytes, required currentCount, required currentItemName, required totalBytes, required totalCount}) {
          reportedCount = currentCount;
        },
      );

      expect(reportedCount, equals(3));
      expect(File(outZipPath).existsSync(), isTrue);

      // Extract and verify contents
      final extractDir = Directory(p.join(tempDir.path, 'extracted_multi'))..createSync();
      _extractZipForTesting(outZipPath, extractDir.path);

      final extractedFiles = extractDir.listSync().map((e) => p.basename(e.path)).toList();
      expect(extractedFiles.contains('image.jpg'), isTrue);
      expect(extractedFiles.contains('image_1.jpg'), isTrue); // disambiguated name
      expect(extractedFiles.contains('readme.txt'), isTrue);
    });

    test('6. 单章节导出 CBZ 与 ComicInfo.xml 元数据测试', () async {
      final chapDir = Directory(p.join(tempDir.path, 'chap_1'))..createSync(recursive: true);
      File(p.join(chapDir.path, 'p01.jpg')).writeAsBytesSync([10, 20]);
      File(p.join(chapDir.path, 'p02.jpg')).writeAsBytesSync([30, 40]);

      final chapter = ComicChapterStorageSummary(
        chapterId: 'chap_1',
        chapterTitle: '第一话 开始的冒险',
        fullPath: chapDir.path,
        pageCount: 2,
        totalBytes: 4,
      );

      final outCbzPath = p.join(tempDir.path, 'test_chapter.cbz');
      await StorageExportService.exportChapter(
        comicTitle: '测试漫画',
        chapter: chapter,
        asCbz: true,
        customSavePath: outCbzPath,
      );

      expect(File(outCbzPath).existsSync(), isTrue);

      final extractDir = Directory(p.join(tempDir.path, 'extracted_cbz'))..createSync();
      _extractZipForTesting(outCbzPath, extractDir.path);

      final files = extractDir.listSync().map((e) => p.basename(e.path)).toList();
      expect(files.contains('001.jpg'), isTrue);
      expect(files.contains('002.jpg'), isTrue);
      expect(files.contains('ComicInfo.xml'), isTrue);

      final xmlContent = File(p.join(extractDir.path, 'ComicInfo.xml')).readAsStringSync();
      expect(xmlContent.contains('<Title>测试漫画 - 第一话 开始的冒险</Title>'), isTrue);
      expect(xmlContent.contains('<Series>测试漫画</Series>'), isTrue);
    });

    test('7. 整部漫画结构化导出（多章节目录树 + 关联资源 + 双元数据）测试', () async {
      final comicDir = Directory(p.join(tempDir.path, 'full_comic'))..createSync(recursive: true);
      final c1 = Directory(p.join(comicDir.path, 'Chapter 1'))..createSync(recursive: true);
      File(p.join(c1.path, '01.png')).writeAsBytesSync([1, 2]);
      final c2 = Directory(p.join(comicDir.path, 'Chapter 2'))..createSync(recursive: true);
      File(p.join(c2.path, '01.png')).writeAsBytesSync([3, 4]);

      final coverFile = File(p.join(comicDir.path, 'cover.jpg'))..writeAsBytesSync([5, 6, 7]);

      // Associated background file
      final bgFile = File(p.join(tempDir.path, 'custom_bg.png'))..writeAsBytesSync([8, 9]);

      final details = SingleComicStorageDetails(
        directoryName: 'full_comic',
        fullPath: comicDir.path,
        title: '全量结构化导出测试漫画',
        coverPath: coverFile.path,
        totalBytes: 7,
        totalFiles: 3,
        imageCount: 3,
        chapters: [
          ComicChapterStorageSummary(
            chapterId: 'c1',
            chapterTitle: '第一章',
            fullPath: c1.path,
            pageCount: 1,
            totalBytes: 2,
          ),
          ComicChapterStorageSummary(
            chapterId: 'c2',
            chapterTitle: '第二章',
            fullPath: c2.path,
            pageCount: 1,
            totalBytes: 2,
          ),
        ],
        rootLooseBytes: 3,
        rootLooseFiles: 1,
        rootLooseFileList: [
          StorageFileItem(
            path: coverFile.path,
            name: 'cover.jpg',
            bytes: 3,
            extension: 'jpg',
            directoryPath: comicDir.path,
            categoryId: 'local_comics',
          ),
        ],
        capturedBackgroundFiles: [
          StorageFileItem(
            path: bgFile.path,
            name: 'custom_bg.png',
            bytes: 2,
            extension: 'png',
            directoryPath: bgFile.parent.path,
            categoryId: 'custom_backgrounds',
          ),
        ],
        capturedBackgroundBytes: 2,
      );

      final outComicZipPath = p.join(tempDir.path, 'full_comic_export.zip');
      await StorageExportService.exportComicStructured(
        details: details,
        options: const ComicExportOptions(
          includeDownloadedChapters: true,
          includeCapturedBackgrounds: true,
          includeCovers: true,
          includeMetadata: true,
          formatAsCbz: false,
        ),
        customSavePath: outComicZipPath,
      );

      expect(File(outComicZipPath).existsSync(), isTrue);

      final extractDir = Directory(p.join(tempDir.path, 'extracted_full_comic'))..createSync();
      _extractZipForTesting(outComicZipPath, extractDir.path);

      // Verify directory structure
      expect(Directory(p.join(extractDir.path, '01_第一章')).existsSync(), isTrue);
      expect(Directory(p.join(extractDir.path, '02_第二章')).existsSync(), isTrue);
      expect(Directory(p.join(extractDir.path, '_backgrounds', 'captured')).existsSync(), isTrue);
      expect(File(p.join(extractDir.path, 'cover.jpg')).existsSync(), isTrue);
      expect(File(p.join(extractDir.path, 'ComicInfo.xml')).existsSync(), isTrue);
      expect(File(p.join(extractDir.path, 'metadata.json')).existsSync(), isTrue);

      // Verify metadata.json content
      final metaJson = jsonDecode(File(p.join(extractDir.path, 'metadata.json')).readAsStringSync());
      expect(metaJson['title'], equals('全量结构化导出测试漫画'));
      expect(metaJson['chapters'].length, equals(2));
    });

    test('8. 阅读历史与统计导出 CSV (带 UTF-8 BOM) 与 JSON 测试', () async {
      // Setup history.db and events.db
      final historyDb = File(p.join(dataPath, 'history.db'));
      final hdb = sqlite3.open(historyDb.path);
      hdb.execute('''
        CREATE TABLE history (
          id TEXT PRIMARY KEY,
          title TEXT,
          subtitle TEXT,
          cover TEXT,
          time TEXT,
          ep INTEGER,
          page INTEGER,
          max_page INTEGER,
          type INTEGER
        );
      ''');
      hdb.execute(
        'INSERT INTO history VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
        ['h1', '漫画标题包含,逗号与"引号"', '副标题', '', '2026-11-22 10:00:00', 1, 5, 20, 0],
      );
      hdb.dispose();

      final eventsDb = File(p.join(dataPath, 'events.db'));
      final edb = sqlite3.open(eventsDb.path);
      edb.execute('''
        CREATE TABLE events (
          id INTEGER PRIMARY KEY,
          time TEXT,
          type INTEGER,
          data TEXT
        );
      ''');
      edb.execute(
        'INSERT INTO events VALUES (?, ?, ?, ?);',
        [1, '2026-11-22 10:05:00', 2, '{"readPages": 15}'],
      );
      edb.dispose();

      // Test CSV Export
      final outCsvPath = p.join(tempDir.path, 'history_export.csv');
      await StorageExportService.exportReadingHistoryAndEvents(
        asCsv: true,
        customDataPath: dataPath,
        customSavePath: outCsvPath,
      );

      final csvBytes = File(outCsvPath).readAsBytesSync();
      // UTF-8 BOM check: 0xEF, 0xBB, 0xBF
      expect(csvBytes[0], equals(0xEF));
      expect(csvBytes[1], equals(0xBB));
      expect(csvBytes[2], equals(0xBF));

      final csvStr = utf8.decode(csvBytes);
      expect(csvStr.contains('漫画标题包含,逗号与""引号""'), isTrue);

      // Test JSON Export
      final outJsonPath = p.join(tempDir.path, 'history_export.json');
      await StorageExportService.exportReadingHistoryAndEvents(
        asCsv: false,
        customDataPath: dataPath,
        customSavePath: outJsonPath,
      );

      final jsonContent = jsonDecode(File(outJsonPath).readAsStringSync());
      expect(jsonContent['history'].length, equals(1));
      expect(jsonContent['events'].length, equals(1));
    });

    test('9. SQLite ACID 一致性快照备份 (VACUUM INTO) 测试', () async {
      final srcDbFile = File(p.join(dataPath, 'source.db'));
      final db = sqlite3.open(srcDbFile.path);
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT);');
      db.execute("INSERT INTO users (name) VALUES ('Alice'), ('Bob');");
      // WAL file is created but not checkpointed yet
      db.dispose();

      final outBackupPath = p.join(tempDir.path, 'source_backup.db');
      await StorageExportService.exportSqliteBackup(
        sourceDbPath: srcDbFile.path,
        dbName: 'source',
        customSavePath: outBackupPath,
      );

      expect(File(outBackupPath).existsSync(), isTrue);

      // Open backed up DB and verify WAL changes are consolidated
      final backupDb = sqlite3.open(outBackupPath, mode: OpenMode.readOnly);
      final rows = backupDb.select('SELECT name FROM users ORDER BY id;');
      expect(rows.length, equals(2));
      expect(rows[0]['name'], equals('Alice'));
      expect(rows[1]['name'], equals('Bob'));
      backupDb.dispose();
    });

    test('10. 导出中途协同取消与中转临时目录自动清理测试', () async {
      final f1 = File(p.join(tempDir.path, 'cancel_test.dat'))..writeAsBytesSync(List.filled(1024, 0));
      final items = [
        StorageFileItem(
          path: f1.path,
          name: 'cancel_test.dat',
          bytes: 1024,
          extension: 'dat',
          directoryPath: tempDir.path,
          categoryId: 'local_comics',
        ),
      ];

      final cancelToken = StorageCancelToken();
      cancelToken.cancel(); // Pre-cancel

      await expectLater(
        StorageExportService.exportFilesToZip(
          items: items,
          suggestedZipName: 'cancel.zip',
          cancelToken: cancelToken,
        ),
        throwsA(isA<StorageExportCancelledException>()),
      );

      // Verify ActiveTaskTracker reset
      expect(ActiveTaskTracker.isStorageExporting, isFalse);

      // Verify transit subdirectories are cleaned up
      final transitDir = Directory(StorageExportService.exportTransitBasePath);
      if (transitDir.existsSync()) {
        final subDirs = transitDir.listSync().whereType<Directory>();
        expect(subDirs.isEmpty, isTrue);
      }
    });

    test('11. 启动与扫描阶段残留历史中转目录清理测试', () async {
      final transitDir = Directory(StorageExportService.exportTransitBasePath)..createSync(recursive: true);
      // Simulate leftover directories from previous crash
      final stale1 = Directory(p.join(transitDir.path, 'export_zip_11111'))..createSync();
      File(p.join(stale1.path, 'unfinished.zip')).writeAsBytesSync([1, 2, 3]);

      final stale2 = Directory(p.join(transitDir.path, 'export_comic_22222'))..createSync();
      File(p.join(stale2.path, 'temp.cbz')).writeAsBytesSync([4, 5, 6]);

      expect(transitDir.listSync().length, equals(2));

      await StorageExportService.cleanupStaleTransitDirectories();

      expect(transitDir.listSync().isEmpty, isTrue);
    });

    testWidgets('12. 弹窗预览与导出进度框严格使用局部 Navigator (useRootNavigator: false) 双栏范围测试', (tester) async {
      final rootNavKey = GlobalKey<NavigatorState>();
      final localNavKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavKey,
          home: Scaffold(
            body: Row(
              children: [
                const Expanded(child: Text('Sibling Left Pane')),
                Expanded(
                  child: Navigator(
                    key: localNavKey,
                    onGenerateRoute: (settings) => MaterialPageRoute(
                      builder: (localCtx) => Scaffold(
                        body: ElevatedButton(
                          onPressed: () {
                            showImagePreviewDialog(
                              localCtx,
                              filePath: '/dummy/nonexistent.png',
                              title: '测试图片预览',
                            );
                          },
                          child: const Text('Open Dialog'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      // Verify initial UI
      expect(find.text('Sibling Left Pane'), findsOneWidget);
      expect(find.text('Open Dialog'), findsOneWidget);

      // Tap to open preview dialog
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Dialog is open
      expect(find.text('测试图片预览'), findsOneWidget);

      // CRITICAL DUAL-PANE ASSERTION: Sibling Left Pane is STILL visible and NOT obscured by root dialog
      expect(find.text('Sibling Left Pane'), findsOneWidget);

      // Verify that the dialog was pushed onto localNav, NOT rootNav
      expect(localNavKey.currentState?.canPop(), isTrue);

      // Close dialog via local pop
      localNavKey.currentState?.pop();
      await tester.pumpAndSettle();

      // Dialog is closed, original state is fully intact
      expect(find.text('测试图片预览'), findsNothing);
      expect(find.text('Open Dialog'), findsOneWidget);
      expect(find.text('Sibling Left Pane'), findsOneWidget);
    });

    test('13. 在线阅读切片缓存特殊通配符 (_ 与 %) 转义与 Dart 层二次精确匹配测试', () async {
      final cacheDbFile = File(p.join(dataPath, 'cache.db'));
      final db = sqlite3.open(cacheDbFile.path);
      db.execute('''
        CREATE TABLE IF NOT EXISTS cache (
          key TEXT PRIMARY KEY,
          time INTEGER,
          dir TEXT,
          name TEXT
        );
      ''');

      final targetSource = 'pic_acg'; // contains '_'
      final targetCid = 'vol%01_special'; // contains '%' and '_'
      final chapterEid = 'ep_1';

      final sliceDir = Directory(p.join(cachePath, 'cache', 'special_dir'))..createSync(recursive: true);

      // 1. Exact match record (should be matched)
      final exactKey = 'https://example.com/p_exact.jpg@$targetSource@$targetCid@$chapterEid';
      File(p.join(sliceDir.path, 'exact.cache')).writeAsBytesSync([1, 2, 3]);
      db.execute(
        'INSERT OR REPLACE INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [exactKey, 1000, 'special_dir', 'exact.cache'],
      );

      // 2. Candidate that would falsely match unescaped SQL LIKE '%_acg@vol%01_special@%'
      // Here 'picXacg' has 'X' where '_' was:
      final falseSourceKey = 'https://example.com/p_false1.jpg@picXacg@$targetCid@$chapterEid';
      File(p.join(sliceDir.path, 'false1.cache')).writeAsBytesSync([10]);
      db.execute(
        'INSERT OR REPLACE INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [falseSourceKey, 1000, 'special_dir', 'false1.cache'],
      );

      // 3. Candidate that would falsely match unescaped SQL LIKE '%vol%01_special%' with '%' matching arbitrary chars
      final falseCidWildcardKey = 'https://example.com/p_false2.jpg@$targetSource@volANYTHING01_special@$chapterEid';
      File(p.join(sliceDir.path, 'false2.cache')).writeAsBytesSync([20]);
      db.execute(
        'INSERT OR REPLACE INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [falseCidWildcardKey, 1000, 'special_dir', 'false2.cache'],
      );

      // 4. Candidate with prefix collision (e.g., targetCid + '_extra') that Dart exact matching must reject
      final falseCidPrefixKey = 'https://example.com/p_false3.jpg@$targetSource@${targetCid}_extra@$chapterEid';
      File(p.join(sliceDir.path, 'false3.cache')).writeAsBytesSync([30]);
      db.execute(
        'INSERT OR REPLACE INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [falseCidPrefixKey, 1000, 'special_dir', 'false3.cache'],
      );

      // 5. Candidate with source prefix collision (e.g., 'my_' + targetSource)
      final falseSourcePrefixKey = 'https://example.com/p_false4.jpg@my_$targetSource@$targetCid@$chapterEid';
      File(p.join(sliceDir.path, 'false4.cache')).writeAsBytesSync([40]);
      db.execute(
        'INSERT OR REPLACE INTO cache (key, time, dir, name) VALUES (?, ?, ?, ?);',
        [falseSourcePrefixKey, 1000, 'special_dir', 'false4.cache'],
      );

      db.dispose();

      final comicDir = Directory(p.join(tempDir.path, 'download', 'comic_special'))..createSync(recursive: true);

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicId: targetCid,
        sourceKey: targetSource,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      // Only exactKey should match!
      expect(details.readingCacheFiles.length, equals(1));
      expect(details.readingCacheFiles.first.name, equals('exact.cache'));
      expect(details.readingCacheFiles.first.bytes, equals(3));
      expect(details.readingCacheBytes, equals(3));
    });

    test('14. SQLite ACID 快照备份在活跃并发写入连接 (WAL 模式) 下的一致性测试', () async {
      final srcDbFile = File(p.join(dataPath, 'concurrent_test.db'));
      // Open active writer connection
      final writerDb = sqlite3.open(srcDbFile.path);
      writerDb.execute('PRAGMA journal_mode = WAL;');
      writerDb.execute('CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, message TEXT, ts INTEGER);');

      // Pre-populate some data
      for (var i = 0; i < 50; i++) {
        writerDb.execute('INSERT INTO logs (message, ts) VALUES (?, ?);', ['initial_$i', i]);
      }

      // Writer keeps connection open and continues writes
      final outBackupPath = p.join(tempDir.path, 'concurrent_backup.db');

      // Start backup while writer connection is open
      final backupFuture = StorageExportService.exportSqliteBackup(
        sourceDbPath: srcDbFile.path,
        dbName: 'concurrent_test',
        customSavePath: outBackupPath,
      );

      // Concurrent writer inserts more rows while backup is happening or right before completion
      writerDb.execute('INSERT INTO logs (message, ts) VALUES (?, ?);', ['concurrent_write_active', 999]);

      final backupFile = await backupFuture;

      expect(backupFile.existsSync(), isTrue);

      // Verify backup DB independently with PRAGMA integrity_check
      final backupDb = sqlite3.open(backupFile.path, mode: OpenMode.readOnly);
      final integrityResult = backupDb.select('PRAGMA integrity_check;');
      expect(integrityResult.first['integrity_check'], equals('ok'));

      final rows = backupDb.select('SELECT COUNT(*) as cnt FROM logs;');
      final count = rows.first['cnt'] as int;
      expect(count >= 50, isTrue); // Snapshot contains consistent state
      backupDb.dispose();

      // Writer continues writing smoothly without errors
      writerDb.execute('INSERT INTO logs (message, ts) VALUES (?, ?);', ['post_backup_write', 1000]);
      final writerRows = writerDb.select('SELECT COUNT(*) as cnt FROM logs;');
      expect(writerRows.first['cnt'] as int >= 52, isTrue);

      writerDb.dispose();
    });

    test('15. ZIP 压缩进行中动态协同取消与后台 Isolate 资源回收测试', () async {
      final packDir = Directory(p.join(tempDir.path, 'cancel_pack_test'))..createSync(recursive: true);
      final items = <StorageFileItem>[];
      for (var i = 0; i < 40; i++) {
        final f = File(p.join(packDir.path, 'file_$i.bin'))..writeAsBytesSync(List.filled(2048, i));
        items.add(
          StorageFileItem(
            path: f.path,
            name: 'file_$i.bin',
            bytes: f.lengthSync(),
            extension: 'bin',
            directoryPath: packDir.path,
            categoryId: 'local_comics',
          ),
        );
      }

      final cancelToken = StorageCancelToken();
      int progressCallCount = 0;

      final exportFuture = StorageExportService.exportFilesToZip(
        items: items,
        suggestedZipName: 'will_be_cancelled.zip',
        customSavePath: p.join(tempDir.path, 'will_be_cancelled.zip'),
        cancelToken: cancelToken,
        onProgress: ({required currentBytes, required currentCount, required currentItemName, required totalBytes, required totalCount}) {
          progressCallCount++;
          if (progressCallCount == 2) {
            cancelToken.cancel(); // Dynamically cancel during mid-stream packaging!
          }
        },
      );

      await expectLater(
        exportFuture,
        throwsA(isA<StorageExportCancelledException>()),
      );

      // ActiveTaskTracker should be reset
      expect(ActiveTaskTracker.isStorageExporting, isFalse);

      // Verify transit subdirectories are cleaned up
      final transitDir = Directory(StorageExportService.exportTransitBasePath);
      if (transitDir.existsSync()) {
        final subDirs = transitDir.listSync().whereType<Directory>();
        expect(subDirs.isEmpty, isTrue);
      }
    });

    test('16. CBZ/ZIP 导出过滤 .stage3b_marker 及隐藏文件保护测试', () async {
      // 1. Single chapter export with mixed files
      final chapterDir = Directory(p.join(tempDir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(chapterDir.path, '001.png')).writeAsBytesSync([1, 2, 3]);
      File(p.join(chapterDir.path, '002.jpg')).writeAsBytesSync([4, 5, 6]);
      File(p.join(chapterDir.path, '.stage3b_marker')).writeAsStringSync('{"taskId":"task_abc"}');
      File(p.join(chapterDir.path, '.nomedia')).writeAsStringSync('');
      File(p.join(chapterDir.path, '.DS_Store')).writeAsBytesSync([0xFF, 0xFE]);

      final chSummary = ComicChapterStorageSummary(
        chapterId: 'ch1',
        chapterTitle: '第 1 话',
        fullPath: chapterDir.path,
        pageCount: 2,
        totalBytes: 6,
      );

      final outCbzPath = p.join(tempDir.path, 'out_ch1.cbz');
      final cbzFile = await StorageExportService.exportChapter(
        comicTitle: '测试漫画',
        chapter: chSummary,
        asCbz: true,
        customSavePath: outCbzPath,
      );

      expect(cbzFile.existsSync(), isTrue);

      final extractDir1 = Directory(p.join(tempDir.path, 'extract_ch1'))..createSync(recursive: true);
      _extractZipForTesting(cbzFile.path, extractDir1.path);

      final extractedFiles1 = extractDir1.listSync(recursive: true).whereType<File>().toList();
      final extractedNames1 = extractedFiles1.map((f) => p.basename(f.path)).toList();

      // ComicInfo.xml and 2 valid image pages must exist
      expect(extractedNames1, contains('ComicInfo.xml'));
      expect(extractedNames1, contains('001.png'));
      expect(extractedNames1, contains('002.jpg'));

      // Hidden files and marker MUST be completely excluded
      expect(extractedNames1.any((name) => name.startsWith('.')), isFalse);
      expect(extractedNames1.contains('.stage3b_marker'), isFalse);
      expect(extractedNames1.contains('.nomedia'), isFalse);
      expect(extractedNames1.contains('.DS_Store'), isFalse);
      // Total files in CBZ must be exactly 3 (2 pages + 1 ComicInfo.xml)
      expect(extractedFiles1.length, equals(3));

      // 2. Structured comic export with hidden directories and marker
      final comicDir = Directory(p.join(tempDir.path, 'comic_structured'))..createSync(recursive: true);
      final chDir = Directory(p.join(comicDir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(chDir.path, '001.png')).writeAsBytesSync([1, 2, 3]);
      File(p.join(chDir.path, '.stage3b_marker')).writeAsStringSync('{"taskId":"task_abc"}');

      // Hidden chapter sub-directory (e.g. backup or staging residue)
      final hiddenSubDir = Directory(p.join(comicDir.path, '.backup_task_ch1'))..createSync(recursive: true);
      File(p.join(hiddenSubDir.path, 'orphan.png')).writeAsBytesSync([7, 8, 9]);

      final details = SingleComicStorageDetails(
        directoryName: 'comic_structured',
        fullPath: comicDir.path,
        title: '结构化导出测试',
        totalBytes: 6,
        totalFiles: 2,
        imageCount: 2,
        chapters: [
          ComicChapterStorageSummary(
            chapterId: 'ch1',
            chapterTitle: '第一话',
            fullPath: chDir.path,
            pageCount: 1,
            totalBytes: 3,
          ),
          ComicChapterStorageSummary(
            chapterId: '.backup_task_ch1',
            chapterTitle: '备份隐藏目录',
            fullPath: hiddenSubDir.path,
            pageCount: 1,
            totalBytes: 3,
          ),
        ],
        rootLooseBytes: 0,
        rootLooseFiles: 0,
        rootLooseFileList: [
          StorageFileItem(
            path: p.join(comicDir.path, '.nomedia'),
            name: '.nomedia',
            bytes: 0,
            extension: '',
            directoryPath: comicDir.path,
            categoryId: 'local_comics',
          ),
        ],
        readingCacheFiles: [],
        readingCacheBytes: 0,
        capturedBackgroundFiles: [],
        autoGeneratedBackgroundFiles: [],
        userImportedBackgroundFiles: [],
        capturedBackgroundBytes: 0,
        autoGeneratedBackgroundBytes: 0,
        userImportedBackgroundBytes: 0,
        imageFavoritesFiles: [],
        imageFavoritesBytes: 0,
        associatedCoverFiles: [],
        associatedCoverBytes: 0,
      );

      final outZipPath = p.join(tempDir.path, 'out_comic.zip');
      final zipFile = await StorageExportService.exportComicStructured(
        details: details,
        options: const ComicExportOptions(
          includeDownloadedChapters: true,
          includeReadingCache: false,
          includeCapturedBackgrounds: false,
          includeAutoGeneratedBackgrounds: false,
          includeUserImportedBackgrounds: false,
          includeImageFavorites: false,
          includeCovers: false,
          formatAsCbz: false,
        ),
        customSavePath: outZipPath,
      );

      expect(zipFile.existsSync(), isTrue);

      final extractDir2 = Directory(p.join(tempDir.path, 'extract_comic'))..createSync(recursive: true);
      _extractZipForTesting(zipFile.path, extractDir2.path);

      final extractedFiles2 = extractDir2.listSync(recursive: true).whereType<File>().toList();
      final extractedNames2 = extractedFiles2.map((f) => p.basename(f.path)).toList();

      // Normal page from normal chapter and metadata files must exist
      expect(extractedNames2, contains('001.png'));
      expect(extractedNames2, contains('ComicInfo.xml'));
      expect(extractedNames2, contains('metadata.json'));
      expect(extractedNames2.any((n) => n.startsWith('.')), isFalse);
      expect(extractedNames2.contains('.stage3b_marker'), isFalse);
      expect(extractedNames2.contains('orphan.png'), isFalse);
    });
  });
}
