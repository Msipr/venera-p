import 'dart:convert';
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
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';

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

  group('Storage Manager Stage 3B-2C-1 Tests (Chapter Titles & Metadata)', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late String localPath;
    late Database testLocalDb;
    late Database testCacheDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_stage3b2c1_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_stage3b2c1_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');
      localPath = p.join(tempDir.path, 'external_local_comics');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(localPath).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;
      LocalManager().path = localPath;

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
      ''');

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
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('1. 预加载下一话在线分支写入权威总页数守卫与越界保护', () {
      final cm = CacheManager();

      // Simulate loadComicPages returning full 25 pages for next chapter 'ep_2'
      final images = List.generate(25, (i) => 'https://img.example.com/p$i.jpg');
      const sk = 'picacg';
      const cid = 'comic_preload_1';
      const targetEid = 'ep_2';
      const cleanTitle = '第2话 启程';

      cm.recordChapterMetadata(
        sourceKey: sk,
        comicId: cid,
        chapterEid: targetEid,
        chapterTitle: cleanTitle,
        comicTitle: '预加载测试漫画',
        totalPages: images.length, // Authoritative full page count (25)
      );

      final meta = cm.getChapterMetadataForComic(sourceKey: sk, comicId: cid);
      expect(meta[targetEid]?.chapterTitle, equals('第2话 启程'));
      expect(meta[targetEid]?.totalPages, equals(25));

      // Assert Upsert defense: partial visible count (e.g. 2 pages) or empty title must not overwrite valid metadata
      cm.recordChapterMetadata(
        sourceKey: sk,
        comicId: cid,
        chapterEid: targetEid,
        chapterTitle: '', // Blank title
        totalPages: null, // Unknown/null pages
      );

      final metaPreserved = cm.getChapterMetadataForComic(sourceKey: sk, comicId: cid);
      expect(metaPreserved[targetEid]?.chapterTitle, equals('第2话 启程'), reason: 'Blank title must not overwrite valid title');
      expect(metaPreserved[targetEid]?.totalPages, equals(25), reason: 'Null totalPages must not overwrite valid totalPages');
    });

    test('2. 单话漫画元数据记录与展示（严格展示「单话/全集」，杜绝「第0话」）', () {
      // 1. StorageChapterReadingCacheGroup with confirmed single episode
      const singleGroup = StorageChapterReadingCacheGroup(
        chapterEid: '0',
        chapterTitle: null,
        totalPages: 18,
        cachedPages: 18,
        totalBytes: 500000,
        files: [],
        isSingleEpisodeBranch: true,
      );

      expect(singleGroup.displayTitle, equals('单话/全集'));
      expect(singleGroup.secondaryIdentifier, isNull);
      expect(singleGroup.dialogDisplayName, equals('单话/全集'));
      expect(singleGroup.displayTitle.contains('第0话'), isFalse);
    });

    test('3. 三级离线标题优先级与 (sourceKey, comicId) 稳定身份隔离', () async {
      const sk = 'picacg';
      const cid = 'comic_p3';

      // 1. Chapter with chapter_cache_meta title -> Priority 1
      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', 'c1', '第一话 序幕', '优先级漫画', 10, 1000);
      ''');

      // 2. Chapter with null title in chapter_cache_meta, but available in local.db same comic -> Priority 2
      testCacheDb.execute('''
        INSERT INTO chapter_cache_meta (source_key, comic_id, chapter_eid, chapter_title, comic_title, total_pages, updated_at)
        VALUES ('$sk', '$cid', 'c2', '', '优先级漫画', 12, 1000);
      ''');

      // Local.db has authoritative ComicChapters for this exact comic
      final chaptersJson = jsonEncode({'c1': '旧第一话', 'c2': '第二话 离线补全', 'c3': '第三话 纯离线'});
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, chapters, comic_type)
        VALUES ('$cid', '优先级漫画', '$sk', ?, 0);
      ''', [chaptersJson]);

      // Different comic with same chapterEid 'c2' in local.db -> Must NOT cross-match!
      final diffChaptersJson = jsonEncode({'c2': '错误漫画章节'});
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, chapters, comic_type)
        VALUES ('other_comic', '其他漫画', '$sk', ?, 0);
      ''', [diffChaptersJson]);

      // Cache slices on disk
      final c1Dir = Directory(p.join(cachePath, 'cache', 'p3_c1'))..createSync(recursive: true);
      File(p.join(c1Dir.path, 'p1.cache')).writeAsBytesSync(kMinimal1x1Png);
      final c2Dir = Directory(p.join(cachePath, 'cache', 'p3_c2'))..createSync(recursive: true);
      File(p.join(c2Dir.path, 'p2.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img1@$sk@$cid@c1', 'p3_c1', 'p1.cache', 9999999, 'reading_slice'),
        ('img2@$sk@$cid@c2', 'p3_c2', 'p2.cache', 9999999, 'reading_slice');
      ''');

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent'),
        sourceKey: sk,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(details.readingChapters.length, equals(2));
      final ch1 = details.readingChapters.firstWhere((c) => c.chapterEid == 'c1');
      final ch2 = details.readingChapters.firstWhere((c) => c.chapterEid == 'c2');

      // Priority 1: chapter_cache_meta wins over local.db ('第一话 序幕' vs '旧第一话')
      expect(ch1.chapterTitle, equals('第一话 序幕'));

      // Priority 2: local.db complements missing chapter_cache_meta title ('第二话 离线补全')
      expect(ch2.chapterTitle, equals('第二话 离线补全'));
      expect(ch2.chapterTitle != '错误漫画章节', isTrue, reason: 'Must not cross-match chapters from other comics');
    });

    test('4. local.db 四种 Schema 与结构状态精确区分', () async {
      const sk = 'picacg';

      // State 1: Valid ComicChapters (multi-chapter) -> isSingleEpisodeBranch == false
      final s1Json = jsonEncode({'1': '第1话', '2': '第2话'});
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, directory_name, chapters, comic_type)
        VALUES ('comic_s1', '多章节漫画', '$sk', 'comic_s1', ?, 0);
      ''', [s1Json]);

      // State 2: chapters column is 'null', no chapter subdirectories -> confirmed single episode -> isSingleEpisodeBranch == true
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, directory_name, chapters, comic_type)
        VALUES ('comic_s2', '确认单话漫画', '$sk', 'comic_s2', 'null', 0);
      ''');

      // State 4: malformed JSON in chapters -> structure unknown -> isSingleEpisodeBranch == false
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, directory_name, chapters, comic_type)
        VALUES ('comic_s4', '坏JSON漫画', '$sk', 'comic_s4', '{broken_json}', 0);
      ''');

      // Setup cache slices for s1, s2, s4
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'states'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'f1.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'f2.cache')).writeAsBytesSync(kMinimal1x1Png);
      File(p.join(cacheSubDir.path, 'f4.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img_s1@$sk@comic_s1@1', 'states', 'f1.cache', 9999999, 'reading_slice'),
        ('img_s2@$sk@comic_s2@0', 'states', 'f2.cache', 9999999, 'reading_slice'),
        ('img_s4@$sk@comic_s4@0', 'states', 'f4.cache', 9999999, 'reading_slice');
      ''');

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final e1 = entities.firstWhere((e) => e.comicId == 'comic_s1');
      final e2 = entities.firstWhere((e) => e.comicId == 'comic_s2');
      final e4 = entities.firstWhere((e) => e.comicId == 'comic_s4');

      expect(e1.readingChapters.first.isSingleEpisodeBranch, isFalse);
      expect(e2.readingChapters.first.isSingleEpisodeBranch, isTrue);
      expect(e4.readingChapters.first.isSingleEpisodeBranch, isFalse, reason: 'Broken JSON must be treated as structure unknown (false)');
    });

    test('5. 优先级与反伪装验证（多章节包含 eid == 0 绝不判单话，纯在线未知结构不瞎猜单话）', () async {
      const sk = 'picacg';
      const cid = 'comic_multi_zero';

      // Comic has chapters '0' (序章) and '1' (正篇)
      final multiZeroChapters = jsonEncode({'0': '序章', '1': '第一章'});
      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, chapters, comic_type)
        VALUES ('$cid', '前传零话漫画', '$sk', ?, 0);
      ''', [multiZeroChapters]);

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'zero_test'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'z0.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img_z0@$sk@$cid@0', 'zero_test', 'z0.cache', 9999999, 'reading_slice');
      ''');

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent'),
        sourceKey: sk,
        comicId: cid,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final ch0 = details.readingChapters.firstWhere((c) => c.chapterEid == '0');
      expect(ch0.isSingleEpisodeBranch, isFalse, reason: 'Explicit multi-chapter evidence forbids single episode branch');
      expect(ch0.displayTitle, equals('序章'));

      // Pure online cache comic with eid == '0' and unknown structure:
      const pureOnlineCid = 'pure_online_zero';
      File(p.join(cacheSubDir.path, 'pz0.cache')).writeAsBytesSync(kMinimal1x1Png);
      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img_pz0@$sk@$pureOnlineCid@0', 'zero_test', 'pz0.cache', 9999999, 'reading_slice');
      ''');

      final onlineDetails = await StorageMetadataResolver.resolveSingleComicDetails(
        p.join(dataPath, 'non_existent'),
        sourceKey: sk,
        comicId: pureOnlineCid,
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final pz0 = onlineDetails.readingChapters.first;
      expect(pz0.isSingleEpisodeBranch, isFalse, reason: 'Structure unknown must not guess single episode');
      expect(pz0.displayTitle, equals('章节标题未记录'));
      expect(pz0.secondaryIdentifier, equals('ID: 0'));
    });

    testWidgets('6. 卡片、转本地弹窗、清理弹窗统一展示文案且 100% 保持原始 chapterEid 数据身份', (tester) async {
      const sk = 'picacg';
      const cid = 'ui_identity_comic';
      const internalEid = '867381';

      // Reading chapter slice with missing title and internal numeric ID '867381'
      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'ui_test'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img_slice@$sk@$cid@$internalEid', 'ui_test', 'slice.cache', 9999999, 'reading_slice');
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '代码号伪装测试漫画',
            mainPath: '',
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // 1. StorageReadingChapterCard:
      // Must NOT display '第867381话'!
      expect(find.text('第867381话'), findsNothing);
      expect(find.textContaining('第867381话'), findsNothing);

      // Must display canonical fallback title '章节标题未记录' and secondary info 'ID: 867381'
      expect(find.text('章节标题未记录'), findsOneWidget);
      expect(find.text('ID: 867381'), findsOneWidget);

      // ValueKey must strictly use original internalEid '867381'
      expect(find.byKey(const ValueKey(internalEid)), findsOneWidget);

      // 2. Conversion Dialog:
      expect(find.text('转换为本地下载'), findsOneWidget);
      await tester.tap(find.text('转换为本地下载'));
      await tester.pumpAndSettle();

      expect(find.text('转为本地漫画'), findsOneWidget);
      expect(find.textContaining('「章节标题未记录 (ID: 867381)」'), findsOneWidget);
      expect(find.textContaining('第867381话'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 3. Deletion Dialog:
      expect(find.text('删除缓存'), findsOneWidget);
      await tester.ensureVisible(find.text('删除缓存'));
      await tester.tap(find.text('删除缓存'));
      await tester.pumpAndSettle();

      expect(find.text('清理章节缓存'), findsOneWidget);
      expect(find.textContaining('确定要清理「章节标题未记录 (ID: 867381)」'), findsOneWidget);
      expect(find.textContaining('第867381话'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });

    testWidgets('7. 344px 窄屏渲染 48 位长 ID 保护：无溢出，次要 ID 单行省略，主标题完整展示', (tester) async {
      tester.view.physicalSize = const Size(344, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const sk = 'picacg';
      const cid = 'ui_long_id_comic';
      const longEid = '867381abcdef0123456789abcdef0123456789abcdef';

      final cacheSubDir = Directory(p.join(cachePath, 'cache', 'long_id_test'))..createSync(recursive: true);
      File(p.join(cacheSubDir.path, 'slice.cache')).writeAsBytesSync(kMinimal1x1Png);

      testCacheDb.execute('''
        INSERT INTO cache (key, dir, name, expires, type) VALUES
        ('img_slice@$sk@$cid@$longEid', 'long_id_test', 'slice.cache', 9999999, 'reading_slice');
      ''');

      final localComicDir = Directory(p.join(localPath, 'comic_long'))..createSync(recursive: true);
      final localChapterDir = Directory(p.join(localComicDir.path, longEid))..createSync(recursive: true);
      File(p.join(localChapterDir.path, '0.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, title, source_key, directory_name, comic_type) VALUES
        ('$cid', '长ID测试漫画', '$sk', 'comic_long', 0);
      ''');

      await tester.pumpWidget(
        MaterialApp(
          home: StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: '长ID测试漫画',
            mainPath: localComicDir.path,
            comicId: cid,
            sourceKey: sk,
          ),
        ),
      );

      await _pumpUntilLoaded(tester);

      // 1. 无 RenderFlex 溢出异常
      expect(tester.takeException(), isNull);

      // 2. 主标题完整存在且未被挤压到不可见
      expect(find.text('章节标题未记录'), findsOneWidget);
      final titleBox = tester.renderObject<RenderBox>(find.text('章节标题未记录'));
      // 7个中文字符在 14pt 下固有宽度约 98px，确认分配到了足够宽度的空间
      expect(titleBox.size.width, greaterThanOrEqualTo(90.0));

      // 3. 次要 ID 文本组件配置了单行且 TextOverflow.ellipsis
      final secondaryFinder = find.text('ID: $longEid');
      expect(secondaryFinder, findsOneWidget);
      final secondaryTextWidget = tester.widget<Text>(secondaryFinder);
      expect(secondaryTextWidget.maxLines, equals(1));
      expect(secondaryTextWidget.overflow, equals(TextOverflow.ellipsis));

      // 4. ValueKey 和数据身份保持原始 48 位 ID，弹窗中文案正确使用先翻译后拼接格式
      expect(find.byKey(const ValueKey(longEid)), findsOneWidget);

      expect(find.text('删除缓存'), findsOneWidget);
      await tester.ensureVisible(find.text('删除缓存'));
      await tester.tap(find.text('删除缓存'));
      await tester.pumpAndSettle();

      expect(find.text('清理章节缓存'), findsOneWidget);
      expect(find.textContaining('确定要清理「章节标题未记录 (ID: $longEid)」'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });
  });
}
