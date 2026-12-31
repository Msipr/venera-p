import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'reading_timeline_models.dart';

/// SQLite persistence layer for `reading_timeline.db`.
class ReadingTimelineDatabase {
  static const int currentSchemaVersion = 3;

  final String dbPath;

  /// Optional provider evaluated right before `COMMIT` inside write transactions.
  final void Function(String operation)? Function()? _beforeCommitHookProvider;

  /// Optional provider evaluated right before `COMMIT` inside schema migration.
  final void Function()? Function()? _beforeMigrationCommitHookProvider;

  /// Deterministic test hook invoked inside write transactions right before `COMMIT`.
  @visibleForTesting
  void Function(String operation)? beforeCommitHook;

  /// Deterministic test hook invoked inside schema migration right before `COMMIT`.
  @visibleForTesting
  void Function()? beforeMigrationCommitHook;

  Database? _db;

  ReadingTimelineDatabase({
    required this.dbPath,
    @visibleForTesting this.beforeCommitHook,
    void Function(String operation)? Function()? beforeCommitHookProvider,
    @visibleForTesting this.beforeMigrationCommitHook,
    void Function()? Function()? beforeMigrationCommitHookProvider,
  }) : _beforeCommitHookProvider = beforeCommitHookProvider,
       _beforeMigrationCommitHookProvider = beforeMigrationCommitHookProvider;

