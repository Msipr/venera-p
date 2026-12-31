import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';

export 'package:venera/foundation/launcher/launcher_config.dart'
    show
        MultiCoverBreathingIntensity,
        MultiCoverLayoutMode,
        MultiCoverRhythmPreset,
        MultiCoverSideDim;

/// One keyframe of a Ken Burns camera path: [scale] plus a focal
/// offset expressed as a fraction (-1..1) of the maximum safe pan
/// range at that scale, so the cover always fills the viewport.
typedef KenBurnsKeyframe = ({double scale, double fx, double fy});

/// Parameterized camera point P(t) = (x, y, zoom). [x]/[y] are
/// the viewport centre in normalized cover coordinates (0..1 is
/// the cover; values may leave that range in principle, though
/// the current paths keep the visible rect blank-free), [zoom]
/// is the transform scale. Speed only changes how fast t moves
/// along this fixed geometric path; it never changes the path
/// or any carousel clock.
class KenBurnsCameraPoint {
  const KenBurnsCameraPoint(this.x, this.y, this.zoom);
  final double x;
  final double y;
  final double zoom;
}

/// Quantified coverage of one cover by the visible viewport
/// rects along a camera path (not merely centre travel and
/// not merely AnimationStatus.completed). Ratios are 0..1;
/// [uncoveredRegions] are normalized cover rects (grid cells
/// whose centre was never inside a visible rect).
class KenBurnsCoverageResult {
  const KenBurnsCoverageResult({
    required this.coverageRatio,
    required this.horizontalCoverage,
    required this.verticalCoverage,
    required this.uncoveredRegions,
    required this.coverageCompleted,
  });
  final double coverageRatio;
  final double horizontalCoverage;
  final double verticalCoverage;
  final List<Rect> uncoveredRegions;
  final bool coverageCompleted;
}

/// iOS Photos-style Ken Burns: continuous combined zoom + pan over
/// the whole cover. The child must fill the viewport (BoxFit.cover);
/// scale is >= [minScale] and the pan offset is clamped to the excess
/// the scale creates, so no blank edge can ever appear. Fully static
/// (no controller, no frames) when [enabled] is false.
class CoreReadingKenBurns extends StatefulWidget {
  const CoreReadingKenBurns({
    super.key,
    required this.enabled,
    this.style = LauncherKenBurnsStyle.auto,
    this.speed = LauncherKenBurnsSpeed.standard,
    this.breathing = true,
    this.variant = 0,
    this.imageProvider,
    this.onSweepComplete,
    this.onCoverageComplete,
    this.fullScan = false,
    required this.child,
  });
  final bool enabled;
  final LauncherKenBurnsStyle style;
  final LauncherKenBurnsSpeed speed;

  /// Breathing zoom in/out, independent of [style]: off keeps a
  /// constant scale and only pans (sweeps) across the cover.
  final bool breathing;
  final int variant;

  /// When given, intrinsic aspect is resolved so the WHOLE image
  /// (not just the BoxFit.cover middle slice of a wide viewport)
  /// becomes the sweep canvas: child is laid out at full-image
  /// size overflowing the viewport, pan travels the full excess.
  final ImageProvider? imageProvider;

  /// When set, the camera runs ONE forward sweep (no ping-pong)
  /// and calls this at the end, so the carousel can switch only
  /// after the full sweep instead of mid-motion on a timer.
  final VoidCallback? onSweepComplete;

  /// Called each time a forward sweep reaches the end (full
  /// coverage targets visited), including ping-pong cycles.
  /// Lets an interval queue its advance until coverage is done
  /// instead of interrupting mid-cover.
  final VoidCallback? onCoverageComplete;

  /// Auto (coverage-complete) timing: every style must scan
  /// the whole cover before advancing, not just auto/panOnly.
  /// Style character (zoom direction / pan direction) is kept
  /// in the serpentine scale/direction profile.
  final bool fullScan;
  final Widget child;

  static const double minScale = 1.02;
  static const double maxScale = 1.55;

  /// Decode width that keeps the cover sharp at [maxScale] on a
  /// viewport of [viewport] logical pixels at [devicePixelRatio].
  /// Sized to the viewport (not unbounded original) to bound memory.
  static int decodeWidthFor(
    Size viewport,
    double devicePixelRatio, {
    double scale = maxScale,
  }) {
    if (!viewport.width.isFinite ||
        viewport.width <= 0 ||
        !devicePixelRatio.isFinite ||
        devicePixelRatio <= 0) {
      return 320;
    }
    final needed =
        viewport.width *
        devicePixelRatio *
        (scale.isFinite && scale > 0 ? scale : maxScale);
    // Bucket to 256px steps: split-pane drags must not re-decode
    // on every pixel; cap bounds portrait decode memory.
    final bucketed = (needed / 256).ceil() * 256;
    return bucketed.clamp(320, 1920);
  }

  /// Effective sweep duration. Full-scan styles (auto /
  /// panOnly) travel a serpentine path ~1.5x the diagonal
  /// styles; at the same duration that read as fast whipping
  /// and a quick carousel switch. Their duration is therefore
  /// speed x 1.5 (slow 45s, standard 27s, fast 18s), iOS-like
  /// slow scan. The speed setting still governs BOTH the
  /// motion and, in auto timing, the carousel switch (which
  /// only happens on sweep completion).
  static Duration sweepDuration(
    LauncherKenBurnsStyle style,
    LauncherKenBurnsSpeed speed, {
    bool fullScan = false,
  }) => Duration(
    milliseconds:
        (speed.seconds *
                1000 *
                (fullScan ||
                        style == LauncherKenBurnsStyle.auto ||
                        style == LauncherKenBurnsStyle.panOnly
                    ? 1.5
                    : 1.0))
            .round(),
  );

