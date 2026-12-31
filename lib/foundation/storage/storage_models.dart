library;

import '../../utils/translations.dart';

/// Storage Manager core data models.
///
/// Strictly immutable data models representing storage scan snapshots,
/// physical item records, SQLite database groups, and unclassified files.

enum StorageScanStatus { scanning, complete, partial }

/// Represents a validated file system scan root.
class ScanRoot {
  final String path;
  final String description;
  final bool isPrimary;

  const ScanRoot({
    required this.path,
    required this.description,
    this.isPrimary = false,
  });

  @override
  String toString() => 'ScanRoot($path, $description, primary: $isPrimary)';
}

/// Represents a sub-directory or root-level loose files inside a categorized media directory.
class SubDirectoryDetail {
  final String name;
  final String fullPath;
  final int bytes;
  final int fileCount;
  final String? title;
  final bool isOrphanOrUnindexed;
  final bool isRootLooseFiles;

  const SubDirectoryDetail({
    required this.name,
    required this.fullPath,
    required this.bytes,
    required this.fileCount,
    this.title,
    this.isOrphanOrUnindexed = false,
    this.isRootLooseFiles = false,
  });
}

/// Represents an exact SQLite database physical file group (main db + exact companions).
class SQLiteDatabaseGroup {
  final String name;
  final String mainDbPath;
  final bool mainDbExists;
  final int mainDbBytes;
  final Map<String, int> companionFiles; // suffix ("-wal", "-shm", "-journal") -> bytes
  final int totalBytes;
  final int fileCount;
  final bool isAnomalous; // e.g. main db file missing while companion exists
  final Map<String, int?> tableRowCounts; // table -> count (null if unavailable)
  final String? rowCountUnavailableReason;

  const SQLiteDatabaseGroup({
    required this.name,
    required this.mainDbPath,
    required this.mainDbExists,
    required this.mainDbBytes,
    required this.companionFiles,
    required this.totalBytes,
    required this.fileCount,
    this.isAnomalous = false,
    this.tableRowCounts = const {},
    this.rowCountUnavailableReason,
  });

  SQLiteDatabaseGroup copyWith({
    String? name,
    String? mainDbPath,
    bool? mainDbExists,
    int? mainDbBytes,
    Map<String, int>? companionFiles,
    int? totalBytes,
    int? fileCount,
    bool? isAnomalous,
    Map<String, int?>? tableRowCounts,
    String? rowCountUnavailableReason,
  }) {
    return SQLiteDatabaseGroup(
      name: name ?? this.name,
      mainDbPath: mainDbPath ?? this.mainDbPath,
      mainDbExists: mainDbExists ?? this.mainDbExists,
      mainDbBytes: mainDbBytes ?? this.mainDbBytes,
      companionFiles: companionFiles ?? this.companionFiles,
      totalBytes: totalBytes ?? this.totalBytes,
      fileCount: fileCount ?? this.fileCount,
      isAnomalous: isAnomalous ?? this.isAnomalous,
      tableRowCounts: tableRowCounts ?? this.tableRowCounts,
      rowCountUnavailableReason:
          rowCountUnavailableReason ?? this.rowCountUnavailableReason,
    );
  }
}

/// Represents a derived summary metric for a top-level storage container directory.
class TopLevelDirectoryMetric {
  final String key;
  final String displayName;
  final String path;
  final int bytes;
  final int fileCount;
  final bool isExternal;

  const TopLevelDirectoryMetric({
    required this.key,
    required this.displayName,
    required this.path,
    required this.bytes,
    required this.fileCount,
    this.isExternal = false,
  });
}

/// Represents an identified physical storage item in the ledger.
class PhysicalItemRecord {
  final String id;
  final String displayName;
  final String group; // "A", "B", "C", "independent", "ios_container"
  final int totalBytes;
  final int fileCount;
  final List<String> matchedRootPaths;
  final List<SubDirectoryDetail> subDetails;
  final List<UnclassifiedDirectoryRollup> directoryRollups;
  final SQLiteDatabaseGroup? dbGroup;
  final int? dbRecordCount;
  final String? dbRecordCountUnavailableReason;
  final String? note;

  const PhysicalItemRecord({
    required this.id,
    required this.displayName,
    required this.group,
    required this.totalBytes,
    required this.fileCount,
    required this.matchedRootPaths,
    this.subDetails = const [],
    this.directoryRollups = const [],
    this.dbGroup,
    this.dbRecordCount,
    this.dbRecordCountUnavailableReason,
    this.note,
  });

