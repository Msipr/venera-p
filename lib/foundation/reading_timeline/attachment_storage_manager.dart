import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../log.dart';
import 'attachment_validator.dart';
import 'reading_timeline_models.dart';

/// File-system abstraction enabling deterministic fault and symlink injection in tests.
abstract interface class TimelineFileSystem {
  bool existsSync(String path);

  bool isDirectorySync(String path);

  int lengthSync(String path);

  /// Must return true when [path] itself is a symbolic link (without following links).
  bool isLinkSync(String path);

  DateTime? lastModifiedSync(String path);

  Future<void> ensureDirectory(String path);

  Future<void> writeBytes(String path, Uint8List bytes);

  Future<Uint8List> readBytes(String path);

  Future<void> copyFile(String srcPath, String destPath);

  Future<void> deleteFile(String path);

  Future<void> deleteDirectory(String path, {bool recursive = true});

  List<FileSystemEntity> listEntitiesSync(String dirPath);
}

/// Default `dart:io` implementation of [TimelineFileSystem] with `followLinks: false` checks.
class IoTimelineFileSystem implements TimelineFileSystem {
  const IoTimelineFileSystem();

  @override
  bool existsSync(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.file;

  @override
  bool isDirectorySync(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.directory;

  @override
  int lengthSync(String path) => File(path).lengthSync();

  @override
  bool isLinkSync(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.link;

  @override
  DateTime? lastModifiedSync(String path) {
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        return File(path).statSync().modified;
      }
      if (type == FileSystemEntityType.directory) {
        return Directory(path).statSync().modified;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> ensureDirectory(String path) async {
    final dir = Directory(path);
    if (!isDirectorySync(path)) {
      await dir.create(recursive: true);
    }
  }

  @override
  Future<void> writeBytes(String path, Uint8List bytes) async {
    await File(path).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    return await File(path).readAsBytes();
  }

  @override
  Future<void> copyFile(String srcPath, String destPath) async {
    final bytes = await File(srcPath).readAsBytes();
    await File(destPath).writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> deleteFile(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await File(path).delete();
    }
  }

  @override
  Future<void> deleteDirectory(String path, {bool recursive = true}) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: recursive);
    }
  }

  @override
  List<FileSystemEntity> listEntitiesSync(String dirPath) {
    final dir = Directory(dirPath);
    if (!isDirectorySync(dirPath)) return const [];
    return dir.listSync(recursive: false, followLinks: false);
  }
}

/// Manages `reading_timeline_media/` with staging/attachments isolation and symlink guards.
class AttachmentStorageManager {
  static const String stagingDirName = 'staging';
  static const String attachmentsDirName = 'attachments';
  static const Uuid _uuid = Uuid();

  final String mediaRootPath;
  final TimelineFileSystem fileSystem;
  final ImageDimensionsProbe? imageProbe;
  final Set<String> _activeSessionIds = <String>{};

  AttachmentStorageManager({
    required this.mediaRootPath,
    TimelineFileSystem? fileSystem,
    this.imageProbe,
  }) : fileSystem = fileSystem ?? const IoTimelineFileSystem();

  String get stagingRootPath => p.join(mediaRootPath, stagingDirName);

  String get attachmentsRootPath => p.join(mediaRootPath, attachmentsDirName);

  Set<String> get activeSessionIds => Set.unmodifiable(_activeSessionIds);

  /// Ensures top-level media directories exist and are free of symlinks.
  Future<void> ensureInitialized() async {
    _assertPathNotSymlink(mediaRootPath);
    await fileSystem.ensureDirectory(mediaRootPath);
    await fileSystem.ensureDirectory(stagingRootPath);
    await fileSystem.ensureDirectory(attachmentsRootPath);
    _assertPathNotSymlink(stagingRootPath);
    _assertPathNotSymlink(attachmentsRootPath);
  }

  /// Registers and returns a new unique staging session ID.
  String beginStagingSession([String? customSessionId]) {
    final sid = customSessionId ?? _uuid.v4();
    _validateSingleSegment(sid, label: 'sessionId');
    _activeSessionIds.add(sid);
    return sid;
  }

