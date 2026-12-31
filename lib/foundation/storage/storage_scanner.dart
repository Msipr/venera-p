import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'storage_models.dart';

/// Test hooks to simulate errors or inject custom entity listings.
typedef ReadErrorHook = bool Function(String path);

/// Parameters passed to the scanner.
class StorageScanParams {
  final String dataPath;
  final String cachePath;
  final String? externalStoragePath;
  final String? localPath;
  final String? documentsPath;
  final String? temporaryPath;
  final bool isIOS;
  final bool runInIsolate;
  final ReadErrorHook? simulateReadErrorHook;

  const StorageScanParams({
    required this.dataPath,
    required this.cachePath,
    this.externalStoragePath,
    this.localPath,
    this.documentsPath,
    this.temporaryPath,
    this.isIOS = false,
    this.runInIsolate = true,
    this.simulateReadErrorHook,
  });
}

/// Core storage scanner implementing First-Match rules P1..P19
/// with leaf-only byte accumulation, companion grouping, and physical conservation.
class StorageScanner {
  static const List<String> knownDbNames = [
    'local.db',
    'local_favorite.db',
    'history.db',
    'events.db',
    'cache.db',
    'tag_mapping.db',
    'cookie.db',
    'reading_timeline.db',
    'comic_meta_cache.db',
  ];

  static const List<String> sqliteCompanionSuffixes = [
    '',
    '-wal',
    '-shm',
    '-journal',
  ];

  static const List<String> appConfigFiles = [
    'appdata.json',
    'syncdata.json',
    'implicitData.json',
    'window_placement',
    'downloading_tasks.json',
    'local_path',
  ];

  /// Normalize path string without following symlinks.
  static String normalizePath(String path) {
    return p.canonicalize(path);
  }

  /// Case-sensitive or insensitive path comparison based on platform.
  static bool isSamePath(String a, String b) {
    final normA = p.canonicalize(a);
    final normB = p.canonicalize(b);
    if (Platform.isWindows) {
      return normA.toLowerCase() == normB.toLowerCase();
    }
    return normA == normB;
  }

  /// Check if child is within parent directory without resolving symlinks.
  static bool isPathWithin(String parent, String child) {
    final normParent = p.canonicalize(parent);
    final normChild = p.canonicalize(child);
    if (Platform.isWindows) {
      return p.isWithin(normParent.toLowerCase(), normChild.toLowerCase());
    }
    return p.isWithin(normParent, normChild);
  }

  /// Resolve and deduplicate scan roots.
  /// If child is within parent, child is omitted to avoid double scanning.
  static List<ScanRoot> resolveScanRoots({
    required String dataPath,
    required String cachePath,
    String? externalStoragePath,
    String? localPath,
    String? documentsPath,
    String? temporaryPath,
    bool isIOS = false,
  }) {
    final roots = <ScanRoot>[];

    final normData = normalizePath(dataPath);
    final normCache = normalizePath(cachePath);
    final normDocs = documentsPath != null && documentsPath.trim().isNotEmpty
        ? normalizePath(documentsPath)
        : null;
    final normTmp = temporaryPath != null && temporaryPath.trim().isNotEmpty
        ? normalizePath(temporaryPath)
        : null;

    if (isIOS) {
      // 1. Documents root
      if (normDocs != null) {
        roots.add(
          ScanRoot(
            path: normDocs,
            description: '应用文稿根目录 (Documents)',
            isPrimary: true,
          ),
        );
      }

      // 2. Library root with triple check: isIOS + basename == 'Library' + Directory exists
      String? normLib;
      if (normData.isNotEmpty) {
        final candidateLib = p.dirname(normData);
        if (p.basename(candidateLib) == 'Library' &&
            Directory(candidateLib).existsSync()) {
          normLib = normalizePath(candidateLib);
        }
      }

      if (normLib != null) {
        roots.add(
          ScanRoot(
            path: normLib,
            description: '应用支持与缓存总根目录 (Library)',
            isPrimary: true,
          ),
        );
      } else {
        // Library partial degradation: only degrade Library to dataPath + cachePath, keep Documents and tmp
        roots.add(
          ScanRoot(
            path: normData,
            description: '应用数据根目录',
            isPrimary: true,
          ),
        );

        if (!isSamePath(normData, normCache) &&
            !isPathWithin(normData, normCache)) {
          roots.add(
            ScanRoot(
              path: normCache,
              description: '应用缓存根目录',
              isPrimary: true,
            ),
          );
        }
      }

      // 3. tmp root
      if (normTmp != null) {
        final isInside = roots.any(
          (r) => isSamePath(r.path, normTmp) || isPathWithin(r.path, normTmp),
        );
        if (!isInside) {
          roots.add(
            ScanRoot(
              path: normTmp,
              description: '系统临时根目录 (tmp)',
            ),
          );
        }
      }
    } else {
      // Non-iOS platforms: keep exact existing logic
      roots.add(
        ScanRoot(
          path: normData,
          description: '应用数据根目录',
          isPrimary: true,
        ),
      );

      if (!isSamePath(normData, normCache) &&
          !isPathWithin(normData, normCache)) {
        roots.add(
          ScanRoot(
            path: normCache,
            description: '应用缓存根目录',
            isPrimary: true,
          ),
        );
      }
    }

    if (externalStoragePath != null && externalStoragePath.trim().isNotEmpty) {
      final normExternal = normalizePath(externalStoragePath);
      final isInsideExisting = roots.any(
        (r) =>
            isSamePath(r.path, normExternal) || isPathWithin(r.path, normExternal),
      );
      if (!isInsideExisting) {
        roots.add(
          ScanRoot(
            path: normExternal,
            description: '外部存储沙盒根目录',
          ),
        );
      }
    }

    if (localPath != null && localPath.trim().isNotEmpty) {
      final normLocal = normalizePath(localPath);
      final isInsideExisting = roots.any(
        (r) => isSamePath(r.path, normLocal) || isPathWithin(r.path, normLocal),
      );
      if (!isInsideExisting) {
        roots.add(
          ScanRoot(
            path: normLocal,
            description: '本地漫画独立存储根目录',
          ),
        );
      }
    }

    return roots;
  }

  /// Entry point for scanning. Runs in a background Isolate by default.
  static Future<StorageScanSnapshot> scan(StorageScanParams params) async {
    if (params.runInIsolate && params.simulateReadErrorHook == null) {
      return await Isolate.run(() => _executeScan(params));
    } else {
      return _executeScan(params);
    }
  }

  /// Synchronous execution for testing purposes without Isolate dispatch.
  static StorageScanSnapshot executeScanForTesting(StorageScanParams params) {
    return _executeScan(params);
  }