  PhysicalItemRecord copyWith({
    String? id,
    String? displayName,
    String? group,
    int? totalBytes,
    int? fileCount,
    List<String>? matchedRootPaths,
    List<SubDirectoryDetail>? subDetails,
    List<UnclassifiedDirectoryRollup>? directoryRollups,
    SQLiteDatabaseGroup? dbGroup,
    int? dbRecordCount,
    String? dbRecordCountUnavailableReason,
    String? note,
  }) {
    return PhysicalItemRecord(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      group: group ?? this.group,
      totalBytes: totalBytes ?? this.totalBytes,
      fileCount: fileCount ?? this.fileCount,
      matchedRootPaths: matchedRootPaths ?? this.matchedRootPaths,
      subDetails: subDetails ?? this.subDetails,
      directoryRollups: directoryRollups ?? this.directoryRollups,
      dbGroup: dbGroup ?? this.dbGroup,
      dbRecordCount: dbRecordCount ?? this.dbRecordCount,
      dbRecordCountUnavailableReason:
          dbRecordCountUnavailableReason ?? this.dbRecordCountUnavailableReason,
      note: note ?? this.note,
    );
  }
}

/// Represents an individual physical file that did not match any known business rule.
class UnclassifiedFileRecord {
  final String relativePath;
  final String fullPath;
  final int bytes;

  const UnclassifiedFileRecord({
    required this.relativePath,
    required this.fullPath,
    required this.bytes,
  });
}

/// Ownership dimension: strictly distinguishes exclusive, shared, global, and pending.
enum StorageItemOwnership {
  singleComicExclusive, // Exclusively owned by a single comic
  multiComicShared,     // Shared across multiple comics / entities
  globalResource,       // App-level global asset (DBs, config, app.log)
  pendingAttribution,   // Cannot be definitively attributed yet; never merge into global
}

/// Origin dimension: tracks how the asset was originally created/acquired.
enum StorageItemOrigin {
  download,    // Offline download
  capture,     // User active capture / favorite slice
  generated,   // System automated generation (e.g. default cover background)
  cache,       // Transient network cache
  userImport,  // User imported from external files
}

/// Lifecycle dimension: decoupled from whether asset was auto-generated.
enum StorageItemLifecycle {
  standard,          // Standard business entity
  renewableCache,    // Renewable cache (can be re-fetched/re-generated)
  userFlaggedCache,  // User-flagged/pinned cache (explicitly retained by user)
  protectedAsset,    // Protected system asset (active task, SQLite DB)
}

/// Recoverability dimension: reserved for future recovery without breaking existing keys.
enum StorageItemRecoverability {
  recoverable,              // Reliable re-fetch / re-generate path exists
  conditionallyRecoverable, // Depends on network, comic source availability, etc.
  nonRecoverable,           // No reliable re-fetch path (e.g. user screenshot)
  unknown,                  // Currently cannot be verified
}

/// Represents an identified individual physical file in the unified browser system.
class StorageFileItem {
  final String path;
  final String name;
  final int bytes;
  final String extension;
  final String directoryPath;
  final String categoryId;
  final String? objectTitle;
  final String? purposeDescription;
  final String recognitionStatus; // "identified" | "pending_confirmation"
  final DateTime? modifiedTime;
  final bool isDirectory;
  final int? childFileCount;

  // Multi-dimensional asset classification
  final StorageItemOwnership ownership;
  final StorageItemOrigin origin;
  final StorageItemLifecycle lifecycle;
  final StorageItemRecoverability recoverability;
  final String? comicId;
  final String? sourceKey;
  final String? chapterId;

  const StorageFileItem({
    required this.path,
    required this.name,
    required this.bytes,
    required this.extension,
    required this.directoryPath,
    required this.categoryId,
    this.objectTitle,
    this.purposeDescription,
    this.recognitionStatus = 'identified',
    this.modifiedTime,
    this.isDirectory = false,
    this.childFileCount,
    this.ownership = StorageItemOwnership.pendingAttribution,
    this.origin = StorageItemOrigin.userImport,
    this.lifecycle = StorageItemLifecycle.standard,
    this.recoverability = StorageItemRecoverability.unknown,
    this.comicId,
    this.sourceKey,
    this.chapterId,
  });

  bool get isImage {
    final ext = extension.toLowerCase();
    return ext == '.jpg' ||
        ext == '.jpeg' ||
        ext == '.png' ||
        ext == '.webp' ||
        ext == '.gif' ||
        ext == '.bmp';
  }

  bool get isDatabase {
    final ext = extension.toLowerCase();
    return ext == '.db' ||
        ext == '.db-wal' ||
        ext == '.db-shm' ||
        ext == '.db-journal' ||
        ext == '.sqlite';
  }

  bool get isText {
    final ext = extension.toLowerCase();
    return ext == '.txt' ||
        ext == '.json' ||
        ext == '.log' ||
        ext == '.plist' ||
        ext == '.xml' ||
        ext == '.yaml' ||
        ext == '.yml' ||
        ext == '.js' ||
        ext == '.md';
  }
}

