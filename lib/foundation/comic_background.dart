import 'package:flutter/material.dart' hide Row;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';

class ComicBackgroundItem {
  const ComicBackgroundItem({
    required this.id,
    required this.comicId,
    required this.sourceKey,
    required this.fileName,
    this.cacheFileName,
    this.cropLeft = 0.0,
    this.cropTop = 0.0,
    this.cropRight = 1.0,
    this.cropBottom = 1.0,
    required this.focalX,
    required this.focalY,
    required this.scale,
    required this.isSelected,
    required this.createdAt,
  });

  factory ComicBackgroundItem.fromRow(Row row) {
    double safeDouble(dynamic val, double fallback) {
      final d = (val as num?)?.toDouble();
      return (d != null && d.isFinite && !d.isNaN) ? d : fallback;
    }

    final cropLeft = safeDouble(row['crop_left'], 0.0).clamp(0.0, 1.0);
    final cropTop = safeDouble(row['crop_top'], 0.0).clamp(0.0, 1.0);
    final cropRight = safeDouble(row['crop_right'], 1.0).clamp(0.0, 1.0);
    final cropBottom = safeDouble(row['crop_bottom'], 1.0).clamp(0.0, 1.0);
    final focalX = safeDouble(row['focal_x'], 0.5).clamp(0.0, 1.0);
    final focalY = safeDouble(row['focal_y'], 0.5).clamp(0.0, 1.0);
    final scale = safeDouble(row['scale'], 1.0).clamp(0.85, 2.0);

    return ComicBackgroundItem(
      id: row['id'] as String,
      comicId: row['comic_id'] as String,
      sourceKey: row['source_key'] as String,
      fileName: row['file_name'] as String,
      cacheFileName: row['cache_file_name'] as String?,
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      focalX: focalX,
      focalY: focalY,
      scale: scale,
      isSelected: (row['is_selected'] as int?) == 1,
      createdAt: row['created_at'] as int,
    );
  }

  final String id;
  final String comicId;
  final String sourceKey;
  final String fileName;
  final String? cacheFileName;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final double focalX;
  final double focalY;
  final double scale;
  final bool isSelected;
  final int createdAt;

  Rect get preferredCropRect =>
      Rect.fromLTRB(cropLeft, cropTop, cropRight, cropBottom);

  Alignment get alignment {
    final x = (focalX.isFinite && !focalX.isNaN ? focalX : 0.5).clamp(0.0, 1.0);
    final y = (focalY.isFinite && !focalY.isNaN ? focalY : 0.5).clamp(0.0, 1.0);
    return Alignment(x * 2.0 - 1.0, y * 2.0 - 1.0);
  }

  ComicBackgroundItem copyWith({
    String? id,
    String? comicId,
    String? sourceKey,
    String? fileName,
    String? cacheFileName,
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    double? focalX,
    double? focalY,
    double? scale,
    bool? isSelected,
    int? createdAt,
  }) {
    return ComicBackgroundItem(
      id: id ?? this.id,
      comicId: comicId ?? this.comicId,
      sourceKey: sourceKey ?? this.sourceKey,
      fileName: fileName ?? this.fileName,
      cacheFileName: cacheFileName ?? this.cacheFileName,
      cropLeft: cropLeft ?? this.cropLeft,
      cropTop: cropTop ?? this.cropTop,
      cropRight: cropRight ?? this.cropRight,
      cropBottom: cropBottom ?? this.cropBottom,
      focalX: focalX ?? this.focalX,
      focalY: focalY ?? this.focalY,
      scale: scale ?? this.scale,
      isSelected: isSelected ?? this.isSelected,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  String getFilePath() {
    return FilePath.join(App.dataPath, 'custom_backgrounds', comicId, fileName);
  }

  String? getCacheFilePath() {
    if (cacheFileName == null || cacheFileName!.isEmpty) {
      return null;
    }
    return FilePath.join(
      App.dataPath,
      'custom_backgrounds',
      comicId,
      cacheFileName!,
    );
  }

  File get file => File(getFilePath());

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'comic_id': comicId,
      'source_key': sourceKey,
      'file_name': fileName,
      'cache_file_name': cacheFileName,
      'crop_left': cropLeft,
      'crop_top': cropTop,
      'crop_right': cropRight,
      'crop_bottom': cropBottom,
      'focal_x': focalX,
      'focal_y': focalY,
      'scale': scale,
      'is_selected': isSelected ? 1 : 0,
      'created_at': createdAt,
    };
  }
}

