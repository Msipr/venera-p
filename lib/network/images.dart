import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/utils/image.dart';

import 'package:venera/foundation/storage/storage_cache_classifier.dart';

import 'app_dio.dart';

abstract class ImageDownloader {
  static Stream<ImageDownloadProgress> loadThumbnail(
    String url,
    String? sourceKey, [
    String? cid,
  ]) async* {
    // Local covers must never go through the network stack: file:// URIs
    // (incl. malformed file://home/... without the third slash) and plain
    // local paths are read from disk; malformed relative URLs fail fast
    // instead of hanging/erroring in Dio.
    final localPath = localImagePathFromUrl(url);
    if (localPath != null) {
      final file = File(localPath);
      if (await file.exists()) {
        final data = await file.readAsBytes();
        if (data.isNotEmpty) {
          yield ImageDownloadProgress(
            currentBytes: data.length,
            totalBytes: data.length,
            imageBytes: data,
          );
          return;
        }
      }
      throw 'Local image not found: $localPath';
    }
    if (!url.startsWith('http://') &&
        !url.startsWith('https://') &&
        !url.startsWith('//') &&
        !url.startsWith('cover.')) {
      throw 'Invalid image url: $url';
    }
    final cacheKey = "$url@$sourceKey${cid != null ? '@$cid' : ''}";
    // Cache unavailable (uninitialized/corrupt) is a miss,
    // not a fatal error for the image load.
    var writeToken = 0;
    File? cache;
    try {
      writeToken = CacheManager().acquireWriteToken(cacheKey);
      cache = await CacheManager().findCache(cacheKey);
    } catch (_) {
      cache = null;
    }

    if (cache != null) {
      var data = await cache.readAsBytes();
      yield ImageDownloadProgress(
        currentBytes: data.length,
        totalBytes: data.length,
        imageBytes: data,
      );
      return;
    }

    var configs = <String, dynamic>{};
    if (sourceKey != null) {
      var comicSource = ComicSource.find(sourceKey);
      configs = comicSource?.getThumbnailLoadingConfig?.call(url) ?? {};
    }
    configs['headers'] ??= {};
    if (configs['headers']['user-agent'] == null &&
        configs['headers']['User-Agent'] == null) {
      configs['headers']['user-agent'] = webUA;
    }

    if (((configs['url'] as String?) ?? url).startsWith('cover.') &&
        sourceKey != null) {
      var comicSource = ComicSource.find(sourceKey);
      if (comicSource == null) {
        throw 'Comic source not found: $sourceKey';
      }
      if (cid == null || cid.isEmpty) {
        throw 'Cannot resolve cover thumbnail without a comic id.';
      }
      final loadComicInfo = comicSource.loadComicInfo;
      if (loadComicInfo == null) {
        throw 'Comic source does not support loading comic info: '
            '$sourceKey';
      }
      var comicInfo = await loadComicInfo(cid);
      if (comicInfo.error) {
        throw 'Failed to load comic info: ${comicInfo.errorMessage}';
      }
      final cover = comicInfo.data.cover;
      if (cover.isEmpty) {
        throw 'Comic cover is empty.';
      }
      yield* loadThumbnail(cover, sourceKey);
      return;
    }

    var dio = AppDio(
      BaseOptions(
        headers: Map<String, dynamic>.from(configs['headers']),
        method: configs['method'] ?? 'GET',
        responseType: ResponseType.stream,
      ),
    );

    String requestUrl = configs['url'] ?? url;
    if (requestUrl.startsWith('//')) {
      requestUrl = 'https:$requestUrl';
    }
    var req = await dio.request<ResponseBody>(
      requestUrl,
      data: configs['data'],
    );
    var stream = req.data?.stream ?? (throw "Error: Empty response body.");
    int? expectedBytes = req.data!.contentLength;
    if (expectedBytes == -1) {
      expectedBytes = null;
    }
    var buffer = <int>[];
    await for (var data in stream) {
      buffer.addAll(data);
      if (expectedBytes != null) {
        yield ImageDownloadProgress(
          currentBytes: buffer.length,
          totalBytes: expectedBytes,
        );
      }
    }

    if (configs['onResponse'] is JSInvokable) {
      final uint8List = Uint8List.fromList(buffer);
      buffer = (configs['onResponse'] as JSInvokable)([uint8List]);
      (configs['onResponse'] as JSInvokable).free();
    }

    await CacheManager().writeCache(
      cacheKey,
      buffer,
      7 * 24 * 60 * 60 * 1000,
      writeToken,
      StorageCacheType.thumbnail,
    );
    yield ImageDownloadProgress(
      currentBytes: buffer.length,
      totalBytes: buffer.length,
      imageBytes: Uint8List.fromList(buffer),
    );
  }

