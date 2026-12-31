import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/reading_timeline/attachment_storage_manager.dart';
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

class _FaultInjectingTimelineFileSystem implements TimelineFileSystem {
  final TimelineFileSystem inner = const IoTimelineFileSystem();

  bool Function(String srcPath, String destPath)? failCopyWhen;
  Future<void> Function(String srcPath, String destPath)? onBeforeCopy;
  bool Function(String path)? failDeleteWhen;
  bool Function(String path)? treatAsUnreadableMetadata;
  bool Function(String path)? simulateLinkWhen;
  DateTime? Function(String path)? customLastModified;

  @override
  bool existsSync(String path) => inner.existsSync(path);

  @override
  bool isDirectorySync(String path) => inner.isDirectorySync(path);

  @override
  int lengthSync(String path) => inner.lengthSync(path);

  @override
  bool isLinkSync(String path) =>
      (simulateLinkWhen?.call(path) ?? false) || inner.isLinkSync(path);

  @override
  DateTime? lastModifiedSync(String path) {
    if (treatAsUnreadableMetadata?.call(path) ?? false) {
      return null;
    }
    final override = customLastModified?.call(path);
    if (override != null) {
      return override;
    }
    return inner.lastModifiedSync(path);
  }

  @override
  Future<void> ensureDirectory(String path) => inner.ensureDirectory(path);

  @override
  Future<void> writeBytes(String path, Uint8List bytes) =>
      inner.writeBytes(path, bytes);

  @override
  Future<Uint8List> readBytes(String path) => inner.readBytes(path);

  @override
  Future<void> copyFile(String srcPath, String destPath) async {
    if (onBeforeCopy != null) {
      await onBeforeCopy!(srcPath, destPath);
    }
    if (failCopyWhen?.call(srcPath, destPath) ?? false) {
      throw FileSystemException('Injected copyFile failure', destPath);
    }
    await inner.copyFile(srcPath, destPath);
  }

  @override
  Future<void> deleteFile(String path) async {
    if (failDeleteWhen?.call(path) ?? false) {
      throw FileSystemException('Injected deleteFile failure', path);
    }
    await inner.deleteFile(path);
  }

  @override
  Future<void> deleteDirectory(String path, {bool recursive = true}) =>
      inner.deleteDirectory(path, recursive: recursive);

