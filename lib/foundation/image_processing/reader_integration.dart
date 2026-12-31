import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/network/images.dart';

import 'display_fit.dart';
import 'image_processing_engine.dart';
import 'logical_page.dart';
import 'processing_recipe.dart';

/// Converts a Flutter [ui.Rect] to a pure-Dart [NormalizedCropRect].
NormalizedCropRect? normalizedCropRectFromUi(Rect? rect) {
  if (rect == null) return null;
  final candidate = NormalizedCropRect(
    left: rect.left,
    top: rect.top,
    right: rect.right,
    bottom: rect.bottom,
  );
  return candidate.isValid ? candidate : null;
}

/// Extended [ImageInfo] carrying logical-page crop metadata so [ComicImage]
/// avoids double-cropping when the engine/server already cropped the logical page.
class LogicalPageImageInfo extends ImageInfo {
  LogicalPageImageInfo({
    required super.image,
    super.scale = 1.0,
    super.debugLabel,
    required this.isCropped,
    this.result,
  });

  final bool isCropped;
  final LogicalPageResult? result;

  bool get isEffectiveDithered => result?.isEffectiveDitheredOutput ?? false;

  @override
  LogicalPageImageInfo clone() {
    return LogicalPageImageInfo(
      image: image.clone(),
      scale: scale,
      debugLabel: debugLabel,
      isCropped: isCropped,
      result: result,
    );
  }
}

class _ScheduledTask {
  _ScheduledTask({
    required this.page,
    required this.recipe,
    required this.mode,
    required this.priority,
    required this.epoch,
    required this.loadRawBytes,
    required this.cancelToken,
    required this.engine,
    required this.completer,
    required this.sequence,
    this.localCapabilityTier,
    this.remoteCapabilityTier,
    this.targetWidth,
    this.targetBox,
  });

  final LogicalPageRef page;
  final ImageProcessingRecipe recipe;
  final ProcessingExecutionMode mode;
  final LogicalPagePriority priority;
  final int epoch;
  final Future<Uint8List> Function() loadRawBytes;
  final ProcessingCancelToken cancelToken;
  final ImageProcessingEngine engine;
  final Completer<LogicalPageResult> completer;
  final int sequence;
  final AlgorithmCostTier? localCapabilityTier;
  final AlgorithmCostTier? remoteCapabilityTier;
  final int? targetWidth;
  final DisplayTargetBox? targetBox;
}

/// Priority & epoch-guarded task scheduler for Reader logical page processing.
///
/// Guarantees:
/// - Strict priority order: [LogicalPagePriority.currentPage] ->
///   [LogicalPagePriority.adjacentPage] -> [LogicalPagePriority.preload].
/// - Fast page jumps advance [currentEpoch] and cancel stale preload / out-of-epoch
///   tasks so late arrivals can never overwrite the current page.
class LogicalPageTaskScheduler {
  LogicalPageTaskScheduler({this.maxConcurrent = 2});

  final int maxConcurrent;
  int _currentEpoch = 0;
  int _sequence = 0;
  int _activeCount = 0;
  bool _disposed = false;

  final List<_ScheduledTask> _queue = [];
  final Set<_ScheduledTask> _inFlight = {};

  int get currentEpoch => _currentEpoch;
  int get queuedCount => _queue.length;
  int get activeCount => _inFlight.length;

  /// Advances invalidation epoch on chapter/comic/recipe changes and cancels stale tasks.
  int invalidateEpoch() {
    _currentEpoch++;
    _cancelWhere((task) => task.epoch < _currentEpoch);
    return _currentEpoch;
  }

  /// Compatibility wrapper for explicit epoch advancement.
  int advanceEpoch({bool cancelStalePreloads = true}) {
    if (cancelStalePreloads) {
      return invalidateEpoch();
    }
    return _currentEpoch;
  }

  /// Updates priority / cancels out-of-window tasks during page navigation
  /// without discarding valid in-flight tasks for pages still in [retainedIds].
  void onPageTurn({
    required Set<String> retainedIds,
    bool isJump = false,
  }) {
    if (isJump) {
      _cancelWhere((task) => !retainedIds.contains(task.page.logicalPageId));
    } else {
      cancelPreloadsOutside(retainedIds);
    }
  }

  /// Cancels queued or in-flight preload tasks whose logicalPageId is not in [retainedIds].
  void cancelPreloadsOutside(Set<String> retainedIds) {
    _cancelWhere(
      (task) =>
          task.priority == LogicalPagePriority.preload &&
          !retainedIds.contains(task.page.logicalPageId),
    );
  }

  void cancelAll() {
    _cancelWhere((_) => true);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelAll();
  }