  static String comicImageCacheKey(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid,
  ) => "$imageKey@$sourceKey@$cid@$eid";

  static final _loadingImages =
      <String, _StreamWrapper<ImageDownloadProgress>>{};
  static final Set<void Function(String cacheKey)> _foregroundStartListeners =
      <void Function(String cacheKey)>{};

  static void addForegroundStartListener(
    void Function(String cacheKey) onStart,
  ) {
    _foregroundStartListeners.add(onStart);
  }

  static void removeForegroundStartListener(
    void Function(String cacheKey) onStart,
  ) {
    _foregroundStartListeners.remove(onStart);
  }

  static void _notifyForegroundStart(String cacheKey) {
    for (final listener in List.of(_foregroundStartListeners)) {
      listener(cacheKey);
    }
  }

  /// Check if a specific cacheKey is currently downloading/loading.
  static bool isLoading(String cacheKey) =>
      _loadingImages.containsKey(cacheKey);

  /// Returns a non-owning completion future for an active in-flight download of
  /// [cacheKey], or `null` if none is currently active. Resolves to `true` once
  /// valid [imageBytes] were emitted, and `false` on cancellation, error, or
  /// empty completion without acquiring a lease.
  static Future<bool>? watchInFlightCompletion(String cacheKey) {
    final wrapper = _loadingImages[cacheKey];
    if (wrapper == null || wrapper.isClosed) {
      return null;
    }
    return wrapper.completionFuture;
  }

  /// Check if there are active in-flight image downloads for a comic.
  static bool hasInFlightTasksForComic(String sourceKey, String cid) {
    final pattern = '@$sourceKey@$cid@';
    return _loadingImages.keys.any((k) => k.contains(pattern));
  }

  @visibleForTesting
  static int debugActiveConsumerCount(String cacheKey) =>
      _loadingImages[cacheKey]?.activeConsumerCount ?? 0;

  @visibleForTesting
  static int debugPendingSubscriptionCount(String cacheKey) =>
      _loadingImages[cacheKey]?.pendingSubscriptionCount ?? 0;

  /// Cancel all loading images (intended for test teardown).
  static void cancelAllLoadingImages() {
    for (var wrapper in List.of(_loadingImages.values)) {
      wrapper.cancel();
    }
    _loadingImages.clear();
  }

  static _StreamWrapper<ImageDownloadProgress> _getOrCreateWrapper(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid,
  ) {
    final cacheKey = comicImageCacheKey(imageKey, sourceKey, cid, eid);
    final existing = _loadingImages[cacheKey];
    if (existing != null && !existing.isClosed) {
      return existing;
    }
    final cancelToken = CancelToken();
    late final _StreamWrapper<ImageDownloadProgress> wrapper;
    wrapper = _StreamWrapper<ImageDownloadProgress>(
      _loadComicImage(imageKey, sourceKey, cid, eid, cancelToken: cancelToken),
      (closedWrapper) {
        if (identical(_loadingImages[cacheKey], closedWrapper)) {
          _loadingImages.remove(cacheKey);
        }
      },
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      cancelToken: cancelToken,
    );
    _loadingImages[cacheKey] = wrapper;
    return wrapper;
  }

  /// Acquire an independent consumer lease for [cacheKey] sharing the
  /// underlying in-flight [_StreamWrapper]. Calling [ImageDownloadLease.release]
  /// detaches only this lease and cancels the underlying network stream only
  /// when all leases and pending stream subscriptions reach zero.
  static ImageDownloadLease acquireComicImage(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid, {
    ImageConsumerKind kind = ImageConsumerKind.foreground,
  }) {
    final cacheKey = comicImageCacheKey(imageKey, sourceKey, cid, eid);
    final wrapper = _getOrCreateWrapper(imageKey, sourceKey, cid, eid);
    final lease = wrapper.acquireLease(kind: kind);
    if (kind == ImageConsumerKind.foreground) {
      _notifyForegroundStart(cacheKey);
    }
    return lease;
  }