  /// Validates and writes image [bytes] into `staging/<sessionId>/<attachmentId>.<ext>`.
  Future<StagedAttachmentDraft> prepareStagingFromBytes({
    required String sessionId,
    required Uint8List bytes,
    required AttachmentSourceType sourceType,
    int? sourcePage,
    AttachmentSide? sourceSide,
    DateTime? now,
  }) async {
    _validateSingleSegment(sessionId, label: 'sessionId');
    ReadingEntryValidator.validateAttachmentSourceMetadata(
      sourceType: sourceType,
      sourcePage: sourcePage,
      sourceSide: sourceSide,
    );

    final inspected = await AttachmentValidator.inspectImageBytes(
      bytes,
      probe: imageProbe,
    );

    _activeSessionIds.add(sessionId);
    final attachmentId = _uuid.v4();
    final relPath = p.posix.join(
      stagingDirName,
      sessionId,
      '$attachmentId.${inspected.format.extension}',
    );
    final targetAbsPath = resolveSafeMediaPath(
      relPath,
      allowedTopDirs: const {stagingDirName},
    );
    final sessionDirAbs = p.dirname(targetAbsPath);

    _assertNoSymlinksAlongSubpath(
      p.canonicalize(mediaRootPath),
      _splitRelativeSegments(relPath),
    );
    await fileSystem.ensureDirectory(sessionDirAbs);
    _assertNoSymlinksAlongSubpath(
      p.canonicalize(mediaRootPath),
      _splitRelativeSegments(relPath),
    );

    try {
      await fileSystem.writeBytes(targetAbsPath, bytes);
      if (!fileSystem.existsSync(targetAbsPath) ||
          fileSystem.lengthSync(targetAbsPath) != bytes.length) {
        throw FileSystemException(
          'Staged attachment byte length mismatch after write',
          targetAbsPath,
        );
      }
    } catch (e) {
      try {
        if (fileSystem.existsSync(targetAbsPath)) {
          await fileSystem.deleteFile(targetAbsPath);
        }
      } catch (_) {}
      rethrow;
    }

    return StagedAttachmentDraft(
      sessionId: sessionId,
      attachmentId: attachmentId,
      stagedRelativePath: relPath,
      extension: inspected.format.extension,
      mimeType: inspected.format.mimeType,
      fileSize: bytes.length,
      width: inspected.width,
      height: inspected.height,
      sourceType: sourceType,
      sourcePage: sourcePage,
      sourceSide: sourceSide,
      createdAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  /// Reads an external file (rejecting symlinks) and stages it after Magic Bytes & pixel checks.
  Future<StagedAttachmentDraft> prepareStagingFromFile({
    required String sessionId,
    required String sourceFilePath,
    required AttachmentSourceType sourceType,
    int? sourcePage,
    AttachmentSide? sourceSide,
    DateTime? now,
  }) async {
    if (fileSystem.isLinkSync(sourceFilePath)) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Symlink source files are blocked for security',
      );
    }
    if (!fileSystem.existsSync(sourceFilePath)) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.attachmentFileNotFound,
        'Source image file does not exist: $sourceFilePath',
      );
    }
    final bytes = await fileSystem.readBytes(sourceFilePath);
    return prepareStagingFromBytes(
      sessionId: sessionId,
      bytes: bytes,
      sourceType: sourceType,
      sourcePage: sourcePage,
      sourceSide: sourceSide,
      now: now,
    );
  }

  /// Non-destructively copies staged drafts into `attachments/<entryId>/` with dual bounds & size checks.
  ///
  /// Preserves staging files intact so failed copy or subsequent DB transaction rollback never loses drafts.
  Future<List<String>> copyStagedToAttachments({
    required String entryId,
    required List<StagedAttachmentDraft> drafts,
  }) async {
    if (drafts.isEmpty) return const [];
    _validateSingleSegment(entryId, label: 'entryId');

    final copiedRelPaths = <String>[];
    final entryDirRel = p.posix.join(attachmentsDirName, entryId);
    final entryDirAbs = resolveSafeMediaPath(
      entryDirRel,
      allowedTopDirs: const {attachmentsDirName},
    );

    try {
      await fileSystem.ensureDirectory(attachmentsRootPath);
      _assertNoSymlinksAlongSubpath(
        p.canonicalize(mediaRootPath),
        _splitRelativeSegments(entryDirRel),
      );
      await fileSystem.ensureDirectory(entryDirAbs);
      _assertNoSymlinksAlongSubpath(
        p.canonicalize(mediaRootPath),
        _splitRelativeSegments(entryDirRel),
      );

      for (final draft in drafts) {
        _validateSingleSegment(draft.sessionId, label: 'sessionId');
        _validateSingleSegment(draft.attachmentId, label: 'attachmentId');
        _validateSingleSegment(draft.extension, label: 'extension');

        // 1. Validate source inside `staging/<sessionId>/` and free of symlinks.
        final expectedStagePrefix = '$stagingDirName/${draft.sessionId}/';
        if (!draft.stagedRelativePath.startsWith(expectedStagePrefix)) {
          throw ReadingTimelineException(
            ReadingTimelineErrorCode.stagingSessionMismatch,
            'Staged file ${draft.stagedRelativePath} does not belong to session ${draft.sessionId}',
          );
        }
        final srcAbs = resolveSafeMediaPath(
          draft.stagedRelativePath,
          allowedTopDirs: const {stagingDirName},
        );
        if (!fileSystem.existsSync(srcAbs)) {
          throw ReadingTimelineException(
            ReadingTimelineErrorCode.attachmentFileNotFound,
            'Staged file missing: ${draft.stagedRelativePath}',
          );
        }
        final srcLen = fileSystem.lengthSync(srcAbs);
        if (srcLen != draft.fileSize) {
          throw FileSystemException(
            'Staged file size mismatch ($srcLen != ${draft.fileSize})',
            srcAbs,
          );
        }

        // 2. Validate destination inside `attachments/<entryId>/` and free of symlinks.
        final destRel = p.posix.join(
          attachmentsDirName,
          entryId,
          '${draft.attachmentId}.${draft.extension}',
        );
        final destAbs = resolveSafeMediaPath(
          destRel,
          allowedTopDirs: const {attachmentsDirName},
        );

        // Register target prior to copy so partial writes are rolled back if copyFile throws mid-stream.
        copiedRelPaths.add(destRel);
        await fileSystem.copyFile(srcAbs, destAbs);

        // 3. Post-copy byte count verification.
        if (!fileSystem.existsSync(destAbs) ||
            fileSystem.lengthSync(destAbs) != draft.fileSize) {
          throw FileSystemException(
            'Copied attachment verification failed for $destRel',
            destAbs,
          );
        }
      }
      return copiedRelPaths;
    } catch (_) {
      // Compensate ONLY newly copied files in `attachments/`; preserve `staging/`.
      await rollbackCopiedAttachments(copiedRelPaths);
      rethrow;
    }
  }

  /// Compensates copied attachment files after a failed copy batch or rolled-back DB commit.
  Future<List<String>> rollbackCopiedAttachments(
    Iterable<String> relativePaths,
  ) async {
    final failedPaths = <String>[];
    for (final relPath in relativePaths) {
      final result = await deleteManagedAttachmentFile(relPath);
      if (!result.deleted) {
        failedPaths.add(relPath);
      }
    }
    return failedPaths;
  }

  /// Safely deletes a single file under `attachments/` (idempotent if already absent).
  Future<({bool deleted, String? error})> deleteManagedAttachmentFile(
    String relativePath,
  ) async {
    try {
      final targetAbs = resolveSafeMediaPath(
        relativePath,
        allowedTopDirs: const {attachmentsDirName},
      );
      if (!fileSystem.existsSync(targetAbs)) {
        return (deleted: true, error: null);
      }
      await fileSystem.deleteFile(targetAbs);
      if (fileSystem.existsSync(targetAbs)) {
        return (
          deleted: false,
          error: 'File still exists after deleteFile: $relativePath',
        );
      }
      await _pruneEmptyParentEntryDir(p.dirname(targetAbs));
      return (deleted: true, error: null);
    } on ReadingTimelineException catch (e) {
      return (deleted: false, error: e.message);
    } catch (e) {
      return (deleted: false, error: e.toString());
    }
  }

  /// Reads raw bytes for a committed attachment after path traversal & symlink checks.
  Future<Uint8List> readManagedAttachmentBytes(String relativePath) async {
    final targetAbs = resolveSafeMediaPath(
      relativePath,
      allowedTopDirs: const {attachmentsDirName},
    );
    if (!fileSystem.existsSync(targetAbs)) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.attachmentFileNotFound,
        'Attachment file not found: $relativePath',
      );
    }
    return fileSystem.readBytes(targetAbs);
  }

  /// Deletes ONLY the staging directory owned by [sessionId]. Never touches `attachments/` or other sessions.
  Future<void> cancelStagingSession(String sessionId) async {
    _validateSingleSegment(sessionId, label: 'sessionId');
    _activeSessionIds.remove(sessionId);
    await _deleteStagingSessionDir(sessionId);
  }

  /// Cleans staging directory after successful DB commit for the given [sessionIds].
  Future<void> completeStagingSessions(Iterable<String> sessionIds) async {
    for (final sid in sessionIds.toSet()) {
      _validateSingleSegment(sid, label: 'sessionId');
      _activeSessionIds.remove(sid);
      try {
        await _deleteStagingSessionDir(sid);
      } catch (e, s) {
        Log.error(
          'ReadingTimeline',
          'Failed to clean committed staging session $sid: $e',
          s,
        );
      }
    }
  }

  Future<void> _deleteStagingSessionDir(String sessionId) async {
    final rel = p.posix.join(stagingDirName, sessionId);
    final dirAbs = resolveSafeMediaPath(
      rel,
      allowedTopDirs: const {stagingDirName},
    );
    if (fileSystem.isDirectorySync(dirAbs)) {
      await fileSystem.deleteDirectory(dirAbs, recursive: true);
    }
  }

  /// Removes inactive `staging/<sessionId>` directories older than [maxAge].
  Future<int> pruneStaleStagingSessions({
    Duration maxAge = const Duration(hours: 24),
    DateTime? now,
  }) async {
    if (!fileSystem.isDirectorySync(stagingRootPath) ||
        fileSystem.isLinkSync(stagingRootPath)) {
      return 0;
    }
    final referenceTime = (now ?? DateTime.now()).toUtc();
    var pruned = 0;

    for (final entity in fileSystem.listEntitiesSync(stagingRootPath)) {
      final path = entity.path;
      if (fileSystem.isLinkSync(path) || !fileSystem.isDirectorySync(path)) {
        continue;
      }
      final sid = p.basename(path);
      if (_activeSessionIds.contains(sid)) {
        continue;
      }
      try {
        _validateSingleSegment(sid, label: 'sessionId');
      } catch (_) {
        continue;
      }
      final modified = fileSystem.lastModifiedSync(path);
      if (modified == null) {
        continue;
      }
      if (referenceTime.difference(modified.toUtc()) >= maxAge) {
        await fileSystem.deleteDirectory(path, recursive: true);
        pruned++;
      }
    }
    return pruned;
  }

  /// Safely deletes orphan files inside `attachments/` that are absent from DB and older than [minAge].
  ///
  /// Never follows symlinks and skips files whose metadata cannot be verified.
  Future<({int deleted, int skipped, int failed, List<String> warnings})>
      scanAndDeleteOrphanAttachments({
    required Set<String> activeDbRelativePaths,
    required Duration minAge,
    DateTime? now,
  }) async {
    if (!fileSystem.isDirectorySync(attachmentsRootPath) ||
        fileSystem.isLinkSync(attachmentsRootPath)) {
      return (deleted: 0, skipped: 0, failed: 0, warnings: const <String>[]);
    }

    final referenceTime = (now ?? DateTime.now()).toUtc();
    final warnings = <String>[];
    var deleted = 0;
    var skipped = 0;
    var failed = 0;

    for (final entryEntity in fileSystem.listEntitiesSync(attachmentsRootPath)) {
      final entryPath = entryEntity.path;
      if (fileSystem.isLinkSync(entryPath)) {
        skipped++;
        warnings.add('Skipped symlink in attachments root: $entryPath');
        continue;
      }
      if (fileSystem.isDirectorySync(entryPath)) {
        final entryDirName = p.basename(entryPath);
        for (final child in fileSystem.listEntitiesSync(entryPath)) {
          final childPath = child.path;
          if (fileSystem.isLinkSync(childPath)) {
            skipped++;
            warnings.add('Skipped symlink attachment child: $childPath');
            continue;
          }
          if (!fileSystem.existsSync(childPath)) {
            skipped++;
            warnings.add('Skipped non-regular entity in entry dir: $childPath');
            continue;
          }
          final relPath = p.posix.join(
            attachmentsDirName,
            entryDirName,
            p.basename(childPath),
          );
          if (activeDbRelativePaths.contains(relPath)) {
            continue;
          }
          final modified = fileSystem.lastModifiedSync(childPath);
          if (modified == null) {
            skipped++;
            warnings.add(
              'Skipped unindexed file with unreadable metadata: $relPath',
            );
            continue;
          }
          if (referenceTime.difference(modified.toUtc()) < minAge) {
            skipped++;
            continue;
          }
          final res = await deleteManagedAttachmentFile(relPath);
          if (res.deleted) {
            deleted++;
          } else {
            failed++;
            warnings.add('Failed to delete orphan $relPath: ${res.error}');
          }
        }
        await _pruneEmptyParentEntryDir(entryPath);
      } else if (fileSystem.existsSync(entryPath)) {
        // Loose regular file directly under `attachments/`.
        final relPath = p.posix.join(
          attachmentsDirName,
          p.basename(entryPath),
        );
        if (activeDbRelativePaths.contains(relPath)) {
          continue;
        }
        final modified = fileSystem.lastModifiedSync(entryPath);
        if (modified == null) {
          skipped++;
          warnings.add('Skipped loose file with unreadable metadata: $relPath');
          continue;
        }
        if (referenceTime.difference(modified.toUtc()) < minAge) {
          skipped++;
          continue;
        }
        final res = await deleteManagedAttachmentFile(relPath);
        if (res.deleted) {
          deleted++;
        } else {
          failed++;
          warnings.add('Failed to delete loose orphan $relPath: ${res.error}');
        }
      }
    }

    return (
      deleted: deleted,
      skipped: skipped,
      failed: failed,
      warnings: warnings,
    );
  }

  /// Resolves [relativePath] strictly inside [mediaRootPath]/[allowedTopDirs] and checks every segment for symlinks.
  String resolveSafeMediaPath(
    String relativePath, {
    Set<String> allowedTopDirs = const {stagingDirName, attachmentsDirName},
  }) {
    final trimmed = relativePath.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('\x00') ||
        trimmed.startsWith('/') ||
        trimmed.startsWith(r'\') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(trimmed) ||
        p.isAbsolute(trimmed)) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Rejected invalid or absolute media path: $relativePath',
      );
    }

    final normalizedInput = trimmed.replaceAll(r'\', '/');
    final segments = normalizedInput
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (segments.isEmpty ||
        segments.any((s) => s == '.' || s == '..') ||
        !allowedTopDirs.contains(segments.first) ||
        segments.length < 2) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Media path escapes managed boundary: $relativePath',
      );
    }

    final canonicalRoot = p.canonicalize(mediaRootPath);
    final joined = p.joinAll([canonicalRoot, ...segments]);
    final canonicalTarget = p.canonicalize(joined);
    if (!_isPathWithin(canonicalRoot, canonicalTarget)) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Resolved media path escapes root: $relativePath',
      );
    }

    _assertNoSymlinksAlongSubpath(canonicalRoot, segments);
    return canonicalTarget;
  }

  List<String> _splitRelativeSegments(String relPath) =>
      relPath.replaceAll(r'\', '/').split('/').where((s) => s.isNotEmpty).toList();

  void _assertNoSymlinksAlongSubpath(
    String canonicalRoot,
    List<String> segments,
  ) {
    _assertPathNotSymlink(canonicalRoot);
    var current = canonicalRoot;
    for (final seg in segments) {
      current = p.join(current, seg);
      _assertPathNotSymlink(current);
    }
  }

  void _assertPathNotSymlink(String path) {
    if (fileSystem.isLinkSync(path)) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Symbolic link encountered inside media boundary: $path',
      );
    }
  }

  void _validateSingleSegment(String segment, {required String label}) {
    if (segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains('/') ||
        segment.contains(r'\') ||
        segment.contains('\x00')) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.pathTraversalBlocked,
        'Invalid $label path segment: $segment',
      );
    }
  }

  bool _isPathWithin(String parent, String child) {
    final normParent = p.canonicalize(parent);
    final normChild = p.canonicalize(child);
    if (Platform.isWindows) {
      return p.isWithin(normParent.toLowerCase(), normChild.toLowerCase());
    }
    return p.isWithin(normParent, normChild);
  }

  Future<void> _pruneEmptyParentEntryDir(String entryDirAbs) async {
    try {
      final canonicalAttachments = p.canonicalize(attachmentsRootPath);
      final canonicalDir = p.canonicalize(entryDirAbs);
      if (!_isPathWithin(canonicalAttachments, canonicalDir)) {
        return;
      }
      if (!fileSystem.isDirectorySync(canonicalDir) ||
          fileSystem.isLinkSync(canonicalDir)) {
        return;
      }
      if (fileSystem.listEntitiesSync(canonicalDir).isEmpty) {
        await fileSystem.deleteDirectory(canonicalDir, recursive: false);
      }
    } catch (_) {}
  }
}
