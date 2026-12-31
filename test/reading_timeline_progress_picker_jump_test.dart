import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_background.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_timeline/attachment_storage_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_progress_resolver.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_card.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';

final _kValidPng = Uint8List.fromList([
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

class _SyncTestTimelineFileSystem extends IoTimelineFileSystem {
  const _SyncTestTimelineFileSystem();

  @override
  Future<void> ensureDirectory(String path) {
    final dir = Directory(path);
    if (!isDirectorySync(path)) dir.createSync(recursive: true);
    return SynchronousFuture<void>(null);
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) {
    File(path).writeAsBytesSync(bytes, flush: true);
    return SynchronousFuture<void>(null);
  }

  @override
  Future<Uint8List> readBytes(String path) {
    return SynchronousFuture<Uint8List>(File(path).readAsBytesSync());
  }

  @override
  Future<void> copyFile(String srcPath, String destPath) {
    File(destPath).writeAsBytesSync(File(srcPath).readAsBytesSync(), flush: true);
    return SynchronousFuture<void>(null);
  }

  @override
  Future<void> deleteFile(String path) {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file) {
      File(path).deleteSync();
    }
    return SynchronousFuture<void>(null);
  }

  @override
  Future<void> deleteDirectory(String path, {bool recursive = true}) {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.directory) {
      Directory(path).deleteSync(recursive: recursive);
    }
    return SynchronousFuture<void>(null);
  }
}

class _DummyHistoryMixin with HistoryMixin {
  @override
  final String title;
  @override
  final String? subTitle = null;
  @override
  final String cover = '';
  @override
  final String id;
  @override
  final HistoryType historyType;

  _DummyHistoryMixin(this.id, this.title, this.historyType);
}

