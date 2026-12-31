import 'dart:async' show Future;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import '../history.dart';
import 'base_image_provider.dart';
import 'history_image_provider.dart' as image_provider;

class HistoryImageProvider
    extends BaseImageProvider<image_provider.HistoryImageProvider> {
  /// Image provider for normal image.
  ///
  /// [url] is the url of the image. Local file path is also supported.
  const HistoryImageProvider(this.history, {this.highRes = true});

  final History history;
  final bool highRes;

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    var url = history.cover;
    if (!url.contains('/')) {
      var localComic = LocalManager().find(history.id, history.type);
      if (localComic != null) {
        return localComic.coverFile.readAsBytes();
      }
      var comicSource =
          history.type.comicSource ?? (throw "Comic source not found.");
      final loadComicInfo = comicSource.loadComicInfo;
      if (loadComicInfo == null) {
        throw "Comic source does not support loading comic info.";
      }
      var comic = await loadComicInfo(history.id);
      checkStop();
      if (comic.error) {
        throw "Failed to load comic info: ${comic.errorMessage}";
      }
      url = comic.data.cover;
      if (url.isEmpty) {
        throw "Comic cover is empty.";
      }
      history.cover = url;
      HistoryManager().addHistory(history);
    }
    // Hero/Ken Burns display zooms the cover: request the
    // original-resolution variant when the stored cover is a sized
    // thumbnail, falling back to the stored URL on failure. Disk
    // cache is keyed by URL, so the high-res bytes are cached once
    // and reused; the thumbnail cache entry is untouched.
    final highRes = this.highRes ? highResCoverUrl(url) : null;
    await for (var progress in _loadCover(url, highRes)) {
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
  }

  Stream<ImageDownloadProgress> _loadCover(String url, String? highRes) async* {
    if (highRes == null) {
      yield* ImageDownloader.loadThumbnail(
        url,
        history.type.sourceKey,
        history.id,
      );
      return;
    }
    try {
      yield* ImageDownloader.loadThumbnail(
        highRes,
        history.type.sourceKey,
        history.id,
      );
    } catch (_) {
      yield* ImageDownloader.loadThumbnail(
        url,
        history.type.sourceKey,
        history.id,
      );
    }
  }

  @override
  Future<HistoryImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key => "history${history.id}${history.type.value}@$highRes";
}
