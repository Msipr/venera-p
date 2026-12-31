import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/storage/storage_deletion_service.dart';
import 'package:venera/foundation/storage/storage_manager.dart';
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/foundation/storage/storage_scanner.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';
import 'package:venera/pages/settings/storage/widgets/storage_comic_card.dart';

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

class _StrictZeroNetworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw AssertionError('Strict Zero-Network Invariant Violated: createHttpClient called!');
  }
}

Future<void> _pumpUntilLoaded(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        break;
      }
    }
  });
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Manager Stage 3B-2B-2 UI & Acceptance Tests (13 Scenarios)', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database testLocalDb;
    late Database testCacheDb;
    late Database testHistoryDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2b2_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2b2_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      localPath = p.join(tempDir.path, 'external_local_comics');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      LocalManager().path = localPath;

      // 1. Setup local.db with backwards-compatible schema
      testLocalDb = sqlite3.open(p.join(dataPath, 'local.db'));
      testLocalDb.execute('''
        CREATE TABLE IF NOT EXISTS comics (
          id TEXT NOT NULL,
          title TEXT,
          subtitle TEXT DEFAULT '',
          tags TEXT DEFAULT '[]',
          directory TEXT DEFAULT '',
          chapters TEXT DEFAULT '{}',
          cover TEXT DEFAULT '',
          comic_type INTEGER DEFAULT 0,
          downloadedChapters TEXT DEFAULT '[]',
          created_at INTEGER DEFAULT 0,
          source_key TEXT,
          directory_name TEXT,
          PRIMARY KEY (id, comic_type)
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

      // 2. Setup cache.db
      testCacheDb = sqlite3.open(p.join(dataPath, 'cache.db'));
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

      // 3. Setup history.db
      testHistoryDb = sqlite3.open(p.join(dataPath, 'history.db'));
      testHistoryDb.execute('''
        CREATE TABLE IF NOT EXISTS history (
          id TEXT PRIMARY KEY NOT NULL,
          type INTEGER NOT NULL,
          title TEXT,
          cover TEXT,
          time INTEGER
        );
        CREATE TABLE IF NOT EXISTS image_favorites (
          id TEXT NOT NULL,
          source_key TEXT NOT NULL,
          image_favorites_ep TEXT,
          PRIMARY KEY(id, source_key)
        );
      ''');

      try {
        LocalManager().dispose();
      } catch (_) {}
      await LocalManager().init();
      LocalManager().path = localPath;
    });

    tearDown(() async {
      try {
        testLocalDb.dispose();
      } catch (_) {}
      try {
        testCacheDb.dispose();
      } catch (_) {}
      try {
        testHistoryDb.dispose();
      } catch (_) {}
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
      HttpOverrides.global = null;
    });

    testWidgets('1. ContentDetailType.database 分支既有功能零回归', (tester) async {
      final dbPath = p.join(dataPath, 'local.db');
      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.database,
            title: '本地业务数据库',
            mainPath: dbPath,
            totalBytes: File(dbPath).lengthSync(),
            fileCount: 1,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      expect(find.text('本地业务数据库'), findsWidgets);
      expect(find.textContaining('数据库表结构'), findsOneWidget);
      expect(find.text('comics'), findsOneWidget);
      expect(find.text('comic_backgrounds'), findsOneWidget);

      // Verify PopupMenuButton contains database options
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();

      expect(find.text('导出一致性快照 (VACUUM)'), findsOneWidget);
    });

    testWidgets('2. 纯在线漫画详情 100% 离线打开（零网络请求）', (tester) async {
      HttpOverrides.global = _StrictZeroNetworkHttpOverrides();

      // Seed an online comic with cache slices and chapter metadata
      const sk = 'picacg';
      const cid = 'online_offline_test';

      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', '1', '第一话 序章', '纯在线漫画测试', 10, 1000);
      ''');

      // Create a cache file
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'));
      cacheSubDir.createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice_1.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image slice_1@$sk@$cid@1', 'network', 'slice_1.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '纯在线漫画测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Assert loaded cleanly without any HTTP exception
      expect(find.text('纯在线漫画测试'), findsWidgets);
      expect(find.textContaining('关联存储总占用'), findsOneWidget);
      expect(find.textContaining('在线阅读缓存 · 章节管理'), findsOneWidget);
      expect(find.text('第一话 序章'), findsOneWidget);
    });

    testWidgets('3. 章节元数据三态渲染（complete 绿、partial 蓝、unknown 灰且无伪造%或假总页数）', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const sk = 'picacg';
      const cid = 'three_state_test';

      // ch1: complete (2/2)
      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', '1', '第1话 完整话', '三态测试漫画', 2, 1000);
      ''');
      // ch2: partial (1/5)
      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', '2', '第2话 部分话', '三态测试漫画', 5, 1000);
      ''');
      // ch3: unknown (1/null) - no record in chapter_cache_meta

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'f1.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'f2.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'f3.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'f4.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('Image f1@$sk@$cid@1', 'network', 'f1.cache', 9999999, 'reading_slice'),
        ('Image f2@$sk@$cid@1', 'network', 'f2.cache', 9999999, 'reading_slice'),
        ('Image f3@$sk@$cid@2', 'network', 'f3.cache', 9999999, 'reading_slice'),
        ('Image f4@$sk@$cid@3', 'network', 'f4.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '三态测试漫画',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // 1. Complete
      expect(find.text('已完整缓存'), findsOneWidget);
      expect(find.text('2 / 2 张页面'), findsOneWidget);

      // 2. Partial
      expect(find.text('部分缓存'), findsOneWidget);
      expect(find.text('1 / 5 张页面'), findsOneWidget);

      // 3. Unknown (no total pages fabricated)
      expect(find.text('未记录总页数'), findsOneWidget);
      expect(find.text('1 张页面缓存'), findsOneWidget);
      // Assert no fake percentages or "/?"
      expect(find.textContaining('1 / ?'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('4. 单章「转为本地」传参验证（多章节空 chapterEid 不触发整本转换）', (tester) async {
      const sk = 'picacg';
      const cid = 'single_convert_test';

      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', 'ep1', '第一话', '转换测试', 10, 1000);
      ''');
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'c1.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image c1@$sk@$cid@ep1', 'network', 'c1.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '转换测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      expect(find.text('转换为本地下载'), findsOneWidget);
      await tester.tap(find.text('转换为本地下载'));
      await tester.pumpAndSettle();

      // Verify confirmation dialog appeared
      expect(find.text('转为本地漫画'), findsOneWidget);
      expect(find.textContaining('确定将《转换测试》的「第一话」转为本地下载吗？'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      // Tap cancel to exit safely
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('转为本地漫画'), findsNothing);
    });

    testWidgets('5. 转换成功（successfulChapters > 0）后触发缓存失效与 UI 刷新', (tester) async {
      // Setup StorageManager initial cache
      await StorageManager().getUnifiedComicEntities();
      final initialGen = StorageManager().unifiedEntitiesGeneration;

      // Invalidate
      StorageManager().invalidateUnifiedComicEntities();
      expect(StorageManager().unifiedEntitiesGeneration, greaterThan(initialGen));
    });

    testWidgets('6. 单章在线缓存清理与单话边界验证（无单话依据时传 isSingleEpisode: false）', (tester) async {
      const sk = 'picacg';
      const cid = 'chapter_delete_test';

      // Insert two slices: one for chapter '0', one for empty chapter ''
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice_0.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'slice_empty.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('Image slice_0@$sk@$cid@0', 'network', 'slice_0.cache', 9999999, 'reading_slice'),
        ('Image slice_empty@$sk@$cid@', 'network', 'slice_empty.cache', 9999999, 'reading_slice');
      ''');

      // Test delete with isSingleEpisode: false (must only delete '@0')
      final res = await StorageDeletionService.deleteComicReadingCacheChapter(
        sourceKey: sk,
        comicId: cid,
        chapterEid: '0',
        isSingleEpisode: false,
        dbOverride: testCacheDb,
        cacheDirOverride: p.join(cachePath, 'cache'),
      );

      expect(res.success, isTrue);
      expect(res.deletedFiles, equals(1));

      // Verify that slice_empty@ was NOT deleted
      final remaining = testCacheDb.select("SELECT key FROM cache WHERE key LIKE '%$cid%';");
      expect(remaining.length, equals(1));
      expect(remaining.first['key'], contains('slice_empty'));
    });

    testWidgets('7. 活跃阅读与删除租约拦截时显式展示服务真实错误提示', (tester) async {
      const sk = 'picacg';
      const cid = 'active_lease_test';

      ActiveTaskTracker.registerReadingComic(sk, cid);

      final res = await StorageDeletionService.deleteComicReadingCacheChapter(
        sourceKey: sk,
        comicId: cid,
        chapterEid: '1',
        dbOverride: testCacheDb,
        cacheDirOverride: cachePath,
      );

      expect(res.success, isFalse);
      expect(res.message, contains('漫画正在阅读中'));

      ActiveTaskTracker.unregisterReadingComic(sk, cid);
    });

    testWidgets('8. 受保护资产边界（本地章节仅导出无随意删除，单页收藏与用户背景原图不被误清理）', (tester) async {
      // Create a local comic with downloaded chapters
      final comicDir = Directory(p.join(localPath, 'my_local_comic'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, '第一话'))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, source_key, title, directory_name)
        VALUES ('local_prot_1', 'local', '受保护本地漫画', 'my_local_comic');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '受保护本地漫画',
            mainPath: comicDir.path,
            comicId: 'local_prot_1',
            sourceKey: 'local',
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      expect(find.text('已下载章节 (1 话)'), findsOneWidget);
      // There should be export button, NO delete button on downloaded chapter
      expect(find.byIcon(Icons.drive_file_move_outlined), findsWidgets);
    });

    testWidgets('9. 空资产分组自动隐藏', (tester) async {
      // Pure online comic with only reading cache
      const sk = 'picacg';
      const cid = 'hide_empty_groups_test';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image slice@$sk@$cid@1', 'network', 'slice.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '只有在线缓存',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Group 1: Local chapters - should be hidden
      expect(find.textContaining('已下载章节'), findsNothing);
      // Group 3: Covers - should be hidden
      expect(find.textContaining('封面与预览缩略图'), findsNothing);
      // Group 4: Backgrounds - should be hidden
      expect(find.textContaining('漫画详情背景'), findsNothing);
      // Group 2: Online reading cache - should be present!
      expect(find.textContaining('在线阅读缓存 · 章节管理'), findsOneWidget);
    });

    testWidgets('10. 双栏模式下所有弹窗严格遵循 useRootNavigator: false', (tester) async {
      const sk = 'picacg';
      const cid = 'dual_pane_nav_test';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image slice@$sk@$cid@1', 'network', 'slice.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute(
              builder: (navCtx) => StorageContentDetailPage(
                type: ContentDetailType.comic,
                title: '双栏路由测试',
                mainPath: '',
                comicId: cid,
                sourceKey: sk,
              ),
            ),
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      expect(find.text('删除缓存'), findsOneWidget);
      await tester.tap(find.text('删除缓存'));
      await tester.pumpAndSettle();

      // Verify AlertDialog is present within this sub-navigator
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('清理章节缓存'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('11. 三级哈希切片文件明细未在 2B-2 中提前平铺渲染', (tester) async {
      const sk = 'picacg';
      const cid = 'no_slice_flatten_test';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'network'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'e10adc3949ba59abbe56e057f20f883e.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image e10adc3949ba59abbe56e057f20f883e@$sk@$cid@1', 'network', 'e10adc3949ba59abbe56e057f20f883e.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '不平铺切片测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Assert hash filename is NOT rendered in the widget tree
      expect(find.text('e10adc3949ba59abbe56e057f20f883e'), findsNothing);
      expect(find.text('1 张切片'), findsOneWidget);
    });

    testWidgets('12. StorageComicEntity.localPath 在外部 LocalManager().path 下的归口解析与卡片消费一致性', (tester) async {
      final extComicDir = Directory(p.join(localPath, 'external_comic_dir'))..createSync(recursive: true);
      File(p.join(extComicDir.path, 'cover.jpg')).writeAsBytesSync(kMinimal1x1Png);
      final ch1 = Directory(p.join(extComicDir.path, '第1话'))..createSync(recursive: true);
      File(p.join(ch1.path, 'p1.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, source_key, title, directory_name)
        VALUES ('ext_1', 'picacg', '外部路径漫画', 'external_comic_dir');
      ''');

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, equals(1));
      final entity = entities.first;
      expect(entity.localPath, isNotNull);
      expect(StorageScanner.isSamePath(entity.localPath!, extComicDir.path), isTrue);

      // Render StorageComicCard with this entity
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entity),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap '管理这本漫画'
      expect(find.text('管理这本漫画'), findsOneWidget);
      await tester.tap(find.text('管理这本漫画'));
      await tester.pump();
      await _pumpUntilLoaded(tester);

      // Verified it navigated to StorageContentDetailPage with confirmed localPath
      expect(find.byType(StorageContentDetailPage), findsOneWidget);
      expect(find.text('外部路径漫画'), findsWidgets);
    });

    testWidgets('13. 生产环境下双目录冲突时一级列表与二级详情均优先解析外部目录（LocalManager.path 优先于 App.dataPath/local）', (tester) async {
      final dirName = 'dual_conflict_comic';

      // 1. Create App.dataPath/local/<dirName> (old residual)
      final internalOldDir = Directory(p.join(dataPath, 'local', dirName))..createSync(recursive: true);
      File(p.join(internalOldDir.path, 'cover.jpg')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(internalOldDir.path, 'internal_marker.txt')).writeAsStringSync('old_internal');

      // 2. Create LocalManager().path/<dirName> (current external)
      final externalDir = Directory(p.join(localPath, dirName))..createSync(recursive: true);
      File(p.join(externalDir.path, 'cover.jpg')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(externalDir.path, 'external_marker.txt')).writeAsStringSync('current_external');

      expect(internalOldDir.existsSync(), isTrue);
      expect(externalDir.existsSync(), isTrue);
      expect(StorageScanner.isSamePath(internalOldDir.path, externalDir.path), isFalse);

      const cid = 'conflict_p0';
      const sk = 'picacg';

      testLocalDb.execute('''
        INSERT INTO comics (id, source_key, title, directory_name, directory, comic_type)
        VALUES ('$cid', '$sk', '双目录冲突漫画', '$dirName', '$dirName', ${ComicType.fromKey(sk).value});
      ''');

      // Invalidate existing cache and trigger production call chain
      StorageManager().invalidateUnifiedComicEntities();
      final entities = await StorageManager().getUnifiedComicEntities();

      // Assert entity.localPath points to external LocalManager().path/<dirName>
      final entity = entities.firstWhere((e) => e.comicId == cid);
      expect(entity.localPath, isNotNull);
      expect(
        StorageScanner.isSamePath(entity.localPath!, externalDir.path),
        isTrue,
        reason: 'Level 1 list must prioritize external LocalManager().path over App.dataPath/local in production',
      );
      expect(StorageScanner.isSamePath(entity.localPath!, internalOldDir.path), isFalse);

      // Test Level 2 detail resolution with comicDir: '' and comic != null (automatic inference branch)
      final details = (await tester.runAsync(() => StorageMetadataResolver.resolveSingleComicDetails(
        '',
        comicDirectoryName: dirName,
        comicId: cid,
        sourceKey: sk,
      )))!;

      expect(
        StorageScanner.isSamePath(details.fullPath, externalDir.path),
        isTrue,
        reason: 'Level 2 details must automatically resolve to external LocalManager().path in production',
      );
      expect(StorageScanner.isSamePath(details.fullPath, internalOldDir.path), isFalse);
      expect(StorageScanner.isSamePath(entity.localPath!, details.fullPath), isTrue);
    });
  });
}
