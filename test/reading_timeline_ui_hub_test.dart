import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';

void main() {
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    appdata.settings['recordsHubTab'] = 'timeline';
    tempDir = Directory.systemTemp.createTempSync('rt_ui_hub_test_');
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempDir.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempDir.path, 'reading_timeline_media'),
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

  group('RecordsHubPage & Timeline Hub UI', () {
    testWidgets(
      '默认展示评价与吐槽，切换到阅读事件隔离工具栏并持久化 recordsHubTab',
      (tester) async {
        await tester.runAsync(() async {
          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '第一条全局吐槽',
            ),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RecordsHubPage(
                manager: manager,
                eventsViewBuilder: (_) => const Center(
                  child: Text('Stub Events Feed'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(appdata.settings.recordsHubTab, 'timeline');
        expect(find.text('评价'), findsOneWidget);
        expect(find.text('事件'), findsOneWidget);
        expect(find.byKey(const ValueKey('hub_write_moment_button')), findsOneWidget);
        expect(find.text('第一条全局吐槽'), findsOneWidget);
        expect(find.text('Stub Events Feed'), findsNothing);

        // Switch to Events
        await tester.tap(find.text('事件'));
        await tester.pumpAndSettle();

        expect(appdata.settings['recordsHubTab'], 'events');
        expect(appdata.settings.recordsHubTab, 'events');
        expect(find.text('Stub Events Feed'), findsOneWidget);
        expect(find.text('第一条全局吐槽'), findsNothing);
        expect(find.byKey(const ValueKey('hub_write_moment_button')), findsNothing);

        // Re-mount RecordsHubPage to confirm saved state restores Events tab
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RecordsHubPage(
                key: UniqueKey(),
                manager: manager,
                eventsViewBuilder: (_) => const Center(
                  child: Text('Stub Events Feed'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Stub Events Feed'), findsOneWidget);
        expect(find.byKey(const ValueKey('hub_write_moment_button')), findsNothing);

        // Switch back to Timeline
        await tester.tap(find.text('评价'));
        await tester.pumpAndSettle();
        expect(appdata.settings['recordsHubTab'], 'timeline');
        expect(find.text('第一条全局吐槽'), findsOneWidget);
      },
    );

    testWidgets(
      '全局时间线按 createdAt 倒序展示并支持类型筛选与分页加载更多',
      (tester) async {
        await tester.runAsync(() async {
          for (var i = 1; i <= 25; i++) {
            final isReview = i == 25;
            await manager.createEntry(
              CreateReadingEntryInput(
                recordType: isReview
                    ? ReadingRecordType.review
                    : (i == 24
                        ? ReadingRecordType.pageNote
                        : ReadingRecordType.moment),
                content: '条目 #$i',
                rating: isReview ? 5 : null,
                comicContext: (i >= 24)
                    ? const ComicChapterContext(
                        sourceKey: 'ehentai',
                        comicId: 'comic-24',
                        comicTitleSnapshot: '测试漫画 A',
                        chapterIndex: 2,
                        page: 7,
                      )
                    : ComicChapterContext.empty,
              ),
              now: DateTime.utc(2026, 1, 1, 0, i),
            );
          }
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(manager: manager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Newest entry (#25) is first; oldest (#1..#5) require pagination
        expect(find.text('条目 #25'), findsOneWidget);
        expect(find.text('条目 #1'), findsNothing);
        expect(find.text('第 2 话 · 第 7 页'), findsWidgets);

        // Verify filter bar & legacy type badges have been completely removed
        expect(find.byKey(const ValueKey('timeline_filter_all')), findsNothing);
        expect(find.byKey(const ValueKey('timeline_filter_review')), findsNothing);
        expect(find.text('全部记录'), findsNothing);
        expect(find.text('个人记录'), findsNothing);
        expect(find.text('吐槽'), findsNothing);
        expect(find.text('页面评价'), findsNothing);
        expect(find.text('整本评价'), findsNothing);

        // Scroll to bottom triggers loading of remaining 5 entries
        await tester.drag(find.byType(ListView), const Offset(0, -4000));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        if (find
            .byKey(const ValueKey('load_more_entries_button'))
            .evaluate()
            .isNotEmpty) {
          await tester.tap(
            find.byKey(const ValueKey('load_more_entries_button')),
          );
          await tester.pumpAndSettle();
        }

        await tester.drag(find.byType(ListView), const Offset(0, -1500));
        await tester.pumpAndSettle();
        expect(find.text('条目 #1'), findsOneWidget);
      },
    );

    testWidgets(
      '点击本地/在线作品头部进入 ComicTimelinePage，本地作品不展示打开漫画详情按钮，删除确认展示关联数量',
      (tester) async {
        late ReadingEntry localEntry;
        await tester.runAsync(() async {
          localEntry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.review,
              content: '本地漫画整本评价',
              rating: 4,
              comicContext: ComicChapterContext(
                sourceKey: 'local',
                comicId: 'local-100',
                comicTitleSnapshot: '我的本地漫',
              ),
            ),
          );
          await manager.createReply(
            entryId: localEntry.entryId,
            content: '追评 1',
          );

          await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '在线漫画吐槽',
              comicContext: ComicChapterContext(
                sourceKey: 'picacg',
                comicId: 'online-200',
                comicTitleSnapshot: '在线作品 B',
              ),
            ),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(manager: manager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap local comic header -> opens ComicTimelinePage WITHOUT '打开漫画详情'
        await tester.tap(find.byKey(ValueKey('comic_header_${localEntry.entryId}')));
        await tester.pumpAndSettle();
        expect(find.byType(ComicTimelinePage), findsOneWidget);
        expect(find.text('本地漫画 · 共 1 条记录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('open_comic_detail_button')),
          findsNothing,
        );

        // Card has no persistent edit/delete buttons; long-press enters multi-select & batch delete
        final cardFinder = find.byKey(
          ValueKey('reading_entry_card_${localEntry.entryId}'),
        );
        expect(
          find.descendant(
            of: cardFinder,
            matching: find.byIcon(Icons.edit_outlined),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: cardFinder,
            matching: find.byIcon(Icons.delete_outline),
          ),
          findsNothing,
        );
        expect(find.text('查看详情'), findsNothing);
        await tester.longPress(cardFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining('1 条回复'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(manager.getEntry(localEntry.entryId), isNotNull);

        // Confirm batch delete removes entry
        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(manager.getEntry(localEntry.entryId), isNull);

        // Return to global timeline and tap online comic header -> shows '打开漫画详情'
        await tester.pageBack();
        await tester.pumpAndSettle();

        final onlineEntry = manager
            .listEntries(const ReadingEntryQuery(sourceKey: 'picacg', comicId: 'online-200'))
            .items
            .single;
        await tester.tap(find.byKey(ValueKey('comic_header_${onlineEntry.entryId}')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('open_comic_detail_button')),
          findsOneWidget,
        );
      },
    );
  });
}