  void _cancelWhere(bool Function(_ScheduledTask) predicate) {
    final toCancelQueued = _queue.where(predicate).toList(growable: false);
    for (final task in toCancelQueued) {
      _queue.remove(task);
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const ProcessingCancelledException('Cancelled by scheduler'),
        );
      }
    }
    final toCancelInFlight = _inFlight.where(predicate).toList(growable: false);
    for (final task in toCancelInFlight) {
      task.cancelToken.cancel();
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const ProcessingCancelledException('Cancelled by scheduler'),
        );
      }
    }
  }

  Future<LogicalPageResult> schedule({
    required LogicalPageRef page,
    required ImageProcessingRecipe recipe,
    required ProcessingExecutionMode mode,
    required LogicalPagePriority priority,
    required int epoch,
    required Future<Uint8List> Function() loadRawBytes,
    ProcessingCancelToken? externalCancelToken,
    ImageProcessingEngine? engine,
    AlgorithmCostTier? localCapabilityTier,
    AlgorithmCostTier? remoteCapabilityTier,
    int? targetWidth,
    DisplayTargetBox? targetBox,
  }) {
    if (_disposed) {
      return Future.error(const ProcessingCancelledException('Scheduler disposed'));
    }
    if (epoch < _currentEpoch) {
      return Future.error(
        ProcessingCancelledException('Stale epoch $epoch < $_currentEpoch'),
      );
    }
    if (externalCancelToken?.isCancelled == true) {
      return Future.error(const ProcessingCancelledException());
    }

    final token = ProcessingCancelToken();
    void onExternalCancel() => token.cancel();
    externalCancelToken?.addListener(onExternalCancel);

    final completer = Completer<LogicalPageResult>();
    final task = _ScheduledTask(
      page: page,
      recipe: recipe,
      mode: mode,
      priority: priority,
      epoch: epoch,
      loadRawBytes: loadRawBytes,
      cancelToken: token,
      engine: engine ?? ImageProcessingEngine.instance,
      completer: completer,
      sequence: ++_sequence,
      localCapabilityTier: localCapabilityTier,
      remoteCapabilityTier: remoteCapabilityTier,
      targetWidth: targetWidth,
      targetBox: targetBox,
    );

    token.addListener(() {
      _queue.remove(task);
      if (!completer.isCompleted) {
        completer.completeError(const ProcessingCancelledException());
      }
    });

    completer.future.then<void>(
      (_) => externalCancelToken?.removeListener(onExternalCancel),
      onError: (_) => externalCancelToken?.removeListener(onExternalCancel),
    );

    _queue.add(task);
    _queue.sort((a, b) {
      final prio = a.priority.rank.compareTo(b.priority.rank);
      if (prio != 0) return prio;
      final ep = b.epoch.compareTo(a.epoch);
      if (ep != 0) return ep;
      return a.sequence.compareTo(b.sequence);
    });

    _pump();
    return completer.future;
  }

  void _pump() {
    if (_disposed) return;
    while (_activeCount < maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeAt(0);
      if (task.cancelToken.isCancelled || task.epoch < _currentEpoch) {
        task.cancelToken.cancel();
        if (!task.completer.isCompleted) {
          task.completer.completeError(const ProcessingCancelledException());
        }
        continue;
      }
      _activeCount++;
      _inFlight.add(task);
      _runTask(task);
    }
  }

  Future<void> _runTask(_ScheduledTask task) async {
    try {
      final result = await task.engine.processLogicalPage(
        page: task.page,
        recipe: task.recipe,
        loadRawBytes: task.loadRawBytes,
        mode: task.mode,
        priority: task.priority,
        epoch: task.epoch,
        cancelToken: task.cancelToken,
        localCapabilityTier: task.localCapabilityTier,
        remoteCapabilityTier: task.remoteCapabilityTier,
        targetWidth: task.targetWidth,
        targetBox: task.targetBox,
      );
      if (task.cancelToken.isCancelled || task.epoch < _currentEpoch) {
        if (!task.completer.isCompleted) {
          task.completer.completeError(
            const ProcessingCancelledException('Discarded stale epoch result'),
          );
        }
        return;
      }
      if (!task.completer.isCompleted) {
        task.completer.complete(result);
      }
    } catch (e, s) {
      if (!task.completer.isCompleted) {
        task.completer.completeError(e, s);
      }
    } finally {
      _inFlight.remove(task);
      _activeCount = math.max(0, _activeCount - 1);
      if (!_disposed) {
        scheduleMicrotask(_pump);
      }
    }
  }
}