class ComicBackgroundManager {
  ComicBackgroundManager._();

  static final ComicBackgroundManager _instance = ComicBackgroundManager._();

  factory ComicBackgroundManager() => _instance;

  Future<List<ComicBackgroundItem>> getBackgrounds(
    String comicId,
    String sourceKey,
  ) async {
    final rows = LocalManager().db.select(
      '''
      SELECT *
      FROM comic_backgrounds
      WHERE comic_id = ? AND source_key = ?
      ORDER BY created_at ASC
      ;
      ''',
      [comicId, sourceKey],
    );
    return Future.value(rows.map(ComicBackgroundItem.fromRow).toList());
  }

  Future<List<ComicBackgroundItem>> getSelectedBackgrounds(
    String comicId,
    String sourceKey,
  ) async {
    final rows = LocalManager().db.select(
      '''
      SELECT *
      FROM comic_backgrounds
      WHERE comic_id = ? AND source_key = ? AND is_selected = 1
      ORDER BY created_at ASC
      LIMIT 4
      ;
      ''',
      [comicId, sourceKey],
    );
    return Future.value(rows.map(ComicBackgroundItem.fromRow).toList());
  }

  Future<ComicBackgroundItem> addBackgroundFromFile({
    required String comicId,
    required String sourceKey,
    required File sourceFile,
    double focalX = 0.5,
    double focalY = 0.5,
    double scale = 1.0,
    double cropLeft = 0.0,
    double cropTop = 0.0,
    double cropRight = 1.0,
    double cropBottom = 1.0,
    String? cacheFileName,
  }) async {
    if (!await sourceFile.exists()) {
      throw FileSystemException('Source file does not exist', sourceFile.path);
    }

    final dir = Directory(
      FilePath.join(App.dataPath, 'custom_backgrounds', comicId),
    );
    await dir.create(recursive: true);

    final originalName = sourceFile.uri.pathSegments.isNotEmpty
        ? sourceFile.uri.pathSegments.last
        : 'background';
    final safeName = originalName.isEmpty ? 'background' : originalName;
    final detectedType = detectFileType(await sourceFile.readAsBytes());
    final extension = detectedType.ext.isNotEmpty ? detectedType.ext : '.png';
    final baseName = safeName.contains('.')
        ? safeName.substring(0, safeName.lastIndexOf('.'))
        : safeName;
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final fileName = '${baseName}_$suffix$extension';
    final targetFile = File(FilePath.join(dir.path, fileName));
    await sourceFile.copy(targetFile.path);

    final createdAt = DateTime.now().millisecondsSinceEpoch;
    final id = '${comicId}_${sourceKey}_${createdAt}_$suffix';
    final normalizedFocalX = focalX.clamp(0.0, 1.0);
    final normalizedFocalY = focalY.clamp(0.0, 1.0);

    LocalManager().db.execute(
      '''
      INSERT INTO comic_backgrounds (
        id,
        comic_id,
        source_key,
        file_name,
        cache_file_name,
        crop_left,
        crop_top,
        crop_right,
        crop_bottom,
        focal_x,
        focal_y,
        scale,
        is_selected,
        created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        id,
        comicId,
        sourceKey,
        fileName,
        cacheFileName,
        cropLeft.clamp(0.0, 1.0),
        cropTop.clamp(0.0, 1.0),
        cropRight.clamp(0.0, 1.0),
        cropBottom.clamp(0.0, 1.0),
        normalizedFocalX,
        normalizedFocalY,
        scale,
        1,
        createdAt,
      ],
    );

    return ComicBackgroundItem(
      id: id,
      comicId: comicId,
      sourceKey: sourceKey,
      fileName: fileName,
      cacheFileName: cacheFileName,
      cropLeft: cropLeft.clamp(0.0, 1.0),
      cropTop: cropTop.clamp(0.0, 1.0),
      cropRight: cropRight.clamp(0.0, 1.0),
      cropBottom: cropBottom.clamp(0.0, 1.0),
      focalX: normalizedFocalX,
      focalY: normalizedFocalY,
      scale: scale,
      isSelected: true,
      createdAt: createdAt,
    );
  }

  Future<ComicBackgroundItem> addBackgroundFromCapturedImage({
    required String comicId,
    required String sourceKey,
    required Uint8List rawImageBytes,
    required double cropLeft,
    required double cropTop,
    required double cropRight,
    required double cropBottom,
    required double focalX,
    required double focalY,
    Uint8List? cachedSliceBytes,
    double scale = 1.0,
  }) async {
    if (rawImageBytes.isEmpty) {
      throw const FormatException('Captured raw image bytes are empty.');
    }

    final dir = Directory(
      FilePath.join(App.dataPath, 'custom_backgrounds', comicId),
    );
    await dir.create(recursive: true);

    final createdAt = DateTime.now().millisecondsSinceEpoch;
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final rawType = detectFileType(rawImageBytes);
    final rawExtension = rawType.ext.isNotEmpty ? rawType.ext : '.png';
    final rawFileName = 'raw_$timestamp$rawExtension';
    final rawTargetFile = File(FilePath.join(dir.path, rawFileName));
    await rawTargetFile.writeAsBytes(rawImageBytes);

    String? cacheFileName;
    if (cachedSliceBytes != null && cachedSliceBytes.isNotEmpty) {
      final cacheType = detectFileType(cachedSliceBytes);
      final cacheExtension = cacheType.ext.isNotEmpty ? cacheType.ext : '.png';
      cacheFileName = 'cache_$timestamp$cacheExtension';
      final cacheFile = File(FilePath.join(dir.path, cacheFileName));
      await cacheFile.writeAsBytes(cachedSliceBytes);
    }

    final id = '${comicId}_${sourceKey}_${createdAt}_$timestamp';
    final normalizedCropLeft = cropLeft.clamp(0.0, 1.0);
    final normalizedCropTop = cropTop.clamp(0.0, 1.0);
    final normalizedCropRight = cropRight.clamp(0.0, 1.0);
    final normalizedCropBottom = cropBottom.clamp(0.0, 1.0);
    final normalizedFocalX = focalX.clamp(0.0, 1.0);
    final normalizedFocalY = focalY.clamp(0.0, 1.0);
    final normalizedScale = scale.clamp(0.85, 2.0);

    LocalManager().db.execute(
      '''
      INSERT INTO comic_backgrounds (
        id,
        comic_id,
        source_key,
        file_name,
        cache_file_name,
        crop_left,
        crop_top,
        crop_right,
        crop_bottom,
        focal_x,
        focal_y,
        scale,
        is_selected,
        created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        id,
        comicId,
        sourceKey,
        rawFileName,
        cacheFileName,
        normalizedCropLeft,
        normalizedCropTop,
        normalizedCropRight,
        normalizedCropBottom,
        normalizedFocalX,
        normalizedFocalY,
        normalizedScale,
        1,
        createdAt,
      ],
    );

    return ComicBackgroundItem(
      id: id,
      comicId: comicId,
      sourceKey: sourceKey,
      fileName: rawFileName,
      cacheFileName: cacheFileName,
      cropLeft: normalizedCropLeft,
      cropTop: normalizedCropTop,
      cropRight: normalizedCropRight,
      cropBottom: normalizedCropBottom,
      focalX: normalizedFocalX,
      focalY: normalizedFocalY,
      scale: normalizedScale,
      isSelected: true,
      createdAt: createdAt,
    );
  }

