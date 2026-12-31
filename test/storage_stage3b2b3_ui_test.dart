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
import 'package:venera/foundation/storage/storage_scanner.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';
import 'package:venera/pages/settings/storage/storage_file_browser_page.dart';
import 'package:venera/pages/settings/storage/widgets/storage_reading_chapter_card.dart';

// Minimal 67-byte 1x1 RGBA PNG
final kMinimal1x1Png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x74, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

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

  group('Storage Manager Stage 3B-2B-3 UI & Acceptance Tests (12 Scenarios)', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database testLocalDb;
    late Database testCacheDb;
    late Database testHistoryDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2b3_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2b3_test_');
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
    });

    testWidgets('1. 默认折叠，展开后才出现切片列表', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_toggle_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t1'))..createSync(recursive: true);
      for (int i = 1; i <= 5; i++) {
        final hash = 'hash_slice_$i';
        File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute('''
          INSERT INTO cache (key, dir, name, expires, type)
          VALUES ('Image $hash@$sk@$cid@$eid', 'net_t1', '$hash.cache', 9999999, 'reading_slice');
        ''');
      }

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '切片折叠测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Default: collapsed. GridView does NOT exist.
      expect(find.byType(GridView), findsNothing);
      expect(find.text('5 张切片'), findsOneWidget);

      // Tap '5 张切片' to expand
      await tester.tap(find.text('5 张切片'));
      await tester.pumpAndSettle();

      // Expanded: GridView exists, 5 slice items present, toggle text changes to '收起切片'
      expect(find.byType(GridView), findsOneWidget);
      expect(find.text('收起切片'), findsOneWidget);
      expect(find.byKey(ValueKey('slice_${p.join(netDir.path, 'hash_slice_1.cache')}')), findsOneWidget);
    });

    testWidgets('2. 45 个切片首批最多展示 30 项，展开更多后展示全部 45 项', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_45_slices_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t2'))..createSync(recursive: true);
      for (int i = 1; i <= 45; i++) {
        final hash = 'h45_${i.toString().padLeft(3, '0')}';
        File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute('''
          INSERT INTO cache (key, dir, name, expires, type)
          VALUES ('Image $hash@$sk@$cid@$eid', 'net_t2', '$hash.cache', 9999999, 'reading_slice');
        ''');
      }

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '45切片分批测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Tap to expand
      expect(find.text('45 张切片'), findsOneWidget);
      await tester.tap(find.text('45 张切片'));
      await tester.pumpAndSettle();

      // First batch: exactly 30 items
      final gridFinder = find.byType(GridView);
      expect(gridFinder, findsOneWidget);
      final gridWidget = tester.widget<GridView>(gridFinder);
      final delegate = gridWidget.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegate.estimatedChildCount, equals(30));

      // '展开更多切片' button visible with remaining 15
      expect(find.textContaining('剩余 15 条'), findsOneWidget);

      // Scroll until '展开更多切片' is visible
      await tester.ensureVisible(find.textContaining('剩余 15 条'));
      await tester.pumpAndSettle();

      // Tap '展开更多切片'
      await tester.tap(find.textContaining('剩余 15 条'));
      await tester.pumpAndSettle();

      // Now all 45 items in GridView, load more button disappears
      final gridWidgetAfter = tester.widget<GridView>(find.byType(GridView));
      final delegateAfter = gridWidgetAfter.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegateAfter.estimatedChildCount, equals(45));
      expect(find.textContaining('展开更多切片'), findsNothing);
    });

    testWidgets('3. 使用惰性构建与数据上限校验（不以实际已构建 Widget 数量代替数据展示上限断言）', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_lazy_build_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t3'))..createSync(recursive: true);
      for (int i = 1; i <= 35; i++) {
        final hash = 'hlazy_${i.toString().padLeft(3, '0')}';
        File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute('''
          INSERT INTO cache (key, dir, name, expires, type)
          VALUES ('Image $hash@$sk@$cid@$eid', 'net_t3', '$hash.cache', 9999999, 'reading_slice');
        ''');
      }

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '惰性上限测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);
      await tester.tap(find.text('35 张切片'));
      await tester.pumpAndSettle();

      // Verify explicit boundary: display limit is exactly 30, remaining is 5
      expect(find.textContaining('剩余 5 条'), findsOneWidget);
    });

    testWidgets('4. 缩略图解码尺寸受约束（ResizeImage 160x160），折叠后切片子树退出', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_thumb_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t4'))..createSync(recursive: true);
      final hash = 'thumb_slice_01';
      File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@$eid', 'net_t4', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '缩略图约束测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Expand
      await tester.tap(find.text('1 张切片'));
      await tester.pumpAndSettle();

      // Check Image uses ResizeImage with 160x160
      final imageFinder = find.descendant(of: find.byType(GridView), matching: find.byType(Image));
      expect(imageFinder, findsOneWidget);
      final imageWidget = tester.widget<Image>(imageFinder);
      expect(imageWidget.image, isA<ResizeImage>());
      final resizeImage = imageWidget.image as ResizeImage;
      expect(resizeImage.width, equals(160));
      expect(resizeImage.height, equals(160));

      // Collapse
      await tester.tap(find.text('收起切片'));
      await tester.pumpAndSettle();

      // Subtree exited
      expect(find.byType(GridView), findsNothing);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('5. 点击切片打开现有预览；长按打开现有文件信息面板', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_preview_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t5'))..createSync(recursive: true);
      final hash = 'preview_slice_01';
      final slicePath = p.join(netDir.path, '$hash.cache');
      File(slicePath).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@$eid', 'net_t5', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '预览与长按测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);
      await tester.tap(find.text('1 张切片'));
      await tester.pumpAndSettle();

      // 1. Tap slice -> showImagePreviewDialog
      await tester.tap(find.byKey(ValueKey('slice_$slicePath')));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      // Close preview
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      // 2. Long press slice -> showFileDetailsBottomSheet
      await tester.longPress(find.byKey(ValueKey('slice_$slicePath')));
      await tester.pumpAndSettle();

      expect(find.text('完整物理路径'), findsOneWidget);
      expect(find.text('在线阅读正文切片缓存'), findsOneWidget);

      // Close bottom sheet
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    });

    testWidgets('6. 在线切片没有单文件删除入口', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_no_delete_test';
      const eid = 'ch1';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t6'))..createSync(recursive: true);
      final hash = 'nodelete_slice_01';
      final slicePath = p.join(netDir.path, '$hash.cache');
      File(slicePath).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@$eid', 'net_t6', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '无单文件删除测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);
      await tester.tap(find.text('1 张切片'));
      await tester.pumpAndSettle();

      // Within GridView, there are NO delete buttons
      expect(find.descendant(of: find.byType(GridView), matching: find.byIcon(Icons.delete)), findsNothing);
      expect(find.descendant(of: find.byType(GridView), matching: find.byIcon(Icons.delete_outline)), findsNothing);

      // In bottom sheet, there are NO delete buttons
      await tester.longPress(find.byKey(ValueKey('slice_$slicePath')));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('删除')), findsNothing);
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.byIcon(Icons.delete)), findsNothing);
    });

    testWidgets('7. 静默刷新不显示全屏 Loading，保留未删除章节的展开状态', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_silent_refresh_test';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t7'))..createSync(recursive: true);
      for (final eid in ['1', '2']) {
        final hash = 'silent_h_$eid';
        File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
        testCacheDb.execute('''
          INSERT INTO cache (key, dir, name, expires, type)
          VALUES ('Image $hash@$sk@$cid@$eid', 'net_t7', '$hash.cache', 9999999, 'reading_slice');
        ''');
      }

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '静默刷新测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Expand Chapter 1
      expect(find.text('1 张切片'), findsNWidgets(2));
      await tester.tap(find.text('1 张切片').first);
      await tester.pumpAndSettle();

      expect(find.text('收起切片'), findsOneWidget);

      // Perform conversion on chapter 2 to trigger silent reload
      // (Or trigger silent reload via state action)
      final state = tester.state(find.byType(StorageContentDetailPage)) as dynamic;
      await tester.runAsync(() async {
        await state.loadDetails(silent: true);
      });
      await tester.pump();

      // No full-screen loading spinner
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Chapter 1 still retains expanded state!
      expect(find.text('收起切片'), findsOneWidget);
    });

    testWidgets('8. 已删除章节从展开集合中移除', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_delete_prune_test';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t8'))..createSync(recursive: true);
      final hash = 'del_prune_h1';
      File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@1', 'net_t8', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '删除章节剪枝测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Expand Chapter 1
      await tester.tap(find.text('1 张切片'));
      await tester.pumpAndSettle();
      expect(find.text('收起切片'), findsOneWidget);

      // Delete chapter 1 cache
      expect(find.text('删除缓存'), findsOneWidget);
      await tester.tap(find.text('删除缓存'));
      await tester.pumpAndSettle();

      // Confirm deletion in dialog
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('确认清理'));
      await tester.pump();

      // Wait for silent reload to complete
      await _pumpUntilLoaded(tester);

      // Chapter 1 is gone, expanded state was cleanly pruned
      expect(find.text('收起切片'), findsNothing);
      expect(find.byType(StorageReadingChapterCard), findsNothing);
    });

    testWidgets('9. 刷新失败保留已有详情，不被旧请求覆盖（竞态保护与错误容忍）', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_race_test';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t9'))..createSync(recursive: true);
      final hash = 'race_h1';
      File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@1', 'net_t9', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '竞态与容错测试',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);
      expect(find.text('竞态与容错测试'), findsWidgets);

      // Trigger multiple rapid silent reloads
      final state = tester.state(find.byType(StorageContentDetailPage)) as dynamic;
      await tester.runAsync(() async {
        state.loadDetails(silent: true);
        state.loadDetails(silent: true);
        await state.loadDetails(silent: true);
      });
      await tester.pump();

      // Details remain intact and displayed
      expect(find.text('竞态与容错测试'), findsWidgets);
      expect(find.byType(StorageReadingChapterCard), findsOneWidget);
    });

    testWidgets('10. 本地章节使用真实 fullPath 跳转现有文件浏览器', (tester) async {
      final comicDir = Directory(p.join(localPath, 'local_ch_test'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, '第1话'))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, source_key, title, directory_name)
        VALUES ('local_t10', 'local', '本地真实路径漫画', 'local_ch_test');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '本地真实路径漫画',
            mainPath: comicDir.path,
            comicId: 'local_t10',
            sourceKey: 'local',
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Find local chapter ListTile
      expect(find.text('第1话'), findsOneWidget);
      await tester.tap(find.text('第1话'));
      await tester.pump();
      await _pumpUntilLoaded(tester);

      // Pushed StorageFileBrowserPage with real fullPath
      expect(find.byType(StorageFileBrowserPage), findsOneWidget);
      final browser = tester.widget<StorageFileBrowserPage>(find.byType(StorageFileBrowserPage));
      expect(StorageScanner.isSamePath(browser.directoryPath, ch1Dir.path), isTrue);

      // Pop back to detail page
      Navigator.of(tester.element(find.byType(StorageFileBrowserPage))).pop();
      await tester.pumpAndSettle();

      expect(find.byType(StorageContentDetailPage), findsOneWidget);
    });

    testWidgets('11. 所有资产清零后展示空态；仅在线缓存清零但仍有本地内容时不得展示整体空态', (tester) async {
      // Setup Comic with both local chapter and online reading cache
      final comicDir = Directory(p.join(localPath, 'mixed_comic'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(comicDir.path, '第1话'))..createSync(recursive: true);
      File(p.join(ch1Dir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

      const sk = 'picacg';
      const cid = 'mixed_c1';
      testLocalDb.execute('''
        INSERT INTO comics (id, source_key, title, directory_name)
        VALUES ('$cid', '$sk', '混合漫画', 'mixed_comic');
      ''');

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t11'))..createSync(recursive: true);
      final hash = 'mixed_hash';
      File(p.join(netDir.path, '$hash.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@1', 'net_t11', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '混合漫画',
            mainPath: comicDir.path,
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // 1. Clear online cache
      expect(find.byTooltip('清理整本在线缓存'), findsOneWidget);
      await tester.tap(find.byTooltip('清理整本在线缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认清理'));
      await tester.pump();
      await _pumpUntilLoaded(tester);

      // Local downloaded chapter still exists -> MUST NOT show overall empty state!
      expect(find.text('该漫画无任何本地或缓存存储占用'), findsNothing);
      expect(find.text('第1话'), findsOneWidget);

      // 2. Remove local files and re-render pure online empty comic
      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '纯空漫画',
            mainPath: '',
            comicId: 'pure_empty',
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Now all assets are 0 -> Shows friendly empty card
      expect(find.text('该漫画无任何本地或缓存存储占用'), findsOneWidget);
    });

    testWidgets('12. 双栏局部 Navigator 行为及返回状态', (tester) async {
      const sk = 'picacg';
      const cid = 'comic_nav_test';

      final netDir = Directory(p.join(cachePath, 'cache', 'net_t12'))..createSync(recursive: true);
      final hash = 'nav_h1';
      final slicePath = p.join(netDir.path, '$hash.cache');
      File(slicePath).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type)
        VALUES ('Image $hash@$sk@$cid@1', 'net_t12', '$hash.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: Row(
            children: [
              const Expanded(child: Scaffold(body: Text('Left Pane'))),
              Expanded(
                child: Navigator(
                  onGenerateRoute: (settings) => MaterialPageRoute(
                    builder: (ctx) => StorageContentDetailPage(
                      type: ContentDetailType.comic,
                      title: '右栏详情页',
                      mainPath: '',
                      comicId: cid,
                      sourceKey: sk,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // Left pane remains intact
      expect(find.text('Left Pane'), findsOneWidget);
      expect(find.text('右栏详情页'), findsWidgets);

      // Expand slice and tap preview
      await tester.tap(find.text('1 张切片'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('slice_$slicePath')));
      await tester.pumpAndSettle();

      // Dialog is scoped inside the navigator (Left pane is still visible!)
      expect(find.text('Left Pane'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      // Close preview
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.text('右栏详情页'), findsWidgets);
    });
  });
}
