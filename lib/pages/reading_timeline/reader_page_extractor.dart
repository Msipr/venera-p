import 'dart:async';
import 'package:venera/utils/translations.dart';

import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/reading_timeline/attachment_validator.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/reading_timeline/reader_timeline_context.dart';
import 'package:venera/utils/io.dart';

enum PageImageExtractStatus {
  success,
  cacheMiss,
  downloadFailed,
  cannotSafelyDescramble,
  emptyOrCorrupt,
}

class PageImageExtractResult {
  final Uint8List? bytes;
  final PageImageExtractStatus status;
  final String? message;

  const PageImageExtractResult({
    this.bytes,
    required this.status,
    this.message,
  });

  bool get isSuccess =>
      status == PageImageExtractStatus.success &&
      bytes != null &&
      bytes!.isNotEmpty;
}

typedef LocalBytesReader = Future<Uint8List?> Function(String imageKey);
typedef DiskCacheBytesReader = Future<Uint8List?> Function(String cacheKey);
typedef RemoteImageFetcher = Future<Uint8List?> Function({
  required String imageKey,
  required String? sourceKey,
  required String cid,
  required String eid,
});
typedef CustomImageProcessingRunner = Future<Uint8List?> Function({
  required Uint8List imageBytes,
  required String cid,
  required String eid,
  required int page,
  required String? sourceKey,
  required String script,
});

/// Independent extractor fetching full-resolution single-page bytes for Timeline attachments.
///
/// Priority: local file / disk cache first; on cache miss for remote pages, reuses
/// `ImageDownloader.consumeComicImage` (preserving source auth, headers, retries, and cache write),
/// then applies `processImage` descrambling and decodable image validation before staging.
class ReaderPageImageExtractor {
  final LocalBytesReader _readLocalBytes;
  final DiskCacheBytesReader _readDiskCacheBytes;
  final RemoteImageFetcher _fetchRemoteBytes;
  final ImageDimensionsProbe? _imageProbe;
  final Duration _networkTimeout;
  final bool Function() _isCustomProcessingEnabled;
  final String Function() _customProcessingScript;
  final CustomImageProcessingRunner _runCustomProcessing;

  ReaderPageImageExtractor({
    LocalBytesReader? readLocalBytes,
    DiskCacheBytesReader? readDiskCacheBytes,
    RemoteImageFetcher? fetchRemoteBytes,
    ImageDimensionsProbe? imageProbe,
    Duration networkTimeout = const Duration(seconds: 25),
    bool Function()? isCustomProcessingEnabled,
    String Function()? customProcessingScript,
    CustomImageProcessingRunner? runCustomProcessing,
  }) : _readLocalBytes = readLocalBytes ?? _defaultReadLocalBytes,
       _readDiskCacheBytes =
           readDiskCacheBytes ?? _defaultReadDiskCacheBytes,
       _fetchRemoteBytes = fetchRemoteBytes ?? _defaultFetchRemoteBytes,
       _imageProbe = imageProbe,
       _networkTimeout = networkTimeout,
       _isCustomProcessingEnabled =
           isCustomProcessingEnabled ?? _defaultIsCustomProcessingEnabled,
       _customProcessingScript =
           customProcessingScript ?? _defaultCustomProcessingScript,
       _runCustomProcessing =
           runCustomProcessing ?? _defaultRunCustomProcessing;

  static Future<Uint8List?> _defaultReadLocalBytes(String imageKey) async {
    final path = imageKey.startsWith('file://')
        ? imageKey.substring(7)
        : imageKey;
    final file = File(path);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  }

  static Future<Uint8List?> _defaultReadDiskCacheBytes(String cacheKey) async {
    final cache = await CacheManager().findCache(cacheKey);
    if (cache == null) return null;
    final bytes = await cache.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  }

  static Future<Uint8List?> _defaultFetchRemoteBytes({
    required String imageKey,
    required String? sourceKey,
    required String cid,
    required String eid,
  }) async {
    return ImageDownloader.consumeComicImage(
      imageKey: imageKey,
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      kind: ImageConsumerKind.foreground,
    );
  }

  static bool _defaultIsCustomProcessingEnabled() =>
      appdata.settings['enableCustomImageProcessing'] == true;

  static String _defaultCustomProcessingScript() =>
      appdata.settings['customImageProcessing']?.toString() ?? '';

  static Future<Uint8List?> _defaultRunCustomProcessing({
    required Uint8List imageBytes,
    required String cid,
    required String eid,
    required int page,
    required String? sourceKey,
    required String script,
  }) async {
    final func = JsEngine().runCode('''
      (() => {
        $script
        return processImage;
      })()
    ''');
    if (func is! JSInvokable) {
      return null;
    }
    final autoFreeFunc = JSAutoFreeFunction(func);
    final result = autoFreeFunc([imageBytes, cid, eid, page, sourceKey]);
    if (result is Uint8List) {
      return result;
    }
    if (result is Future) {
      final resolved = await result.timeout(const Duration(seconds: 5));
      if (resolved is Uint8List) {
        return resolved;
      }
      return null;
    }
    if (result is Map) {
      final image = result['image'];
      if (image is Uint8List) {
        return image;
      }
      if (image is Future) {
        final resolved = await image.timeout(const Duration(seconds: 5));
        if (resolved is Uint8List) {
          return resolved;
        }
      }
    }
    return null;
  }

  /// Resolves cache key matching `ReaderImageProvider.diskCacheKey`.
  static String buildCacheKey({
    required String imageKey,
    required String sourceKey,
    required String cid,
    required String eid,
  }) {
    final providerSourceKey = sourceKey == 'local'
        ? null
        : (ComicSource.find(sourceKey)?.key ?? sourceKey);
    return ImageDownloader.comicImageCacheKey(
      imageKey,
      providerSourceKey,
      cid,
      eid,
    );
  }