/// Represents a high-level content object taking up significant storage on the device.
/// Directly powers the homepage Top 3~5 content ranking (comic, image cache, db, etc.).
class TopSpaceConsumerItem {
  final String id;
  final String title;
  final String categoryId;
  final String categoryDisplayName;
  final int totalBytes;
  final int fileCount;
  final String? coverPath;
  final String? targetPath;
  final String? subTitle;

  const TopSpaceConsumerItem({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.categoryDisplayName,
    required this.totalBytes,
    required this.fileCount,
    this.coverPath,
    this.targetPath,
    this.subTitle,
  });
}

/// Display-level rollup of unclassified files grouped by directory.
/// Directory sizes are pure derived views and NEVER added to the physical ledger.
class UnclassifiedDirectoryRollup {
  final String directoryPath;
  final int derivedTotalBytes;
  final int fileCount;
  final List<UnclassifiedFileRecord> files;

  const UnclassifiedDirectoryRollup({
    required this.directoryPath,
    required this.derivedTotalBytes,
    required this.fileCount,
    required this.files,
  });
}

/// Point-in-time immutable snapshot of all storage metrics.
class StorageScanSnapshot {
  final StorageScanStatus status;
  final DateTime timestamp;
  final int durationMs;
  final List<ScanRoot> scanRoots;
  final Map<String, PhysicalItemRecord> classifiedItems;
  final List<UnclassifiedFileRecord> unclassifiedFiles;
  final List<UnclassifiedDirectoryRollup> unclassifiedRollup;
  final int totalSuccessfulBytes; // strictly classified bytes + unclassified bytes
  final int totalSuccessfulFiles;
  final int errorCount;
  final List<String> scanErrors;
  final int containerTotalBytes;
  final int externalTotalBytes;
  final List<TopLevelDirectoryMetric> topLevelMetrics;
  final List<TopSpaceConsumerItem> topConsumers;

  const StorageScanSnapshot({
    required this.status,
    required this.timestamp,
    required this.durationMs,
    required this.scanRoots,
    required this.classifiedItems,
    required this.unclassifiedFiles,
    required this.unclassifiedRollup,
    required this.totalSuccessfulBytes,
    required this.totalSuccessfulFiles,
    required this.errorCount,
    required this.scanErrors,
    this.containerTotalBytes = 0,
    this.externalTotalBytes = 0,
    this.topLevelMetrics = const [],
    this.topConsumers = const [],
  });

  StorageScanSnapshot copyWith({
    StorageScanStatus? status,
    DateTime? timestamp,
    int? durationMs,
    List<ScanRoot>? scanRoots,
    Map<String, PhysicalItemRecord>? classifiedItems,
    List<UnclassifiedFileRecord>? unclassifiedFiles,
    List<UnclassifiedDirectoryRollup>? unclassifiedRollup,
    int? totalSuccessfulBytes,
    int? totalSuccessfulFiles,
    int? errorCount,
    List<String>? scanErrors,
    int? containerTotalBytes,
    int? externalTotalBytes,
    List<TopLevelDirectoryMetric>? topLevelMetrics,
    List<TopSpaceConsumerItem>? topConsumers,
  }) {
    return StorageScanSnapshot(
      status: status ?? this.status,
      timestamp: timestamp ?? this.timestamp,
      durationMs: durationMs ?? this.durationMs,
      scanRoots: scanRoots ?? this.scanRoots,
      classifiedItems: classifiedItems ?? this.classifiedItems,
      unclassifiedFiles: unclassifiedFiles ?? this.unclassifiedFiles,
      unclassifiedRollup: unclassifiedRollup ?? this.unclassifiedRollup,
      totalSuccessfulBytes: totalSuccessfulBytes ?? this.totalSuccessfulBytes,
      totalSuccessfulFiles: totalSuccessfulFiles ?? this.totalSuccessfulFiles,
      errorCount: errorCount ?? this.errorCount,
      scanErrors: scanErrors ?? this.scanErrors,
      containerTotalBytes: containerTotalBytes ?? this.containerTotalBytes,
      externalTotalBytes: externalTotalBytes ?? this.externalTotalBytes,
      topLevelMetrics: topLevelMetrics ?? this.topLevelMetrics,
      topConsumers: topConsumers ?? this.topConsumers,
    );
  }

  /// Invariant assertion: sum of all categorized files + unclassified files
  /// must exactly equal totalSuccessfulBytes.
  bool get isPhysicallyConserved {
    final classifiedSum = classifiedItems.values.fold<int>(
      0,
      (sum, item) => sum + item.totalBytes,
    );
    final unclassifiedSum = unclassifiedFiles.fold<int>(
      0,
      (sum, file) => sum + file.bytes,
    );
    return totalSuccessfulBytes == (classifiedSum + unclassifiedSum);
  }
}

