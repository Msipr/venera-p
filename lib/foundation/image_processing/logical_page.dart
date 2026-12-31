import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Pure-Dart normalized crop rectangle in `[0, 1] x [0, 1]`.
class NormalizedCropRect {
  const NormalizedCropRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  bool get isValid =>
      left.isFinite &&
      top.isFinite &&
      right.isFinite &&
      bottom.isFinite &&
      left >= 0.0 &&
      top >= 0.0 &&
      right <= 1.0 &&
      bottom <= 1.0 &&
      right > left &&
      bottom > top;

  bool get isFullImage =>
      left <= 1e-6 &&
      top <= 1e-6 &&
      (1.0 - right) <= 1e-6 &&
      (1.0 - bottom) <= 1e-6;

  String get cacheSegment =>
      '${left.toStringAsFixed(6)},${top.toStringAsFixed(6)},'
      '${right.toStringAsFixed(6)},${bottom.toStringAsFixed(6)}';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'left': left,
        'top': top,
        'right': right,
        'bottom': bottom,
      };

  static NormalizedCropRect? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final l = raw['left'];
    final t = raw['top'];
    final r = raw['right'];
    final b = raw['bottom'];
    if (l is! num || t is! num || r is! num || b is! num) return null;
    final rect = NormalizedCropRect(
      left: l.toDouble(),
      top: t.toDouble(),
      right: r.toDouble(),
      bottom: b.toDouble(),
    );
    return rect.isValid ? rect : null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NormalizedCropRect &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Physical target bounding box in device pixels used by dithered/halftone
/// recipes so processed bitmaps match the on-screen display size.
class DisplayTargetBox {
  const DisplayTargetBox({
    required this.maxWidth,
    this.maxHeight,
  });

  final int maxWidth;
  final int? maxHeight;

  bool get isValid =>
      maxWidth > 0 && (maxHeight == null || maxHeight! > 0);

  String get cacheSegment =>
      maxHeight != null ? 'box${maxWidth}x$maxHeight' : 'box${maxWidth}xinf';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'maxWidth': maxWidth,
        if (maxHeight != null) 'maxHeight': maxHeight,
      };

  static DisplayTargetBox? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final mw = (raw['maxWidth'] as num?)?.toInt();
    final mh = (raw['maxHeight'] as num?)?.toInt();
    if (mw == null || mw <= 0) return null;
    if (mh != null && mh <= 0) return null;
    return DisplayTargetBox(maxWidth: mw, maxHeight: mh);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DisplayTargetBox &&
          maxWidth == other.maxWidth &&
          maxHeight == other.maxHeight;

  @override
  int get hashCode => Object.hash(maxWidth, maxHeight);

  @override
  String toString() => 'DisplayTargetBox(${maxWidth}x${maxHeight ?? 'inf'})';
}

/// Priority tier for logical page processing & collaborative fetching.
enum LogicalPagePriority {
  currentPage(0),
  adjacentPage(1),
  preload(2);

  const LogicalPagePriority(this.rank);

  final int rank;

  static LogicalPagePriority fromWire(dynamic raw) {
    if (raw is int) {
      for (final v in values) {
        if (v.rank == raw) return v;
      }
    } else if (raw is String) {
      for (final v in values) {
        if (v.name == raw) return v;
      }
    }
    return LogicalPagePriority.preload;
  }
}

/// Execution strategy determining how a device resolves a processed logical page.
enum ProcessingExecutionMode {
  /// Process strictly on the local device and use local cache.
  localOnly('local_only'),

  /// Prefer desktop LAN processing server; automatically fall back locally on failure.
  remoteAssisted('remote_assisted'),

  /// Hybrid mode: prefer remote for heavy/preload or current page as configured,
  /// seamlessly falling back locally on timeout/disconnect/cancel.
  hybrid('hybrid');

  const ProcessingExecutionMode(this.wireName);

  final String wireName;

  static ProcessingExecutionMode fromWireName(dynamic raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.wireName == raw) return value;
      }
    }
    return ProcessingExecutionMode.localOnly;
  }
}

/// Stable logical page descriptor preserving pagination, split region, and reading order.
class LogicalPageRef {
  const LogicalPageRef({
    required this.sourceKey,
    required this.comicId,
    required this.chapterEid,
    required this.chapterIndex,
    required this.rawImageIndex,
    required this.rawPage1Based,
    required this.imageKey,
    this.subPageIndex = 0,
    this.cropRect,
    this.displayPage1Based,
    this.targetWidth,
    this.targetBox,
  });

