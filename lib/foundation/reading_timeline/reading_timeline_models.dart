import 'dart:convert';
import 'package:sqlite3/sqlite3.dart' show Row;

/// Maximum number of attachments permitted per Reading Timeline entry.
const int kReadingTimelineMaxAttachments = 10;

/// Maximum character length of a Reading Timeline tag display name (after trim).
const int kReadingTimelineMaxTagNameLength = 24;

/// Maximum number of tags permitted per Reading Timeline entry.
const int kReadingTimelineMaxTagsPerEntry = 10;

/// Supported primary record types in Reading Timeline.
enum ReadingRecordType {
  moment('moment'),
  pageNote('pageNote'),
  review('review');

  final String wireName;

  const ReadingRecordType(this.wireName);

  static ReadingRecordType fromWire(String raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    throw ArgumentError.value(raw, 'recordType', 'Unknown ReadingRecordType');
  }
}

/// Supported origins of a Reading Timeline attachment.
enum AttachmentSourceType {
  localPick('localPick'),
  readerPage('readerPage');

  final String wireName;

  const AttachmentSourceType(this.wireName);

  static AttachmentSourceType fromWire(String raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    throw ArgumentError.value(
      raw,
      'sourceType',
      'Unknown AttachmentSourceType',
    );
  }
}

/// Optional page position indicator for Reader-captured attachments.
enum AttachmentSide {
  left('left'),
  right('right'),
  single('single');

  final String wireName;

  const AttachmentSide(this.wireName);

  static AttachmentSide? fromWireOrNull(String? raw) {
    if (raw == null) return null;
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    throw ArgumentError.value(raw, 'sourceSide', 'Unknown AttachmentSide');
  }
}

/// Persisted status of an attachment physical cleanup task.
enum AttachmentCleanupStatus {
  pending('pending'),
  failed('failed');

  final String wireName;

  const AttachmentCleanupStatus(this.wireName);

  static AttachmentCleanupStatus fromWire(String raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    throw ArgumentError.value(
      raw,
      'status',
      'Unknown AttachmentCleanupStatus',
    );
  }
}

/// Audit reason describing why a cleanup outbox task was created.
enum AttachmentCleanupReason {
  entryEditRemoved('entry_edit_removed'),
  entryDeleted('entry_deleted'),
  orphanRecovery('orphan_recovery');

  final String wireName;

  const AttachmentCleanupReason(this.wireName);

  static AttachmentCleanupReason fromWire(String raw) {
    for (final value in values) {
      if (value.wireName == raw) return value;
    }
    throw ArgumentError.value(
      raw,
      'reason',
      'Unknown AttachmentCleanupReason',
    );
  }
}

/// Machine-readable error codes thrown by Reading Timeline validation and storage.
enum ReadingTimelineErrorCode {
  notInitialized,
  emptyContentAndAttachments,
  emptyReviewPayload,
  missingComicReference,
  incompleteComicReference,
  invalidRatingValue,
  ratingNotAllowedForType,
  invalidChapterContext,
  invalidPageNumber,
  invalidAttachmentSourceMetadata,
  immutableRecordType,
  entryNotFound,
  tooManyAttachments,
  duplicateAttachmentOrder,
  invalidAttachmentSelection,
  unsupportedImageFormat,
  corruptedImageFile,
  attachmentFileNotFound,
  pathTraversalBlocked,
  stagingSessionMismatch,
  invalidQuery,
  replyNotFound,
  replyEntryMismatch,
  replyAlreadyDeletedEdit,
  emptyReplyContent,
  cycleDetected,
  emptyTagName,
  tagNameTooLong,
  duplicateTagName,
  tagNotFound,
  tooManyTags,
}

/// Domain exception surfaced by Reading Timeline validation, storage, and DB layers.
class ReadingTimelineException implements Exception {
  final ReadingTimelineErrorCode code;
  final String message;
  final Object? cause;

  const ReadingTimelineException(this.code, this.message, [this.cause]);

  @override
  String toString() =>
      'ReadingTimelineException(${code.name}): $message${cause != null ? ' ($cause)' : ''}';
}

/// Comic, chapter, and 1-based raw page snapshot attached to a [ReadingEntry].
class ComicChapterContext {
  final String? sourceKey;
  final String? comicId;
  final String? comicTitleSnapshot;
  final String? comicCoverSnapshot;
  final String? chapterId;

  /// 1-based chapter index; when [chapterGroup] is non-null, 1-based within that group.
  final int? chapterIndex;

  /// Optional 1-based chapter group index, matching `History.group`.
  final int? chapterGroup;
  final String? chapterTitleSnapshot;

