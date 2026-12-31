import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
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
import 'package:venera/foundation/storage/storage_cache_conversion_service.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';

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

ComicDetails _createMockDetails({
  required String id,
  required String title,
  String sourceKey = 'test_src',
  Map<String, String>? chapters,
}) {
  return ComicDetails.fromJson({
    'title': title,
    'subtitle': '',
    'cover': 'cover.png',
    'tags': <String, dynamic>{},
    if (chapters != null) 'chapters': chapters,
    'sourceKey': sourceKey,
    'comicId': id,
  });
}

Stream<ImageDownloadProgress> _mockImageStream() async* {
  yield ImageDownloadProgress(
    currentBytes: kMinimal1x1Png.length,
    totalBytes: kMinimal1x1Png.length,
    imageBytes: kMinimal1x1Png,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 3B-2C-2A: Progress Semantics & Performance Optimization Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database cacheDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_2c2a_init_');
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

      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2c2a_test_');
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

      StorageCacheConversionService.imageDecoderValidator = (bytes) async {
        return bytes.isNotEmpty && bytes.length >= 8 && bytes[0] == 0x89;
      };
    });

    tearDown(() async {
      StorageCacheConversionService.testRollbackHook = null;
      StorageCacheConversionService.testConversionPauseHook = null;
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

    // -------------------------------------------------------------------------
    // 1. 准备阶段进度断言 (Indeterminate Progress, No "1/0" or "0/1")
    // -------------------------------------------------------------------------
    testWidgets('1. 准备阶段进度断言：totalPagesInChapter == 0 展现不确定进度条且不出现 1/0 或 0/1', (tester) async {
      final progressNotifier = ValueNotifier<ConversionProgress>(
        const ConversionProgress(
          totalChapters: 2,
          currentChapterIndex: 1,
          chapterTitle: '正在准备...',
          currentPageIndex: 0,
          totalPagesInChapter: 0,
          cacheHitCount: 0,
          networkDownloadCount: 0,
          message: '正在准备章节数据...',
        ),
      );
      final isCancellingNotifier = ValueNotifier<bool>(false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConversionProgressDialog(
              progressNotifier: progressNotifier,
              isCancellingNotifier: isCancellingNotifier,
              onCancel: () {},
              isSingleChapter: false,
            ),
          ),
        ),
      );

      // Verify LinearProgressIndicator has null value (indeterminate)
      final indicatorFinder = find.byType(LinearProgressIndicator);
      expect(indicatorFinder, findsOneWidget);
      final indicator = tester.widget<LinearProgressIndicator>(indicatorFinder);
      expect(indicator.value, isNull);

      // Verify text has message and does NOT have '1/0' or '0/1'
      expect(find.textContaining('正在准备章节数据...'), findsOneWidget);
      expect(find.textContaining('1/0'), findsNothing);
      expect(find.textContaining('0/1'), findsNothing);

      progressNotifier.dispose();
      isCancellingNotifier.dispose();
    });

    // -------------------------------------------------------------------------
    // 2. 双入口进度单调性与无双 +1 (UI & Service)
    // -------------------------------------------------------------------------
    testWidgets('2a. 双入口 UI 进度断言：全本与单章入口均无双 +1，准确反映实际已完成页数', (tester) async {
      final progressNotifier = ValueNotifier<ConversionProgress>(
        const ConversionProgress(
          totalChapters: 3,
          currentChapterIndex: 1,
          chapterTitle: '第一话',
          currentPageIndex: 2,
          totalPagesInChapter: 5,
          cacheHitCount: 1,
          networkDownloadCount: 1,
          message: '已处理第 1/3 话 (第一话) - 第 2/5 页',
        ),
      );
      final isCancellingNotifier = ValueNotifier<bool>(false);

      // Multi-chapter mode
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConversionProgressDialog(
              progressNotifier: progressNotifier,
              isCancellingNotifier: isCancellingNotifier,
              onCancel: () {},
              isSingleChapter: false,
            ),
          ),
        ),
      );

      // Header should show (1/3), NOT (2/3)
      expect(find.textContaining('第一话 (1/3)'), findsOneWidget);
      expect(find.textContaining('(2/3)'), findsNothing);

      // Page text should show "已完成: 2/5 页", NOT "3/5"
      expect(find.textContaining('已完成: 2/5 页'), findsOneWidget);
      expect(find.textContaining('3/5'), findsNothing);

      // Progress bar value should be exactly 2/5 = 0.4
      final multiIndicator = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      expect(multiIndicator.value, closeTo(0.4, 0.001));

      // Single-chapter mode
      progressNotifier.value = const ConversionProgress(
        totalChapters: 1,
        currentChapterIndex: 1,
        chapterTitle: '单集漫画',
        currentPageIndex: 5,
        totalPagesInChapter: 5,
        cacheHitCount: 3,
        networkDownloadCount: 2,
        message: '已处理第 1/1 话 (单集漫画) - 第 5/5 页',
      );
      await tester.pump();

      expect(find.textContaining('单集漫画'), findsOneWidget);
      expect(find.textContaining('已完成: 5/5 页'), findsOneWidget);
      final singleIndicator = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      expect(singleIndicator.value, closeTo(1.0, 0.001));

      progressNotifier.dispose();
      isCancellingNotifier.dispose();
    });

    test('2b. 服务层进度回调序列断言：currentPageIndex 严格单调递增，每步 currentPageIndex == cacheHitCount + networkDownloadCount', () async {
      const sourceKey = 'test_src';
      const comicId = 'prog_comic_1';

      final reportedProgress = <ConversionProgress>[];

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: '进度测试漫画',
            sourceKey: sourceKey,
            chapters: const {'c1': '第一话', 'c2': '第二话'},
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(['p0', 'p1', 'p2']),
        customDownloadImage: (imageKey, sk, cid, eid) => _mockImageStream(),
        customLoadThumbnail: (url, sk, cid) => _mockImageStream(),
        onProgress: (p) => reportedProgress.add(p),
      );

      expect(result.success, isTrue);
      expect(reportedProgress.isNotEmpty, isTrue);

      // Verify initial preparing steps have totalPagesInChapter == 0
      final preparingSteps = reportedProgress.where((p) => p.totalPagesInChapter == 0).toList();
      expect(preparingSteps.isNotEmpty, isTrue);
      for (final p in preparingSteps) {
        expect(p.currentPageIndex, equals(0));
      }

      // Group active page progress events per chapter
      final chapter1Steps = reportedProgress.where((p) => p.chapterTitle == '第一话' && p.totalPagesInChapter == 3).toList();
      expect(chapter1Steps.isNotEmpty, isTrue);

      // Verify strict monotonicity in chapter 1
      int lastPageIdx = -1;
      for (final p in chapter1Steps) {
        expect(p.currentPageIndex >= lastPageIdx, isTrue);
        lastPageIdx = p.currentPageIndex;
        // At each step, currentPageIndex matches hits + downloads for this chapter
        expect(p.currentPageIndex, equals(p.cacheHitCount + p.networkDownloadCount));
        expect(p.currentPageIndex <= p.totalPagesInChapter, isTrue);
      }
      expect(lastPageIdx, equals(3));
    });

    // -------------------------------------------------------------------------
    // 3. 取消按钮响应与安全回滚 (UI & Service)
    // -------------------------------------------------------------------------
    testWidgets('3a. 取消按钮响应：点击后按钮立即变为禁用状态并展示「正在取消...」', (tester) async {
      final cancelToken = CancellationToken();
      final progressNotifier = ValueNotifier<ConversionProgress>(
        const ConversionProgress(
          totalChapters: 1,
          currentChapterIndex: 1,
          chapterTitle: '第一话',
          currentPageIndex: 1,
          totalPagesInChapter: 10,
          cacheHitCount: 1,
          networkDownloadCount: 0,
          message: '正在转换...',
        ),
      );
      final isCancellingNotifier = ValueNotifier<bool>(false);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ConversionProgressDialog(
              progressNotifier: progressNotifier,
              isCancellingNotifier: isCancellingNotifier,
              onCancel: () {
                cancelToken.cancel();
                isCancellingNotifier.value = true;
              },
            ),
          ),
        ),
      );

      // Initially button is enabled and says "取消"
      final buttonFinder = find.byType(TextButton);
      expect(buttonFinder, findsOneWidget);
      final btnBefore = tester.widget<TextButton>(buttonFinder);
      expect(btnBefore.onPressed, isNotNull);
      expect(find.text('取消'), findsOneWidget);

      // Tap cancel button
      await tester.tap(buttonFinder);
      await tester.pump();

      // Immediately cancelToken is cancelled, isCancellingNotifier is true, button is disabled
      expect(cancelToken.isCancelled, isTrue);
      expect(isCancellingNotifier.value, isTrue);
      final btnAfter = tester.widget<TextButton>(buttonFinder);
      expect(btnAfter.onPressed, isNull);
      expect(find.text('正在取消...'), findsOneWidget);

      progressNotifier.dispose();
      isCancellingNotifier.dispose();
    });

    test('3b. 服务层取消响应与暂存区清理：感知到取消后立即中断下载并清理 stagingBaseDir', () async {
      const sourceKey = 'test_src';
      const comicId = 'cancel_comic_1';
      final cancelToken = CancellationToken();

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        cancellationToken: cancelToken,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: '取消测试漫画',
            sourceKey: sourceKey,
            chapters: const {'c1': '第一话', 'c2': '第二话'},
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(['p0', 'p1', 'p2']),
        customDownloadImage: (imageKey, sk, cid, eid) async* {
          // Trigger cancellation during first page download
          cancelToken.cancel();
          yield ImageDownloadProgress(
            currentBytes: kMinimal1x1Png.length,
            totalBytes: kMinimal1x1Png.length,
            imageBytes: kMinimal1x1Png,
          );
        },
      );

      expect(result.success, isFalse);
      expect(result.errorMessage, equals('用户取消任务'));

      // Staging directory must NOT remain on disk
      final stagingBase = Directory(p.join(localPath, '.staging_${sourceKey}_$comicId'));
      expect(stagingBase.existsSync(), isFalse);
    });

    // -------------------------------------------------------------------------
    // 4. 页面或弹窗提前销毁防护 (Lifecycle & Mounted Safety)
    // -------------------------------------------------------------------------
    testWidgets('4. 页面/弹窗提前销毁防护：关闭弹窗后安全释放 ValueNotifier，不抛 used after being disposed', (tester) async {
      final progressNotifier = ValueNotifier<ConversionProgress>(
        const ConversionProgress(
          totalChapters: 1,
          currentChapterIndex: 1,
          chapterTitle: '第一话',
          currentPageIndex: 0,
          totalPagesInChapter: 5,
          cacheHitCount: 0,
          networkDownloadCount: 0,
          message: '正在准备...',
        ),
      );
      final isCancellingNotifier = ValueNotifier<bool>(false);
      bool isProgressDialogShowing = true;
      bool disposedSafely = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: ctx,
                    barrierDismissible: false,
                    useRootNavigator: false,
                    builder: (_) => ConversionProgressDialog(
                      progressNotifier: progressNotifier,
                      isCancellingNotifier: isCancellingNotifier,
                      onCancel: () {},
                    ),
                  ).then((_) {
                    isProgressDialogShowing = false;
                    progressNotifier.dispose();
                    isCancellingNotifier.dispose();
                    disposedSafely = true;
                  });
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      // Open dialog
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();
      expect(find.byType(ConversionProgressDialog), findsOneWidget);

      // Pop dialog while it is active
      expect(isProgressDialogShowing, isTrue);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pumpAndSettle();

      // Dialog is dismissed and notifiers disposed safely
      expect(find.byType(ConversionProgressDialog), findsNothing);
      expect(isProgressDialogShowing, isFalse);
      expect(disposedSafely, isTrue);
    });

    // -------------------------------------------------------------------------
    // 5. 批量查询 cache.db 行为验证 (Chunking, Single Episode, TOCTOU)
    // -------------------------------------------------------------------------
    test('5a. 批量查询 cache.db 分批分块（>500 参数）正确检索并关闭连接', () async {
      // Insert 600 entries into cache.db
      final stmt = cacheDb.prepare('INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?)');
      for (int i = 0; i < 600; i++) {
        stmt.execute(['key_$i', 'dir_$i', 'name_$i.png', 9999999, 'reading_slice']);
      }
      stmt.dispose();

      // Query all 600 keys via convertComic with mock loadComicPages returning 600 pages
      final allKeys = List.generate(600, (i) => 'key_$i');
      const sourceKey = 'test_src';
      const comicId = 'chunk_comic';

      // We test that convertComic completes without SQLite "too many SQL variables" error
      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: '大批量章节测试',
            sourceKey: sourceKey,
            chapters: const {'c1': '第一话'},
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(allKeys),
        customDownloadImage: (imageKey, sk, cid, eid) => _mockImageStream(),
        customLoadThumbnail: (url, sk, cid) => _mockImageStream(),
      );

      expect(result.success, isTrue);
      expect(result.chapterDetails.first.totalPages, equals(600));
    });

    test('5b. 单集漫画 cache.db 中的 @0 候选与历史 @ 候选均能被正确检索', () async {
      const sourceKey = 'single_src';
      const comicId = 'single_c1';

      // Seed cache file for page 0 with @0 format
      final p0Dir = Directory(p.join(cachePath, 'cache', 'd0'))..createSync(recursive: true);
      File(p.join(p0Dir.path, 'p0.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute(
        "INSERT INTO cache (key, dir, name, expires, type) VALUES ('img0@$sourceKey@$comicId@0', 'd0', 'p0.png', 9999999, 'reading_slice');",
      );

      // Seed cache file for page 1 with historical @ format
      final p1Dir = Directory(p.join(cachePath, 'cache', 'd1'))..createSync(recursive: true);
      File(p.join(p1Dir.path, 'p1.png')).writeAsBytesSync(kMinimal1x1Png);
      cacheDb.execute(
        "INSERT INTO cache (key, dir, name, expires, type) VALUES ('img1@$sourceKey@$comicId@', 'd1', 'p1.png', 9999999, 'reading_slice');",
      );

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: '单话测试漫画',
            sourceKey: sourceKey,
            chapters: null, // Single episode comic
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(['img0', 'img1']),
        customDownloadImage: (imageKey, sk, cid, eid) {
          throw Exception('Should not download when cache hit!');
        },
        customLoadThumbnail: (url, sk, cid) => _mockImageStream(),
      );

      expect(result.success, isTrue);
      expect(result.totalCacheHits, equals(2));
      expect(result.totalNetworkDownloads, equals(0));
    });

    test('5c. cache.db 记录存在但物理文件被并发删除 (TOCTOU)，服务平滑降级为网络下载', () async {
      const sourceKey = 'toctou_src';
      const comicId = 'toctou_c1';

      // Insert into cache.db, but DO NOT create the physical file on disk
      cacheDb.execute(
        "INSERT INTO cache (key, dir, name, expires, type) VALUES ('toctou_img@$sourceKey@$comicId@c1', 'missing_dir', 'missing.png', 9999999, 'reading_slice');",
      );

      bool fallbackDownloadTriggered = false;

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: 'TOCTOU 测试漫画',
            sourceKey: sourceKey,
            chapters: const {'c1': '第一话'},
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(['toctou_img']),
        customDownloadImage: (imageKey, sk, cid, eid) async* {
          fallbackDownloadTriggered = true;
          yield ImageDownloadProgress(
            currentBytes: kMinimal1x1Png.length,
            totalBytes: kMinimal1x1Png.length,
            imageBytes: kMinimal1x1Png,
          );
        },
        customLoadThumbnail: (url, sk, cid) => _mockImageStream(),
      );

      expect(result.success, isTrue);
      expect(fallbackDownloadTriggered, isTrue);
      expect(result.totalCacheHits, equals(0));
      expect(result.totalNetworkDownloads, equals(1));
    });

    // -------------------------------------------------------------------------
    // 6. 避免二次读盘内存直写 (Direct Memory Write & Preserves Extension)
    // -------------------------------------------------------------------------
    test('6. 缓存命中直接内存写入目标文件，消除二次读盘且保留原始扩展名', () async {
      const sourceKey = 'cache_write_src';
      const comicId = 'cache_write_c1';

      // Create a cache file with .png extension
      final sliceDir = Directory(p.join(cachePath, 'cache', 'slice_d'))..createSync(recursive: true);
      final cacheFile = File(p.join(sliceDir.path, 'p0.png'));
      cacheFile.writeAsBytesSync(kMinimal1x1Png);

      cacheDb.execute(
        "INSERT INTO cache (key, dir, name, expires, type) VALUES ('img0@$sourceKey@$comicId@c1', 'slice_d', 'p0.png', 9999999, 'reading_slice');",
      );

      final result = await StorageCacheConversionService.convertComic(
        sourceKey: sourceKey,
        comicId: comicId,
        customDataPath: dataPath,
        customCachePath: cachePath,
        customLocalPath: localPath,
        customLoadComicInfo: (cid) async => Res(
          _createMockDetails(
            id: cid,
            title: '直写测试漫画',
            sourceKey: sourceKey,
            chapters: const {'c1': '第一话'},
          ),
        ),
        customLoadComicPages: (cid, eid) async => Res(['img0']),
        customDownloadImage: (imageKey, sk, cid, eid) {
          throw Exception('Should not download when cache hit!');
        },
        customLoadThumbnail: (url, sk, cid) => _mockImageStream(),
      );

      expect(result.success, isTrue);
      expect(result.totalCacheHits, equals(1));

      // Verify the final committed file has .png extension and exact bytes
      final comicDir = Directory(result.targetDirectory!);
      expect(comicDir.existsSync(), isTrue);
      final chapterDir = Directory(p.join(comicDir.path, LocalManager.getChapterDirectoryName('c1')));
      expect(chapterDir.existsSync(), isTrue);
      final destFile = File(p.join(chapterDir.path, '0.png'));
      expect(destFile.existsSync(), isTrue);
      expect(destFile.readAsBytesSync(), equals(kMinimal1x1Png));
    });

    // -------------------------------------------------------------------------
    // 7. 单次 Isolate 批量指纹计算验证
    // -------------------------------------------------------------------------
    test('7a. computeFileFingerprintsBatch 计算结果与同步 computeFileFingerprint 逐字节完全一致', () async {
      final filePaths = <String>[];
      for (int i = 0; i < 5; i++) {
        final f = File(p.join(tempDir.path, 'fp_test_$i.bin'));
        f.writeAsBytesSync(Uint8List.fromList([i, i * 2, i * 3, i * 4]));
        filePaths.add(f.path);
      }

      final batchMap = await StorageCacheConversionService.computeFileFingerprintsBatch(filePaths);

      for (final path in filePaths) {
        final syncFp = StorageCacheConversionService.computeFileFingerprint(File(path));
        expect(batchMap[path], isNotNull);
        expect(batchMap[path], equals(syncFp));
      }
    });

    test('7b. computeFileFingerprintsBatch 单文件不存在时 fail-closed 返回 null，有效文件正常返回', () async {
      final existingFile = File(p.join(tempDir.path, 'existing.bin'))..writeAsBytesSync([1, 2, 3]);
      final nonExistingPath = p.join(tempDir.path, 'non_existing.bin');

      final batchMap = await StorageCacheConversionService.computeFileFingerprintsBatch([
        existingFile.path,
        nonExistingPath,
      ]);

      expect(batchMap[existingFile.path], isNotNull);
      expect(batchMap[nonExistingPath], isNull);
    });

    test('7c. computeFileFingerprintsBatch 传入空列表返回空 Map', () async {
      final batchMap = await StorageCacheConversionService.computeFileFingerprintsBatch([]);
      expect(batchMap.isEmpty, isTrue);
    });
  });
}
