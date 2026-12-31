import 'dart:math' as math;

import 'package:flutter/material.dart';

/// One slanted slice: [left] is its bounding-box left edge inside the
/// strip, [bboxWidth] the bounding-box width the child must fill, and
/// [pathPoints] the trapezoid corners relative to that bounding box.
typedef SlantedCoverSlice = ({
  double left,
  double bboxWidth,
  double baseWidth,
  List<Offset> pathPoints,
});

typedef SlantedCoverLayout = ({
  int sliceCount,
  double effectiveAngleDeg,
  double slantPx,
  List<SlantedCoverSlice> slices,
});

/// Pure geometry for the magazine slanted cover strip
/// (Stage 8-TopicVisual-1). Slices degrade by measured container
/// width and real cover count; covers are never duplicated to fill
/// slices, and a single cover is always a 0-degree full frame.
/// Outer edges stay vertical; internal edges are parallel slants
/// inset by half the seam on each side, and every child is laid out
/// at its bounding-box width so no blank triangle can appear.

/// Sanitizes [weights] to [count] shares clamped to
/// [minShare]..[maxShare] summing to 1, or null when no valid
/// positive finite weight exists (caller uses historic layout).
List<double>? clampedSliceShares(
  List<double>? weights,
  int count, {
  required double minShare,
  required double maxShare,
}) {
  if (weights == null || count < 2) return null;
  final raw = <double>[];
  var anyValid = false;
  for (var i = 0; i < count; i++) {
    final v = i < weights.length ? weights[i] : 1.0;
    if (v.isFinite && v > 0) {
      raw.add(v);
      anyValid = true;
    } else {
      raw.add(1.0);
    }
  }
  if (!anyValid) return null;
  final lo = math.min(minShare, 1.0 / count);
  final hi = math.max(maxShare, 1.0 / count);
  final shares = List<double>.filled(count, 0.0);
  final fixed = List<bool>.filled(count, false);
  var remaining = 1.0;
  for (var iter = 0; iter < count + 2; iter++) {
    var freeWeight = 0.0;
    var freeCount = 0;
    for (var i = 0; i < count; i++) {
      if (!fixed[i]) {
        freeWeight += raw[i];
        freeCount++;
      }
    }
    if (freeCount == 0) break;
    var clampedAny = false;
    for (var i = 0; i < count; i++) {
      if (fixed[i]) continue;
      final share = remaining * raw[i] / freeWeight;
      if (share < lo) {
        shares[i] = lo;
        fixed[i] = true;
        remaining -= lo;
        clampedAny = true;
      } else if (share > hi) {
        shares[i] = hi;
        fixed[i] = true;
        remaining -= hi;
        clampedAny = true;
      }
    }
    if (!clampedAny) {
      for (var i = 0; i < count; i++) {
        if (!fixed[i]) shares[i] = remaining * raw[i] / freeWeight;
      }
      break;
    }
  }
  // Exact-sum correction on the largest share.
  final sum = shares.fold<double>(0.0, (a, b) => a + b);
  var largest = 0;
  for (var i = 1; i < count; i++) {
    if (shares[i] > shares[largest]) largest = i;
  }
  shares[largest] += 1.0 - sum;
  return shares;
}