  /// Camera paths: every style combines zoom AND pan (diagonal focal
  /// travel), auto rotates through distinct paths per [variant] so
  /// consecutive comics do not move identically.
  static List<KenBurnsKeyframe> pathFor(
    LauncherKenBurnsStyle style,
    int variant, {
    bool breathing = true,
    bool fullScan = false,
  }) {
    if (fullScan &&
        style != LauncherKenBurnsStyle.auto &&
        style != LauncherKenBurnsStyle.panOnly) {
      // Dense serpentine (9 rows): visible-rect union covers
      // the whole cover even at close zoom. Scale/direction
      // profile preserves each style's character.
      final frames = <KenBurnsKeyframe>[];
      const rows = 9;
      for (var r = 0; r < rows; r++) {
        final fy = 1 - r * (2 / (rows - 1));
        final leftToRight = r.isEven;
        for (final fx in leftToRight ? [-1.0, 1.0] : [1.0, -1.0]) {
          final u = frames.length / (rows * 2 - 1);
          final scale = switch (style) {
            LauncherKenBurnsStyle.zoomIn => 1.02 + 0.53 * u,
            LauncherKenBurnsStyle.zoomOut => 1.55 - 0.53 * u,
            LauncherKenBurnsStyle.panLeft || LauncherKenBurnsStyle.panRight =>
              1.22 + 0.18 * math.sin(u * math.pi),
            _ => 1.30,
          };
          frames.add((
            scale: breathing ? scale : 1.22,
            fx: style == LauncherKenBurnsStyle.panLeft ? -fx : fx,
            fy: style == LauncherKenBurnsStyle.panDown ? -fy : fy,
          ));
        }
      }
      if (variant.abs() % 2 == 1) {
        return [for (final k in frames) (scale: k.scale, fx: -k.fx, fy: k.fy)];
      }
      return frames;
    }
    const paths = <LauncherKenBurnsStyle, List<KenBurnsKeyframe>>{
      // Sweep paths: focal travel uses the FULL safe range
      // (fx/fy -1..1) combined with 1.02..1.55 zoom, so the
      // camera crosses the whole cover, iOS Photos style.
      LauncherKenBurnsStyle.zoomIn: [
        (scale: 1.02, fx: -1.0, fy: 1.0),
        (scale: 1.28, fx: 0.0, fy: 0.0),
        (scale: 1.55, fx: 1.0, fy: -1.0),
      ],
      LauncherKenBurnsStyle.zoomOut: [
        (scale: 1.55, fx: 1.0, fy: 1.0),
        (scale: 1.26, fx: 0.0, fy: 0.0),
        (scale: 1.02, fx: -1.0, fy: -1.0),
      ],
      LauncherKenBurnsStyle.panLeft: [
        (scale: 1.22, fx: 1.0, fy: -1.0),
        (scale: 1.5, fx: 0.0, fy: 0.35),
        (scale: 1.28, fx: -1.0, fy: 1.0),
      ],
      LauncherKenBurnsStyle.panRight: [
        (scale: 1.28, fx: -1.0, fy: 1.0),
        (scale: 1.52, fx: 0.0, fy: -0.35),
        (scale: 1.2, fx: 1.0, fy: -1.0),
      ],
      LauncherKenBurnsStyle.panUp: [
        (scale: 1.2, fx: -1.0, fy: 1.0),
        (scale: 1.5, fx: 0.4, fy: 0.0),
        (scale: 1.3, fx: 1.0, fy: -1.0),
      ],
      LauncherKenBurnsStyle.panDown: [
        (scale: 1.32, fx: 1.0, fy: -1.0),
        (scale: 1.52, fx: -0.4, fy: 0.0),
        (scale: 1.18, fx: -1.0, fy: 1.0),
      ],
      // Pan only: constant scale, serpentine full-cover scan
      // (see below), no breathing zoom in/out.
      // True serpentine: horizontal traverse on each row
      // (incl. top/bottom rows, so corners are actually seen
      // at constant scale), vertical step at the edge.
      LauncherKenBurnsStyle.panOnly: [
        (scale: 1.22, fx: -1.0, fy: 1.0),
        (scale: 1.22, fx: 1.0, fy: 1.0),
        (scale: 1.22, fx: 1.0, fy: 0.75),
        (scale: 1.22, fx: -1.0, fy: 0.75),
        (scale: 1.22, fx: -1.0, fy: 0.5),
        (scale: 1.22, fx: 1.0, fy: 0.5),
        (scale: 1.22, fx: 1.0, fy: 0.25),
        (scale: 1.22, fx: -1.0, fy: 0.25),
        (scale: 1.22, fx: -1.0, fy: 0.0),
        (scale: 1.22, fx: 1.0, fy: 0.0),
        (scale: 1.22, fx: 1.0, fy: -0.25),
        (scale: 1.22, fx: -1.0, fy: -0.25),
        (scale: 1.22, fx: -1.0, fy: -0.5),
        (scale: 1.22, fx: 1.0, fy: -0.5),
        (scale: 1.22, fx: 1.0, fy: -0.75),
        (scale: 1.22, fx: -1.0, fy: -0.75),
        (scale: 1.22, fx: -1.0, fy: -1.0),
        (scale: 1.22, fx: 1.0, fy: -1.0),
      ],
    };
    final List<KenBurnsKeyframe> path;
    if (style == LauncherKenBurnsStyle.auto) {
      // Auto = TRUE full-cover scan, not a diagonal through the
      // middle: serpentine rows top->bottom (fy 1,.5,0,-.5,-1)
      // alternating fx extremes, moderate zoom so the visible
      // slice overlaps between rows. The union of visible rects
      // covers the whole cover (grid-tested). Variant mirrors
      // direction so consecutive comics do not scan identically.
      const base = <KenBurnsKeyframe>[
        (scale: 1.020, fx: -1.0, fy: 1.0),
        (scale: 1.103, fx: 1.0, fy: 0.75),
        (scale: 1.185, fx: -1.0, fy: 0.5),
        (scale: 1.268, fx: 1.0, fy: 0.25),
        (scale: 1.350, fx: -1.0, fy: 0.0),
        (scale: 1.268, fx: 1.0, fy: -0.25),
        (scale: 1.185, fx: -1.0, fy: -0.5),
        (scale: 1.103, fx: 1.0, fy: -0.75),
        (scale: 1.020, fx: -1.0, fy: -1.0),
      ];
      final flipX = variant.abs() % 2 == 1;
      final flipY = (variant.abs() ~/ 2) % 2 == 1;
      path = [
        for (final k in base)
          (scale: k.scale, fx: flipX ? -k.fx : k.fx, fy: flipY ? -k.fy : k.fy),
      ];
    } else if (style == LauncherKenBurnsStyle.panOnly &&
        variant.abs() % 2 == 1) {
      path = [
        for (final k in paths[style]!) (scale: k.scale, fx: -k.fx, fy: -k.fy),
      ];
    } else {
      path = paths[style]!;
    }
    if (breathing) return path;
    // No breathing: constant scale. Full-scan styles use the
    // serpentine row traverse (corners seen at constant
    // scale); other styles keep their focal sweep.
    if (style == LauncherKenBurnsStyle.auto ||
        style == LauncherKenBurnsStyle.panOnly) {
      final serpentine = paths[LauncherKenBurnsStyle.panOnly]!;
      final flip = variant.abs() % 2 == 1;
      return [
        for (final k in serpentine)
          (scale: 1.22, fx: flip ? -k.fx : k.fx, fy: flip ? -k.fy : k.fy),
      ];
    }
    return [for (final k in path) (scale: 1.22, fx: k.fx, fy: k.fy)];
  }

  /// Interpolated (scale, offset) at [t] in 0..1 for a [size]
  /// viewport. Offset is bounded by size*(scale-1)/2 (the excess the
  /// zoom creates on each side) times a safety factor, guaranteeing
  /// full-bleed coverage with no blank edges at any t.
  /// Full-image child size for [childAspectRatio] (w/h) covering
  /// [size]: one dimension matches, the other overflows with the
  /// rest of the image, ready to sweep across.
  static Size childSizeFor(Size size, double childAspectRatio) {
    if (childAspectRatio <= 0 || !childAspectRatio.isFinite) return size;
    final viewportAspect = size.width / size.height;
    if (childAspectRatio < viewportAspect) {
      return Size(size.width, size.width / childAspectRatio);
    }
    return Size(size.height * childAspectRatio, size.height);
  }

  static ({double scale, Offset offset}) transformAt(
    double t,
    Size size,
    LauncherKenBurnsStyle style,
    int variant, {
    double? childAspectRatio,
    bool breathing = true,
    double? scaleMin,
    double? scaleMax,
    bool fullScan = false,
  }) {
    final path = pathFor(
      style,
      variant,
      breathing: breathing,
      fullScan: fullScan,
    );
    final clamped = t.clamp(0.0, 1.0);
    final segment = clamped * (path.length - 1);
    final i = math.min(segment.floor(), path.length - 2);
    var local = segment - i;
    // Mostly-linear easing (half linear, half smoothstep): peak
    // velocity only ~1.25x average instead of smoothstep's 1.5x,
    // so a full-cover sweep does not surge mid-segment and feel
    // much faster than the configured speed duration.
    final smooth = local * local * (3 - 2 * local);
    local = (local + smooth) / 2;
    final a = path[i];
    final b = path[i + 1];
    double lerp(double x, double y) => x + (y - x) * local;
    final rawScale = lerp(a.scale, b.scale).clamp(minScale, maxScale);
    // Multi-cover remaps the SAME path scale onto its wider
    // dynamic range; focal range below is then recomputed at
    // the mapped scale. Single-cover (no overrides) is exact.
    final scale = (scaleMin != null && scaleMax != null && scaleMax > scaleMin)
        ? scaleMin +
              ((rawScale - minScale) / (maxScale - minScale)).clamp(0.0, 1.0) *
                  (scaleMax - scaleMin)
        : rawScale;
    final fx = lerp(a.fx, b.fx).clamp(-1.0, 1.0);
    final fy = lerp(a.fy, b.fy).clamp(-1.0, 1.0);
    // 0.999: true-area coverage showed 0.98/0.995 left edge
    // strips unseen; 0.999 keeps a sub-pixel blank guard.
    const safety = 0.999;
    // Pan range from the full-image child size: at scale 1 a tall
    // cover in a wide hero can already sweep top<->bottom across
    // the entire cover, not just the middle slice.
    final child = childAspectRatio == null
        ? size
        : childSizeFor(size, childAspectRatio);
    final maxDx =
        math.max(0.0, (child.width * scale - size.width) / 2) * safety;
    final maxDy =
        math.max(0.0, (child.height * scale - size.height) / 2) * safety;
    return (scale: scale, offset: Offset(fx * maxDx, fy * maxDy));
  }

  /// Path progress after [elapsed] at [speed]: the ONLY thing
  /// speed governs. It does not set, extend, or shorten any
  /// fixed carousel interval.
  static double progressForElapsed(
    Duration elapsed,
    LauncherKenBurnsStyle style,
    LauncherKenBurnsSpeed speed, {
    bool fullScan = false,
  }) {
    final total = sweepDuration(
      style,
      speed,
      fullScan: fullScan,
    ).inMicroseconds;
    if (total <= 0) return 1;
    return (elapsed.inMicroseconds / total).clamp(0.0, 1.0);
  }

  /// Camera point P(t) in normalized cover coordinates.
  static KenBurnsCameraPoint cameraAt(
    double t,
    Size size,
    LauncherKenBurnsStyle style,
    int variant, {
    double? childAspectRatio,
    bool breathing = true,
    double? scaleMin,
    double? scaleMax,
    bool fullScan = false,
  }) {
    final tr = transformAt(
      t,
      size,
      style,
      variant,
      childAspectRatio: childAspectRatio,
      breathing: breathing,
      scaleMin: scaleMin,
      scaleMax: scaleMax,
      fullScan: fullScan,
    );
    final child = childAspectRatio == null
        ? size
        : childSizeFor(size, childAspectRatio);
    // Screen centre maps back to child coords child/2 - offset/scale.
    return KenBurnsCameraPoint(
      (child.width / 2 - tr.offset.dx / tr.scale) / child.width,
      (child.height / 2 - tr.offset.dy / tr.scale) / child.height,
      tr.scale,
    );
  }