  /// Helper to aggregate file list into directory rollups.
  static List<UnclassifiedDirectoryRollup> buildDirectoryRollup(
    List<UnclassifiedFileRecord> fileList, [
    Set<String>? emptyDirs,
  ]) {
    final dirMap = <String, List<UnclassifiedFileRecord>>{};
    for (final file in fileList) {
      final dir = p.dirname(file.fullPath);
      dirMap.putIfAbsent(dir, () => []).add(file);
    }
    if (emptyDirs != null) {
      for (final emptyDir in emptyDirs) {
        dirMap.putIfAbsent(emptyDir, () => []);
      }
    }
    final rollup = <UnclassifiedDirectoryRollup>[];
    for (final entry in dirMap.entries) {
      final files = entry.value;
      // 1. Files strictly sorted descending by actual byte size
      files.sort((a, b) => b.bytes.compareTo(a.bytes));
      final bytes = files.fold<int>(0, (sum, f) => sum + f.bytes);
      rollup.add(
        UnclassifiedDirectoryRollup(
          directoryPath: entry.key,
          derivedTotalBytes: bytes,
          fileCount: files.length,
          files: files,
        ),
      );
    }
    rollup.sort((a, b) => b.derivedTotalBytes.compareTo(a.derivedTotalBytes));
    return rollup;
  }

  static PhysicalItemRecord _buildIosCategoryItem({
    required String id,
    required String displayName,
    required List<UnclassifiedFileRecord> files,
    required String rootPath,
    required String note,
  }) {
    var totalBytes = 0;
    for (final f in files) {
      totalBytes += f.bytes;
    }
    final rollups = buildDirectoryRollup(files);
    return PhysicalItemRecord(
      id: id,
      displayName: displayName,
      group: 'ios_container',
      totalBytes: totalBytes,
      fileCount: files.length,
      matchedRootPaths: rootPath.isNotEmpty ? [rootPath] : const [],
      directoryRollups: rollups,
      note: note,
    );
  }

