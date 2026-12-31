import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../app.dart';
import '../log.dart';
import 'attachment_storage_manager.dart';
import 'attachment_validator.dart';
import 'reading_timeline_db.dart';
import 'reading_timeline_models.dart';

/// FIFO async mutex ensuring exclusive coordination across writes, deletes, retries, and startup maintenance.
class _AsyncMutex {
  Future<void> _tail = Future<void>.value();

  Future<T> synchronized<T>(Future<T> Function() action) async {
    final prev = _tail;
    final next = Completer<void>();
    _tail = next.future;
    try {
      await prev;
      return await action();
    } finally {
      if (!next.isCompleted) {
        next.complete();
      }
    }
  }
}

/// Unified Phase 2A coordinator for Reading Timeline DB persistence and attachment storage.
class ReadingTimelineManager with ChangeNotifier {
  static final ReadingTimelineManager instance = ReadingTimelineManager._default();
  static const Uuid _uuid = Uuid();

  final String? _explicitDbPath;
  final String? _explicitMediaRootPath;
  final TimelineFileSystem _fileSystem;
  final ImageDimensionsProbe? _imageProbe;
  final Duration stagingPruneMaxAge;
  final Duration orphanMinAge;

  final _AsyncMutex _mutex = _AsyncMutex();

  ReadingTimelineDatabase? _db;
  AttachmentStorageManager? _storage;

  bool _isInitialized = false;
  Object? _initError;

  Future<CleanupRetryReport>? _inFlightCleanupRetry;
  Future<StartupMaintenanceReport>? _inFlightStartupMaintenance;

  @visibleForTesting
  void Function(String operation)? beforeCommitHook;

  @visibleForTesting
  void Function()? beforeMigrationCommitHook;

  ReadingTimelineManager._default()
    : _explicitDbPath = null,
      _explicitMediaRootPath = null,
      _fileSystem = const IoTimelineFileSystem(),
      _imageProbe = null,
      stagingPruneMaxAge = const Duration(hours: 24),
      orphanMinAge = const Duration(minutes: 10);

  /// Creates an isolated instance with explicitly injected DB & media paths for testing or scoped use.
  ReadingTimelineManager.custom({
    required String dbPath,
    required String mediaRootPath,
    TimelineFileSystem? fileSystem,
    ImageDimensionsProbe? imageProbe,
    this.stagingPruneMaxAge = const Duration(hours: 24),
    this.orphanMinAge = const Duration(minutes: 10),
    this.beforeCommitHook,
    this.beforeMigrationCommitHook,
  }) : _explicitDbPath = dbPath,
       _explicitMediaRootPath = mediaRootPath,
       _fileSystem = fileSystem ?? const IoTimelineFileSystem(),
       _imageProbe = imageProbe;

  bool get isInitialized => _isInitialized;

  Object? get initError => _initError;

  String get resolvedDbPath =>
      _explicitDbPath ?? p.join(App.dataPath, 'reading_timeline.db');

  String get resolvedMediaRootPath =>
      _explicitMediaRootPath ?? p.join(App.dataPath, 'reading_timeline_media');

