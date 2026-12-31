import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Stage A compile-time diagnostics switch. Default off; when off, all
/// call sites are wrapped in `if (kVeneraOcrDiag)` so the compiler can
/// constant-fold them away (no Stopwatch, no string building, no file IO).
const bool kVeneraOcrDiag = bool.fromEnvironment('VENERA_OCR_DIAG');

/// Ring buffer capacity limits.
const int kOcrDiagMaxRecords = 2000;
const int kOcrDiagMaxBytes = 512 * 1024;

/// Fixed diagnostics file name inside the application documents directory.
const String kOcrDiagFileName = 'venera_ocr_diag.log';

/// Short non-reversible fingerprint (FNV-1a, 8 hex chars). Never log raw
/// keys, URLs, paths, OCR text, or translated text.
String ocrDiagShortHash(String input) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < input.length; i++) {
    hash ^= input.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// Correlation id shared by coordinate and timing records of one page.
String ocrDiagPageId({
  required int? rawIndex,
  required String fingerprintSource,
  required int? ocrWidth,
  required int? ocrHeight,
}) {
  return 'p${rawIndex ?? -1}_${ocrDiagShortHash(fingerprintSource)}'
      '_${ocrWidth ?? 0}x${ocrHeight ?? 0}';
}

String _sanitize(Object? value) {
  if (value == null) return 'null';
  var text = value.toString();
  text = text.replaceAll(RegExp(r'[\s=]+'), '_');
  if (text.length > 64) text = text.substring(0, 64);
  return text;
}

/// Builds one structured `event key=value ...` line. Values are sanitized;
/// callers must only pass numbers, booleans, enum names, and short hashes.
String ocrDiagLine(String event, Map<String, Object?> fields) {
  final buffer = StringBuffer(event);
  fields.forEach((key, value) {
    buffer
      ..write(' ')
      ..write(key)
      ..write('=')
      ..write(_sanitize(value));
  });
  return buffer.toString();
}

/// Read-only diagnostic context passed from reader image construction sites
/// into [ComicImage] and the overlay painter. All fields are plain values;
/// constructing it never triggers layout, probing, or IO.
class OcrDiagContext {
  const OcrDiagContext({
    this.imagesPerPage,
    this.isSplit,
    this.pageImagesLength,
    this.photoScale,
    this.photoPositionX,
    this.photoPositionY,
    this.childWidth,
    this.childHeight,
    this.basePositionX,
    this.basePositionY,
    this.viewportWidth,
    this.viewportHeight,
    this.orientationOverride,
  });

  final int? imagesPerPage;
  final bool? isSplit;
  final int? pageImagesLength;
  final double? photoScale;
  final double? photoPositionX;
  final double? photoPositionY;
  final double? childWidth;
  final double? childHeight;
  final double? basePositionX;
  final double? basePositionY;
  final double? viewportWidth;
  final double? viewportHeight;
  final int? orientationOverride;

  OcrDiagContext copyWith({int? orientationOverride}) {
    return OcrDiagContext(
      imagesPerPage: imagesPerPage,
      isSplit: isSplit,
      pageImagesLength: pageImagesLength,
      photoScale: photoScale,
      photoPositionX: photoPositionX,
      photoPositionY: photoPositionY,
      childWidth: childWidth,
      childHeight: childHeight,
      basePositionX: basePositionX,
      basePositionY: basePositionY,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      orientationOverride: orientationOverride ?? this.orientationOverride,
    );
  }
}

/// Ring buffer + asynchronous serial file appender.
///
/// Records are kept in a bounded in-memory ring; [flush] atomically takes
/// and clears the pending queue before awaiting, and all writes run through
/// a single serial future chain, so concurrent flushes never duplicate
/// records. Nothing here is called from paint or pixel-scan hot paths
/// except cheap in-memory appends.
class OcrPerfDiag {
  OcrPerfDiag._();

  static final List<String> _records = <String>[];
  static int _bufferedBytes = 0;
  static int droppedRecords = 0;
  static Future<void> _writeChain = Future<void>.value();

  /// Test hook: replaces the file sink. Receives one batch of lines.
  static Future<void> Function(List<String> lines)? debugSinkOverride;

  static int get bufferedRecordCount => _records.length;
  static List<String> get debugBufferedRecords =>
      List<String>.unmodifiable(_records);

  static void record(String line) {
    if (!kVeneraOcrDiag) return;
    _records.add(line);
    _bufferedBytes += line.length + 1;
    while (_records.length > kOcrDiagMaxRecords ||
        _bufferedBytes > kOcrDiagMaxBytes) {
      if (_records.isEmpty) break;
      final removed = _records.removeAt(0);
      _bufferedBytes -= removed.length + 1;
      droppedRecords++;
    }
  }

  static void recordEvent(String event, Map<String, Object?> fields) {
    if (!kVeneraOcrDiag) return;
    record(ocrDiagLine(event, fields));
  }

  /// Atomically drains the pending queue and appends it asynchronously.
  /// Safe to call concurrently and from dispose (plain values only).
  static Future<void> flush() {
    if (!kVeneraOcrDiag) return Future<void>.value();
    if (_records.isEmpty && droppedRecords == 0) {
      return _writeChain;
    }
    final batch = List<String>.of(_records);
    final dropped = droppedRecords;
    _records.clear();
    _bufferedBytes = 0;
    droppedRecords = 0;
    if (dropped > 0) {
      batch.add(ocrDiagLine('diag_summary', {'droppedRecords': dropped}));
    }
    _writeChain = _writeChain.then((_) => _appendBatch(batch));
    return _writeChain;
  }

  static Future<void> _appendBatch(List<String> batch) async {
    if (batch.isEmpty) return;
    final sink = debugSinkOverride;
    if (sink != null) {
      await sink(batch);
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$kOcrDiagFileName');
      await file.writeAsString(
        '${batch.join('\n')}\n',
        mode: FileMode.append,
        flush: false,
      );
    } catch (_) {
      // Diagnostics must never break the reader.
    }
  }

  static void debugReset() {
    _records.clear();
    _bufferedBytes = 0;
    droppedRecords = 0;
    debugSinkOverride = null;
    _writeChain = Future<void>.value();
  }
}

/// Expected dest aspect after crop: (ocrW*cropW)/(ocrH*cropH).
/// cropW/cropH are normalized crop factors (1.0 when uncropped).
double? ocrDiagCropExpectedAspect({
  required int? ocrWidth,
  required int? ocrHeight,
  required double cropWidthFactor,
  required double cropHeightFactor,
}) {
  if (ocrWidth == null || ocrHeight == null || ocrWidth <= 0 || ocrHeight <= 0) {
    return null;
  }
  if (cropWidthFactor <= 0 || cropHeightFactor <= 0) return null;
  return (ocrWidth * cropWidthFactor) / (ocrHeight * cropHeightFactor);
}

/// Counts V candidates: [verticalExpandedByCluster] holds, per cluster,
/// whether each vertical candidate expanded.
({int total, int expandedClusters}) ocrDiagCountVCandidates(
  List<List<bool>> verticalExpandedByCluster,
) {
  var total = 0;
  var expandedClusters = 0;
  for (final cluster in verticalExpandedByCluster) {
    total += cluster.length;
    if (cluster.any((expanded) => expanded)) expandedClusters++;
  }
  return (total: total, expandedClusters: expandedClusters);
}

/// Tracks how long the translation overlay stays hidden while sampling.
/// A finish() with a stale version (superseded request) returns null and
/// does not consume the current request's start time.
class OcrSamplingHideTracker {
  int? _version;
  Stopwatch? _stopwatch;

  void start(int version) {
    _version = version;
    _stopwatch = Stopwatch()..start();
  }

  int? finish(int version) {
    if (_version != version || _stopwatch == null) return null;
    final elapsed = _stopwatch!.elapsedMicroseconds;
    _version = null;
    _stopwatch = null;
    return elapsed;
  }

  void reset() {
    _version = null;
    _stopwatch = null;
  }
}

/// Per-page-instance paint timing aggregate. One instance per ComicImage
/// state; never shared across pages. [add] returns true every 60 paints.
class OcrDiagPaintAggregate {
  int paintCount = 0;
  int clusterLayoutUsTotal = 0;
  int footnoteLayoutUsTotal = 0;
  int footnoteLayoutCallsTotal = 0;

  bool add({
    required int clusterLayoutUs,
    required int footnoteLayoutUs,
    int footnoteLayoutCalls = 0,
  }) {
    paintCount++;
    clusterLayoutUsTotal += clusterLayoutUs;
    footnoteLayoutUsTotal += footnoteLayoutUs;
    footnoteLayoutCallsTotal += footnoteLayoutCalls;
    return paintCount % 60 == 0;
  }

  Map<String, Object?> snapshot({required String? pageDiagId}) {
    return <String, Object?>{
      'pageDiagId': pageDiagId ?? 'na',
      'paintCount': paintCount,
      'clusterLayoutUsTotal': clusterLayoutUsTotal,
      'footnoteLayoutUsTotal': footnoteLayoutUsTotal,
      'footnoteLayoutCalls': footnoteLayoutCallsTotal,
    };
  }

  void reset() {
    paintCount = 0;
    clusterLayoutUsTotal = 0;
    footnoteLayoutUsTotal = 0;
    footnoteLayoutCallsTotal = 0;
  }
}

/// Static counters incremented only under [kVeneraOcrDiag] at trial sites.
class OcrDiagCounters {
  OcrDiagCounters._();
  static int fontTrials = 0;
  static int textPainterLayouts = 0;
  static int footnoteLayoutCalls = 0;

  static void resetLayoutTrials() {
    fontTrials = 0;
    textPainterLayouts = 0;
  }
}