  /// Visible rect intersected with the cover, in normalized
  /// cover coordinates, at path progress [t]. This (not the
  /// centre point alone) is what coverage is measured from.
  static Rect visibleCoverRectAt(
    double t,
    Size size,
    LauncherKenBurnsStyle style,
    int variant, {
    double? childAspectRatio,
    bool breathing = true,
    double? scaleMin,
    double? scaleMax,
    bool fullScan = false,
  }) {
    final tr = transformAt(
      t,
      size,
      style,
      variant,
      childAspectRatio: childAspectRatio,
      breathing: breathing,
      scaleMin: scaleMin,
      scaleMax: scaleMax,
      fullScan: fullScan,
    );
    final child = childAspectRatio == null
        ? size
        : childSizeFor(size, childAspectRatio);
    final cx = child.width / 2 - tr.offset.dx / tr.scale;
    final cy = child.height / 2 - tr.offset.dy / tr.scale;
    final halfW = size.width / (2 * tr.scale);
    final halfH = size.height / (2 * tr.scale);
    return Rect.fromLTRB(
      ((cx - halfW) / child.width).clamp(0.0, 1.0),
      ((cy - halfH) / child.height).clamp(0.0, 1.0),
      ((cx + halfW) / child.width).clamp(0.0, 1.0),
      ((cy + halfH) / child.height).clamp(0.0, 1.0),
    );
  }

  static double _projectionCoverage(List<(double, double)> intervals) {
    if (intervals.isEmpty) return 0;
    final sorted = [...intervals]..sort((a, b) => a.$1.compareTo(b.$1));
    var total = 0.0;
    var (start, end) = sorted.first;
    for (final (s, e) in sorted.skip(1)) {
      if (s > end) {
        total += end - start;
        start = s;
        end = e;
      } else if (e > end) {
        end = e;
      }
    }
    return (total + end - start).clamp(0.0, 1.0);
  }

  /// Grid-quantified coverage of the path up to [endT]
  /// (default: the full path). A cell counts only when its
  /// centre was inside an actual visible rect, so grazing an
  /// edge does not fake completion. [threshold] defaults to
  /// 0.99 for ratio and both projections.
  static KenBurnsCoverageResult coverageAt({
    required Size size,
    LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
    int variant = 0,
    bool breathing = true,
    double? childAspectRatio,
    double endT = 1,
    int samples = 401,
    int gridColumns = 12,
    int gridRows = 12,
    double threshold = 0.99,
    double? scaleMin,
    double? scaleMax,
    bool fullScan = false,
  }) {
    final end = endT.clamp(0.0, 1.0);
    final n = math.max(2, samples);
    final rects = [
      for (var i = 0; i < n; i++)
        visibleCoverRectAt(
          end * i / (n - 1),
          size,
          style,
          variant,
          childAspectRatio: childAspectRatio,
          breathing: breathing,
          scaleMin: scaleMin,
          scaleMax: scaleMax,
          fullScan: fullScan,
        ),
    ];
    // True union AREA (plane subdivision), not grid-centre
    // hits: centre sampling false-positived completion at
    // ~0.977 real area. A cell is uncovered unless the union
    // covers (nearly) the whole cell.
    double unionArea(Rect clip) {
      final xs = <double>{clip.left, clip.right};
      for (final r in rects) {
        if (r.right <= clip.left || r.left >= clip.right) continue;
        xs.add(r.left.clamp(clip.left, clip.right));
        xs.add(r.right.clamp(clip.left, clip.right));
      }
      final sortedX = xs.toList()..sort();
      var area = 0.0;
      for (var i = 0; i + 1 < sortedX.length; i++) {
        final x0 = sortedX[i], x1 = sortedX[i + 1];
        if (x1 <= x0) continue;
        final midX = (x0 + x1) / 2;
        final ys = <(double, double)>[
          for (final r in rects)
            if (r.left <= midX &&
                r.right >= midX &&
                r.bottom > clip.top &&
                r.top < clip.bottom)
              (
                r.top.clamp(clip.top, clip.bottom),
                r.bottom.clamp(clip.top, clip.bottom),
              ),
        ];
        area += (x1 - x0) * _projectionCoverage(ys);
      }
      return area;
    }

    final uncovered = <Rect>[];
    for (var row = 0; row < gridRows; row++) {
      for (var col = 0; col < gridColumns; col++) {
        final cell = Rect.fromLTWH(
          col / gridColumns,
          row / gridRows,
          1 / gridColumns,
          1 / gridRows,
        );
        if (unionArea(cell) < cell.width * cell.height * 0.99) {
          uncovered.add(cell);
        }
      }
    }
    final trueArea = unionArea(const Rect.fromLTWH(0, 0, 1, 1));
    final ratio = trueArea.clamp(0.0, 1.0);
    final horizontal = _projectionCoverage([
      for (final r in rects) (r.left, r.right),
    ]);
    final vertical = _projectionCoverage([
      for (final r in rects) (r.top, r.bottom),
    ]);
    return KenBurnsCoverageResult(
      coverageRatio: ratio,
      horizontalCoverage: horizontal,
      verticalCoverage: vertical,
      uncoveredRegions: uncovered,
      coverageCompleted:
          ratio >= threshold &&
          horizontal >= threshold &&
          vertical >= threshold,
    );
  }

  /// Coverage actually achieved after [elapsed] at [speed].
  /// With a fixed carousel interval shorter than the sweep,
  /// this is legitimately partial: the interval still fires
  /// on time and coverage is reported, never faked complete.
  static KenBurnsCoverageResult coverageForElapsed({
    required Duration elapsed,
    required Size size,
    LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
    LauncherKenBurnsSpeed speed = LauncherKenBurnsSpeed.standard,
    int variant = 0,
    bool breathing = true,
    double? childAspectRatio,
    bool fullScan = false,
  }) => coverageAt(
    size: size,
    style: style,
    variant: variant,
    breathing: breathing,
    childAspectRatio: childAspectRatio,
    fullScan: fullScan,
    endT: progressForElapsed(elapsed, style, speed, fullScan: fullScan),
  );

  @override
  State<CoreReadingKenBurns> createState() => _CoreReadingKenBurnsState();
}