  /// Internal scan implementation.
  static StorageScanSnapshot _executeScan(StorageScanParams params) {
    final stopwatch = Stopwatch()..start();

    final roots = resolveScanRoots(
      dataPath: params.dataPath,
      cachePath: params.cachePath,
      externalStoragePath: params.externalStoragePath,
      localPath: params.localPath,
      documentsPath: params.documentsPath,
      temporaryPath: params.temporaryPath,
      isIOS: params.isIOS,
    );

    final normData = normalizePath(params.dataPath);
    final normCache = normalizePath(params.cachePath);
    final normDocs = params.documentsPath != null && params.documentsPath!.trim().isNotEmpty
        ? normalizePath(params.documentsPath!)
        : null;
    final normTmp = params.temporaryPath != null && params.temporaryPath!.trim().isNotEmpty
        ? normalizePath(params.temporaryPath!)
        : null;
    String? normLib;
    if (params.isIOS && normData.isNotEmpty) {
      final candidateLib = p.dirname(normData);
      if (p.basename(candidateLib) == 'Library' && Directory(candidateLib).existsSync()) {
        normLib = normalizePath(candidateLib);
      }
    }
    final normExternal = params.externalStoragePath != null &&
            params.externalStoragePath!.trim().isNotEmpty
        ? normalizePath(params.externalStoragePath!)
        : null;
    final normLocal =
        params.localPath != null && params.localPath!.trim().isNotEmpty
            ? normalizePath(params.localPath!)
            : null;

    int totalSuccessfulBytes = 0;
    int totalSuccessfulFiles = 0;
    int errorCount = 0;
    final scanErrors = <String>[];

    // Tracking structures for classification
    // 1. SQLite databases: dbName -> { companionSuffix -> bytes }
    final sqliteFiles = <String, Map<String, int>>{};
    for (final dbName in knownDbNames) {
      sqliteFiles[dbName] = <String, int>{};
    }

    // 2. Local comics: subDirName -> (bytes, fileCount)
    final localComicsSubDirs = <String, _MutableSubDir>{};
    var localComicsLooseBytes = 0;
    var localComicsLooseCount = 0;

    // 3. Custom backgrounds: comicId -> (bytes, fileCount)
    final customBgSubDirs = <String, _MutableSubDir>{};
    var customBgLooseBytes = 0;
    var customBgLooseCount = 0;

    // 3b. Reading Timeline media: subDirName -> (bytes, fileCount)
    final rtMediaRoot = p.join(normData, 'reading_timeline_media');
    final rtMediaSubDirs = <String, _MutableSubDir>{};
    var rtMediaLooseBytes = 0;
    var rtMediaLooseCount = 0;

    // 4. Image favorites media
    var imageFavMediaBytes = 0;
    var imageFavMediaCount = 0;

    // 5. Favorite covers
    var favCoversBytes = 0;
    var favCoversCount = 0;

    // 6. Comic sources
    var comicSourcesBytes = 0;
    var comicSourcesCount = 0;

    // 7. Tab list cache
    var tabListCacheBytes = 0;
    var tabListCacheCount = 0;

    // 8. Webview runtime
    var webviewBytes = 0;
    var webviewCount = 0;

    // 9. Temp transfer files
    var tempTransferBytes = 0;
    var tempTransferCount = 0;

    // 10. Log files
    var logFilesBytes = 0;
    var logFilesCount = 0;

    // 11. Network image cache (image cache files only, cache.db added later)
    var netImageCacheBytes = 0;
    var netImageCacheCount = 0;

    // 12. App configuration
    var appConfigBytes = 0;
    var appConfigCount = 0;

    // iOS Specific categories (P13 .. P18)
    final iosInboxFiles = <UnclassifiedFileRecord>[];
    final iosDocUserFiles = <UnclassifiedFileRecord>[];
    final iosWebKitFiles = <UnclassifiedFileRecord>[];
    final iosHttpStorageFiles = <UnclassifiedFileRecord>[];
    final iosPreferencesFiles = <UnclassifiedFileRecord>[];
    final iosTmpFiles = <UnclassifiedFileRecord>[];

    // Top-level directory metric counters
    var docsTotalBytes = 0;
    var docsTotalFiles = 0;
    var libTotalBytes = 0;
    var libTotalFiles = 0;
    var tmpTotalBytes = 0;
    var tmpTotalFiles = 0;
    var extTotalBytes = 0;
    var extTotalFiles = 0;

    // P19: Unclassified files and empty directories
    final unclassifiedFiles = <UnclassifiedFileRecord>[];
    final emptyUnclassifiedDirs = <String>{};

    for (final root in roots) {
      final dir = Directory(root.path);
      if (!dir.existsSync()) {
        // Missing root directory is cleanly skipped (0 bytes, not an error).
        continue;
      }

      final entities = <FileSystemEntity>[];
      try {
        final list = dir.listSync(recursive: true, followLinks: false);
        entities.addAll(list);
      } catch (e) {
        errorCount++;
        scanErrors.add('Failed to list directory ${root.path}: $e');
        continue;
      }

      for (final entity in entities) {
        final entityPath = entity.path;

        // Test hook check
        if (params.simulateReadErrorHook != null &&
            params.simulateReadErrorHook!(entityPath)) {
          errorCount++;
          scanErrors.add('Simulated read error: $entityPath');
          continue;
        }

        // Strictly do not follow symlinks
        if (entity is Link) {
          continue;
        }

        if (entity is Directory) {
          // If directory is empty, we record it for unclassified rollup display
          // except for managed empty subdirs under reading_timeline_media.
          try {
            final normDirPath = normalizePath(entityPath);
            if (!isSamePath(normDirPath, rtMediaRoot) &&
                !isPathWithin(rtMediaRoot, normDirPath) &&
                entity.listSync().isEmpty) {
              emptyUnclassifiedDirs.add(normDirPath);
            }
          } catch (_) {
            // ignore empty check errors
          }
          continue;
        }

        if (entity is! File) {
          continue;
        }

        int fileBytes = 0;
        try {
          fileBytes = entity.lengthSync();
        } catch (e) {
          errorCount++;
          scanErrors.add('Failed to stat file $entityPath: $e');
          continue;
        }

        // Successfully read file metadata
        totalSuccessfulBytes += fileBytes;
        totalSuccessfulFiles++;

        final normFilePath = normalizePath(entityPath);
        final fileName = p.basename(normFilePath);
        final fileDir = p.dirname(normFilePath);

        if (normDocs != null &&
            (isSamePath(fileDir, normDocs) || isPathWithin(normDocs, normFilePath))) {
          docsTotalBytes += fileBytes;
          docsTotalFiles++;
        } else if ((normLib != null &&
                (isSamePath(fileDir, normLib) || isPathWithin(normLib, normFilePath))) ||
            isSamePath(fileDir, normData) ||
            isPathWithin(normData, normFilePath) ||
            isSamePath(fileDir, normCache) ||
            isPathWithin(normCache, normFilePath)) {
          libTotalBytes += fileBytes;
          libTotalFiles++;
        } else if (normTmp != null &&
            (isSamePath(fileDir, normTmp) || isPathWithin(normTmp, normFilePath))) {
          tmpTotalBytes += fileBytes;
          tmpTotalFiles++;
        } else {
          extTotalBytes += fileBytes;
          extTotalFiles++;
        }

        // --- FIRST MATCH EVALUATION (P1 .. P19) ---

        // P1: Exact SQLite Databases and companions
        bool matchedP1 = false;
        if (isSamePath(fileDir, normData)) {
          for (final dbName in knownDbNames) {
            for (final suffix in sqliteCompanionSuffixes) {
              if (fileName == '$dbName$suffix') {
                sqliteFiles[dbName]![suffix] = fileBytes;
                matchedP1 = true;
                break;
              }
            }
            if (matchedP1) break;
          }
        }
        if (matchedP1) continue;

        // P2: Local Comics (LocalManager().path)
        if (normLocal != null &&
            (isSamePath(fileDir, normLocal) || isPathWithin(normLocal, normFilePath))) {
          final rel = p.relative(normFilePath, from: normLocal);
          final parts = p.split(rel);
          if (parts.length == 1) {
            localComicsLooseBytes += fileBytes;
            localComicsLooseCount++;
          } else {
            final subDirName = parts.first;
            final subDirPath = p.join(normLocal, subDirName);
            final sub = localComicsSubDirs.putIfAbsent(
              subDirName,
              () => _MutableSubDir(subDirName, subDirPath),
            );
            sub.bytes += fileBytes;
            sub.fileCount++;
          }
          continue;
        }

        // P3: Custom Backgrounds (App.dataPath/custom_backgrounds/)
        final customBgRoot = p.join(normData, 'custom_backgrounds');
        if (isSamePath(fileDir, customBgRoot) ||
            isPathWithin(customBgRoot, normFilePath)) {
          final rel = p.relative(normFilePath, from: customBgRoot);
          final parts = p.split(rel);
          if (parts.length == 1) {
            customBgLooseBytes += fileBytes;
            customBgLooseCount++;
          } else {
            final subDirName = parts.first;
            final subDirPath = p.join(customBgRoot, subDirName);
            final sub = customBgSubDirs.putIfAbsent(
              subDirName,
              () => _MutableSubDir(subDirName, subDirPath),
            );
            sub.bytes += fileBytes;
            sub.fileCount++;
          }
          continue;
        }

        // P3b: Reading Timeline Media (App.dataPath/reading_timeline_media/)
        if (isSamePath(fileDir, rtMediaRoot) ||
            isPathWithin(rtMediaRoot, normFilePath)) {
          final rel = p.relative(normFilePath, from: rtMediaRoot);
          final parts = p.split(rel);
          if (parts.length == 1) {
            rtMediaLooseBytes += fileBytes;
            rtMediaLooseCount++;
          } else {
            final subDirName = parts.first;
            final subDirPath = p.join(rtMediaRoot, subDirName);
            final sub = rtMediaSubDirs.putIfAbsent(
              subDirName,
              () => _MutableSubDir(subDirName, subDirPath),
            );
            sub.bytes += fileBytes;
            sub.fileCount++;
          }
          continue;
        }

        // P4: Image Favorites Media (App.cachePath/image_favorites/)
        final imgFavRoot = p.join(normCache, 'image_favorites');
        if (isSamePath(fileDir, imgFavRoot) ||
            isPathWithin(imgFavRoot, normFilePath)) {
          imageFavMediaBytes += fileBytes;
          imageFavMediaCount++;
          continue;
        }

        // P5: Favorite Covers (App.dataPath/favorite_cover/)
        final favCoverRoot = p.join(normData, 'favorite_cover');
        if (isSamePath(fileDir, favCoverRoot) ||
            isPathWithin(favCoverRoot, normFilePath)) {
          favCoversBytes += fileBytes;
          favCoversCount++;
          continue;
        }

        // P6: Comic Sources (App.dataPath/comic_source/)
        final comicSourceRoot = p.join(normData, 'comic_source');
        if (isSamePath(fileDir, comicSourceRoot) ||
            isPathWithin(comicSourceRoot, normFilePath)) {
          comicSourcesBytes += fileBytes;
          comicSourcesCount++;
          continue;
        }

        // P7: Tab List Cache (App.cachePath/tab_list_cache/)
        final tabListRoot = p.join(normCache, 'tab_list_cache');
        if (isSamePath(fileDir, tabListRoot) ||
            isPathWithin(tabListRoot, normFilePath)) {
          tabListCacheBytes += fileBytes;
          tabListCacheCount++;
          continue;
        }

        // P8: Webview Runtime (App.dataPath/webview/)
        final webviewRoot = p.join(normData, 'webview');
        if (isSamePath(fileDir, webviewRoot) ||
            isPathWithin(webviewRoot, normFilePath)) {
          webviewBytes += fileBytes;
          webviewCount++;
          continue;
        }

        // P9: Temp Transfer Files
        // archive_downloading.zip, comics_export*, cbz_import, cbz_export, temp_data, selected_directory, ^\d+\.venera$
        bool matchedP9 = false;
        if (isSamePath(normFilePath, p.join(normData, 'archive_downloading.zip'))) {
          matchedP9 = true;
        } else if (isPathWithin(normCache, normFilePath)) {
          final rel = p.relative(normFilePath, from: normCache);
          final parts = p.split(rel);
          final firstSeg = parts.first;
          if (firstSeg == 'archive_downloading' ||
              firstSeg.startsWith('comics_export') ||
              firstSeg == 'cbz_import' ||
              firstSeg == 'cbz_export' ||
              firstSeg == 'temp_data' ||
              firstSeg == 'selected_directory' ||
              (parts.length == 1 && RegExp(r'^\d+\.venera$').hasMatch(fileName))) {
            matchedP9 = true;
          }
        }
        if (matchedP9) {
          tempTransferBytes += fileBytes;
          tempTransferCount++;
          continue;
        }

        // P10: Log Files
        // App.dataPath/logs.txt or App.externalStoragePath/logs.txt
        // (App.cachePath/log.txt falls through to unclassified)
        if (isSamePath(normFilePath, p.join(normData, 'logs.txt')) ||
            (normExternal != null &&
                isSamePath(normFilePath, p.join(normExternal, 'logs.txt')))) {
          logFilesBytes += fileBytes;
          logFilesCount++;
          continue;
        }

        // P11: Network Image Cache (App.cachePath/cache/)
        final netCacheRoot = p.join(normCache, 'cache');
        if (isSamePath(fileDir, netCacheRoot) ||
            isPathWithin(netCacheRoot, normFilePath)) {
          netImageCacheBytes += fileBytes;
          netImageCacheCount++;
          continue;
        }

        // P12: App Configuration
        // Exact 6 config files in App.dataPath root
        if (isSamePath(fileDir, normData) && appConfigFiles.contains(fileName)) {
          appConfigBytes += fileBytes;
          appConfigCount++;
          continue;
        }

        // P13: iOS Documents/Inbox (外部传入中转目录)
        if (normDocs != null) {
          final inboxRoot = p.join(normDocs, 'Inbox');
          if (isSamePath(fileDir, inboxRoot) || isPathWithin(inboxRoot, normFilePath)) {
            iosInboxFiles.add(
              UnclassifiedFileRecord(
                relativePath: p.relative(normFilePath, from: inboxRoot),
                fullPath: normFilePath,
                bytes: fileBytes,
              ),
            );
            continue;
          }
        }

        // P14: iOS Documents 用户文稿导入源文件
        if (normDocs != null &&
            (isSamePath(fileDir, normDocs) || isPathWithin(normDocs, normFilePath))) {
          iosDocUserFiles.add(
            UnclassifiedFileRecord(
              relativePath: p.relative(normFilePath, from: normDocs),
              fullPath: normFilePath,
              bytes: fileBytes,
            ),
          );
          continue;
        }

        // P15: iOS WebKit 网页缓存与网站数据
        bool matchedWebKit = false;
        if (normLib != null) {
          final webKitRoot = p.join(normLib, 'WebKit');
          if (isSamePath(fileDir, webKitRoot) || isPathWithin(webKitRoot, normFilePath)) {
            matchedWebKit = true;
          }
        }
        if (!matchedWebKit) {
          final webKitCacheRoot = p.join(normCache, 'WebKit');
          if (isSamePath(fileDir, webKitCacheRoot) || isPathWithin(webKitCacheRoot, normFilePath)) {
            matchedWebKit = true;
          }
        }
        if (matchedWebKit) {
          iosWebKitFiles.add(
            UnclassifiedFileRecord(
              relativePath: normLib != null && isPathWithin(normLib, normFilePath)
                  ? p.relative(normFilePath, from: normLib)
                  : p.relative(normFilePath, from: normCache),
              fullPath: normFilePath,
              bytes: fileBytes,
            ),
          );
          continue;
        }

        // P16: iOS 系统网络缓存库 (HTTPStorages)
        if (normLib != null) {
          final httpRoot = p.join(normLib, 'HTTPStorages');
          if (isSamePath(fileDir, httpRoot) || isPathWithin(httpRoot, normFilePath)) {
            iosHttpStorageFiles.add(
              UnclassifiedFileRecord(
                relativePath: p.relative(normFilePath, from: httpRoot),
                fullPath: normFilePath,
                bytes: fileBytes,
              ),
            );
            continue;
          }
        }

        // P17: iOS 系统偏好设置 (Preferences)
        if (normLib != null) {
          final prefRoot = p.join(normLib, 'Preferences');
          if (isSamePath(fileDir, prefRoot) || isPathWithin(prefRoot, normFilePath)) {
            iosPreferencesFiles.add(
              UnclassifiedFileRecord(
                relativePath: p.relative(normFilePath, from: prefRoot),
                fullPath: normFilePath,
                bytes: fileBytes,
              ),
            );
            continue;
          }
        }

        // P18: iOS 系统临时目录 (tmp)
        if (normTmp != null &&
            (isSamePath(fileDir, normTmp) || isPathWithin(normTmp, normFilePath))) {
          iosTmpFiles.add(
            UnclassifiedFileRecord(
              relativePath: p.relative(normFilePath, from: normTmp),
              fullPath: normFilePath,
              bytes: fileBytes,
            ),
          );
          continue;
        }

        // P19: Unclassified
        unclassifiedFiles.add(
          UnclassifiedFileRecord(
            relativePath: p.relative(normFilePath, from: root.path),
            fullPath: normFilePath,
            bytes: fileBytes,
          ),
        );
      }
    }

    // Build SQLite database groups
    final sqliteGroups = <String, SQLiteDatabaseGroup>{};
    for (final dbName in knownDbNames) {
      final companions = sqliteFiles[dbName]!;
      final mainDbPath = p.join(normData, dbName);
      final mainDbExists = companions.containsKey('');
      final mainDbBytes = companions[''] ?? 0;

      final compMap = <String, int>{};
      var compTotalBytes = 0;
      var fileCount = 0;
      for (final entry in companions.entries) {
        if (entry.key == '') {
          fileCount++;
        } else {
          compMap[entry.key] = entry.value;
          compTotalBytes += entry.value;
          fileCount++;
        }
      }

      final isAnomalous = !mainDbExists && compMap.isNotEmpty;

      sqliteGroups[dbName] = SQLiteDatabaseGroup(
        name: dbName,
        mainDbPath: mainDbPath,
        mainDbExists: mainDbExists,
        mainDbBytes: mainDbBytes,
        companionFiles: compMap,
        totalBytes: mainDbBytes + compTotalBytes,
        fileCount: fileCount,
        isAnomalous: isAnomalous,
      );
    }

    // Group items into classified items map
    final classifiedItems = <String, PhysicalItemRecord>{};

    // --- GROUP A ---
    // 1. local_comics
    final localSubDetails = <SubDirectoryDetail>[];
    var localTotalBytes = localComicsLooseBytes;
    var localTotalFiles = localComicsLooseCount;

    final sortedLocalSubDirs = localComicsSubDirs.values.toList()
      ..sort((a, b) => b.bytes.compareTo(a.bytes));
    for (final sub in sortedLocalSubDirs) {
      localTotalBytes += sub.bytes;
      localTotalFiles += sub.fileCount;
      localSubDetails.add(
        SubDirectoryDetail(
          name: sub.name,
          fullPath: sub.fullPath,
          bytes: sub.bytes,
          fileCount: sub.fileCount,
          isOrphanOrUnindexed: false, // will be enriched in main isolate
        ),
      );
    }
    if (localComicsLooseCount > 0) {
      localSubDetails.add(
        SubDirectoryDetail(
          name: '[根目录散落文件]',
          fullPath: normLocal ?? '',
          bytes: localComicsLooseBytes,
          fileCount: localComicsLooseCount,
          isRootLooseFiles: true,
        ),
      );
    }
    classifiedItems['local_comics'] = PhysicalItemRecord(
      id: 'local_comics',
      displayName: '本地漫画 (local_comics)',
      group: 'A',
      totalBytes: localTotalBytes,
      fileCount: localTotalFiles,
      matchedRootPaths: [normLocal ?? ''],
      subDetails: localSubDetails,
    );

    // 2. custom_backgrounds
    final bgSubDetails = <SubDirectoryDetail>[];
    var bgTotalBytes = customBgLooseBytes;
    var bgTotalFiles = customBgLooseCount;

    final sortedBgSubDirs = customBgSubDirs.values.toList()
      ..sort((a, b) => b.bytes.compareTo(a.bytes));
    for (final sub in sortedBgSubDirs) {
      bgTotalBytes += sub.bytes;
      bgTotalFiles += sub.fileCount;
      bgSubDetails.add(
        SubDirectoryDetail(
          name: sub.name,
          fullPath: sub.fullPath,
          bytes: sub.bytes,
          fileCount: sub.fileCount,
          isOrphanOrUnindexed: true, // title lookup degraded by rule
        ),
      );
    }
    if (customBgLooseCount > 0) {
      bgSubDetails.add(
        SubDirectoryDetail(
          name: '[根目录散落文件]',
          fullPath: p.join(normData, 'custom_backgrounds'),
          bytes: customBgLooseBytes,
          fileCount: customBgLooseCount,
          isRootLooseFiles: true,
        ),
      );
    }
    classifiedItems['custom_backgrounds'] = PhysicalItemRecord(
      id: 'custom_backgrounds',
      displayName: '自定义背景 (custom_backgrounds)',
      group: 'A',
      totalBytes: bgTotalBytes,
      fileCount: bgTotalFiles,
      matchedRootPaths: [p.join(normData, 'custom_backgrounds')],
      subDetails: bgSubDetails,
      note: '标题关联降级不可用，按磁盘目录名展示',
    );

    // 2b. reading_timeline_media
    final rtMediaSubDetails = <SubDirectoryDetail>[];
    var rtMediaTotalBytes = rtMediaLooseBytes;
    var rtMediaTotalFiles = rtMediaLooseCount;

    final sortedRtMediaSubDirs = rtMediaSubDirs.values.toList()
      ..sort((a, b) => b.bytes.compareTo(a.bytes));
    for (final sub in sortedRtMediaSubDirs) {
      rtMediaTotalBytes += sub.bytes;
      rtMediaTotalFiles += sub.fileCount;
      rtMediaSubDetails.add(
        SubDirectoryDetail(
          name: sub.name,
          fullPath: sub.fullPath,
          bytes: sub.bytes,
          fileCount: sub.fileCount,
        ),
      );
    }
    if (rtMediaLooseCount > 0) {
      rtMediaSubDetails.add(
        SubDirectoryDetail(
          name: '[根目录散落文件]',
          fullPath: rtMediaRoot,
          bytes: rtMediaLooseBytes,
          fileCount: rtMediaLooseCount,
          isRootLooseFiles: true,
        ),
      );
    }
    classifiedItems['reading_timeline_media'] = PhysicalItemRecord(
      id: 'reading_timeline_media',
      displayName: '阅读时间线附件媒体 (reading_timeline_media)',
      group: 'A',
      totalBytes: rtMediaTotalBytes,
      fileCount: rtMediaTotalFiles,
      matchedRootPaths: [rtMediaRoot],
      subDetails: rtMediaSubDetails,
      note: '个人阅读笔记与吐槽原图附件目录（受保护）',
    );

    // 3. image_favorites_media
    classifiedItems['image_favorites_media'] = PhysicalItemRecord(
      id: 'image_favorites_media',
      displayName: '单页图片收藏原图 (image_favorites_media)',
      group: 'A',
      totalBytes: imageFavMediaBytes,
      fileCount: imageFavMediaCount,
      matchedRootPaths: [p.join(normCache, 'image_favorites')],
      dbRecordCountUnavailableReason: '并发安全保护，数据库行数降级不可用',
      note: '单页收藏原图 (位于缓存根，受保护)',
    );

    // --- GROUP B ---
    // 4. network_image_cache (includes cache.db)
    final cacheDbGroup = sqliteGroups['cache.db']!;
    classifiedItems['network_image_cache'] = PhysicalItemRecord(
      id: 'network_image_cache',
      displayName: '网络图片与缩略图缓存 (network_image_cache)',
      group: 'B',
      totalBytes: netImageCacheBytes + cacheDbGroup.totalBytes,
      fileCount: netImageCacheCount + cacheDbGroup.fileCount,
      matchedRootPaths: [
        p.join(normCache, 'cache'),
        cacheDbGroup.mainDbPath,
      ],
      dbGroup: cacheDbGroup,
      note: '包含磁盘图片缓存与索引库 (cache.db)',
    );

    // 5. tab_list_cache
    classifiedItems['tab_list_cache'] = PhysicalItemRecord(
      id: 'tab_list_cache',
      displayName: '标签页列表分页缓存 (tab_list_cache)',
      group: 'B',
      totalBytes: tabListCacheBytes,
      fileCount: tabListCacheCount,
      matchedRootPaths: [p.join(normCache, 'tab_list_cache')],
    );

    // 6. temp_transfer_files
    classifiedItems['temp_transfer_files'] = PhysicalItemRecord(
      id: 'temp_transfer_files',
      displayName: '导入导出与下载中转 (temp_transfer_files)',
      group: 'B',
      totalBytes: tempTransferBytes,
      fileCount: tempTransferCount,
      matchedRootPaths: [
        p.join(normData, 'archive_downloading.zip'),
        p.join(normCache, 'archive_downloading'),
        p.join(normCache, 'cbz_import'),
        p.join(normCache, 'cbz_export'),
        p.join(normCache, 'temp_data'),
        p.join(normCache, 'selected_directory'),
      ],
    );

    // 7. log_files
    classifiedItems['log_files'] = PhysicalItemRecord(
      id: 'log_files',
      displayName: '运行日志文件 (log_files)',
      group: 'B',
      totalBytes: logFilesBytes,
      fileCount: logFilesCount,
      matchedRootPaths: [
        p.join(normData, 'logs.txt'),
        if (normExternal != null) p.join(normExternal, 'logs.txt'),
      ],
    );

    // 8. webview_runtime
    classifiedItems['webview_runtime'] = PhysicalItemRecord(
      id: 'webview_runtime',
      displayName: 'Windows WebView 运行时 (webview_runtime)',
      group: 'B',
      totalBytes: webviewBytes,
      fileCount: webviewCount,
      matchedRootPaths: [p.join(normData, 'webview')],
    );

    // --- INDEPENDENT ---
    // 9. favorite_covers
    classifiedItems['favorite_covers'] = PhysicalItemRecord(
      id: 'favorite_covers',
      displayName: '收藏夹封面缓存 (favorite_covers)',
      group: 'independent',
      totalBytes: favCoversBytes,
      fileCount: favCoversCount,
      matchedRootPaths: [p.join(normData, 'favorite_cover')],
      note: '源失效或离线时无法重新生成，独立核实保护',
    );

    // --- GROUP C ---
    // 10. events.db
    final eventsGroup = sqliteGroups['events.db']!;
    classifiedItems['events.db'] = PhysicalItemRecord(
      id: 'events.db',
      displayName: '阅读事件时间线 (events.db)',
      group: 'C',
      totalBytes: eventsGroup.totalBytes,
      fileCount: eventsGroup.fileCount,
      matchedRootPaths: [eventsGroup.mainDbPath],
      dbGroup: eventsGroup,
      dbRecordCountUnavailableReason: '内部连接私有保护，降级不可用',
    );

    // 11. local.db
    final localDbGroup = sqliteGroups['local.db']!;
    classifiedItems['local.db'] = PhysicalItemRecord(
      id: 'local.db',
      displayName: '本地与统计数据库 (local.db)',
      group: 'C',
      totalBytes: localDbGroup.totalBytes,
      fileCount: localDbGroup.fileCount,
      matchedRootPaths: [localDbGroup.mainDbPath],
      dbGroup: localDbGroup,
      note: '核心业务表记录数（非整库全部 10 张表汇总）',
    );

    // 12. history.db
    final historyGroup = sqliteGroups['history.db']!;
    classifiedItems['history.db'] = PhysicalItemRecord(
      id: 'history.db',
      displayName: '阅读历史与收藏元数据 (history.db)',
      group: 'C',
      totalBytes: historyGroup.totalBytes,
      fileCount: historyGroup.fileCount,
      matchedRootPaths: [historyGroup.mainDbPath],
      dbGroup: historyGroup,
      dbRecordCountUnavailableReason: '并发安全降级，行数不可用',
    );

    // 13. local_favorite.db
    final favDbGroup = sqliteGroups['local_favorite.db']!;
    classifiedItems['local_favorite.db'] = PhysicalItemRecord(
      id: 'local_favorite.db',
      displayName: '本地收藏夹数据库 (local_favorite.db)',
      group: 'C',
      totalBytes: favDbGroup.totalBytes,
      fileCount: favDbGroup.fileCount,
      matchedRootPaths: [favDbGroup.mainDbPath],
      dbGroup: favDbGroup,
      note: '收藏漫画数（非数据库行数）',
    );

    // 14. tag_mapping.db
    final tagDbGroup = sqliteGroups['tag_mapping.db']!;
    classifiedItems['tag_mapping.db'] = PhysicalItemRecord(
      id: 'tag_mapping.db',
      displayName: '标签映射库 (tag_mapping.db)',
      group: 'C',
      totalBytes: tagDbGroup.totalBytes,
      fileCount: tagDbGroup.fileCount,
      matchedRootPaths: [tagDbGroup.mainDbPath],
      dbGroup: tagDbGroup,
      dbRecordCountUnavailableReason: '避免建表副作用，降级不可用',
    );

    // 15. cookie.db
    final cookieGroup = sqliteGroups['cookie.db']!;
    classifiedItems['cookie.db'] = PhysicalItemRecord(
      id: 'cookie.db',
      displayName: '会话凭据库 (cookie.db)',
      group: 'C',
      totalBytes: cookieGroup.totalBytes,
      fileCount: cookieGroup.fileCount,
      matchedRootPaths: [cookieGroup.mainDbPath],
      dbGroup: cookieGroup,
      dbRecordCountUnavailableReason: '降级不可用',
    );

    // 15b. reading_timeline.db
    final rtDbGroup = sqliteGroups['reading_timeline.db']!;
    classifiedItems['reading_timeline.db'] = PhysicalItemRecord(
      id: 'reading_timeline.db',
      displayName: '阅读时间线数据库 (reading_timeline.db)',
      group: 'C',
      totalBytes: rtDbGroup.totalBytes,
      fileCount: rtDbGroup.fileCount,
      matchedRootPaths: [rtDbGroup.mainDbPath],
      dbGroup: rtDbGroup,
      dbRecordCountUnavailableReason: 'ReadingTimelineManager 未初始化，行数不可用',
    );

    // 15c. comic_meta_cache.db
    final metaDbGroup = sqliteGroups['comic_meta_cache.db']!;
    classifiedItems['comic_meta_cache.db'] = PhysicalItemRecord(
      id: 'comic_meta_cache.db',
      displayName: '漫画元数据缓存 (comic_meta_cache.db)',
      group: 'C',
      totalBytes: metaDbGroup.totalBytes,
      fileCount: metaDbGroup.fileCount,
      matchedRootPaths: [metaDbGroup.mainDbPath],
      dbGroup: metaDbGroup,
      dbRecordCountUnavailableReason: 'ComicMetaCache 未初始化，行数不可用',
    );

    // 16. comic_sources_and_credentials
    classifiedItems['comic_sources_and_credentials'] = PhysicalItemRecord(
      id: 'comic_sources_and_credentials',
      displayName: '漫画源扩展脚本与凭据 (comic_source)',
      group: 'C',
      totalBytes: comicSourcesBytes,
      fileCount: comicSourcesCount,
      matchedRootPaths: [p.join(normData, 'comic_source')],
    );

    // 17. app_configuration
    classifiedItems['app_configuration'] = PhysicalItemRecord(
      id: 'app_configuration',
      displayName: '核心应用配置 (app_configuration)',
      group: 'C',
      totalBytes: appConfigBytes,
      fileCount: appConfigCount,
      matchedRootPaths: [normData],
      note: 'appdata.json, syncdata.json 等核心配置',
    );

    // --- iOS CONTAINER SPECIFIC (READ-ONLY) ---
    // 18. ios_inbox
    classifiedItems['ios_inbox'] = _buildIosCategoryItem(
      id: 'ios_inbox',
      displayName: '外部传入中转目录 (Inbox)',
      files: iosInboxFiles,
      rootPath: normDocs != null ? p.join(normDocs, 'Inbox') : '',
      note: '系统通过 AirDrop 或“用其他应用打开”接收的中转文件（纯只读）',
    );

    // 19. ios_documents_user_files
    classifiedItems['ios_documents_user_files'] = _buildIosCategoryItem(
      id: 'ios_documents_user_files',
      displayName: '用户文稿导入源文件 (Documents)',
      files: iosDocUserFiles,
      rootPath: normDocs ?? '',
      note: '通过“文件”App 拷入但未解压或解压后残留的原始漫画归档（纯只读，请前往“文件”App 管理）',
    );

    // 20. ios_webkit_data
    classifiedItems['ios_webkit_data'] = _buildIosCategoryItem(
      id: 'ios_webkit_data',
      displayName: 'WebKit 网页缓存与网站数据',
      files: iosWebKitFiles,
      rootPath: normLib != null ? p.join(normLib, 'WebKit') : p.join(normCache, 'WebKit'),
      note: '网页版漫画与 Cloudflare 验证产生的缓存及 LocalStorage（系统托管，纯只读）',
    );

    // 21. ios_http_storages
    classifiedItems['ios_http_storages'] = _buildIosCategoryItem(
      id: 'ios_http_storages',
      displayName: '系统网络缓存库 (HTTPStorages)',
      files: iosHttpStorageFiles,
      rootPath: normLib != null ? p.join(normLib, 'HTTPStorages') : '',
      note: '原生系统网络栈 SQLite 缓存库与 Cookie（系统托管，纯只读）',
    );

    // 22. ios_preferences
    classifiedItems['ios_preferences'] = _buildIosCategoryItem(
      id: 'ios_preferences',
      displayName: '系统偏好配置 (Preferences)',
      files: iosPreferencesFiles,
      rootPath: normLib != null ? p.join(normLib, 'Preferences') : '',
      note: '应用系统设置偏好 plist 文件（系统托管，纯只读）',
    );

    // 23. ios_tmp_files
    classifiedItems['ios_tmp_files'] = _buildIosCategoryItem(
      id: 'ios_tmp_files',
      displayName: '系统临时目录 (tmp)',
      files: iosTmpFiles,
      rootPath: normTmp ?? '',
      note: '系统分享暂存、选择器暂存等临时中转文件（系统托管，纯只读）',
    );

    // --- UNCLASSIFIED ROLLUP ---
    final unclassifiedRollup = buildDirectoryRollup(unclassifiedFiles, emptyUnclassifiedDirs);

    final status = errorCount > 0
        ? StorageScanStatus.partial
        : StorageScanStatus.complete;

    final topLevelMetrics = <TopLevelDirectoryMetric>[];
    if (normDocs != null) {
      topLevelMetrics.add(
        TopLevelDirectoryMetric(
          key: 'documents',
          displayName: '应用文稿目录 (Documents)',
          path: normDocs,
          bytes: docsTotalBytes,
          fileCount: docsTotalFiles,
        ),
      );
    }
    if (normLib != null || normData.isNotEmpty) {
      topLevelMetrics.add(
        TopLevelDirectoryMetric(
          key: 'library',
          displayName: '应用支持与缓存总目录 (Library)',
          path: normLib ?? normData,
          bytes: libTotalBytes,
          fileCount: libTotalFiles,
        ),
      );
    }
    if (normTmp != null) {
      topLevelMetrics.add(
        TopLevelDirectoryMetric(
          key: 'tmp',
          displayName: '系统临时目录 (tmp)',
          path: normTmp,
          bytes: tmpTotalBytes,
          fileCount: tmpTotalFiles,
        ),
      );
    }
    if (extTotalBytes > 0 || (normExternal != null && normExternal.isNotEmpty)) {
      topLevelMetrics.add(
        TopLevelDirectoryMetric(
          key: 'external',
          displayName: '容器外部独立存储',
          path: normLocal ?? (normExternal ?? '外部存储'),
          bytes: extTotalBytes,
          fileCount: extTotalFiles,
          isExternal: true,
        ),
      );
    }

    final containerTotalBytes = docsTotalBytes + libTotalBytes + tmpTotalBytes;
    final externalTotalBytes = extTotalBytes;

    stopwatch.stop();

    return StorageScanSnapshot(
      status: status,
      timestamp: DateTime.now(),
      durationMs: stopwatch.elapsedMilliseconds,
      scanRoots: roots,
      classifiedItems: classifiedItems,
      unclassifiedFiles: unclassifiedFiles,
      unclassifiedRollup: unclassifiedRollup,
      totalSuccessfulBytes: totalSuccessfulBytes,
      totalSuccessfulFiles: totalSuccessfulFiles,
      errorCount: errorCount,
      scanErrors: scanErrors,
      containerTotalBytes: containerTotalBytes,
      externalTotalBytes: externalTotalBytes,
      topLevelMetrics: topLevelMetrics,
    );
  }
}

