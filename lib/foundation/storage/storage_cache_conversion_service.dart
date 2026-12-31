import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'storage_models.dart';

/// Progress information reported during cache conversion.
class ConversionProgress {
  final int currentChapterIndex;
  final int totalChapters;
  final String? chapterTitle;
  final int currentPageIndex;
  final int totalPagesInChapter;
  final int cacheHitCount;
  final int networkDownloadCount;
  final String message;

  const ConversionProgress({
    required this.currentChapterIndex,
    required this.totalChapters,
    this.chapterTitle,
    required this.currentPageIndex,
    required this.totalPagesInChapter,
    required this.cacheHitCount,
    required this.networkDownloadCount,
    required this.message,
  });
}

/// Collaborative cancellation token for conversion tasks.
class CancellationToken {
  bool _isCancelled = false;
  bool get isCancelled => _isCancelled;
  void cancel() => _isCancelled = true;
}

/// Detailed result of an individual chapter conversion.
class ChapterConversionDetail {
  final String chapterId;
  final String chapterTitle;
  final int totalPages;
  final int cacheHits;
  final int networkDownloads;
  final bool isSuccess;
  final bool isSkipped;
  final String? errorMessage;

  const ChapterConversionDetail({
    required this.chapterId,
    required this.chapterTitle,
    required this.totalPages,
    required this.cacheHits,
    required this.networkDownloads,
    required this.isSuccess,
    this.isSkipped = false,
    this.errorMessage,
  });
}

/// Aggregate result of a comic cache conversion task.
class ConversionResult {
  final bool success;
  final String comicId;
  final String sourceKey;
  final String comicTitle;
  final String? targetDirectory;
  final List<ChapterConversionDetail> chapterDetails;
  final int totalCacheHits;
  final int totalNetworkDownloads;
  final String? coverStatusMessage;
  final String? errorMessage;

  const ConversionResult({
    required this.success,
    required this.comicId,
    required this.sourceKey,
    required this.comicTitle,
    this.targetDirectory,
    required this.chapterDetails,
    required this.totalCacheHits,
    required this.totalNetworkDownloads,
    this.coverStatusMessage,
    this.errorMessage,
  });
}

/// Signature for validating decoded image data. Returns true if valid, false if corrupted.
typedef ImageDecoderValidator = Future<bool> Function(Uint8List bytes);

/// Staging and backup tracking for an individual multi-chapter entry.
class ChapterCommitEntry {
  final String chapterId;
  final String chapterTitle;
  final String chapterDirName;
  final String stagingPath;
  final String finalTargetPath;
  final String? backupPath;
  String status; // 'staged', 'backed_up', 'renamed'

  ChapterCommitEntry({
    required this.chapterId,
    required this.chapterTitle,
    required this.chapterDirName,
    required this.stagingPath,
    required this.finalTargetPath,
    this.backupPath,
    required this.status,
  });

  Map<String, dynamic> toJson() => {
    'chapterId': chapterId,
    'chapterTitle': chapterTitle,
    'chapterDirName': chapterDirName,
    'stagingPath': stagingPath,
    'finalTargetPath': finalTargetPath,
    'backupPath': backupPath,
    'status': status,
  };

  factory ChapterCommitEntry.fromJson(Map<String, dynamic> json) => ChapterCommitEntry(
    chapterId: json['chapterId'] as String,
    chapterTitle: json['chapterTitle'] as String,
    chapterDirName: json['chapterDirName'] as String,
    stagingPath: json['stagingPath'] as String,
    finalTargetPath: json['finalTargetPath'] as String,
    backupPath: json['backupPath'] as String?,
    status: json['status'] as String,
  );
}

/// Staging and backup tracking for single-episode comics (file-level granularity).
class SingleEpisodeFileCommitEntry {
  final String fileName;
  final String stagingPath;
  final String targetPath;
  final String? backupPath;
  String status; // 'staged', 'backed_up', 'renamed', 'restored', 'deleted'
  final int fileSize;
  final String? fingerprint;

  SingleEpisodeFileCommitEntry({
    required this.fileName,
    required this.stagingPath,
    required this.targetPath,
    this.backupPath,
    required this.status,
    required this.fileSize,
    this.fingerprint,
  });

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'stagingPath': stagingPath,
    'targetPath': targetPath,
    'backupPath': backupPath,
    'status': status,
    'fileSize': fileSize,
    'fingerprint': fingerprint,
  };

  factory SingleEpisodeFileCommitEntry.fromJson(Map<String, dynamic> json) => SingleEpisodeFileCommitEntry(
    fileName: json['fileName'] as String,
    stagingPath: json['stagingPath'] as String,
    targetPath: json['targetPath'] as String,
    backupPath: json['backupPath'] as String?,
    status: json['status'] as String,
    fileSize: json['fileSize'] as int? ?? 0,
    fingerprint: json['fingerprint'] as String?,
  );
}

/// Persistent WAL commit manifest for Stage 3B-1 conversion state machine.
class ConversionCommitManifest {
  final String taskId;
  final String sourceKey;
  final String comicId;
  final String comicTitle;
  final String? comicSubtitle;
  final String baseDir;
  final bool isSingleEpisode;
  String status; // 'preparing', 'files_committed', 'completed'
  final int createdAt;
  int updatedAt;
  final List<String> downloadedChapters;
  final List<String> tags;
  final int comicTypeValue;
  final Map<String, dynamic>? chaptersJson;
  final List<ChapterCommitEntry> chapters;
  final List<SingleEpisodeFileCommitEntry> singleEpisodeFiles;
  String? coverFileName;
  String? coverBackupPath;
  String coverRollbackAction;
  String coverStatus;
  String? coverFingerprint;
  String? coverBackupFingerprint;

  static String inferCoverRollbackAction({
    String? coverRollbackAction,
    String? coverFileName,
    String? coverBackupPath,
    String? coverFingerprint,
  }) {
    if (coverRollbackAction != null) {
      return coverRollbackAction;
    }
    final hasFileName = coverFileName != null && coverFileName.isNotEmpty;
    final hasBackup = coverBackupPath != null && coverBackupPath.isNotEmpty;
    final hasFingerprint = coverFingerprint != null && coverFingerprint.isNotEmpty;

    if (!hasFileName && !hasBackup && !hasFingerprint) {
      return 'none';
    } else if (hasFileName && hasBackup) {
      return 'replace';
    } else if (hasFileName && hasFingerprint) {
      return 'create';
    } else if (hasFileName && !hasBackup && !hasFingerprint) {
      return 'unknown';
    } else if (!hasFileName && hasBackup) {
      return 'replace';
    } else if (!hasFileName && hasFingerprint) {
      return 'create';
    } else {
      return 'unknown';
    }
  }

  static String inferCoverStatus({
    String? coverStatus,
    required String resolvedAction,
    String? status,
    String? coverBackupPath,
    String? coverFingerprint,
  }) {
    if (coverStatus != null) {
      return coverStatus;
    }
    if (resolvedAction == 'none' || resolvedAction == 'unknown') {
      return 'none';
    }
    final isCommitted = status == 'files_committed' || status == 'completed';
    if (resolvedAction == 'replace') {
      return isCommitted ? 'replaced' : 'staged';
    } else if (resolvedAction == 'create') {
      return isCommitted ? 'created' : 'staged';
    }
    return 'none';
  }

  ConversionCommitManifest({
    required this.taskId,
    required this.sourceKey,
    required this.comicId,
    required this.comicTitle,
    this.comicSubtitle,
    required this.baseDir,
    required this.isSingleEpisode,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.downloadedChapters,
    required this.tags,
    required this.comicTypeValue,
    this.chaptersJson,
    required this.chapters,
    required this.singleEpisodeFiles,
    this.coverFileName,
    this.coverBackupPath,
    String? coverRollbackAction,
    String? coverStatus,
    this.coverFingerprint,
    this.coverBackupFingerprint,
  })  : coverRollbackAction = inferCoverRollbackAction(
          coverRollbackAction: coverRollbackAction,
          coverFileName: coverFileName,
          coverBackupPath: coverBackupPath,
          coverFingerprint: coverFingerprint,
        ),
        coverStatus = inferCoverStatus(
          coverStatus: coverStatus,
          resolvedAction: inferCoverRollbackAction(
            coverRollbackAction: coverRollbackAction,
            coverFileName: coverFileName,
            coverBackupPath: coverBackupPath,
            coverFingerprint: coverFingerprint,
          ),
          status: status,
          coverBackupPath: coverBackupPath,
          coverFingerprint: coverFingerprint,
        );

  Map<String, dynamic> toJson() => {
    'taskId': taskId,
    'sourceKey': sourceKey,
    'comicId': comicId,
    'comicTitle': comicTitle,
    'comicSubtitle': comicSubtitle,
    'baseDir': baseDir,
    'isSingleEpisode': isSingleEpisode,
    'status': status,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'downloadedChapters': downloadedChapters,
    'tags': tags,
    'comicTypeValue': comicTypeValue,
    'chaptersJson': chaptersJson,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'singleEpisodeFiles': singleEpisodeFiles.map((f) => f.toJson()).toList(),
    'coverFileName': coverFileName,
    'coverBackupPath': coverBackupPath,
    'coverRollbackAction': coverRollbackAction,
    'coverStatus': coverStatus,
    'coverFingerprint': coverFingerprint,
    'coverBackupFingerprint': coverBackupFingerprint,
  };

