import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/components.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';
import 'package:venera/utils/translations.dart';

ComicSource _buildTestSource({
  required String key,
  CommentsLoader? commentsLoader,
  ChapterCommentsLoader? chapterCommentsLoader,
  LoadComicPagesFunc? loadComicPages,
}) {
  return ComicSource(
    'Test Source',
    key,
    null,
    null,
    null,
    null,
    const [],
    null,
    null,
    null,
    null,
    loadComicPages,
    null,
    null,
    '$key.js',
    'https://example.com',
    '1.0',
    commentsLoader,
    null,
    chapterCommentsLoader,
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

ComicDetails _buildTestComicDetails(String sourceKey, String comicId) {
  return ComicDetails.fromJson({
    'title': '统一评论测试漫画',
    'sourceKey': sourceKey,
    'comicId': comicId,
    'cover': 'https://example.com/cover.png',
    'tags': <String, dynamic>{},
    'chapters': {'c1': '第1话'},
  });
}

void main() {
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_comments_int_');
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

  group('原版评论区整合与详情页轻量摘要预览测试', () {
    testWidgets(
      '支持在线评论的源在统一容器顶部提供「我的记录 / 源评论」切换，保留各Tab内容状态',
      (tester) async {
        await tester.runAsync(() async {
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '私密本地评价条目',
              comicContext: ComicChapterContext(
                sourceKey: 'comment_src',
                comicId: 'c100',
                comicTitleSnapshot: '统一评论测试漫画',
              ),
            ),
          );
        });

        final source = _buildTestSource(
          key: 'comment_src',
          commentsLoader: (id, subId, page, replyTo) async =>
              Res<List<Comment>>(const []),
        );
        final details = _buildTestComicDetails('comment_src', 'c100');

        await tester.pumpWidget(
          MaterialApp(
            home: ComicUnifiedCommentsPage(
              data: details,
              source: source,
              initialTab: 'mine',
              manager: manager,
              sourceCommentsBuilder: (_) =>
                  const Center(child: Text('Source Comments Stub')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('unified_comments_segmented')),
          findsOneWidget,
        );
        expect(find.text('我的记录'), findsOneWidget);
        expect(find.text('源评论'), findsOneWidget);
        expect(find.text('私密本地评价条目'), findsOneWidget);

        // 切换到「源评论」
        await tester.tap(find.text('源评论'));
        await tester.pumpAndSettle();
        expect(find.text('Source Comments Stub'), findsOneWidget);

        // 切回「我的记录」仍正常展示且支持打开悬浮写记录窗
        await tester.tap(find.text('我的记录'));
        await tester.pumpAndSettle();
        expect(find.text('私密本地评价条目'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('comic_timeline_write_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reading_entry_editor_dialog')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('reading_entry_editor_dialog')),
            matching: find.text('写记录'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '不支持在线评论的源进入统一容器仅显示「我的记录」，不展示「源评论」且不崩溃',
      (tester) async {
        await tester.runAsync(() async {
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.review,
              rating: 5,
              content: '无评论源作品五星好评',
              comicContext: ComicChapterContext(
                sourceKey: 'nocomment_src',
                comicId: 'c200',
                comicTitleSnapshot: '统一评论测试漫画',
              ),
            ),
          );
        });

        final source = _buildTestSource(key: 'nocomment_src');
        final details = _buildTestComicDetails('nocomment_src', 'c200');

        await tester.pumpWidget(
          MaterialApp(
            home: ComicUnifiedCommentsPage(
              data: details,
              source: source,
              initialTab: 'source',
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('unified_comments_segmented')),
          findsNothing,
        );
        expect(find.text('源评论'), findsNothing);
        expect(find.text('我的记录'), findsOneWidget);
        expect(find.text('无评论源作品五星好评'), findsOneWidget);
      },
    );

    testWidgets(
      '详情页轻量记录预览卡仅展示摘要计数与最近2条，无冗余管理按钮，点击进入「我的记录」容器',
      (tester) async {
        await tester.runAsync(() async {
          for (var i = 1; i <= 3; i++) {
            await manager.createEntry(
              CreateReadingEntryInput(
                recordType: i == 3
                    ? ReadingRecordType.review
                    : ReadingRecordType.moment,
                rating: i == 3 ? 4 : null,
                content: '第 $i 条摘要预览',
                comicContext: const ComicChapterContext(
                  sourceKey: 'preview_src',
                  comicId: 'c300',
                  comicTitleSnapshot: '统一评论测试漫画',
                ),
              ),
              now: DateTime.utc(2026, 3, 1, 10, i),
            );
          }
        });

        var openedUnified = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ComicTimelinePreviewCard(
                sourceKey: 'preview_src',
                comicId: 'c300',
                manager: manager,
                onTap: () => openedUnified = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('(3)'), findsOneWidget);
        expect(find.text('4.0'), findsOneWidget);
        expect(find.text('第 3 条摘要预览'), findsOneWidget);
        expect(find.text('第 2 条摘要预览'), findsOneWidget);
        expect(find.text('第 1 条摘要预览'), findsOneWidget);
        expect(find.text('写整本评价'), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('comic_timeline_preview_card')),
        );
        await tester.pumpAndSettle();
        expect(openedUnified, isTrue);
      },
    );

    testWidgets(
      '作品摘要头与预览卡严格共用 getComicSummary 口径（混合类型均分与计数完全一致）',
      (tester) async {
        await tester.runAsync(() async {
          const comicCtx = ComicChapterContext(
            sourceKey: 'summary_ui_src',
            comicId: 'c400',
            comicTitleSnapshot: '口径一致测试漫',
          );
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.review,
              rating: 5,
              content: '旧 review 5星',
              comicContext: comicCtx,
            ),
            now: DateTime.utc(2026, 3, 1, 10, 1),
          );
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.pageNote,
              rating: 4,
              content: '旧 pageNote 4星',
              comicContext: ComicChapterContext(
                sourceKey: 'summary_ui_src',
                comicId: 'c400',
                comicTitleSnapshot: '口径一致测试漫',
                chapterIndex: 1,
                page: 6,
              ),
            ),
            now: DateTime.utc(2026, 3, 1, 10, 2),
          );
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 3,
              content: '新 moment 3星',
              comicContext: comicCtx,
            ),
            now: DateTime.utc(2026, 3, 1, 10, 3),
          );
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '未评分 moment',
              comicContext: comicCtx,
            ),
            now: DateTime.utc(2026, 3, 1, 10, 4),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ComicTimelinePreviewCard(
                    sourceKey: 'summary_ui_src',
                    comicId: 'c400',
                    manager: manager,
                    onTap: () {},
                  ),
                  Expanded(
                    child: ComicTimelineContent(
                      sourceKey: 'summary_ui_src',
                      comicId: 'c400',
                      comicTitleSnapshot: '口径一致测试漫',
                      manager: manager,
                      showComicMetaHeader: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('(4)'), findsOneWidget);
        expect(find.text('4.0'), findsOneWidget);
        expect(find.text('共 4 条记录'), findsOneWidget);
        expect(find.text('4.0 / 5'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('comic_timeline_write_button')),
          findsOneWidget,
        );
        expect(find.text('写整本评价'), findsNothing);
        expect(find.text('写个人记录'), findsNothing);
      },
    );

    testWidgets(
      'ComicTimelinePreviewCard 接入统一流最新回复，计数一致、均分不受回复影响、支持刷新且撰写按钮事件隔离',
      (tester) async {
        late ReadingEntry entry;
        late ReadingReply r1;
        await tester.runAsync(() async {
          const comicCtx = ComicChapterContext(
            sourceKey: 'preview_reply_src',
            comicId: 'c_pr_1',
            comicTitleSnapshot: '预览回复测试漫',
          );
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 3,
              content: '主体记录内容',
              comicContext: comicCtx,
            ),
            now: DateTime.utc(2026, 3, 1, 10, 0),
          );
          r1 = await manager.createReply(
            entryId: entry.entryId,
            content: '第一条回复内容',
            now: DateTime.utc(2026, 3, 1, 10, 1),
          );
          await manager.createReply(
            entryId: entry.entryId,
            content: '最新第二条回复内容',
            now: DateTime.utc(2026, 3, 1, 10, 2),
          );
        });

        var openedUnified = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ComicTimelinePreviewCard(
                sourceKey: 'preview_reply_src',
                comicId: 'c_pr_1',
                comicTitleSnapshot: '预览回复测试漫',
                manager: manager,
                onTap: () => openedUnified = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('(3)'), findsOneWidget);
        expect(find.text('3.0'), findsOneWidget);
        expect(find.text('最新第二条回复内容'), findsOneWidget);
        expect(find.text('第一条回复内容'), findsOneWidget);
        expect(find.text('主体记录内容'), findsOneWidget);
        expect(find.text('回复'), findsNothing);

        // 删除一条回复后，预览卡自动刷新计数与内容
        await tester.runAsync(() async {
          await manager.deleteReply(entryId: entry.entryId, replyId: r1.replyId);
        });
        await tester.pumpAndSettle();
        expect(find.text('(2)'), findsOneWidget);
        expect(find.text('3.0'), findsOneWidget);
        expect(find.text('第一条回复内容'), findsNothing);

        // 点击右上角「撰写」按钮不触发外层卡片 onTap
        await tester.tap(
          find.byKey(const ValueKey('comic_preview_compose_button')),
        );
        await tester.pumpAndSettle();
        expect(openedUnified, isFalse);

        // 关闭编辑器后点击整卡，触发 onTap
        await tester.tap(find.text('放弃'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('comic_timeline_preview_card')),
        );
        await tester.pumpAndSettle();
        expect(openedUnified, isTrue);
      },
    );

    testWidgets(
      '侧边「记录与评论」内打开记录详情严格限制在侧边容器内，返回仅退回列表，再点返回关闭侧边栏',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.runAsync(() async {
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              rating: 5,
              content: '侧边栏详情局部路由测试正文',
              comicContext: ComicChapterContext(
                sourceKey: 'sidebar_src',
                comicId: 'c_sidebar',
                comicTitleSnapshot: '侧边测试漫',
                chapterIndex: 2,
                page: 7,
              ),
            ),
          );
        });

        final source = _buildTestSource(
          key: 'sidebar_src',
          commentsLoader: (id, subId, page, replyTo) async =>
              const Res<List<Comment>>([]),
        );
        final details = _buildTestComicDetails('sidebar_src', 'c_sidebar');

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showSideBar(
                        context,
                        ComicUnifiedCommentsPage(
                          data: details,
                          source: source,
                          initialTab: 'mine',
                          manager: manager,
                          sourceCommentsBuilder: (_) =>
                              const Center(child: Text('Stub Source Comments')),
                        ),
                        width: 340,
                      );
                    },
                    child: const Text('OpenSidebar'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenSidebar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ComicUnifiedCommentsPage), findsOneWidget);

        // Tap card inside sidebar -> opens ReadingEntryDetailPage inside sidebar bounds.
        await tester.tap(find.text('侧边栏详情局部路由测试正文'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(ReadingEntryDetailPage), findsOneWidget);
        expect(tester.takeException(), isNull);

        final detailRect = tester.getRect(find.byType(ReadingEntryDetailPage));
        expect(detailRect.left, greaterThanOrEqualTo(559.0));
        expect(detailRect.width, lessThanOrEqualTo(341.0));

        // Tap detail back button -> returns to sidebar list, sidebar stays open.
        await tester.tap(
          find.descendant(
            of: find.byType(ReadingEntryDetailPage),
            matching: find.byType(BackButton),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.byType(ReadingEntryDetailPage), findsNothing);
        expect(find.byType(ComicUnifiedCommentsPage), findsOneWidget);
        expect(find.text('侧边栏详情局部路由测试正文'), findsOneWidget);

        // Tap top-level unified comments back button -> closes sidebar.
        await tester.tap(
          find.byKey(const ValueKey('unified_comments_back_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ComicUnifiedCommentsPage), findsNothing);
      },
    );
  });

  group('Reader 章节评论保留与统一记录入口共存测试', () {
    late Directory appDir;

    setUpAll(() async {
      appDir = await Directory.systemTemp.createTemp('rt_reader_comments_');
      AppTranslation.translations = {};
      App.dataPath = p.join(appDir.path, 'data');
      App.cachePath = p.join(appDir.path, 'cache');
      Directory(App.dataPath).createSync(recursive: true);
      Directory(App.cachePath).createSync(recursive: true);
      appdata.settings['eventsEnabled'] = false;
      appdata.settings['enablePageAnimation'] = false;
      appdata.settings['showChapterComments'] = true;
      await HistoryManager().init();
      HistoryManager().clearHistory();
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
    });

    tearDownAll(() {
      if (appDir.existsSync()) {
        appDir.deleteSync(recursive: true);
      }
    });

    testWidgets(
      'Reader 保留原章节评论图标并同时展示统一记录按钮',
      (tester) async {
        final source = _buildTestSource(
          key: 'rt_ch_comments_src',
          chapterCommentsLoader: (cid, eid, page, replyTo) async =>
              Res<List<Comment>>(const []),
          loadComicPages: (cid, eid) async {
            final img = File('assets/app_icon.png').absolute.path;
            return Res(['file://$img', 'file://$img']);
          },
        );
        ComicSourceManager().add(source);
        addTearDown(() => ComicSourceManager().remove('rt_ch_comments_src'));

        final history = History.fromMap({
          'type': ComicType.fromKey('rt_ch_comments_src').value,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': '章节评论漫',
          'subtitle': '作者',
          'cover': 'https://example.com/c.png',
          'ep': 1,
          'page': 1,
          'id': 'ch_c1',
          'readEpisode': ['1'],
          'max_page': 2,
        });

        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                type: ComicType.fromKey('rt_ch_comments_src'),
                cid: 'ch_c1',
                name: '章节评论漫',
                chapters: const ComicChapters({'c1': '第1话'}),
                history: history,
                initialChapter: 1,
                initialPage: 1,
                author: '作者',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        final scaffoldState =
            tester.state(
                  find.byWidgetPredicate(
                    (w) => w.runtimeType.toString() == '_ReaderScaffold',
                  ),
                )
                as dynamic;
        scaffoldState.openOrClose();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byIcon(Icons.comment), findsOneWidget);
        expect(
          find.byKey(const ValueKey('reader_top_timeline_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('reader_bottom_record_button')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.wallpaper), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            builder: (context, child) =>
                WindowFrame(child ?? const SizedBox()),
            home: const Scaffold(body: SizedBox()),
          ),
        );
        await tester.pump(const Duration(seconds: 5));
      },
    );
  });
}