  final String sourceKey;
  final String comicId;
  final String chapterEid;
  final int chapterIndex;
  final int rawImageIndex;
  final int rawPage1Based;
  final String imageKey;
  final int subPageIndex;
  final NormalizedCropRect? cropRect;
  final int? displayPage1Based;
  final int? targetWidth;
  final DisplayTargetBox? targetBox;

  String get cropSegment => cropRect?.cacheSegment ?? 'full';

  /// Deterministic logical page identity across reader, cache, and LAN collab.
  String get logicalPageId {
    final raw = '$sourceKey|$comicId|$chapterEid|$rawImageIndex|$subPageIndex|$cropSegment|$imageKey';
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 24);
  }

  /// Key for identifying the underlying raw image (never overwritten).
  String get rawDiskCacheKey => '$imageKey@$sourceKey@$comicId@$chapterEid';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sourceKey': sourceKey,
        'comicId': comicId,
        'chapterEid': chapterEid,
        'chapterIndex': chapterIndex,
        'rawImageIndex': rawImageIndex,
        'rawPage1Based': rawPage1Based,
        'imageKey': imageKey,
        'subPageIndex': subPageIndex,
        if (cropRect != null) 'cropRect': cropRect!.toJson(),
        if (displayPage1Based != null) 'displayPage1Based': displayPage1Based,
        if (targetWidth != null) 'targetWidth': targetWidth,
        if (targetBox != null) 'targetBox': targetBox!.toJson(),
        'logicalPageId': logicalPageId,
      };

  factory LogicalPageRef.fromJson(Map<String, dynamic> json) {
    return LogicalPageRef(
      sourceKey: json['sourceKey']?.toString() ?? '',
      comicId: json['comicId']?.toString() ?? '',
      chapterEid: json['chapterEid']?.toString() ?? '0',
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 1,
      rawImageIndex: (json['rawImageIndex'] as num?)?.toInt() ?? 0,
      rawPage1Based: (json['rawPage1Based'] as num?)?.toInt() ?? 1,
      imageKey: json['imageKey']?.toString() ?? '',
      subPageIndex: (json['subPageIndex'] as num?)?.toInt() ?? 0,
      cropRect: NormalizedCropRect.fromJson(json['cropRect']),
      displayPage1Based: (json['displayPage1Based'] as num?)?.toInt(),
      targetWidth: (json['targetWidth'] as num?)?.toInt(),
      targetBox: DisplayTargetBox.fromJson(json['targetBox']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LogicalPageRef && logicalPageId == other.logicalPageId;

  @override
  int get hashCode => logicalPageId.hashCode;
}

/// Cooperative cancellation token for page processing & remote requests.
class ProcessingCancelToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final fn in snapshot) {
      try {
        fn();
      } catch (_) {}
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

class ProcessingCancelledException implements Exception {
  const ProcessingCancelledException([this.message = 'Processing cancelled']);
  final String message;

  @override
  String toString() => 'ProcessingCancelledException: $message';
}

/// Output of processing a [LogicalPageRef] with a given recipe.
class LogicalPageResult {
  const LogicalPageResult({
    required this.bytes,
    required this.width,
    required this.height,
    required this.appliedRecipeKey,
    required this.isCropped,
    this.fromCache = false,
    this.fromRemote = false,
    this.fallbackUsed = false,
    this.tierClamped = false,
    this.remoteFallbackDegraded = false,
    this.isDitheredOutput = false,
    this.fallbackReason,
    this.elapsedMs = 0,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final String appliedRecipeKey;
  final bool isCropped;
  final bool fromCache;
  final bool fromRemote;
  final bool fallbackUsed;

  /// True when effective tier clamped requested algorithm or local `Heavy`.
  final bool tierClamped;

  /// True ONLY when remote execution was unavailable/failed AND local
  /// execution used a different effective pixel recipe hash than desired.
  final bool remoteFallbackDegraded;

  /// Whether [bytes] holds a processed image produced with an active dithering
  /// or halftone algorithm (`actualAlgorithm != DitherAlgorithm.none`), rather
  /// than raw original passthrough/fallback or a non-dithered recipe.
  final bool isDitheredOutput;

  bool get isEffectiveDitheredOutput =>
      isDitheredOutput && width > 0 && height > 0 && bytes.isNotEmpty;

  final String? fallbackReason;
  final int elapsedMs;
}
