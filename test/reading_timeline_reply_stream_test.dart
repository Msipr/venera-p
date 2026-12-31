import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reading_timeline/entry_detail_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/reading_timeline/widgets/reply_card.dart';

final Uint8List _validPngBytes = Uint8List.fromList([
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

void main() {
  late Directory tempRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('rt_reply_stream_');
    appdata.settings['recordsHubTab'] = 'timeline';
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempRoot.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempRoot.path, 'reading_timeline_media'),
    );
    await manager.init();
  });

  tearDown(() {
    manager.disposeManager();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('Reply Timeline R1 Data Layer', () {
    test('mixes entries & non-deleted replies deterministically, paginates cleanly, and resolves parent previews & ancestor paths', () async {
      final t1 = DateTime.utc(2026, 4, 1, 10, 0);
      final tSame = DateTime.utc(2026, 4, 1, 12, 0);

      final tag = (await manager.createOrReuseTag('Drama')).tag;
      final e1 = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Root entry one',
          comicContext: const ComicChapterContext(
            sourceKey: 's1',
            comicId: 'c1',
            comicTitleSnapshot: 'Comic One',
          ),
          tagDrafts: [ExistingTagDraft(tag.tagId)],
        ),
        now: t1,
      );
      final e2 = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Root entry two',
          comicContext: ComicChapterContext(
            sourceKey: 's2',
            comicId: 'c2',
            comicTitleSnapshot: 'Comic Two',
          ),
        ),
        now: tSame,
      );

      final r1 = await manager.createReply(
        entryId: e1.entryId,
        content: 'First level reply',
        now: tSame,
      );
      final r2 = await manager.createReply(
        entryId: e1.entryId,
        parentReplyId: r1.replyId,
        content: 'Second level reply',
        now: tSame.add(const Duration(minutes: 1)),
      );
      final r3 = await manager.createReply(
        entryId: e1.entryId,
        parentReplyId: r2.replyId,
        content: 'Third level reply',
        now: tSame.add(const Duration(minutes: 2)),
      );

      // Soft-delete r2 (has child r3 -> becomes placeholder).
      await manager.deleteReply(entryId: e1.entryId, replyId: r2.replyId);

      // Verify full unified feed order & pagination (limit: 2 across 2 pages -> 4 items total: r3, e2, r1, e1).
      final p1 = manager.listUnifiedFeed(const ReadingEntryQuery(limit: 2));
      expect(p1.totalCount, 4);
      expect(p1.hasMore, isTrue);
      expect(p1.items.map((i) => i.itemId).toList(), [r3.replyId, e2.entryId]);

      final p2 = manager.listUnifiedFeed(
        const ReadingEntryQuery(limit: 2),
        cursor: p1.nextCursor,
      );
      expect(p2.hasMore, isFalse);
      expect(p2.items.map((i) => i.itemId).toList(), [r1.replyId, e1.entryId]);

      // Verify parent previews:
      final r3Item = p1.items.first as ReplyTimelineItem;
      expect(r3Item.parentPreview.isReplyParent, isTrue);
      expect(r3Item.parentPreview.isDeleted, isTrue);

      final r1Item = p2.items.first as ReplyTimelineItem;
      expect(r1Item.parentPreview.isReplyParent, isFalse);
      expect(r1Item.parentPreview.content, 'Root entry one');

      // Comic scoping: s1/c1 only contains e1, r1, r3 (excludes e2).
      final comicFeed = manager.listUnifiedFeed(
        const ReadingEntryQuery(sourceKey: 's1', comicId: 'c1'),
      );
      expect(comicFeed.items.map((i) => i.itemId).toSet(), {
        r3.replyId,
        r1.replyId,
        e1.entryId,
      });

      // Tag filter: tag 'Drama' on e1 includes e1 + r1 + r3.
      final tagFeed = manager.listUnifiedFeed(
        ReadingEntryQuery(tagId: tag.tagId),
      );
      expect(tagFeed.items.map((i) => i.itemId).toSet(), {
        r3.replyId,
        r1.replyId,
        e1.entryId,
      });

      // Search query matches reply content.
      final searchFeed = manager.listUnifiedFeed(
        const ReadingEntryQuery(searchQuery: 'Third level'),
      );
      expect(searchFeed.items.map((i) => i.itemId).toList(), [r3.replyId]);

      // R2 thread path helper returns [r1, r2, r3].
      final path = manager.getReplyThreadPath(r3.replyId)!;
      expect(path.entryId, e1.entryId);
      expect(path.ancestorChain.map((r) => r.replyId).toList(), [
        r1.replyId,
        r2.replyId,
        r3.replyId,
      ]);

      // Deleting e1 cascades replies with zero orphan reply cards.
      await manager.deleteEntry(e1.entryId);
      final afterDelete = manager.listUnifiedFeed(const ReadingEntryQuery());
      expect(afterDelete.items.map((i) => i.itemId).toList(), [e2.entryId]);
    });
  });

  group('Reply Timeline R1 UI & Navigation', () {
    testWidgets('renders reply cards with parent fallbacks, passes focusReplyId on reply tap only, hides in Events, and fits 320px', (tester) async {
      late ReadingEntry imgOnlyEntry;
      late ReadingReply replyToImgEntry;
      late ReadingReply deepReply;

      await tester.runAsync(() async {
        final session = manager.beginStagingSession();
        final draft = await manager.stageImageBytes(
          sessionId: session,
          bytes: _validPngBytes,
          sourceType: AttachmentSourceType.localPick,
        );
        imgOnlyEntry = await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: '',
            rating: 5,
            comicContext: const ComicChapterContext(
              sourceKey: 's_ui',
              comicId: 'c_ui',
              comicTitleSnapshot: 'UI Test Comic',
            ),
            attachments: [draft],
          ),
        );
        replyToImgEntry = await manager.createReply(
          entryId: imgOnlyEntry.entryId,
          content: 'Reply to image+rating entry',
        );
        final mid = await manager.createReply(
          entryId: imgOnlyEntry.entryId,
          parentReplyId: replyToImgEntry.replyId,
          content: 'Middle reply',
        );
        deepReply = await manager.createReply(
          entryId: imgOnlyEntry.entryId,
          parentReplyId: mid.replyId,
          content: 'Deep child reply',
        );
        await manager.deleteReply(
          entryId: imgOnlyEntry.entryId,
          replyId: mid.replyId,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 600,
                child: RecordsHubPage(
                  manager: manager,
                  eventsViewBuilder: (_) => const Center(child: Text('EventsStub')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Both reply cards render with graceful parent previews and no dedicated '回复' header badge.
      expect(find.byType(ReadingReplyCard), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(ReadingReplyCard),
          matching: find.text('回复'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(ReadingReplyCard),
          matching: find.byIcon(Icons.subdirectory_arrow_right),
        ),
        findsNothing,
      );
      expect(find.text('★5 · 1 张图片'), findsOneWidget);
      expect(find.text('已删除的回复'), findsOneWidget);
      expect(find.textContaining('原记录 ·'), findsNothing);
      expect(find.textContaining('回复 ·'), findsNothing);

      // Switching to Events tab hides reply cards.
      await tester.tap(find.text('事件'));
      await tester.pumpAndSettle();
      expect(find.byType(ReadingReplyCard), findsNothing);
      expect(find.text('EventsStub'), findsOneWidget);

      // Switch back to Reviews tab.
      await tester.tap(find.text('评价'));
      await tester.pumpAndSettle();

      // Tap reply card -> opens ReadingEntryDetailPage with exact entryId & focusReplyId!
      await tester.tap(
        find.byKey(ValueKey('reading_reply_card_${deepReply.replyId}')),
      );
      await tester.pumpAndSettle();
      final detailFromReply = tester.widget<ReadingEntryDetailPage>(
        find.byType(ReadingEntryDetailPage),
      );
      expect(detailFromReply.entryId, imgOnlyEntry.entryId);
      expect(detailFromReply.focusReplyId, deepReply.replyId);

      // Pop back and tap entry card -> focusReplyId == null.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      final entryCardFinder = find.byKey(
        ValueKey('reading_entry_card_${imgOnlyEntry.entryId}'),
      );
      await tester.ensureVisible(entryCardFinder);
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getTopRight(entryCardFinder) + const Offset(-20, 20),
      );
      await tester.pumpAndSettle();
      final detailFromEntry = tester.widget<ReadingEntryDetailPage>(
        find.byType(ReadingEntryDetailPage),
      );
      expect(detailFromEntry.entryId, imgOnlyEntry.entryId);
      expect(detailFromEntry.focusReplyId, isNull);
    });

    testWidgets('clicking reply card inside ComicUnifiedCommentsPage sidebar keeps detail inside sidebar bounds', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late ReadingEntry entry;
      late ReadingReply reply;
      await tester.runAsync(() async {
        entry = await manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Sidebar entry',
            comicContext: ComicChapterContext(
              sourceKey: 'sb_src',
              comicId: 'sb_c',
              comicTitleSnapshot: 'Sidebar Comic',
            ),
          ),
        );
        reply = await manager.createReply(
          entryId: entry.entryId,
          content: 'Sidebar reply item',
        );
      });

      final source = ComicSource(
        'Test Source',
        'sb_src',
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        'sb_src.js',
        'https://example.com',
        '1.0',
        (_, _, _, _) async => const Res<List<Comment>>([]),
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
      final details = ComicDetails.fromJson({
        'title': 'Sidebar Comic',
        'sourceKey': 'sb_src',
        'comicId': 'sb_c',
        'cover': '',
        'tags': <String, dynamic>{},
        'chapters': {'c1': '第1话'},
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showSideBar(
                    context,
                    ComicUnifiedCommentsPage(
                      data: details,
                      source: source,
                      initialTab: 'mine',
                      manager: manager,
                      sourceCommentsBuilder: (_) => const SizedBox.shrink(),
                    ),
                    width: 340,
                  );
                },
                child: const Text('OpenSB'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenSB'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(
        find.byKey(ValueKey('reading_reply_card_${reply.replyId}')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 100));

      final detail = tester.widget<ReadingEntryDetailPage>(
        find.byType(ReadingEntryDetailPage),
      );
      expect(detail.focusReplyId, reply.replyId);
      final detailRect = tester.getRect(find.byType(ReadingEntryDetailPage));
      expect(detailRect.left, greaterThanOrEqualTo(559.0));
      expect(detailRect.width, lessThanOrEqualTo(341.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'reply card swipe edit/delete & long-press delete without multi-select, leaf vs non-leaf deletion, and 320px dialog safety',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late ReadingEntry entry;
        late ReadingReply parentReply;
        late ReadingReply childReply;
        late ReadingReply leafReply;

        await tester.runAsync(() async {
          const ctx = ComicChapterContext(
            sourceKey: 'swipe_src',
            comicId: 'swipe_c',
            comicTitleSnapshot: 'Swipe Test Comic',
          );
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Root entry intact',
              rating: 4,
              comicContext: ctx,
            ),
            now: DateTime.utc(2026, 3, 2, 10, 0),
          );
          parentReply = await manager.createReply(
            entryId: entry.entryId,
            content: 'Parent reply to soft delete',
            now: DateTime.utc(2026, 3, 2, 10, 1),
          );
          childReply = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: parentReply.replyId,
            content: 'Child reply keeps thread',
            now: DateTime.utc(2026, 3, 2, 10, 2),
          );
          leafReply = await manager.createReply(
            entryId: entry.entryId,
            content: 'Leaf reply original',
            now: DateTime.utc(2026, 3, 2, 10, 3),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(
                manager: manager,
                showComicHeaderOnCards: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 1. Swipe leafReply left -> edit -> validate non-empty -> save -> both stream & preview refresh.
        await tester.drag(
          find.byKey(ValueKey('reading_reply_card_${leafReply.replyId}')),
          const Offset(-100, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('swipe_edit_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('edit_reply_dialog_${leafReply.replyId}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(ValueKey('edit_reply_field_${leafReply.replyId}')),
          '   ',
        );
        await tester.tap(
          find.byKey(ValueKey('save_reply_edit_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('回复内容不能为空'), findsOneWidget);

        await tester.enterText(
          find.byKey(ValueKey('edit_reply_field_${leafReply.replyId}')),
          'Leaf reply edited',
        );
        await tester.tap(
          find.byKey(ValueKey('save_reply_edit_${leafReply.replyId}')),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Leaf reply edited'), findsOneWidget);
        expect(
          manager
              .listUnifiedFeed(
                ReadingEntryQuery(sourceKey: 'swipe_src', comicId: 'swipe_c'),
              )
              .items
              .whereType<ReplyTimelineItem>()
              .any((r) => r.reply.content == 'Leaf reply edited'),
          isTrue,
        );

        // 2. Swipe leafReply left -> delete -> hard-deletes leaf, parent entry intact.
        await tester.drag(
          find.byKey(ValueKey('reading_reply_card_${leafReply.replyId}')),
          const Offset(-100, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('swipe_delete_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            ValueKey('delete_reply_confirm_dialog_${leafReply.replyId}'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(ValueKey('confirm_delete_reply_${leafReply.replyId}')),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Leaf reply edited'), findsNothing);
        expect(
          manager.getEntry(entry.entryId),
          isNotNull,
        );
        expect(
          manager.getReplyTree(entry.entryId).any(
            (n) => n.reply.replyId == leafReply.replyId,
          ),
          isFalse,
        );

        // 3. Swipe parentReply left -> delete -> soft-deletes parent, child keeps quote '已删除的回复'.
        await tester.drag(
          find.byKey(ValueKey('reading_reply_card_${parentReply.replyId}')),
          const Offset(-100, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('swipe_delete_${parentReply.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('confirm_delete_reply_${parentReply.replyId}')),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(ValueKey('reading_reply_card_${parentReply.replyId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('reading_reply_card_${childReply.replyId}')),
          findsOneWidget,
        );
        expect(find.text('已删除的回复'), findsOneWidget);
        expect(manager.getEntry(entry.entryId), isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reply card long-press delete dialog inside sidebar stays bounded inside sidebar',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late ReadingEntry entry;
        late ReadingReply reply;
        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Sidebar entry',
              comicContext: ComicChapterContext(
                sourceKey: 'sb_dlg_src',
                comicId: 'sb_dlg_c',
                comicTitleSnapshot: 'Sidebar Dialog Comic',
              ),
            ),
          );
          reply = await manager.createReply(
            entryId: entry.entryId,
            content: 'Sidebar reply to delete',
          );
        });

        final source = ComicSource(
          'SB Source',
          'sb_dlg_src',
          null,
          null,
          null,
          null,
          const [],
          null,
          null,
          null,
          null,
          null,
          null,
          null,
          'sb_dlg_src.js',
          'https://example.com',
          '1.0',
          (_, _, _, _) async => const Res<List<Comment>>([]),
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
        final details = ComicDetails.fromJson({
          'title': 'Sidebar Dialog Comic',
          'sourceKey': 'sb_dlg_src',
          'comicId': 'sb_dlg_c',
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': {'c1': '第1话'},
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showSideBar(
                      context,
                      ComicUnifiedCommentsPage(
                        data: details,
                        source: source,
                        initialTab: 'mine',
                        manager: manager,
                        sourceCommentsBuilder: (_) => const SizedBox.shrink(),
                      ),
                      width: 340,
                    );
                  },
                  child: const Text('OpenSBDlg'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenSBDlg'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));

        await tester.longPress(
          find.byKey(ValueKey('reading_reply_card_${reply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();

        final dialogFinder = find.byKey(
          const ValueKey('batch_delete_confirm_dialog'),
        );
        expect(dialogFinder, findsOneWidget);
        final dialogRect = tester.getRect(dialogFinder);
        expect(dialogRect.left, greaterThanOrEqualTo(559.0));
        expect(dialogRect.width, lessThanOrEqualTo(341.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'unified multi-select: long-press reply, toggle, select-all, reply-only batch delete, and 320px safety',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late ReadingEntry entry;
        late ReadingReply parentReply;
        late ReadingReply childReply;
        late ReadingReply leafReply;

        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Entry stays intact',
              comicContext: ComicChapterContext(
                sourceKey: 'ms_src',
                comicId: 'ms_c',
                comicTitleSnapshot: 'MultiSelect Comic',
              ),
            ),
            now: DateTime.utc(2026, 4, 1, 10, 0),
          );
          parentReply = await manager.createReply(
            entryId: entry.entryId,
            content: 'Parent reply MS',
            now: DateTime.utc(2026, 4, 1, 10, 1),
          );
          childReply = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: parentReply.replyId,
            content: 'Child reply MS',
            now: DateTime.utc(2026, 4, 1, 10, 2),
          );
          leafReply = await manager.createReply(
            entryId: entry.entryId,
            content: 'Leaf reply MS',
            now: DateTime.utc(2026, 4, 1, 10, 3),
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

        // Long-press leafReply -> enters selection mode with 1 selected.
        await tester.longPress(
          find.byKey(ValueKey('reading_reply_card_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsOneWidget,
        );
        expect(find.text('已选 1 项'), findsOneWidget);
        expect(
          find.byKey(ValueKey('select_reply_indicator_${leafReply.replyId}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Tap leafReply again -> unchecks and auto-exits selection mode.
        await tester.tap(
          find.byKey(ValueKey('reply_card_tap_surface_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsNothing,
        );

        // Re-enter via long-press, then Select All -> selects all 4 items (1 entry + 3 replies).
        await tester.longPress(
          find.byKey(ValueKey('reading_reply_card_${leafReply.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('select_all_entries_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('已选 4 项'), findsOneWidget);

        // Unselect entry and childReply -> only leafReply + parentReply selected.
        await tester.tap(
          find.byKey(ValueKey('card_tap_surface_${entry.entryId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_card_tap_surface_${childReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('已选 2 项'), findsOneWidget);

        // Reply-only batch delete -> leaf hard-deleted, parent soft-deleted, entry intact.
        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        expect(find.text('批量删除回复'), findsOneWidget);
        expect(find.textContaining('所属主记录不会被删除'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsNothing,
        );
        expect(manager.getEntry(entry.entryId), isNotNull);
        expect(
          find.byKey(ValueKey('reading_reply_card_${leafReply.replyId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('reading_reply_card_${parentReply.replyId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('reading_reply_card_${childReply.replyId}')),
          findsOneWidget,
        );
        expect(find.text('已删除的回复'), findsOneWidget);
      },
    );

    testWidgets(
      'mixed serial batch delete (E1 + E1.R1 + E2.R2) & parent+child reply batch delete',
      (tester) async {
        late ReadingEntry e1;
        late ReadingEntry e2;
        late ReadingReply e1r1;
        late ReadingReply e2Parent;
        late ReadingReply e2Child;

        await tester.runAsync(() async {
          e1 = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Entry E1',
            ),
            now: DateTime.utc(2026, 4, 2, 10, 0),
          );
          e1r1 = await manager.createReply(
            entryId: e1.entryId,
            content: 'Reply E1.R1',
            now: DateTime.utc(2026, 4, 2, 10, 1),
          );
          e2 = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Entry E2 intact',
            ),
            now: DateTime.utc(2026, 4, 2, 10, 2),
          );
          e2Parent = await manager.createReply(
            entryId: e2.entryId,
            content: 'Reply E2 parent',
            now: DateTime.utc(2026, 4, 2, 10, 3),
          );
          e2Child = await manager.createReply(
            entryId: e2.entryId,
            parentReplyId: e2Parent.replyId,
            content: 'Reply E2 child',
            now: DateTime.utc(2026, 4, 2, 10, 4),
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

        // Select E1 + E1.R1 + E2.child
        final e1Card = find.byKey(ValueKey('reading_entry_card_${e1.entryId}'));
        await tester.scrollUntilVisible(
          e1Card,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(e1Card);
        await tester.pumpAndSettle();
        final e1r1Surface = find.byKey(
          ValueKey('reply_card_tap_surface_${e1r1.replyId}'),
        );
        await tester.scrollUntilVisible(
          e1r1Surface,
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(e1r1Surface);
        await tester.pumpAndSettle();
        final e2ChildSurface = find.byKey(
          ValueKey('reply_card_tap_surface_${e2Child.replyId}'),
        );
        await tester.scrollUntilVisible(
          e2ChildSurface,
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(e2ChildSurface);
        await tester.pumpAndSettle();
        expect(find.text('已选 3 项'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        expect(find.text('批量删除记录与回复'), findsOneWidget);
        expect(find.textContaining('已选 1 条记录和 2 条回复'), findsOneWidget);
        expect(
          find.textContaining('其中 1 条回复属于已选记录，将随对应记录级联删除一并清理'),
          findsOneWidget,
        );

        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(manager.getEntry(e1.entryId), isNull);
        expect(manager.getEntry(e2.entryId), isNotNull);
        expect(
          manager.getReplyTree(e2.entryId).map((n) => n.reply.replyId).toList(),
          [e2Parent.replyId],
        );

        // Now add a child under e2Parent and batch-delete BOTH e2Parent and newChild -> zero placeholders left!
        late ReadingReply e2Child2;
        await tester.runAsync(() async {
          e2Child2 = await manager.createReply(
            entryId: e2.entryId,
            parentReplyId: e2Parent.replyId,
            content: 'Reply E2 child2',
            now: DateTime.utc(2026, 4, 2, 10, 5),
          );
        });
        await tester.pumpAndSettle();

        await tester.longPress(
          find.byKey(ValueKey('reading_reply_card_${e2Parent.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_card_tap_surface_${e2Child2.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(manager.getEntry(e2.entryId), isNotNull);
        expect(manager.getReplyTree(e2.entryId), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'refresh/filter change prunes stale selections and auto-exits selection mode when empty',
      (tester) async {
        final tagNotifier = ValueNotifier<ReadingTag?>(null);
        addTearDown(tagNotifier.dispose);

        late ReadingTag tagA;
        late ReadingEntry taggedEntry;
        late ReadingEntry untaggedEntry;
        late ReadingReply untaggedReply;

        await tester.runAsync(() async {
          tagA = (await manager.createOrReuseTag('TagA')).tag;
          taggedEntry = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Tagged entry',
              tagDrafts: [ExistingTagDraft(tagA.tagId)],
            ),
            now: DateTime.utc(2026, 4, 3, 10, 0),
          );
          untaggedEntry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Untagged entry',
            ),
            now: DateTime.utc(2026, 4, 3, 10, 1),
          );
          untaggedReply = await manager.createReply(
            entryId: untaggedEntry.entryId,
            content: 'Untagged reply',
            now: DateTime.utc(2026, 4, 3, 10, 2),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingTimelineView(
                manager: manager,
                tagFilterNotifier: tagNotifier,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select taggedEntry + untaggedReply.
        await tester.longPress(
          find.byKey(ValueKey('reading_entry_card_${taggedEntry.entryId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_card_tap_surface_${untaggedReply.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('已选 2 项'), findsOneWidget);

        // Filter by TagA -> untaggedReply disappears and is pruned -> count becomes 1.
        tagNotifier.value = tagA;
        await tester.pumpAndSettle();
        expect(find.text('已选 1 项'), findsOneWidget);

        // Delete taggedEntry externally -> selection becomes empty -> auto-exits selection mode.
        await tester.runAsync(() async {
          await manager.deleteEntry(taggedEntry.entryId);
        });
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('timeline_selection_bar')),
          findsNothing,
        );
      },
    );

    group('failure handling', () {
      late _FailingDeleteManager failingManager;

      setUp(() async {
        failingManager = _FailingDeleteManager(
          dbPath: p.join(tempRoot.path, 'failing_rt.db'),
          mediaRootPath: p.join(tempRoot.path, 'failing_rt_media'),
        );
        await failingManager.init();
      });

      tearDown(() {
        failingManager.disposeManager();
      });

      testWidgets(
        'batch delete failure keeps selection mode active and preserves remaining selections',
        (tester) async {
          late ReadingEntry e1;
          late ReadingReply r1;
          await tester.runAsync(() async {
            e1 = await failingManager.createEntry(
              const CreateReadingEntryInput(
                recordType: ReadingRecordType.moment,
                content: 'Fail keep entry',
              ),
            );
            r1 = await failingManager.createReply(
              entryId: e1.entryId,
              content: 'Fail keep reply',
            );
          });
          failingManager.failReplyId = r1.replyId;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ReadingTimelineView(manager: failingManager),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.longPress(
            find.byKey(ValueKey('reading_reply_card_${r1.replyId}')),
          );
          await tester.pumpAndSettle();
          expect(find.text('已选 1 项'), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('batch_delete_button')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('确认删除'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();

          // Still in selection mode with r1 still selected!
          expect(
            find.byKey(const ValueKey('timeline_selection_bar')),
            findsOneWidget,
          );
          expect(find.text('已选 1 项'), findsOneWidget);
          expect(
            find.byKey(ValueKey('reading_reply_card_${r1.replyId}')),
            findsOneWidget,
          );
        },
      );
    });
  });
}

class _FailingDeleteManager extends ReadingTimelineManager {
  String? failReplyId;

  _FailingDeleteManager({
    required super.dbPath,
    required super.mediaRootPath,
  }) : super.custom();

  @override
  Future<void> deleteReply({
    required String entryId,
    required String replyId,
    DateTime? now,
  }) async {
    if (replyId == failReplyId) {
      throw StateError('Simulated deleteReply failure');
    }
    return super.deleteReply(entryId: entryId, replyId: replyId, now: now);
  }
}