/// Represents the result of a batch cleaning operation.
class StorageCleanResult {
  final String categoryId;
  final String displayName;
  final int expectedBytes;
  final int freedBytes;
  final int freedFiles;
  final bool success;
  final String? errorMessage;

  const StorageCleanResult({
    required this.categoryId,
    required this.displayName,
    required this.expectedBytes,
    required this.freedBytes,
    required this.freedFiles,
    required this.success,
    this.errorMessage,
  });
}

/// Tracks in-progress background and foreground data transfer tasks
/// (CBZ import/export, comics export, data backup/transfer, storage export)
/// to strictly protect active in-flight assets from cleanup.
class ActiveTaskTracker {
  static int _activeCbzImports = 0;
  static int _activeCbzExports = 0;
  static int _activeComicsExports = 0;
  static int _activeAppDataTransfers = 0;
  static int _activeStorageExports = 0;

  static final Map<String, int> _activeReadingComicCounts = <String, int>{};
  static final Set<String> _activeStorageDeletingTasks = <String>{};

  /// Optional runtime checker injected by UI layer (e.g. TabletDualPaneController).
  static bool Function(String sourceKey, String comicId)? activeReadingChecker;

  static bool get isCbzImporting => _activeCbzImports > 0;
  static bool get isCbzExporting => _activeCbzExports > 0;
  static bool get isComicsExporting => _activeComicsExports > 0;
  static bool get isAppDataTransferring => _activeAppDataTransfers > 0;
  static bool get isStorageExporting => _activeStorageExports > 0;
  static bool get isStorageDeleting => _activeStorageDeletingTasks.isNotEmpty;

  static bool isComicReading(String sourceKey, String comicId) {
    if ((_activeReadingComicCounts['$sourceKey:$comicId'] ?? 0) > 0) return true;
    if (activeReadingChecker != null && activeReadingChecker!(sourceKey, comicId)) {
      return true;
    }
    return false;
  }

  static void registerReadingComic(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return;
    final key = '$sourceKey:$comicId';
    _activeReadingComicCounts[key] = (_activeReadingComicCounts[key] ?? 0) + 1;
  }

  static void unregisterReadingComic(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return;
    final key = '$sourceKey:$comicId';
    final count = _activeReadingComicCounts[key] ?? 0;
    if (count <= 1) {
      _activeReadingComicCounts.remove(key);
    } else {
      _activeReadingComicCounts[key] = count - 1;
    }
  }

  static void startStorageDeleting(String taskId) => _activeStorageDeletingTasks.add(taskId);
  static void endStorageDeleting(String taskId) => _activeStorageDeletingTasks.remove(taskId);

  static bool get hasActiveTransferTasks =>
      isCbzImporting ||
      isCbzExporting ||
      isComicsExporting ||
      isAppDataTransferring ||
      isStorageExporting ||
      isStorageDeleting ||
      StorageResourceLeaseManager.hasActiveConversionLeases;

  static void startCbzImport() => _activeCbzImports++;
  static void endCbzImport() {
    if (_activeCbzImports > 0) _activeCbzImports--;
  }

  static void startCbzExport() => _activeCbzExports++;
  static void endCbzExport() {
    if (_activeCbzExports > 0) _activeCbzExports--;
  }

  static void startComicsExport() => _activeComicsExports++;
  static void endComicsExport() {
    if (_activeComicsExports > 0) _activeComicsExports--;
  }

  static void startAppDataTransfer() => _activeAppDataTransfers++;
  static void endAppDataTransfer() {
    if (_activeAppDataTransfers > 0) _activeAppDataTransfers--;
  }

  static void startStorageExport() => _activeStorageExports++;
  static void endStorageExport() {
    if (_activeStorageExports > 0) _activeStorageExports--;
  }

  static void resetAll() {
    _activeCbzImports = 0;
    _activeCbzExports = 0;
    _activeComicsExports = 0;
    _activeAppDataTransfers = 0;
    _activeStorageExports = 0;
    _activeReadingComicCounts.clear();
    _activeStorageDeletingTasks.clear();
    StorageResourceLeaseManager.resetAll();
  }
}

/// Synchronous, atomic resource lease manager providing symmetric 3-way mutual exclusion:
/// - Conversion Lease: per comic ('$sourceKey:$comicId')
/// - Comic Delete Lease: per comic ('$sourceKey:$comicId')
/// - Global Cache Wipe Lease: singleton across all comics
///
/// All acquire/release operations are completely synchronous (zero `await` interleaving),
/// guaranteeing true race-free mutual exclusion in Dart's event loop.
class StorageResourceLeaseManager {
  static final Set<String> _activeConversionLeases = <String>{};
  static final Set<String> _activeComicDeleteLeases = <String>{};
  static bool _isGlobalWipeLeaseHeld = false;