SlantedCoverLayout resolveSlantedCoverLayout({
  required double width,
  required double height,
  required int availableCount,
  double angleDeg = 11.0,
  double seamWidth = 3.0,

  /// Dynamic-banner override (Stage 8-TopicDetail-2): when set,
  /// replaces the width-tier slice cap (clamped 1..8) and keeps
  /// the slant even on narrow banners. Null preserves the
  /// historic hub tiers exactly.
  int? maxSlicesOverride,
  List<double>? sliceWeights,
}) {
  final w = math.max(0.0, width);
  final h = math.max(0.0, height);
  final (tierSlices, tierAngle) = switch (w) {
    < 260 => (1, 0.0),
    < 520 => (2, math.min(angleDeg, 10.0)),
    < 860 => (3, angleDeg),
    _ => (4, angleDeg),
  };
  final maxSlices = maxSlicesOverride == null
      ? tierSlices
      : math.min(8, math.max(1, maxSlicesOverride));
  final angle = maxSlicesOverride == null
      ? tierAngle
      : (w < 520 ? math.min(angleDeg, 10.0) : angleDeg);
  final count = math.min(math.max(availableCount, 0), maxSlices);
  if (count <= 1) {
    return (
      sliceCount: count,
      effectiveAngleDeg: 0.0,
      slantPx: 0.0,
      slices: [
        if (count == 1)
          (
            left: 0.0,
            bboxWidth: w,
            baseWidth: w,
            pathPoints: [Offset.zero, Offset(w, 0), Offset(w, h), Offset(0, h)],
          ),
      ],
    );
  }
  final minShare = math.min(
    1.0 / count,
    math.max(0.14, 40.0 / math.max(1.0, w)),
  );
  final weightedShares = clampedSliceShares(
    sliceWeights,
    count,
    minShare: minShare,
    maxShare: 0.55,
  );
  final weights =
      weightedShares ??
      (count == 3
          ? const [0.30, 0.40, 0.30]
          : List<double>.filled(count, 1.0 / count));
  final minSliceWidth = weightedShares == null
      ? w / count
      : weights.reduce(math.min) * w;
  final slantPx = math.min(
    math.tan(angle * math.pi / 180.0) * h,
    minSliceWidth * 0.42,
  );
  final boundaries = <double>[0.0];
  for (final weight in weights) {
    boundaries.add(boundaries.last + weight * w);
  }
  boundaries[count] = w;
  final halfSeam = seamWidth / 2;
  final slices = <SlantedCoverSlice>[];
  for (var i = 0; i < count; i++) {
    // Internal edge x at top/bottom; outer edges vertical.
    double edgeTop(int edge) => edge == 0
        ? 0.0
        : edge == count
        ? w
        : boundaries[edge] - slantPx / 2;
    double edgeBottom(int edge) => edge == 0
        ? 0.0
        : edge == count
        ? w
        : boundaries[edge] + slantPx / 2;
    var topLeft = edgeTop(i);
    var bottomLeft = edgeBottom(i);
    var topRight = edgeTop(i + 1);
    var bottomRight = edgeBottom(i + 1);
    if (i > 0) {
      topLeft += halfSeam;
      bottomLeft += halfSeam;
    }
    if (i < count - 1) {
      topRight -= halfSeam;
      bottomRight -= halfSeam;
    }
    final left = math.min(topLeft, bottomLeft);
    final right = math.max(topRight, bottomRight);
    slices.add((
      left: left,
      bboxWidth: right - left,
      baseWidth: boundaries[i + 1] - boundaries[i],
      pathPoints: [
        Offset(topLeft - left, 0),
        Offset(topRight - left, 0),
        Offset(bottomRight - left, h),
        Offset(bottomLeft - left, h),
      ],
    ));
  }
  return (
    sliceCount: count,
    effectiveAngleDeg: angle,
    slantPx: slantPx,
    slices: slices,
  );
}

class _SlantedSliceClipper extends CustomClipper<Path> {
  const _SlantedSliceClipper(this.points);
  final List<Offset> points;
  @override
  Path getClip(Size size) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_SlantedSliceClipper old) => old.points != points;
}

/// Stateless slanted cover strip. [itemBuilder] receives the slice
/// bounding-box width as the logical decode width so callers can
/// feed it straight into their decode bucketing.
class MagazineSlantedCoverStrip extends StatelessWidget {
  const MagazineSlantedCoverStrip({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    required this.emptyPlaceholder,
    this.seamColor,
    this.maxSlicesOverride,
    this.sliceWeights,
  });

