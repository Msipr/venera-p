import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/reading_timeline/widgets/entry_meta_badges.dart';
import 'package:venera/pages/reading_timeline/widgets/star_rating_bar.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_composer_trigger.dart';
import 'package:venera/utils/translations.dart';

ComicSource _buildDualPaneTestSource({required String key}) {
  return ComicSource(
    'DualPane Test Source',
    key,
    null,
    null,
    null,
    null,
    const [],
    null,
    null,
    (id) async => Res.error('stub'),
    null,
    null,
    null,
    null,
    '$key.js',
    'https://example.com',
    '1.0',
    (id, ep, page, replyTo) async => Res<List<Comment>>(const []),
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
}

void main() {
  late Directory appDir;
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUpAll(() {
    appDir = Directory.systemTemp.createTempSync('rt_dual_pane_app_');
    AppTranslation.translations = {};
    App.dataPath = p.join(appDir.path, 'data');
    App.cachePath = p.join(appDir.path, 'cache');
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    appdata.settings['eventsEnabled'] = false;
  });

  tearDownAll(() {
    if (appDir.existsSync()) {
      appDir.deleteSync(recursive: true);
    }
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_dual_pane_test_');
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempDir.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempDir.path, 'reading_timeline_media'),
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 3A: 双栏面板局部交互与几何边界测试', () {
    testWidgets(
      '左右双栏各自弹窗（编辑器、放弃确认框）严格限制在触发面板矩形内且支持双侧同时打开并保持状态隔离',
      (tester) async {
        const leftWidth = 380.0;
        const rightWidth = 620.0;
        tester.view.physicalSize = const Size(leftWidth + rightWidth, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final leftNavKey = GlobalKey<NavigatorState>();
        final rightNavKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Row(
              children: [
                SizedBox(
                  width: leftWidth,
                  height: 760,
                  child: PaneScope(
                    pane: QuickNavPane.left,
                    child: Navigator(
                      key: leftNavKey,
                      onGenerateRoute: (_) => MaterialPageRoute(
                        builder: (_) => Scaffold(
                          body: RecordsHubPage(
                            manager: manager,
                            eventsViewBuilder: (_) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: rightWidth,
                  height: 760,
                  child: PaneScope(
                    pane: QuickNavPane.right,
                    child: Navigator(
                      key: rightNavKey,
                      onGenerateRoute: (_) => MaterialPageRoute(
                        builder: (_) => ComicTimelinePage(
                          sourceKey: 'dp_src',
                          comicId: 'dp_c1',
                          comicTitleSnapshot: '双栏右面板测试漫画标题非常长需要单行省略验证',
                          manager: manager,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. 左面板（380px）点击写记录 -> 仅在左面板渲染，右边界 <= leftWidth
        await tester.tap(find.byKey(const ValueKey('hub_write_moment_button')));
        await tester.pumpAndSettle();

        final leftSheetRect = tester.getRect(
          find.byKey(const ValueKey('reading_entry_editor_sheet')),
        );
        expect(leftSheetRect.left, greaterThanOrEqualTo(0.0));
        expect(leftSheetRect.right, lessThanOrEqualTo(leftWidth + 0.1));
        expect(tester.takeException(), isNull);

        // 左面板输入未保存草稿，右面板同时打开悬浮编辑窗（620px -> dialog）
        await tester.enterText(
          find.byKey(const ValueKey('entry_content_field')),
          '左面板未保存草稿',
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('comic_timeline_write_button')));
        await tester.pumpAndSettle();

        // 两侧编辑器同时存在，且右面板弹窗严格位于 [leftWidth, leftWidth + rightWidth] 内
        expect(
          find.byKey(const ValueKey('reading_entry_editor_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reading_entry_editor_dialog')),
          findsOneWidget,
        );
        final rightDialogRect = tester.getRect(
          find.byKey(const ValueKey('reading_entry_editor_dialog')),
        );
        expect(rightDialogRect.left, greaterThanOrEqualTo(leftWidth - 0.1));
        expect(
          rightDialogRect.right,
          lessThanOrEqualTo(leftWidth + rightWidth + 0.1),
        );
        expect(tester.takeException(), isNull);

        // 在右面板输入并保存，左面板未保存草稿必须原样保留！
        final rightContentField = find.descendant(
          of: find.byKey(const ValueKey('reading_entry_editor_dialog')),
          matching: find.byKey(const ValueKey('entry_content_field')),
        );
        await tester.enterText(rightContentField, '右面板已保存内容');
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('reading_entry_editor_dialog')),
            matching: find.byKey(const ValueKey('save_entry_button')),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('reading_entry_editor_dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('reading_entry_editor_sheet')),
          findsOneWidget,
        );
        expect(find.text('左面板未保存草稿'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ComicTimelinePage),
            matching: find.text('右面板已保存内容'),
          ),
          findsOneWidget,
        );

        // 左面板点击「放弃」按钮 -> 弹出 editor_discard_dialog，严格位于左面板内
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('reading_entry_editor_sheet')),
            matching: find.byKey(const ValueKey('editor_close_button')),
          ),
        );
        await tester.pumpAndSettle();

        final discardDialogRect = tester.getRect(
          find.byKey(const ValueKey('editor_discard_dialog')),
        );
        expect(discardDialogRect.left, greaterThanOrEqualTo(0.0));
        expect(discardDialogRect.right, lessThanOrEqualTo(leftWidth + 0.1));

        // 确认放弃 -> 左面板关闭且未写入左面板草稿，右面板记录仍完好
        await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reading_entry_editor_sheet')),
          findsNothing,
        );
        expect(manager.listEntries(const ReadingEntryQuery()).totalCount, 1);
        expect(
          find.descendant(
            of: find.byType(ComicTimelinePage),
            matching: find.text('右面板已保存内容'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '双栏内点击作品标题与章节回跳仅在触发面板局部 Navigator 完成，且左右「我的记录/源评论」切换互不干扰',
      (tester) async {
        const leftWidth = 440.0;
        const rightWidth = 560.0;
        tester.view.physicalSize = const Size(leftWidth + rightWidth, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final src = _buildDualPaneTestSource(key: 'dp_nav_src');
        ComicSourceManager().add(src);
        addTearDown(() => ComicSourceManager().remove('dp_nav_src'));

        late ReadingEntry seeded;
        await tester.runAsync(() async {
          seeded = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 5,
              content: '双栏跳转隔离记录',
              comicContext: ComicChapterContext(
                sourceKey: 'dp_nav_src',
                comicId: 'dp_c2',
                comicTitleSnapshot: '双栏导航测试作品',
                chapterIndex: 2,
                chapterTitleSnapshot: '第2话',
                page: 6,
              ),
            ),
          );
        });

        final details = ComicDetails.fromJson({
          'title': '双栏导航测试作品',
          'sourceKey': 'dp_nav_src',
          'comicId': 'dp_c2',
          'cover': 'https://example.com/c.png',
          'tags': <String, dynamic>{},
          'chapters': {'c1': '第1话', 'c2': '第2话'},
        });

        final leftNavKey = GlobalKey<NavigatorState>();
        final rightNavKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            home: Row(
              children: [
                SizedBox(
                  width: leftWidth,
                  height: 760,
                  child: PaneScope(
                    pane: QuickNavPane.left,
                    child: Navigator(
                      key: leftNavKey,
                      onGenerateRoute: (_) => MaterialPageRoute(
                        builder: (_) => Scaffold(
                          body: ReadingTimelineView(
                            manager: manager,
                            showComicHeaderOnCards: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: rightWidth,
                  height: 760,
                  child: PaneScope(
                    pane: QuickNavPane.right,
                    child: Navigator(
                      key: rightNavKey,
                      onGenerateRoute: (_) => MaterialPageRoute(
                        builder: (_) => ComicUnifiedCommentsPage(
                          data: details,
                          source: src,
                          initialTab: 'mine',
                          manager: manager,
                          sourceCommentsBuilder: (_) =>
                              const Center(child: Text('Right Source Tab Stub')),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. 右面板切换「源评论」，左面板列表保持原样
        await tester.tap(find.text('源评论'));
        await tester.pumpAndSettle();
        expect(find.text('Right Source Tab Stub'), findsOneWidget);
        expect(leftNavKey.currentState!.canPop(), isFalse);

        // 2. 左面板点击作品标题 -> 仅在左面板 push ComicTimelinePage，右面板仍停留在「源评论」
        await tester.tap(
          find.byKey(ValueKey('comic_header_${seeded.entryId}')),
        );
        await tester.pumpAndSettle();
        expect(leftNavKey.currentState!.canPop(), isTrue);
        expect(rightNavKey.currentState!.canPop(), isFalse);
        expect(find.text('Right Source Tab Stub'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('open_comic_detail_button')),
          findsOneWidget,
        );

        // 3. 左面板点击章节回跳 -> 仅在左面板 push ReaderWithLoading（不越界覆盖右面板）
        await tester.tap(
          find.descendant(
            of: find.byType(ComicTimelinePage),
            matching: find.byKey(ValueKey('jump_reader_${seeded.entryId}')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Right Source Tab Stub'), findsOneWidget);
        final readerRect = tester.getRect(find.byType(ReaderWithLoading));
        expect(readerRect.left, greaterThanOrEqualTo(0.0));
        expect(readerRect.right, lessThanOrEqualTo(leftWidth + 0.1));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'X 式轻量触发框不含真实 TextField，点击预览卡触发框弹出悬浮写记录窗，且空状态无重复写记录按钮',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var openedUnified = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ComicTimelinePreviewCard(
                    sourceKey: 'x_src',
                    comicId: 'x_c1',
                    comicTitleSnapshot: '轻量触发框作品',
                    manager: manager,
                    onTap: () => openedUnified = true,
                  ),
                  Expanded(
                    child: ReadingTimelineView(
                      manager: manager,
                      showComicHeaderOnCards: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. 预览卡无伪输入框与真实 TextField，仅提供独立「撰写」按钮，且空状态无第二个写记录按钮
        expect(find.byType(TimelineComposerTrigger), findsNothing);
        expect(find.byKey(const ValueKey('comic_preview_compose_button')), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(
          find.byKey(const ValueKey('empty_write_moment_button')),
          findsNothing,
        );
        expect(find.text('暂无记录'), findsOneWidget);
        expect(find.text('还没有任何阅读记录'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. 点击预览卡标题「查看全部」进入统一容器回调
        await tester.tap(
          find.byKey(const ValueKey('comic_timeline_preview_card')),
        );
        await tester.pumpAndSettle();
        expect(openedUnified, isTrue);

        // 3. 点击独立「撰写」按钮打开悬浮编辑窗，并关联作品显示评分输入
        await tester.tap(
          find.byKey(const ValueKey('comic_preview_compose_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reading_entry_editor_sheet')),
          findsOneWidget,
        );
        expect(find.text('写记录'), findsOneWidget);
        expect(find.text('放弃'), findsOneWidget);
        expect(find.text('轻量触发框作品'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '320px 窄双栏面板下记录卡片与记录详情角标排版无 RenderFlex 溢出',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        late ReadingEntry entry;
        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 5,
              content: '窄屏角标化排版验证正文内容',
              comicContext: ComicChapterContext(
                sourceKey: 'very_long_source_key',
                comicId: 'c_narrow',
                comicTitleSnapshot: '这是一部名字特别长特别长会在320像素下测试单行省略的作品标题',
                chapterIndex: 12,
                chapterTitleSnapshot: '第十二话 特别长章节标题测试',
                page: 28,
              ),
            ),
            now: DateTime.utc(2026, 3, 2, 12, 0),
          );
          await manager.updateEntry(
            UpdateReadingEntryInput(
              entryId: entry.entryId,
              rating: 4,
              content: '编辑后的窄屏角标化排版验证正文内容',
            ),
            now: DateTime.utc(2026, 3, 2, 12, 5),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(
                manager: manager,
                showComicHeaderOnCards: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ReviewStarRatingDisplay), findsOneWidget);
        expect(find.byType(ReadingEntryMetaBadges), findsOneWidget);
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
        expect(find.byIcon(Icons.delete_outline), findsNothing);

        // 标题单行截断且不遮挡进度与五星评分，底部来源与时间戳分居左右两端
        final titleFinder = find.descendant(
          of: find.byKey(ValueKey('comic_header_${entry.entryId}')),
          matching: find.byType(Text),
        );
        final titleText = tester.widget<Text>(titleFinder);
        expect(titleText.maxLines, 1);
        expect(titleText.overflow, TextOverflow.ellipsis);
        final titleRect = tester.getRect(titleFinder);
        final progressRect = tester.getRect(
          find.byKey(ValueKey('jump_reader_${entry.entryId}')),
        );
        final starsRect = tester.getRect(find.byType(ReviewStarRatingDisplay));
        expect(progressRect.top, greaterThan(titleRect.bottom));
        expect(starsRect.top, greaterThanOrEqualTo(progressRect.top - 0.1));
        expect(starsRect.right, lessThanOrEqualTo(320.0));

        final sourceRect = tester.getRect(
          find.byKey(ValueKey('entry_source_badge_${entry.entryId}')),
        );
        final timeRect = tester.getRect(
          find.byKey(ValueKey('entry_time_badge_${entry.entryId}')),
        );
        expect(sourceRect.right, lessThan(timeRect.left));

        // 元信息角标位于正文下方
        expect(
          tester.getTopLeft(find.byType(ReadingEntryMetaBadges)).dy,
          greaterThan(
            tester.getBottomLeft(find.text('编辑后的窄屏角标化排版验证正文内容')).dy,
          ),
        );

        // 桌面右键卡片弹出编辑/删除菜单
        await tester.tap(
          find.byKey(ValueKey('reading_entry_card_${entry.entryId}')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('entry_menu_edit')), findsOneWidget);
        expect(find.byKey(const ValueKey('entry_menu_delete')), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();

        // 进入记录详情页同样无溢出、保留完整标题、星星展开展示、底部左右分组且支持右键触发编辑菜单
        await tester.tap(find.text('编辑后的窄屏角标化排版验证正文内容'));
        await tester.pumpAndSettle();
        expect(find.byType(ReadingEntryDetailPage), findsOneWidget);
        final detailTitleText = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('detail_comic_link')),
            matching: find.byType(Text),
          ),
        );
        expect(detailTitleText.maxLines, 1);
        expect(detailTitleText.overflow, TextOverflow.ellipsis);
        expect(find.byType(ReviewStarRatingDisplay), findsOneWidget);
        expect(find.byType(ReadingEntryMetaBadges), findsOneWidget);
        expect(
          tester
              .getRect(
                find.byKey(ValueKey('entry_source_badge_${entry.entryId}')),
              )
              .right,
          lessThan(
            tester
                .getRect(
                  find.byKey(ValueKey('entry_time_badge_${entry.entryId}')),
                )
                .left,
          ),
        );
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
        expect(find.byIcon(Icons.delete_outline), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byType(ReadingEntryMetaBadges),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('entry_menu_edit')), findsOneWidget);
        expect(find.byKey(const ValueKey('entry_menu_delete')), findsOneWidget);
      },
    );

    testWidgets(
      '内容流卡片长按多选与批量删除（含附件文件清理）、左右滑动编辑/删除及全局记录元信息隔离',
      (tester) async {
        tester.view.physicalSize = const Size(420, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final imgPath = p.join(tempDir.path, 'sample.png');
        File(imgPath).writeAsBytesSync(const [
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

        late ReadingEntry comicEntry;
        late ReadingEntry globalEntry;
        await tester.runAsync(() async {
          final staged = await manager.stageImageFile(
            sessionId: manager.beginStagingSession('batch_del'),
            sourceFilePath: imgPath,
            sourceType: AttachmentSourceType.localPick,
          );
          comicEntry = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 5,
              content: '带图作品评价',
              comicContext: const ComicChapterContext(
                sourceKey: 'picacg',
                comicId: 'flow_c1',
                comicTitleSnapshot: '内容流漫画',
                chapterIndex: 4,
                page: 8,
              ),
              attachments: [staged],
            ),
            now: DateTime.utc(2026, 3, 2, 10, 0),
          );
          globalEntry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '全局随笔无作品信息',
            ),
            now: DateTime.utc(2026, 3, 2, 11, 0),
          );
        });

        final attachmentAbsPath = manager.storage.resolveSafeMediaPath(
          comicEntry.attachments.single.relativePath,
        );
        expect(File(attachmentAbsPath).existsSync(), isTrue);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(
                manager: manager,
                showComicHeaderOnCards: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. 无重复底部「回复 / 查看详情」按钮；全局记录无作品源/进度/评分角标
        expect(find.text('回复'), findsNothing);
        expect(find.text('查看详情'), findsNothing);
        expect(
          find.byKey(ValueKey('entry_source_badge_${comicEntry.entryId}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('entry_time_badge_${comicEntry.entryId}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('comic_header_${globalEntry.entryId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('jump_reader_${globalEntry.entryId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('entry_source_badge_${globalEntry.entryId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('entry_time_badge_${globalEntry.entryId}')),
          findsOneWidget,
        );

        // 2. 小幅水平位移与带垂直分量的斜向拖动不展开，达到 64px+ 纯水平拖动才展开且支持回滑收起
        final globalCard = find.byKey(
          ValueKey('reading_entry_card_${globalEntry.entryId}'),
        );
        // 2a. 小幅水平位移 (-40px < 64px) 松手后回弹不展开
        await tester.drag(globalCard, const Offset(-40, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
          findsNothing,
        );
        // 2b. 带垂直分量的触屏斜向拖动 (-75, -60, 水平/垂直 < 1.6) 不展开
        await tester.drag(globalCard, const Offset(-75, -60));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
          findsNothing,
        );
        // 2c. 达到有效水平阈值 (-90px) 展开，再次反向滑动 (+50px) 收起
        await tester.drag(globalCard, const Offset(-90, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('swipe_delete_${globalEntry.entryId}')),
          findsOneWidget,
        );

        await tester.drag(globalCard, const Offset(50, 0));
        await tester.pumpAndSettle();
        expect(find.byType(ReadingEntryDetailPage), findsNothing);
        expect(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
          findsNothing,
        );

        // 2d. 再次左滑展开后点击卡片正文仅收起不误跳详情
        await tester.drag(globalCard, const Offset(-90, 0));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('card_tap_surface_${globalEntry.entryId}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ReadingEntryDetailPage), findsNothing);
        expect(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
          findsNothing,
        );

        // 右滑 (+90px) 同样露出编辑与删除按钮，并点击编辑打开编辑器
        await tester.drag(globalCard, const Offset(90, 0));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('swipe_edit_${globalEntry.entryId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('编辑记录'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('editor_close_button')));
        await tester.pumpAndSettle();

        // 3. 长按进入多选模式，切换选中状态并退出后恢复单击进详情
        await tester.longPress(globalCard);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsOneWidget,
        );
        expect(find.text('已选 1 项'), findsOneWidget);

        await tester.tap(find.text('带图作品评价'));
        await tester.pumpAndSettle();
        expect(find.text('已选 2 项'), findsOneWidget);

        await tester.tap(find.text('带图作品评价'));
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('exit_selection_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsNothing,
        );

        // 退出多选后单击直接进入详情
        await tester.tap(find.text('全局随笔无作品信息'));
        await tester.pumpAndSettle();
        expect(find.byType(ReadingEntryDetailPage), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // 4. 全选并批量删除 -> 必须弹出确认框，确认后 DB 与物理附件文件一并清理
        await tester.longPress(globalCard);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('select_all_entries_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('已选 2 项'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('batch_delete_confirm_dialog')),
          findsOneWidget,
        );
        expect(find.textContaining('1 张附件图片'), findsOneWidget);

        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(manager.listEntries(const ReadingEntryQuery()).totalCount, 0);
        expect(File(attachmentAbsPath).existsSync(), isFalse);
      },
    );
  });
}
