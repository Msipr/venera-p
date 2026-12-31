import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'logical_page.dart';
import 'processing_recipe.dart';

/// Cached processed logical page artifact.
class CachedProcessedPage {
  const CachedProcessedPage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.isCropped,
    required this.recipeKey,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final bool isCropped;
  final String recipeKey;
}

/// Separate memory + optional disk cache for processed logical pages.
///
/// Strictly isolated from raw comic files and `CacheManager` raw `comic_page`
/// entries so original images are never modified or overwritten.
class ProcessedImageCache {
  ProcessedImageCache({
    this.maxMemoryBytes = 64 * 1024 * 1024,
    this.maxDiskBytes = 256 * 1024 * 1024,
    String? diskCacheDirPath,
  }) : _diskCacheDirPath = diskCacheDirPath;

  final int maxMemoryBytes;
  final int maxDiskBytes;
  final String? _diskCacheDirPath;

  final LinkedHashMap<String, CachedProcessedPage> _memory =
      LinkedHashMap<String, CachedProcessedPage>();
  int _memoryBytes = 0;

  int get memoryEntryCount => _memory.length;
  int get memoryBytes => _memoryBytes;

  static String buildKey({
    required LogicalPageRef page,
    required String recipeKey,
    int algorithmVersion = kImageProcessingAlgorithmVersion,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) {
    final effectiveBox = targetBox ?? page.targetBox;
    final effectiveWidth = targetWidth ?? page.targetWidth;
    final String widthSegment;
    if (effectiveBox != null && effectiveBox.isValid) {
      widthSegment = effectiveBox.cacheSegment;
    } else if (effectiveWidth != null && effectiveWidth > 0) {
      widthSegment = 'w$effectiveWidth';
    } else {
      widthSegment = 'orig';
    }
    final raw =
        'v$algorithmVersion|${page.logicalPageId}|${page.cropSegment}|$widthSegment|$recipeKey';
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 32);
  }

  CachedProcessedPage? getFromMemory(String key) {
    final entry = _memory.remove(key);
    if (entry == null) return null;
    _memory[key] = entry;
    return entry;
  }

  Future<CachedProcessedPage?> get(String key) async {
    final mem = getFromMemory(key);
    if (mem != null) return mem;
    final dirPath = _diskCacheDirPath;
    if (dirPath == null || dirPath.isEmpty) return null;
    try {
      final metaFile = File('$dirPath/$key.json');
      final binFile = File('$dirPath/$key.png');
      if (!await metaFile.exists() || !await binFile.exists()) {
        return null;
      }
      final metaJson = jsonDecode(await metaFile.readAsString());
      if (metaJson is! Map) return null;
      final bytes = await binFile.readAsBytes();
      if (bytes.isEmpty) return null;
      final entry = CachedProcessedPage(
        bytes: bytes,
        width: (metaJson['width'] as num?)?.toInt() ?? 0,
        height: (metaJson['height'] as num?)?.toInt() ?? 0,
        isCropped: metaJson['isCropped'] == true,
        recipeKey: metaJson['recipeKey']?.toString() ?? '',
      );
      _putInMemory(key, entry);
      return entry;
    } catch (_) {
      return null;
    }
  }

  Future<void> put(String key, CachedProcessedPage value) async {
    if (value.bytes.isEmpty) return;
    _putInMemory(key, value);
    final dirPath = _diskCacheDirPath;
    if (dirPath == null || dirPath.isEmpty) return;
    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final binFile = File('$dirPath/$key.png');
      final metaFile = File('$dirPath/$key.json');
      await binFile.writeAsBytes(value.bytes, flush: false);
      await metaFile.writeAsString(
        jsonEncode({
          'width': value.width,
          'height': value.height,
          'isCropped': value.isCropped,
          'recipeKey': value.recipeKey,
          'ts': DateTime.now().millisecondsSinceEpoch,
        }),
        flush: false,
      );
      await _trimDiskIfNeeded(dir);
    } catch (_) {
      // Cache write errors must never block reader rendering.
    }
  }

  void _putInMemory(String key, CachedProcessedPage value) {
    final existing = _memory.remove(key);
    if (existing != null) {
      _memoryBytes -= existing.bytes.length;
    }
    if (value.bytes.length > maxMemoryBytes && maxMemoryBytes > 0) {
      return;
    }
    _memory[key] = value;
    _memoryBytes += value.bytes.length;
    while (_memoryBytes > maxMemoryBytes && _memory.isNotEmpty) {
      final oldestKey = _memory.keys.first;
      final removed = _memory.remove(oldestKey);
      if (removed != null) {
        _memoryBytes -= removed.bytes.length;
      }
    }
  }

  Future<void> _trimDiskIfNeeded(Directory dir) async {
    if (maxDiskBytes <= 0) return;
    try {
      final files = <FileStat, File>{};
      int total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.png')) {
          final stat = await entity.stat();
          total += stat.size;
          files[stat] = entity;
        }
      }
      if (total <= maxDiskBytes) return;
      final sorted = files.entries.toList()
        ..sort((a, b) => a.key.modified.compareTo(b.key.modified));
      for (final item in sorted) {
        if (total <= maxDiskBytes) break;
        total -= item.key.size;
        final pngPath = item.value.path;
        final metaPath = '${pngPath.substring(0, pngPath.length - 4)}.json';
        try {
          await item.value.delete();
        } catch (_) {}
        try {
          final mf = File(metaPath);
          if (await mf.exists()) {
            await mf.delete();
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> clear() async {
    _memory.clear();
    _memoryBytes = 0;
    final dirPath = _diskCacheDirPath;
    if (dirPath == null || dirPath.isEmpty) return;
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