  final double height;
  final int itemCount;
  final Widget Function(
    BuildContext context,
    int index,
    double logicalDecodeWidth,
  )
  itemBuilder;
  final Widget emptyPlaceholder;
  final Color? seamColor;
  final int? maxSlicesOverride;
  final List<double>? sliceWeights;

  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) {
      return SizedBox(height: height, child: emptyPlaceholder);
    }
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 0.0;
          final layout = resolveSlantedCoverLayout(
            width: width,
            height: height,
            availableCount: itemCount,
            maxSlicesOverride: maxSlicesOverride,
            sliceWeights: sliceWeights,
          );
          return ColoredBox(
            color: seamColor ?? Theme.of(context).colorScheme.surface,
            child: Stack(
              children: [
                for (var i = 0; i < layout.slices.length; i++)
                  Positioned(
                    left: layout.slices[i].left,
                    top: 0,
                    width: layout.slices[i].bboxWidth,
                    height: height,
                    child: ClipPath(
                      clipper: _SlantedSliceClipper(
                        layout.slices[i].pathPoints,
                      ),
                      child: itemBuilder(
                        context,
                        i,
                        layout.slices[i].bboxWidth,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Bottom gradient + title/subtitle overlay shared by Hub visual
/// cards and the future Discover portal. Pure gradient, no blur.
class TopicGradientTitleOverlay extends StatelessWidget {
  const TopicGradientTitleOverlay({
    super.key,
    required this.title,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 26, 10, 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 1.0],
              colors: [
                Colors.transparent,
                Colors.black.withValues(alpha: 0.88),
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Editorial single-cover layout: left portrait cover at
/// height*0.82 (never stretched/cropped across a wide card) plus a
/// theme-tinted gradient panel carrying title/subtitle on the right.
class TopicEditorialSingleCover extends StatelessWidget {
  const TopicEditorialSingleCover({
    super.key,
    required this.height,
    required this.cover,
    required this.title,
    this.subtitle,
  });
  final double height;
  final Widget cover;
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: height * 0.82, child: cover),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color.alphaBlend(
                      scheme.primary.withValues(alpha: 0.28),
                      scheme.surfaceContainerHighest,
                    ),
                    scheme.surfaceContainerHighest,
                  ],
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One cell of the vertical-slice / mosaic layouts. [decodeWidth]
/// is max(cellW, 0.75*cellH) so narrow slices never decode blurry.
typedef TopicCoverCell = ({Rect rect, double decodeWidth});

typedef VerticalSliceLayout = ({
  int sliceCount,
  double gap,
  double cellWidth,
  List<TopicCoverCell> cells,
});

/// Pure geometry for the vertical slice strip (Visual-3): narrow
/// rounded vertical slices, min slice width 40, gap 5, at most 6.
/// Covers are never duplicated; 1 cover is one full-width cell
/// (hosts route it to [TopicEditorialSingleCover]).
VerticalSliceLayout resolveVerticalSliceLayout({
  required double width,
  required double height,
  required int availableCount,
  List<double>? sliceWeights,
}) {
  final w = math.max(0.0, width);
  final h = math.max(0.0, height);
  const gap = 5.0;
  if (availableCount <= 0 || w <= 0) {
    return (sliceCount: 0, gap: gap, cellWidth: 0.0, cells: const []);
  }
  final byWidth = math.max(1, ((w + gap) / 45).floor());
  final n = math.min(availableCount, math.min(6, byWidth));
  final avail = w - (n - 1) * gap;
  final cellW = avail / n;
  final shares = n < 2
      ? null
      : clampedSliceShares(
          sliceWeights,
          n,
          minShare: 40.0 / avail,
          maxShare: 1.0 - (n - 1) * 40.0 / avail,
        );
  if (shares == null) {
    return (
      sliceCount: n,
      gap: gap,
      cellWidth: cellW,
      cells: [
        for (var i = 0; i < n; i++)
          (
            rect: Rect.fromLTWH(i * (cellW + gap), 0, cellW, h),
            decodeWidth: math.max(cellW, 0.75 * h),
          ),
      ],
    );
  }
  final widths = [for (final share in shares) share * avail];
  widths[n - 1] = avail - widths.take(n - 1).fold<double>(0.0, (a, b) => a + b);
  final cells = <TopicCoverCell>[];
  var x = 0.0;
  for (var i = 0; i < n; i++) {
    cells.add((
      rect: Rect.fromLTWH(x, 0, widths[i], h),
      decodeWidth: math.max(widths[i], 0.75 * h),
    ));
    x += widths[i] + gap;
  }
  return (sliceCount: n, gap: gap, cellWidth: cellW, cells: cells);
}

typedef AsymmetricMosaicLayout = ({
  int cellCount,
  double gap,
  double leftWidth,
  List<TopicCoverCell> cells,
});

/// Pure geometry for the asymmetric mosaic (Visual-3): one large
/// left cover (55% of width minus gap) plus a right zone that
/// degrades 2 = one tall, 3 = two stacked, 4 = top + bottom pair,
/// 5+ = 2x2. Never duplicates covers.
AsymmetricMosaicLayout resolveAsymmetricMosaicLayout({
  required double width,
  required double height,
  required int availableCount,
}) {
  final w = math.max(0.0, width);
  final h = math.max(0.0, height);
  const gap = 5.0;
  if (availableCount <= 0 || w <= 0) {
    return (cellCount: 0, gap: gap, leftWidth: 0.0, cells: const []);
  }
  final n = math.min(availableCount, 5);
  if (n == 1) {
    return (
      cellCount: 1,
      gap: gap,
      leftWidth: w,
      cells: [
        (rect: Rect.fromLTWH(0, 0, w, h), decodeWidth: math.max(w, 0.75 * h)),
      ],
    );
  }
  final leftW = 0.55 * (w - gap);
  final rightX = leftW + gap;
  final rightW = w - rightX;
  final halfH = (h - gap) / 2;
  final halfRightW = (rightW - gap) / 2;
  TopicCoverCell cell(double x, double y, double cw, double ch) =>
      (rect: Rect.fromLTWH(x, y, cw, ch), decodeWidth: math.max(cw, 0.75 * ch));
  final cells = <TopicCoverCell>[
    cell(0, 0, leftW, h),
    if (n == 2) cell(rightX, 0, rightW, h),
    if (n == 3) ...[
      cell(rightX, 0, rightW, halfH),
      cell(rightX, halfH + gap, rightW, halfH),
    ],
    if (n == 4) ...[
      cell(rightX, 0, rightW, halfH),
      cell(rightX, halfH + gap, halfRightW, halfH),
      cell(rightX + halfRightW + gap, halfH + gap, halfRightW, halfH),
    ],
    if (n >= 5) ...[
      cell(rightX, 0, halfRightW, halfH),
      cell(rightX + halfRightW + gap, 0, halfRightW, halfH),
      cell(rightX, halfH + gap, halfRightW, halfH),
      cell(rightX + halfRightW + gap, halfH + gap, halfRightW, halfH),
    ],
  ];
  return (cellCount: n, gap: gap, leftWidth: leftW, cells: cells);
}

Widget _coverCells(
  double height,
  List<TopicCoverCell> cells,
  Widget Function(BuildContext, int, double) itemBuilder,
) {
  return SizedBox(
    height: height,
    child: LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          for (var i = 0; i < cells.length; i++)
            Positioned.fromRect(
              rect: cells[i].rect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: itemBuilder(context, i, cells[i].decodeWidth),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Stateless vertical slice strip (Visual-3), isomorphic to
/// [MagazineSlantedCoverStrip].
class TopicVerticalSliceStrip extends StatelessWidget {
  const TopicVerticalSliceStrip({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    required this.emptyPlaceholder,
    this.sliceWeights,
  });
  final double height;
  final int itemCount;
  final Widget Function(BuildContext, int, double) itemBuilder;
  final Widget emptyPlaceholder;
  final List<double>? sliceWeights;
  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) {
      return SizedBox(height: height, child: emptyPlaceholder);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        final layout = resolveVerticalSliceLayout(
          width: width,
          height: height,
          availableCount: itemCount,
          sliceWeights: sliceWeights,
        );
        return _coverCells(height, layout.cells, itemBuilder);
      },
    );
  }
}

/// Stateless asymmetric mosaic (Visual-3), isomorphic to
/// [MagazineSlantedCoverStrip].
class TopicAsymmetricMosaic extends StatelessWidget {
  const TopicAsymmetricMosaic({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    required this.emptyPlaceholder,
  });
  final double height;
  final int itemCount;
  final Widget Function(BuildContext, int, double) itemBuilder;
  final Widget emptyPlaceholder;
  @override
  Widget build(BuildContext context) {
    if (itemCount <= 0) {
      return SizedBox(height: height, child: emptyPlaceholder);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        final layout = resolveAsymmetricMosaicLayout(
          width: width,
          height: height,
          availableCount: itemCount,
        );
        return _coverCells(height, layout.cells, itemBuilder);
      },
    );
  }
}