  @override
  List<FileSystemEntity> listEntitiesSync(String dirPath) =>
      inner.listEntitiesSync(dirPath);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String mediaRoot;
  late _FaultInjectingTimelineFileSystem faultFs;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_consistency_test_');
    dbPath = p.join(tempDir.path, 'reading_timeline.db');
    mediaRoot = p.join(tempDir.path, 'reading_timeline_media');
    faultFs = _FaultInjectingTimelineFileSystem();
    manager = ReadingTimelineManager.custom(
      dbPath: dbPath,
      mediaRootPath: mediaRoot,
      fileSystem: faultFs,
      stagingPruneMaxAge: const Duration(hours: 24),
      orphanMinAge: const Duration(minutes: 10),
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 2A Two-Phase Consistency, Outbox & Mutex Maintenance', () {
    test('DB commit failure on create rolls back copied attachments while preserving staging drafts', () async {
      final sid = manager.beginStagingSession();
      final staged = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final stagedAbs = manager.storage.resolveSafeMediaPath(staged.stagedRelativePath);
      expect(File(stagedAbs).existsSync(), isTrue);

      manager.beforeCommitHook = (op) {
        if (op == 'createEntry') {
          throw StateError('Simulated SQLite commit failure');
        }
      };

      await expectLater(
        () => manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Should rollback',
            attachments: [staged],
          ),
        ),
        throwsStateError,
      );

      // DB contains 0 entries; attachments/ has 0 files; staging draft is PRESERVED!
      expect(manager.listEntries(const ReadingEntryQuery()).totalCount, 0);
      final attDir = Directory(p.join(mediaRoot, 'attachments'));
      final leftOverFiles = attDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList();
      expect(leftOverFiles, isEmpty);
      expect(File(stagedAbs).existsSync(), isTrue);

      // Clearing failure allows immediate retry using preserved staging draft!
      manager.beforeCommitHook = null;
      final saved = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Retry succeeds',
          attachments: [staged],
        ),
      );
      expect(saved.attachments.length, 1);
      expect(File(stagedAbs).existsSync(), isFalse);
      expect(
        File(
          manager.storage.resolveSafeMediaPath(saved.attachments.single.relativePath),
        ).existsSync(),
        isTrue,
      );
    });

    test('Mid-batch copy failure compensates earlier copied files and keeps staging intact', () async {
      final sid = manager.beginStagingSession();
      final d1 = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final d2 = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      faultFs.failCopyWhen = (_, dest) => dest.contains(d2.attachmentId);

      await expectLater(
        () => manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Second copy fails',
            attachments: [d1, d2],
          ),
        ),
        throwsA(isA<FileSystemException>()),
      );

      // First copied file compensated, staging drafts intact, DB empty
      final attFiles = Directory(p.join(mediaRoot, 'attachments'))
          .listSync(recursive: true)
          .whereType<File>()
          .toList();
      expect(attFiles, isEmpty);
      expect(
        File(manager.storage.resolveSafeMediaPath(d1.stagedRelativePath)).existsSync(),
        isTrue,
      );
      expect(
        File(manager.storage.resolveSafeMediaPath(d2.stagedRelativePath)).existsSync(),
        isTrue,
      );
    });

    test('Edit retains old createdAt/IDs; DB failure keeps old files & drafts; delete failure uses Outbox retry', () async {
      final t0 = DateTime.utc(2026, 5, 1, 10, 0, 0);
      final t1 = DateTime.utc(2026, 5, 1, 12, 0, 0);
      final t2 = DateTime.utc(2026, 5, 1, 14, 0, 0);

      final sInit = manager.beginStagingSession();
      final oldKeep = await manager.stageImageBytes(
        sessionId: sInit,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 1,
        sourceSide: AttachmentSide.left,
      );
      final oldRemove = await manager.stageImageBytes(
        sessionId: sInit,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 2,
        sourceSide: AttachmentSide.right,
      );
      final entry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: 'Original note',
          comicContext: const ComicChapterContext(sourceKey: 'local', comicId: '1'),
          attachments: [oldKeep, oldRemove],
        ),
        now: t0,
      );
      final keepOriginal = entry.attachments[0];
      final removeOriginal = entry.attachments[1];

      // Prepare edit: remove oldRemove, keep oldKeep, add newDraft
      final sEdit = manager.beginStagingSession();
      final newDraft = await manager.stageImageBytes(
        sessionId: sEdit,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      // 1. Fail DB beforeCommit -> new copied attachment rolled back, both old files & staging draft preserved
      manager.beforeCommitHook = (op) {
        if (op == 'updateEntry') {
          throw StateError('Injected DB failure on edit');
        }
      };
      await expectLater(
        () => manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: entry.entryId,
            content: 'Failed edit',
            attachments: [
              KeepExistingAttachment(keepOriginal.attachmentId),
              AddStagedAttachment(newDraft),
            ],
          ),
          now: t1,
        ),
        throwsStateError,
      );
      expect(
        File(manager.storage.resolveSafeMediaPath(keepOriginal.relativePath)).existsSync(),
        isTrue,
      );
      expect(
        File(manager.storage.resolveSafeMediaPath(removeOriginal.relativePath)).existsSync(),
        isTrue,
      );
      expect(
        File(manager.storage.resolveSafeMediaPath(newDraft.stagedRelativePath)).existsSync(),
        isTrue,
      );

      // 2. DB succeeds, but physical deletion of removeOriginal fails -> DB stays committed, Outbox tracks failure
      manager.beforeCommitHook = null;
      final removeAbs = manager.storage.resolveSafeMediaPath(removeOriginal.relativePath);
      faultFs.failDeleteWhen = (path) => p.canonicalize(path) == p.canonicalize(removeAbs);

      final updated = await manager.updateEntry(
        UpdateReadingEntryInput(
          entryId: entry.entryId,
          content: 'Committed edit',
          attachments: [
            AddStagedAttachment(newDraft),
            KeepExistingAttachment(keepOriginal.attachmentId),
          ],
        ),
        now: t1,
      );
      expect(updated.content, 'Committed edit');
      expect(updated.createdAt, t0);
      expect(updated.updatedAt, t1);
      expect(updated.attachments.length, 2);
      // Verify retained attachment kept exact ID, path, and original `t0` createdAt
      final retainedAfter = updated.attachments[1];
      expect(retainedAfter.attachmentId, keepOriginal.attachmentId);
      expect(retainedAfter.relativePath, keepOriginal.relativePath);
      expect(retainedAfter.createdAt, t0);
      expect(retainedAfter.sortOrder, 1);

      // Outbox recorded failed deletion
      final pendingTasks = manager.listPendingCleanupTasks();
      expect(pendingTasks.length, 1);
      expect(pendingTasks.single.relativePath, removeOriginal.relativePath);
      expect(pendingTasks.single.status, AttachmentCleanupStatus.failed);
      expect(pendingTasks.single.retryCount, 1);
      expect(pendingTasks.single.lastError, isNotNull);
      expect(File(removeAbs).existsSync(), isTrue);

      // 3. Clear file fault and retry -> old file deleted and Outbox cleared
      faultFs.failDeleteWhen = null;
      final retryReport = await manager.retryPendingCleanupTasks(now: t2);
      expect(retryReport.processed, 1);
      expect(retryReport.succeeded, 1);
      expect(retryReport.failed, 0);
      expect(manager.listPendingCleanupTasks(), isEmpty);
      expect(File(removeAbs).existsSync(), isFalse);
    });

    test('Canceling one staging session preserves committed attachments and other active staging sessions', () async {
      final sCommit = manager.beginStagingSession();
      final committedDraft = await manager.stageImageBytes(
        sessionId: sCommit,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final entry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Committed',
          attachments: [committedDraft],
        ),
      );
      final committedAbs = manager.storage.resolveSafeMediaPath(
        entry.attachments.single.relativePath,
      );

      final sidA = manager.beginStagingSession();
      final draftA = await manager.stageImageBytes(
        sessionId: sidA,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final sidB = manager.beginStagingSession();
      final draftB = await manager.stageImageBytes(
        sessionId: sidB,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      await manager.cancelStagingSession(sidA);

      expect(
        File(manager.storage.resolveSafeMediaPath(draftA.stagedRelativePath)).existsSync(),
        isFalse,
      );
      expect(
        File(manager.storage.resolveSafeMediaPath(draftB.stagedRelativePath)).existsSync(),
        isTrue,
      );
      expect(File(committedAbs).existsSync(), isTrue);
    });

    test('Delete entry removes entry, multi-level reply tree (deferred FK), attachments & physical files', () async {
      final sid = manager.beginStagingSession();
      final d1 = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final d2 = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final entry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.review,
          content: 'Will delete whole entry',
          rating: 4,
          comicContext: const ComicChapterContext(sourceKey: 'src', comicId: 'c1'),
          attachments: [d1, d2],
        ),
      );
      final r1 = await manager.createReply(entryId: entry.entryId, content: 'R1');
      final r2 = await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: r1.replyId,
        content: 'R2',
      );
      await manager.createReply(
        entryId: entry.entryId,
        parentReplyId: r2.replyId,
        content: 'R3',
      );

      final abs1 = manager.storage.resolveSafeMediaPath(entry.attachments[0].relativePath);
      final abs2 = manager.storage.resolveSafeMediaPath(entry.attachments[1].relativePath);

      await manager.deleteEntry(entry.entryId);

      expect(manager.getEntry(entry.entryId), isNull);
      expect(manager.getReplyTree(entry.entryId), isEmpty);
      expect(File(abs1).existsSync(), isFalse);
      expect(File(abs2).existsSync(), isFalse);
      expect(
        Directory(p.join(mediaRoot, 'attachments', entry.entryId)).existsSync(),
        isFalse,
      );
      expect(manager.listPendingCleanupTasks(), isEmpty);
    });

    test('Startup maintenance: single-flight anti-deadlock, poisoned outbox path blocked, safe orphan GC', () async {
      final baseTime = DateTime.utc(2026, 5, 1, 10, 0, 0);
      final orphanDir = Directory(p.join(mediaRoot, 'attachments', 'orphan_entry'))
        ..createSync(recursive: true);

      // 1. Old orphan file (> 10 min) -> SHOULD be deleted
      final oldOrphan = File(p.join(orphanDir.path, 'old_orphan.png'))
        ..writeAsBytesSync(_kMinimal1x1Png);
      oldOrphan.setLastModifiedSync(baseTime.subtract(const Duration(minutes: 30)));

      // 2. Fresh unindexed file (< 10 min) -> SHOULD be skipped
      final freshOrphan = File(p.join(orphanDir.path, 'fresh_orphan.png'))
        ..writeAsBytesSync(_kMinimal1x1Png);
      freshOrphan.setLastModifiedSync(baseTime.subtract(const Duration(minutes: 2)));

      // 3. Unreadable metadata file -> SHOULD be skipped with warning
      final unreadableOrphan = File(p.join(orphanDir.path, 'unreadable_orphan.png'))
        ..writeAsBytesSync(_kMinimal1x1Png);
      faultFs.treatAsUnreadableMetadata =
          (path) => p.basename(path) == 'unreadable_orphan.png';

      // 4. Stale inactive staging session (> 24h) vs active staging session
      final staleSidDir = Directory(p.join(mediaRoot, 'staging', 'stale_sid'))
        ..createSync(recursive: true);
      File(p.join(staleSidDir.path, 'draft.png')).writeAsBytesSync(_kMinimal1x1Png);
      faultFs.customLastModified = (path) {
        if (p.canonicalize(path) == p.canonicalize(staleSidDir.path)) {
          return baseTime.subtract(const Duration(hours: 48));
        }
        return null;
      };

      final activeSid = manager.beginStagingSession('active_sid_keep');
      await manager.stageImageBytes(
        sessionId: activeSid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      // 5. Poisoned DB outbox path attempting traversal outside mediaRoot
      final outsideFile = File(p.join(tempDir.path, 'outside_poison_target.txt'))
        ..writeAsStringSync('untouched');
      manager.disposeManager();
      final rawDb = sqlite3.open(dbPath);
      rawDb.execute('''
        INSERT INTO attachment_cleanup_tasks (
          task_id, relative_path, entry_id, reason, status, retry_count, created_at, updated_at
        ) VALUES ('poison_1', '../outside_poison_target.txt', NULL, 'orphan_recovery', 'pending', 0, 1, 1);
      ''');
      rawDb.dispose();
      await manager.init();

      // Re-register active session after re-init
      manager.beginStagingSession('active_sid_keep');

      // Single-flight: parallel invocations return the exact same Future without deadlock
      final f1 = manager.runStartupMaintenance(now: baseTime);
      final f2 = manager.runStartupMaintenance(now: baseTime);
      expect(identical(f1, f2), isTrue);

      final report = await f1;
      expect(report.cleanupRetry.processed, 1);
      expect(report.cleanupRetry.failed, 1); // Poisoned path rejected cleanly
      expect(outsideFile.existsSync(), isTrue);

      expect(report.prunedStagingSessions, 1);
      expect(staleSidDir.existsSync(), isFalse);
      expect(
        Directory(p.join(mediaRoot, 'staging', 'active_sid_keep')).existsSync(),
        isTrue,
      );

      expect(report.deletedOrphans, 1);
      expect(oldOrphan.existsSync(), isFalse);
      expect(freshOrphan.existsSync(), isTrue);
      expect(unreadableOrphan.existsSync(), isTrue);
      expect(report.skippedOrphans, 2);
      expect(
        report.warnings.any((w) => w.contains('unreadable_orphan.png')),
        isTrue,
      );
    });

    test('Mutex releases cleanly after queued exceptions, retry single-flight works, and orphan scan serializes behind in-flight writes', () async {
      // 1. Concurrent queued calls where #1 fails sync validation & #2 fails async copy:
      //    #3 MUST still acquire mutex and succeed (no permanent mutex deadlock).
      final sidOk = manager.beginStagingSession();
      final okDraft = await manager.stageImageBytes(
        sessionId: sidOk,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      final sidFail = manager.beginStagingSession();
      final failDraft = await manager.stageImageBytes(
        sessionId: sidFail,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      final asyncStarted = Completer<void>();
      final releaseAsyncCopy = Completer<void>();
      faultFs.onBeforeCopy = (src, dest) async {
        if (dest.contains(failDraft.attachmentId)) {
          if (!asyncStarted.isCompleted) asyncStarted.complete();
          await releaseAsyncCopy.future;
          throw const FileSystemException('Async critical section failure');
        }
      };

      final f1SyncFail = manager.createEntry(
        const CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: '   ',
        ),
      );
      final f2AsyncFail = manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Fails async mid-copy',
          attachments: [failDraft],
        ),
      );
      final f3QueuedSuccess = manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Acquires lock cleanly after prior errors',
          attachments: [okDraft],
        ),
      );

      await expectLater(f1SyncFail, throwsA(isA<ReadingTimelineException>()));
      await asyncStarted.future;
      releaseAsyncCopy.complete();
      await expectLater(f2AsyncFail, throwsA(isA<FileSystemException>()));
      final savedAfterErrors = await f3QueuedSuccess;
      expect(savedAfterErrors.content, 'Acquires lock cleanly after prior errors');

      // 2. Single-flight on retryPendingCleanupTasks returns identical in-flight Future
      final r1 = manager.retryPendingCleanupTasks();
      final r2 = manager.retryPendingCleanupTasks();
      expect(identical(r1, r2), isTrue);
      await r1;

      // 3. runStartupMaintenance queued behind an active write waits until DB commit finishes,
      //    so the newly copied attachment is NOT treated as an orphan even with orphanMinAge == 0.
      faultFs.onBeforeCopy = null;
      final sidRace = manager.beginStagingSession();
      final raceDraft = await manager.stageImageBytes(
        sessionId: sidRace,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      final zeroAgeManager = ReadingTimelineManager.custom(
        dbPath: dbPath,
        mediaRootPath: mediaRoot,
        fileSystem: faultFs,
        orphanMinAge: Duration.zero,
      );
      manager.disposeManager();
      await zeroAgeManager.init();
      manager = zeroAgeManager;

      final copyEntered = Completer<void>();
      final allowCopyFinish = Completer<void>();
      faultFs.onBeforeCopy = (_, dest) async {
        if (dest.contains(raceDraft.attachmentId)) {
          if (!copyEntered.isCompleted) copyEntered.complete();
          await allowCopyFinish.future;
        }
      };

      final createRaceFuture = manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Created while maintenance queued',
          attachments: [raceDraft],
        ),
      );
      await copyEntered.future;

      final maintenanceFuture = manager.runStartupMaintenance();
      allowCopyFinish.complete();

      final raceEntry = await createRaceFuture;
      final maintReport = await maintenanceFuture;
      expect(maintReport.deletedOrphans, 0);
      expect(
        File(
          manager.storage.resolveSafeMediaPath(raceEntry.attachments.single.relativePath),
        ).existsSync(),
        isTrue,
      );
    });
  });
}