class _CoreReadingKenBurnsState extends State<CoreReadingKenBurns>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _c;

  bool _foreground = true;
  bool _tickerEnabled = true;
  double? _aspect;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  void _resolveAspect() {
    final provider = widget.imageProvider;
    if (provider == null) return;
    final stream = provider.resolve(const ImageConfiguration());
    if (stream.key == _stream?.key) return;
    if (_listener != null) _stream?.removeListener(_listener!);
    _stream = stream;
    _listener = ImageStreamListener((info, _) {
      final w = info.image.width, h = info.image.height;
      if (mounted && w > 0 && h > 0) {
        final a = w / h;
        if (_aspect == null || (_aspect! - a).abs() > 0.001) {
          setState(() => _aspect = a);
        }
      }
    }, onError: (_, _) {});
    stream.addListener(_listener!);
  }

  bool _sweepNotified = false;
  bool _supplement = false;
  Size? _lastSize;
  LauncherKenBurnsStyle get _effectiveStyle =>
      _supplement ? LauncherKenBurnsStyle.auto : widget.style;
  Duration get _sweepDur => CoreReadingKenBurns.sweepDuration(
    _effectiveStyle,
    widget.speed,
    fullScan: widget.fullScan || _supplement,
  );

  void _startMotion() {
    final c = _c!;
    if (widget.onSweepComplete != null) {
      // One full forward sweep, then notify: carousel switches
      // only after the camera finishes, never mid-sweep.
      if (c.value >= 1) {
        if (!_sweepNotified) {
          _sweepNotified = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && widget.enabled) widget.onSweepComplete?.call();
          });
        }
        return;
      }
      // Explicit remaining duration from the CURRENT speed
      // setting: never rely on a stale controller duration
      // captured when the controller was first created.
      final remaining = _sweepDur * (1 - c.value);
      c.animateTo(1, duration: remaining);
    } else {
      _pingPongLeg();
    }
  }

  /// Explicit ping-pong legs (not repeat(reverse:), which never
  /// reports completed): forward leg completion = full coverage
  /// visited, so interval advances can queue until then.
  void _pingPongLeg() {
    final c = _c!;
    final reverse = c.status == AnimationStatus.reverse || c.value >= 1;
    final fraction = reverse ? c.value : 1 - c.value;
    c.animateTo(reverse ? 0 : 1, duration: _sweepDur * fraction);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      // Production coverage gate: quantified true-area
      // coverage (not just animation completion) must pass
      // before auto advance; otherwise run one supplementary
      // auto serpentine pass.
      if (widget.onSweepComplete != null &&
          widget.fullScan &&
          !_supplement &&
          _lastSize != null &&
          !CoreReadingKenBurns.coverageAt(
            size: _lastSize!,
            style: widget.style,
            variant: widget.variant,
            breathing: widget.breathing,
            childAspectRatio: _aspect,
            fullScan: true,
          ).coverageCompleted) {
        _supplement = true;
        final c = _c!;
        c.stop();
        c.value = 0;
        _startMotion();
        return;
      }
      widget.onCoverageComplete?.call();
      if (widget.onSweepComplete != null) {
        if (!_sweepNotified) {
          _sweepNotified = true;
          widget.onSweepComplete?.call();
        }
      } else if (widget.enabled && _foreground && _tickerEnabled) {
        _pingPongLeg();
      }
    } else if (status == AnimationStatus.dismissed &&
        widget.onSweepComplete == null &&
        widget.enabled &&
        _foreground &&
        _tickerEnabled) {
      _pingPongLeg();
    }
  }

  void _sync() {
    // SingleTickerProviderStateMixin allows exactly ONE ticker for the
    // whole State lifetime: disposing the controller on disable and
    // recreating it on re-enable (hero page switch / toggle) throws
    // "multiple tickers were created" and corrupts the frame (cascading
    // sliver child._parent / _dependents assertions). Create once,
    // stop/start instead; dispose only in State.dispose.
    if (!widget.enabled || !_foreground || !_tickerEnabled) {
      _c?.stop();
      return;
    }
    if (_c == null) {
      _c = AnimationController(
        vsync: this,
        duration: _sweepDur,
        // Explicit user enable overrides system reduce-motion:
        // without preserve, disableAnimations compresses the
        // nominal duration to 5% (20x speed) in the framework.
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener(_onStatus);
    }
    _c!.duration = _sweepDur;
    if (!_c!.isAnimating) {
      _startMotion();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // First _sync in didChangeDependencies (TickerMode known
    // there); reduce-motion does not gate motion — explicit
    // enable wins and AnimationBehavior.preserve keeps the
    // nominal duration under disableAnimations.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Explicit user enable is consent and overrides every static
    // policy: e-ink preset AND system reduce-motion. E-ink devices
    // commonly report disableAnimations (animator scale 0), so
    // honoring it here made the toggle silently do nothing even
    // after the preset check was removed. Default off is the
    // e-ink protection; turning it on must move.
    // Hidden tab/pane (TickerMode off): pause explicitly. A
    // muted ticker still lets wall-clock time progress, so a
    // sweep started before hiding would complete instantly on
    // return and the carousel would jump/fast-forward instead
    // of sweeping for the configured speed duration.
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _resolveAspect();
    _sync();
  }

  @override
  void didUpdateWidget(CoreReadingKenBurns old) {
    super.didUpdateWidget(old);
    if (old.variant != widget.variant) {
      // New comic on a reused State: restart its own camera path,
      // never continue the previous comic's progress on the new cover.
      _c?.stop();
      _c?.value = 0;
      _sweepNotified = false;
      _supplement = false;
    }
    if (!old.enabled && widget.enabled && widget.onSweepComplete != null) {
      // Becoming the visible card again: fresh full sweep.
      _c?.stop();
      _c?.value = 0;
      _sweepNotified = false;
      _supplement = false;
    }
    if ((old.onSweepComplete == null) != (widget.onSweepComplete == null)) {
      // Mode switch auto<->manual: restart motion in the new mode;
      // entering sweep mode mid-ping-pong restarts from 0 so the
      // switch still waits for a full sweep.
      _c?.stop();
      if (widget.onSweepComplete != null) {
        _c?.value = 0;
        _sweepNotified = false;
      }
    }
    if (old.imageProvider != widget.imageProvider) {
      _aspect = null;
      _resolveAspect();
    }
    if (old.fullScan != widget.fullScan) _supplement = false;
    if (old.speed != widget.speed ||
        old.style != widget.style ||
        old.fullScan != widget.fullScan ||
        old.breathing != widget.breathing) {
      // Speed/style/breathing change must take effect NOW, even
      // mid-sweep: stop the running simulation (which captured
      // the old period) and restart from current progress with
      // the new setting. Without this, changing speed while
      // auto-sweeping appeared to do nothing.
      _c?.stop();
    }
    if (old.enabled != widget.enabled ||
        old.speed != widget.speed ||
        old.style != widget.style ||
        old.breathing != widget.breathing ||
        old.fullScan != widget.fullScan ||
        old.variant != widget.variant ||
        (old.onSweepComplete == null) != (widget.onSweepComplete == null)) {
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive = visible but unfocused (desktop window / call
    // banner): user may be watching it, keep moving. Only truly
    // backgrounded states stop.
    _foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_listener != null) _stream?.removeListener(_listener!);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (!widget.enabled || c == null) {
      return widget.child;
    }
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          _lastSize = size;
          final aspect = _aspect;
          final childSize = aspect == null
              ? size
              : CoreReadingKenBurns.childSizeFor(size, aspect);
          return AnimatedBuilder(
            animation: c,
            builder: (_, child) {
              final tr = CoreReadingKenBurns.transformAt(
                c.value,
                size,
                _effectiveStyle,
                widget.variant,
                childAspectRatio: aspect,
                breathing: widget.breathing,
                fullScan: widget.fullScan || _supplement,
              );
              return OverflowBox(
                maxWidth: childSize.width,
                maxHeight: childSize.height,
                child: Transform(
                  key: const ValueKey('core_reading_ken_burns_transform'),
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..translateByDouble(tr.offset.dx, tr.offset.dy, 0, 1)
                    ..scaleByDouble(tr.scale, tr.scale, 1, 1),
                  // Rasterize the (large) cover ONCE into its own
                  // layer; per-frame transform then only composites
                  // that layer. Without this, every frame re-rasters
                  // the full bitmap and the first time a new region
                  // (edge) is exposed pays texture upload + raster
                  // of previously clipped pixels: visible as a big
                  // first-edge stall, gone on the second run once
                  // caches are warm.
                  child: RepaintBoundary(
                    child: SizedBox(
                      width: childSize.width,
                      height: childSize.height,
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: widget.child,
          );
        },
      ),
    );
  }
}

/// Multi-Cover Cinematic: current + next cover(s) as equal-width
/// tiles on ONE continuous canvas. Main tile occupies
/// [tileFraction] (0.60-0.75) of the viewport, the next cover
/// peeks in the remainder. The camera translates exactly one
/// tile over a sweep, so the end frame (next cover as main,
/// following cover peeking) is pixel-identical in layout to the
/// start frame of the next comic: advancing the index there is
/// a seamless handoff, no jump/flash. Tiles are independent
/// layers (own load/cache/failure), never a merged bitmap.
class MultiCoverKenBurns extends StatefulWidget {
  const MultiCoverKenBurns({
    super.key,
    required this.enabled,
    required this.providers,
    this.tileFraction = 0.60,
    this.rhythmPreset = MultiCoverRhythmPreset.classic7b,
    this.layoutMode = MultiCoverLayoutMode.leftAligned,
    this.breathingIntensity = MultiCoverBreathingIntensity.standard,
    this.sideDim = MultiCoverSideDim.off,
    this.style = LauncherKenBurnsStyle.auto,
    this.variant = 0,
    this.nextVariant = 1,
    this.speed = LauncherKenBurnsSpeed.standard,
    this.breathing = true,
    this.cacheWidth,
    this.onSweepComplete,
    this.onCoverageComplete,
    this.cycleResetSignal = 0,
    this.autoHandoff = true,
    this.handoffSignal = 0,
    this.fullScan = false,
    this.handoffCap,
  });

  final bool enabled;

  /// [main, next, following...] — at least main+next+following
  /// for a seamless shift; extra tiles enter during the pan.
  final List<ImageProvider> providers;
  final double tileFraction;
  final MultiCoverRhythmPreset rhythmPreset;

  /// Composition: left-aligned (Benchmark C+ default)
  /// or centered with prev/next peek (needs 4
  /// providers; fewer degrades to left-aligned).
  final MultiCoverLayoutMode layoutMode;

  /// Breathing depth tier (standard = Benchmark C+).
  final MultiCoverBreathingIntensity breathingIntensity;

  /// Spotlight dim over non-main covers (off = none).
  final MultiCoverSideDim sideDim;

  /// Original single-cover Ken Burns strategy, inherited as-is:
  /// multi-cover only extends where the camera can go (next
  /// cover as handoff target), never replaces the motion with
  /// a fixed left-to-right pan.
  final LauncherKenBurnsStyle style;
  final int variant;
  final int nextVariant;
  final LauncherKenBurnsSpeed speed;
  final bool breathing;
  final int? cacheWidth;

  /// Handoff finished: next cover is main, parent may advance.
  /// Return true to wrap the phase to 0 (advance consumed
  /// synchronously, providers shift in compensation); return
  /// false to PARK at u=1 with the old providers (next cover
  /// not ready yet): the band stays at the settled end frame
  /// and the parent keeps the title on the incoming cover
  /// until it releases the park via [cycleResetSignal] in
  /// the same frame it shifts providers. Parking prevents
  /// the old cycle from replaying under a reverted title.
  final bool Function()? onSweepComplete;

  /// Increment to reset the cycle phase to 0 atomically with
  /// a provider/content swap that is NOT the normal wrap
  /// compensation (items changed, manual navigation, seek
  /// hit after parking, motion toggled off mid-cycle).
  final int cycleResetSignal;

  /// Forward coverage finished. Return true to begin the
  /// handoff now (coverage-complete/auto timing); false keeps
  /// ping-ponging until the fixed-interval [handoffSignal],
  /// which fires on its own clock even mid-coverage.
  final bool Function()? onCoverageComplete;

  /// Auto timing: handoff begins immediately after coverage.
  /// Manual/fixed timing: the independent interval clock
  /// increments [handoffSignal] exactly on schedule (even if
  /// coverage is partial); handoff then blends smoothly from
  /// the current camera at the speed rule. Speed never moves
  /// the interval, and the interval never speeds the camera.
  final bool autoHandoff;
  final int handoffSignal;
  final bool fullScan;

  /// Fixed-interval cap: handoff must land before the next
  /// tick, so effective duration is at most 80% of this.
  final Duration? handoffCap;

  /// Unified motion timeline, governed end-to-end by the
  /// user's speed setting. Coverage takes the FULL single-
  /// cover sweep duration at that speed (never compressed to
  /// make room for the handoff); the handoff is an additional
  /// phase whose duration is proportional to its path length
  /// (one tile = [tileFraction] viewport widths) at the same
  /// speed rule. The carousel interval is only a minimum
  /// wait gate: it can delay the handoff, never shorten
  /// coverage or speed the camera up.
  static Duration coverageDuration(
    LauncherKenBurnsStyle style,
    LauncherKenBurnsSpeed speed, {
    bool fullScan = false,
  }) => CoreReadingKenBurns.sweepDuration(style, speed, fullScan: fullScan);

  static Duration handoffDuration(
    LauncherKenBurnsStyle style,
    LauncherKenBurnsSpeed speed,
    double tileFraction, {
    bool fullScan = false,
    Duration? cap,
  }) {
    final natural =
        coverageDuration(style, speed, fullScan: fullScan) *
        (0.38 * tileFraction.clamp(0.5, 0.85));
    if (cap == null || cap <= Duration.zero) return natural;
    final capped = cap * 0.8;
    return natural < capped ? natural : capped;
  }

  static Duration timelineDuration(
    LauncherKenBurnsStyle style,
    LauncherKenBurnsSpeed speed,
    double tileFraction, {
    bool handoff = true,
    bool fullScan = false,
    Duration? cap,
  }) =>
      coverageDuration(style, speed, fullScan: fullScan) +
      (handoff
          ? handoffDuration(
              style,
              speed,
              tileFraction,
              fullScan: fullScan,
              cap: cap,
            )
          : Duration.zero);

  /// Coverage share of the unified timeline for [tileFraction]
  /// (independent of style/speed: both phases scale together).
  static double handoffStartFor(double tileFraction) =>
      1 / (1 + 0.38 * tileFraction.clamp(0.5, 0.85));

  /// Default tileFraction (0.72) coverage share.
  static final double handoffStart = handoffStartFor(0.72);

  /// ---- Purified 7b left-aligned whole-band model ----
  ///
  /// Restores the 7b visual skeleton (left-aligned main
  /// cover, next cover as right preview, ONE whole-band
  /// Transform, continuous display motion, title switches
  /// at handoff start) without its defects: no serpentine
  /// fx reversal, no 0.80-2.35 zoom, no ping-pong, no
  /// per-cycle double reset, no async aspect jumps.
  ///
  /// Geometry: tiles are laid out from x=0, tile width
  /// [tileFraction] of the banner (0.60 for count>=3,
  /// 0.72 for count==2, passed by the caller), tile
  /// height [tileHeightFactor] x banner height. The band
  /// frame is a single (scale, offset):
  ///   coverage [0, hStart): ox pinned to 0 (left edge),
  ///     scale wideScale -> effective close scale with
  ///     half-linear/half-smooth easing (7b coverage
  ///     easing; left main grows 51.6%->56.4%W at
  ///     f=0.60 in a 6s cycle, up to 60.0%W in an 18s
  ///     auto cycle: main always wider than the
  ///     preview, third cover never peeks), oy rises
  ///     oyWide -> effective oyClose (gentle look-up
  ///     while pulling in).
  ///   handoff [hStart, 1): title switches at hStart,
  ///     smoothstep band slides left exactly one tile
  ///     (ox 0 -> -wideScale*tileW), scale returns
  ///     close -> wideScale (pull-back) and oy moves
  ///     down oyClose -> oyWide, so the incoming
  ///     cover's top is revealed the same way every
  ///     cycle. At u=1 tile1 sits exactly at x=0 with
  ///     the u=0 frame, so the provider shift cancels
  ///     pixel-exactly (seamless wrap).
  /// Benchmark C+ adaptive depth: close scale and
  /// oyClose deepen continuously with coverage
  /// duration (alpha 0 at 1.2s coverage to 1 at
  /// 12s+), so long auto cycles keep breathing
  /// instead of going quasi-static, while the 6s
  /// manual cycle only gains a slightly stronger
  /// pull-in (0.94 / -0.090H).
  /// Vertical safety: scaled tile height is
  /// scale*1.3H >= 1.118H, oy stays within
  /// [-0.155H, -0.005H], inside the
  /// [-(scale*1.3-1)H, 0] no-blank interval at every
  /// phase (worst case scale 1.00: -0.155 > -0.30).
  /// Horizontal: ox is 0 then monotonic decreasing;
  /// never oscillates.
  static const double wideScale = 0.86;

  /// Short-cycle (6s) close scale; long cycles deepen
  /// toward [maxCloseScale] (see bandFrame).
  static const double closeScale = 0.94;
  static const double maxCloseScale = 1.00;

  /// Strong breathing tier: short-cycle close scale and
  /// long-cycle ceiling (depth alpha interpolates).
  static const double strongCloseScale = 1.04;
  static const double strongMaxCloseScale = 1.14;

  /// Breathing off: fixed safe wide scale (never the old
  /// 1.385 remap); slide still runs, oy locked at oyWide.
  static const double staticScale = 0.88;
  static const double tileHeightFactor = 1.3;

  /// Handoff duration cap for large periods: excess time
  /// goes to coverage so a 60s interval does not crawl.
  static const Duration maxHandoffDuration = Duration(milliseconds: 5500);

  /// Long-display handoff cap: keeps longDisplay distinct
  /// from classic7b at periods >= 9s (where both would
  /// otherwise hit the 5.5s cap); excess goes to coverage.
  static const Duration longDisplayMaxHandoffDuration = Duration(
    milliseconds: 3800,
  );

  static double _handoffFraction(MultiCoverRhythmPreset preset) =>
      switch (preset) {
        MultiCoverRhythmPreset.classic7b => 0.80,
        MultiCoverRhythmPreset.longDisplay => 3.8 / 6.0,
      };

  /// Segment durations for a cycle of length [period]:
  /// handoff = min(period * presetFraction, preset cap)
  /// (classic7b 5.5s, longDisplay 3.8s), coverage takes
  /// the remainder; coverage + handoff == period exactly
  /// at every period.
  static ({Duration coverage, Duration handoff}) cycleSegments(
    Duration period, {
    MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
  }) {
    final totalUs = period.inMicroseconds;
    if (totalUs <= 0) {
      return (coverage: Duration.zero, handoff: Duration.zero);
    }
    var handoffUs = (totalUs * _handoffFraction(preset)).round();
    final capUs =
        (preset == MultiCoverRhythmPreset.longDisplay
                ? longDisplayMaxHandoffDuration
                : maxHandoffDuration)
            .inMicroseconds;
    if (handoffUs > capUs) handoffUs = capUs;
    return (
      coverage: Duration(microseconds: totalUs - handoffUs),
      handoff: Duration(microseconds: handoffUs),
    );
  }

  /// Cycle fraction at which coverage ends / handoff (and
  /// the title switch) begins for [period] + [preset].
  static double handoffStartFraction(
    Duration period, {
    MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
  }) {
    final totalUs = period.inMicroseconds;
    if (totalUs <= 0) return 0.25;
    return cycleSegments(period, preset: preset).coverage.inMicroseconds /
        totalUs;
  }

  static double _smoothstep(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Coverage easing: half linear, half smoothstep
  /// (7b coverage easing). Keeps mid-coverage speed
  /// up on long cycles instead of crawling at both
  /// ends; handoff keeps pure smoothstep so the
  /// post-title slow start is unchanged.
  static double _halfSmooth(double x) =>
      0.5 * (x.clamp(0.0, 1.0) + _smoothstep(x));

  /// Arrival/end oy (px): top of the cover fully
  /// revealed (with Alignment.topCenter tiles).
  static double _oyWide(Size size) => -0.005 * size.height;

  /// Adaptive-depth factor from coverage duration:
  /// 0 at 1.2s coverage (6s classic7b cycle), 1 at
  /// 12s+ coverage (18s auto cycle: 12.5s).
  static double _depthAlpha(Duration period, MultiCoverRhythmPreset preset) {
    final covSec =
        cycleSegments(period, preset: preset).coverage.inMicroseconds / 1e6;
    return ((covSec - 1.2) / 10.8).clamp(0.0, 1.0);
  }

  /// Narrow-pane adaptive tile sizing (Phase 11-1):
  /// At/above [narrowAdaptiveWidth] (380dp) tileFraction stays
  /// untouched for zero wide-screen regression. Below 380dp,
  /// the main tile widens smoothly so portrait covers stay
  /// legible without squeezing 3 tiles into thin strips; at
  /// [narrowFullMainWidth] (220dp) the main tile fills the
  /// viewport while neighbors overflow off-screen within the
  /// same continuous band animation.
  static const double narrowAdaptiveWidth = 380.0;
  static const double narrowFullMainWidth = 220.0;
  static const double _narrowPortraitAspect = 0.72;
  static const double _maxEffectiveTileFraction = 1.0 / wideScale;

  static double effectiveTileFraction(Size size, double tileFraction) {
    final baseF = tileFraction.clamp(0.5, 0.85);
    if (!size.width.isFinite ||
        size.width <= 0 ||
        size.width >= narrowAdaptiveWidth) {
      return baseF;
    }
    final t =
        ((narrowAdaptiveWidth - size.width) /
                (narrowAdaptiveWidth - narrowFullMainWidth))
            .clamp(0.0, 1.0);
    final baseRenderedShare = baseF * wideScale;
    final widthRampShare = baseRenderedShare + (1.0 - baseRenderedShare) * t;
    final heightShare = (size.height.isFinite && size.height > 0)
        ? (size.height * _narrowPortraitAspect / size.width).clamp(0.0, 1.0)
        : 0.0;
    final hWeight = ((narrowAdaptiveWidth - size.width) / 40.0).clamp(0.0, 1.0);
    final blendedHeightShare =
        baseRenderedShare + (heightShare - baseRenderedShare) * hWeight;
    final targetRenderedShare = math.max(widthRampShare, blendedHeightShare);
    final adaptiveF = targetRenderedShare / wideScale;
    return adaptiveF.clamp(baseF, _maxEffectiveTileFraction);
  }

  /// Whole-band frame (scale, offset px) at cycle
  /// position [u]. Single Transform in build applies
  /// translate(offset) then scale about topLeft, so tile
  /// i's screen left edge is offset.dx + scale*i*tileW.
  static ({double scale, Offset offset}) bandFrame(
    double u,
    Size size,
    double tileFraction, {
    bool breathing = true,
    int variant = 0,
    int nextVariant = 1,
    MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
    Duration period = const Duration(seconds: 6),
    MultiCoverLayoutMode layoutMode = MultiCoverLayoutMode.leftAligned,
    MultiCoverBreathingIntensity breathingIntensity =
        MultiCoverBreathingIntensity.standard,
    double maxTileFraction = 0.85,
  }) {
    final f = tileFraction.clamp(0.5, maxTileFraction);
    final tileW = size.width * f;
    final clamped = u.clamp(0.0, 1.0);
    final hStart = handoffStartFraction(period, preset: preset);
    // Benchmark C: vertical curve is variant-parity
    // independent so every cycle reveals the top the
    // same way (7b flipped oy direction with variant
    // parity). [variant]/[nextVariant] stay in the API
    // for caller compatibility but no longer steer oy.
    final wide = breathing ? wideScale : staticScale;
    final alpha = _depthAlpha(period, preset);
    final strong =
        breathingIntensity == MultiCoverBreathingIntensity.strong;
    final close = !breathing
        ? staticScale
        : strong
        ? strongCloseScale +
              (strongMaxCloseScale - strongCloseScale) * alpha
        : closeScale + (maxCloseScale - closeScale) * alpha;
    final oyWide = _oyWide(size);
    final oyClose = !breathing
        ? oyWide
        : strong
        ? (-0.120 - 0.080 * alpha) * size.height
        : (-0.090 - 0.065 * alpha) * size.height;
    final centered = layoutMode == MultiCoverLayoutMode.centeredPeek;
    if (clamped < hStart) {
      final e = _halfSmooth(hStart <= 0 ? 1 : clamped / hStart);
      final scale = wide + (close - wide) * e;
      return (
        scale: scale,
        offset: Offset(
          centered ? size.width / 2 - scale * 1.5 * tileW : 0,
          oyWide + (oyClose - oyWide) * e,
        ),
      );
    }
    final raw = hStart >= 1 ? 1.0 : (clamped - hStart) / (1 - hStart);
    final p = _smoothstep(raw);
    final scale = close + (wide - close) * p;
    return (
      scale: scale,
      offset: Offset(
        centered
            ? size.width / 2 - scale * (1.5 + p) * tileW
            : -wide * tileW * p,
        oyClose + (oyWide - oyClose) * p,
      ),
    );
  }

  /// Spotlight dim opacity for tile [tileIndex] at
  /// cycle [u]. Coverage: main slot clear, others at
  /// the tier cap. Handoff is asymmetric so the two
  /// mains are never half-dark together: the incoming
  /// cover lights up fast (raw 0..0.40, aligned with
  /// the title switching at hStart) while the outgoing
  /// cover dims later (raw 0.25..0.70).
  static double tileDimOpacity(
    double u,
    int tileIndex, {
    required Duration period,
    required MultiCoverLayoutMode layoutMode,
    required MultiCoverSideDim sideDim,
    MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
  }) {
    final maxAlpha = switch (sideDim) {
      MultiCoverSideDim.off => 0.0,
      MultiCoverSideDim.soft => 0.22,
      MultiCoverSideDim.medium => 0.32,
    };
    if (maxAlpha == 0) return 0;
    final centered = layoutMode == MultiCoverLayoutMode.centeredPeek;
    final mainIdx = centered ? 1 : 0;
    final nextIdx = centered ? 2 : 1;
    final clamped = u.clamp(0.0, 1.0);
    final hStart = handoffStartFraction(period, preset: preset);
    if (clamped < hStart) {
      return tileIndex == mainIdx ? 0.0 : maxAlpha;
    }
    final raw = hStart >= 1 ? 1.0 : (clamped - hStart) / (1 - hStart);
    if (tileIndex == nextIdx) {
      return maxAlpha * (1.0 - _smoothstep((raw / 0.40).clamp(0.0, 1.0)));
    }
    if (tileIndex == mainIdx) {
      return maxAlpha * _smoothstep(((raw - 0.25) / 0.45).clamp(0.0, 1.0));
    }
    return maxAlpha;
  }

  /// Screen x of tile [index]'s left edge at cycle [u]
  /// under [bandFrame]. Seam = index 1; left main share
  /// of the banner = seam / size.width during coverage.
  static double bandTileScreenX(
    double u,
    int index,
    Size size,
    double tileFraction, {
    bool breathing = true,
    int variant = 0,
    int nextVariant = 1,
    MultiCoverRhythmPreset preset = MultiCoverRhythmPreset.classic7b,
    Duration period = const Duration(seconds: 6),
    MultiCoverLayoutMode layoutMode = MultiCoverLayoutMode.leftAligned,
    MultiCoverBreathingIntensity breathingIntensity =
        MultiCoverBreathingIntensity.standard,
    double maxTileFraction = 0.85,
  }) {
    final frame = bandFrame(
      u,
      size,
      tileFraction,
      breathing: breathing,
      variant: variant,
      nextVariant: nextVariant,
      preset: preset,
      period: period,
      layoutMode: layoutMode,
      breathingIntensity: breathingIntensity,
      maxTileFraction: maxTileFraction,
    );
    return frame.offset.dx +
        frame.scale *
            index *
            size.width *
            tileFraction.clamp(0.5, maxTileFraction);
  }

  /// Time for one multi-cover cycle (coverage+handoff,
  /// advancing exactly one cover). Manual fixed interval:
  /// the interval IS the cycle period T (split by the
  /// rhythm preset, see [cycleSegments]). Auto/sync
  /// timing: the Ken Burns speed is
  /// the cycle period (Standard 18s, segments scale
  /// proportionally and still sum to T). One clock only:
  /// the interval never truncates the slide and the speed
  /// never moves the manual tick.
  static Duration trackPeriod({
    required bool autoHandoff,
    required LauncherKenBurnsSpeed speed,
    Duration? interval,
  }) {
    if (!autoHandoff && interval != null && interval > Duration.zero) {
      return interval;
    }
    return Duration(seconds: speed.seconds);
  }

  /// Dynamic multi-cover zoom range: wider than single-cover
  /// (1.02-1.55) at BOTH ends. Wide end (<1) shows the
  /// composite (main + next + following entering); close end
  /// (>1.55, more for narrower tiles) shows main-cover
  /// detail. Bounds are geometric, not fixed: the wide end
  /// must still cover the viewport with the canvas at the
  /// handoff end state (providerCount-1 tiles effective) and
  /// with the 1.3x tile height; the close end scales with
  /// tileFraction (a 60% tile needs more zoom for the same
  /// on-screen detail as a 72% tile) and cover aspect
  /// (portrait covers tolerate more zoom than landscape).
  static ({double min, double max}) zoomRangeFor(
    Size size,
    double tileFraction, {
    int providerCount = 3,
    double? mainAspect,
  }) {
    final f = tileFraction.clamp(0.5, 0.85);
    final effectiveTiles = math.max(1, providerCount - 1);
    final minByCanvas = 1.02 / (effectiveTiles * f);
    const minByHeight = 1.03 / 1.3;
    final min = math
        .max(0.80, math.max(minByCanvas, minByHeight))
        .clamp(0.80, 1.60);
    final aspectFactor =
        (mainAspect == null || !mainAspect.isFinite || mainAspect <= 0)
        ? 1.0
        : (1.15 - 0.18 * mainAspect).clamp(0.82, 1.05);
    // Multi-cover is a wide continuous canvas, not a close-up:
    // cap the close end so the camera never magnifies a tile
    // far beyond the viewport (the old 2.35 cap made the main
    // tile >1 viewport wide and hid every neighbour).
    var max = (CoreReadingKenBurns.maxScale / f * aspectFactor).clamp(
      1.25,
      1.45,
    );
    if (max < min + 0.2) max = min + 0.2;
    return (min: min, max: max);
  }

  /// Multi-cover coverage frame at progress [u] (0..1).
  ///
  /// Dedicated gentle monotonic trajectory (2026-12-23 motion
  /// continuity fix): the multi-cover canvas must NOT inherit
  /// the single-cover auto serpentine (fx full-width reversal
  /// every segment + fy snake), which read as left/right
  /// pulling on iOS. Focal travel is one slow left-to-right
  /// drift (panLeft mirrors), a small vertical drift, and a
  /// mild breathing scale mapped onto the capped zoom range,
  /// so neighbours stay visible. Variant no longer mirrors
  /// direction: consecutive covers move the same way, which is
  /// what makes A->B->C a single continuous camera move.
  /// Single-cover paths are untouched.
  static ({double scale, Offset offset}) coverageFrameAt(
    double u,
    Size size,
    double tileFraction, {
    bool breathing = true,
    LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
    double? aspect,
    int providerCount = 3,
  }) {
    final tileW = size.width * tileFraction;
    final tileH = size.height * 1.3;
    final tileSize = Size(tileW, size.height);
    final range = zoomRangeFor(
      size,
      tileFraction,
      providerCount: providerCount,
      mainAspect: aspect,
    );
    final clamped = u.clamp(0.0, 1.0);
    // Mostly-linear easing, same family as single-cover.
    final smooth = clamped * clamped * (3 - 2 * clamped);
    final e = (clamped + smooth) / 2;
    double rawScaleAt(double u, double eased) => !breathing
        ? 1.16
        : switch (style) {
            LauncherKenBurnsStyle.zoomIn => 1.06 + 0.20 * eased,
            LauncherKenBurnsStyle.zoomOut => 1.26 - 0.20 * eased,
            LauncherKenBurnsStyle.panOnly => 1.16,
            _ => 1.12 + 0.10 * math.sin(u * math.pi),
          };
    double mapScale(double raw) =>
        range.min +
        ((raw - CoreReadingKenBurns.minScale) /
                    (CoreReadingKenBurns.maxScale -
                        CoreReadingKenBurns.minScale))
                .clamp(0.0, 1.0) *
            (range.max - range.min);
    final scale = mapScale(rawScaleAt(clamped, e));
    final endScale = math.min(
      mapScale(rawScaleAt(0, 0)),
      mapScale(rawScaleAt(1, 1)),
    );
    final reverseX = style == LauncherKenBurnsStyle.panLeft;
    final reverseY = style == LauncherKenBurnsStyle.panDown;
    final fy = (reverseY ? -0.3 : 0.3) + (reverseY ? 0.6 : -0.6) * e;
    final child = aspect == null
        ? tileSize
        : CoreReadingKenBurns.childSizeFor(tileSize, aspect);
    final extraX = math.max(0.0, (child.width - tileW) / 2);
    final extraY = math.max(0.0, (child.height - tileH) / 2);
    final maxDy =
        math.max(0.0, (child.height * scale - size.height) / 2) * 0.999;
    // Horizontal drift is a direct centre shift (focal fx alone
    // is inert when scale<1 makes maxDx zero), clamped to the
    // slack that keeps the painted canvas covering the
    // viewport on both sides.
    // Centre drift ends at the tightest no-blank bound
    // (endScale * tileW/2) and starts one drift-width left
    // of it, so the centre moves monotonically left-to-right
    // even while breathing scale rises and falls. Main tile
    // is left-weighted, neighbours fill the right (the wide
    // two-cover composition). panLeft mirrors the drift.
    final driftTotal = size.width * 0.08;
    final centerEnd = endScale * (tileW / 2 + extraX);
    var centerX = reverseX
        ? centerEnd - e * driftTotal
        : centerEnd - (1 - e) * driftTotal;
    final centerHigh = scale * (tileW / 2 + extraX);
    final centerLow =
        size.width - scale * ((providerCount - 0.5) * tileW + extraX);
    if (centerLow <= centerHigh) {
      centerX = centerX.clamp(centerLow, centerHigh);
    }
    var focalY = fy * maxDy;
    final focalHigh = scale * (tileH / 2 + extraY) - size.height / 2;
    final focalLow = size.height / 2 - scale * (tileH / 2 + extraY);
    if (focalLow <= focalHigh) {
      focalY = focalY.clamp(focalLow, focalHigh);
    }
    return (
      scale: scale,
      offset: Offset(
        centerX - scale * tileW / 2,
        size.height / 2 + focalY - scale * tileH / 2,
      ),
    );
  }

  /// Numeric derivative of [coverageFrameAt] w.r.t. u.
  static ({double scale, Offset offset}) coverageDerivativeAt(
    double u,
    Size size,
    double tileFraction, {
    bool breathing = true,
    LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
    double? aspect,
    int providerCount = 3,
  }) {
    const eps = 0.001;
    final a = coverageFrameAt(
      (u - eps).clamp(0.0, 1.0),
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: aspect,
      providerCount: providerCount,
    );
    final b = coverageFrameAt(
      (u + eps).clamp(0.0, 1.0),
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: aspect,
      providerCount: providerCount,
    );
    final span = (u + eps).clamp(0.0, 1.0) - (u - eps).clamp(0.0, 1.0);
    return (
      scale: (b.scale - a.scale) / span,
      offset: (b.offset - a.offset) / span,
    );
  }

  /// Cubic Hermite blend with endpoint derivatives [vFrom] /
  /// [vTo] w.r.t. [p]: position AND velocity continuous at
  /// both ends (smoothstep forced velocity to zero at both
  /// ends, producing stop-slide-stop every cycle).
  static ({double scale, Offset offset}) hermiteBlend(
    ({double scale, Offset offset}) from,
    ({double scale, Offset offset}) to,
    ({double scale, Offset offset}) vFrom,
    ({double scale, Offset offset}) vTo,
    double p,
  ) {
    final t = p.clamp(0.0, 1.0);
    final t2 = t * t, t3 = t2 * t;
    final h00 = 2 * t3 - 3 * t2 + 1;
    final h10 = t3 - 2 * t2 + t;
    final h01 = -2 * t3 + 3 * t2;
    final h11 = t3 - t2;
    double mix(double a, double b, double va, double vb) =>
        h00 * a + h10 * va + h01 * b + h11 * vb;
    return (
      scale: mix(from.scale, to.scale, vFrom.scale, vTo.scale),
      offset: Offset(
        mix(from.offset.dx, to.offset.dx, vFrom.offset.dx, vTo.offset.dx),
        mix(from.offset.dy, to.offset.dy, vFrom.offset.dy, vTo.offset.dy),
      ),
    );
  }

  /// Signal-handoff blend. [reverse] is the ping-pong leg
  /// direction at the tick: coverage velocity w.r.t. time is
  /// -coverageDerivativeAt on the reverse leg, so the Hermite
  /// start velocity must flip sign (otherwise the camera
  /// instantaneously reverses at the tick). End velocity is
  /// the next cover's forward start velocity.
  static ({double scale, Offset offset}) signalHandoffBlend(
    ({double scale, Offset offset}) from,
    ({double scale, Offset offset}) to,
    ({double scale, Offset offset}) dFrom,
    ({double scale, Offset offset}) dNext,
    double tileW,
    double ratio,
    bool reverse,
    double p,
  ) {
    final sign = reverse ? -1.0 : 1.0;
    return hermiteBlend(
      from,
      to,
      (
        scale: dFrom.scale * sign * ratio,
        offset: dFrom.offset * (sign * ratio),
      ),
      (
        scale: dNext.scale * ratio,
        offset: Offset(
          (dNext.offset.dx - dNext.scale * tileW) * ratio,
          dNext.offset.dy * ratio,
        ),
      ),
      p,
    );
  }

  static ({double scale, Offset offset}) transformAt(
    double t,
    Size size,
    double tileFraction, {
    bool breathing = true,
    LauncherKenBurnsStyle style = LauncherKenBurnsStyle.auto,
    int variant = 0,
    int nextVariant = 1,
    bool handoff = true,
    double? mainAspect,
    double? nextAspect,
    int providerCount = 3,
    bool fullScan = false,
  }) {
    final clamped = t.clamp(0.0, 1.0);
    final tileW = size.width * tileFraction;
    final hs = handoffStartFor(tileFraction);
    if (!handoff || clamped <= hs) {
      return coverageFrameAt(
        handoff ? (clamped / hs).clamp(0.0, 1.0) : clamped,
        size,
        tileFraction,
        breathing: breathing,
        style: style,
        aspect: mainAspect,
        providerCount: providerCount,
      );
    }
    // Handoff: Hermite from coverage end frame to the next
    // cover's start frame (expressed in the current canvas:
    // offset shifted by -scale*tileW), with endpoint
    // velocities matched to coverage end / next coverage
    // start. At t=1 the next tile's screen rect AND velocity
    // equal its start as main, so advancing is invisible.
    final from = coverageFrameAt(
      1,
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: mainAspect,
      providerCount: providerCount,
    );
    final next = coverageFrameAt(
      0,
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: nextAspect ?? mainAspect,
      providerCount: providerCount,
    );
    final to = (
      scale: next.scale,
      offset: Offset(next.offset.dx - next.scale * tileW, next.offset.dy),
    );
    // Derivatives w.r.t. raw handoff progress: coverage
    // derivative w.r.t. u, scaled by du/dt=(1/hs) and
    // dt/draw=(1-hs).
    final k = (1 - hs) / hs;
    final dFrom = coverageDerivativeAt(
      1,
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: mainAspect,
      providerCount: providerCount,
    );
    final dNext = coverageDerivativeAt(
      0,
      size,
      tileFraction,
      breathing: breathing,
      style: style,
      aspect: nextAspect ?? mainAspect,
      providerCount: providerCount,
    );
    final vFrom = (scale: dFrom.scale * k, offset: dFrom.offset * k);
    final vTo = (
      scale: dNext.scale * k,
      offset: Offset(
        (dNext.offset.dx - dNext.scale * tileW) * k,
        dNext.offset.dy * k,
      ),
    );
    final raw = (clamped - hs) / (1 - hs);
    return hermiteBlend(from, to, vFrom, vTo, raw);
  }

  @override
  State<MultiCoverKenBurns> createState() => _MultiCoverKenBurnsState();
}

class _MultiCoverKenBurnsState extends State<MultiCoverKenBurns>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Purified 7b band: ONE controller, cycle position
  // 0..1 per cover (coverage -> handoff), never recreated
  // or reset at advance. The wrap is invisible because
  // providers shift by one tile at the same moment and
  // the band frame at u=1 equals u=0 shifted by one tile
  // (see bandFrame). No ping-pong, no double reset.
  AnimationController? _c;
  bool _foreground = true;
  bool _tickerEnabled = true;
  bool _leadNotified = false;
  bool _parkedAtEnd = false;

  Duration get _period => MultiCoverKenBurns.trackPeriod(
    autoHandoff: widget.autoHandoff,
    speed: widget.speed,
    interval: widget.handoffCap,
  );

  bool get _running =>
      widget.enabled &&
      _foreground &&
      _tickerEnabled &&
      widget.providers.length > 1 &&
      widget.onSweepComplete != null;

  void _sync() {
    final c = _c;
    if (c == null) return;
    if (_parkedAtEnd) {
      if (c.isAnimating) c.stop();
      return;
    }
    if (_running) {
      if (!c.isAnimating) {
        // Resume from the exact frozen phase: pausing (hidden
        // tab, background, readiness gate) never restarts the
        // track or jumps the band.
        c.forward(from: c.value >= 1 ? 0 : c.value);
      }
    } else if (c.isAnimating) {
      c.stop();
    }
  }

  void _onTick() {
    final c = _c;
    if (c == null) return;
    // Title switch at handoff start (7b tick semantics):
    // metadata points at the incoming cover as the band
    // begins its smooth left slide.
    final hStart = MultiCoverKenBurns.handoffStartFraction(
      _period,
      preset: widget.rhythmPreset,
    );
    // _leadNotified alone guarantees once-per-cycle. Do NOT
    // also require crossing the edge from below: a hot
    // handoffCap/rhythmPreset change can move hStart behind
    // the current phase, and the title must still switch
    // this cycle instead of lagging the sliding band.
    if (!_leadNotified && c.value >= hStart) {
      _leadNotified = true;
      widget.onCoverageComplete?.call();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final c = _c;
    if (c == null) return;
    // Advance FIRST (providers shift by one tile), then wrap
    // the phase: the two changes cancel exactly on screen.
    // If the parent cannot advance yet (next cover not
    // ready) it returns false and we park at u=1 instead of
    // wrapping into a replay of the old providers; the
    // parent releases the park via cycleResetSignal in the
    // same frame it atomically shifts index/providers.
    final wrap =
        !(mounted && widget.enabled) ||
        (widget.onSweepComplete?.call() ?? true);
    if (!mounted) return;
    if (!wrap) {
      _parkedAtEnd = true;
      c.value = 1;
      return;
    }
    _leadNotified = false;
    c.value = 0;
    _sync();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c = AnimationController(
      vsync: this,
      duration: _period,
      // See CoreReadingKenBurns: preserve prevents the
      // framework compressing the cycle to 5% under
      // disableAnimations (explicit enable overrides it).
      animationBehavior: AnimationBehavior.preserve,
    )
      ..addListener(_onTick)
      ..addStatusListener(_onStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _sync();
  }

  @override
  void didUpdateWidget(MultiCoverKenBurns old) {
    super.didUpdateWidget(old);
    final c = _c;
    if (c == null) return;
    // Cycle reset FIRST: a period shrink can move hStart
    // behind the current phase, and rescaling first would
    // fire the lead callback synchronously during build
    // (parent setState in build phase) before the reset
    // below could clear it. Resetting to phase 0 first
    // keeps title/band/lead atomic; semantics unchanged.
    if (old.cycleResetSignal != widget.cycleResetSignal) {
      _parkedAtEnd = false;
      _leadNotified = false;
      c.stop();
      c.value = 0;
    }
    // Period change (interval/speed/timing mode): rescale the
    // remaining phase, never restart from zero.
    if (c.duration != _period) {
      final phase = c.value;
      final wasAnimating = c.isAnimating;
      c.duration = _period;
      if (wasAnimating && _running) {
        c.forward(from: phase);
      } else {
        c.value = phase;
      }
    }
    // Provider/variant changes deliberately do NOT touch
    // the controller: normal advance shifts providers in
    // exact compensation of the phase wrap. Content swaps
    // that are not that compensation (items changed, manual
    // navigation, parked seek hit, motion toggled off)
    // bump cycleResetSignal so phase, title and providers
    // restart from the same coverage frame atomically.
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.providers.isEmpty) return const SizedBox.expand();
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final effectiveFraction = MultiCoverKenBurns.effectiveTileFraction(
            size,
            widget.tileFraction,
          );
          final tileW = size.width * effectiveFraction;
          final tileH = size.height * MultiCoverKenBurns.tileHeightFactor;
          // Tiles built ONCE as the AnimatedBuilder's cached
          // child: frames only update the single whole-band
          // Transform, never rebuild/re-decode tile images.
          // Left-aligned Row from x=0 (7b skeleton); each
          // tile image fills its tile with BoxFit.cover
          // anchored topCenter so the cover top is never
          // pre-cropped (landscape covers stay centered
          // horizontally), no per-tile inner scaling, no
          // async aspect state.
          final tiles = RepaintBoundary(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < widget.providers.length; i++)
                  SizedBox(
                    key: ValueKey('multi_cover_tile_$i'),
                    width: tileW,
                    height: tileH,
                    child: Image(
                      image: ResizeImage.resizeIfNeeded(
                        (widget.cacheWidth != null && widget.cacheWidth! > 0)
                            ? widget.cacheWidth
                            : null,
                        null,
                        widget.providers[i],
                      ),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      filterQuality: FilterQuality.low,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFF2A2A2A),
                        child: Icon(
                          Icons.image_outlined,
                          color: Colors.white38,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
          // Centered peek needs [prev, curr, next1,
          // next2]; with fewer providers degrade to
          // left-aligned instead of exposing blank.
          final layoutMode =
              widget.layoutMode == MultiCoverLayoutMode.centeredPeek &&
                  widget.providers.length < 4
              ? MultiCoverLayoutMode.leftAligned
              : widget.layoutMode;
          Widget band(double phase) {
            final frame = MultiCoverKenBurns.bandFrame(
              phase,
              size,
              effectiveFraction,
              breathing: widget.breathing,
              variant: widget.variant,
              nextVariant: widget.nextVariant,
              preset: widget.rhythmPreset,
              period: _period,
              layoutMode: layoutMode,
              breathingIntensity: widget.breathingIntensity,
              maxTileFraction: MultiCoverKenBurns._maxEffectiveTileFraction,
            );
            final bandWidget = OverflowBox(
              maxWidth: tileW * widget.providers.length,
              maxHeight: tileH,
              alignment: Alignment.topLeft,
              child: Transform(
                key: const ValueKey('multi_cover_ken_burns_transform'),
                alignment: Alignment.topLeft,
                transform: Matrix4.identity()
                  ..translateByDouble(frame.offset.dx, frame.offset.dy, 0, 1)
                  ..scaleByDouble(frame.scale, frame.scale, 1, 1),
                child: tiles,
              ),
            );
            if (widget.sideDim == MultiCoverSideDim.off) {
              return bandWidget;
            }
            // Spotlight dim: overlay boxes only; the
            // cached tile Images are never rebuilt.
            // Widths from adjacent screen x so no
            // sub-pixel seams between dimmed tiles.
            final xs = [
              for (var i = 0; i <= widget.providers.length; i++)
                frame.offset.dx + frame.scale * i * tileW,
            ];
            return Stack(
              fit: StackFit.expand,
              children: [
                bandWidget,
                for (var i = 0; i < widget.providers.length; i++)
                  if (MultiCoverKenBurns.tileDimOpacity(
                        phase,
                        i,
                        period: _period,
                        layoutMode: layoutMode,
                        sideDim: widget.sideDim,
                        preset: widget.rhythmPreset,
                      ) >
                      0.001)
                    Positioned(
                      key: ValueKey('multi_cover_dim_$i'),
                      left: xs[i],
                      width: xs[i + 1] - xs[i],
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(
                            alpha: MultiCoverKenBurns.tileDimOpacity(
                              phase,
                              i,
                              period: _period,
                              layoutMode: layoutMode,
                              sideDim: widget.sideDim,
                              preset: widget.rhythmPreset,
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            );
          }

          final c = _c;
          // Disabled (readiness gate / hidden) freezes the
          // band at its current phase, never snaps back.
          if (!widget.enabled || c == null) {
            return band(c?.value ?? 0);
          }
          return AnimatedBuilder(
            animation: c,
            builder: (_, _) => band(c.value),
          );
        },
      ),
    );
  }
}