  /// Consume a comic image through an explicit [ImageDownloadLease],
  /// supporting immediate local cancellation without waiting for underlying
  /// stream shutdown or affecting sibling consumers.
  static Future<Uint8List> consumeComicImage({
    required String imageKey,
    required String? sourceKey,
    required String cid,
    required String eid,
    required ImageConsumerKind kind,
    StreamController<ImageChunkEvent>? chunkEvents,
    void Function()? checkStop,
    void Function(VoidCallback listener)? registerCancelListener,
  }) async {
    checkStop?.call();
    final lease = acquireComicImage(imageKey, sourceKey, cid, eid, kind: kind);
    final completer = Completer<Uint8List>();
    StreamSubscription<ImageDownloadProgress>? sub;
    var settled = false;

    void cancelLocally() {
      if (settled) return;
      settled = true;
      lease.release();
      final s = sub;
      if (s != null) {
        unawaited(s.cancel());
      }
      if (!completer.isCompleted) {
        try {
          checkStop?.call();
        } catch (stopError, st) {
          completer.completeError(stopError, st);
          return;
        }
        completer.completeError(Exception('Image loading cancelled'));
      }
    }

    registerCancelListener?.call(cancelLocally);
    if (settled) {
      return completer.future;
    }

    sub = lease.stream.listen(
      (event) {
        if (settled) return;
        if (checkStop != null) {
          try {
            checkStop();
          } catch (stopError, st) {
            settled = true;
            lease.release();
            unawaited(sub?.cancel());
            if (!completer.isCompleted) {
              completer.completeError(stopError, st);
            }
            return;
          }
        }
        if (chunkEvents != null && !chunkEvents.isClosed) {
          chunkEvents.add(
            ImageChunkEvent(
              cumulativeBytesLoaded: event.currentBytes,
              expectedTotalBytes: event.totalBytes,
            ),
          );
        }
        if (event.imageBytes != null) {
          settled = true;
          lease.release();
          unawaited(sub?.cancel());
          if (!completer.isCompleted) {
            completer.complete(event.imageBytes!);
          }
        }
      },
      onError: (Object error, StackTrace st) {
        if (settled) return;
        settled = true;
        lease.release();
        if (!completer.isCompleted) {
          completer.completeError(error, st);
        }
      },
      onDone: () {
        if (settled) return;
        settled = true;
        lease.release();
        if (!completer.isCompleted) {
          if (checkStop != null) {
            try {
              checkStop();
            } catch (stopError, st) {
              completer.completeError(stopError, st);
              return;
            }
          }
          completer.completeError('Error: Empty response body.');
        }
      },
      cancelOnError: true,
    );

    if (settled) {
      unawaited(sub.cancel());
    }

    try {
      return await completer.future;
    } finally {
      settled = true;
      lease.release();
      unawaited(sub.cancel());
    }
  }

  /// Preload a comic image into [CacheManager] using the shared consumer-lease
  /// pipeline. Triggering [cancelSignal] releases only this caller's lease and
  /// returns immediately without waiting for other consumers or underlying I/O.
  ///
  /// Returns `true` only when valid `imageBytes` were emitted before
  /// cancellation/completion; returns `false` on cancellation, error, or empty
  /// response.
  static Future<bool> preloadComicImage(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid, {
    bool Function()? shouldCancel,
    PreloadCancelSignal? cancelSignal,
  }) async {
    if ((shouldCancel?.call() == true) || (cancelSignal?.isCancelled == true)) {
      return false;
    }
    final lease = acquireComicImage(
      imageKey,
      sourceKey,
      cid,
      eid,
      kind: ImageConsumerKind.background,
    );
    final completer = Completer<bool>();
    StreamSubscription<ImageDownloadProgress>? sub;
    var settled = false;

    void finishLocally({bool success = false}) {
      if (settled) return;
      settled = true;
      lease.release();
      final s = sub;
      if (s != null) {
        unawaited(s.cancel());
      }
      if (!completer.isCompleted) {
        completer.complete(success);
      }
    }

    void cancelLocally() => finishLocally();

    cancelSignal?.addListener(cancelLocally);
    if (settled) {
      return completer.isCompleted ? await completer.future : false;
    }

    try {
      sub = lease.stream.listen(
        (event) {
          if (settled) return;
          if ((shouldCancel?.call() == true) ||
              (cancelSignal?.isCancelled == true)) {
            finishLocally();
            return;
          }
          if (event.imageBytes != null && event.imageBytes!.isNotEmpty) {
            finishLocally(success: true);
          }
        },
        onError: (Object _) {
          finishLocally();
        },
        onDone: () {
          finishLocally();
        },
        cancelOnError: true,
      );
      if (settled) {
        unawaited(sub.cancel());
        return completer.isCompleted ? await completer.future : false;
      }
      return await completer.future;
    } catch (_) {
      // Preload failures must remain silent.
      return false;
    } finally {
      cancelSignal?.removeListener(cancelLocally);
      finishLocally();
    }
  }

