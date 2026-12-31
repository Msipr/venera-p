import 'dart:math' as math;
import 'dart:typed_data';

import 'package:venera/pages/reader/margin_profile.dart';

/// Three-tier reader paper background mode.
enum ReaderBackgroundMode {
  /// Disabled: use theme default `colorScheme.surface`, no background analysis.
  off(0),

  /// Background color smoothly follows the currently displayed logical page's paper color.
  followCurrentPage(1),

  /// Background color converges to a chapter-wide steady median across reliable observed pages.
  unifiedChapter(2);

  const ReaderBackgroundMode(this.value);

  final int value;

  static ReaderBackgroundMode fromValue(Object? raw) {
    final int v = raw is num ? raw.toInt() : 0;
    return switch (v) {
      1 => ReaderBackgroundMode.followCurrentPage,
      2 => ReaderBackgroundMode.unifiedChapter,
      _ => ReaderBackgroundMode.off,
    };
  }
}

/// Column range and physical binding side resolved for a page or cropped logical half.
class ReaderPageColumnMapping {
  const ReaderPageColumnMapping({
    required this.colStart,
    required this.colEnd,
    required this.bindingSide,
  });

  final int colStart;
  final int colEnd;
  final MarginBindingSide bindingSide;
}

/// Viewport position snapshot for a single Continuous list item.
class ReaderViewportItemPosition {
  const ReaderViewportItemPosition({
    required this.index,
    required this.itemLeadingEdge,
    required this.itemTrailingEdge,
  });

  final int index;
  final double itemLeadingEdge;
  final double itemTrailingEdge;
}

/// Layer 1 (Pure Dart): Maps normalized crop bounds `[cropLeft, cropRight]` to
/// pixel columns `[colStart, colEnd)` and physical [MarginBindingSide].
///
/// - Unsplit single page / unsplit spread (`cropLeft == null || cropRight == null`):
///   `[0, imageWidth)` with `MarginBindingSide.none`.
/// - Split logical page (`cropLeft != null && cropRight != null`):
///   physical left (`cropLeft == 0.0`) -> `MarginBindingSide.right`;
///   physical right (`cropRight == 1.0`) -> `MarginBindingSide.left`;
///   otherwise `MarginBindingSide.none`.
ReaderPageColumnMapping resolveReaderPageColumnMapping({
  required int imageWidth,
  double? cropLeft,
  double? cropRight,
}) {
  if (imageWidth <= 0) {
    return const ReaderPageColumnMapping(
      colStart: 0,
      colEnd: 0,
      bindingSide: MarginBindingSide.none,
    );
  }
  if (cropLeft == null || cropRight == null) {
    return ReaderPageColumnMapping(
      colStart: 0,
      colEnd: imageWidth,
      bindingSide: MarginBindingSide.none,
    );
  }
  if (!cropLeft.isFinite || !cropRight.isFinite) {
    return const ReaderPageColumnMapping(
      colStart: 0,
      colEnd: 0,
      bindingSide: MarginBindingSide.none,
    );
  }

  final int colStart = (cropLeft * imageWidth).round().clamp(0, imageWidth);
  final int colEnd = (cropRight * imageWidth).round().clamp(0, imageWidth);

  const double eps = 1e-6;
  final MarginBindingSide bindingSide;
  if (cropLeft.abs() < eps && cropRight < 1.0 - eps) {
    bindingSide = MarginBindingSide.right;
  } else if ((cropRight - 1.0).abs() < eps && cropLeft > eps) {
    bindingSide = MarginBindingSide.left;
  } else {
    bindingSide = MarginBindingSide.none;
  }

  return ReaderPageColumnMapping(
    colStart: colStart,
    colEnd: colEnd,
    bindingSide: bindingSide,
  );
}