  /// Whether any conversion lease is currently held.
  static bool get hasActiveConversionLeases => _activeConversionLeases.isNotEmpty;

  /// Whether a conversion lease is held for this specific comic.
  static bool isConversionLeaseHeld(String sourceKey, String comicId) =>
      _activeConversionLeases.contains('$sourceKey:$comicId');

  /// Whether a delete lease is held for this specific comic.
  static bool isComicDeleteLeaseHeld(String sourceKey, String comicId) =>
      _activeComicDeleteLeases.contains('$sourceKey:$comicId');

  /// Whether the global wipe lease is currently held.
  static bool get isGlobalWipeLeaseHeld => _isGlobalWipeLeaseHeld;

  /// Synchronously try to acquire a conversion lease for [sourceKey, comicId].
  /// Fails if:
  /// - Global cache wipe lease is held;
  /// - A delete lease is already held for this comic;
  /// - A conversion lease is already held for this comic.
  static bool tryAcquireConversionLease(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return false;
    if (_isGlobalWipeLeaseHeld) return false;
    final key = '$sourceKey:$comicId';
    if (_activeComicDeleteLeases.contains(key)) return false;
    if (_activeConversionLeases.contains(key)) return false;
    _activeConversionLeases.add(key);
    return true;
  }

  /// Release conversion lease for [sourceKey, comicId].
  static void releaseConversionLease(String sourceKey, String comicId) {
    _activeConversionLeases.remove('$sourceKey:$comicId');
  }

  /// Synchronously try to acquire a comic delete lease for [sourceKey, comicId].
  /// Fails if:
  /// - Global cache wipe lease is held;
  /// - A conversion lease is already held for this comic;
  /// - A delete lease is already held for this comic.
  static bool tryAcquireComicDeleteLease(String sourceKey, String comicId) {
    if (sourceKey.isEmpty || comicId.isEmpty) return false;
    if (_isGlobalWipeLeaseHeld) return false;
    final key = '$sourceKey:$comicId';
    if (_activeConversionLeases.contains(key)) return false;
    if (_activeComicDeleteLeases.contains(key)) return false;
    _activeComicDeleteLeases.add(key);
    return true;
  }

  /// Release comic delete lease for [sourceKey, comicId].
  static void releaseComicDeleteLease(String sourceKey, String comicId) {
    _activeComicDeleteLeases.remove('$sourceKey:$comicId');
  }

  /// Synchronously try to acquire multiple comic delete leases at once.
  /// If ANY comic fails to acquire, all successfully acquired in this call
  /// are immediately released (all-or-nothing rollback).
  static bool tryAcquireAllComicDeleteLeases(Iterable<(String, String)> comics) {
    if (_isGlobalWipeLeaseHeld) return false;
    final acquired = <String>[];
    for (final (sourceKey, comicId) in comics) {
      if (sourceKey.isEmpty || comicId.isEmpty) {
        for (final k in acquired) {
          _activeComicDeleteLeases.remove(k);
        }
        return false;
      }
      final key = '$sourceKey:$comicId';
      if (_activeConversionLeases.contains(key) || _activeComicDeleteLeases.contains(key)) {
        for (final k in acquired) {
          _activeComicDeleteLeases.remove(k);
        }
        return false;
      }
      _activeComicDeleteLeases.add(key);
      acquired.add(key);
    }
    return true;
  }

  /// Release multiple comic delete leases.
  static void releaseAllComicDeleteLeases(Iterable<(String, String)> comics) {
    for (final (sourceKey, comicId) in comics) {
      _activeComicDeleteLeases.remove('$sourceKey:$comicId');
    }
  }

  /// Synchronously try to acquire the singleton global cache wipe lease.
  /// Fails if:
  /// - Any conversion lease is currently held;
  /// - Any comic delete lease is currently held;
  /// - Global wipe lease is already held.
  static bool tryAcquireGlobalWipeLease() {
    if (_isGlobalWipeLeaseHeld) return false;
    if (_activeConversionLeases.isNotEmpty) return false;
    if (_activeComicDeleteLeases.isNotEmpty) return false;
    _isGlobalWipeLeaseHeld = true;
    return true;
  }

  /// Release the global cache wipe lease.
  static void releaseGlobalWipeLease() {
    _isGlobalWipeLeaseHeld = false;
  }

  /// Reset all leases (for testing).
  static void resetAll() {
    _activeConversionLeases.clear();
    _activeComicDeleteLeases.clear();
    _isGlobalWipeLeaseHeld = false;
  }
}