  /// Load a comic image from the network or cache.
  ///
  /// Subscription contract:
  /// - Subscribers should normally listen within the current event turn
  ///   (e.g. `await for` / `.listen`). Each returned stream tracks a pending
  ///   guard count until first listen or microtask fallback.
  /// - If the caller discards the stream without subscribing, the microtask
  ///   fallback safely drops the guard and cancels the wrapper if unused.
  /// - If the caller subscribes lazily after that microtask, the single-use
  ///   pending flag prevents double-decrement/underflow: when kept alive by
  ///   other consumers it attaches an independent foreground lease; when already
  ///   reclaimed it closes cleanly without hanging or throwing.
  static Stream<ImageDownloadProgress> loadComicImage(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid,
  ) {
    final cacheKey = comicImageCacheKey(imageKey, sourceKey, cid, eid);
    final wrapper = _getOrCreateWrapper(imageKey, sourceKey, cid, eid);
    return wrapper.createManagedStream(
      onForegroundListen: () => _notifyForegroundStart(cacheKey),
    );
  }

  static Stream<ImageDownloadProgress> loadComicImageUnwrapped(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid,
  ) {
    return _loadComicImage(imageKey, sourceKey, cid, eid);
  }

  static Stream<ImageDownloadProgress> _loadComicImage(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid, {
    CancelToken? cancelToken,
  }) async* {
    final cacheKey = comicImageCacheKey(imageKey, sourceKey, cid, eid);
    var writeToken = 0;
    File? cache;
    try {
      writeToken = CacheManager().acquireWriteToken(cacheKey);
      cache = await CacheManager().findCache(cacheKey);
    } catch (_) {
      cache = null;
    }

    if (cache != null) {
      try {
        var data = await cache.readAsBytes();
        if (data.isNotEmpty) {
          yield ImageDownloadProgress(
            currentBytes: data.length,
            totalBytes: data.length,
            imageBytes: data,
          );
          return;
        }
      } catch (_) {}
      await CacheManager().delete(cacheKey);
    }

    if (cancelToken?.isCancelled == true) {
      return;
    }

    Future<Map<String, dynamic>?> Function()? onLoadFailed;

    var configs = <String, dynamic>{};
    if (sourceKey != null) {
      var comicSource = ComicSource.find(sourceKey);
      configs =
          // Source may be uninstalled: fall back to default
          // config (plain request) instead of null-crashing.
          (await comicSource?.getImageLoadingConfig?.call(
            imageKey,
            cid,
            eid,
          )) ??
          {};
    }
    if (cancelToken?.isCancelled == true) {
      return;
    }
    var retryLimit = 5;
    while (true) {
      try {
        configs['headers'] ??= {'user-agent': webUA};

        if (configs['onLoadFailed'] is JSInvokable) {
          onLoadFailed = () async {
            dynamic result = (configs['onLoadFailed'] as JSInvokable)([]);
            if (result is Future) {
              result = await result;
            }
            if (result is! Map<String, dynamic>) return null;
            return result;
          };
        }

        var dio = AppDio(
          BaseOptions(
            headers: configs['headers'],
            method: configs['method'] ?? 'GET',
            responseType: ResponseType.stream,
          ),
        );

        var req = await dio.request<ResponseBody>(
          configs['url'] ?? imageKey,
          data: configs['data'],
          cancelToken: cancelToken,
        );
        var stream = req.data?.stream ?? (throw "Error: Empty response body.");
        int? expectedBytes = req.data!.contentLength;
        if (expectedBytes == -1) {
          expectedBytes = null;
        }
        var buffer = <int>[];
        await for (var data in stream) {
          if (cancelToken?.isCancelled == true) {
            return;
          }
          buffer.addAll(data);
          yield ImageDownloadProgress(
            currentBytes: buffer.length,
            totalBytes: expectedBytes,
          );
        }

        if (cancelToken?.isCancelled == true) {
          return;
        }

        if (configs['onResponse'] is JSInvokable) {
          dynamic result = (configs['onResponse'] as JSInvokable)([
            Uint8List.fromList(buffer),
          ]);
          if (result is Future) {
            result = await result;
          }
          if (result is List<int>) {
            buffer = result;
          } else {
            throw "Error: Invalid onResponse result.";
          }
          (configs['onResponse'] as JSInvokable).free();
        }

        Uint8List data;
        if (buffer is Uint8List) {
          data = buffer;
        } else {
          data = Uint8List.fromList(buffer);
          buffer.clear();
        }

        if (configs['modifyImage'] != null) {
          var newData = await modifyImageWithScript(
            data,
            configs['modifyImage'],
          );
          data = newData;
        }

        if (cancelToken?.isCancelled == true) {
          return;
        }

        await CacheManager().writeCache(
          cacheKey,
          data,
          7 * 24 * 60 * 60 * 1000,
          writeToken,
          StorageCacheType.comicPage,
        );
        yield ImageDownloadProgress(
          currentBytes: data.length,
          totalBytes: data.length,
          imageBytes: data,
        );
        return;
      } catch (e) {
        if (cancelToken?.isCancelled == true) {
          rethrow;
        }
        if (retryLimit < 0 || onLoadFailed == null) {
          rethrow;
        }
        var newConfig = await onLoadFailed();
        (configs['onLoadFailed'] as JSInvokable).free();
        onLoadFailed = null;
        if (newConfig == null) {
          rethrow;
        }
        configs = newConfig;
        retryLimit--;
      } finally {
        if (onLoadFailed != null) {
          (configs['onLoadFailed'] as JSInvokable).free();
        }
      }
    }
  }
}