  bool get isOpen => _db != null;

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.notInitialized,
        'ReadingTimelineDatabase is not open',
      );
    }
    return db;
  }

  /// Opens `reading_timeline.db`, configures WAL/FK PRAGMAs, and applies migrations.
  void open() {
    if (_db != null) return;
    final parentDir = Directory(p.dirname(dbPath));
    if (!parentDir.existsSync()) {
      parentDir.createSync(recursive: true);
    }

    final db = sqlite3.open(dbPath);
    try {
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA synchronous = FULL;');
      db.execute('PRAGMA busy_timeout = 5000;');
      _migrate(db);
      _db = db;
    } catch (_) {
      db.dispose();
      rethrow;
    }
  }

  void close() {
    final db = _db;
    if (db != null) {
      _db = null;
      db.dispose();
    }
  }

  void _migrate(Database db) {
    final versionRow = db.select('PRAGMA user_version;').first;
    final version = versionRow['user_version'] as int? ?? 0;

    if (version > currentSchemaVersion) {
      throw StateError(
        'Unsupported reading_timeline.db schema version: $version > $currentSchemaVersion',
      );
    }
    if (version == currentSchemaVersion) {
      db.execute('PRAGMA foreign_keys = ON;');
      return;
    }

    if (version == 0) {
      db.execute('PRAGMA foreign_keys = ON;');
      db.execute('BEGIN IMMEDIATE TRANSACTION;');
      try {
        _createSchemaV2(db);
        _createSchemaV3Tables(db);
        final hook =
            _beforeMigrationCommitHookProvider?.call() ??
            beforeMigrationCommitHook;
        hook?.call();
        db.execute('PRAGMA user_version = $currentSchemaVersion;');
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }
      return;
    }

    // Schema upgrade: v1 -> v3 or v2 -> v3 (standard SQLite table rebuild for v1 with FK temporarily OFF).
    // PRAGMA foreign_keys MUST be toggled outside of any SQLite transaction on the same connection.
    db.execute('PRAGMA foreign_keys = OFF;');
    try {
      db.execute('BEGIN IMMEDIATE TRANSACTION;');
      try {
        if (version == 1) {
          db.execute(_readingEntriesTableSql('reading_entries_v2'));
          db.execute('''
            INSERT INTO reading_entries_v2 (
              entry_id, record_type, created_at, updated_at, content, rating,
              source_key, comic_id, comic_title_snapshot, comic_cover_snapshot,
              chapter_id, chapter_index, chapter_group, chapter_title_snapshot, page
            )
            SELECT
              entry_id, record_type, created_at, updated_at, content, rating,
              source_key, comic_id, comic_title_snapshot, comic_cover_snapshot,
              chapter_id, chapter_index, chapter_group, chapter_title_snapshot, page
            FROM reading_entries;
          ''');
          db.execute('DROP TABLE reading_entries;');
          db.execute('ALTER TABLE reading_entries_v2 RENAME TO reading_entries;');
          _createReadingEntriesIndexes(db);
        }

        _createSchemaV3Tables(db);

        // Pre-commit structural & foreign key verification while still atomic.
        final tableExists = db
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'reading_entries';",
            )
            .isNotEmpty;
        final tempExists = db
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'reading_entries_v2';",
            )
            .isNotEmpty;
        final tagsTableExists = db
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'reading_tags';",
            )
            .isNotEmpty;
        final entryTagsTableExists = db
            .select(
              "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'reading_entry_tags';",
            )
            .isNotEmpty;
        if (!tableExists || tempExists || !tagsTableExists || !entryTagsTableExists) {
          throw StateError(
            'Migration structure verification failed (tableExists=$tableExists, tempExists=$tempExists, tags=$tagsTableExists, entryTags=$entryTagsTableExists)',
          );
        }

        final preCommitFkIssues = db.select('PRAGMA foreign_key_check;');
        if (preCommitFkIssues.isNotEmpty) {
          throw StateError(
            'Pre-commit PRAGMA foreign_key_check failed during v$version->v$currentSchemaVersion migration: $preCommitFkIssues',
          );
        }

        db.execute('PRAGMA user_version = $currentSchemaVersion;');
        final hook =
            _beforeMigrationCommitHookProvider?.call() ??
            beforeMigrationCommitHook;
        hook?.call();
        db.execute('COMMIT;');
      } catch (_) {
        try {
          db.execute('ROLLBACK;');
        } catch (_) {}
        rethrow;
      }
    } finally {
      db.execute('PRAGMA foreign_keys = ON;');
    }

    // Post-commit foreign key check with PRAGMA foreign_keys re-enabled; never bypass silently.
    final postCommitFkIssues = db.select('PRAGMA foreign_key_check;');
    if (postCommitFkIssues.isNotEmpty) {
      throw StateError(
        'Post-commit PRAGMA foreign_key_check failed after v$version->v$currentSchemaVersion migration: $postCommitFkIssues',
      );
    }
  }

  String _readingEntriesTableSql(String tableName) => '''
      CREATE TABLE IF NOT EXISTS $tableName (
        entry_id TEXT PRIMARY KEY,
        record_type TEXT NOT NULL
          CHECK (record_type IN ('moment', 'pageNote', 'review')),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        content TEXT NOT NULL DEFAULT '',
        rating INTEGER
          CHECK (
            rating IS NULL OR
            (rating BETWEEN 1 AND 5 AND source_key IS NOT NULL AND comic_id IS NOT NULL)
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
    ''';

  void _createReadingEntriesIndexes(Database db) {
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_entries_timeline
        ON reading_entries (created_at DESC, entry_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_entries_type_timeline
        ON reading_entries (record_type, created_at DESC, entry_id DESC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_entries_comic
        ON reading_entries (source_key, comic_id, created_at DESC, entry_id DESC);
    ''');
  }

  void _createSchemaV2(Database db) {
    db.execute(_readingEntriesTableSql('reading_entries'));

    db.execute('''
      CREATE TABLE IF NOT EXISTS reading_attachments (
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
      CREATE TABLE IF NOT EXISTS reading_replies (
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
      CREATE TABLE IF NOT EXISTS attachment_cleanup_tasks (
        task_id TEXT PRIMARY KEY,
        relative_path TEXT NOT NULL
          CHECK (length(trim(relative_path)) > 0),
        entry_id TEXT,
        reason TEXT NOT NULL
          CHECK (reason IN ('entry_edit_removed', 'entry_deleted', 'orphan_recovery')),
        status TEXT NOT NULL
          CHECK (status IN ('pending', 'failed')),
        retry_count INTEGER NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
        last_error TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');

    _createReadingEntriesIndexes(db);
    db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_reading_attachments_entry_order
        ON reading_attachments (entry_id, sort_order ASC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_replies_entry
        ON reading_replies (entry_id, created_at ASC, reply_id ASC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_replies_parent
        ON reading_replies (parent_reply_id);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cleanup_tasks_status_updated
        ON attachment_cleanup_tasks (status, updated_at ASC);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_cleanup_tasks_relpath
        ON attachment_cleanup_tasks (relative_path);
    ''');
  }

  void _createSchemaV3Tables(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS reading_tags (
        tag_id TEXT PRIMARY KEY,
        normalized_name TEXT NOT NULL UNIQUE
          CHECK (length(trim(normalized_name)) > 0),
        display_name TEXT NOT NULL
          CHECK (
            length(trim(display_name)) > 0 AND
            length(trim(display_name)) <= $kReadingTimelineMaxTagNameLength
          ),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS reading_entry_tags (
        entry_id TEXT NOT NULL
          REFERENCES reading_entries(entry_id) ON DELETE CASCADE,
        tag_id TEXT NOT NULL
          REFERENCES reading_tags(tag_id) ON DELETE CASCADE,
        sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
        PRIMARY KEY (entry_id, tag_id)
      );
    ''');

    db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_reading_tags_norm
        ON reading_tags (normalized_name);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_entry_tags_tag
        ON reading_entry_tags (tag_id, entry_id);
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_entry_tags_entry_order
        ON reading_entry_tags (entry_id, sort_order ASC, tag_id ASC);
    ''');
  }

  T _inWriteTransaction<T>(String operation, T Function(Database db) action) {
    final db = _requireDb;
    db.execute('BEGIN IMMEDIATE TRANSACTION;');
    try {
      final result = action(db);
      final hook = _beforeCommitHookProvider?.call() ?? beforeCommitHook;
      hook?.call(operation);
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  /// Inserts a new entry, its attachments, and its resolved tags atomically.
  ReadingEntry insertEntryTransaction({
    required ReadingEntry entry,
    required List<ReadingAttachment> attachments,
    List<TagDraftItem> tagDrafts = const [],
    String Function()? tagIdAllocator,
  }) {
    return _inWriteTransaction('createEntry', (db) {
      db.execute('''
        INSERT INTO reading_entries (
          entry_id, record_type, created_at, updated_at, content, rating,
          source_key, comic_id, comic_title_snapshot, comic_cover_snapshot,
          chapter_id, chapter_index, chapter_group, chapter_title_snapshot, page
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''', [
        entry.entryId,
        entry.recordType.wireName,
        entry.createdAt.millisecondsSinceEpoch,
        entry.updatedAt.millisecondsSinceEpoch,
        entry.content,
        entry.rating,
        entry.comicContext.sourceKey,
        entry.comicContext.comicId,
        entry.comicContext.comicTitleSnapshot,
        entry.comicContext.comicCoverSnapshot,
        entry.comicContext.chapterId,
        entry.comicContext.chapterIndex,
        entry.comicContext.chapterGroup,
        entry.comicContext.chapterTitleSnapshot,
        entry.comicContext.page,
      ]);

      for (final att in attachments) {
        _insertAttachmentRow(db, att);
      }

      final resolvedTags = _resolveAndWriteEntryTags(
        db: db,
        entryId: entry.entryId,
        tagDrafts: tagDrafts,
        now: entry.updatedAt,
        tagIdAllocator: tagIdAllocator,
      );

      return ReadingEntry(
        entryId: entry.entryId,
        recordType: entry.recordType,
        createdAt: entry.createdAt,
        updatedAt: entry.updatedAt,
        content: entry.content,
        rating: entry.rating,
        comicContext: entry.comicContext,
        attachments: List.unmodifiable(attachments),
        replyCount: 0,
        tags: resolvedTags,
      );
    });
  }

  /// Updates an existing entry, reorders retained/added attachments preserving retained timestamps,
  /// updates associated tags if provided, and inserts outbox cleanup tasks for removed attachments in the same transaction.
  ({ReadingEntry entry, List<AttachmentCleanupTask> cleanupTasks})
      updateEntryTransaction({
    required UpdateReadingEntryInput input,
    required Map<String, ReadingAttachment> stagedNewAttachmentsById,
    required List<String> cleanupTaskIdsForRemoved,
    required DateTime now,
    String Function()? tagIdAllocator,
  }) {
    return _inWriteTransaction('updateEntry', (db) {
      final entryRows = db.select(
        'SELECT * FROM reading_entries WHERE entry_id = ?;',
        [input.entryId],
      );
      if (entryRows.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.entryNotFound,
          'ReadingEntry not found: ${input.entryId}',
        );
      }

      final existingEntry = ReadingEntry.fromRow(entryRows.first);
      if (input.expectedRecordType != null &&
          input.expectedRecordType != existingEntry.recordType) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.immutableRecordType,
          'Cannot change recordType from ${existingEntry.recordType.wireName} to ${input.expectedRecordType!.wireName}',
        );
      }

      final existingAttRows = db.select(
        'SELECT * FROM reading_attachments WHERE entry_id = ? ORDER BY sort_order ASC;',
        [input.entryId],
      );
      final existingById = <String, ReadingAttachment>{
        for (final r in existingAttRows)
          (r['attachment_id'] as String): ReadingAttachment.fromRow(r),
      };

      final seenKeepIds = <String>{};
      final seenNewIds = <String>{};
      final finalAttachments = <ReadingAttachment>[];

      for (var i = 0; i < input.attachments.length; i++) {
        final item = input.attachments[i];
        switch (item) {
          case KeepExistingAttachment(:final attachmentId):
            if (!seenKeepIds.add(attachmentId)) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.duplicateAttachmentOrder,
                'Duplicate retained attachmentId: $attachmentId',
              );
            }
            final retained = existingById[attachmentId];
            if (retained == null) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.invalidAttachmentSelection,
                'Retained attachment $attachmentId does not belong to entry ${input.entryId}',
              );
            }
            // Preserves original attachmentId, relativePath, metadata, and createdAt.
            finalAttachments.add(retained.copyWith(sortOrder: i));
          case AddStagedAttachment(:final draft):
            if (!seenNewIds.add(draft.attachmentId)) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.duplicateAttachmentOrder,
                'Duplicate staged attachmentId: ${draft.attachmentId}',
              );
            }
            final newAtt = stagedNewAttachmentsById[draft.attachmentId];
            if (newAtt == null) {
              throw ReadingTimelineException(
                ReadingTimelineErrorCode.attachmentFileNotFound,
                'Missing prepared attachment record for ${draft.attachmentId}',
              );
            }
            finalAttachments.add(newAtt.copyWith(sortOrder: i));
        }
      }

      final updatedContext = input.resolveUpdatedContext(existingEntry.comicContext);

      // Unified validator inside transaction before applying mutations.
      ReadingEntryValidator.validateFinalEntryState(
        recordType: existingEntry.recordType,
        content: input.content,
        rating: input.rating,
        comicContext: updatedContext,
        attachmentCount: finalAttachments.length,
        attachmentMetas: finalAttachments
            .map(
              (a) => (
                sourceType: a.sourceType,
                sourcePage: a.sourcePage,
                sourceSide: a.sourceSide,
              ),
            )
            .toList(growable: false),
      );

      final removed = existingById.values
          .where((a) => !seenKeepIds.contains(a.attachmentId))
          .toList(growable: false);
      if (removed.length != cleanupTaskIdsForRemoved.length &&
          cleanupTaskIdsForRemoved.length < removed.length) {
        throw StateError('Insufficient cleanup task IDs generated for update');
      }

      db.execute('''
        UPDATE reading_entries
        SET content = ?,
            rating = ?,
            chapter_id = ?,
            chapter_index = ?,
            chapter_group = ?,
            chapter_title_snapshot = ?,
            page = ?,
            updated_at = ?
        WHERE entry_id = ?;
      ''', [
        input.content,
        input.rating,
        updatedContext.chapterId,
        updatedContext.chapterIndex,
        updatedContext.chapterGroup,
        updatedContext.chapterTitleSnapshot,
        updatedContext.page,
        now.millisecondsSinceEpoch,
        input.entryId,
      ]);

      // Clear and re-insert ordered attachments without touching retained created_at or paths.
      db.execute(
        'DELETE FROM reading_attachments WHERE entry_id = ?;',
        [input.entryId],
      );
      for (final att in finalAttachments) {
        _insertAttachmentRow(db, att);
      }

      final createdTasks = <AttachmentCleanupTask>[];
      for (var i = 0; i < removed.length; i++) {
        final task = AttachmentCleanupTask(
          taskId: cleanupTaskIdsForRemoved[i],
          relativePath: removed[i].relativePath,
          entryId: input.entryId,
          reason: AttachmentCleanupReason.entryEditRemoved,
          status: AttachmentCleanupStatus.pending,
          retryCount: 0,
          createdAt: now,
          updatedAt: now,
        );
        _insertCleanupTaskRow(db, task);
        createdTasks.add(task);
      }

      final resolvedTags = input.tagDrafts != null
          ? _resolveAndWriteEntryTags(
              db: db,
              entryId: input.entryId,
              tagDrafts: input.tagDrafts!,
              now: now,
              tagIdAllocator: tagIdAllocator,
            )
          : _queryTagsForEntry(db, input.entryId);

      final replyCount = _queryValidReplyCountForEntry(db, input.entryId);
      final updatedEntry = ReadingEntry(
        entryId: existingEntry.entryId,
        recordType: existingEntry.recordType,
        createdAt: existingEntry.createdAt, // Immutable
        updatedAt: now,
        content: input.content,
        rating: input.rating,
        comicContext: updatedContext,
        attachments: List.unmodifiable(finalAttachments),
        replyCount: replyCount,
        tags: resolvedTags,
      );

      return (entry: updatedEntry, cleanupTasks: createdTasks);
    });
  }

  /// Atomically deletes an entry, its entire reply tree, its attachments,
  /// and inserts outbox cleanup tasks for every attachment file.
  List<AttachmentCleanupTask> deleteEntryTransaction({
    required String entryId,
    required List<String> Function(int count) taskIdAllocator,
    required DateTime now,
  }) {
    return _inWriteTransaction('deleteEntry', (db) {
      final entryRows = db.select(
        'SELECT 1 FROM reading_entries WHERE entry_id = ?;',
        [entryId],
      );
      if (entryRows.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.entryNotFound,
          'ReadingEntry not found: $entryId',
        );
      }

      final attRows = db.select(
        'SELECT relative_path FROM reading_attachments WHERE entry_id = ? ORDER BY sort_order ASC;',
        [entryId],
      );

      final taskIds = taskIdAllocator(attRows.length);
      final tasks = <AttachmentCleanupTask>[];
      for (var i = 0; i < attRows.length; i++) {
        final task = AttachmentCleanupTask(
          taskId: taskIds[i],
          relativePath: attRows[i]['relative_path'] as String,
          entryId: entryId,
          reason: AttachmentCleanupReason.entryDeleted,
          status: AttachmentCleanupStatus.pending,
          retryCount: 0,
          createdAt: now,
          updatedAt: now,
        );
        _insertCleanupTaskRow(db, task);
        tasks.add(task);
      }

      // Delete replies and attachments inside the same transaction so deferred FK passes on COMMIT.
      db.execute('DELETE FROM reading_replies WHERE entry_id = ?;', [entryId]);
      db.execute('DELETE FROM reading_attachments WHERE entry_id = ?;', [entryId]);
      db.execute('DELETE FROM reading_entries WHERE entry_id = ?;', [entryId]);

      return tasks;
    });
  }

  ReadingEntry? getEntry(String entryId) {
    final db = _requireDb;
    final rows = db.select(
      'SELECT * FROM reading_entries WHERE entry_id = ?;',
      [entryId],
    );
    if (rows.isEmpty) return null;

    final attRows = db.select(
      'SELECT * FROM reading_attachments WHERE entry_id = ? ORDER BY sort_order ASC;',
      [entryId],
    );
    final attachments = attRows.map(ReadingAttachment.fromRow).toList(growable: false);
    final replyCount = _queryValidReplyCountForEntry(db, entryId);
    final tags = _queryTagsForEntry(db, entryId);
    return ReadingEntry.fromRow(
      rows.first,
      attachments: attachments,
      replyCount: replyCount,
      tags: tags,
    );
  }

  /// Queries entries with batched attachment loading and batched non-deleted reply counting (zero N+1).
  PagedReadingEntries queryEntries(ReadingEntryQuery query) {
    ReadingEntryValidator.validateQuery(query);
    final db = _requireDb;

    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    if (query.recordType != null) {
      whereClauses.add('record_type = ?');
      whereArgs.add(query.recordType!.wireName);
    }
    if (query.sourceKey != null && query.comicId != null) {
      whereClauses.add('source_key = ? AND comic_id = ?');
      whereArgs.add(query.sourceKey!.trim());
      whereArgs.add(query.comicId!.trim());
    }
    if (query.chapterId != null) {
      whereClauses.add('chapter_id = ?');
      whereArgs.add(query.chapterId);
    }
    if (query.chapterIndex != null) {
      whereClauses.add('chapter_index = ?');
      whereArgs.add(query.chapterIndex);
    }
    if (query.chapterGroup != null) {
      whereClauses.add('chapter_group = ?');
      whereArgs.add(query.chapterGroup);
    }
    if (query.tagId != null && query.tagId!.trim().isNotEmpty) {
      whereClauses.add(
        'EXISTS (SELECT 1 FROM reading_entry_tags ret WHERE ret.entry_id = reading_entries.entry_id AND ret.tag_id = ?)',
      );
      whereArgs.add(query.tagId!.trim());
    }

    final baseWhereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    final totalCount = db
            .select(
              'SELECT COUNT(*) AS cnt FROM reading_entries $baseWhereSql;',
              whereArgs,
            )
            .first['cnt'] as int? ??
        0;

    final pageClauses = List<String>.from(whereClauses);
    final pageArgs = List<Object?>.from(whereArgs);
    if (query.beforeCreatedAt != null && query.beforeEntryId != null) {
      final ts = query.beforeCreatedAt!.millisecondsSinceEpoch;
      pageClauses.add('(created_at < ? OR (created_at = ? AND entry_id < ?))');
      pageArgs.addAll([ts, ts, query.beforeEntryId!]);
    }
    final pageWhereSql =
        pageClauses.isEmpty ? '' : 'WHERE ${pageClauses.join(' AND ')}';

    final offset = query.beforeCreatedAt != null ? 0 : query.offset;
    final entryRows = db.select(
      '''
      SELECT * FROM reading_entries
      $pageWhereSql
      ORDER BY created_at DESC, entry_id DESC
      LIMIT ? OFFSET ?;
      ''',
      [...pageArgs, query.limit, offset],
    );

    if (entryRows.isEmpty) {
      return PagedReadingEntries(
        items: const [],
        totalCount: totalCount,
        hasMore: false,
      );
    }

    final entryIds = entryRows
        .map((r) => r['entry_id'] as String)
        .toList(growable: false);
    final placeholders = List.filled(entryIds.length, '?').join(',');

    // Batch 1: load attachments for the entire page in a single query.
    final attachmentsByEntry = <String, List<ReadingAttachment>>{};
    final attRows = db.select(
      'SELECT * FROM reading_attachments WHERE entry_id IN ($placeholders) ORDER BY entry_id ASC, sort_order ASC;',
      entryIds,
    );
    for (final r in attRows) {
      final att = ReadingAttachment.fromRow(r);
      attachmentsByEntry.putIfAbsent(att.entryId, () => []).add(att);
    }

    // Batch 2: count only non-deleted replies (`is_deleted = 0`) in a single query.
    final replyCountsByEntry = <String, int>{};
    final countRows = db.select(
      'SELECT entry_id, COUNT(*) AS cnt FROM reading_replies WHERE entry_id IN ($placeholders) AND is_deleted = 0 GROUP BY entry_id;',
      entryIds,
    );
    for (final r in countRows) {
      replyCountsByEntry[r['entry_id'] as String] = r['cnt'] as int? ?? 0;
    }

    // Batch 3: load ordered tags for the entire page in a single query.
    final tagsByEntry = <String, List<ReadingTag>>{};
    final tagRows = db.select(
      '''
      SELECT ret.entry_id AS entry_id, rt.*
      FROM reading_entry_tags ret
      INNER JOIN reading_tags rt ON rt.tag_id = ret.tag_id
      WHERE ret.entry_id IN ($placeholders)
      ORDER BY ret.entry_id ASC, ret.sort_order ASC, rt.tag_id ASC;
      ''',
      entryIds,
    );
    for (final r in tagRows) {
      final eid = r['entry_id'] as String;
      tagsByEntry.putIfAbsent(eid, () => []).add(ReadingTag.fromRow(r));
    }

    final items = entryRows.map((r) {
      final eid = r['entry_id'] as String;
      return ReadingEntry.fromRow(
        r,
        attachments: attachmentsByEntry[eid] ?? const [],
        replyCount: replyCountsByEntry[eid] ?? 0,
        tags: tagsByEntry[eid] ?? const [],
      );
    }).toList(growable: false);

    final hasMore = query.beforeCreatedAt != null
        ? items.length == query.limit
        : (offset + items.length) < totalCount;

    return PagedReadingEntries(
      items: items,
      totalCount: totalCount,
      hasMore: hasMore,
    );
  }

  /// Queries the unified timeline mixing [ReadingEntry] and non-deleted [ReadingReply]
  /// ordered deterministically by `created_at DESC, kind ASC, item_id DESC`.
  PagedTimelineFeed queryUnifiedFeed(
    ReadingEntryQuery query, {
    TimelineCursor? cursor,
  }) {
    ReadingEntryValidator.validateQuery(query);
    final db = _requireDb;

    final entryWhere = <String>[];
    final entryArgs = <Object?>[];
    final replyWhere = <String>['r.is_deleted = 0'];
    final replyArgs = <Object?>[];

    if (query.recordType != null) {
      entryWhere.add('e.record_type = ?');
      entryArgs.add(query.recordType!.wireName);
      replyWhere.add('e.record_type = ?');
      replyArgs.add(query.recordType!.wireName);
    }
    if (query.sourceKey != null && query.comicId != null) {
      final sk = query.sourceKey!.trim();
      final cid = query.comicId!.trim();
      entryWhere.add('e.source_key = ? AND e.comic_id = ?');
      entryArgs.addAll([sk, cid]);
      replyWhere.add('e.source_key = ? AND e.comic_id = ?');
      replyArgs.addAll([sk, cid]);
    }
    if (query.chapterId != null) {
      entryWhere.add('e.chapter_id = ?');
      entryArgs.add(query.chapterId);
      replyWhere.add('e.chapter_id = ?');
      replyArgs.add(query.chapterId);
    }
    if (query.chapterIndex != null) {
      entryWhere.add('e.chapter_index = ?');
      entryArgs.add(query.chapterIndex);
      replyWhere.add('e.chapter_index = ?');
      replyArgs.add(query.chapterIndex);
    }
    if (query.chapterGroup != null) {
      entryWhere.add('e.chapter_group = ?');
      entryArgs.add(query.chapterGroup);
      replyWhere.add('e.chapter_group = ?');
      replyArgs.add(query.chapterGroup);
    }
    if (query.tagId != null && query.tagId!.trim().isNotEmpty) {
      final tid = query.tagId!.trim();
      const tagExistsSql =
          'EXISTS (SELECT 1 FROM reading_entry_tags ret WHERE ret.entry_id = e.entry_id AND ret.tag_id = ?)';
      entryWhere.add(tagExistsSql);
      entryArgs.add(tid);
      replyWhere.add(tagExistsSql);
      replyArgs.add(tid);
    }

    final rawSearch = query.searchQuery?.trim();
    if (rawSearch != null && rawSearch.isNotEmpty) {
      final escaped = rawSearch
          .replaceAll('\\', '\\\\')
          .replaceAll('%', '\\%')
          .replaceAll('_', '\\_');
      final pattern = '%$escaped%';
      entryWhere.add("e.content LIKE ? ESCAPE '\\'");
      entryArgs.add(pattern);
      replyWhere.add("r.content LIKE ? ESCAPE '\\'");
      replyArgs.add(pattern);
    }

    final entryWhereSql =
        entryWhere.isEmpty ? '' : 'WHERE ${entryWhere.join(' AND ')}';
    final replyWhereSql = 'WHERE ${replyWhere.join(' AND ')}';

    final unionCteSql = '''
      WITH unified AS (
        SELECT
          0 AS kind,
          e.entry_id AS item_id,
          e.created_at AS created_at,
          e.entry_id AS entry_id
        FROM reading_entries e
        $entryWhereSql
        UNION ALL
        SELECT
          1 AS kind,
          r.reply_id AS item_id,
          r.created_at AS created_at,
          r.entry_id AS entry_id
        FROM reading_replies r
        INNER JOIN reading_entries e ON e.entry_id = r.entry_id
        $replyWhereSql
      )
    ''';

    final baseArgs = <Object?>[...entryArgs, ...replyArgs];
    final totalCount = db
            .select(
              '$unionCteSql SELECT COUNT(*) AS cnt FROM unified;',
              baseArgs,
            )
            .first['cnt'] as int? ??
        0;

    final pageClauses = <String>[];
    final pageArgs = <Object?>[...baseArgs];
    if (cursor != null) {
      final ts = cursor.createdAt.millisecondsSinceEpoch;
      pageClauses.add(
        '(created_at < ? OR (created_at = ? AND (kind > ? OR (kind = ? AND item_id < ?))))',
      );
      pageArgs.addAll([ts, ts, cursor.sortKind, cursor.sortKind, cursor.itemId]);
    }
    final pageWhereSql =
        pageClauses.isEmpty ? '' : 'WHERE ${pageClauses.join(' AND ')}';
    final offset = cursor != null ? 0 : query.offset;

    final feedRows = db.select(
      '''
      $unionCteSql
      SELECT kind, item_id, created_at, entry_id
      FROM unified
      $pageWhereSql
      ORDER BY created_at DESC, kind ASC, item_id DESC
      LIMIT ? OFFSET ?;
      ''',
      [...pageArgs, query.limit + 1, offset],
    );

    if (feedRows.isEmpty) {
      return PagedTimelineFeed(
        items: const [],
        totalCount: totalCount,
        hasMore: false,
      );
    }

    final hasMore = feedRows.length > query.limit;
    final pageRows = hasMore
        ? feedRows.take(query.limit).toList(growable: false)
        : feedRows;

    final neededEntryIds = <String>{};
    final neededReplyIds = <String>{};
    for (final r in pageRows) {
      neededEntryIds.add(r['entry_id'] as String);
      if ((r['kind'] as int) == 1) {
        neededReplyIds.add(r['item_id'] as String);
      }
    }

    final entriesById = _batchLoadEntriesByIds(db, neededEntryIds.toList());
    final repliesById = <String, ReadingReply>{};
    final parentReplyIdsToLoad = <String>{};

    if (neededReplyIds.isNotEmpty) {
      final rIds = neededReplyIds.toList(growable: false);
      final rPlaceholders = List.filled(rIds.length, '?').join(',');
      final rRows = db.select(
        'SELECT * FROM reading_replies WHERE reply_id IN ($rPlaceholders);',
        rIds,
      );
      for (final r in rRows) {
        final reply = ReadingReply.fromRow(r);
        repliesById[reply.replyId] = reply;
        if (reply.parentReplyId != null &&
            !neededReplyIds.contains(reply.parentReplyId)) {
          parentReplyIdsToLoad.add(reply.parentReplyId!);
        }
      }
    }

    if (parentReplyIdsToLoad.isNotEmpty) {
      final pIds = parentReplyIdsToLoad.toList(growable: false);
      final pPlaceholders = List.filled(pIds.length, '?').join(',');
      final pRows = db.select(
        'SELECT * FROM reading_replies WHERE reply_id IN ($pPlaceholders);',
        pIds,
      );
      for (final r in pRows) {
        final reply = ReadingReply.fromRow(r);
        repliesById[reply.replyId] = reply;
      }
    }

    final items = <ReadingTimelineFeedItem>[];
    for (final r in pageRows) {
      final kind = r['kind'] as int;
      final itemId = r['item_id'] as String;
      final eid = r['entry_id'] as String;
      final entry = entriesById[eid];
      if (entry == null) continue;

      if (kind == 0) {
        items.add(EntryTimelineItem(entry));
      } else {
        final reply = repliesById[itemId];
        if (reply == null || reply.isDeleted) continue;
        final parentId = reply.parentReplyId;
        final ReadingReplyParentPreview preview;
        if (parentId == null) {
          preview = ReadingReplyParentPreview(
            isReplyParent: false,
            targetId: entry.entryId,
            content: entry.content,
            createdAt: entry.createdAt,
            attachmentCount: entry.attachments.length,
            rating: entry.rating,
          );
        } else {
          final parentReply = repliesById[parentId];
          preview = ReadingReplyParentPreview(
            isReplyParent: true,
            targetId: parentId,
            content: parentReply?.content ?? '',
            createdAt: parentReply?.createdAt ?? reply.createdAt,
            isDeleted: parentReply == null || parentReply.isDeleted,
          );
        }
        items.add(
          ReplyTimelineItem(
            reply: reply,
            entryId: entry.entryId,
            comicContext: entry.comicContext,
            parentPreview: preview,
          ),
        );
      }
    }

    final lastItem = items.isNotEmpty ? items.last : null;
    final nextCursor = lastItem != null
        ? TimelineCursor(
            createdAt: lastItem.createdAt,
            sortKind: lastItem.sortKind,
            itemId: lastItem.itemId,
          )
        : null;

    return PagedTimelineFeed(
      items: List.unmodifiable(items),
      totalCount: totalCount,
      hasMore: hasMore,
      nextCursor: nextCursor,
    );
  }

  Map<String, ReadingEntry> _batchLoadEntriesByIds(
    Database db,
    List<String> entryIds,
  ) {
    if (entryIds.isEmpty) return const {};
    final placeholders = List.filled(entryIds.length, '?').join(',');
    final entryRows = db.select(
      'SELECT * FROM reading_entries WHERE entry_id IN ($placeholders);',
      entryIds,
    );
    if (entryRows.isEmpty) return const {};

    final attachmentsByEntry = <String, List<ReadingAttachment>>{};
    final attRows = db.select(
      'SELECT * FROM reading_attachments WHERE entry_id IN ($placeholders) ORDER BY entry_id ASC, sort_order ASC;',
      entryIds,
    );
    for (final r in attRows) {
      final att = ReadingAttachment.fromRow(r);
      attachmentsByEntry.putIfAbsent(att.entryId, () => []).add(att);
    }

    final replyCountsByEntry = <String, int>{};
    final countRows = db.select(
      'SELECT entry_id, COUNT(*) AS cnt FROM reading_replies WHERE entry_id IN ($placeholders) AND is_deleted = 0 GROUP BY entry_id;',
      entryIds,
    );
    for (final r in countRows) {
      replyCountsByEntry[r['entry_id'] as String] = r['cnt'] as int? ?? 0;
    }

    final tagsByEntry = <String, List<ReadingTag>>{};
    final tagRows = db.select(
      '''
      SELECT ret.entry_id AS entry_id, rt.*
      FROM reading_entry_tags ret
      INNER JOIN reading_tags rt ON rt.tag_id = ret.tag_id
      WHERE ret.entry_id IN ($placeholders)
      ORDER BY ret.entry_id ASC, ret.sort_order ASC, rt.tag_id ASC;
      ''',
      entryIds,
    );
    for (final r in tagRows) {
      final eid = r['entry_id'] as String;
      tagsByEntry.putIfAbsent(eid, () => []).add(ReadingTag.fromRow(r));
    }

    return {
      for (final r in entryRows)
        (r['entry_id'] as String): ReadingEntry.fromRow(
          r,
          attachments: attachmentsByEntry[r['entry_id'] as String] ?? const [],
          replyCount: replyCountsByEntry[r['entry_id'] as String] ?? 0,
          tags: tagsByEntry[r['entry_id'] as String] ?? const [],
        ),
    };
  }

  /// Resolves the ancestor chain from root reply to [replyId] under its parent [ReadingEntry].
  /// Reserved for Phase R2 continuous thread navigation.
  ReplyThreadPath? getReplyThreadPath(String replyId) {
    final db = _requireDb;
    final targetRows = db.select(
      'SELECT * FROM reading_replies WHERE reply_id = ?;',
      [replyId],
    );
    if (targetRows.isEmpty) return null;

    final target = ReadingReply.fromRow(targetRows.first);
    final entry = getEntry(target.entryId);
    final allReplies = getRepliesFlat(target.entryId);
    final byId = <String, ReadingReply>{
      for (final r in allReplies) r.replyId: r,
    };

    final reversedChain = <ReadingReply>[target];
    final visited = <String>{target.replyId};
    String? currentParentId = target.parentReplyId;
    var steps = 0;
    while (currentParentId != null && steps < 2048) {
      if (!visited.add(currentParentId)) break;
      steps++;
      final parent = byId[currentParentId];
      if (parent == null) break;
      reversedChain.add(parent);
      currentParentId = parent.parentReplyId;
    }

    return ReplyThreadPath(
      entryId: target.entryId,
      entry: entry,
      ancestorChain: List.unmodifiable(reversedChain.reversed),
      targetReply: target,
    );
  }

  /// Creates a plain-text reply under [entryId] (and optional same-entry [parentReplyId]).
  ReadingReply createReply({
    required String replyId,
    required String entryId,
    String? parentReplyId,
    required String content,
    required DateTime now,
  }) {
    if (content.trim().isEmpty) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.emptyReplyContent,
        'Reply content cannot be empty',
      );
    }
    return _inWriteTransaction('createReply', (db) {
      final entryExists = db.select(
        'SELECT 1 FROM reading_entries WHERE entry_id = ?;',
        [entryId],
      );
      if (entryExists.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.entryNotFound,
          'ReadingEntry not found: $entryId',
        );
      }

      if (parentReplyId != null) {
        final parentRows = db.select(
          'SELECT entry_id FROM reading_replies WHERE reply_id = ?;',
          [parentReplyId],
        );
        if (parentRows.isEmpty) {
          throw ReadingTimelineException(
            ReadingTimelineErrorCode.replyNotFound,
            'Parent reply not found: $parentReplyId',
          );
        }
        if (parentRows.first['entry_id'] != entryId) {
          throw ReadingTimelineException(
            ReadingTimelineErrorCode.replyEntryMismatch,
            'Parent reply $parentReplyId does not belong to entry $entryId',
          );
        }
      }

      final reply = ReadingReply(
        replyId: replyId,
        entryId: entryId,
        parentReplyId: parentReplyId,
        content: content,
        isDeleted: false,
        createdAt: now,
        updatedAt: now,
      );
      db.execute('''
        INSERT INTO reading_replies (
          reply_id, entry_id, parent_reply_id, content, is_deleted, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 0, ?, ?);
      ''', [
        reply.replyId,
        reply.entryId,
        reply.parentReplyId,
        reply.content,
        reply.createdAt.millisecondsSinceEpoch,
        reply.updatedAt.millisecondsSinceEpoch,
      ]);
      return reply;
    });
  }

  /// Updates an existing non-deleted reply's text content and `updatedAt` timestamp.
  ReadingReply editReply({
    required String replyId,
    required String content,
    required DateTime now,
  }) {
    if (content.trim().isEmpty) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.emptyReplyContent,
        'Reply content cannot be empty',
      );
    }
    return _inWriteTransaction('editReply', (db) {
      final rows = db.select(
        'SELECT * FROM reading_replies WHERE reply_id = ?;',
        [replyId],
      );
      if (rows.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.replyNotFound,
          'Reply not found: $replyId',
        );
      }
      final existing = ReadingReply.fromRow(rows.first);
      if (existing.isDeleted) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.replyAlreadyDeletedEdit,
          'Cannot edit soft-deleted reply: $replyId',
        );
      }
      db.execute(
        'UPDATE reading_replies SET content = ?, updated_at = ? WHERE reply_id = ?;',
        [content, now.millisecondsSinceEpoch, replyId],
      );
      return ReadingReply(
        replyId: existing.replyId,
        entryId: existing.entryId,
        parentReplyId: existing.parentReplyId,
        content: content,
        isDeleted: false,
        createdAt: existing.createdAt,
        updatedAt: now,
      );
    });
  }

  /// Deletes a reply and performs same-transaction upward cascade cleanup of empty soft-deleted ancestors.
  ///
  /// Idempotent if target is already soft-deleted with children (leaves `updatedAt` untouched).
  void deleteReply({
    required String entryId,
    required String replyId,
    required DateTime now,
  }) {
    _inWriteTransaction('deleteReply', (db) {
      final targetRows = db.select(
        'SELECT reply_id, parent_reply_id, is_deleted FROM reading_replies WHERE reply_id = ? AND entry_id = ?;',
        [replyId, entryId],
      );
      if (targetRows.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.replyNotFound,
          'Reply $replyId not found under entry $entryId',
        );
      }

      final targetRow = targetRows.first;
      final isAlreadyDeleted = (targetRow['is_deleted'] as int) != 0;
      final hasChildren = db.select(
        'SELECT 1 FROM reading_replies WHERE parent_reply_id = ? AND entry_id = ? LIMIT 1;',
        [replyId, entryId],
      ).isNotEmpty;

      if (hasChildren) {
        if (isAlreadyDeleted) {
          // Already soft-deleted placeholder with children: idempotent no-op.
          return;
        }
        db.execute(
          'UPDATE reading_replies SET is_deleted = 1, content = ?, updated_at = ? WHERE reply_id = ? AND entry_id = ?;',
          ['', now.millisecondsSinceEpoch, replyId, entryId],
        );
        return;
      }

      // Leaf node: hard-delete target and cascade upwards across empty soft-deleted ancestors.
      db.execute(
        'DELETE FROM reading_replies WHERE reply_id = ? AND entry_id = ?;',
        [replyId, entryId],
      );

      String? currentAncestorId = targetRow['parent_reply_id'] as String?;
      final visited = <String>{replyId};
      const maxSteps = 2048;
      var steps = 0;

      while (currentAncestorId != null && steps < maxSteps) {
        if (!visited.add(currentAncestorId)) {
          break;
        }
        steps++;

        final parentRows = db.select(
          'SELECT reply_id, parent_reply_id, is_deleted FROM reading_replies WHERE reply_id = ? AND entry_id = ?;',
          [currentAncestorId, entryId],
        );
        if (parentRows.isEmpty) {
          break;
        }

        final parentRow = parentRows.first;
        final parentIsDeleted = (parentRow['is_deleted'] as int) != 0;
        if (!parentIsDeleted) {
          break;
        }

        final parentHasChildren = db.select(
          'SELECT 1 FROM reading_replies WHERE parent_reply_id = ? AND entry_id = ? LIMIT 1;',
          [currentAncestorId, entryId],
        ).isNotEmpty;
        if (parentHasChildren) {
          break;
        }

        db.execute(
          'DELETE FROM reading_replies WHERE reply_id = ? AND entry_id = ?;',
          [currentAncestorId, entryId],
        );
        currentAncestorId = parentRow['parent_reply_id'] as String?;
      }
    });
  }

  /// Returns unified total count, rated count, and mean rating across all
  /// existing records for `(sourceKey, comicId)` regardless of `record_type`.
  ComicTimelineSummary getComicSummary(String sourceKey, String comicId) {
    final normSource = sourceKey.trim();
    final normComicId = comicId.trim();
    if (normSource.isEmpty || normComicId.isEmpty) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidQuery,
        'Comic summary requires non-empty sourceKey and comicId',
      );
    }

    final db = _requireDb;
    final rows = db.select(
      '''
      SELECT
        COUNT(*) AS total_count,
        COUNT(rating) AS rated_count,
        SUM(rating) AS rating_sum
      FROM reading_entries
      WHERE source_key = ? AND comic_id = ?;
      ''',
      [normSource, normComicId],
    );
    if (rows.isEmpty) {
      return ComicTimelineSummary.empty(normSource, normComicId);
    }
    final row = rows.first;
    final totalCount = row['total_count'] as int? ?? 0;
    final ratedCount = row['rated_count'] as int? ?? 0;
    final ratingSumNum = row['rating_sum'] as num?;
    final avgRating = (ratedCount > 0 && ratingSumNum != null)
        ? ratingSumNum.toDouble() / ratedCount
        : null;
    return ComicTimelineSummary(
      sourceKey: normSource,
      comicId: normComicId,
      totalEntryCount: totalCount,
      ratedCount: ratedCount,
      averageRating: avgRating,
    );
  }

  /// Fetches all replies for [entryId] in a single query ordered chronologically.
  List<ReadingReply> getRepliesFlat(String entryId) {
    final db = _requireDb;
    final rows = db.select(
      '''
      SELECT reply_id, entry_id, parent_reply_id, content, is_deleted, created_at, updated_at
      FROM reading_replies
      WHERE entry_id = ?
      ORDER BY created_at ASC, reply_id ASC;
      ''',
      [entryId],
    );
    return rows.map(ReadingReply.fromRow).toList(growable: false);
  }

  /// Fetches and iteratively assembles the reply tree for [entryId].
  List<ReadingReplyNode> getReplyTree(String entryId) {
    return buildReplyTree(getRepliesFlat(entryId));
  }

  /// Iteratively builds an immutable reply forest without recursion (safe for 500+ depth).
  static List<ReadingReplyNode> buildReplyTree(List<ReadingReply> replies) {
    if (replies.isEmpty) return const [];

    final byId = <String, ReadingReply>{
      for (final r in replies) r.replyId: r,
    };
    final childrenMap = <String?, List<ReadingReply>>{};
    final roots = <ReadingReply>[];

    for (final reply in replies) {
      final parentId = reply.parentReplyId;
      if (parentId == null ||
          parentId == reply.replyId ||
          !byId.containsKey(parentId)) {
        roots.add(reply);
      } else {
        childrenMap.putIfAbsent(parentId, () => []).add(reply);
      }
    }

    // Also include disconnected cycles if abnormal data existed without any root parent.
    final builtRoots = <ReadingReplyNode>[];
    final visitedGlobally = <String>{};

    void processRoot(ReadingReply rootReply) {
      if (!visitedGlobally.add(rootReply.replyId)) return;
      final stack = <_TreeBuildFrame>[
        _TreeBuildFrame(reply: rootReply, depth: 0, expanded: false),
      ];
      final builtChildrenById = <String, List<ReadingReplyNode>>{};
      final activeAncestors = <String>{rootReply.replyId};
      ReadingReplyNode? rootNode;

      while (stack.isNotEmpty) {
        final frame = stack.removeLast();
        final id = frame.reply.replyId;
        if (!frame.expanded) {
          stack.add(_TreeBuildFrame(reply: frame.reply, depth: frame.depth, expanded: true));
          final rawChildren = childrenMap[id] ?? const [];
          for (var i = rawChildren.length - 1; i >= 0; i--) {
            final child = rawChildren[i];
            if (activeAncestors.contains(child.replyId) ||
                !visitedGlobally.add(child.replyId)) {
              continue;
            }
            activeAncestors.add(child.replyId);
            stack.add(
              _TreeBuildFrame(
                reply: child,
                depth: frame.depth + 1,
                expanded: false,
              ),
            );
          }
        } else {
          activeAncestors.remove(id);
          final node = ReadingReplyNode(
            reply: frame.reply,
            children: List.unmodifiable(builtChildrenById[id] ?? const []),
            depth: frame.depth,
          );
          if (frame.depth == 0) {
            rootNode = node;
          } else {
            final parentId = frame.reply.parentReplyId!;
            builtChildrenById.putIfAbsent(parentId, () => []).add(node);
          }
        }
      }

      if (rootNode != null) {
        builtRoots.add(rootNode);
      }
    }

    for (final root in roots) {
      processRoot(root);
    }
    // Defensive sweep for pure-cycle orphan clusters (if any).
    for (final reply in replies) {
      if (!visitedGlobally.contains(reply.replyId)) {
        processRoot(reply);
      }
    }

    return List.unmodifiable(builtRoots);
  }

  /// Lists all pending/failed cleanup outbox tasks ordered oldest first.
  List<AttachmentCleanupTask> listPendingCleanupTasks() {
    final db = _requireDb;
    final rows = db.select(
      '''
      SELECT * FROM attachment_cleanup_tasks
      ORDER BY updated_at ASC, created_at ASC;
      ''',
    );
    return rows.map(AttachmentCleanupTask.fromRow).toList(growable: false);
  }

  void deleteCleanupTask(String taskId) {
    final db = _requireDb;
    db.execute(
      'DELETE FROM attachment_cleanup_tasks WHERE task_id = ?;',
      [taskId],
    );
  }

  void markCleanupTaskFailed({
    required String taskId,
    required String error,
    required DateTime updatedAt,
  }) {
    final db = _requireDb;
    db.execute(
      '''
      UPDATE attachment_cleanup_tasks
      SET status = 'failed',
          retry_count = retry_count + 1,
          last_error = ?,
          updated_at = ?
      WHERE task_id = ?;
      ''',
      [error, updatedAt.millisecondsSinceEpoch, taskId],
    );
  }

  void insertOrphanCleanupTask(AttachmentCleanupTask task) {
    _inWriteTransaction('insertCleanupTask', (db) {
      _insertCleanupTaskRow(db, task);
    });
  }

  /// Returns every committed `relative_path` currently referenced in `reading_attachments`.
  Set<String> listAllAttachmentRelativePaths() {
    final db = _requireDb;
    final rows = db.select('SELECT relative_path FROM reading_attachments;');
    return {for (final r in rows) r['relative_path'] as String};
  }

  /// Returns read-only row counts of core tables for `StorageManager.enrichSnapshot`.
  Map<String, int?> getCoreTableRowCounts() {
    final db = _requireDb;
    const tables = [
      'reading_entries',
      'reading_attachments',
      'reading_replies',
      'attachment_cleanup_tasks',
    ];
    final counts = <String, int?>{};
    for (final table in tables) {
      try {
        final res = db.select('SELECT COUNT(*) FROM $table;');
        counts[table] = res.isNotEmpty ? (res.first[0] as int?) : 0;
      } catch (_) {
        counts[table] = null;
      }
    }
    return counts;
  }

  int _queryValidReplyCountForEntry(Database db, String entryId) {
    final rows = db.select(
      'SELECT COUNT(*) AS cnt FROM reading_replies WHERE entry_id = ? AND is_deleted = 0;',
      [entryId],
    );
    return rows.isNotEmpty ? (rows.first['cnt'] as int? ?? 0) : 0;
  }

  void _insertAttachmentRow(Database db, ReadingAttachment att) {
    db.execute('''
      INSERT INTO reading_attachments (
        attachment_id, entry_id, sort_order, relative_path, mime_type,
        file_size, width, height, source_type, source_page, source_side, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
    ''', [
      att.attachmentId,
      att.entryId,
      att.sortOrder,
      att.relativePath,
      att.mimeType,
      att.fileSize,
      att.width,
      att.height,
      att.sourceType.wireName,
      att.sourcePage,
      att.sourceSide?.wireName,
      att.createdAt.millisecondsSinceEpoch,
    ]);
  }

  List<ReadingTag> listTagsWithCounts() {
    final db = _requireDb;
    final rows = db.select('''
      SELECT rt.*, COUNT(ret.entry_id) AS entry_count
      FROM reading_tags rt
      LEFT JOIN reading_entry_tags ret ON ret.tag_id = rt.tag_id
      GROUP BY rt.tag_id
      ORDER BY entry_count DESC, rt.display_name COLLATE NOCASE ASC, rt.tag_id ASC;
    ''');
    return rows.map(ReadingTag.fromRow).toList(growable: false);
  }

  ReadingTag? getTag(String tagId) {
    final db = _requireDb;
    final rows = db.select('''
      SELECT rt.*, COUNT(ret.entry_id) AS entry_count
      FROM reading_tags rt
      LEFT JOIN reading_entry_tags ret ON ret.tag_id = rt.tag_id
      WHERE rt.tag_id = ?
      GROUP BY rt.tag_id;
    ''', [tagId]);
    if (rows.isEmpty) return null;
    return ReadingTag.fromRow(rows.first);
  }

  ({ReadingTag tag, bool created}) createOrReuseTag({
    required String tagId,
    required String displayName,
    required DateTime now,
  }) {
    final clean = ReadingEntryValidator.validateTagDisplayName(displayName);
    final norm = ReadingEntryValidator.normalizeTagKey(clean);
    return _inWriteTransaction('createTag', (db) {
      final existing = db.select(
        'SELECT * FROM reading_tags WHERE normalized_name = ?;',
        [norm],
      );
      if (existing.isNotEmpty) {
        final foundId = existing.first['tag_id'] as String;
        final countRow = db.select(
          'SELECT COUNT(*) AS cnt FROM reading_entry_tags WHERE tag_id = ?;',
          [foundId],
        );
        final cnt = countRow.isNotEmpty ? (countRow.first['cnt'] as int? ?? 0) : 0;
        return (
          tag: ReadingTag.fromRow(existing.first, entryCount: cnt),
          created: false,
        );
      }

      final ts = now.millisecondsSinceEpoch;
      db.execute('''
        INSERT INTO reading_tags (
          tag_id, normalized_name, display_name, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?);
      ''', [tagId, norm, clean, ts, ts]);
      return (
        tag: ReadingTag(
          tagId: tagId,
          normalizedName: norm,
          displayName: clean,
          createdAt: now,
          updatedAt: now,
          entryCount: 0,
        ),
        created: true,
      );
    });
  }

  ReadingTag renameTag({
    required String tagId,
    required String displayName,
    required DateTime now,
  }) {
    final clean = ReadingEntryValidator.validateTagDisplayName(displayName);
    final norm = ReadingEntryValidator.normalizeTagKey(clean);
    return _inWriteTransaction('renameTag', (db) {
      final existingRows = db.select(
        'SELECT * FROM reading_tags WHERE tag_id = ?;',
        [tagId],
      );
      if (existingRows.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.tagNotFound,
          'ReadingTag not found: $tagId',
        );
      }

      final conflictRows = db.select(
        'SELECT tag_id FROM reading_tags WHERE normalized_name = ? AND tag_id != ?;',
        [norm, tagId],
      );
      if (conflictRows.isNotEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.duplicateTagName,
          'A tag with name "$clean" already exists',
        );
      }

      final ts = now.millisecondsSinceEpoch;
      db.execute(
        '''
        UPDATE reading_tags
        SET normalized_name = ?, display_name = ?, updated_at = ?
        WHERE tag_id = ?;
        ''',
        [norm, clean, ts, tagId],
      );

      final countRow = db.select(
        'SELECT COUNT(*) AS cnt FROM reading_entry_tags WHERE tag_id = ?;',
        [tagId],
      );
      final cnt = countRow.isNotEmpty ? (countRow.first['cnt'] as int? ?? 0) : 0;
      return ReadingTag(
        tagId: tagId,
        normalizedName: norm,
        displayName: clean,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          existingRows.first['created_at'] as int,
          isUtc: true,
        ),
        updatedAt: now,
        entryCount: cnt,
      );
    });
  }

  void deleteTag(String tagId) {
    _inWriteTransaction('deleteTag', (db) {
      final existing = db.select(
        'SELECT 1 FROM reading_tags WHERE tag_id = ?;',
        [tagId],
      );
      if (existing.isEmpty) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.tagNotFound,
          'ReadingTag not found: $tagId',
        );
      }
      db.execute('DELETE FROM reading_tags WHERE tag_id = ?;', [tagId]);
    });
  }

  List<ReadingTag> _queryTagsForEntry(Database db, String entryId) {
    final rows = db.select('''
      SELECT rt.*
      FROM reading_entry_tags ret
      INNER JOIN reading_tags rt ON rt.tag_id = ret.tag_id
      WHERE ret.entry_id = ?
      ORDER BY ret.sort_order ASC, rt.tag_id ASC;
    ''', [entryId]);
    return rows.map(ReadingTag.fromRow).toList(growable: false);
  }

  List<ReadingTag> _resolveAndWriteEntryTags({
    required Database db,
    required String entryId,
    required List<TagDraftItem> tagDrafts,
    required DateTime now,
    String Function()? tagIdAllocator,
  }) {
    ReadingEntryValidator.validateTagDrafts(tagDrafts);

    final resolved = <ReadingTag>[];
    final seenTagIds = <String>{};
    final ts = now.millisecondsSinceEpoch;

    for (final draft in tagDrafts) {
      late final ReadingTag tag;
      switch (draft) {
        case ExistingTagDraft(:final tagId):
          final rows = db.select(
            'SELECT * FROM reading_tags WHERE tag_id = ?;',
            [tagId],
          );
          if (rows.isEmpty) {
            throw ReadingTimelineException(
              ReadingTimelineErrorCode.tagNotFound,
              'ReadingTag not found: $tagId',
            );
          }
          tag = ReadingTag.fromRow(rows.first);
        case NewTagDraft(:final displayName):
          final clean = ReadingEntryValidator.validateTagDisplayName(displayName);
          final norm = ReadingEntryValidator.normalizeTagKey(clean);
          final existing = db.select(
            'SELECT * FROM reading_tags WHERE normalized_name = ?;',
            [norm],
          );
          if (existing.isNotEmpty) {
            tag = ReadingTag.fromRow(existing.first);
          } else {
            final newTagId = tagIdAllocator?.call() ??
                '${entryId}_${now.microsecondsSinceEpoch}_${resolved.length}';
            db.execute('''
              INSERT INTO reading_tags (
                tag_id, normalized_name, display_name, created_at, updated_at
              ) VALUES (?, ?, ?, ?, ?);
            ''', [newTagId, norm, clean, ts, ts]);
            tag = ReadingTag(
              tagId: newTagId,
              normalizedName: norm,
              displayName: clean,
              createdAt: now,
              updatedAt: now,
              entryCount: 0,
            );
          }
      }

      if (seenTagIds.add(tag.tagId)) {
        resolved.add(tag);
      }
    }

    if (resolved.length > kReadingTimelineMaxTagsPerEntry) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.tooManyTags,
        'Maximum $kReadingTimelineMaxTagsPerEntry tags allowed per entry',
      );
    }

    db.execute('DELETE FROM reading_entry_tags WHERE entry_id = ?;', [entryId]);
    for (var i = 0; i < resolved.length; i++) {
      db.execute('''
        INSERT INTO reading_entry_tags (entry_id, tag_id, sort_order)
        VALUES (?, ?, ?);
      ''', [entryId, resolved[i].tagId, i]);
    }

    return List.unmodifiable(resolved);
  }

  void _insertCleanupTaskRow(Database db, AttachmentCleanupTask task) {
    db.execute('''
      INSERT INTO attachment_cleanup_tasks (
        task_id, relative_path, entry_id, reason, status, retry_count, last_error, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
    ''', [
      task.taskId,
      task.relativePath,
      task.entryId,
      task.reason.wireName,
      task.status.wireName,
      task.retryCount,
      task.lastError,
      task.createdAt.millisecondsSinceEpoch,
      task.updatedAt.millisecondsSinceEpoch,
    ]);
  }
}

class _TreeBuildFrame {
  final ReadingReply reply;
  final int depth;
  final bool expanded;

  const _TreeBuildFrame({
    required this.reply,
    required this.depth,
    required this.expanded,
  });
}
