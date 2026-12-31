import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_timeline/attachment_storage_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reader_page_extractor.dart';
import 'package:venera/pages/reading_timeline/reader_timeline_context.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/utils/translations.dart';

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

void main() {
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_reader_2c_test_');
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempDir.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempDir.path, 'reading_timeline_media'),
      fileSystem: const _SyncTestTimelineFileSystem(),
      imageProbe: (_, _) => SynchronousFuture((width: 10, height: 10)),
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('ReaderTimelineContext 1-based original page extraction', () {
    test('画廊单页与跳过前置页时，严格按 rawImageIndices 提取 1-based 原图页码（不误用 displayScreenIndex）', () {
      // Suppose skipFront = 2, so displayScreen 1 -> rawImageIndices [2] (original P3)
      final ctx = ReaderTimelineContext.buildFromState(
        sourceKey: 'ehentai',
        comicId: 'c1',
        comicTitleSnapshot: '作品 C1',
        chapters: null, // single-part comic with no chapters
        flatChapter1Based: 1,
        readingModeKey: 'galleryLeftToRight',
        isContinuous: false,
        isGalleryRtl: false,
        displayScreenIndex1Based: 1,
        visibleScreenRawIndices: const [
          [2],
          [3],
        ],
        images: const ['img0', 'img1', 'img2', 'img3'],
      );

      expect(ctx.chapterId, isNull);
      expect(ctx.chapterIndex, isNull);
      expect(ctx.chapterGroup, isNull);
      expect(ctx.displayScreenIndex, 1);
      expect(ctx.primaryOriginalPage, 3);
      expect(ctx.candidates.single.side, AttachmentSide.single);
      expect(ctx.candidates.single.originalPage, 3);
      expect(ctx.toComicChapterContext().page, 3);
    });

    test('画廊双页 LTR/RTL 与分组章节映射正确', () {
      const grouped = ComicChapters.grouped({
        '主线': {'ep_a': '第一话', 'ep_b': '第二话'},
        '番外': {'ep_c': '番外1'},
      });

      final rtlCtx = ReaderTimelineContext.buildFromState(
        sourceKey: 'picacg',
        comicId: 'c2',
        comicTitleSnapshot: '作品 C2',
        chapters: grouped,
        flatChapter1Based: 3, // group 2 ('番外'), index 1
        readingModeKey: 'galleryRightToLeft',
        isContinuous: false,
        isGalleryRtl: true,
        displayScreenIndex1Based: 2,
        visibleScreenRawIndices: const [
          [0],
          [1, 2],
        ],
        images: const ['i0', 'i1', 'i2', 'i3'],
      );

      expect(rtlCtx.chapterId, 'ep_c');
      expect(rtlCtx.chapterTitleSnapshot, '番外1');
      expect(rtlCtx.chapterGroup, 2);
      expect(rtlCtx.chapterIndex, 1);
      expect(rtlCtx.primaryOriginalPage, 2);
      expect(rtlCtx.candidates.length, 2);
      // In RTL, rawIndices[0] renders visually right and rawIndices[1] visually left
      expect(rtlCtx.candidates[0].side, AttachmentSide.right);
      expect(rtlCtx.candidates[0].originalPage, 2);
      expect(rtlCtx.candidates[1].side, AttachmentSide.left);
      expect(rtlCtx.candidates[1].originalPage, 3);
    });

    test('连续滚动模式按视口可见重叠面积锚定主页并输出候选列表（不拼图）', () {
      final ctx = ReaderTimelineContext.buildFromState(
        sourceKey: 'ehentai',
        comicId: 'c3',
        comicTitleSnapshot: '条漫 C3',
        chapters: const ComicChapters({'ch1': '第1话'}),
        flatChapter1Based: 1,
        readingModeKey: 'continuousTopToBottom',
        isContinuous: true,
        isGalleryRtl: false,
        displayScreenIndex1Based: 1,
        visibleScreenRawIndices: const [
          [0],
          [1],
          [2],
          [3],
        ],
        images: const ['u0', 'u1', 'u2', 'u3'],
        continuousVisiblePositions: const [
          (screenIndex: 2, leadingEdge: -0.7, trailingEdge: 0.15), // overlap 0.15
          (screenIndex: 3, leadingEdge: 0.15, trailingEdge: 0.95), // overlap 0.80 -> anchor
          (screenIndex: 4, leadingEdge: 0.95, trailingEdge: 1.8), // overlap 0.05
        ],
      );

      expect(ctx.displayScreenIndex, 3);
      expect(ctx.primaryOriginalPage, 3);
      expect(ctx.candidates.map((e) => e.originalPage).toList(), [2, 3, 4]);
      expect(
        ctx.candidates.every((e) => e.side == AttachmentSide.single),
        isTrue,
      );
    });
  });

  group('ReaderPageImageExtractor 安全取图与反混淆守卫', () {
    const baseCtx = ReaderTimelineContext(
      sourceKey: 'ehentai',
      comicId: 'c10',
      comicTitleSnapshot: '测试漫画',
      cacheEid: 'ep1',
      readingMode: 'galleryLeftToRight',
      displayScreenIndex: 1,
      primaryOriginalPage: 5,
      candidates: [
        ReaderPageCandidate(
          rawImageIndex: 4,
          originalPage: 5,
          side: AttachmentSide.single,
          imageKey: 'https://example.com/p5.png',
          displayLabel: '第 5 页',
        ),
      ],
    );

    test('本地 file:// 原图直接读取字节且不请求网络', () async {
      final localFile = File(p.join(tempDir.path, 'local_p1.png'))
        ..writeAsBytesSync(_kValidPng);

      final localCtx = ReaderTimelineContext(
        sourceKey: 'local',
        comicId: 'l1',
        comicTitleSnapshot: '本地漫画',
        cacheEid: '0',
        readingMode: 'galleryLeftToRight',
        displayScreenIndex: 1,
        primaryOriginalPage: 1,
        candidates: [
          ReaderPageCandidate(
            rawImageIndex: 0,
            originalPage: 1,
            side: AttachmentSide.single,
            imageKey: 'file://${localFile.path}',
            displayLabel: '第 1 页',
          ),
        ],
      );

      final extractor = ReaderPageImageExtractor(
        readLocalBytes: (imageKey) {
          final path = imageKey.startsWith('file://')
              ? imageKey.substring(7)
              : imageKey;
          return SynchronousFuture<Uint8List?>(File(path).readAsBytesSync());
        },
        isCustomProcessingEnabled: () => false,
      );
      final res = await extractor.extractCandidateBytes(
        context: localCtx,
        candidate: localCtx.candidates.single,
      );
      expect(res.isSuccess, isTrue);
      expect(res.bytes, _kValidPng);
    });

    test('启用 processImage 时：成功还原返回处理后原图，失败时严格拦截绝不保存乱序原字节', () async {
      final scrambled = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);

      final okExtractor = ReaderPageImageExtractor(
        readDiskCacheBytes: (_) async => scrambled,
        isCustomProcessingEnabled: () => true,
        customProcessingScript: () => 'async function processImage(image) { return image; }',
        runCustomProcessing: ({
          required imageBytes,
          required cid,
          required eid,
          required page,
          required sourceKey,
          required script,
        }) async {
          expect(page, 5);
          expect(cid, 'c10');
          expect(eid, 'ep1');
          return _kValidPng;
        },
      );
      final okRes = await okExtractor.extractCandidateBytes(
        context: baseCtx,
        candidate: baseCtx.candidates.single,
      );
      expect(okRes.isSuccess, isTrue);
      expect(okRes.bytes, _kValidPng);

      final failExtractor = ReaderPageImageExtractor(
        readDiskCacheBytes: (_) async => _kValidPng,
        isCustomProcessingEnabled: () => true,
        customProcessingScript: () => 'async function processImage(image) { throw new Error("boom"); }',
        runCustomProcessing: ({
          required imageBytes,
          required cid,
          required eid,
          required page,
          required sourceKey,
          required script,
        }) async => throw StateError('js failed'),
      );
      final failRes = await failExtractor.extractCandidateBytes(
        context: baseCtx,
        candidate: baseCtx.candidates.single,
      );
      expect(failRes.isSuccess, isFalse);
      expect(failRes.status, PageImageExtractStatus.cannotSafelyDescramble);
      expect(failRes.bytes, isNull);
    });
  });

  group('Reader 统一记录浮窗联动、按需抓图与无法取图纯文字兜底', () {
    testWidgets('打开默认不附图，开启开关后抓图并支持双页切换，删图后仍保留 1-based 页码存为 moment', (tester) async {
      final p10Path = p.join(tempDir.path, 'p10.png');
      final p11Path = p.join(tempDir.path, 'p11.png');
      File(p10Path).writeAsBytesSync(_kValidPng);
      File(p11Path).writeAsBytesSync(_kValidPng);

      final rtCtx = ReaderTimelineContext(
        sourceKey: 'local',
        comicId: 'dual-1',
        comicTitleSnapshot: '双页测试漫',
        chapterId: 'ch1',
        chapterIndex: 1,
        chapterTitleSnapshot: '第一话',
        cacheEid: 'ch1',
        readingMode: 'galleryLeftToRight',
        displayScreenIndex: 5,
        primaryOriginalPage: 10,
        candidates: [
          ReaderPageCandidate(
            rawImageIndex: 9,
            originalPage: 10,
            side: AttachmentSide.left,
            imageKey: 'file://$p10Path',
            displayLabel: '左页 P10',
          ),
          ReaderPageCandidate(
            rawImageIndex: 10,
            originalPage: 11,
            side: AttachmentSide.right,
            imageKey: 'file://$p11Path',
            displayLabel: '右页 P11',
          ),
        ],
      );

      final extractor = ReaderPageImageExtractor(
        readLocalBytes: (imageKey) {
          final path = imageKey.startsWith('file://')
              ? imageKey.substring(7)
              : imageKey;
          return SynchronousFuture<Uint8List?>(File(path).readAsBytesSync());
        },
        isCustomProcessingEnabled: () => false,
      );

      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ReadingEntryEditorPage.show(
                    context,
                    manager: manager,
                    initialRecordType: ReadingRecordType.moment,
                    readerContext: rtCtx,
                    pageImageExtractor: extractor,
                  );
                },
                child: const Text('写记录'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('写记录'));
      await tester.pumpAndSettle();

      // 悬浮窗无冗余“类型：...”锁提示，且默认不自动附加当前页图片
      expect(find.byKey(const ValueKey('reading_entry_editor_dialog')), findsOneWidget);
      expect(find.text('类型：吐槽'), findsNothing);
      expect(find.text('类型：页面评价'), findsNothing);
      expect(find.text('第一话 · 第 10 页'), findsOneWidget);
      expect(find.text('附件 (0/10)'), findsOneWidget);

      // 主动开启「附加当前页原图」后抓取左页 P10 原图
      await tester.tap(find.byKey(const ValueKey('reader_attach_page_toggle')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('附件 (1/10)'), findsOneWidget);

      // 多选追加右页 P11（保留左页 P10，共 2 张）
      await tester.tap(find.byKey(const ValueKey('page_candidate_10')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(find.text('第一话 · 第 11 页'), findsOneWidget);
      expect(find.text('附件 (2/10)'), findsOneWidget);

      // 移除已附加的两张图片，仍完整保留 P11 与章节快照并以 moment 保存
      await tester.ensureVisible(
        find.byKey(const ValueKey('remove_attachment_0')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('remove_attachment_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('remove_attachment_0')));
      await tester.pumpAndSettle();
      expect(find.text('附件 (0/10)'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('entry_content_field')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('entry_content_field')),
        '这一格分镜太强了',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('save_entry_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save_entry_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final saved = manager
          .listEntries(const ReadingEntryQuery(recordType: ReadingRecordType.moment))
          .items
          .single;
      expect(saved.recordType, ReadingRecordType.moment);
      expect(saved.chapterIndex, 1);
      expect(saved.page, 11);
      expect(saved.attachments, isEmpty);
      expect(saved.content, '这一格分镜太强了');
    });

    testWidgets('主动开启抓图但无法安全反混淆时弹出非阻塞提示，并支持纯文字保存', (tester) async {
      const rtCtx = ReaderTimelineContext(
        sourceKey: 'picacg',
        comicId: 'scrambled-1',
        comicTitleSnapshot: '混淆测试漫',
        cacheEid: '0',
        readingMode: 'galleryLeftToRight',
        displayScreenIndex: 1,
        primaryOriginalPage: 4,
        candidates: [
          ReaderPageCandidate(
            rawImageIndex: 3,
            originalPage: 4,
            side: AttachmentSide.single,
            imageKey: 'https://example.com/4.jpg',
            displayLabel: '第 4 页',
          ),
        ],
      );

      final blockedExtractor = ReaderPageImageExtractor(
        readDiskCacheBytes: (_) async => _kValidPng,
        isCustomProcessingEnabled: () => true,
        customProcessingScript: () => 'async function processImage(image) { return image; }',
        runCustomProcessing: ({
          required imageBytes,
          required cid,
          required eid,
          required page,
          required sourceKey,
          required script,
        }) async => null,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ReadingEntryEditorPage.show(
                    context,
                    manager: manager,
                    initialRecordType: ReadingRecordType.moment,
                    readerContext: rtCtx,
                    pageImageExtractor: blockedExtractor,
                  );
                },
                child: const Text('写记录'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('写记录'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page_capture_warning_banner')), findsNothing);

      // 用户开启附图开关才尝试抓图并展示警告
      await tester.tap(find.byKey(const ValueKey('reader_attach_page_toggle')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('page_capture_warning_banner')),
        findsOneWidget,
      );
      expect(find.text('附件 (0/10)'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('entry_content_field')),
        '仅文字记录第4页观感',
      );
      await tester.tap(find.byKey(const ValueKey('save_entry_button')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      final saved = manager
          .listEntries(const ReadingEntryQuery(recordType: ReadingRecordType.moment))
          .items
          .single;
      expect(saved.recordType, ReadingRecordType.moment);
      expect(saved.page, 4);
      expect(saved.attachments, isEmpty);
      expect(saved.content, '仅文字记录第4页观感');
    });
  });

  group('Reader 响应式工具栏与原有抓图按钮隔离测试', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('rt_reader_bar_');
      AppTranslation.translations = {};
      App.dataPath = p.join(tempDir.path, 'data');
      App.cachePath = p.join(tempDir.path, 'cache');
      Directory(App.dataPath).createSync(recursive: true);
      Directory(App.cachePath).createSync(recursive: true);
      appdata.settings['eventsEnabled'] = false;
      appdata.settings['enablePageAnimation'] = false;
      await HistoryManager().init();
      HistoryManager().clearHistory();
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
    });

    tearDownAll(() {
      ComicSourceManager().remove('rt_reader_src');
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets(
      '宽屏与 380px 窄屏均保留 Icons.wallpaper，窄屏收纳记录菜单且无溢出',
      (tester) async {
        final source = ComicSource(
          'Reader UI Source',
          'rt_reader_src',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          null,
          null,
          (cid, eid) async {
            final img = File('assets/app_icon.png').absolute.path;
            return Res(['file://$img', 'file://$img', 'file://$img']);
          },
          null,
          null,
          'rt_reader.js',
          'https://example.com',
          '1.0',
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          false,
          false,
          null,
          null,
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove('rt_reader_src'));

        final history = History.fromMap({
          'type': ComicType.fromKey('rt_reader_src').value,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': '测试作品',
          'subtitle': '作者',
          'cover': 'https://example.com/c.png',
          'ep': 1,
          'page': 1,
          'id': 'rt_reader_cid',
          'readEpisode': ['1'],
          'max_page': 3,
        });

        Widget buildReaderApp() {
          return MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                type: ComicType.fromKey('rt_reader_src'),
                cid: 'rt_reader_cid',
                name: '测试作品',
                chapters: const ComicChapters({'c1': '第1话'}),
                history: history,
                initialChapter: 1,
                initialPage: 1,
                author: '作者',
                tags: const [],
              ),
            ),
          );
        }

        // 1. 宽屏（900x700）
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(buildReaderApp());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // 打开阅读器工具栏
        final scaffoldState = tester.state(find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_ReaderScaffold',
        )) as dynamic;
        scaffoldState.openOrClose();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byIcon(Icons.wallpaper), findsOneWidget);
        expect(
          find.byKey(const ValueKey('reader_top_timeline_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reader_bottom_record_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reader_bottom_records_menu_button')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        // 2. 窄屏 / 半屏双栏（380x700）：直接显示底部「写记录」按钮，不再渲染窄屏折叠菜单
        tester.view.physicalSize = const Size(380, 700);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byIcon(Icons.wallpaper), findsOneWidget);
        expect(
          find.byKey(const ValueKey('reader_top_timeline_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reader_bottom_record_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reader_bottom_records_menu_button')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('narrow_menu_record')), findsNothing);
        expect(
          find.byKey(const ValueKey('narrow_menu_comic_timeline')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) => WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: SizedBox()),
          ),
        );
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets(
      'Reader 悬浮写记录窗支持评分且点 × 清除绑定进度，同时保留抓图附件 sourcePage',
      (tester) async {
        final rtCtx = ReaderTimelineContext(
          sourceKey: 'reader_src',
          comicId: 'reader_c_rating',
          comicTitleSnapshot: '阅读器评分进度测试漫',
          chapterIndex: 2,
          chapterTitleSnapshot: '第二话',
          cacheEid: 'ch2',
          readingMode: 'galleryLeftToRight',
          displayScreenIndex: 4,
          primaryOriginalPage: 7,
          candidates: const [
            ReaderPageCandidate(
              rawImageIndex: 6,
              originalPage: 7,
              side: AttachmentSide.single,
              imageKey: 'file:///reader_page_7.png',
              displayLabel: 'P7',
            ),
          ],
        );

        final extractor = ReaderPageImageExtractor(
          readLocalBytes: (_) => SynchronousFuture<Uint8List?>(_kValidPng),
          isCustomProcessingEnabled: () => false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    ReadingEntryEditorPage.show(
                      context,
                      manager: manager,
                      readerContext: rtCtx,
                      pageImageExtractor: extractor,
                    );
                  },
                  child: const Text('阅读器写记录'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('阅读器写记录'));
        await tester.pumpAndSettle();

        // Reader 内同时显示星级评分与可选进度条
        expect(find.byType(ReviewStarRatingInput), findsOneWidget);
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsOneWidget);

        // 1. 开启当前页抓图
        await tester.tap(find.byKey(const ValueKey('reader_attach_page_toggle')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('附件 (1/10)'), findsOneWidget);

        // 2. 点击 × 清除记录自身进度，再选中 4 星保存
        await tester.tap(find.byKey(const ValueKey('clear_progress_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('review_star_4')));
        await tester.pump();
        await tester.ensureVisible(
          find.byKey(const ValueKey('save_entry_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final saved = manager
            .listEntries(
              const ReadingEntryQuery(
                sourceKey: 'reader_src',
                comicId: 'reader_c_rating',
              ),
            )
            .items
            .single;
        expect(saved.recordType, ReadingRecordType.moment);
        expect(saved.rating, 4);
        expect(saved.chapterIndex, isNull);
        expect(saved.chapterTitleSnapshot, isNull);
        expect(saved.page, isNull);
        expect(saved.attachments.length, 1);
        expect(saved.attachments.single.sourcePage, 7);
      },
    );
  });
}