enum ImageConsumerKind { foreground, background }

abstract interface class ImageDownloadLease {
  Stream<ImageDownloadProgress> get stream;

  void release();
}

class PreloadCancelSignal {
  bool _cancelled = false;
  final List<VoidCallback> _listeners = <VoidCallback>[];

  bool get isCancelled => _cancelled;

  void addListener(VoidCallback listener) {
    if (_cancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List.of(_listeners)) {
      listener();
    }
    _listeners.clear();
  }
}

class _StreamLease<T extends ImageDownloadProgress>
    implements ImageDownloadLease {
  final _StreamWrapper<T> _wrapper;
  final ImageConsumerKind kind;
  StreamController<T>? _controller;
  bool _released = false;

  _StreamLease(this._wrapper, this.kind, this._controller);

  @override
  Stream<T> get stream {
    final c = _controller;
    if (c == null) {
      throw StateError('ImageDownloadLease has already been released');
    }
    return c.stream;
  }

  void _markClosedWithoutCancel() {
    _released = true;
    _controller = null;
  }

  @override
  void release() {
    if (_released) return;
    _released = true;
    final c = _controller;
    _controller = null;
    _wrapper._releaseLease(this, controllerToDetach: c);
  }
}

/// A wrapper class for a stream that
/// allows multiple listeners to listen to the same stream with per-consumer
/// reference-counted leases.
class _StreamWrapper<T extends ImageDownloadProgress> {
  final Stream<T> _stream;

  final List<StreamController<T>> controllers = [];

  final void Function(_StreamWrapper<T> wrapper) onClosed;

  final String? sourceKey;
  final String cid;
  final String eid;
  final CancelToken? cancelToken;

  final Set<_StreamLease<T>> _activeLeases = <_StreamLease<T>>{};
  final Completer<bool> _completion = Completer<bool>();
  int _pendingSubscriptions = 0;

  bool isClosed = false;

  Future<bool> get completionFuture => _completion.future;

  _StreamWrapper(
    this._stream,
    this.onClosed, {
    this.sourceKey,
    this.cid = '',
    this.eid = '',
    this.cancelToken,
  }) {
    _listen();
  }

  int get activeConsumerCount => _activeLeases.length;

  int get pendingSubscriptionCount => _pendingSubscriptions;