class _MutableSubDir {
  final String name;
  final String fullPath;
  int bytes = 0;
  int fileCount = 0;

  _MutableSubDir(this.name, this.fullPath);
}

/// Result of a paginated directory listing.
class DirectorySliceResult {
  final List<StorageFileItem> items;
  final int totalCount;
  final int totalBytes;
  final bool hasMore;

  const DirectorySliceResult({
    required this.items,
    required this.totalCount,
    required this.totalBytes,
    required this.hasMore,
  });
}

/// Result of reading truncated text file.
class TruncatedTextResult {
  final String text;
  final int totalBytes;
  final bool isTruncated;

  const TruncatedTextResult({
    required this.text,
    required this.totalBytes,
    required this.isTruncated,
  });
}

/// Summary of a SQLite table for read-only inspection.
class SqliteTableSummary {
  final String name;
  final int rowCount;
  final int columnCount;
  final List<String> columnNames;

  const SqliteTableSummary({
    required this.name,
    required this.rowCount,
    required this.columnCount,
    required this.columnNames,
  });
}

/// Table row data result for read-only inspection.
class SqliteTableDataResult {
  final List<String> columns;
  final List<List<dynamic>> rows;
  final int totalRows;
  final String? error;

  const SqliteTableDataResult({
    required this.columns,
    required this.rows,
    required this.totalRows,
    this.error,
  });
}