  factory ConversionCommitManifest.fromJson(Map<String, dynamic> json) {
    final String resolvedAction = inferCoverRollbackAction(
      coverRollbackAction: json['coverRollbackAction'] as String?,
      coverFileName: json['coverFileName'] as String?,
      coverBackupPath: json['coverBackupPath'] as String?,
      coverFingerprint: json['coverFingerprint'] as String?,
    );

    final String resolvedStatus = inferCoverStatus(
      coverStatus: json['coverStatus'] as String?,
      resolvedAction: resolvedAction,
      status: json['status'] as String?,
      coverBackupPath: json['coverBackupPath'] as String?,
      coverFingerprint: json['coverFingerprint'] as String?,
    );

    return ConversionCommitManifest(
      taskId: json['taskId'] as String,
      sourceKey: json['sourceKey'] as String,
      comicId: json['comicId'] as String,
      comicTitle: json['comicTitle'] as String,
      comicSubtitle: json['comicSubtitle'] as String?,
      baseDir: json['baseDir'] as String,
      isSingleEpisode: json['isSingleEpisode'] as bool,
      status: json['status'] as String,
      createdAt: json['createdAt'] as int,
      updatedAt: json['updatedAt'] as int,
      downloadedChapters: (json['downloadedChapters'] as List).cast<String>(),
      tags: (json['tags'] as List).cast<String>(),
      comicTypeValue: json['comicTypeValue'] as int,
      chaptersJson: json['chaptersJson'] as Map<String, dynamic>?,
      chapters: (json['chapters'] as List? ?? [])
          .map((c) => ChapterCommitEntry.fromJson(c as Map<String, dynamic>))
          .toList(),
      singleEpisodeFiles: (json['singleEpisodeFiles'] as List? ?? [])
          .map((f) => SingleEpisodeFileCommitEntry.fromJson(f as Map<String, dynamic>))
          .toList(),
      coverFileName: json['coverFileName'] as String?,
      coverBackupPath: json['coverBackupPath'] as String?,
      coverRollbackAction: resolvedAction,
      coverStatus: resolvedStatus,
      coverFingerprint: json['coverFingerprint'] as String?,
      coverBackupFingerprint: json['coverBackupFingerprint'] as String?,
    );
  }

  LocalComic toLocalComic({bool forAdd = false, List<String>? alreadyInDb}) {
    ComicChapters? comicChapters;
    if (chaptersJson != null) {
      comicChapters = ComicChapters.fromJson(chaptersJson!);
    }
    final chs = forAdd && alreadyInDb != null
        ? downloadedChapters.where((ch) => !alreadyInDb.contains(ch)).toList()
        : downloadedChapters.toSet().toList();
    return LocalComic(
      id: comicId,
      title: comicTitle,
      subtitle: comicSubtitle ?? '',
      tags: tags,
      directory: p.basename(baseDir),
      chapters: comicChapters,
      cover: coverFileName ?? 'cover.jpg',
      comicType: ComicType(comicTypeValue),
      downloadedChapters: chs,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt),
    );
  }
}

/// Service for Stage 3B-1: Mode B Online Cache Alignment & Completion to Local Comic.
class StorageCacheConversionService {
  static const String _kTaskMarkerFileName = '.stage3b_marker';

  /// Default real image decoding validator using Flutter engine's instantiateImageCodec.
  static Future<bool> defaultImageDecoderValidator(Uint8List bytes) async {
    if (bytes.isEmpty) return false;
    final fileType = detectFileType(bytes);
    if (fileType.ext.isEmpty || fileType.ext == '.' || !fileType.mime.startsWith('image/')) return false;
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      frame = await codec.getNextFrame();
      final valid = frame.image.width > 0 && frame.image.height > 0;
      return valid;
    } catch (_) {
      return false;
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
  }

  /// Injectable validator for unit tests and specialized environments.
  static ImageDecoderValidator imageDecoderValidator = defaultImageDecoderValidator;

  /// Helper for chunked batch querying cache.db for a collection of keys.
  static Map<String, ({String dir, String name})> _batchQueryCacheDb(
    String dataPath,
    Iterable<String> allKeys,
  ) {
    final result = <String, ({String dir, String name})>{};
    final cacheDbFile = File(p.join(dataPath, 'cache.db'));
    if (!cacheDbFile.existsSync()) return result;

    Database? db;
    try {
      db = sqlite3.open(cacheDbFile.path, mode: OpenMode.readOnly);
      final keyList = allKeys.toSet().toList();
      const chunkSize = 100;
      for (int i = 0; i < keyList.length; i += chunkSize) {
        final chunk = keyList.sublist(i, (i + chunkSize).clamp(0, keyList.length));
        if (chunk.isEmpty) continue;
        final placeholders = List.filled(chunk.length, '?').join(',');
        final sql = 'SELECT key, dir, name FROM cache WHERE key IN ($placeholders);';
        final rows = db.select(sql, chunk);
        for (final r in rows) {
          final k = r['key'] as String;
          final d = r['dir'] as String;
          final n = r['name'] as String;
          result[k] = (dir: d, name: n);
        }
      }
    } catch (_) {
      // Fail-safe: missing keys will fall back to network download
    } finally {
      try {
        db?.dispose();
      } catch (_) {}
    }
    return result;
  }

  /// Main conversion entry point.
  static Future<ConversionResult> convertComic({
    required String sourceKey,
    required String comicId,
    List<String>? selectedChapterIds,
    void Function(ConversionProgress)? onProgress,
    CancellationToken? cancellationToken,
    String? customDataPath,
    String? customCachePath,
    String? customLocalPath,
    ImageDecoderValidator? customDecoderValidator,
    Future<Res<ComicDetails>> Function(String cid)? customLoadComicInfo,
    Future<Res<List<String>>> Function(String cid, String? ep)? customLoadComicPages,
    Stream<ImageDownloadProgress> Function(String imageKey, String? sourceKey, String cid, String eid)? customDownloadImage,
    Stream<ImageDownloadProgress> Function(String coverKey, String sourceKey, String cid)? customLoadThumbnail,
  }) async {
    final validator = customDecoderValidator ?? imageDecoderValidator;

    // 1. Acquire atomic conversion lease
    if (!StorageResourceLeaseManager.tryAcquireConversionLease(sourceKey, comicId)) {
      return ConversionResult(
        success: false,
        comicId: comicId,
        sourceKey: sourceKey,
        comicTitle: comicId,
        chapterDetails: const [],
        totalCacheHits: 0,
        totalNetworkDownloads: 0,
        errorMessage: '无法获取漫画转换独占租约，该漫画当前可能正在转换或删除中',
      );
    }

    try {
      if (cancellationToken?.isCancelled == true) {
        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicId,
          chapterDetails: const [],
          totalCacheHits: 0,
          totalNetworkDownloads: 0,
          errorMessage: '转换任务已取消',
        );
      }

      // 2. Fetch authoritative ComicDetails
      onProgress?.call(
        const ConversionProgress(
          currentChapterIndex: 1,
          totalChapters: 1,
          chapterTitle: '正在准备...',
          currentPageIndex: 0,
          totalPagesInChapter: 0,
          cacheHitCount: 0,
          networkDownloadCount: 0,
          message: '正在准备漫画数据...',
        ),
      );

      ComicDetails? comicDetails;
      if (customLoadComicInfo != null) {
        final res = await customLoadComicInfo(comicId);
        if (res.error) {
          return ConversionResult(
            success: false,
            comicId: comicId,
            sourceKey: sourceKey,
            comicTitle: comicId,
            chapterDetails: const [],
            totalCacheHits: 0,
            totalNetworkDownloads: 0,
            errorMessage: '获取漫画信息失败: ${res.errorMessage}',
          );
        }
        comicDetails = res.data;
      } else {
        await ComicSourceManager().ensureInit();
        final source = ComicSource.find(sourceKey);
        if (source == null || source.loadComicInfo == null) {
          return ConversionResult(
            success: false,
            comicId: comicId,
            sourceKey: sourceKey,
            comicTitle: comicId,
            chapterDetails: const [],
            totalCacheHits: 0,
            totalNetworkDownloads: 0,
            errorMessage: '未找到漫画源扩展或该源不支持详情获取 ($sourceKey)',
          );
        }
        final res = await source.loadComicInfo!(comicId);
        if (res.error) {
          return ConversionResult(
            success: false,
            comicId: comicId,
            sourceKey: sourceKey,
            comicTitle: comicId,
            chapterDetails: const [],
            totalCacheHits: 0,
            totalNetworkDownloads: 0,
            errorMessage: '获取漫画信息失败: ${res.errorMessage}',
          );
        }
        comicDetails = res.data;
      }

      // Check cancellation after loadComicInfo
      if (cancellationToken?.isCancelled == true) {
        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicDetails.title,
          chapterDetails: const [],
          totalCacheHits: 0,
          totalNetworkDownloads: 0,
          errorMessage: '用户取消任务',
        );
      }

      // 3. Resolve paths
      String? dataPath = customDataPath;
      if (dataPath == null) {
        try {
          dataPath = App.dataPath;
        } catch (_) {}
      }
      String? cachePath = customCachePath;
      if (cachePath == null) {
        try {
          cachePath = App.cachePath;
        } catch (_) {}
      }

      final localPath = customLocalPath ??
          (LocalManager().path.isNotEmpty && Directory(LocalManager().path).existsSync()
              ? LocalManager().path
              : (customDataPath != null ? p.join(customDataPath, 'local') : LocalManager().path));

      final comicType = ComicType(sourceKey.hashCode);
      LocalComic? oldLocalComic;
      try {
        oldLocalComic = LocalManager().find(comicId, comicType);
      } catch (_) {}

      if (oldLocalComic == null && dataPath != null) {
        final localDbFile = File(p.join(dataPath, 'local.db'));
        if (localDbFile.existsSync()) {
          try {
            final db = sqlite3.open(localDbFile.path, mode: OpenMode.readOnly);
            final res = db.select(
              'SELECT * FROM comics WHERE id = ? AND comic_type = ?;',
              [comicId, comicType.value],
            );
            if (res.isNotEmpty) {
              oldLocalComic = LocalComic.fromRow(res.first);
            }
            db.dispose();
          } catch (_) {}
        }
      }