  void _listen() async {
    try {
      await for (var data in _stream) {
        if (isClosed) {
          break;
        }
        if (data.imageBytes != null &&
            data.imageBytes!.isNotEmpty &&
            !_completion.isCompleted) {
          _completion.complete(true);
        }
        for (var controller in List.of(controllers)) {
          if (!controller.isClosed) {
            controller.add(data);
          }
        }
      }
    } catch (e) {
      for (var controller in List.of(controllers)) {
        if (!controller.isClosed) {
          controller.addError(e);
        }
      }
    } finally {
      if (!_completion.isCompleted) {
        _completion.complete(false);
      }
      for (var controller in List.of(controllers)) {
        if (!controller.isClosed) {
          controller.close();
        }
      }
      controllers.clear();
      for (final lease in List.of(_activeLeases)) {
        lease._markClosedWithoutCancel();
      }
      _activeLeases.clear();
      _pendingSubscriptions = 0;
      isClosed = true;
      onClosed(this);
    }
  }

  _StreamLease<T> acquireLease({required ImageConsumerKind kind}) {
    if (isClosed) {
      throw Exception('Stream is closed');
    }
    final controller = StreamController<T>();
    final lease = _StreamLease<T>(this, kind, controller);
    _activeLeases.add(lease);
    controllers.add(controller);
    controller.onCancel = () {
      lease.release();
    };
    return lease;
  }

  Stream<T> createManagedStream({VoidCallback? onForegroundListen}) {
    if (isClosed) {
      throw Exception('Stream is closed');
    }
    _pendingSubscriptions++;
    var pendingConsumed = false;
    void consumePending() {
      if (pendingConsumed) return;
      pendingConsumed = true;
      if (_pendingSubscriptions > 0) {
        _pendingSubscriptions--;
      }
      _cancelIfUnused();
    }

    _StreamLease<T>? subscriptionLease;
    late final StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        if (!isClosed && !controller.isClosed) {
          subscriptionLease = _StreamLease<T>(
            this,
            ImageConsumerKind.foreground,
            controller,
          );
          _activeLeases.add(subscriptionLease!);
          consumePending();
          onForegroundListen?.call();
        } else {
          consumePending();
        }
      },
      onCancel: () {
        consumePending();
        subscriptionLease?.release();
      },
    );
    controllers.add(controller);

    scheduleMicrotask(() {
      if (!pendingConsumed) {
        consumePending();
      }
    });

    return controller.stream;
  }

  void _releaseLease(
    _StreamLease<T> lease, {
    StreamController<T>? controllerToDetach,
  }) {
    _activeLeases.remove(lease);
    if (controllerToDetach != null) {
      controllers.remove(controllerToDetach);
      if (!controllerToDetach.isClosed) {
        unawaited(controllerToDetach.close());
      }
    }
    _cancelIfUnused();
  }

  void _cancelIfUnused() {
    if (!isClosed && _activeLeases.isEmpty && _pendingSubscriptions == 0) {
      cancel();
    }
  }

  void cancel() {
    if (isClosed) return;
    isClosed = true;
    if (!_completion.isCompleted) {
      _completion.complete(false);
    }
    onClosed(this);
    if (cancelToken != null && !cancelToken!.isCancelled) {
      cancelToken!.cancel('Cancelled');
    }
    for (final lease in List.of(_activeLeases)) {
      lease._markClosedWithoutCancel();
    }
    _activeLeases.clear();
    _pendingSubscriptions = 0;
    for (var controller in List.of(controllers)) {
      if (!controller.isClosed) {
        controller.close();
      }
    }
    controllers.clear();
  }
}

class ImageDownloadProgress {
  final int currentBytes;

  final int? totalBytes;

  final Uint8List? imageBytes;

  const ImageDownloadProgress({
    required this.currentBytes,
    required this.totalBytes,
    this.imageBytes,
  });
}

/// Resolve a local image reference to a filesystem path, or null when
/// [url] is a network URL. Handles file:///abs, malformed file://abs
/// (host form), percent-encoding, and plain absolute paths.
/// Bare/relative local image reference, e.g. a LocalComic cover stored
/// as just `Title_EP1_P4.webp` (relative to the comic directory), the
/// malformed `://Title_EP1_P4.webp` form, or `chapter/page.webp`.
/// Such values are NOT network URLs and must be resolved against the
/// local comic directory instead of throwing "Invalid image url".
bool isRelativeLocalImagePath(String url) {
  var v = url.trim();
  if (v.startsWith('://')) v = v.substring(3);
  if (v.isEmpty ||
      v.toLowerCase().startsWith('http://') ||
      v.toLowerCase().startsWith('https://') ||
      v.startsWith('//') ||
      v.startsWith('/') ||
      v.toLowerCase().startsWith('file://')) {
    return false;
  }
  if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(v)) return false;
  // Traversal / absolute / drive forms are never relative covers.
  var decoded = v;
  try { decoded = Uri.decodeComponent(v); } catch (_) {}
  if (decoded.contains('\\') ||
      RegExp(r'^[a-zA-Z]:').hasMatch(decoded) ||
      decoded.split('/').any((seg) => seg == '..' || seg.isEmpty)) {
    return false;
  }
  final lower = v.toLowerCase();
  return const [
    '.webp',
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.avif',
    '.bmp',
  ].any((e) => lower.split('?').first.endsWith(e));
}