/// Layer 1 (Pure Dart): Extracts a reliable `0xFFRRGGBB` paper color using
/// [MarginProfileAnalyzer.analyze], decoupled from padding enablement/amounts.
///
/// Reliable reasons: `noContentBounds`, `bothSidesFlush`, `alreadyAligned`,
/// `bleedRisk`, `paddingTooLarge`, and `enabled`.
/// Unreliable reasons (`invalidInput`, `notWhitePaper`, `lowPaperConfidence`)
/// and invalid inputs safely return `null`.
int? extractReliablePaperColor({
  required Uint8List rgba,
  required int width,
  required int height,
  double? cropLeft,
  double? cropRight,
  MarginProfileConfig config = MarginProfileConfig.defaults,
}) {
  if (width <= 0 || height <= 0 || width > (1 << 29) ~/ height) {
    return null;
  }
  if (rgba.length != width * height * 4) {
    return null;
  }

  final ReaderPageColumnMapping mapping = resolveReaderPageColumnMapping(
    imageWidth: width,
    cropLeft: cropLeft,
    cropRight: cropRight,
  );
  if (mapping.colEnd <= mapping.colStart) {
    return null;
  }

  final MarginProfile profile = MarginProfileAnalyzer.analyze(
    rgba: rgba,
    width: width,
    height: height,
    colStart: mapping.colStart,
    colEnd: mapping.colEnd,
    bindingSide: mapping.bindingSide,
    config: config,
  );

  switch (profile.reason) {
    case MarginProfileReason.invalidInput:
    case MarginProfileReason.notWhitePaper:
    case MarginProfileReason.lowPaperConfidence:
      return null;
    case MarginProfileReason.noContentBounds:
    case MarginProfileReason.bothSidesFlush:
    case MarginProfileReason.alreadyAligned:
    case MarginProfileReason.bleedRisk:
    case MarginProfileReason.paddingTooLarge:
    case MarginProfileReason.enabled:
      return profile.marginPaperColor ?? profile.paperColor;
  }
}

/// Pure Dart helper for Continuous mode: picks the centered chapter screen index
/// (`1..visibleScreenCount`) from visible [positions], preferring items straddling
/// viewport center (`0.5`) and falling back to maximum visible overlap.
int? resolveCenteredContinuousItemIndex(
  Iterable<ReaderViewportItemPosition> positions,
  int visibleScreenCount,
) {
  if (visibleScreenCount <= 0) {
    return null;
  }

  final List<ReaderViewportItemPosition> visible = <ReaderViewportItemPosition>[];
  for (final ReaderViewportItemPosition p in positions) {
    if (p.index < 1 || p.index > visibleScreenCount) {
      continue;
    }
    if (p.itemTrailingEdge <= 0.0 || p.itemLeadingEdge >= 1.0) {
      continue;
    }
    visible.add(p);
  }
  if (visible.isEmpty) {
    return null;
  }

  ReaderViewportItemPosition? bestStraddling;
  double bestStraddleDist = double.infinity;
  for (final ReaderViewportItemPosition p in visible) {
    if (p.itemLeadingEdge <= 0.5 && p.itemTrailingEdge >= 0.5) {
      final double center = (p.itemLeadingEdge + p.itemTrailingEdge) * 0.5;
      final double dist = (center - 0.5).abs();
      if (bestStraddling == null ||
          dist < bestStraddleDist - 1e-9 ||
          ((dist - bestStraddleDist).abs() <= 1e-9 && p.index < bestStraddling.index)) {
        bestStraddling = p;
        bestStraddleDist = dist;
      }
    }
  }
  if (bestStraddling != null) {
    return bestStraddling.index;
  }

  ReaderViewportItemPosition? bestOverlapItem;
  double bestOverlap = -1.0;
  double bestOverlapDist = double.infinity;
  for (final ReaderViewportItemPosition p in visible) {
    final double overlap =
        math.min(1.0, p.itemTrailingEdge) - math.max(0.0, p.itemLeadingEdge);
    final double center = (p.itemLeadingEdge + p.itemTrailingEdge) * 0.5;
    final double dist = (center - 0.5).abs();
    if (bestOverlapItem == null ||
        overlap > bestOverlap + 1e-9 ||
        ((overlap - bestOverlap).abs() <= 1e-9 && dist < bestOverlapDist - 1e-9) ||
        ((overlap - bestOverlap).abs() <= 1e-9 &&
            (dist - bestOverlapDist).abs() <= 1e-9 &&
            p.index < bestOverlapItem.index)) {
      bestOverlapItem = p;
      bestOverlap = overlap;
      bestOverlapDist = dist;
    }
  }
  return bestOverlapItem?.index;
}

/// Layer 2 (Pure Dart): Session-isolated state, per-page cache, in-flight deduplication,
/// stale-result guard, and mode 0/1/2 paper background color resolution.
class ReaderBackgroundState {
  /// Minimum per-channel absolute delta required to update the active unified chapter color
  /// after the first reliable sample is established (hysteresis anti-jitter guard).
  static const int unifiedColorHysteresisThreshold = 4;

  int _sessionSerial = 0;
  String _sessionToken = '0|||';
  ReaderBackgroundMode _mode = ReaderBackgroundMode.off;
  String? _activePageKey;

  final Map<String, int?> _pageColorCache = <String, int?>{};
  final Set<String> _inFlightKeys = <String>{};
  final Map<String, int> _reliableColorsByPage = <String, int>{};
  int? _activeUnifiedColor;

  String get sessionToken => _sessionToken;
  ReaderBackgroundMode get mode => _mode;
  String? get activePageKey => _activePageKey;
  int get reliableSampleCount => _reliableColorsByPage.length;
  int get cachedPageCount => _pageColorCache.length;

