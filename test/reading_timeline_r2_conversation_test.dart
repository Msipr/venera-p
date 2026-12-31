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
import 'package:venera/pages/reading_timeline/widgets/entry_card.dart';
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

class _CountingObserver extends NavigatorObserver {
  int pushCount = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) {
      pushCount++;
    }
    super.didPush(route, previousRoute);
  }
}

void main() {
  late Directory tempRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('rt_r2_conv_');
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

  group('Reply Timeline R2 (1A + 2-1) Conversation Thread & In-Place Switch', () {
    testWidgets(
      'entry-root view (focusReplyId == null) renders full tree in order without focus highlight',
      (tester) async {
        late ReadingEntry entry;
        late ReadingReply r1;
        late ReadingReply r1c;
        late ReadingReply r2;

        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Root post',
            ),
            now: DateTime.utc(2026, 5, 1, 10, 0),
          );
          r1 = await manager.createReply(
            entryId: entry.entryId,
            content: 'First branch',
            now: DateTime.utc(2026, 5, 1, 10, 1),
          );
          r1c = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: r1.replyId,
            content: 'First branch child',
            now: DateTime.utc(2026, 5, 1, 10, 2),
          );
          r2 = await manager.createReply(
            entryId: entry.entryId,
            content: 'Second branch',
            now: DateTime.utc(2026, 5, 1, 10, 3),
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

        expect(find.byKey(const ValueKey('focus_subreplies_header')), findsNothing);
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);
        expect(find.text('写一条回复…'), findsOneWidget);

        final yR1 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${r1.replyId}'))).dy;
        final yR1c = tester.getTopLeft(find.byKey(ValueKey('reply_node_${r1c.replyId}'))).dy;
        final yR2 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${r2.replyId}'))).dy;
        expect(yR1, lessThan(yR1c));
        expect(yR1c, lessThan(yR2));
      },
    );

    testWidgets(
      'reply focus view (1A + 2-1) orders F < reverse ancestors < root entry < newest-first sub-replies and hides unrelated branches',
      (tester) async {
        late ReadingEntry entry;
        late ReadingReply sibB;
        late ReadingReply anc1;
        late ReadingReply anc2;
        late ReadingReply focus;
        late ReadingReply c1Earlier;
        late ReadingReply c2Later;

        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Main thread entry',
            ),
            now: DateTime.utc(2026, 5, 2, 10, 0),
          );
          sibB = await manager.createReply(
            entryId: entry.entryId,
            content: 'Unrelated sibling B',
            now: DateTime.utc(2026, 5, 2, 10, 1),
          );
          anc1 = await manager.createReply(
            entryId: entry.entryId,
            content: 'Earlier Ancestor A1',
            now: DateTime.utc(2026, 5, 2, 10, 2),
          );
          anc2 = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: anc1.replyId,
            content: 'Direct Parent A2',
            now: DateTime.utc(2026, 5, 2, 10, 3),
          );
          focus = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: anc2.replyId,
            content: 'Hero Focus F',
            now: DateTime.utc(2026, 5, 2, 10, 4),
          );
          c1Earlier = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: focus.replyId,
            content: 'Subreply C1 earlier',
            now: DateTime.utc(2026, 5, 2, 10, 5),
          );
          c2Later = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: focus.replyId,
            content: 'Subreply C2 later',
            now: DateTime.utc(2026, 5, 2, 10, 6),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              focusReplyId: focus.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hero + backtrack + sub-replies each appear exactly once; unrelated sibling B is hidden.
        for (final id in [
          focus.replyId,
          anc2.replyId,
          anc1.replyId,
          c2Later.replyId,
          c1Earlier.replyId,
        ]) {
          expect(find.byKey(ValueKey('reply_node_$id')), findsOneWidget);
        }
        expect(find.byKey(ValueKey('reply_node_${sibB.replyId}')), findsNothing);
        expect(find.text('Unrelated sibling B'), findsNothing);
        expect(find.text('后续回复 (2)'), findsOneWidget);
        expect(find.text('查看完整记录'), findsNothing);
        expect(find.byKey(ValueKey('edit_reply_${focus.replyId}')), findsNothing);
        expect(find.byKey(ValueKey('delete_reply_${focus.replyId}')), findsNothing);
        expect(find.byKey(ValueKey('reply_more_menu_${focus.replyId}')), findsOneWidget);

        // Exact vertical order: F < A2 (newer) < A1 (older) < Root Entry < C2 (newer) < C1 (older).
        final yF = tester.getTopLeft(find.byKey(ValueKey('reply_node_${focus.replyId}'))).dy;
        final yA2 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${anc2.replyId}'))).dy;
        final yA1 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${anc1.replyId}'))).dy;
        final yRoot = tester.getTopLeft(find.byKey(const ValueKey('backtrack_root_entry_card'))).dy;
        final ySubHdr = tester.getTopLeft(find.byKey(const ValueKey('focus_subreplies_header'))).dy;
        final yC2 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${c2Later.replyId}'))).dy;
        final yC1 = tester.getTopLeft(find.byKey(ValueKey('reply_node_${c1Earlier.replyId}'))).dy;

        expect(yF, lessThan(yA2));
        expect(yA2, lessThan(yA1));
        expect(yA1, lessThan(yRoot));
        expect(yRoot, lessThan(ySubHdr));
        expect(ySubHdr, lessThan(yC2));
        expect(yC2, lessThan(yC1));

        // Default composer target is F and can be cleared back to root entry.
        expect(find.text('回复：Hero Focus F'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.text('回复：Hero Focus F'), findsNothing);
        expect(find.text('写一条回复…'), findsOneWidget);
      },
    );

    testWidgets(
      'in-place bidirectional switching resets scroll post-frame without pushing extra routes and blocks soft-deleted focus',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 460));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final observer = _CountingObserver();
        late ReadingEntry entry;
        late ReadingReply sibB;
        late ReadingReply deletedParent;
        late ReadingReply deletedChild;
        late ReadingReply focus;

        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Entry line 1\nEntry line 2\nEntry line 3\nEntry line 4',
            ),
            now: DateTime.utc(2026, 5, 3, 10, 0),
          );
          sibB = await manager.createReply(
            entryId: entry.entryId,
            content: 'Sibling B target',
            now: DateTime.utc(2026, 5, 3, 10, 1),
          );
          deletedParent = await manager.createReply(
            entryId: entry.entryId,
            content: 'Will be soft deleted',
            now: DateTime.utc(2026, 5, 3, 10, 2),
          );
          deletedChild = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: deletedParent.replyId,
            content: 'Child keeps deletedParent',
            now: DateTime.utc(2026, 5, 3, 10, 3),
          );
          await manager.deleteReply(
            entryId: entry.entryId,
            replyId: deletedParent.replyId,
          );
          focus = await manager.createReply(
            entryId: entry.entryId,
            content: 'Focus F initial\nLine 2\nLine 3\nLine 4\nLine 5',
            now: DateTime.utc(2026, 5, 3, 10, 4),
          );
          for (var i = 0; i < 6; i++) {
            await manager.createReply(
              entryId: entry.entryId,
              parentReplyId: focus.replyId,
              content: 'Subreply $i with vertical spacing',
              now: DateTime.utc(2026, 5, 3, 10, 5 + i),
            );
          }
        });

        await tester.pumpWidget(
          MaterialApp(
            navigatorObservers: [observer],
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              focusReplyId: focus.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final initialPushCount = observer.pushCount;

        // Scroll down in Reply view, then tap backtrack root entry card -> switches in-place to Entry A and resets scroll to 0.
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        scrollable.position.jumpTo(120);
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, greaterThan(0));

        await tester.ensureVisible(
          find.byKey(const ValueKey('backtrack_root_entry_card')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('backtrack_root_entry_card')));
        await tester.pumpAndSettle();

        expect(observer.pushCount, initialPushCount);
        expect(scrollable.position.pixels, 0);
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);
        expect(find.text('Sibling B target'), findsOneWidget);
        expect(find.text('写一条回复…'), findsOneWidget);

        // Soft-deleted placeholder has no ... menu and tapping it must NOT switch focus.
        expect(
          find.byKey(ValueKey('reply_more_menu_${deletedParent.replyId}')),
          findsNothing,
        );
        await tester.ensureVisible(
          find.byKey(ValueKey('reply_node_${deletedParent.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_node_${deletedParent.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('写一条回复…'), findsOneWidget);
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);

        // Tapping ... menu -> reply_to_ on sibB only changes composer target, does NOT switch view.
        await tester.ensureVisible(
          find.byKey(ValueKey('reply_more_menu_${sibB.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_more_menu_${sibB.replyId}')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);
        await tester.tap(find.byKey(ValueKey('reply_to_${sibB.replyId}')));
        await tester.pumpAndSettle();
        expect(find.text('回复：Sibling B target'), findsOneWidget);
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);

        // Tapping Sibling B card body switches in-place to B's focus view and resets scroll to 0!
        await tester.ensureVisible(find.text('Sibling B target'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sibling B target'));
        await tester.pumpAndSettle();
        expect(observer.pushCount, initialPushCount);
        expect(scrollable.position.pixels, 0);
        expect(
          find.byKey(ValueKey('focused_reply_highlight_${sibB.replyId}')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsOneWidget);
        expect(find.text('回复：Sibling B target'), findsOneWidget);
        expect(
          find.byKey(ValueKey('reply_node_${deletedChild.replyId}')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'delete 3-way split: ancestor deletion preserves hero F in backtrack chain, hero deletion falls back to entry view',
      (tester) async {
        late ReadingEntry entry;
        late ReadingReply ancestor;
        late ReadingReply nonLeafFocus;
        late ReadingReply leafChild;

        await tester.runAsync(() async {
          entry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Split entry',
            ),
            now: DateTime.utc(2026, 5, 4, 10, 0),
          );
          ancestor = await manager.createReply(
            entryId: entry.entryId,
            content: 'Ancestor A',
            now: DateTime.utc(2026, 5, 4, 10, 1),
          );
          nonLeafFocus = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: ancestor.replyId,
            content: 'Hero F',
            now: DateTime.utc(2026, 5, 4, 10, 2),
          );
          leafChild = await manager.createReply(
            entryId: entry.entryId,
            parentReplyId: nonLeafFocus.replyId,
            content: 'Leaf child',
            now: DateTime.utc(2026, 5, 4, 10, 3),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              focusReplyId: nonLeafFocus.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Delete ancestor via ... menu -> ancestor becomes placeholder in backtrack chain, F stays top hero & composer target!
        await tester.tap(find.byKey(ValueKey('reply_more_menu_${ancestor.replyId}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('delete_reply_${ancestor.replyId}')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('此回复已删除'), findsOneWidget);
        expect(
          find.byKey(ValueKey('focused_reply_highlight_${nonLeafFocus.replyId}')),
          findsOneWidget,
        );
        expect(find.text('回复：Hero F'), findsOneWidget);

        // 2. Delete non-leaf hero F via ... menu -> becomes placeholder, falls back to Entry A, composer resets.
        await tester.tap(
          find.byKey(ValueKey('reply_more_menu_${nonLeafFocus.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('delete_reply_${nonLeafFocus.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(ValueKey('focused_reply_highlight_${nonLeafFocus.replyId}')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsNothing);
        expect(find.text('写一条回复…'), findsOneWidget);

        // 3. Open focused on leafChild, delete leafChild -> hard-deleted, falls back cleanly.
        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              focusReplyId: leafChild.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('reply_more_menu_${leafChild.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('delete_reply_${leafChild.replyId}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认删除'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(ValueKey('reply_node_${leafChild.replyId}')), findsNothing);
        expect(find.text('写一条回复…'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '6-level deep nesting + image entry fits 320px narrow screen and 340px sidebar with zero overflow',
      (tester) async {
        late ReadingEntry entry;
        final chain = <ReadingReply>[];

        await tester.runAsync(() async {
          final session = manager.beginStagingSession();
          final draft = await manager.stageImageBytes(
            sessionId: session,
            bytes: _validPngBytes,
            sourceType: AttachmentSourceType.localPick,
          );
          entry = await manager.createEntry(
            CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Root entry with image',
              comicContext: const ComicChapterContext(
                sourceKey: 'r2_sb_src',
                comicId: 'r2_sb_c',
                comicTitleSnapshot: 'R2 Sidebar Comic',
              ),
              attachments: [draft],
            ),
            now: DateTime.utc(2026, 5, 5, 10, 0),
          );
          String? parentId;
          for (var i = 0; i < 6; i++) {
            final r = await manager.createReply(
              entryId: entry.entryId,
              parentReplyId: parentId,
              content: 'Level $i reply with long text to verify narrow layout',
              now: DateTime.utc(2026, 5, 5, 10, 1 + i),
            );
            chain.add(r);
            parentId = r.replyId;
          }
        });

        // 1. Focus on Level 0 so Levels 1..5 appear in bottom sub-replies (testing 320px + indent cap).
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: entry.entryId,
              focusReplyId: chain.first.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(ValueKey('focused_reply_highlight_${chain.first.replyId}')),
          findsOneWidget,
        );
        expect(find.text('后续回复 (5)'), findsOneWidget);
        expect(find.text('回复 · L4'), findsOneWidget);
        expect(
          find.textContaining('回复：Level 4 reply'),
          findsOneWidget,
        );
        final padL5 = tester.widget<Padding>(
          find.byKey(ValueKey('reply_node_${chain.last.replyId}')),
        );
        expect((padL5.padding as EdgeInsets).left, 48.0);
        expect(tester.takeException(), isNull);

        // 2. Open inside 340px ComicUnifiedCommentsPage sidebar focused on Level 5 (deep backtrack chain + image entry).
        final source = ComicSource(
          'R2 Source',
          'r2_sb_src',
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
          'r2_sb_src.js',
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
          'title': 'R2 Sidebar Comic',
          'sourceKey': 'r2_sb_src',
          'comicId': 'r2_sb_c',
          'cover': '',
          'tags': <String, dynamic>{},
          'chapters': {'c1': '第1话'},
        });

        await tester.binding.setSurfaceSize(const Size(900, 640));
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
                  child: const Text('OpenR2SB'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenR2SB'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(
          find.byKey(ValueKey('reading_reply_card_${chain.last.replyId}')),
        );
        await tester.pumpAndSettle();

        final detailRect = tester.getRect(find.byType(ReadingEntryDetailPage));
        expect(detailRect.left, greaterThanOrEqualTo(559.0));
        expect(detailRect.width, lessThanOrEqualTo(341.0));
        expect(
          find.byKey(ValueKey('focused_reply_highlight_${chain.last.replyId}')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('backtrack_root_entry_card')), findsOneWidget);

        // Open ... menu and edit dialog inside 340px sidebar -> both stay inside sidebar bounds.
        await tester.tap(
          find.byKey(ValueKey('reply_more_menu_${chain.last.replyId}')),
        );
        await tester.pumpAndSettle();
        final editMenuFinder = find.byKey(
          ValueKey('edit_reply_${chain.last.replyId}'),
        );
        expect(editMenuFinder, findsOneWidget);
        expect(tester.getRect(editMenuFinder).left, greaterThanOrEqualTo(559.0));
        await tester.tap(editMenuFinder);
        await tester.pumpAndSettle();
        final dlgRect = tester.getRect(
          find.byKey(ValueKey('edit_reply_dialog_${chain.last.replyId}')),
        );
        expect(dlgRect.left, greaterThanOrEqualTo(559.0));
        expect(dlgRect.width, lessThanOrEqualTo(341.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'content-first layout: AppBar shows comic title once, cards hide title in single-comic stream, sink progress to bottom, and fit 320/340/360px',
      (tester) async {
        late ReadingEntry textEntry;
        late ReadingEntry ratingOnlyEntry;
        late ReadingReply reply;

        await tester.runAsync(() async {
          textEntry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: 'Content first body text',
              rating: 4,
              comicContext: ComicChapterContext(
                sourceKey: 'cf_src',
                comicId: 'cf_c',
                comicTitleSnapshot: 'Content First Comic',
                chapterIndex: 2,
                chapterTitleSnapshot: '第2话',
                page: 9,
              ),
            ),
            now: DateTime.utc(2026, 5, 6, 10, 0),
          );
          ratingOnlyEntry = await manager.createEntry(
            const CreateReadingEntryInput(
              recordType: ReadingRecordType.moment,
              content: '',
              rating: 5,
              comicContext: ComicChapterContext(
                sourceKey: 'cf_src',
                comicId: 'cf_c',
                comicTitleSnapshot: 'Content First Comic',
                chapterIndex: 3,
                chapterTitleSnapshot: '第3话',
                page: 1,
              ),
            ),
            now: DateTime.utc(2026, 5, 6, 10, 1),
          );
          reply = await manager.createReply(
            entryId: textEntry.entryId,
            content: 'Reply body first',
            now: DateTime.utc(2026, 5, 6, 10, 2),
          );
        });

        final feed = manager.listUnifiedFeed(
          const ReadingEntryQuery(sourceKey: 'cf_src', comicId: 'cf_c'),
        );
        final replyItem = feed.items.whereType<ReplyTimelineItem>().single;

        // 1. Detail page: comic title appears ONLY in AppBar, not repeated inside hero/root cards.
        await tester.pumpWidget(
          MaterialApp(
            home: ReadingEntryDetailPage(
              entryId: textEntry.entryId,
              focusReplyId: reply.replyId,
              manager: manager,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Content First Comic'),
          ),
          findsOneWidget,
        );
        expect(find.text('Content First Comic'), findsOneWidget);
        final yDetailBody = tester.getTopLeft(find.text('Content first body text')).dy;
        final yDetailProgress = tester
            .getTopLeft(find.byKey(const ValueKey('detail_jump_reader_button')))
            .dy;
        expect(yDetailBody, lessThan(yDetailProgress));

        // Hero reply timestamp is right-aligned next to ... menu.
        final heroCardRect = tester.getRect(
          find.byKey(ValueKey('focused_reply_highlight_${reply.replyId}')),
        );
        final heroTimeRect = tester.getRect(
          find.byKey(ValueKey('reply_time_label_${reply.replyId}')),
        );
        final heroMenuRect = tester.getRect(
          find.byKey(ValueKey('reply_more_menu_${reply.replyId}')),
        );
        expect(heroTimeRect.right, lessThanOrEqualTo(heroMenuRect.left + 0.1));
        expect(heroTimeRect.left, greaterThan(heroCardRect.center.dx));

        // 2. EntryCard & ReplyCard across 320, 340, 360px:
        //    - single-comic hides title; global shows title;
        //    - body above bottom progress badge; progress tap works;
        //    - reply card order: body -> quote -> time.
        var jumpedCount = 0;
        for (final width in [320.0, 340.0, 360.0]) {
          await tester.binding.setSurfaceSize(Size(width, 720));
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      ReadingEntryCard(
                        entry: textEntry,
                        manager: manager,
                        showComicHeader: false,
                        onJumpToReader: () => jumpedCount++,
                      ),
                      ReadingEntryCard(
                        entry: ratingOnlyEntry,
                        manager: manager,
                        showComicHeader: true,
                      ),
                      ReadingReplyCard(
                        item: replyItem,
                        showComicHeader: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        addTearDown(() => tester.binding.setSurfaceSize(null));

        expect(
          find.byKey(ValueKey('comic_header_${textEntry.entryId}')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('comic_header_${ratingOnlyEntry.entryId}')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('reply_comic_header_${reply.replyId}')),
          findsNothing,
        );

        final yCardBody = tester
            .getTopLeft(
              find.descendant(
                of: find.byKey(
                  ValueKey('reading_entry_card_${textEntry.entryId}'),
                ),
                matching: find.text('Content first body text'),
              ),
            )
            .dy;
        final yCardProgress = tester
            .getTopLeft(find.byKey(ValueKey('jump_reader_${textEntry.entryId}')))
            .dy;
        expect(yCardBody, lessThan(yCardProgress));

        await tester.tap(
          find.byKey(ValueKey('jump_reader_${textEntry.entryId}')),
        );
        await tester.pumpAndSettle();
        expect(jumpedCount, 1);

        final yReplyBody = tester
            .getTopLeft(
              find.descendant(
                of: find.byType(ReadingReplyCard),
                matching: find.text('Reply body first'),
              ),
            )
            .dy;
        final yReplyQuote = tester
            .getTopLeft(find.byKey(ValueKey('reply_parent_quote_${reply.replyId}')))
            .dy;
        expect(yReplyBody, lessThan(yReplyQuote));
      },
    );
  });
}