/// Asynchronous directory reader with in-memory session caching,
/// 64 KB text truncation, and background Isolate read-only SQLite inspection.
class StorageDirectoryReader {
  // In-memory cache for active directory browsing sessions: dirPath -> List<StorageFileItem>
  static final Map<String, List<StorageFileItem>> _activeSessions = {};

  /// Clear session cache for a directory when leaving the page.
  static void clearSession(String dirPath) {
    _activeSessions.remove(StorageScanner.normalizePath(dirPath));
  }

  /// Clear all browsing sessions.
  static void clearAllSessions() {
    _activeSessions.clear();
  }

  /// Asynchronously fetch a paginated slice of files in [dirPath].
  ///
  /// Traversal, stat and sorting are executed in a background Isolate.
  /// Subsequent calls for the same [dirPath] reuse the existing in-memory session
  /// slice without re-scanning the directory on disk.
  static Future<DirectorySliceResult> fetchSlice(
    String dirPath, {
    int offset = 0,
    int limit = 50,
    String categoryId = 'unclassified',
    bool forceRefresh = false,
  }) async {
    final normDir = StorageScanner.normalizePath(dirPath);
    List<StorageFileItem> allItems;

    if (!forceRefresh && _activeSessions.containsKey(normDir)) {
      allItems = _activeSessions[normDir]!;
    } else {
      allItems = await Isolate.run(() => _scanDirectoryItems(normDir, categoryId));
      _activeSessions[normDir] = allItems;
    }

    final totalCount = allItems.length;
    final totalBytes = allItems.fold<int>(0, (sum, f) => sum + f.bytes);
    final slice = allItems.skip(offset).take(limit).toList();
    final hasMore = (offset + limit) < totalCount;

    return DirectorySliceResult(
      items: slice,
      totalCount: totalCount,
      totalBytes: totalBytes,
      hasMore: hasMore,
    );
  }

