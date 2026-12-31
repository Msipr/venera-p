import 'dart:math' as math;
import 'package:venera/foundation/appdata.dart';

enum ListScrollDirection { vertical, horizontal, verticalSwipePage }

/// Surfaces that can override the global list scroll direction.
const listScrollSurfaces = [
  'search', 'favorites', 'category', 'explore', 'ranking', 'networkFavorites',
];

/// Local-only prefs: {global: vertical|horizontal|verticalSwipePage,
/// surfaces: {search: follow|vertical|horizontal, ...}}
class ListScrollDirectionPrefs {
  static const key = 'listScrollDirectionPrefs';
  static Map<String, dynamic> _raw() {
    final v = appdata.settings[key];
    return v is Map ? Map<String, dynamic>.from(v) : {};
  }
  static ListScrollDirection get global =>
      ListScrollDirection.values.firstWhere(
          (d) => d.name == _raw()['global'],
          orElse: () => ListScrollDirection.vertical);
  static String surfaceChoice(String? surface) {
    final s = _raw()['surfaces'];
    if (surface == null || s is! Map) return 'follow';
    final v = s[surface];
    return ListScrollDirection.values.any((d) => d.name == v) ? v as String : 'follow';
  }
  static ListScrollDirection resolve(String? surface) {
    final c = surfaceChoice(surface);
    return ListScrollDirection.values.firstWhere((d) => d.name == c,
        orElse: () => global);
  }
  static Future<void> setGlobal(ListScrollDirection d) async {
    final raw = _raw(); raw['global'] = d.name;
    appdata.settings[key] = raw; await appdata.saveData(false);
  }
  static Future<void> setSurface(String surface, String choice) async {
    final raw = _raw();
    final s = raw['surfaces'] is Map
        ? Map<String, dynamic>.from(raw['surfaces'] as Map) : <String, dynamic>{};
    s[surface] = choice; raw['surfaces'] = s;
    appdata.settings[key] = raw; await appdata.saveData(false);
  }
}

/// Whole-viewport grid geometry: complete rows/cols only, first/last
/// card never truncated. Mirrors SliverGridDelegateWithComics sizing
/// (spacing 0 in the delegate) while accounting for padding/spacing so
/// rows*itemHeight+(rows-1)*mainSpacing <= usable height (epsilon-safe).
({int cols, int rows, double itemWidth, double itemHeight, int capacity,
    double fittedScale})
    horizontalViewportGeometry({
  required double width, required double height,
  required bool brief, required double scale,
  double horizontalPadding = 0, double verticalPadding = 0,
  double mainAxisSpacing = 0, double crossAxisSpacing = 0,
}) {
  final usableW = math.max(1.0, width - horizontalPadding);
  final usableH = math.max(1.0, height - verticalPadding);
  final int naturalCols; final double naturalW; final double naturalH;
  if (brief) {
    naturalCols = math.max(1, ((usableW + crossAxisSpacing) / (192.0 * scale + crossAxisSpacing)).ceil());
    naturalW = (usableW - crossAxisSpacing * (naturalCols - 1)) / naturalCols;
    naturalH = naturalW / 0.64;
  } else {
    naturalCols = math.max(1, (usableW + crossAxisSpacing) ~/ (360 + crossAxisSpacing));
    naturalW = (usableW - crossAxisSpacing * (naturalCols - 1)) / naturalCols;
    naturalH = 152 * scale;
  }
  final floorRows = ((usableH + mainAxisSpacing + 1e-6) /
      (naturalH + mainAxisSpacing)).floor();
  final leftover = usableH - (floorRows * naturalH +
      math.max(0, floorRows - 1) * mainAxisSpacing);
  // Dynamically shrink cards (preserve brief aspect) to fit an extra
  // row instead of truncating it / wasting a large partial row, down
  // to a readable floor. Also shrink a single row taller than viewport.
  const minScale = 0.62;
  final tryRows = <int>{
    math.max(1, floorRows),
    if (floorRows >= 1 && leftover >= naturalH * 0.35) floorRows + 1,
  };
  ({int cols,int rows,double w,double h,double ratio})? best;
  for (final rows in tryRows) {
    final maxCols = naturalCols;
    for (var cols = naturalCols; cols <= maxCols; cols++) {
      final w = (usableW - crossAxisSpacing * (cols - 1)) / cols;
      if (w <= 0) continue;
      double h;
      var itemW = w;
      if (brief) {
        // Shrink height to fit rows, width follows aspect (centered
        // by caller padding); never exceed natural size.
        h = math.min(naturalH,
            (usableH - mainAxisSpacing * (rows - 1)) / rows);
        itemW = math.min(w, h * 0.64);
        h = itemW / 0.64;
      } else {
        h = math.min(naturalH,
            (usableH - mainAxisSpacing * (rows - 1)) / rows);
      }
      final totalH = rows * h + (rows - 1) * mainAxisSpacing;
      if (totalH > usableH + 1e-6) continue;
      final ratio = h / naturalH;
      if (ratio < minScale && floorRows >= 1) continue;
      if (brief && h < 120 && usableH >= 120) continue;
      if (!brief && h < 88 && usableH >= 88) continue;
      final cand = (cols: cols, rows: rows, w: itemW, h: h, ratio: ratio);
      if (best == null ||
          cand.cols * cand.rows > best.cols * best.rows ||
          (cand.cols * cand.rows == best.cols * best.rows &&
              (cand.ratio - 1).abs() < (best.ratio - 1).abs())) {
        best = cand;
      }
    }
  }
  if (best == null) {
    // Viewport shorter than one readable row: shrink single row to fit
    // height exactly (brief: widen cols until aspect height fits).
    var cols = naturalCols;
    var w = naturalW; var h = naturalH;
    if (brief) {
      h = usableH; w = math.min(naturalW, h * 0.64); h = w / 0.64;
    } else {
      h = usableH;
    }
    best = (cols: cols, rows: 1, w: w, h: h, ratio: h / naturalH);
  }
  final b = best;
  return (cols: b.cols, rows: b.rows, itemWidth: b.w,
      itemHeight: b.h, capacity: b.cols * b.rows, fittedScale: b.ratio);
}

/// Chunk index containing [anchorKey] (stable sourceKey@id), falling back
/// to the chunk containing [fallbackIndex]; used to keep the browsed comic
/// visible across size/card-type changes instead of keeping viewport index.
int horizontalAnchorChunk(List<List<String>> chunkKeys, String? anchorKey,
    int fallbackIndex) {
  if (chunkKeys.isEmpty) return 0;
  if (anchorKey != null) {
    for (var i = 0; i < chunkKeys.length; i++) {
      if (chunkKeys[i].contains(anchorKey)) return i;
    }
  }
  var seen = 0;
  for (var i = 0; i < chunkKeys.length; i++) {
    seen += chunkKeys[i].length;
    if (fallbackIndex < seen) return i;
  }
  return chunkKeys.length - 1;
}