  /// Optional 1-based raw image page index (never display screen index or 0-based).
  final int? page;

  const ComicChapterContext({
    this.sourceKey,
    this.comicId,
    this.comicTitleSnapshot,
    this.comicCoverSnapshot,
    this.chapterId,
    this.chapterIndex,
    this.chapterGroup,
    this.chapterTitleSnapshot,
    this.page,
  });

  static const ComicChapterContext empty = ComicChapterContext();

  bool get hasPairedComicReference =>
      (sourceKey?.trim().isNotEmpty ?? false) &&
      (comicId?.trim().isNotEmpty ?? false);

  bool get hasAnyComicReferenceField =>
      sourceKey != null ||
      comicId != null ||
      comicTitleSnapshot != null ||
      comicCoverSnapshot != null;

  bool get hasAnyLocationField =>
      chapterId != null ||
      chapterIndex != null ||
      chapterGroup != null ||
      chapterTitleSnapshot != null ||
      page != null;

  factory ComicChapterContext.fromRow(Row row) {
    return ComicChapterContext(
      sourceKey: row['source_key'] as String?,
      comicId: row['comic_id'] as String?,
      comicTitleSnapshot: row['comic_title_snapshot'] as String?,
      comicCoverSnapshot: row['comic_cover_snapshot'] as String?,
      chapterId: row['chapter_id'] as String?,
      chapterIndex: row['chapter_index'] as int?,
      chapterGroup: row['chapter_group'] as int?,
      chapterTitleSnapshot: row['chapter_title_snapshot'] as String?,
      page: row['page'] as int?,
    );
  }

