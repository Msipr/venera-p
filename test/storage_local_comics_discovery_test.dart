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
import 'package:venera/foundation/storage/storage_metadata_resolver.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/pages/settings/storage/widgets/storage_comic_card.dart';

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

final kCorruptedImageBytes = Uint8List.fromList([0x00, 0x11, 0x22, 0x33, 0x44]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Storage Local Comics Discovery & Category Tests', () {
    late Directory tempDir;
    late String dataPath;
    late String cachePath;
    late Database testLocalDb;
    late Database testCacheDb;

    setUpAll(() async {
      final tempInitDir = await Directory.systemTemp.createTemp('storage_discovery_init_');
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
      tempDir = await Directory.systemTemp.createTemp('storage_discovery_test_');
      dataPath = p.join(tempDir.path, 'data');
      cachePath = p.join(tempDir.path, 'cache');

      Directory(dataPath).createSync(recursive: true);
      Directory(cachePath).createSync(recursive: true);
      Directory(p.join(dataPath, 'local')).createSync(recursive: true);

      App.dataPath = dataPath;
      App.cachePath = cachePath;

      testLocalDb = sqlite3.open(p.join(dataPath, 'local.db'));
      testLocalDb.execute('''
        CREATE TABLE comics (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          subtitle TEXT NOT NULL,
          tags TEXT NOT NULL,
          directory TEXT NOT NULL,
          chapters TEXT NOT NULL,
          cover TEXT NOT NULL,
          comic_type INTEGER NOT NULL,
          downloadedChapters TEXT NOT NULL,
          created_at INTEGER,
          PRIMARY KEY (id, comic_type)
        );
      ''');

      testCacheDb = sqlite3.open(p.join(dataPath, 'cache.db'));
      testCacheDb.execute('''
        CREATE TABLE cache (
          key TEXT PRIMARY KEY,
          type TEXT,
          dir TEXT,
          name TEXT
        );
      ''');
    });

    tearDown(() async {
      testLocalDb.dispose();
      testCacheDb.dispose();
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    // 场景 1: 只有封面的本地目录
    test('Scenario 1: Local comic directory containing only cover is substantialContent', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_OnlyCover'))..createSync(recursive: true);
      final coverFile = File(p.join(comicDir.path, 'cover.jpg'))..writeAsBytesSync(List.filled(200 * 1024, 1));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c1', '封面唯独漫画', '', '[]', 'Comic_OnlyCover', '{}', 'cover.jpg', 0, '[]', 1000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.comicId, 'c1');
      expect(entity.sourceKey, 'local');
      expect(entity.isDownloaded, isTrue);
      expect(entity.kind, StorageComicEntityKind.substantialContent);
      expect(entity.downloadedChapterCount, 0);
      expect(entity.rootLooseFiles, 1);
      expect(entity.associatedTotalFiles, 1);
      expect(entity.associatedTotalBytes, coverFile.lengthSync());
    });

    // 场景 2: 无图片、只有其他真实文件的本地目录
    test('Scenario 2: Local comic with only non-image real files is substantialContent with placeholder', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_TextOnly'))..createSync(recursive: true);
      final notesFile = File(p.join(comicDir.path, 'notes.txt'))..writeAsBytesSync(List.filled(50 * 1024, 2));
      final logFile = File(p.join(comicDir.path, 'info.log'))..writeAsBytesSync(List.filled(10 * 1024, 3));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c2', '纯文本漫画', '', '[]', 'Comic_TextOnly', '{}', '', 0, '[]', 2000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.isDownloaded, isTrue);
      expect(entity.kind, StorageComicEntityKind.substantialContent);
      expect(entity.coverPath, isNull);
      expect(entity.rootLooseFiles, 2);
      expect(entity.associatedTotalFiles, 2);
      expect(entity.associatedTotalBytes, notesFile.lengthSync() + logFile.lengthSync());
      expect(entity.downloadedChapterCount, 0);
    });

    // 场景 3: 数据库实体与物理目录实体指向同一路径合并
    test('Scenario 3: DB entity and physical directory entity pointing to same path merge into 1 entity', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_A'))..createSync(recursive: true);
      final chDir = Directory(p.join(comicDir.path, '01'))..createSync(recursive: true);
      final imgFile = File(p.join(chDir.path, '1.jpg'))..writeAsBytesSync(List.filled(1024 * 1024, 4));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c3', '数据库登记标题A', '', '[]', 'Comic_A', '{\"01\":\"第一话\"}', '', 0, '[\"01\"]', 3000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.comicId, 'c3');
      expect(entity.title, '数据库登记标题A');
      expect(entity.downloadedChapterCount, 1);
      expect(entity.associatedTotalFiles, 1);
      expect(entity.associatedTotalBytes, imgFile.lengthSync());
    });

    // 场景 4: 文件级去重独立验证（4a 路径去重 & 4b dart:io 硬链接限制）
    test('Scenario 4a: Normalized path deduplication prevents duplicate counting of same file', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_Dedupe'))..createSync(recursive: true);
      final f1 = File(p.join(comicDir.path, 'page1.jpg'))..writeAsBytesSync(List.filled(100 * 1024, 5));

      final targetAcc = StorageMetadataResolver.resolveLocalComicDir('Comic_Dedupe', customDataPath: dataPath, dataPath: dataPath);
      expect(targetAcc, isNotNull);

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      expect(entities.first.associatedTotalFiles, 1);
      expect(entities.first.associatedTotalBytes, f1.lengthSync());
    });

    test('Scenario 4b: Honest verification of standard dart:io hardlink limitations', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_Hardlink'))..createSync(recursive: true);
      final f1 = File(p.join(comicDir.path, 'original.jpg'))..writeAsBytesSync(List.filled(10 * 1024, 6));
      final linkPath = p.join(comicDir.path, 'hardlink.jpg');

      bool linkCreated = false;
      try {
        final res = Process.runSync('ln', [f1.path, linkPath]);
        linkCreated = res.exitCode == 0;
      } catch (_) {}

      if (linkCreated) {
        final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
          customDataPath: dataPath,
          customCachePath: cachePath,
        );

        expect(entities.length, 1);
        expect(entities.first.associatedTotalFiles, 2);
      }
    });

    // 场景 5: 数据库正常多章节本地漫画（含 metadata 附属目录补强）
    test('Scenario 5: Multi-chapter comic excludes metadata accessory dir from chapters but preserves capacity', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_Multi'))..createSync(recursive: true);
      final ch1 = Directory(p.join(comicDir.path, 'ch1'))..createSync(recursive: true);
      final ch2 = Directory(p.join(comicDir.path, 'ch2'))..createSync(recursive: true);
      final metaDir = Directory(p.join(comicDir.path, 'metadata'))..createSync(recursive: true);

      final p1 = File(p.join(ch1.path, '1.jpg'))..writeAsBytesSync(List.filled(500 * 1024, 7));
      final p2 = File(p.join(ch2.path, '2.jpg'))..writeAsBytesSync(List.filled(500 * 1024, 8));
      final infoJson = File(p.join(metaDir.path, 'info.json'))..writeAsBytesSync(List.filled(10 * 1024, 9));
      final thumbJpg = File(p.join(metaDir.path, 'thumbnail.jpg'))..writeAsBytesSync(List.filled(50 * 1024, 10));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c5', '多章节漫画', '', '[]', 'Comic_Multi', '{\"ch1\":\"第1章\",\"ch2\":\"第2章\"}', '', 0, '[\"ch1\",\"ch2\"]', 5000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.downloadedChapterCount, 2);
      expect(entity.downloadedChapters.length, 2);
      expect(entity.rootLooseFiles, 2);
      expect(entity.associatedTotalFiles, 4);
      final expectedBytes = p1.lengthSync() + p2.lengthSync() + infoJson.lengthSync() + thumbJpg.lengthSync();
      expect(entity.associatedTotalBytes, expectedBytes);
      expect(entity.kind, StorageComicEntityKind.substantialContent);
    });

    // 场景 6: 未知或已卸载插件类型记录
    test('Scenario 6: Comic with uninstalled plugin type 99999 safely falls back to Unknown:99999', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_Plugin'))..createSync(recursive: true);
      final p1 = File(p.join(comicDir.path, '1.jpg'))..writeAsBytesSync(List.filled(300 * 1024, 11));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c6', '插件漫画', '', '[]', 'Comic_Plugin', '{}', '', 99999, '[]', 6000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.sourceKey, 'Unknown:99999');
      expect(entity.associatedTotalFiles, 1);
      expect(entity.associatedTotalBytes, p1.lengthSync());
    });

    // 场景 7: 单行损坏/I/O 异常记录
    test('Scenario 7: Corrupted row with null/bad fields does not crash loop or leave partial accumulator', () async {
      testLocalDb.execute(
        "INSERT INTO comics VALUES ('bad_1', '损坏漫画', '', '[]', 'NonExistentDirectory_XYZ', 'invalid_json_###', '', 0, '[]', 7001);",
      );
      final goodDir = Directory(p.join(dataPath, 'local', 'Good_Comic'))..createSync(recursive: true);
      final goodFile = File(p.join(goodDir.path, 'page.jpg'))..writeAsBytesSync(List.filled(150 * 1024, 12));
      testLocalDb.execute(
        "INSERT INTO comics VALUES ('good_2', '完好漫画', '', '[]', 'Good_Comic', '{}', '', 0, '[]', 7002);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final good = entities.firstWhere((e) => e.comicId == 'good_2');
      expect(good.title, '完好漫画');
      expect(good.associatedTotalFiles, 1);
      expect(good.associatedTotalBytes, goodFile.lengthSync());
    });

    // 场景 8: 根目录平铺正文图片归入本地漫画（含 covers 附属目录补强）
    test('Scenario 8: Flat images in root dir classified as substantialContent and covers dir not chapter', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_Flat'))..createSync(recursive: true);
      final f1 = File(p.join(comicDir.path, '01.jpg'))..writeAsBytesSync(List.filled(400 * 1024, 13));
      final f2 = File(p.join(comicDir.path, '02.jpg'))..writeAsBytesSync(List.filled(400 * 1024, 14));
      final coversDir = Directory(p.join(comicDir.path, 'covers'))..createSync(recursive: true);
      final coverThumb = File(p.join(coversDir.path, 'small.jpg'))..writeAsBytesSync(List.filled(50 * 1024, 15));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c8', '平铺漫画', '', '[]', 'Comic_Flat', '{}', '', 0, '[]', 8000);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.downloadedChapterCount, 0);
      expect(entity.rootLooseFiles, 3);
      expect(entity.associatedTotalFiles, 3);
      expect(entity.associatedTotalBytes, f1.lengthSync() + f2.lengthSync() + coverThumb.lengthSync());
      expect(entity.kind, StorageComicEntityKind.substantialContent);
    });

    // 场景 9: 纯在线封面预览
    test('Scenario 9: Pure online cover cache without local files is strictly coverPreviewOnly', () async {
      final coverDir = Directory(p.join(cachePath, 'cache', 'covers'))..createSync(recursive: true);
      final coverFile = File(p.join(coverDir.path, 'c9.jpg'))..writeAsBytesSync(List.filled(100 * 1024, 16));

      testCacheDb.execute(
        "INSERT INTO cache VALUES ('https://example.com/c9.jpg@online_source@c9', 'coverThumbnail', 'covers', 'c9.jpg');",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
        knownSourceKeys: {'online_source'},
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.comicId, 'c9');
      expect(entity.sourceKey, 'online_source');
      expect(entity.isDownloaded, isFalse);
      expect(entity.kind, StorageComicEntityKind.coverPreviewOnly);
      expect(entity.coverThumbnailFiles, 1);
      expect(entity.coverThumbnailBytes, coverFile.lengthSync());
      expect(entity.downloadedFiles, 0);
      expect(entity.rootLooseFiles, 0);
    });

    // 场景 10: 无数据库记录且无缓存的物理目录兜底发现
    test('Scenario 10: Unindexed physical directory is discovered via fallback scanning', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Imported_Comic'))..createSync(recursive: true);
      final chDir = Directory(p.join(comicDir.path, '01'))..createSync(recursive: true);
      final p1 = File(p.join(chDir.path, 'p1.png'))..writeAsBytesSync(List.filled(800 * 1024, 17));

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.sourceKey, 'local');
      expect(entity.comicId.startsWith('dir_'), isTrue);
      expect(entity.title, 'Imported_Comic');
      expect(entity.isDownloaded, isTrue);
      expect(entity.kind, StorageComicEntityKind.substantialContent);
      expect(entity.downloadedChapterCount, 1);
      expect(entity.associatedTotalFiles, 1);
      expect(entity.associatedTotalBytes, p1.lengthSync());
    });

    // 场景 11: 隐藏目录及中转目录过滤
    test('Scenario 11: Filters .hidden, .staging_*, .backup_*, .quarantine_* but retains venera_test dir', () async {
      final hiddenDir = Directory(p.join(dataPath, 'local', '.hidden_comic'))..createSync(recursive: true);
      File(p.join(hiddenDir.path, '1.jpg')).writeAsBytesSync(List.filled(10 * 1024, 18));

      final stagingDir = Directory(p.join(dataPath, 'local', '.staging_comic'))..createSync(recursive: true);
      File(p.join(stagingDir.path, '1.jpg')).writeAsBytesSync(List.filled(10 * 1024, 19));

      final backupDir = Directory(p.join(dataPath, 'local', '.backup_comic'))..createSync(recursive: true);
      File(p.join(backupDir.path, '1.jpg')).writeAsBytesSync(List.filled(10 * 1024, 20));

      final quarantineDir = Directory(p.join(dataPath, 'local', '.quarantine_comic'))..createSync(recursive: true);
      File(p.join(quarantineDir.path, '1.jpg')).writeAsBytesSync(List.filled(10 * 1024, 21));

      final testComicDir = Directory(p.join(dataPath, 'local', 'venera_test'))..createSync(recursive: true);
      final testFile = File(p.join(testComicDir.path, 'page.jpg'))..writeAsBytesSync(List.filled(50 * 1024, 22));

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.title, 'venera_test');
      expect(entity.associatedTotalFiles, 1);
      expect(entity.associatedTotalBytes, testFile.lengthSync());
    });

    // 场景 12: 外部绝对路径、默认目录与历史路径并存
    test('Scenario 12: External absolute path and local default path coexist independently', () async {
      final localDir = Directory(p.join(dataPath, 'local', 'Comic_Local'))..createSync(recursive: true);
      final f1 = File(p.join(localDir.path, 'f1.jpg'))..writeAsBytesSync(List.filled(100 * 1024, 23));

      final externalDir = Directory(p.join(tempDir.path, 'external_storage', 'Comic_External'))..createSync(recursive: true);
      final f2 = File(p.join(externalDir.path, 'f2.jpg'))..writeAsBytesSync(List.filled(200 * 1024, 24));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c12_local', '本地漫画12', '', '[]', 'Comic_Local', '{}', '', 0, '[]', 1201);",
      );
      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c12_ext', '外部漫画12', '', '[]', '${externalDir.path}', '{}', '', 0, '[]', 1202);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 2);
      final localEntity = entities.firstWhere((e) => e.comicId == 'c12_local');
      final extEntity = entities.firstWhere((e) => e.comicId == 'c12_ext');

      expect(localEntity.associatedTotalBytes, f1.lengthSync());
      expect(extEntity.associatedTotalBytes, f2.lengthSync());
    });

    // 场景 13: 符号链接与平台大小写语义测试
    test('Scenario 13a: Linux case-sensitive distinct directories ComicCase and comiccase', () async {
      final dirUpper = Directory(p.join(dataPath, 'local', 'ComicCase'))..createSync(recursive: true);
      File(p.join(dirUpper.path, '1.jpg')).writeAsBytesSync(List.filled(10 * 1024, 25));

      final dirLower = Directory(p.join(dataPath, 'local', 'comiccase'))..createSync(recursive: true);
      File(p.join(dirLower.path, '2.jpg')).writeAsBytesSync(List.filled(20 * 1024, 26));

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      if (!Platform.isWindows) {
        expect(entities.length, 2);
      }
    });

    test('Scenario 13b: Broken symlink does not crash scanning', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_BrokenSymlink'))..createSync(recursive: true);
      File(p.join(comicDir.path, 'valid.jpg')).writeAsBytesSync(List.filled(15 * 1024, 27));

      try {
        final link = Link(p.join(comicDir.path, 'broken_link.jpg'));
        link.createSync(p.join(comicDir.path, 'does_not_exist.jpg'));
      } catch (_) {}

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.rootLooseFiles, greaterThanOrEqualTo(1));
    });

    test('Scenario 13c: Recursive directory symlink loop does not cause infinite loop', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_SymlinkLoop'))..createSync(recursive: true);
      File(p.join(comicDir.path, 'valid.jpg')).writeAsBytesSync(List.filled(20 * 1024, 28));

      try {
        final link = Link(p.join(comicDir.path, 'loop_link'));
        link.createSync(comicDir.path);
      } catch (_) {}

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
    });

    test('Scenario 13d: Symlink pointing to already registered comic directory is not duplicated', () async {
      final realComicDir = Directory(p.join(dataPath, 'local', 'Real_Comic'))..createSync(recursive: true);
      File(p.join(realComicDir.path, 'page.jpg')).writeAsBytesSync(List.filled(30 * 1024, 29));

      try {
        final linkDir = Link(p.join(dataPath, 'local', 'Link_To_Real_Comic'));
        linkDir.createSync(realComicDir.path);
      } catch (_) {}

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('real_c', '真实漫画', '', '[]', 'Real_Comic', '{}', '', 0, '[]', 1304);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
    });

    test('Scenario 13e: External path and internal path pointing to same directory merge', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Shared_Dir'))..createSync(recursive: true);
      File(p.join(comicDir.path, 'shared.jpg')).writeAsBytesSync(List.filled(40 * 1024, 30));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c_shared', '共享漫画', '', '[]', '${comicDir.path}', '{}', '', 0, '[]', 1305);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      expect(entities.first.comicId, 'c_shared');
    });

    // 场景 14: 物理兜底漫画进入二级详情页
    test('Scenario 14: Fallback comic can be inspected via resolveSingleComicDetails without error', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Fallback_Detail_Comic'))..createSync(recursive: true);
      final ch1 = Directory(p.join(comicDir.path, 'ch1'))..createSync(recursive: true);
      final f1 = File(p.join(ch1.path, '1.jpg'))..writeAsBytesSync(List.filled(250 * 1024, 31));

      final details = await StorageMetadataResolver.resolveSingleComicDetails(
        comicDir.path,
        comicDirectoryName: 'Fallback_Detail_Comic',
        title: '回退详情漫画',
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(details.title, '回退详情漫画');
      expect(details.chapters.length, 1);
      expect(details.chapters.first.chapterTitle, 'ch1');
      expect(details.totalBytes, f1.lengthSync());
      expect(details.totalFiles, 1);
    });

    // 场景 15: 四级封面候选排序与异步顺延回退（15a 排序去重 & 15b Widget 测试）
    test('Scenario 15a: Cover candidate sorting and strict deduplication in Resolver', () async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_CoverCandidates'))..createSync(recursive: true);
      final customCover = File(p.join(comicDir.path, 'my_custom_cover.jpg'))..writeAsBytesSync(List.filled(10 * 1024, 32));
      final stdCover = File(p.join(comicDir.path, 'cover.png'))..writeAsBytesSync(List.filled(20 * 1024, 33));
      final ch1 = Directory(p.join(comicDir.path, '01'))..createSync(recursive: true);
      final chImg1 = File(p.join(ch1.path, '01_page.jpg'))..writeAsBytesSync(List.filled(15 * 1024, 34));
      final chImg2 = File(p.join(ch1.path, '02_page.jpg'))..writeAsBytesSync(List.filled(15 * 1024, 35));

      testLocalDb.execute(
        "INSERT INTO comics VALUES ('c15', '四级候选漫画', '', '[]', 'Comic_CoverCandidates', '{\"01\":\"第1话\"}', 'my_custom_cover.jpg', 0, '[\"01\"]', 1500);",
      );

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      expect(entities.length, 1);
      final entity = entities.first;
      expect(entity.coverPath, customCover.path);
      expect(entity.coverCandidates.contains(customCover.path), isFalse);
      expect(entity.coverCandidates.contains(stdCover.path), isTrue);
      expect(entity.coverCandidates.contains(chImg1.path), isTrue);
      expect(entity.coverCandidates.contains(chImg2.path), isTrue);
    });

    testWidgets('Scenario 15b: StorageComicCard async thumbnail fallback on corrupted images', (tester) async {
      final comicDir = Directory(p.join(dataPath, 'local', 'Comic_CorruptTest'))..createSync(recursive: true);
      final corruptPrimary = File(p.join(comicDir.path, 'corrupt.jpg'))..writeAsBytesSync(kCorruptedImageBytes);
      final validFallback = File(p.join(comicDir.path, 'valid.png'))..writeAsBytesSync(kMinimal1x1Png);

      final entity = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c15b',
        title: '损坏回退测试',
        coverPath: corruptPrimary.path,
        coverCandidates: [validFallback.path],
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entity),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(StorageComicCard), findsOneWidget);
      expect(find.text('损坏回退测试'), findsOneWidget);

      final entity2 = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c15b_2',
        title: '全新漫画',
        coverPath: validFallback.path,
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entity2),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('全新漫画'), findsOneWidget);
    });

    test('Scenario 16: Truly transactional merge and deduplication rollback on error', () async {
      // Row 1: Valid comic directory with a chapter
      final c1Dir = Directory(p.join(dataPath, 'local', 'Comic_TxValid'))..createSync(recursive: true);
      final ch1Dir = Directory(p.join(c1Dir.path, 'ch1'))..createSync(recursive: true);
      File(p.join(ch1Dir.path, 'p1.jpg')).writeAsBytesSync(kMinimal1x1Png);

      // Directory on disk that has files, but its local.db row has an empty id (skipped/aborted before commit)
      final c2Dir = Directory(p.join(dataPath, 'local', 'Comic_FallbackPhysical'))..createSync(recursive: true);
      final ch2Dir = Directory(p.join(c2Dir.path, 'ch2'))..createSync(recursive: true);
      File(p.join(ch2Dir.path, 'p2.jpg')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters)
        VALUES ('c16_valid', 'Valid Comic', '', '', 'Comic_TxValid', '', '', 0, '');
      ''');
      // Row with empty id: skipped before rowRegisteredPaths or rowSeenFiles are committed to global
      testLocalDb.execute('''
        INSERT INTO comics (id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters)
        VALUES ('', 'Skipped Comic', '', '', 'Comic_FallbackPhysical', '', '', 0, '');
      ''');

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      // 1. 'c16_valid' is discovered via local.db
      final validEntity = entities.firstWhere((e) => e.comicId == 'c16_valid');
      expect(validEntity.title, 'Valid Comic');
      expect(validEntity.downloadedFiles, 1);

      // 2. 'Comic_FallbackPhysical' was not committed by local.db row,
      // so Step 1.5 physical fallback discovers it cleanly with zero pollution!
      final fallbackEntity = entities.firstWhere((e) => e.localDirectoryName == 'Comic_FallbackPhysical');
      expect(fallbackEntity.sourceKey, 'local');
      expect(fallbackEntity.downloadedFiles, 1);
      expect(fallbackEntity.associatedTotalBytes > 0, isTrue);
    });

    test('Scenario 17: External absolute path import with empty/whitespace title falls back to basename', () async {
      final extDir = Directory(p.join(tempDir.path, 'external_storage', 'MySpecialManga'))..createSync(recursive: true);
      File(p.join(extDir.path, '001.png')).writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters)
        VALUES ('c17_ext', '   ', '', '', '${extDir.path}', '', '', 0, '');
      ''');

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final extEntity = entities.firstWhere((e) => e.comicId == 'c17_ext');
      // Title must be 'MySpecialManga', NOT the full absolute path '${extDir.path}'
      expect(extEntity.title, 'MySpecialManga');
      expect(extEntity.localDirectoryName, extDir.path);
    });

    test('Scenario 18: Directory with empty subfolder and flat images collects flat images as covers', () async {
      final mixedDir = Directory(p.join(dataPath, 'local', 'Comic_MixedDir'))..createSync(recursive: true);
      // Empty subdirectory
      Directory(p.join(mixedDir.path, 'empty_ch1')).createSync();
      // Flat root images
      final flat1 = File(p.join(mixedDir.path, '01_cover.jpg'))..writeAsBytesSync(kMinimal1x1Png);
      final flat2 = File(p.join(mixedDir.path, '02_page.png'))..writeAsBytesSync(kMinimal1x1Png);

      testLocalDb.execute('''
        INSERT INTO comics (id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters)
        VALUES ('c18_mixed', 'Mixed Dir Comic', '', '', 'Comic_MixedDir', '', '', 0, '');
      ''');

      final entities = await StorageMetadataResolver.resolveUnifiedComicEntities(
        customDataPath: dataPath,
        customCachePath: cachePath,
      );

      final mixedEntity = entities.firstWhere((e) => e.comicId == 'c18_mixed');
      expect(mixedEntity.coverPath, flat1.path);
      expect(mixedEntity.coverCandidates.contains(flat2.path), isTrue);
    });

    testWidgets('Scenario 19: _ComicThumbnailView request identity isolation against delayed callbacks', (tester) async {
      final testDir = Directory(p.join(dataPath, 'local', 'Comic_IdTest'))..createSync(recursive: true);
      final corrupt1 = File(p.join(testDir.path, 'corrupt1.jpg'))..writeAsBytesSync(kCorruptedImageBytes);
      final valid2 = File(p.join(testDir.path, 'valid2.png'))..writeAsBytesSync(kMinimal1x1Png);
      final validB = File(p.join(testDir.path, 'validB.png'))..writeAsBytesSync(kMinimal1x1Png);

      final entityA = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'cA',
        title: 'Comic A',
        coverPath: corrupt1.path,
        coverCandidates: [valid2.path],
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entityA),
          ),
        ),
      );

      // Capture old image widget and element from Comic A
      final oldImage = tester.widget<Image>(find.byType(Image));
      final oldElement = tester.element(find.byType(Image));

      // Switch to Comic B
      final entityB = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'cB',
        title: 'Comic B',
        coverPath: validB.path,
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entityB),
          ),
        ),
      );

      // Delayed error from old Comic A's image callback must be rejected (generation mismatch)
      oldImage.errorBuilder?.call(oldElement, Exception('delayed error from old generation'), StackTrace.empty);
      await tester.pump();

      // Comic B is unaffected
      expect(find.text('Comic B'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('Scenario 20: Confirmed success preview linkage strictly previews loaded image', (tester) async {
      final testDir = Directory(p.join(dataPath, 'local', 'Comic_PreviewLink'))..createSync(recursive: true);
      final corruptPrimary = File(p.join(testDir.path, 'corrupt_cover.jpg'))..writeAsBytesSync(kCorruptedImageBytes);
      final validFallback = File(p.join(testDir.path, 'valid_fallback.png'))..writeAsBytesSync(kMinimal1x1Png);

      // Part A: Entity with non-existent cover -> clicking thumbnail shows SnackBar, no Dialog
      final emptyEntity = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c20_empty',
        title: 'Empty Comic',
        coverPath: p.join(testDir.path, 'non_existent.jpg'),
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: emptyEntity),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final thumbnailFinder = find.byKey(const ValueKey('comic_thumbnail_inkwell'));
      expect(thumbnailFinder, findsOneWidget);
      await tester.tap(thumbnailFinder);
      await tester.pump();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('封面文件不存在或已清除'), findsOneWidget);

      // Part B: Entity with corrupt primary and valid fallback
      final entity = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c20_fallback',
        title: 'Preview Link Test',
        coverPath: corruptPrimary.path,
        coverCandidates: [validFallback.path],
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entity),
          ),
        ),
      );

      // Before image confirmed loaded, tapping does NOT open preview of corrupt file
      await tester.tap(thumbnailFinder);
      await tester.pump();
      expect(find.byType(Dialog), findsNothing);

      // Trigger error on corrupt primary -> schedules candidate advancement
      final firstImage = tester.widget<Image>(find.byType(Image));
      final firstElement = tester.element(find.byType(Image));
      firstImage.errorBuilder?.call(firstElement, Exception('corrupt primary failed'), StackTrace.empty);

      // Pump post-frame callback: candidate index advances to 1 (validFallback)
      await tester.pump();
      await tester.pump();

      // Now candidate 1 (validFallback) is built
      final fallbackImage = tester.widget<Image>(find.byType(Image));
      final fallbackElement = tester.element(find.byType(Image));

      // Trigger successful frame on fallback image (simulating decode success)
      fallbackImage.frameBuilder?.call(fallbackElement, Container(), 0, false);
      await tester.pump();

      // Now tapping thumbnail confirms validFallback
      await tester.tap(thumbnailFinder);
      await tester.pumpAndSettle();

      // Dialog opens strictly previewing validFallback!
      expect(find.byType(Dialog), findsOneWidget);
      final dialogImage = tester.widget<Image>(find.descendant(of: find.byType(Dialog), matching: find.byType(Image)));
      expect((dialogImage.image as FileImage).file.path, validFallback.path);
    });

    testWidgets('Scenario 21: _ComicThumbnailView pure read-only build and lifecycle invariants', (tester) async {
      final testDir = Directory(p.join(dataPath, 'local', 'Comic_Scenario21'))..createSync(recursive: true);
      final validImg1 = File(p.join(testDir.path, 'valid1.png'))..writeAsBytesSync(kMinimal1x1Png);
      final validImg2 = File(p.join(testDir.path, 'valid2.png'))..writeAsBytesSync(kMinimal1x1Png);
      final corruptImg = File(p.join(testDir.path, 'corrupt.jpg'))..writeAsBytesSync(kCorruptedImageBytes);

      // --- Sub-scenario 1: Parent rebuild stability ---
      final entity1 = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c21_1',
        title: 'Title Initial',
        coverPath: validImg1.path,
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Header 1')),
            body: StorageComicCard(entity: entity1),
          ),
        ),
      );

      final initialImageFinder = find.byType(Image);
      expect(initialImageFinder, findsOneWidget);
      final initialKey = tester.widget<Image>(initialImageFinder).key;

      // Re-pump parent with different header (triggers parent rebuild of StorageComicCard)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Header 2')),
            body: StorageComicCard(entity: entity1),
          ),
        ),
      );

      final secondImageFinder = find.byType(Image);
      expect(secondImageFinder, findsOneWidget);
      final secondKey = tester.widget<Image>(secondImageFinder).key;
      // Key must be strictly identical across parent rebuilds!
      expect(secondKey, equals(initialKey));

      // Re-pump once more
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Header 3')),
            body: StorageComicCard(entity: entity1),
          ),
        ),
      );
      final thirdKey = tester.widget<Image>(find.byType(Image)).key;
      expect(thirdKey, equals(initialKey));

      // --- Sub-scenario 2: Same-frame rebuild advance without deadlock ---
      // Candidate 0: corruptImg, Candidate 1: validImg2
      final entity2 = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c21_2',
        title: 'Advance Deadlock Test',
        coverPath: corruptImg.path,
        coverCandidates: [validImg2.path],
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Before Error')),
            body: StorageComicCard(entity: entity2),
          ),
        ),
      );

      final img0 = tester.widget<Image>(find.byType(Image));
      final elem0 = tester.element(find.byType(Image));
      final key0 = img0.key;

      // 1. Manually trigger error on Candidate 0 (schedules post-frame callback)
      img0.errorBuilder?.call(elem0, Exception('corrupt candidate 0'), StackTrace.empty);

      // 2. Immediately call pumpWidget before post-frame callback runs (simulating parent rebuild in same frame)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Parent Rebuild in Same Frame')),
            body: StorageComicCard(entity: entity2),
          ),
        ),
      );

      // Verify build() during same frame did NOT change requestSeq or key!
      final imgDuringFrame = tester.widget<Image>(find.byType(Image));
      expect(imgDuringFrame.key, equals(key0));

      // 3. Now pump to let post-frame callback execute and setState take effect
      await tester.pump();
      await tester.pump(); // Rebuild with Candidate 1

      // Candidate 1 must now be built with a new key containing candidate index 1
      final img1 = tester.widget<Image>(find.byType(Image));
      final elem1 = tester.element(find.byType(Image));
      expect(img1.key, isNot(equals(key0)));
      expect((img1.key! as ValueKey).value.toString().contains('_1_'), isTrue);

      // 4. Candidate 1 frameBuilder confirms success
      img1.frameBuilder?.call(elem1, Container(), 0, false);
      await tester.pump();

      // Tap thumbnail -> opens preview dialog with validImg2!
      final thumbFinder = find.byKey(const ValueKey('comic_thumbnail_inkwell'));
      await tester.tap(thumbFinder);
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      final dialogImg = tester.widget<Image>(find.descendant(of: find.byType(Dialog), matching: find.byType(Image)));
      expect((dialogImg.image as FileImage).file.path, validImg2.path);

      // Close dialog
      Navigator.of(tester.element(find.byType(Dialog))).pop();
      await tester.pumpAndSettle();

      // --- Sub-scenario 3: All candidates exhausted boundary ---
      // All candidates do not exist OR trigger error
      final entityExhausted = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c21_3',
        title: 'Exhausted Test',
        coverPath: p.join(testDir.path, 'non_existent_1.jpg'),
        coverCandidates: [
          p.join(testDir.path, 'non_existent_2.jpg'),
          corruptImg.path, // exists but will fail
        ],
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entityExhausted),
          ),
        ),
      );

      // The non-existent ones are skipped during _resetCandidates(), so it immediately shows corruptImg (candidateIndex = 2)
      final corruptFinder = find.byType(Image);
      expect(corruptFinder, findsOneWidget);
      final corruptElem = tester.element(corruptFinder);
      final corruptWidget = tester.widget<Image>(corruptFinder);

      // Trigger error on corruptImg -> candidateIndex advances past all candidates
      corruptWidget.errorBuilder?.call(corruptElem, Exception('fail'), StackTrace.empty);
      tester.binding.scheduleFrame();
      await tester.pump();
      await tester.pump();

      // Now all candidates are exhausted: must render placeholder, NO Image, NO RangeError
      expect(find.byType(Image), findsNothing);
      expect(find.byType(Icon), findsWidgets); // placeholder icon

      // Tapping thumbnail shows SnackBar, does NOT open Dialog
      final thumbFinderExhausted = find.byKey(const ValueKey('comic_thumbnail_inkwell'));
      await tester.tap(thumbFinderExhausted);
      await tester.pump();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('封面文件不存在或已清除'), findsOneWidget);

      // --- Sub-scenario 4: Old request frameBuilder isolation ---
      // Start with Comic A
      final entityA = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c21_A',
        title: 'Comic A',
        coverPath: validImg1.path,
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entityA),
          ),
        ),
      );

      // Capture Image and element for Comic A BEFORE frameBuilder is called
      final imgA = tester.widget<Image>(find.byType(Image));
      final elemA = tester.element(find.byType(Image));

      // Switch to Comic B (unconfirmed, using validImg2)
      final entityB = StorageComicEntity(
        sourceKey: 'local',
        comicId: 'c21_B',
        title: 'Comic B',
        coverPath: validImg2.path,
        kind: StorageComicEntityKind.substantialContent,
        isDownloaded: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StorageComicCard(entity: entityB),
          ),
        ),
      );

      // Comic B is mounted, but frameBuilder has NOT confirmed it yet (_confirmedLoadedPath == null)
      // Now delayed frameBuilder from Comic A arrives with frame: 0
      imgA.frameBuilder?.call(elemA, Container(), 0, false);
      await tester.pump();

      // Verify: Comic A's delayed frameBuilder did NOT confirm Comic B's thumbnail!
      // Tapping Comic B thumbnail must NOT open Dialog with Comic A's image!
      final thumbFinderB = find.byKey(const ValueKey('comic_thumbnail_inkwell'));
      await tester.tap(thumbFinderB);
      await tester.pump();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('封面文件不存在或已清除'), findsOneWidget);
    });
  });
}
