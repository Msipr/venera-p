import 'dart:async' show Future;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/io.dart';
import 'base_image_provider.dart';
import 'cached_image.dart' as image_provider;

class CachedImageProvider
    extends BaseImageProvider<image_provider.CachedImageProvider> {
  /// Image provider for normal image.
  ///
  /// [url] is the url of the image. Local file path is also supported.
  const CachedImageProvider(
    this.url, {
    this.headers,
    this.sourceKey,
    this.cid,
    this.fallbackToLocalCover = false,
    this.fallbackUrl,
  });

  final String url;

  final Map<String, String>? headers;

  final String? sourceKey;

  final String? cid;

  // Use local cover if network image fails to load.
  final bool fallbackToLocalCover;

  /// Original thumbnail URL to retry when [url] is a best-effort
  /// high-resolution upgrade that the source rejects.
  final String? fallbackUrl;

  static int loadingCount = 0;

  static const _kMaxLoadingCount = 8;

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    while (loadingCount > _kMaxLoadingCount) {
      await Future.delayed(const Duration(milliseconds: 100));
      checkStop();
    }
    loadingCount++;
    try {
      final localPath = localImagePathFromUrl(url);
      if (localPath != null) {
        return File(localPath).readAsBytes();
      }
      if (isRelativeLocalImagePath(url)) {
        // Bare local cover file name (LocalComic.cover is relative to
        // the comic directory): resolve against the local comic
        // instead of failing as an invalid network URL.
        final rel = relativeLocalImagePath(url);
        LocalComic? comic;
        if (cid != null) {
          comic = LocalManager().find(
            cid!,
            ComicType.fromKey(sourceKey ?? 'local'),
          );
          if (sourceKey == null || sourceKey == 'local') {
            comic ??= LocalManager().find(cid!, ComicType.local);
          }
        }
        // Identity known but not found: never guess by cover name
        // (cross-image risk). Only identity-less refs may use the
        // unambiguous findByCover lookup.
        if (cid == null) comic = LocalManager().findByCover(rel);
        if (comic != null) {
          final candidate = await safeLocalImageFile(comic.baseDir, rel);
          if (candidate != null) {
            final data = await candidate.readAsBytes();
            if (data.isNotEmpty) return data;
          }
          final cover = await safeLocalImageFile(comic.baseDir, comic.cover);
          if (cover != null) {
            final data = await cover.readAsBytes();
            if (data.isNotEmpty) return data;
          }
        }
        throw 'Local cover not found: $rel';
      }
      await for (var progress in _loadWithFallback()) {
        checkStop();
        chunkEvents.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: progress.currentBytes,
            expectedTotalBytes: progress.totalBytes,
          ),
        );
        if (progress.imageBytes != null) {
          return progress.imageBytes!;
        }
      }
      throw "Error: Empty response body.";
    } catch (e) {
      if (fallbackToLocalCover && sourceKey != null && cid != null) {
        final localComic = LocalManager().find(
          cid!,
          ComicType.fromKey(sourceKey!),
        );
        if (localComic != null) {
          var file = localComic.coverFile;
          if (await file.exists()) {
            var data = await file.readAsBytes();
            if (data.isNotEmpty) {
              return data;
            }
          }
        }
      }
      rethrow;
    } finally {
      loadingCount--;
    }
  }

  Stream<ImageDownloadProgress> _loadWithFallback() async* {
    try {
      yield* ImageDownloader.loadThumbnail(url, sourceKey, cid);
    } catch (_) {
      final fb = fallbackUrl;
      if (fb == null || fb == url) rethrow;
      yield* ImageDownloader.loadThumbnail(fb, sourceKey, cid);
    }
  }

  @override
  Future<CachedImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key => url + (sourceKey ?? "") + (cid ?? "") + (fallbackUrl ?? "");
}