  factory ComicChapterContext.fromJson(Map<String, dynamic> json) {
    return ComicChapterContext(
      sourceKey: json['sourceKey'] as String?,
      comicId: json['comicId'] as String?,
      comicTitleSnapshot: json['comicTitleSnapshot'] as String?,
      comicCoverSnapshot: json['comicCoverSnapshot'] as String?,
      chapterId: json['chapterId'] as String?,
      chapterIndex: (json['chapterIndex'] as num?)?.toInt(),
      chapterGroup: (json['chapterGroup'] as num?)?.toInt(),
      chapterTitleSnapshot: json['chapterTitleSnapshot'] as String?,
      page: (json['page'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'sourceKey': sourceKey,
    'comicId': comicId,
    'comicTitleSnapshot': comicTitleSnapshot,
    'comicCoverSnapshot': comicCoverSnapshot,
    'chapterId': chapterId,
    'chapterIndex': chapterIndex,
    'chapterGroup': chapterGroup,
    'chapterTitleSnapshot': chapterTitleSnapshot,
    'page': page,
  };
}

/// Full-resolution image attachment metadata belonging to a [ReadingEntry].
class ReadingAttachment {
  final String attachmentId;
  final String entryId;
  final int sortOrder;

  /// Relative path under `reading_timeline_media/`, e.g. `attachments/<entryId>/<id>.png`.
  final String relativePath;
  final String mimeType;
  final int fileSize;
  final int width;
  final int height;
  final AttachmentSourceType sourceType;

  /// Optional 1-based raw image page (only allowed when [sourceType] == `readerPage`).
  final int? sourcePage;
  final AttachmentSide? sourceSide;
  final DateTime createdAt;

  const ReadingAttachment({
    required this.attachmentId,
    required this.entryId,
    required this.sortOrder,
    required this.relativePath,
    required this.mimeType,
    required this.fileSize,
    required this.width,
    required this.height,
    required this.sourceType,
    this.sourcePage,
    this.sourceSide,
    required this.createdAt,
  });

  ReadingAttachment copyWith({
    int? sortOrder,
  }) {
    return ReadingAttachment(
      attachmentId: attachmentId,
      entryId: entryId,
      sortOrder: sortOrder ?? this.sortOrder,
      relativePath: relativePath,
      mimeType: mimeType,
      fileSize: fileSize,
      width: width,
      height: height,
      sourceType: sourceType,
      sourcePage: sourcePage,
      sourceSide: sourceSide,
      createdAt: createdAt,
    );
  }

  factory ReadingAttachment.fromRow(Row row) {
    return ReadingAttachment(
      attachmentId: row['attachment_id'] as String,
      entryId: row['entry_id'] as String,
      sortOrder: row['sort_order'] as int,
      relativePath: row['relative_path'] as String,
      mimeType: row['mime_type'] as String,
      fileSize: row['file_size'] as int,
      width: row['width'] as int,
      height: row['height'] as int,
      sourceType: AttachmentSourceType.fromWire(row['source_type'] as String),
      sourcePage: row['source_page'] as int?,
      sourceSide: AttachmentSide.fromWireOrNull(row['source_side'] as String?),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }

  Map<String, Object?> toDbMap() => {
    'attachment_id': attachmentId,
    'entry_id': entryId,
    'sort_order': sortOrder,
    'relative_path': relativePath,
    'mime_type': mimeType,
    'file_size': fileSize,
    'width': width,
    'height': height,
    'source_type': sourceType.wireName,
    'source_page': sourcePage,
    'source_side': sourceSide?.wireName,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  factory ReadingAttachment.fromJson(Map<String, dynamic> json) {
    return ReadingAttachment(
      attachmentId: json['attachmentId'] as String,
      entryId: json['entryId'] as String,
      sortOrder: (json['sortOrder'] as num).toInt(),
      relativePath: json['relativePath'] as String,
      mimeType: json['mimeType'] as String,
      fileSize: (json['fileSize'] as num).toInt(),
      width: (json['width'] as num).toInt(),
      height: (json['height'] as num).toInt(),
      sourceType: AttachmentSourceType.fromWire(json['sourceType'] as String),
      sourcePage: (json['sourcePage'] as num?)?.toInt(),
      sourceSide: AttachmentSide.fromWireOrNull(json['sourceSide'] as String?),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num).toInt(),
        isUtc: true,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'attachmentId': attachmentId,
    'entryId': entryId,
    'sortOrder': sortOrder,
    'relativePath': relativePath,
    'mimeType': mimeType,
    'fileSize': fileSize,
    'width': width,
    'height': height,
    'sourceType': sourceType.wireName,
    'sourcePage': sourcePage,
    'sourceSide': sourceSide?.wireName,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };
}

/// Primary Reading Timeline entry (Moment, Page Note, or Review).
class ReadingEntry {
  final String entryId;
  final ReadingRecordType recordType;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String content;

  /// Optional integer 1..5 for `review`; always `null` for `moment` and `pageNote`.
  final int? rating;
  final ComicChapterContext comicContext;
  final List<ReadingAttachment> attachments;

  /// Count of non-deleted (`is_deleted = 0`) replies under this entry.
  final int replyCount;

  /// Ordered custom tags associated with this entry.
  final List<ReadingTag> tags;

  const ReadingEntry({
    required this.entryId,
    required this.recordType,
    required this.createdAt,
    required this.updatedAt,
    required this.content,
    this.rating,
    this.comicContext = ComicChapterContext.empty,
    this.attachments = const [],
    this.replyCount = 0,
    this.tags = const [],
  });

  String? get sourceKey => comicContext.sourceKey;
  String? get comicId => comicContext.comicId;
  String? get comicTitleSnapshot => comicContext.comicTitleSnapshot;
  String? get comicCoverSnapshot => comicContext.comicCoverSnapshot;
  String? get chapterId => comicContext.chapterId;
  int? get chapterIndex => comicContext.chapterIndex;
  int? get chapterGroup => comicContext.chapterGroup;
  String? get chapterTitleSnapshot => comicContext.chapterTitleSnapshot;
  int? get page => comicContext.page;

  factory ReadingEntry.fromRow(
    Row row, {
    List<ReadingAttachment> attachments = const [],
    int replyCount = 0,
    List<ReadingTag> tags = const [],
  }) {
    return ReadingEntry(
      entryId: row['entry_id'] as String,
      recordType: ReadingRecordType.fromWire(row['record_type'] as String),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
      content: row['content'] as String,
      rating: row['rating'] as int?,
      comicContext: ComicChapterContext.fromRow(row),
      attachments: List.unmodifiable(attachments),
      replyCount: replyCount,
      tags: List.unmodifiable(tags),
    );
  }

  Map<String, Object?> toDbMap() => {
    'entry_id': entryId,
    'record_type': recordType.wireName,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
    'content': content,
    'rating': rating,
    'source_key': comicContext.sourceKey,
    'comic_id': comicContext.comicId,
    'comic_title_snapshot': comicContext.comicTitleSnapshot,
    'comic_cover_snapshot': comicContext.comicCoverSnapshot,
    'chapter_id': comicContext.chapterId,
    'chapter_index': comicContext.chapterIndex,
    'chapter_group': comicContext.chapterGroup,
    'chapter_title_snapshot': comicContext.chapterTitleSnapshot,
    'page': comicContext.page,
  };

  factory ReadingEntry.fromJson(Map<String, dynamic> json) {
    final rawAttachments = json['attachments'] as List<dynamic>? ?? const [];
    return ReadingEntry(
      entryId: json['entryId'] as String,
      recordType: ReadingRecordType.fromWire(json['recordType'] as String),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num).toInt(),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAt'] as num).toInt(),
        isUtc: true,
      ),
      content: json['content'] as String? ?? '',
      rating: (json['rating'] as num?)?.toInt(),
      comicContext: json['comicContext'] is Map<String, dynamic>
          ? ComicChapterContext.fromJson(
              json['comicContext'] as Map<String, dynamic>,
            )
          : ComicChapterContext.fromJson(json),
      attachments: rawAttachments
          .map((e) => ReadingAttachment.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(growable: false),
      replyCount: (json['replyCount'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'entryId': entryId,
    'recordType': recordType.wireName,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'content': content,
    'rating': rating,
    'comicContext': comicContext.toJson(),
    'attachments': attachments.map((e) => e.toJson()).toList(growable: false),
    'replyCount': replyCount,
  };

  @override
  String toString() => jsonEncode(toJson());
}

/// Plain-text reply record supporting arbitrary tree nesting and soft-delete placeholders.
class ReadingReply {
  final String replyId;
  final String entryId;
  final String? parentReplyId;
  final String content;
  final bool isDeleted;
  final DateTime createdAt;
  final DateTime updatedAt;

  const ReadingReply({
    required this.replyId,
    required this.entryId,
    this.parentReplyId,
    required this.content,
    required this.isDeleted,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ReadingReply.fromRow(Row row) {
    return ReadingReply(
      replyId: row['reply_id'] as String,
      entryId: row['entry_id'] as String,
      parentReplyId: row['parent_reply_id'] as String?,
      content: row['content'] as String,
      isDeleted: (row['is_deleted'] as int) != 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }

  Map<String, Object?> toDbMap() => {
    'reply_id': replyId,
    'entry_id': entryId,
    'parent_reply_id': parentReplyId,
    'content': content,
    'is_deleted': isDeleted ? 1 : 0,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
  };

  factory ReadingReply.fromJson(Map<String, dynamic> json) {
    return ReadingReply(
      replyId: json['replyId'] as String,
      entryId: json['entryId'] as String,
      parentReplyId: json['parentReplyId'] as String?,
      content: json['content'] as String? ?? '',
      isDeleted: json['isDeleted'] as bool? ?? false,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (json['createdAt'] as num).toInt(),
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAt'] as num).toInt(),
        isUtc: true,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'replyId': replyId,
    'entryId': entryId,
    'parentReplyId': parentReplyId,
    'content': content,
    'isDeleted': isDeleted,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };
}

/// Tree node assembled iteratively from flat [ReadingReply] rows.
class ReadingReplyNode {
  final ReadingReply reply;
  final List<ReadingReplyNode> children;
  final int depth;

  const ReadingReplyNode({
    required this.reply,
    required this.children,
    required this.depth,
  });
}

/// Outbox task tracking physical attachment files pending deletion or retry.
class AttachmentCleanupTask {
  final String taskId;
  final String relativePath;
  final String? entryId;
  final AttachmentCleanupReason reason;
  final AttachmentCleanupStatus status;
  final int retryCount;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AttachmentCleanupTask({
    required this.taskId,
    required this.relativePath,
    this.entryId,
    required this.reason,
    required this.status,
    required this.retryCount,
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AttachmentCleanupTask.fromRow(Row row) {
    return AttachmentCleanupTask(
      taskId: row['task_id'] as String,
      relativePath: row['relative_path'] as String,
      entryId: row['entry_id'] as String?,
      reason: AttachmentCleanupReason.fromWire(row['reason'] as String),
      status: AttachmentCleanupStatus.fromWire(row['status'] as String),
      retryCount: row['retry_count'] as int,
      lastError: row['last_error'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}

/// Custom tag entity persisted in `reading_tags`.
class ReadingTag {
  final String tagId;
  final String normalizedName;
  final String displayName;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int entryCount;

  const ReadingTag({
    required this.tagId,
    required this.normalizedName,
    required this.displayName,
    required this.createdAt,
    required this.updatedAt,
    this.entryCount = 0,
  });

  factory ReadingTag.fromRow(Row row, {int? entryCount}) {
    final hasCount = row.keys.contains('entry_count');
    return ReadingTag(
      tagId: row['tag_id'] as String,
      normalizedName: row['normalized_name'] as String,
      displayName: row['display_name'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
      entryCount: entryCount ?? (hasCount ? (row['entry_count'] as int? ?? 0) : 0),
    );
  }
}

/// Draft tag selection item held in memory by the editor until `Save`.
sealed class TagDraftItem {
  const TagDraftItem();
}

/// References an already-persisted [ReadingTag] by its [tagId].
final class ExistingTagDraft extends TagDraftItem {
  final String tagId;

  const ExistingTagDraft(this.tagId);
}

/// Represents a newly created tag in the editor draft, resolved/persisted only on save.
final class NewTagDraft extends TagDraftItem {
  final String displayName;

  const NewTagDraft(this.displayName);
}

/// Query filter and pagination parameters for [ReadingEntry] lists.
class ReadingEntryQuery {
  final ReadingRecordType? recordType;
  final String? sourceKey;
  final String? comicId;
  final String? chapterId;
  final int? chapterIndex;
  final int? chapterGroup;
  final String? tagId;
  final String? searchQuery;
  final int limit;
  final int offset;
  final DateTime? beforeCreatedAt;
  final String? beforeEntryId;

  const ReadingEntryQuery({
    this.recordType,
    this.sourceKey,
    this.comicId,
    this.chapterId,
    this.chapterIndex,
    this.chapterGroup,
    this.tagId,
    this.searchQuery,
    this.limit = 20,
    this.offset = 0,
    this.beforeCreatedAt,
    this.beforeEntryId,
  });
}

/// Preview metadata of the direct parent (entry or parent reply) quoted by a reply card.
class ReadingReplyParentPreview {
  final bool isReplyParent;
  final String targetId;
  final String content;
  final DateTime createdAt;
  final bool isDeleted;
  final int attachmentCount;
  final int? rating;
  final String? chapterLocationLabel;

  const ReadingReplyParentPreview({
    required this.isReplyParent,
    required this.targetId,
    required this.content,
    required this.createdAt,
    this.isDeleted = false,
    this.attachmentCount = 0,
    this.rating,
    this.chapterLocationLabel,
  });
}

/// Base type for items in the unified Reading Timeline stream (entries + replies).
sealed class ReadingTimelineFeedItem {
  const ReadingTimelineFeedItem();

  DateTime get createdAt;
  int get sortKind;
  String get itemId;
}

/// Top-level [ReadingEntry] item in the unified timeline stream.
final class EntryTimelineItem extends ReadingTimelineFeedItem {
  final ReadingEntry entry;

  const EntryTimelineItem(this.entry);

  @override
  DateTime get createdAt => entry.createdAt;

  @override
  int get sortKind => 0;

  @override
  String get itemId => entry.entryId;
}

/// Independent [ReadingReply] item in the unified timeline stream with parent quote metadata.
final class ReplyTimelineItem extends ReadingTimelineFeedItem {
  final ReadingReply reply;
  final String entryId;
  final ComicChapterContext comicContext;
  final ReadingReplyParentPreview parentPreview;

  const ReplyTimelineItem({
    required this.reply,
    required this.entryId,
    required this.comicContext,
    required this.parentPreview,
  });

  @override
  DateTime get createdAt => reply.createdAt;

  @override
  int get sortKind => 1;

  @override
  String get itemId => reply.replyId;
}

/// Deterministic keyset cursor for unified timeline pagination (`created_at DESC, sortKind ASC, itemId DESC`).
class TimelineCursor {
  final DateTime createdAt;
  final int sortKind;
  final String itemId;

  const TimelineCursor({
    required this.createdAt,
    required this.sortKind,
    required this.itemId,
  });
}

/// Paginated unified timeline result containing both [EntryTimelineItem] and [ReplyTimelineItem].
class PagedTimelineFeed {
  final List<ReadingTimelineFeedItem> items;
  final int totalCount;
  final bool hasMore;
  final TimelineCursor? nextCursor;

  const PagedTimelineFeed({
    required this.items,
    required this.totalCount,
    required this.hasMore,
    this.nextCursor,
  });
}

/// Ancestor chain from root reply to [targetReply] under [entryId], reserved for R2 thread navigation.
class ReplyThreadPath {
  final String entryId;
  final ReadingEntry? entry;
  final List<ReadingReply> ancestorChain;
  final ReadingReply targetReply;

  const ReplyThreadPath({
    required this.entryId,
    required this.entry,
    required this.ancestorChain,
    required this.targetReply,
  });
}

/// Paginated query result for Reading Timeline entries.
class PagedReadingEntries {
  final List<ReadingEntry> items;
  final int totalCount;
  final bool hasMore;

  const PagedReadingEntries({
    required this.items,
    required this.totalCount,
    required this.hasMore,
  });
}

/// Unified comic-level entry count and rating summary aggregated across all
/// existing records for a `(sourceKey, comicId)` pair regardless of `recordType`.
class ComicTimelineSummary {
  final String sourceKey;
  final String comicId;
  final int totalEntryCount;
  final int ratedCount;
  final double? averageRating;

  const ComicTimelineSummary({
    required this.sourceKey,
    required this.comicId,
    required this.totalEntryCount,
    required this.ratedCount,
    required this.averageRating,
  });

  static ComicTimelineSummary empty(String sourceKey, String comicId) =>
      ComicTimelineSummary(
        sourceKey: sourceKey,
        comicId: comicId,
        totalEntryCount: 0,
        ratedCount: 0,
        averageRating: null,
      );
}

/// Validated staged image awaiting transactional commit into an entry.
class StagedAttachmentDraft {
  final String sessionId;
  final String attachmentId;
  final String stagedRelativePath;
  final String extension;
  final String mimeType;
  final int fileSize;
  final int width;
  final int height;
  final AttachmentSourceType sourceType;
  final int? sourcePage;
  final AttachmentSide? sourceSide;
  final DateTime createdAt;

  const StagedAttachmentDraft({
    required this.sessionId,
    required this.attachmentId,
    required this.stagedRelativePath,
    required this.extension,
    required this.mimeType,
    required this.fileSize,
    required this.width,
    required this.height,
    required this.sourceType,
    this.sourcePage,
    this.sourceSide,
    required this.createdAt,
  });
}

/// Ordered attachment directive for updating an existing [ReadingEntry].
sealed class AttachmentEditItem {
  const AttachmentEditItem();
}

/// Retains an existing attachment on the entry (preserving ID, path, and `createdAt`).
final class KeepExistingAttachment extends AttachmentEditItem {
  final String attachmentId;

  const KeepExistingAttachment(this.attachmentId);
}

/// Promotes and attaches a newly staged image in this editing session.
final class AddStagedAttachment extends AttachmentEditItem {
  final StagedAttachmentDraft draft;

  const AddStagedAttachment(this.draft);
}

/// Input payload for creating a new [ReadingEntry].
class CreateReadingEntryInput {
  final ReadingRecordType recordType;
  final String content;
  final int? rating;
  final ComicChapterContext comicContext;
  final List<StagedAttachmentDraft> attachments;
  final List<TagDraftItem> tagDrafts;

  const CreateReadingEntryInput({
    required this.recordType,
    this.content = '',
    this.rating,
    this.comicContext = ComicChapterContext.empty,
    this.attachments = const [],
    this.tagDrafts = const [],
  });
}

/// Explicit tri-state directive describing how reading progress should change on edit.
sealed class ReadingProgressUpdate {
  const ReadingProgressUpdate();
}

/// Keeps the entry's persisted chapter/page fields unchanged.
final class KeepReadingProgress extends ReadingProgressUpdate {
  const KeepReadingProgress();
}

/// Explicitly clears entry-level chapter and page fields to SQL `NULL`
/// without altering any attachment's `sourcePage` / `sourceSide`.
final class ClearReadingProgress extends ReadingProgressUpdate {
  const ClearReadingProgress();
}

/// Replaces entry-level chapter and page fields for a comic-bound entry.
final class ReplaceReadingProgress extends ReadingProgressUpdate {
  final String? chapterId;
  final int? chapterIndex;
  final int? chapterGroup;
  final String? chapterTitleSnapshot;
  final int? page;

  const ReplaceReadingProgress({
    this.chapterId,
    this.chapterIndex,
    this.chapterGroup,
    this.chapterTitleSnapshot,
    this.page,
  });
}

/// Input payload for updating an existing [ReadingEntry].
class UpdateReadingEntryInput {
  final String entryId;
  final ReadingRecordType? expectedRecordType;
  final String content;
  final int? rating;
  final List<AttachmentEditItem> attachments;
  final ReadingProgressUpdate progressUpdate;
  final List<TagDraftItem>? tagDrafts;

  const UpdateReadingEntryInput({
    required this.entryId,
    this.expectedRecordType,
    this.content = '',
    this.rating,
    this.attachments = const [],
    this.progressUpdate = const KeepReadingProgress(),
    this.tagDrafts,
  });

  /// Resolves the normalized updated [ComicChapterContext] while keeping
  /// comic identity (`sourceKey`, `comicId`) and comic snapshots immutable.
  ComicChapterContext resolveUpdatedContext(ComicChapterContext existing) {
    final normBase = ReadingEntryValidator.normalizeContext(existing);
    switch (progressUpdate) {
      case KeepReadingProgress():
        return normBase;
      case ClearReadingProgress():
        return ComicChapterContext(
          sourceKey: normBase.sourceKey,
          comicId: normBase.comicId,
          comicTitleSnapshot: normBase.comicTitleSnapshot,
          comicCoverSnapshot: normBase.comicCoverSnapshot,
        );
      case ReplaceReadingProgress(
        :final chapterId,
        :final chapterIndex,
        :final chapterGroup,
        :final chapterTitleSnapshot,
        :final page,
      ):
        if (!normBase.hasPairedComicReference) {
          throw const ReadingTimelineException(
            ReadingTimelineErrorCode.missingComicReference,
            'Replacing reading progress requires a paired (sourceKey, comicId)',
          );
        }
        return ReadingEntryValidator.normalizeContext(
          ComicChapterContext(
            sourceKey: normBase.sourceKey,
            comicId: normBase.comicId,
            comicTitleSnapshot: normBase.comicTitleSnapshot,
            comicCoverSnapshot: normBase.comicCoverSnapshot,
            chapterId: chapterId,
            chapterIndex: chapterIndex,
            chapterGroup: chapterGroup,
            chapterTitleSnapshot: chapterTitleSnapshot,
            page: page,
          ),
        );
    }
  }
}

/// Result of retrying pending/failed attachment physical deletion tasks.
class CleanupRetryReport {
  final int processed;
  final int succeeded;
  final int failed;

  const CleanupRetryReport({
    required this.processed,
    required this.succeeded,
    required this.failed,
  });
}

/// Structured result returned by startup recovery and orphan maintenance.
class StartupMaintenanceReport {
  final CleanupRetryReport cleanupRetry;
  final int prunedStagingSessions;
  final int deletedOrphans;
  final int skippedOrphans;
  final int failedOrphans;
  final List<String> warnings;

  const StartupMaintenanceReport({
    required this.cleanupRetry,
    required this.prunedStagingSessions,
    required this.deletedOrphans,
    required this.skippedOrphans,
    required this.failedOrphans,
    this.warnings = const [],
  });
}

/// Shared domain validator for both creation and editing of Reading Timeline entries.
class ReadingEntryValidator {
  const ReadingEntryValidator._();

  static String normalizeTagDisplayName(String raw) => raw.trim();

  static String normalizeTagKey(String raw) => raw.trim().toLowerCase();

  static String validateTagDisplayName(String raw) {
    final displayName = normalizeTagDisplayName(raw);
    if (displayName.isEmpty) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.emptyTagName,
        'Tag name cannot be empty',
      );
    }
    if (displayName.runes.length > kReadingTimelineMaxTagNameLength) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.tagNameTooLong,
        'Tag name cannot exceed $kReadingTimelineMaxTagNameLength characters',
      );
    }
    return displayName;
  }

  static void validateTagDrafts(List<TagDraftItem> drafts) {
    if (drafts.length > kReadingTimelineMaxTagsPerEntry) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.tooManyTags,
        'Maximum $kReadingTimelineMaxTagsPerEntry tags allowed per entry',
      );
    }
    for (final draft in drafts) {
      if (draft is NewTagDraft) {
        validateTagDisplayName(draft.displayName);
      } else if (draft is ExistingTagDraft && draft.tagId.trim().isEmpty) {
        throw const ReadingTimelineException(
          ReadingTimelineErrorCode.tagNotFound,
          'ExistingTagDraft tagId cannot be empty',
        );
      }
    }
  }

  static void validateAttachmentSourceMetadata({
    required AttachmentSourceType sourceType,
    int? sourcePage,
    AttachmentSide? sourceSide,
  }) {
    if (sourceType == AttachmentSourceType.localPick) {
      if (sourcePage != null || sourceSide != null) {
        throw const ReadingTimelineException(
          ReadingTimelineErrorCode.invalidAttachmentSourceMetadata,
          'localPick attachments must not carry sourcePage or sourceSide',
        );
      }
      return;
    }
    if (sourcePage != null && sourcePage < 1) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidPageNumber,
        'sourcePage must be 1-based (>= 1)',
      );
    }
  }

  /// Normalizes empty strings to null while preserving explicit non-empty values.
  static ComicChapterContext normalizeContext(ComicChapterContext context) {
    String? norm(String? v) {
      if (v == null) return null;
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    return ComicChapterContext(
      sourceKey: norm(context.sourceKey),
      comicId: norm(context.comicId),
      comicTitleSnapshot: norm(context.comicTitleSnapshot),
      comicCoverSnapshot: norm(context.comicCoverSnapshot),
      chapterId: norm(context.chapterId),
      chapterIndex: context.chapterIndex,
      chapterGroup: context.chapterGroup,
      chapterTitleSnapshot: norm(context.chapterTitleSnapshot),
      page: context.page,
    );
  }

  /// Validates the final normalized entry payload before persistence.
  static void validateFinalEntryState({
    required ReadingRecordType recordType,
    required String content,
    required int? rating,
    required ComicChapterContext comicContext,
    required int attachmentCount,
    List<({AttachmentSourceType sourceType, int? sourcePage, AttachmentSide? sourceSide})>
        attachmentMetas =
        const [],
  }) {
    if (attachmentCount < 0 || attachmentCount > kReadingTimelineMaxAttachments) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.tooManyAttachments,
        'Attachment count $attachmentCount exceeds limit $kReadingTimelineMaxAttachments',
      );
    }

    for (final meta in attachmentMetas) {
      validateAttachmentSourceMetadata(
        sourceType: meta.sourceType,
        sourcePage: meta.sourcePage,
        sourceSide: meta.sourceSide,
      );
    }

    // Paired comic reference check
    final hasSource = comicContext.sourceKey?.trim().isNotEmpty ?? false;
    final hasComicId = comicContext.comicId?.trim().isNotEmpty ?? false;
    if (hasSource != hasComicId) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.incompleteComicReference,
        'sourceKey and comicId must both be provided or both omitted',
      );
    }
    final hasPairedComic = hasSource && hasComicId;

    // Comic association rules
    if ((recordType == ReadingRecordType.pageNote ||
            recordType == ReadingRecordType.review) &&
        !hasPairedComic) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.missingComicReference,
        '${recordType.wireName} requires a non-empty (sourceKey, comicId) pair',
      );
    }

    if ((comicContext.hasAnyComicReferenceField ||
            comicContext.hasAnyLocationField) &&
        !hasPairedComic) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.missingComicReference,
        'Snapshots, chapter, or page fields require a paired (sourceKey, comicId)',
      );
    }

    // Chapter & page rules
    if (comicContext.page != null && comicContext.page! < 1) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidPageNumber,
        'page must be 1-based raw image page (>= 1)',
      );
    }
    if (comicContext.chapterIndex != null && comicContext.chapterIndex! < 1) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidChapterContext,
        'chapterIndex must be 1-based (>= 1)',
      );
    }
    if (comicContext.chapterGroup != null) {
      if (comicContext.chapterGroup! < 1) {
        throw const ReadingTimelineException(
          ReadingTimelineErrorCode.invalidChapterContext,
          'chapterGroup must be 1-based (>= 1)',
        );
      }
      if (comicContext.chapterIndex == null) {
        throw const ReadingTimelineException(
          ReadingTimelineErrorCode.invalidChapterContext,
          'chapterGroup requires a valid 1-based chapterIndex within that group',
        );
      }
    }

    // Rating rules (v2: bound to paired comic association, independent of legacy recordType)
    if (rating != null) {
      if (!hasPairedComic) {
        throw const ReadingTimelineException(
          ReadingTimelineErrorCode.ratingNotAllowedForType,
          'Unlinked global record cannot carry a rating',
        );
      }
      if (rating < 1 || rating > 5) {
        throw ReadingTimelineException(
          ReadingTimelineErrorCode.invalidRatingValue,
          'Rating must be null or integer 1..5 (got $rating)',
        );
      }
    }

    // Content / attachment / rating completeness
    final hasText = content.trim().isNotEmpty;
    final hasAttachments = attachmentCount > 0;
    final hasValidRating = rating != null;

    if (hasPairedComic) {
      if (!hasText && !hasAttachments && !hasValidRating) {
        throw ReadingTimelineException(
          recordType == ReadingRecordType.review
              ? ReadingTimelineErrorCode.emptyReviewPayload
              : ReadingTimelineErrorCode.emptyContentAndAttachments,
          'Comic record requires at least one of: non-empty content, attachment, or 1..5 rating',
        );
      }
    } else if (!hasText && !hasAttachments) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.emptyContentAndAttachments,
        'Global record requires non-empty content or at least 1 attachment',
      );
    }
  }

  static void validateQuery(ReadingEntryQuery query) {
    final hasSource = query.sourceKey?.trim().isNotEmpty ?? false;
    final hasComicId = query.comicId?.trim().isNotEmpty ?? false;
    if (hasSource != hasComicId) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidQuery,
        'Query sourceKey and comicId must both be provided or both omitted',
      );
    }
    if (query.limit < 1 || query.limit > 200) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidQuery,
        'Query limit must be within 1..200',
      );
    }
    if (query.offset < 0) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidQuery,
        'Query offset must be >= 0',
      );
    }
    if ((query.beforeCreatedAt == null) != (query.beforeEntryId == null)) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.invalidQuery,
        'Keyset cursor requires both beforeCreatedAt and beforeEntryId',
      );
    }
  }
}
