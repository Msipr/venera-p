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
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/settings/storage/storage_overview_page.dart';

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

class _StrictZeroNetworkHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw AssertionError('Strict Zero-Network Invariant Violated: createHttpClient called!');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Manager Stage 3B-2B-4 UI & Acceptance Tests (11 Scenarios)', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database testLocalDb;
    late Database testCacheDb;
    late Database testHistoryDb;

    setUpAll(() async {
      HttpOverrides.global = _StrictZeroNetworkHttpOverrides();

      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2b4_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2b4_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      localPath = p.join(tempDir.path, 'external_local_comics');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      LocalManager().path = localPath;

      // 1. Setup local.db with created_at
      testLocalDb = sqlite3.open(p.join(dataPath, 'local.db'));
      testLocalDb.execute('''
        CREATE TABLE IF NOT EXISTS comics (
          id TEXT PRIMARY KEY NOT NULL,
          source_key TEXT NOT NULL,
          title TEXT,
          directory_name TEXT NOT NULL,
          created_at INTEGER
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

      // 2. Setup cache.db with updated_at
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

      // 3. Setup history.db with time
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

      StorageDeletionService.customDataPath = dataPath;
      StorageDeletionService.customCachePath = cachePath;
      StorageDeletionService.customDb = testLocalDb;

      StorageManager().invalidateUnifiedComicEntities();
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
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    // =========================================================================
    // 场景 1: 时间字段解析与多源不覆盖规则
    // =========================================================================
    test('1. 时间字段解析与多源不覆盖规则（正确读取三源时间戳且有效值不被 null 或 <=0 覆盖）', () async {
      final comicDir = Directory(p.join(localPath, 'dir_t1', 'ch1'))..createSync(recursive: true);
      File(p.join(comicDir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name, created_at) VALUES (?, ?, ?, ?, ?);',
        ['c1', 'picacg', '测试漫画1', 'dir_t1', 1700000100000],
      );

      final sliceDir = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      File(p.join(sliceDir.path, 'slice1')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(sliceDir.path, 'slice2')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/c1/ch1/01.jpg@picacg@c1@ch1', '0', 'slice1', 9999999999, 'reading_slice'],
      );
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/c1/ch2/01.jpg@picacg@c1@ch2', '0', 'slice2', 9999999999, 'reading_slice'],
      );

      // Chapter 1 has updated_at 1700000200000, Chapter 2 has 1700000500000 -> MAX is 1700000500000
      testCacheDb.execute(
        'INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
        ['picacg', 'c1', 'ch1', '第一话', '测试漫画1', 1, 1700000200000],
      );
      testCacheDb.execute(
        'INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
        ['picacg', 'c1', 'ch2', '第二话', '测试漫画1', 1, 1700000500000],
      );

      // History has time 1700000900000
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['c1', 'picacg'.hashCode, '测试漫画1', 'https://img.pica/c1/cover.jpg', 1700000900000],
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, equals(1));
      final e = entities.first;
      expect(e.comicId, equals('c1'));
      expect(e.localCreatedAt, equals(1700000100000));
      expect(e.lastChapterCacheUpdateTime, equals(1700000500000));
      expect(e.lastReadTime, equals(1700000900000));

      // Test non-overwriting rule with 0 or null time
      testHistoryDb.execute('DELETE FROM history;');
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['c1', 'picacg'.hashCode, '测试漫画1', 'https://img.pica/c1/cover.jpg', 0],
      );

      final entitiesWithZeroHistory = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );
      expect(entitiesWithZeroHistory.first.lastReadTime, isNull);
    });

    // =========================================================================
    // 场景 2: 老旧数据库模式兼容性
    // =========================================================================
    test('2. 老旧数据库模式兼容性（缺少 created_at, updated_at, time 列时不报 SQL 异常并降级为 null）', () async {
      // Recreate tables without new time columns
      testLocalDb.execute('DROP TABLE comics;');
      testLocalDb.execute('''
        CREATE TABLE comics (
          id TEXT PRIMARY KEY NOT NULL,
          source_key TEXT NOT NULL,
          title TEXT,
          directory_name TEXT NOT NULL
        );
      ''');
      testCacheDb.execute('DROP TABLE chapter_cache_meta;');
      testCacheDb.execute('''
        CREATE TABLE chapter_cache_meta (
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          chapter_eid TEXT NOT NULL,
          chapter_title TEXT,
          comic_title TEXT,
          total_pages INTEGER,
          PRIMARY KEY (source_key, comic_id, chapter_eid)
        );
      ''');
      testHistoryDb.execute('DROP TABLE history;');
      testHistoryDb.execute('''
        CREATE TABLE history (
          id TEXT PRIMARY KEY NOT NULL,
          type INTEGER NOT NULL,
          title TEXT,
          cover TEXT
        );
      ''');

      final comicDir = Directory(p.join(localPath, 'dir_legacy', 'ch1'))..createSync(recursive: true);
      File(p.join(comicDir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['c_legacy', 'picacg', '老旧版本漫画', 'dir_legacy'],
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, equals(1));
      final e = entities.first;
      expect(e.comicId, equals('c_legacy'));
      expect(e.localCreatedAt, isNull);
      expect(e.lastChapterCacheUpdateTime, isNull);
      expect(e.lastReadTime, isNull);
    });

    // =========================================================================
    // 场景 3: history.db 零实体幻象
    // =========================================================================
    test('3. history.db 零实体幻象（仅有历史记录但无本地文件与缓存的漫画绝不生成幻象实体）', () async {
      // Insert only into history.db
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['phantom_comic', 'picacg'.hashCode, '纯历史幻象漫画', 'https://img.pica/phantom.jpg', 1700000999000],
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      // Verify no phantom entity is produced
      expect(entities.any((e) => e.comicId == 'phantom_comic'), isFalse);
      expect(entities.isEmpty, isTrue);
    });

    // =========================================================================
    // 场景 4: 7 种排序模式行为与置底/打破平局确定性
    // =========================================================================
    test('4. 7 种排序模式行为与置底/打破平局确定性（空值一律置底，三级平局严格按 bytes DESC -> sk ASC -> cid ASC）', () {
      final eValid1 = const StorageComicEntity(
        sourceKey: 'b_source',
        comicId: 'c1',
        title: 'C1',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 100,
        lastReadTime: 2000,
        localCreatedAt: 2000,
        lastChapterCacheUpdateTime: 2000,
      );
      final eValid2 = const StorageComicEntity(
        sourceKey: 'a_source',
        comicId: 'c2',
        title: 'C2',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 200,
        lastReadTime: 1000,
        localCreatedAt: 1000,
        lastChapterCacheUpdateTime: 1000,
      );
      final eNullTime = const StorageComicEntity(
        sourceKey: 'a_source',
        comicId: 'c3',
        title: 'C3',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 50,
        lastReadTime: null,
        localCreatedAt: null,
        lastChapterCacheUpdateTime: null,
      );
      final eZeroTime = const StorageComicEntity(
        sourceKey: 'a_source',
        comicId: 'c4',
        title: 'C4',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 50,
        lastReadTime: 0,
        localCreatedAt: 0,
        lastChapterCacheUpdateTime: 0,
      );

      // 1. bytesDesc
      final listBytesDesc = [eValid1, eValid2, eNullTime]..sort((a, b) => compareComics(a, b, ComicSortType.bytesDesc));
      expect(listBytesDesc.map((e) => e.comicId).toList(), equals(['c2', 'c1', 'c3']));

      // 2. bytesAsc
      final listBytesAsc = [eValid1, eValid2, eNullTime]..sort((a, b) => compareComics(a, b, ComicSortType.bytesAsc));
      expect(listBytesAsc.map((e) => e.comicId).toList(), equals(['c3', 'c1', 'c2']));

      // 3. lastReadDesc (eValid1: 2000 > eValid2: 1000, eNullTime and eZeroTime must be placed at bottom)
      final listReadDesc = [eNullTime, eZeroTime, eValid2, eValid1]..sort((a, b) => compareComics(a, b, ComicSortType.lastReadDesc));
      expect(listReadDesc.first.comicId, equals('c1'));
      expect(listReadDesc[1].comicId, equals('c2'));
      // Bottom items have null/zero time
      expect(listReadDesc.sublist(2).map((e) => e.comicId).toSet(), equals({'c3', 'c4'}));

      // 4. lastReadAsc (eValid2: 1000 < eValid1: 2000, invalid times STILL placed at bottom)
      final listReadAsc = [eNullTime, eZeroTime, eValid1, eValid2]..sort((a, b) => compareComics(a, b, ComicSortType.lastReadAsc));
      expect(listReadAsc.first.comicId, equals('c2'));
      expect(listReadAsc[1].comicId, equals('c1'));
      expect(listReadAsc.sublist(2).map((e) => e.comicId).toSet(), equals({'c3', 'c4'}));

      // 5. localCreatedDesc & localCreatedAsc
      final listCreatedDesc = [eNullTime, eValid2, eValid1]..sort((a, b) => compareComics(a, b, ComicSortType.localCreatedDesc));
      expect(listCreatedDesc.first.comicId, equals('c1'));
      expect(listCreatedDesc.last.comicId, equals('c3'));

      final listCreatedAsc = [eNullTime, eValid1, eValid2]..sort((a, b) => compareComics(a, b, ComicSortType.localCreatedAsc));
      expect(listCreatedAsc.first.comicId, equals('c2'));
      expect(listCreatedAsc.last.comicId, equals('c3'));

      // 6. cacheUpdatedDesc
      final listCacheDesc = [eNullTime, eValid2, eValid1]..sort((a, b) => compareComics(a, b, ComicSortType.cacheUpdatedDesc));
      expect(listCacheDesc.first.comicId, equals('c1'));
      expect(listCacheDesc.last.comicId, equals('c3'));

      // 7. Tie-breaking: identical timestamps, higher bytes wins
      final tie1 = const StorageComicEntity(
        sourceKey: 'b_source',
        comicId: 'c1',
        title: 'T1',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 500,
        lastReadTime: 3000,
      );
      final tie2 = const StorageComicEntity(
        sourceKey: 'b_source',
        comicId: 'c2',
        title: 'T2',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 100,
        lastReadTime: 3000,
      );
      expect(compareComics(tie1, tie2, ComicSortType.lastReadDesc), lessThan(0));

      // Same timestamp, same bytes -> sourceKey ASC wins
      final tie3 = const StorageComicEntity(
        sourceKey: 'a_source',
        comicId: 'c2',
        title: 'T3',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 100,
        lastReadTime: 3000,
      );
      expect(compareComics(tie3, tie2, ComicSortType.lastReadDesc), lessThan(0));

      // Same timestamp, same bytes, same sourceKey -> comicId ASC wins
      final tie4 = const StorageComicEntity(
        sourceKey: 'b_source',
        comicId: 'c1',
        title: 'T4',
        kind: StorageComicEntityKind.substantialContent,
        downloadedBytes: 100,
        lastReadTime: 3000,
      );
      expect(compareComics(tie4, tie2, ComicSortType.lastReadDesc), lessThan(0));
    });

    // =========================================================================
    // 场景 5: 五步流水线正确性与 Top N 折叠 (55本漫画默认前50本优先)
    // =========================================================================
    testWidgets('5. 五步流水线正确性与 Top N 折叠（55本漫画在默认前50本规则下展示前50本并收纳5本进折叠组）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Create 55 comics in local.db & filesystem
      for (int i = 1; i <= 55; i++) {
        final pad = i.toString().padLeft(3, '0');
        final cDir = Directory(p.join(localPath, 'dir_$pad', 'ch1'))..createSync(recursive: true);
        File(p.join(cDir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);

        testLocalDb.execute(
          'INSERT INTO comics (id, source_key, title, directory_name, created_at) VALUES (?, ?, ?, ?, ?);',
          ['cid_$pad', 'picacg', '漫画_$pad', 'dir_$pad', 1700000000000 + i * 1000],
        );
      }

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Top summary bar shows 55 comics
      expect(find.text('全部 (55)'), findsOneWidget);

      // Fold rule button displays '折叠: 前 50 本优先'
      expect(find.text('折叠: 前 50 本优先'), findsOneWidget);

      // Drag down to reveal folded group header
      for (int d = 0; d < 6; d++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
        await tester.pumpAndSettle();
      }

      final foldedHeader = find.textContaining('其余漫画 · 已折叠 · 5 本');
      expect(foldedHeader, findsOneWidget);

      // Tap to expand folded group
      await tester.tap(foldedHeader);
      await tester.pumpAndSettle();

      // Now header changes to expanded state (folder_open & expand_less)
      expect(find.byIcon(Icons.expand_less), findsOneWidget);
      expect(find.byIcon(Icons.folder_open_outlined), findsOneWidget);
    });

    // =========================================================================
    // 场景 6: 容量阈值折叠模式与不折叠零退化
    // =========================================================================
    testWidgets('6. 容量阈值折叠模式与不折叠零退化（切换到不折叠、按较小容量折叠、按较大容量折叠）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Create 3 comics: 1 MB, 60 MB, 120 MB
      final c1Dir = Directory(p.join(localPath, 'dir_small', 'ch1'))..createSync(recursive: true);
      File(p.join(c1Dir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);
      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['c_small', 'picacg', '小体量漫画', 'dir_small'],
      );

      final c2Dir = Directory(p.join(localPath, 'dir_mid', 'ch1'))..createSync(recursive: true);
      final c2File = File(p.join(c2Dir.path, '001.jpg'));
      final raf2 = c2File.openSync(mode: FileMode.write);
      raf2.truncateSync(60 * 1024 * 1024);
      raf2.closeSync();
      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['c_mid', 'picacg', '中等体量漫画', 'dir_mid'],
      );

      final c3Dir = Directory(p.join(localPath, 'dir_large', 'ch1'))..createSync(recursive: true);
      final c3File = File(p.join(c3Dir.path, '001.jpg'));
      final raf3 = c3File.openSync(mode: FileMode.write);
      raf3.truncateSync(120 * 1024 * 1024);
      raf3.closeSync();
      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['c_large', 'picacg', '大体量漫画', 'dir_large'],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Open fold dialog
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();

      // Select '不折叠'
      await tester.tap(find.text('不折叠'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用规则'));
      await tester.pumpAndSettle();

      expect(find.text('折叠: 不自动折叠'), findsOneWidget);
      expect(find.textContaining('已折叠'), findsNothing);

      // Open fold dialog again, select '折叠较小'
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.text('折叠较小'));
      await tester.pumpAndSettle();
      // Select 50 MB chip
      await tester.tap(find.widgetWithText(ChoiceChip, '50 MB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用规则'));
      await tester.pumpAndSettle();

      expect(find.text('折叠: 低于 50.00 MB'), findsOneWidget);
      // c_small (< 50 MB) is folded
      expect(find.textContaining('已折叠 · 1 本'), findsOneWidget);

      // Open fold dialog again, select '折叠较大'
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.text('折叠较大'));
      await tester.pumpAndSettle();
      // Select 100 MB chip
      await tester.tap(find.widgetWithText(ChoiceChip, '100 MB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用规则'));
      await tester.pumpAndSettle();

      expect(find.text('折叠: 高于 100.00 MB'), findsOneWidget);
      // c_large (> 100 MB) is folded
      expect(find.textContaining('已折叠 · 1 本'), findsOneWidget);
    });

    // =========================================================================
    // 场景 7: 纯封面分组独立性与联动
    // =========================================================================
    testWidgets('7. 纯封面分组独立性与联动（all 下折叠置底，coverPreview 下直接展开，downloaded 下彻底隐藏）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // 1 substantial comic (downloaded)
      final cSubDir = Directory(p.join(localPath, 'dir_sub', 'ch1'))..createSync(recursive: true);
      File(p.join(cSubDir.path, '001.jpg')).writeAsBytesSync(kMinimal1x1Png);
      testLocalDb.execute(
        'INSERT INTO comics (id, source_key, title, directory_name) VALUES (?, ?, ?, ?);',
        ['sub_id', 'picacg', '实体漫画', 'dir_sub'],
      );

      // 1 pure cover comic
      final sliceDir = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      File(p.join(sliceDir.path, 'cover_f1')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/pure1/cover.jpg@picacg@pure1', '0', 'cover_f1', 9999999999, 'cover'],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['pure1', 'picacg'.hashCode, '纯封面漫画一', 'https://img.pica/pure1/cover.jpg', 1000],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Under '全部' (default):
      expect(find.textContaining('仅有封面与基础信息 · 已折叠 · 1 本'), findsOneWidget);
      expect(find.text('仅有封面与基础信息 (可直接清理)'), findsNothing); // Collapsed by default

      // Switch to '封面预览' filter
      await tester.tap(find.widgetWithText(ChoiceChip, '封面预览 (1)'));
      await tester.pumpAndSettle();

      // Under '封面预览': automatically expanded and batch cleanup header visible
      expect(find.text('仅有封面与基础信息 (可直接清理)'), findsOneWidget);
      expect(find.text('纯封面漫画一'), findsOneWidget);

      // Switch to '本地下载' filter
      await tester.tap(find.widgetWithText(ChoiceChip, '本地下载 (1)'));
      await tester.pumpAndSettle();

      // Pure cover group is completely hidden
      expect(find.textContaining('仅有封面与基础信息'), findsNothing);
      expect(find.text('实体漫画'), findsOneWidget);
    });

    // =========================================================================
    // 场景 8: 共享 Key 保护与独占 Key 批量清理
    // =========================================================================
    testWidgets('8. 共享 Key 保护与独占 Key 批量清理（共享 Key 严格受保护，独占 Key 逐本清理隔离租约失败）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Substantial comic D: has reading cache and references shared key 'key_d_shared'
      final sliceDir = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      File(p.join(sliceDir.path, 'f_d')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(sliceDir.path, 'f_key_a')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(sliceDir.path, 'f_key_bc')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(sliceDir.path, 'f_key_d_shared')).writeAsBytesSync(kMinimal1x1Png);

      // D (substantial)
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/d/ch1/01.jpg@picacg@comic_d@ch1', '0', 'f_d', 9999999999, 'reading_slice'],
      );
      testCacheDb.execute(
        'INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);',
        ['picacg', 'comic_d', 'ch1', '第一话', '实质内容漫画D', 1, 1000],
      );
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/d/cover.jpg@picacg@comic_d', '0', 'f_key_d_shared', 9999999999, 'cover'],
      );

      // Pure cover A: exclusive key 'key_a'
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/a/cover.jpg@picacg@comic_a', '0', 'f_key_a', 9999999999, 'cover'],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['comic_a', 'picacg'.hashCode, '纯封面A', 'https://img.pica/a/cover.jpg', 1000],
      );

      // Pure cover B: has shared key 'key_bc' and also references 'key_d_shared'
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/b/cover.jpg@picacg@comic_b', '0', 'f_key_bc', 9999999999, 'cover'],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['comic_b', 'picacg'.hashCode, '纯封面B', 'https://img.pica/b/cover.jpg', 1000],
      );

      // Pure cover C: shares 'key_bc' with B
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/c/cover.jpg@picacg@comic_c', '0', 'f_key_bc', 9999999999, 'cover'],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['comic_c', 'picacg'.hashCode, '纯封面C', 'https://img.pica/c/cover.jpg', 1000],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to coverPreview
      await tester.tap(find.widgetWithText(ChoiceChip, '封面预览 (4)'));
      await tester.pumpAndSettle();

      // Tap single comic A clean button
      final cleanButtons = find.widgetWithText(FilledButton, '清理封面缓存');
      expect(cleanButtons, findsWidgets);

      // Clean A only
      await tester.tap(cleanButtons.first);
      await tester.pumpAndSettle();

      // Confirmation dialog opens
      expect(find.text('清理封面预览缓存'), findsOneWidget);
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();

      // Check DB: key_a was deleted!
      final remainingKeysA = testCacheDb.select("SELECT * FROM cache WHERE key LIKE '%comic_a%';");
      expect(remainingKeysA.isEmpty, isTrue);

      // key_bc and key_d_shared still exist
      final remainingKeysBC = testCacheDb.select("SELECT * FROM cache WHERE name = 'f_key_bc';");
      expect(remainingKeysBC.isNotEmpty, isTrue);

      // Dismiss prior SnackBar
      ScaffoldMessenger.of(tester.element(find.byType(StorageOverviewPage))).clearSnackBars();
      await tester.pumpAndSettle();

      // Test lease conflict isolation:
      // Acquire conversion lease on comic_b
      final leaseAcquired = StorageResourceLeaseManager.tryAcquireConversionLease('picacg', 'comic_b');
      expect(leaseAcquired, isTrue);

      // Tap clean on comic_b specifically
      final comicBCard = find.ancestor(
        of: find.text('纯封面B'),
        matching: find.byType(Card),
      );
      final comicBCleanBtn = find.descendant(
        of: comicBCard,
        matching: find.widgetWithText(FilledButton, '清理封面缓存'),
      );
      await tester.tap(comicBCleanBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();

      // SnackBar shows lease warning
      expect(find.textContaining('无法获取删除租约'), findsOneWidget);

      StorageResourceLeaseManager.releaseConversionLease('picacg', 'comic_b');
    });

    // =========================================================================
    // 场景 9: 双栏窄宽布局与 Navigator 安全
    // =========================================================================
    testWidgets('9. 双栏窄宽布局与 Navigator 安全（344px 宽度下渲染无 RenderFlex overflow，弹窗使用本地 Navigator）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(344, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Confirm no overflow errors happened
      expect(tester.takeException(), isNull);

      // Open sort dialog
      await tester.tap(find.byIcon(Icons.sort));
      await tester.pumpAndSettle();

      expect(find.text('漫画列表排序'), findsOneWidget);

      // Select '最近阅读'
      await tester.tap(find.text('最近阅读'));
      await tester.pumpAndSettle();

      // Dialog dismissed, sort label updated
      expect(find.text('排序: 最近阅读'), findsOneWidget);

      // Open fold dialog
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();

      expect(find.text('漫画占用折叠规则'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    // =========================================================================
    // 场景 10: 纯封面批量清理部分失败反馈与选中状态维护
    // =========================================================================
    testWidgets('10. 纯封面批量清理部分失败反馈与选中状态维护（真实异常失败如实上报，成功项取消选中，失败项保留选中）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Create physical files for Comic S (success) and Comic F (failure)
      final cacheDirS = Directory(p.join(cachePath, 'cache', '0'))..createSync(recursive: true);
      final cacheDirF = Directory(p.join(cachePath, 'cache', '1'))..createSync(recursive: true);
      final fileS = File(p.join(cacheDirS.path, 'f_comic_s'))..writeAsBytesSync(kMinimal1x1Png);
      final fileF = File(p.join(cacheDirF.path, 'f_comic_f'))..writeAsBytesSync(kMinimal1x1Png);

      addTearDown(() {
        try {
          Process.runSync('chmod', ['755', cacheDirF.path]);
        } catch (_) {}
      });

      // Cache records
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/s/cover.jpg@picacg@comic_s', '0', 'f_comic_s', 9999999999, 'cover'],
      );
      testCacheDb.execute(
        'INSERT INTO cache (key, dir, name, expires, type) VALUES (?, ?, ?, ?, ?);',
        ['https://img.pica/f/cover.jpg@picacg@comic_f', '1', 'f_comic_f', 9999999999, 'cover'],
      );

      // History records for both comics
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['comic_s', 'picacg'.hashCode, '纯封面S', 'https://img.pica/s/cover.jpg', 1000],
      );
      testHistoryDb.execute(
        'INSERT INTO history (id, type, title, cover, time) VALUES (?, ?, ?, ?, ?);',
        ['comic_f', 'picacg'.hashCode, '纯封面F', 'https://img.pica/f/cover.jpg', 1000],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to coverPreview filter
      await tester.tap(find.widgetWithText(ChoiceChip, '封面预览 (2)'));
      await tester.pumpAndSettle();

      expect(find.text('纯封面S'), findsOneWidget);
      expect(find.text('纯封面F'), findsOneWidget);

      // Select both comics via header select all checkbox
      final selectAllCheckbox = find.byType(Checkbox).first;
      await tester.tap(selectAllCheckbox);
      await tester.pumpAndSettle();

      expect(find.textContaining('已选 2 本'), findsOneWidget);

      // Make cacheDirF read-only to cause real FileSystemException on file deletion of comic F
      Process.runSync('chmod', ['555', cacheDirF.path]);

      // Tap batch clean button
      final cleanBtn = find.widgetWithText(FilledButton, '清理选中 (2 本)');
      expect(cleanBtn, findsOneWidget);
      await tester.tap(cleanBtn);
      await tester.pumpAndSettle();

      // Confirm dialog
      expect(find.text('清理封面预览缓存'), findsOneWidget);
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();

      // 1. Assert honest SnackBar feedback: includes both reclamation AND failure info
      expect(find.textContaining('已清理纯封面缓存'), findsOneWidget);
      expect(find.textContaining('1 项发生异常失败'), findsOneWidget);

      // 2. Assert file S is deleted physically
      expect(fileS.existsSync(), isFalse);
      // File F was not deleted because directory was read-only
      expect(fileF.existsSync(), isTrue);

      // 3. Selection state maintenance:
      // Comic S succeeded -> removed from selection
      // Comic F failed -> retained in selection!
      expect(find.textContaining('已选 1 本'), findsOneWidget);

      // Clear SnackBar
      ScaffoldMessenger.of(tester.element(find.byType(StorageOverviewPage))).clearSnackBars();
      await tester.pumpAndSettle();

      // Now tap clean on Comic F alone (now totalDeletedFiles == 0)
      final cleanFBtn = find.widgetWithText(FilledButton, '清理选中 (1 本)');
      expect(cleanFBtn, findsOneWidget);
      await tester.tap(cleanFBtn);
      await tester.pumpAndSettle();

      expect(find.text('清理封面预览缓存'), findsOneWidget);
      await tester.tap(find.text('确认清理'));
      await tester.pumpAndSettle();

      // Assert SnackBar for total failure: honestly reports exception count and reason without misattribution
      expect(find.textContaining('清理失败: 1 项发生异常 (物理文件删除异常'), findsOneWidget);

      // Comic F still retained in selection
      expect(find.textContaining('已选 1 本'), findsOneWidget);
    });

    // =========================================================================
    // 场景 11: Hero 卡片全宽与边界对齐、分类栏 Wrap 自适应多行
    // =========================================================================
    testWidgets('11. Hero 卡片全宽与边界对齐、分类栏 Wrap 自适应多行（宽屏单行、344px/260px 换行无溢出与筛选联动、视口动态切换）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // 1. 宽屏状态 (1280px)
      await tester.pumpWidget(
        const MaterialApp(
          home: StorageOverviewPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      // Find Hero Card and Storage Breakdown Card
      final heroCardFinder = find.ancestor(
        of: find.text('应用总物理存储'),
        matching: find.byType(Card),
      ).first;
      final breakdownCardFinder = find.ancestor(
        of: find.text('存储占用占比 (Storage Breakdown)'),
        matching: find.byType(Card),
      ).first;

      // Assert Hero Card and Breakdown Card have identical width and boundaries
      final heroRect = tester.getRect(heroCardFinder);
      final breakdownRect = tester.getRect(breakdownCardFinder);
      expect(heroRect.left, equals(breakdownRect.left));
      expect(heroRect.right, equals(breakdownRect.right));
      expect(heroRect.width, equals(breakdownRect.width));
      expect(heroRect.width, equals(1280.0 - 32.0)); // 16 margin on each side

      // Assert normal width title left-aligned, status badge right-aligned
      final titleRect = tester.getRect(find.text('应用总物理存储'));
      final statusChipFinder = find.byType(Chip).first;
      final statusRect = tester.getRect(statusChipFinder);
      expect(titleRect.left, lessThan(statusRect.left));
      expect(statusRect.right, greaterThan(heroRect.right - 40));

      // Verify all 6 category chips are present
      expect(find.widgetWithText(ChoiceChip, '全部 (0)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '本地下载 (0)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '在线缓存 (0)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '封面预览 (0)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '背景与收藏 (0)'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '多种资产 (0)'), findsOneWidget);

      // In wide screen (1280px), Wrap displays all 6 chips on a single horizontal row
      final chipAllRect = tester.getRect(find.widgetWithText(ChoiceChip, '全部 (0)'));
      final chipMultiRect = tester.getRect(find.widgetWithText(ChoiceChip, '多种资产 (0)'));
      expect(chipAllRect.top, equals(chipMultiRect.top));

      // 2. 双栏常规窄宽状态 (344px)
      tester.view.physicalSize = const Size(344, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Hero Card does not collapse, stays full width matching Breakdown Card
      final heroRect344 = tester.getRect(heroCardFinder);
      final breakdownRect344 = tester.getRect(breakdownCardFinder);
      expect(heroRect344.left, equals(breakdownRect344.left));
      expect(heroRect344.right, equals(breakdownRect344.right));
      expect(heroRect344.width, equals(breakdownRect344.width));
      expect(heroRect344.width, equals(344.0 - 32.0));

      // Title & status badge still fit on one line at 344px (left & right spaceBetween)
      final titleRect344 = tester.getRect(find.text('应用总物理存储'));
      final statusRect344 = tester.getRect(statusChipFinder);
      expect((titleRect344.center.dy - statusRect344.center.dy).abs(), lessThanOrEqualTo(1.0));
      expect(titleRect344.left, lessThan(statusRect344.left));
      expect(statusRect344.right, greaterThan(heroRect344.right - 40));

      // In 344px, Wrap automatically wraps into multiple lines
      final chipAllRect344 = tester.getRect(find.widgetWithText(ChoiceChip, '全部 (0)'));
      final chipMultiRect344 = tester.getRect(find.widgetWithText(ChoiceChip, '多种资产 (0)'));
      expect(chipMultiRect344.top, greaterThan(chipAllRect344.top));

      // 3. 极端窄宽状态 (260px)
      tester.view.physicalSize = const Size(260, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Hero Card still matches breakdown card width at 260px without overflow
      final heroRect260 = tester.getRect(heroCardFinder);
      final breakdownRect260 = tester.getRect(breakdownCardFinder);
      expect(heroRect260.left, equals(breakdownRect260.left));
      expect(heroRect260.right, equals(breakdownRect260.right));
      expect(heroRect260.width, equals(breakdownRect260.width));
      expect(heroRect260.width, equals(260.0 - 32.0));

      // At 260px, all chips wrap cleanly and can be tapped directly without horizontal scroll
      final multiAssetChip = find.widgetWithText(ChoiceChip, '多种资产 (0)');
      expect(multiAssetChip, findsOneWidget);
      await tester.ensureVisible(multiAssetChip);
      await tester.pumpAndSettle();

      final multiCenter = tester.getCenter(multiAssetChip);
      expect(multiCenter.dx, greaterThan(0.0));
      expect(multiCenter.dx, lessThan(260.0));

      await tester.tap(multiAssetChip);
      await tester.pumpAndSettle();

      final selectedChip = tester.widget<ChoiceChip>(multiAssetChip);
      expect(selectedChip.selected, isTrue);

      // 4. 动态视口变化 (260px -> 600px -> 300px -> 1280px)
      tester.view.physicalSize = const Size(600, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(300, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