  Future<void> ensureDefaultCoverBackground({
    required String comicId,
    required String sourceKey,
    required String? coverUrl,
  }) async {
    final items = await getBackgrounds(comicId, sourceKey);
    if (items.isNotEmpty) {
      return;
    }
    if (coverUrl == null || coverUrl.isEmpty) {
      return;
    }

    Uint8List? bytes;
    // Detail background is Ken Burns-zoomed: fetch the
    // original-resolution cover variant when available, falling
    // back to the stored (thumbnail) URL on failure.
    final highRes = highResCoverUrl(coverUrl);
    for (final candidate in [if (highRes != null) highRes, coverUrl]) {
      try {
        final stream = ImageDownloader.loadThumbnail(
          candidate,
          sourceKey,
          comicId,
        );
        await for (final progress in stream) {
          if (progress.imageBytes != null) {
            bytes = progress.imageBytes;
            break;
          }
        }
      } catch (_) {
        bytes = null;
      }
      if (bytes != null && bytes.isNotEmpty) break;
    }
    if (bytes == null || bytes.isEmpty) {
      return;
    }

    final tempFile = File(
      '${App.cachePath}/default_cover_bg_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await tempFile.parent.create(recursive: true);
    await tempFile.writeAsBytes(bytes);
    try {
      await addBackgroundFromFile(
        comicId: comicId,
        sourceKey: sourceKey,
        sourceFile: tempFile,
        focalX: 0.5,
        focalY: 0.3,
        scale: 1.0,
      );
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  Future<void> updateFocalPoint(String id, double focalX, double focalY) async {
    final normalizedFocalX = focalX.clamp(0.0, 1.0);
    final normalizedFocalY = focalY.clamp(0.0, 1.0);
    LocalManager().db.execute(
      'UPDATE comic_backgrounds SET focal_x = ?, focal_y = ? WHERE id = ?;',
      [normalizedFocalX, normalizedFocalY, id],
    );
  }

  Future<void> updateFocalAndScale(
    String id,
    double focalX,
    double focalY,
    double scale,
  ) async {
    final normalizedFocalX = focalX.clamp(0.0, 1.0);
    final normalizedFocalY = focalY.clamp(0.0, 1.0);
    LocalManager().db.execute(
      'UPDATE comic_backgrounds SET focal_x = ?, focal_y = ?, scale = ? WHERE id = ?;',
      [normalizedFocalX, normalizedFocalY, scale, id],
    );
  }

  Future<void> updateCacheSlice(String id, Uint8List sliceBytes) async {
    final rows = LocalManager().db.select(
      'SELECT comic_id, cache_file_name FROM comic_backgrounds WHERE id = ? LIMIT 1;',
      [id],
    );
    if (rows.isEmpty) return;
    final comicId = rows.first['comic_id'] as String;
    final cacheFileName = rows.first['cache_file_name'] as String?;
    if (cacheFileName == null || cacheFileName.isEmpty) return;
    final cachePath = FilePath.join(
      App.dataPath,
      'custom_backgrounds',
      comicId,
      cacheFileName,
    );
    final file = File(cachePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(sliceBytes);
  }

  Future<void> updateCropAndFocal({
    required String id,
    required double cropLeft,
    required double cropTop,
    required double cropRight,
    required double cropBottom,
    required double focalX,
    required double focalY,
    required double scale,
  }) async {
    LocalManager().db.execute(
      'UPDATE comic_backgrounds SET '
      'crop_left = ?, crop_top = ?, crop_right = ?, crop_bottom = ?, '
      'focal_x = ?, focal_y = ?, scale = ? WHERE id = ?;',
      [
        cropLeft.clamp(0.0, 1.0),
        cropTop.clamp(0.0, 1.0),
        cropRight.clamp(0.0, 1.0),
        cropBottom.clamp(0.0, 1.0),
        focalX.clamp(0.0, 1.0),
        focalY.clamp(0.0, 1.0),
        scale.clamp(0.85, 2.0),
        id,
      ],
    );
  }

  Future<void> reorderActiveBackgrounds(List<String> orderedIds) async {
    final baseTime = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < orderedIds.length; i++) {
      LocalManager().db.execute(
        'UPDATE comic_backgrounds SET created_at = ? WHERE id = ?;',
        [baseTime + i * 100, orderedIds[i]],
      );
    }
  }

  Future<void> toggleSelect(String id, bool selected) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    LocalManager().db.execute(
      selected
          ? 'UPDATE comic_backgrounds SET is_selected = ?, created_at = ? WHERE id = ?;'
          : 'UPDATE comic_backgrounds SET is_selected = ? WHERE id = ?;',
      selected ? [1, now, id] : [0, id],
    );
  }

  Future<void> deleteBackground(String id) async {
    final rows = LocalManager().db.select(
      'SELECT comic_id, file_name, cache_file_name FROM comic_backgrounds WHERE id = ? LIMIT 1;',
      [id],
    );
    if (rows.isNotEmpty) {
      final comicId = rows.first['comic_id'] as String;
      final fileName = rows.first['file_name'] as String;
      final cacheFileName = rows.first['cache_file_name'] as String?;
      final file = File(
        FilePath.join(App.dataPath, 'custom_backgrounds', comicId, fileName),
      );
      if (await file.exists()) {
        await file.delete();
      }
      if (cacheFileName != null && cacheFileName.isNotEmpty) {
        final cacheFile = File(
          FilePath.join(
            App.dataPath,
            'custom_backgrounds',
            comicId,
            cacheFileName,
          ),
        );
        if (await cacheFile.exists()) {
          await cacheFile.delete();
        }
      }
    }

    LocalManager().db.execute('DELETE FROM comic_backgrounds WHERE id = ?;', [
      id,
    ]);
  }
}