  /// Internal synchronous scan inside background Isolate.
  static List<StorageFileItem> _scanDirectoryItems(String dirPath, String categoryId) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];

    final result = <StorageFileItem>[];
    try {
      final entities = dir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is Link) continue;

        final normPath = StorageScanner.normalizePath(entity.path);
        final name = p.basename(normPath);

        if (entity is Directory) {
          int dirBytes = 0;
          int childCount = 0;
          try {
            for (final child in entity.listSync(recursive: true, followLinks: false)) {
              if (child is File) {
                childCount++;
                try {
                  dirBytes += child.lengthSync();
                } catch (_) {}
              }
            }
          } catch (_) {}

          DateTime? modTime;
          try {
            modTime = entity.statSync().modified;
          } catch (_) {}

          result.add(
            StorageFileItem(
              path: normPath,
              name: name,
              bytes: dirBytes,
              extension: '',
              directoryPath: dirPath,
              categoryId: categoryId,
              recognitionStatus: categoryId == 'unclassified'
                  ? 'pending_confirmation'
                  : 'identified',
              modifiedTime: modTime,
              isDirectory: true,
              childFileCount: childCount,
            ),
          );
        } else if (entity is File) {
          int fileBytes = 0;
          DateTime? modTime;
          try {
            final stat = entity.statSync();
            fileBytes = stat.size;
            modTime = stat.modified;
          } catch (_) {}

          final ext = p.extension(name);
          result.add(
            StorageFileItem(
              path: normPath,
              name: name,
              bytes: fileBytes,
              extension: ext,
              directoryPath: dirPath,
              categoryId: categoryId,
              recognitionStatus: categoryId == 'unclassified'
                  ? 'pending_confirmation'
                  : 'identified',
              modifiedTime: modTime,
              isDirectory: false,
            ),
          );
        }
      }
    } catch (_) {}

    // Sort: directories first (by name), then files descending by bytes
    result.sort((a, b) {
      if (a.isDirectory && !b.isDirectory) return -1;
      if (!a.isDirectory && b.isDirectory) return 1;
      if (a.isDirectory && b.isDirectory) {
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return b.bytes.compareTo(a.bytes);
    });

    return result;
  }

  /// Truncated text reader using RandomAccessFile with 64 KB raw byte limit.
  /// Decodes with UTF-8 allowMalformed: true to prevent boundary crash.
  static Future<TruncatedTextResult> readTruncatedText(
    String filePath, {
    int maxBytes = 64 * 1024,
  }) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const TruncatedTextResult(
        text: '文件不存在',
        totalBytes: 0,
        isTruncated: false,
      );
    }

    try {
      final raf = await file.open(mode: FileMode.read);
      try {
        final length = await raf.length();
        final bytesToRead = math.min(length, maxBytes);
        final buffer = await raf.read(bytesToRead);
        final text = utf8.decode(buffer, allowMalformed: true);
        return TruncatedTextResult(
          text: text,
          totalBytes: length,
          isTruncated: length > maxBytes,
        );
      } finally {
        await raf.close();
      }
    } catch (e) {
      return TruncatedTextResult(
        text: '读取文件失败: $e',
        totalBytes: 0,
        isTruncated: false,
      );
    }
  }

  /// Asynchronously retrieve list of tables from SQLite database in a background Isolate.
  /// Uses OpenMode.readOnly, PRAGMA query_only = ON;, PRAGMA busy_timeout = 3000;,
  /// and immediately disposes connection.
  static Future<List<SqliteTableSummary>> inspectSqliteTables(String dbPath) async {
    return await Isolate.run(() {
      final file = File(dbPath);
      if (!file.existsSync()) return <SqliteTableSummary>[];

      Database? db;
      try {
        db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
        db.execute('PRAGMA query_only = ON;');
        db.execute('PRAGMA busy_timeout = 3000;');

        final tablesRes = db.select('''
          SELECT name FROM sqlite_master
          WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
          ORDER BY name ASC;
        ''');

        final summaries = <SqliteTableSummary>[];
        for (final row in tablesRes) {
          final tableName = row['name'] as String;
          int rowCount = 0;
          try {
            final countRes = db.select('SELECT count(*) FROM "$tableName"');
            if (countRes.isNotEmpty) {
              rowCount = countRes.first.values.first as int? ?? 0;
            }
          } catch (_) {}

          final cols = <String>[];
          try {
            final colRes = db.select('PRAGMA table_info("$tableName")');
            for (final c in colRes) {
              cols.add(c['name'] as String? ?? '');
            }
          } catch (_) {}

          summaries.add(
            SqliteTableSummary(
              name: tableName,
              rowCount: rowCount,
              columnCount: cols.length,
              columnNames: cols,
            ),
          );
        }
        return summaries;
      } catch (_) {
        return <SqliteTableSummary>[];
      } finally {
        db?.dispose();
      }
    });
  }

  /// Asynchronously query SQLite table rows in a background Isolate with strict pagination.
  /// Uses OpenMode.readOnly, PRAGMA query_only = ON;, PRAGMA busy_timeout = 3000;,
  /// and immediately disposes connection.
  static Future<SqliteTableDataResult> querySqliteTableRows(
    String dbPath,
    String tableName, {
    int offset = 0,
    int limit = 50,
  }) async {
    return await Isolate.run(() {
      final file = File(dbPath);
      if (!file.existsSync()) {
        return const SqliteTableDataResult(
          columns: [],
          rows: [],
          totalRows: 0,
          error: '数据库文件不存在',
        );
      }

      Database? db;
      try {
        db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
        db.execute('PRAGMA query_only = ON;');
        db.execute('PRAGMA busy_timeout = 3000;');

        final colRes = db.select('PRAGMA table_info("$tableName")');
        final columns = colRes.map((c) => c['name'] as String? ?? '').toList();

        int totalRows = 0;
        try {
          final countRes = db.select('SELECT count(*) FROM "$tableName"');
          if (countRes.isNotEmpty) {
            totalRows = countRes.first.values.first as int? ?? 0;
          }
        } catch (_) {}

        final dataRes = db.select(
          'SELECT * FROM "$tableName" LIMIT ? OFFSET ?;',
          [limit, offset],
        );

        final rows = <List<dynamic>>[];
        for (final row in dataRes) {
          final rowList = <dynamic>[];
          for (var i = 0; i < columns.length; i++) {
            rowList.add(row[i]);
          }
          rows.add(rowList);
        }

        return SqliteTableDataResult(
          columns: columns,
          rows: rows,
          totalRows: totalRows,
        );
      } on SqliteException catch (e) {
        return SqliteTableDataResult(
          columns: const [],
          rows: const [],
          totalRows: 0,
          error: e.resultCode == 5
              ? '数据库正在写入中，请稍后重试 (SQLITE_BUSY)'
              : e.message,
        );
      } catch (e) {
        return SqliteTableDataResult(
          columns: const [],
          rows: const [],
          totalRows: 0,
          error: e.toString(),
        );
      } finally {
        db?.dispose();
      }
    });
  }
}