/// Loads raw page bytes from local storage or [ImageDownloader] without modifying them.
Future<Uint8List> loadReaderRawPageBytes({
  required String imageKey,
  required String? sourceKey,
  required String cid,
  required String eid,
  bool isPreload = false,
  void Function()? checkStop,
  void Function(VoidCallback listener)? registerCancelListener,
}) async {
  if (imageKey.startsWith('file://')) {
    final rawPath = imageKey.substring(7);
    var file = File(rawPath);
    if (!await file.exists()) {
      file = File(imageKey);
    }
    if (!await file.exists()) {
      throw StateError('Error: File not found ($rawPath)');
    }
    final bytes = await file.readAsBytes();
    checkStop?.call();
    if (bytes.isEmpty) {
      throw StateError('Error: Empty local image file');
    }
    return bytes;
  }

  final bytes = await ImageDownloader.consumeComicImage(
    imageKey: imageKey,
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    kind: isPreload
        ? ImageConsumerKind.background
        : ImageConsumerKind.foreground,
    checkStop: checkStop,
    registerCancelListener: registerCancelListener,
  );
  if (bytes.isEmpty) {
    throw StateError('Error: Empty response body.');
  }
  return bytes;
}

/// Flutter [ImageProvider] backed by [ImageProcessingEngine] & [LogicalPageRef].
///
/// Emits [LogicalPageImageInfo] so [ComicImage] knows whether the output is
/// already cropped to [LogicalPageRef.cropRect] or came from raw fallback.
class LogicalPageImageProvider extends ImageProvider<LogicalPageImageProvider> {
  const LogicalPageImageProvider({
    required this.page,
    required this.recipe,
    this.executionMode = ProcessingExecutionMode.localOnly,
    this.priority = LogicalPagePriority.currentPage,
    this.epoch = 0,
    this.enableResize = false,
    this.isPreload = false,
    this.scheduler,
    this.engine,
    this.customRawLoader,
    this.localCapabilityTier,
    this.remoteCapabilityTier,
    this.targetWidth,
    this.targetBox,
  });

  final LogicalPageRef page;
  final ImageProcessingRecipe recipe;
  final ProcessingExecutionMode executionMode;
  final LogicalPagePriority priority;
  final int epoch;
  final bool enableResize;
  final bool isPreload;
  final LogicalPageTaskScheduler? scheduler;
  final ImageProcessingEngine? engine;
  final Future<Uint8List> Function()? customRawLoader;
  final AlgorithmCostTier? localCapabilityTier;
  final AlgorithmCostTier? remoteCapabilityTier;
  final int? targetWidth;
  final DisplayTargetBox? targetBox;

  DualEffectiveRecipes resolveDualRecipes() {
    final resolvedEngine = engine ?? ImageProcessingEngine.instance;
    final localCap = resolvedEngine.resolveLocalCapabilityTier(
      override: localCapabilityTier,
    );
    final rawBox = targetBox ?? page.targetBox;
    final hasActiveTargetBox =
        recipe.enabled &&
        recipe.ditherAlgorithm != DitherAlgorithm.none &&
        rawBox != null &&
        rawBox.isValid;
    return resolveDualEffectiveRecipes(
      baseRecipe: recipe,
      localCapability: localCap,
      targetCapability:
          remoteCapabilityTier ?? resolvedEngine.remoteCapabilityTier,
      useRemoteTarget:
          executionMode != ProcessingExecutionMode.localOnly && !hasActiveTargetBox,
    );
  }

  String get identityKey {
    final dual = resolveDualRecipes();
    final effectiveBox = normalizeEffectiveTargetBox(
      targetBox ?? page.targetBox,
      dual.desired.effectiveRecipe,
    );
    final String widthSeg;
    if (effectiveBox != null) {
      widthSeg = effectiveBox.cacheSegment;
    } else {
      final effectiveWidth = normalizeEffectiveTargetWidth(
        targetWidth ?? page.targetWidth,
        dual.desired.effectiveRecipe,
      );
      widthSeg = (effectiveWidth != null && effectiveWidth > 0)
          ? 'w$effectiveWidth'
          : 'orig';
    }
    return '${page.logicalPageId}@${page.cropSegment}@$widthSeg@${dual.desired.pixelRecipeHash}@${executionMode.wireName}@$enableResize';
  }

  @override
  Future<LogicalPageImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<LogicalPageImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    LogicalPageImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return _LogicalPageStreamCompleter(
      provider: key,
      decode: decode,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is LogicalPageImageProvider && identityKey == other.identityKey;
  }

  @override
  int get hashCode => identityKey.hashCode;

  @override
  String toString() => 'LogicalPageImageProvider($identityKey)';
}