  AttachmentStorageManager get storage {
    final s = _storage;
    if (s == null || !_isInitialized) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.notInitialized,
        'ReadingTimelineManager is not initialized',
      );
    }
    return s;
  }

  ReadingTimelineDatabase get _requireDb {
    final db = _db;
    if (db == null || !_isInitialized || !db.isOpen) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.notInitialized,
        'ReadingTimelineManager is not initialized',
      );
    }
    return db;
  }

  /// Opens `reading_timeline.db` and ensures `reading_timeline_media/` directories exist.
  ///
  /// Records [initError] on failure and allows explicit subsequent retries.
  Future<void> init() async {
    if (_isInitialized) return;
    _initError = null;
    try {
      final db = ReadingTimelineDatabase(
        dbPath: resolvedDbPath,
        beforeCommitHookProvider: () => beforeCommitHook,
        beforeMigrationCommitHookProvider: () => beforeMigrationCommitHook,
      );
      db.open();

      final storageManager = AttachmentStorageManager(
        mediaRootPath: resolvedMediaRootPath,
        fileSystem: _fileSystem,
        imageProbe: _imageProbe,
      );
      await storageManager.ensureInitialized();

      _db = db;
      _storage = storageManager;
      _isInitialized = true;
    } catch (e, s) {
      _initError = e;
      try {
        _db?.close();
      } catch (_) {}
      _db = null;
      _storage = null;
      _isInitialized = false;
      Log.error('ReadingTimeline', 'Failed to initialize ReadingTimelineManager: $e', s);
      rethrow;
    }
  }

  void disposeManager() {
    _db?.close();
    _db = null;
    _storage = null;
    _isInitialized = false;
  }

  @override
  void dispose() {
    disposeManager();
    super.dispose();
  }

  /// Begins a dedicated staging session for preparing attachments prior to save/edit.
  String beginStagingSession([String? customSessionId]) =>
      storage.beginStagingSession(customSessionId);

  /// Stages an image byte buffer after Magic Bytes & pixel dimensions validation.
  Future<StagedAttachmentDraft> stageImageBytes({
    required String sessionId,
    required Uint8List bytes,
    required AttachmentSourceType sourceType,
    int? sourcePage,
    AttachmentSide? sourceSide,
    DateTime? now,
  }) => storage.prepareStagingFromBytes(
    sessionId: sessionId,
    bytes: bytes,
    sourceType: sourceType,
    sourcePage: sourcePage,
    sourceSide: sourceSide,
    now: now,
  );

  /// Stages an image from a local file path (blocking symlink sources).
  Future<StagedAttachmentDraft> stageImageFile({
    required String sessionId,
    required String sourceFilePath,
    required AttachmentSourceType sourceType,
    int? sourcePage,
    AttachmentSide? sourceSide,
    DateTime? now,
  }) => storage.prepareStagingFromFile(
    sessionId: sessionId,
    sourceFilePath: sourceFilePath,
    sourceType: sourceType,
    sourcePage: sourcePage,
    sourceSide: sourceSide,
    now: now,
  );

  /// Cancels a staging session, removing ONLY that session's staging files.
  Future<void> cancelStagingSession(String sessionId) =>
      storage.cancelStagingSession(sessionId);

  /// Creates a new Reading Timeline entry using copy-based two-phase consistency.
  Future<ReadingEntry> createEntry(
    CreateReadingEntryInput input, {
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final db = _requireDb;
      final store = storage;
      final timestamp = (now ?? DateTime.now()).toUtc();
      final normalizedContext =
          ReadingEntryValidator.normalizeContext(input.comicContext);

      ReadingEntryValidator.validateFinalEntryState(
        recordType: input.recordType,
        content: input.content,
        rating: input.rating,
        comicContext: normalizedContext,
        attachmentCount: input.attachments.length,
        attachmentMetas: input.attachments
            .map(
              (a) => (
                sourceType: a.sourceType,
                sourcePage: a.sourcePage,
                sourceSide: a.sourceSide,
              ),
            )
            .toList(growable: false),
      );
      ReadingEntryValidator.validateTagDrafts(input.tagDrafts);

      final entryId = _uuid.v4();
      final copiedRelPaths = await store.copyStagedToAttachments(
        entryId: entryId,
        drafts: input.attachments,
      );

      final attachments = <ReadingAttachment>[];
      for (var i = 0; i < input.attachments.length; i++) {
        final draft = input.attachments[i];
        attachments.add(
          ReadingAttachment(
            attachmentId: draft.attachmentId,
            entryId: entryId,
            sortOrder: i,
            relativePath: copiedRelPaths[i],
            mimeType: draft.mimeType,
            fileSize: draft.fileSize,
            width: draft.width,
            height: draft.height,
            sourceType: draft.sourceType,
            sourcePage: draft.sourcePage,
            sourceSide: draft.sourceSide,
            createdAt: timestamp,
          ),
        );
      }

      final entry = ReadingEntry(
        entryId: entryId,
        recordType: input.recordType,
        createdAt: timestamp,
        updatedAt: timestamp,
        content: input.content,
        rating: input.rating,
        comicContext: normalizedContext,
        attachments: List.unmodifiable(attachments),
        replyCount: 0,
      );

      try {
        final saved = db.insertEntryTransaction(
          entry: entry,
          attachments: attachments,
          tagDrafts: input.tagDrafts,
          tagIdAllocator: () => _uuid.v4(),
        );
        await store.completeStagingSessions(
          input.attachments.map((d) => d.sessionId),
        );
        notifyListeners();
        return saved;
      } catch (e) {
        // DB failed/rolled back: delete ONLY newly copied files in `attachments/`; preserve `staging/` drafts!
        final failedRollback = await store.rollbackCopiedAttachments(copiedRelPaths);
        for (final rel in failedRollback) {
          _tryRecordOrphanCleanupTask(db, rel, entryId, timestamp);
        }
        rethrow;
      }
    });
  }

  /// Edits an existing entry (preserving `recordType`, `createdAt`, and retained attachment metadata).
  Future<ReadingEntry> updateEntry(
    UpdateReadingEntryInput input, {
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final db = _requireDb;
      final store = storage;
      final timestamp = (now ?? DateTime.now()).toUtc();

      // Pre-check entry existence and validation prior to copying new files.
      final existing = db.getEntry(input.entryId);
      if (existing == null) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.entryNotFound,
          'ReadingEntry not found: ${input.entryId}',
        );
      }
      if (input.expectedRecordType != null &&
          input.expectedRecordType != existing.recordType) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.immutableRecordType,
          'Cannot change recordType from ${existing.recordType.wireName} to ${input.expectedRecordType!.wireName}',
        );
      }

      final existingById = {
        for (final a in existing.attachments) a.attachmentId: a,
      };
      final stagedDrafts = <StagedAttachmentDraft>[];
      final previewMetas =
          <({AttachmentSourceType sourceType, int? sourcePage, AttachmentSide? sourceSide})>[];
      final seenKeep = <String>{};
      final seenNew = <String>{};

      for (final item in input.attachments) {
        switch (item) {
          case KeepExistingAttachment(:final attachmentId):
            if (!seenKeep.add(attachmentId)) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.duplicateAttachmentOrder,
                'Duplicate retained attachmentId: $attachmentId',
              );
            }
            final found = existingById[attachmentId];
            if (found == null) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.invalidAttachmentSelection,
                'Retained attachment $attachmentId does not belong to ${input.entryId}',
              );
            }
            previewMetas.add((
              sourceType: found.sourceType,
              sourcePage: found.sourcePage,
              sourceSide: found.sourceSide,
            ));
          case AddStagedAttachment(:final draft):
            if (!seenNew.add(draft.attachmentId)) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.duplicateAttachmentOrder,
                'Duplicate staged attachmentId: ${draft.attachmentId}',
              );
            }
            stagedDrafts.add(draft);
            previewMetas.add((
              sourceType: draft.sourceType,
              sourcePage: draft.sourcePage,
              sourceSide: draft.sourceSide,
            ));
        }
      }

      final updatedContext = input.resolveUpdatedContext(existing.comicContext);

      ReadingEntryValidator.validateFinalEntryState(
        recordType: existing.recordType,
        content: input.content,
        rating: input.rating,
        comicContext: updatedContext,
        attachmentCount: input.attachments.length,
        attachmentMetas: previewMetas,
      );
      if (input.tagDrafts != null) {
        ReadingEntryValidator.validateTagDrafts(input.tagDrafts!);
      }

      final copiedNewRelPaths = await store.copyStagedToAttachments(
        entryId: input.entryId,
        drafts: stagedDrafts,
      );

      final stagedNewById = <String, ReadingAttachment>{};
      for (var i = 0; i < stagedDrafts.length; i++) {
        final draft = stagedDrafts[i];
        stagedNewById[draft.attachmentId] = ReadingAttachment(
          attachmentId: draft.attachmentId,
          entryId: input.entryId,
          sortOrder: i,
          relativePath: copiedNewRelPaths[i],
          mimeType: draft.mimeType,
          fileSize: draft.fileSize,
          width: draft.width,
          height: draft.height,
          sourceType: draft.sourceType,
          sourcePage: draft.sourcePage,
          sourceSide: draft.sourceSide,
          createdAt: timestamp,
        );
      }

      final removedCount = existing.attachments
          .where((a) => !seenKeep.contains(a.attachmentId))
          .length;
      final taskIds = List.generate(removedCount, (_) => _uuid.v4());

      late final ({ReadingEntry entry, List<AttachmentCleanupTask> cleanupTasks})
          committed;
      try {
        committed = db.updateEntryTransaction(
          input: input,
          stagedNewAttachmentsById: stagedNewById,
          cleanupTaskIdsForRemoved: taskIds,
          now: timestamp,
          tagIdAllocator: () => _uuid.v4(),
        );
      } catch (_) {
        // DB failed: roll back ONLY newly copied files; keep old attachments AND keep staging drafts!
        final failedRollback =
            await store.rollbackCopiedAttachments(copiedNewRelPaths);
        for (final rel in failedRollback) {
          _tryRecordOrphanCleanupTask(db, rel, input.entryId, timestamp);
        }
        rethrow;
      }

      // DB committed: clean staging drafts and execute post-commit physical removal of old files.
      await store.completeStagingSessions(stagedDrafts.map((d) => d.sessionId));
      await _executeCleanupTasksLocked(db, store, committed.cleanupTasks, timestamp);
      notifyListeners();
      return committed.entry;
    });
  }

  /// Deletes an entry, its entire reply tree, and its attachment files via transactional outbox.
  Future<void> deleteEntry(String entryId, {DateTime? now}) {
    return _mutex.synchronized(() async {
      final db = _requireDb;
      final store = storage;
      final timestamp = (now ?? DateTime.now()).toUtc();

      final cleanupTasks = db.deleteEntryTransaction(
        entryId: entryId,
        taskIdAllocator: (count) => List.generate(count, (_) => _uuid.v4()),
        now: timestamp,
      );

      await _executeCleanupTasksLocked(db, store, cleanupTasks, timestamp);
      notifyListeners();
    });
  }

  ReadingEntry? getEntry(String entryId) => _requireDb.getEntry(entryId);

  PagedReadingEntries listEntries(ReadingEntryQuery query) =>
      _requireDb.queryEntries(query);

  PagedTimelineFeed listUnifiedFeed(
    ReadingEntryQuery query, {
    TimelineCursor? cursor,
  }) => _requireDb.queryUnifiedFeed(query, cursor: cursor);

  ReplyThreadPath? getReplyThreadPath(String replyId) =>
      _requireDb.getReplyThreadPath(replyId);

  /// Returns unified comic-level count and mean rating across all entry types.
  ComicTimelineSummary getComicSummary(String sourceKey, String comicId) =>
      _requireDb.getComicSummary(sourceKey, comicId);

  List<ReadingTag> listTags() => _requireDb.listTagsWithCounts();

  ReadingTag? getTag(String tagId) => _requireDb.getTag(tagId);

  Future<({ReadingTag tag, bool created})> createOrReuseTag(
    String displayName, {
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final res = _requireDb.createOrReuseTag(
        tagId: _uuid.v4(),
        displayName: displayName,
        now: (now ?? DateTime.now()).toUtc(),
      );
      if (res.created) {
        notifyListeners();
      }
      return res;
    });
  }

  Future<ReadingTag> renameTag({
    required String tagId,
    required String displayName,
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final renamed = _requireDb.renameTag(
        tagId: tagId,
        displayName: displayName,
        now: (now ?? DateTime.now()).toUtc(),
      );
      notifyListeners();
      return renamed;
    });
  }

  Future<void> deleteTag(String tagId) {
    return _mutex.synchronized(() async {
      _requireDb.deleteTag(tagId);
      notifyListeners();
    });
  }

  Future<ReadingReply> createReply({
    required String entryId,
    String? parentReplyId,
    required String content,
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final reply = _requireDb.createReply(
        replyId: _uuid.v4(),
        entryId: entryId,
        parentReplyId: parentReplyId,
        content: content,
        now: (now ?? DateTime.now()).toUtc(),
      );
      notifyListeners();
      return reply;
    });
  }

  Future<ReadingReply> editReply({
    required String replyId,
    required String content,
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      final reply = _requireDb.editReply(
        replyId: replyId,
        content: content,
        now: (now ?? DateTime.now()).toUtc(),
      );
      notifyListeners();
      return reply;
    });
  }

  Future<void> deleteReply({
    required String entryId,
    required String replyId,
    DateTime? now,
  }) {
    return _mutex.synchronized(() async {
      _requireDb.deleteReply(
        entryId: entryId,
        replyId: replyId,
        now: (now ?? DateTime.now()).toUtc(),
      );
      notifyListeners();
    });
  }

  List<ReadingReplyNode> getReplyTree(String entryId) =>
      _requireDb.getReplyTree(entryId);

  List<AttachmentCleanupTask> listPendingCleanupTasks() =>
      _requireDb.listPendingCleanupTasks();

  /// Single-flight locked retry of pending/failed physical attachment cleanup tasks.
  Future<CleanupRetryReport> retryPendingCleanupTasks({DateTime? now}) {
    final existing = _inFlightCleanupRetry;
    if (existing != null) {
      return existing;
    }
    final future = _mutex.synchronized(
      () => _retryPendingCleanupTasksLocked(now: now),
    );
    _inFlightCleanupRetry = future;
    future.whenComplete(() {
      if (identical(_inFlightCleanupRetry, future)) {
        _inFlightCleanupRetry = null;
      }
    });
    return future;
  }

  /// Single-flight locked startup maintenance: outbox cleanup retry, stale staging prune, safe orphan GC.
  Future<StartupMaintenanceReport> runStartupMaintenance({DateTime? now}) {
    final existing = _inFlightStartupMaintenance;
    if (existing != null) {
      return existing;
    }
    final future = _mutex.synchronized(
      () => _runStartupMaintenanceLocked(now: now),
    );
    _inFlightStartupMaintenance = future;
    future.whenComplete(() {
      if (identical(_inFlightStartupMaintenance, future)) {
        _inFlightStartupMaintenance = null;
      }
    });
    return future;
  }

  /// Internal locked execution (caller MUST already hold [_mutex] — prevents lock re-entry deadlock).
  Future<CleanupRetryReport> _retryPendingCleanupTasksLocked({
    DateTime? now,
  }) async {
    final db = _requireDb;
    final store = storage;
    final timestamp = (now ?? DateTime.now()).toUtc();
    final tasks = db.listPendingCleanupTasks();
    return _executeCleanupTasksLocked(db, store, tasks, timestamp);
  }

  /// Internal locked maintenance routine (caller MUST already hold [_mutex]).
  Future<StartupMaintenanceReport> _runStartupMaintenanceLocked({
    DateTime? now,
  }) async {
    final db = _requireDb;
    final store = storage;
    final referenceTime = (now ?? DateTime.now()).toUtc();

    final retryReport = await _retryPendingCleanupTasksLocked(now: referenceTime);
    final prunedStaging = await store.pruneStaleStagingSessions(
      maxAge: stagingPruneMaxAge,
      now: referenceTime,
    );

    final activePaths = db.listAllAttachmentRelativePaths();
    final orphanResult = await store.scanAndDeleteOrphanAttachments(
      activeDbRelativePaths: activePaths,
      minAge: orphanMinAge,
      now: referenceTime,
    );

    for (final warning in orphanResult.warnings) {
      Log.warning('ReadingTimelineMaintenance', warning);
    }

    return StartupMaintenanceReport(
      cleanupRetry: retryReport,
      prunedStagingSessions: prunedStaging,
      deletedOrphans: orphanResult.deleted,
      skippedOrphans: orphanResult.skipped,
      failedOrphans: orphanResult.failed,
      warnings: orphanResult.warnings,
    );
  }

  Future<CleanupRetryReport> _executeCleanupTasksLocked(
    ReadingTimelineDatabase db,
    AttachmentStorageManager store,
    List<AttachmentCleanupTask> tasks,
    DateTime now,
  ) async {
    var succeeded = 0;
    var failed = 0;

    for (final task in tasks) {
      final res = await store.deleteManagedAttachmentFile(task.relativePath);
      if (res.deleted) {
        db.deleteCleanupTask(task.taskId);
        succeeded++;
      } else {
        final errMsg = res.error ?? 'Unknown attachment deletion failure';
        db.markCleanupTaskFailed(
          taskId: task.taskId,
          error: errMsg,
          updatedAt: now,
        );
        Log.error(
          'ReadingTimelineCleanup',
          'Cleanup failed for ${task.relativePath} (task=${task.taskId}): $errMsg',
        );
        failed++;
      }
    }

    return CleanupRetryReport(
      processed: tasks.length,
      succeeded: succeeded,
      failed: failed,
    );
  }

  void _tryRecordOrphanCleanupTask(
    ReadingTimelineDatabase db,
    String relativePath,
    String? entryId,
    DateTime now,
  ) {
    try {
      db.insertOrphanCleanupTask(
        AttachmentCleanupTask(
          taskId: _uuid.v4(),
          relativePath: relativePath,
          entryId: entryId,
          reason: AttachmentCleanupReason.orphanRecovery,
          status: AttachmentCleanupStatus.failed,
          retryCount: 1,
          lastError: 'Rollback deletion failed',
          createdAt: now,
          updatedAt: now,
        ),
      );
    } catch (e, s) {
      Log.error('ReadingTimeline', 'Failed to record rollback cleanup task: $e', s);
    }
  }

  /// Safe read-only row count snapshot for [StorageManager.enrichSnapshot].
  Map<String, int?> getCoreTableRowCountsSafe() {
    if (!_isInitialized || _db == null || !_db!.isOpen) {
      return const {};
    }
    return _db!.getCoreTableRowCounts();
  }
}
