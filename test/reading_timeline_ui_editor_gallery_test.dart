import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/reading_timeline/attachment_storage_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/widgets/attachment_gallery.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';

/// Synchronous dart:io adapter for deterministic FakeAsync widget tests.
class _SyncTestTimelineFileSystem extends IoTimelineFileSystem {
  const _SyncTestTimelineFileSystem();

  @override
  Future<void> ensureDirectory(String path) {
    final dir = Directory(path);
    if (!isDirectorySync(path)) {
      dir.createSync(recursive: true);
    }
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
    final bytes = File(srcPath).readAsBytesSync();
    File(destPath).writeAsBytesSync(bytes, flush: true);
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

Uint8List _encodeTestPng(int width, int height) {
  final rawRows = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    rawRows.addByte(0); // filter type 0
    for (var x = 0; x < width; x++) {
      rawRows.add([0x20, 0x80, 0xE0, 0xFF]);
    }
  }
  final compressed = zlib.encode(rawRows.toBytes());

  int crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final b in data) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  List<int> chunk(String type, List<int> data) {
    final bd = ByteData(8 + data.length + 4);
    bd.setUint32(0, data.length, Endian.big);
    final typeBytes = type.codeUnits;
    for (var i = 0; i < 4; i++) {
      bd.setUint8(4 + i, typeBytes[i]);
    }
    for (var i = 0; i < data.length; i++) {
      bd.setUint8(8 + i, data[i]);
    }
    final crcInput = <int>[...typeBytes, ...data];
    bd.setUint32(8 + data.length, crc32(crcInput), Endian.big);
    return bd.buffer.asUint8List();
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width, Endian.big)
    ..setUint32(4, height, Endian.big)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 6) // RGBA
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);

  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ...chunk('IHDR', ihdr.buffer.asUint8List()),
    ...chunk('IDAT', compressed),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  late Directory tempDir;
  late Directory sampleImgDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_ui_editor_test_');
    sampleImgDir = Directory(p.join(tempDir.path, 'samples'))..createSync();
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

  String writeSamplePng(String name, {int width = 10, int height = 10}) {
    final path = p.join(sampleImgDir.path, name);
    File(path).writeAsBytesSync(_encodeTestPng(width, height));
    return path;
  }

  group('ReviewStarRatingInput & EntryEditorPage & Gallery', () {
    testWidgets('ReviewStarRatingInput 支持 1-5 星选择与取消归 null（不用 0）', (tester) async {
      int? currentRating;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ReviewStarRatingInput(
                value: currentRating,
                onChanged: (next) => setState(() => currentRating = next),
              ),
            ),
          ),
        ),
      );

      expect(find.text('未评分'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('review_star_4')));
      await tester.pump();
      expect(currentRating, 4);
      expect(find.text('4 / 5'), findsOneWidget);

      // Tapping same star resets to null
      await tester.tap(find.byKey(const ValueKey('review_star_4')));
      await tester.pump();
      expect(currentRating, isNull);
      expect(find.text('未评分'), findsOneWidget);

      // Select star 2 and tap clear button -> resets to null
      await tester.tap(find.byKey(const ValueKey('review_star_2')));
      await tester.pump();
      expect(currentRating, 2);
      await tester.tap(find.byKey(const ValueKey('clear_review_rating_button')));
      await tester.pump();
      expect(currentRating, isNull);
    });

    testWidgets(
      'Review 仅打星可保存，校验失败保留草稿与临时文件，取消退出仅清理 staging',
      (tester) async {
        late ReadingEntry existing;
        await tester.runAsync(() async {
          existing = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '已提交的旧记录',
              attachments: [
                await manager.stageImageFile(
                  sessionId: manager.beginStagingSession('seed'),
                  sourceFilePath: writeSamplePng('committed.png'),
                  sourceType: AttachmentSourceType.localPick,
                ),
              ],
            ),
          );
        });
        final committedPath = manager.storage.resolveSafeMediaPath(
          existing.attachments.single.relativePath,
        );
        expect(File(committedPath).existsSync(), isTrue);

        // 1. Create rating-only Review (after validation failure on empty payload)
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
                          initialRecordType: ReadingRecordType.review,
                          initialComicContext: const ComicChapterContext(
                            sourceKey: 'ehentai',
                            comicId: 'c1',
                            comicTitleSnapshot: '作品 C1',
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('打开评价编辑器'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开评价编辑器'));
        await tester.pumpAndSettle();

        // Attempt empty submit -> shows error banner & stays on editor
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_error_banner')), findsOneWidget);
        expect(find.byKey(const ValueKey('save_entry_button')), findsOneWidget);

        // Select 5 stars and save without text -> succeeds!
        await tester.tap(find.byKey(const ValueKey('review_star_5')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final reviews = manager.listEntries(
          const ReadingEntryQuery(
            recordType: ReadingRecordType.moment,
            sourceKey: 'ehentai',
            comicId: 'c1',
          ),
        );
        expect(reviews.totalCount, 1);
        expect(reviews.items.single.rating, 5);

        // 2. Open editor with staged image and discard via back -> staging cleared, committed untouched!
        final stageSample = writeSamplePng('draft_discard.png');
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
                          pickImagePathsOverride: () async => [stageSample],
                        ),
                      ),
                    );
                  },
                  child: const Text('打开编辑器'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开编辑器'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('附件 (1/10)'), findsOneWidget);

        final stagingDir = Directory(
          p.join(
            manager.storage.mediaRootPath,
            AttachmentStorageManager.stagingDirName,
          ),
        );
        expect(
          stagingDir.listSync(recursive: true).whereType<File>().isNotEmpty,
          isTrue,
        );

        // Navigate back (discard) triggers unsaved confirmation dialog; confirming cleans staging
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_discard_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          stagingDir.listSync(recursive: true).whereType<File>(),
          isEmpty,
        );
        expect(File(committedPath).existsSync(), isTrue);
      },
    );

    testWidgets(
      '编辑 PageNote 保留旧附件 ID 与创建时间，10 张图上限禁用添加按钮',
      (tester) async {
        final initImg = writeSamplePng('p1.png');
        late ReadingEntry pageNote;
        await tester.runAsync(() async {
          pageNote = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.pageNote,
              content: '原始页评',
              comicContext: const ComicChapterContext(
                sourceKey: 'picacg',
                comicId: 'pcomic',
                chapterIndex: 1,
                page: 12,
              ),
              attachments: [
                await manager.stageImageFile(
                  sessionId: manager.beginStagingSession('pnote'),
                  sourceFilePath: initImg,
                  sourceType: AttachmentSourceType.readerPage,
                  sourcePage: 12,
                ),
              ],
            ),
            now: DateTime.utc(2026, 2, 1, 10, 0),
          );
        });

        final extra9 = List.generate(
          10,
          (i) => writeSamplePng('extra_$i.png'),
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
                          existingEntry: pageNote,
                          pickImagePathsOverride: () async => extra9,
                        ),
                      ),
                    );
                  },
                  child: const Text('打开编辑页'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开编辑页'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('编辑记录'), findsOneWidget);
        expect(find.text('类型：页面评价'), findsNothing);
        expect(find.text('第 1 话 · 第 12 页'), findsOneWidget);
        expect(find.byType(ReviewStarRatingInput), findsOneWidget);

        // Pick 10 images when 1 already exists -> truncates to 9 (total 10), disables button
        await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        expect(find.text('附件 (10/10)'), findsOneWidget);
        expect(find.text('已达上限'), findsOneWidget);
        final addBtn = tester.widget<OutlinedButton>(
          find.byKey(const ValueKey('add_attachment_button')),
        );
        expect(addBtn.onPressed, isNull);

        // Remove 1 image -> button re-enabled (9 / 10)
        await tester.ensureVisible(
          find.byKey(const ValueKey('remove_attachment_9')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('remove_attachment_9')));
        await tester.pumpAndSettle();
        expect(find.text('附件 (9/10)'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const ValueKey('entry_content_field')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '编辑后的页评',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('save_entry_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        final updated = manager.getEntry(pageNote.entryId)!;
        expect(updated.recordType, ReadingRecordType.pageNote);
        expect(updated.content, '编辑后的页评');
        expect(updated.attachments.length, 9);
        expect(
          updated.attachments.first.attachmentId,
          pageNote.attachments.first.attachmentId,
        );
        expect(
          updated.attachments.first.createdAt,
          pageNote.attachments.first.createdAt,
        );
      },
    );

    testWidgets(
      '单图展示、极长图提示与点击全屏 Viewer 切换（普通图 PhotoView vs 长图 SingleChildScrollView）',
      (tester) async {
        final normalPath = writeSamplePng('normal.png', width: 20, height: 20);
        final longPath = writeSamplePng('long.png', width: 10, height: 30);

        final normalItem = TimelineMediaItem(
          id: 'normal-1',
          resolvedAbsPath: normalPath,
          width: 20,
          height: 20,
          mimeType: 'image/png',
        );
        final longItem = TimelineMediaItem(
          id: 'long-1',
          resolvedAbsPath: longPath,
          width: 10,
          height: 30,
          mimeType: 'image/png',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TimelineAttachmentPreview(
                  items: [longItem],
                  onImageTap: (idx) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TimelinePhotoViewerPage(
                          items: [longItem, normalItem],
                          initialIndex: idx,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('长图 · 点击查看完整图片'), findsOneWidget);

        // Open fullscreen viewer on extreme long image (index 0)
        await tester.tap(find.byKey(const ValueKey('attachment_card_long-1')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('long_strip_interactive_viewer')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('long_strip_scroll_view')),
          findsOneWidget,
        );

        // Go to next image (normal image) -> uses PhotoView
        await tester.tap(find.byTooltip('下一张'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('photo_view_normal-1')), findsOneWidget);
      },
    );

    testWidgets(
      '宽屏悬浮编辑窗限宽居中内部滚动，窄屏底部弹窗无溢出且点击遮罩触发未保存防误丢并清理 staging',
      (tester) async {
        final pickImg = writeSamplePng('modal_pick.png');

        // 1. 宽屏（900x700）打开悬浮窗 Dialog，验证居中、限宽 <= 540、限高 <= 80%
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      ReadingEntryEditorPage.show(
                        context,
                        manager: manager,
                        initialRecordType: ReadingRecordType.moment,
                        initialComicContext: ComicChapterContext.empty,
                        pickImagePathsOverride: () async => [pickImg],
                      );
                    },
                    child: const Text('打开悬浮窗'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开悬浮窗'));
        await tester.pumpAndSettle();

        final dialogFinder = find.byKey(
          const ValueKey('reading_entry_editor_dialog'),
        );
        expect(dialogFinder, findsOneWidget);
        expect(find.text('写记录'), findsOneWidget);
        expect(find.byType(ReviewStarRatingInput), findsNothing);
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsNothing);
        final dialogRect = tester.getRect(
          find.descendant(
            of: dialogFinder,
            matching: find.byType(ConstrainedBox),
          ).first,
        );
        expect(dialogRect.width, lessThanOrEqualTo(540.0 + 0.1));
        expect(dialogRect.height, lessThanOrEqualTo(700.0 * 0.8 + 0.1));
        expect(tester.takeException(), isNull);

        // 空白表单点击遮罩可直接关闭
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(dialogFinder, findsNothing);

        // 2. 窄屏（360x640）打开底部弹窗
        tester.view.physicalSize = const Size(360, 640);
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开悬浮窗'));
        await tester.pumpAndSettle();

        final sheetFinder = find.byKey(
          const ValueKey('reading_entry_editor_sheet'),
        );
        expect(sheetFinder, findsOneWidget);
        expect(tester.takeException(), isNull);

        // 输入文字并挑图（写入 staging）
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '未保存草稿内容',
        );
        await tester.tap(find.byKey(const ValueKey('add_attachment_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final stagingDir = Directory(
          p.join(
            manager.storage.mediaRootPath,
            AttachmentStorageManager.stagingDirName,
          ),
        );
        expect(
          stagingDir.listSync(recursive: true).whereType<File>().isNotEmpty,
          isTrue,
        );

        // 点击遮罩应弹出放弃确认，不可直接关闭丢失
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_discard_dialog')), findsOneWidget);

        // 选择「继续编辑」保留弹窗与 staging
        await tester.tap(find.byKey(const ValueKey('editor_discard_cancel')));
        await tester.pumpAndSettle();
        expect(sheetFinder, findsOneWidget);
        expect(
          stagingDir.listSync(recursive: true).whereType<File>().isNotEmpty,
          isTrue,
        );

        // 再次点击关闭按钮并确认「放弃」，关闭且清理 staging
        await tester.tap(find.byKey(const ValueKey('editor_close_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(sheetFinder, findsNothing);
        expect(
          stagingDir.listSync(recursive: true).whereType<File>(),
          isEmpty,
        );
      },
    );

    testWidgets(
      '历史兼容：编辑旧 moment 与移除图片后的旧 pageNote 均严格保留原 recordType 与 createdAt',
      (tester) async {
        final p1 = writeSamplePng('hist_p1.png');
        final momentAt = DateTime.utc(2026, 1, 10, 8, 30);
        final pageNoteAt = DateTime.utc(2026, 1, 11, 9, 45);
        late ReadingEntry oldMoment;
        late ReadingEntry oldPageNote;

        await tester.runAsync(() async {
          oldMoment = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '旧吐槽内容',
              comicContext: ComicChapterContext(
                sourceKey: 'picacg',
                comicId: 'hist-comic',
                comicTitleSnapshot: '历史测试漫',
              ),
            ),
            now: momentAt,
          );
          oldPageNote = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.pageNote,
              content: '旧页评内容',
              comicContext: const ComicChapterContext(
                sourceKey: 'picacg',
                comicId: 'hist-comic',
                comicTitleSnapshot: '历史测试漫',
                chapterIndex: 3,
                page: 15,
              ),
              attachments: [
                await manager.stageImageFile(
                  sessionId: manager.beginStagingSession('hist'),
                  sourceFilePath: p1,
                  sourceType: AttachmentSourceType.readerPage,
                  sourcePage: 15,
                ),
              ],
            ),
            now: pageNoteAt,
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    ElevatedButton(
                      onPressed: () => ReadingEntryEditorPage.show(
                        context,
                        manager: manager,
                        existingEntry: oldMoment,
                      ),
                      child: const Text('编旧Moment'),
                    ),
                    ElevatedButton(
                      onPressed: () => ReadingEntryEditorPage.show(
                        context,
                        manager: manager,
                        existingEntry: oldPageNote,
                      ),
                      child: const Text('编旧PageNote'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // 1. 编辑旧 moment
        await tester.tap(find.text('编旧Moment'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '更新后吐槽',
        );
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final updatedMoment = manager.getEntry(oldMoment.entryId)!;
        expect(updatedMoment.recordType, ReadingRecordType.moment);
        expect(updatedMoment.createdAt, momentAt);
        expect(updatedMoment.content, '更新后吐槽');

        // 2. 编辑旧 pageNote 并移除唯一图片，保存后仍保持 pageNote、第 3 话第 15 页及原 createdAt
        await tester.tap(find.text('编旧PageNote'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('remove_attachment_0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('remove_attachment_0')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('entry_content_field')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '删图后的旧页评',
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

        final updatedPageNote = manager.getEntry(oldPageNote.entryId)!;
        expect(updatedPageNote.recordType, ReadingRecordType.pageNote);
        expect(updatedPageNote.createdAt, pageNoteAt);
        expect(updatedPageNote.chapterIndex, 3);
        expect(updatedPageNote.page, 15);
        expect(updatedPageNote.attachments, isEmpty);
        expect(updatedPageNote.content, '删图后的旧页评');
      },
    );

    testWidgets(
      'Phase 3A: 可选阅读进度一键移除(clear_progress_button)、取消/失败保护与附件 sourcePage/sourceSide 保留',
      (tester) async {
        final samplePath = writeSamplePng('progress_clear_keep_src.png');
        late ReadingEntry original;
        await tester.runAsync(() async {
          original = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.pageNote,
              rating: 3,
              content: '带进度的页评',
              comicContext: const ComicChapterContext(
                sourceKey: 'ehentai',
                comicId: 'c_prog',
                comicTitleSnapshot: '进度测试漫',
                chapterIndex: 2,
                chapterTitleSnapshot: '第 2 话',
                page: 9,
              ),
              attachments: [
                await manager.stageImageFile(
                  sessionId: manager.beginStagingSession('seed_prog'),
                  sourceFilePath: samplePath,
                  sourceType: AttachmentSourceType.readerPage,
                  sourcePage: 9,
                  sourceSide: AttachmentSide.left,
                ),
              ],
            ),
          );
        });
        final existingFilePath = manager.storage.resolveSafeMediaPath(
          original.attachments.single.relativePath,
        );
        expect(File(existingFilePath).existsSync(), isTrue);

        Future<void> pumpHost() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () {
                      final latest = manager.getEntry(original.entryId)!;
                      ReadingEntryEditorPage.show(
                        context,
                        manager: manager,
                        existingEntry: latest,
                      );
                    },
                    child: const Text('打开编辑'),
                  ),
                ),
              ),
            ),
          );
        }

        // 1. 打开后不点 ×，仅改正文并保存 -> 保持 KeepReadingProgress，进度完好
        await pumpHost();
        await tester.tap(find.text('打开编辑'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsOneWidget);
        expect(find.byKey(const ValueKey('clear_progress_button')), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '不移除进度改文案',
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

        final kept = manager.getEntry(original.entryId)!;
        expect(kept.chapterIndex, 2);
        expect(kept.chapterTitleSnapshot, '第 2 话');
        expect(kept.page, 9);
        expect(kept.rating, 3);

        // 2. 点击 clear_progress_button -> 标记 dirty；放弃修改后数据库进度仍保持不变
        await tester.tap(find.text('打开编辑'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('clear_progress_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsNothing);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_discard_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
        await tester.pumpAndSettle();

        final afterDiscard = manager.getEntry(original.entryId)!;
        expect(afterDiscard.chapterIndex, 2);
        expect(afterDiscard.page, 9);
        expect(File(existingFilePath).existsSync(), isTrue);

        // 3. 再次点击 clear_progress_button 后保存失败 -> 回滚保护，数据库进度与旧附件完整保留
        await tester.tap(find.text('打开编辑'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('clear_progress_button')));
        await tester.pumpAndSettle();

        manager.beforeCommitHook = (_) {
          throw StateError('simulated commit error');
        };
        await tester.ensureVisible(
          find.byKey(const ValueKey('save_entry_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_error_banner')), findsOneWidget);
        final afterFail = manager.getEntry(original.entryId)!;
        expect(afterFail.chapterIndex, 2);
        expect(afterFail.page, 9);
        expect(File(existingFilePath).existsSync(), isTrue);

        // 4. 恢复正常后保存 -> ClearReadingProgress 清空记录进度，但附件 sourcePage/sourceSide 与文件完好
        manager.beforeCommitHook = null;
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final cleared = manager.getEntry(original.entryId)!;
        expect(cleared.recordType, ReadingRecordType.pageNote);
        expect(cleared.chapterIndex, isNull);
        expect(cleared.chapterTitleSnapshot, isNull);
        expect(cleared.page, isNull);
        expect(cleared.attachments.length, 1);
        expect(cleared.attachments.single.sourcePage, 9);
        expect(cleared.attachments.single.sourceSide, AttachmentSide.left);
        expect(File(existingFilePath).existsSync(), isTrue);

        // 5. 再次打开无进度记录，不展示进度 chip，保存后仍保持无进度
        await tester.tap(find.text('打开编辑'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('editor_progress_chip')), findsNothing);
        await tester.ensureVisible(
          find.byKey(const ValueKey('save_entry_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save_entry_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final stillCleared = manager.getEntry(original.entryId)!;
        expect(stillCleared.chapterIndex, isNull);
        expect(stillCleared.page, isNull);
      },
    );

    testWidgets(
      'Phase 3A: 绑定作品的新建记录展示评分并支持仅评分保存为 moment',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    ReadingEntryEditorPage.show(
                      context,
                      manager: manager,
                      initialComicContext: const ComicChapterContext(
                        sourceKey: 'ehentai',
                        comicId: 'c_rating_only',
                        comicTitleSnapshot: '通用评分漫',
                      ),
                    );
                  },
                  child: const Text('写作品记录'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('写作品记录'));
        await tester.pumpAndSettle();

        expect(find.text('写记录'), findsOneWidget);
        expect(find.byType(ReviewStarRatingInput), findsOneWidget);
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

        final created = manager
            .listEntries(
              const ReadingEntryQuery(
                sourceKey: 'ehentai',
                comicId: 'c_rating_only',
              ),
            )
            .items
            .single;
        expect(created.recordType, ReadingRecordType.moment);
        expect(created.rating, 4);
        expect(created.content, '');
      },
    );
  });
}