/// Represents an individual item deletion failure with path, reason, and category.
class StorageDeletionFailure {
  final String path;
  final String reason;
  final String? categoryId;

  const StorageDeletionFailure({
    required this.path,
    required this.reason,
    this.categoryId,
  });

  Map<String, dynamic> toJson() => {
    'path': path,
    'reason': reason,
    if (categoryId != null) 'categoryId': categoryId,
  };

  @override
  String toString() => 'StorageDeletionFailure(path: $path, reason: $reason)';
}

/// Detailed results of a storage deletion operation with true physical reclamation metrics.
class StorageDeletionResult {
  final int requestedFiles;
  final int requestedBytes;
  final int deletedFiles;
  final int deletedBytes;
  final List<StorageDeletionFailure> failures;
  final int pendingQuarantineTasks;
  final bool success;
  final String? message;

  const StorageDeletionResult({
    required this.requestedFiles,
    required this.requestedBytes,
    required this.deletedFiles,
    required this.deletedBytes,
    required this.failures,
    this.pendingQuarantineTasks = 0,
    required this.success,
    this.message,
  });

  Map<String, dynamic> toJson() => {
    'requestedFiles': requestedFiles,
    'requestedBytes': requestedBytes,
    'deletedFiles': deletedFiles,
    'deletedBytes': deletedBytes,
    'failureCount': failures.length,
    'failures': failures.map((f) => f.toJson()).toList(),
    'pendingQuarantineTasks': pendingQuarantineTasks,
    'success': success,
    if (message != null) 'message': message,
  };

  @override
  String toString() =>
      'StorageDeletionResult(deleted: $deletedFiles/$requestedFiles files, '
      'bytes: $deletedBytes/$requestedBytes, failures: ${failures.length}, success: $success)';
}

/// Lightweight summary for a single chapter inside a local comic.
class ComicChapterStorageSummary {
  final String chapterId;
  final String chapterTitle;
  final String fullPath;
  final int pageCount;
  final int totalBytes;

  const ComicChapterStorageSummary({
    required this.chapterId,
    required this.chapterTitle,
    required this.fullPath,
    required this.pageCount,
    required this.totalBytes,
  });
}

/// Aggregated reading cache for a specific chapter inside a comic.
class StorageChapterReadingCacheGroup {
  final String chapterEid;
  final String? chapterTitle;
  final int? totalPages;
  final int cachedPages;
  final int totalBytes;
  final List<StorageFileItem> files;
  final bool isSingleEpisodeBranch;

  const StorageChapterReadingCacheGroup({
    required this.chapterEid,
    this.chapterTitle,
    this.totalPages,
    required this.cachedPages,
    required this.totalBytes,
    required this.files,
    this.isSingleEpisodeBranch = false,
  });

  /// Three-state completeness status:
  /// - 'complete': cachedPages >= totalPages > 0
  /// - 'partial': 0 < cachedPages < totalPages
  /// - 'unknown': totalPages is null or unknown (<= 0)
  String get completeness {
    if (totalPages == null || totalPages! <= 0) return 'unknown';
    if (cachedPages >= totalPages!) return 'complete';
    return 'partial';
  }

  /// Canonical user-facing title for the chapter.
  /// 1. If valid chapterTitle exists: return trimmed chapterTitle.
  /// 2. If confirmed single episode (isSingleEpisodeBranch == true): return '单话/全集'.
  /// 3. Otherwise (missing title in multi-chapter or unknown structure): return '章节标题未记录'.
  String get displayTitle {
    final ct = chapterTitle?.trim();
    if (ct != null && ct.isNotEmpty) {
      return ct;
    }
    if (isSingleEpisodeBranch) {
      return '单话/全集'.tl;
    }
    return '章节标题未记录'.tl;
  }

  /// Secondary identifier, shown only when title is genuinely missing and not confirmed single episode.
  String? get secondaryIdentifier {
    final ct = chapterTitle?.trim();
    if (ct != null && ct.isNotEmpty) return null;
    if (isSingleEpisodeBranch) return null;
    if (chapterEid.isNotEmpty) {
      return 'ID: $chapterEid';
    }
    return null;
  }

  /// Composite dialog chapter name for confirmation dialogs.
  String get dialogDisplayName {
    final ct = chapterTitle?.trim();
    if (ct != null && ct.isNotEmpty) {
      return ct;
    }
    if (isSingleEpisodeBranch) {
      return '单话/全集'.tl;
    }
    if (chapterEid.isNotEmpty) {
      return '${'章节标题未记录'.tl} (ID: $chapterEid)';
    }
    return '章节标题未记录'.tl;
  }
}

/// Classification of a comic storage entity: substantial content vs preview only.
enum StorageComicEntityKind {
  /// Has substantial content: downloaded chapters, online reading slices, custom backgrounds, or image favorites.
  substantialContent,