/// Normalized relative path for [isRelativeLocalImagePath] values
/// (strips malformed `://`, percent-decodes).
String relativeLocalImagePath(String url) {
  var v = url.trim();
  if (v.startsWith('://')) v = v.substring(3);
  try {
    v = Uri.decodeComponent(v);
  } catch (_) {}
  return v;
}

String? localImagePathFromUrl(String url) {
  if (url.startsWith('file://')) {
    var rest = url.substring(7);
    try {
      rest = Uri.decodeComponent(rest);
    } catch (_) {}
    if (!rest.startsWith('/')) rest = '/$rest';
    return rest;
  }
  if (url.startsWith('/') && !url.startsWith('//')) {
    try {
      return Uri.decodeComponent(url);
    } catch (_) {
      return url;
    }
  }
  return null;
}


/// Resolve [rel] inside [root] safely: rejects `..`, absolute and
/// drive paths, and symlink escapes (real target must stay under the
/// real root). Returns null when unsafe or missing.
Future<File?> safeLocalImageFile(String root, String rel) async {
  var decoded = rel;
  try { decoded = Uri.decodeComponent(rel); } catch (_) {}
  if (decoded.isEmpty || decoded.startsWith('/') ||
      decoded.contains('\\') || RegExp(r'^[a-zA-Z]:').hasMatch(decoded) ||
      decoded.split('/').any((seg) => seg == '..' || seg.isEmpty)) {
    return null;
  }
  try {
    final rootReal = await Directory(root).resolveSymbolicLinks();
    final candidate = File('$rootReal/$decoded');
    if (!await candidate.exists()) return null;
    final real = await candidate.resolveSymbolicLinks();
    if (real != rootReal && !real.startsWith('$rootReal/')) return null;
    return File(real);
  } catch (_) {
    return null;
  }
}

/// Best-effort upgrade of a thumbnail cover URL to the source's
/// original-resolution cover, for Ken Burns / hero display where the
/// cover is zoomed. Only well-known size markers are stripped:
/// `cover.jpg.328x422.jpg` -> `cover.jpg`, `cover_300x400.jpg` ->
/// `cover.jpg`, and size query params (`?w=300&h=400`). Returns null
/// when nothing can be upgraded; callers must fall back to the
/// original URL if the upgraded request fails (signed URLs etc.).
String? highResCoverUrl(String url) {
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    return null;
  }
  var result = url;
  // Sized-variant suffix: .jpg.328x422.jpg / .webp.200x200.webp
  result = result.replaceFirstMapped(
    RegExp(
      r'(\.(?:jpe?g|png|webp|avif|gif))\.\d{2,4}x\d{2,4}(\.(?:jpe?g|png|webp|avif|gif))(?=$|\?)',
      caseSensitive: false,
    ),
    (m) => m.group(1)!,
  );
  // Trailing size in file name: cover_300x400.jpg / cover-300x400.jpg
  result = result.replaceFirst(
    RegExp(
      r'[_-]\d{2,4}x\d{2,4}(?=\.(?:jpe?g|png|webp|avif|gif)(?:$|\?))',
      caseSensitive: false,
    ),
    '',
  );
  // Size query params.
  final qIndex = result.indexOf('?');
  if (qIndex >= 0) {
    final base = result.substring(0, qIndex);
    final params = result
        .substring(qIndex + 1)
        .split('&')
        .where((p) => p.isNotEmpty)
        .where((p) {
          final key = p.split('=').first.toLowerCase();
          return !const {
            'w',
            'h',
            'width',
            'height',
            'maxwidth',
            'maxheight',
            'resize',
            'size',
            'thumb',
            'thumbnail',
          }.contains(key);
        })
        .toList();
    result = params.isEmpty ? base : '$base?${params.join('&')}';
  }
  return result == url ? null : result;
}