      final Directory baseDir;
      if (oldLocalComic != null) {
        baseDir = Directory(
          oldLocalComic.directory.contains('/') || oldLocalComic.directory.contains('\\')
              ? oldLocalComic.directory
              : p.join(localPath, oldLocalComic.directory),
        );
      } else {
        final dirName = findValidDirectoryName(localPath, comicDetails.title);
        baseDir = Directory(p.join(localPath, dirName));
      }
      if (!baseDir.existsSync()) {
        baseDir.createSync(recursive: true);
      }

      final taskId = 'commit_${sourceKey}_${comicId}_${DateTime.now().microsecondsSinceEpoch}';
      final stagingBaseDir = Directory(p.join(baseDir.path, '.staging_$taskId'));
      if (!stagingBaseDir.existsSync()) {
        stagingBaseDir.createSync(recursive: true);
      }

      // 4. Resolve chapters to convert
      final alreadyDownloaded = oldLocalComic?.downloadedChapters.toSet() ?? <String>{};
      final List<String> targetChapterIds;
      final Map<String, String> chapterTitles = {};

      final isSingleEpisode = comicDetails.chapters == null;
      if (!isSingleEpisode) {
        final allIds = comicDetails.chapters!.ids.toList();
        for (final id in allIds) {
          chapterTitles[id] = comicDetails.chapters![id] ?? id;
        }
        if (selectedChapterIds != null && selectedChapterIds.isNotEmpty) {
          targetChapterIds = allIds.where((id) => selectedChapterIds.contains(id)).toList();
        } else {
          targetChapterIds = allIds;
        }
      } else {
        targetChapterIds = const ['0'];
        chapterTitles['0'] = comicDetails.title;
      }

      onProgress?.call(
        ConversionProgress(
          currentChapterIndex: 1,
          totalChapters: targetChapterIds.length,
          chapterTitle: '正在准备...',
          currentPageIndex: 0,
          totalPagesInChapter: 0,
          cacheHitCount: 0,
          networkDownloadCount: 0,
          message: '正在准备章节数据...',
        ),
      );

      final chapterDetailsMap = <String, ChapterConversionDetail>{};
      final stagedChapters = <({
        String chapterId,
        String chapterTitle,
        String chapterDirName,
        Directory stagingDir,
        int hits,
        int downloads,
        int totalPages,
      })>[];

      int totalHits = 0;
      int totalDownloads = 0;

      // 5. Download and validate each chapter into stagingBaseDir
      for (int chIdx = 0; chIdx < targetChapterIds.length; chIdx++) {
        if (cancellationToken?.isCancelled == true) {
          break;
        }

        final chapterId = targetChapterIds[chIdx];
        final chapterTitle = chapterTitles[chapterId] ?? chapterId;

        // Skip if already in downloadedChapters
        if (alreadyDownloaded.contains(chapterId)) {
          chapterDetailsMap[chapterId] = ChapterConversionDetail(
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            totalPages: 0,
            cacheHits: 0,
            networkDownloads: 0,
            isSuccess: true,
            isSkipped: true,
          );
          continue;
        }

        final chapterDirName = isSingleEpisode ? 'single' : LocalManager.getChapterDirectoryName(chapterId);
        final stagingDir = Directory(p.join(stagingBaseDir.path, chapterDirName));
        if (stagingDir.existsSync()) {
          stagingDir.deleteSync(recursive: true);
        }
        stagingDir.createSync(recursive: true);

        // Fetch canonical page keys
        List<String> canonicalKeys;
        try {
          if (customLoadComicPages != null) {
            final res = await customLoadComicPages(comicId, isSingleEpisode ? null : chapterId);
            if (res.error) throw Exception(res.errorMessage);
            canonicalKeys = res.data;
          } else {
            final source = ComicSource.find(sourceKey);
            final res = await source!.loadComicPages!(comicId, isSingleEpisode ? null : chapterId);
            if (res.error) throw Exception(res.errorMessage);
            canonicalKeys = res.data;
          }
        } catch (e) {
          if (stagingDir.existsSync()) stagingDir.deleteSync(recursive: true);
          chapterDetailsMap[chapterId] = ChapterConversionDetail(
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            totalPages: 0,
            cacheHits: 0,
            networkDownloads: 0,
            isSuccess: false,
            errorMessage: '加载章节页面列表失败: $e',
          );
          continue;
        }

        // Check cancellation right after loadComicPages returns
        if (cancellationToken?.isCancelled == true) {
          if (stagingDir.existsSync()) stagingDir.deleteSync(recursive: true);
          chapterDetailsMap[chapterId] = ChapterConversionDetail(
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            totalPages: canonicalKeys.length,
            cacheHits: 0,
            networkDownloads: 0,
            isSuccess: false,
            errorMessage: '用户取消任务',
          );
          break;
        }

        if (canonicalKeys.isEmpty) {
          if (stagingDir.existsSync()) stagingDir.deleteSync(recursive: true);
          chapterDetailsMap[chapterId] = ChapterConversionDetail(
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            totalPages: 0,
            cacheHits: 0,
            networkDownloads: 0,
            isSuccess: false,
            errorMessage: '章节图片列表为空',
          );
          continue;
        }

        int chHits = 0;
        int chDownloads = 0;
        bool chapterFailed = false;
        String? chapterError;

        // Collect all candidate cache keys for this chapter
        final allCandidateKeys = <String>[];
        for (int pIdx = 0; pIdx < canonicalKeys.length; pIdx++) {
          final imageKey = canonicalKeys[pIdx];
          if (isSingleEpisode) {
            allCandidateKeys.add('$imageKey@$sourceKey@$comicId@0');
            allCandidateKeys.add('$imageKey@$sourceKey@$comicId@');
          } else {
            allCandidateKeys.add('$imageKey@$sourceKey@$comicId@$chapterId');
          }
        }

        // Batch query cache.db once for this chapter (released immediately in finally)
        final cachedEntries = (cachePath != null && dataPath != null)
            ? _batchQueryCacheDb(dataPath, allCandidateKeys)
            : const <String, ({String dir, String name})>{};

        // Report initial chapter progress (0/N)
        onProgress?.call(
          ConversionProgress(
            currentChapterIndex: chIdx + 1,
            totalChapters: targetChapterIds.length,
            chapterTitle: chapterTitle,
            currentPageIndex: 0,
            totalPagesInChapter: canonicalKeys.length,
            cacheHitCount: totalHits + chHits,
            networkDownloadCount: totalDownloads + chDownloads,
            message: '准备就绪: 0/${canonicalKeys.length} 页',
          ),
        );

        for (int pIdx = 0; pIdx < canonicalKeys.length; pIdx++) {
          if (cancellationToken?.isCancelled == true) {
            chapterFailed = true;
            chapterError = '用户取消任务';
            break;
          }

          final imageKey = canonicalKeys[pIdx];
          final eid = isSingleEpisode ? '' : chapterId;
          final List<String> candidateCacheKeys;
          if (isSingleEpisode) {
            // When explicitly confirmed single episode (chapters == null),
            // support both reader format ('@0') and historical download/conversion format ('@')
            candidateCacheKeys = [
              '$imageKey@$sourceKey@$comicId@0',
              '$imageKey@$sourceKey@$comicId@',
            ];
          } else {
            // For multi-chapter comics, strictly match chapterId (even if chapterId == '0')
            candidateCacheKeys = ['$imageKey@$sourceKey@$comicId@$chapterId'];
          }

          // Check if valid cache file exists from batch query
          File? validCacheFile;
          Uint8List? validCacheBytes;
          if (cachePath != null) {
            for (final candidateKey in candidateCacheKeys) {
              final entry = cachedEntries[candidateKey];
              if (entry != null) {
                final candidate = File(p.join(cachePath, 'cache', entry.dir, entry.name));
                try {
                  if (candidate.existsSync() && candidate.lengthSync() > 0) {
                    final bytes = await candidate.readAsBytes();
                    if (await validator(bytes)) {
                      validCacheFile = candidate;
                      validCacheBytes = bytes;
                      break;
                    }
                  }
                } catch (_) {
                  validCacheFile = null;
                  validCacheBytes = null;
                }
              }
            }
          }

          if (validCacheFile != null && validCacheBytes != null) {
            final ext = p.extension(validCacheFile.path).isNotEmpty
                ? p.extension(validCacheFile.path)
                : '.jpg';
            final dest = File(p.join(stagingDir.path, '$pIdx$ext'));
            await dest.writeAsBytes(validCacheBytes);
            chHits++;
          } else {
            try {
              Uint8List? downloadedBytes;
              if (customDownloadImage != null) {
                await for (final progress in customDownloadImage(imageKey, sourceKey, comicId, eid)) {
                  if (cancellationToken?.isCancelled == true) break;
                  if (progress.imageBytes != null) {
                    downloadedBytes = progress.imageBytes;
                    break;
                  }
                }
              } else {
                await for (final progress in ImageDownloader.loadComicImageUnwrapped(imageKey, sourceKey, comicId, eid)) {
                  if (cancellationToken?.isCancelled == true) break;
                  if (progress.imageBytes != null) {
                    downloadedBytes = progress.imageBytes;
                    break;
                  }
                }
              }

              if (downloadedBytes == null || downloadedBytes.isEmpty) {
                throw Exception('下载数据为空');
              }
              if (!await validator(downloadedBytes)) {
                throw Exception('下载数据图像解码校验失败（位图损坏或截断）');
              }

              final fileType = detectFileType(downloadedBytes);
              final dest = File(p.join(stagingDir.path, '$pIdx${fileType.ext}'));
              await dest.writeAsBytes(downloadedBytes);
              chDownloads++;
            } catch (e) {
              chapterFailed = true;
              chapterError = '第 ${pIdx + 1} 页获取失败: $e';
              break;
            }
          }

          // Report progress AFTER single page completes (monotonically increasing)
          onProgress?.call(
            ConversionProgress(
              currentChapterIndex: chIdx + 1,
              totalChapters: targetChapterIds.length,
              chapterTitle: chapterTitle,
              currentPageIndex: pIdx + 1,
              totalPagesInChapter: canonicalKeys.length,
              cacheHitCount: totalHits + chHits,
              networkDownloadCount: totalDownloads + chDownloads,
              message: '已处理第 ${chIdx + 1}/${targetChapterIds.length} 话 ($chapterTitle) - 第 ${pIdx + 1}/${canonicalKeys.length} 页',
            ),
          );

          await Future<void>.delayed(Duration.zero);
        }

        if (chapterFailed || cancellationToken?.isCancelled == true) {
          if (stagingDir.existsSync()) {
            stagingDir.deleteSync(recursive: true);
          }
          chapterDetailsMap[chapterId] = ChapterConversionDetail(
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            totalPages: canonicalKeys.length,
            cacheHits: chHits,
            networkDownloads: chDownloads,
            isSuccess: false,
            errorMessage: chapterError ?? '转换未完成已取消',
          );
        } else {
          totalHits += chHits;
          totalDownloads += chDownloads;
          stagedChapters.add((
            chapterId: chapterId,
            chapterTitle: chapterTitle,
            chapterDirName: chapterDirName,
            stagingDir: stagingDir,
            hits: chHits,
            downloads: chDownloads,
            totalPages: canonicalKeys.length,
          ));
        }
      }

