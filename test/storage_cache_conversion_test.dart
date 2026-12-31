import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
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

  group('Storage Manager Stage 3B-1: Mode B Online Cache to Local Conversion Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database cacheDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_conv_init_');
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
      StorageResourceLeaseManager.resetAll();
      ActiveTaskTracker.resetAll();
      CacheManager.instance = null;

      tempDir = await Directory.systemTemp.createTemp('storage_cache_conversion_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      localPath = p.join(tempDir.path, 'local');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      File(p.join(dataPath, 'local_path')).writeAsStringSync(localPath);
      await LocalManager().init();
      LocalManager().path = localPath;
      LocalManager().db.execute('DELETE FROM comics;');

      cacheDb = sqlite3.open(p.join(dataPath, 'cache.db'));
      cacheDb.execute('''
        CREATE TABLE IF NOT EXISTS cache (
          key TEXT PRIMARY KEY NOT NULL,
          dir TEXT NOT NULL,
          name TEXT NOT NULL,
          expires INTEGER NOT NULL,
          type TEXT
        );
      ''');

      // Custom test validator default
      StorageCacheConversionService.imageDecoderValidator = (bytes) async {
        return bytes.isNotEmpty && bytes.length >= 8 && bytes[0] == 0x89;
      };

      StorageResourceLeaseManager.resetAll();
      ActiveTaskTracker.resetAll();
      CacheManager.instance = null;
    });

    tearDown(() async {
      StorageCacheConversionService.testRollbackHook = null;
      StorageCacheConversionService.testConversionPauseHook = null;
      StorageCacheConversionService.testManifestReadHook = null;
      StorageCacheConversionService.testManifestWriteHook = null;
      StorageResourceLeaseManager.resetAll();
      ActiveTaskTracker.resetAll();
      CacheManager.instance = null;
      try {
        cacheDb.dispose();
      } catch (_) {}
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('1. 同步原子三方互斥租约测试 (StorageResourceLeaseManager 3-way symmetric exclusion)', () {
      const source = 'test_source';
      const comicA = 'comic_101';
      const comicB = 'comic_102';

      // 1.1 Acquisition & Release of conversion lease
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, comicA), isFalse);
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicA), isTrue);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, comicA), isTrue);
      expect(ActiveTaskTracker.hasActiveTransferTasks, isTrue);

      // Re-acquisition on same comic is rejected
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicA), isFalse);
      // Different comic is permitted
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicB), isTrue);
      StorageResourceLeaseManager.releaseConversionLease(source, comicB);

      // 1.2 Conversion lease blocks comic delete lease on same comic
      expect(StorageResourceLeaseManager.tryAcquireComicDeleteLease(source, comicA), isFalse);
      // Different comic delete lease is permitted
      expect(StorageResourceLeaseManager.tryAcquireComicDeleteLease(source, comicB), isTrue);
      StorageResourceLeaseManager.releaseComicDeleteLease(source, comicB);

      // 1.3 Conversion lease blocks global wipe lease
      expect(StorageResourceLeaseManager.tryAcquireGlobalWipeLease(), isFalse);

      // 1.4 Batch comic delete leases rejected if any comic has conversion lease
      expect(
        StorageResourceLeaseManager.tryAcquireAllComicDeleteLeases({
          (source, comicB),
          (source, comicA),
        }),
        isFalse,
      );

      // 1.5 Release conversion lease
      StorageResourceLeaseManager.releaseConversionLease(source, comicA);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, comicA), isFalse);
      expect(ActiveTaskTracker.hasActiveTransferTasks, isFalse);

      // 1.6 Global wipe lease blocks conversion lease
      expect(StorageResourceLeaseManager.tryAcquireGlobalWipeLease(), isTrue);
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicA), isFalse);
      StorageResourceLeaseManager.releaseGlobalWipeLease();

      // 1.7 Comic delete lease blocks conversion lease
      expect(StorageResourceLeaseManager.tryAcquireComicDeleteLease(source, comicA), isTrue);
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicA), isFalse);
      StorageResourceLeaseManager.releaseComicDeleteLease(source, comicA);

      // After release, conversion lease can be acquired again
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicA), isTrue);
      StorageResourceLeaseManager.releaseConversionLease(source, comicA);
    });

    test('2. 首次转换纯在线漫画（100% 缓存命中，0 网络下载，原缓存只读复制完整保留）', () async {
      const source = 'src_pure_cache';
      const cid = 'comic_1';

      // Setup cache files for 2 pages in chapter 'ch1'
      final ch1p0Key = 'img_ch1_0@$source@$cid@ch1';
      final ch1p1Key = 'img_ch1_1@$source@$cid@ch1';
      final coverKey = 'cover_img@$source@$cid';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_1'))..createSync(recursive: true);
      final p0File = File(p.join(cacheSubDir.path, 'slice_0.png'))..writeAsBytesSync(kMinimal1x1Png);
      final p1File = File(p.join(cacheSubDir.path, 'slice_1.png'))..writeAsBytesSync(kMinimal1x1Png);
      final coverFile = File(p.join(cacheSubDir.path, 'slice_cover.png'))..writeAsBytesSync(kMinimal1x1Png);

      cacheDb.execute("INSERT INTO cache VALUES ('$ch1p0Key', 'bucket_1', 'slice_0.png', 9999999999999, 'image/png');");
      cacheDb.execute("INSERT INTO cache VALUES ('$ch1p1Key', 'bucket_1', 'slice_1.png', 9999999999999, 'image/png');");
      cacheDb.execute("INSERT INTO cache VALUES ('$coverKey', 'bucket_1', 'slice_cover.png', 9999999999999, 'image/png');");

      var networkDownloadsAttempted = 0;

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '全缓存测试漫画',
            'subtitle': '在线缓存转本地',
            'cover': 'cover_img',
            'tags': {'分类': ['测试']},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async {
          expect(ep, equals('ch1'));
          return Res(['img_ch1_0', 'img_ch1_1']);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) {
          networkDownloadsAttempted++;
          throw Exception('Should not download when 100% cache hit');
        },
      );

      // Verify result
      expect(result.success, isTrue);
      expect(result.totalCacheHits, equals(2));
      expect(result.totalNetworkDownloads, equals(0));
      expect(networkDownloadsAttempted, equals(0));
      expect(result.chapterDetails.length, equals(1));
      expect(result.chapterDetails.first.isSuccess, isTrue);
      expect(result.coverStatusMessage, contains('从在线缓存复用封面'));

      // Verify physical files in LocalManager path
      final comicDir = Directory(result.targetDirectory!);
      expect(comicDir.existsSync(), isTrue);

      final chDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')));
      expect(chDir.existsSync(), isTrue);

      final files = chDir.listSync().whereType<File>().toList();
      expect(files.length, equals(2));
      expect(files.any((f) => p.basename(f.path).startsWith('0')), isTrue);
      expect(files.any((f) => p.basename(f.path).startsWith('1')), isTrue);

      // Verify staging directory was renamed and does not exist
      final stagingDir = Directory(p.join(comicDir.path, '.stage3b_staging_ch1'));
      expect(stagingDir.existsSync(), isFalse);

      // Verify original cache files were NOT touched or deleted
      expect(p0File.existsSync(), isTrue);
      expect(p1File.existsSync(), isTrue);
      expect(coverFile.existsSync(), isTrue);

      // Verify lease is fully released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('3. 部分缓存命中 + 网络补全缺失页（页序对齐 0..N-1 且统计准确）', () async {
      const source = 'src_partial_cache';
      const cid = 'comic_2';

      // 3 pages: page 0 (cache hit), page 1 (cache miss -> network download), page 2 (cache hit)
      final p0Key = 'img_p0@$source@$cid@ch1';
      final p2Key = 'img_p2@$source@$cid@ch1';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_2'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'p2.png')).writeAsBytesSync(kMinimal1x1Png);

      cacheDb.execute("INSERT INTO cache VALUES ('$p0Key', 'bucket_2', 'p0.png', 9999999999999, 'image/png');");
      cacheDb.execute("INSERT INTO cache VALUES ('$p2Key', 'bucket_2', 'p2.png', 9999999999999, 'image/png');");

      var networkDownloadCount = 0;

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '补全测试漫画',
            'cover': 'cover_p0',
            'tags': {},
            'chapters': {'ch1': '第一话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async {
          return Res(['img_p0', 'img_p1_missing', 'img_p2']);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) async* {
          expect(imageKey, equals('img_p1_missing'));
          networkDownloadCount++;
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
        customLoadThumbnail: (coverKey, sourceKey, cid) async* {
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
      );

      expect(result.success, isTrue);
      expect(result.totalCacheHits, equals(2));
      expect(result.totalNetworkDownloads, equals(1));
      expect(networkDownloadCount, equals(1));

      final comicDir = Directory(result.targetDirectory!);
      final chDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')));
      final chFiles = chDir.listSync().whereType<File>().toList();
      expect(chFiles.length, equals(3));

      final names = chFiles.map((f) => p.basename(f.path)).toList()..sort();
      expect(names, equals(['0.png', '1.png', '2.png']));
    });

    test('4. 损坏/截断缓存图片检测与网络重下载回退', () async {
      const source = 'src_corrupt_cache';
      const cid = 'comic_3';

      final p0Key = 'corrupt_img@$source@$cid@ch1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_corrupt'))..createSync(recursive: true);
      // Write corrupted 4-byte garbage file
      File(p.join(cacheSubDir.path, 'corrupt.png')).writeAsBytesSync([0x00, 0x01, 0x02, 0x03]);
      cacheDb.execute("INSERT INTO cache VALUES ('$p0Key', 'bucket_corrupt', 'corrupt.png', 9999999999999, 'image/png');");

      var networkFallbackCalled = false;

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '损坏缓存回退漫画',
            'cover': 'cover_key',
            'tags': {},
            'chapters': {'ch1': '第一话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['corrupt_img']),
        customDownloadImage: (imageKey, sourceKey, comicId, eid) async* {
          networkFallbackCalled = true;
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
        customLoadThumbnail: (coverKey, sourceKey, cid) async* {
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
      );

      expect(result.success, isTrue);
      // Cache hit must be 0 because corrupt file was rejected by validator
      expect(result.totalCacheHits, equals(0));
      expect(result.totalNetworkDownloads, equals(1));
      expect(networkFallbackCalled, isTrue);
    });

    test('5. 单页下载失败单章隔离（失败章节回滚，已成功章节提交不误伤）', () async {
      const source = 'src_isolate_failure';
      const cid = 'comic_4';

      final ch1p0Key = 'ch1_p0@$source@$cid@ch1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_iso'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'ch1_0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch1p0Key', 'bucket_iso', 'ch1_0.png', 9999999999999, 'image/png');");

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '章节隔离测试漫画',
            'cover': 'cover_key',
            'tags': {},
            'chapters': {
              'ch1': '第 1 话',
              'ch2': '第 2 话',
            },
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async {
          if (ep == 'ch1') return Res(['ch1_p0']);
          return Res(['ch2_missing_failing']);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) async* {
          // ch2 network download fails
          throw Exception('Simulated Network Socket Timeout');
        },
      );

      // Overall task has partial success
      expect(result.success, isTrue);
      expect(result.chapterDetails.length, equals(2));
      expect(result.chapterDetails[0].isSuccess, isTrue);
      expect(result.chapterDetails[1].isSuccess, isFalse);
      expect(result.chapterDetails[1].errorMessage, contains('Simulated Network Socket Timeout'));

      final comicDir = Directory(result.targetDirectory!);
      // ch1 folder must exist
      final ch1Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')));
      expect(ch1Dir.existsSync(), isTrue);

      // ch2 folder must NOT exist
      final ch2Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch2')));
      expect(ch2Dir.existsSync(), isFalse);

      // ch2 staging directory must be cleaned up
      final ch2Staging = Directory(p.join(comicDir.path, '.stage3b_staging_ch2'));
      expect(ch2Staging.existsSync(), isFalse);

      // Verify lease is released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('6. 增量合入已有 LocalComic（目录复用、章节去重增量更新）', () async {
      const source = 'src_merge';
      const cid = 'comic_5';

      // Pre-create existing local comic with ch1
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(comicDir.path, 'cover.png')).writeAsBytesSync(kMinimal1x1Png);

      final localDb = sqlite3.open(p.join(dataPath, 'local.db'));
      localDb.execute('''
        INSERT INTO comics VALUES (
          '$cid', '已有漫画', '', '[]', '${source}_$cid',
          '{"allChapters":{"ch1":"第 1 话","ch2":"第 2 话"}}',
          'cover.png', ${ComicType.fromKey(source).value}, '["ch1"]', 1000
        );
      ''');
      localDb.dispose();

      // Convert ch2 with cache hit
      final ch2Key = 'ch2_img@$source@$cid@ch2';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_merge'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'ch2.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch2Key', 'bucket_merge', 'ch2.png', 9999999999999, 'image/png');");

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        selectedChapterIds: ['ch2'],
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '已有漫画',
            'cover': 'cover.png',
            'tags': {},
            'chapters': {
              'ch1': '第 1 话',
              'ch2': '第 2 话',
            },
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['ch2_img']),
      );

      expect(result.success, isTrue);
      expect(result.coverStatusMessage, contains('保留原本地封面'));

      // Verify ch2 was added
      final ch2Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch2')));
      expect(ch2Dir.existsSync(), isTrue);

      // Verify downloadedChapters in local.db has both ch1 and ch2 without duplicates
      final verifyDb = sqlite3.open(p.join(dataPath, 'local.db'));
      final rows = verifyDb.select('SELECT downloadedChapters FROM comics WHERE id = ?;', [cid]);
      verifyDb.dispose();

      expect(rows.isNotEmpty, isTrue);
      final downloadedJson = jsonDecode(rows.first['downloadedChapters'] as String) as List<dynamic>;
      expect(downloadedJson, containsAll(['ch1', 'ch2']));
      expect(downloadedJson.length, equals(2));
    });

    test('7. 协作式取消与暂存目录回滚清理', () async {
      const source = 'src_cancel';
      const cid = 'comic_6';

      final cancelToken = CancellationToken();

      var pageLoadCalled = false;
      int thumbnailLoadCount = 0;

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        cancellationToken: cancelToken,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '取消测试漫画',
            'cover': 'cov',
            'tags': {},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async {
          pageLoadCalled = true;
          // Trigger cancellation right when pages are loaded
          cancelToken.cancel();
          return Res(['p0', 'p1']);
        },
        customLoadThumbnail: (coverKey, sourceKey, comicId) async* {
          thumbnailLoadCount++;
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) async* {
          yield ImageDownloadProgress(currentBytes: 100, totalBytes: 100, imageBytes: kMinimal1x1Png);
        },
      );

      expect(pageLoadCalled, isTrue);
      expect(thumbnailLoadCount, equals(0));
      expect(result.success, isFalse);

      // Staging directory must NOT remain
      final stagingDir = Directory(p.join(localPath, '${source}_$cid', '.stage3b_staging_ch1'));
      expect(stagingDir.existsSync(), isFalse);

      // Formal local comic directory must NOT be created or retained when 0 chapters succeed
      final comicDir = Directory(p.join(localPath, '取消测试漫画'));
      expect(comicDir.existsSync(), isFalse);
      expect(Directory(localPath).listSync().isEmpty, isTrue);

      // Lease must be freed
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('8. 单集漫画转换 (chapters == null) 不覆盖根目录', () async {
      const source = 'src_single_ep';
      const cid = 'comic_7';

      final p0Key = 'p0@$source@$cid@';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_single'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'single_0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$p0Key', 'bucket_single', 'single_0.png', 9999999999999, 'image/png');");

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '单集测试漫画',
            'cover': 'single_cov',
            'tags': {},
            'chapters': null, // Single episode
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      expect(result.success, isTrue);
      final comicDir = Directory(result.targetDirectory!);
      expect(comicDir.existsSync(), isTrue);

      final files = comicDir.listSync().whereType<File>().toList();
      expect(files.any((f) => p.basename(f.path).startsWith('0')), isTrue);
    });

    test('9. 漫画源或详情获取失败优雅处理', () async {
      const source = 'src_non_existent';
      const cid = 'comic_8';

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res.error('Remote Server 500 Error');
        },
      );

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Remote Server 500 Error'));
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('10. 聚合正文切片解析测试 (StorageMetadataResolver.resolveAggregatedReadingCacheComics)', () async {
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_agg'))..createSync(recursive: true);
      final f1 = File(p.join(cacheSubDir.path, 'f1.jpg'))..writeAsBytesSync([1, 2, 3, 4, 5]);
      final f2 = File(p.join(cacheSubDir.path, 'f2.jpg'))..writeAsBytesSync([1, 2, 3, 4, 5, 6, 7]);

      // Add two slices for comic_A under source_1
      cacheDb.execute("INSERT INTO cache VALUES ('img1@src1@comic_A@ch1', 'bucket_agg', 'f1.jpg', 9999999999999, 'image/jpeg');");
      cacheDb.execute("INSERT INTO cache VALUES ('img2@src1@comic_A@ch1', 'bucket_agg', 'f2.jpg', 9999999999999, 'image/jpeg');");

      // Add slice for comic_B under source_2
      cacheDb.execute("INSERT INTO cache VALUES ('img3@src2@comic_B@', 'bucket_agg', 'f1.jpg', 9999999999999, 'image/jpeg');");

      final aggregated = await StorageMetadataResolver.resolveAggregatedReadingCacheComics(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(aggregated.length, equals(2));

      final comicA = aggregated.firstWhere((a) => a.comicId == 'comic_A' && a.sourceKey == 'src1');
      expect(comicA.fileCount, equals(2));
      expect(comicA.totalBytes, equals(f1.lengthSync() + f2.lengthSync()));

      final comicB = aggregated.firstWhere((a) => a.comicId == 'comic_B' && a.sourceKey == 'src2');
      expect(comicB.fileCount, equals(1));
      expect(comicB.totalBytes, equals(f1.lengthSync()));
    });

    test('11. 规则 VI.1 确定性封面降级回退（网络与缓存封面均缺失时降级为第 0 页）', () async {
      const source = 'src_cover_degrade';
      const cid = 'comic_11';

      final p0Key = 'p0@$source@$cid@ch1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_cov'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$p0Key', 'bucket_cov', 'p0.png', 9999999999999, 'image/png');");

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '封面降级漫画',
            'cover': 'unreachable_cover_key',
            'tags': {},
            'chapters': {'ch1': '第一话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      expect(result.success, isTrue);
      expect(result.coverStatusMessage, contains('已使用正文首页作为本地封面'));

      final comicDir = Directory(result.targetDirectory!);
      final coverFiles = comicDir.listSync().whereType<File>().where((f) => p.basename(f.path).startsWith('cover')).toList();
      expect(coverFiles.isNotEmpty, isTrue);
      expect(coverFiles.first.lengthSync(), equals(kMinimal1x1Png.length));
    });

    test('12. 规则 VI.2 归属缺失键删除防护（deleteNetworkCacheKeys 遇到不可解析归属键报错拒绝）', () async {
      // Key with unknown attribution format (not matching standard or synthetic test patterns)
      const unknownKey = 'random_orphan_key_without_at_symbol';

      final res = await StorageDeletionService.deleteNetworkCacheKeys(cacheKeys: [unknownKey]);
      expect(res.success, isFalse);
      expect(res.failures.first.reason, contains('存在无法解析漫画归属的缓存 Key'));
    });

    test('13. 跨多漫画批量删除部分租约失败整批零删除（服务层集成）', () async {
      const source = 'src_batch_lease';
      const comicA = 'comic_a';
      const comicB = 'comic_b';

      final keyA = 'p0@$source@$comicA@ep1';
      final keyB = 'p0@$source@$comicB@ep1';

      final cacheDirA = Directory(p.join(cachePath, 'cache', 'bucket_a'))..createSync(recursive: true);
      final fileA = File(p.join(cacheDirA.path, 'f_a.bin'))..writeAsBytesSync([1, 2, 3]);
      cacheDb.execute("INSERT INTO cache VALUES ('$keyA', 'bucket_a', 'f_a.bin', 9999999999999, 'application/octet-stream');");

      final cacheDirB = Directory(p.join(cachePath, 'cache', 'bucket_b'))..createSync(recursive: true);
      final fileB = File(p.join(cacheDirB.path, 'f_b.bin'))..writeAsBytesSync([4, 5, 6]);
      cacheDb.execute("INSERT INTO cache VALUES ('$keyB', 'bucket_b', 'f_b.bin', 9999999999999, 'application/octet-stream');");

      // Comic B holds a conversion lease
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, comicB), isTrue);

      // Attempt to batch delete keys for Comic A and Comic B
      final res = await StorageDeletionService.deleteNetworkCacheKeys(
        cacheKeys: [keyA, keyB],
        dbOverride: cacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      // Entire batch must fail
      expect(res.success, isFalse);
      expect(res.deletedFiles, equals(0));
      expect(res.deletedBytes, equals(0));

      // Physical files and DB records for BOTH A and B must remain untouched (zero deletion)
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);
      final rowsA = cacheDb.select('SELECT key FROM cache WHERE key = ?;', [keyA]);
      final rowsB = cacheDb.select('SELECT key FROM cache WHERE key = ?;', [keyB]);
      expect(rowsA.length, equals(1));
      expect(rowsB.length, equals(1));

      // Comic A delete lease must have been rolled back and released
      expect(StorageResourceLeaseManager.isComicDeleteLeaseHeld(source, comicA), isFalse);
      expect(StorageResourceLeaseManager.tryAcquireComicDeleteLease(source, comicA), isTrue);
      StorageResourceLeaseManager.releaseComicDeleteLease(source, comicA);

      // Cleanup
      StorageResourceLeaseManager.releaseConversionLease(source, comicB);
    });

    test('14. 嵌套调用不提前释放外层租约', () async {
      const source = 'src_nest';
      const cid = 'comic_nest';
      final key = 'p0@$source@$cid@ep1';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_nest'))..createSync(recursive: true);
      final cacheFile = File(p.join(cacheSubDir.path, 'f_nest.bin'))..writeAsBytesSync([1, 2, 3]);
      cacheDb.execute("INSERT INTO cache VALUES ('$key', 'bucket_nest', 'f_nest.bin', 9999999999999, 'application/octet-stream');");

      // Execute deleteComicReadingCache (which internally holds delete lease and calls _deleteNetworkCacheKeysInternal)
      final res = await StorageDeletionService.deleteComicReadingCache(
        sourceKey: source,
        comicId: cid,
        dbOverride: cacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      expect(res.success, isTrue);
      expect(cacheFile.existsSync(), isFalse);

      // After operation finishes, lease is properly released so a conversion lease can be acquired
      expect(StorageResourceLeaseManager.isComicDeleteLeaseHeld(source, cid), isFalse);
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source, cid), isTrue);
      StorageResourceLeaseManager.releaseConversionLease(source, cid);
    });

    test('15. files_committed 崩溃恢复与 preparing 崩溃回滚', () async {
      // 15.1 files_committed: Rename succeeded, process crashed before local.db commit
      const source = 'src_crash_rec';
      const cidA = 'comic_files_committed';
      final comicDirA = Directory(p.join(localPath, '${source}_$cidA'))..createSync(recursive: true);
      final ch1DirA = Directory(p.join(comicDirA.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      File(p.join(ch1DirA.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(comicDirA.path, 'cover.png')).writeAsBytesSync(kMinimal1x1Png);

      final manifestA = ConversionCommitManifest(
        taskId: 'task_rec_a',
        sourceKey: source,
        comicId: cidA,
        comicTitle: '崩溃补登漫画',
        baseDir: comicDirA.path,
        isSingleEpisode: false,
        status: 'files_committed',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: p.join(comicDirA.path, '.staging_ch1'),
            finalTargetPath: ch1DirA.path,
            status: 'renamed',
          )
        ],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      File(p.join(commitsDir.path, 'task_rec_a.json')).writeAsStringSync(jsonEncode(manifestA.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verify LocalManager now has comicA registered
      final foundA = LocalManager().find(cidA, ComicType.fromKey(source));
      expect(foundA, isNotNull);
      expect(foundA!.downloadedChapters, contains('ch1'));
      // Manifest must be deleted
      expect(File(p.join(commitsDir.path, 'task_rec_a.json')).existsSync(), isFalse);

      // 15.2 preparing: Crashed during preparing, rollback to restore backup
      const cidB = 'comic_preparing';
      final comicDirB = Directory(p.join(localPath, '${source}_$cidB'))..createSync(recursive: true);
      final ch1TargetDir = Directory(p.join(comicDirB.path, LocalManager.getChapterDirectoryName('ch1')));
      final backupDir = Directory(p.join(comicDirB.path, '.backup_task_rec_b_ch1'))..createSync(recursive: true);
      File(p.join(backupDir.path, 'user_original.txt')).writeAsStringSync('original_content');

      final stagingDirB = Directory(p.join(comicDirB.path, '.staging_task_rec_b'))..createSync(recursive: true);
      File(p.join(stagingDirB.path, 'staged_temp.png')).writeAsBytesSync(kMinimal1x1Png);

      final manifestB = ConversionCommitManifest(
        taskId: 'task_rec_b',
        sourceKey: source,
        comicId: cidB,
        comicTitle: '准备中断漫画',
        baseDir: comicDirB.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: stagingDirB.path,
            finalTargetPath: ch1TargetDir.path,
            backupPath: backupDir.path,
            status: 'backed_up',
          )
        ],
        singleEpisodeFiles: [],
      );

      File(p.join(commitsDir.path, 'task_rec_b.json')).writeAsStringSync(jsonEncode(manifestB.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Target directory must be restored from backupPath
      expect(ch1TargetDir.existsSync(), isTrue);
      expect(File(p.join(ch1TargetDir.path, 'user_original.txt')).existsSync(), isTrue);
      expect(File(p.join(ch1TargetDir.path, 'user_original.txt')).readAsStringSync(), equals('original_content'));
      // Staging dir and manifest must be deleted
      expect(stagingDirB.existsSync(), isFalse);
      expect(File(p.join(commitsDir.path, 'task_rec_b.json')).existsSync(), isFalse);

      // 15.3 Corrupt manifest: Must NOT delete user files or corrupt manifest silently
      final corruptFile = File(p.join(commitsDir.path, 'task_corrupt.json'))..writeAsStringSync('{"invalid_json: true');
      final preserveDir = Directory(p.join(localPath, 'important_user_dir'))..createSync(recursive: true);
      File(p.join(preserveDir.path, 'notes.txt')).writeAsStringSync('user data');

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      expect(corruptFile.existsSync(), isTrue);
      expect(preserveDir.existsSync(), isTrue);
      expect(File(p.join(preserveDir.path, 'notes.txt')).existsSync(), isTrue);
    });

    test('16. 已有非空目标章节目录保护（隔离备份不被静默删除）', () async {
      const source = 'src_dir_protect';
      const cid = 'comic_protect';

      // Pre-create target directory with existing non-empty content
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      File(p.join(ch1Dir.path, 'preexisting_notes.txt')).writeAsStringSync('user pre-existing data');

      final localDb = sqlite3.open(p.join(dataPath, 'local.db'));
      localDb.execute('''
        INSERT INTO comics VALUES (
          '$cid', '目录保护漫画', '', '[]', '${source}_$cid',
          '{"allChapters":{"ch1":"第 1 话"}}',
          'cover.png', ${ComicType.fromKey(source).value}, '[]', 1000
        );
      ''');
      localDb.dispose();

      // Setup cache for ch1
      final ch1Key = 'p0@$source@$cid@ch1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_prot'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch1Key', 'bucket_prot', 'p0.png', 9999999999999, 'image/png');");

      // Convert ch1
      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '目录保护漫画',
            'cover': 'cov_p',
            'tags': {},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      expect(result.success, isTrue);
      final finalCh1 = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')));
      expect(finalCh1.existsSync(), isTrue);
      // New image file is present
      expect(File(p.join(finalCh1.path, '0.png')).existsSync(), isTrue);
    });

    test('17. 单话漫画预置无关文件保护（根目录 cover.png 与用户自定义文件完好无损）', () async {
      const source = 'src_single_protect';
      const cid = 'comic_single_prot';

      // Pre-create base directory with custom files
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final customFile = File(p.join(comicDir.path, 'user_annotation.nfo'))..writeAsStringSync('do not delete me');
      final existingCover = File(p.join(comicDir.path, 'cover.png'))..writeAsBytesSync([1, 2, 3, 4, 5]);

      final localDb = sqlite3.open(p.join(dataPath, 'local.db'));
      localDb.execute('''
        INSERT INTO comics VALUES (
          '$cid', '单话保护漫画', '', '[]', '${source}_$cid',
          '{}',
          'cover.png', ${ComicType.fromKey(source).value}, '[]', 1000
        );
      ''');
      localDb.dispose();

      // Cache slice for single episode page 0
      final p0Key = 'p0@$source@$cid@';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_sp'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$p0Key', 'bucket_sp', 'p0.png', 9999999999999, 'image/png');");

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '单话保护漫画',
            'cover': 'cov_sp',
            'tags': {},
            'chapters': null, // single-episode
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      expect(result.success, isTrue);
      // Pre-existing user custom file must remain completely intact
      expect(customFile.existsSync(), isTrue);
      expect(customFile.readAsStringSync(), equals('do not delete me'));
      // Pre-existing cover must remain intact
      expect(existingCover.existsSync(), isTrue);
      expect(existingCover.lengthSync(), equals(5));
      // Newly converted page 0 must also exist
      expect(File(p.join(comicDir.path, '0.png')).existsSync(), isTrue);
    });

    test('18. 原生 defaultImageDecoderValidator 真实解码测试', () async {
      // 18.1 Valid 1x1 PNG bytes
      expect(await StorageCacheConversionService.defaultImageDecoderValidator(kMinimal1x1Png), isTrue);

      // 18.2 Truncated PNG header
      expect(await StorageCacheConversionService.defaultImageDecoderValidator(kMinimal1x1Png.sublist(0, 15)), isFalse);

      // 18.3 Random corrupted bytes
      final corrupt = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0xFF, 0xFF]);
      expect(await StorageCacheConversionService.defaultImageDecoderValidator(corrupt), isFalse);

      // 18.4 Empty bytes
      expect(await StorageCacheConversionService.defaultImageDecoderValidator(Uint8List(0)), isFalse);

      // 18.5 Non-image plain text
      final textBytes = Uint8List.fromList(utf8.encode('Hello World Not An Image'));
      expect(await StorageCacheConversionService.defaultImageDecoderValidator(textBytes), isFalse);
    });

    test('19. 多章节漫画：preparing 状态下已发生 rename 崩溃恢复（带任务标记与原备份还原）', () async {
      const source = 'src_marker_rollback';
      const cid = 'comic_mk_1';
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1FinalDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      // Task marker matching task_mk_1
      File(p.join(ch1FinalDir.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({
        'taskId': 'task_mk_1',
        'sourceKey': source,
        'comicId': cid,
        'chapterId': 'ch1',
      }));
      File(p.join(ch1FinalDir.path, 'new_page.png')).writeAsBytesSync(kMinimal1x1Png);

      // Backup dir with original file
      final backupDir = Directory(p.join(comicDir.path, '.backup_task_mk_1_ch1'))..createSync(recursive: true);
      File(p.join(backupDir.path, 'original.txt')).writeAsStringSync('my original chapter');

      final manifest = ConversionCommitManifest(
        taskId: 'task_mk_1',
        sourceKey: source,
        comicId: cid,
        comicTitle: '标记回滚测试',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: p.join(comicDir.path, '.staging_ch1'),
            finalTargetPath: ch1FinalDir.path,
            backupPath: backupDir.path,
            status: 'renamed',
          )
        ],
        singleEpisodeFiles: [],
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      File(p.join(commitsDir.path, 'task_mk_1.json')).writeAsStringSync(jsonEncode(manifest.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Recovery verified task marker, removed new_page.png and restored original.txt
      expect(ch1FinalDir.existsSync(), isTrue);
      expect(File(p.join(ch1FinalDir.path, 'original.txt')).existsSync(), isTrue);
      expect(File(p.join(ch1FinalDir.path, 'new_page.png')).existsSync(), isFalse);
      expect(File(p.join(commitsDir.path, 'task_mk_1.json')).existsSync(), isFalse);
    });

    test('20. 多章节漫画：多个章节中只有部分章节完成 rename 时模拟崩溃', () async {
      const source = 'src_partial_ch';
      const cid = 'comic_partial_ch';
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);

      // Chapter 1 was renamed
      final ch1FinalDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      File(p.join(ch1FinalDir.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({
        'taskId': 'task_partial_1',
        'sourceKey': source,
        'comicId': cid,
        'chapterId': 'ch1',
      }));
      final ch1Backup = Directory(p.join(comicDir.path, '.backup_task_partial_1_ch1'))..createSync(recursive: true);
      File(p.join(ch1Backup.path, 'ch1_old.txt')).writeAsStringSync('ch1 backup data');

      // Chapter 2 was only staged
      final stagingBase = Directory(p.join(comicDir.path, '.staging_task_partial_1'))..createSync(recursive: true);
      final ch2Staging = Directory(p.join(stagingBase.path, LocalManager.getChapterDirectoryName('ch2')))..createSync(recursive: true);
      File(p.join(ch2Staging.path, 'ch2_staged.png')).writeAsBytesSync(kMinimal1x1Png);

      final manifest = ConversionCommitManifest(
        taskId: 'task_partial_1',
        sourceKey: source,
        comicId: cid,
        comicTitle: '部分重命名章节测试',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1', 'ch2'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: p.join(stagingBase.path, LocalManager.getChapterDirectoryName('ch1')),
            finalTargetPath: ch1FinalDir.path,
            backupPath: ch1Backup.path,
            status: 'renamed',
          ),
          ChapterCommitEntry(
            chapterId: 'ch2',
            chapterTitle: '第 2 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch2'),
            stagingPath: ch2Staging.path,
            finalTargetPath: p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch2')),
            status: 'staged',
          ),
        ],
        singleEpisodeFiles: [],
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      File(p.join(commitsDir.path, 'task_partial_1.json')).writeAsStringSync(jsonEncode(manifest.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Chapter 1 restored from backup
      expect(File(p.join(ch1FinalDir.path, 'ch1_old.txt')).existsSync(), isTrue);
      // Chapter 2 staging deleted
      expect(ch2Staging.existsSync(), isFalse);
      expect(stagingBase.existsSync(), isFalse);
      expect(File(p.join(commitsDir.path, 'task_partial_1.json')).existsSync(), isFalse);
    });

    test('21. 单话漫画：只有部分图片完成文件级 rename 时模拟崩溃', () async {
      const source = 'src_partial_single';
      const cid = 'comic_partial_single';
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);

      // Existing unrelated user file
      final userFile = File(p.join(comicDir.path, 'readme.txt'))..writeAsStringSync('user info');

      // 0.png was renamed
      final target0 = File(p.join(comicDir.path, '0.png'))..writeAsBytesSync(kMinimal1x1Png);
      final backup0 = File(p.join(comicDir.path, '.backup_task_ps_0.png'))..writeAsStringSync('old page 0');

      // 1.png was only staged
      final stagingBase = Directory(p.join(comicDir.path, '.staging_task_ps'))..createSync(recursive: true);
      final staged1 = File(p.join(stagingBase.path, '1.png'))..writeAsBytesSync(kMinimal1x1Png);

      final manifest = ConversionCommitManifest(
        taskId: 'task_ps',
        sourceKey: source,
        comicId: cid,
        comicTitle: '单话部分重命名测试',
        baseDir: comicDir.path,
        isSingleEpisode: true,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['0'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [],
        singleEpisodeFiles: [
          SingleEpisodeFileCommitEntry(
            fileName: '0.png',
            stagingPath: p.join(stagingBase.path, '0.png'),
            targetPath: target0.path,
            backupPath: backup0.path,
            status: 'renamed',
            fileSize: kMinimal1x1Png.length,
            fingerprint: StorageCacheConversionService.computeFileFingerprint(target0),
          ),
          SingleEpisodeFileCommitEntry(
            fileName: '1.png',
            stagingPath: staged1.path,
            targetPath: p.join(comicDir.path, '1.png'),
            status: 'staged',
            fileSize: kMinimal1x1Png.length,
          ),
        ],
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      File(p.join(commitsDir.path, 'task_ps.json')).writeAsStringSync(jsonEncode(manifest.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // 0.png restored from backup
      expect(target0.readAsStringSync(), equals('old page 0'));
      // Unrelated user file remains intact
      expect(userFile.existsSync(), isTrue);
      expect(userFile.readAsStringSync(), equals('user info'));
      // Staging cleaned
      expect(stagingBase.existsSync(), isFalse);
      expect(File(p.join(commitsDir.path, 'task_ps.json')).existsSync(), isFalse);
    });

    test('22. 恢复时正式目标路径存在但无法确认归属，必须保留原文件和现场', () async {
      const source = 'src_unverified';
      const cid = 'comic_unverified';
      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1FinalDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      // Target directory has an alien file without task marker!
      final alienFile = File(p.join(ch1FinalDir.path, 'alien_user_file.bin'))..writeAsBytesSync([99, 98, 97]);

      final manifest = ConversionCommitManifest(
        taskId: 'task_unverified_1',
        sourceKey: source,
        comicId: cid,
        comicTitle: '归属无法确认漫画',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: p.join(comicDir.path, '.staging_ch1'),
            finalTargetPath: ch1FinalDir.path,
            status: 'renamed',
          )
        ],
        singleEpisodeFiles: [],
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      File(p.join(commitsDir.path, 'task_unverified_1.json')).writeAsStringSync(jsonEncode(manifest.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Target directory and alien file MUST BE PRESERVED
      expect(ch1FinalDir.existsSync(), isTrue);
      expect(alienFile.existsSync(), isTrue);
      expect(alienFile.readAsBytesSync(), equals([99, 98, 97]));
    });

    test('23. LocalManager.add 写入失败触发安全回滚且不留孤儿文件', () async {
      const source = 'src_db_fail';
      const cid = 'comic_db_fail';

      final ch1Key = 'p0@$source@$cid@ch1';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_dbf'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch1Key', 'bucket_dbf', 'p0.png', 9999999999999, 'image/png');");

      // Temporarily drop comics table so LocalManager().add() will fail
      LocalManager().db.execute('DROP TABLE comics;');

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '数据库写入失败漫画',
            'cover': 'cov_dbf',
            'tags': {},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      // Must return explicit failure
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('写入本地数据库失败'));

      // All directories rolled back; no orphaned staging dirs remain
      final comicDir = Directory(p.join(localPath, '${source}_$cid'));
      expect(comicDir.existsSync(), isFalse);

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'));
      if (commitsDir.existsSync()) {
        expect(commitsDir.listSync().where((f) => f.path.contains(cid)).isEmpty, isTrue);
      }
    });

    test('24. 数据库提交成功但清单更新失败后再次恢复幂等完成', () async {
      const source = 'src_idempotent';
      const cid = 'comic_idempotent';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(comicDir.path, 'cover.png')).writeAsBytesSync(kMinimal1x1Png);

      // Pre-register comic in LocalManager
      final comic = LocalComic(
        id: cid,
        title: '幂等恢复漫画',
        subtitle: '',
        tags: [],
        directory: p.basename(comicDir.path),
        chapters: ComicChapters({'ch1': '第 1 话'}),
        cover: 'cover.png',
        comicType: ComicType.fromKey(source),
        downloadedChapters: ['ch1'],
        createdAt: DateTime.now(),
      );
      await LocalManager().add(comic);

      // Manifest still in files_committed
      final manifest = ConversionCommitManifest(
        taskId: 'task_idempotent_1',
        sourceKey: source,
        comicId: cid,
        comicTitle: '幂等恢复漫画',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'files_committed',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: p.join(comicDir.path, '.staging_ch1'),
            finalTargetPath: ch1Dir.path,
            status: 'renamed',
          )
        ],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      final manifestFile = File(p.join(commitsDir.path, 'task_idempotent_1.json'))..writeAsStringSync(jsonEncode(manifest.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifest must be cleaned up idempotently
      expect(manifestFile.existsSync(), isFalse);
      final inDb = LocalManager().find(cid, ComicType.fromKey(source));
      expect(inDb, isNotNull);
      expect(inDb!.downloadedChapters, equals(['ch1']));
    });

    test('25. 回滚失败安全保护（I/O 异常时保留 manifest 与 backupPath，重试成功后完整清除）', () async {
      const source = 'src_rb_fail';
      const cid = 'comic_rb_fail';
      const taskId = 'task_fail_and_retry_1';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch1')))..createSync(recursive: true);
      // Staging directory with task marker
      final stagingCh1 = Directory(p.join(comicDir.path, '.staging_ch1'))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({
        'taskId': taskId,
        'sourceKey': source,
        'comicId': cid,
        'chapterId': 'ch1',
      }));

      // Non-empty backup directory representing user's original data
      final backupDir = Directory(p.join(comicDir.path, '.backup_${taskId}_${LocalManager.getChapterDirectoryName('ch1')}'))
        ..createSync(recursive: true);
      final userFile = File(p.join(backupDir.path, 'user_original.txt'))..writeAsStringSync('precious user data');

      final manifest = ConversionCommitManifest(
        taskId: taskId,
        sourceKey: source,
        comicId: cid,
        comicTitle: '回滚失败重试测试漫画',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: LocalManager.getChapterDirectoryName('ch1'),
            stagingPath: stagingCh1.path,
            finalTargetPath: ch1Dir.path,
            backupPath: backupDir.path,
            status: 'renamed',
          )
        ],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );

      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      final manifestFile = File(p.join(commitsDir.path, '$taskId.json'))..writeAsStringSync(jsonEncode(manifest.toJson()));

      // 1. Simulate I/O failure on backup directory restoration
      StorageCacheConversionService.testRollbackHook = (op, path) {
        if (op == 'rename_backup') {
          throw const FileSystemException('Simulated permission denied on backup restore');
        }
      };

      try {
        await StorageCacheConversionService.recoverPendingCommits(dataPath);

        // Manifest MUST be preserved when rollback fails!
        expect(manifestFile.existsSync(), isTrue);
        // Backup directory MUST be preserved when rollback fails!
        expect(backupDir.existsSync(), isTrue);
        expect(userFile.existsSync(), isTrue);
      } finally {
        // Reset hook
        StorageCacheConversionService.testRollbackHook = null;
      }

      // 2. Retry recovery: now that I/O hook is removed, rollback should succeed completely
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifest MUST now be safely deleted
      expect(manifestFile.existsSync(), isFalse);
      // Backup directory MUST have been cleanly restored to ch1Dir
      expect(backupDir.existsSync(), isFalse);
      expect(File(p.join(ch1Dir.path, 'user_original.txt')).existsSync(), isTrue);
      expect(File(p.join(ch1Dir.path, 'user_original.txt')).readAsStringSync(), equals('precious user data'));
    });

    test('26. 恢复流程与资源租约互斥协调（活跃任务跳过保护与互斥释放完整闭环）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 26.1 Active conversion task A holds conversion lease
      const srcA = 'src_lease_a';
      const cidA = 'comic_a';
      const taskA = 'task_active_lease_a';

      final comicADir = Directory(p.join(localPath, '${srcA}_$cidA'))..createSync(recursive: true);
      final stagingADir = Directory(p.join(comicADir.path, '.staging_$taskA'))..createSync(recursive: true);
      File(p.join(stagingADir.path, 'in_flight.tmp')).writeAsStringSync('active work');

      final manifestA = ConversionCommitManifest(
        taskId: taskA,
        sourceKey: srcA,
        comicId: cidA,
        comicTitle: '活跃转换保护漫画',
        baseDir: comicADir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(srcA).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );
      final manifestAFile = File(p.join(commitsDir.path, '$taskA.json'))..writeAsStringSync(jsonEncode(manifestA.toJson()));

      // Acquire conversion lease simulating active conversion
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(srcA, cidA), isTrue);

      // Run recovery - must skip task A without modifying any files!
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      expect(manifestAFile.existsSync(), isTrue);
      expect(stagingADir.existsSync(), isTrue);
      expect(File(p.join(stagingADir.path, 'in_flight.tmp')).existsSync(), isTrue);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(srcA, cidA), isTrue);

      // Release conversion lease for comic A
      StorageResourceLeaseManager.releaseConversionLease(srcA, cidA);

      // 26.2 Active comic delete lease on comic B
      const srcB = 'src_lease_b';
      const cidB = 'comic_b';
      const taskB = 'task_del_lease_b';

      final comicBDir = Directory(p.join(localPath, '${srcB}_$cidB'))..createSync(recursive: true);
      final manifestB = ConversionCommitManifest(
        taskId: taskB,
        sourceKey: srcB,
        comicId: cidB,
        comicTitle: '删除租约互斥漫画',
        baseDir: comicBDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(srcB).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );
      final manifestBFile = File(p.join(commitsDir.path, '$taskB.json'))..writeAsStringSync(jsonEncode(manifestB.toJson()));

      // Acquire delete lease for comic B
      expect(StorageResourceLeaseManager.tryAcquireComicDeleteLease(srcB, cidB), isTrue);

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifest B must be skipped while delete lease is held
      expect(manifestBFile.existsSync(), isTrue);

      // Release delete lease for comic B
      StorageResourceLeaseManager.releaseComicDeleteLease(srcB, cidB);

      // 26.3 Global wipe lease blocks all conversion recovery
      const srcC = 'src_lease_c';
      const cidC = 'comic_c';
      const taskC = 'task_wipe_c';

      final comicCDir = Directory(p.join(localPath, '${srcC}_$cidC'))..createSync(recursive: true);
      final manifestC = ConversionCommitManifest(
        taskId: taskC,
        sourceKey: srcC,
        comicId: cidC,
        comicTitle: '全局清空互斥漫画',
        baseDir: comicCDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(srcC).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'none',
      );
      final manifestCFile = File(p.join(commitsDir.path, '$taskC.json'))..writeAsStringSync(jsonEncode(manifestC.toJson()));

      // Acquire global wipe lease
      expect(StorageResourceLeaseManager.tryAcquireGlobalWipeLease(), isTrue);

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // While global wipe is held, manifest C is skipped
      expect(manifestCFile.existsSync(), isTrue);

      StorageResourceLeaseManager.releaseGlobalWipeLease();

      // 26.4 All leases released, now recover all manifests
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifests A, B, C should now all be recovered cleanly
      expect(manifestAFile.existsSync(), isFalse);
      expect(manifestBFile.existsSync(), isFalse);
      expect(manifestCFile.existsSync(), isFalse);

      // Verify all leases are completely released (zero leaks)
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(srcA, cidA), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(srcB, cidB), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(srcC, cidC), isFalse);
      expect(StorageResourceLeaseManager.hasActiveConversionLeases, isFalse);
    });

    test('27. 真实并发转换与恢复防误杀（preparing阶段暂停并发恢复跳过与最终提交幂等验证）', () async {
      const source = 'src_conc_test';
      const cid = 'comic_conc';

      // 1. Prepare cache for comic
      final ch1p0Key = 'img_ch1_0@$source@$cid@ch1';
      final coverKey = 'cover_img@$source@$cid';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_conc'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice_0.png')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'slice_cover.png')).writeAsBytesSync(kMinimal1x1Png);

      cacheDb.execute("INSERT INTO cache VALUES ('$ch1p0Key', 'bucket_conc', 'slice_0.png', 9999999999999, 'image/png');");
      cacheDb.execute("INSERT INTO cache VALUES ('$coverKey', 'bucket_conc', 'slice_cover.png', 9999999999999, 'image/png');");

      bool concurrentRecoveryExecuted = false;
      File? manifestDuringPause;

      // 2. Set pause hook at preparing manifest stage
      StorageCacheConversionService.testConversionPauseHook = (stage, manifest) async {
        if (stage == 'after_preparing_manifest') {
          final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'));
          manifestDuringPause = File(p.join(commitsDir.path, '${manifest.taskId}.json'));
          expect(manifestDuringPause!.existsSync(), isTrue);

          // Verify conversion lease is held by convertComic
          expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isTrue);

          // Concurrently trigger recovery
          await StorageCacheConversionService.recoverPendingCommits(dataPath);
          concurrentRecoveryExecuted = true;

          // Manifest, staging, and live conversion state must NOT be touched!
          expect(manifestDuringPause!.existsSync(), isTrue);
          final content = jsonDecode(manifestDuringPause!.readAsStringSync());
          expect(content['status'], equals('preparing'));
        }
      };

      // 3. Run convertComic
      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '并发转换防误杀测试',
            'subtitle': '测试中',
            'cover': 'cover_img',
            'tags': {'分类': ['测试']},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async {
          return Res(['img_ch1_0']);
        },
        customDownloadImage: (imageKey, sourceKey, comicId, eid) {
          throw Exception('Should not download');
        },
      );

      // Verify conversion completed successfully
      expect(concurrentRecoveryExecuted, isTrue);
      expect(result.success, isTrue);
      expect(manifestDuringPause!.existsSync(), isFalse); // Deleted on success

      // Verify comic exists in local DB
      final localComic = LocalManager().find(cid, ComicType.fromKey(source));
      expect(localComic, isNotNull);
      expect(localComic!.title, equals('并发转换防误杀测试'));

      // 4. Run recoverPendingCommits again: verify idempotency, no rollback, no corruption
      await StorageCacheConversionService.recoverPendingCommits(dataPath);
      final localComicAfter = LocalManager().find(cid, ComicType.fromKey(source));
      expect(localComicAfter, isNotNull);
      expect(Directory(result.targetDirectory!).existsSync(), isTrue);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('28. 回滚边界：备份与目标同时不存在，或目标带任务标记但备份丢失时，安全拒绝并保留manifest', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 28.1 Both backup and target directory do NOT exist
      const taskId1 = 'task_missing_both';
      final comic1Dir = Directory(p.join(localPath, 'src_test_comic_missing_both'))..createSync(recursive: true);
      final ch1Target = p.join(comic1Dir.path, 'ch1');
      final ch1Backup = p.join(comic1Dir.path, '.backup_${taskId1}_ch1');

      // Neither ch1Target nor ch1Backup exists on disk
      expect(Directory(ch1Target).existsSync(), isFalse);
      expect(Directory(ch1Backup).existsSync(), isFalse);

      final manifest1 = ConversionCommitManifest(
        taskId: taskId1,
        sourceKey: 'src_test',
        comicId: 'comic_missing_both',
        comicTitle: '双缺失边界漫画',
        baseDir: comic1Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey('src_test').value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comic1Dir.path, '.staging_$taskId1', 'ch1'),
            finalTargetPath: ch1Target,
            backupPath: ch1Backup,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );
      final manifest1File = File(p.join(commitsDir.path, '$taskId1.json'))
        ..writeAsStringSync(jsonEncode(manifest1.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifest must be preserved, not deleted!
      expect(manifest1File.existsSync(), isTrue);

      // 28.2 Target exists with task marker, but backup directory does NOT exist (backup lost)
      const taskId2 = 'task_backup_lost';
      final comic2Dir = Directory(p.join(localPath, 'src_test_comic_backup_lost'))..createSync(recursive: true);
      final ch2Target = Directory(p.join(comic2Dir.path, 'ch2'))..createSync(recursive: true);
      // Write task marker into target
      File(p.join(ch2Target.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId2}));
      final ch2Backup = p.join(comic2Dir.path, '.backup_${taskId2}_ch2');
      expect(Directory(ch2Backup).existsSync(), isFalse);

      final manifest2 = ConversionCommitManifest(
        taskId: taskId2,
        sourceKey: 'src_test',
        comicId: 'comic_backup_lost',
        comicTitle: '备份丢失边界漫画',
        baseDir: comic2Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch2'],
        tags: [],
        comicTypeValue: ComicType.fromKey('src_test').value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch2',
            chapterTitle: '第 2 话',
            chapterDirName: 'ch2',
            stagingPath: p.join(comic2Dir.path, '.staging_$taskId2', 'ch2'),
            finalTargetPath: ch2Target.path,
            backupPath: ch2Backup,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );
      final manifest2File = File(p.join(commitsDir.path, '$taskId2.json'))
        ..writeAsStringSync(jsonEncode(manifest2.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Target must NOT be deleted, and manifest must be preserved!
      expect(ch2Target.existsSync(), isTrue);
      expect(manifest2File.existsSync(), isTrue);

      // Leases must be fully released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld('src_test', 'comic_missing_both'), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld('src_test', 'comic_backup_lost'), isFalse);
    });

    test('29. 部分回滚进度持久化写回与重试安全跳过（第1章已还原项安全保留不误删，重试成功清除manifest）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);
      const taskId = 'task_partial_progress_retry';
      const source = 'src_partial';
      const cid = 'comic_partial';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);

      // ch1 setup: target has task marker; backup exists with original file
      final ch1Target = Directory(p.join(comicDir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(ch1Target.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId}));
      File(p.join(ch1Target.path, 'new_1.png')).writeAsBytesSync(kMinimal1x1Png);

      final ch1Backup = Directory(p.join(comicDir.path, '.backup_${taskId}_ch1'))..createSync(recursive: true);
      File(p.join(ch1Backup.path, 'original_1.png')).writeAsStringSync('original_content_ch1');

      // ch2 setup: target has task marker; backup exists with original file
      final ch2Target = Directory(p.join(comicDir.path, 'ch2'))..createSync(recursive: true);
      File(p.join(ch2Target.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId}));
      File(p.join(ch2Target.path, 'new_2.png')).writeAsBytesSync(kMinimal1x1Png);

      final ch2Backup = Directory(p.join(comicDir.path, '.backup_${taskId}_ch2'))..createSync(recursive: true);
      File(p.join(ch2Backup.path, 'original_2.png')).writeAsStringSync('original_content_ch2');

      final manifest = ConversionCommitManifest(
        taskId: taskId,
        sourceKey: source,
        comicId: cid,
        comicTitle: '部分回滚重试漫画',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1', 'ch2'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第 1 话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comicDir.path, '.staging_$taskId', 'ch1'),
            finalTargetPath: ch1Target.path,
            backupPath: ch1Backup.path,
            status: 'renamed',
          ),
          ChapterCommitEntry(
            chapterId: 'ch2',
            chapterTitle: '第 2 话',
            chapterDirName: 'ch2',
            stagingPath: p.join(comicDir.path, '.staging_$taskId', 'ch2'),
            finalTargetPath: ch2Target.path,
            backupPath: ch2Backup.path,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );

      final manifestFile = File(p.join(commitsDir.path, '$taskId.json'))
        ..writeAsStringSync(jsonEncode(manifest.toJson()));

      // Inject hook: ch1 succeeds, but ch2 backup rename throws an exception
      StorageCacheConversionService.testRollbackHook = (op, path) {
        if (op == 'rename_backup' && path.contains('ch2')) {
          throw const FileSystemException('Simulated permission error restoring ch2 backup');
        }
      };

      // First recovery run
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verify:
      // 1. Overall recovery failed, manifest file still exists
      expect(manifestFile.existsSync(), isTrue);

      // 2. ch1 was successfully restored: original_1.png is now in ch1Target
      expect(File(p.join(ch1Target.path, 'original_1.png')).existsSync(), isTrue);
      expect(File(p.join(ch1Target.path, '.stage3b_marker')).existsSync(), isFalse);
      expect(ch1Backup.existsSync(), isFalse);

      // 3. ch2 was NOT restored due to injected error: ch2Backup still exists
      expect(ch2Backup.existsSync(), isTrue);

      // 4. The manifest on disk must have been atomically updated with ch1.status == 'restored'!
      final diskJson = jsonDecode(manifestFile.readAsStringSync());
      final chaptersJson = diskJson['chapters'] as List;
      expect(chaptersJson[0]['status'], equals('restored'));
      expect(chaptersJson[1]['status'], equals('renamed'));

      // Remove the failure hook
      StorageCacheConversionService.testRollbackHook = null;

      // Second recovery run: retry
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verify:
      // 1. ch1 was safely skipped without touching/deleting its restored data!
      expect(File(p.join(ch1Target.path, 'original_1.png')).existsSync(), isTrue);
      expect(File(p.join(ch1Target.path, 'original_1.png')).readAsStringSync(), equals('original_content_ch1'));

      // 2. ch2 has now been successfully restored!
      expect(File(p.join(ch2Target.path, 'original_2.png')).existsSync(), isTrue);
      expect(File(p.join(ch2Target.path, 'original_2.png')).readAsStringSync(), equals('original_content_ch2'));
      expect(ch2Backup.existsSync(), isFalse);

      // 3. All items complete: manifest is deleted!
      expect(manifestFile.existsSync(), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('30. 二次读取失败与身份不匹配安全边界（租约固定释放、跳过恢复与无泄漏保证）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 30.1 Secondary read fails (corrupted JSON)
      const taskId1 = 'task_corrupt_secondary';
      const source1 = 'src_sec_fail';
      const cid1 = 'comic_sec_fail';

      final comic1Dir = Directory(p.join(localPath, '${source1}_$cid1'))..createSync(recursive: true);
      final manifest1 = ConversionCommitManifest(
        taskId: taskId1,
        sourceKey: source1,
        comicId: cid1,
        comicTitle: '二次读取损坏测试',
        baseDir: comic1Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: [],
        tags: [],
        comicTypeValue: ComicType.fromKey(source1).value,
        chapters: [],
        singleEpisodeFiles: [],
      );
      final manifest1File = File(p.join(commitsDir.path, '$taskId1.json'))
        ..writeAsStringSync(jsonEncode(manifest1.toJson()));

      // Inject hook: read 1 returns valid manifest, read 2 returns corrupted non-JSON
      StorageCacheConversionService.testManifestReadHook = (path, content, readCount) {
        if (path.contains(taskId1) && readCount == 2) {
          return '{corrupted_not_a_valid_json';
        }
        return content;
      };

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Manifest and comic dir preserved, conversion lease properly released
      expect(manifest1File.existsSync(), isTrue);
      expect(comic1Dir.existsSync(), isTrue);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source1, cid1), isFalse);

      StorageCacheConversionService.testManifestReadHook = null;
      manifest1File.deleteSync();

      // 30.2 Secondary read identity mismatch
      const taskId2 = 'task_identity_mismatch';
      const source2 = 'src_sec_mismatch';
      const cid2 = 'comic_sec_mismatch';
      const otherCid = 'comic_unrelated_target';

      final comic2Dir = Directory(p.join(localPath, '${source2}_$cid2'))..createSync(recursive: true);
      final manifest2 = ConversionCommitManifest(
        taskId: taskId2,
        sourceKey: source2,
        comicId: cid2,
        comicTitle: '身份不匹配测试',
        baseDir: comic2Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: [],
        tags: [],
        comicTypeValue: ComicType.fromKey(source2).value,
        chapters: [],
        singleEpisodeFiles: [],
      );
      final manifest2File = File(p.join(commitsDir.path, '$taskId2.json'))
        ..writeAsStringSync(jsonEncode(manifest2.toJson()));

      // Another task acquires lease for otherCid
      expect(StorageResourceLeaseManager.tryAcquireConversionLease(source2, otherCid), isTrue);

      // Inject hook: read 1 returns cid2, read 2 returns otherCid
      StorageCacheConversionService.testManifestReadHook = (path, content, readCount) {
        if (path.contains(taskId2) && readCount == 2) {
          final map = jsonDecode(content) as Map<String, dynamic>;
          map['comicId'] = otherCid;
          return jsonEncode(map);
        }
        return content;
      };

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Recovery skipped, manifest preserved
      expect(manifest2File.existsSync(), isTrue);

      // The lease for source2:cid2 acquired initially was released in finally
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source2, cid2), isFalse);

      // The other task's lease for source2:otherCid is STILL HELD (not affected or released!)
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source2, otherCid), isTrue);

      // Release other lease
      StorageResourceLeaseManager.releaseConversionLease(source2, otherCid);
      StorageCacheConversionService.testManifestReadHook = null;
      expect(StorageResourceLeaseManager.hasActiveConversionLeases, isFalse);
    });

    test('31. 单话与封面文件指纹归属校验边界（指纹不匹配或旧manifest缺失指纹时fail-closed保留现场）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 31.1 Single-episode file fingerprint mismatch
      const taskId1 = 'task_single_ep_fp_mismatch';
      const source1 = 'src_single_fp';
      const cid1 = 'comic_single_fp';

      final comic1Dir = Directory(p.join(localPath, '${source1}_$cid1'))..createSync(recursive: true);
      final targetFile = File(p.join(comic1Dir.path, 'page_001.png'))
        ..writeAsStringSync('modified_user_data_unrecognized');
      final backupFile = File(p.join(comic1Dir.path, '.backup_${taskId1}_page_001.png'))
        ..writeAsStringSync('original_backup_data');

      final manifest1 = ConversionCommitManifest(
        taskId: taskId1,
        sourceKey: source1,
        comicId: cid1,
        comicTitle: '单话指纹不匹配漫画',
        baseDir: comic1Dir.path,
        isSingleEpisode: true,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ep1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source1).value,
        chapters: [],
        singleEpisodeFiles: [
          SingleEpisodeFileCommitEntry(
            fileName: 'page_001.png',
            stagingPath: p.join(comic1Dir.path, '.staging_$taskId1', 'page_001.png'),
            targetPath: targetFile.path,
            backupPath: backupFile.path,
            status: 'renamed',
            fileSize: 100,
            fingerprint: '3829038429038490238490238490238490238490238490238490238490238490', // non-matching
          ),
        ],
      );
      final manifest1File = File(p.join(commitsDir.path, '$taskId1.json'))
        ..writeAsStringSync(jsonEncode(manifest1.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Fail-closed: both targetFile and backupFile MUST be preserved, manifest preserved!
      expect(targetFile.existsSync(), isTrue);
      expect(targetFile.readAsStringSync(), equals('modified_user_data_unrecognized'));
      expect(backupFile.existsSync(), isTrue);
      expect(backupFile.readAsStringSync(), equals('original_backup_data'));
      expect(manifest1File.existsSync(), isTrue);

      // 31.2 Cover file fingerprint mismatch & old manifest with null fingerprint
      const taskId2 = 'task_cover_fp_mismatch';
      const source2 = 'src_cover_fp';
      const cid2 = 'comic_cover_fp';

      final comic2Dir = Directory(p.join(localPath, '${source2}_$cid2'))..createSync(recursive: true);
      final coverTarget = File(p.join(comic2Dir.path, 'cover.png'))
        ..writeAsStringSync('current_existing_cover');
      final coverBackup = File(p.join(comic2Dir.path, '.backup_${taskId2}_cover.png'))
        ..writeAsStringSync('previous_original_cover');

      // Create manifest without coverFingerprint (simulating old manifest)
      final manifest2 = ConversionCommitManifest(
        taskId: taskId2,
        sourceKey: source2,
        comicId: cid2,
        comicTitle: '旧清单缺失指纹测试',
        baseDir: comic2Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source2).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverBackupPath: coverBackup.path,
        coverFingerprint: null, // Old manifest without fingerprint!
      );
      final manifest2File = File(p.join(commitsDir.path, '$taskId2.json'))
        ..writeAsStringSync(jsonEncode(manifest2.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Fail-closed: coverTarget and coverBackup MUST both be preserved, manifest preserved!
      expect(coverTarget.existsSync(), isTrue);
      expect(coverTarget.readAsStringSync(), equals('current_existing_cover'));
      expect(coverBackup.existsSync(), isTrue);
      expect(coverBackup.readAsStringSync(), equals('previous_original_cover'));
      expect(manifest2File.existsSync(), isTrue);

      // 31.3 When fingerprint matches, cover is safely deleted and backup restored
      const taskId3 = 'task_cover_fp_matching';
      const source3 = 'src_cover_fp_match';
      const cid3 = 'comic_cover_fp_match';

      final comic3Dir = Directory(p.join(localPath, '${source3}_$cid3'))..createSync(recursive: true);
      final matchCoverTarget = File(p.join(comic3Dir.path, 'cover.png'))
        ..writeAsStringSync('new_task_cover_data');
      final matchCoverBackup = File(p.join(comic3Dir.path, '.backup_${taskId3}_cover.png'))
        ..writeAsStringSync('original_preexisting_cover');

      final validFp = StorageCacheConversionService.computeFileFingerprint(matchCoverTarget);

      final manifest3 = ConversionCommitManifest(
        taskId: taskId3,
        sourceKey: source3,
        comicId: cid3,
        comicTitle: '封面指纹匹配回滚测试',
        baseDir: comic3Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source3).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverBackupPath: matchCoverBackup.path,
        coverFingerprint: validFp,
      );
      final manifest3File = File(p.join(commitsDir.path, '$taskId3.json'))
        ..writeAsStringSync(jsonEncode(manifest3.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Fingerprint matched: backup restored to coverTarget, backup deleted, manifest deleted!
      expect(matchCoverTarget.existsSync(), isTrue);
      expect(matchCoverTarget.readAsStringSync(), equals('original_preexisting_cover'));
      expect(matchCoverBackup.existsSync(), isFalse);
      expect(manifest3File.existsSync(), isFalse);

      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source1, cid1), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source2, cid2), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source3, cid3), isFalse);
      expect(StorageResourceLeaseManager.hasActiveConversionLeases, isFalse);
    });

    test('32. 增量转换保留原封面回滚（coverRollbackAction/Status为none，原封面完好且清除manifest）', () async {
      const source = 'src_t32';
      const cid = 'comic_t32';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final origCoverFile = File(p.join(comicDir.path, 'orig_cover.png'))
        ..writeAsStringSync('ORIGINAL_IMMUTABLE_COVER_BYTES');

      // Pre-register existing LocalComic
      final existingComic = LocalComic(
        id: cid,
        title: '已有漫画T32',
        subtitle: '',
        cover: 'orig_cover.png',
        tags: [],
        chapters: ComicChapters({'ch1': '第1话'}),
        downloadedChapters: ['ch1'],
        comicType: ComicType.fromKey(source),
        directory: '${source}_$cid',
        createdAt: DateTime.now(),
      );
      await LocalManager().add(existingComic);

      // Chapter 2 in cache
      final ch2Key = 'ch2_img@$source@$cid@ch2';
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'bucket_t32'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'ch2.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch2Key', 'bucket_t32', 'ch2.png', 9999999999999, 'image/png');");

      // Hook: drop comics table right after manifest preparation to simulate LocalManager.add failure
      StorageCacheConversionService.testConversionPauseHook = (stage, manifest) async {
        if (stage == 'after_preparing_manifest') {
          expect(manifest.coverRollbackAction, equals('none'));
          expect(manifest.coverStatus, equals('none'));
          LocalManager().db.execute('DROP TABLE comics;');
        }
      };

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: source,
        comicId: cid,
        selectedChapterIds: ['ch2'],
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '已有漫画T32',
            'cover': 'remote_cover.png',
            'tags': {},
            'chapters': {
              'ch1': '第 1 话',
              'ch2': '第 2 话',
            },
            'sourceKey': source,
            'comicId': cid,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['ch2_img']),
      );

      // Verify conversion failed due to DB write failure
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('写入本地数据库失败'));

      // Original cover MUST be preserved untouched!
      expect(origCoverFile.existsSync(), isTrue);
      expect(origCoverFile.readAsStringSync(), equals('ORIGINAL_IMMUTABLE_COVER_BYTES'));

      // ch2 directory must be cleaned up
      final ch2Dir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('ch2')));
      expect(ch2Dir.existsSync(), isFalse);

      // Manifest must be deleted on successful rollback
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'));
      if (commitsDir.existsSync()) {
        expect(commitsDir.listSync().where((f) => f.path.contains(cid)).isEmpty, isTrue);
      }

      // Lease released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('33. 替换封面部分回滚重试与新建封面终态校验（coverStatus持久化为restored、重试不报missing与create校验）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 33.1 Replace cover scenario: partial rollback persists coverStatus='restored', retry succeeds
      const taskId1 = 'task_t33_replace';
      const source1 = 'src_t33_rep';
      const cid1 = 'comic_t33_rep';

      final comic1Dir = Directory(p.join(localPath, '${source1}_$cid1'))..createSync(recursive: true);
      const origCoverContent = 'ORIGINAL_COVER_BACKUP_CONTENT_33';
      const newCoverContent = 'NEW_REPLACED_COVER_CONTENT_33';

      final targetCover = File(p.join(comic1Dir.path, 'cover.png'))..writeAsStringSync(newCoverContent);
      final backupCover = File(p.join(comic1Dir.path, '.backup_${taskId1}_cover.png'))..writeAsStringSync(origCoverContent);

      final origFp = StorageCacheConversionService.computeFileFingerprint(backupCover)!;
      final newFp = StorageCacheConversionService.computeFileFingerprint(targetCover)!;

      // Setup a chapter with task marker
      final ch1Target = Directory(p.join(comic1Dir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(ch1Target.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId1}));
      final ch1Backup = Directory(p.join(comic1Dir.path, '.backup_${taskId1}_ch1'))..createSync(recursive: true);
      File(p.join(ch1Backup.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);

      final manifest1 = ConversionCommitManifest(
        taskId: taskId1,
        sourceKey: source1,
        comicId: cid1,
        comicTitle: '替换封面回滚重试测试',
        baseDir: comic1Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source1).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第1话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comic1Dir.path, '.staging_$taskId1', 'ch1'),
            finalTargetPath: ch1Target.path,
            backupPath: ch1Backup.path,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverBackupPath: backupCover.path,
        coverRollbackAction: 'replace',
        coverStatus: 'replaced',
        coverFingerprint: newFp,
        coverBackupFingerprint: origFp,
      );
      final manifest1File = File(p.join(commitsDir.path, '$taskId1.json'))
        ..writeAsStringSync(jsonEncode(manifest1.toJson()));

      // Hook: make chapter target deletion fail so overall rollback fails after cover rollback
      StorageCacheConversionService.testRollbackHook = (op, path) {
        if (op == 'delete_target') {
          throw Exception('Simulated chapter rollback failure');
        }
      };

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Cover restore must have succeeded: target has original content, backup deleted
      expect(targetCover.existsSync(), isTrue);
      expect(targetCover.readAsStringSync(), equals(origCoverContent));
      expect(backupCover.existsSync(), isFalse);

      // But overall rollback failed because chapter failed, so manifest is preserved!
      expect(manifest1File.existsSync(), isTrue);

      // Manifest coverStatus on disk must be persisted as 'restored'
      final updatedJson1 = jsonDecode(manifest1File.readAsStringSync()) as Map<String, dynamic>;
      expect(updatedJson1['coverStatus'], equals('restored'));

      // Second recovery (Retry): clear hook so chapter succeeds
      StorageCacheConversionService.testRollbackHook = null;
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verified: no 'Cover backup missing' error, idempotent completion, manifest deleted!
      expect(targetCover.existsSync(), isTrue);
      expect(targetCover.readAsStringSync(), equals(origCoverContent));
      expect(backupCover.existsSync(), isFalse);
      expect(manifest1File.existsSync(), isFalse);

      // 33.2 staged under replace where backup hasn't occurred: does not falsely report missing backup
      const taskId2 = 'task_t33_staged_replace';
      const source2 = 'src_t33_staged';
      const cid2 = 'comic_t33_staged';

      final comic2Dir = Directory(p.join(localPath, '${source2}_$cid2'))..createSync(recursive: true);
      final targetCover2 = File(p.join(comic2Dir.path, 'cover.png'))..writeAsStringSync(origCoverContent);
      final backupCover2Path = p.join(comic2Dir.path, '.backup_${taskId2}_cover.png');

      final manifest2 = ConversionCommitManifest(
        taskId: taskId2,
        sourceKey: source2,
        comicId: cid2,
        comicTitle: 'staged替换未发生备份测试',
        baseDir: comic2Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source2).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverBackupPath: backupCover2Path,
        coverRollbackAction: 'replace',
        coverStatus: 'staged',
        coverFingerprint: newFp,
        coverBackupFingerprint: origFp,
      );
      final manifest2File = File(p.join(commitsDir.path, '$taskId2.json'))
        ..writeAsStringSync(jsonEncode(manifest2.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Original cover intact, manifest deleted cleanly without error
      expect(targetCover2.existsSync(), isTrue);
      expect(targetCover2.readAsStringSync(), equals(origCoverContent));
      expect(File(backupCover2Path).existsSync(), isFalse);
      expect(manifest2File.existsSync(), isFalse);

      // 33.3 create cover terminal state check: if target still exists, refuse to treat as deleted
      const taskId3 = 'task_t33_create_deleted';
      const source3 = 'src_t33_c_del';
      const cid3 = 'comic_t33_c_del';

      final comic3Dir = Directory(p.join(localPath, '${source3}_$cid3'))..createSync(recursive: true);
      final targetCover3 = File(p.join(comic3Dir.path, 'cover.png'))..writeAsStringSync('lingering_file');

      final manifest3 = ConversionCommitManifest(
        taskId: taskId3,
        sourceKey: source3,
        comicId: cid3,
        comicTitle: '新建封面已删除终态校验',
        baseDir: comic3Dir.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source3).value,
        chapters: [],
        singleEpisodeFiles: [],
        coverFileName: 'cover.png',
        coverRollbackAction: 'create',
        coverStatus: 'deleted',
        coverFingerprint: newFp,
      );
      final manifest3File = File(p.join(commitsDir.path, '$taskId3.json'))
        ..writeAsStringSync(jsonEncode(manifest3.toJson()));

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Fail-closed: lingering targetCover3 preserved, manifest preserved!
      expect(targetCover3.existsSync(), isTrue);
      expect(manifest3File.existsSync(), isTrue);
    });

    test('34. rolling_back 跨重启恢复（files_committed写库失败原子持久化rolling_back，重试直接续行回滚不重写DB）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      const taskId = 'task_t34_rollback';
      const source = 'src_t34';
      const cid = 'comic_t34';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      final ch1Target = Directory(p.join(comicDir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(ch1Target.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId}));
      File(p.join(ch1Target.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);

      final ch1Backup = Directory(p.join(comicDir.path, '.backup_${taskId}_ch1'))..createSync(recursive: true);
      File(p.join(ch1Backup.path, 'orig.png')).writeAsStringSync('original_backup_bytes');

      final manifest = ConversionCommitManifest(
        taskId: taskId,
        sourceKey: source,
        comicId: cid,
        comicTitle: 'rolling_back恢复测试漫画',
        baseDir: comicDir.path,
        isSingleEpisode: false,
        status: 'files_committed',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第1话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comicDir.path, '.staging_$taskId', 'ch1'),
            finalTargetPath: ch1Target.path,
            backupPath: ch1Backup.path,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );

      final manifestFile = File(p.join(commitsDir.path, '$taskId.json'))
        ..writeAsStringSync(jsonEncode(manifest.toJson()));

      // 1. Temporarily break DB commit and simulate partial rollback failure on first run
      LocalManager().db.execute('DROP TABLE comics;');
      StorageCacheConversionService.testRollbackHook = (op, path) {
        if (op == 'delete_target') {
          throw Exception('Simulated crash during rollback');
        }
      };

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verify status on disk was atomically updated to 'rolling_back'
      expect(manifestFile.existsSync(), isTrue);
      final diskManifest = ConversionCommitManifest.fromJson(
        jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskManifest.status, equals('rolling_back'));

      // 2. Re-create comics table so DB is healthy again
      LocalManager().db.execute('''
        CREATE TABLE comics (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          subtitle TEXT,
          tags TEXT,
          directory TEXT NOT NULL,
          chapters TEXT,
          cover TEXT NOT NULL,
          comic_type INTEGER NOT NULL,
          downloadedChapters TEXT,
          created_at INTEGER,
          PRIMARY KEY (id, comic_type)
        );
      ''');
      StorageCacheConversionService.testRollbackHook = null;

      // 3. Second recovery run: must continue rolling_back, must NOT commit to local.db!
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // LocalManager must NOT have this comic registered
      expect(LocalManager().find(cid, ComicType.fromKey(source)), isNull);

      // Rollback must have completely finished and manifest deleted
      expect(manifestFile.existsSync(), isFalse);
      expect(ch1Target.existsSync(), isTrue);
      expect(File(p.join(ch1Target.path, 'orig.png')).existsSync(), isTrue);
      expect(File(p.join(ch1Target.path, 'orig.png')).readAsStringSync(), equals('original_backup_bytes'));
      expect(ch1Backup.existsSync(), isFalse);

      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });

    test('35. rolling_back 写入失败中断回滚（convertComic 与 recoverPendingCommits 保持现场并报告失败）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      // 35.1 convertComic: DB write fails, writing rolling_back fails -> abort rollback, return explicit failure, manifest & files preserved
      const sourceA = 'src_t35_a';
      const cidA = 'comic_t35_a';

      final ch1Key = 'p0@$sourceA@$cidA@ch1';
      final cacheSubDirA = Directory(p.join(cachePath, 'cache', 'bucket_t35a'))..createSync(recursive: true);
      File(p.join(cacheSubDirA.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute("INSERT INTO cache VALUES ('$ch1Key', 'bucket_t35a', 'p0.png', 9999999999999, 'image/png');");

      // Temporarily drop comics table so LocalManager().add() will fail
      LocalManager().db.execute('DROP TABLE comics;');

      // Hook: throw on writing rolling_back manifest
      StorageCacheConversionService.testManifestWriteHook = (manifest, dataPath) async {
        if (manifest.status == 'rolling_back') {
          throw Exception('Simulated disk error writing rolling_back');
        }
      };

      final resultA = await StorageCacheConversionService.convertComic(
        sourceKey: sourceA,
        comicId: cidA,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLoadComicInfo: (id) async {
          return Res(ComicDetails.fromJson({
            'title': '写入回滚失败漫画A',
            'cover': 'cov_t35a',
            'tags': {},
            'chapters': {'ch1': '第 1 话'},
            'sourceKey': sourceA,
            'comicId': cidA,
          }));
        },
        customLoadComicPages: (id, ep) async => Res(['p0']),
      );

      // Must return explicit failure mentioning failure to persist rollback manifest
      expect(resultA.success, isFalse);
      expect(resultA.errorMessage, contains('进入回滚状态失败，无法持久化回滚清单'));

      // Manifest on disk must still exist and remain in 'files_committed' state
      final manifestFilesA = commitsDir.listSync().where((f) => f.path.contains(cidA)).toList();
      expect(manifestFilesA.isNotEmpty, isTrue);
      final diskManifestA = ConversionCommitManifest.fromJson(
        jsonDecode(File(manifestFilesA.first.path).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskManifestA.status, equals('files_committed'));

      // Files on disk must NOT be rolled back or deleted because rollback was aborted!
      final comicDirA = Directory(diskManifestA.baseDir);
      expect(comicDirA.existsSync(), isTrue);
      final ch1DirA = Directory(diskManifestA.chapters.first.finalTargetPath);
      expect(ch1DirA.existsSync(), isTrue);
      expect(ch1DirA.listSync().isNotEmpty, isTrue);

      // Lease released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(sourceA, cidA), isFalse);

      // 35.2 recoverPendingCommits: Task 1 (files_committed) write rolling_back fails -> skip Task 1, Task 2 (preparing) succeeds
      // Re-create comics table so LocalManager is functional for subsequent tasks
      LocalManager().db.execute('''
        CREATE TABLE comics (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          subtitle TEXT,
          tags TEXT,
          directory TEXT NOT NULL,
          chapters TEXT,
          cover TEXT NOT NULL,
          comic_type INTEGER NOT NULL,
          downloadedChapters TEXT,
          created_at INTEGER,
          PRIMARY KEY (id, comic_type)
        );
      ''');

      const taskId1 = 'task_t35_rec1';
      const source1 = 'src_t35_rec1';
      const cid1 = 'comic_t35_rec1';

      final comicDir1 = Directory(p.join(localPath, '${source1}_$cid1'))..createSync(recursive: true);
      final ch1Target1 = Directory(p.join(comicDir1.path, 'ch1'))..createSync(recursive: true);
      // Notice: NO files in ch1Target1, so _verifyPhysicalFiles will fail for Task 1, triggering rollback!

      final manifest1 = ConversionCommitManifest(
        taskId: taskId1,
        sourceKey: source1,
        comicId: cid1,
        comicTitle: '恢复回滚写清单失败任务1',
        baseDir: comicDir1.path,
        isSingleEpisode: false,
        status: 'files_committed',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source1).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第1话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comicDir1.path, '.staging_$taskId1', 'ch1'),
            finalTargetPath: ch1Target1.path,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );
      final manifestFile1 = File(p.join(commitsDir.path, '$taskId1.json'))
        ..writeAsStringSync(jsonEncode(manifest1.toJson()));

      // Task 2: valid preparing task that will succeed in rollback
      const taskId2 = 'task_t35_rec2';
      const source2 = 'src_t35_rec2';
      const cid2 = 'comic_t35_rec2';

      final comicDir2 = Directory(p.join(localPath, '${source2}_$cid2'))..createSync(recursive: true);
      final ch1Target2 = Directory(p.join(comicDir2.path, 'ch1'))..createSync(recursive: true);
      File(p.join(ch1Target2.path, '.stage3b_marker')).writeAsStringSync(jsonEncode({'taskId': taskId2}));
      final ch1Backup2 = Directory(p.join(comicDir2.path, '.backup_${taskId2}_ch1'))..createSync(recursive: true);
      File(p.join(ch1Backup2.path, '0.png')).writeAsBytesSync(kMinimal1x1Png);

      final manifest2 = ConversionCommitManifest(
        taskId: taskId2,
        sourceKey: source2,
        comicId: cid2,
        comicTitle: '恢复回滚正常任务2',
        baseDir: comicDir2.path,
        isSingleEpisode: false,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: ['ch1'],
        tags: [],
        comicTypeValue: ComicType.fromKey(source2).value,
        chapters: [
          ChapterCommitEntry(
            chapterId: 'ch1',
            chapterTitle: '第1话',
            chapterDirName: 'ch1',
            stagingPath: p.join(comicDir2.path, '.staging_$taskId2', 'ch1'),
            finalTargetPath: ch1Target2.path,
            backupPath: ch1Backup2.path,
            status: 'renamed',
          ),
        ],
        singleEpisodeFiles: [],
      );
      final manifestFile2 = File(p.join(commitsDir.path, '$taskId2.json'))
        ..writeAsStringSync(jsonEncode(manifest2.toJson()));

      // Hook: throw ONLY for Task 1 writing rolling_back
      StorageCacheConversionService.testManifestWriteHook = (manifest, dataPath) async {
        if (manifest.taskId == taskId1 && manifest.status == 'rolling_back') {
          throw Exception('Simulated disk error writing rolling_back for task1');
        }
      };

      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Task 1: manifest MUST be preserved with files_committed on disk, directory untouched
      expect(manifestFile1.existsSync(), isTrue);
      final diskManifest1 = ConversionCommitManifest.fromJson(
        jsonDecode(manifestFile1.readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskManifest1.status, equals('files_committed'));
      expect(comicDir1.existsSync(), isTrue);

      // Task 2: MUST NOT be blocked! Rolled back successfully, backup restored, manifest deleted
      expect(manifestFile2.existsSync(), isFalse);
      expect(ch1Target2.existsSync(), isTrue);
      expect(File(p.join(ch1Target2.path, '0.png')).existsSync(), isTrue);
      expect(ch1Backup2.existsSync(), isFalse);

      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source1, cid1), isFalse);
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source2, cid2), isFalse);
    });

    test('36. 旧 manifest 缺失封面动作字段 fail-closed（反序列化推断为 unknown，_rollbackCover 拒绝删除与覆盖，保留现场）', () async {
      final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'))..createSync(recursive: true);

      const taskId = 'task_t36_legacy';
      const source = 'src_t36';
      const cid = 'comic_t36';

      final comicDir = Directory(p.join(localPath, '${source}_$cid'))..createSync(recursive: true);
      const originalCoverContent = 'LEGACY_USER_COVER_BYTES_T36';
      final coverFile = File(p.join(comicDir.path, 'cover.png'))..writeAsStringSync(originalCoverContent);

      // Staging directory with some content
      final stagingDir = Directory(p.join(comicDir.path, '.staging_$taskId'))..createSync(recursive: true);
      File(p.join(stagingDir.path, 'temp.png')).writeAsBytesSync(kMinimal1x1Png);

      // Construct legacy JSON map lacking coverRollbackAction, coverBackupPath, and coverFingerprint,
      // but containing non-empty coverFileName
      final legacyJson = <String, dynamic>{
        'taskId': taskId,
        'sourceKey': source,
        'comicId': cid,
        'comicTitle': '旧清单兼容漫画',
        'comicSubtitle': null,
        'baseDir': comicDir.path,
        'isSingleEpisode': false,
        'status': 'preparing',
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'downloadedChapters': <String>['ch1'],
        'tags': <String>[],
        'comicTypeValue': ComicType.fromKey(source).value,
        'chaptersJson': null,
        'chapters': <Map<String, dynamic>>[
          {
            'chapterId': 'ch1',
            'chapterTitle': '第1话',
            'chapterDirName': 'ch1',
            'stagingPath': stagingDir.path,
            'finalTargetPath': p.join(comicDir.path, 'ch1'),
            'backupPath': null,
            'status': 'staged',
          }
        ],
        'singleEpisodeFiles': <Map<String, dynamic>>[],
        'coverFileName': 'cover.png',
      };

      // Verify that deserializing this JSON infers coverRollbackAction as 'unknown'
      final parsed = ConversionCommitManifest.fromJson(legacyJson);
      expect(parsed.coverRollbackAction, equals('unknown'));

      final manifestFile = File(p.join(commitsDir.path, '$taskId.json'))
        ..writeAsStringSync(jsonEncode(legacyJson));

      // Execute startup recovery
      await StorageCacheConversionService.recoverPendingCommits(dataPath);

      // Verify fail-closed behavior:
      // 1. Cover file MUST NOT be deleted or modified
      expect(coverFile.existsSync(), isTrue);
      expect(coverFile.readAsStringSync(), equals(originalCoverContent));

      // 2. Manifest file MUST BE PRESERVED on disk because rollback failed
      expect(manifestFile.existsSync(), isTrue);

      // 3. Manifest on disk parsed action must still be 'unknown'
      final diskManifest = ConversionCommitManifest.fromJson(
        jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskManifest.coverRollbackAction, equals('unknown'));

      // 4. Lease released
      expect(StorageResourceLeaseManager.isConversionLeaseHeld(source, cid), isFalse);
    });
  });
}
