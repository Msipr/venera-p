import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/storage/storage_cache_classifier.dart';
import 'package:venera/foundation/storage/storage_cache_conversion_service.dart';
import 'package:venera/foundation/storage/storage_deletion_service.dart';
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/network/images.dart';

// Minimal 67-byte 1x1 RGBA PNG
final kMinimal1x1Png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Manager Stage 3B-2A Data Layer & Acceptance Invariants Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late Database testCacheDb;
    late Database testLocalDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2a_init_');
      App.dataPath = tempInitDir.path;
      App.cachePath = '${tempInitDir.path}/cache';
      Directory(App.cachePath).createSync(recursive: true);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async {
          return tempInitDir.path;
        },
      );

      await appdata.init();
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
    });

    tearDownAll(() async {
      try {
        LocalManager().dispose();
      } catch (_) {}
    });

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2a_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      final localPath = p.join(dataPath, 'local');
      Directory(dataPath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);
      Directory(p.join(cachePath, 'cache')).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      File(p.join(dataPath, 'local_path')).writeAsStringSync(localPath);
      LocalManager().path = localPath;
      CacheManager.instance = null;

      testLocalDb = LocalManager().db;
      testLocalDb.execute('DELETE FROM comics;');
      testLocalDb.execute('''
        CREATE TABLE IF NOT EXISTS comics (
          id TEXT PRIMARY KEY NOT NULL,
          source_key TEXT NOT NULL,
          title TEXT,
          directory_name TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS comic_backgrounds (
          id TEXT PRIMARY KEY NOT NULL,
          comic_id TEXT NOT NULL,
          source_key TEXT NOT NULL,
          file_name TEXT NOT NULL,
          type INTEGER DEFAULT 0,
          path TEXT NOT NULL,
          cache_file_name TEXT,
          is_selected INTEGER DEFAULT 0,
          created_at INTEGER
        );
        CREATE TABLE IF NOT EXISTS image_favorites (
          id TEXT PRIMARY KEY NOT NULL,
          comic_id TEXT NOT NULL,
          source_key TEXT NOT NULL,
          path TEXT NOT NULL,
          created_at INTEGER
        );
      ''');

      testCacheDb = sqlite3.open(p.join(dataPath, 'cache.db'));
      testCacheDb.execute('PRAGMA journal_mode = WAL;');
      testCacheDb.execute('''
        CREATE TABLE IF NOT EXISTS cache (
          key TEXT PRIMARY KEY NOT NULL,
          dir TEXT NOT NULL,
          name TEXT NOT NULL,
          expires INTEGER NOT NULL,
          type TEXT
        );
        CREATE TABLE IF NOT EXISTS chapter_cache_meta (
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          chapter_eid TEXT NOT NULL,
          chapter_title TEXT,
          comic_title TEXT,
          total_pages INTEGER,
          updated_at INTEGER NOT NULL,
          PRIMARY KEY (source_key, comic_id, chapter_eid)
        );
      ''');

      StorageDeletionService.customDataPath = dataPath;
      StorageDeletionService.customCachePath = cachePath;
      StorageDeletionService.customDb = testLocalDb;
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
        CacheManager.instance?.dispose();
      } catch (_) {}
      CacheManager.instance = null;

      try {
        testCacheDb.dispose();
      } catch (_) {}

      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('Scenario 1: 单话漫画在线阅读缓存复用、历史分支兼容与多话隔离', () async {
      const source = 'test_source';
      const singleComicId = 'single_c1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_1'))..createSync(recursive: true);

      // 1. Reader format cache key ending with '@0'
      final p0Key = 'https://img.example.com/slice_0.png@$source@$singleComicId@0';
      File(p.join(cacheSubDir.path, 'slice_0.png')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_1', 'slice_0.png', 9999999999999, ?);",
        [p0Key, StorageCacheType.comicPage],
      );

      // 2. Historical format cache key ending with '@'
      final p1Key = 'https://img.example.com/slice_1.png@$source@$singleComicId@';
      File(p.join(cacheSubDir.path, 'slice_1.png')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_1', 'slice_1.png', 9999999999999, ?);",
        [p1Key, StorageCacheType.comicPage],
      );

      // Cover cache
      final coverKey = 'https://img.example.com/cover.png@$source@$singleComicId';
      File(p.join(cacheSubDir.path, 'cover.png')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_1', 'cover.png', 9999999999999, ?);",
        [coverKey, StorageCacheType.thumbnail],
      );

      var networkDownloadsAttempted = 0;

      // Convert single-episode comic (chapters == null)
      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: singleComicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: p.join(dataPath, 'local'),
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '单话测试漫画',
            'subtitle': '在线缓存转本地',
            'cover': 'https://img.example.com/cover.png',
            'tags': {'分类': ['测试']},
            'chapters': null, // Explicitly single episode
            'sourceKey': source,
            'comicId': singleComicId,
          }));
        },
        customLoadComicPages: (id, ep) async {
          expect(ep, isNull);
          return Res([
            'https://img.example.com/slice_0.png',
            'https://img.example.com/slice_1.png',
          ]);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) {
          networkDownloadsAttempted++;
          throw Exception('Should not download when 100% cache hit');
        },
      );

      expect(result.success, isTrue, reason: 'Failed: ${result.errorMessage}, chapterDetails: ${result.chapterDetails.map((c) => "${c.chapterTitle}: ${c.errorMessage}")}');
      expect(result.totalCacheHits, equals(2));
      expect(result.totalNetworkDownloads, equals(0));
      expect(networkDownloadsAttempted, equals(0));

      // 3. Multi-chapter comic: verify isolation (chapters != null)
      const multiComicId = 'multi_c1';
      // Write Chapter 0 cache
      final ch0p0Key = 'https://img.example.com/ch0.png@$source@$multiComicId@0';
      File(p.join(cacheSubDir.path, 'ch0.png')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_1', 'ch0.png', 9999999999999, ?);",
        [ch0p0Key, StorageCacheType.comicPage],
      );

      // Write cache with single-episode '@' ending (should NOT match chapter 1)
      final ch1p0KeyWithTrailingAt = 'https://img.example.com/ch1.png@$source@$multiComicId@';
      File(p.join(cacheSubDir.path, 'ch1_stale.png')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_1', 'ch1_stale.png', 9999999999999, ?);",
        [ch1p0KeyWithTrailingAt, StorageCacheType.comicPage],
      );

      var multiDownloads = 0;
      final multiResult = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: multiComicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: p.join(dataPath, 'local'),
        selectedChapterIds: ['1'], // Convert chapter 1 only
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '多话测试漫画',
            'cover': 'https://img.example.com/cover.png',
            'tags': {'分类': ['测试']},
            'chapters': {'0': '第 0 话', '1': '第 1 话'},
            'sourceKey': source,
            'comicId': multiComicId,
          }));
        },
        customLoadComicPages: (id, ep) async {
          expect(ep, equals('1'));
          return Res(['https://img.example.com/ch1.png']);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) async* {
          multiDownloads++;
          expect(eid, equals('1'));
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
      );

      expect(multiResult.success, isTrue);
      // Chapter 1 cache did not match the '@' trailing key, so it safely downloaded
      expect(multiResult.totalCacheHits, equals(0));
      expect(multiResult.totalNetworkDownloads, equals(1));
      expect(multiDownloads, equals(1));
    });

    test('Scenario 2: 仅搜索/列表封面的漫画不污染在线正文缓存列表，准确归入 coverPreviewOnly', () async {
      const source = 'picacg';
      const pureCoverComicId = 'pure_cover_123';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_cover'))..createSync(recursive: true);

      // 1. Insert pure cover 3-part cache key
      final coverKey = 'https://picacg.example.com/cover.jpg@$source@$pureCoverComicId';
      File(p.join(cacheSubDir.path, 'cover.jpg')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_cover', 'cover.jpg', 9999999999999, ?);",
        [coverKey, StorageCacheType.thumbnail],
      );

      // 2. Insert another thumbnail with 4 parts but tagged StorageCacheType.thumbnail
      final listThumbKey = 'https://picacg.example.com/preview.jpg@$source@$pureCoverComicId@0';
      File(p.join(cacheSubDir.path, 'preview.jpg')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_cover', 'preview.jpg', 9999999999999, ?);",
        [listThumbKey, StorageCacheType.thumbnail],
      );

      // Verify resolveAggregatedReadingCacheComics filters it out
      final readingComics = await StorageMetadataResolver.resolveAggregatedReadingCacheComics(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );
      expect(readingComics.any((c) => c.comicId == pureCoverComicId), isFalse,
          reason: 'Pure cover comic should not appear in aggregated online reading cache list');

      // Verify resolveSingleComicDetails isolates reading slices from covers
      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent_dir'),
        sourceKey: source,
        comicId: pureCoverComicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );
      expect(details.readingCacheFiles, isEmpty);
      expect(details.readingCacheBytes, equals(0));
      expect(details.associatedCoverFiles.length, equals(2));
      expect(details.associatedCoverBytes, equals(kMinimal1x1Png.length * 2));

      // Verify resolveUnifiedComicEntities classifies it as coverPreviewOnly
      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
        knownSourceKeys: {source},
      );
      final entity = entities.firstWhere((e) => e.comicId == pureCoverComicId);
      expect(entity.kind, equals(StorageComicEntityKind.coverPreviewOnly));
      expect(entity.readingCacheFiles, equals(0));
      expect(entity.coverThumbnailFiles, equals(2));
      expect(entity.reclaimableCacheBytes, equals(kMinimal1x1Png.length * 2));
    });

    test('Scenario 3: deleteComicReadingCache 正文清理零误伤（受保护资产与封面完整保留）', () async {
      const source = 'source_test';
      const comicId = 'mixed_comic_3';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_3'))..createSync(recursive: true);

      // 1. Reading slice cache
      final readingKey = 'https://example.com/page1.jpg@$source@$comicId@ch1';
      final readingFile = File(p.join(cacheSubDir.path, 'p1.jpg'))..writeAsBytesSync(List.filled(1000, 1));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_3', 'p1.jpg', 9999999999999, ?);",
        [readingKey, StorageCacheType.comicPage],
      );

      // 2. Comic cover cache
      final coverKey = 'https://example.com/cover.jpg@$source@$comicId';
      final coverFile = File(p.join(cacheSubDir.path, 'cover.jpg'))..writeAsBytesSync(List.filled(500, 2));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_3', 'cover.jpg', 9999999999999, ?);",
        [coverKey, StorageCacheType.thumbnail],
      );

      // 3. Other comic reading cache
      final otherKey = 'https://example.com/other.jpg@$source@other_comic_9@ch1';
      final otherFile = File(p.join(cacheSubDir.path, 'other.jpg'))..writeAsBytesSync(List.filled(800, 3));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_3', 'other.jpg', 9999999999999, ?);",
        [otherKey, StorageCacheType.comicPage],
      );

      // 4. Background asset
      final bgDir = Directory(p.join(dataPath, 'backgrounds'))..createSync(recursive: true);
      final bgFile = File(p.join(bgDir.path, 'bg1.jpg'))..writeAsBytesSync(List.filled(2000, 4));
      testLocalDb.execute(
        "INSERT INTO comic_backgrounds (id, comic_id, source_key, file_name, created_at) VALUES (?, ?, ?, ?, ?);",
        ['bg_1', comicId, source, 'bg1.jpg', DateTime.now().millisecondsSinceEpoch],
      );

      // 5. Image favorite asset
      final favDir = Directory(p.join(dataPath, 'favorites'))..createSync(recursive: true);
      final favFile = File(p.join(favDir.path, 'fav1.jpg'))..writeAsBytesSync(List.filled(1500, 5));
      testLocalDb.execute(
        "INSERT INTO image_favorites (id, comic_id, source_key, path) VALUES (?, ?, ?, ?);",
        ['fav_1', comicId, source, favFile.path],
      );

      // Execute deleteComicReadingCache
      final delResult = await StorageDeletionService.deleteComicReadingCache(
        sourceKey: source,
        comicId: comicId,
      );

      expect(delResult.success, isTrue);
      expect(delResult.deletedFiles, equals(1));
      expect(delResult.deletedBytes, equals(1000));

      // Assert reading cache is gone
      expect(readingFile.existsSync(), isFalse);
      final readingRows = testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [readingKey]);
      expect(readingRows, isEmpty);

      // Assert cover cache is intact
      expect(coverFile.existsSync(), isTrue);
      final coverRows = testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [coverKey]);
      expect(coverRows, isNotEmpty);

      // Assert background file & DB row are intact
      expect(bgFile.existsSync(), isTrue);
      final bgRows = testLocalDb.select("SELECT * FROM comic_backgrounds WHERE id = 'bg_1';");
      expect(bgRows, isNotEmpty);

      // Assert image favorite file & DB row are intact
      expect(favFile.existsSync(), isTrue);
      final favRows = testLocalDb.select("SELECT * FROM image_favorites WHERE id = 'fav_1';");
      expect(favRows, isNotEmpty);

      // Assert other comic reading cache is intact
      expect(otherFile.existsSync(), isTrue);
      final otherRows = testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [otherKey]);
      expect(otherRows, isNotEmpty);
    });

    test('Scenario 4: deleteComicReadingCacheChapter 单章精确清理与未识别项 fail-closed 保护', () async {
      const source = 'source_test';
      const comicId = 'multi_ch_comic';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_4'))..createSync(recursive: true);

      // Ch1 reading cache
      final ch1Key = 'https://example.com/ch1_p0.jpg@$source@$comicId@ch1';
      final ch1File = File(p.join(cacheSubDir.path, 'ch1_p0.jpg'))..writeAsBytesSync(List.filled(1000, 1));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_4', 'ch1_p0.jpg', 9999999999999, ?);",
        [ch1Key, StorageCacheType.comicPage],
      );

      // Ch2 reading cache
      final ch2Key = 'https://example.com/ch2_p0.jpg@$source@$comicId@ch2';
      final ch2File = File(p.join(cacheSubDir.path, 'ch2_p0.jpg'))..writeAsBytesSync(List.filled(1500, 2));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_4', 'ch2_p0.jpg', 9999999999999, ?);",
        [ch2Key, StorageCacheType.comicPage],
      );

      // Unclassified key
      final unclassifiedKey = 'https://example.com/unclassified_image.jpg';
      final unclassifiedFile = File(p.join(cacheSubDir.path, 'unclassified.jpg'))..writeAsBytesSync(List.filled(700, 3));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_4', 'unclassified.jpg', 9999999999999, NULL);",
        [unclassifiedKey],
      );

      // Delete chapter ch1 only
      final result = await StorageDeletionService.deleteComicReadingCacheChapter(
        sourceKey: source,
        comicId: comicId,
        chapterEid: 'ch1',
      );

      expect(result.success, isTrue);
      expect(result.deletedFiles, equals(1));
      expect(result.deletedBytes, equals(1000));

      // Ch1 file & DB entry deleted
      expect(ch1File.existsSync(), isFalse);
      expect(testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [ch1Key]), isEmpty);

      // Ch2 file & DB entry preserved
      expect(ch2File.existsSync(), isTrue);
      expect(testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [ch2Key]), isNotEmpty);

      // Unclassified item preserved
      expect(unclassifiedFile.existsSync(), isTrue);
      expect(testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [unclassifiedKey]), isNotEmpty);
    });

    test('Scenario 5: 历史 type IS NULL 与 URL 含 @ 边界分类及精确定点清理', () async {
      const source = 'source_test';
      const comicId = 'at_url_comic';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_5'))..createSync(recursive: true);

      // Key with '@' in URL and type IS NULL (legacy record)
      final atKey = 'https://example.com/image@2x.jpg@$source@$comicId@ch1';
      final atFile = File(p.join(cacheSubDir.path, 'at_p0.jpg'))..writeAsBytesSync(List.filled(1200, 1));
      testCacheDb.execute(
        "INSERT INTO cache VALUES (?, 'bucket_5', 'at_p0.jpg', 9999999999999, NULL);",
        [atKey],
      );

      // 1. StorageCacheClassifier.classifySingleComic
      final parsedSingle = StorageCacheClassifier.classifySingleComic(
        key: atKey,
        type: null,
        targetSourceKey: source,
        targetComicId: comicId,
      );
      expect(parsedSingle.category, equals(StorageCacheCategory.readingSlice));
      expect(parsedSingle.imageKeyOrUrl, equals('https://example.com/image@2x.jpg'));
      expect(parsedSingle.sourceKey, equals(source));
      expect(parsedSingle.comicId, equals(comicId));
      expect(parsedSingle.chapterEid, equals('ch1'));

      // 2. StorageCacheClassifier.classifyGlobal with knownSourceKeys
      final parsedGlobal = StorageCacheClassifier.classifyGlobal(
        key: atKey,
        type: null,
        knownSourceKeys: {source},
      );
      expect(parsedGlobal.category, equals(StorageCacheCategory.readingSlice));
      expect(parsedGlobal.sourceKey, equals(source));
      expect(parsedGlobal.comicId, equals(comicId));
      expect(parsedGlobal.chapterEid, equals('ch1'));

      // 3. Deletion service targets and cleans it cleanly
      final delResult = await StorageDeletionService.deleteComicReadingCacheChapter(
        sourceKey: source,
        comicId: comicId,
        chapterEid: 'ch1',
      );
      expect(delResult.success, isTrue);
      expect(delResult.deletedFiles, equals(1));
      expect(atFile.existsSync(), isFalse);
      expect(testCacheDb.select("SELECT * FROM cache WHERE key = ?;", [atKey]), isEmpty);
    });

    test('Scenario 6: CacheManager.findCache 零回归与 CacheManager.clear() 联动清理', () async {
      final cm = CacheManager();

      // Write cache with type tags
      const comicKey = 'test_key_comic_page';
      const thumbKey = 'test_key_thumbnail';
      await cm.writeCache(comicKey, [10, 20, 30], 7 * 24 * 3600 * 1000, null, StorageCacheType.comicPage);
      await cm.writeCache(thumbKey, [40, 50, 60], 7 * 24 * 3600 * 1000, null, StorageCacheType.thumbnail);

      // findCache hit and content verification
      final comicFile = await cm.findCache(comicKey);
      expect(comicFile, isNotNull);
      expect(await comicFile!.readAsBytes(), equals([10, 20, 30]));

      final thumbFile = await cm.findCache(thumbKey);
      expect(thumbFile, isNotNull);
      expect(await thumbFile!.readAsBytes(), equals([40, 50, 60]));

      // Insert chapter metadata
      cm.recordChapterMetadata(
        sourceKey: 'test_src',
        comicId: 'test_cid',
        chapterEid: 'test_eid',
        chapterTitle: '第一话',
        comicTitle: '漫画标题',
        totalPages: 24,
      );

      final metaBefore = cm.getChapterMetadataForComic(sourceKey: 'test_src', comicId: 'test_cid');
      expect(metaBefore['test_eid']?.chapterTitle, equals('第一话'));
      expect(metaBefore['test_eid']?.totalPages, equals(24));

      // Call CacheManager.clear()
      await cm.clear();

      // Assert both cache and chapter_cache_meta are completely cleared
      expect(await cm.findCache(comicKey), isNull);
      expect(await cm.findCache(thumbKey), isNull);
      expect(comicFile.existsSync(), isFalse);
      expect(thumbFile.existsSync(), isFalse);

      final metaAfter = cm.getChapterMetadataForComic(sourceKey: 'test_src', comicId: 'test_cid');
      expect(metaAfter, isEmpty);
    });

    test('Scenario 7: 方案 B 离线章节元数据 Upsert 防御、完成度三态判定与实体聚合', () async {
      final cm = CacheManager();
      const source = 'src_meta';
      const cid = 'comic_meta_7';

      // 1. Initial write of metadata
      cm.recordChapterMetadata(
        sourceKey: source,
        comicId: cid,
        chapterEid: 'ch1',
        chapterTitle: '第01话 诞生',
        comicTitle: '元数据漫画',
        totalPages: 12,
      );

      var meta = cm.getChapterMetadataForComic(sourceKey: source, comicId: cid);
      expect(meta['ch1']?.chapterTitle, equals('第01话 诞生'));
      expect(meta['ch1']?.comicTitle, equals('元数据漫画'));
      expect(meta['ch1']?.totalPages, equals(12));

      // 2. Defensive Upsert: empty title, null comicTitle, 0 totalPages must NOT overwrite valid values
      cm.recordChapterMetadata(
        sourceKey: source,
        comicId: cid,
        chapterEid: 'ch1',
        chapterTitle: '   ',
        comicTitle: null,
        totalPages: 0,
      );

      meta = cm.getChapterMetadataForComic(sourceKey: source, comicId: cid);
      expect(meta['ch1']?.chapterTitle, equals('第01话 诞生'), reason: 'Blank title must not overwrite valid title');
      expect(meta['ch1']?.comicTitle, equals('元数据漫画'), reason: 'Null comicTitle must not overwrite valid title');
      expect(meta['ch1']?.totalPages, equals(12), reason: 'Zero totalPages must not overwrite valid totalPages');

      // 3. Valid update: updating totalPages to 15
      cm.recordChapterMetadata(
        sourceKey: source,
        comicId: cid,
        chapterEid: 'ch1',
        totalPages: 15,
      );
      meta = cm.getChapterMetadataForComic(sourceKey: source, comicId: cid);
      expect(meta['ch1']?.totalPages, equals(15));
      expect(meta['ch1']?.chapterTitle, equals('第01话 诞生'));

      // 4. Create reading slices for ch1 (15 pages cached -> 'complete')
      // and ch2 (5 pages cached, totalPages = 10 -> 'partial')
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_7'))..createSync(recursive: true);
      for (int i = 0; i < 15; i++) {
        final k = 'https://example.com/ch1_$i.jpg@$source@$cid@ch1';
        File(p.join(cacheSubDir.path, 'ch1_$i.jpg')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute(
          "INSERT INTO cache VALUES (?, 'bucket_7', 'ch1_$i.jpg', 9999999999999, ?);",
          [k, StorageCacheType.comicPage],
        );
      }

      cm.recordChapterMetadata(
        sourceKey: source,
        comicId: cid,
        chapterEid: 'ch2',
        chapterTitle: '第02话 进展',
        comicTitle: '元数据漫画',
        totalPages: 10,
      );
      for (int i = 0; i < 5; i++) {
        final k = 'https://example.com/ch2_$i.jpg@$source@$cid@ch2';
        File(p.join(cacheSubDir.path, 'ch2_$i.jpg')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute(
          "INSERT INTO cache VALUES (?, 'bucket_7', 'ch2_$i.jpg', 9999999999999, ?);",
          [k, StorageCacheType.comicPage],
        );
      }

      // Resolve single comic details
      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent'),
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(details.readingChapters.length, equals(2));
      final ch1Group = details.readingChapters.firstWhere((c) => c.chapterEid == 'ch1');
      expect(ch1Group.chapterTitle, equals('第01话 诞生'));
      expect(ch1Group.totalPages, equals(15));
      expect(ch1Group.cachedPages, equals(15));
      expect(ch1Group.completeness, equals('complete'));

      final ch2Group = details.readingChapters.firstWhere((c) => c.chapterEid == 'ch2');
      expect(ch2Group.chapterTitle, equals('第02话 进展'));
      expect(ch2Group.totalPages, equals(10));
      expect(ch2Group.cachedPages, equals(5));
      expect(ch2Group.completeness, equals('partial'));

      // Resolve unified comic entities
      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
        knownSourceKeys: {source},
      );
      final entity = entities.firstWhere((e) => e.comicId == cid);
      expect(entity.kind, equals(StorageComicEntityKind.substantialContent));
      expect(entity.readingChapters.length, equals(2));
      expect(entity.readingCacheFiles, equals(20));
      expect(entity.title, equals('元数据漫画'));
    });

    test('Scenario 8: 旧缓存无元数据兜底（unknown 状态、不虚构页数、不抛出异常）', () async {
      const source = 'source_legacy';
      const cid = 'legacy_no_meta_comic';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_8'))..createSync(recursive: true);

      // Create 3 cached slices for chapter 'old_ch_1' without any row in chapter_cache_meta
      for (int i = 0; i < 3; i++) {
        final k = 'https://example.com/legacy_$i.jpg@$source@$cid@old_ch_1';
        File(p.join(cacheSubDir.path, 'legacy_$i.jpg')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute(
          "INSERT INTO cache VALUES (?, 'bucket_8', 'legacy_$i.jpg', 9999999999999, ?);",
          [k, StorageCacheType.comicPage],
        );
      }

      // 1. Verify resolveSingleComicDetails handles missing meta gracefully
      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent'),
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(details.readingChapters.length, equals(1));
      final group = details.readingChapters.first;
      expect(group.chapterEid, equals('old_ch_1'));
      expect(group.chapterTitle, isNull);
      expect(group.totalPages, isNull);
      expect(group.cachedPages, equals(3));
      expect(group.completeness, equals('unknown'));

      // 2. Verify resolveUnifiedComicEntities handles missing meta gracefully
      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
        knownSourceKeys: {source},
      );

      final entity = entities.firstWhere((e) => e.comicId == cid);
      expect(entity.readingChapters.length, equals(1));
      final entGroup = entity.readingChapters.first;
      expect(entGroup.chapterEid, equals('old_ch_1'));
      expect(entGroup.totalPages, isNull);
      expect(entGroup.completeness, equals('unknown'));
      expect(entGroup.cachedPages, equals(3));
      expect(entGroup.totalBytes, equals(kMinimal1x1Png.length * 3));
    });
  });
}