class _LogicalPageStreamCompleter extends ImageStreamCompleter {
  _LogicalPageStreamCompleter({
    required this.provider,
    required this.decode,
  }) {
    _start();
  }

  final LogicalPageImageProvider provider;
  final ImageDecoderCallback decode;
  ProcessingCancelToken _cancelToken = ProcessingCancelToken();
  bool _disposed = false;
  int _cancelRetryCount = 0;

  static const int _maxImagePixel = kReaderDecodeMaxImagePixels;

  static ui.TargetImageSize _getTargetSize(int width, int height) {
    if (width <= 0 || height <= 0) {
      return ui.TargetImageSize(width: width, height: height);
    }
    final imageRatio = width / height;
    if (imageRatio > 2 || imageRatio < 0.5) {
      return ui.TargetImageSize(width: width, height: height);
    }
    if (width * height > _maxImagePixel) {
      final ratio = math.sqrt(_maxImagePixel / (width * height));
      return ui.TargetImageSize(
        width: (width * ratio).round(),
        height: (height * ratio).round(),
      );
    }
    return ui.TargetImageSize(width: width, height: height);
  }

  @override
  void onDisposed() {
    _disposed = true;
    _cancelToken.cancel();
    super.onDisposed();
  }

  Future<void> _start() async {
    try {
      Future<Uint8List> loadRaw() {
        if (provider.customRawLoader != null) {
          return provider.customRawLoader!();
        }
        return loadReaderRawPageBytes(
          imageKey: provider.page.imageKey,
          sourceKey: provider.page.sourceKey.isEmpty
              ? null
              : provider.page.sourceKey,
          cid: provider.page.comicId,
          eid: provider.page.chapterEid,
          isPreload: provider.isPreload,
          checkStop: () {
            if (_cancelToken.isCancelled) {
              throw const ProcessingCancelledException();
            }
          },
          registerCancelListener: (listener) {
            _cancelToken.addListener(listener);
          },
        );
      }

      final scheduler = provider.scheduler;
      final effectiveEpoch = scheduler?.currentEpoch ?? provider.epoch;
      final LogicalPageResult result;
      if (scheduler != null) {
        result = await scheduler.schedule(
          page: provider.page,
          recipe: provider.recipe,
          mode: provider.executionMode,
          priority: provider.priority,
          epoch: effectiveEpoch,
          loadRawBytes: loadRaw,
          externalCancelToken: _cancelToken,
          engine: provider.engine,
          localCapabilityTier: provider.localCapabilityTier,
          remoteCapabilityTier: provider.remoteCapabilityTier,
          targetWidth: provider.targetWidth,
          targetBox: provider.targetBox,
        );
      } else {
        final engine = provider.engine ?? ImageProcessingEngine.instance;
        result = await engine.processLogicalPage(
          page: provider.page,
          recipe: provider.recipe,
          loadRawBytes: loadRaw,
          mode: provider.executionMode,
          priority: provider.priority,
          epoch: effectiveEpoch,
          cancelToken: _cancelToken,
          localCapabilityTier: provider.localCapabilityTier,
          remoteCapabilityTier: provider.remoteCapabilityTier,
          targetWidth: provider.targetWidth,
          targetBox: provider.targetBox,
        );
      }

      if (_disposed || _cancelToken.isCancelled) {
        return;
      }

      final buffer = await ui.ImmutableBuffer.fromUint8List(result.bytes);
      final codec = await decode(
        buffer,
        getTargetSize: provider.enableResize ? _getTargetSize : null,
      );
      try {
        final frame = await codec.getNextFrame();
        if (_disposed || _cancelToken.isCancelled) {
          frame.image.dispose();
          return;
        }
        setImage(
          LogicalPageImageInfo(
            image: frame.image,
            scale: 1.0,
            isCropped: result.isCropped,
            result: result,
          ),
        );
        if (result.remoteFallbackDegraded) {
          scheduleMicrotask(() {
            PaintingBinding.instance.imageCache.evict(provider);
          });
        }
      } finally {
        codec.dispose();
      }
    } on ProcessingCancelledException {
      if (!_disposed && hasListeners && _cancelRetryCount < 1) {
        _cancelRetryCount++;
        _cancelToken = ProcessingCancelToken();
        scheduleMicrotask(_start);
        return;
      }
      // Cancelled due to page jump / widget disposal: do not poison cache or spam errors.
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(provider);
      });
    } catch (e, s) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(provider);
      });
      if (!_disposed) {
        reportError(
          context: ErrorDescription('resolving logical page ${provider.page.logicalPageId}'),
          exception: e,
          stack: s,
        );
      }
    }
  }
}