  /// Extracts safe, full-resolution bytes for [candidate] under [context].
  Future<PageImageExtractResult> extractCandidateBytes({
    required ReaderTimelineContext context,
    required ReaderPageCandidate candidate,
  }) async {
    Uint8List? rawBytes;
    final imageKey = candidate.imageKey;

    try {
      if (imageKey.startsWith('file://')) {
        rawBytes = await _readLocalBytes(imageKey);
        if (rawBytes == null || rawBytes.isEmpty) {
          return PageImageExtractResult(
            status: PageImageExtractStatus.cacheMiss,
            message: '本地图片文件不存在或为空，你可以直接输入文字或从其他来源选择图片。'.tl,
          );
        }
      } else {
        final cacheKey = buildCacheKey(
          imageKey: imageKey,
          sourceKey: context.sourceKey,
          cid: context.comicId,
          eid: context.cacheEid,
        );
        rawBytes = await _readDiskCacheBytes(cacheKey);
        if ((rawBytes == null || rawBytes.isEmpty) &&
            context.sourceKey != 'local') {
          final fallbackKey = ImageDownloader.comicImageCacheKey(
            imageKey,
            context.sourceKey,
            context.comicId,
            context.cacheEid,
          );
          if (fallbackKey != cacheKey) {
            rawBytes = await _readDiskCacheBytes(fallbackKey);
          }
        }
        if (rawBytes == null || rawBytes.isEmpty) {
          if (context.sourceKey == 'local') {
            return PageImageExtractResult(
              status: PageImageExtractStatus.cacheMiss,
              message: '本地图片缓存不存在，无法提取该页原图。'.tl,
            );
          }
          final providerSourceKey =
              ComicSource.find(context.sourceKey)?.key ?? context.sourceKey;
          try {
            rawBytes = await _fetchRemoteBytes(
              imageKey: imageKey,
              sourceKey: providerSourceKey,
              cid: context.comicId,
              eid: context.cacheEid,
            ).timeout(_networkTimeout);
          } on TimeoutException {
            return PageImageExtractResult(
              status: PageImageExtractStatus.downloadFailed,
              message: '第 ${candidate.originalPage} 页下载超时，请稍后重试。',
            );
          } catch (_) {
            return PageImageExtractResult(
              status: PageImageExtractStatus.downloadFailed,
              message: '第 ${candidate.originalPage} 页网络拉取失败。',
            );
          }
          if (rawBytes == null || rawBytes.isEmpty) {
            return PageImageExtractResult(
              status: PageImageExtractStatus.downloadFailed,
              message: '第 ${candidate.originalPage} 页下载失败或返回空数据。',
            );
          }
        }
      }
    } catch (_) {
      return PageImageExtractResult(
        status: PageImageExtractStatus.downloadFailed,
        message: '读取第 ${candidate.originalPage} 页原图失败。',
      );
    }

    // Apply custom image descrambling/processing if enabled, failing closed on error.
    final processed = await applyCustomProcessingIfNeeded(
      bytes: rawBytes,
      cid: context.comicId,
      eid: context.cacheEid,
      page: candidate.originalPage,
      sourceKey: context.sourceKey == 'local' ? null : context.sourceKey,
    );
    if (!processed.isSuccess) {
      return processed;
    }

    try {
      await AttachmentValidator.inspectImageBytes(
        processed.bytes!,
        probe: _imageProbe,
      );
    } catch (_) {
      return PageImageExtractResult(
        status: PageImageExtractStatus.emptyOrCorrupt,
        message: '第 ${candidate.originalPage} 页图片损坏或无法解码，已阻止写入暂存区。',
      );
    }

    return processed;
  }

  /// Runs `processImage` when active in settings; blocks returning raw scrambled
  /// bytes if processing fails or produces invalid output.
  Future<PageImageExtractResult> applyCustomProcessingIfNeeded({
    required Uint8List bytes,
    required String cid,
    required String eid,
    required int page,
    required String? sourceKey,
  }) async {
    if (bytes.isEmpty) {
      return PageImageExtractResult(
        status: PageImageExtractStatus.emptyOrCorrupt,
        message: '图片内容为空。'.tl,
      );
    }
    if (!_isCustomProcessingEnabled()) {
      return PageImageExtractResult(
        bytes: bytes,
        status: PageImageExtractStatus.success,
      );
    }
    final script = _customProcessingScript();
    if (!script.contains('function processImage')) {
      return PageImageExtractResult(
        bytes: bytes,
        status: PageImageExtractStatus.success,
      );
    }

    try {
      final result = await _runCustomProcessing(
        imageBytes: bytes,
        cid: cid,
        eid: eid,
        page: page,
        sourceKey: sourceKey,
        script: script,
      );
      if (result == null ||
          result.isEmpty ||
          AttachmentValidator.detectSupportedImageFormat(result) == null) {
        return PageImageExtractResult(
          status: PageImageExtractStatus.cannotSafelyDescramble,
          message: '自定义图像处理（processImage）未能返回有效原图，已阻止保存可能错乱的页面切片；你仍可保存文字或手动选图。'.tl,
        );
      }
      return PageImageExtractResult(
        bytes: result,
        status: PageImageExtractStatus.success,
      );
    } catch (_) {
      return PageImageExtractResult(
        status: PageImageExtractStatus.cannotSafelyDescramble,
        message: '自定义图像处理（processImage）执行失败，已阻止保存未还原图片；你仍可保存文字或手动选图。'.tl,
      );
    }
  }
}
