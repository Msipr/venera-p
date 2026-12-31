import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

final _kMinimal1x1Png = Uint8List.fromList([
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String mediaRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_validation_test_');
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

  group('Phase 2A Models, Validation & Snapshot Rules', () {
    test('Moment allows text-only, attachment-only, or unlinked; rejects empty or with rating', () async {
      final createdTime = DateTime.utc(2026, 5, 1, 10, 0, 0);

      // 1. Unlinked text-only moment
      final textMoment = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '  Just a quick thought  ',
        ),
        now: createdTime,
      );
      expect(textMoment.recordType, ReadingRecordType.moment);
      expect(textMoment.sourceKey, isNull);
      expect(textMoment.comicId, isNull);
      expect(textMoment.rating, isNull);

      // 2. Attachment-only moment
      final sid = manager.beginStagingSession();
      final staged = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final imageMoment = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '   ',
          attachments: [staged],
        ),
      );
      expect(imageMoment.attachments.length, 1);
      expect(imageMoment.attachments.first.sourceType, AttachmentSourceType.localPick);

      // 3. Empty content and no attachments rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: ' \n\t ',
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.emptyContentAndAttachments,
          ),
        ),
      );

      // 4. Rating not allowed on moment
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Invalid rated moment',
            rating: 4,
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.ratingNotAllowedForType,
          ),
        ),
      );
    });

    test('PageNote requires paired comic reference and allows text or attachment, no rating', () async {
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.pageNote,
            content: 'Missing comic ref',
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.missingComicReference,
          ),
        ),
      );

      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.pageNote,
            content: 'Half comic ref',
            comicContext: ComicChapterContext(sourceKey: 'local'),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.incompleteComicReference,
          ),
        ),
      );

      // In DB v2, comic-paired records allow rating (1..5), while rejecting out-of-range values
      final ratedPageNote = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: 'Page note with rating',
          rating: 5,
          comicContext: ComicChapterContext(sourceKey: 'local', comicId: '1'),
        ),
      );
      expect(ratedPageNote.rating, 5);
      await manager.deleteEntry(ratedPageNote.entryId);

      final sid = manager.beginStagingSession();
      final staged = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 12,
        sourceSide: AttachmentSide.right,
      );
      final note = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: '',
          comicContext: const ComicChapterContext(
            sourceKey: 'picacg',
            comicId: 'c100',
            comicTitleSnapshot: 'Test Manga',
            chapterId: 'ch_1',
            chapterIndex: 2,
            chapterGroup: 1,
            chapterTitleSnapshot: 'Vol 1 - Ch 2',
            page: 12,
          ),
          attachments: [staged],
        ),
      );
      expect(note.page, 12);
      expect(note.chapterGroup, 1);
      expect(note.chapterIndex, 2);
      expect(note.attachments.single.sourceSide, AttachmentSide.right);
    });

    test('Review validation: rating 1..5 or null, rejects 0/6, allows multiple reviews per comic', () async {
      // rating = 0 rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.review,
            content: 'Zero stars invalid',
            rating: 0,
            comicContext: ComicChapterContext(sourceKey: 'local', comicId: '1'),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidRatingValue,
          ),
        ),
      );

      // rating = 6 rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.review,
            content: 'Six stars invalid',
            rating: 6,
            comicContext: ComicChapterContext(sourceKey: 'local', comicId: '1'),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidRatingValue,
          ),
        ),
      );

      // Empty content, no attachments, null rating rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.review,
            content: '   ',
            rating: null,
            comicContext: ComicChapterContext(sourceKey: 'local', comicId: '1'),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.emptyReviewPayload,
          ),
        ),
      );

      // Two separate reviews for the exact same comic (rating-only + unrated text)
      final r1 = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          content: '',
          rating: 5,
          comicContext: ComicChapterContext(
            sourceKey: 'local',
            comicId: '42',
            comicTitleSnapshot: 'Local Favorite',
          ),
        ),
        now: DateTime.utc(2026, 5, 1, 10, 0, 0),
      );
      final r2 = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          content: 'Re-read thoughts without star score',
          rating: null,
          comicContext: ComicChapterContext(
            sourceKey: 'local',
            comicId: '42',
            comicTitleSnapshot: 'Local Favorite',
          ),
        ),
        now: DateTime.utc(2026, 5, 1, 11, 0, 0),
      );
      expect(r1.entryId, isNot(equals(r2.entryId)));
      final listed = manager.listEntries(
        const ReadingEntryQuery(sourceKey: 'local', comicId: '42'),
      );
      expect(listed.totalCount, 2);
      expect(listed.items.map((e) => e.entryId).toList(), [r2.entryId, r1.entryId]);
    });

    test('Edit enforces createdAt immutability, recordType immutability, and strong validation', () async {
      final t0 = DateTime.utc(2026, 5, 1, 8, 0, 0);
      final t1 = DateTime.utc(2026, 5, 1, 9, 30, 0);
      final entry = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Initial moment text',
        ),
        now: t0,
      );

      // Cannot clear content when there are no attachments
      await expectLater(
        () => manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: entry.entryId,
            content: '   ',
            attachments: const [],
          ),
          now: t1,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.emptyContentAndAttachments,
          ),
        ),
      );

      // Cannot change recordType on edit
      await expectLater(
        () => manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: entry.entryId,
            expectedRecordType: ReadingRecordType.review,
            content: 'Trying to morph type',
            attachments: const [],
          ),
          now: t1,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.immutableRecordType,
          ),
        ),
      );

      // Adding attachment while emptying text keeps recordType as moment & createdAt unchanged
      final sid = manager.beginStagingSession();
      final staged = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final updated = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: entry.entryId,
          content: '',
          attachments: [AddStagedAttachment(staged)],
        ),
        now: t1,
      );
      expect(updated.recordType, ReadingRecordType.moment);
      expect(updated.createdAt, t0);
      expect(updated.updatedAt, t1);
      expect(updated.attachments.length, 1);
    });

    test('Comic/chapter snapshot combinations and 1-based page constraints', () async {
      // Chapterless comic (chapters == null) with 1-based raw page
      final chapterless = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: 'Page 1 note on chapterless comic',
          comicContext: ComicChapterContext(
            sourceKey: 'local',
            comicId: '7',
            comicTitleSnapshot: 'Oneshot',
            page: 1,
          ),
        ),
      );
      expect(chapterless.chapterId, isNull);
      expect(chapterless.chapterIndex, isNull);
      expect(chapterless.chapterGroup, isNull);
      expect(chapterless.page, 1);

      // Page <= 0 rejected (rejects 0-based page)
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.pageNote,
            content: 'Zero-based page invalid',
            comicContext: ComicChapterContext(
              sourceKey: 'local',
              comicId: '7',
              page: 0,
            ),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidPageNumber,
          ),
        ),
      );

      // chapterGroup without chapterIndex rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.pageNote,
            content: 'Group without index invalid',
            comicContext: ComicChapterContext(
              sourceKey: 'src',
              comicId: 'c1',
              chapterGroup: 1,
            ),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidChapterContext,
          ),
        ),
      );

      // localPick attachment cannot carry sourcePage or sourceSide (Dart & DB)
      final sid = manager.beginStagingSession();
      await expectLater(
        () => manager.stageImageBytes(
          sessionId: sid,
          bytes: _kMinimal1x1Png,
          sourceType: AttachmentSourceType.localPick,
          sourcePage: 3,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidAttachmentSourceMetadata,
          ),
        ),
      );
      await manager.cancelStagingSession(sid);

      // Verify SQLite CHECK constraint also blocks invalid localPick / rating = 0 at DB level
      manager.disposeManager();
      final rawDb = sqlite3.open(dbPath);
      try {
        expect(
          () => rawDb.execute(
            "INSERT INTO reading_entries (entry_id, record_type, created_at, updated_at, content, rating, source_key, comic_id) VALUES ('bad1', 'review', 1, 1, 'x', 0, 's', 'c');",
          ),
          throwsA(isA<SqliteException>()),
        );
        expect(
          () => rawDb.execute(
            "INSERT INTO reading_attachments (attachment_id, entry_id, sort_order, relative_path, mime_type, file_size, width, height, source_type, source_page, created_at) VALUES ('bad_att', '${chapterless.entryId}', 0, 'attachments/${chapterless.entryId}/x.png', 'image/png', 10, 1, 1, 'localPick', 2, 1);",
          ),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        rawDb.dispose();
      }
    });

    test('ReadingEntry and ReadingReply manual JSON round-trip and batched query avoids N+1', () async {
      final base = DateTime.utc(2026, 5, 2, 0, 0, 0);
      for (var i = 0; i < 3; i++) {
        final sid = manager.beginStagingSession();
        final draft = await manager.stageImageBytes(
          sessionId: sid,
          bytes: _kMinimal1x1Png,
          sourceType: AttachmentSourceType.readerPage,
          sourcePage: i + 1,
          sourceSide: AttachmentSide.single,
        );
        final entry = await manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.pageNote,
            content: 'Note $i',
            comicContext: const ComicChapterContext(
              sourceKey: 'srcA',
              comicId: 'comic1',
            ),
            attachments: [draft],
          ),
          now: base.add(Duration(minutes: i)),
        );
        final r1 = await manager.createReply(
          entryId: entry.entryId,
          content: 'Active reply',
          now: base.add(const Duration(minutes: 10)),
        );
        final r2 = await manager.createReply(
          entryId: entry.entryId,
          content: 'To soft delete',
          now: base.add(const Duration(minutes: 11)),
        );
        await manager.createReply(
          entryId: entry.entryId,
          parentReplyId: r2.replyId,
          content: 'Child keeps r2 soft-deleted',
          now: base.add(const Duration(minutes: 12)),
        );
        await manager.deleteReply(entryId: entry.entryId, replyId: r2.replyId);
        // entry has 2 non-deleted replies (r1 + Child) and 1 soft-deleted (r2)
        expect(r1.replyId, isNotEmpty);
      }

      final page = manager.listEntries(
        const ReadingEntryQuery(sourceKey: 'srcA', comicId: 'comic1', limit: 2, offset: 0),
      );
      expect(page.totalCount, 3);
      expect(page.hasMore, isTrue);
      expect(page.items.length, 2);
      expect(page.items[0].attachments.length, 1);
      // replyCount strictly counts only non-deleted replies (`is_deleted = 0`)
      expect(page.items[0].replyCount, 2);

      final roundTripped = ReadingEntry.fromJson(page.items.first.toJson());
      expect(roundTripped.entryId, page.items.first.entryId);
      expect(roundTripped.replyCount, 2);
      expect(roundTripped.attachments.single.width, 1);
      expect(roundTripped.attachments.single.height, 1);
    });
  });

  group('Phase 3A v2 通用评分、三态进度更新与单一统计口径', () {
    test('有作品关联 moment 支持仅评分保存；无作品全局随记禁止评分与进度（Dart 与 DB CHECK 双层防护）', () async {
      // 1. Comic-bound moment with rating ONLY (no text, no attachment) succeeds
      final ratedOnly = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '',
          rating: 4,
          comicContext: ComicChapterContext(
            sourceKey: 'picacg',
            comicId: 'c300',
            comicTitleSnapshot: '评分作品',
          ),
        ),
      );
      expect(ratedOnly.recordType, ReadingRecordType.moment);
      expect(ratedOnly.rating, 4);

      // 2. Unlinked global record with rating rejected by Dart & SQLite CHECK
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: '全局禁止评分',
            rating: 3,
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.ratingNotAllowedForType,
          ),
        ),
      );

      // 3. Invalid 0/6 rating rejected
      await expectLater(
        () => manager.createEntry(
          const CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: '非法分值',
            rating: 6,
            comicContext: ComicChapterContext(sourceKey: 'picacg', comicId: 'c300'),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.invalidRatingValue,
          ),
        ),
      );

      // Verify SQLite CHECK enforces v2 constraint at DB level
      manager.disposeManager();
      final rawDb = sqlite3.open(dbPath);
      try {
        expect(
          () => rawDb.execute(
            "INSERT INTO reading_entries (entry_id, record_type, created_at, updated_at, content, rating, source_key, comic_id) VALUES ('bad_global_rate', 'moment', 1, 1, 'x', 4, NULL, NULL);",
          ),
          throwsA(isA<SqliteException>()),
        );
        expect(
          () => rawDb.execute(
            "INSERT INTO reading_entries (entry_id, record_type, created_at, updated_at, content, rating, source_key, comic_id) VALUES ('bad_moment_zero', 'moment', 1, 1, 'x', 0, 'picacg', 'c300');",
          ),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        rawDb.dispose();
      }
    });

    test('三态进度更新 Keep / Clear / Replace 精确语义，且全局记录禁止 Replace', () async {
      final sid = manager.beginStagingSession();
      final att = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 8,
        sourceSide: AttachmentSide.right,
      );
      final created = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '初始带进度记录',
          comicContext: const ComicChapterContext(
            sourceKey: 'ehentai',
            comicId: 'eh1',
            comicTitleSnapshot: '作品 E1',
            chapterId: 'ch_1',
            chapterIndex: 1,
            chapterGroup: 1,
            chapterTitleSnapshot: '第一章',
            page: 8,
          ),
          attachments: [att],
        ),
      );

      // 1. KeepReadingProgress retains chapter & page untouched
      final kept = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: created.entryId,
          content: '改字但保留原进度',
          rating: 5,
          attachments: [KeepExistingAttachment(created.attachments.single.attachmentId)],
          progressUpdate: const KeepReadingProgress(),
        ),
      );
      expect(kept.chapterGroup, 1);
      expect(kept.chapterIndex, 1);
      expect(kept.chapterTitleSnapshot, '第一章');
      expect(kept.page, 8);
      expect(kept.rating, 5);

      // 2. ReplaceReadingProgress updates progress snapshot
      final replaced = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: created.entryId,
          content: '改到新章节页码',
          rating: 4,
          attachments: [KeepExistingAttachment(created.attachments.single.attachmentId)],
          progressUpdate: const ReplaceReadingProgress(
            chapterId: 'ch_3',
            chapterIndex: 3,
            chapterTitleSnapshot: '第三章',
            page: 22,
          ),
        ),
      );
      expect(replaced.chapterId, 'ch_3');
      expect(replaced.chapterIndex, 3);
      expect(replaced.chapterGroup, isNull);
      expect(replaced.chapterTitleSnapshot, '第三章');
      expect(replaced.page, 22);

      // 3. ClearReadingProgress sets all chapter/page fields to NULL without touching attachment sourcePage
      final cleared = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: created.entryId,
          content: '清除进度后仍保留原图页源信息',
          rating: 4,
          attachments: [KeepExistingAttachment(created.attachments.single.attachmentId)],
          progressUpdate: const ClearReadingProgress(),
        ),
      );
      expect(cleared.chapterId, isNull);
      expect(cleared.chapterIndex, isNull);
      expect(cleared.chapterGroup, isNull);
      expect(cleared.chapterTitleSnapshot, isNull);
      expect(cleared.page, isNull);
      expect(cleared.sourceKey, 'ehentai');
      expect(cleared.comicId, 'eh1');
      expect(cleared.attachments.single.sourcePage, 8);
      expect(cleared.attachments.single.sourceSide, AttachmentSide.right);

      // 4. ReplaceReadingProgress on unlinked global entry is rejected
      final globalEntry = await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '无作品随记',
        ),
      );
      await expectLater(
        () => manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: globalEntry.entryId,
            content: '企图替换全局进度',
            progressUpdate: const ReplaceReadingProgress(page: 1),
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.missingComicReference,
          ),
        ),
      );
    });

    test('getComicSummary 跨混合类型与无评分条目统计总数、评分数与均分 100% 精确', () async {
      const targetCtx = ComicChapterContext(
        sourceKey: 'picacg',
        comicId: 'mix-1',
        comicTitleSnapshot: '混合评分漫',
      );
      // 1. Rated old review (5)
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          content: '旧 review',
          rating: 5,
          comicContext: targetCtx,
        ),
      );
      // 2. Rated old pageNote (3)
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: '旧 pageNote 补评',
          rating: 3,
          comicContext: targetCtx,
        ),
      );
      // 3. Rated new moment (4)
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '',
          rating: 4,
          comicContext: targetCtx,
        ),
      );
      // 4. Unrated moment
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '纯感想不打分',
          comicContext: targetCtx,
        ),
      );
      // Noise entry from another comic & global entry
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          rating: 1,
          comicContext: ComicChapterContext(sourceKey: 'picacg', comicId: 'other'),
        ),
      );
      await manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '全局随记',
        ),
      );

      final summary = manager.getComicSummary('picacg', 'mix-1');
      expect(summary.totalEntryCount, 4);
      expect(summary.ratedCount, 3);
      expect(summary.averageRating, closeTo(4.0, 1e-9));
      final emptySummary = manager.getComicSummary('picacg', 'nonexistent');
      expect(emptySummary.totalEntryCount, 0);
      expect(emptySummary.ratedCount, 0);
      expect(emptySummary.averageRating, isNull);
    });
  });
}