  /// Only contains renewable cover / list preview thumbnails, with no substantial content.
  coverPreviewOnly,
}

/// Level 1 Unified Comic Storage Entity for Stage 3B-2.
///
/// Aggregates all storage assets associated with a specific (sourceKey, comicId).
class StorageComicEntity {
  final String sourceKey;
  final String comicId;
  final String title;
  final String? coverPath;
  final List<String> coverCandidates;
  final StorageComicEntityKind kind;

  // Local download assets (Protected / Irrecoverable)
  final bool isDownloaded;
  final String? localDirectoryName;
  final String? localPath;
  final int downloadedChapterCount;
  final int downloadedBytes;
  final int downloadedFiles;
  final List<ComicChapterStorageSummary> downloadedChapters;
  final int rootLooseBytes;
  final int rootLooseFiles;
  final List<StorageFileItem> rootLooseFileList;

  // Online reading cache (RenewableCache)
  final int readingCacheBytes;
  final int readingCacheFiles;
  final List<StorageChapterReadingCacheGroup> readingChapters;
  final List<StorageFileItem> unassignedReadingSlices;

  // Renewable covers and thumbnails (RenewableCache)
  final int coverThumbnailBytes;
  final int coverThumbnailFiles;
  final List<StorageFileItem> coverThumbnailItems;
  final List<String> coverCacheKeys;

  // Background assets (Derived / User-generated)
  final int backgroundBytes;
  final int backgroundFiles;
  final List<StorageFileItem> backgroundItems;

  // Single page image favorites (Protected user bookmarks)
  final int imageFavoritesBytes;
  final int imageFavoritesFiles;
  final List<StorageFileItem> imageFavoritesItems;

  // Legacy favorite covers (Protected)
  final int favoriteCoverBytes;
  final int favoriteCoverFiles;

  // Time dimensions (Stage 3B-2B-4)
  /// Timestamp in milliseconds representing the latest reading activity from history.db (`history.time`).
  /// Null or <= 0 indicates no reading record.
  final int? lastReadTime;

  /// Timestamp in milliseconds representing when the comic was created/added in local.db (`comics.created_at`).
  /// Null or <= 0 indicates no local record.
  final int? localCreatedAt;

  /// Timestamp in milliseconds representing the latest chapter cache metadata update in cache.db
  /// (`chapter_cache_meta.updated_at`). Null or <= 0 indicates no chapter metadata.
  final int? lastChapterCacheUpdateTime;

  const StorageComicEntity({
    required this.sourceKey,
    required this.comicId,
    required this.title,
    this.coverPath,
    this.coverCandidates = const [],
    required this.kind,
    this.isDownloaded = false,
    this.localDirectoryName,
    this.localPath,
    this.downloadedChapterCount = 0,
    this.downloadedBytes = 0,
    this.downloadedFiles = 0,
    this.downloadedChapters = const [],
    this.rootLooseBytes = 0,
    this.rootLooseFiles = 0,
    this.rootLooseFileList = const [],
    this.readingCacheBytes = 0,
    this.readingCacheFiles = 0,
    this.readingChapters = const [],
    this.unassignedReadingSlices = const [],
    this.coverThumbnailBytes = 0,
    this.coverThumbnailFiles = 0,
    this.coverThumbnailItems = const [],
    this.coverCacheKeys = const [],
    this.backgroundBytes = 0,
    this.backgroundFiles = 0,
    this.backgroundItems = const [],
    this.imageFavoritesBytes = 0,
    this.imageFavoritesFiles = 0,
    this.imageFavoritesItems = const [],
    this.favoriteCoverBytes = 0,
    this.favoriteCoverFiles = 0,
    this.lastReadTime,
    this.localCreatedAt,
    this.lastChapterCacheUpdateTime,
  });

  /// Total associated bytes across all 7 categories.
  int get associatedTotalBytes =>
      downloadedBytes +
      rootLooseBytes +
      readingCacheBytes +
      coverThumbnailBytes +
      backgroundBytes +
      imageFavoritesBytes +
      favoriteCoverBytes;

  /// Total associated physical files.
  int get associatedTotalFiles =>
      downloadedFiles +
      rootLooseFiles +
      readingCacheFiles +
      coverThumbnailFiles +
      backgroundFiles +
      imageFavoritesFiles +
      favoriteCoverFiles;

  /// Safely reclaimable bytes (renewable reading cache + cover thumbnail cache).
  int get reclaimableCacheBytes => readingCacheBytes + coverThumbnailBytes;

  /// Protected assets bytes that should NOT be wiped as renewable cache.
  int get protectedAssetBytes =>
      downloadedBytes +
      rootLooseBytes +
      backgroundBytes +
      imageFavoritesBytes +
      favoriteCoverBytes;