  /// Starts a new isolated session (e.g. on chapter/comic switch or chapter reopen),
  /// invalidating all prior cached results, in-flight keys, and mode 2 statistics.
  String startSession({
    required String comicId,
    required String sourceKey,
    required String chapterKey,
  }) {
    _sessionSerial++;
    _sessionToken = '$_sessionSerial|$comicId|$sourceKey|$chapterKey';
    _activePageKey = null;
    _pageColorCache.clear();
    _inFlightKeys.clear();
    _reliableColorsByPage.clear();
    _activeUnifiedColor = null;
    return _sessionToken;
  }

  void setMode(ReaderBackgroundMode mode) {
    _mode = mode;
  }

  void setActivePageKey(String? pageKey) {
    _activePageKey = pageKey;
  }

  bool hasCachedResult(String pageKey) => _pageColorCache.containsKey(pageKey);

  int? getCachedColor(String pageKey) => _pageColorCache[pageKey];

  /// Returns `true` and marks [pageKey] in-flight if analysis should be scheduled
  /// for `(sessionToken, pageKey)`. Always returns `false` in mode `off` or for
  /// stale sessions, already-cached pages, or already in-flight pages.
  bool tryBeginAnalysis(String sessionToken, String pageKey) {
    if (_mode == ReaderBackgroundMode.off) {
      return false;
    }
    if (sessionToken != _sessionToken) {
      return false;
    }
    if (_pageColorCache.containsKey(pageKey) || _inFlightKeys.contains(pageKey)) {
      return false;
    }
    _inFlightKeys.add(pageKey);
    return true;
  }

  /// Releases an in-flight lock without caching `null` or touching mode 2 statistics,
  /// allowing subsequent visits to retry transient image/decode failures.
  void abortAnalysis(String sessionToken, String pageKey) {
    if (sessionToken != _sessionToken) {
      return;
    }
    _inFlightKeys.remove(pageKey);
  }

  /// Commits an async paper color result for `(sessionToken, pageKey)`.
  ///
  /// - If [sessionToken] does not match the current active session, the result is
  ///   discarded completely and returns `false`.
  /// - If [sessionToken] matches, caches the result and updates mode 2 median
  ///   statistics even if the user already scrolled away from [pageKey]; mode 1
  ///   display color still reads strictly from [_activePageKey].
  bool commitAnalysisResult({
    required String sessionToken,
    required String pageKey,
    required int? paperColor,
  }) {
    if (sessionToken != _sessionToken) {
      return false;
    }
    _inFlightKeys.remove(pageKey);
    _pageColorCache[pageKey] = paperColor;

    if (paperColor != null) {
      _reliableColorsByPage[pageKey] = paperColor;
      final int candidateMedian = _computeChannelMedian(_reliableColorsByPage.values);
      if (_activeUnifiedColor == null) {
        _activeUnifiedColor = candidateMedian;
      } else if (_maxChannelDiff(candidateMedian, _activeUnifiedColor!) >=
          unifiedColorHysteresisThreshold) {
        _activeUnifiedColor = candidateMedian;
      }
    }
    return true;
  }

  /// Resolves the `0xFFRRGGBB` background color for the current [mode] and [_activePageKey],
  /// or `null` when disabled / unavailable / unreliable (UI falls back to theme surface).
  int? resolveDisplayColor() {
    switch (_mode) {
      case ReaderBackgroundMode.off:
        return null;
      case ReaderBackgroundMode.followCurrentPage:
        final String? key = _activePageKey;
        if (key == null) {
          return null;
        }
        return _pageColorCache[key];
      case ReaderBackgroundMode.unifiedChapter:
        return _activeUnifiedColor;
    }
  }

  static int _computeChannelMedian(Iterable<int> colors) {
    final List<int> rs = <int>[];
    final List<int> gs = <int>[];
    final List<int> bs = <int>[];
    for (final int c in colors) {
      rs.add((c >> 16) & 0xFF);
      gs.add((c >> 8) & 0xFF);
      bs.add(c & 0xFF);
    }
    rs.sort();
    gs.sort();
    bs.sort();
    final int mid = rs.length ~/ 2;
    return 0xFF000000 | (rs[mid] << 16) | (gs[mid] << 8) | bs[mid];
  }

  static int _maxChannelDiff(int a, int b) {
    final int dr = (((a >> 16) & 0xFF) - ((b >> 16) & 0xFF)).abs();
    final int dg = (((a >> 8) & 0xFF) - ((b >> 8) & 0xFF)).abs();
    final int db = ((a & 0xFF) - (b & 0xFF)).abs();
    return math.max(dr, math.max(dg, db));
  }
}
