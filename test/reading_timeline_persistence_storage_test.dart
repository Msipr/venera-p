import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/foundation/storage/storage_deletion_service.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/foundation/storage/storage_scanner.dart';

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
  late String dataPath;
  late String cachePath;
  late String dbPath;
  late String mediaRoot;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_persistence_storage_');
    dataPath = p.join(tempDir.path, 'data');
    cachePath = p.join(tempDir.path, 'cache');
    Directory(dataPath).createSync(recursive: true);
    Directory(cachePath).createSync(recursive: true);
    dbPath = p.join(dataPath, 'reading_timeline.db');
    mediaRoot = p.join(dataPath, 'reading_timeline_media');
    StorageDeletionService.customDataPath = dataPath;
    StorageDeletionService.customCachePath = cachePath;
  });

  tearDown(() async {
    StorageDeletionService.customDataPath = null;
    StorageDeletionService.customCachePath = null;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 2A Persistence, Schema Migration & Storage Protection', () {
    test('Observable initError and explicit retry recovery when DB parent is blocked', () async {
      // Point dbPath inside a regular file so Directory creation fails deterministically
      final blockerFile = File(p.join(tempDir.path, 'not_a_dir'))
        ..writeAsStringSync('blocker');
      final badManager = ReadingTimelineManager.custom(
        dbPath: p.join(blockerFile.path, 'reading_timeline.db'),
        mediaRootPath: mediaRoot,
      );

      await expectLater(() => badManager.init(), throwsA(anything));
      expect(badManager.isInitialized, isFalse);
      expect(badManager.initError, isNotNull);

      // Remove blocker and retry explicitly on the same manager instance
      blockerFile.deleteSync();
      await badManager.init();
      expect(badManager.isInitialized, isTrue);
      expect(badManager.initError, isNull);
      badManager.disposeManager();
    });

    test('Close and re-open DB preserves entries, attachments, replies, and enforces user_version', () async {
      final m1 = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await m1.init();

      final t0 = DateTime.utc(2026, 5, 1, 9, 0, 0);
      final sid = m1.beginStagingSession();
      final staged = await m1.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 5,
        sourceSide: AttachmentSide.left,
      );
      final created = await m1.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          content: 'Persisted review',
          rating: 5,
          comicContext: const ComicChapterContext(
            sourceKey: 'local',
            comicId: '12',
            comicTitleSnapshot: 'Offline Gem',
            comicCoverSnapshot: 'cover.jpg',
          ),
          attachments: [staged],
        ),
        now: t0,
      );
      await m1.createReply(
        entryId: created.entryId,
        content: 'Persisted reply',
        now: t0,
      );
      m1.disposeManager();

      // Re-open with brand-new instance
      final m2 = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await m2.init();
      final loaded = m2.getEntry(created.entryId);
      expect(loaded, isNotNull);
      expect(loaded!.content, 'Persisted review');
      expect(loaded.rating, 5);
      expect(loaded.comicCoverSnapshot, 'cover.jpg');
      expect(loaded.attachments.single.sourcePage, 5);
      expect(loaded.replyCount, 1);
      final loadedTree = m2.getReplyTree(created.entryId);
      expect(loadedTree.single.reply.content, 'Persisted reply');
      m2.disposeManager();

      // Verify user_version == 3 and higher unsupported schema version throws
      final rawDb = sqlite3.open(dbPath);
      expect(rawDb.select('PRAGMA user_version;').first['user_version'], 3);
      rawDb.execute('PRAGMA user_version = 99;');
      rawDb.dispose();

      final mFuture = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await expectLater(() => mFuture.init(), throwsStateError);
      expect(mFuture.isInitialized, isFalse);
      expect(mFuture.initError, isA<StateError>());
    });

    test('StorageScanner classifies reading_timeline.db* and reading_timeline_media/ with zero unclassified leakage', () async {
      final manager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await manager.init();

      final sid = manager.beginStagingSession();
      final draft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Scanned moment',
          attachments: [draft],
        ),
      );
      manager.disposeManager();

      // Ensure companion files (-wal, -shm, -journal) and staging/empty subdirs exist for scan verification
      File('$dbPath-wal').writeAsBytesSync(List.filled(512, 1));
      File('$dbPath-shm').writeAsBytesSync(List.filled(256, 2));
      File('$dbPath-journal').writeAsBytesSync(List.filled(128, 3));
      final emptySubdir = Directory(p.join(mediaRoot, 'staging', 'empty_dir'))
        ..createSync(recursive: true);
      expect(emptySubdir.existsSync(), isTrue);

      final snapshot = StorageScanner.executeScanForTesting(
        StorageScanParams(
          dataPath: dataPath,
          cachePath: cachePath,
          runInIsolate: false,
        ),
      );

      final rtDbItem = snapshot.classifiedItems['reading_timeline.db'];
      expect(rtDbItem, isNotNull);
      expect(rtDbItem!.dbGroup?.mainDbExists, isTrue);
      expect(rtDbItem.dbGroup?.companionFiles.keys, containsAll(['-wal', '-shm', '-journal']));
      expect(rtDbItem.fileCount, 4);

      final rtMediaItem = snapshot.classifiedItems['reading_timeline_media'];
      expect(rtMediaItem, isNotNull);
      expect(rtMediaItem!.fileCount, 1);
      expect(rtMediaItem.totalBytes, _kMinimal1x1Png.length);

      expect(snapshot.unclassifiedFiles, isEmpty);
      expect(snapshot.unclassifiedRollup, isEmpty);
      expect(snapshot.isPhysicallyConserved, isTrue);
    });

    test('StorageDeletionService protects DB, companions, media root, files, and empty dirs across both category & unclassified paths', () async {
      final manager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await manager.init();
      final sid = manager.beginStagingSession();
      final draft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final entry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Protected entry',
          attachments: [draft],
        ),
      );
      final attRelPath = entry.attachments.single.relativePath;
      final attAbsPath = manager.storage.resolveSafeMediaPath(attRelPath);
      manager.disposeManager();

      final walFile = File('$dbPath-wal')..writeAsBytesSync([1, 2, 3]);
      final shmFile = File('$dbPath-shm')..writeAsBytesSync([1, 2, 3]);
      final journalFile = File('$dbPath-journal')..writeAsBytesSync([1, 2, 3]);
      final emptyMediaSubdir = Directory(p.join(mediaRoot, 'attachments', 'empty_keep'))
        ..createSync(recursive: true);

      final protectedItems = <StorageFileItem>[
        // DB & companions
        StorageFileItem(
          path: dbPath,
          name: 'reading_timeline.db',
          bytes: File(dbPath).lengthSync(),
          extension: '.db',
          directoryPath: dataPath,
          categoryId: 'unclassified',
        ),
        StorageFileItem(
          path: walFile.path,
          name: 'reading_timeline.db-wal',
          bytes: walFile.lengthSync(),
          extension: '.db-wal',
          directoryPath: dataPath,
          categoryId: 'unclassified',
        ),
        StorageFileItem(
          path: shmFile.path,
          name: 'reading_timeline.db-shm',
          bytes: shmFile.lengthSync(),
          extension: '.db-shm',
          directoryPath: dataPath,
          categoryId: 'unclassified',
        ),
        StorageFileItem(
          path: journalFile.path,
          name: 'reading_timeline.db-journal',
          bytes: journalFile.lengthSync(),
          extension: '.db-journal',
          directoryPath: dataPath,
          categoryId: 'unclassified',
        ),
        // reading_timeline_media root directory (via All Files browser -> categoryId = 'unclassified')
        StorageFileItem(
          path: mediaRoot,
          name: 'reading_timeline_media',
          bytes: _kMinimal1x1Png.length,
          extension: '',
          directoryPath: dataPath,
          categoryId: 'unclassified',
          isDirectory: true,
        ),
        // Attachment file via dedicated category
        StorageFileItem(
          path: attAbsPath,
          name: p.basename(attAbsPath),
          bytes: _kMinimal1x1Png.length,
          extension: '.png',
          directoryPath: p.dirname(attAbsPath),
          categoryId: 'reading_timeline_media',
        ),
        // Attachment file via All Files browser ('unclassified')
        StorageFileItem(
          path: attAbsPath,
          name: p.basename(attAbsPath),
          bytes: _kMinimal1x1Png.length,
          extension: '.png',
          directoryPath: p.dirname(attAbsPath),
          categoryId: 'unclassified',
        ),
        // Empty subdir under reading_timeline_media via 'unclassified'
        StorageFileItem(
          path: emptyMediaSubdir.path,
          name: 'empty_keep',
          bytes: 0,
          extension: '',
          directoryPath: p.dirname(emptyMediaSubdir.path),
          categoryId: 'unclassified',
          isDirectory: true,
        ),
      ];

      for (final item in protectedItems) {
        expect(StorageDeletionService.isProtectedAsset(item), isTrue, reason: item.path);
        final (allowed, reason) = StorageDeletionService.canDelete(item);
        expect(allowed, isFalse, reason: item.path);
        expect(reason, isNotNull);
        expect(reason!.trim(), isNotEmpty);
      }

      // Real batch deletion MUST reject every single item and preserve all disk assets!
      final deleteResult = await StorageDeletionService.deleteItems(
        items: protectedItems,
        autoRefreshStorage: false,
      );
      expect(deleteResult.success, isFalse);
      expect(deleteResult.deletedFiles, 0);
      expect(deleteResult.failures.length, protectedItems.length);
      expect(File(dbPath).existsSync(), isTrue);
      expect(walFile.existsSync(), isTrue);
      expect(shmFile.existsSync(), isTrue);
      expect(journalFile.existsSync(), isTrue);
      expect(Directory(mediaRoot).existsSync(), isTrue);
      expect(File(attAbsPath).existsSync(), isTrue);
      expect(emptyMediaSubdir.existsSync(), isTrue);
    });
  });

  group('Phase 3A v1 -> v2 Migration, Structural Checks, Rollback & Legacy PageNote', () {
    void seedRealV1Database(String targetDbPath, String targetMediaRoot) {
      final db = sqlite3.open(targetDbPath);
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('''
        CREATE TABLE reading_entries (
          entry_id TEXT PRIMARY KEY,
          record_type TEXT NOT NULL
            CHECK (record_type IN ('moment', 'pageNote', 'review')),
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          content TEXT NOT NULL DEFAULT '',
          rating INTEGER
            CHECK (
              rating IS NULL OR
              (rating BETWEEN 1 AND 5 AND record_type = 'review')
            ),
          source_key TEXT,
          comic_id TEXT,
          comic_title_snapshot TEXT,
          comic_cover_snapshot TEXT,
          chapter_id TEXT,
          chapter_index INTEGER
            CHECK (chapter_index IS NULL OR chapter_index >= 1),
          chapter_group INTEGER
            CHECK (chapter_group IS NULL OR chapter_group >= 1),
          chapter_title_snapshot TEXT,
          page INTEGER
            CHECK (page IS NULL OR page >= 1),
          CHECK (
            (source_key IS NULL AND comic_id IS NULL) OR
            (source_key IS NOT NULL AND comic_id IS NOT NULL
              AND length(trim(source_key)) > 0
              AND length(trim(comic_id)) > 0)
          ),
          CHECK (
            record_type = 'moment' OR
            (source_key IS NOT NULL AND comic_id IS NOT NULL)
          ),
          CHECK (
            (chapter_id IS NULL AND chapter_index IS NULL AND chapter_group IS NULL AND chapter_title_snapshot IS NULL AND page IS NULL)
            OR (source_key IS NOT NULL AND comic_id IS NOT NULL)
          ),
          CHECK (chapter_group IS NULL OR chapter_index IS NOT NULL)
        );
      ''');
      db.execute('''
        CREATE TABLE reading_attachments (
          attachment_id TEXT PRIMARY KEY,
          entry_id TEXT NOT NULL
            REFERENCES reading_entries(entry_id) ON DELETE CASCADE,
          sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
          relative_path TEXT NOT NULL UNIQUE
            CHECK (
              length(trim(relative_path)) > 0 AND
              relative_path LIKE 'attachments/%'
            ),
          mime_type TEXT NOT NULL
            CHECK (mime_type IN (
              'image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/bmp'
            )),
          file_size INTEGER NOT NULL CHECK (file_size > 0),
          width INTEGER NOT NULL CHECK (width > 0),
          height INTEGER NOT NULL CHECK (height > 0),
          source_type TEXT NOT NULL
            CHECK (source_type IN ('localPick', 'readerPage')),
          source_page INTEGER CHECK (source_page IS NULL OR source_page >= 1),
          source_side TEXT CHECK (
            source_side IS NULL OR
            source_side IN ('left', 'right', 'single')
          ),
          created_at INTEGER NOT NULL,
          CHECK (
            source_type != 'localPick' OR
            (source_page IS NULL AND source_side IS NULL)
          )
        );
      ''');
      db.execute('''
        CREATE TABLE reading_replies (
          reply_id TEXT PRIMARY KEY,
          entry_id TEXT NOT NULL
            REFERENCES reading_entries(entry_id) ON DELETE CASCADE,
          parent_reply_id TEXT,
          content TEXT NOT NULL DEFAULT '',
          is_deleted INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0, 1)),
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          UNIQUE (entry_id, reply_id),
          FOREIGN KEY (entry_id, parent_reply_id)
            REFERENCES reading_replies(entry_id, reply_id)
            ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED,
          CHECK (parent_reply_id IS NULL OR parent_reply_id != reply_id),
          CHECK (
            (is_deleted = 1 AND content = '') OR
            (is_deleted = 0 AND length(trim(content)) > 0)
          )
        );
      ''');
      db.execute('''
        CREATE TABLE attachment_cleanup_tasks (
          task_id TEXT PRIMARY KEY,
          relative_path TEXT NOT NULL CHECK (length(trim(relative_path)) > 0),
          entry_id TEXT,
          reason TEXT NOT NULL CHECK (reason IN ('entry_edit_removed', 'entry_deleted', 'orphan_recovery')),
          status TEXT NOT NULL CHECK (status IN ('pending', 'failed')),
          retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
          last_error TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      db.execute(
        'CREATE INDEX idx_reading_entries_timeline ON reading_entries (created_at DESC, entry_id DESC);',
      );
      db.execute(
        'CREATE INDEX idx_reading_entries_type_timeline ON reading_entries (record_type, created_at DESC, entry_id DESC);',
      );
      db.execute(
        'CREATE INDEX idx_reading_entries_comic ON reading_entries (source_key, comic_id, created_at DESC, entry_id DESC);',
      );
      db.execute(
        'CREATE UNIQUE INDEX idx_reading_attachments_entry_order ON reading_attachments (entry_id, sort_order ASC);',
      );
      db.execute(
        'CREATE INDEX idx_reading_replies_entry ON reading_replies (entry_id, created_at ASC, reply_id ASC);',
      );
      db.execute(
        'CREATE INDEX idx_reading_replies_parent ON reading_replies (parent_reply_id);',
      );
      db.execute(
        'CREATE INDEX idx_cleanup_tasks_status_updated ON attachment_cleanup_tasks (status, updated_at ASC);',
      );
      db.execute(
        'CREATE INDEX idx_cleanup_tasks_relpath ON attachment_cleanup_tasks (relative_path);',
      );

      // Seed v1 rows: global moment, legacy pageNote, legacy review
      db.execute(
        "INSERT INTO reading_entries VALUES ('e_moment', 'moment', 1000, 1000, 'v1 moment', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);",
      );
      db.execute(
        "INSERT INTO reading_entries VALUES ('e_pagenote', 'pageNote', 2000, 2000, 'v1 pageNote', NULL, 'picacg', 'comic1', '测试漫画', 'c.jpg', 'ch2', 2, 1, '第2话', 19);",
      );
      db.execute(
        "INSERT INTO reading_entries VALUES ('e_review', 'review', 3000, 3000, 'v1 review', 5, 'picacg', 'comic1', '测试漫画', 'c.jpg', NULL, NULL, NULL, NULL, NULL);",
      );

      // Physical attachment files + attachment rows (`readerPage` & `localPick`)
      final relReader = 'attachments/e_pagenote/att_reader.png';
      final relLocal = 'attachments/e_moment/att_local.png';
      for (final rel in [relReader, relLocal]) {
        final f = File(p.join(targetMediaRoot, rel));
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(_kMinimal1x1Png);
      }
      db.execute(
        "INSERT INTO reading_attachments VALUES ('att_r', 'e_pagenote', 0, '$relReader', 'image/png', ${_kMinimal1x1Png.length}, 1, 1, 'readerPage', 19, 'left', 2000);",
      );
      db.execute(
        "INSERT INTO reading_attachments VALUES ('att_l', 'e_moment', 0, '$relLocal', 'image/png', ${_kMinimal1x1Png.length}, 1, 1, 'localPick', NULL, NULL, 1000);",
      );

      // Multi-level reply tree under e_pagenote with soft-deleted root + active child
      db.execute(
        "INSERT INTO reading_replies VALUES ('rep_root', 'e_pagenote', NULL, '', 1, 2100, 2200);",
      );
      db.execute(
        "INSERT INTO reading_replies VALUES ('rep_child', 'e_pagenote', 'rep_root', '子回复内容', 0, 2300, 2300);",
      );
      db.execute('PRAGMA user_version = 1;');
      db.dispose();
    }

    test('Real v1 -> v2 migration preserves data/schema/FKs and allows rating + clearing progress on legacy pageNote', () async {
      seedRealV1Database(dbPath, mediaRoot);

      final manager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await manager.init();

      // Verify data & reply tree integrity through manager API
      final pageNote = manager.getEntry('e_pagenote')!;
      expect(pageNote.recordType, ReadingRecordType.pageNote);
      expect(pageNote.createdAt.millisecondsSinceEpoch, 2000);
      expect(pageNote.chapterGroup, 1);
      expect(pageNote.chapterIndex, 2);
      expect(pageNote.page, 19);
      expect(pageNote.attachments.single.sourceType, AttachmentSourceType.readerPage);
      expect(pageNote.attachments.single.sourcePage, 19);
      expect(pageNote.attachments.single.sourceSide, AttachmentSide.left);
      expect(pageNote.replyCount, 1);

      final replyTree = manager.getReplyTree('e_pagenote');
      expect(replyTree.single.reply.isDeleted, isTrue);
      expect(replyTree.single.children.single.reply.content, '子回复内容');

      final review = manager.getEntry('e_review')!;
      expect(review.recordType, ReadingRecordType.review);
      expect(review.rating, 5);

      final moment = manager.getEntry('e_moment')!;
      expect(moment.recordType, ReadingRecordType.moment);
      expect(moment.attachments.single.sourceType, AttachmentSourceType.localPick);

      // Dedicated legacy pageNote test: add 1-5 star rating & ClearReadingProgress
      final updatedPageNote = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: 'e_pagenote',
          expectedRecordType: ReadingRecordType.pageNote,
          content: '补评并移除章节页码后的旧页评',
          rating: 4,
          attachments: [KeepExistingAttachment(pageNote.attachments.single.attachmentId)],
          progressUpdate: const ClearReadingProgress(),
        ),
        now: DateTime.fromMillisecondsSinceEpoch(5000, isUtc: true),
      );
      expect(updatedPageNote.recordType, ReadingRecordType.pageNote);
      expect(updatedPageNote.createdAt.millisecondsSinceEpoch, 2000);
      expect(updatedPageNote.rating, 4);
      expect(updatedPageNote.chapterId, isNull);
      expect(updatedPageNote.chapterIndex, isNull);
      expect(updatedPageNote.chapterGroup, isNull);
      expect(updatedPageNote.chapterTitleSnapshot, isNull);
      expect(updatedPageNote.page, isNull);
      // Attachment's sourcePage/sourceSide & physical file remain untouched!
      expect(updatedPageNote.attachments.single.sourcePage, 19);
      expect(updatedPageNote.attachments.single.sourceSide, AttachmentSide.left);
      final rawAttFile = File(
        manager.storage.resolveSafeMediaPath(updatedPageNote.attachments.single.relativePath),
      );
      expect(rawAttFile.existsSync(), isTrue);

      manager.disposeManager();

      // Inspect migrated SQLite catalog structure directly
      final rawDb = sqlite3.open(dbPath);
      try {
        expect(rawDb.select('PRAGMA user_version;').first['user_version'], 3);
        expect(rawDb.select('PRAGMA foreign_key_check;'), isEmpty);

        final tempTables = rawDb.select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='reading_entries_v2';",
        );
        expect(tempTables, isEmpty);

        final cols = rawDb
            .select('PRAGMA table_info(reading_entries);')
            .map((r) => r['name'] as String)
            .toList();
        expect(cols, [
          'entry_id',
          'record_type',
          'created_at',
          'updated_at',
          'content',
          'rating',
          'source_key',
          'comic_id',
          'comic_title_snapshot',
          'comic_cover_snapshot',
          'chapter_id',
          'chapter_index',
          'chapter_group',
          'chapter_title_snapshot',
          'page',
        ]);
        expect(cols.contains('is_deleted'), isFalse);

        final indexes = rawDb
            .select('PRAGMA index_list(reading_entries);')
            .map((r) => r['name'] as String)
            .toSet();
        expect(
          indexes,
          containsAll([
            'idx_reading_entries_timeline',
            'idx_reading_entries_type_timeline',
            'idx_reading_entries_comic',
          ]),
        );

        final attFks = rawDb.select('PRAGMA foreign_key_list(reading_attachments);');
        expect(attFks.single['table'], 'reading_entries');

        final repFks = rawDb.select('PRAGMA foreign_key_list(reading_replies);');
        expect(repFks.map((r) => r['table']).toSet(), {'reading_entries', 'reading_replies'});
      } finally {
        rawDb.dispose();
      }
    });

    test('Pre-commit v1 -> v2 migration failure rolls back cleanly without corrupting v1 DB and succeeds on retry', () async {
      seedRealV1Database(dbPath, mediaRoot);

      final failingManager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
        beforeMigrationCommitHook: () => throw StateError('Simulated pre-commit migration error'),
      );
      await expectLater(() => failingManager.init(), throwsStateError);
      expect(failingManager.isInitialized, isFalse);
      expect(failingManager.initError, isA<StateError>());

      // Original v1 DB MUST still be untouched at version 1 with zero orphaned temp table
      final inspectDb = sqlite3.open(dbPath);
      try {
        expect(inspectDb.select('PRAGMA user_version;').first['user_version'], 1);
        expect(
          inspectDb.select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name='reading_entries_v2';",
          ),
          isEmpty,
        );
        expect(inspectDb.select('SELECT COUNT(*) AS cnt FROM reading_entries;').first['cnt'], 3);
        expect(inspectDb.select('SELECT COUNT(*) AS cnt FROM reading_attachments;').first['cnt'], 2);
        expect(inspectDb.select('SELECT COUNT(*) AS cnt FROM reading_replies;').first['cnt'], 2);
      } finally {
        inspectDb.dispose();
      }

      // Retry without fault hook succeeds and upgrades cleanly to v2
      final retryManager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await retryManager.init();
      expect(retryManager.isInitialized, isTrue);
      expect(retryManager.getComicSummary('picacg', 'comic1').totalEntryCount, 2);
      expect(retryManager.getEntry('e_moment')?.content, 'v1 moment');
      retryManager.disposeManager();

      final verifyDb = sqlite3.open(dbPath);
      expect(verifyDb.select('PRAGMA user_version;').first['user_version'], 3);
      expect(verifyDb.select('PRAGMA foreign_key_check;'), isEmpty);
      verifyDb.dispose();
    });

    test('v2 -> v3 migration creates tag tables atomically and rolls back cleanly on pre-commit failure', () async {
      final dbPath = p.join(tempDir.path, 'v2_to_v3.db');
      final mediaRoot = p.join(tempDir.path, 'media_v2_to_v3');

      final raw = sqlite3.open(dbPath);
      raw.execute('''
        CREATE TABLE reading_entries (
          entry_id TEXT PRIMARY KEY,
          record_type TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          content TEXT NOT NULL DEFAULT '',
          rating INTEGER,
          source_key TEXT,
          comic_id TEXT,
          comic_title_snapshot TEXT,
          comic_cover_snapshot TEXT,
          chapter_id TEXT,
          chapter_index INTEGER,
          chapter_group INTEGER,
          chapter_title_snapshot TEXT,
          page INTEGER
        );
      ''');
      raw.execute('''
        CREATE TABLE reading_attachments (
          attachment_id TEXT PRIMARY KEY,
          entry_id TEXT NOT NULL REFERENCES reading_entries(entry_id) ON DELETE CASCADE,
          sort_order INTEGER NOT NULL,
          relative_path TEXT NOT NULL UNIQUE,
          mime_type TEXT NOT NULL,
          file_size INTEGER NOT NULL,
          width INTEGER NOT NULL,
          height INTEGER NOT NULL,
          source_type TEXT NOT NULL,
          source_page INTEGER,
          source_side TEXT,
          created_at INTEGER NOT NULL
        );
      ''');
      raw.execute('''
        CREATE TABLE reading_replies (
          reply_id TEXT PRIMARY KEY,
          entry_id TEXT NOT NULL REFERENCES reading_entries(entry_id) ON DELETE CASCADE,
          parent_reply_id TEXT,
          content TEXT NOT NULL DEFAULT '',
          is_deleted INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      raw.execute('''
        CREATE TABLE attachment_cleanup_tasks (
          task_id TEXT PRIMARY KEY,
          relative_path TEXT NOT NULL,
          entry_id TEXT,
          reason TEXT NOT NULL,
          status TEXT NOT NULL,
          retry_count INTEGER NOT NULL DEFAULT 0,
          last_error TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      raw.execute(
        '''
        INSERT INTO reading_entries (
          entry_id, record_type, created_at, updated_at, content
        ) VALUES ('e_v2', 'moment', ?, ?, 'v2 entry');
        ''',
        [now, now],
      );
      raw.execute('PRAGMA user_version = 2;');
      raw.dispose();

      final failManager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
        beforeMigrationCommitHook: () => throw StateError('injected v2->v3 crash'),
      );
      await expectLater(() => failManager.init(), throwsStateError);
      expect(failManager.isInitialized, isFalse);

      final rolledBack = sqlite3.open(dbPath);
      expect(rolledBack.select('PRAGMA user_version;').first['user_version'], 2);
      expect(
        rolledBack.select("SELECT name FROM sqlite_master WHERE type='table' AND name='reading_tags';"),
        isEmpty,
      );
      expect(
        rolledBack.select("SELECT name FROM sqlite_master WHERE type='table' AND name='reading_entry_tags';"),
        isEmpty,
      );
      rolledBack.dispose();

      final okManager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
      );
      await okManager.init();
      expect(okManager.isInitialized, isTrue);
      expect(okManager.getEntry('e_v2')?.content, 'v2 entry');
      okManager.disposeManager();

      final migrated = sqlite3.open(dbPath);
      expect(migrated.select('PRAGMA user_version;').first['user_version'], 3);
      expect(migrated.select('PRAGMA foreign_key_check;'), isEmpty);
      expect(
        migrated.select("SELECT name FROM sqlite_master WHERE type='table' AND name='reading_tags';"),
        isNotEmpty,
      );
      expect(
        migrated.select("SELECT name FROM sqlite_master WHERE type='table' AND name='reading_entry_tags';"),
        isNotEmpty,
      );
      migrated.dispose();
    });
  });
}