      List<ChapterConversionDetail> buildOrderedChapterResults() {
        return targetChapterIds
            .map((id) =>
                chapterDetailsMap[id] ??
                ChapterConversionDetail(
                  chapterId: id,
                  chapterTitle: chapterTitles[id] ?? id,
                  totalPages: 0,
                  cacheHits: 0,
                  networkDownloads: 0,
                  isSuccess: false,
                  errorMessage: cancellationToken?.isCancelled == true ? '用户取消任务' : '未处理的章节',
                ))
            .toList();
      }

      // Check cancellation after chapter download loop
      if (cancellationToken?.isCancelled == true) {
        if (stagingBaseDir.existsSync()) {
          stagingBaseDir.deleteSync(recursive: true);
        }
        if (oldLocalComic == null && baseDir.existsSync() && baseDir.listSync().isEmpty) {
          baseDir.deleteSync(recursive: true);
        }
        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicDetails.title,
          chapterDetails: buildOrderedChapterResults(),
          totalCacheHits: totalHits,
          totalNetworkDownloads: totalDownloads,
          errorMessage: '用户取消任务',
        );
      }

      // Check 0 successful chapters: do NOT fetch cover, do NOT retain baseDir if empty
      if (stagedChapters.isEmpty) {
        if (stagingBaseDir.existsSync()) {
          stagingBaseDir.deleteSync(recursive: true);
        }
        if (oldLocalComic == null && baseDir.existsSync() && baseDir.listSync().isEmpty) {
          baseDir.deleteSync(recursive: true);
        }
        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicDetails.title,
          chapterDetails: buildOrderedChapterResults(),
          totalCacheHits: totalHits,
          totalNetworkDownloads: totalDownloads,
          errorMessage: '没有章节转换成功',
        );
      }

      // 6. Cover handling (Rule VI.1)
      String coverFileName = oldLocalComic?.cover ?? 'cover.jpg';
      String? coverStatusMessage;
      File? stagingCoverFile;

      final bool hasExistingLocalCover = oldLocalComic != null &&
          File(p.join(baseDir.path, oldLocalComic.cover)).existsSync() &&
          File(p.join(baseDir.path, oldLocalComic.cover)).lengthSync() > 0;

      if (hasExistingLocalCover) {
        coverFileName = oldLocalComic.cover;
        coverStatusMessage = '保留原本地封面';
      } else {
        bool coverSaved = false;

        // Try 1: Cache
        if (cachePath != null && dataPath != null) {
          final coverCacheKey = '${comicDetails.cover}@$sourceKey@$comicId';
          final cacheDbFile = File(p.join(dataPath, 'cache.db'));
          if (cacheDbFile.existsSync()) {
            try {
              final db = sqlite3.open(cacheDbFile.path, mode: OpenMode.readOnly);
              final rows = db.select('SELECT dir, name FROM cache WHERE key = ? LIMIT 1;', [coverCacheKey]);
              db.dispose();
              if (rows.isNotEmpty) {
                final dir = rows.first['dir'] as String;
                final name = rows.first['name'] as String;
                final candidate = File(p.join(cachePath, 'cache', dir, name));
                if (candidate.existsSync() && candidate.lengthSync() > 0) {
                  final bytes = await candidate.readAsBytes();
                  if (await validator(bytes)) {
                    final ext = p.extension(candidate.path).isNotEmpty ? p.extension(candidate.path) : '.jpg';
                    final target = File(p.join(stagingBaseDir.path, 'cover$ext'));
                    await target.writeAsBytes(bytes);
                    stagingCoverFile = target;
                    coverFileName = 'cover$ext';
                    coverSaved = true;
                    coverStatusMessage = '从在线缓存复用封面';
                  }
                }
              }
            } catch (_) {}
          }
        }

        // Try 2: Network thumbnail load
        if (!coverSaved && cancellationToken?.isCancelled != true) {
          try {
            final stream = customLoadThumbnail != null
                ? customLoadThumbnail(comicDetails.cover, sourceKey, comicId)
                : ImageDownloader.loadThumbnail(comicDetails.cover, sourceKey, comicId);
            await for (final progress in stream) {
              if (cancellationToken?.isCancelled == true) break;
              if (progress.imageBytes != null && await validator(progress.imageBytes!)) {
                final ext = detectFileType(progress.imageBytes!).ext;
                final target = File(p.join(stagingBaseDir.path, 'cover$ext'));
                await target.writeAsBytes(progress.imageBytes!);
                stagingCoverFile = target;
                coverFileName = 'cover$ext';
                coverSaved = true;
                coverStatusMessage = '从网络拉取封面成功';
                break;
              }
            }
          } catch (_) {}
        }

        // Try 3: Degradation rule - use page 0 of first successful staged chapter
        if (!coverSaved && stagedChapters.isNotEmpty) {
          final firstStaged = stagedChapters.first;
          File? page0File;
          if (firstStaged.stagingDir.existsSync()) {
            for (final f in firstStaged.stagingDir.listSync()) {
              if (f is File) {
                final base = p.basenameWithoutExtension(f.path);
                if (base == '0') {
                  page0File = f;
                  break;
                }
              }
            }
          }

          if (page0File != null && page0File.existsSync()) {
            final ext = p.extension(page0File.path).isNotEmpty ? p.extension(page0File.path) : '.jpg';
            final target = File(p.join(stagingBaseDir.path, 'cover$ext'));
            await page0File.copy(target.path);
            stagingCoverFile = target;
            coverFileName = 'cover$ext';
            coverSaved = true;
            coverStatusMessage = '封面获取失败，已使用正文首页作为本地封面';
          }
        }
      }

      // Check cancellation before formal commit
      if (cancellationToken?.isCancelled == true) {
        if (stagingBaseDir.existsSync()) {
          stagingBaseDir.deleteSync(recursive: true);
        }
        if (oldLocalComic == null && baseDir.existsSync() && baseDir.listSync().isEmpty) {
          baseDir.deleteSync(recursive: true);
        }
        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicDetails.title,
          chapterDetails: buildOrderedChapterResults(),
          totalCacheHits: totalHits,
          totalNetworkDownloads: totalDownloads,
          errorMessage: '用户取消任务',
        );
      }

      // 7. Initialize WAL Manifest (Status: preparing)
      final newlySuccessfulIds = stagedChapters.map((c) => c.chapterId).toList();
      final finalDownloaded = <String>{...alreadyDownloaded, ...newlySuccessfulIds}.toList();
      final tags = comicDetails.tags.entries.expand((e) => e.value.map((v) => "${e.key}:$v")).toList();

      final manifestChapters = <ChapterCommitEntry>[];
      final manifestSingleFiles = <SingleEpisodeFileCommitEntry>[];

      // Batch compute fingerprints in single background isolate to avoid UI freeze
      final filesToFingerprint = <String>[];
      if (isSingleEpisode && stagedChapters.isNotEmpty) {
        final singleStagingDir = stagedChapters.first.stagingDir;
        if (singleStagingDir.existsSync()) {
          for (final entity in singleStagingDir.listSync()) {
            if (entity is File) {
              filesToFingerprint.add(entity.path);
            }
          }
        }
      }
      File? targetCoverFile;
      if (stagingCoverFile != null && stagingCoverFile.existsSync()) {
        filesToFingerprint.add(stagingCoverFile.path);
        final potentialTarget = File(p.join(baseDir.path, coverFileName));
        if (potentialTarget.existsSync()) {
          filesToFingerprint.add(potentialTarget.path);
          targetCoverFile = potentialTarget;
        }
      }

      final batchFingerprints = filesToFingerprint.isNotEmpty
          ? await computeFileFingerprintsBatch(filesToFingerprint)
          : const <String, String?>{};

      if (!isSingleEpisode) {
        for (final ch in stagedChapters) {
          final finalTargetPath = p.join(baseDir.path, ch.chapterDirName);
          final finalTargetDir = Directory(finalTargetPath);
          String? backupPath;
          if (finalTargetDir.existsSync() && finalTargetDir.listSync().isNotEmpty) {
            backupPath = p.join(baseDir.path, '.backup_${taskId}_${ch.chapterDirName}');
          }

          // Write task attribution marker in staging dir before rename
          _writeTaskMarker(ch.stagingDir, taskId, sourceKey, comicId, ch.chapterId);

          manifestChapters.add(
            ChapterCommitEntry(
              chapterId: ch.chapterId,
              chapterTitle: ch.chapterTitle,
              chapterDirName: ch.chapterDirName,
              stagingPath: ch.stagingDir.path,
              finalTargetPath: finalTargetPath,
              backupPath: backupPath,
              status: 'staged',
            ),
          );
        }
      } else {
        final singleStagingDir = stagedChapters.first.stagingDir;
        for (final entity in singleStagingDir.listSync()) {
          if (entity is File) {
            final fileName = p.basename(entity.path);
            final targetPath = p.join(baseDir.path, fileName);
            final targetFile = File(targetPath);
            String? backupPath;
            if (targetFile.existsSync()) {
              backupPath = p.join(baseDir.path, '.backup_${taskId}_$fileName');
            }
            manifestSingleFiles.add(
              SingleEpisodeFileCommitEntry(
                fileName: fileName,
                stagingPath: entity.path,
                targetPath: targetPath,
                backupPath: backupPath,
                status: 'staged',
                fileSize: entity.lengthSync(),
                fingerprint: batchFingerprints[entity.path] ?? computeFileFingerprint(File(entity.path)),
              ),
            );
          }
        }
      }

      String? coverBackupPath;
      String? coverFingerprint;
      String? coverBackupFingerprint;
      String coverRollbackAction = 'none';
      String coverStatus = 'none';

      if (stagingCoverFile != null && stagingCoverFile.existsSync()) {
        final targetCover = targetCoverFile ?? File(p.join(baseDir.path, coverFileName));
        coverFingerprint = batchFingerprints[stagingCoverFile.path] ?? computeFileFingerprint(stagingCoverFile);
        if (targetCover.existsSync()) {
          coverRollbackAction = 'replace';
          coverStatus = 'staged';
          coverBackupPath = p.join(baseDir.path, '.backup_${taskId}_$coverFileName');
          coverBackupFingerprint = batchFingerprints[targetCover.path] ?? computeFileFingerprint(targetCover);
        } else {
          coverRollbackAction = 'create';
          coverStatus = 'staged';
        }
      } else {
        coverRollbackAction = 'none';
        coverStatus = 'none';
      }

      final manifest = ConversionCommitManifest(
        taskId: taskId,
        sourceKey: sourceKey,
        comicId: comicId,
        comicTitle: comicDetails.title,
        comicSubtitle: comicDetails.subTitle,
        baseDir: baseDir.path,
        isSingleEpisode: isSingleEpisode,
        status: 'preparing',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        downloadedChapters: finalDownloaded,
        tags: tags,
        comicTypeValue: comicType.value,
        chaptersJson: comicDetails.chapters?.toJson(),
        chapters: manifestChapters,
        singleEpisodeFiles: manifestSingleFiles,
        coverFileName: coverFileName,
        coverBackupPath: coverBackupPath,
        coverRollbackAction: coverRollbackAction,
        coverStatus: coverStatus,
        coverFingerprint: coverFingerprint,
        coverBackupFingerprint: coverBackupFingerprint,
      );

      final manifestDirDataPath = dataPath ?? App.dataPath;
      onProgress?.call(
        ConversionProgress(
          currentChapterIndex: targetChapterIds.length,
          totalChapters: targetChapterIds.length,
          chapterTitle: '正在入库...',
          currentPageIndex: 0,
          totalPagesInChapter: 0,
          cacheHitCount: totalHits,
          networkDownloadCount: totalDownloads,
          message: '正在提交本地漫画数据...',
        ),
      );
      await _writeManifest(manifest, manifestDirDataPath);

      if (testConversionPauseHook != null) {
        await testConversionPauseHook!('after_preparing_manifest', manifest);
      }

      // 8. Execute Atomic File Commits with WAL ordering
      if (!isSingleEpisode) {
        for (final chEntry in manifest.chapters) {
          // Backup non-empty existing directory
          if (chEntry.backupPath != null) {
            final targetDir = Directory(chEntry.finalTargetPath);
            if (targetDir.existsSync()) {
              final backupDir = Directory(chEntry.backupPath!);
              if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);
              targetDir.renameSync(chEntry.backupPath!);
              chEntry.status = 'backed_up';
              manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
              await _writeManifest(manifest, manifestDirDataPath);
            }
          } else {
            final targetDir = Directory(chEntry.finalTargetPath);
            if (targetDir.existsSync() && targetDir.listSync().isEmpty) {
              targetDir.deleteSync();
            }
          }

          // Move staged directory to finalTargetPath
          final stagingDir = Directory(chEntry.stagingPath);
          stagingDir.renameSync(chEntry.finalTargetPath);
          chEntry.status = 'renamed';
          manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
          await _writeManifest(manifest, manifestDirDataPath);
        }
      } else {
        for (final fEntry in manifest.singleEpisodeFiles) {
          // Backup existing target file
          if (fEntry.backupPath != null) {
            final targetFile = File(fEntry.targetPath);
            if (targetFile.existsSync()) {
              final backupFile = File(fEntry.backupPath!);
              if (backupFile.existsSync()) backupFile.deleteSync();
              targetFile.renameSync(fEntry.backupPath!);
              fEntry.status = 'backed_up';
              manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
              await _writeManifest(manifest, manifestDirDataPath);
            }
          }

          // Move staged file to targetPath
          final stagingFile = File(fEntry.stagingPath);
          stagingFile.renameSync(fEntry.targetPath);
          fEntry.status = 'renamed';
          manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
          await _writeManifest(manifest, manifestDirDataPath);
        }
      }

      // Commit cover
      if (manifest.coverRollbackAction == 'create') {
        if (stagingCoverFile != null && stagingCoverFile.existsSync()) {
          final targetCover = File(p.join(baseDir.path, manifest.coverFileName!));
          if (targetCover.existsSync()) {
            targetCover.deleteSync();
          }
          stagingCoverFile.renameSync(targetCover.path);
          if (targetCover.existsSync() && verifyFileFingerprint(targetCover, manifest.coverFingerprint)) {
            manifest.coverStatus = 'created';
            manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
            await _writeManifest(manifest, manifestDirDataPath);
          }
        }
      } else if (manifest.coverRollbackAction == 'replace') {
        if (stagingCoverFile != null && stagingCoverFile.existsSync()) {
          final targetCover = File(p.join(baseDir.path, manifest.coverFileName!));
          final backupCover = File(manifest.coverBackupPath!);
          // Step 1: backup original cover
          if (targetCover.existsSync()) {
            if (backupCover.existsSync()) backupCover.deleteSync();
            targetCover.renameSync(backupCover.path);
            if (backupCover.existsSync() && verifyFileFingerprint(backupCover, manifest.coverBackupFingerprint)) {
              manifest.coverStatus = 'backed_up';
              manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
              await _writeManifest(manifest, manifestDirDataPath);
            }
          }
          // Step 2: rename new cover to target
          stagingCoverFile.renameSync(targetCover.path);
          if (targetCover.existsSync() && verifyFileFingerprint(targetCover, manifest.coverFingerprint)) {
            manifest.coverStatus = 'replaced';
            manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
            await _writeManifest(manifest, manifestDirDataPath);
          }
        }
      }

      // Cleanup empty staging base dir
      if (stagingBaseDir.existsSync()) {
        try {
          stagingBaseDir.deleteSync(recursive: true);
        } catch (_) {}
      }

      // 9. Update Manifest Status to files_committed
      manifest.status = 'files_committed';
      manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
      await _writeManifest(manifest, manifestDirDataPath);

      // 10. Update local.db via official LocalManager interface
      final updatedComic = manifest.toLocalComic(
        forAdd: true,
        alreadyInDb: oldLocalComic?.downloadedChapters,
      );
      bool dbSuccess = false;
      String? dbError;
      try {
        await LocalManager().add(updatedComic);
        dbSuccess = true;
      } catch (e) {
        dbError = e.toString();
      }

      if (!dbSuccess) {
        // Rollback all file changes safely
        manifest.status = 'rolling_back';
        manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
        try {
          await _writeManifest(manifest, manifestDirDataPath);
        } catch (e) {
          print('[StorageCacheConversionService] Failed to persist rolling_back manifest: $e');
          return ConversionResult(
            success: false,
            comicId: comicId,
            sourceKey: sourceKey,
            comicTitle: comicDetails.title,
            chapterDetails: buildOrderedChapterResults(),
            totalCacheHits: totalHits,
            totalNetworkDownloads: totalDownloads,
            errorMessage: '进入回滚状态失败，无法持久化回滚清单: $e',
          );
        }

        final rollbackOk = await _rollbackManifest(manifest, dataPath: manifestDirDataPath);
        if (rollbackOk) {
          _deleteManifest(taskId, manifestDirDataPath);
        } else {
          print('[StorageCacheConversionService] Rollback incomplete for $taskId, preserving manifest and backups for future recovery.');
        }

        return ConversionResult(
          success: false,
          comicId: comicId,
          sourceKey: sourceKey,
          comicTitle: comicDetails.title,
          chapterDetails: buildOrderedChapterResults(),
          totalCacheHits: totalHits,
          totalNetworkDownloads: totalDownloads,
          errorMessage: '写入本地数据库失败: $dbError',
        );
      }

      // 11. Success! Cleanup backups, markers, and manifest
      _cleanupBackupsAndMarkers(manifest);
      _deleteManifest(taskId, manifestDirDataPath);

      for (final ch in stagedChapters) {
        chapterDetailsMap[ch.chapterId] = ChapterConversionDetail(
          chapterId: ch.chapterId,
          chapterTitle: ch.chapterTitle,
          totalPages: ch.totalPages,
          cacheHits: ch.hits,
          networkDownloads: ch.downloads,
          isSuccess: true,
        );
      }

      return ConversionResult(
        success: true,
        comicId: comicId,
        sourceKey: sourceKey,
        comicTitle: comicDetails.title,
        targetDirectory: baseDir.path,
        chapterDetails: buildOrderedChapterResults(),
        totalCacheHits: totalHits,
        totalNetworkDownloads: totalDownloads,
        coverStatusMessage: coverStatusMessage,
      );
    } finally {
      // 12. Always release atomic conversion lease
      StorageResourceLeaseManager.releaseConversionLease(sourceKey, comicId);
    }
  }

  // ===========================================================================
  // Task Marker & Manifest Helpers
  // ===========================================================================

  static void _writeTaskMarker(Directory dir, String taskId, String sourceKey, String comicId, String chapterId) {
    try {
      final markerFile = File(p.join(dir.path, _kTaskMarkerFileName));
      markerFile.writeAsStringSync(
        jsonEncode({
          'taskId': taskId,
          'sourceKey': sourceKey,
          'comicId': comicId,
          'chapterId': chapterId,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  static bool _verifyTaskMarker(Directory dir, String taskId) {
    try {
      final markerFile = File(p.join(dir.path, _kTaskMarkerFileName));
      if (!markerFile.existsSync()) return false;
      final content = markerFile.readAsStringSync();
      final data = jsonDecode(content);
      return data is Map && data['taskId'] == taskId;
    } catch (_) {
      return false;
    }
  }

  static void _removeTaskMarker(Directory dir) {
    try {
      final markerFile = File(p.join(dir.path, _kTaskMarkerFileName));
      if (markerFile.existsSync()) markerFile.deleteSync();
    } catch (_) {}
  }

  static Future<void> _writeManifest(ConversionCommitManifest manifest, String dataPath) async {
    if (testManifestWriteHook != null) {
      await testManifestWriteHook!(manifest, dataPath);
    }
    final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'));
    if (!commitsDir.existsSync()) {
      commitsDir.createSync(recursive: true);
    }
    final tmpFile = File(p.join(commitsDir.path, '${manifest.taskId}_${DateTime.now().microsecondsSinceEpoch}.tmp'));
    tmpFile.writeAsStringSync(jsonEncode(manifest.toJson()), flush: true);
    final targetFile = File(p.join(commitsDir.path, '${manifest.taskId}.json'));
    tmpFile.renameSync(targetFile.path);
  }

  static void _deleteManifest(String taskId, String dataPath) {
    try {
      final targetFile = File(p.join(dataPath, '.stage3b_commits', '$taskId.json'));
      if (targetFile.existsSync()) {
        targetFile.deleteSync();
      }
    } catch (_) {}
  }

  static bool _verifyPhysicalFiles(ConversionCommitManifest manifest) {
    if (manifest.isSingleEpisode) {
      if (manifest.singleEpisodeFiles.isEmpty) return false;
      for (final f in manifest.singleEpisodeFiles) {
        final file = File(f.targetPath);
        if (!file.existsSync() || file.lengthSync() == 0) return false;
      }
      return true;
    } else {
      if (manifest.chapters.isEmpty) return false;
      for (final ch in manifest.chapters) {
        final dir = Directory(ch.finalTargetPath);
        if (!dir.existsSync() || dir.listSync().isEmpty) return false;
      }
      return true;
    }
  }

  static void _cleanupBackupsAndMarkers(ConversionCommitManifest manifest) {
    if (manifest.isSingleEpisode) {
      for (final f in manifest.singleEpisodeFiles) {
        if (f.backupPath != null) {
          try {
            final bFile = File(f.backupPath!);
            if (bFile.existsSync()) bFile.deleteSync();
          } catch (_) {}
        }
      }
    } else {
      for (final ch in manifest.chapters) {
        _removeTaskMarker(Directory(ch.finalTargetPath));
        if (ch.backupPath != null) {
          try {
            final bDir = Directory(ch.backupPath!);
            if (bDir.existsSync()) bDir.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    }
    if (manifest.coverBackupPath != null) {
      try {
        final cFile = File(manifest.coverBackupPath!);
        if (cFile.existsSync()) cFile.deleteSync();
      } catch (_) {}
    }
  }

  /// Optional hook for simulating file operation failures in tests.
  static void Function(String operation, String path)? testRollbackHook;

  /// Optional hook for pausing conversion execution at specific checkpoints in tests.
  static Future<void> Function(String stage, ConversionCommitManifest manifest)? testConversionPauseHook;

  /// Optional hook for injecting modified content during manifest reads in tests.
  static String Function(String path, String originalContent, int readCount)? testManifestReadHook;

  /// Optional hook for simulating manifest write failures in tests.
  @visibleForTesting
  static Future<void> Function(ConversionCommitManifest manifest, String dataPath)? testManifestWriteHook;

  /// Computes SHA-256 fingerprint for a physical file.
  static String? computeFileFingerprint(File file) {
    try {
      if (!file.existsSync()) return null;
      final bytes = file.readAsBytesSync();
      return sha256.convert(bytes).toString();
    } catch (_) {
      return null;
    }
  }

  /// Batch calculates SHA-256 fingerprints for a list of file paths.
  /// Runs inside a single Isolate.run to avoid blocking the main UI thread.
  /// Fail-closed per file: missing or unreadable files return null.
  /// If the entire isolate fails, returns a map with null for all files.
  static Future<Map<String, String?>> computeFileFingerprintsBatch(List<String> filePaths) async {
    if (filePaths.isEmpty) return const {};
    try {
      return await Isolate.run(() {
        final resultMap = <String, String?>{};
        for (final path in filePaths) {
          try {
            final file = File(path);
            if (!file.existsSync()) {
              resultMap[path] = null;
              continue;
            }
            final bytes = file.readAsBytesSync();
            resultMap[path] = sha256.convert(bytes).toString();
          } catch (_) {
            resultMap[path] = null;
          }
        }
        return resultMap;
      });
    } catch (_) {
      return {for (final path in filePaths) path: null};
    }
  }

  /// Verifies whether a physical file matches the expected SHA-256 fingerprint.
  /// Fail-closed: returns false if file does not exist, or expectedFingerprint is null/empty.
  static bool verifyFileFingerprint(File file, String? expectedFingerprint) {
    if (expectedFingerprint == null || expectedFingerprint.isEmpty) {
      return false;
    }
    final actual = computeFileFingerprint(file);
    return actual != null && actual == expectedFingerprint;
  }

  static bool _rollbackCover(
    ConversionCommitManifest manifest, {
    required void Function() onProgressChanged,
  }) {
    if (manifest.coverRollbackAction == 'none' || manifest.coverFileName == null) {
      return true;
    }

    if (manifest.coverRollbackAction == 'unknown') {
      print('[StorageCacheConversionService] Cover rollback action is unknown for ${manifest.coverFileName}, fail-closed.');
      return false;
    }

    final targetCover = File(p.join(manifest.baseDir, manifest.coverFileName!));
    final targetExists = targetCover.existsSync();

    if (manifest.coverRollbackAction == 'create') {
      if (manifest.coverStatus == 'deleted') {
        if (targetExists) {
          print('[StorageCacheConversionService] Target cover ${targetCover.path} exists despite status being deleted, fail-closed.');
          return false;
        }
        return true;
      }

      if (!targetExists) {
        if (manifest.coverStatus != 'deleted') {
          manifest.coverStatus = 'deleted';
          onProgressChanged();
        }
        return true;
      }

      if (verifyFileFingerprint(targetCover, manifest.coverFingerprint)) {
        try {
          testRollbackHook?.call('delete_cover_target', targetCover.path);
          targetCover.deleteSync();
          manifest.coverStatus = 'deleted';
          onProgressChanged();
          return true;
        } catch (e) {
          print('[StorageCacheConversionService] Failed to delete target cover during create rollback: $e');
          return false;
        }
      } else {
        print('[StorageCacheConversionService] Target cover ${targetCover.path} fingerprint mismatch or missing, cannot confirm attribution. Preserving.');
        return false;
      }
    } else if (manifest.coverRollbackAction == 'replace') {
      if (manifest.coverBackupPath == null) {
        print('[StorageCacheConversionService] Replace cover rollback missing coverBackupPath, fail-closed.');
        return false;
      }
      final backupCover = File(manifest.coverBackupPath!);
      final backupExists = backupCover.existsSync();

      if (manifest.coverStatus == 'restored') {
        if (targetExists &&
            !backupExists &&
            (manifest.coverBackupFingerprint == null ||
                verifyFileFingerprint(targetCover, manifest.coverBackupFingerprint))) {
          return true;
        }
        print('[StorageCacheConversionService] Cover status is restored but verification failed (targetExists=$targetExists, backupExists=$backupExists), fail-closed.');
        return false;
      }

      // staged where backup rename hasn't happened yet
      if (manifest.coverStatus == 'staged' && !backupExists) {
        if (targetExists &&
            (manifest.coverBackupFingerprint == null ||
                verifyFileFingerprint(targetCover, manifest.coverBackupFingerprint))) {
          manifest.coverStatus = 'restored';
          onProgressChanged();
          return true;
        } else {
          print('[StorageCacheConversionService] staged replace cover missing backup and target fingerprint mismatch, fail-closed.');
          return false;
        }
      }

      // Backup already restored or rename never happened, but status not updated to restored
      if (!backupExists &&
          targetExists &&
          (manifest.coverBackupFingerprint != null &&
              verifyFileFingerprint(targetCover, manifest.coverBackupFingerprint))) {
        manifest.coverStatus = 'restored';
        onProgressChanged();
        return true;
      }

      // backup must exist
      if (!backupExists) {
        print('[StorageCacheConversionService] Cover backup missing: ${backupCover.path}, fail-closed.');
        return false;
      }
      // If coverBackupFingerprint is specified, backup must match
      if (manifest.coverBackupFingerprint != null &&
          !verifyFileFingerprint(backupCover, manifest.coverBackupFingerprint)) {
        print('[StorageCacheConversionService] Cover backup fingerprint mismatch (${backupCover.path}), fail-closed.');
        return false;
      }

      // backup exists and matches (or coverBackupFingerprint is null).
      // Check target:
      if (targetExists) {
        if (manifest.coverBackupFingerprint != null &&
            verifyFileFingerprint(targetCover, manifest.coverBackupFingerprint)) {
          // Target already has original cover! Delete redundant backup.
          try {
            backupCover.deleteSync();
            manifest.coverStatus = 'restored';
            onProgressChanged();
            return true;
          } catch (e) {
            print('[StorageCacheConversionService] Failed to clean backup cover when target already restored: $e');
            return false;
          }
        } else if (verifyFileFingerprint(targetCover, manifest.coverFingerprint)) {
          // Target matches new cover: delete it before restoring backup
          try {
            testRollbackHook?.call('delete_cover_target', targetCover.path);
            targetCover.deleteSync();
          } catch (e) {
            print('[StorageCacheConversionService] Failed to delete target cover before restoring backup: $e');
            return false;
          }
        } else {
          // Target matches neither: fail-closed!
          print('[StorageCacheConversionService] Target cover ${targetCover.path} fingerprint mismatch with both new and backup fingerprints. Preserving.');
          return false;
        }
      }

      // Now targetCover does NOT exist, backupCover exists: restore it!
      try {
        testRollbackHook?.call('rename_cover_backup', backupCover.path);
        backupCover.renameSync(targetCover.path);
        if (targetCover.existsSync() &&
            (manifest.coverBackupFingerprint == null ||
                verifyFileFingerprint(targetCover, manifest.coverBackupFingerprint))) {
          manifest.coverStatus = 'restored';
          onProgressChanged();
          return true;
        } else {
          print('[StorageCacheConversionService] Restored cover target verification failed.');
          return false;
        }
      } catch (e) {
        print('[StorageCacheConversionService] Failed to rename cover backup during rollback: $e');
        return false;
      }
    }

    return false;
  }

  static Future<bool> _rollbackManifest(
    ConversionCommitManifest manifest, {
    String? dataPath,
  }) async {
    bool allSucceeded = true;
    bool progressChanged = false;

    if (manifest.isSingleEpisode) {
      for (final f in manifest.singleEpisodeFiles) {
        final targetFile = File(f.targetPath);
        final backupFile = f.backupPath != null ? File(f.backupPath!) : null;
        final backupExists = backupFile != null && backupFile.existsSync();
        final targetExists = targetFile.existsSync();

        if (f.status == 'restored') {
          // Already verified restored in previous partial rollback
          if (!targetExists) {
            allSucceeded = false;
          }
          continue;
        }

        if (f.status == 'deleted') {
          // Already verified deleted in previous partial rollback
          if (targetExists) {
            allSucceeded = false;
          }
          continue;
        }

        if (f.status == 'renamed') {
          if (f.backupPath != null) {
            if (backupExists) {
              if (targetExists) {
                // Must verify fingerprint before deleting target!
                if (verifyFileFingerprint(targetFile, f.fingerprint)) {
                  try {
                    testRollbackHook?.call('delete_target_file', targetFile.path);
                    targetFile.deleteSync();
                  } catch (e) {
                    print('[StorageCacheConversionService] Failed to delete target file during rollback: ${targetFile.path}, error: $e');
                    allSucceeded = false;
                    continue;
                  }
                } else {
                  print('[StorageCacheConversionService] Single episode target file ${targetFile.path} fingerprint mismatch or missing, cannot confirm attribution. Preserving both files.');
                  allSucceeded = false;
                  continue;
                }
              }
              try {
                testRollbackHook?.call('rename_backup_file', backupFile.path);
                backupFile.renameSync(f.targetPath);
                f.status = 'restored';
                progressChanged = true;
              } catch (e) {
                print('[StorageCacheConversionService] Failed to restore backup file during rollback: ${backupFile.path}, error: $e');
                allSucceeded = false;
                continue;
              }
            } else {
              // Backup does NOT exist
              if (!targetExists) {
                print('[StorageCacheConversionService] Single episode file missing both backup and target: ${f.targetPath}');
                allSucceeded = false;
                continue;
              } else {
                print('[StorageCacheConversionService] Single episode file backup missing while status is renamed: ${f.targetPath}. Preserving target.');
                allSucceeded = false;
                continue;
              }
            }
          } else {
            // Newly created file (no backupPath)
            if (targetExists) {
              if (verifyFileFingerprint(targetFile, f.fingerprint)) {
                try {
                  testRollbackHook?.call('delete_target_file', targetFile.path);
                  targetFile.deleteSync();
                  f.status = 'deleted';
                  progressChanged = true;
                } catch (e) {
                  print('[StorageCacheConversionService] Failed to delete target file during rollback: ${targetFile.path}, error: $e');
                  allSucceeded = false;
                  continue;
                }
              } else {
                print('[StorageCacheConversionService] Newly created single episode target file ${targetFile.path} fingerprint mismatch or missing, preserving target.');
                allSucceeded = false;
                continue;
              }
            } else {
              f.status = 'deleted';
              progressChanged = true;
            }
          }
        } else if (f.status == 'backed_up') {
          if (backupExists) {
            if (!targetExists) {
              try {
                testRollbackHook?.call('rename_backup_file', backupFile.path);
                backupFile.renameSync(f.targetPath);
                f.status = 'restored';
                progressChanged = true;
              } catch (e) {
                print('[StorageCacheConversionService] Failed to restore backed_up file during rollback: ${backupFile.path}, error: $e');
                allSucceeded = false;
                continue;
              }
            } else {
              print('[StorageCacheConversionService] Target file ${f.targetPath} already exists while restoring backed_up file, preserving target.');
              allSucceeded = false;
              continue;
            }
          } else {
            print('[StorageCacheConversionService] Single episode file backed_up entry missing backup: ${f.backupPath}');
            allSucceeded = false;
            continue;
          }
        } else if (f.status == 'staged') {
          try {
            final staging = File(f.stagingPath);
            if (staging.existsSync()) staging.deleteSync();
          } catch (e) {
            print('[StorageCacheConversionService] Failed to delete staging file during rollback: ${f.stagingPath}, error: $e');
            allSucceeded = false;
          }
        }
      }
    } else {
      for (final ch in manifest.chapters) {
        final targetDir = Directory(ch.finalTargetPath);
        final backupDir = ch.backupPath != null ? Directory(ch.backupPath!) : null;
        final backupExists = backupDir != null && backupDir.existsSync();
        final targetExists = targetDir.existsSync();

        if (ch.status == 'restored') {
          // Already verified restored in previous partial rollback
          if (!targetExists || _verifyTaskMarker(targetDir, manifest.taskId)) {
            allSucceeded = false;
          }
          continue;
        }

        if (ch.status == 'deleted') {
          // Already verified deleted in previous partial rollback
          if (targetExists) {
            allSucceeded = false;
          }
          continue;
        }

        if (ch.status == 'renamed') {
          if (ch.backupPath != null) {
            if (backupExists) {
              if (targetExists) {
                if (_verifyTaskMarker(targetDir, manifest.taskId)) {
                  try {
                    testRollbackHook?.call('delete_target', targetDir.path);
                    targetDir.deleteSync(recursive: true);
                  } catch (e) {
                    print('[StorageCacheConversionService] Failed to delete target directory during rollback: ${targetDir.path}, error: $e');
                    allSucceeded = false;
                    continue;
                  }
                  try {
                    testRollbackHook?.call('rename_backup', backupDir.path);
                    backupDir.renameSync(ch.finalTargetPath);
                    ch.status = 'restored';
                    progressChanged = true;
                  } catch (e) {
                    print('[StorageCacheConversionService] Failed to restore backup directory during rollback: ${backupDir.path}, error: $e');
                    allSucceeded = false;
                    continue;
                  }
                } else {
                  print('[StorageCacheConversionService] Target directory ${ch.finalTargetPath} does not have matching task marker for ${manifest.taskId}, preserving and keeping backup.');
                  allSucceeded = false;
                  continue;
                }
              } else {
                try {
                  testRollbackHook?.call('rename_backup', backupDir.path);
                  backupDir.renameSync(ch.finalTargetPath);
                  ch.status = 'restored';
                  progressChanged = true;
                } catch (e) {
                  print('[StorageCacheConversionService] Failed to restore backup directory during rollback: ${backupDir.path}, error: $e');
                  allSucceeded = false;
                  continue;
                }
              }
            } else {
              // Backup does NOT exist!
              if (!targetExists) {
                print('[StorageCacheConversionService] Chapter ${ch.chapterId} missing both backup and target directory.');
                allSucceeded = false;
                continue;
              } else {
                if (_verifyTaskMarker(targetDir, manifest.taskId)) {
                  print('[StorageCacheConversionService] Chapter ${ch.chapterId} backup lost while target still has task marker. Preserving.');
                } else {
                  print('[StorageCacheConversionService] Chapter ${ch.chapterId} backup missing and status unconfirmed. Preserving target.');
                }
                allSucceeded = false;
                continue;
              }
            }
          } else {
            // Newly created directory (no backupPath)
            if (targetExists) {
              if (_verifyTaskMarker(targetDir, manifest.taskId)) {
                try {
                  testRollbackHook?.call('delete_target', targetDir.path);
                  targetDir.deleteSync(recursive: true);
                  ch.status = 'deleted';
                  progressChanged = true;
                } catch (e) {
                  print('[StorageCacheConversionService] Failed to delete target directory during rollback: ${targetDir.path}, error: $e');
                  allSucceeded = false;
                  continue;
                }
              } else {
                print('[StorageCacheConversionService] Target directory ${ch.finalTargetPath} does not have matching task marker for ${manifest.taskId}, preserving.');
                allSucceeded = false;
                continue;
              }
            } else {
              ch.status = 'deleted';
              progressChanged = true;
            }
          }
        } else if (ch.status == 'backed_up') {
          if (backupExists) {
            if (!targetExists) {
              try {
                testRollbackHook?.call('rename_backup', backupDir.path);
                backupDir.renameSync(ch.finalTargetPath);
                ch.status = 'restored';
                progressChanged = true;
              } catch (e) {
                print('[StorageCacheConversionService] Failed to restore backed_up directory during rollback: ${backupDir.path}, error: $e');
                allSucceeded = false;
                continue;
              }
            } else {
              print('[StorageCacheConversionService] Target directory ${ch.finalTargetPath} already exists while restoring backed_up chapter, preserving.');
              allSucceeded = false;
              continue;
            }
          } else {
            print('[StorageCacheConversionService] Backed_up chapter missing backup directory: ${ch.backupPath}');
            allSucceeded = false;
            continue;
          }
        } else if (ch.status == 'staged') {
          try {
            final stagingDir = Directory(ch.stagingPath);
            if (stagingDir.existsSync()) stagingDir.deleteSync(recursive: true);
          } catch (e) {
            print('[StorageCacheConversionService] Failed to delete staging directory during rollback: ${ch.stagingPath}, error: $e');
            allSucceeded = false;
          }
        }
      }
    }

    // Restore cover backup if needed
    final coverOk = _rollbackCover(manifest, onProgressChanged: () {
      progressChanged = true;
    });
    if (!coverOk) {
      allSucceeded = false;
    }

    // Clean staging base directory if exists
    try {
      final stagingBaseDir = Directory(p.join(manifest.baseDir, '.staging_${manifest.taskId}'));
      if (stagingBaseDir.existsSync()) {
        stagingBaseDir.deleteSync(recursive: true);
      }
    } catch (e) {
      print('[StorageCacheConversionService] Failed to delete staging base directory during rollback, error: $e');
      allSucceeded = false;
    }

    // If base directory is completely empty and was newly created, remove it
    try {
      final baseDir = Directory(manifest.baseDir);
      if (baseDir.existsSync() && baseDir.listSync().isEmpty) {
        baseDir.deleteSync();
      }
    } catch (_) {}

    // Persist partial rollback progress if any item succeeded but overall rollback failed
    if (progressChanged && !allSucceeded && dataPath != null) {
      try {
        manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
        await _writeManifest(manifest, dataPath);
      } catch (e) {
        print('[StorageCacheConversionService] Failed to write back updated manifest during partial rollback: $e');
        allSucceeded = false;
      }
    }

    return allSucceeded;
  }

  /// Startup recovery entry point.
  ///
  /// Recovers pending conversion commits found under `$dataPath/.stage3b_commits/`.
  static Future<void> recoverPendingCommits(
    String dataPath, {
    String? localPath,
    Database? dbOverride,
  }) async {
    final commitsDir = Directory(p.join(dataPath, '.stage3b_commits'));
    if (!commitsDir.existsSync()) return;

    final files = commitsDir.listSync().whereType<File>().toList();
    for (final file in files) {
      if (!file.path.endsWith('.json')) {
        if (file.path.endsWith('.tmp')) {
          try {
            file.deleteSync();
          } catch (_) {}
        }
        continue;
      }

      int readCount = 0;
      ConversionCommitManifest initialManifest;
      try {
        readCount++;
        var content = file.readAsStringSync();
        if (testManifestReadHook != null) {
          content = testManifestReadHook!(file.path, content, readCount);
        }
        final json = jsonDecode(content);
        if (json is! Map<String, dynamic>) {
          throw const FormatException('Manifest is not a JSON object');
        }
        initialManifest = ConversionCommitManifest.fromJson(json);
      } catch (e) {
        // Corrupted JSON or unknown structure: preserve all files and log warning
        print('[StorageCacheConversionService] Corrupted commit manifest: ${file.path}, error: $e. Preserving all files.');
        continue;
      }

      final acquiredSourceKey = initialManifest.sourceKey;
      final acquiredComicId = initialManifest.comicId;
      final acquiredTaskId = initialManifest.taskId;

      // Atomically acquire conversion lease for this specific comic
      if (!StorageResourceLeaseManager.tryAcquireConversionLease(acquiredSourceKey, acquiredComicId)) {
        print('[StorageCacheConversionService] Cannot acquire conversion lease for $acquiredSourceKey:$acquiredComicId, skipping recovery to protect active task.');
        continue;
      }

      try {
        // 1. Re-verify file still exists after acquiring lease
        if (!file.existsSync()) {
          continue;
        }

        // 2. Secondary read: must successfully re-read, parse and validate fresh manifest
        ConversionCommitManifest freshManifest;
        try {
          readCount++;
          var freshContent = file.readAsStringSync();
          if (testManifestReadHook != null) {
            freshContent = testManifestReadHook!(file.path, freshContent, readCount);
          }
          final freshJson = jsonDecode(freshContent);
          if (freshJson is! Map<String, dynamic>) {
            throw const FormatException('Secondary read: Manifest is not a JSON object');
          }
          freshManifest = ConversionCommitManifest.fromJson(freshJson);
        } catch (e) {
          print('[StorageCacheConversionService] Failed secondary read or invalid manifest: ${file.path}, error: $e. Preserving all files and skipping recovery.');
          continue;
        }

        // 3. Identity consistency check: must match acquired identities
        if (freshManifest.taskId != acquiredTaskId ||
            freshManifest.sourceKey != acquiredSourceKey ||
            freshManifest.comicId != acquiredComicId) {
          print('[StorageCacheConversionService] Secondary manifest identity mismatch (expected: $acquiredTaskId/$acquiredSourceKey/$acquiredComicId, got: ${freshManifest.taskId}/${freshManifest.sourceKey}/${freshManifest.comicId}). Preserving all files and skipping recovery.');
          continue;
        }

        // 4. Validate status values
        const validStatuses = {'preparing', 'files_committed', 'rolling_back', 'completed'};
        if (!validStatuses.contains(freshManifest.status)) {
          print('[StorageCacheConversionService] Unknown manifest status: ${freshManifest.status}, preserving all files.');
          continue;
        }

        final manifest = freshManifest;

        if (manifest.status == 'completed') {
          _cleanupBackupsAndMarkers(manifest);
          try {
            file.deleteSync();
          } catch (_) {}
        } else if (manifest.status == 'rolling_back') {
          // Already in rolling_back status on disk: directly continue rollback without re-writing
          final rollbackSuccess = await _rollbackManifest(manifest, dataPath: dataPath);
          if (rollbackSuccess) {
            try {
              file.deleteSync();
            } catch (_) {}
          } else {
            print('[StorageCacheConversionService] Rollback incomplete for rolling_back task ${manifest.taskId}, preserving manifest and backups.');
          }
        } else if (manifest.status == 'preparing') {
          manifest.status = 'rolling_back';
          manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
          try {
            await _writeManifest(manifest, dataPath);
          } catch (e) {
            print('[StorageCacheConversionService] Failed to persist rolling_back status for preparing task ${manifest.taskId}: $e. Preserving manifest.');
            continue;
          }
          final rollbackSuccess = await _rollbackManifest(manifest, dataPath: dataPath);
          if (rollbackSuccess) {
            try {
              file.deleteSync();
            } catch (_) {}
          } else {
            print('[StorageCacheConversionService] Rollback incomplete for preparing task ${manifest.taskId}, preserving manifest and backups.');
          }
        } else if (manifest.status == 'files_committed') {
          final filesIntact = _verifyPhysicalFiles(manifest);
          if (filesIntact) {
            bool dbCommitted = false;
            try {
              final comicType = ComicType(manifest.comicTypeValue);
              LocalComic? existing;
              try {
                existing = LocalManager().find(manifest.comicId, comicType);
              } catch (_) {}

              if (existing != null &&
                  manifest.downloadedChapters.every((ch) => existing!.downloadedChapters.contains(ch))) {
                // Already registered in DB (idempotent)
                dbCommitted = true;
              } else {
                final comic = manifest.toLocalComic(
                  forAdd: dbOverride == null,
                  alreadyInDb: existing?.downloadedChapters,
                );
                if (dbOverride != null) {
                  dbOverride.execute('''
                    INSERT OR REPLACE INTO comics (
                      id, title, subtitle, tags, directory, chapters, cover, comic_type, downloadedChapters, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                  ''', [
                    comic.id,
                    comic.title,
                    comic.subtitle,
                    jsonEncode(comic.tags),
                    comic.directory,
                    jsonEncode(comic.chapters?.toJson()),
                    comic.cover,
                    comic.comicType.value,
                    jsonEncode(comic.downloadedChapters),
                    comic.createdAt.millisecondsSinceEpoch,
                  ]);
                  dbCommitted = true;
                } else {
                  await LocalManager().add(comic);
                  dbCommitted = true;
                }
              }
            } catch (e) {
              print('[StorageCacheConversionService] Failed to commit to local.db during recovery: $e');
            }

            if (dbCommitted) {
              _cleanupBackupsAndMarkers(manifest);
              try {
                file.deleteSync();
              } catch (_) {}
            } else {
              manifest.status = 'rolling_back';
              manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
              try {
                await _writeManifest(manifest, dataPath);
              } catch (e) {
                print('[StorageCacheConversionService] Failed to persist rolling_back status for files_committed task ${manifest.taskId} after DB failure: $e. Preserving manifest.');
                continue;
              }
              final rollbackSuccess = await _rollbackManifest(manifest, dataPath: dataPath);
              if (rollbackSuccess) {
                try {
                  file.deleteSync();
                } catch (_) {}
              } else {
                print('[StorageCacheConversionService] Rollback incomplete for files_committed task ${manifest.taskId}, preserving manifest and backups.');
              }
            }
          } else {
            manifest.status = 'rolling_back';
            manifest.updatedAt = DateTime.now().millisecondsSinceEpoch;
            try {
              await _writeManifest(manifest, dataPath);
            } catch (e) {
              print('[StorageCacheConversionService] Failed to persist rolling_back status for files_committed task ${manifest.taskId} after files verification failure: $e. Preserving manifest.');
              continue;
            }
            final rollbackSuccess = await _rollbackManifest(manifest, dataPath: dataPath);
            if (rollbackSuccess) {
              try {
                file.deleteSync();
              } catch (_) {}
            } else {
              print('[StorageCacheConversionService] Rollback incomplete for files_committed task ${manifest.taskId}, preserving manifest and backups.');
            }
          }
        } else {
          print('[StorageCacheConversionService] Unknown manifest status: ${manifest.status}, preserving all files.');
        }
      } finally {
        StorageResourceLeaseManager.releaseConversionLease(acquiredSourceKey, acquiredComicId);
      }
    }
  }
}
