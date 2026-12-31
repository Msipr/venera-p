import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';

void main() {
  late Directory tempDir;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_ui_detail_test_');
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

  group('ReadingEntryDetailPage & Multi-level Reply Tree', () {
    testWidgets(
      '展示多级回复树且最大视觉缩进封顶 3 层 (48px)，软删除保留占位并保持子回复可见',
      (tester) async {
        final createdAt = DateTime.utc(2026, 3, 1, 10, 0);
        late ReadingEntry entry;
        late ReadingReply r0;
        late ReadingReply r1;
        late ReadingReply r2;
        late ReadingReply r3;
        late ReadingReply r4;
        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.review,
              content: '详尽整本评价正文',
              rating: 5,
              comicContext: ComicChapterContext(
                sourceKey: 'ehentai',
                comicId: 'c42',
                comicTitleSnapshot: '漫画 42',
                chapterIndex: 3,
                page: 18,
              ),
            ),
            now: createdAt,
          );

          // Build 5-level reply chain (depths 0..4)
          r0 = await manager.createReply(
            entryId: entry.entryId,
            content: '0层根回复',
          );
          r1 = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: r0.replyId,
            content: '1层回复',
          );
          r2 = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: r1.replyId,
            content: '2层回复',
          );
          r3 = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: r2.replyId,
            content: '3层回复',
          );
          r4 = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: r3.replyId,
            content: '4层深回复',
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('详尽整本评价正文'), findsOneWidget);
        expect(find.text('第 3 话 · 第 18 页'), findsOneWidget);
        expect(find.text('回复 (5)'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('4层深回复'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('回复 · L4'), findsOneWidget);

        // Verify left indentation caps at 3 * 16.0 = 48.0
        final padR0 = tester.widget<Padding>(
          find.byKey(ValueKey('reply_node_${r0.replyId}')),
        );
        final padR3 = tester.widget<Padding>(
          find.byKey(ValueKey('reply_node_${r3.replyId}')),
        );
        final padR4 = tester.widget<Padding>(
          find.byKey(ValueKey('reply_node_${r4.replyId}')),
        );
        expect((padR0.padding as EdgeInsets).left, 0.0);
        expect((padR3.padding as EdgeInsets).left, 48.0);
        expect((padR4.padding as EdgeInsets).left, 48.0);

        // Edit r1 via ... menu -> UI dialog
        expect(find.byKey(ValueKey('edit_reply_${r1.replyId}')), findsNothing);
        await tester.tap(find.byKey(ValueKey('reply_more_menu_${r1.replyId}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('edit_reply_${r1.replyId}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(ValueKey('edit_reply_field_${r1.replyId}')),
          '1层回复（已修改）',
        );
        await tester.tap(find.byKey(ValueKey('save_reply_edit_${r1.replyId}')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('1层回复（已修改）'), findsOneWidget);

        // Delete r1 (has children r2 -> r3 -> r4) via ... menu -> soft-deleted placeholder
        await tester.tap(find.byKey(ValueKey('reply_more_menu_${r1.replyId}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete_reply_${r1.replyId}')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('此回复已删除'), findsOneWidget);
        expect(find.text('1层回复（已修改）'), findsNothing);
        expect(
          find.byKey(ValueKey('reply_more_menu_${r1.replyId}')),
          findsNothing,
        );
        // Children remain visible!
        expect(find.text('2层回复'), findsOneWidget);
        expect(find.text('4层深回复'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('回复 (4)'),
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('回复 (4)'), findsOneWidget);
      },
    );

    testWidgets(
      '提交空白回复不写库且提示错误，提交子回复成功即时刷新回复树',
      (tester) async {
        late ReadingEntry entry;
        late ReadingReply rootReply;
        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '讨论帖主楼',
            ),
          );
          rootReply = await manager.createReply(
            entryId: entry.entryId,
            content: '一楼评论',
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty submit blocked
        await tester.enterText(
          find.byKey(const ValueKey('reply_input_field')),
          '   ',
        );
        await tester.tap(find.byKey(const ValueKey('send_reply_button')));
        await tester.pumpAndSettle();
        expect(find.text('回复内容不能为空'), findsOneWidget);
        expect(manager.getReplyTree(entry.entryId).length, 1);

        // Reply to specific reply node via ... menu
        await tester.tap(
          find.byKey(ValueKey('reply_more_menu_${rootReply.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('reply_to_${rootReply.replyId}')));
        await tester.pumpAndSettle();
        expect(find.textContaining('回复：一楼评论'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('reply_input_field')),
          '赞同楼上',
        );
        await tester.tap(find.byKey(const ValueKey('send_reply_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('赞同楼上'), findsOneWidget);
        expect(find.text('回复 (2)'), findsOneWidget);
        final tree = manager.getReplyTree(entry.entryId);
        expect(tree.single.children.single.reply.content, '赞同楼上');
      },
    );
  });
}