  /// Number of distinct asset categories this comic occupies.
  int get assetTypeCount {
    int count = 0;
    if (isDownloaded || downloadedFiles > 0) count++;
    if (readingCacheFiles > 0) count++;
    if (coverThumbnailFiles > 0) count++;
    if (backgroundFiles > 0 || imageFavoritesFiles > 0 || favoriteCoverFiles > 0) count++;
    return count;
  }

  /// Whether this comic has 2 or more distinct asset categories (multiple assets).
  bool get hasMultipleAssetTypes => assetTypeCount >= 2;
}

/// Supported sorting types for unified comic storage cards (Stage 3B-2B-4).
enum ComicSortType {
  bytesDesc,
  bytesAsc,
  lastReadDesc,
  lastReadAsc,
  localCreatedDesc,
  localCreatedAsc,
  cacheUpdatedDesc,
}

extension ComicSortTypeExt on ComicSortType {
  String get displayName {
    switch (this) {
      case ComicSortType.bytesDesc:
        return '占用从大到小'.tl;
      case ComicSortType.bytesAsc:
        return '占用从小到大'.tl;
      case ComicSortType.lastReadDesc:
        return '最近阅读'.tl;
      case ComicSortType.lastReadAsc:
        return '最早阅读'.tl;
      case ComicSortType.localCreatedDesc:
        return '最近加入本地'.tl;
      case ComicSortType.localCreatedAsc:
        return '最早加入本地'.tl;
      case ComicSortType.cacheUpdatedDesc:
        return '最近章节缓存更新'.tl;
    }
  }

  String get shortName {
    switch (this) {
      case ComicSortType.bytesDesc:
        return '占用降序'.tl;
      case ComicSortType.bytesAsc:
        return '占用升序'.tl;
      case ComicSortType.lastReadDesc:
        return '最近阅读'.tl;
      case ComicSortType.lastReadAsc:
        return '最早阅读'.tl;
      case ComicSortType.localCreatedDesc:
        return '最近加入本地'.tl;
      case ComicSortType.localCreatedAsc:
        return '最早加入本地'.tl;
      case ComicSortType.cacheUpdatedDesc:
        return '最近章节缓存更新'.tl;
    }
  }

  bool get isTimeDimension => this != ComicSortType.bytesDesc && this != ComicSortType.bytesAsc;
}

/// Deterministic comparison function for [StorageComicEntity] under [ComicSortType].
///
/// Rules:
/// 1. Missing, null, or <= 0 timestamps are treated as invalid and are ALWAYS placed
///    at the bottom (置底), regardless of whether ascending or descending sort is used.
/// 2. Tie-breaking strictly follows:
///    associatedTotalBytes DESC -> sourceKey ASC -> comicId ASC.
int compareComics(StorageComicEntity a, StorageComicEntity b, ComicSortType sortType) {
  int result = 0;
  switch (sortType) {
    case ComicSortType.bytesDesc:
      result = b.associatedTotalBytes.compareTo(a.associatedTotalBytes);
      break;
    case ComicSortType.bytesAsc:
      result = a.associatedTotalBytes.compareTo(b.associatedTotalBytes);
      break;
    case ComicSortType.lastReadDesc:
      result = _compareNullableTime(a.lastReadTime, b.lastReadTime, descending: true);
      break;
    case ComicSortType.lastReadAsc:
      result = _compareNullableTime(a.lastReadTime, b.lastReadTime, descending: false);
      break;
    case ComicSortType.localCreatedDesc:
      result = _compareNullableTime(a.localCreatedAt, b.localCreatedAt, descending: true);
      break;
    case ComicSortType.localCreatedAsc:
      result = _compareNullableTime(a.localCreatedAt, b.localCreatedAt, descending: false);
      break;
    case ComicSortType.cacheUpdatedDesc:
      result = _compareNullableTime(a.lastChapterCacheUpdateTime, b.lastChapterCacheUpdateTime, descending: true);
      break;
  }
  if (result != 0) return result;

  // Strict deterministic tie-breaking:
  result = b.associatedTotalBytes.compareTo(a.associatedTotalBytes);
  if (result != 0) return result;
  result = a.sourceKey.compareTo(b.sourceKey);
  if (result != 0) return result;
  return a.comicId.compareTo(b.comicId);
}

int _compareNullableTime(int? timeA, int? timeB, {required bool descending}) {
  final hasA = timeA != null && timeA > 0;
  final hasB = timeB != null && timeB > 0;
  if (hasA && hasB) {
    return descending ? timeB.compareTo(timeA) : timeA.compareTo(timeB);
  }
  // Invalid/null time is always placed at the bottom
  if (hasA && !hasB) return -1;
  if (!hasA && hasB) return 1;
  return 0;
}
