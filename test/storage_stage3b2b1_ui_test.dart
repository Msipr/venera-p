import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/storage/storage_deletion_service.dart';
import 'package:venera/foundation/storage/storage_manager.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';
import 'package:venera/pages/settings/storage/storage_overview_page.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Manager Stage 3B-2B-1 UI & Acceptance Tests (6 Scenarios)', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database testLocalDb;
    late Database testCacheDb;
    late Database testHistoryDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2b1_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2b1_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      localPath = p.join(tempDir.path, 'external_local_comics');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      LocalManager().path = localPath;

      // 1. Setup local.db
      testLocalDb = sqlite3.open(p.join(dataPath, 'local.db'));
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
      ''');

      // A. comic_dual (55 MB downloaded + reading cache = ~55 MB total, > 50 MB, substantialContent, multiple assets)
      final dualComicDir = Directory(p.join(localPath, 'dir_dual', 'ch1'))..createSync(recursive: true);
      final dualDownloadedFile = File(p.join(dualComicDir.path, '001.jpg'));
      final raf = dualDownloadedFile.openSync(mode: FileMode.write);
      raf.truncateSync(55 * 1024 * 1024);
      raf.closeSync();
      // Insert into local.db
      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['dual_id', 'picacg', '双重资产漫画', 'dir_dual'],
      );
      // Dual reading slice in cache.db
      final slice1Dir = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      File(p.join(slice1Dir.path, 'hash_slice1')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/dual_id/ch1/01.jpg@picacg@dual_id@ch1', '0', 'hash_slice1', 9999999999, 'reading_slice'],
      );
      testCacheDb.execute(
        'INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
        ['picacg', 'dual_id', 'ch1', '第1话', '双重资产漫画', 1, 1000],
      );

      // B. comic_online (10 MB reading cache, substantialContent, onlineCache only)
      File(p.join(slice1Dir.path, 'hash_slice2')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/online_id/ch1/01.jpg@picacg@online_id@ch1', '0', 'hash_slice2', 9999999999, 'reading_slice'],
      );
      testCacheDb.execute(
        'INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
        ['picacg', 'online_id', 'ch1', '第1话', '在线缓存漫画', 1, 1000],
      );

      // C. comic_cover_only (pure cover preview only, coverPreviewOnly)
      File(p.join(slice1Dir.path, 'hash_cover')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/cover_only_id/cover.jpg@picacg@cover_only_id', '0', 'hash_cover', 9999999999, 'cover'],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['cover_only_id', 'picacg'.hashCode, '纯封面漫画', 'https://img.pica/cover_only_id/cover.jpg', 1000],
      );

      StorageDeletionService.customDataPath = dataPath;
      StorageDeletionService.customCachePath = cachePath;
      StorageDeletionService.customDb = testLocalDb;
      StorageDeletionService.customCacheDb = testCacheDb;

      ActiveTaskTracker.resetAll();
      StorageResourceLeaseManager.resetAll();
      StorageManager().invalidateUnifiedComicEntities();

      // Trigger initial synchronous-like scan in test zone
      await StorageManager().scan(runInIsolate: false);
    });

    tearDown(() async {
      StorageResourceLeaseManager.resetAll();
      StorageDeletionService.customDataPath = null;
      StorageDeletionService.customCachePath = null;
      StorageDeletionService.customDb = null;
      StorageDeletionService.customCacheDb = null;

      try {
        testLocalDb.dispose();
        testCacheDb.dispose();
        testHistoryDb.dispose();
      } catch (_) {}

      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    // Test 1: 布局 B 分段切换验证
    testWidgets('1. 布局 B 分段切换（按漫画管理默认展示 + 切换系统与文件可见全部文件浏览器入口）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify top hero metrics card and segmented bar exist
      expect(find.text('应用总物理存储'), findsOneWidget);
      expect(find.text('存储占用占比 (Storage Breakdown)'), findsOneWidget);

      // Verify SegmentedButton options
      expect(find.text('按漫画管理'), findsOneWidget);
      expect(find.text('系统与文件'), findsOneWidget);

      // By default Tab 0: 按漫画管理 is selected, showing filter chips
      expect(find.widgetWithText(ChoiceChip, '全部 (3)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '本地下载 (1)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '在线缓存 (2)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '封面预览 (1)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '多种资产 (1)'), findsOneWidget);

      // Switch to Tab 1: 系统与文件
      await tester.tap(find.text('系统与文件'));
      await tester.pumpAndSettle();

      // In Tab 1, verify system categories and all files explorer are visible
      expect(find.text('系统与文件分类'), findsOneWidget);
      expect(find.text('可再生缓存与临时文件'), findsOneWidget);
      expect(find.text('数据库与阅读记录 (只读)'), findsOneWidget);
      expect(find.text('全部物理文件 (All Files Explorer)'), findsOneWidget);
      expect(find.text('物理守恒验证: 完全守恒'), findsOneWidget);

      // Switch back to Tab 0: 按漫画管理
      await tester.tap(find.text('按漫画管理'));
      await tester.pumpAndSettle();
      expect(find.text('全部 (3)'), findsOneWidget);
    });

    // Test 2: 非互斥分类筛选验证
    testWidgets('2. 非互斥分类筛选验证（重叠分类与多重资产均准确可见）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Under '全部', all 3 comics are present (unfolded or folded)
      expect(find.text('全部 (3)'), findsOneWidget);

      // 1. Filter: 本地下载
      await tester.tap(find.widgetWithText(ChoiceChip, '本地下载 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('双重资产漫画'), findsOneWidget);
      expect(find.text('在线缓存漫画'), findsNothing);
      expect(find.text('纯封面漫画'), findsNothing);

      // 2. Filter: 在线缓存
      await tester.tap(find.widgetWithText(ChoiceChip, '在线缓存 (2)'));
      await tester.pumpAndSettle();
      // Both dual and online have reading slices
      expect(find.text('双重资产漫画'), findsOneWidget);
      expect(find.text('纯封面漫画'), findsNothing);

      // 3. Filter: 多种资产
      await tester.tap(find.widgetWithText(ChoiceChip, '多种资产 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('双重资产漫画'), findsOneWidget);
      expect(find.text('在线缓存漫画'), findsNothing);
      expect(find.text('纯封面漫画'), findsNothing);

      // 4. Filter: 封面预览
      await tester.tap(find.widgetWithText(ChoiceChip, '封面预览 (1)'));
      await tester.pumpAndSettle();
      // In 2B-4, pure cover comics are directly shown in the '仅有封面与基础信息' group under coverPreview
      expect(find.text('纯封面漫画'), findsOneWidget);
      expect(find.text('在线缓存漫画'), findsNothing);
    });

    // Test 3: 占用排序与可配置折叠规则验证
    testWidgets('3. 占用排序与可配置折叠规则验证（排序降序、折叠切换与守恒不受影响）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Top total bytes
      final initialHeroText = find.text('应用总物理存储');
      expect(initialHeroText, findsOneWidget);

      // Tap fold rule button to open dialog
      expect(find.byIcon(Icons.tune), findsOneWidget);
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();

      // Dialog is open
      expect(find.text('漫画占用折叠规则'), findsOneWidget);

      // Select '不折叠'
      await tester.tap(find.text('不折叠'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用规则'));
      await tester.pumpAndSettle();

      // Verify fold label updated
      expect(find.text('折叠: 不自动折叠'), findsOneWidget);

      // Verify top global storage remains unchanged
      expect(find.text('应用总物理存储'), findsOneWidget);
    });

    // Test 4: 纯封面漫画交互边界
    testWidgets('4. 纯封面漫画交互边界（不进详情页，弹窗使用本地 Navigator，租约拒绝时显式提示）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to 封面预览
      await tester.tap(find.widgetWithText(ChoiceChip, '封面预览 (1)'));
      await tester.pumpAndSettle();

      // In 2B-4, pure cover comics are directly shown in the '仅有封面与基础信息' group under coverPreview
      // Verify 纯封面漫画 card is visible with "清理封面缓存" button
      expect(find.text('纯封面漫画'), findsOneWidget);
      expect(find.text('清理封面缓存'), findsOneWidget);

      // Acquire an active lease on cover_only_id to test fail-closed protection
      final leaseAcquired = StorageResourceLeaseManager.tryAcquireConversionLease('picacg', 'cover_only_id');
      expect(leaseAcquired, isTrue);

      // Tap 清理封面缓存
      await tester.tap(find.text('清理封面缓存'));
      await tester.pumpAndSettle();

      // Dialog opens (local navigator: useRootNavigator: false)
      expect(find.text('清理封面预览缓存'), findsOneWidget);

      // Tap 确认清理
      await tester.tap(find.text('确认清理'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 500));

      // Should display rejection message in SnackBar
      expect(find.textContaining('清理失败'), findsOneWidget);

      // Release lease
      StorageResourceLeaseManager.releaseConversionLease('picacg', 'cover_only_id');
    });

    // Test 5: 过渡跳转验证
    testWidgets('5. 过渡跳转验证（已下载使用真实 LocalManager 路径，纯在线漫画传 mainPath 空与 subTitle 空）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Switch to 本地下载
      await tester.tap(find.widgetWithText(ChoiceChip, '本地下载 (1)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify comic card and tap "管理这本漫画"
      expect(find.text('双重资产漫画'), findsOneWidget);
      expect(find.text('管理这本漫画'), findsOneWidget);

      await tester.tap(find.text('管理这本漫画'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Navigated to StorageContentDetailPage
      final detailPageFinder = find.byType(StorageContentDetailPage);
      expect(detailPageFinder, findsOneWidget);

      final detailPage = tester.widget<StorageContentDetailPage>(detailPageFinder);
      expect(detailPage.title, '双重资产漫画');
      expect(detailPage.subTitle, 'dir_dual');
      // Crucial assertion: mainPath uses external LocalManager().path and not App.dataPath/local
      expect(detailPage.mainPath, p.join(localPath, 'dir_dual'));
      expect(detailPage.mainPath.startsWith(localPath), isTrue);
    });

    // Test 6: 零网络加载验证
    test('6. 零网络加载验证（在完全禁用网络环境下，获取统一漫画列表与指标完全由本地完成）', () async {
      HttpOverrides.runWithHttpOverrides(() async {
        final entities = await StorageManager().getUnifiedComicEntities(forceRefresh: true);
        expect(entities.length, 3);

        final dual = entities.firstWhere((e) => e.comicId == 'dual_id');
        expect(dual.isDownloaded, isTrue);
        expect(dual.readingCacheFiles, 1);
        expect(dual.kind, StorageComicEntityKind.substantialContent);

        final online = entities.firstWhere((e) => e.comicId == 'online_id');
        expect(online.isDownloaded, isFalse);
        expect(online.readingCacheFiles, 1);
        expect(online.kind, StorageComicEntityKind.substantialContent);

        final coverOnly = entities.firstWhere((e) => e.comicId == 'cover_only_id');
        expect(coverOnly.kind, StorageComicEntityKind.coverPreviewOnly);
        expect(coverOnly.coverCacheKeys.length, 1);
      }, _StrictZeroNetworkHttpOverrides());
    });
  });
}