void main() {
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    appdata.settings['recordsHubTab'] = 'timeline';
    tempDir = Directory.systemTemp.createTempSync('rt_progress_2c_test_');
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempDir.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempDir.path, 'reading_timeline_media'),
      fileSystem: const _SyncTestTimelineFileSystem(),
      imageProbe: (_, _) => SynchronousFuture((width: 10, height: 10)),
    );
    await manager.init();
  });

  tearDown(() async {
    appdata.settings['recordsHubTab'] = 'timeline';
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('ReadingProgressResolver 外部进度快照与 ComicType 隔离', () {
    test('无历史记录时章节页码为 null；有历史记录时正确映射分组章节与页码', () {
      final noHistory = ReadingProgressResolver.buildOutsideReaderContext(
        sourceKey: 'ehentai',
        comicId: 'c10',
        comicTitleSnapshot: '测试漫',
        historyFinder: (_, _) => null,
      );
      expect(noHistory.sourceKey, 'ehentai');
      expect(noHistory.comicId, 'c10');
      expect(noHistory.chapterIndex, isNull);
      expect(noHistory.chapterGroup, isNull);
      expect(noHistory.page, isNull);

      const grouped = ComicChapters.grouped({
        '连载': {'e1': '第1话', 'e2': '第2话'},
        '单行本': {'v1': '第一卷', 'v2': '第二卷'},
      });

      final fakeHistory = History.fromModel(
        model: _DummyHistoryMixin('c10', '测试漫', ComicType.fromKey('ehentai')),
        ep: 2,
        group: 2,
        page: 19,
      );

      final withHistory = ReadingProgressResolver.buildOutsideReaderContext(
        sourceKey: 'ehentai',
        comicId: 'c10',
        comicTitleSnapshot: '测试漫',
        chapters: grouped,
        historyFinder: (_, _) => fakeHistory,
      );
      expect(withHistory.chapterGroup, 2);
      expect(withHistory.chapterIndex, 2);
      expect(withHistory.chapterId, 'v2');
      expect(withHistory.chapterTitleSnapshot, '第二卷');
      expect(withHistory.page, 19);
    });

    test('不同漫画源同 comicId 严格校验 ComicType 防串库', () {
      final wrongSourceHistory = History.fromModel(
        model: _DummyHistoryMixin('same_id', '来源B漫画', ComicType.fromKey('sourceB')),
        ep: 3,
        page: 44,
      );

      final ctx = ReadingProgressResolver.buildOutsideReaderContext(
        sourceKey: 'sourceA',
        comicId: 'same_id',
        comicTitleSnapshot: '来源A漫画',
        historyFinder: (_, _) => wrongSourceHistory,
      );
      // Must ignore history belonging to sourceB even though comicId matches
      expect(ctx.chapterIndex, isNull);
      expect(ctx.page, isNull);
    });
  });

  group('三来源附件选择器与 Copy-on-Save 隔离', () {
    testWidgets('作品关联编辑器弹出三来源菜单：导入 raw_* 与收藏，删除 Timeline 附件不影响原图文件', (tester) async {
      String? prevDataPath;
      try {
        prevDataPath = App.dataPath;
      } catch (_) {}
      App.dataPath = tempDir.path;
      addTearDown(() {
        if (prevDataPath != null) {
          App.dataPath = prevDataPath;
        }
      });

      final bgDir = Directory(p.join(tempDir.path, 'custom_backgrounds', 'c1'))
        ..createSync(recursive: true);
      final rawBgFile = File(p.join(bgDir.path, 'raw_1001.png'))
        ..writeAsBytesSync(_kValidPng);
      final cropCacheFile = File(p.join(bgDir.path, 'cache_missing_raw.png'))
        ..writeAsBytesSync(_kValidPng);
      expect(cropCacheFile.existsSync(), isTrue);

      const rawBgItem = ComicBackgroundItem(
        id: 'bg1',
        comicId: 'c1',
        sourceKey: 'ehentai',
        fileName: 'raw_1001.png',
        cacheFileName: 'cache_1001.png',
        focalX: 0.5,
        focalY: 0.5,
        scale: 1.0,
        isSelected: true,
        createdAt: 1000,
      );
      // Item whose fileName points to cache_* (or missing raw) must be skipped
      const cropOnlyItem = ComicBackgroundItem(
        id: 'bg2',
        comicId: 'c1',
        sourceKey: 'ehentai',
        fileName: 'cache_missing_raw.png',
        focalX: 0.5,
        focalY: 0.5,
        scale: 1.0,
        isSelected: false,
        createdAt: 1001,
      );
      bgLoader(String cid, String sk) async => [rawBgItem, cropOnlyItem];

      // Note: ComicBackgroundItem.getFilePath uses App.dataPath; verify missing raw_* skipping directly AND
      // test full favorite bytes import & copy-on-save isolation!
      final favComic = ImageFavoritesComic(
        'c1',
        [
          ImageFavoritesEp(
            'ep1',
            1,
            [
              ImageFavorite(7, 'img_7', false, 'ep1', 'c1', 1, 'ehentai', '第1话'),
            ],
            '第1话',
            10,
          ),
        ],
        '作品 C1',
        'ehentai',
        const [],
        const [],
        DateTime(2026),
        'Author',
        const {},
        '',
        10,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ReadingEntryEditorPage(
                        manager: manager,
                        initialRecordType: ReadingRecordType.moment,
                        initialComicContext: const ComicChapterContext(
                          sourceKey: 'ehentai',
                          comicId: 'c1',
                          comicTitleSnapshot: '作品 C1',
                        ),
                        backgroundItemsLoader: bgLoader,
                        imageFavoritesLoader: (_, _) => favComic,
                        favoriteBytesResolver: (_) async => _kValidPng,
                      ),
                    ),
                  );
                },
                child: const Text('写作品吐槽'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('写作品吐槽'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
      await tester.pumpAndSettle();

      // Three-source bottom sheet appears with all 3 options!
      expect(find.text('当前漫画抓取库'), findsOneWidget);
      expect(find.text('当前漫画图片收藏'), findsOneWidget);
      expect(find.text('本地文件'), findsOneWidget);

      // 1. Pick from ComicBackgroundManager (raw_1001.png kept, cache_missing_raw.png skipped)
      await tester.tap(find.byKey(const ValueKey('source_option_backgrounds')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('已跳过 1 条缺失原图'), findsOneWidget);
      expect(find.text('raw_1001.png'), findsOneWidget);
      expect(find.text('cache_missing_raw.png'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('picker_item_0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm_picker_selection_button')));
      await tester.pumpAndSettle();
      expect(find.text('附件 (1/10)'), findsOneWidget);

      // 2. Pick from Image Favorites
      await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('source_option_favorites')));
      await tester.pumpAndSettle();
      expect(find.text('第1话 · P7'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('picker_item_0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm_picker_selection_button')));
      await tester.pumpAndSettle();

      expect(find.text('附件 (2/10)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('save_entry_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final saved = manager.listEntries(const ReadingEntryQuery()).items.single;
      expect(saved.attachments.length, 2);
      expect(
        saved.attachments.every((a) => a.sourceType == AttachmentSourceType.localPick),
        isTrue,
      );
      final mediaPaths = saved.attachments
          .map((a) => manager.storage.resolveSafeMediaPath(a.relativePath))
          .toList();
      for (final pth in mediaPaths) {
        expect(File(pth).existsSync(), isTrue);
      }

      // Delete entry and ensure external rawBgFile stays untouched
      await tester.runAsync(() => manager.deleteEntry(saved.entryId));
      for (final pth in mediaPaths) {
        expect(File(pth).existsSync(), isFalse);
      }
      expect(rawBgFile.existsSync(), isTrue);
    });

    testWidgets('全局独立吐槽不关联作品时直达本地文件选择器', (tester) async {
      final localSample = File(p.join(tempDir.path, 'direct_local.png'))
        ..writeAsBytesSync(_kValidPng);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ReadingEntryEditorPage(
                        manager: manager,
                        initialRecordType: ReadingRecordType.moment,
                        initialComicContext: ComicChapterContext.empty,
                        pickImagePathsOverride: () async => [localSample.path],
                      ),
                    ),
                  );
                },
                child: const Text('写独立吐槽'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('写独立吐槽'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
      await tester.pumpAndSettle();

      // Does NOT open 3-source sheet
      expect(find.text('当前漫画抓取库'), findsNothing);
      expect(find.text('附件 (1/10)'), findsOneWidget);
    });
  });

  group('RecordsHubPage 窄屏无折行与章节页码跳转 Reader 解析', () {
    testWidgets('320px 窄屏下顶部切换按钮单行不折行且无溢出', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 600,
                child: RecordsHubPage(
                  manager: manager,
                  eventsViewBuilder: (_) => const SizedBox(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final t1 = tester.widget<Text>(find.text('评价'));
      final t2 = tester.widget<Text>(find.text('事件'));
      expect(t1.maxLines, 1);
      expect(t1.softWrap, isFalse);
      expect(t2.maxLines, 1);
      expect(t2.softWrap, isFalse);
      expect(tester.takeException(), isNull);
    });

    test('resolveReaderJumpTarget 参数组装与源/本地漫画缺失兜底', () {
      final onlineEntry = ReadingEntry(
        entryId: 'e1',
        recordType: ReadingRecordType.pageNote,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        content: 'jump test',
        comicContext: const ComicChapterContext(
          sourceKey: 'ehentai',
          comicId: 'eh1',
          chapterGroup: 2,
          chapterIndex: 4,
          page: 15,
        ),
      );

      final missingSourceRes = resolveReaderJumpTarget(
        onlineEntry,
        sourceExists: (_) => false,
      );
      expect(missingSourceRes, isA<UnavailableReaderJump>());

      final okOnline = resolveReaderJumpTarget(
        onlineEntry,
        sourceExists: (_) => true,
      );
      expect(okOnline, isA<ResolvedReaderJumpTarget>());
      final target = okOnline as ResolvedReaderJumpTarget;
      expect(target.sourceKey, 'ehentai');
      expect(target.comicId, 'eh1');
      expect(target.initialGroup, 2);
      expect(target.initialEp, 4);
      expect(target.initialPage, 15);

      final localEntry = ReadingEntry(
        entryId: 'e2',
        recordType: ReadingRecordType.moment,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        content: 'local jump',
        comicContext: const ComicChapterContext(
          sourceKey: 'local',
          comicId: 'loc1',
          chapterIndex: 1,
          page: 8,
        ),
      );
      final missingLocal = resolveReaderJumpTarget(
        localEntry,
        localComicFinder: (_, _) => null,
      );
      expect(missingLocal, isA<UnavailableReaderJump>());

      final okLocal = resolveReaderJumpTarget(
        localEntry,
        localComicFinder: (_, _) => LocalComic(
          id: 'loc1',
          title: '本地作品',
          subtitle: '',
          tags: const [],
          directory: 'loc1',
          chapters: null,
          cover: 'cover.jpg',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime(2026),
        ),
      );
      expect(okLocal, isA<ResolvedReaderJumpTarget>());
      expect((okLocal as ResolvedReaderJumpTarget).initialPage, 8);
    });

    testWidgets('ReadingEntryCard 点击章节/页码徽章触发跳转回调', (tester) async {
      final entry = ReadingEntry(
        entryId: 'card_jump_1',
        recordType: ReadingRecordType.pageNote,
        createdAt: DateTime.utc(2026, 3, 1, 12, 0),
        updatedAt: DateTime.utc(2026, 3, 1, 12, 0),
        content: '定位跳转测试',
        comicContext: const ComicChapterContext(
          sourceKey: 'local',
          comicId: 'loc1',
          comicTitleSnapshot: '本地漫画',
          chapterIndex: 2,
          page: 12,
        ),
      );

      var jumped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReadingEntryCard(
              entry: entry,
              manager: manager,
              onJumpToReader: () => jumped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('jump_reader_card_jump_1')));
      await tester.pump();
      expect(jumped, isTrue);
    });
  });
}
