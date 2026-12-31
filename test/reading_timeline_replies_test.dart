import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_db.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String mediaRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_replies_test_');
    dbPath = p.join(tempDir.path, 'reading_timeline.db');
    mediaRoot = p.join(tempDir.path, 'reading_timeline_media');
    manager = ReadingTimelineManager.custom(
      dbPath: dbPath,
      mediaRootPath: mediaRoot,
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 2A Multi-level Reply Tree & Cascade Reclamation', () {
    test('Single-query iterative tree assembly, edit constraints, and cross-entry FK guard', () async {
      final t0 = DateTime.utc(2026, 5, 1, 10, 0, 0);
      final entryA = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Entry A',
        ),
        now: t0,
      );
      final entryB = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Entry B',
        ),
        now: t0,
      );

      final root1 = await manager.createReply(
        entryId: entryA.entryId,
        content: 'Root 1',
        now: t0.add(const Duration(seconds: 1)),
      );
      final child1 = await manager.createReply(
        entryId: entryA.entryId,
        parentReplyId: root1.replyId,
        content: 'Child 1',
        now: t0.add(const Duration(seconds: 2)),
      );
      final grand1 = await manager.createReply(
        entryId: entryA.entryId,
        parentReplyId: child1.replyId,
        content: 'Grandchild 1',
        now: t0.add(const Duration(seconds: 3)),
      );
      final root2 = await manager.createReply(
        entryId: entryA.entryId,
        content: 'Root 2',
        now: t0.add(const Duration(seconds: 4)),
      );

      final tree = manager.getReplyTree(entryA.entryId);
      expect(tree.length, 2);
      expect(tree[0].reply.replyId, root1.replyId);
      expect(tree[0].depth, 0);
      expect(tree[0].children.single.reply.replyId, child1.replyId);
      expect(tree[0].children.single.depth, 1);
      expect(
        tree[0].children.single.children.single.reply.replyId,
        grand1.replyId,
      );
      expect(tree[0].children.single.children.single.depth, 2);
      expect(tree[1].reply.replyId, root2.replyId);

      // Edit reply updates content and updatedAt, preserves createdAt
      final edited = await manager.editReply(
        replyId: grand1.replyId,
        content: 'Grandchild 1 Edited',
        now: t0.add(const Duration(minutes: 5)),
      );
      expect(edited.content, 'Grandchild 1 Edited');
      expect(edited.createdAt, grand1.createdAt);
      expect(edited.updatedAt, t0.add(const Duration(minutes: 5)));

      // Soft-delete intermediate parent child1 -> preserves child1 placeholder, forbids edit
      await manager.deleteReply(
        entryId: entryA.entryId,
        replyId: child1.replyId,
        now: t0.add(const Duration(minutes: 6)),
      );
      await expectLater(
        () => manager.editReply(
          replyId: child1.replyId,
          content: 'Should fail on soft deleted',
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.replyAlreadyDeletedEdit,
          ),
        ),
      );

      // Idempotent repeat delete of already soft-deleted placeholder leaves updatedAt unchanged
      await manager.deleteReply(
        entryId: entryA.entryId,
        replyId: child1.replyId,
        now: t0.add(const Duration(minutes: 9)),
      );
      final afterIdempotent = manager.getReplyTree(entryA.entryId);
      final softDeletedNode = afterIdempotent[0].children.single.reply;
      expect(softDeletedNode.isDeleted, isTrue);
      expect(softDeletedNode.content, '');
      expect(softDeletedNode.updatedAt, t0.add(const Duration(minutes: 6)));

      // Cross-entry reply reference blocked in service and SQLite composite FK
      await expectLater(
        () => manager.createReply(
          entryId: entryB.entryId,
          parentReplyId: root1.replyId,
          content: 'Cross entry illegal',
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.replyEntryMismatch,
          ),
        ),
      );

      manager.disposeManager();
      final rawDb = sqlite3.open(dbPath);
      rawDb.execute('PRAGMA foreign_keys = ON;');
      try {
        expect(
          () => rawDb.execute(
            "INSERT INTO reading_replies (reply_id, entry_id, parent_reply_id, content, is_deleted, created_at, updated_at) VALUES ('bad_fk', '${entryB.entryId}', '${root1.replyId}', 'hijack', 0, 1, 1);",
          ),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        rawDb.dispose();
      }
    });

    test('Same-transaction upward cascade reclaims chained soft-deleted ancestors and stops at live or branched parent', () async {
      final t0 = DateTime.utc(2026, 5, 1, 12, 0, 0);
      final entry = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Cascade host',
        ),
        now: t0,
      );

      // Chain: liveRoot -> softGp -> softP -> leafA
      //                 \-> siblingBranch
      final liveRoot = await manager.createReply(
        entryId: entry.entryId,
        content: 'Live root',
        now: t0,
      );
      final siblingBranch = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: liveRoot.replyId,
        content: 'Live sibling',
        now: t0.add(const Duration(seconds: 1)),
      );
      final softGp = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: liveRoot.replyId,
        content: 'Will become soft-deleted grandparent',
        now: t0.add(const Duration(seconds: 2)),
      );
      final softP = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: softGp.replyId,
        content: 'Will become soft-deleted parent',
        now: t0.add(const Duration(seconds: 3)),
      );
      final leafA = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: softP.replyId,
        content: 'Leaf A',
        now: t0.add(const Duration(seconds: 4)),
      );
      final leafB = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: softP.replyId,
        content: 'Leaf B',
        now: t0.add(const Duration(seconds: 5)),
      );

      // Soft-delete grandparent and parent while leaves exist
      await manager.deleteReply(entryId: entry.entryId, replyId: softGp.replyId);
      await manager.deleteReply(entryId: entry.entryId, replyId: softP.replyId);

      // Delete leafA -> softP still has leafB, so softP & softGp remain
      await manager.deleteReply(entryId: entry.entryId, replyId: leafA.replyId);
      var tree = manager.getReplyTree(entry.entryId);
      expect(tree.single.children.length, 2);
      expect(tree.single.children[1].reply.replyId, softGp.replyId);
      expect(tree.single.children[1].reply.isDeleted, isTrue);

      // Delete leafB -> leafB, softP, softGp ALL reclaimed in same transaction; stops at liveRoot!
      await manager.deleteReply(entryId: entry.entryId, replyId: leafB.replyId);
      tree = manager.getReplyTree(entry.entryId);
      expect(tree.length, 1);
      expect(tree.single.reply.replyId, liveRoot.replyId);
      expect(tree.single.children.length, 1);
      expect(tree.single.children.single.reply.replyId, siblingBranch.replyId);

      // Also deleting a soft-deleted node that lost its children externally works cleanly
      final soloRoot = await manager.createReply(
        entryId: entry.entryId,
        content: 'Solo Root',
      );
      final soloChild = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: soloRoot.replyId,
        content: 'Solo Child',
      );
      await manager.deleteReply(entryId: entry.entryId, replyId: soloRoot.replyId);
      // Still 2 nodes (liveRoot + sibling + soloRoot(deleted)->soloChild)
      await manager.deleteReply(entryId: entry.entryId, replyId: soloChild.replyId);
      // soloRoot automatically reclaimed too!
      final finalTree = manager.getReplyTree(entry.entryId);
      expect(finalTree.length, 1);
      expect(finalTree.single.reply.replyId, liveRoot.replyId);
    });

    test('Iterative buildReplyTree handles 600-level deep chain and malformed cycle safely', () {
      const depthCount = 600;
      final t0 = DateTime.utc(2026, 5, 1);
      final deepList = <ReadingReply>[];
      for (var i = 0; i < depthCount; i++) {
        deepList.add(
          ReadingReply(
            replyId: 'r_$i',
            entryId: 'e1',
            parentReplyId: i == 0 ? null : 'r_${i - 1}',
            content: 'Depth $i',
            isDeleted: false,
            createdAt: t0.add(Duration(seconds: i)),
            updatedAt: t0.add(Duration(seconds: i)),
          ),
        );
      }

      final forest = ReadingTimelineDatabase.buildReplyTree(deepList);
      expect(forest.length, 1);
      var cur = forest.first;
      var maxDepth = cur.depth;
      while (cur.children.isNotEmpty) {
        cur = cur.children.single;
        maxDepth = cur.depth;
      }
      expect(maxDepth, depthCount - 1);

      // Abnormal cycle rows terminate without infinite recursion/loop
      final cycleList = [
        ReadingReply(
          replyId: 'c1',
          entryId: 'e_cycle',
          parentReplyId: 'c2',
          content: 'C1',
          isDeleted: false,
          createdAt: t0,
          updatedAt: t0,
        ),
        ReadingReply(
          replyId: 'c2',
          entryId: 'e_cycle',
          parentReplyId: 'c1',
          content: 'C2',
          isDeleted: false,
          createdAt: t0.add(const Duration(seconds: 1)),
          updatedAt: t0.add(const Duration(seconds: 1)),
        ),
      ];
      final cycleForest = ReadingTimelineDatabase.buildReplyTree(cycleList);
      expect(cycleForest.length, 1);
      expect(cycleForest.first.children.length, 1);
    });
  });
}
